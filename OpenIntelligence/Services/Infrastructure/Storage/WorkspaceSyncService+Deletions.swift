//
//  WorkspaceSyncService+Deletions.swift
//  OpenIntelligence
//
//  What may leave iCloud (5.9.1). A file, a search index, a conversation or a library is removed from iCloud only when a
//  deletion on record names it, or by `moveLibraryOffICloud` after every file was confirmed here. That no list mentions a
//  file proves nothing: the list can be late, or be written by a device that doesn't have the file yet.
//
//  Through 5.9 every pass removed whatever the list it had just written didn't name. A pass that ran before iCloud had
//  delivered a list took it for an empty one, wrote this device's over it, and deleted the originals and indexes of every
//  document only the other devices had added (found 2026-12-24).
//
//  The records, in iCloud's folder:
//   deleted_documents.json        the ids of deleted documents
//   deleted_containers.json       the ids of deleted libraries
//   deleted_threads.json          the ids of deleted conversations
//   deleted_document_files.json   which file each deleted document had. 5.9 and earlier don't read it.
//
//  Kept on purpose: a file that no list and no record names stays in iCloud, and the log counts such files.
//

@preconcurrency import Foundation
import os

/// The file a deleted document had in iCloud, noted while iCloud's list still says so: the id alone doesn't.
nonisolated struct DeletedDocumentFile: Codable, Sendable, Equatable {
    let document: UUID
    /// From iCloud's folder, as in "ImportedDocuments/Lease.pdf".
    let path: String
    /// The original's SHA-256 from the document's own record. Without it the size and the date tell the file.
    let hash: String?
    let size: Int64?
    let modified: Date?
    let deletedAt: Date
}

extension WorkspaceSyncService {
    nonisolated static let deletedDocumentsFileName = "deleted_documents.json"
    nonisolated static let deletedDocumentFilesFileName = "deleted_document_files.json"

    /// Every list in iCloud's folder that a pass reads.
    nonisolated static let listFileNames = [
        "containers.json", "documents_metadata.json", deletedDocumentsFileName, deletedDocumentFilesFileName,
        deletedLibrariesFileName, "ingestion_queue.json", EvidenceThreadStore.deletedThreadsFileName,
        movedOffLibrariesFileName,
    ]

    /// What a person reads after "iCloud hasn't finished downloading its".
    nonisolated static func listNoun(_ fileName: String) -> String {
        switch fileName {
        case "containers.json": "list of libraries"
        case "documents_metadata.json": "list of documents"
        case deletedDocumentsFileName, deletedDocumentFilesFileName: "list of deleted documents"
        case deletedLibrariesFileName: "list of deleted libraries"
        case EvidenceThreadStore.deletedThreadsFileName: "list of deleted conversations"
        case movedOffLibrariesFileName: "list of libraries that were moved off iCloud"
        default: "list of imports"
        }
    }

    // MARK: - Lists of ids

