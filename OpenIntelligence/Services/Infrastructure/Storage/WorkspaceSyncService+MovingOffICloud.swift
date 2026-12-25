//
//  WorkspaceSyncService+MovingOffICloud.swift
//  OpenIntelligence
//
//  Setting an iCloud library to Local Only (5.9.1). Its copy is taken out of iCloud once, when the person switches it,
//  after every file has been confirmed to be on this device, and by nothing afterwards. Through 5.9 the next sync pass
//  removed it unchecked, and every later pass of every device that had it as Local Only removed it again.
//
//  The order, and what stays when the app ends between two steps:
//   1. A normal pass, so this device has what iCloud has. The library still syncs.
//   2. `confirmICloudCopy` reads both copies and changes nothing.
//   3. The library is Local Only here. iCloud still has all of it.
//   4. Its id goes in `withdrawn_libraries.json` in iCloud, and the rest waits until that file is uploaded, so another
//      device learns why the library goes before it goes. iCloud still has all of it.
//   5. Its documents, then its imports, then the library leave iCloud's lists. All its files are still there.
//   6. The files confirmed in step 2, and no others, are removed from iCloud. Each is on this device.
//  Its id is noted on this device before step 1. Ended anywhere after that, the move goes on at the next launch
//  (`goOnWithUnfinishedMoves`), since every step can be repeated. One that can't finish leaves the copy, or what is left
//  of it, in iCloud, and Library Settings says so.
//
//  A device on 5.9 doesn't know the file of step 4. It keeps its own copy and puts it back in iCloud at its next pass.
//

import Combine
@preconcurrency import Foundation

/// What iCloud has of one library, each part of it also on this device.
nonisolated struct ConfirmedICloudCopy: Sendable {
    nonisolated struct File: Sendable {
        let url: URL
        let size: Int64
        let modified: Date
    }
    let library: UUID
    let documents: Set<UUID>
    let files: [File]
}

/// Why a library's copy stays in iCloud. Each reads after "because".
nonisolated enum MoveOffICloudProblem: Error, Equatable {
    case lastSyncDidNotFinish
    case stillDownloading
    case importUnfinished
    case notHere(String)
    case differs(String)
    case passagesNotHere
    case conversationsNotHere
    case unreadable
    case changedMeanwhile
    case someFilesStayed
    case iCloudNotReached
    case couldNotSave

    var reason: String {
        switch self {
        case .lastSyncDidNotFinish: "the last sync didn't finish"
        case .stillDownloading: "some of its files are still downloading"
        case .importUnfinished: "an import into it isn't finished"
        case .notHere(let name): "\u{201C}\(name)\u{201D} isn't on this device"
        case .differs(let name): "\u{201C}\(name)\u{201D} isn't the same file here as in iCloud"
        case .passagesNotHere: "part of its search index isn't on this device"
        case .conversationsNotHere: "one of its conversations isn't on this device"
        case .unreadable: "part of it couldn't be read"
        case .changedMeanwhile: "another device added to it at the same moment"
        case .someFilesStayed: "some of its files couldn't be removed"
        case .iCloudNotReached: "iCloud couldn't be reached"
        case .couldNotSave: "the change couldn't be saved on this device"
        }
    }
}

extension ContainerService {
    /// Reads the libraries again and sets this one to Local Only, whatever the file says: a save still on its way from
    /// before can put iCloud Sync back in it, and this one is written after that.
    func setLocalOnly(_ library: UUID) {
        reloadFromDisk()
        guard var now = containers.first(where: { $0.id == library }) else { return }
        now.syncMode = .localOnly
        updateContainer(now)
    }
}

extension WorkspaceSyncService {
    /// The libraries a device of this person's moved off iCloud, in iCloud beside `deleted_containers.json`. A device
    /// that syncs one of them keeps it as Local Only. 5.9 and earlier don't read it and leave it alone.
    nonisolated static let movedOffLibrariesFileName = "withdrawn_libraries.json"

    // MARK: - The switch

