//
//  WorkspaceSyncService+Artifacts.swift
//  OpenIntelligence
//
//  Part of WorkspaceSyncService, moved from WorkspaceSyncService.swift on 2026-11-05 (5.8 split); only access keywords changed.
//
import Combine
import CryptoKit
@preconcurrency import Foundation
import os

extension WorkspaceSyncService {
    /// The search index, the chats and the conversations of every library that syncs. Returns the names of the libraries
    /// whose index had to wait, which cost the others nothing.
    nonisolated func synchronizeContainerArtifacts(
        localRoot: URL,
        sharedRoot: URL,
        syncedContainers: [KnowledgeContainer],
        syncedDocuments: [Document],
        documentAliases: [UUID: UUID],
        deletedDocuments: Set<String>,
        librariesImportingAtPassStart: Set<UUID>,
        localOnlyLibraries: Set<UUID> = [],
        countsOnRecord: [UUID: Set<Int>] = [:]
    ) async throws -> [String] {
        let deletedOnlyHere = conversationsDeletedWhileLocalOnly(localRoot: localRoot, localOnly: localOnlyLibraries)
        let mirrored = mirroredItems(localRoot: localRoot)
        let defaultContainerId = syncedContainers.first?.id
        let documentIdsByContainer = Dictionary(grouping: syncedDocuments, by: { resolvedContainerID(for: $0, defaultContainerId: defaultContainerId) })
            .mapValues { Set($0.map(\.id)) }

        // Two readings of the import queue, joined. The one from the start of the pass covers
        // an import that finished while the pass ran: its document was not in the pass's
        // snapshot, so `syncedDocuments` does not know it. The one taken here covers an import
        // that started since. A queue that cannot be read is treated as every library
        // importing, because the cost of waiting one pass is nothing and the cost of guessing
        // wrong is a store written back without an import's passages.
        var librariesImporting = librariesImportingAtPassStart
        var importQueueIsReadable = true
        do {
            librariesImporting.formUnion(Self.librariesWithUnfinishedImports(
                in: try Self.readJSONIfPresent(
                    PersistedIngestionQueueStateRecord.self,
                    from: localRoot.appendingPathComponent("ingestion_queue.json")
                ),
                deviceID: Self.currentDeviceID(defaults: defaults),
                defaultContainerId: defaultContainerId
            ))
        } catch {
            importQueueIsReadable = false
            Log.warning(
                "[WorkspaceSync] The import queue could not be read (\(error.localizedDescription)); leaving every vector store alone this pass.",
                category: .ingestion
            )
        }

        let conflictCopies = Self.conflictCopyCount(in: sharedRoot)
        if conflictCopies > 0 {
            Log.info(
                "[WorkspaceSync] The iCloud folder holds \(conflictCopies) conflict copies of library files (\"<name> 2.json\" and the like); the app reads none of them.",
                category: .ingestion
            )
        }

        // A chat file iCloud has a newer copy of that isn't here yet waits. Taken for missing, this device's older one was
        // written over it.
        let chatFiles = syncedContainers.flatMap { chatFileURLs(for: $0.id, in: sharedRoot) }.filter(ubiquitousItemExists)
        let lateChatFiles = Set(await ensureItemsAvailableLocally(chatFiles, timeout: 5).map(\.lastPathComponent))

        let listedDocuments = Set(syncedDocuments.map(\.id))
        // A document kept against a deletion has a new id, and its passages have the old one until they're written again.
        // Worked out here and not handed over, so a pass cut short before that is finished by the next.
        var documentAliases = documentAliases
        for id in deletedDocuments {
            let kept = Self.idKept(insteadOf: id, deleted: deletedDocuments.contains)
            if listedDocuments.contains(kept), let old = UUID(uuidString: id) { documentAliases[old] = kept }
        }
        var waiting: [String] = []
        for container in syncedContainers {
            if !importQueueIsReadable || librariesImporting.contains(container.id) {
                Log.debug(
                    "[WorkspaceSyncService] Vector store for \(container.id) left alone this pass: an import into it has not finished",
                    category: .vectorDB
                )
            } else {
                do {
                    let counts = try await synchronizeVectorStore(
                        for: container,
                        localRoot: localRoot,
                        sharedRoot: sharedRoot,
                        allowedDocumentIds: documentIdsByContainer[container.id] ?? [],
                        listedDocuments: listedDocuments,
                        deletedDocuments: deletedDocuments,
                        documentAliases: documentAliases
                    )
                    try correctPassageCounts(
                        of: syncedDocuments, counts: counts, onRecord: countsOnRecord, in: [sharedRoot, localRoot])
                } catch where Self.isAboutOneIndex(error) {
                    // Nothing was written: both copies are read first. Through 5.9 one such library ended the pass, every
                    // time, and the libraries after it got no passages and no conversations (found 2026-12-24).
                    waiting.append(container.name)
                    Log.warning(
                        "[WorkspaceSync] The search index of \(container.id) is left as it is on both sides this pass: \(error.localizedDescription)",
                        category: .ingestion)
                }
            }

            for file in chatFileURLs(for: container.id, in: localRoot) where !lateChatFiles.contains(file.lastPathComponent) {
                let shared = sharedRoot.appendingPathComponent(file.lastPathComponent)
                if file.lastPathComponent.hasPrefix("chat_history_"),
                    await !bringInBothChats(file, shared, of: container.id, localRoot: localRoot)
                {
                    continue
                }
                try await synchronizeChatFile(file, with: shared)
            }
            try await synchronizeEvidenceThreads(
                of: container.id,
                localRoot: localRoot,
                sharedRoot: sharedRoot,
                localOnlyLibraries: localOnlyLibraries,
                deletedOnlyHere: deletedOnlyHere,
                mirrored: mirrored
            )
        }
        return waiting
    }