    /// One of iCloud's lists of ids. Throws while it isn't on this device, or holds what this version can't read, so
    /// nothing is written over it as if it were empty.
    nonisolated static func idsInICloud(at url: URL) throws -> Set<String> {
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard !FileManager.default.fileExists(atPath: placeholder.path) else {
            throw WorkspaceSyncError.listUnavailable(listNoun(url.lastPathComponent))
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return Set(try UnreadableList.sharedEntries(ofList: [String].self, in: coordinatedReadData(from: url), of: url))
    }

    /// One of this device's lists of ids. One that can't be read in full is kept aside first (`UnreadableList`).
    nonisolated static func idsOnThisDevice(at url: URL) throws -> Set<String> {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return Set(try UnreadableList.entries(String.self, in: coordinatedReadData(from: url), of: url))
    }

    /// Changes a list of ids as it is at that moment, so an entry added since it was read stays.
    nonisolated static func changeIds(
        at url: URL, inICloud: Bool, announced: Bool = true, _ change: (inout Set<String>) -> Void
    ) throws {
        if inICloud { _ = try idsInICloud(at: url) }
        try coordinatedMergeData(at: url, announced: announced) { existing in
            var ids = Set<String>()
            if let existing {
                ids = Set(
                    inICloud
                        ? try UnreadableList.sharedEntries(ofList: [String].self, in: existing, of: url)
                        : try UnreadableList.entries(String.self, in: existing, of: url))
            }
            change(&ids)
            return try sortedJSON(ids.sorted())
        }
    }

    // MARK: - Is a missing list empty, or late?

    /// Throws while one of iCloud's lists isn't on this device, or is missing though iCloud holds what it should name.
    /// `here` is the libraries on this device.
    ///
    /// With documents' files, a search index or the other list there, a missing list is waited for as long as a week of
    /// days this app ran. With less, which 5.9 could leave behind, for a day. After that the pass goes on. It removes
    /// nothing for want of a mention, and iCloud keeps a list that still arrives as another version, which is merged.
    @concurrent nonisolated func requireICloudsLists(in sharedRoot: URL, here: Set<UUID>, now: Date = Date()) async throws {
        for url in await ensureItemsAvailableLocally(Self.listFileNames.map(sharedRoot.appendingPathComponent), timeout: 10) {
            // An earlier version of the list can be here, and a pass reads that one. One that isn't here at all stops it.
            let fresh = URL(fileURLWithPath: url.path)
            let status = try? fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            guard !ubiquitousPlaceholderExists(for: url), status == .current || status == .downloaded else {
                throw WorkspaceSyncError.listUnavailable(Self.listNoun(url.lastPathComponent))
            }
        }
        for name in ["containers.json", "documents_metadata.json"] {
            guard !fileManager.fileExists(atPath: sharedRoot.appendingPathComponent(name).path) else {
                stopWaiting(for: name)
                continue
            }
            var sign = signOfALateList(name, in: sharedRoot, here: here)
            // A new device can be looking at a folder iCloud hasn't filled yet. iCloud knows what's in it before that.
            // Without this the pass wrote a list of its own at once (found 2026-12-25). The date of the last sync can't
            // tell a new device: one restored from a backup has the old device's.
            if sign == nil {
                if let known = await listsKnownToICloud(in: sharedRoot) {
                    if known.contains(name) { sign = true }
                } else {
                    sign = false
                }
            }
            guard let sure = sign else { continue }
            guard timeWaited(for: name, now: now) >= (sure ? 7 : 1) * 86_400 else {
                Log.warning("[WorkspaceSync] iCloud holds files and no \(name); the pass waits for it", category: .ingestion)
                throw WorkspaceSyncError.listUnavailable(Self.listNoun(name))
            }
        }
    }

    /// The files iCloud knows of in the app's folder, here or not, once it has looked through what it has. Nil when it
    /// hasn't finished within 30 seconds.
    private func listsKnownToICloud(in sharedRoot: URL) async -> Set<String>? {
        if let knownListsForTesting { return knownListsForTesting() }
        // Only a folder of iCloud's has anything to wait for.
        guard sharedRoot.path.contains("/Mobile Documents/") || fileManager.isUbiquitousItem(at: sharedRoot) else { return [] }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K ENDSWITH '.json'", NSMetadataItemFSNameKey)
        let isFinished = OSAllocatedUnfairLock(initialState: false)
        let observer = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
        ) { _ in isFinished.withLock { $0 = true } }
        defer {
            query.stop()
            NotificationCenter.default.removeObserver(observer)
        }
        guard query.start() else { return nil }
        let deadline = Date().addingTimeInterval(30)
        while !isFinished.withLock({ $0 }) {
            guard Date() < deadline, (try? await Task.sleep(for: .milliseconds(200))) != nil else { return nil }
        }
        query.disableUpdates()
        let files = query.results.compactMap { ($0 as? NSMetadataItem)?.value(forAttribute: NSMetadataItemURLKey) as? URL }
        return Set(
            files.filter { $0.deletingLastPathComponent().lastPathComponent == sharedRoot.lastPathComponent }
                .map(\.lastPathComponent))
    }

    /// A first sync makes the two lists before it copies any file in. One cut short after that isn't taken for a
    /// workspace whose lists are late.
    nonisolated func makeMissingLists(in sharedRoot: URL) throws {
        for name in ["containers.json", "documents_metadata.json"] {
            let url = sharedRoot.appendingPathComponent(name)
            guard !ubiquitousItemExists(at: url) else { continue }
            try Self.coordinatedMergeData(at: url) { $0 ?? Data("[]".utf8) }
        }
    }

