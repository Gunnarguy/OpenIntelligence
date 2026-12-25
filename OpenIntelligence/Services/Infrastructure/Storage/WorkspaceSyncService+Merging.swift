//
//  WorkspaceSyncService+Merging.swift
//  OpenIntelligence
//
//  Part of WorkspaceSyncService, moved from WorkspaceSyncService.swift on 2026-11-05 (5.8 split); only access keywords changed.
//
import Combine
import CryptoKit
@preconcurrency import Foundation
import os

extension WorkspaceSyncService {
    nonisolated func mergeContainers(shared: [KnowledgeContainer], local: [KnowledgeContainer]) -> ContainerMergeResult {
        var orderedCanonicalIDs: [UUID] = []
        var canonicalById: [UUID: KnowledgeContainer] = [:]
        var mergeKeyToCanonicalID: [String: UUID] = [:]
        var sourceToCanonical: [UUID: UUID] = [:]
        var canonicalToSources: [UUID: [UUID]] = [:]

        func register(_ container: KnowledgeContainer) {
            if let existing = canonicalById[container.id] {
                canonicalById[container.id] = mergeContainer(primary: existing, secondary: container)
                sourceToCanonical[container.id] = container.id
                canonicalToSources[container.id] = uniqueContainerIDs(canonicalToSources[container.id] ?? [container.id])
                if let mergeKey = containerMergeKey(for: canonicalById[container.id] ?? container) {
                    mergeKeyToCanonicalID[mergeKey] = container.id
                }
                return
            }

            if let mergeKey = containerMergeKey(for: container),
               let canonicalID = mergeKeyToCanonicalID[mergeKey],
               let existing = canonicalById[canonicalID] {
                canonicalById[canonicalID] = mergeContainer(primary: existing, secondary: container)
                sourceToCanonical[container.id] = canonicalID
                canonicalToSources[canonicalID] = uniqueContainerIDs((canonicalToSources[canonicalID] ?? [canonicalID]) + [container.id])
                return
            }

            orderedCanonicalIDs.append(container.id)
            canonicalById[container.id] = container
            sourceToCanonical[container.id] = container.id
            canonicalToSources[container.id] = [container.id]
            if let mergeKey = containerMergeKey(for: container) {
                mergeKeyToCanonicalID[mergeKey] = container.id
            }
        }

        for container in sortedContainers(shared) {
            register(container)
        }

        for container in sortedContainers(local) {
            register(container)
        }

        return ContainerMergeResult(
            // "General" is "Library 1" on every copy (5.8, `ContainerService.withFirstLibraryRenamed`): the shared copy's
            // name wins a merge, so without this the old name came back on each pass.
            containers: ContainerService.withFirstLibraryRenamed(
                sortedContainers(orderedCanonicalIDs.compactMap { canonicalById[$0] })),
            sourceToCanonical: sourceToCanonical,
            canonicalToSources: canonicalToSources.mapValues(uniqueContainerIDs)
        )
    }

    nonisolated private func mergeContainer(primary: KnowledgeContainer, secondary: KnowledgeContainer) -> KnowledgeContainer {
        var merged = primary
        if secondary.syncMode == .iCloudShared {
            merged.syncMode = .iCloudShared
        }
        // The settings a person saved last win, blank ones included. Through 5.9 the shared copy's always won, so a new
        // name, icon, colour or search setting on an iCloud library was undone by the next pass and never left the device.
        // The embedding model and its size stay with the shared copy: its vectors were made with them.
        let savedLater = secondary.settingsEditedAt.map { $0 > primary.settingsEditedAt ?? .distantPast } ?? false
        if savedLater {
            merged.name = secondary.name
            merged.icon = secondary.icon
            merged.colorHex = secondary.colorHex
            merged.description = secondary.description
            merged.retrievalConfig = secondary.retrievalConfig
            merged.autoAdaptDimension = secondary.autoAdaptDimension
            merged.autoTagOnIngestion = secondary.autoTagOnIngestion
            merged.preferredTranslationLanguage = secondary.preferredTranslationLanguage
            merged.chunkingDirective = secondary.chunkingDirective
            merged.settingsEditedAt = secondary.settingsEditedAt
        }
        let settled = merged.settingsEditedAt != nil
        if !settled, merged.description?.isEmpty != false {
            merged.description = secondary.description
        }
        merged.totalDocuments = max(primary.totalDocuments, secondary.totalDocuments)
        merged.totalChunks = max(primary.totalChunks, secondary.totalChunks)
        merged.dbSizeBytes = max(primary.dbSizeBytes, secondary.dbSizeBytes)
        merged.lastIndexedAt = [primary.lastIndexedAt, secondary.lastIndexedAt].compactMap { $0 }.max()
        if !settled, merged.autoTagOnIngestion == nil {
            merged.autoTagOnIngestion = secondary.autoTagOnIngestion
        }
        if !settled, merged.preferredTranslationLanguage == nil {
            merged.preferredTranslationLanguage = secondary.preferredTranslationLanguage
        }
        if !settled, merged.chunkingDirective == nil {
            merged.chunkingDirective = secondary.chunkingDirective
        }
        merged.lastSelfTuneAt = [primary.lastSelfTuneAt, secondary.lastSelfTuneAt].compactMap { $0 }.max()
        return merged
    }