    /// Whether an error means only that one library's index can't be read in full just now, here or in iCloud.
    nonisolated private static func isAboutOneIndex(_ error: Error) -> Bool {
        switch error {
        case VectorDatabaseError.filesUnreadable, WorkspaceSyncError.searchIndexIncomplete,
            WorkspaceSyncError.sharedVectorStoreUnavailable:
            true
        default: false
        }
    }

    /// The library whose index is being written, so one cut short is told from one that is still arriving.
    nonisolated static let indexBeingWrittenDefaultsKey = "openIntelligence.workspaceSync.indexBeingWritten"

    /// One side's passages. A store this device was writing when the app was closed is made again from the other side's,
    /// which was whole: nothing else puts it right.
    @concurrent nonisolated private func passages(of container: KnowledgeContainer, in root: URL) async throws -> [DocumentChunk] {
        guard vectorStoreExists(for: container.id, in: root) else { return [] }
        let store = vectorStoreBaseURL(for: container.id, in: root)
        do {
            return try await loadVectorChunks(from: store, dimension: container.embeddingDim)
        } catch where Self.isAboutOneIndex(error) {
            guard savedIds(Self.indexBeingWrittenDefaultsKey).contains(container.id.uuidString),
                isCutShort(store, dimension: container.embeddingDim)
            else { throw error }
            return []
        }
    }

    /// Whether a store's files can be read and don't fit together. A store that merely can't be read isn't one.
    nonisolated private func isCutShort(_ storageURL: URL, dimension: Int) -> Bool {
        let files = BNNSVectorDatabase.binaryFileURLs(from: storageURL)
        let vectors = sizeAndDate(of: files[1])?.0 ?? 0
        guard fileManager.fileExists(atPath: files[0].path) else { return vectors > 0 }
        guard let list = try? Data(contentsOf: files[0], options: .alwaysMapped), let slots = PassageFileIndex.scan(list)
        else { return false }
        let each = Int64(dimension * MemoryLayout<Float>.size)
        return vectors < Int64(slots.count) * each || vectors % each != 0
    }

