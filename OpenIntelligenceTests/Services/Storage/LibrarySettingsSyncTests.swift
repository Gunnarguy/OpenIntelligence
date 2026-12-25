//
//  LibrarySettingsSyncTests.swift
//  OpenIntelligenceTests
//
//  Whose settings an iCloud library keeps when two copies differ (`WorkspaceSyncService.mergeContainers`), and what of a
//  deleted library's conversations is removed (2026-12-24). Through 5.9 the copy in iCloud always won, so a rename was
//  undone by the next pass. Not covered: two devices in iCloud, which needs both.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class LibrarySettingsSyncTests: XCTestCase {
    private var suite = ""
    private var service: WorkspaceSyncService!
    private var folder: URL!

    override func setUp() async throws {
        suite = "LibrarySettingsSyncTests-\(UUID().uuidString)"
        service = WorkspaceSyncService(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        service = nil
    }

    private let id = UUID()

    private func copy(_ name: String, edited: Date?, translation: String? = nil, description: String? = nil) -> KnowledgeContainer {
        KnowledgeContainer(
            id: id, name: name, colorHex: name == "Old" ? "#000000" : "#FFFFFF", description: description,
            embeddingProviderId: name == "Old" ? "old-model" : "new-model",
            preferredTranslationLanguage: translation, syncMode: .iCloudShared, settingsEditedAt: edited)
    }

    private func merged(shared: KnowledgeContainer, local: KnowledgeContainer) throws -> KnowledgeContainer {
        let result = service.mergeContainers(shared: [shared], local: [local]).containers
        XCTAssertEqual(result.count, 1)
        return try XCTUnwrap(result.first)
    }

    func testTheSettingsSavedLastWin() throws {
        let earlier = Date(timeIntervalSince1970: 1_800_000_000)
        let later = earlier.addingTimeInterval(60)

        let mine = try merged(
            shared: copy("Old", edited: earlier, translation: "es", description: "Before"), local: copy("New", edited: later))
        XCTAssertEqual(mine.name, "New")
        XCTAssertEqual(mine.colorHex, "#FFFFFF")
        XCTAssertNil(mine.preferredTranslationLanguage, "turning translation off counts as a setting")
        XCTAssertEqual(mine.settingsEditedAt, later)
        XCTAssertEqual(mine.embeddingProviderId, "old-model", "the stored vectors were made with the shared copy's model")

        let theirs = try merged(
            shared: copy("New", edited: later),
            local: copy("Old", edited: earlier, translation: "es", description: "Before"))
        XCTAssertEqual(theirs.name, "New")
        XCTAssertNil(theirs.preferredTranslationLanguage)
        XCTAssertNil(theirs.description, "a blank one saved last counts too")
    }

    func testAnEditWinsOverACopyWithNoDate() throws {
        XCTAssertEqual(try merged(shared: copy("Old", edited: nil), local: copy("New", edited: Date())).name, "New")
        XCTAssertEqual(try merged(shared: copy("New", edited: Date()), local: copy("Old", edited: nil)).name, "New")
    }

    func testCopiesWithNoDatesMergeAsBefore() throws {
        let result = try merged(shared: copy("Old", edited: nil), local: copy("New", edited: nil, translation: "es"))
        XCTAssertEqual(result.name, "Old")
        XCTAssertEqual(result.preferredTranslationLanguage, "es")
    }

    func testTheDateIsSavedAndALibraryWithoutOneStillOpens() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let saved = try JSONEncoder().encode(copy("New", edited: date))
        XCTAssertEqual(try JSONDecoder().decode(KnowledgeContainer.self, from: saved).settingsEditedAt, date)
        let older = try JSONEncoder().encode(copy("New", edited: nil))
        XCTAssertFalse(String(decoding: older, as: UTF8.self).contains("settingsEditedAt"))
        XCTAssertNil(try JSONDecoder().decode(KnowledgeContainer.self, from: older).settingsEditedAt)
    }

    /// Only a library recorded as deleted loses its conversations in iCloud, never one this device just doesn't list.
    func testOnlyADeletedLibrarysConversationsAreRemovedFromICloud() async throws {
        let deleted = UUID()
        let elsewhere = UUID()
        for library in [deleted, elsewhere] {
            let conversations = folder.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: conversations.appendingPathComponent("a.json"))
        }
        try await service.cleanupSharedWorkspace(
            sharedRoot: folder, syncedContainerIDs: [], deletedContainerIDs: [deleted], referencedRelativePaths: [])
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("EvidenceThreads").path)
        XCTAssertEqual(left, [elsewhere.uuidString])
    }

    func testDeletingALibraryRemovesItsConversationsOnly() throws {
        let store = EvidenceThreadStore(root: folder.appendingPathComponent("EvidenceThreads", isDirectory: true), legacyRoots: [])
        let gone = UUID()
        let kept = UUID()
        for library in [gone, kept] {
            try store.saveThread(
                EvidenceThread(id: UUID(), containerId: library, title: "T", createdAt: Date(), updatedAt: Date(), messages: []))
        }
        store.deleteThreads(ofDeletedLibrary: gone)
        XCTAssertEqual(try store.listThreads(containerId: gone).count, 0)
        XCTAssertEqual(try store.listThreads(containerId: kept).count, 1)
    }
}
