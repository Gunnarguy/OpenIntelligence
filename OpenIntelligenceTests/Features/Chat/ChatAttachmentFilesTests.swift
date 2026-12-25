//
//  ChatAttachmentFilesTests.swift
//  OpenIntelligenceTests
//
//  A file attached in Chat keeps its name, and its copy goes once its import has one of its own. Through 5.9 the name
//  started with a random id and the copy stayed for good. Each test works in a temporary folder of its own.
//

import XCTest

@testable import OpenIntelligence

final class ChatAttachmentFilesTests: XCTestCase {
    private var root: URL!
    private var folder: URL!
    private var library: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-attachments-\(UUID().uuidString)", isDirectory: true)
        folder = root.appendingPathComponent("ChatAttachments", isDirectory: true)
        library = root.appendingPathComponent("ImportedDocuments", isDirectory: true)
        for each in [folder!, library!] {
            try FileManager.default.createDirectory(at: each, withIntermediateDirectories: true)
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func attach(_ name: String, _ text: String) throws -> URL {
        let url = try ChatAttachmentFiles.newURL(named: name, in: folder)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testAnAttachmentKeepsItsNameAndTwoOfTheSameNameStaySeparate() throws {
        let first = try attach("Lease.pdf", "one")
        let second = try attach("Lease.pdf", "two")
        XCTAssertEqual(first.lastPathComponent, "Lease.pdf")
        XCTAssertEqual(second.lastPathComponent, "Lease.pdf")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "one")
        XCTAssertEqual(try ChatAttachmentFiles.newURL(named: "a/b.txt", in: folder).lastPathComponent, "a-b.txt")
    }

    func testAPhotoIsNamedAsThePhotoLibraryNamesItOrByItsTime() {
        XCTAssertEqual(ChatAttachmentFiles.photoName(suggested: "IMG_0042"), "IMG_0042.jpg")
        XCTAssertEqual(ChatAttachmentFiles.photoName(suggested: "a/b:c"), "a b c.jpg")
        let unnamed = ChatAttachmentFiles.photoName(now: Date(timeIntervalSince1970: 1_791_522_000))
        XCTAssertNotNil(
            unnamed.range(of: #"^Photo \d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.jpg$"#, options: .regularExpression), unnamed)
    }

    func testRemovingTakesACopyWithItsFolderAndNeverAFileKeptElsewhere() throws {
        let copy = try attach("Notes.txt", "notes")
        let own = library.appendingPathComponent("Holiday.jpg")
        try Data("photo".utf8).write(to: own)
        ChatAttachmentFiles.remove([copy, own], in: folder)
        XCTAssertFalse(exists(copy))
        XCTAssertFalse(exists(copy.deletingLastPathComponent()), "its folder goes with it")
        XCTAssertTrue(exists(own), "a file outside the attachments folder is the person's own")
        XCTAssertTrue(exists(folder))
    }

    func testLeftoverCopiesGoOnlyWhenADocumentHoldsTheSameFile() throws {
        let kept = library.appendingPathComponent("Lease.pdf")
        try Data("the lease".utf8).write(to: kept)
        let sameFile = try attach("Lease.pdf", "the lease")
        let otherText = try attach("Lease.pdf", "another lease")
        let onlyCopy = try attach("Photo.jpg", "a photo whose import failed")
        let queued = try attach("Lease.pdf", "the lease")
        // 5.9 and earlier kept copies straight in the folder, and the document has the copy's name.
        let old = folder.appendingPathComponent("1234_Report.pdf")
        let oldDocument = library.appendingPathComponent("1234_Report.pdf")
        for url in [old, oldDocument] { try Data("report".utf8).write(to: url) }

        ChatAttachmentFiles.removeCopies(
            of: [kept, oldDocument], in: folder, except: [queued.standardizedFileURL.path])

        XCTAssertFalse(exists(sameFile))
        XCTAssertFalse(exists(old))
        XCTAssertTrue(exists(otherText), "the same name with other contents isn't a copy")
        XCTAssertTrue(exists(onlyCopy), "nothing else holds it")
        XCTAssertTrue(exists(queued), "the import queue still names it")
        XCTAssertTrue(exists(kept) && exists(oldDocument), "a library's own files are never touched")
    }

    func testPhotosComeBackInTheOrderTheyWereChosen() {
        let photos = PickedPhotos()
        let urls = (0..<20).map { root.appendingPathComponent("\($0).jpg") }
        DispatchQueue.concurrentPerform(iterations: urls.count) { index in
            if index != 7 { photos.add(urls[index], at: index) }
        }
        XCTAssertEqual(photos.inOrder, urls.filter { $0.lastPathComponent != "7.jpg" }, "one that failed leaves no gap")
    }
}