    /// Joins one library's passages. Returns how many each of its documents has now, or nothing when none were written
    /// or compared.
    @concurrent nonisolated private func synchronizeVectorStore(
        for container: KnowledgeContainer,
        localRoot: URL,
        sharedRoot: URL,
        allowedDocumentIds: Set<UUID>,
        listedDocuments: Set<UUID>,
        deletedDocuments: Set<String>,
        documentAliases: [UUID: UUID]
    ) async throws -> [UUID: Int] {
        let localVectorURL = vectorStoreBaseURL(for: container.id, in: localRoot)
        let sharedVectorURL = vectorStoreBaseURL(for: container.id, in: sharedRoot)

        guard container.vectorDBKind == .persistentJSON else { return [:] }

        // Fast path: nothing this pass reads has changed since a pass that concluded there
        // was nothing to write. Skipping here avoids two full store reads per container per
        // sync pass, which is where 43,164 chunk deserialisations for zero writes came from.
        //
        // Placed before the loads, which are the cost being avoided.
        let currentSignature = vectorStoreSignature(
            for: container.id,
            localRoot: localRoot,
            sharedRoot: sharedRoot,
            allowedDocumentIds: allowedDocumentIds,
            documentAliases: documentAliases
        )
        if let currentSignature,
           vectorStoreSyncSignatures.withLock({ $0[container.id] }) == Self.vectorStoreSignatureDigest(currentSignature) {
            Log.debug(
                "[WorkspaceSyncService] Vector stores for \(container.id) unchanged since the last "
                    + "pass found them current; skipping read of both roots",
                category: .vectorDB
            )
            return [:]
        }

        let localStamp = stamp(of: container.id, in: localRoot)
        let localOnDisk = try await passages(of: container, in: localRoot)
        let localChunks = applyingDocumentAliases(to: localOnDisk, aliases: documentAliases)

        await ensureItemsAvailableLocally(vectorStoreArtifactURLs(for: container.id, in: sharedRoot))

        // Fail closed. Everything below merges the shared and local stores and
        // writes the result over both, deleting them outright when the merge is
        // empty. A shared store we could not download reads as zero chunks, so
        // continuing here would delete another device's index and tell the user
        // to re-import documents that were never lost.
        if vectorStoreIsUnmaterialized(for: container.id, in: sharedRoot) {
            throw WorkspaceSyncError.sharedVectorStoreUnavailable(containerIDs: [container.id])
        }

        let sharedStamp = stamp(of: container.id, in: sharedRoot)
        let sharedOnDisk = try await passages(of: container, in: sharedRoot)
        let sharedChunks = applyingDocumentAliases(to: sharedOnDisk, aliases: documentAliases)

        let resolvedChunks = Self.mergeVectorChunks(
            shared: sharedChunks, local: localChunks, allowedDocumentIds: allowedDocumentIds)
        // Passages in iCloud of a document no list names and no deletion does stay in iCloud: the list that names it can
        // still be on its way.
        let unlisted = Set(sharedChunks.map(\.documentId)).subtracting(listedDocuments)
            .filter { !deletedDocuments.contains($0.uuidString) }
        let resolvedInICloud =
            unlisted.isEmpty
            ? resolvedChunks
            : Self.mergeVectorChunks(
                shared: sharedChunks, local: localChunks, allowedDocumentIds: allowedDocumentIds.union(unlisted))

        // The passages of a library's last documents go when a deletion on record names every one of them. Otherwise an
        // empty result is no reason to write anything.
        let documentsRead = Set((localChunks + sharedChunks).map(\.documentId.uuidString))
        if resolvedChunks.isEmpty, documentsRead.isEmpty || !documentsRead.isSubset(of: deletedDocuments) {
            // An empty resolution for a library that still has documents means we
            // failed to read an index, not that the index should not exist.
            // Deleting here is what turned a slow download into missing documents
            // and a phantom "resume interrupted import?" prompt. Leave both stores
            // alone; a stale index is recoverable, a deleted one is not.
            //
            // Three very different situations reach this point and they were all
            // reported the same way, which made the log unactionable. Separate
            // them, because only one is a defect:
            //
            //   1. Nothing is indexed yet. Benign — ingestion has not run.
            //   2. Stores exist but read as empty. A read failure; keep them.
            //   3. Chunks loaded but none belong to this library's documents.
            //      The index is orphaned from the metadata, so re-ingesting is
            //      genuinely required. Still not ours to delete.
            guard allowedDocumentIds.isEmpty else {
                let loadedChunkCount = localChunks.count + sharedChunks.count
                let anyStoreExists =
                    vectorStoreExists(for: container.id, in: localRoot) || vectorStoreExists(for: container.id, in: sharedRoot)

                if loadedChunkCount > 0 {
                    // Case 3. Name the mismatch so the next device log identifies
                    // which documents the orphaned chunks actually belong to.
                    let chunkDocumentIDs = Set((localChunks + sharedChunks).map(\.documentId))
                    Log.error(
                        """
                        [WorkspaceSync] Orphaned index for container \(container.id): \
                        loaded \(loadedChunkCount) chunk(s) spanning \(chunkDocumentIDs.count) document id(s), \
                        none of which are among this library's \(allowedDocumentIds.count) document(s). \
                        Chunk docs: \(chunkDocumentIDs.map(\.uuidString).sorted().prefix(5).joined(separator: ", ")). \
                        Library docs: \(allowedDocumentIds.map(\.uuidString).sorted().prefix(5).joined(separator: ", ")). \
                        Leaving both stores untouched.
                        """,
                        category: .vectorDB
                    )
                } else if anyStoreExists {
                    // Case 2.
                    Log.warning(
                        "[WorkspaceSync] Vector store for container \(container.id) exists but read as empty while the library still has \(allowedDocumentIds.count) document(s). Treating as a failed read and leaving it untouched.",
                        category: .vectorDB
                    )
                } else {
                    // Case 1 — not a defect, and not worth an error every sync pass.
                    Log.debug(
                        "[WorkspaceSync] Container \(container.id) has \(allowedDocumentIds.count) document(s) and no vector store yet; nothing to merge.",
                        category: .vectorDB
                    )
                }
                return [:]
            }

            // `allowedDocumentIds` is empty. Usually that is a genuinely emptied
            // library whose store should go with it. It is also exactly what an
            // in-flight import looks like: `RAGService` persists vectors as soon
            // as embedding finishes and saves the document record only later, so
            // for the whole span between those two writes the library reads as
            // having no documents while its store is being filled.
            //
            // A device capture on 2026-08-24 caught this deleting a just-written
            // store twice — at log lines 6685 and 6881, for a document that had
            // embedded 196 chunks seconds earlier — leaving the library holding
            // the document, its chunk count and its FTS5 rows with no semantic
            // retrieval at all. Three sessions read that as a failure to write,
            // because the deletion below logged nothing. Switching libraries
            // mid-import widens the window but is not required to hit it.
            //
            // So chunks on disk with no documents in metadata is not proof the
            // index is garbage; during an import it is proof the metadata has not
            // caught up yet. Apply the rule the branch above already states: a
            // stale index is recoverable, a deleted one is not. The residual cost
            // is a store left behind by a genuinely empty library after a partial
            // chunk-removal failure, which leaks disk rather than losing work, and
            // which the error below makes visible instead of silent.
            //
            // Logged under `.ingestion` rather than `.vectorDB` on purpose: only
            // the categories in `LoggingConfiguration.fileLogCategories` reach the
            // trace a user can share, `.vectorDB` is not one of them, and
            // `writeToFile` has no level filter — so adding `.vectorDB` wholesale
            // would put 1,311 `loadVectorChunks` debug lines per session into a
            // 500 KB rotating file and push out the evidence this line exists to
            // provide. The reader who needs this is looking at an ingestion trace
            // because an import lost its vectors.
            let unreferencedChunkCount = localChunks.count + sharedChunks.count
            if unreferencedChunkCount > 0 {
                Log.info(
                    "[WorkspaceSync] Container \(container.id) has no documents in metadata but its vector store holds \(unreferencedChunkCount) chunk(s); refusing to delete. An import may still be writing.",
                    category: .ingestion
                )
            }
            return [:]
        }

        // Skip a write whose destination already holds exactly this content.
        //
        // Both stores were just read into `localChunks` and `sharedChunks` a few lines above, so
        // the comparison is free: no extra I/O, and it is exact rather than a heuristic. A device
        // capture on 2026-08-18 recorded 96 store opens and 48 rewrites in one boot, ~200 MB
        // written for zero content change, roughly half of it queued to iCloud as replacement
        // uploads. Each `persistVectorChunks` call does `clear()` then `storeBatch()` then
        // `persist()`, so an unchanged pass was deleting and rewriting three real files per store
        // per destination.
        //
        // The predicate is deliberately strict. It compares every field that gets persisted,
        // including the full embedding, so a re-embed that keeps chunk ids still writes — that is
        // the case an id-only or count-only check would silently skip, and this subsystem's own
        // comments record a past incident of exactly that shape. ~557k float comparisons for the
        // largest store here costs far less than the 4 MB write it avoids.
        //
        // Compared with what the files hold, not with the passages under their new document ids. Through 5.9 a store whose
        // passages only needed a new id was called current, and the document had none there (found 2026-12-25).
        //
        // iCloud's copy is written first (5.9.1). Joined passages that only this device had are then in iCloud before this
        // device's own files are touched, and an app closed in between loses none of them.
        let localAlreadyCurrent =
            vectorStoreExists(for: container.id, in: localRoot)
            ? vectorChunksAreIdentical(resolvedChunks, localOnDisk) : resolvedChunks.isEmpty
        let sharedAlreadyCurrent =
            vectorStoreExists(for: container.id, in: sharedRoot)
            ? vectorChunksAreIdentical(resolvedInICloud, sharedOnDisk) : resolvedInICloud.isEmpty

        // An import that added a document to this library since the pass read it: written now, the store would lose that
        // document's passages (found 2026-12-25). Another device's index that arrived meanwhile is one more reason.
        // Nothing is written, and the next pass has both.
        func hasChanged(sharedToo: Bool) -> Bool {
            stamp(of: container.id, in: localRoot) != localStamp
                || (sharedToo && stamp(of: container.id, in: sharedRoot) != sharedStamp)
                || hasAnImportThePassMissed(
                    into: container.id, localRoot: localRoot, known: allowedDocumentIds, deletedDocuments: deletedDocuments)
        }
        if !localAlreadyCurrent || !sharedAlreadyCurrent {
            guard !hasChanged(sharedToo: true) else {
                Log.info("[WorkspaceSync] \(container.id) changed while this pass ran; its index waits for the next one", category: .ingestion)
                return [:]
            }
            changeSavedIds(Self.indexBeingWrittenDefaultsKey) { _ = $0.insert(container.id.uuidString) }
        }
        // 15: with both stores as they were, none was cut short, and a store that can't be read later isn't taken for one.
        func clearTheNoteWhenNothingWasReplaced() {
            guard stamp(of: container.id, in: localRoot) == localStamp, stamp(of: container.id, in: sharedRoot) == sharedStamp
            else { return }
            changeSavedIds(Self.indexBeingWrittenDefaultsKey) { _ = $0.remove(container.id.uuidString) }
        }
        if sharedAlreadyCurrent {
            Log.debug(
                "[WorkspaceSyncService] Shared vector store already current for \(container.id); skipping rewrite of \(resolvedInICloud.count) chunk(s)",
                category: .vectorDB
            )
        } else {
            do {
                try await persistVectorChunksIntoICloud(resolvedInICloud, dimension: container.embeddingDim, to: sharedVectorURL)
            } catch {
                clearTheNoteWhenNothingWasReplaced()
                throw error
            }
        }
        if localAlreadyCurrent {
            Log.debug(
                "[WorkspaceSyncService] Local vector store already current for \(container.id); skipping rewrite of \(resolvedChunks.count) chunk(s)",
                category: .vectorDB
            )
        } else if hasChanged(sharedToo: false) {
            changeSavedIds(Self.indexBeingWrittenDefaultsKey) { _ = $0.remove(container.id.uuidString) }
            return [:]
        } else {
            // Written beside the store, then put in its place, as the iCloud copy is. Through 5.9 the store was cleared
            // first, so an app closed or a disk full in between lost passages only this device had (2026-12-24).
            do {
                try await persistVectorChunksIntoICloud(resolvedChunks, dimension: container.embeddingDim, to: localVectorURL)
            } catch {
                clearTheNoteWhenNothingWasReplaced()
                throw error
            }
        }
        changeSavedIds(Self.indexBeingWrittenDefaultsKey) { _ = $0.remove(container.id.uuidString) }

        // Only a pass that wrote nothing may license skipping the next one. If either store
        // was rewritten, its size and modification date have just changed, so the signature
        // taken at the top of this call no longer describes what is on disk — recording it
        // would authorise skipping a pass whose input had moved. Recompute instead of reusing
        // it, and drop the entry entirely if that recomputation is not readable.
        if localAlreadyCurrent && sharedAlreadyCurrent {
            let settled = vectorStoreSignature(
                for: container.id,
                localRoot: localRoot,
                sharedRoot: sharedRoot,
                allowedDocumentIds: allowedDocumentIds,
                documentAliases: documentAliases
            )
            let digest = settled.map(Self.vectorStoreSignatureDigest)
            let all = vectorStoreSyncSignatures.withLock { state -> [UUID: String] in
                state[container.id] = digest
                return state
            }
            Self.saveVectorStoreSignatureDigests(all, defaults: defaults)
        } else {
            let all = vectorStoreSyncSignatures.withLock { state -> [UUID: String] in
                state[container.id] = nil
                return state
            }
            Self.saveVectorStoreSignatureDigests(all, defaults: defaults)
        }
        return Dictionary(grouping: resolvedChunks, by: \.documentId).mapValues(\.count)
    }

