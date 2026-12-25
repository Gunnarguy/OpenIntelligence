//
//  RAGService+IndexHealth.swift
//  OpenIntelligence
//
//  Part of RAGService, moved from RAGService+Import.swift on 2026-11-07 (5.8 split); only access keywords changed.
//

import Combine
import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    // For `NSApplication.isActive`, the AppKit equivalent of the foreground check that gates
    // Private Cloud Compute. Without it the macOS branch had no foreground check at all.
    import AppKit
#endif

#if canImport(FoundationModels)
    import FoundationModels
#endif

extension RAGService {
    /// The embedding service a library's fingerprint describes: the same one
    /// `resolveEmbeddingContext` embeds and compares with.
    private func fingerprintService(for container: KnowledgeContainer) -> EmbeddingService {
        if embeddingServiceWasInjected, embeddingService.outputDimension == container.embeddingDim {
            return embeddingService
        }
        return EmbeddingService.forProvider(
            id: container.embeddingProviderId,
            targetDimension: container.embeddingDim,
            allowFallback: true
        )
    }

    @MainActor
    /// Records the fingerprint of the pipeline that just wrote a container's vectors.
    ///
    /// Call only when the vector store was empty immediately before the write, so every vector in
    /// it demonstrably came from the current pipeline. Never overwrites an existing fingerprint: a
    /// store that already held vectors may hold two populations, and that is exactly the case the
    /// staleness check exists to flag.
    func stampEmbeddingFingerprintIfAbsent(for containerId: UUID) {
        guard var container = containerService.containers.first(where: { $0.id == containerId }),
            container.embeddingFingerprint == nil
        else { return }

        // The fingerprint has to describe the service this library embeds with, the one
        // `resolveEmbeddingContext` builds from the library's own provider. Through 5.5 this read
        // the app's default service, which is Core ML, so a library on Core AI was recorded under
        // the Core ML identity and its first question found a different live fingerprint. On the
        // owner's iPhone on 2026-10-07 the two values in the log (69f06c6c23035978 recorded,
        // 3236a5aa2cfabb78 live) are exactly the Core ML and the Core AI fingerprints.
        let service = fingerprintService(for: container)
        container.embeddingFingerprint = EmbeddingFingerprint.compute(
            providerId: service.actualProviderId,
            dimension: service.outputDimension,
            maxSequenceLength: service.maxSafeTokens,
            poolingRecipe: service.poolingRecipe,
            modelRevision: service.modelRevision,
            chunkerRecipe: EmbeddingFingerprint.chunkerRecipe(for: container.chunkingDirective)
        )
        containerService.updateContainer(container)
        Log.info(
            "[RAGService] Recorded embedding fingerprint for newly built container \(containerId); "
                + "its vectors were written by the current pipeline.",
            category: .embedding
        )
    }

    /// Why a rebuild has nothing to do. The three cases were reported identically, and that
    /// is the defect this row is named for.
    enum RebuildSelection: Equatable {
        /// There is work to do.
        case rebuild(count: Int)
        /// The library genuinely holds no documents. A real no-op.
        case libraryEmpty
        /// The library HAS documents and every one was excluded by an in-flight ingestion
        /// item. Returning normally here told the caller the repair succeeded, so it logged
        /// success, took the rebuild banner down having rebuilt nothing, and the next health
        /// check re-flagged the library. That cycle does not terminate, and deleting the
        /// library was the only way out of it.
        case blockedByQueue(blocked: Int)
    }

    /// URLs an in-flight ingestion is already working on, which a rebuild must not duplicate.
    ///
    /// `isTerminal` is the whole correctness of this. Built from every item regardless of
    /// stage, a finished `.complete` entry vetoed its own document forever — and because
    /// `pruneCompletedIngestionItems` bails whenever any item is non-terminal, one stuck
    /// `.paused` entry pinned every completed entry in the array, each of which then blocked
    /// its own document's repair.
    nonisolated static func blockingIngestionURLs(in items: [IngestionItem]) -> Set<URL> {
        Set(items.filter { !$0.stage.isTerminal }.map(\.url))
    }

    /// The documents a rebuild of `targetContainerId` should re-embed.
    ///
    /// Extracted as `nonisolated static` because it is the only part of the blocked-rebuild
    /// defect provable without hardware. Everything else about that failure needs a device
    /// with a stuck ingestion queue; this is pure selection over values.
    nonisolated static func documentsEligibleForRebuild(
        in documents: [Document],
        targetContainerId: UUID,
        blockingURLs: Set<URL>,
        fallbackContainerId: UUID?
    ) -> [Document] {
        documents.filter { document in
            // Prevent duplicate extraction pipelines if the item is already queued or paused.
            if blockingURLs.contains(document.fileURL) { return false }
            if let docContainer = document.containerId {
                return docContainer == targetContainerId
            } else if let fallbackId = fallbackContainerId {
                return fallbackId == targetContainerId
            }
            return false
        }
    }

    /// Classifies an empty rebuild, so a vetoed one is never mistaken for a completed one.
    nonisolated static func classifyRebuild(
        eligible: [Document],
        documentsInLibrary: Int
    ) -> RebuildSelection {
        if !eligible.isEmpty { return .rebuild(count: eligible.count) }
        return documentsInLibrary > 0 ? .blockedByQueue(blocked: documentsInLibrary) : .libraryEmpty
    }

    func localIndexSyncFingerprint(for documents: [Document]) -> String {
        documents
            .sorted { $0.id.uuidString < $1.id.uuidString }
            .map(Self.localIndexSyncEntry)
            .joined(separator: ";")
    }

    /// One document's part of `localIndexSyncFingerprint`.
    nonisolated static func localIndexSyncEntry(for document: Document) -> String {
        let containerComponent = document.containerId?.uuidString ?? "none"
        let pathComponent = document.storageRelativePath ?? document.filename
        let hashComponent = document.fileHash ?? "nohash"
        let addedAtComponent = String(format: "%.0f", document.addedAt.timeIntervalSince1970)
        return
            "\(document.id.uuidString)|\(containerComponent)|\(document.totalChunks)|\(pathComponent)|\(hashComponent)|\(addedAtComponent)"
    }

