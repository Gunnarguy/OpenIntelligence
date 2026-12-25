//
//  ChatAttachmentCleanupTests.swift
//  OpenIntelligenceTests
//
//  Which copies of attached files go once a document holds them: at launch, and when one send's import ends. A copy
//  that may be the only one always stays. Each test works in a temporary folder of its own.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ChatAttachmentCleanupTests: XCTestCase {
    private var root: URL!
    private var folder: URL!
    private var library: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-attachment-cleanup-\(UUID().uuidString)", isDirectory: true)
        folder = root.appendingPathComponent("ChatAttachments", isDirectory: true)
        library = root.appendingPathComponent("ImportedDocuments", isDirectory: true)
        for each in [folder!, library!] {
            try FileManager.default.createDirectory(at: each, withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func attach(_ name: String, _ text: String) throws -> URL {
        let url = try ChatAttachmentFiles.newURL(named: name, in: folder)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func document(_ name: String, _ text: String) throws -> URL {
        let url = library.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testACopyGoesWhenItsDocumentTookANumber() throws {
        let documents = [
            try document("Lease.pdf", "an older lease"), try document("Lease-2.pdf", "the lease"),
            try document("Report-2025.pdf", "report"), try document("Notes-2", "notes"),
        ]
        let renamed = try attach("Lease.pdf", "the lease")
        let ownNumber = try attach("Report-2025.pdf", "report")
        let noExtension = try attach("Notes", "notes")
        let otherText = try attach("Lease.pdf", "a third lease")
        ChatAttachmentFiles.removeCopies(of: documents, in: folder, except: [])
        XCTAssertFalse(exists(renamed), "the import called its own copy Lease-2.pdf")
        XCTAssertFalse(exists(ownNumber), "a number that is part of the name")
        XCTAssertFalse(exists(noExtension))
        XCTAssertTrue(exists(otherText), "no document holds this text")
        XCTAssertTrue(documents.allSatisfy { exists($0) }, "a library's own files are never touched")
    }

    func testAFileAttachedSinceLaunchStays() throws {
        let held = try document("Lease.pdf", "the lease")
        let waiting = try attach("Lease.pdf", "the lease")
        ChatAttachmentFiles.removeCopies(
            of: [held], in: folder, except: [], addedBefore: Date(timeIntervalSinceNow: -60))
        XCTAssertTrue(exists(waiting), "it can be waiting under the text field")
        ChatAttachmentFiles.removeCopies(of: [held], in: folder, except: [], addedBefore: Date(timeIntervalSinceNow: 60))
        XCTAssertFalse(exists(waiting), "the next launch takes it")
    }

    func testADocumentsOnlyFileStaysWhereverItIs() throws {
        let only = try attach("Lease.pdf", "the lease")
        let twin = try document("Lease.pdf", "the lease")
        ChatAttachmentFiles.removeCopies(of: [only, twin], in: folder, except: [])
        XCTAssertTrue(exists(only), "a record from an old version names this file itself")
        XCTAssertTrue(exists(twin))
    }

    func testABatchRemovesOnlyItsOwnCopies() throws {
        let held = try document("Lease.pdf", "the lease")
        let imported = try attach("Lease.pdf", "the lease")
        let failed = try attach("Photo.jpg", "a photo whose import failed")
        let inTheNextQuestion = try attach("Lease.pdf", "the lease")
        ChatAttachmentFiles.removeCopies([imported, failed], heldBy: [held], in: folder)
        XCTAssertFalse(exists(imported))
        XCTAssertTrue(exists(failed), "nothing else holds it")
        XCTAssertTrue(exists(inTheNextQuestion), "attached again, and not sent yet")
    }

    func testASavedQueueNamesTheFilesStillToImport() throws {
        let waiting = try attach("My lease (signed).pdf", "the lease")
        let finished = try attach("Report.pdf", "report")
        let state = RAGService.PersistedIngestionQueueState(
            items: [IngestionItem(url: waiting, stage: .paused), IngestionItem(url: finished, stage: .complete)],
            contexts: [], tombstones: [], updatedAt: Date())
        let named = try XCTUnwrap(ChatAttachmentFiles.paths(inSavedQueue: JSONEncoder().encode(state)))
        XCTAssertEqual(named, [waiting.standardizedFileURL.path])

        let documents = [try document("My lease (signed).pdf", "the lease"), try document("Report.pdf", "report")]
        ChatAttachmentFiles.removeCopies(of: documents, in: folder, except: named)
        XCTAssertTrue(exists(waiting), "its import has not run")
        XCTAssertFalse(exists(finished))

        XCTAssertNil(ChatAttachmentFiles.paths(inSavedQueue: Data("not a queue".utf8)), "unreadable isn't empty")
        XCTAssertNil(ChatAttachmentFiles.paths(inSavedQueue: Data("{}".utf8)))
    }
}
