//
//  Night591SharedFileTests.swift
//  OpenIntelligenceTests
//
//  Two documents can have one stored file: a synced library lists a document before its file is here, and the same file
//  added to another library then gets that name. Through 5.9 the first of the two to be deleted took the file from the
//  other (found 2026-12-24). The tests from `testAnImportNamesItsCopy` on are of 2026-12-25: what else can use a file.
//  Not covered: a stop just before an import makes its copy, iCloud's copy of the file (`removeFilesOfDeletedDocuments`), and a disk that
//  tells "a.txt" from "A.txt", which a Mac's Simulator usually doesn't have.
//

import Combine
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
            // With one, every file stays, and the tests below that see a file go would fail for that reason.
            for list in [AppSupportPaths.documentsMetadataURL(), AppSupportPaths.ingestionQueueURL()] {
                XCTAssertFalse(UnreadableList.isKept(list), "an earlier run left an unreadable \(list.lastPathComponent)")
            }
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
            (
                "its own import, writing the overview",
                .init(url: file, containerId: libraries[0], documentHash: "own", stage: .storing, startedAt: earlier), false
            ),
            ("its own rebuild", .init(url: file, stage: .embedding, startedAt: later, metrics: rebuild), false),
            ("a finished import", .init(url: file, stage: .complete, startedAt: later), false),
            ("a file that waits", .init(url: file, containerId: libraries[1], stage: .queued), true),
            ("a later import", .init(url: file, containerId: libraries[1], stage: .extracting, startedAt: later), true),
            (
                // Taken for the document's own through 2026-12-25, by the time alone.
                "another library's import of the same file, begun before the document was added",
                .init(url: file, containerId: libraries[1], documentHash: "own", stage: .embedding, startedAt: earlier), true
            ),
            (
                "an import whose contents aren't known yet",
                .init(url: file, containerId: libraries[0], stage: .extracting, startedAt: earlier), true
            ),
            ("an import that failed", .init(url: file, containerId: libraries[1], stage: .failed, errorMessage: "No."), true),
        ]
        for (what, row, stays) in rows {
            try Data("The rent is 900 dollars.".utf8).write(to: file)
            let document = Document(
                filename: file.lastPathComponent, fileURL: file, fileHash: "own", contentType: .text,
                containerId: libraries[0])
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

    // MARK: - What else can use a file

    /// Both were set once the whole file had been read. Until then the row of a file attached in Chat named the
    /// attachment, and nothing knew the copy: a deletion could take it, and Cancel left it behind.
    func testAnImportNamesItsCopyBeforeItReadsTheFile() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        var namedBeforeItWasRead = false
        let watching = engine.$ingestionItems.sink { rows in
            for row in rows where row.filename == source.lastPathComponent {
                if row.storageRelativePath != nil, row.documentHash == nil { namedBeforeItWasRead = true }
            }
        }
        defer { watching.cancel() }

        let result = await engine.ingestDocuments([source], containerId: libraries[0])

        XCTAssertEqual(result.successCount, 1)
        XCTAssertTrue(namedBeforeItWasRead)
        XCTAssertTrue(isThere)
    }

    /// Runs the deletion with these on disk. It waits for nothing, so nothing else reads them before they're put back.
    private func staysAfterADeletion(savedList: Data? = nil, savedQueue: Data? = nil) throws -> Bool {
        try Data("The rent is 900 dollars.".utf8).write(to: file)
        let (list, queue) = (AppSupportPaths.documentsMetadataURL(), AppSupportPaths.ingestionQueueURL())
        let before = [list, queue].map { ($0, try? Data(contentsOf: $0)) }
        defer {
            for (url, data) in before {
                if let data { try? data.write(to: url, options: .atomic) } else { try? FileManager.default.removeItem(at: url) }
            }
        }
        try savedList?.write(to: list, options: .atomic)
        try savedQueue?.write(to: queue, options: .atomic)
        engine.removeUnusedCopies(at: [file])
        return isThere
    }

    private func queue(_ rows: [IngestionItem], tombstones: [IngestionQueueTombstone] = []) throws -> Data {
        try JSONEncoder().encode(
            RAGService.PersistedIngestionQueueState(items: rows, contexts: [], tombstones: tombstones, updatedAt: Date()))
    }

    /// 5.9 asked the engine that deletes and nothing else.
    func testTheSavedListAndTheSavedQueueCount() throws {
        XCTAssertFalse(try staysAfterADeletion(savedList: Data("[]".utf8), savedQueue: queue([])), "nothing uses it")

        let elsewhere = Document(
            filename: file.lastPathComponent.uppercased(), fileURL: file, contentType: .text, containerId: UUID())
        XCTAssertTrue(try staysAfterADeletion(savedList: JSONEncoder().encode([elsewhere])), "a document on the saved list")
        for list in ["{", "[{\"filename\": \"no path\"}]"] {
            XCTAssertTrue(try staysAfterADeletion(savedList: Data(list.utf8)), "a list that can't be read: \(list)")
        }

        let waits = IngestionItem(url: file, containerId: UUID(), stage: .paused)
        XCTAssertTrue(try staysAfterADeletion(savedQueue: queue([waits])), "an import that waits in the saved queue")
        XCTAssertFalse(
            try staysAfterADeletion(
                savedQueue: queue([waits], tombstones: [IngestionQueueTombstone(id: waits.id, containerId: nil)])),
            "one the person discarded")
        XCTAssertFalse(
            try staysAfterADeletion(savedQueue: queue([IngestionItem(url: file, stage: .complete, finishedAt: Date())])),
            "a finished one")
        XCTAssertTrue(try staysAfterADeletion(savedQueue: Data("{".utf8)), "a queue that can't be read")
    }

    /// A newer version's entry is set aside whole, and it can name any file.
    func testAnUnreadableEntrySetAsideKeepsEveryFile() throws {
        let folder = UnreadableList.folder
        func kept() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }
        let before = kept()
        defer { for name in kept().subtracting(before) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) } }

        _ = try UnreadableList.entries(Document.self, in: Data("[5]".utf8), of: engine.documentsStorageURL)

        XCTAssertTrue(UnreadableList.isKept(engine.documentsStorageURL))
        XCTAssertTrue(try staysAfterADeletion())
    }

    /// No list has it yet. It's told by its date (`ImportedFileStaging.hold`).
    func testAFileInTheImportReviewStays() throws {
        ImportedFileStaging.hold([file])
        engine.removeUnusedCopies(at: [file])
        XCTAssertTrue(isThere, "the review's file went")
        ImportedFileStaging.release([file])
        engine.removeUnusedCopies(at: [file])
        XCTAssertFalse(isThere)
    }
}