    /// The size and date of each of a store's files.
    nonisolated private func stamp(of library: UUID, in root: URL) -> [String] {
        vectorStoreArtifactURLs(for: library, in: root).map { url in
            sizeAndDate(of: url).map { "\($0.0) \($0.1.timeIntervalSinceReferenceDate)" } ?? "none"
        }
    }

    /// Whether an import into this library runs now, or has finished since the pass read this device's documents. A list
    /// that can't be read counts as one.
    nonisolated private func hasAnImportThePassMissed(
        into library: UUID, localRoot: URL, known: Set<UUID>, deletedDocuments: Set<String>
    ) -> Bool {
        do {
            let queue = try Self.readJSONIfPresent(
                PersistedIngestionQueueStateRecord.self, from: localRoot.appendingPathComponent("ingestion_queue.json"))
            let importing = Self.librariesWithUnfinishedImports(
                in: queue, deviceID: Self.currentDeviceID(defaults: defaults), defaultContainerId: library)
            if importing.contains(library) { return true }
            let listed = try Self.readJSONIfPresent(
                [Document].self, from: localRoot.appendingPathComponent("documents_metadata.json")) ?? []
            return listed.contains {
                $0.containerId == library && !known.contains($0.id) && !deletedDocuments.contains($0.id.uuidString)
            }
        } catch {
            return true
        }
    }