    @concurrent nonisolated func mergeDocuments(
        _ sourcedDocuments: [SourcedDocument], into root: URL, alsoNamed: [NamedFile] = []
    ) async throws -> [Document] {
        try await mergeDocumentsWithAliases(sourcedDocuments, into: root, alsoNamed: alsoNamed).documents
    }

    /// Joins the records and puts each document's file in `root`. The record `root` had says where its file is there, so
    /// one document can have two names, one here and one in iCloud. `alsoNamed` is what other records in `root` name.
    @concurrent nonisolated func mergeDocumentsWithAliases(
        _ sourcedDocuments: [SourcedDocument], into root: URL, alsoNamed: [NamedFile] = []
    ) async throws -> DocumentMergeResult {
        var orderedIds: [UUID] = []
        var byId: [UUID: Document] = [:]
        var duplicateKeyToId: [String: UUID] = [:]
        var sourceToCanonical: [UUID: UUID] = [:]

        var names = DocumentFileNames(alsoNamed)
        for sourced in sourcedDocuments where sourced.sourceRoot.standardizedFileURL == root.standardizedFileURL {
            if let path = sourced.document.storageRelativePath, names.path(of: sourced.document.id) == nil {
                names.give(path, to: sourced.document.id, hash: sourced.document.fileHash)
            }
        }

        for sourcedDocument in sourcedDocuments {
            let document = sourcedDocument.document
            let duplicateKey = documentDuplicateKey(for: document)
            let existing = byId[document.id] ?? duplicateKey.flatMap { duplicateKeyToId[$0] }.flatMap { byId[$0] }
            let id = existing?.id ?? document.id

            // Two records of one file become one: the name whose file is there stays.
            if id != document.id, let kept = names.path(of: id), let other = names.path(of: document.id),
                !ubiquitousItemExists(at: root.appendingPathComponent(kept)),
                ubiquitousItemExists(at: root.appendingPathComponent(other)) {
                names.give(other, to: id, hash: document.fileHash)
            }
            try await placeFile(of: document, as: id, from: sourcedDocument.sourceRoot, into: root, names: &names)

            let merged = existing.map { mergeDocument(primary: $0, secondary: document) } ?? document
            if existing?.id == nil { orderedIds.append(id) }
            byId[id] = merged
            if let key = documentDuplicateKey(for: merged) { duplicateKeyToId[key] = id }
            sourceToCanonical[document.id] = id
        }

        let placed = orderedIds.compactMap { byId[$0] }.map { document -> Document in
            guard let path = names.path(of: document.id) else { return document }
            return Document(
                id: document.id,
                filename: document.filename,
                fileURL: root.appendingPathComponent(path),
                storageRelativePath: path,
                fileHash: document.fileHash,
                contentType: document.contentType,
                addedAt: document.addedAt,
                totalChunks: document.totalChunks,
                processingMetadata: document.processingMetadata,
                containerId: document.containerId,
                contentTags: document.contentTags
            )
        }
        let mergedDocuments = placed.sorted { lhs, rhs in
            if lhs.addedAt != rhs.addedAt {
                return lhs.addedAt < rhs.addedAt
            }
            return lhs.filename.localizedCaseInsensitiveCompare(rhs.filename) == .orderedAscending
        }

        for document in mergedDocuments {
            sourceToCanonical[document.id] = document.id
        }

        return DocumentMergeResult(documents: mergedDocuments, sourceToCanonical: sourceToCanonical)
    }

