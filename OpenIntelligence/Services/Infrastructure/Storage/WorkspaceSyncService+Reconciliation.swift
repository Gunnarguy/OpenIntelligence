//
//  WorkspaceSyncService+Reconciliation.swift
//  OpenIntelligence
//
//  Part of WorkspaceSyncService, moved from WorkspaceSyncService.swift on 2026-11-05 (5.8 split); only access keywords changed.
//
import Combine
import CryptoKit
@preconcurrency import Foundation
import os

extension WorkspaceSyncService {
    /// With the folder their files are in, two records of one file keep the name whose file is there.
    nonisolated func deduplicatedDocuments(_ documents: [Document], in root: URL? = nil) -> [Document] {
        var orderedIDs: [UUID] = []
        var documentsByID: [UUID: Document] = [:]
        var duplicateKeyToID: [String: UUID] = [:]

        for document in documents {
            if let existing = documentsByID[document.id] {
                let merged = mergeDocument(primary: existing, secondary: document)
                documentsByID[document.id] = merged
                if let duplicateKey = documentDuplicateKey(for: merged) {
                    duplicateKeyToID[duplicateKey] = document.id
                }
                continue
            }

            if let duplicateKey = documentDuplicateKey(for: document),
               let existingID = duplicateKeyToID[duplicateKey],
               let existing = documentsByID[existingID] {
                let merged = joinedRecord(of: existing, and: document, in: root)
                documentsByID[existingID] = merged
                if let mergedDuplicateKey = documentDuplicateKey(for: merged) {
                    duplicateKeyToID[mergedDuplicateKey] = existingID
                }
                continue
            }

            orderedIDs.append(document.id)
            documentsByID[document.id] = document
            if let duplicateKey = documentDuplicateKey(for: document) {
                duplicateKeyToID[duplicateKey] = document.id
            }
        }

        return sortedDocuments(orderedIDs.compactMap { documentsByID[$0] })
    }

    /// The better record of the two decided which name stayed, and it could be one with no file.
    nonisolated private func joinedRecord(of first: Document, and second: Document, in root: URL?) -> Document {
        let joined = mergeDocument(primary: first, secondary: second)
        guard let root, let path = joined.storageRelativePath,
            !ubiquitousItemExists(at: root.appendingPathComponent(path)),
            let other = [first, second].compactMap(\.storageRelativePath).first(where: {
                $0 != path && ubiquitousItemExists(at: root.appendingPathComponent($0))
            })
        else { return joined }
        return Document(
            id: joined.id,
            filename: joined.filename,
            fileURL: root.appendingPathComponent(other),
            storageRelativePath: other,
            fileHash: joined.fileHash,
            contentType: joined.contentType,
            addedAt: joined.addedAt,
            totalChunks: joined.totalChunks,
            processingMetadata: joined.processingMetadata,
            containerId: joined.containerId,
            contentTags: joined.contentTags
        )
    }

    nonisolated func applyingContainerAliases(to documents: [Document], aliases: [UUID: UUID]) -> [Document] {
        documents.map { applyingContainerAliases(to: $0, aliases: aliases) }
    }

    nonisolated func applyingContainerAliases(to document: Document, aliases: [UUID: UUID]) -> Document {
        guard let containerId = document.containerId,
              let canonicalID = aliases[containerId],
              canonicalID != containerId
        else {
            return document
        }

        return Document(
            id: document.id,
            filename: document.filename,
            fileURL: document.fileURL,
            storageRelativePath: document.storageRelativePath,
            fileHash: document.fileHash,
            contentType: document.contentType,
            addedAt: document.addedAt,
            totalChunks: document.totalChunks,
            processingMetadata: document.processingMetadata,
            containerId: canonicalID,
            contentTags: document.contentTags
        )
    }