    /// Sets a library Local Only and takes its copy out of iCloud, or leaves the copy there when it can't be confirmed.
    /// `makeLocalOnly` sets it in the app's own list, and runs either way: a library is never kept in sync because
    /// iCloud couldn't be checked. Returns what happened, to show.
    ///
    /// Documents and Library Settings can both start it, so a second start while one runs, or after it finished, does
    /// nothing. Run twice, the second found iCloud's copy gone and said it was still there. `goingOn` is for a move the
    /// app's end cut short, whose library can be Local Only already.
    func moveLibraryOffICloud(
        _ library: KnowledgeContainer, goingOn: Bool = false, makeLocalOnly: @MainActor () -> Void
    ) async -> String {
        if let moving = libraryMovingOffICloud { return Self.stillMovingMessage(moving.name) }
        let list = localWorkspaceRoot.appendingPathComponent("containers.json")
        let saved = (try? Self.readJSONIfPresent([KnowledgeContainer].self, from: list))?.first { $0.id == library.id }
        let isLocalOnlyAlready = saved?.syncMode == .localOnly
        if isLocalOnlyAlready, !goingOn {
            makeLocalOnly()
            return Self.alreadyLocalOnlyMessage(library.name)
        }
        libraryMovingOffICloud = ICloudLibrary(id: library.id, name: library.name)
        defer { libraryMovingOffICloud = nil }
        noteSyncModeChosen(.localOnly, for: library.id)
        // Closing the app during the check dropped the choice, and nothing said so (found 2026-12-25).
        changeSavedIds(Self.unfinishedMovesDefaultsKey) { _ = $0.insert(library.id.uuidString) }
        // Its last pass keeps the library here whatever that finds: one deleted on another device since is then Local
        // Only, as for a library that never synced here, and not deleted from the device the person keeps it on.
        // Written even when nothing is noted yet: a pass fills in a missing list with every library that syncs.
        let otherSynced = savedIds(Self.syncedLibraryIdsDefaultsKey).subtracting([library.id.uuidString])
        defaults.set(otherSynced.sorted(), forKey: Self.syncedLibraryIdsDefaultsKey)
        _ = await reconfigureIfNeeded()
        let problem = await withoutSyncPasses { () async -> MoveOffICloudProblem? in
            let localRoot = localWorkspaceRoot
            var problem: MoveOffICloudProblem?
            var confirmed: ConfirmedICloudCopy?
            var sharedRoot = isUsingSharedWorkspace ? activeWorkspaceRoot : nil
            do {
                // It was Local Only before the app ended, so with no other library that syncs there was no pass now.
                if sharedRoot == nil, isLocalOnlyAlready { sharedRoot = try await iCloudFolderForAMove(of: library.id) }
                guard let sharedRoot else { throw MoveOffICloudProblem.lastSyncDidNotFinish }
                confirmed = try await confirmICloudCopy(of: library.id, localRoot: localRoot, sharedRoot: sharedRoot)
            } catch {
                problem = error as? MoveOffICloudProblem ?? .unreadable
            }

            // Noted before anything is removed, and taken back once all of it is.
            changeSavedIds(Self.copiesLeftInICloudDefaultsKey) { _ = $0.insert(library.id.uuidString) }
            do {
                try await Self.offTheMainActor { try self.makeLocalOnlyOnDisk(library.id, localRoot: localRoot) }
            } catch {
                problem = .couldNotSave
            }
            makeLocalOnly()
            // A plan that ended during the last pass paused this library too, and its return would have put it back.
            changeSavedIds(Self.pausedLibraryIdsDefaultsKey) { $0.remove(library.id.uuidString) }

            if let problem { return problem }
            do {
                // Nil when the library was deleted from iCloud: nothing of it is there to remove.
                if let confirmed, let sharedRoot {
                    let left = try await removeFromICloud(confirmed, sharedRoot: sharedRoot)
                    guard left == 0 else { return .someFilesStayed }
                }
                changeSavedIds(Self.copiesLeftInICloudDefaultsKey) { $0.remove(library.id.uuidString) }
                return nil
            } catch {
                return error as? MoveOffICloudProblem ?? .iCloudNotReached
            }
        }
        VerificationJournal.record(
            "sync.movedOffICloud", problem == nil ? .ok : .failed,
            // Not the whole value, which can hold a document's name.
            ["library": VerificationJournal.anon(library.id),
                "left": problem.map { String("\($0)".prefix(while: { $0 != "(" })) } ?? "none"])
        let outcome = Self.movedOffMessage(library.name, problem: problem)
        // On the iCloud Sync card in Documents until it's read: the screen it was started from can be closed by now.
        noteSync(.moved, [ICloudLibrary(id: library.id, name: library.name)], text: outcome)
        changeSavedIds(Self.unfinishedMovesDefaultsKey) { $0.remove(library.id.uuidString) }
        return outcome
    }