    /// Finds a document's file its name in `root` and copies it there when it's missing. Never writes over a file.
    ///
    /// Through 5.9 the name alone decided. Two devices that each added a different "Lease.pdf" gave both documents one
    /// file: the second never reached iCloud, opened as the first, and deleting either removed the only copy of the
    /// other (found 2026-12-24).
    @concurrent nonisolated private func placeFile(
        of document: Document, as id: UUID, from sourceRoot: URL, into root: URL, names: inout DocumentFileNames
    ) async throws {
        let isOwnRecord = sourceRoot.standardizedFileURL == root.standardizedFileURL
        let source = resolvedDocumentSourceURL(for: document, sourceRoot: sourceRoot)

        if let path = names.path(of: id) {
            guard !isOwnRecord, let source else { return }
            let file = root.appendingPathComponent(path)
            if names.isFree(path, for: id, hash: document.fileHash) {
                if !ubiquitousItemExists(at: file) { try await copyItem(at: source, to: file, onlyIfAbsent: true) }
                return
            }
            // 5.9 gave another document's file this name too. The one whose file isn't there gets a name of its own.
            guard let hash = document.fileHash, await contentsHash(of: source) == hash else { return }
            if ubiquitousItemExists(at: file) {
                await ensureItemsAvailableLocally([file])
                guard let there = await contentsHash(of: file), there != hash else { return }
            }
            try await placeUnderAFreeName(document, as: id, from: source, into: root, names: &names)
            return
        }

        guard let wanted = document.storageRelativePath else {
            if let source { try await placeUnderAFreeName(document, as: id, from: source, into: root, names: &names) }
            return
        }
        let file = root.appendingPathComponent(wanted)
        let isThere = ubiquitousItemExists(at: file)
        let isFree = names.isFree(wanted, for: id, hash: document.fileHash)
        if isFree, !isThere {
            if let source { try await copyItem(at: source, to: file, onlyIfAbsent: true) }
            names.give(wanted, to: id, hash: document.fileHash)
        } else if isThere, await isTheFile(of: document, at: file, source: source, isFree: isFree) {
            names.give(wanted, to: id, hash: document.fileHash)
        } else {
            try await placeUnderAFreeName(document, as: id, from: source, into: root, names: &names)
        }
    }

    /// Whether the file under the name a document wants is the document's own.
    @concurrent nonisolated private func isTheFile(of document: Document, at file: URL, source: URL?, isFree: Bool) async -> Bool {
        await ensureItemsAvailableLocally([file])
        if let source {
            guard let here = sizeAndDate(of: source), let there = sizeAndDate(of: file), here.0 == there.0 else { return false }
            return fileManager.contentsEqual(atPath: source.path, andPath: file.path)
        }
        // Nothing to compare it with but the record's hash. Without that, only a name no other record has is taken.
        guard let hash = document.fileHash, let there = await contentsHash(of: file) else { return isFree }
        return there == hash
    }

    @concurrent nonisolated private func placeUnderAFreeName(
        _ document: Document, as id: UUID, from source: URL?, into root: URL, names: inout DocumentFileNames
    ) async throws {
        let name = document.storageRelativePath.map { ($0 as NSString).lastPathComponent } ?? document.filename
        let file = nextAvailableImportedDocumentURL(in: root, preferredFileName: name, taken: names.taken)
        guard let path = relativePath(from: root, to: file) else { return }
        if let source { try await copyItem(at: source, to: file, onlyIfAbsent: true) }
        names.give(path, to: id, hash: document.fileHash)
        Log.info(
            "[WorkspaceSync] \(document.id) is \(path) in \(root.lastPathComponent): another file has the name it wants",
            category: .ingestion)
    }

    /// The files a folder's other documents name, and those of its imports whose contents are known.
    nonisolated func otherNamedFiles(in root: URL, documents: [Document], except placed: Set<UUID>) -> [NamedFile] {
        let queue = root.appendingPathComponent("ingestion_queue.json")
        let imports = (try? Self.readJSONIfPresent(PersistedIngestionQueueStateRecord.self, from: queue))?.items ?? []
        let others = documents.filter { !placed.contains($0.id) }.compactMap { document in
            document.storageRelativePath.map { NamedFile(path: $0, hash: document.fileHash) }
        }
        return others
            + imports.compactMap { item in
                guard let path = item.storageRelativePath, let hash = item.documentHash else { return nil }
                return NamedFile(path: path, hash: hash)
            }
    }

    private typealias KnownHash = (size: Int64, modified: Date, hash: String)
    nonisolated private static let knownHashes = OSAllocatedUnfairLock(initialState: [String: KnownHash]())

    /// A file's SHA-256, read again only when its size or date changed: a pair of documents 5.9 gave one name can stay
    /// that way for as long as one file is on no device, and each pass asks.
    @concurrent nonisolated private func contentsHash(of url: URL) async -> String? {
        guard let (size, modified) = sizeAndDate(of: url) else { return nil }
        if let known = Self.knownHashes.withLock({ $0[url.path] }), known.size == size, known.modified == modified {
            return known.hash
        }
        guard let hash = try? await RAGService.computeDocumentHash(for: url) else { return nil }
        Self.knownHashes.withLock { $0[url.path] = (size, modified, hash) }
        return hash
    }

