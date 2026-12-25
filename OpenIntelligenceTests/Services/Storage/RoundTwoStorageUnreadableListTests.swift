//
//  RoundTwoStorageUnreadableListTests.swift
//  OpenIntelligenceTests
//
//  A sync pass over a list with one entry this version cannot read, which through 5.9 read as an empty list.
//  `UnreadableListTests` covers the reading itself; these run the pass that has to use it, between two temporary folders.
//  Not covered: iCloud itself.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoStorageUnreadableListTests: XCTestCase {
    private var root: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var keptBefore: Set<String> = []
    private var local: URL { root.appendingPathComponent("local") }
    private var shared: URL { root.appendingPathComponent("shared") }

    override func setUpWithError() throws {
        keptBefore = keptLists()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RoundTwoLists-\(UUID().uuidString)")
        for folder in [local, shared] {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent("ImportedDocuments"), withIntermediateDirectories: true)
        }
        suite = "RoundTwoStorageUnreadableListTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(WorkspaceTier.pro.rawValue, forKey: "entitlement.activeTier")
    }

    override func tearDownWithError() throws {
        // A pass keeps an unreadable list in the app's own folder, and one left there stops the app's clean-up.
        for name in keptLists().subtracting(keptBefore) {
            try? FileManager.default.removeItem(at: UnreadableList.folder.appendingPathComponent(name))
        }
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func keptLists() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: UnreadableList.folder.path)) ?? [])
    }

    private func document(_ name: String, in library: UUID) throws -> Document {
        let file = local.appendingPathComponent("ImportedDocuments/\(name)")
        try Data(name.utf8).write(to: file)
        return Document(
            filename: name, fileURL: file, storageRelativePath: "ImportedDocuments/\(name)", contentType: .text,
            totalChunks: 1, containerId: library)
    }

    /// A list as a newer version could save it: these entries, and one this version cannot read.
    private func withAnUnreadableEntry(_ list: some Encodable) throws -> Data {
        var entries = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(list)) as? [Any])
        entries.append(["id": 7])
        return try JSONSerialization.data(withJSONObject: entries)
    }

    private func pass(local localSide: WorkspaceInventory, shared sharedSide: WorkspaceInventory) async throws {
        _ = try await WorkspaceSyncService(defaults: defaults).synchronizeConfiguredLibraries(
            localRoot: local, sharedRoot: shared, localInventory: localSide, sharedInventory: sharedSide,
            strategy: .mergeLibraries)
    }

    func testADocumentListedWhileAPassRunsStaysBesideAnUnreadableEntry() async throws {
        let library = KnowledgeContainer(name: "Synced", syncMode: .iCloudShared)
        let known = try document("known.txt", in: library.id)
        let late = try document("late.txt", in: library.id)
        try JSONEncoder().encode([library]).write(to: local.appendingPathComponent("containers.json"))
        let list = local.appendingPathComponent("documents_metadata.json")
        try withAnUnreadableEntry([known, late]).write(to: list)

        try await pass(
            local: WorkspaceInventory(containers: [library], documents: [known]),
            shared: WorkspaceInventory(containers: [], documents: []))

        let after = try JSONDecoder().decode([Document].self, from: Data(contentsOf: list))
        XCTAssertEqual(after.map(\.filename).sorted(), ["known.txt", "late.txt"])
        XCTAssertTrue(
            keptLists().subtracting(keptBefore).contains { $0.hasPrefix("documents_metadata-") },
            "the file with the unreadable entry was not kept")
    }

    /// The unreadable entry's own file is named by no record this version can read, so it must stay where it is.
    func testAFileNoReadableEntryNamesStaysWhileAListIsUnreadable() async throws {
        let library = KnowledgeContainer(name: "Synced", syncMode: .iCloudShared)
        let known = try document("known.txt", in: library.id)
        // The file in this test's folder; the document's own `fileURL` is in the app's.
        _ = try document("unnamed.txt", in: library.id)
        let unnamed = local.appendingPathComponent("ImportedDocuments/unnamed.txt")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: unnamed.path)
        try JSONEncoder().encode([library]).write(to: local.appendingPathComponent("containers.json"))
        let list = local.appendingPathComponent("documents_metadata.json")
        let inventory = WorkspaceInventory(containers: [library], documents: [known])
        let nothing = WorkspaceInventory(containers: [], documents: [])

        try withAnUnreadableEntry([known]).write(to: list)
        try await pass(local: inventory, shared: nothing)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unnamed.path), "the document's only original was set aside")

        // With the list whole and nothing kept, the same file is a leftover.
        for name in keptLists().subtracting(keptBefore) {
            try FileManager.default.removeItem(at: UnreadableList.folder.appendingPathComponent(name))
        }
        try XCTSkipIf(keptBefore.contains { $0.hasPrefix("documents_metadata-") || $0.hasPrefix("ingestion_queue-") })
        try JSONEncoder().encode([known]).write(to: list)
        try await pass(local: inventory, shared: nothing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: unnamed.path))
    }

    func testICloudsLibraryListWithANewerEntryIsLeftAsItIs() async throws {
        let mine = KnowledgeContainer(name: "Mine", syncMode: .iCloudShared)
        let theirs = KnowledgeContainer(name: "Theirs", syncMode: .iCloudShared)
        try JSONEncoder().encode([mine]).write(to: local.appendingPathComponent("containers.json"))
        let list = shared.appendingPathComponent("containers.json")
        let before = try withAnUnreadableEntry([theirs])
        try before.write(to: list)

        do {
            try await pass(
                local: WorkspaceInventory(containers: [mine], documents: []),
                shared: WorkspaceInventory(containers: [theirs], documents: []))
            XCTFail("the pass went on over a list it could not read in full")
        } catch {}

        XCTAssertEqual(try Data(contentsOf: list), before)
    }
}
