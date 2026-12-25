//
//  Night591EngineTests.swift
//  OpenIntelligenceTests
//
//  The engine another app can build in (5.9.1): why a file failed, starting a new conversation, and the limits its
//  comments give. In a folder of the tests' own. Importing and asking aren't covered: they need the search models and
//  Apple's language model.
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
        XCTAssertEqual(try engine.listDocuments(in: library.id).map(\.filename), ["Lease.txt"])
    }

    /// The limits in `OIEngine`'s comment. A change to either has to change the comment too.
    func testAnEngineHoldsOneLibraryAndFiveDocuments() throws {
        XCTAssertEqual(engine.listLibraries().map(\.name), ["Library 1"])
        XCTAssertEqual(try engine.createLibrary(name: "library 1").id, engine.listLibraries().first?.id)
        XCTAssertThrowsError(try engine.createLibrary(name: "Second"))
        XCTAssertEqual(engine.listLibraries().count, 1)

        let documents = EntitlementStore.savedDocumentAllowance()
        XCTAssertEqual(documents.limit, 5)
        XCTAssertFalse(documents.isUnlimited)
    }
}