    /// Whether two chunk lists are identical in every field that gets written to disk.
    ///
    /// `DocumentChunk` is `Codable` but not `Equatable`, and adding a synthesised conformance
    /// would compare `metadata` too, which carries timestamps that legitimately differ between
    /// devices without the vectors differing. This compares exactly what `persistVectorChunks`
    /// stores, so a true result means the write would be a no-op.
    ///
    /// Order matters and is not sorted away: the persisted order is the order supplied, so two
    /// lists holding the same chunks in a different sequence are genuinely different files.
    nonisolated private func vectorChunksAreIdentical(_ lhs: [DocumentChunk], _ rhs: [DocumentChunk]) -> Bool {
        guard lhs.count == rhs.count else { return false }

        // Identity and sizes first, across the whole array, before touching any payload.
        //
        // The original version walked one chunk at a time comparing id, documentId, content,
        // parentContent, contextualPrefix and the full 384-float embedding. That is correct and it
        // was catastrophically slow at scale: a benchmark case with a 40-document pool went from
        // 269-414s to over 1800s, a 4-7x regression, because the comparison is O(chunks x 384)
        // element-wise plus full string equality on every chunk body, and it runs on every sync
        // pass. It looked free when written because both sides were already in memory — the cost
        // is CPU, not I/O, and the unoptimised Debug build the benchmark uses makes element-wise
        // Swift loops far more expensive than the Release app the device runs.
        //
        // A device library of 26-1451 chunks never showed it. Forty documents did. That is the
        // "some libraries are going to be massive" case, so the cheap version is the correct one
        // even for production.
        for (a, b) in zip(lhs, rhs) {
            guard a.id == b.id,
                  a.documentId == b.documentId,
                  a.embedding.count == b.embedding.count,
                  a.content.utf8.count == b.content.utf8.count
            else { return false }
        }

        // Only then the expensive payload, and the embeddings by raw memory rather than
        // element-wise. Same semantics for IEEE bit patterns, one memcmp per chunk instead of 384
        // Float comparisons through a generic ==.
        for (a, b) in zip(lhs, rhs) {
            guard a.content == b.content,
                  a.parentContent == b.parentContent,
                  a.contextualPrefix == b.contextualPrefix
            else { return false }

            let same = a.embedding.withUnsafeBytes { ab in
                b.embedding.withUnsafeBytes { bb in
                    ab.count == bb.count && memcmp(ab.baseAddress, bb.baseAddress, ab.count) == 0
                }
            }
            guard same else { return false }
        }
        return true
    }

    @concurrent nonisolated private func persistVectorChunks(_ chunks: [DocumentChunk], dimension: Int, to url: URL) async throws {
        // Instrumentation only. Opens a database and writes it.
        Log.debug(
            "[WorkspaceSyncService] persistVectorChunks writing \(chunks.count) chunk(s) to \(url.lastPathComponent)",
            category: .vectorDB
        )
        let database = await MainActor.run {
            BNNSVectorDatabase(dimension: dimension, storageURL: url)
        }
        try await database.clear()
        guard !chunks.isEmpty else {
            // A store with nothing in it is three files too, so that taking the last passage out replaces files and
            // removes none.
            let files = BNNSVectorDatabase.binaryFileURLs(from: url)
            try Data("[]".utf8).write(to: files[0])
            try Data().write(to: files[1])
            try Data().write(to: files[2])
            return
        }
        try await database.storeBatch(chunks: chunks)
        try await database.persist()
    }

