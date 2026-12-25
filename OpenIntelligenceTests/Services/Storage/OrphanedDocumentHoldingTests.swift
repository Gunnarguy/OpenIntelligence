//
//  OrphanedDocumentHoldingTests.swift
//  OpenIntelligenceTests
//
//  A sync pass deleted a document file no record named. On 2026-11-03 that was the only local copy of a PDF a rebuild
//  was reading (its record had been removed 23 seconds earlier). From 5.8 such a file is moved into a holding folder,
//  kept 30 days, and the pass leaves every file alone while an import or rebuild is unfinished.
//

import XCTest

@testable import OpenIntelligence

final class OrphanedDocumentHoldingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("orphan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("ImportedDocuments"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func importedFile(_ name: String) throws -> URL {
        let url = root.appendingPathComponent("ImportedDocuments/\(name)")
        try Data("pdf".utf8).write(to: url)
        return url
    }

    func testAnUnreferencedFileIsMovedAsideNotDeleted() throws {
        let file = try importedFile("Yagishita.pdf")
        let destination = try XCTUnwrap(WorkspaceSyncService.moveOrphanedDocumentFile(file, localRoot: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(destination.deletingLastPathComponent().lastPathComponent, "OrphanedDocuments")
        XCTAssertEqual(try Data(contentsOf: destination), Data("pdf".utf8))
    }

    func testASecondFileOfTheSameNameDoesNotOverwriteTheFirst() throws {
        let first = try XCTUnwrap(WorkspaceSyncService.moveOrphanedDocumentFile(try importedFile("A.pdf"), localRoot: root))
        let second = try XCTUnwrap(WorkspaceSyncService.moveOrphanedDocumentFile(try importedFile("A.pdf"), localRoot: root))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    /// Looks once a day from `first` to `last`, counted from `start`, and returns how many files each look deleted.
    private func purgeDaily(_ days: ClosedRange<Int>, from start: Date, _ lists: URL) -> [Int] {
        days.map {
            WorkspaceSyncService.purgeOrphanedDocumentFiles(
                localRoot: root, now: start.addingTimeInterval(TimeInterval($0) * 86_400), unreadableLists: lists)
        }
    }

    func testAHeldFileIsDeletedOnlyAfterThirtyDays() throws {
        let movedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let held = try XCTUnwrap(
            WorkspaceSyncService.moveOrphanedDocumentFile(try importedFile("B.pdf"), localRoot: root, now: movedAt))
        // Not the app's own folder of kept lists, where one kept list stops every clean-up.
        let lists = root.appendingPathComponent("UnreadableLists")
        XCTAssertEqual(purgeDaily(0...30, from: movedAt, lists).reduce(0, +), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))
        XCTAssertEqual(purgeDaily(31...31, from: movedAt, lists), [1])
        XCTAssertFalse(FileManager.default.fileExists(atPath: held.path))
    }

    /// Through 5.9 a clock set more than 30 days ahead deleted every held original at the next pass (5.9.1).
    func testAClockSetAheadDeletesNothing() throws {
        let movedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let held = try XCTUnwrap(
            WorkspaceSyncService.moveOrphanedDocumentFile(try importedFile("D.pdf"), localRoot: root, now: movedAt))
        let lists = root.appendingPathComponent("UnreadableLists")
        XCTAssertEqual(purgeDaily(0...2, from: movedAt, lists).reduce(0, +), 0)

        let ahead = movedAt.addingTimeInterval(400 * 86_400)
        XCTAssertEqual(purgeDaily(0...3, from: ahead, lists), [0, 0, 0, 0])
        // Put right again, and the app closed for a year.
        XCTAssertEqual(purgeDaily(3...4, from: movedAt, lists), [0, 0])
        XCTAssertEqual(purgeDaily(365...366, from: movedAt, lists), [0, 0])
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))
    }

    /// The first look after an update has counted nothing yet, whatever the file's date says.
    func testTheFirstLookDeletesNothing() throws {
        let movedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let held = try XCTUnwrap(
            WorkspaceSyncService.moveOrphanedDocumentFile(try importedFile("E.pdf"), localRoot: root, now: movedAt))
        XCTAssertEqual(purgeDaily(90...90, from: movedAt, root.appendingPathComponent("UnreadableLists")), [0])
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))
    }

    /// A file set aside may belong to a document in a list that couldn't be read in full (found 2026-12-24).
    func testAHeldFileStaysWhileAnUnreadableListIsKept() throws {
        let movedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let later = movedAt.addingTimeInterval(31 * 86_400)
        let held = try XCTUnwrap(
            WorkspaceSyncService.moveOrphanedDocumentFile(try importedFile("C.pdf"), localRoot: root, now: movedAt))
        let lists = root.appendingPathComponent("UnreadableLists")
        for list in ["documents_metadata.json", "ingestion_queue.json"] {
            let url = root.appendingPathComponent(list)
            XCTAssertTrue(WorkspaceSyncService.listsWereReadInFull(localRoot: root, keptIn: lists))
            XCTAssertTrue(try UnreadableList.entries(Document.self, in: Data(#"[{"id": 7}]"#.utf8), of: url, keepingIn: lists).isEmpty)
            XCTAssertFalse(WorkspaceSyncService.listsWereReadInFull(localRoot: root, keptIn: lists), list)
            XCTAssertEqual(
                WorkspaceSyncService.purgeOrphanedDocumentFiles(localRoot: root, now: later, unreadableLists: lists), 0)
            XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))
            try FileManager.default.removeItem(at: lists)
        }
        // Its days begin to count once no list is kept.
        XCTAssertEqual(purgeDaily(0...30, from: later, lists).reduce(0, +), 0)
        XCTAssertEqual(purgeDaily(31...31, from: later, lists), [1])
    }

    func testPurgingWithNoHoldingFolderDoesNothing() {
        XCTAssertEqual(WorkspaceSyncService.purgeOrphanedDocumentFiles(localRoot: root), 0)
    }
}