    nonisolated func applyingContainerAliases(
        to state: PersistedIngestionQueueStateRecord?,
        aliases: [UUID: UUID]
    ) -> PersistedIngestionQueueStateRecord? {
        guard let state else { return nil }

        let remappedItems = state.items.map { item in
            applyingContainerAliases(to: item, aliases: aliases)
        }
        let remappedTombstones = state.tombstones.map { tombstone in
            IngestionQueueTombstone(
                id: tombstone.id,
                containerId: tombstone.containerId.flatMap { aliases[$0] ?? $0 },
                discardedAt: tombstone.discardedAt
            )
        }

        let normalizedState = PersistedIngestionQueueStateRecord(
            items: remappedItems,
            contexts: state.contexts,
            tombstones: remappedTombstones,
            updatedAt: state.updatedAt
        )

        let merged = mergeIngestionQueue(shared: nil, local: normalizedState)
        return merged.isEmpty ? nil : merged
    }

    nonisolated func applyingContainerAliases(to item: IngestionItem, aliases: [UUID: UUID]) -> IngestionItem {
        guard let containerId = item.containerId,
              let canonicalID = aliases[containerId],
              canonicalID != containerId
        else {
            return item
        }

        return IngestionItem(
            id: item.id,
            url: item.url,
            storageRelativePath: item.storageRelativePath,
            containerId: canonicalID,
            documentHash: item.documentHash,
            leaseOwnerDeviceId: item.leaseOwnerDeviceId,
            leaseExpiresAt: item.leaseExpiresAt,
            lastLeaseHeartbeatAt: item.lastLeaseHeartbeatAt,
            stage: item.stage,
            detail: item.detail,
            progress: item.progress,
            startedAt: item.startedAt,
            finishedAt: item.finishedAt,
            errorMessage: item.errorMessage,
            metrics: item.metrics
        )
    }

    nonisolated func matchingSharedContainerIDs(for targetContainer: KnowledgeContainer, in containers: [KnowledgeContainer]) -> Set<UUID> {
        let normalizedTargetContainer = normalizeSharedContainer(targetContainer)

        return Set(containers.compactMap { container in
            let normalizedContainer = normalizeSharedContainer(container)

            if normalizedContainer.id == normalizedTargetContainer.id {
                return normalizedContainer.id
            }

            return nil
        })
    }

    nonisolated func containerMergeKey(for container: KnowledgeContainer) -> String? {
        guard container.syncMode == .iCloudShared else { return nil }

        // Shared-library identity must be stable and library-specific.
        // Using the display name caused unrelated libraries like "General"
        // on two devices to merge into one iCloud library.
        return container.id.uuidString.lowercased()
    }

    nonisolated func uniqueContainerIDs(_ ids: [UUID]) -> [UUID] {
        var seen: Set<UUID> = []
        return ids.filter { seen.insert($0).inserted }
    }

    nonisolated func jsonEncodedValuesMatch<T: Encodable>(_ lhs: T, _ rhs: T) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        guard let lhsData = try? encoder.encode(lhs),
              let rhsData = try? encoder.encode(rhs)
        else {
            return false
        }