    /// Whether something in iCloud's folder says this list is late and not empty. True for what only a listed library or
    /// document leaves there, false for what 5.9 could leave behind, nil for nothing.
    nonisolated private func signOfALateList(_ name: String, in sharedRoot: URL, here: Set<UUID>) -> Bool? {
        let deletedLibraries = Set(
            ((try? deletedLibraries(in: sharedRoot)) ?? []).compactMap(UUID.init(uuidString:)))
        let deletedDocuments =
            (try? Self.idsInICloud(at: sharedRoot.appendingPathComponent(Self.deletedDocumentsFileName))) ?? []
        let deletedPaths = Set(((try? deletedDocumentFiles(in: sharedRoot)) ?? []).map(\.path))
        let folder = Self.importedDocumentsFolderName
        if namesInICloud(sharedRoot.appendingPathComponent(folder)).contains(where: { !deletedPaths.contains("\(folder)/\($0)") }) {
            return true
        }
        let files = namesInICloud(sharedRoot)
        func hasPassages(_ library: UUID) -> Bool {
            let list = vectorStoreArtifactURLs(for: library, in: sharedRoot)[0]
            return ubiquitousPlaceholderExists(for: list) || (sizeAndDate(of: list)?.0 ?? 0) > 4
        }

        if name == "documents_metadata.json" {
            let url = sharedRoot.appendingPathComponent("containers.json")
            guard let listed = try? (Self.readJSONIfPresent([KnowledgeContainer].self, from: url) ?? []) else { return true }
            let libraries = listed.filter { !deletedLibraries.contains($0.id) }
            if libraries.contains(where: { hasPassages($0.id) }) { return true }
            // A count alone can be old: 5.9 took an empty list away and left the count.
            return libraries.contains { $0.totalDocuments > 0 } ? false : nil
        }

        let url = sharedRoot.appendingPathComponent("documents_metadata.json")
        guard let documents = try? (Self.readJSONIfPresent([Document].self, from: url) ?? []) else { return true }
        let isDeleted: (Document) -> Bool = {
            deletedDocuments.contains($0.id.uuidString) || $0.containerId.map(deletedLibraries.contains) == true
        }
        if !documents.allSatisfy(isDeleted) { return true }
        for file in files {
            guard let library = containerIdFromArtifactName(file), !deletedLibraries.contains(library) else { continue }
            if !file.hasPrefix("vector_database_") || hasPassages(library) { return true }
        }
        // 5.9 never took conversations out of iCloud, so these can be of a library deleted long ago.
        let conversations = namesInICloud(sharedRoot.appendingPathComponent("EvidenceThreads")).compactMap(UUID.init(uuidString:))
        return conversations.contains { !deletedLibraries.contains($0) && !here.contains($0) } ? false : nil
    }