    /// What the keyword index still has to take in after the list changed on another device: the ids of the documents
    /// that came or changed, and `keywordLeftovers` while the rows of documents no longer listed are to be removed.
    /// Kept on the device, so a pass cut short goes on where it stopped (2026-12-24).
    @MainActor static var keywordIndexOwed: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "keywordIndexOwed") ?? []) }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: "keywordIndexOwed")
            } else {
                UserDefaults.standard.set(newValue.sorted(), forKey: "keywordIndexOwed")
            }
        }
    }
    nonisolated static let keywordLeftovers = "leftovers"
    /// Documents whose rows could not be written this launch (a full disk). The next launch tries them again.
    @MainActor static var keywordWritesFailed: Set<String> = []
    /// Documents with no passages in their library's store when a pass looked, by library, with the files the store was
    /// read from then. They stay owed, and no pass looks again until those files change or the app is opened again.
    @MainActor static var keywordPassagesMissing: [UUID: (files: [String: String]?, documents: Set<String>)] = [:]

    /// Notes what `documents` changes for the keyword index and says whether a pass has something to do. Through 5.9 one
    /// document from another device had every document of every library written again (2026-12-24).
    @MainActor
    func keywordIndexIsOwed(for documents: [Document]) -> Bool {
        let fingerprint = localIndexSyncFingerprint(for: documents)
        if fingerprint != lastLocalIndexSyncFingerprint {
            Self.keywordIndexOwed.formUnion(
                Self.documentsChanged(in: documents, since: lastLocalIndexSyncFingerprint).map(\.uuidString)
                    + [Self.keywordLeftovers])
            lastLocalIndexSyncFingerprint = fingerprint
        }
        return Self.keywordIndexOwed.contains(Self.keywordLeftovers) || !keywordRowsToWrite(for: documents).isEmpty
    }

    /// The owed documents a pass can write now. The others wait: their import hasn't ended, their library isn't on this
    /// device yet, or their passages aren't (`keywordPassagesMissing`).
    @MainActor
    func keywordRowsToWrite(for documents: [Document]) -> Set<String> {
        let owed = Self.keywordIndexOwed.subtracting(Self.keywordWritesFailed)
        guard !owed.isEmpty else { return [] }
        let libraries = containerService.containers.map(\.id)
        let listed = Set(libraries)
        let unchanged = Self.keywordPassagesMissing.filter { library, missing in
            let files =
                vectorRouter.hasStore(for: library)
                ? vectorRouter.filesLastRead(for: library) : VectorStoreRouter.diskSignature(for: library)
            return files == missing.files
        }
        return Set(
            documents.compactMap { document -> String? in
                let id = document.id.uuidString
                guard owed.contains(id), let library = document.containerId ?? libraries.first, listed.contains(library)
                else { return nil }
                return unchanged[library]?.documents.contains(id) == true ? nil : id
            })
    }

    /// Notes that a library's store, as read from `files`, holds no passages of these documents.
    @MainActor
    private static func waitForPassages(of documents: [UUID], in library: UUID, files: [String: String]?) {
        guard !documents.isEmpty else { return }
        let before = keywordPassagesMissing[library].flatMap { $0.files == files ? $0.documents : nil } ?? []
        keywordPassagesMissing[library] = (files: files, documents: before.union(documents.map(\.uuidString)))
    }

    /// The documents whose entry is not in an earlier `localIndexSyncFingerprint`: every one when there is none.
    nonisolated static func documentsChanged(in documents: [Document], since fingerprint: String?) -> Set<UUID> {
        guard let fingerprint else { return Set(documents.map(\.id)) }
        let before = Set(fingerprint.split(separator: ";"))
        return Set(
            documents.filter { document in
                let entry = localIndexSyncEntry(for: document)
                // A file's name can hold the separator.
                return !before.contains(entry[...]) && !(entry.contains(";") && fingerprint.contains(entry))
            }.map(\.id))
    }

    /// Has the next pass write a document's rows, for an import or a rebuild that could not.
    @MainActor
    static func oweKeywordRows(of documentId: UUID) {
        keywordIndexOwed.insert(documentId.uuidString)
    }

    /// Whether this launch has looked for keyword text that 5.9 or an earlier version stored.
    @MainActor private static var keywordTextLookedAt = false

    /// Has the keyword index take in Chinese, Japanese and Thai text again, letter by letter, where 5.9 or an earlier version
    /// stored it (`SQLiteFullTextService.splitStoredText`). For every library at once, beside whatever else runs, and
    /// one time a launch: a pass that was cut short goes on at the next.
    @MainActor
    private func splitStoredKeywordText() {
        guard !Self.keywordTextLookedAt else { return }
        Self.keywordTextLookedAt = true
        Task.detached(priority: .utility) { await SQLiteFullTextService.shared.splitStoredText() }
    }

    /// Takes out the passages of documents that were deleted while the search index could not be read
    /// (`passagesOwedRemoval`). They stay owed until it is done.
    ///
    /// Files that still can't be read go whole once their library has no documents left. Files a Rebuild moved aside go
    /// once every document of the library has all of its passages in the new ones, so nothing that is only there is lost.
    @MainActor
    func removeOwedPassages(in libraryId: UUID) async {
        guard let owed = Self.passagesOwedRemoval[libraryId], hasLoadedDocumentsFromDisk else { return }
        guard let library = containerService.containers.first(where: { $0.id == libraryId }) else {
            // The library was deleted too, and nothing uses its files.
            guard ContainerService.deletedContainerIds().contains(libraryId) else { return }
            vectorRouter.invalidateAndClearStorage(containerId: libraryId)
            VectorStoreRouter.removeFilesSetAside(for: libraryId)
            if VectorStoreRouter.diskSignature(for: libraryId).isEmpty, !VectorStoreRouter.hasFilesSetAside(for: libraryId) {
                Self.passagesOwedRemoval[libraryId] = nil
            }
            return
        }
        // One that is listed again came back from another device, with passages of its own.
        let deleted = owed.subtracting(documentsForContainer(libraryId).map(\.id))
        let store = vectorRouter.db(for: library)
        do {
            do {
                for document in deleted { try await store.deleteChunks(forDocument: document) }
            } catch VectorDatabaseError.filesUnreadable where holdsNothingToKeep(libraryId) {
                try await store.clear()
                guard VectorStoreRouter.diskSignature(for: libraryId).isEmpty else { return }
            }
            if VectorStoreRouter.hasFilesSetAside(for: libraryId) {
                var passages: [UUID: Int] = [:]
                for record in try await store.passageRecords() where !record.abstractionLevel.isSummary {
                    passages[record.documentId, default: 0] += 1
                }
                guard listsAllItHolds(libraryId),
                    Self.documentsShortOfPassages(
                        documentsForContainer(libraryId), passagesByDocument: passages, readInFull: Self.passagesReadInFull
                    ).isEmpty
                else { return }
                VectorStoreRouter.removeFilesSetAside(for: libraryId)
                guard !VectorStoreRouter.hasFilesSetAside(for: libraryId) else { return }
            }
        } catch {
            Log.warning(
                "[RAGService] Library \(libraryId): the passages of \(deleted.count) deleted document(s) still wait for its search index: \(error.localizedDescription)",
                category: .vectorDB)
            return
        }
        Self.passagesOwedRemoval[libraryId]?.subtract(owed)
        Log.info("[RAGService] Library \(libraryId): removed what was left of \(deleted.count) deleted document(s)", category: .vectorDB)
    }

    /// Whether a library lists no document and holds nothing for one that isn't listed.
    @MainActor
    private func holdsNothingToKeep(_ libraryId: UUID) -> Bool {
        documentsForContainer(libraryId).isEmpty && listsAllItHolds(libraryId)
    }

    /// Whether every document a library's files can hold something of is listed: none can come back with Undo, no import is
    /// under way or stopped part-way, and the list itself could be read.
    @MainActor
    private func listsAllItHolds(_ libraryId: UUID) -> Bool {
        !mayBeUndone(in: libraryId) && !isStoringUnlistedPassages && !UnreadableList.isKept(documentsStorageURL)
            && documentProcessor.unfinishedImportDocumentIds().isEmpty
    }

    /// Whether a deletion in a library is still in its undo seconds.
    @MainActor
    private func mayBeUndone(in libraryId: UUID) -> Bool {
        let firstLibrary = containerService.containers.first?.id
        return pendingRemovals.contains { $0.documents.contains { ($0.containerId ?? firstLibrary) == libraryId } }
    }

    /// Since when a library's files can't be read, until they can.
    @MainActor private static var unreadableSince: [UUID: Date] = [:]

    /// Whether a library's files could not be read twice, a minute apart. A single failure can be a moment's (no memory to
    /// map them), and is asked about once more. A library with documents is then offered a rebuild, which moves the files
    /// aside. Nothing is rebuilt without the person.
    @MainActor
    private func isStillUnreadable(_ containerId: UUID, after error: Error) -> Bool {
        guard case VectorDatabaseError.filesUnreadable = error else { return false }
        guard let since = Self.unreadableSince[containerId] else {
            Self.unreadableSince[containerId] = Date()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.secondReadPause)
                await self?.evaluateSemanticIndexHealth(for: containerId)
            }
            return false
        }
        return Date().timeIntervalSince(since) > Double(Self.secondReadPause.components.seconds) * 0.8
    }

    /// Moves files that can't be read out of the way of a library with no document in it. Nothing is written over them, so
    /// each import into it would fail, and there is no document to offer a rebuild for (5.9.1).
    @MainActor
    private func makeWayForImports(into containerId: UUID) async {
        guard hasLoadedDocumentsFromDisk, holdsNothingToKeep(containerId),
            let library = containerService.containers.first(where: { $0.id == containerId }),
            let store = vectorRouter.db(for: library) as? BNNSVectorDatabase
        else {
            Self.unreadableSince[containerId] = nil
            return
        }
        do {
            _ = try await store.count()
        } catch {
            guard isStillUnreadable(containerId, after: error), holdsNothingToKeep(containerId) else { return }
            do {
                if try await store.setAsideUnreadableFiles() { Self.oweRemovalOfFilesSetAside(in: containerId) }
            } catch {
                Log.warning(
                    "[RAGService] Library \(containerId) has no documents, and its unreadable files could not be moved: \(error.localizedDescription)",
                    category: .vectorDB)
                return
            }
        }
        Self.unreadableSince[containerId] = nil
    }

    /// The time between the two reads. A test shortens it.
    @MainActor static var secondReadPause: Duration = .seconds(60)

    /// Decide whether a library can answer semantically, and surface it if not.
    ///
    /// A library holding documents whose vector store has no chunks cannot do
    /// semantic retrieval at all. Keyword search still works, so the failure is
    /// invisible: the library lists its documents and the app answers "I couldn't
    /// find information about that in your documents" for topics the document
    /// plainly covers.
    ///
    /// This runs on container switch because that is where the truth is cheaply
    /// available and where the user is about to ask something. The previous
    /// surfacing hung off `enqueueSelfHealingRebuild`, which is only reached when
    /// ingestion-time detection fires — so a library that arrived in this state by
    /// any other route stayed silent. Device evidence 2026-08-03: Library 3 sat
    /// with 239 chunks in FTS5 and no vector store across an entire session, and
    /// `enqueueSelfHealingRebuild` was never called once.
    @MainActor
    func evaluateSemanticIndexHealth(for containerId: UUID) async {
        splitStoredKeywordText()
        for library in Self.passagesOwedRemoval.keys { await removeOwedPassages(in: library) }
        let documentCount = documentsForContainer(containerId).count
        guard documentCount > 0 else {
            librariesNeedingIndexRebuild.remove(containerId)
            await makeWayForImports(into: containerId)
            return
        }
        // Before anything is marked as tried this launch, or a repair refused now would wait for the next launch. Asked
        // again before each repair below, since the import can start there while this reads the store.
        guard !waitsForAnotherDevicesImport(into: containerId) else { return }

        guard let container = containerService.containers.first(where: { $0.id == containerId }) else {
            return
        }

        // A library whose vectors an older embedding model wrote is cleared and rebuilt by `resolveEmbeddingContext`
        // (5.8, MiniLM-L6-v2 to Granite). Ask here, at launch and on a library switch, so the rebuild starts when the
        // person opens the library rather than inside their first question. Measured on the owner's iPhone on
        // 2026-11-12: after the update the main library was opened and not rebuilt, because nothing had searched it.
        if EmbeddingModelRecord.modelChanged(for: containerId, live: EmbeddingService.sharedCoreMLProvider.modelRevision)
            || container.embeddingProviderId == EmbeddingProviderDefaults.coreAI
        {
            _ = await resolveEmbeddingContext(preferredContainerId: containerId)
            // Its rebuild is queued; the empty store below is that rebuild's doing, not a second fault to heal.
            if pendingReembedContainerIds.contains(containerId) || isProcessing { return }
        }
        // The same for a rebuild that has left the queue: what is missing below is what it has yet to write.
        guard !Self.isBeingRebuilt(containerId) else { return }

        // Read the store rather than the container's cached `totalChunks`. The
        // cached figure is what said 420 while the vector store held none — it
        // counts what was ingested, not what is searchable.
        //
        // A read failure is treated as "not proven missing", the same rule the
        // ingestion check uses. Claiming a library is broken because a read threw
        // would be the third variant today of trusting a failed read as evidence.
        let indexedChunkCount: Int
        do {
            indexedChunkCount = try await vectorRouter.db(for: container).count()
        } catch {
            Log.warning(
                "[RAGService] Could not read the vector store for library \(containerId) while checking index health: \(error.localizedDescription)",
                category: .vectorDB
            )
            if isStillUnreadable(containerId, after: error) { librariesNeedingIndexRebuild.insert(containerId) }
            return
        }
        Self.unreadableSince[containerId] = nil

        if indexedChunkCount == 0 {
            guard !waitsForAnotherDevicesImport(into: containerId) else { return }
            VerificationJournal.record(
                "index.health", .failed,
                ["library": VerificationJournal.anon(containerId), "result": "emptyStore",
                    "documents": "\(documentCount)", "passages": "0"])
            if !librariesNeedingIndexRebuild.contains(containerId) {
                Log.warning(
                    "[RAGService] Library \(containerId) holds \(documentCount) document(s) but its vector store has 0 chunks. Semantic retrieval cannot work here; repairing.",
                    category: .vectorDB
                )
                librariesNeedingIndexRebuild.insert(containerId)
            }

            // Repair it, do not merely flag it.
            //
            // This branch used to insert into `librariesNeedingIndexRebuild` and stop. That set has
            // exactly one reader in the whole app — the banner in `DocumentLibraryView` — so a
            // library detected as broken while the user was in Chat stayed broken until they
            // happened to visit the Documents tab and notice a banner. Observed on device
            // 2026-08-20: the detector logged this line, the query returned
            // `Fused 0 results into 0 unique chunks`, and no self-healing line appears anywhere in
            // the capture, because nothing enqueued one. The owner reported no banner and no repair.
            //
            // `enqueueSelfHealingRebuild` is the right call to make unconditionally here: it is
            // idempotent (guards on suppression, on `pendingSelfHealingContainerIds`, on an
            // already-queued ingestion item, and on a running task), and when self-healing is
            // suppressed by an earlier user dismissal it re-publishes the flag rather than
            // repairing — which is exactly the intended behaviour for a user who said no.
            //
            // Called on every evaluation rather than only on the first flag, because a library
            // already flagged in a previous session would otherwise return early forever and never
            // attempt the repair at all.
            enqueueSelfHealingRebuild(for: containerId)
        } else {
            await checkVectorsAndDocuments(of: container, passageCount: indexedChunkCount)
        }
    }

    /// The two ways a library whose store holds passages still can't be searched by meaning (5.7).
    ///
    /// Its vectors are empty: a model that returned zeros for every passage built a library that
    /// read as healthy (row "A library is built from all-zero vectors when the embedding model
    /// fails"; seen in the iOS 27 Simulator on 2026-10-08, 127 of 127 vectors zero). A sample of the
    /// vectors decides it; a real vector is never all zeros.
    ///
    /// A listed document has no passages: the owner's backup of 2026-09-10 held a document of 455
    /// passages with none in the store and none in the keyword index, so it could not be found at
    /// all, and this check looked only at whether the whole store was empty. A document whose import
    /// hasn't finished is skipped, since an import saves its passages before its record only for
    /// small files.
    ///
    /// Either one starts the same repair as an empty store, limited to the documents that need it,
    /// once a launch; a repair that didn't take leaves the rebuild banner up.
    @MainActor
    private func checkVectorsAndDocuments(of container: KnowledgeContainer, passageCount: Int) async {
        let containerId = container.id
        let db = vectorRouter.db(for: container)
        // Each step's time (5.8): an 8-second launch freeze on the owner's iPhone on 2026-11-13 ended as this check
        // reported, and the trace could not say which step held the main thread.
        let started = Date()

        let sample = await db.getEmbeddings(forIndices: Self.sampleIndices(count: passageCount))
        let sampleMs = Int(Date().timeIntervalSince(started) * 1000)
        if Self.vectorsLookEmpty(sample) {
            guard !waitsForAnotherDevicesImport(into: containerId) else { return }
            Log.warning(
                "[RAGService] Library \(containerId): \(EmbeddingVectorCheck.unusableCount(sample)) of \(sample.count) "
                    + "sampled vectors are empty, so it can't be searched by meaning; re-embedding it.",
                category: .ingestion)
            VerificationJournal.record(
                "index.health", .failed,
                ["library": VerificationJournal.anon(containerId), "result": "emptyVectors",
                    "passages": "\(passageCount)"])
            librariesNeedingIndexRebuild.insert(containerId)
            let key = "vectors:\(containerId.uuidString)"
            if !indexRepairsTriedThisLaunch.contains(key) {
                indexRepairsTriedThisLaunch.insert(key)
                enqueueSelfHealingRebuild(for: containerId)
            }
            return
        }

        let records: [PassageRecord]
        let recordsStarted = Date()
        do {
            records = try await db.passageRecords()
        } catch {
            // Not proven missing, the same rule as the count above.
            settleRebuildBanner(for: containerId)
            return
        }
        if await storedVectorsAreAnotherModels(in: container, db: db, records: records) {
            return
        }
        var passagesByDocument: [UUID: Int] = [:]
        var ownPassages: [UUID: Int] = [:]
        for record in records {
            passagesByDocument[record.documentId, default: 0] += 1
            if !record.abstractionLevel.isSummary { ownPassages[record.documentId, default: 0] += 1 }
        }
        let eligible = Self.documentsEligibleForRebuild(
            in: documents,
            targetContainerId: containerId,
            blockingURLs: Self.blockingIngestionURLs(in: ingestionItems),
            fallbackContainerId: containerService.containers.first?.id)
        let recordsMs = Int(Date().timeIntervalSince(recordsStarted) * 1000)
        // One with some of its passages is repaired the same way while its file is here (5.9.1). Nothing said that the
        // rest were missing once its row had left the queue.
        let short = Self.documentsShortOfPassages(
            eligible, passagesByDocument: ownPassages, readInFull: Self.passagesReadInFull)
        let withNone = Set(Self.documentsMissingPassages(eligible, passagesByDocument: passagesByDocument).map(\.id))
        let missing = eligible.filter { document in
            withNone.contains(document.id)
                || short.contains { $0.id == document.id } && FileManager.default.fileExists(atPath: document.fileURL.path)
                    && !Self.fileCouldNotBeRead(of: document)
        }
        VerificationJournal.record(
            "index.health", missing.isEmpty ? .ok : .failed,
            durationMs: Date().timeIntervalSince(started) * 1000,
            ["library": VerificationJournal.anon(containerId), "result": missing.isEmpty ? "healthy" : "missingPassages",
                "documents": "\(eligible.count)", "passages": "\(passageCount)", "missing": "\(missing.count)",
                "short": "\(short.count)",
                "sampleMs": "\(sampleMs)", "recordsMs": "\(recordsMs)"])
        guard !missing.isEmpty else {
            settleRebuildBanner(for: containerId)
            return
        }
        guard !waitsForAnotherDevicesImport(into: containerId) else { return }
        Log.warning(
            "[RAGService] Library \(containerId): \(missing.count) document(s) are missing all or some of their passages, "
                + "so search can't find those: \(missing.map(\.filename).joined(separator: ", ")). Rebuilding the documents.",
            category: .ingestion)
        librariesNeedingIndexRebuild.insert(containerId)
        let untried = missing.filter { !indexRepairsTriedThisLaunch.contains("document:\($0.id.uuidString)") }
        guard !untried.isEmpty else { return }
        for document in untried {
            indexRepairsTriedThisLaunch.insert("document:\(document.id.uuidString)")
        }
        enqueueSelfHealingRebuild(for: containerId, onlyDocuments: Set(untried.map(\.id)))
    }

    /// Whether a library's stored vectors came from another embedding model than the live one, measured on one
    /// passage of each document, and the repair for the documents that fail (5.8, 2026-11-18). True when it queued a
    /// repair or raised the banner, so the health check stops there.
    ///
    /// `EmbeddingModelRecord` says which model this device last used for a library, not which vectors its store holds.
    /// Through f5759e4d the sync merge wrote the iCloud copy's old vectors back over every in-place rebuild
    /// (`WorkspaceSyncService.mergeVectorChunks`), so libraries the record calls Granite's still held MiniLM's: on the
    /// owner's iPhone on 2026-11-18 a question scored 0.045 against the passage that names its subject. Search by
    /// meaning and the grounding gate both compare against these vectors, and nothing else would rebuild them.
    ///
    /// Once a launch per library, and not at all once a check under this model revision found the live model's
    /// vectors. The documents that fail are re-embedded in place, through the self-healing queue, so the person's Stop
    /// holds (`isSelfHealingSuppressed`); a repair runs once per model revision, and if the vectors still don't match
    /// afterwards the library shows its rebuild banner instead (`StoredVectorModelCheck.repairAction`). Every document
    /// is sampled: through 5.9 at most 64 were, always the same ones, so a rebuild the app closed in the middle of was
    /// called finished once those 64 passed and the rest kept the old model's vectors (found 2026-12-24). A library
    /// that translates before embedding is skipped: its vectors were made from the translation, which is not stored, so
    /// its passages' own text would read as another model's.
    ///
    /// A rebuild for a new model that was cut short leaves its note (`olderVectorsKey`), and then what can't be compared
    /// counts as not done yet: every document of a library that translates, and one whose passages are all too short or
    /// too long. Through 5.9 those kept the old model's vectors for good (found 2026-12-25).
    ///
    /// Only documents the library lists count (5.9.1). A rebuild reaches no others, and an iCloud library keeps the
    /// passages of one it doesn't list (`removeTextOfUnfinishedImports`), so old vectors there failed every check.
    @MainActor
    @discardableResult
    func storedVectorsAreAnotherModels(
        in container: KnowledgeContainer, db: VectorDatabase, records: [PassageRecord],
        defaults: UserDefaults = .standard
    ) async -> Bool {
        let key = "model:\(container.id.uuidString)"
        let revision = EmbeddingService.sharedCoreMLProvider.modelRevision
        let listed = Set(documentsForContainer(container.id).map(\.id))
        let records = records.filter { listed.contains($0.documentId) }
        let documents = Set(records.map(\.documentId)).count
        let wasCutShort = UserDefaults.standard.bool(forKey: Self.olderVectorsKey(container.id))
        let translates = translationTargetLanguage(for: container) != nil
        // A rebuild under way holds both models' vectors until it ends; the next launch checks again.
        guard !indexRepairsTriedThisLaunch.contains(key), !records.isEmpty, !isProcessing,
            !pendingReembedContainerIds.contains(container.id), !pendingSelfHealingContainerIds.contains(container.id),
            !Self.isBeingRebuilt(container.id),
            container.embeddingProviderId == EmbeddingProviderDefaults.coreML,
            !translates || wasCutShort,
            !Self.modelCheckPassed(for: container.id, documents: documents, defaults: defaults)
        else { return false }
        indexRepairsTriedThisLaunch.insert(key)

        let service = await resolveEmbeddingContext(preferredContainerId: container.id).service
        let sample = translates ? [] : await modelCheckSample(from: records, db: db, service: service) ?? []
        let notCompared = wasCutShort ? Self.documentsLeftOut(of: sample, from: records) : []
        guard !sample.isEmpty || !notCompared.isEmpty else { return false }
        let stored = await db.getEmbeddings(forChunkIDs: sample.map(\.id))
        // In slices, so a question asked meanwhile does not wait for all of them.
        var fresh: [[Float]] = []
        for start in stride(from: 0, to: sample.count, by: 64) {
            let slice = sample[start..<min(start + 64, sample.count)].map { StoredVectorModelCheck.embeddedText(of: $0) }
            guard let vectors = try? await service.generateEmbeddings(for: slice) else { return false }
            fresh += vectors
        }
        let verdict = StoredVectorModelCheck.documentsWithAnotherModelsVectors(
            sample: sample, stored: stored, fresh: fresh)
        // Before the repair is recorded as made: one refused after that left the library with its banner for good.
        guard !waitsForAnotherDevicesImport(into: container.id) else {
            indexRepairsTriedThisLaunch.remove(key)
            return true
        }
        // With a sample and no verdict nothing compared, as when the embedder fails, and that says nothing about the rest.
        let toRepair = sample.isEmpty ? notCompared : verdict.map { $0.failing.union(notCompared) }
        let action = StoredVectorModelCheck.repairAction(
            failing: toRepair, library: container.id, revision: revision,
            repairsSuppressed: isSelfHealingSuppressed(for: container.id), defaults: defaults)
        if let verdict {
            if !verdict.failing.isEmpty {
                librariesWithAnotherModelsVectors.insert(container.id)
            } else if notCompared.isEmpty {
                librariesWithAnotherModelsVectors.remove(container.id)
                if documents > Self.modelCheckDocumentLimit {
                    defaults.set(revision, forKey: Self.modelCheckedWholeKey(container.id))
                }
                // A rebuild that went on after a relaunch ends without taking its note away.
                if !Self.isBeingRebuilt(container.id) {
                    UserDefaults.standard.removeObject(forKey: Self.olderVectorsKey(container.id))
                }
            }
        }
        let result: String =
            switch action {
            case .none: verdict == nil ? "notCompared" : "liveModel"
            case .rebuild: "rebuild"
            case .showBanner: "banner"
            }
        VerificationJournal.record(
            "index.modelCheck", verdict?.failing.isEmpty == false ? .failed : .ok,
            ["library": VerificationJournal.anon(container.id), "result": result,
                "documents": "\(Set(sample.map(\.documentId)).count)", "compared": "\(verdict?.compared ?? 0)",
                "failing": "\(verdict?.failing.count ?? 0)"])
        switch action {
        case .none:
            return false
        case .rebuild(let documents):
            Log.warning(
                "[RAGService] Library \(container.id): \(documents.count) document(s) hold vectors another model wrote, or were "
                    + "left by a rebuild for this one (live model \(revision), \(verdict?.compared ?? 0) compared); "
                    + "re-embedding those in place.",
                category: .embedding)
            // In place: the passages are kept and only their vectors made again (`reembedDocuments`).
            modelChangeRebuildContainerIds.insert(container.id)
            enqueueSelfHealingRebuild(for: container.id, onlyDocuments: documents)
            return true
        case .showBanner:
            Log.warning(
                "[RAGService] Library \(container.id): \(toRepair?.count ?? 0) document(s) still hold another model's "
                    + "vectors after a repair, or repairs are stopped; showing the rebuild banner.",
                category: .embedding)
            librariesNeedingIndexRebuild.insert(container.id)
            return true
        }
    }

    /// The most documents the model check sampled in one library through 5.9.
    nonisolated static let modelCheckDocumentLimit = 64

    /// Where a larger library's whole check is recorded, by model revision.
    nonisolated static func modelCheckedWholeKey(_ library: UUID) -> String {
        "storedVectorModelCheck.whole.\(library.uuidString)"
    }

    /// Whether a check under the live model found a library's vectors its own. One of more than 64 documents that 5.9 or
    /// earlier called checked is checked once more, whole.
    @MainActor
    static func modelCheckPassed(for library: UUID, documents: Int, defaults: UserDefaults = .standard) -> Bool {
        let revision = EmbeddingService.sharedCoreMLProvider.modelRevision
        return !StoredVectorModelCheck.checkIsDue(library: library, revision: revision, defaults: defaults)
            && (documents <= modelCheckDocumentLimit
                || defaults.string(forKey: modelCheckedWholeKey(library)) == revision)
    }

    /// One passage of each document in `records` for the model check to compare, or nil when none can be: too short, too
    /// long, or cut to fit the model.
    @MainActor
    private func modelCheckSample(
        from records: [PassageRecord], db: VectorDatabase, service: EmbeddingService
    ) async -> [DocumentChunk]? {
        guard let candidates = try? await db.chunks(withIDs: Self.modelCheckCandidateIds(from: records)) else { return nil }
        await service.waitForTokenizer()
        // A large library has thousands of these, counted on the main thread, so the screen gets its turn between them.
        var fitting: [DocumentChunk] = []
        for (place, candidate) in candidates.enumerated() {
            if place % 100 == 99 { await Task.yield() }
            if service.countTokens(StoredVectorModelCheck.embeddedText(of: candidate)) <= service.maxSafeTokens {
                fitting.append(candidate)
            }
        }
        let sample = StoredVectorModelCheck.sample(
            of: fitting, documentIds: Set(fitting.map(\.documentId)), perDocument: 1, skippingUntestable: true)
        return sample?.isEmpty == false ? sample : nil
    }

    /// The documents with passages of their own that the model check's sample has none of.
    nonisolated static func documentsLeftOut(of sample: [DocumentChunk], from records: [PassageRecord]) -> Set<UUID> {
        Set(records.filter { $0.chunkIndex >= 0 }.map(\.documentId)).subtracting(sample.map(\.documentId))
    }

    /// Whether every listed document that can be compared has the live model's vectors, from one passage of each, or nil
    /// when none can be: an action's check (5.9.1). It ends at the first that hasn't. A pass is remembered, so neither
    /// the next action nor the app's own check (`storedVectorsAreAnotherModels`) makes it again. Not one that left a
    /// document out after a rebuild was cut short: the app makes that one's vectors again.
    @MainActor
    func documentsMatchLiveModel(in container: KnowledgeContainer, service: EmbeddingService) async -> Bool? {
        let listed = Set(documentsForContainer(container.id).map(\.id))
        let db = vectorRouter.db(for: container)
        guard let records = try? await db.passageRecords().filter({ listed.contains($0.documentId) }),
            let sample = await modelCheckSample(from: records, db: db, service: service)
        else { return nil }
        var compared = 0
        for start in stride(from: 0, to: sample.count, by: 16) {
            let slice = Array(sample[start..<min(start + 16, sample.count)])
            guard !Task.isCancelled,
                let fresh = try? await service.generateEmbeddings(for: slice.map(StoredVectorModelCheck.embeddedText))
            else { return nil }
            let stored = await db.getEmbeddings(forChunkIDs: slice.map(\.id))
            guard
                let verdict = StoredVectorModelCheck.documentsWithAnotherModelsVectors(
                    sample: slice, stored: stored, fresh: fresh)
            else { continue }
            guard verdict.failing.isEmpty else { return false }
            compared += verdict.compared
        }
        guard compared > 0 else { return nil }
        let leavesOneOut =
            UserDefaults.standard.bool(forKey: Self.olderVectorsKey(container.id))
            && !Self.documentsLeftOut(of: sample, from: records).isEmpty
        // While a rebuild is under way, a document can still change after it was compared.
        if container.embeddingProviderId == EmbeddingProviderDefaults.coreML, !Self.isBeingRebuilt(container.id),
            !leavesOneOut
        {
            let revision = EmbeddingService.sharedCoreMLProvider.modelRevision
            _ = StoredVectorModelCheck.repairAction(
                failing: [], library: container.id, revision: revision, repairsSuppressed: false)
            if listed.count > Self.modelCheckDocumentLimit {
                UserDefaults.standard.set(revision, forKey: Self.modelCheckedWholeKey(container.id))
            }
            UserDefaults.standard.removeObject(forKey: Self.olderVectorsKey(container.id))
        }
        return true
    }

    /// Up to three passages of each document, spread through it, for the model check to read and pick one testable
    /// passage from (5.8). An overview isn't one of them (`StoredVectorModelCheck.sample`).
    nonisolated static func modelCheckCandidateIds(from records: [PassageRecord], perDocument: Int = 3) -> [UUID] {
        var byDocument: [UUID: [PassageRecord]] = [:]
        for record in records where record.chunkIndex >= 0 { byDocument[record.documentId, default: []].append(record) }
        let documents = byDocument.keys.sorted { $0.uuidString < $1.uuidString }
        return documents.flatMap { document -> [UUID] in
            let ordered = (byDocument[document] ?? []).sorted { $0.chunkIndex < $1.chunkIndex }
            let positions = Set((0..<perDocument).map { ordered.count * $0 / perDocument }).sorted()
            return positions.filter { $0 < ordered.count }.map { ordered[$0].id }
        }
    }

    /// Whether Gate E may decline to judge an answer in this library (5.8, 2026-11-18): only a Granite library the model
    /// check found holding another model's vectors this launch. Never an NLEmbedding or other library, where a question
    /// far from its passages is a real signal.
    @MainActor
    func passageVectorsMayBeAnotherModels(in containerId: UUID, providerId: String) -> Bool {
        providerId == EmbeddingProviderDefaults.coreML && librariesWithAnotherModelsVectors.contains(containerId)
    }

    /// Whether the vectors this device holds for a library were already written by the live embedding model, so
    /// its one-time rebuild can be skipped (5.8, `StoredVectorModelCheck`). Two passages of every document are
    /// embedded again and compared with what is stored; anything short of every one matching says no, and the
    /// library is rebuilt as before. A library that translates before embedding never matches, and is rebuilt.
    @MainActor
    func storedVectorsAlreadyMatchLiveModel(for container: KnowledgeContainer, service: EmbeddingService) async -> Bool {
        let started = Date()
        let documentIds = Set(documentsForContainer(container.id).map(\.id))
        let db = vectorRouter.db(for: container)
        guard !documentIds.isEmpty, let chunks = try? await db.readableChunks(),
            let sample = StoredVectorModelCheck.sample(of: chunks, documentIds: documentIds)
        else { return false }
        let texts = sample.map(StoredVectorModelCheck.embeddedText)
        await service.waitForTokenizer()
        // A passage that was cut to fit the model was embedded from other text than this.
        guard texts.allSatisfy({ service.countTokens($0) <= service.maxSafeTokens }) else { return false }
        let stored = await db.getEmbeddings(forChunkIDs: sample.map(\.id))
        guard let fresh = try? await service.generateEmbeddings(for: texts) else { return false }
        let lowest = StoredVectorModelCheck.lowestSimilarity(stored: stored, fresh: fresh)
        let live = (lowest ?? 0) >= StoredVectorModelCheck.minimumSimilarity
        Log.info(
            "[RAGService] Library \(container.id): \(sample.count) stored vectors from \(documentIds.count) document(s) "
                + "compared with the live model, lowest similarity \(lowest.map { String(format: "%.3f", $0) } ?? "none"); "
                + (live ? "already the live model's, no rebuild." : "not the live model's, rebuilding."),
            category: .embedding)
        VerificationJournal.record(
            "index.modelCheck", live ? .ok : .info,
            [
                "library": VerificationJournal.anon(container.id), "result": live ? "alreadyLive" : "rebuild",
                "sampled": "\(sample.count)", "documents": "\(documentIds.count)",
                "lowest": lowest.map { String(format: "%.3f", $0) } ?? "none",
                "ms": "\(Int(Date().timeIntervalSince(started) * 1000))",
            ])
        return live
    }

    /// The stored vectors of the candidates that came without one, by passage id, for MMR (5.7).
    ///
    /// The store hands passages back without their vectors, so through 5.6 MMR compared empty
    /// vectors, found every pair 0 alike and kept passages in score order whatever λ said, in every
    /// mode, while Settings said MMR diversified. A passage from another library, or one whose vector
    /// is empty, gets none and counts as unlike everything, as before.
    func storedVectors(for candidates: [RetrievedChunk], in containerId: UUID) async -> [UUID: [Float]] {
        let ids = candidates.filter { $0.chunk.embedding.isEmpty }.map(\.chunk.id)
        guard !ids.isEmpty else { return [:] }
        let vectors = await dbFor(containerId).getEmbeddings(forChunkIDs: ids)
        var byId: [UUID: [Float]] = [:]
        for (id, vector) in zip(ids, vectors) where EmbeddingVectorCheck.isUsable(vector) {
            byId[id] = vector
        }
        return byId
    }

    /// Whether a word of a question, or of a line of evidence, counts when lines are matched to the
    /// question: three characters or more, or a two-character code that mixes letters and digits
    /// ("E1", "F2", "3D") (5.7).
    ///
    /// Through 5.6 every word of two characters was dropped, so in "What does E1 mean on the air
    /// fryer?" the one word that names the answer never counted, and the lines picked for the answer
    /// were the ones about the air fryer in general. The sample library's air fryer answer was wrong
    /// on 2026-10-01 and again on real vectors on 2026-10-08 (row "Wrong answers from the sample
    /// library"); this is the likely cause, not yet confirmed on a device.
    nonisolated static func isEvidenceKeyword(_ word: some StringProtocol) -> Bool {
        if word.count > 2 { return true }
        guard word.count == 2 else { return false }
        return word.contains(where: \.isLetter) && word.contains(where: \.isNumber)
    }

    /// Evenly spread positions in a store of `count` passages, at most `limit` of them.
    nonisolated static func sampleIndices(count: Int, limit: Int = 64) -> [Int] {
        guard count > 0, limit > 0 else { return [] }
        let taken = min(count, limit)
        return (0..<taken).map { $0 * count / taken }
    }

    /// True when a sample of a store's vectors says the model failed for the library: at least nine
    /// in ten unusable, out of a sample of at least eight (or the whole store, if smaller).
    nonisolated static func vectorsLookEmpty(_ sample: [[Float]]) -> Bool {
        guard !sample.isEmpty else { return false }
        let unusable = EmbeddingVectorCheck.unusableCount(sample)
        return unusable * 10 >= sample.count * 9
    }

    /// Listed documents that had passages when they were imported and have none in the store now.
    nonisolated static func documentsMissingPassages(
        _ documents: [Document], passagesByDocument: [UUID: Int]
    ) -> [Document] {
        documents.filter { $0.totalChunks > 0 && (passagesByDocument[$0.id] ?? 0) == 0 }
    }

    /// Listed documents with fewer passages in the store than they were imported with. Summaries are not counted, here or
    /// in `Document.totalChunks`. One with as many as `readInFull` says, or more, is whole, whatever its record lists: two
    /// devices can read one scan into different counts, and each took the other's for short and read the file again.
    nonisolated static func documentsShortOfPassages(
        _ documents: [Document], passagesByDocument: [UUID: Int], readInFull: [String: Int] = [:]
    ) -> [Document] {
        documents.filter { document in
            let stored = passagesByDocument[document.id] ?? 0
            return document.totalChunks > stored
                && (stored == 0 || stored < readInFull[document.id.uuidString, default: document.totalChunks])
        }
    }

    /// How many passages a document got when a rebuild last read its whole file, by id. Its record can list more, as when
    /// iCloud brings the count from before that rebuild, and without this its file would be read again at every launch.
    @MainActor static var passagesReadInFull: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: "passagesReadInFull") as? [String: Int] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "passagesReadInFull") }
    }

    /// The files a rebuild couldn't read, by document id: what the file was then, and when. The health check leaves such a
    /// document alone for a week, or until its file changes. Without this it was embedded again at every launch.
    @MainActor private static var filesNotRead: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: "filesNotRead") as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "filesNotRead") }
    }

    /// A file's size, date and whether it can be opened. An unlocked device or a changed permission makes it another.
    nonisolated private static func fileState(_ file: URL) -> String {
        let values = try? FileManager.default.attributesOfItem(atPath: file.path)
        let date = (values?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(values?[.size] as? Int ?? 0)|\(Int(date))|\(FileManager.default.isReadableFile(atPath: file.path))"
    }

    @MainActor
    static func noteFileCouldNotBeRead(of document: Document, now: Date = Date()) {
        filesNotRead[document.id.uuidString] = [fileState(document.fileURL), "\(Int(now.timeIntervalSince1970))"]
    }

    @MainActor
    static func fileCouldNotBeRead(of document: Document, now: Date = Date()) -> Bool {
        guard let noted = filesNotRead[document.id.uuidString], noted.count == 2, let then = Double(noted[1]) else {
            return false
        }
        return noted[0] == fileState(document.fileURL)
            && (0..<7 * 86_400).contains(now.timeIntervalSince1970 - then)
    }

    @MainActor
    func notePassagesReadInFull(of documentId: UUID) {
        Self.filesNotRead[documentId.uuidString] = nil
        guard let document = documents.first(where: { $0.id == documentId }) else { return }
        let listed = Set(documents.map(\.id.uuidString))
        Self.passagesReadInFull = Self.passagesReadInFull.filter { listed.contains($0.key) }
            .merging([documentId.uuidString: document.totalChunks]) { _, new in new }
    }

    /// A readable snapshot of a library's index state, for the trace a user shares from a response.
    ///
    /// Everything here is invisible in a shared capture today. `Log`'s `.vectorDB` category is not
    /// in `fileLogCategories`, so the one line separating "retrieval found nothing relevant" from
    /// "this library has no vectors at all" only ever reaches an attached Xcode console. Three open
    /// defects are told apart by exactly that distinction, and all three are device-only.
    ///
    /// Reports the ingested and the searchable chunk counts side by side rather than choosing one.
    /// `container.totalChunks` counts what ingestion believed it wrote; `count()` counts what
    /// retrieval can actually reach. The divergence is the defect signature itself — a library once
    /// reported 420 against a vector store holding none.
    ///
    /// Deliberately side-effect free. It does not route through `resolveEmbeddingContext`, which
    /// flags and can wipe a store, and it does not mutate `librariesNeedingIndexRebuild`. Sharing a
    /// trace has to observe the system without changing it, or the next capture describes the act
    /// of capturing.
    @MainActor
    func libraryStateTraceBlock(for containerId: UUID) async -> String {
        guard let container = containerService.containers.first(where: { $0.id == containerId }) else {
            return "  Container \(containerId.uuidString) is not registered; it may have been deleted."
        }

        let documentCount = documentsForContainer(containerId).count
        var lines: [String] = [
            "  Library:             \(container.name)",
            "  Container:           \(container.id.uuidString)",
            "  Documents:           \(documentCount)",
            "  Chunks (ingested):   \(container.totalChunks)",
        ]

        // A failed read is reported as unknown, never as zero. Treating a failed read as evidence
        // of an empty store is a mistake this file has already made.
        var searchableChunks: Int?
        do {
            let count = try await vectorRouter.db(for: container).count()
            searchableChunks = count
            lines.append("  Chunks (searchable): \(count)")
        } catch {
            lines.append("  Chunks (searchable): UNREADABLE - \(error.localizedDescription)")
        }

        if documentCount > 0, searchableChunks == 0 {
            lines.append("  >> This library holds documents and zero searchable chunks.")
            lines.append("     Semantic retrieval cannot work here, whatever the query was.")
        }

        lines.append("  Rebuild flagged:     \(librariesNeedingIndexRebuild.contains(containerId) ? "YES" : "no")")

        let snapshotService = fingerprintService(for: container)
        let liveFingerprint = EmbeddingFingerprint.compute(
            providerId: snapshotService.actualProviderId,
            dimension: snapshotService.outputDimension,
            maxSequenceLength: snapshotService.maxSafeTokens,
            poolingRecipe: snapshotService.poolingRecipe,
            modelRevision: snapshotService.modelRevision,
            chunkerRecipe: EmbeddingFingerprint.chunkerRecipe(for: container.chunkingDirective)
        )
        lines.append("  Fingerprint stored:  \(container.embeddingFingerprint ?? "none recorded")")
        lines.append("  Fingerprint live:    \(liveFingerprint)")

        if let stored = container.embeddingFingerprint, stored != liveFingerprint {
            lines.append("  >> The embedding pipeline changed after these vectors were written.")
            lines.append("     They are valid and searchable but stale.")
        } else if container.embeddingFingerprint == nil {
            lines.append("  >> No fingerprint recorded, so a pipeline change cannot be detected for")
            lines.append("     this library. It adopts the current one silently on the next check,")
            lines.append("     which is why an absent flag is not evidence that nothing changed.")
        }

        return lines.joined(separator: "\n")
    }

    /// Rebuild a library's semantic index and re-arm automatic repair for it.
    ///
    /// Deliberately clears suppression first. A user asking for a rebuild is
    /// unambiguously asking for this library to be repaired, which also revokes
    /// whatever earlier dismissal disarmed it — otherwise the library would fall
    /// back into the same silent state the next time its vectors went missing.
    @MainActor
    func rebuildSemanticIndex(for containerId: UUID) {
        if !documentsLeftOnOldSettings(in: containerId).isEmpty { Self.askedToFinishNewSettings.insert(containerId) }
        clearSelfHealingSuppression(for: containerId)
        librariesNeedingIndexRebuild.remove(containerId)
        Log.info(
            "[RAGService] Manual index rebuild requested for container \(containerId); automatic self-healing re-armed.",
            category: .ingestion
        )
        enqueueSelfHealingRebuild(for: containerId, askedByPerson: true)
    }

    /// Whether another of the person's devices is importing into a library. Its documents can be listed here before
    /// their passages arrive, so nothing here rebuilds them on its own meanwhile (2026-12-24).
    @MainActor
    func isAnotherDeviceImporting(into containerId: UUID) -> Bool {
        if Self.librariesImportedElsewhere.contains(containerId) { return true }
        let device = WorkspaceSyncService.currentDeviceID()
        let firstLibrary = containerService.containers.first?.id
        return ingestionItems.contains { item in
            !item.stage.isTerminal && Self.isAnotherDevicesItem(item, device: device)
                && (item.containerId ?? firstLibrary) == containerId
        }
    }

    /// The libraries the saved queue last read says another device imports into. Its rows are not all in
    /// `ingestionItems`: one whose file is only there, or that the person closed here, is left out (2026-12-24).
    @MainActor static var librariesImportedElsewhere: Set<UUID> = []

    /// Libraries whose check was put off for another device's import, until one runs.
    @MainActor static var healthChecksPutOff: Set<UUID> = []

    /// Whether a library's check or repair waits because another device is importing into it. Remembers one put off, for
    /// `checkAgainAfterAnotherDevicesImport`.
    @MainActor
    private func waitsForAnotherDevicesImport(into containerId: UUID) -> Bool {
        guard isAnotherDeviceImporting(into: containerId) else {
            Self.healthChecksPutOff.remove(containerId)
            return false
        }
        Self.healthChecksPutOff.insert(containerId)
        return true
    }

    /// Checks the open library once another device's import into it has ended, if that put its check off; another library
    /// is checked when it is opened. Two minutes later, because iCloud can bring the queue, a small file, before the
    /// passages, and a check in between would rebuild what is on its way.
    @MainActor
    func checkAgainAfterAnotherDevicesImport() {
        let library = containerService.activeContainerId
        guard Self.healthChecksPutOff.contains(library), !isAnotherDeviceImporting(into: library) else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard let self, self.containerService.activeContainerId == library, Self.healthChecksPutOff.contains(library)
            else { return }
            await self.evaluateSemanticIndexHealth(for: library)
        }
    }

    /// Libraries whose Rebuild button was pressed while a rebuild for new settings was unfinished
    /// (`documentsOwedNewSettings`): the next pass finishes that one.
    @MainActor private static var askedToFinishNewSettings: Set<UUID> = []

    /// Cuts the documents a stopped rebuild left out to the library's settings, when the person asked for it and the
    /// library has nothing worse to repair. False leaves the library to the usual repair.
    @MainActor
    private func finishNewSettings(in containerId: UUID, rebuild: UUID) async throws -> Bool {
        guard Self.askedToFinishNewSettings.remove(containerId) != nil,
            !modelChangeRebuildContainerIds.contains(containerId),
            let container = containerService.containers.first(where: { $0.id == containerId }),
            let passages = try? await vectorRouter.db(for: container).count(), passages > 0
        else { return false }
        let owed = documentsLeftOnOldSettings(in: containerId)
        guard !owed.isEmpty else { return false }
        try await reembedDocuments(
            in: containerId, reason: "Finishing the rebuild", onlyDocumentIds: owed, rebuild: rebuild)
        // Whatever else the library needs shows now that this is done.
        await evaluateSemanticIndexHealth(for: containerId)
        return true
    }

    /// The waiting rebuilds the person asked for (`reembedDocuments(askedByPerson:)`).
    @MainActor private static var rebuildsAskedFor: Set<UUID> = []

    /// Takes a library off the rebuilds to come. Returns whether the person had asked for it.
    @MainActor
    @discardableResult
    func takeOffWaitingRebuilds(_ library: UUID) -> Bool {
        guard pendingSelfHealingContainerIds.contains(library) else { return false }
        pendingSelfHealingContainerIds.removeAll { $0 == library }
        selfHealingDocumentIds[library] = nil
        Self.askedToFinishNewSettings.remove(library)
        return Self.rebuildsAskedFor.remove(library) != nil
    }

    /// - Parameter askedByPerson: their own Rebuild, which runs while another device imports too.
    @MainActor
    private func enqueueSelfHealingRebuild(
        for containerId: UUID, onlyDocuments: Set<UUID>? = nil, askedByPerson: Bool = false
    ) {
        if !askedByPerson, waitsForAnotherDevicesImport(into: containerId) {
            Log.info(
                "[RAGService] Library \(containerId): another device is importing into it, so it is not rebuilt now",
                category: .ingestion)
            return
        }
        guard !isSelfHealingSuppressed(for: containerId) else {
            // Suppressed, and previously that meant silently giving up: the
            // library kept its documents, kept its text index, and permanently
            // lost semantic retrieval with nothing surfaced to the user.
            //
            // Suppression is set by declining a queue prompt (discard, stop,
            // pause, cancel). While the phantom "resume interrupted import?"
            // prompts were firing, every correct dismissal silently disarmed the
            // repair for that library. Device evidence 2026-08-03: Library 3 had
            // 239 chunks in FTS5, no vector store, and answered "your documents
            // don't cover this" for a topic its own tool call found 45 chunks of.
            //
            // Publish it instead so the library can show a rebuild action.
            Log.warning(
                "[RAGService] Container \(containerId) needs an index rebuild but automatic self-healing is suppressed after a user dismissal. Surfacing a manual rebuild instead of giving up silently.",
                category: .ingestion
            )
            librariesNeedingIndexRebuild.insert(containerId)
            return
        }
        guard !pendingSelfHealingContainerIds.contains(containerId) else {
            if askedByPerson { Self.rebuildsAskedFor.insert(containerId) }
            // Already waiting: a whole-library repair covers any documents; two limited ones join.
            if let onlyDocuments, let waiting = selfHealingDocumentIds[containerId] {
                selfHealingDocumentIds[containerId] = waiting.union(onlyDocuments)
            } else {
                selfHealingDocumentIds[containerId] = nil
            }
            return
        }
        // Any rebuild of the library under way, not only a self-healing one (5.8): a rebuild leaves each document listed
        // with its passages cleared until it is re-imported, so a sync pass meanwhile finds the store empty and asked
        // for a second rebuild of the same library (review, 2026-11-03). The person's own Rebuild waits for that one
        // instead: it can cover fewer documents, or fail. Through 5.9 it did nothing.
        let alreadyQueued =
            Self.isBeingRebuilt(containerId) || pendingReembedContainerIds.contains(containerId)
            || ingestionItems.contains { item in
                item.containerId == containerId && !item.stage.isTerminal && item.metrics.isRebuild
            }
        guard askedByPerson || !alreadyQueued else { return }

        if askedByPerson { Self.rebuildsAskedFor.insert(containerId) }
        selfHealingDocumentIds[containerId] = onlyDocuments
        pendingSelfHealingContainerIds.append(containerId)
        guard selfHealingRebuildTask == nil else { return }
        selfHealingRebuildTask = Task { @MainActor [weak self] in
            await self?.runPendingSelfHealingRebuilds()
        }
    }

    @MainActor
    private func runPendingSelfHealingRebuilds() async {
        defer { selfHealingRebuildTask = nil }
        while !pendingSelfHealingContainerIds.isEmpty {
            // One that is being rebuilt stays on the list, where the screen shows it waiting and Stop takes it off.
            guard let next = pendingSelfHealingContainerIds.firstIndex(where: { !Self.isBeingRebuilt($0) }) else {
                do {
                    try await Task.sleep(for: .milliseconds(250))
                } catch {
                    // Cancelled. The wait would end at once each time round, so the banner offers these instead.
                    for library in pendingSelfHealingContainerIds {
                        takeOffWaitingRebuilds(library)
                        librariesNeedingIndexRebuild.insert(library)
                    }
                    return
                }
                continue
            }
            let containerId = pendingSelfHealingContainerIds.remove(at: next)
            let rebuild = UUID()
            _ = Self.beginRebuild(rebuild, of: containerId)
            defer { Self.endRebuild(rebuild) }
            let waitingDocuments = selfHealingDocumentIds.removeValue(forKey: containerId)
            let askedByPerson = Self.rebuildsAskedFor.remove(containerId) != nil
            guard !isSelfHealingSuppressed(for: containerId) else { continue }
            // One that waited for the app to be free (`kickPendingReembedIfNeeded`) is done here with this one: every
            // document, with the library's settings of now.
            let forNewSettings = pendingReembedContainerIds.remove(containerId) != nil
            let onlyDocuments = forNewSettings ? nil : waitingDocuments
            do {
                if onlyDocuments == nil, !forNewSettings, try await finishNewSettings(in: containerId, rebuild: rebuild) {
                    continue
                }
                try await reembedDocuments(
                    in: containerId,
                    reason: forNewSettings
                        ? nil
                        : onlyDocuments == nil
                            ? "Self-healing: empty vector store" : "Self-healing: documents without passages",
                    onlyDocumentIds: onlyDocuments,
                    askedByPerson: askedByPerson,
                    rebuild: rebuild
                )
                if isSelfHealingSuppressed(for: containerId) {
                    Log.info(
                        "[RAGService] Self-healing rebuild stopped by user for container \(containerId)",
                        category: .ingestion
                    )
                    VerificationJournal.record(
                        "rebuild.selfHeal", .cancelled,
                        ["library": VerificationJournal.anon(containerId), "result": "stoppedByUser"])
                } else {
                    Log.info(
                        "[RAGService] Self-healing rebuild completed successfully for container \(containerId)",
                        category: .ingestion
                    )
                    // Repaired — take the banner down.
                    await MainActor.run {
                        self.settleRebuildBanner(for: containerId)
                    }
                    VerificationJournal.record(
                        "rebuild.selfHeal", .ok,
                        ["library": VerificationJournal.anon(containerId), "result": "rebuilt"])
                }
            } catch is CancellationError {
                Log.info(
                    "[RAGService] Self-healing rebuild cancelled for container \(containerId)",
                    category: .ingestion
                )
            } catch let error as RAGServiceError {
                // A blocked rebuild is not a failure to retry silently and it is not a success.
                // Put the banner back so the library keeps offering a manual rebuild, which is
                // the only thing that gets a user out of this state short of deleting the library.
                if case .rebuildBlockedByQueue(let blocked) = error {
                    await MainActor.run {
                        _ = self.librariesNeedingIndexRebuild.insert(containerId)
                    }
                    VerificationJournal.record(
                        "rebuild.selfHeal", .failed,
                        ["library": VerificationJournal.anon(containerId), "result": "blockedByQueue",
                            "blocked": "\(blocked)"])
                    Log.warning(
                        "[RAGService] Self-healing rebuild for container \(containerId) was vetoed by the "
                            + "ingestion queue with \(blocked) document(s) present; surfacing a manual rebuild.",
                        category: .ingestion
                    )
                } else {
                    Log.error(
                        "[RAGService] Self-healing rebuild failed for container \(containerId): \(error.localizedDescription)",
                        category: .ingestion
                    )
                }
            } catch {
                Log.error(
                    "[RAGService] Self-healing rebuild failed for container \(containerId): \(error.localizedDescription)",
                    category: .ingestion
                )
            }
        }
    }

    /// Whether an import or a rebuild is running or waiting its turn. A paused one is not, nor another device's.
    @MainActor
    var isImportRunning: Bool {
        ingestionItems.contains { !$0.stage.isTerminal && $0.stage != .paused && !Self.isAnotherDevicesItem($0) }
    }

    /// Whether passages may be stored for a document that is not listed yet: an import in the queue, or one with no row
    /// there (a file attached in Chat).
    @MainActor
    private var isStoringUnlistedPassages: Bool { isImportRunning || !ingestionModeHolders.isEmpty }

    /// Writes the keyword index again from the stored passages: every document, or with `onlyOwed` the ones
    /// `keywordIndexOwed` names.
    /// - Returns: false when it did not run or a document could not be written.
    func rebuildLocalSearchIndexesFromCanonicalState(documents: [Document], onlyOwed: Bool = false) async -> Bool {
        guard await MainActor.run(body: { !self.isStoringUnlistedPassages }) else {
            Log.info("[RAGService] An import is running, so the keyword index is not rebuilt now", category: .ingestion)
            return false
        }
        let owed: Set<String>? = await MainActor.run {
            guard onlyOwed else { return nil }
            // A paused import's document is listed when it ends.
            let known = documents.map(\.id) + self.documents.map(\.id) + self.documentProcessor.unfinishedImportDocumentIds()
            Self.keywordIndexOwed.formIntersection(known.map(\.uuidString) + [Self.keywordLeftovers])
            return self.keywordRowsToWrite(for: documents)
                .union(Self.keywordIndexOwed.intersection([Self.keywordLeftovers]))
        }
        let removesLeftovers = owed?.contains(Self.keywordLeftovers) ?? true
        var leftoversStay = false
        var allWritten = true
        let snapshot = await MainActor.run {
            (self.containerService.containers, self.containerService.containers.first?.id)
        }
        let containers = snapshot.0
        let defaultContainerId = snapshot.1

        do {
            for container in containers {
                let containerDocuments = documents.filter { document in
                    (document.containerId ?? defaultContainerId) == container.id
                }
                guard !containerDocuments.isEmpty else { continue }
                let documentsToWrite = containerDocuments.filter { owed?.contains($0.id.uuidString) ?? true }
                guard removesLeftovers || !documentsToWrite.isEmpty else { continue }

                let database = await MainActor.run { self.vectorRouter.db(for: container) }
                // Asked before the store is, so passages that arrive meanwhile are not taken for missing.
                let files = await MainActor.run { self.vectorRouter.filesLastRead(for: container.id) }
                // Which documents the store holds is read from its records, and each document's
                // passages are read when its turn comes (5.7). Through 5.6 every passage of the
                // library was read first and held while its index was rebuilt.
                let storedRecords: [PassageRecord]
                do {
                    storedRecords = try await database.passageRecords()
                } catch {
                    // This library's rows stay owed, and the other libraries get theirs.
                    Log.warning(
                        "[RAGService] Library \(container.id): the search index could not be read, so its keyword rows wait: \(error.localizedDescription)",
                        category: .ingestion)
                    leftoversStay = true
                    allWritten = false
                    continue
                }

                // The guard below is about passages that can be read, and the records count one
                // that cannot. So passages are read, a batch at a time, until one comes back:
                // the first batch for any store in working order, and every batch only for a
                // store nothing can be read from, which is the case the guard is for.
                let holdsAReadablePassage = try await Self.holdsAReadablePassage(database, records: storedRecords)

                // Safety guard: If we have documents but the vector database returns 0 chunks,
                // do not wipe the existing FTS5 search index, as it would destroy the index.
                guard holdsAReadablePassage else {
                    Log.warning(
                        "[RAGService] Safety guard triggered: vector store is empty but container \(container.id) has \(containerDocuments.count) documents. Skipping FTS5 rebuild.",
                        category: .ingestion)

                    let containerId = container.id
                    Log.info(
                        "[RAGService] Queuing single-flight self-healing rebuild for container \(containerId)...",
                        category: .ingestion)
                    await MainActor.run {
                        // Surface it in the library the moment it is detected,
                        // whether or not the automatic rebuild is allowed to run.
                        // This is the point that reliably fires — device log
                        // 2026-08-03 shows it firing and the rebuild succeeding —
                        // so the banner belongs here rather than only inside
                        // `enqueueSelfHealingRebuild`, which is skipped entirely
                        // when self-healing is suppressed.
                        //
                        // `enqueueSelfHealingRebuild` clears the flag again on
                        // success, so a library that repairs itself shows the
                        // banner only briefly, and one that cannot keeps it.
                        //
                        // Not while another device imports into it: the passages are on their way.
                        if !self.isAnotherDeviceImporting(into: containerId) {
                            self.librariesNeedingIndexRebuild.insert(containerId)
                            self.enqueueSelfHealingRebuild(for: containerId)
                        }
                        // They stay owed: the rebuild can be held off, stopped, or write their vectors only.
                        Self.waitForPassages(of: containerDocuments.map(\.id), in: containerId, files: files)
                    }
                    continue
                }

                let storedDocumentIDs = Set(storedRecords.map(\.documentId))

                // Clean up what is stored for documents no longer in the metadata catalog. Not the pages of a large
                // import that stopped part-way, which goes on after them, and nothing at all while a list that could
                // not be read is kept (2026-12-24). What is stored is read first, and then in one step whether an
                // import is running and what is listed: an import that began since brings a new id, one still running
                // stops the removal, and one that has ended is listed.
                if removesLeftovers, !UnreadableList.isKept(documentsStorageURL) {
                    let stored = storedDocumentIDs.union(
                        await SQLiteFullTextService.shared.documentIds(inContainer: container.id))
                    let known: Set<UUID>? = await MainActor.run {
                        guard !self.isStoringUnlistedPassages else { return nil }
                        return self.documentProcessor.unfinishedImportDocumentIds()
                            .union(containerDocuments.map(\.id)).union(self.documents.map(\.id))
                            .union(self.pendingRemovals.flatMap { $0.documents.map(\.id) })
                    }
                    if known == nil { leftoversStay = true }
                    for docID in known.map({ stored.subtracting($0) }) ?? [] {
                        await SQLiteFullTextService.shared.delete(for: docID)
                        await SQLiteFullTextService.shared.deleteChunks(for: docID)
                        guard storedDocumentIDs.contains(docID) else { continue }
                        Log.info(
                            "[RAGService] Wiping orphaned vector database chunks for document \(docID) in container \(container.id)",
                            category: .ingestion)
                        VerificationJournal.record(
                            "sync.orphanWipe",
                            ["library": VerificationJournal.anon(container.id), "document": VerificationJournal.anon(docID)])
                        try? await database.deleteChunks(forDocument: docID)
                    }
                }

                var withoutPassages: [UUID] = []
                for document in documentsToWrite {
                    guard storedDocumentIDs.contains(document.id) else {
                        withoutPassages.append(document.id)
                        continue
                    }
                    // In store order, which is the order grouping every passage gave.
                    let unsortedChunks = try await database.chunks(forDocument: document.id)
                    guard !unsortedChunks.isEmpty else {
                        withoutPassages.append(document.id)
                        continue
                    }

                    let documentChunks = unsortedChunks.sorted { $0.metadata.chunkIndex < $1.metadata.chunkIndex }
                    // The document's own text, pages and tables are read before they are written again. Through 5.9 the
                    // rebuild put the passages joined together in place of the text and the pages, with every overlap
                    // twice, and left the tables out, so a question about a table's row had none to search. The
                    // passages stand in only where the text was never stored, as for a document that came from iCloud,
                    // or where a part of it could not be written.
                    let missesAPart = await SQLiteFullTextService.shared.missesPartOfTheText(of: document.id)
                    let storedText = missesAPart ? "" : await SQLiteFullTextService.shared.retrieve(for: document.id) ?? ""
                    let storedPages = await SQLiteFullTextService.shared.retrieveAllPages(for: document.id)
                    var tables = await SQLiteFullTextService.shared.structuredMetadata(for: document.id)
                    if !tables.isEmpty {
                        // A document cut into other passages on another device has other text under the same number,
                        // and a table goes only with the passage it was read from (2026-12-24).
                        let passages = Dictionary(
                            documentChunks.map { ($0.metadata.chunkIndex, $0.content) }, uniquingKeysWith: { first, _ in first })
                        let unchanged = Set(
                            await SQLiteFullTextService.shared.retrieveChunks(for: document.id)
                                .filter { passages[$0.chunkIndex] == $0.content }.map(\.chunkIndex))
                        tables = tables.filter { unchanged.contains($0.key) }
                    }
                    // A summary passage is numbered below zero and is not the document's text.
                    let ownPassages = documentChunks.filter { $0.metadata.chunkIndex >= 0 }
                    let fullText = storedText.isEmpty ? ownPassages.map(\.content).joined(separator: "\n\n") : storedText

                    let chunkPayload = documentChunks.map { chunk in
                        (
                            chunkIndex: chunk.metadata.chunkIndex,
                            pageNumber: chunk.metadata.pageNumber,
                            sectionTitle: chunk.metadata.sectionTitle,
                            sectionPath: chunk.metadata.sectionPath?.joined(separator: " > "),
                            structureType: chunk.metadata.structureType,
                            chunkType: chunk.metadata.chunkType?.rawValue,
                            tableTitle: chunk.metadata.tableTitle,
                            content: chunk.content,
                            structuredMetadata: tables[chunk.metadata.chunkIndex]
                        )
                    }

                    var pages: [(pageNumber: Int, content: String)] = storedPages
                    if pages.isEmpty || missesAPart {
                        let storedNumbers = Set(pages.map(\.pageNumber))
                        let paged = ownPassages.compactMap { chunk -> (Int, String)? in
                            guard let pageNumber = chunk.metadata.pageNumber, !storedNumbers.contains(pageNumber) else { return nil }
                            return (pageNumber, chunk.content)
                        }
                        pages += Dictionary(grouping: paged, by: { $0.0 })
                            .map { pageNumber, passages in
                                (pageNumber: pageNumber, content: passages.map(\.1).joined(separator: "\n\n"))
                            }
                            .sorted { $0.pageNumber < $1.pageNumber }
                    }

                    let written = await SQLiteFullTextService.shared.replaceDocument(
                        document.id, containerId: container.id, text: fullText, pages: pages, chunks: chunkPayload)
                    await MainActor.run {
                        if written {
                            Self.keywordIndexOwed.remove(document.id.uuidString)
                            Self.keywordWritesFailed.remove(document.id.uuidString)
                        } else {
                            Self.oweKeywordRows(of: document.id)
                            Self.keywordWritesFailed.insert(document.id.uuidString)
                        }
                    }
                    if !written { allWritten = false }
                }
                Self.waitForPassages(of: withoutPassages, in: container.id, files: files)
            }

            if removesLeftovers {
                await MainActor.run {
                    if leftoversStay {
                        Self.keywordIndexOwed.insert(Self.keywordLeftovers)
                    } else {
                        Self.keywordIndexOwed.remove(Self.keywordLeftovers)
                    }
                }
            }
            return allWritten
        } catch {
            Log.error(
                "[RAGService] Failed to rebuild local indexes from shared workspace: \(error.localizedDescription)",
                category: .ingestion)
            return false
        }
    }

}
