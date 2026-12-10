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
    private let coalescer = IngestionQueueSaveCoalescer()

    func testManyProgressUpdatesMakeOneSave() async throws {
        let saves = SaveCount()
        for _ in 0..<20 {
            coalescer.schedule { saves.value += 1 }
        }
        XCTAssertEqual(saves.value, 0, "nothing is written until the interval passes")
        XCTAssertTrue(coalescer.isPending)
        // The interval is 2 s; allow up to 6 s on a busy main actor.
        for _ in 0..<60 where saves.value == 0 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(saves.value, 1)
        XCTAssertFalse(coalescer.isPending)
    }

    func testTheLatestRequestIsTheOneSaved() async throws {
        let first = SaveCount()
        let latest = SaveCount()
        coalescer.schedule { first.value += 1 }
        coalescer.schedule { latest.value += 1 }
        for _ in 0..<60 where latest.value == 0 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(latest.value, 1)
        XCTAssertEqual(first.value, 0)
    }

    func testASaveMadeAtOnceCancelsTheWaitingOne() async throws {
        let saves = SaveCount()
        coalescer.schedule { saves.value += 1 }
        coalescer.cancel()
        try await Task.sleep(for: .milliseconds(2600))
        XCTAssertEqual(saves.value, 0)
    }
}
