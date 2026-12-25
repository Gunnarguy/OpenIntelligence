//
//  RoundTwoSettingsImportPanelTests.swift
//  OpenIntelligenceTests
//
//  What the import panel says about the import that just ran, found wrong on 2026-12-24: a file that failed earlier and
//  is still listed turned a later import that worked into "Import failed", a file added beside paused ones had no Pause,
//  and Pause showed for an import on another device, where it does nothing. Reads the panel's words; not covered: how it
//  is drawn.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoSettingsImportPanelTests: XCTestCase {
    private var earlierFailures: Set<UUID> = []

    override func setUp() async throws {
        earlierFailures = RAGService.failedInEarlierImports
    }

    override func tearDown() async throws {
        RAGService.failedInEarlierImports = earlierFailures
    }

    private func item(_ name: String, _ stage: IngestionStage, owner: String? = nil) -> IngestionItem {
        IngestionItem(
            url: FileManager.default.temporaryDirectory.appendingPathComponent(name), leaseOwnerDeviceId: owner,
            stage: stage)
    }

    // MARK: - A failure from an earlier import

    func testAnImportThatWorkedIsNotCalledFailed() {
        let old = item("old.pdf", .failed)
        RAGService.failedInEarlierImports.insert(old.id)

        let finished = IngestionQueueOverlay(items: [old, item("new.pdf", .complete)])
        XCTAssertEqual(finished.headerTitle, "Finished")
        XCTAssertEqual(finished.statusLine, "1/1 complete")

        let running = IngestionQueueOverlay(items: [old, item("new.pdf", .embedding)])
        XCTAssertEqual(running.headerTitle, "Processing files")
        XCTAssertEqual(running.statusLine, "0/1 complete")
    }

    /// Four seconds after the import its finished rows go, and only the earlier failure is left.
    func testAnEarlierFailureLeftAloneIsCalledEarlier() {
        let first = item("first.pdf", .failed)
        let second = item("second.pdf", .failed)
        RAGService.failedInEarlierImports.formUnion([first.id, second.id])

        let one = IngestionQueueOverlay(items: [first])
        XCTAssertEqual(one.headerTitle, "1 earlier import failed")
        XCTAssertEqual(one.statusLine, "Not part of the last import")
        XCTAssertEqual(IngestionQueueOverlay(items: [first, second]).headerTitle, "2 earlier imports failed")
    }

    func testAFailureInThisImportStillEndsIt() {
        let old = item("old.pdf", .failed)
        RAGService.failedInEarlierImports.insert(old.id)
        let panel = IngestionQueueOverlay(items: [old, item("good.pdf", .complete), item("bad.pdf", .failed)])
        XCTAssertEqual(panel.headerTitle, "Import failed")
        XCTAssertEqual(panel.statusLine, "1/2 complete • 1 failed")
    }

    // MARK: - Which files get a row

    private func items(_ count: Int, _ stage: IngestionStage, owner: String? = nil) -> [IngestionItem] {
        (0..<count).map { item("\(stage)-\($0).pdf", stage, owner: owner) }
    }

    private func failedRows(_ panel: IngestionQueueOverlay) -> Int {
        panel.listedItems.filter { $0.stage == .failed }.count
    }

    /// Paused files and another device's took the five places, and the failed ones sat behind "+3 more files".
    func testEveryFailedFileHasARowBesidePausedOnes() {
        let paused = IngestionQueueOverlay(items: items(4, .failed) + items(4, .paused), pausedByPerson: true)
        XCTAssertEqual(paused.listedItems.count, 8)
        XCTAssertEqual(failedRows(paused), 4)

        let theirs = IngestionQueueOverlay(items: items(5, .embedding, owner: "another-device") + items(2, .failed))
        XCTAssertEqual(failedRows(theirs), 2)

        let manyPaused = IngestionQueueOverlay(items: items(30, .paused) + items(1, .failed))
        XCTAssertEqual(manyPaused.listedItems.count, 6, "paused files past the first five get no row")
        XCTAssertEqual(failedRows(manyPaused), 1)
    }

    func testFailedFilesComeBeforeFinishedOnes() {
        let ended = IngestionQueueOverlay(items: items(20, .complete) + items(3, .failed))
        XCTAssertEqual(ended.listedItems.map(\.stage), [.failed, .failed, .failed, .complete, .complete])

        let running = IngestionQueueOverlay(items: items(6, .complete) + items(1, .failed) + items(1, .embedding))
        XCTAssertEqual(running.listedItems.map(\.stage), [.embedding, .failed, .complete, .complete, .complete])
    }

    func testThePanelStopsAt25Rows() {
        XCTAssertEqual(IngestionQueueOverlay(items: items(40, .failed)).listedItems.count, 25)
        XCTAssertEqual(IngestionQueueOverlay(items: items(40, .complete)).listedItems.count, 5)
        XCTAssertEqual(
            IngestionQueueOverlay(items: items(1, .embedding) + items(40, .failed)).listedItems.count, 5,
            "five while importing")
    }

    // MARK: - Pause

    /// Minimized, the panel said only "Processing files" while other files waited for Continue or Discard.
    func testTheMinimizedPanelSaysSomeFilesArePaused() {
        let paused = item("paused.pdf", .paused)
        let added = item("added.pdf", .embedding)
        XCTAssertTrue(IngestionQueueOverlay(items: [paused, added]).showsStatusLine(minimized: true))
        XCTAssertFalse(IngestionQueueOverlay(items: [paused]).showsStatusLine(minimized: true), "the title says it")
        XCTAssertFalse(IngestionQueueOverlay(items: [added]).showsStatusLine(minimized: true))
        XCTAssertTrue(IngestionQueueOverlay(items: [added]).showsStatusLine(minimized: false))
    }

    func testAFileAddedBesidePausedOnesCanBePaused() {
        let paused = item("paused.pdf", .paused)
        let mixed = IngestionQueueOverlay(items: [paused, item("added.pdf", .queued)], pausedByPerson: true)
        XCTAssertTrue(mixed.showsImportControls)
        XCTAssertEqual(mixed.headerTitle, "Processing files")
        XCTAssertEqual(mixed.statusLine, "1 importing • 1 paused")

        let onlyPaused = IngestionQueueOverlay(items: [paused], pausedByPerson: true)
        XCTAssertFalse(onlyPaused.showsImportControls)
        XCTAssertEqual(onlyPaused.headerTitle, "Imports paused")
        XCTAssertEqual(onlyPaused.statusLine, "1 import waiting for a decision")
    }

    /// `pauseIngestionQueue` leaves another device's import alone.
    func testAnotherDevicesImportHasNoPause() {
        let theirs = item("theirs.pdf", .embedding, owner: "another-device")
        XCTAssertFalse(IngestionQueueOverlay(items: [theirs]).showsImportControls)

        let mine = item("mine.pdf", .embedding, owner: WorkspaceSyncService.currentDeviceID())
        XCTAssertTrue(IngestionQueueOverlay(items: [theirs, mine]).showsImportControls)
    }

    /// After Pause a rebuild finishes the document in hand, so Pause goes and the panel says it is paused.
    func testARebuildFinishingItsDocumentHasNoPause() {
        let inHand = item("inhand.pdf", .embedding)
        RAGService.rebuildsInHand[inHand.id] = RAGService.RebuildInHand(passagesCleared: true, finishesFirst: true)
        defer { RAGService.rebuildsInHand[inHand.id] = nil }
        let panel = IngestionQueueOverlay(items: [inHand, item("next.pdf", .paused)], pausedByPerson: true)
        XCTAssertFalse(panel.showsImportControls)
        XCTAssertEqual(panel.headerTitle, "Imports paused")
    }
}
