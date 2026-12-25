//
//  DocumentImportReviewTests.swift
//  OpenIntelligenceTests
//
//  The import review offers to import only files that can be read (2026-12-24). It said a .doc file can't be read and then
//  asked "Import anyway?", which always failed. Also a dropped package, which was left out with no word said. Not covered:
//  the alert's buttons, and a second review that waits for the first, which live in the view.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class DocumentImportReviewTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentImportReviewTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ data: Data = Data("text".utf8)) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// The directory of a ZIP archive that names one file, which is what tells the Office reader it can open one.
    private func archive(naming path: String) -> Data {
        var entry = [UInt8](repeating: 0, count: 46)
        entry.replaceSubrange(0..<4, with: [0x50, 0x4B, 0x01, 0x02])
        entry[28] = UInt8(path.utf8.count)
        entry += Array(path.utf8)
        var end = [UInt8](repeating: 0, count: 22)
        end.replaceSubrange(0..<4, with: [0x50, 0x4B, 0x05, 0x06])
        end[8] = 1
        end[10] = 1
        end[12] = UInt8(entry.count)
        return Data(entry + end)
    }

    func testFilesThatAlwaysFailAreNotOffered() throws {
        let old = try file("Letter.doc")
        let song = try file("Song.flac")
        let review = DocumentImportReview(urls: [old, song])
        XCTAssertTrue(review.needsReview)
        XCTAssertEqual(review.importable, [])
        XCTAssertEqual(review.unreadable, [old, song])
        XCTAssertTrue(review.message.hasSuffix("Nothing was added."))
        XCTAssertFalse(review.message.contains("Import anyway?"))
    }

    func testAMixedBatchOffersTheOthers() throws {
        let lease = try file("Lease.pdf")
        let old = try file("Budget.xls")
        let memo = try file("Memo.m4a")
        let review = DocumentImportReview(urls: [lease, old, memo])
        XCTAssertEqual(review.importable, [lease, memo])
        XCTAssertEqual(review.unreadable, [old])
        XCTAssertTrue(review.message.contains("Can't be read as they are: Budget.xls."))
        XCTAssertTrue(review.message.hasSuffix("Import the others?"))
    }

    func testFilesThatImportWithLessAreStillAskedAbout() throws {
        let memo = try file("Memo.m4a")
        let review = DocumentImportReview(urls: [memo])
        XCTAssertEqual(review.importable, [memo])
        XCTAssertEqual(review.unreadable, [])
        XCTAssertTrue(review.message.hasSuffix("Import anyway?"))
    }

    /// The reader opens .doc as it does .docx, so a modern file under the old name imports and must not be refused.
    func testAModernOfficeFileUnderAnOldNameIsNotRefused() throws {
        let renamed = try file("Letter.doc", archive(naming: "word/document.xml"))
        let review = DocumentImportReview(urls: [renamed])
        XCTAssertEqual(review.importable, [renamed])
        XCTAssertFalse(review.needsReview)
    }

    /// A Pages file saved as a folder can hold text the app reads.
    func testAPagesFileThatIsAFolderIsStillOffered() throws {
        let letter = folder.appendingPathComponent("Letter.pages", isDirectory: true)
        try FileManager.default.createDirectory(at: letter, withIntermediateDirectories: true)
        let review = DocumentImportReview(urls: [letter])
        XCTAssertTrue(review.needsReview)
        XCTAssertEqual(review.importable, [letter])
    }

    /// Nothing is copied into the app's folder here: a package is left out, and this one is empty.
    func testADroppedPackageIsNamed() throws {
        let package = folder.appendingPathComponent("Notes.rtfd", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let isPackage = try package.resourceValues(forKeys: [.isPackageKey]).isPackage
        try XCTSkipUnless(isPackage == true, "this system doesn't read .rtfd as a package")

        let staged = ImportedFileStaging.copyIntoWorkspaceExpandingFolders([package])
        XCTAssertEqual(staged.files, [])
        XCTAssertEqual(staged.failures.count, 1)
        XCTAssertTrue(staged.failures.first?.hasPrefix("Notes.rtfd: ") == true)
        XCTAssertEqual(staged.shortfall(folderLimit: 500), staged.failures)
    }
}
