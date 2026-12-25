//
//  SyncKeepsDocumentsTests.swift
//  OpenIntelligenceTests
//
//  What a sync pass may take from a person, found wrong in 5.9's code on 2026-12-24: a Local Only library's documents
//  were removed because another device had deleted its own copy, a library set to iCloud Sync after another device
//  deleted it was destroyed, Use iCloud State Here emptied documents iCloud didn't have, and a file another device had
//  just published was deleted. Runs passes between two temporary folders. Not covered: iCloud itself.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class SyncKeepsDocumentsTests: XCTestCase {
    private var root: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var local: URL { root.appendingPathComponent("local") }
    private var shared: URL { root.appendingPathComponent("shared") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("synckeeps-\(UUID().uuidString)")
        for folder in [local, shared] {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent("ImportedDocuments"), withIntermediateDirectories: true)
        }
        suite = "SyncKeepsDocumentsTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        // Two synced libraries need a plan that allows them.
        defaults.set(WorkspaceTier.pro.rawValue, forKey: "entitlement.activeTier")
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func library(_ name: String, _ mode: LibrarySyncMode) -> KnowledgeContainer {
        KnowledgeContainer(name: name, syncMode: mode)
    }

    /// A document in `library` with its file in `side`.
    private func document(_ name: String, in library: UUID, on side: URL, age: TimeInterval = 3_600) throws -> Document {
        let file = side.appendingPathComponent("ImportedDocuments/\(name)")
        try Data(name.utf8).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: file.path)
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

    private func pass(
        local localSide: ([KnowledgeContainer], [Document]), shared sharedSide: ([KnowledgeContainer], [Document]),
        _ strategy: SyncResolutionStrategy = .mergeLibraries
    ) async throws -> [String] {
        try write(localSide.0, "containers.json", to: local)
        try write(localSide.1, "documents_metadata.json", to: local)
        try write(sharedSide.0, "containers.json", to: shared)
        try write(sharedSide.1, "documents_metadata.json", to: shared)
        return try await WorkspaceSyncService(defaults: defaults).synchronizeConfiguredLibraries(
            localRoot: local, sharedRoot: shared,
            localInventory: WorkspaceInventory(containers: localSide.0, documents: localSide.1),
            sharedInventory: WorkspaceInventory(containers: sharedSide.0, documents: sharedSide.1), strategy: strategy)
    }

    private func names(on side: URL) -> [String] {
        (read([Document].self, "documents_metadata.json", from: side) ?? []).map(\.filename).sorted()
    }

    func testDeletingOnAnotherDeviceLeavesALocalOnlyLibraryAlone() async throws {
        let mine = library("Mine", .localOnly)
        let synced = library("Synced", .iCloudShared)
        let kept = try document("kept.txt", in: mine.id, on: local)
        let other = try document("other.txt", in: synced.id, on: local)
        try write([kept.id.uuidString], "deleted_documents.json", to: shared)

        _ = try await pass(local: ([mine, synced], [kept, other]), shared: ([], []))

        XCTAssertEqual(names(on: local), ["kept.txt", "other.txt"])
        XCTAssertFalse(
            (read([String].self, "deleted_documents.json", from: local) ?? []).contains(kept.id.uuidString),
            "a document recorded as deleted is left out at the library's next save")
        XCTAssertEqual(names(on: shared), ["other.txt"])
    }

    func testDeletingInALocalOnlyLibraryIsNotSentToICloud() async throws {
        let synced = library("Synced", .iCloudShared)
        let other = try document("other.txt", in: synced.id, on: local)
        let gone = UUID().uuidString
        try write([gone], "deleted_documents.json", to: local)
        try write([gone], WorkspaceSyncService.localDeletionsFileName, to: local)

        _ = try await pass(local: ([synced], [other]), shared: ([], []))

        XCTAssertFalse((read([String].self, "deleted_documents.json", from: shared) ?? []).contains(gone))
        XCTAssertTrue((read([String].self, "deleted_documents.json", from: local) ?? []).contains(gone))
    }

    func testALibraryDeletedFromICloudBeforeItSyncedHereStaysOnThisDevice() async throws {
        let mine = library("Mine", .iCloudShared)
        let kept = try document("kept.txt", in: mine.id, on: local)
        try write([mine.id.uuidString], "deleted_containers.json", to: shared)
        try write([kept.id.uuidString], "deleted_documents.json", to: shared)

        let stayed = try await pass(local: ([mine], [kept]), shared: ([], []))

        XCTAssertEqual(stayed, ["Mine"])
        let after = read([KnowledgeContainer].self, "containers.json", from: local) ?? []
        XCTAssertEqual(after.map(\.id), [mine.id])
        XCTAssertEqual(after.first?.syncMode, .localOnly)
        XCTAssertEqual(names(on: local), ["kept.txt"])
    }

    func testALibraryThisDeviceWasSyncingGoesWhenAnotherDeviceDeletesIt() async throws {
        let mine = library("Mine", .iCloudShared)
        let other = library("Other", .iCloudShared)
        let first = try document("first.txt", in: mine.id, on: local)
        let second = try document("second.txt", in: other.id, on: local)
        _ = try await pass(local: ([mine, other], [first, second]), shared: ([], []))

        try write([mine.id.uuidString], "deleted_containers.json", to: shared)
        try write([first.id.uuidString], "deleted_documents.json", to: shared)
        let stayed = try await pass(local: ([mine, other], [first, second]), shared: ([other], [second]))

        XCTAssertEqual(stayed, [])
        XCTAssertEqual((read([KnowledgeContainer].self, "containers.json", from: local) ?? []).map(\.name), ["Other"])
    }

    func testUseICloudStateKeepsADocumentICloudDoesNotHave() async throws {
        let both = library("Both", .iCloudShared)
        let here = try document("here.txt", in: both.id, on: local)
        let there = try document("there.txt", in: both.id, on: shared)
        // Each side's search index holds its own document's passage. Listed without its passages, a document can't be
        // searched, which is what 5.9 left (the lists alone passed without this check).
        for (side, document) in [(local, here), (shared, there)] {
            let store = passages(of: both, on: side)
            try await store.storeBatch(chunks: [
                DocumentChunk(
                    documentId: document.id, content: document.filename,
                    embedding: (0..<both.embeddingDim).map { $0 == 0 ? 1 : 0.01 },
                    metadata: ChunkMetadata(chunkIndex: 0))
            ])
            try await store.persist()
        }

        _ = try await pass(local: ([both], [here]), shared: ([both], [there]), .useICloudWorkspace)

        XCTAssertEqual(names(on: local), ["here.txt", "there.txt"])
        XCTAssertEqual(names(on: shared), ["here.txt", "there.txt"], "it reaches iCloud too, as a merge would have it")
        for side in [local, shared] {
            for document in [here, there] {
                let count = try await passages(of: both, on: side).chunkCount(forDocument: document.id)
                XCTAssertEqual(count, 1, "\(document.filename) in \(side.lastPathComponent)")
            }
        }
    }

    private func passages(of library: KnowledgeContainer, on side: URL) -> BNNSVectorDatabase {
        BNNSVectorDatabase(
            dimension: library.embeddingDim,
            storageURL: WorkspaceSyncService(defaults: defaults).vectorStoreBaseURL(for: library.id, in: side))
    }

    /// This device has nothing to sync, and iCloud's lists gained a library after the pass read them.
    func testAnEmptyPassLeavesALibraryAnotherDeviceJustPublished() async throws {
        let theirs = library("Theirs", .iCloudShared)
        let page = try document("theirs.txt", in: theirs.id, on: shared)
        try write([theirs], "containers.json", to: shared)
        try write([page], "documents_metadata.json", to: shared)
        let empty = WorkspaceInventory(containers: [], documents: [])

        try await WorkspaceSyncService(defaults: defaults).synchronizeConfiguredLibraries(
            localRoot: local, sharedRoot: shared, localInventory: empty, sharedInventory: empty,
            strategy: .mergeLibraries)

        XCTAssertEqual((read([KnowledgeContainer].self, "containers.json", from: shared) ?? []).map(\.name), ["Theirs"])
        XCTAssertEqual(names(on: shared), ["theirs.txt"])
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: shared.appendingPathComponent("ImportedDocuments/theirs.txt").path))
    }

    /// Through 5.9 a file no list named went from iCloud once it was 15 minutes old. The list that names it can be late.
    func testAFileNoListNamesStaysInICloudHoweverOldItIs() async throws {
        let synced = library("Synced", .iCloudShared)
        let other = try document("other.txt", in: synced.id, on: local)
        for (name, age) in [("just-published.txt", 60.0), ("left-over.txt", 7_200)] {
            _ = try document(name, in: synced.id, on: shared, age: age)
        }

        _ = try await pass(local: ([synced], [other]), shared: ([synced], []))

        let files = try FileManager.default.contentsOfDirectory(
            atPath: shared.appendingPathComponent("ImportedDocuments").path)
        XCTAssertTrue(files.contains("just-published.txt"))
        XCTAssertTrue(files.contains("left-over.txt"))
    }
}
