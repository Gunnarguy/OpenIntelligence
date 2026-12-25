//
//  RoundTwoSyncPassTests.swift
//  OpenIntelligenceTests
//
//  What a sync pass left wrong after the first round of 2026-12-24's fixes: a document deleted while its library was
//  Local Only came back on every pass, a library deleted here was copied back unseen, settings saved while a pass ran
//  were written over, and Use iCloud State Here dropped the imports waiting on this device. Runs passes between two
//  temporary folders. Not covered: iCloud itself.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoSyncPassTests: XCTestCase {
    private var root: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var local: URL { root.appendingPathComponent("local") }
    private var shared: URL { root.appendingPathComponent("shared") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("roundtwosync-\(UUID().uuidString)")
        for folder in [local, shared] {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent("ImportedDocuments"), withIntermediateDirectories: true)
        }
        suite = "RoundTwoSyncPassTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(WorkspaceTier.pro.rawValue, forKey: "entitlement.activeTier")
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func library(_ name: String, _ mode: LibrarySyncMode = .iCloudShared) -> KnowledgeContainer {
        KnowledgeContainer(name: name, syncMode: mode)
    }

    /// A document in `library` with its file in `side`, old enough that no pass takes it for one still arriving. One from
    /// before libraries names none.
    private func document(_ name: String, in library: UUID?, on side: URL) throws -> Document {
        let file = side.appendingPathComponent("ImportedDocuments/\(name)")
        try Data(name.utf8).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: file.path)
        return Document(
            filename: name, fileURL: file, storageRelativePath: "ImportedDocuments/\(name)", contentType: .text,
            totalChunks: 1, containerId: library)
    }

    private func write<T: Encodable>(_ value: T, _ name: String, to side: URL) throws {
        try JSONEncoder().encode(value).write(to: side.appendingPathComponent(name))
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String, from side: URL) -> T? {
        (try? Data(contentsOf: side.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func libraries(on side: URL) -> [KnowledgeContainer] {
        read([KnowledgeContainer].self, "containers.json", from: side) ?? []
    }

    private func names(on side: URL) -> [String] {
        (read([Document].self, "documents_metadata.json", from: side) ?? []).map(\.filename).sorted()
    }

    private func deletions(_ name: String, on side: URL) -> Set<String> {
        Set(read([String].self, name, from: side) ?? [])
    }

    /// Writes both sides' lists and runs a pass that read them. `savedMeanwhile` is what this device's library list holds
    /// by the time the pass writes it.
    private func pass(
        local localSide: ([KnowledgeContainer], [Document]), shared sharedSide: ([KnowledgeContainer], [Document]),
        savedMeanwhile: [KnowledgeContainer]? = nil, _ strategy: SyncResolutionStrategy = .mergeLibraries
    ) async throws {
        try write(savedMeanwhile ?? localSide.0, "containers.json", to: local)
        try write(localSide.1, "documents_metadata.json", to: local)
        try write(sharedSide.0, "containers.json", to: shared)
        try write(sharedSide.1, "documents_metadata.json", to: shared)
        try await WorkspaceSyncService(defaults: defaults).synchronizeConfiguredLibraries(
            localRoot: local, sharedRoot: shared,
            localInventory: WorkspaceInventory(containers: localSide.0, documents: localSide.1),
            sharedInventory: WorkspaceInventory(containers: sharedSide.0, documents: sharedSide.1), strategy: strategy)
    }

    // MARK: - Deleted documents

    func testADocumentDeletedWhileItsLibraryWasLocalOnlyComesBackOnceAndCanThenBeDeleted() async throws {
        let synced = library("Synced")
        let deleted = try document("deleted.txt", in: synced.id, on: shared)
        let other = try document("other.txt", in: synced.id, on: shared)
        let id = deleted.id.uuidString
        try write([id], "deleted_documents.json", to: local)
        try write([id], WorkspaceSyncService.localDeletionsFileName, to: local)

        try await pass(local: ([synced], []), shared: ([synced], [deleted, other]))

        XCTAssertEqual(names(on: local), ["deleted.txt", "other.txt"])
        XCTAssertEqual(names(on: shared), ["deleted.txt", "other.txt"], "the other devices keep it")
        XCTAssertFalse(deletions("deleted_documents.json", on: shared).contains(id))
        XCTAssertFalse(deletions("deleted_documents.json", on: local).contains(id), "recorded, it goes at the next save")
        XCTAssertFalse(deletions(WorkspaceSyncService.localDeletionsFileName, on: local).contains(id))

        // Deleted again, now in a library that syncs.
        try write([id], "deleted_documents.json", to: local)
        try await pass(local: ([synced], [other]), shared: ([synced], [deleted, other]))

        XCTAssertEqual(names(on: local), ["other.txt"])
        XCTAssertEqual(names(on: shared), ["other.txt"])
        XCTAssertTrue(deletions("deleted_documents.json", on: shared).contains(id))
    }

    func testADocumentOfALibraryAnotherDeviceDeletedGoesWithTheLibrary() async throws {
        let mine = library("Mine")
        let gone = UUID()
        let kept = try document("mine.txt", in: mine.id, on: local)
        let left = try document("left.txt", in: gone, on: local)
        try write([gone.uuidString], "deleted_containers.json", to: shared)

        try await pass(local: ([mine], [kept, left]), shared: ([mine], []))

        XCTAssertEqual(names(on: local), ["mine.txt"])
    }

    /// A record from before libraries names none and belongs to the first one.
    func testADocumentThatNamesNoLibraryGoesWithTheFirstLibrary() async throws {
        let first = KnowledgeContainer(
            name: "First", createdAt: Date(timeIntervalSinceNow: -86_400), syncMode: .iCloudShared)
        let second = library("Second")
        let old = try document("old.txt", in: nil, on: local)
        let kept = try document("kept.txt", in: second.id, on: local)

        try await pass(local: ([first, second], [old, kept]), shared: ([first, second], []))
        XCTAssertEqual(names(on: local), ["kept.txt", "old.txt"], "its library is still here")

        // Another device deletes the first library.
        try write([first.id.uuidString], "deleted_containers.json", to: shared)
        try await pass(local: ([first, second], [old, kept]), shared: ([second], [kept]))

        XCTAssertEqual(libraries(on: local).map(\.name), ["Second"])
        XCTAssertEqual(names(on: local), ["kept.txt"], "left in, it would show in Second with no passages")
    }

    // MARK: - Deleted libraries

    func testALibraryDeletedHereStaysInICloudAndIsNotCopiedBack() async throws {
        let mine = library("Mine")
        let theirs = library("Theirs")
        let page = try document("mine.txt", in: mine.id, on: local)
        let theirPage = try document("theirs.txt", in: theirs.id, on: shared)
        let waiting = IngestionItem(url: URL(fileURLWithPath: "/tmp/waiting.pdf"), containerId: theirs.id)
        try WorkspaceSyncService.writeJSON(
            PersistedIngestionQueueStateRecord(
                items: [waiting], contexts: [PersistedIngestionContextRecord(id: waiting.id, context: .userInitiated)],
                updatedAt: Date()),
            to: shared.appendingPathComponent("ingestion_queue.json"))
        defaults.set([theirs.id.uuidString], forKey: "deletedContainerIds")

        try await pass(local: ([mine], [page]), shared: ([theirs], [theirPage]))

        XCTAssertEqual(libraries(on: local).map(\.name), ["Mine"])
        XCTAssertEqual(names(on: local), ["mine.txt"])
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: local.appendingPathComponent("ImportedDocuments/theirs.txt").path))
        XCTAssertEqual(Set(libraries(on: shared).map(\.name)), ["Mine", "Theirs"])
        XCTAssertEqual(names(on: shared), ["mine.txt", "theirs.txt"])
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: shared.appendingPathComponent("ImportedDocuments/theirs.txt").path))
        let queue = read(PersistedIngestionQueueStateRecord.self, "ingestion_queue.json", from: shared)
        XCTAssertEqual(queue?.items.map(\.id), [waiting.id], "another device's import still waits")
    }

    func testTheListOfDeletedLibrariesIsKeptOnBothSides() throws {
        let here = UUID()
        let there = UUID()
        try write([here.uuidString], "deleted_containers.json", to: local)
        try write([there.uuidString], "deleted_containers.json", to: shared)

        let joined = WorkspaceSyncService(defaults: defaults).joinDeletedLibraries(localRoot: local, sharedRoot: shared)

        XCTAssertEqual(joined, [here, there])
        for side in [local, shared] {
            XCTAssertEqual(deletions("deleted_containers.json", on: side), [here.uuidString, there.uuidString])
        }
    }

    /// The file iCloud leaves in place of a list it hasn't downloaded yet.
    func testAListOfDeletedLibrariesStillInICloudIsNotWrittenOver() throws {
        let here = UUID()
        try write([here.uuidString], "deleted_containers.json", to: local)
        try Data().write(to: shared.appendingPathComponent(".deleted_containers.json.icloud"))
        let service = WorkspaceSyncService(defaults: defaults)

        XCTAssertThrowsError(try service.deletedLibraries(in: shared))
        XCTAssertEqual(service.joinDeletedLibraries(localRoot: local, sharedRoot: shared), [here])
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: shared.appendingPathComponent("deleted_containers.json").path))
    }

    func testTheLibrariesADeviceSyncedWithAnOlderVersionAreRecordedOnce() {
        let key = WorkspaceSyncService.syncedLibraryIdsDefaultsKey
        WorkspaceSyncService.updateSyncedLibraryIds(syncedNow: ["A"], in: defaults)
        XCTAssertNil(defaults.stringArray(forKey: key), "a device that never synced has none")

        defaults.set(true, forKey: WorkspaceSyncService.hasBootstrappedSharedWorkspaceDefaultsKey)
        WorkspaceSyncService.updateSyncedLibraryIds(syncedNow: ["B", "A"], in: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["A", "B"])

        // One set to Local Only goes, and one set to iCloud Sync since isn't taken for synced before its pass.
        WorkspaceSyncService.updateSyncedLibraryIds(syncedNow: ["B", "C"], in: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["B"])
    }

    // MARK: - Library settings

    /// 5.9 writes iCloud's list without the date. Adding it back and nothing else made the two rewrite it in turn.
    func testICloudsLibraryIsNotRewrittenForTheDateAlone() async throws {
        let there = library("Synced")
        var here = there
        here.settingsEditedAt = Date(timeIntervalSince1970: 1_700_000_000)

        try await pass(local: ([here], []), shared: ([there], []))

        XCTAssertNil(libraries(on: shared).first?.settingsEditedAt)
        XCTAssertEqual(libraries(on: local).first?.settingsEditedAt, here.settingsEditedAt, "this device keeps the date")

        here.name = "Renamed"
        try await pass(local: ([here], []), shared: ([there], []))

        XCTAssertEqual(libraries(on: shared).first?.name, "Renamed")
        XCTAssertEqual(libraries(on: shared).first?.settingsEditedAt, here.settingsEditedAt)
    }

    func testSettingsAndASyncModeSavedWhileAPassRunsStay() async throws {
        let first = library("First")
        let second = library("Second")
        var renamed = first
        renamed.name = "Renamed"
        renamed.settingsEditedAt = Date()
        var turnedOff = second
        turnedOff.syncMode = .localOnly

        try await pass(local: ([first, second], []), shared: ([first, second], []), savedMeanwhile: [renamed, turnedOff])

        let after = Dictionary(libraries(on: local).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(after[first.id]?.name, "Renamed")
        XCTAssertEqual(after[first.id]?.settingsEditedAt, renamed.settingsEditedAt)
        XCTAssertEqual(after[second.id]?.syncMode, .localOnly)
    }

    // MARK: - Use iCloud State Here

    func testUseICloudStateKeepsTheImportsWaitingHere() async throws {
        let both = library("Both")
        let waiting = IngestionItem(url: URL(fileURLWithPath: "/tmp/waiting.pdf"), containerId: both.id)
        try WorkspaceSyncService.writeJSON(
            PersistedIngestionQueueStateRecord(
                items: [waiting], contexts: [PersistedIngestionContextRecord(id: waiting.id, context: .userInitiated)],
                updatedAt: Date()),
            to: local.appendingPathComponent("ingestion_queue.json"))

        try await pass(local: ([both], []), shared: ([both], []), .useICloudWorkspace)

        let queue = read(PersistedIngestionQueueStateRecord.self, "ingestion_queue.json", from: local)
        XCTAssertEqual(queue?.items.map(\.id), [waiting.id])
    }

    // MARK: - Deleted conversations

    /// An entry that names the library is one 5.9 doesn't know: it puts its copy back each time iCloud's is gone.
    func testAConversationAnOlderVersionPutsBackIsRemovedFromICloudOnceAndStaysHidden() async throws {
        let synced = library("Synced")
        let thread = UUID().uuidString
        let path = "EvidenceThreads/\(synced.id.uuidString)/\(thread).json"
        let other = "EvidenceThreads/\(synced.id.uuidString)/\(UUID().uuidString).json"
        func put(_ path: String, on side: URL) throws {
            let url = side.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: url)
        }
        func isThere(_ path: String, on side: URL) -> Bool {
            FileManager.default.fileExists(atPath: side.appendingPathComponent(path).path)
        }
        try write(["\(synced.id.uuidString)/\(thread)"], EvidenceThreadStore.deletedThreadsFileName, to: local)
        for side in [local, shared] {
            try put(path, on: side)
            try put(other, on: side)
        }

        try await pass(local: ([synced], []), shared: ([synced], []))
        XCTAssertFalse(isThere(path, on: local))
        XCTAssertFalse(isThere(path, on: shared))
        XCTAssertTrue(isThere(other, on: local))

        try put(path, on: shared)
        try await pass(local: ([synced], []), shared: ([synced], []))
        XCTAssertTrue(isThere(path, on: shared), "removing it again would only have the other device put it back again")
        XCTAssertFalse(isThere(path, on: local))
    }

    func testAConversationThatCouldNotBeRemovedFromICloudIsRemovedAtTheNextPass() async throws {
        let manager = FileManager.default
        let synced = library("Synced")
        let thread = UUID().uuidString
        let folder = shared.appendingPathComponent("EvidenceThreads/\(synced.id.uuidString)")
        let file = folder.appendingPathComponent("\(thread).json")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: file)
        try write(["\(synced.id.uuidString)/\(thread)"], EvidenceThreadStore.deletedThreadsFileName, to: local)

        // Nothing can be removed from a folder that can't be written to.
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        try await pass(local: ([synced], []), shared: ([synced], []))
        XCTAssertTrue(manager.fileExists(atPath: file.path))

        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try await pass(local: ([synced], []), shared: ([synced], []))
        XCTAssertFalse(manager.fileExists(atPath: file.path))
    }

    // MARK: - What nothing removed

    /// Each 5.9 pass copied them back from iCloud for a library deleted here.
    func testADeletedLibrarysPassagesAndChatsAreRemoved() async throws {
        let deleted = UUID()
        let stillListed = UUID()
        func files(_ id: UUID) -> [URL] {
            [
                "vector_database_\(id.uuidString)_meta.json", "vector_database_\(id.uuidString)_vectors.bin",
                "vector_database_\(id.uuidString)_norms.bin", "vector_database_\(id.uuidString).json",
                "chat_history_\(id.uuidString).json", "transcript_\(id.uuidString).json",
                "conversation_memory_\(id.uuidString).json",
            ].map { local.appendingPathComponent($0) }
        }
        func left(_ id: UUID) -> Int {
            files(id).filter { FileManager.default.fileExists(atPath: $0.path) }.count
        }
        for file in files(deleted) + files(stillListed) { try Data("{}".utf8).write(to: file) }
        let snapshots = root.appendingPathComponent("SyncRecoverySnapshots")

        // The library list couldn't be read in full, so nothing goes.
        await WorkspaceSyncService.removeLeftovers(
            localRoot: local, snapshots: snapshots, deletedHere: [deleted, stillListed], listed: nil)
        XCTAssertEqual(left(deleted), 7)

        await WorkspaceSyncService.removeLeftovers(
            localRoot: local, snapshots: snapshots, deletedHere: [deleted, stillListed], listed: [stillListed])
        XCTAssertEqual(left(deleted), 0)
        XCTAssertEqual(left(stillListed), 7)
    }

    func testOldCopiesAndDeletedLibrariesConversationsAreRemoved() async throws {
        let manager = FileManager.default
        let snapshots = root.appendingPathComponent("SyncRecoverySnapshots")
        let held = local.appendingPathComponent(WorkspaceSyncService.orphanedDocumentsFolderName)
        for folder in [snapshots, held] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, days) in [("old", 40.0), ("recent", 2)] {
                let file = folder.appendingPathComponent(name)
                try Data(name.utf8).write(to: file)
                try manager.setAttributes(
                    [.modificationDate: Date(timeIntervalSinceNow: -days * 86_400)], ofItemAtPath: file.path)
            }
            // The days counted so far, last looked at two hours ago (5.9.1).
            let looked = Date(timeIntervalSinceNow: -7_200).timeIntervalSinceReferenceDate
            try Data(#"{"looked": \#(looked), "seconds": {"old": 3456000, "recent": 172800}}"#.utf8)
                .write(to: folder.appendingPathComponent(".waited.json"))
        }
        let deletedHere = UUID()
        let deletedElsewhere = UUID()
        let keptAsLocalOnly = UUID()
        func conversations(_ id: UUID) -> URL { local.appendingPathComponent("EvidenceThreads/\(id.uuidString)") }
        for id in [deletedHere, deletedElsewhere, keptAsLocalOnly] {
            try manager.createDirectory(at: conversations(id), withIntermediateDirectories: true)
        }
        try write([deletedElsewhere, keptAsLocalOnly].map(\.uuidString), "deleted_containers.json", to: local)

        // The library list couldn't be read in full, so no conversation goes.
        await WorkspaceSyncService.removeLeftovers(
            localRoot: local, snapshots: snapshots, deletedHere: [deletedHere], listed: nil)
        XCTAssertTrue(manager.fileExists(atPath: conversations(deletedHere).path))

        await WorkspaceSyncService.removeLeftovers(
            localRoot: local, snapshots: snapshots, deletedHere: [deletedHere], listed: [keptAsLocalOnly])
        XCTAssertFalse(manager.fileExists(atPath: conversations(deletedHere).path))
        XCTAssertFalse(manager.fileExists(atPath: conversations(deletedElsewhere).path))
        XCTAssertTrue(manager.fileExists(atPath: conversations(keptAsLocalOnly).path))
        func contents(_ folder: URL) throws -> [String] {
            try manager.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }.sorted()
        }
        XCTAssertEqual(try contents(snapshots), ["recent"])
        XCTAssertEqual(
            try contents(held), ["Conversations-\(deletedElsewhere.uuidString)", "recent"],
            "another device deleted that library, and what was said here can be the only copy")
    }
}
