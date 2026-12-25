//
//  RoundTwoStorageQueueTests.swift
//  OpenIntelligenceTests
//
//  The saved import queue in two places found wrong on 2026-12-24: a file added from Shortcuts with the app closed wrote
//  over the queue of an interrupted import, and a file another device paused was taken off the queue here because its
//  file is not on this device. Runs on engines of its own; the app's saved queue is put back. Not covered: the action
//  itself, and two real devices.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoStorageQueueTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        keepTheAppsSavedImportQueue()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoundTwoQueue-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("A note to import, \(name).".utf8).write(to: url)
        return url
    }

    private func save(_ items: [IngestionItem]) throws {
        let state = RAGService.PersistedIngestionQueueState(
            items: items,
            contexts: items.map { RAGService.PersistedIngestionContext(id: $0.id, context: .userInitiated) },
            tombstones: [], updatedAt: Date())
        try JSONEncoder().encode(state).write(to: AppSupportPaths.ingestionQueueURL(), options: .atomic)
    }

    private func savedState() throws -> RAGService.PersistedIngestionQueueState {
        try JSONDecoder().decode(
            RAGService.PersistedIngestionQueueState.self, from: Data(contentsOf: AppSupportPaths.ingestionQueueURL()))
    }

    /// No suspension between the engine and its first file, as in the action.
    func testAFileAddedBeforeTheSavedQueueIsReadKeepsTheInterruptedImport() throws {
        let unfinished = IngestionItem(url: try file("Interrupted.txt"), stage: .queued, detail: "Queued")
        let finished = IngestionItem(url: try file("Finished.txt"), stage: .complete, detail: "Complete")
        try save([unfinished, finished])
        addTeardownBlock { @MainActor in
            RAGService.queueLeftUnread.removeAll { $0.item.id == unfinished.id }
        }

        let engine = RAGService()
        let added = engine.enqueueDocuments([try file("Added.txt")])
        engine.pauseIngestionQueue()

        let saved = try savedState()
        XCTAssertTrue(saved.items.contains { $0.id == unfinished.id }, "the interrupted import left the queue")
        XCTAssertTrue(saved.contexts.contains { $0.id == unfinished.id })
        XCTAssertFalse(saved.items.contains { $0.id == finished.id })
        XCTAssertTrue(saved.items.contains { $0.id == added[0] })
        XCTAssertFalse(engine.ingestionItems.contains { $0.id == unfinished.id }, "it waits for the next launch")

        engine.stopAndDismissIngestionQueue()
        XCTAssertTrue(try savedState().items.contains { $0.id == unfinished.id }, "stopping the added file took it too")
    }

    func testAFilePausedOnAnotherDeviceStaysOnItsQueue() async throws {
        let engine = RAGService()
        for _ in 0..<200 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk, "the engine never read its stored documents")
        let paused = IngestionItem(
            url: folder.appendingPathComponent("OnlyThere.txt"), leaseOwnerDeviceId: "another-device-\(UUID().uuidString)",
            stage: .paused, detail: "Paused")
        try save([paused])
        engine.ingestionItems = []

        await engine.restorePersistedIngestionQueueIfNeeded()

        XCTAssertFalse(engine.ingestionQueueTombstones.contains { $0.id == paused.id }, "it was taken off its own device's queue")
        XCTAssertFalse(engine.ingestionItems.contains { $0.id == paused.id }, "nothing here can continue it")
        XCTAssertTrue(try savedState().items.contains { $0.id == paused.id })
    }
}