    @concurrent nonisolated func loadVectorChunks(from storageURL: URL, dimension: Int) async throws -> [DocumentChunk] {
        // Instrumentation only. Every call constructs a database, and construction reads from
        // disk: `VectorStoreRouter`, which caches stores, is not used here.
        Log.debug(
            "[WorkspaceSyncService] loadVectorChunks opening \(storageURL.lastPathComponent)",
            category: .vectorDB
        )
        let database = await MainActor.run {
            BNNSVectorDatabase(dimension: dimension, storageURL: storageURL)
        }
        let storedChunks = try await database.allChunks()
        // Files that arrived at different times load as an empty store, and what this device had was then written over
        // the rest (found 2026-12-24).
        if storedChunks.isEmpty, listsPassages(at: storageURL) { throw WorkspaceSyncError.searchIndexIncomplete }
        let embeddings = await database.getEmbeddings(forIndices: Array(storedChunks.indices))

        let chunks = zip(storedChunks, embeddings).compactMap { chunk, embedding -> DocumentChunk? in
            guard embedding.count == dimension else { return nil }
            return DocumentChunk(
                id: chunk.id,
                documentId: chunk.documentId,
                content: chunk.content,
                parentContent: chunk.parentContent,
                contextualPrefix: chunk.contextualPrefix,
                embedding: embedding,
                metadata: chunk.metadata
            )
        }
        guard chunks.count == storedChunks.count else { throw WorkspaceSyncError.searchIndexIncomplete }
        return chunks
    }

    /// Whether a store's files say it holds passages, whatever it loaded.
    nonisolated func listsPassages(at storageURL: URL) -> Bool {
        let files = BNNSVectorDatabase.binaryFileURLs(from: storageURL)
        guard fileManager.fileExists(atPath: files[0].path) else {
            // Vectors with no list yet, or the one file of the oldest versions.
            return (sizeAndDate(of: files[1])?.0 ?? 0) > 0 || (sizeAndDate(of: storageURL)?.0 ?? 0) > 4
        }
        guard let list = try? Data(contentsOf: files[0], options: .alwaysMapped) else { return true }
        return PassageFileIndex.scan(list).map { !$0.isEmpty } ?? true
    }

    nonisolated static func mergeVectorChunks(
        shared: [DocumentChunk],
        local: [DocumentChunk],
        allowedDocumentIds: Set<UUID>
    ) -> [DocumentChunk] {
        var orderedIds: [UUID] = []
        var positionOfId: [UUID: Int] = [:]
        var byId: [UUID: DocumentChunk] = [:]
        var duplicateKeyToId: [String: UUID] = [:]

        // Where both copies hold the same passage (one id, or one document, place and text), the newer copy stays, and
        // the iCloud copy when they were made at the same moment (5.8, 2026-11-18, at the owner's word for this file
        // after the trace below). A rebuild in place keeps a passage's id and text and gives it a new vector
        // (`DocumentChunk.reembedded`). The first copy met used to stay, and the iCloud copy is met first, so each
        // pass after a rebuild wrote the iCloud copy's old vectors back over the rebuilt ones and the iCloud copy never
        // changed: on the owner's iPhone on 2026-11-14 a library's 126 passages were re-embedded for the Granite model
        // at 16:43:06, and at 16:43:10 the pass rewrote the local store and found "Shared vector store already current".
        // Through 2026-11-18 its questions scored 0.045 against the passage naming their subject (Gate E's qryMax).
        func replace(_ heldId: UUID, with chunk: DocumentChunk) {
            guard let held = byId[heldId] else { return }
            let position = positionOfId[heldId] ?? orderedIds.count
            byId[heldId] = nil
            positionOfId[heldId] = nil
            if position < orderedIds.count { orderedIds[position] = chunk.id } else { orderedIds.append(chunk.id) }
            positionOfId[chunk.id] = position
            byId[chunk.id] = chunk
            let heldKey = vectorChunkDuplicateKey(for: held)
            if duplicateKeyToId[heldKey] == heldId { duplicateKeyToId[heldKey] = nil }
            duplicateKeyToId[vectorChunkDuplicateKey(for: chunk)] = chunk.id
        }

        func ingest(_ chunks: [DocumentChunk]) {
            for chunk in chunks where allowedDocumentIds.contains(chunk.documentId) {
                if let held = byId[chunk.id] {
                    if chunk.metadata.createdAt > held.metadata.createdAt { replace(chunk.id, with: chunk) }
                    continue
                }

                let duplicateKey = vectorChunkDuplicateKey(for: chunk)
                if let existingId = duplicateKeyToId[duplicateKey], let held = byId[existingId] {
                    if chunk.metadata.createdAt > held.metadata.createdAt { replace(existingId, with: chunk) }
                    continue
                }

                positionOfId[chunk.id] = orderedIds.count
                orderedIds.append(chunk.id)
                byId[chunk.id] = chunk
                duplicateKeyToId[duplicateKey] = chunk.id
            }
        }

        ingest(shared)
        ingest(local)

        // One document, one set of passages (5.8, 2026-11-13, at the owner's word for this file). A rebuild gives a
        // document new passages with new ids and often other text, so neither test above matched them to the old ones
        // and a library rebuilt on one device kept both sets once it met the old copy: the owner's Library 6 held
        // 16,554 passages for 37 documents, 8,324 of them from before the rebuild with the old model's vectors. Only
        // each document's newest run of passages stays (`PassageGenerations`), which also repairs a store that
        // already holds both: the next pass finds the stores differ from the merge and rewrites them.
        let union = orderedIds.compactMap { byId[$0] }
        let newest = PassageGenerations.newest(of: union)
        if newest.removed > 0 {
            Log.warning(
                "[WorkspaceSyncService] Merge left out \(newest.removed) passage(s) from before a rebuild; \(newest.kept.count) kept",
                category: .vectorDB)
            VerificationJournal.record(
                "sync.oldPassagesRemoved", ["removed": "\(newest.removed)", "kept": "\(newest.kept.count)"])
        }
        return newest.kept.sorted { lhs, rhs in
            if lhs.documentId != rhs.documentId {
                return lhs.documentId.uuidString < rhs.documentId.uuidString
            }
            return lhs.metadata.chunkIndex < rhs.metadata.chunkIndex
        }
    }

