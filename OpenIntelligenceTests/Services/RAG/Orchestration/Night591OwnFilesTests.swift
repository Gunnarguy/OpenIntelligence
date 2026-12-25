//
//  Night591OwnFilesTests.swift
//  OpenIntelligenceTests
//
//  Which files the app may delete when an import is stopped or a document is deleted (5.9.1): its own copies, and never
//  a file a person picked. Not covered: a Mac, where the suite runs in the person's own container, and what a signed
//  Mac app is allowed to delete.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591OwnFilesTests: XCTestCase {
    private var theirs: URL!
    private let own = AppSupportPaths.importedDocumentsDirectoryURL()

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            theirs = FileManager.default.temporaryDirectory.appendingPathComponent(
                "Trip-\(UUID().uuidString)/ImportedDocuments", isDirectory: true)
            try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
        #endif
    }

    override func tearDown() async throws {
        guard let theirs else { return }
        try? FileManager.default.removeItem(at: theirs.deletingLastPathComponent())
    }

    private func loaded(_ engine: RAGService) async throws -> RAGService {
        for _ in 0..<200 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
        return engine
    }

    func testOnlyAFileDirectlyInTheAppsFolderIsItsCopy() throws {
        XCTAssertTrue(AppSupportPaths.isImportedCopy(own.appendingPathComponent("Lease.pdf")))
        let link = theirs.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: own)
        XCTAssertTrue(AppSupportPaths.isImportedCopy(link.appendingPathComponent("Lease.pdf")), "the same folder")

        for file in [
            theirs.appendingPathComponent("Beach.jpg"),
            theirs.appendingPathComponent("More/Beach.jpg"),
            own.deletingLastPathComponent().appendingPathComponent("My ImportedDocuments/Beach.jpg"),
            own.appendingPathComponent("../Beach.jpg"),
            own.appendingPathComponent(".."),
            own,
        ] {
            XCTAssertFalse(AppSupportPaths.isImportedCopy(file), file.path)
        }
    }

    /// The Mac's photo panel in Chat queues the person's own file. Through 5.9 Stop took any file whose folder path had
    /// "ImportedDocuments" in it for the app's copy.
    func testStoppingAnImportKeepsThePickedFileAndRemovesTheAppsCopy() async throws {
        keepTheAppsSavedImportQueue()
        let picked = theirs.appendingPathComponent("Beach.txt")
        let copy = own.appendingPathComponent("Stopped \(UUID().uuidString).txt")
        for file in [picked, copy] { try Data("A note to import.".utf8).write(to: file) }
        defer { try? FileManager.default.removeItem(at: copy) }

        let engine = try await loaded(RAGService())
        // They are removed in this order, so once the copy has gone the picked file has had its turn.
        _ = engine.enqueueDocuments([picked, copy])
        engine.pauseIngestionQueue()
        engine.stopAndDismissIngestionQueue()

        for _ in 0..<100 where FileManager.default.fileExists(atPath: copy.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the app's own copy stayed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: picked.path), "the person's own file was deleted")
    }

    /// Through 5.9 deleting a document, or all of a library's, took its file when its path had "ImportedDocuments"
    /// anywhere in it.
    func testDeletingDocumentsRemovesTheAppsCopiesAndNoOtherFile() async throws {
        let tierKey = "entitlement.activeTier"
        let tier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        addTeardownBlock { UserDefaults.standard.set(tier, forKey: tierKey) }
        let made = RAGService()
        made.asksThroughRelay = true  // Doesn't check the library's index and rebuild it.
        let engine = try await loaded(made)
        let libraries = engine.containerService
        let open = libraries.activeContainerId
        let library = try libraries.createContainer(name: "Own files \(UUID().uuidString.prefix(8))").id
        addTeardownBlock { @MainActor in
            libraries.setActive(open)
            libraries.deleteContainer(id: library)
        }

        let documents = try ["One", "Two"].flatMap { name in
            try [own, theirs!].map { folder in
                let file = folder.appendingPathComponent("\(name) \(UUID().uuidString).txt")
                try Data("A note.".utf8).write(to: file)
                return Document(
                    filename: file.lastPathComponent, fileURL: file, contentType: .text, containerId: library)
            }
        }
        defer { for document in documents { try? FileManager.default.removeItem(at: document.fileURL) } }
        for document in documents { engine.listImportedDocument(document) }

        for document in documents.prefix(2) { try await engine.removeDocument(document) }
        libraries.setActive(library)
        try await engine.clearAllDocuments()

        XCTAssertFalse(engine.documents.contains { $0.containerId == library })
        for document in documents {
            let isOwn = document.fileURL.deletingLastPathComponent().path == own.path
            XCTAssertEqual(
                FileManager.default.fileExists(atPath: document.fileURL.path), !isOwn, document.fileURL.path)
        }
    }
}
