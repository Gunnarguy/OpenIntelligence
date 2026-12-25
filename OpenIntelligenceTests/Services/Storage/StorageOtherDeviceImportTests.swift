//
//  StorageOtherDeviceImportTests.swift
//  OpenIntelligenceTests
//
//  Another device's import in this device's queue panel, found wrong on 2026-12-24 by a review: only the file it is on
//  has a live lease, so the files waiting behind it showed here as interrupted imports, and a row closed here came back
//  at the next reload. Also the import that is counted while an earlier failure is still on screen. Runs on an engine of
//  its own in the app the suite runs in; the suite's queue file is put back after the test that writes it. Not covered:
//  two real devices.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class StorageOtherDeviceImportTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        keepTheAppsSavedImportQueue()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("StorageOther-\(UUID().uuidString)")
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

    private func item(_ name: String, owner: String?, leaseFor seconds: TimeInterval? = nil, stage: IngestionStage) throws
        -> IngestionItem
    {
        IngestionItem(
            url: try file(name), leaseOwnerDeviceId: owner,
            leaseExpiresAt: seconds.map { Date(timeIntervalSinceNow: $0) }, stage: stage)
    }

    // MARK: - Whose waiting file it is

    func testOnlyALiveLeaseShowsADeviceAtWork() throws {
        let items = [
            try item("a.txt", owner: "mac", leaseFor: 120, stage: .embedding),
            try item("b.txt", owner: "phone", leaseFor: 120, stage: .embedding),
            try item("c.txt", owner: "ipad", leaseFor: -5, stage: .embedding),
            try item("d.txt", owner: "old-mac", leaseFor: 120, stage: .complete),
            try item("e.txt", owner: "new-mac", stage: .queued),
        ]
        XCTAssertEqual(RAGService.otherDevicesAtWork(in: items, device: "phone", now: Date()), ["mac"])
    }

    func testAWaitingFileGoesWithTheDeviceThatIsImporting() throws {
        let theirs = try item("a.txt", owner: "mac", stage: .queued)
        XCTAssertEqual(RAGService.deviceAtWork(onWaiting: theirs, among: ["mac"], libraryIsShared: false), "mac")
        XCTAssertNil(
            RAGService.deviceAtWork(onWaiting: theirs, among: [], libraryIsShared: true), "that device has stopped")

        let mine = try item("b.txt", owner: "phone", stage: .queued)
        XCTAssertNil(RAGService.deviceAtWork(onWaiting: mine, among: ["mac"], libraryIsShared: true))

        let unnamed = try item("c.txt", owner: nil, stage: .queued)
        XCTAssertEqual(RAGService.deviceAtWork(onWaiting: unnamed, among: ["mac"], libraryIsShared: true), "mac")
        XCTAssertNil(
            RAGService.deviceAtWork(onWaiting: unnamed, among: ["mac"], libraryIsShared: false),
            "a library on this device only is not the other device's")

        let paused = try item("d.txt", owner: "mac", stage: .paused)
        XCTAssertNil(RAGService.deviceAtWork(onWaiting: paused, among: ["mac"], libraryIsShared: true))
    }

    func testAFileAddedHereNamesThisDevice() throws {
        let engine = RAGService()
        let ids = engine.enqueueDocuments([try file("Mine.txt")])
        // Read before the pause, which takes the device's name off again.
        let row = try XCTUnwrap(engine.ingestionItems.first { $0.id == ids[0] })
        engine.pauseIngestionQueue()
        XCTAssertEqual(row.leaseOwnerDeviceId, WorkspaceSyncService.currentDeviceID())
        XCTAssertFalse(row.hasActiveLease(), "waiting, it holds no lease")
        engine.stopAndDismissIngestionQueue()
    }

    // MARK: - The saved queue

    func testAnotherDevicesWholeImportIsItsOwnAndStaysClosedHere() async throws {
        let engine = RAGService()
        for _ in 0..<200 where !engine.hasAppliedLoadedDocuments { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(engine.hasAppliedLoadedDocuments, "the engine never read its stored documents")
        let queueURL = AppSupportPaths.ingestionQueueURL()
        let savedQueue = try? Data(contentsOf: queueURL)
        let savedItems = engine.ingestionItems
        let savedTombstones = engine.ingestionQueueTombstones
        addTeardownBlock { @MainActor in
            if let savedQueue {
                try? savedQueue.write(to: queueURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: queueURL)
            }
            engine.ingestionItems = savedItems
            engine.ingestionQueueTombstones = savedTombstones
        }
        XCTAssertNil(engine.ingestionTask, "no import is running on the test's engine")
        let mac = "another-device-\(UUID().uuidString)"
        let running = try item("Running.txt", owner: mac, leaseFor: 3_600, stage: .embedding)
        let waiting = try item("Waiting.txt", owner: mac, stage: .queued)
        let state = RAGService.PersistedIngestionQueueState(
            items: [running, waiting],
            contexts: [
                RAGService.PersistedIngestionContext(id: running.id, context: .userInitiated),
                RAGService.PersistedIngestionContext(id: waiting.id, context: .userInitiated),
            ],
            tombstones: [], updatedAt: Date())
        try JSONEncoder().encode(state).write(to: queueURL, options: .atomic)
        engine.ingestionItems = []

        await engine.restorePersistedIngestionQueueIfNeeded()

        XCTAssertEqual(engine.ingestionItems.first { $0.id == waiting.id }?.stage, .queued, "shown as interrupted here")
        let shown = engine.ingestionItems.filter { [running.id, waiting.id].contains($0.id) }
        XCTAssertEqual(shown.count, 2)
        XCTAssertTrue(shown.allSatisfy { RAGService.isAnotherDevicesItem($0) })
        XCTAssertFalse(engine.isImportRunning, "nothing is importing on this device")

        engine.stopAndDismissIngestionQueue()
        try JSONEncoder().encode(state).write(to: queueURL, options: .atomic)
        await engine.restorePersistedIngestionQueueIfNeeded()

        XCTAssertFalse(
            engine.ingestionItems.contains { [running.id, waiting.id].contains($0.id) },
            "the closed rows came back at the next reload")
        let retired = Set(engine.ingestionQueueTombstones.map(\.id))
        XCTAssertTrue(retired.isDisjoint(with: [running.id, waiting.id]), "the other device's import was retired")
        XCTAssertTrue(FileManager.default.fileExists(atPath: queueURL.path), "its saved queue was removed")
    }

    // MARK: - What the import counts

    func testAnEarlierFailureIsNotCountedWithTheNextImport() throws {
        let engine = RAGService()
        let failed = IngestionItem(url: folder.appendingPathComponent("Broken.pdf"), stage: .failed, detail: "Failed")
        engine.ingestionItems = [failed]
        XCTAssertEqual(engine.currentImportItems.map(\.id), [failed.id])

        let ids = engine.enqueueDocuments([try file("Next.txt")])
        engine.pauseIngestionQueue()
        engine.liveActivityTrackedIngestionIds.removeAll()

        XCTAssertEqual(engine.currentImportItems.map(\.id), ids)
        engine.stopAndDismissIngestionQueue()
    }
}
