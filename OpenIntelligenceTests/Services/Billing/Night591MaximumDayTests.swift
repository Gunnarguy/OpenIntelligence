//
//  Night591MaximumDayTests.swift
//  OpenIntelligenceTests
//
//  The day a Maximum run counts for (5.9.1). Through the first 5.9.1 builds a run asked at 23:58 and answered at 00:02
//  took one of the new day's three, and later ones, which kept a count for every day, left a person whose clock had been
//  some days ahead without runs until that date had passed.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591MaximumDayTests: XCTestCase {
    private let limit = QuotaPolicy.freeMaximumModeDailyLimit

    private func makeDefaults() throws -> UserDefaults {
        let suite = "Night591MaximumDayTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func calendar(_ zone: String = "UTC") throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    /// A time in December 2026.
    private func december(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) throws -> Date {
        let calendar = try calendar()
        return try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
    }

    private func left(_ store: MaximumModeQuotaStore, _ now: Date) -> Int {
        store.currentState(limit: limit, now: now).remainingUses
    }

    func testARunAnsweredAfterMidnightCountsForTheDayItWasAsked() throws {
        let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
        _ = store.consumeIfAllowed(limit: limit, now: try december(10, 23, 50))
        XCTAssertEqual(left(store, try december(10, 23, 58)), 2)
        _ = store.consumeIfAllowed(limit: limit, now: try december(11, 0, 2), askedAt: try december(10, 23, 58))
        XCTAssertEqual(left(store, try december(11, 0, 3)), 3, "the new day has all of its runs")
        _ = store.consumeIfAllowed(limit: limit, now: try december(11, 9), askedAt: try december(11, 8, 59))
        XCTAssertEqual(left(store, try december(11, 10)), 2, "and counts its own")
    }

    /// The day a run was asked can be used up by the time its answer comes back, and today isn't.
    func testARunAskedOnAUsedUpDayTakesNothingFromToday() throws {
        let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
        for _ in 0..<limit { _ = store.consumeIfAllowed(limit: limit, now: try december(10)) }
        _ = store.consumeIfAllowed(limit: limit, now: try december(11, 0, 2), askedAt: try december(10, 23, 58))
        XCTAssertEqual(left(store, try december(11, 0, 3)), 3)
    }

    /// The clock ran two weeks ahead and three runs were used, then it was set right. The builds that kept a count for
    /// every day gave none until the wrong date had passed.
    func testAClockSetRightGivesEachDayItsRuns() throws {
        for ahead in [11, 12, 17, 24] {
            let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
            for _ in 0..<limit { _ = store.consumeIfAllowed(limit: limit, now: try december(ahead)) }
            XCTAssertEqual(left(store, try december(ahead, 13)), 0)
            for day in 10...26 {
                XCTAssertEqual(left(store, try december(day)), 3, "December \(day), after a clock on December \(ahead)")
                for _ in 0..<limit { _ = store.consumeIfAllowed(limit: limit, now: try december(day, 13)) }
                XCTAssertEqual(left(store, try december(day, 14)), 0, "December \(day) has three, not more")
            }
        }
    }

    /// The clock was set right while the answer was being written.
    func testARunAskedOnAWrongDateTakesNothingFromTheRightOne() throws {
        let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
        _ = store.consumeIfAllowed(limit: limit, now: try december(10, 14), askedAt: try december(17, 14))
        XCTAssertEqual(left(store, try december(10, 15)), 3)
    }

    /// Three in Tokyo just after midnight, then a flight to Los Angeles, where it's still the day before.
    func testAFlightWestHasTheRunsOfItsOwnDay() throws {
        let defaults = try makeDefaults()
        let tokyo = MaximumModeQuotaStore(defaults: defaults, calendar: try calendar("Asia/Tokyo"))
        let angeles = MaximumModeQuotaStore(defaults: defaults, calendar: try calendar("America/Los_Angeles"))
        for _ in 0..<limit { _ = tokyo.consumeIfAllowed(limit: limit, now: try december(10, 15, 30)) }
        XCTAssertEqual(left(angeles, try december(11, 1, 30)), 3)
    }

    /// 5.9 saved one day and its count. That count holds after the update for that day, and blocks no other.
    func testTheCountSavedByTheLastVersionIsKept() throws {
        let defaults = try makeDefaults()
        defaults.set("2026-12-11", forKey: "entitlement.maximumMode.dayKey")
        defaults.set(limit, forKey: "entitlement.maximumMode.usedCount")
        let store = MaximumModeQuotaStore(defaults: defaults, calendar: try calendar())
        XCTAssertEqual(left(store, try december(11)), 0)
        XCTAssertEqual(left(store, try december(12)), 3)
        XCTAssertEqual(left(store, try december(10)), 3)
    }
}