        return lhsData == rhsData
    }

    nonisolated func modificationDate(for url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Materialize iCloud items, returning the ones that exist in iCloud but could not be downloaded.
    ///
    /// The previous implementation guarded on `fileExists` before doing anything,
    /// which skipped precisely the files that needed downloading: an evicted or
    /// not-yet-downloaded iCloud item is represented on disk by a
    /// `.<name>.icloud` placeholder, so `fileExists` at the item's own path is
    /// `false`. Nothing was ever requested, and callers then read the item as
    /// missing. Callers that treat "missing" as "empty" must inspect the return
    /// value rather than assume success.
    @discardableResult
    @concurrent nonisolated func ensureItemsAvailableLocally(_ urls: [URL], timeout: TimeInterval = 20) async -> [URL] {
        var seenPaths: Set<String> = []
        var urlsToDownload: [URL] = []

        for url in urls {
            let standardizedURL = url.standardizedFileURL
            guard seenPaths.insert(standardizedURL.path).inserted else { continue }
            guard ubiquitousItemExists(at: standardizedURL) else { continue }

            // Already materialized and current: nothing to wait on.
            if fileManager.fileExists(atPath: standardizedURL.path),
               !ubiquitousPlaceholderExists(for: standardizedURL),
               let values = try? standardizedURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
               values.ubiquitousItemDownloadingStatus == .current {
                continue
            }

            try? fileManager.startDownloadingUbiquitousItem(at: standardizedURL)
            urlsToDownload.append(standardizedURL)
        }

        guard !urlsToDownload.isEmpty else { return [] }

        return await withTaskGroup(of: URL?.self) { group in
            for url in urlsToDownload {
                group.addTask {
                    do {
                        try await Self.ensureItemAvailableLocally(at: url, timeout: timeout)
                        return nil
                    } catch {
                        return url
                    }
                }
            }

            var unavailable: [URL] = []
            for await failure in group {
                if let failure { unavailable.append(failure) }
            }
            return unavailable
        }
    }

    /// The placeholder iCloud leaves in place of an evicted file's contents.
    nonisolated private func ubiquitousPlaceholderURL(for url: URL) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).icloud")
    }

    nonisolated func ubiquitousPlaceholderExists(for url: URL) -> Bool {
        fileManager.fileExists(atPath: ubiquitousPlaceholderURL(for: url).path)
    }

    /// True when the item exists in iCloud, whether or not its contents are on this device.
    ///
    /// `FileManager.fileExists` alone answers "are the bytes here", which is a
    /// different question and the wrong one for deciding whether data exists.
    nonisolated func ubiquitousItemExists(at url: URL) -> Bool {
        if ubiquitousPlaceholderExists(for: url) { return true }
        return fileManager.fileExists(atPath: url.path)
    }

    @concurrent nonisolated func ensureSourcedDocumentsAvailableLocally(_ sourcedDocuments: [SourcedDocument]) async {
        let urls = sourcedDocuments.compactMap { sourced in
            sourced.document.storageRelativePath.map(sourced.sourceRoot.appendingPathComponent)
        }.filter { ubiquitousItemExists(at: $0) }
        await ensureItemsAvailableLocally(urls)
    }

    nonisolated func containerIdFromArtifactName(_ name: String) -> UUID? {
        if name.hasPrefix("vector_database_") {
            let suffixes = ["_meta.json", "_vectors.bin", "_norms.bin", ".json"]
            let remainder = String(name.dropFirst("vector_database_".count))
            for suffix in suffixes where remainder.hasSuffix(suffix) {
                let idString = String(remainder.dropLast(suffix.count))
                if let containerId = UUID(uuidString: idString) {
                    return containerId
                }
            }
        }

        let prefixes = ["chat_history_", "transcript_", "conversation_memory_"]

        for prefix in prefixes where name.hasPrefix(prefix) {
            let suffix = String(name.dropFirst(prefix.count))
            let idString = suffix.replacingOccurrences(of: ".json", with: "")
            if let containerId = UUID(uuidString: idString) {
                return containerId
            }
        }

        return nil
    }

    nonisolated func ingestionDuplicateKey(for item: IngestionItem) -> String {
        let containerKey = item.containerId?.uuidString ?? "local"

        if let documentHash = item.documentHash {
            return "hash:\(containerKey):\(documentHash)"
        }

        if let relativePath = item.storageRelativePath {
            return "path:\(containerKey):\(relativePath)"
        }

        return "id:\(containerKey):\(item.id.uuidString)"
    }

    nonisolated func preferredIngestionItem(primary: IngestionItem, secondary: IngestionItem, now: Date) -> IngestionItem {
        let primaryIsTerminal = primary.stage.isTerminal
        let secondaryIsTerminal = secondary.stage.isTerminal

        if primaryIsTerminal || secondaryIsTerminal {
            if primaryIsTerminal && !secondaryIsTerminal {
                // Same ID means they are the same ingestion attempt. Terminal wins.
                // Different IDs means the active one is a new retry attempt. Active wins.
                return primary.id == secondary.id ? primary : secondary
            } else if !primaryIsTerminal && secondaryIsTerminal {
                return primary.id == secondary.id ? secondary : primary
            } else {
                // Both are terminal. Compare finishedAt times.
                let primaryFinished = primary.finishedAt ?? .distantPast
                let secondaryFinished = secondary.finishedAt ?? .distantPast
                if primaryFinished != secondaryFinished {
                    return secondaryFinished > primaryFinished ? secondary : primary
                }
                return secondary.id.uuidString > primary.id.uuidString ? secondary : primary
            }
        }

        let primaryPriority = ingestionPriority(primary, now: now)
        let secondaryPriority = ingestionPriority(secondary, now: now)
        return secondaryPriority > primaryPriority ? secondary : primary
    }

    nonisolated func preferredIngestionItemMaterialized(primaryId: UUID, preferred: IngestionItem) -> IngestionItem {
        IngestionItem(
            id: primaryId,
            url: preferred.url,
            storageRelativePath: preferred.storageRelativePath,
            containerId: preferred.containerId,
            documentHash: preferred.documentHash,
            leaseOwnerDeviceId: preferred.leaseOwnerDeviceId,
            leaseExpiresAt: preferred.leaseExpiresAt,
            lastLeaseHeartbeatAt: preferred.lastLeaseHeartbeatAt,
            stage: preferred.stage,
            detail: preferred.detail,
            progress: preferred.progress,
            startedAt: preferred.startedAt,
            finishedAt: preferred.finishedAt,
            errorMessage: preferred.errorMessage,
            metrics: preferred.metrics
        )
    }

    nonisolated private func ingestionPriority(_ item: IngestionItem, now: Date) -> (Int, Int, Int, Int) {
        let activeLeaseScore = item.hasActiveLease(at: now) ? 1 : 0
        let stageScore: Int = {
            switch item.stage {
            case .paused: return 0
            case .queued: return 1
            case .loading: return 2
            case .transcribing: return 3
            case .extracting: return 4
            case .chunking: return 5
            case .analyzing: return 6
            case .adapting: return 7
            case .reindexing: return 8
            case .embedding: return 9
            case .indexing: return 10
            case .storing: return 11
            case .complete: return 12
            case .cancelled: return 13
            case .failed: return 14
            }
        }()
        let heartbeatScore = Int(item.lastLeaseHeartbeatAt?.timeIntervalSince1970 ?? 0)
        let progressScore = Int((item.progress ?? 0) * 1000)
        return (activeLeaseScore, stageScore, progressScore, heartbeatScore)
    }

    /// How many of these libraries the plan's limit counts: all but the app's own guide, as everywhere else
    /// (`ContainerService.countedLibraryCount`). Through 5.9 a pass counted the guide too, so a person with as many
    /// libraries as the plan allows couldn't sync any of them (found 2026-12-24).
    nonisolated func countedLibraryCount(of containers: [KnowledgeContainer]) -> Int {
        let guide = defaults.string(forKey: ContainerService.guideLibraryIdKey)
        return containers.filter { $0.id.uuidString != guide }.count
    }

    nonisolated func enforceLibraryLimit(for containers: [KnowledgeContainer]) throws {
        let limit = EntitlementStore.currentLibraryLimit(defaults: defaults)
        let counted = countedLibraryCount(of: containers)
        guard counted <= limit else {
            let tier = EntitlementStore.currentEffectiveTier(defaults: defaults)
            throw LibraryQuotaError(limit: limit, attemptedCount: counted, tier: tier)
        }
    }

    @concurrent nonisolated func resolveSharedMetadataConflictsIfNeeded(in sharedRoot: URL) async throws {
        for fileName in Self.listFileNames {
            let fileURL = sharedRoot.appendingPathComponent(fileName)
            try await resolveConflictsIfNeeded(at: fileURL, sharedRoot: sharedRoot)
        }
        try await mergeNumberedLists(in: sharedRoot)
    }

    /// Lists iCloud keeps beside the app's own as "containers 2.json": a device wrote its lists before iCloud's arrived.
    /// What only the numbered one names is added, and then it goes. Through 5.9 none was read (found 2026-12-25).
    ///
    /// One can also be years old. So a document is taken only when its file is in iCloud, a library when iCloud holds
    /// something of it, and a deletion when iCloud's own list no longer names what it deletes. A numbered list with
    /// anything not taken stays, since what it names may still arrive. The queue's are left: each device has its own
    /// imports.
    @concurrent nonisolated func mergeNumberedLists(in sharedRoot: URL) async throws {
        let names = namesInICloud(sharedRoot)
        func copies(of list: String) -> [URL] {
            let stem = String(list.dropLast(".json".count)) + " "
            return names.filter { name in
                guard name.hasPrefix(stem), name.hasSuffix(".json") else { return false }
                let number = name.dropFirst(stem.count).dropLast(".json".count)
                return !number.isEmpty && number.allSatisfy(\.isNumber)
            }.sorted().map { sharedRoot.appendingPathComponent($0) }
        }
        let lists = Self.listFileNames.filter { $0 != "ingestion_queue.json" }
        let numbered = lists.flatMap { copies(of: $0) }
        // Without the app's own two lists here, `requireICloudsLists` waits for them. One made from a numbered list would
        // end that wait.
        guard !numbered.isEmpty,
            !lists.contains(where: { ubiquitousPlaceholderExists(for: sharedRoot.appendingPathComponent($0)) }),
            ["containers.json", "documents_metadata.json"].allSatisfy({
                fileManager.fileExists(atPath: sharedRoot.appendingPathComponent($0).path)
            })
        else { return }
        let late = Set(await ensureItemsAvailableLocally(numbered, timeout: 10).map(\.lastPathComponent))

        // One that isn't here yet, or that this version can't read, stays for a later pass.
        func entries<List: Decodable & RangeReplaceableCollection>(
            _ type: List.Type, of list: String
        ) -> (all: List, files: [(ConfirmedICloudCopy.File, List)]) {
            var all = List()
            var files: [(ConfirmedICloudCopy.File, List)] = []
            for url in copies(of: list) where !late.contains(url.lastPathComponent) {
                guard let (size, modified) = sizeAndDate(of: url), let data = try? Self.coordinatedReadData(from: url),
                    let read = try? JSONDecoder().decode(type, from: data)
                else { continue }
                all.append(contentsOf: read)
                files.append((.init(url: url, size: size, modified: modified), read))
            }
            return (all, files)
        }
        let documentsURL = sharedRoot.appendingPathComponent("documents_metadata.json")
        let librariesURL = sharedRoot.appendingPathComponent("containers.json")
        let listedDocuments = try Self.readJSONIfPresent([Document].self, from: documentsURL) ?? []
        let listedLibraries = Set((try Self.readJSONIfPresent([KnowledgeContainer].self, from: librariesURL) ?? []).map(\.id.uuidString))
        let listedDocumentIds = Set(listedDocuments.map(\.id.uuidString))
        let conversations = namesInICloud(sharedRoot.appendingPathComponent("EvidenceThreads"))
        let conversationFiles = Set(
            conversations.flatMap { namesInICloud(sharedRoot.appendingPathComponent("EvidenceThreads/\($0)")) })

        // Deletions first: what they name isn't added.
        let deletedDocuments = entries([String].self, of: Self.deletedDocumentsFileName)
        let deletedLibraries = entries([String].self, of: Self.deletedLibrariesFileName)
        let movedOff = entries([String].self, of: Self.movedOffLibrariesFileName)
        let deletedThreads = entries([String].self, of: EvidenceThreadStore.deletedThreadsFileName)
        let deletedFiles = entries([DeletedDocumentFile].self, of: Self.deletedDocumentFilesFileName)
        let gone = deletedDocuments.all.filter { !listedDocumentIds.contains($0) }
        let goneLibraries = deletedLibraries.all.filter { !listedLibraries.contains($0) }
        let chosenHere = savedIds(Self.chosenForICloudDefaultsKey)
        let offICloud = movedOff.all.filter { !listedLibraries.contains($0) && !chosenHere.contains($0) }
        let goneThreads = deletedThreads.all.filter { entry in
            !conversationFiles.contains("\(entry.split(separator: "/").last ?? "").json")
        }
        if !gone.isEmpty {
            try Self.changeIds(at: sharedRoot.appendingPathComponent(Self.deletedDocumentsFileName), inICloud: true) { $0.formUnion(gone) }
        }
        if !goneLibraries.isEmpty {
            try Self.changeIds(at: sharedRoot.appendingPathComponent(Self.deletedLibrariesFileName), inICloud: true) { $0.formUnion(goneLibraries) }
        }
        if !goneThreads.isEmpty {
            try Self.changeIds(at: sharedRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName), inICloud: true) { $0.formUnion(goneThreads) }
        }
        if !offICloud.isEmpty { try changeLibrariesMovedOffICloud(in: sharedRoot) { $0.formUnion(offICloud) } }
        if !deletedFiles.all.isEmpty {
            let url = sharedRoot.appendingPathComponent(Self.deletedDocumentFilesFileName)
            try Self.coordinatedMergeData(at: url) { existing in
                let known = try existing.map { try UnreadableList.sharedEntries(ofList: [DeletedDocumentFile].self, in: $0, of: url) } ?? []
                return try Self.sortedJSON(Self.joined(known, deletedFiles.all))
            }
        }

        let originals = Set(
            namesInICloud(sharedRoot.appendingPathComponent(Self.importedDocumentsFolderName))
                .map { "\(Self.importedDocumentsFolderName)/\($0)".lowercased() })
        func onRecord(_ list: String) -> Set<String> {
            (try? Self.idsInICloud(at: sharedRoot.appendingPathComponent(list))) ?? []
        }
        let removed = Set(gone).union(onRecord(Self.deletedDocumentsFileName).subtracting(listedDocumentIds))
        let removedLibraries = Set(goneLibraries + offICloud)
            .union(onRecord(Self.deletedLibrariesFileName).union(onRecord(Self.movedOffLibrariesFileName)).subtracting(listedLibraries))
        // Each is taken once. The pass can join a document into the same one under another id, or a library into another
        // of its name. Taken again at the next pass, and joined again, the list was written each time, which starts a pass.
        let takenBefore = savedIds(Self.takenFromNumberedListsDefaultsKey)
        let listedCopies = Set(listedDocuments.compactMap { documentDuplicateKey(for: $0) })
        let documents = entries([Document].self, of: "documents_metadata.json")
        let found = documents.all.filter { document in
            !removed.contains(document.id.uuidString) && !listedDocumentIds.contains(document.id.uuidString)
                && !takenBefore.contains(document.id.uuidString)
                && document.containerId.map { removedLibraries.contains($0.uuidString) } != true
                && document.storageRelativePath.map { originals.contains($0.lowercased()) } == true
        }
        if !found.isEmpty {
            try Self.coordinatedMergeData(at: documentsURL) { existing in
                var all = try existing.map { try UnreadableList.sharedEntries(ofList: [Document].self, in: $0, of: documentsURL) } ?? []
                var known = Set(all.map(\.id))
                for document in found where known.insert(document.id).inserted { all.append(document) }
                return try Self.sortedJSON(all)
            }
            changeSavedIds(Self.takenFromNumberedListsDefaultsKey) { $0.formUnion(found.map(\.id.uuidString)) }
        }
        let held = Set((listedDocuments + found).compactMap(\.containerId))
            .union(names.compactMap { containerIdFromArtifactName($0) })
            .union(conversations.compactMap { UUID(uuidString: $0) })
        let libraries = entries([KnowledgeContainer].self, of: "containers.json")
        let foundLibraries = libraries.all.filter { library in
            let id = library.id.uuidString
            return held.contains(library.id) && !removedLibraries.contains(id) && !listedLibraries.contains(id)
                && !takenBefore.contains(id)
        }
        if !foundLibraries.isEmpty {
            try Self.coordinatedMergeData(at: librariesURL) { existing in
                var all = try existing.map {
                    try UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: $0, of: librariesURL)
                } ?? []
                var known = Set(all.map(\.id))
                for library in foundLibraries where known.insert(library.id).inserted { all.append(library) }
                return try Self.sortedJSON(all)
            }
            changeSavedIds(Self.takenFromNumberedListsDefaultsKey) { $0.formUnion(foundLibraries.map(\.id.uuidString)) }
        }

        // A numbered list goes once everything in it is in the app's own list or on record as deleted.
        let documentsThere = listedDocumentIds.union(found.map(\.id.uuidString)).union(removed)
        let librariesThere = listedLibraries.union(foundLibraries.map(\.id.uuidString)).union(removedLibraries)
        let threadsGone = Set(goneThreads)
        var done = deletedFiles.files.map(\.0)
        done += deletedDocuments.files.filter { $0.1.allSatisfy(removed.contains) }.map(\.0)
        done += deletedLibraries.files.filter { $0.1.allSatisfy(removedLibraries.contains) }.map(\.0)
        done += movedOff.files.filter { $0.1.allSatisfy(Set(offICloud).contains) }.map(\.0)
        done += deletedThreads.files.filter { $0.1.allSatisfy(threadsGone.contains) }.map(\.0)
        done += documents.files.filter { file in
            file.1.allSatisfy {
                documentsThere.contains($0.id.uuidString) || $0.containerId.map { removedLibraries.contains($0.uuidString) } == true
                    || documentDuplicateKey(for: $0).map(listedCopies.contains) == true
            }
        }.map(\.0)
        done += libraries.files.filter { $0.1.allSatisfy { librariesThere.contains($0.id.uuidString) } }.map(\.0)
        guard !done.isEmpty else { return }
        for file in done { _ = Self.removeUnchanged([file]) }
        Log.info("[WorkspaceSync] Merged \(done.count) of \(numbered.count) numbered list(s) in iCloud", category: .ingestion)
    }

    @concurrent nonisolated private func resolveConflictsIfNeeded(at url: URL, sharedRoot: URL) async throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        guard let conflictVersions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflictVersions.isEmpty else {
            return
        }

        // The versions read and merged. Only these are cleared: one still downloading, or written by a newer version,
        // waits for a later pass. Through 5.9 every version was removed, the unread ones too (found 2026-12-24).
        var settled: [NSFileVersion] = []

        switch url.lastPathComponent {
        case "containers.json":
            var collections: [[KnowledgeContainer]] = []
            for version in conflictVersions where version.hasLocalContents {
                if let data = try? Data(contentsOf: version.url),
                   let decoded = try? UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: data, of: url) {
                    collections.append(decoded)
                    settled.append(version)
                }
            }
            try Self.coordinatedMergeData(at: url) { existing in
                let now = try existing.map { try UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: $0, of: url) }
                let merged = ([now ?? []] + collections).reduce(into: [KnowledgeContainer]()) { partial, next in
                    partial = mergeContainers(shared: partial, local: next).containers
                }
                return try Self.sortedJSON(merged)
            }

        case "documents_metadata.json":
            let current = try Self.readJSONIfPresent([Document].self, from: url) ?? []
            var sourced = current.map { SourcedDocument(document: $0, sourceRoot: sharedRoot) }
            for version in conflictVersions where version.hasLocalContents {
                if let data = try? Data(contentsOf: version.url),
                   let decoded = try? UnreadableList.sharedEntries(ofList: [Document].self, in: data, of: url) {
                    sourced.append(contentsOf: decoded.map { SourcedDocument(document: $0, sourceRoot: sharedRoot) })
                    settled.append(version)
                }
            }
            let merged = try await mergeDocuments(sourced, into: sharedRoot)
            let known = Set(current.map(\.id)).union(merged.map(\.id))
            try Self.coordinatedMergeData(at: url) { existing in
                let now = try existing.map { try UnreadableList.sharedEntries(ofList: [Document].self, in: $0, of: url) } ?? []
                // One another device added while the files were compared stays too.
                return try Self.sortedJSON(merged + now.filter { !known.contains($0.id) })
            }

        case "ingestion_queue.json":
            var others: [PersistedIngestionQueueStateRecord] = []
            for version in conflictVersions where version.hasLocalContents {
                guard let data = try? Data(contentsOf: version.url) else { continue }
                // One that is here and can't be read is cleared: the device that wrote it holds its own queue.
                settled.append(version)
                if let decoded = try? JSONDecoder().decode(PersistedIngestionQueueStateRecord.self, from: data) {
                    others.append(decoded)
                }
            }
            if !others.isEmpty {
                try Self.coordinatedMergeData(at: url) { existing in
                    let now = try existing.map { try JSONDecoder().decode(PersistedIngestionQueueStateRecord.self, from: $0) }
                    let merged = others.reduce(now) { mergeIngestionQueue(shared: $0, local: $1) }
                    return try Self.sortedJSON(merged)
                }
            }

        // Two devices deleted something at once: every deletion counts. Through 5.9 one device's could be lost here, and
        // what it named came back (found 2026-12-24).
        case Self.deletedDocumentsFileName, Self.deletedLibrariesFileName, EvidenceThreadStore.deletedThreadsFileName:
            let lists = conflictVersions.filter(\.hasLocalContents).compactMap { version -> [String]? in
                guard let data = try? Data(contentsOf: version.url),
                    let ids = try? UnreadableList.sharedEntries(ofList: [String].self, in: data, of: url)
                else { return nil }
                settled.append(version)
                return ids
            }
            try Self.changeIds(at: url, inICloud: true) { $0.formUnion(lists.joined()) }

        case Self.deletedDocumentFilesFileName:
            var files: [DeletedDocumentFile] = []
            for version in conflictVersions where version.hasLocalContents {
                if let data = try? Data(contentsOf: version.url),
                    let decoded = try? UnreadableList.sharedEntries(ofList: [DeletedDocumentFile].self, in: data, of: url) {
                    files = Self.joined(files, decoded)
                    settled.append(version)
                }
            }
            try Self.coordinatedMergeData(at: url) { existing in
                let known = try existing.map { try UnreadableList.sharedEntries(ofList: [DeletedDocumentFile].self, in: $0, of: url) }
                return try Self.sortedJSON(Self.joined(known ?? [], files))
            }

        // Two devices moved a library off iCloud at once: both are on the list.
        case Self.movedOffLibrariesFileName:
            let lists = conflictVersions.filter(\.hasLocalContents).compactMap { version -> [String]? in
                guard let data = try? Data(contentsOf: version.url),
                    let ids = try? UnreadableList.sharedEntries(ofList: [String].self, in: data, of: url)
                else { return nil }
                settled.append(version)
                return ids
            }
            // But for one set back to iCloud Sync here, which a pass has taken off the list or is about to.
            let chosenHere = savedIds(Self.chosenForICloudDefaultsKey)
            try changeLibrariesMovedOffICloud(in: sharedRoot) { $0.formUnion(Set(lists.joined()).subtracting(chosenHere)) }

        default:
            break
        }

        for version in settled {
            version.isResolved = true
            try? version.remove()
        }
        if settled.count < conflictVersions.count {
            Log.warning(
                "[WorkspaceSync] \(conflictVersions.count - settled.count) conflicting version(s) of \(url.lastPathComponent) could not be read yet; left for a later pass.",
                category: .vectorDB)
        }
    }

}
