//
//  Night591SharedFileTests.swift
//  OpenIntelligenceTests
//
//  Two documents can have one stored file: a synced library lists a document before its file is here, and the same file
//  added to another library then gets that name. Through 5.9 the first of the two to be deleted took the file from the
//  other (found 2026-12-24). Not covered: iCloud's copy of the file (`removeFilesOfDeletedDocuments`), and a disk that
//  tells "a.txt" from "A.txt", which a Mac's Simulator usually doesn't have.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591SharedFileTests: XCTestCase {
    private var engine: RAGService!
    private var libraries: [UUID] = []
    private var file: URL!
    private var isThere: Bool { FileManager.default.fileExists(atPath: file.path) }

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            keepTheAppsSavedImportQueue()
            let tierKey = "entitlement.activeTier"
            let tier = UserDefaults.standard.object(forKey: tierKey)
            UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
            addTeardownBlock { UserDefaults.standard.set(tier, forKey: tierKey) }

            let made = RAGService()
            made.asksThroughRelay = true  // Doesn't check the libraries' index and rebuild it.
            engine = made
            for _ in 0..<300 where !made.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertTrue(made.hasLoadedDocumentsFromDisk)
            libraries = try (1...2).map {
                try made.containerService.createContainer(name: "One file \($0) \(UUID().uuidString.prefix(8))").id
            }
            file = AppSupportPaths.importedDocumentsDirectoryURL().appendingPathComponent("lease \(UUID().uuidString).txt")
            try Data("The rent is 900 dollars.".utf8).write(to: file)
        #endif
    }

    override func tearDown() async throws {
        guard let engine, let file else { return }
        engine.ingestionItems.removeAll { $0.url.lastPathComponent.lowercased() == file.lastPathComponent.lowercased() }
        for document in engine.documents where document.containerId.map(libraries.contains) == true {
            try? await engine.removeDocument(document)
        }
        for library in libraries { engine.containerService.deleteContainer(id: library) }
        try? FileManager.default.removeItem(at: file)
    }

    /// One document in each library, both with the one file.
    private func twoDocuments(second: URL? = nil) -> (first: Document, second: Document) {
        let documents = zip(libraries, [file!, second ?? file!]).map { library, file in
            Document(filename: file.lastPathComponent, fileURL: file, contentType: .text, containerId: library)
        }
        for document in documents { engine.listImportedDocument(document) }
        return (documents[0], documents[1])
    }

    func testTheFileStaysUntilItsLastDocumentIsDeleted() async throws {
        let (first, second) = twoDocuments()
        try await engine.removeDocument(first)
        XCTAssertTrue(isThere, "deleting one document took the other's file")
        try await engine.removeDocument(second)
        XCTAssertFalse(isThere, "nothing uses the file, and it stayed")
    }

    func testRemovingAllDocumentsOfALibraryLeavesAnothersFile() async throws {
        let (_, second) = twoDocuments()
        let open = engine.containerService.activeContainerId
        engine.containerService.setActive(libraries[0])
        defer { engine.containerService.setActive(open) }
        try await engine.clearAllDocuments()
        XCTAssertTrue(isThere, "Remove All Documents took another library's file")
        try await engine.removeDocument(second)
        XCTAssertFalse(isThere)
    }

    func testUndoBringsADocumentBackWithItsFile() async throws {
        let (first, second) = twoDocuments()
        let removal = try XCTUnwrap(engine.scheduleRemoval(of: [first], window: .seconds(60)))
        try await engine.removeDocument(second)
        XCTAssertTrue(isThere, "the file went before Undo ran out")
        XCTAssertTrue(engine.undoRemoval(removal))
        XCTAssertTrue(engine.documents.contains { $0.id == first.id })
        XCTAssertTrue(isThere)
    }

    func testDeletingBothAtOnceRemovesTheFile() async throws {
        let (first, second) = twoDocuments()
        let removal = try XCTUnwrap(engine.scheduleRemoval(of: [first, second], window: .seconds(60)))
        await engine.commitRemoval(removal)
        XCTAssertFalse(isThere)
    }

    func testAMacsNamesForOneFileCountAsOne() async throws {
        let other = file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent.uppercased())
        guard FileManager.default.fileExists(atPath: other.path) else { throw XCTSkip("this disk tells the names apart") }
        let (first, second) = twoDocuments(second: other)
        try await engine.removeDocument(first)
        XCTAssertTrue(isThere)
        try await engine.removeDocument(second)
        XCTAssertFalse(isThere)
    }

    /// A file waiting to be imported is needed. The row of the deleted document itself isn't a reason to keep its file:
    /// an import writes the overview after the document is listed, and a rebuild has a row too.
    func testARowOfTheImportQueueKeepsTheFileOnlyWhenItIsAnotherImport() async throws {
        var rebuild = PipelineMetrics()
        rebuild.isRebuild = true
        let earlier = Date(timeIntervalSinceNow: -60)
        let later = Date(timeIntervalSinceNow: 60)
        let rows: [(String, IngestionItem, Bool)] = [
            ("its own import, writing the overview", .init(url: file, stage: .storing, startedAt: earlier), false),
            ("its own rebuild", .init(url: file, stage: .embedding, startedAt: later, metrics: rebuild), false),
            ("a finished import", .init(url: file, stage: .complete, startedAt: later), false),
            ("a file that waits", .init(url: file, containerId: libraries[1], stage: .queued), true),
            ("a later import", .init(url: file, containerId: libraries[1], stage: .extracting, startedAt: later), true),
        ]
        for (what, row, stays) in rows {
            try Data("The rent is 900 dollars.".utf8).write(to: file)
            let document = Document(
                filename: file.lastPathComponent, fileURL: file, contentType: .text, containerId: libraries[0])
            engine.listImportedDocument(document)
            engine.ingestionItems.append(row)
            try await engine.removeDocument(document)
            engine.ingestionItems.removeAll { $0.id == row.id }
            XCTAssertEqual(isThere, stays, what)
        }
    }

    /// Nothing says then who uses a file.
    func testBeforeTheSavedListIsReadEveryFileStays() async throws {
        let (first, second) = twoDocuments()
        engine.documents.removeAll { $0.id == second.id }
        engine.hasAppliedLoadedDocuments = false
        defer { engine.hasAppliedLoadedDocuments = true }
        try await engine.removeDocument(first)
        XCTAssertTrue(isThere)
    }

    /// X on the panel, with the file's name in the other case on the listed document.
    func testStoppingAnImportLeavesAListedDocumentsFile() async throws {
        let (first, _) = twoDocuments(
            second: file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent.uppercased()))
        engine.documents.removeAll { $0.id == first.id }
        guard FileManager.default.fileExists(atPath: file.path.replacingOccurrences(of: "lease ", with: "LEASE ")) else {
            throw XCTSkip("this disk tells the names apart")
        }
        await engine.removeImportedCopies(of: [file], after: nil)?.value
        XCTAssertTrue(isThere)
    }
}