    /// Goes on with the moves the app's end cut short, at a launch. Returns whether there was one.
    @discardableResult
    func goOnWithUnfinishedMoves(makeLocalOnly: @MainActor (UUID) -> Void) async -> Bool {
        let unfinished = savedIds(Self.unfinishedMovesDefaultsKey)
        // One that is running is on the list too.
        guard libraryMovingOffICloud == nil, !unfinished.isEmpty else { return false }
        let list = localWorkspaceRoot.appendingPathComponent("containers.json")
        guard let libraries = try? Self.readJSONIfPresent([KnowledgeContainer].self, from: list) else { return false }
        for library in libraries where unfinished.contains(library.id.uuidString) {
            _ = await moveLibraryOffICloud(library, goingOn: true) { makeLocalOnly(library.id) }
        }
        // Deleted here since.
        changeSavedIds(Self.unfinishedMovesDefaultsKey) { $0.formIntersection(libraries.map(\.id.uuidString)) }
        return true
    }

    private func iCloudFolderForAMove(of library: UUID) async throws -> URL {
        guard case .found(let sharedRoot) = await iCloudFolder() else { throw MoveOffICloudProblem.iCloudNotReached }
        do {
            try await bringICloudsLists(to: sharedRoot, here: [library])
        } catch {
            throw MoveOffICloudProblem.stillDownloading
        }
        return sharedRoot
    }

    /// Runs work that waits for files away from the main actor. A `nonisolated` function that isn't `async` runs on its
    /// caller's actor.
    @concurrent nonisolated static func offTheMainActor<Result: Sendable>(
        _ work: @Sendable () throws -> Result
    ) async rethrows -> Result {
        try work()
    }

    /// What the question before the switch says.
    nonisolated static let movingOffExplanation =
        "Once every file is confirmed to be on this device, this library's copy is removed from iCloud. Your other devices keep what they have, as Local Only. A device on version 5.9 or earlier puts a copy back in iCloud, so update those first. Switching back to iCloud Sync uploads the library again."

    nonisolated static func movedOffMessage(_ name: String, problem: MoveOffICloudProblem?) -> String {
        let done = "\(name) is now Local Only and stays on this device."
        guard let problem else { return "\(done) Its copy in iCloud is removed." }
        guard problem != .couldNotSave else {
            return "\(name) couldn't be saved as Local Only on this device, so it may go on syncing. Nothing was removed from iCloud."
        }
        let left = problem == .someFilesStayed ? "iCloud still has part of it" : "Any copy it has in iCloud is still there"
        return "\(done) \(left) because \(problem.reason). To take it out, set it to iCloud Sync, let it finish, and set it to Local Only again."
    }

    nonisolated static func movingMessage(_ name: String) -> String {
        "Checking that all of \(name) is on this device..."
    }

    nonisolated static func stillMovingMessage(_ name: String) -> String {
        "\(name) is still being moved off iCloud. Try again when that's done."
    }

    nonisolated static func alreadyLocalOnlyMessage(_ name: String) -> String {
        "\(name) is Local Only already and stays on this device."
    }

    /// Whether a library set to Local Only here left its copy, or part of it, in iCloud.
    func hasCopyLeftInICloud(_ library: UUID) -> Bool {
        savedIds(Self.copiesLeftInICloudDefaultsKey).contains(library.uuidString)
    }

    /// Notes that a person set this library to iCloud Sync here, which takes it off the list of the ones moved off
    /// iCloud at the next pass, or set it to Local Only.
    func noteSyncModeChosen(_ mode: LibrarySyncMode, for library: UUID) {
        let id = library.uuidString
        objectWillChange.send()
        changeSavedIds(Self.chosenForICloudDefaultsKey) { ids in
            ids.remove(id)
            if mode == .iCloudShared { ids.insert(id) }
        }
        changeSavedIds(Self.pausedLibraryIdsDefaultsKey) { $0.remove(id) }
        changeSavedIds(Self.unfinishedMovesDefaultsKey) { $0.remove(id) }
        var modes = modesSetBySync()
        if modes.removeValue(forKey: id) != nil { defaults.set(modes, forKey: Self.modesSetBySyncDefaultsKey) }
        forgetNotices(of: library)
    }

