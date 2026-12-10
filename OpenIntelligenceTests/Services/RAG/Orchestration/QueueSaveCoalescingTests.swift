//
//  QueueSaveCoalescingTests.swift
//  OpenIntelligenceTests
//
//  Pins `IngestionQueueSaveCoalescer` (5.9): progress within a stage saves the import queue at most once every two
//  seconds, and a save made at once (a change of stage) cancels the one waiting. Before it, a scanned PDF saved the
//  whole queue on the main thread two to six times a page.
//

import XCTest

@testable import OpenIntelligence

@MainActor
private final class SaveCount {
    var value = 0
}

@MainActor
final class QueueSaveCoalescingTests: XCTestCase {
    override func tearDown() async throws {
        IngestionQueueSaveCoalescer.cancel()
        try await super.tearDown()
    }

    func testManyProgressUpdatesMakeOneSave() async throws {
        let saves = SaveCount()
        for _ in 0..<20 {
            IngestionQueueSaveCoalescer.schedule { saves.value += 1 }
        }
        XCTAssertEqual(saves.value, 0, "nothing is written until the interval passes")
        XCTAssertTrue(IngestionQueueSaveCoalescer.isPending)
        try await Task.sleep(for: .milliseconds(2600))
        XCTAssertEqual(saves.value, 1)
        XCTAssertFalse(IngestionQueueSaveCoalescer.isPending)
    }

    func testASaveMadeAtOnceCancelsTheWaitingOne() async throws {
        let saves = SaveCount()
        IngestionQueueSaveCoalescer.schedule { saves.value += 1 }
        IngestionQueueSaveCoalescer.cancel()
        try await Task.sleep(for: .milliseconds(2600))
        XCTAssertEqual(saves.value, 0)
    }
}
