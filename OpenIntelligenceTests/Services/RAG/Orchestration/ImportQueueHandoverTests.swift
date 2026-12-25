//
//  ImportQueueHandoverTests.swift
//  OpenIntelligenceTests
//

import XCTest

@testable import OpenIntelligence

/// The import loop asked for its next file, got none, and ended in a later step. A file added between the two saw a loop
/// still running, so nothing started it, and it stayed at "Queued" until something else started the queue. 5.9 has it
/// (found 2026-12-24, when a second note added through Shortcuts was never imported).
@MainActor
final class ImportQueueHandoverTests: XCTestCase {

    /// Files that don't exist, so each import fails at once and the loop comes to its end again and again. Each round adds
    /// the second file a little later after the first one's end.
    func testAFileAddedAsTheLastImportEndsIsStarted() async throws {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        for _ in 0..<600 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("handover-\(UUID().uuidString)")

        func isDone(_ ids: [UUID]) -> Bool {
            !engine.ingestionItems.contains { ids.contains($0.id) && !$0.stage.isTerminal }
        }
        func waitUntilDone(_ ids: [UUID], seconds: Double) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !isDone(ids), Date() < end { await Task.yield() }
            return isDone(ids)
        }

        var leftWaiting: [Int] = []
        for round in 0..<150 {
            let first = engine.enqueueDocuments([folder.appendingPathComponent("\(round)-a.txt")], context: .onboarding)
            guard await waitUntilDone(first, seconds: 20) else { return XCTFail("round \(round): the first file never ended") }
            let moment = Date().addingTimeInterval(Double(round) * 0.000_01)
            while Date() < moment { await Task.yield() }
            let second = engine.enqueueDocuments([folder.appendingPathComponent("\(round)-b.txt")], context: .onboarding)
            if await !waitUntilDone(second, seconds: 3) { leftWaiting.append(round) }
            engine.ingestionItems.removeAll { first.contains($0.id) || second.contains($0.id) }
            if leftWaiting.count == 3 { break }
        }
        XCTAssertEqual(leftWaiting, [], "a file added as the last import ended was never started")
    }

    /// Cancel on the file in hand, whose row still reads Queued.
    func testCancelBeforeAFileShowsAsLoadingStopsItsImport() async throws {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        for _ in 0..<600 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = folder.appendingPathComponent("Cancelled-\(UUID().uuidString.prefix(8)).txt")
        try Data("The boiler is serviced every October by the same firm.".utf8).write(to: note)

        let id = try XCTUnwrap(engine.enqueueDocuments([note], context: .onboarding).first)
        let end = Date().addingTimeInterval(20)
        while engine.importInHand != id, Date() < end { await Task.yield() }
        let row = try XCTUnwrap(engine.ingestionItems.first { $0.id == id })
        try XCTSkipIf(row.stage != .queued, "the row had moved on")
        engine.cancelIngestionItem(id)
        while engine.ingestionTask != nil, Date() < end { try await Task.sleep(for: .milliseconds(20)) }

        XCTAssertNil(engine.ingestionTask)
        XCTAssertFalse(engine.documents.contains { $0.filename == note.lastPathComponent }, "the cancelled file was imported")
        XCTAssertFalse(engine.ingestionItems.contains { $0.id == id && $0.stage != .cancelled })
    }

    /// The end of the background time leaves a file that waits for its library as it is, and nothing waits for it.
    func testAFileWaitingForItsLibraryKeepsSayingSo() async {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        let waiting = IngestionItem(
            url: URL(fileURLWithPath: "/tmp/waits.txt"), containerId: UUID(),
            leaseOwnerDeviceId: WorkspaceSyncService.currentDeviceID(), detail: RAGService.waitingForLibraryDetail)
        engine.ingestionItems = [waiting]

        let ranOut = Date()
        let finished = await engine.runPendingIngestionQueue()
        XCTAssertTrue(finished)
        XCTAssertLessThan(Date().timeIntervalSince(ranOut), 5)
        engine.handleContinuedIngestionExpiration(backgroundTimeRanOut: false)
        XCTAssertEqual(engine.ingestionItems.first { $0.id == waiting.id }?.detail, RAGService.waitingForLibraryDetail)
        engine.ingestionItems = []
    }

    /// A file whose library isn't on this device ends the wait for its import, and stays in the queue.
    func testNothingWaitsForAFileWhoseLibraryIsNotHere() async throws {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        for _ in 0..<600 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("elsewhere-\(UUID().uuidString).txt")
        try Data("The spare key hangs behind the meter.".utf8).write(to: note)
        defer { try? FileManager.default.removeItem(at: note) }

        var result: IngestionBatchResult?
        let importing = Task { result = await engine.ingestDocuments([note], context: .onboarding, containerId: UUID()) }
        let end = Date().addingTimeInterval(20)
        while result == nil, Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        importing.cancel()
        XCTAssertNotNil(result, "the import was still waited for")
        XCTAssertEqual(result?.completedIds, [])
        XCTAssertEqual(engine.ingestionItems.first?.detail, RAGService.waitingForLibraryDetail)
        engine.ingestionItems = []
    }

    /// The end of the background time sets the queue aside until the app is back, also when a finished document of a
    /// rebuild still has a Cancel that came too late for it.
    func testALateCancelOnARebuildDoesNotRestartTheQueueInTheBackground() async throws {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        for _ in 0..<600 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        var metrics = PipelineMetrics()
        metrics.isRebuild = true
        let rebuilt = IngestionItem(url: URL(fileURLWithPath: "/tmp/rebuilt.txt"), stage: .complete, metrics: metrics)
        engine.ingestionItems = [rebuilt]
        engine.requestedIngestionCancellationIds = [rebuilt.id]
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("aside-\(UUID().uuidString).txt")
        try Data("The gutters are cleared twice a year.".utf8).write(to: note)
        defer { try? FileManager.default.removeItem(at: note) }

        let id = try XCTUnwrap(engine.enqueueDocuments([note], context: .onboarding).first)
        let end = Date().addingTimeInterval(20)
        while engine.importInHand != id, Date() < end { await Task.yield() }
        try XCTSkipIf(engine.importInHand != id, "the file was never taken")
        engine.handleContinuedIngestionExpiration()
        await engine.ingestionTaskUnwinding?.value

        XCTAssertNil(engine.ingestionTask, "the queue started again")
        XCTAssertEqual(engine.ingestionItems.first { $0.id == id }?.stage, .queued)
        XCTAssertTrue(engine.isIngestionCancellationRequested(rebuilt.id), "the rebuild's own request was used up")
        engine.ingestionItems = []
    }

    /// Deleting a library that is being rebuilt, or cancelling its rebuild, leaves another library's import running.
    func testStoppingARebuildLeavesAnotherLibrarysImportRunning() async {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        var metrics = PipelineMetrics()
        metrics.isRebuild = true
        let rebuilt = UUID()
        let rebuild = IngestionItem(
            url: URL(fileURLWithPath: "/tmp/rebuilt.txt"), containerId: rebuilt, stage: .embedding, metrics: metrics)
        engine.ingestionItems = [rebuild]
        RAGService.rebuildsInHand[rebuild.id] = RAGService.RebuildInHand()
        let importing = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
        engine.ingestionTask = importing
        defer {
            RAGService.rebuildsInHand[rebuild.id] = nil
            engine.ingestionTask = nil
            engine.ingestionItems = []
            importing.cancel()
        }

        engine.cancelAllIngestion()
        XCTAssertFalse(importing.isCancelled, "Cancel All on a rebuild stopped the import beside it")
        XCTAssertTrue(engine.isIngestionCancellationRequested(rebuild.id))

        let deletion = Task { await engine.cancelAndPurgeIngestion(for: rebuilt) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(importing.isCancelled, "deleting the rebuilt library stopped the import beside it")
        engine.ingestionItems[0].stage = .cancelled
        await deletion.value
        XCTAssertFalse(importing.isCancelled)
    }
}
