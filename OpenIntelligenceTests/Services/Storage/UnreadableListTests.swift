//
//  UnreadableListTests.swift
//  OpenIntelligenceTests
//
//  A saved list of libraries or documents that this version cannot read is kept, and never replaced by an empty one
//  (`UnreadableList`, 2026-12-24). Not covered: a list iCloud is still downloading, which needs iCloud.
//

import XCTest

@testable import OpenIntelligence

final class UnreadableListTests: XCTestCase {
    private var folder: URL!
    private var list: URL { folder.appendingPathComponent("containers.json") }
    private var kept: URL { folder.appendingPathComponent("UnreadableLists", isDirectory: true) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnreadableListTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func keptFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: kept.path)) ?? []).sorted()
    }

    @MainActor
    private func library(_ name: String) throws -> String {
        String(decoding: try JSONEncoder().encode(KnowledgeContainer(name: name)), as: UTF8.self)
    }

    @MainActor
    func testAReadableListIsReadAndNothingIsKept() throws {
        let data = Data("[\(try library("A")),\(try library("B"))]".utf8)
        XCTAssertEqual(
            try UnreadableList.entries(KnowledgeContainer.self, in: data, of: list, keepingIn: kept).map(\.name), ["A", "B"])
        XCTAssertFalse(UnreadableList.isKept(list, in: kept))
        XCTAssertEqual(keptFiles(), [])
    }

    @MainActor
    func testOneUnreadableEntryLeavesTheOthersAndKeepsTheFile() throws {
        let data = Data("[\(try library("A")),{\"id\":7},\(try library("B"))]".utf8)
        XCTAssertEqual(
            try UnreadableList.entries(KnowledgeContainer.self, in: data, of: list, keepingIn: kept).map(\.name), ["A", "B"])
        XCTAssertEqual(
            try UnreadableList.entries(ofList: [KnowledgeContainer].self, in: data, of: list, keepingIn: kept).map(\.name),
            ["A", "B"])
        XCTAssertTrue(UnreadableList.isKept(list, in: kept))
        let name = try XCTUnwrap(keptFiles().first)
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent(name)), data, "every byte of it")

        // Read again, it is the same file.
        _ = try UnreadableList.entries(KnowledgeContainer.self, in: data, of: list, keepingIn: kept)
        XCTAssertEqual(keptFiles().count, 1)
        XCTAssertFalse(UnreadableList.isKept(folder.appendingPathComponent("documents_metadata.json"), in: kept))
    }

    @MainActor
    func testADamagedFileIsKept() throws {
        let data = Data("[{\"id\":".utf8)
        XCTAssertEqual(try UnreadableList.entries(KnowledgeContainer.self, in: data, of: list, keepingIn: kept).count, 0)
        XCTAssertTrue(UnreadableList.isKept(list, in: kept))
    }

    @MainActor
    func testAFileThatCannotBeKeptStopsTheSave() throws {
        try Data().write(to: kept)  // A file stands where the folder would go.
        XCTAssertThrowsError(
            try UnreadableList.entries(KnowledgeContainer.self, in: Data("[1]".utf8), of: list, keepingIn: kept))
    }

    /// An entry a newer version wrote is never written away by this one, and a damaged file does not stop sync for good.
    @MainActor
    func testASharedListWithANewerEntryIsLeftAlone() throws {
        let newer = Data("[\(try library("A")),{\"id\":7}]".utf8)
        XCTAssertThrowsError(
            try UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: newer, of: list, keepingIn: kept))
        XCTAssertEqual(keptFiles(), [])
        XCTAssertEqual(
            try UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: Data("[{".utf8), of: list, keepingIn: kept).count, 0)
        XCTAssertEqual(keptFiles().count, 1)
    }
}