    /// Runs `work` with no pass beside it, then the pass anything asked for meanwhile.
    func withoutSyncPasses<Result>(_ work: @MainActor () async -> Result) async -> Result {
        while isReconfigureInProgress {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(100))
        }
        isReconfigureInProgress = true
        Self.isSyncWriteInProgress = true
        let result = await work()
        isReconfigureInProgress = false
        Self.isSyncWriteInProgress = false
        if needsReconfigurePass { _ = await reconfigureIfNeeded() }
        return result
    }

    // MARK: - Step 2: is all of it here?

    /// Reads iCloud's copy of a library and this device's, and changes neither. Throws the first thing that isn't
    /// certainly on this device. Nil when iCloud's list says the library was deleted.
    @concurrent nonisolated func confirmICloudCopy(
        of library: UUID, localRoot: URL, sharedRoot: URL
    ) async throws -> ConfirmedICloudCopy? {
        do {
            try await requireICloudsLists(in: sharedRoot, here: [library])
        } catch {
            throw MoveOffICloudProblem.stillDownloading
        }
        guard try !deletedLibraries(in: sharedRoot).contains(library.uuidString) else { return nil }

        // A missing list is no answer here, whatever a pass makes of it.
        guard
            let sharedLibraries = try Self.readJSONIfPresent(
                [KnowledgeContainer].self, from: sharedRoot.appendingPathComponent("containers.json")),
            let sharedDocuments = try Self.readJSONIfPresent(
                [Document].self, from: sharedRoot.appendingPathComponent("documents_metadata.json"))
        else { throw MoveOffICloudProblem.stillDownloading }
        let sharedDefault = sortedContainers(sharedLibraries).first?.id
        let localLibraries =
            try Self.readJSONIfPresent([KnowledgeContainer].self, from: localRoot.appendingPathComponent("containers.json")) ?? []
        let localDocuments =
            try Self.readJSONIfPresent([Document].self, from: localRoot.appendingPathComponent("documents_metadata.json")) ?? []
        let localDefault = sortedContainers(localLibraries).first?.id
        guard let here = localLibraries.first(where: { $0.id == library }) else { throw MoveOffICloudProblem.lastSyncDidNotFinish }

        // An import another device hasn't finished may have its only copy of the file on that device or in iCloud.
        let queueURL = sharedRoot.appendingPathComponent("ingestion_queue.json")
        if let queue = try Self.readJSONIfPresent(PersistedIngestionQueueStateRecord.self, from: queueURL),
            queue.items.contains(where: { ($0.containerId ?? sharedDefault) == library && !$0.stage.isTerminal })
        {
            throw MoveOffICloudProblem.importUnfinished
        }

        // Each file's size and date are noted before it's compared, so one that changes after that is seen as changed.
        var files: [ConfirmedICloudCopy.File] = []

        // Documents: each one iCloud lists in the library is listed in it here too, with the same file.
        let deleted = try Self.idsInICloud(at: sharedRoot.appendingPathComponent(Self.deletedDocumentsFileName))
        let theirs = sharedDocuments.filter {
            resolvedContainerID(for: $0, defaultContainerId: sharedDefault) == library && !deleted.contains($0.id.uuidString)
        }
        let mine = Dictionary(
            localDocuments.filter { resolvedContainerID(for: $0, defaultContainerId: localDefault) == library }
                .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let importedFolder = sharedRoot.appendingPathComponent(Self.importedDocumentsFolderName, isDirectory: true)
        var filesThere: [UUID: URL] = [:]
        for document in theirs {
            guard let path = document.storageRelativePath else { continue }
            let file = sharedRoot.appendingPathComponent(path)
            if relativePath(from: importedFolder, to: file) != nil, ubiquitousItemExists(at: file) { filesThere[document.id] = file }
        }
        try await bringHere(Array(filesThere.values))
        for document in theirs {
            guard let own = mine[document.id] else { throw MoveOffICloudProblem.notHere(document.filename) }
            let file = filesThere[document.id]
            // A document that names no file on either side has none to lose. For any other, this device's own file has to
            // be here and readable, whatever iCloud shows: a file iCloud doesn't have either is one to find, not to skip.
            guard file != nil || document.storageRelativePath != nil || own.storageRelativePath != nil else { continue }
            guard let ownFile = resolvedDocumentSourceURL(for: own, sourceRoot: localRoot),
                relativePath(from: sharedRoot, to: ownFile) == nil, fileManager.isReadableFile(atPath: ownFile.path)
            else { throw MoveOffICloudProblem.notHere(document.filename) }
            if let file {
                let noted = try asItIsNow(file)
                guard fileManager.contentsEqual(atPath: ownFile.path, andPath: file.path) else {
                    throw MoveOffICloudProblem.differs(document.filename)
                }
                files.append(noted)
            } else if let hash = document.fileHash ?? own.fileHash {
                guard (try? await RAGService.computeDocumentHash(for: ownFile)) == hash else {
                    throw MoveOffICloudProblem.differs(document.filename)
                }
            }
        }

        // A move cut short after its documents left iCloud's list: their files are still there, and nothing names them. One
        // that is the same as this device's own goes with the copy. Any other stays, as every file nobody lists does.
        var wanted = Set(theirs.map(\.id))
        if try await librariesMovedOffICloud(in: sharedRoot).contains(library) {
            guard let named = pathsNamedInICloud(sharedRoot) else { throw MoveOffICloudProblem.stillDownloading }
            let used = named.byDocuments.union(named.byImports)
            let listed = Set(sharedDocuments.map(\.id))
            for own in mine.values where !listed.contains(own.id) {
                guard let path = own.storageRelativePath else { continue }
                let file = sharedRoot.appendingPathComponent(path)
                guard relativePath(from: importedFolder, to: file) != nil, ubiquitousItemExists(at: file),
                    let there = relativePath(from: sharedRoot, to: file), !used.contains(there.lowercased()),
                    let ownFile = resolvedDocumentSourceURL(for: own, sourceRoot: localRoot),
                    relativePath(from: sharedRoot, to: ownFile) == nil
                else { continue }
                try await bringHere([file])
                let noted = try asItIsNow(file)
                if fileManager.contentsEqual(atPath: ownFile.path, andPath: file.path) { files.append(noted) }
            }
            wanted.formUnion(mine.keys)
        }

        // Passages: every one iCloud's search index has of those documents is in this device's.
        let sharedIndex = vectorStoreArtifactURLs(for: library, in: sharedRoot).filter { ubiquitousItemExists(at: $0) }
        try await bringHere(sharedIndex)
        if !sharedIndex.isEmpty {
            let noted = try sharedIndex.map { try asItIsNow($0) }
            let same = sharedIndex.allSatisfy { file in
                fileManager.contentsEqual(
                    atPath: localRoot.appendingPathComponent(file.lastPathComponent).path, andPath: file.path)
            }
            if !same {
                guard let there = try? await passageIds(of: library, in: sharedRoot, dimension: here.embeddingDim, documents: wanted)
                else { throw MoveOffICloudProblem.stillDownloading }
                guard let own = try? await passageIds(of: library, in: localRoot, dimension: here.embeddingDim, documents: wanted),
                    there.isSubset(of: own)
                else { throw MoveOffICloudProblem.passagesNotHere }
            }
            files += noted
        }

        // Conversations: every message is here, or the person deleted it.
        files += try await confirmedConversations(of: library, localRoot: localRoot, sharedRoot: sharedRoot)

        // The model's saved context, which goes by the newest copy.
        for saved in chatFileURLs(for: library, in: sharedRoot) where ubiquitousItemExists(at: saved) {
            let own = localRoot.appendingPathComponent(saved.lastPathComponent)
            try await bringHere([saved])
            let noted = try asItIsNow(saved)
            guard fileManager.fileExists(atPath: own.path),
                modificationDate(for: own) >= modificationDate(for: saved)
                    || fileManager.contentsEqual(atPath: own.path, andPath: saved.path)
            else { throw MoveOffICloudProblem.conversationsNotHere }
            files.append(noted)
        }

        return ConfirmedICloudCopy(library: library, documents: Set(theirs.map(\.id)), files: files)
    }

    /// Waits for files of iCloud's for as long as they keep coming, and for ten minutes at most: every pass waits for
    /// this. One wait of 20 seconds for all of them left the copy of any large library in iCloud.
    @concurrent nonisolated private func bringHere(_ urls: [URL]) async throws {
        var missing = urls
        for _ in 0..<30 {
            let still = await ensureItemsAvailableLocally(missing)
            guard !still.isEmpty else { return }
            let isComing = still.count < missing.count || still.contains {
                let values = try? URL(fileURLWithPath: $0.path).resourceValues(forKeys: [.ubiquitousItemIsDownloadingKey])
                return values?.ubiquitousItemIsDownloading == true
            }
            guard isComing else { break }
            missing = still
        }
        throw MoveOffICloudProblem.stillDownloading
    }

    /// A file as it is now, before it's compared.
    nonisolated private func asItIsNow(_ url: URL) throws -> ConfirmedICloudCopy.File {
        guard let (size, modified) = sizeAndDate(of: url) else { throw MoveOffICloudProblem.stillDownloading }
        return .init(url: url, size: size, modified: modified)
    }

    /// Throws when the store's files say it holds passages and it loads none, as with half of it here.
    @concurrent nonisolated private func passageIds(
        of library: UUID, in root: URL, dimension: Int, documents: Set<UUID>
    ) async throws -> Set<UUID> {
        let url = vectorStoreBaseURL(for: library, in: root)
        let database = await MainActor.run { BNNSVectorDatabase(dimension: dimension, storageURL: url) }
        let passages = try await database.allChunks()
        if passages.isEmpty, listsPassages(at: url) { throw WorkspaceSyncError.searchIndexIncomplete }
        return Set(passages.filter { documents.contains($0.documentId) }.map(\.id))
    }

    @concurrent nonisolated private func confirmedConversations(
        of library: UUID, localRoot: URL, sharedRoot: URL
    ) async throws -> [ConfirmedICloudCopy.File] {
        let folder = "EvidenceThreads/\(library.uuidString)"
        let theirs = sharedRoot.appendingPathComponent(folder, isDirectory: true)
        // Hidden files too: one iCloud hasn't downloaded is listed as ".<name>.icloud".
        let names = Set(
            ((try? fileManager.contentsOfDirectory(atPath: theirs.path)) ?? []).map { name in
                name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(".icloud".count)) : name
            }.filter { $0.hasSuffix(".json") })
        let urls = names.sorted().map(theirs.appendingPathComponent)
        try await bringHere(urls)
        let deleted = try Self.idsOnThisDevice(at: localRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName))
            .union(Self.idsInICloud(at: sharedRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)))
        var files: [ConfirmedICloudCopy.File] = []
        for url in urls {
            files.append(try asItIsNow(url))
            let name = url.deletingPathExtension().lastPathComponent
            if EvidenceThreadStore.isDeleted(name, in: [library], entries: deleted) { continue }
            let own = localRoot.appendingPathComponent(folder).appendingPathComponent(url.lastPathComponent)
            guard fileManager.fileExists(atPath: own.path) else { throw MoveOffICloudProblem.conversationsNotHere }
            if fileManager.contentsEqual(atPath: own.path, andPath: url.path) { continue }
            guard let there = ConversationJoin.Copy(try Self.coordinatedReadData(from: url)),
                let here = ConversationJoin.Copy(try Self.coordinatedReadData(from: own)),
                ConversationJoin.holds(here, everythingIn: there)
            else { throw MoveOffICloudProblem.conversationsNotHere }
        }
        return files
    }

    // MARK: - Step 3

    nonisolated func makeLocalOnlyOnDisk(_ library: UUID, localRoot: URL) throws {
        let libraries = try setSyncMode(.localOnly, of: [library], localRoot: localRoot)
        changeSavedIds(Self.syncedLibraryIdsDefaultsKey) { $0.remove(library.uuidString) }
        // What it holds now, so a conversation deleted in it later isn't deleted from the devices that keep their own copy.
        _ = conversationsDeletedWhileLocalOnly(
            localRoot: localRoot, localOnly: Set(libraries.filter { $0.syncMode == .localOnly }.map(\.id)))
    }

    /// Changes the sync mode of these libraries in this device's saved list, and returns the list as saved.
    @discardableResult
    nonisolated func setSyncMode(
        _ mode: LibrarySyncMode, of ids: Set<UUID>, localRoot: URL
    ) throws -> [KnowledgeContainer] {
        let url = localRoot.appendingPathComponent("containers.json")
        var saved: [KnowledgeContainer] = []
        try Self.coordinatedMergeData(at: url) { existing in
            guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
            saved = try UnreadableList.entries(ofList: [KnowledgeContainer].self, in: existing, of: url)
            guard ids.isSubset(of: Set(saved.map(\.id))) else { throw CocoaError(.fileReadCorruptFile) }
            for index in saved.indices where ids.contains(saved[index].id) { saved[index].syncMode = mode }
            return try Self.sortedJSON(saved)
        }
        return saved
    }

    // MARK: - Steps 4 to 6

    /// Takes a confirmed copy out of iCloud, and returns how many of its files stayed because they changed meanwhile or
    /// couldn't be removed. Throws, having removed nothing, when iCloud doesn't answer or lists a document that wasn't
    /// confirmed.
    @concurrent nonisolated func removeFromICloud(_ copy: ConfirmedICloudCopy, sharedRoot: URL) async throws -> Int {
        let list = try markMovedOffICloud(copy.library, sharedRoot: sharedRoot)
        do {
            guard await isUploaded(list) else { throw MoveOffICloudProblem.iCloudNotReached }
            // A person can have set the library to iCloud Sync on another device in that half minute.
            guard try await librariesMovedOffICloud(in: sharedRoot).contains(copy.library) else {
                throw MoveOffICloudProblem.changedMeanwhile
            }
            try removeDocumentsFromICloudsList(copy, sharedRoot: sharedRoot)
        } catch {
            try? changeLibrariesMovedOffICloud(in: sharedRoot) { $0.remove(copy.library.uuidString) }
            throw error
        }
        do {
            try removeLibraryFromICloudsList(copy.library, sharedRoot: sharedRoot)
        } catch {
            // Its documents have left iCloud's list by now, so the copy isn't "still there" as it was.
            Log.warning("[WorkspaceSync] A library moved off iCloud stayed on its list: \(error.localizedDescription)", category: .vectorDB)
            return max(1, copy.files.count)
        }
        return removeFilesFromICloud(copy, sharedRoot: sharedRoot)
    }

    /// Step 4.
    @discardableResult
    nonisolated func markMovedOffICloud(_ library: UUID, sharedRoot: URL) throws -> URL {
        try changeLibrariesMovedOffICloud(in: sharedRoot) { $0.insert(library.uuidString) }
        return sharedRoot.appendingPathComponent(Self.movedOffLibrariesFileName)
    }

    /// Step 5, first half. The documents go first: one that names no library is the first library's, and would become
    /// the next one's if the library went before it.
    nonisolated func removeDocumentsFromICloudsList(_ copy: ConfirmedICloudCopy, sharedRoot: URL) throws {
        let url = sharedRoot.appendingPathComponent("documents_metadata.json")
        let first = sortedContainers(
            try Self.readJSONIfPresent([KnowledgeContainer].self, from: sharedRoot.appendingPathComponent("containers.json")) ?? []
        ).first?.id
        let deleted = try Self.idsInICloud(at: sharedRoot.appendingPathComponent(Self.deletedDocumentsFileName))
        // One deleted meanwhile leaves the list here too, and its file goes by the record, at a pass.
        _ = try recordFilesOfDeletedDocuments(in: sharedRoot, documents: deleted, libraries: [])
        try Self.coordinatedMergeData(at: url) { existing in
            guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
            let listed = try UnreadableList.sharedEntries(ofList: [Document].self, in: existing, of: url)
            let isOfLibrary: (Document) -> Bool = { ($0.containerId ?? first) == copy.library }
            guard listed.filter(isOfLibrary).allSatisfy({
                copy.documents.contains($0.id) || deleted.contains($0.id.uuidString)
            }) else { throw MoveOffICloudProblem.changedMeanwhile }
            return try Self.sortedJSON(listed.filter { !isOfLibrary($0) })
        }
    }

    /// Step 5, second half: its finished imports, then the library.
    nonisolated func removeLibraryFromICloudsList(_ library: UUID, sharedRoot: URL) throws {
        let librariesURL = sharedRoot.appendingPathComponent("containers.json")
        guard let listed = try Self.readJSONIfPresent([KnowledgeContainer].self, from: librariesURL) else { return }
        let first = sortedContainers(listed).first?.id
        let queueURL = sharedRoot.appendingPathComponent("ingestion_queue.json")
        if fileManager.fileExists(atPath: queueURL.path) {
            try Self.coordinatedMergeData(at: queueURL) { existing in
                guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
                let queue = try JSONDecoder().decode(PersistedIngestionQueueStateRecord.self, from: existing)
                let items = queue.items.filter { !(($0.containerId ?? first) == library && $0.stage.isTerminal) }
                guard items.count != queue.items.count else { return existing }
                let kept = Set(items.map(\.id))
                return try Self.sortedJSON(
                    PersistedIngestionQueueStateRecord(
                        items: items, contexts: queue.contexts.filter { kept.contains($0.id) },
                        tombstones: queue.tombstones, updatedAt: queue.updatedAt))
            }
        }
        try Self.coordinatedMergeData(at: librariesURL) { existing in
            guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
            let now = try UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: existing, of: librariesURL)
            return try Self.sortedJSON(now.filter { $0.id != library })
        }
    }

    /// Step 6. A file that changed since it was confirmed stays, and is counted. One that another document or an import
    /// listed in iCloud uses stays too, and is that one's. The files of the search index go together or not at all.
    /// Returns how many of the library's own stayed.
    @discardableResult
    nonisolated func removeFilesFromICloud(_ copy: ConfirmedICloudCopy, sharedRoot: URL) -> Int {
        guard let named = pathsNamedInICloud(sharedRoot) else { return copy.files.count }
        let used = named.byDocuments.union(named.byImports)
        let indexNames = Set(vectorStoreArtifactURLs(for: copy.library, in: sharedRoot).map(\.lastPathComponent))
        let index = copy.files.filter { indexNames.contains($0.url.lastPathComponent) }
        let others = copy.files.filter { !indexNames.contains($0.url.lastPathComponent) }
        var left = 0
        for group in [index] + others.map({ [$0] }) {
            let there = group.filter { file in
                guard let path = relativePath(from: sharedRoot, to: file.url) else { return false }
                return ubiquitousItemExists(at: file.url) && !used.contains(path.lowercased())
            }
            if !there.isEmpty, !Self.removeUnchanged(there) { left += there.count }
        }
        // Only an empty folder goes this way, whatever another device adds to it meanwhile.
        rmdir(sharedRoot.appendingPathComponent("EvidenceThreads/\(copy.library.uuidString)", isDirectory: true).path)
        return left
    }

    nonisolated static func sortedJSON<Value: Encodable>(_ value: Value) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }

    /// Whether iCloud has this file, waiting up to half a minute. A file outside iCloud, as in a test, has nowhere to go.
    @concurrent nonisolated private func isUploaded(_ url: URL, timeout: TimeInterval = 30) async -> Bool {
        guard fileManager.isUbiquitousItem(at: url) else { return true }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            // First, or a file that was there before reads as uploaded in the moment before its new version is sent.
            try? await Task.sleep(for: .seconds(1))
            // A new URL each time: one keeps the values it read before.
            let values = try? URL(fileURLWithPath: url.path).resourceValues(
                forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey])
            if values?.ubiquitousItemIsUploaded == true, values?.ubiquitousItemIsUploading != true { return true }
        }
        return false
    }

    // MARK: - The list of libraries moved off iCloud

    /// Throws while the list is in iCloud and not on this device, or holds what this version can't read.
    @concurrent nonisolated func librariesMovedOffICloud(in sharedRoot: URL) async throws -> Set<UUID> {
        let url = sharedRoot.appendingPathComponent(Self.movedOffLibrariesFileName)
        guard ubiquitousItemExists(at: url) else { return [] }
        guard await ensureItemsAvailableLocally([url], timeout: 10).isEmpty else { throw WorkspaceSyncError.movedOffListUnavailable }
        let ids = try UnreadableList.sharedEntries(ofList: [String].self, in: Self.coordinatedReadData(from: url), of: url)
        return Set(ids.compactMap(UUID.init(uuidString:)))
    }

    nonisolated func changeLibrariesMovedOffICloud(in sharedRoot: URL, _ change: (inout Set<String>) -> Void) throws {
        let url = sharedRoot.appendingPathComponent(Self.movedOffLibrariesFileName)
        guard !ubiquitousPlaceholderExists(for: url) else { throw WorkspaceSyncError.movedOffListUnavailable }
        try Self.coordinatedMergeData(at: url) { existing in
            var ids = Set(try existing.map { try UnreadableList.sharedEntries(ofList: [String].self, in: $0, of: url) } ?? [])
            change(&ids)
            return try Self.sortedJSON(ids.sorted())
        }
    }
}
