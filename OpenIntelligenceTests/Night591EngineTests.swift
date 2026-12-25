//
//  Night591EngineTests.swift
//  OpenIntelligenceTests
//
//  The engine another app can build in (5.9.1): why a file failed, starting a new conversation, where its search models
//  are kept, and the limits its comments give. In a folder of the tests' own. None starts the search service, which goes
//  on for seconds after its engine is gone and would work in a folder that's been deleted. Importing and asking aren't
//  covered: they need the search models and Apple's language model.
//

import XCTest

@testable import OpenIntelligenceEngine

@MainActor
final class Night591EngineTests: XCTestCase {
    private var engine: OIEngine!
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Night591EngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        engine = OIEngine(configuration: OIEngineConfiguration(storageURL: folder))
    }

    override func tearDown() async throws {
        engine = nil
        // Both saves are queued, and the folder stays until they're written.
        _ = await ContainerService.savedListContains(UUID())
        ConversationMemoryService.waitForWrites()
        try? FileManager.default.removeItem(at: folder)
    }

    private func item(_ name: String, _ stage: IngestionStage, reason: String? = nil) -> IngestionItem {
        var item = IngestionItem(url: folder.appendingPathComponent(name), stage: stage)
        item.errorMessage = reason
        return item
    }

    /// Through 5.9 a failed import said how many files failed, and neither which nor why.
    func testAFailedFileIsNamedWithItsReason() {
        let limit = DocumentQuotaError(limit: 5).localizedDescription
        let earlier = item("Old.pdf", .failed, reason: "It was locked.")
        // The copy of a second "Sixth.txt" is "Sixth-2.txt".
        let queue = [
            earlier, item("Lease.pdf", .complete), item("Sixth-2.txt", .failed, reason: limit), item("Scan.png", .failed),
        ]
        let finished = queue.map(\.id).filter { $0 != earlier.id }
        let files = ["Lease.pdf", "Sixth.txt", "Scan.png"].map { URL(fileURLWithPath: "/given/\($0)") }

        XCTAssertEqual(
            OIEngine.failureReasons(in: queue, finished: finished, files: files),
            ["Sixth.txt: \(limit)", "Scan.png: It couldn't be imported."])
        XCTAssertEqual(
            OIEngine.failureReasons(in: queue, finished: finished, files: []),
            ["Sixth-2.txt: \(limit)", "Scan.png: It couldn't be imported."], "the queue's names when they can't be matched")
        XCTAssertEqual(OIEngine.failureReasons(in: queue, finished: [], files: []), [])
    }

    /// Through 5.9 every question was answered after the ones before it, for as long as the folder was kept.
    func testANewConversationForgetsTheEarlierQuestionsAndKeepsTheDocuments() async throws {
        let library = try XCTUnwrap(engine.listLibraries().first)
        let saved = Document(
            filename: "Lease.txt", fileURL: folder.appendingPathComponent("Lease.txt"), contentType: .text,
            containerId: library.id)
        try JSONEncoder().encode([saved]).write(to: AppSupportPaths.documentsMetadataURL())
        await ConversationMemoryService.shared.addTurn(
            userQuery: "What is the notice period?", assistantResponse: "Sixty days.", for: library.id)
        XCTAssertEqual(ConversationMemoryService.shared.memory(for: library.id).recentTurns.count, 1)

        XCTAssertThrowsError(try engine.startNewConversation(in: UUID()), "a library that isn't there")
        XCTAssertEqual(ConversationMemoryService.shared.memory(for: library.id).recentTurns.count, 1)

        try engine.startNewConversation(in: library.id)
        XCTAssertTrue(ConversationMemoryService.shared.memory(for: library.id).recentTurns.isEmpty)
        // Read from the list itself: `listDocuments` starts the search service.
        let listed = try JSONDecoder().decode(
            [Document].self, from: Data(contentsOf: AppSupportPaths.documentsMetadataURL()))
        XCTAssertEqual(listed.map(\.filename), ["Lease.txt"])
    }

    /// Through 5.9 they were in the other app's `Application Support/Models`.
    func testTheSearchModelsAreKeptInTheEnginesFolder() throws {
        let bundled = folder.appendingPathComponent("bundle/ReRankerModel.mlmodelc", isDirectory: true)
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        try Data("program".utf8).write(to: bundled.appendingPathComponent("model.mil"))

        let kept = RerankerModelLocation.loadURL(for: bundled)
        XCTAssertTrue(kept.fixedPath)
        XCTAssertEqual(
            kept.url.deletingLastPathComponent().standardizedFileURL.path,
            folder.appendingPathComponent("OpenIntelligence/Models").standardizedFileURL.path)
    }

    #if SWIFT_PACKAGE
        /// The package ships it uncompiled. A load that fails is tried again only when this is found.
        func testThePackagesRerankerIsFound() {
            XCTAssertEqual(RAGEngine.bundledReranker?.pathExtension, "mlpackage")
        }
    #endif

    /// 5.9 had the same limits. This fails when they change, so that `OIEngine`'s comment is changed with them.
    func testTheLimitsAreTheOnesInTheEnginesComment() throws {
        XCTAssertEqual(engine.listLibraries().map(\.name), ["Library 1"])
        XCTAssertEqual(try engine.createLibrary(name: "library 1").id, engine.listLibraries().first?.id)
        XCTAssertThrowsError(try engine.createLibrary(name: "Second"))
        XCTAssertEqual(engine.listLibraries().count, 1)

        let documents = EntitlementStore.savedDocumentAllowance()
        XCTAssertEqual(documents.limit, 5)
        XCTAssertFalse(documents.isUnlimited)
    }
}