    /// Writes a vector store that lives in iCloud (5.7): the store is written in a replacement folder
    /// on the same volume, then its files take the place of the ones in iCloud in one coordinated
    /// step (`coordinatedReplaceItems`). A merge writes this device's own store the same way.
    @concurrent nonisolated func persistVectorChunksIntoICloud(_ chunks: [DocumentChunk], dimension: Int, to url: URL) async throws {
        let staging = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fileManager.removeItem(at: staging) }
        let stagedURL = staging.appendingPathComponent(url.lastPathComponent)
        try await persistVectorChunks(chunks, dimension: dimension, to: stagedURL)
        // The three files a save writes; the legacy single-file store, if one is still there, is left alone.
        try await Self.coordinatedReplaceItems(
            at: BNNSVectorDatabase.binaryFileURLs(from: url).filter { $0 != url },
            with: BNNSVectorDatabase.binaryFileURLs(from: stagedURL).filter { $0 != stagedURL })
    }

    /// After a rebuild with other passages, one record of a document says how many it had before and the other how many it
    /// has now, and a merge keeps the larger. The passages that stayed tell which is right. Without it 12 passages made
    /// again as 9 counted as 3 short for good (found 2026-12-25). A count neither record gave is left, since passages can
    /// really be missing.
    nonisolated private func correctPassageCounts(
        of documents: [Document], counts: [UUID: Int], onRecord: [UUID: Set<Int>], in roots: [URL]
    ) throws {
        let right = Dictionary(
            documents.compactMap { document -> (UUID, Int)? in
                guard let count = counts[document.id], count != document.totalChunks,
                    onRecord[document.id]?.contains(count) == true
                else { return nil }
                return (document.id, count)
            }, uniquingKeysWith: { first, _ in first })
        guard !right.isEmpty else { return }
        for root in roots {
            let url = root.appendingPathComponent("documents_metadata.json")
            try Self.coordinatedMergeData(at: url) { existing in
                guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
                let listed = try UnreadableList.sharedEntries(ofList: [Document].self, in: existing, of: url)
                return try Self.sortedJSON(
                    listed.map { document in
                        right[document.id].map { Self.document(document, passages: $0) } ?? document
                    })
            }
        }
    }

    nonisolated private static func document(_ document: Document, passages: Int) -> Document {
        Document(
            id: document.id, filename: document.filename, fileURL: document.fileURL,
            storageRelativePath: document.storageRelativePath, fileHash: document.fileHash,
            contentType: document.contentType, addedAt: document.addedAt, totalChunks: passages,
            processingMetadata: document.processingMetadata, containerId: document.containerId,
            contentTags: document.contentTags)
    }

    /// Two different copies of a library's chat from before 4.4 both go into its conversation before the newer file takes
    /// the older one's place: that file holds one chat, and what the other device had was lost (found 2026-12-25). The
    /// conversation has the id the app gives it when it opens the library (`RAGService.bringInChatFromBefore44`). False
    /// when a copy can't be read, and then both files stay as they are.
    @concurrent nonisolated private func bringInBothChats(
        _ local: URL, _ shared: URL, of library: UUID, localRoot: URL
    ) async -> Bool {
        guard fileManager.fileExists(atPath: local.path), fileManager.fileExists(atPath: shared.path),
            !haveTheSameSizeAndDate(local, shared), !fileManager.contentsEqual(atPath: local.path, andPath: shared.path)
        else { return true }
        let id = await UUID.deterministic(from: local.lastPathComponent)
        let list = localRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)
        guard let deleted = try? Self.idsOnThisDevice(at: list) else { return false }
        guard !EvidenceThreadStore.isDeleted(id.uuidString, in: [library], entries: deleted) else { return true }
        let conversation = localRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)/\(id.uuidString).json")
        do {
            for file in [local, shared] {
                let data = try Self.coordinatedReadData(from: file)
                guard let made = try await Self.conversation(id, ofChatFromBefore44: data, in: library) else { continue }
                guard let copy = ConversationJoin.Copy(made) else { return false }
                try Self.coordinatedMergeData(at: conversation) { existing in
                    existing.flatMap(ConversationJoin.Copy.init).map { ConversationJoin.joined($0, copy).data } ?? copy.data
                }
            }
            return true
        } catch {
            Log.warning(
                "[WorkspaceSync] A chat from before 4.4 is left as it is on both sides: \(error.localizedDescription)",
                category: .ingestion)
            return false
        }
    }

    /// Nil for a chat with no messages.
    private static func conversation(_ id: UUID, ofChatFromBefore44 data: Data, in library: UUID) throws -> Data? {
        let messages = try JSONDecoder().decode([ChatMessage].self, from: data).map { $0.sanitizedForPersistence() }
        guard let first = messages.first, let last = messages.last else { return nil }
        let question = messages.first { $0.role == .user }?.content ?? "New Thread"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(
            EvidenceThread(
                id: id, containerId: library,
                title: String(question.prefix(50)).trimmingCharacters(in: .whitespacesAndNewlines),
                createdAt: first.timestamp, updatedAt: last.timestamp, messages: messages))
    }

    /// The files of chats from before 4.4 and two files made from them. The copy changed last goes to both sides, as in
    /// every version. What both copies of a chat say is in its conversation by then (`bringInBothChats`).
    @concurrent nonisolated private func synchronizeChatFile(_ local: URL, with shared: URL) async throws {
        guard
            let newest = [local, shared].filter({ fileManager.fileExists(atPath: $0.path) })
                .max(by: { modificationDate(for: $0) < modificationDate(for: $1) })
        else { return }
        for target in [shared, local] where target != newest { try await copyItem(at: newest, to: target) }
    }

    @concurrent nonisolated private func synchronizeEvidenceThreads(
        of library: UUID,
        localRoot: URL,
        sharedRoot: URL,
        localOnlyLibraries: Set<UUID>,
        deletedOnlyHere: Set<String>,
        mirrored: MirroredItems
    ) async throws {
        let localThreadDir = localRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)
        let sharedThreadDir = sharedRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)

        var allThreadFilenames: Set<String> = []
        for dir in [localThreadDir, sharedThreadDir] {
            if let files = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                for fileURL in files where fileURL.pathExtension == "json" {
                    allThreadFilenames.insert(fileURL.lastPathComponent)
                }
            }
        }

        guard !allThreadFilenames.isEmpty else {
            return
        }

        // Conversations deleted on any device (`deleted_threads.json`, written by
        // `EvidenceThreadStore.deleteThread`, 5.7) are removed on both sides and never copied back:
        // without this list a conversation deleted here came back from iCloud on the next pass.
        let deletedThreads = Self.mergeDeletedThreads(
            localRoot: localRoot, sharedRoot: sharedRoot, localOnly: localOnlyLibraries, deletedOnlyHere: deletedOnlyHere)

        try? ensureDirectory(localThreadDir)
        try? ensureDirectory(sharedThreadDir)

        // A conversation iCloud has not finished downloading is joined at a later pass. Written over unread, it lost what
        // the other device added.
        let differing = allThreadFilenames.sorted().compactMap { filename -> URL? in
            let shared = sharedThreadDir.appendingPathComponent(filename)
            guard ubiquitousItemExists(at: shared),
                !haveTheSameSizeAndDate(localThreadDir.appendingPathComponent(filename), shared)
            else { return nil }
            return shared
        }
        let stillDownloading = Set(
            await ensureItemsAvailableLocally(differing, timeout: 5).map(\.lastPathComponent))

        for filename in allThreadFilenames where !stillDownloading.contains(filename) {
            let localTargetURL = localThreadDir.appendingPathComponent(filename)
            let sharedTargetURL = sharedThreadDir.appendingPathComponent(filename)

            let threadName = (filename as NSString).deletingPathExtension
            // Deleted here while the library was Local Only, which syncs again: iCloud's copy is the other devices'.
            if EvidenceThreadStore.isDeleted(threadName, in: [library], entries: deletedOnlyHere) { continue }
            if EvidenceThreadStore.isDeleted(threadName, in: [library], entries: deletedThreads) {
                // 5.9 doesn't know an entry that names the library, and puts its copy back whenever iCloud's is gone. So
                // iCloud's is removed for such an entry once, and stays hidden here if it returns (2026-12-24).
                let entry = "\(library.uuidString)/\(threadName)"
                let removedBefore = defaults.stringArray(forKey: Self.conversationsRemovedOnceDefaultsKey) ?? []
                let leaveICloud = !deletedThreads.contains(threadName) && removedBefore.contains(entry)
                let isInICloud = fileManager.fileExists(atPath: sharedTargetURL.path)
                let isKnown = mirrored.knows(threadName, in: library)
                if isInICloud, !isKnown, !leaveICloud {
                    do {
                        try holdUnknownCopy(
                            at: sharedTargetURL, named: threadName, in: library, mirrored: mirrored, localRoot: localRoot)
                    } catch {
                        Log.warning(
                            "[WorkspaceSync] iCloud's copy of a deleted conversation stays for now: \(error.localizedDescription)",
                            category: .ingestion)
                        continue
                    }
                }
                // Another device's deletion takes what iCloud had of it. A copy this device has more of stays, under a new
                // id. Through 5.9 it was removed on the spot, and nothing said so (found 2026-12-25). So does what another
                // device added to iCloud's copy since this one's last pass, when this one deleted it meanwhile: with
                // iCloud's copy gone, that device's went at its next pass.
                let copies = [localTargetURL] + (isKnown ? [sharedTargetURL] : [])
                if copies.contains(where: { fileManager.fileExists(atPath: $0.path) }) {
                    do {
                        var kept: ICloudLibrary?
                        for copy in copies where fileManager.fileExists(atPath: copy.path) {
                            let new = try keepConversation(
                                at: copy, named: threadName, in: library, deleted: deletedThreads.union(deletedOnlyHere),
                                mirrored: mirrored)
                            guard let new else { continue }
                            Self.noteDeletion(of: copy, named: threadName, in: library, localRoot: localRoot)
                            guard kept == nil else { continue }
                            kept = new
                            passFindings.withLock {
                                if copy == localTargetURL {
                                    $0.keptConversations.append(new)
                                } else {
                                    $0.continuedConversations.append(new)
                                }
                            }
                        }
                        if let kept {
                            Log.info("[WorkspaceSync] Kept a deleted conversation with newer messages, under a new id", category: .ingestion)
                            let name = "\(kept.id.uuidString).json"
                            let (here, there) = (localThreadDir.appendingPathComponent(name), sharedThreadDir.appendingPathComponent(name))
                            if !ubiquitousPlaceholderExists(for: there) {
                                try? await joinConversation(
                                    from: [here, there].filter { fileManager.fileExists(atPath: $0.path) }, local: here, shared: there)
                            }
                        }
                    } catch {
                        // Not readable, or not saved under its new id. It stays as it is, and the next pass tries again.
                        Log.warning(
                            "[WorkspaceSync] A deleted conversation this device holds stays for now: \(error.localizedDescription)",
                            category: .ingestion)
                        continue
                    }
                }
                for url in [localTargetURL] + (leaveICloud ? [] : [sharedTargetURL])
                where fileManager.fileExists(atPath: url.path) {
                    try? Self.coordinatedRemoveItem(at: url)
                }
                // Only once it's gone: a removal that failed is tried again at the next pass.
                if !deletedThreads.contains(threadName), !leaveICloud, isInICloud,
                    !fileManager.fileExists(atPath: sharedTargetURL.path)
                {
                    defaults.set(removedBefore + [entry], forKey: Self.conversationsRemovedOnceDefaultsKey)
                }
                continue
            }

            if mirrored.knows(threadName, in: library), !ubiquitousItemExists(at: sharedTargetURL) {
                passFindings.withLock { _ = $0.putBackInICloud.insert("\(library.uuidString)/\(threadName)") }
            }
            try? await joinConversation(
                from: [localTargetURL, sharedTargetURL].filter { fileManager.fileExists(atPath: $0.path) },
                local: localTargetURL, shared: sharedTargetURL)
        }
    }

    /// Conversations whose copy in iCloud was removed once for an entry that names their library.
    nonisolated static let conversationsRemovedOnceDefaultsKey = "openIntelligence.workspaceSync.conversationsRemovedOnce"

    /// The ids in `deleted_threads.json` on both sides, written back to a side that lacks some (5.7), and the ones that
    /// count for the libraries that sync.
    ///
    /// A side that holds the conversation in a library that is Local Only here isn't told (5.9.1). The list is one for
    /// every library, so a conversation deleted on another device hid this device's own copy of it, and one deleted here
    /// went from the devices that still sync its library.
    nonisolated static func mergeDeletedThreads(
        localRoot: URL, sharedRoot: URL, localOnly: Set<UUID> = [], deletedOnlyHere: Set<String> = []
    ) -> Set<String> {
        let localURL = localRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)
        let sharedURL = sharedRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)
        let localRead = try? idsOnThisDevice(at: localURL)
        let sharedRead = try? idsInICloud(at: sharedURL)
        let local = localRead ?? []
        let shared = sharedRead ?? []
        func isHeld(_ entry: String, in root: URL) -> Bool {
            let name = "\(entry.split(separator: "/").last ?? "").json"
            return localOnly.contains { library in
                let folder = root.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)
                return [name, ".\(name).icloud"].contains {
                    FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
                }
            }
        }
        let sent = local.subtracting(deletedOnlyHere)
        let localAfter = local.union(shared.subtracting(local).filter { !isHeld($0, in: localRoot) })
        let sharedAfter = shared.union(sent.subtracting(shared).filter { !isHeld($0, in: sharedRoot) })
        // A list that couldn't be read isn't an empty one, and is left as it is.
        if localRead != nil, localAfter != local { try? changeIds(at: localURL, inICloud: false) { $0.formUnion(localAfter) } }
        if sharedRead != nil, sharedAfter != shared { try? changeIds(at: sharedURL, inICloud: true) { $0.formUnion(sharedAfter) } }
        return sent.union(shared)
    }

    nonisolated func vectorStoreBaseURL(for containerId: UUID, in root: URL) -> URL {
        root.appendingPathComponent("vector_database_\(containerId.uuidString).json")
    }

    nonisolated func vectorStoreArtifactURLs(for containerId: UUID, in root: URL) -> [URL] {
        BNNSVectorDatabase.binaryFileURLs(from: vectorStoreBaseURL(for: containerId, in: root))
    }

    /// True when a vector store exists at `root`, including one that lives in
    /// iCloud but has not been downloaded to this device yet.
    nonisolated func vectorStoreExists(for containerId: UUID, in root: URL) -> Bool {
        vectorStoreArtifactURLs(for: containerId, in: root)
            .contains { ubiquitousItemExists(at: $0) }
    }

    /// True when a vector store exists but its bytes are not on this device, so
    /// reading it would report zero chunks for a library that is not empty.
    nonisolated private func vectorStoreIsUnmaterialized(for containerId: UUID, in root: URL) -> Bool {
        vectorStoreArtifactURLs(for: containerId, in: root)
            .contains { ubiquitousPlaceholderExists(for: $0) }
    }

    /// Deletes a container's vector store from one root.
    ///
    /// `reason` is not optional on purpose. Every non-destructive operation in
    /// this file logs and, until 2026-08-24, this one did not, so a device
    /// capture of a real vector-store loss contained no evidence of the loss.
    /// That silence is what made the same defect read as a phantom across three
    /// sessions. A deletion that leaves no trace is not cheaper than one that
    /// does; it is only harder to find.
    /// A cheap stand-in for "these stores have not changed since we last looked".
    ///
    /// Size and modification date of every artifact in both roots, plus the document set and
    /// the source-container set, because a change in either of those changes what the merge
    /// would produce even when no file has moved. Returns `nil` if any attribute cannot be
    /// read — an iCloud placeholder, a file mid-write — so an unreadable state can never be
    /// mistaken for an unchanged one.
    nonisolated private func vectorStoreSignature(
        for containerId: UUID,
        localRoot: URL,
        sharedRoot: URL,
        allowedDocumentIds: Set<UUID>,
        documentAliases: [UUID: UUID]
    ) -> String? {
        var parts: [String] = []

        for root in [localRoot, sharedRoot] {
            for url in vectorStoreArtifactURLs(for: containerId, in: root) {
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
                    // Absent is a legitimate, stable state and is recorded as such; only an
                    // unreadable one is disqualifying, and that is handled by the return below.
                    parts.append("\(url.lastPathComponent):absent")
                    continue
                }
                let size = (attributes[.size] as? NSNumber)?.int64Value
                let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970
                guard let size, let modified else { return nil }
                parts.append("\(url.lastPathComponent):\(size):\(modified)")
            }
        }

        parts.append("docs:" + allowedDocumentIds.map(\.uuidString).sorted().joined(separator: ","))
        // As 5.9 wrote them, when a merge could have several sources and a choice of side. A signature 5.9 saved still
        // counts, so the first pass after the update doesn't read every store again.
        parts.append("sources:" + containerId.uuidString)
        parts.append("aliases:" + documentAliases
            .map { "\($0.key.uuidString)>\($0.value.uuidString)" }
            .sorted()
            .joined(separator: ","))
        parts.append("strategy:mergeLibraries")
        return parts.joined(separator: "|")
    }

    nonisolated func removeVectorStoreArtifacts(for containerId: UUID, in root: URL, reason: String) {
        var removed = 0
        for url in vectorStoreArtifactURLs(for: containerId, in: root) {
            guard ubiquitousItemExists(at: url) else { continue }
            do {
                try Self.coordinatedRemoveItem(at: url)
                removed += 1
            } catch {
                Log.error(
                    "[WorkspaceSync] Failed to remove vector artifact \(url.lastPathComponent) for container \(containerId): \(error.localizedDescription)",
                    category: .ingestion
                )
            }
        }
        guard removed > 0 else { return }
        Log.info(
            "[WorkspaceSync] Deleted vector store for container \(containerId) (\(removed) artifact(s), root \(root.lastPathComponent)): \(reason).",
            category: .ingestion
        )
    }

    nonisolated func repairWorkspaceMetadataIfNeeded(
        at root: URL,
        containers: [KnowledgeContainer],
        documents: [Document],
        ingestionQueue: PersistedIngestionQueueStateRecord?
    ) throws -> (containers: [KnowledgeContainer], documents: [Document]) {
        let mergeResult = mergeContainers(shared: containers, local: [])
        let repairedDocuments = deduplicatedDocuments(
            applyingContainerAliases(to: documents, aliases: mergeResult.sourceToCanonical), in: root
        )
        let repairedQueue = applyingContainerAliases(to: ingestionQueue, aliases: mergeResult.sourceToCanonical)

        let didRepairContainers = mergeResult.containers != containers
        let didRepairDocuments = !jsonEncodedValuesMatch(repairedDocuments, documents)
        let didRepairQueue = !jsonEncodedValuesMatch(repairedQueue, ingestionQueue)

        // Each list only while it still says what was read: another device can have added to it since.
        if didRepairContainers {
            let url = root.appendingPathComponent("containers.json")
            let repaired = try Self.sortedJSON(mergeResult.containers)
            try Self.coordinatedMergeData(at: url) { existing in
                guard let existing else { throw CocoaError(.fileNoSuchFile) }
                let now = try? UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: existing, of: url)
                return jsonEncodedValuesMatch(now, containers) ? repaired : existing
            }
        }

        if didRepairDocuments {
            let url = root.appendingPathComponent("documents_metadata.json")
            let repaired = try Self.sortedJSON(repairedDocuments)
            try Self.coordinatedMergeData(at: url) { existing in
                guard let existing else { throw CocoaError(.fileNoSuchFile) }
                let now = try? UnreadableList.sharedEntries(ofList: [Document].self, in: existing, of: url)
                return jsonEncodedValuesMatch(now, documents) ? repaired : existing
            }
        }

        if didRepairQueue, let repairedQueue {
            let repaired = try Self.sortedJSON(repairedQueue)
            try Self.coordinatedMergeData(at: root.appendingPathComponent("ingestion_queue.json")) { existing in
                guard let existing else { throw CocoaError(.fileNoSuchFile) }
                let now = try? JSONDecoder().decode(PersistedIngestionQueueStateRecord.self, from: existing)
                return jsonEncodedValuesMatch(now, ingestionQueue) ? repaired : existing
            }
        }

        return (mergeResult.containers, repairedDocuments)
    }

}