    /// The names in a folder of iCloud's, one that isn't downloaded under its own name and hidden files left out.
    nonisolated func namesInICloud(_ folder: URL) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []).map { name in
            name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(".icloud".count)) : name
        }.filter { !$0.hasPrefix(".") }
    }

    /// What a wait of days counts since it was last looked at: a day at most, so neither a clock set ahead nor a month
    /// with the app closed ends it at once. Nil within the hour, when there's nothing to write.
    nonisolated static func countedWait(since last: Date, now: Date) -> TimeInterval? {
        let passed = now.timeIntervalSince(last)
        guard passed >= 3_600 || passed < 0 else { return nil }
        return max(0, min(passed, 86_400))
    }

    /// The deleted documents' files a pass found in iCloud and left for the next one to remove.
    nonisolated static let deletedFilesSeenDefaultsKey = "openIntelligence.workspaceSync.deletedFilesSeen"
    nonisolated static let missingListsDefaultsKey = "openIntelligence.workspaceSync.missingLists"

    nonisolated private func timeWaited(for name: String, now: Date) -> TimeInterval {
        var waits = defaults.dictionary(forKey: Self.missingListsDefaultsKey) as? [String: [Double]] ?? [:]
        guard let wait = waits[name], wait.count == 2 else {
            waits[name] = [now.timeIntervalSinceReferenceDate, 0]
            defaults.set(waits, forKey: Self.missingListsDefaultsKey)
            return 0
        }
        guard let more = Self.countedWait(since: Date(timeIntervalSinceReferenceDate: wait[0]), now: now) else { return wait[1] }
        waits[name] = [now.timeIntervalSinceReferenceDate, wait[1] + more]
        defaults.set(waits, forKey: Self.missingListsDefaultsKey)
        return wait[1] + more
    }

    nonisolated private func stopWaiting(for name: String) {
        guard var waits = defaults.dictionary(forKey: Self.missingListsDefaultsKey), waits[name] != nil else { return }
        waits[name] = nil
        defaults.set(waits, forKey: Self.missingListsDefaultsKey)
    }

    // MARK: - Which file a deleted document had

    /// Throws while the record isn't on this device or can't be read.
    nonisolated func deletedDocumentFiles(in sharedRoot: URL) throws -> [DeletedDocumentFile] {
        let url = sharedRoot.appendingPathComponent(Self.deletedDocumentFilesFileName)
        guard !ubiquitousPlaceholderExists(for: url) else {
            throw WorkspaceSyncError.listUnavailable(Self.listNoun(url.lastPathComponent))
        }
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        return try UnreadableList.sharedEntries(ofList: [DeletedDocumentFile].self, in: Self.coordinatedReadData(from: url), of: url)
    }

    /// Notes which file each of these documents has in iCloud. Before their lines leave iCloud's list, and never after:
    /// the line is the only thing that says it.
    nonisolated func recordFiles(of documents: [Document], in sharedRoot: URL, now: Date = Date()) throws {
        let entries = documents.compactMap { document -> DeletedDocumentFile? in
            guard let path = document.storageRelativePath else { return nil }
            let file = sizeAndDate(of: sharedRoot.appendingPathComponent(path))
            return DeletedDocumentFile(
                document: document.id, path: path, hash: document.fileHash, size: file?.0, modified: file?.1, deletedAt: now)
        }
        guard !entries.isEmpty else { return }
        let before = try deletedDocumentFiles(in: sharedRoot)
        guard entries.contains(where: { entry in !before.contains { Self.areOfOneFile($0, entry) } }) else { return }
        let url = sharedRoot.appendingPathComponent(Self.deletedDocumentFilesFileName)
        try Self.coordinatedMergeData(at: url) { existing in
            let known = try existing.map { try UnreadableList.sharedEntries(ofList: [DeletedDocumentFile].self, in: $0, of: url) } ?? []
            return try Self.sortedJSON(Self.joined(known, entries))
        }
    }

    nonisolated private static func areOfOneFile(_ first: DeletedDocumentFile, _ second: DeletedDocumentFile) -> Bool {
        first.document == second.document && first.path == second.path
    }

    /// Both lists of deleted files, each file once, in one order on every device.
    nonisolated static func joined(_ first: [DeletedDocumentFile], _ second: [DeletedDocumentFile]) -> [DeletedDocumentFile] {
        let added = second.filter { entry in !first.contains { areOfOneFile($0, entry) } }
        return (first + added).sorted { ($0.document.uuidString, $0.path) < ($1.document.uuidString, $1.path) }
    }

    /// The documents iCloud's list holds now that are recorded as deleted, or that name a library that is. Their files
    /// are noted, and only these may leave the list: one added to a record since waits for the next pass.
    nonisolated func recordFilesOfDeletedDocuments(
        in sharedRoot: URL, documents deletedDocuments: Set<String>, libraries deletedLibraries: Set<UUID>
    ) throws -> Set<UUID> {
        let url = sharedRoot.appendingPathComponent("documents_metadata.json")
        guard !deletedDocuments.isEmpty || !deletedLibraries.isEmpty, fileManager.fileExists(atPath: url.path) else { return [] }
        let listed = try UnreadableList.sharedEntries(ofList: [Document].self, in: Self.coordinatedReadData(from: url), of: url)
        let deleted = listed.filter {
            deletedDocuments.contains($0.id.uuidString) || $0.containerId.map(deletedLibraries.contains) == true
        }
        try recordFiles(of: deleted, in: sharedRoot)
        return Set(deleted.map(\.id))
    }

    // MARK: - The removal

    /// Removes from iCloud what a deletion on record names: the search index, the chats and the conversations of a
    /// deleted library, and the file of a deleted document. Nothing goes because no list mentions it.
    @concurrent nonisolated func cleanupSharedWorkspace(sharedRoot: URL, deletedContainerIDs: Set<UUID>) async {
        for library in deletedContainerIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            var files = vectorStoreArtifactURLs(for: library, in: sharedRoot) + chatFileURLs(for: library, in: sharedRoot)
            files.append(sharedRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true))
            for file in files {
                // One that isn't downloaded can't be removed by its name. The next pass finds it here.
                if ubiquitousPlaceholderExists(for: file) { try? fileManager.startDownloadingUbiquitousItem(at: file) }
                try? Self.coordinatedRemoveItem(at: file)
            }
        }
        await removeFilesOfDeletedDocuments(in: sharedRoot)
    }

    nonisolated func chatFileURLs(for library: UUID, in root: URL) -> [URL] {
        ["chat_history_", "transcript_", "conversation_memory_"].map {
            root.appendingPathComponent("\($0)\(library.uuidString).json")
        }
    }

    /// How long a deleted document's file that isn't in iCloud is still waited for: another device can be sending it.
    nonisolated static let deletedFileWait: TimeInterval = 30 * 24 * 60 * 60

    /// Removes the files the record of deleted documents names. One stays when a document or an import iCloud lists uses
    /// it, when it isn't the file the deleted document had, or when that can't be told.
    ///
    /// A record older than ten minutes removes its file at the second pass that finds it there, unchanged. The same file
    /// added again on another device can arrive before the list that names it (found 2026-12-25).
    @concurrent nonisolated func removeFilesOfDeletedDocuments(in sharedRoot: URL, now: Date = Date()) async {
        // An older version of the list doesn't name what was added since.
        let list = sharedRoot.appendingPathComponent("documents_metadata.json")
        if fileManager.isUbiquitousItem(at: list) {
            let status = try? URL(fileURLWithPath: list.path).resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
            guard status?.ubiquitousItemDownloadingStatus == .current else { return }
        }
        guard let named = pathsNamedInICloud(sharedRoot) else { return }
        let seenBefore = defaults.dictionary(forKey: Self.deletedFilesSeenDefaultsKey) as? [String: String] ?? [:]
        var seen: [String: String] = [:]
        defer { if seen != seenBefore { defaults.set(seen, forKey: Self.deletedFilesSeenDefaultsKey) } }
        let folder = sharedRoot.appendingPathComponent(Self.importedDocumentsFolderName, isDirectory: true)
        let record = (try? deletedDocumentFiles(in: sharedRoot)) ?? []
        func url(_ entry: DeletedDocumentFile) -> URL { sharedRoot.appendingPathComponent(entry.path) }
        // A name out of the folder, or with "..", is nobody's document.
        func isRemovable(_ entry: DeletedDocumentFile) -> Bool {
            relativePath(from: folder, to: url(entry)) != nil && !named.byDocuments.contains(entry.path.lowercased())
        }
        func isBeingImported(_ entry: DeletedDocumentFile) -> Bool { named.byImports.contains(entry.path.lowercased()) }

        let wanted = record.filter { isRemovable($0) && !isBeingImported($0) && ubiquitousItemExists(at: url($0)) }.map(url)
        let notHere = Set(await ensureItemsAvailableLocally(wanted, timeout: 10).map(\.path))
        var settled: [DeletedDocumentFile] = []
        var removed = 0
        for entry in record {
            guard isRemovable(entry) else {
                settled.append(entry)
                continue
            }
            // An import that hasn't finished reads this file. Its row goes, and a later pass decides.
            guard !isBeingImported(entry) else { continue }
            let file = url(entry)
            guard ubiquitousItemExists(at: file) else {
                if now.timeIntervalSince(entry.deletedAt) > Self.deletedFileWait { settled.append(entry) }
                continue
            }
            guard !notHere.contains(file.standardizedFileURL.path), let (size, modified) = sizeAndDate(of: file) else { continue }
            guard await isTheFile(of: entry, at: file, size: size, modified: modified) else {
                Log.info("[WorkspaceSync] A deleted document's file in iCloud was replaced by another; it stays", category: .ingestion)
                settled.append(entry)
                continue
            }
            let asItIs = "\(size) \(modified.timeIntervalSinceReferenceDate)"
            guard now.timeIntervalSince(entry.deletedAt) < 600 || seenBefore[entry.path] == asItIs else {
                seen[entry.path] = asItIs
                continue
            }
            if Self.removeUnchanged([.init(url: file, size: size, modified: modified)]) {
                removed += 1
                settled.append(entry)
            }
        }
        if !settled.isEmpty {
            let list = sharedRoot.appendingPathComponent(Self.deletedDocumentFilesFileName)
            try? Self.coordinatedMergeData(at: list) { existing in
                let known = try existing.map { try UnreadableList.sharedEntries(ofList: [DeletedDocumentFile].self, in: $0, of: list) } ?? []
                return try Self.sortedJSON(known.filter { !settled.contains($0) })
            }
        }
        if removed > 0 {
            Log.info("[WorkspaceSync] Removed the files of \(removed) deleted document(s) from iCloud", category: .ingestion)
        }

        let known = named.byDocuments.union(named.byImports).union(record.map { $0.path.lowercased() })
        let unnamed = namesInICloud(folder).filter { !known.contains("\(Self.importedDocumentsFolderName)/\($0)".lowercased()) }
        if !unnamed.isEmpty {
            Log.info("[WorkspaceSync] \(unnamed.count) file(s) in iCloud that no list names stay there", category: .vectorDB)
        }
    }

    nonisolated private func isTheFile(
        of entry: DeletedDocumentFile, at url: URL, size: Int64, modified: Date
    ) async -> Bool {
        if let hash = entry.hash { return (try? await RAGService.computeDocumentHash(for: url)) == hash }
        guard let sizeThen = entry.size, let dateThen = entry.modified else { return false }
        return size == sizeThen && abs(modified.timeIntervalSince(dateThen)) <= 2
    }

    /// The files iCloud's documents and its imports name, those that failed and can be tried again too, in lowercase: some
    /// disks take two spellings for one file. Nil when either list can't be read, or the documents' is missing.
    nonisolated func pathsNamedInICloud(_ sharedRoot: URL) -> (byDocuments: Set<String>, byImports: Set<String>)? {
        let queue = sharedRoot.appendingPathComponent("ingestion_queue.json")
        guard !ubiquitousPlaceholderExists(for: queue),
            let documents = try? Self.readJSONIfPresent(
                [Document].self, from: sharedRoot.appendingPathComponent("documents_metadata.json")),
            let imports = try? (Self.readJSONIfPresent(PersistedIngestionQueueStateRecord.self, from: queue)?.items ?? [])
        else { return nil }
        return (
            Set(documents.compactMap { $0.storageRelativePath?.lowercased() }),
            Set(
                imports.filter { !$0.stage.isTerminal || RAGService.isSavedFailure($0) }
                    .compactMap { $0.storageRelativePath?.lowercased() })
        )
    }

    /// Removes these files under one claim on all of them, or none when one changed since its size and date were read.
    /// False too when one can't be removed: it and the ones after it stay, and the ones before it are gone. A search index
    /// in part isn't read as whole (`listsPassages`).
    nonisolated static func removeUnchanged(_ files: [ConfirmedICloudCopy.File]) -> Bool {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var removed = false
        func claim(_ rest: ArraySlice<ConfirmedICloudCopy.File>, _ claimed: [URL]) {
            guard let next = rest.first else {
                let unchanged = zip(files, claimed).allSatisfy { file, url in
                    guard let now = sizeAndDate(of: url, fileManager: .default) else { return false }
                    return now == (file.size, file.modified)
                }
                guard unchanged else { return }
                removed = claimed.allSatisfy { (try? FileManager.default.removeItem(at: $0)) != nil }
                return
            }
            var error: NSError?
            coordinator.coordinate(writingItemAt: next.url, options: .forDeleting, error: &error) { url in
                claim(rest.dropFirst(), claimed + [url])
            }
        }
        claim(files[...], [])
        return removed
    }

    nonisolated static func sizeAndDate(of url: URL, fileManager: FileManager) -> (Int64, Date)? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
            let size = (attributes[.size] as? NSNumber)?.int64Value, let modified = attributes[.modificationDate] as? Date
        else { return nil }
        return (size, modified)
    }

    nonisolated func sizeAndDate(of url: URL) -> (Int64, Date)? { Self.sizeAndDate(of: url, fileManager: fileManager) }

    // MARK: - Trying again

    /// Runs a pass again in a while, when one had to wait for iCloud. Nothing else does: a pass that failed stops
    /// watching iCloud, and an index that arrives isn't watched for. Longer each time, and no more until the app is
    /// opened again or a pass finishes.
    func retrySyncLater() {
        guard syncRetry == nil, syncRetries < Self.syncRetryDelays.count, !OpenIntelligenceRuntimePaths.areOverridesPinned
        else { return }
        let delay = Self.syncRetryDelays[syncRetries]
        syncRetries += 1
        syncRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            syncRetry = nil
            observedWorkspaceChangeCount += 1
        }
    }

    nonisolated static let syncRetryDelays: [Double] = [30, 120, 300, 600, 1_800, 3_600]

    func syncFinished() {
        syncRetry?.cancel()
        syncRetry = nil
        syncRetries = 0
    }
}