    nonisolated private static func vectorChunkDuplicateKey(for chunk: DocumentChunk) -> String {
        "\(chunk.documentId.uuidString)|\(chunk.metadata.chunkIndex)|\(chunk.content)"
    }

    nonisolated func applyingDocumentAliases(to chunks: [DocumentChunk], aliases: [UUID: UUID]) -> [DocumentChunk] {
        chunks.map { chunk in
            guard let canonicalDocumentId = aliases[chunk.documentId], canonicalDocumentId != chunk.documentId else {
                return chunk
            }

            return DocumentChunk(
                id: chunk.id,
                documentId: canonicalDocumentId,
                content: chunk.content,
                parentContent: chunk.parentContent,
                contextualPrefix: chunk.contextualPrefix,
                embedding: chunk.embedding,
                metadata: chunk.metadata
            )
        }
    }

    /// A document's file in one folder. A record with a path means that file and no other: this device's file of the same
    /// name can be another document's.
    nonisolated func resolvedDocumentSourceURL(for document: Document, sourceRoot: URL) -> URL? {
        let url = document.storageRelativePath.map { sourceRoot.appendingPathComponent($0) } ?? document.fileURL
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    nonisolated func mergeDocument(primary: Document, secondary: Document) -> Document {
        let primaryScore = documentQualityScore(primary)
        let secondaryScore = documentQualityScore(secondary)
        let preferred = secondaryScore > primaryScore ? secondary : primary
        let fallback = preferred.id == primary.id ? secondary : primary

        return Document(
            id: primary.id,
            filename: preferred.filename,
            fileURL: preferred.fileURL,
            storageRelativePath: preferred.storageRelativePath ?? fallback.storageRelativePath,
            fileHash: preferred.fileHash ?? fallback.fileHash,
            contentType: preferred.contentType,
            addedAt: min(primary.addedAt, secondary.addedAt),
            totalChunks: max(primary.totalChunks, secondary.totalChunks),
            processingMetadata: preferred.processingMetadata ?? fallback.processingMetadata,
            containerId: primary.containerId ?? secondary.containerId,
            contentTags: mergeContentTags(primary.contentTags, secondary.contentTags)
        )
    }

    nonisolated private func documentQualityScore(_ document: Document) -> Int {
        var score = document.totalChunks * 100
        if document.processingMetadata != nil { score += 40 }
        if document.storageRelativePath != nil { score += 20 }
        if document.fileHash != nil { score += 10 }
        score += document.contentTags?.count ?? 0
        return score
    }

    nonisolated private func mergeContentTags(_ lhs: [String]?, _ rhs: [String]?) -> [String]? {
        let merged = Array(Set((lhs ?? []) + (rhs ?? []))).sorted()
        return merged.isEmpty ? nil : merged
    }

    nonisolated func documentDuplicateKey(for document: Document) -> String? {
        if let fileHash = document.fileHash {
            return "hash:\(document.containerId?.uuidString ?? "global"):\(fileHash)"
        }

        // Not by its path: two different documents can have one (`placeFile`), and joined they were one document less.
        return nil
    }

    nonisolated func mergeIngestionQueue(
        shared: PersistedIngestionQueueStateRecord?,
        local: PersistedIngestionQueueStateRecord?,
        includeLocalItems: Bool = true
    ) -> PersistedIngestionQueueStateRecord {
        let now = Date()
        let mergedTombstones = IngestionQueueTombstonePolicy.merged(
            shared?.tombstones ?? [],
            local?.tombstones ?? []
        )
        let tombstonedIDs = Set(mergedTombstones.map(\.id))
        var orderedIds: [UUID] = []
        var itemsById: [UUID: IngestionItem] = [:]
        var itemKeyToId: [String: UUID] = [:]
        var contextById: [UUID: IngestionContext] = [:]

        func ingest(_ state: PersistedIngestionQueueStateRecord?) {
            guard let state else { return }
            let stateContextMap = Dictionary(state.contexts.map { ($0.id, $0.context) }, uniquingKeysWith: { first, _ in first })

            for item in state.items {
                guard !tombstonedIDs.contains(item.id) else { continue }
                if item.stage.isTerminal {
                    if let finishedAt = item.finishedAt, now.timeIntervalSince(finishedAt) > 900 {
                        continue
                    }
                }
                // A failed import kept until the person retries or discards it is its own device's, whose file can be the
                // only copy. Joined with another device's row for the same file, it went when that one had ended.
                let itemKey = RAGService.isSavedFailure(item) ? "failed:\(item.id.uuidString)" : ingestionDuplicateKey(for: item)
                if let existingId = itemKeyToId[itemKey] ?? itemsById[item.id]?.id, let existingItem = itemsById[existingId] {
                    let preferred = preferredIngestionItem(primary: existingItem, secondary: item, now: now)
                    itemsById[existingId] = preferredIngestionItemMaterialized(primaryId: existingId, preferred: preferred)
                    contextById[existingId] = stateContextMap[preferred.id] ?? contextById[existingId] ?? .userInitiated
                } else {
                    orderedIds.append(item.id)
                    itemsById[item.id] = item
                    itemKeyToId[itemKey] = item.id
                    contextById[item.id] = stateContextMap[item.id] ?? .userInitiated
                }
            }
        }

        ingest(shared)
        if includeLocalItems {
            ingest(local)
        }

        let mergedItems = orderedIds.compactMap { itemsById[$0] }
        let mergedContexts = mergedItems.map {
            PersistedIngestionContextRecord(id: $0.id, context: contextById[$0.id] ?? .userInitiated)
        }

        return PersistedIngestionQueueStateRecord(
            items: mergedItems,
            contexts: mergedContexts,
            tombstones: mergedTombstones,
            updatedAt: max(shared?.updatedAt ?? .distantPast, local?.updatedAt ?? .distantPast)
        )
    }

    nonisolated func synchronizeIngestionQueue(
        localRoot: URL,
        sharedRoot: URL,
        syncedContainerIDs: Set<UUID>,
        containerAliases: [UUID: UUID],
        strategy: SyncResolutionStrategy,
        deletedLibraries: Set<UUID> = []
    ) throws {
        let localQueueURL = localRoot.appendingPathComponent("ingestion_queue.json")
        let sharedQueueURL = sharedRoot.appendingPathComponent("ingestion_queue.json")
        let localQueueOnDisk = try Self.readJSONIfPresent(PersistedIngestionQueueStateRecord.self, from: localQueueURL)
        let sharedQueueOnDisk = try Self.readJSONIfPresent(PersistedIngestionQueueStateRecord.self, from: sharedQueueURL)
        let localQueue = applyingContainerAliases(to: localQueueOnDisk, aliases: containerAliases)
        let sharedQueue = applyingContainerAliases(to: sharedQueueOnDisk, aliases: containerAliases)

        let localOnlyQueue = filterIngestionQueue(localQueue, mode: .excluding(syncedContainerIDs))
        let localSyncedQueue = filterIngestionQueue(localQueue, mode: .including(syncedContainerIDs))
        let sharedSyncedQueue = filterIngestionQueue(sharedQueue, mode: .including(syncedContainerIDs))

        let mergedSyncedQueue: PersistedIngestionQueueStateRecord?
        switch strategy {
        case .mergeLibraries:
            let merged = mergeIngestionQueue(shared: sharedSyncedQueue, local: localSyncedQueue)
            mergedSyncedQueue = merged.isEmpty ? nil : merged
        case .useICloudWorkspace, .importExistingICloudLibraries:
            let merged = mergeIngestionQueue(
                shared: sharedSyncedQueue,
                local: localSyncedQueue,
                includeLocalItems: false
            )
            mergedSyncedQueue = merged.isEmpty ? nil : merged
        }

        let finalLocalQueue = mergeIngestionQueue(shared: localOnlyQueue, local: mergedSyncedQueue)

        // A pass that changed no work writes nothing. Each root is compared with what was read from
        // it, before aliases, so a library merge that remaps a container id still writes. Until
        // 2026-11-18 both copies were written on every pass (the iCloud one is the copy the
        // metadata query sees), and `updatedAt` plus the order of
        // tombstones that tie on `discardedAt` made the bytes differ each time, so the
        // identical-bytes check in `writeJSON` alone could not stop the rewrite.
        let nothingToWrite = finalLocalQueue.isEmpty && localQueueOnDisk?.isEmpty != false
        if !nothingToWrite, !Self.ingestionQueueStatesHoldTheSameWork(finalLocalQueue, localQueueOnDisk) {
            try writeQueue(finalLocalQueue, workedOutFrom: localQueueOnDisk, aliases: containerAliases, to: localQueueURL)
        }

        // Imports waiting in a library this device doesn't sync stay in iCloud's queue, unless it was deleted.
        var publishedQueue = mergedSyncedQueue
        if let theirs = filterIngestionQueue(sharedQueue, mode: .excluding(syncedContainerIDs.union(deletedLibraries))) {
            publishedQueue = mergeIngestionQueue(shared: theirs, local: mergedSyncedQueue)
        }
        if let publishedQueue {
            if !Self.ingestionQueueStatesHoldTheSameWork(publishedQueue, sharedQueueOnDisk) {
                try writeQueue(publishedQueue, workedOutFrom: sharedQueueOnDisk, aliases: containerAliases, to: sharedQueueURL)
            }
        } else if let sharedQueueOnDisk, !sharedQueueOnDisk.isEmpty {
            // Emptied, not removed: every row in it is done, discarded, or of a deleted library.
            try writeQueue(
                PersistedIngestionQueueStateRecord(items: [], contexts: [], tombstones: [], updatedAt: sharedQueueOnDisk.updatedAt),
                workedOutFrom: sharedQueueOnDisk, aliases: containerAliases, to: sharedQueueURL)
        }
    }

    /// Writes a queue worked out from an earlier read of the file. When the file says something else by now, as after a
    /// file was added to the queue meanwhile, the two are joined, so that row isn't written away.
    nonisolated private func writeQueue(
        _ queue: PersistedIngestionQueueStateRecord, workedOutFrom read: PersistedIngestionQueueStateRecord?,
        aliases: [UUID: UUID], to url: URL
    ) throws {
        try Self.coordinatedMergeData(at: url) { existing in
            let there = try existing.map { try JSONDecoder().decode(PersistedIngestionQueueStateRecord.self, from: $0) }
            guard let now = there, !Self.ingestionQueueStatesHoldTheSameWork(now, read) else { return try Self.sortedJSON(queue) }
            return try Self.sortedJSON(
                mergeIngestionQueue(shared: queue, local: applyingContainerAliases(to: now, aliases: aliases)))
        }
    }

    /// Whether two queue states hold the same items, contexts and tombstones, ignoring
    /// `updatedAt` and the order of each list. `updatedAt` moves whenever any device saves the
    /// queue, and the lists are rebuilt from dictionaries and merges, so neither says whether the
    /// work in the queue changed. A missing state never matches, so a first write always happens.
    ///
    /// Compared as the encoded bytes (sorted keys, as `writeJSON` writes them) of a canonical copy
    /// of each, with the lists sorted by id and `updatedAt` fixed, so every field of every item,
    /// context and tombstone counts and nothing else does.
    nonisolated static func ingestionQueueStatesHoldTheSameWork(
        _ computed: PersistedIngestionQueueStateRecord,
        _ onDisk: PersistedIngestionQueueStateRecord?
    ) -> Bool {
        guard let onDisk else { return false }
        guard computed.items.count == onDisk.items.count,
              computed.contexts.count == onDisk.contexts.count,
              computed.tombstones.count == onDisk.tombstones.count
        else { return false }

        func canonical(_ state: PersistedIngestionQueueStateRecord) -> Data? {
            let ordered = PersistedIngestionQueueStateRecord(
                items: state.items.sorted { $0.id.uuidString < $1.id.uuidString },
                contexts: state.contexts.sorted { $0.id.uuidString < $1.id.uuidString },
                tombstones: state.tombstones.sorted { $0.id.uuidString < $1.id.uuidString },
                updatedAt: .distantPast
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try? encoder.encode(ordered)
        }

        guard let lhs = canonical(computed), let rhs = canonical(onDisk) else { return false }
        return lhs == rhs
    }


    nonisolated private func filterIngestionQueue(
        _ state: PersistedIngestionQueueStateRecord?,
        mode: QueueFilterMode
    ) -> PersistedIngestionQueueStateRecord? {
        guard let state else { return nil }

        let filteredItems = state.items.filter { item in
            guard let containerId = item.containerId else {
                switch mode {
                case .including:
                    return false
                case .excluding:
                    return true
                }
            }

            switch mode {
            case let .including(containerIDs):
                return containerIDs.contains(containerId)
            case let .excluding(containerIDs):
                return !containerIDs.contains(containerId)
            }
        }

        let filteredContexts = state.contexts.filter { context in
            filteredItems.contains(where: { $0.id == context.id })
        }
        let filteredTombstones = state.tombstones.filter { tombstone in
            guard let containerId = tombstone.containerId else {
                switch mode {
                case .including:
                    return false
                case .excluding:
                    return true
                }
            }

            switch mode {
            case let .including(containerIDs):
                return containerIDs.contains(containerId)
            case let .excluding(containerIDs):
                return !containerIDs.contains(containerId)
            }
        }

        let filteredState = PersistedIngestionQueueStateRecord(
            items: filteredItems,
            contexts: filteredContexts,
            tombstones: filteredTombstones,
            updatedAt: state.updatedAt
        )
        return filteredState.isEmpty ? nil : filteredState
    }

    nonisolated func filterIngestionQueueExcludingContainers(
        _ state: PersistedIngestionQueueStateRecord?,
        containerIDs: Set<UUID>,
        defaultContainerId: UUID?
    ) -> PersistedIngestionQueueStateRecord? {
        guard let state else { return nil }

        let filteredItems = state.items.filter { item in
            guard let resolvedContainerId = item.containerId ?? defaultContainerId else {
                return true
            }

            return !containerIDs.contains(resolvedContainerId)
        }

        let filteredContexts = state.contexts.filter { context in
            filteredItems.contains(where: { $0.id == context.id })
        }
        let filteredTombstones = state.tombstones.filter { tombstone in
            guard let resolvedContainerId = tombstone.containerId ?? defaultContainerId else {
                return true
            }
            return !containerIDs.contains(resolvedContainerId)
        }

        let filteredState = PersistedIngestionQueueStateRecord(
            items: filteredItems,
            contexts: filteredContexts,
            tombstones: filteredTombstones,
            updatedAt: state.updatedAt
        )
        return filteredState.isEmpty ? nil : filteredState
    }

    /// Libraries with an import this device has not finished: running, paused, or waiting to
    /// be continued after the app was ended.
    ///
    /// While an import is unfinished its passages are already in the library's vector store
    /// and its document is not in `documents_metadata.json` (`RAGService` saves the record
    /// last). `synchronizeVectorStore` works from the documents: it reads every passage of the
    /// store, keeps the ones whose document it knows, and writes the store back when that
    /// differs from what is on disk. So a pass during an import decodes the whole store to
    /// decide nothing (a device trace of 2026-10-10 holds 135 such reads of one store growing
    /// to 144,247 passages, 381 MB on disk), and in a library that has other documents it
    /// writes the store back without the passages being imported.
    ///
    /// An item another device holds the lease on is that device's import and its passages are
    /// in that device's store, so it is not listed.
    nonisolated static func librariesWithUnfinishedImports(
        in queue: PersistedIngestionQueueStateRecord?,
        deviceID: String,
        defaultContainerId: UUID?
    ) -> Set<UUID> {
        guard let queue else { return [] }
        var libraries = Set<UUID>()
        for item in queue.items where !item.stage.isTerminal {
            if let owner = item.leaseOwnerDeviceId, owner != deviceID { continue }
            if let library = item.containerId ?? defaultContainerId {
                libraries.insert(library)
            }
        }
        return libraries
    }

}
