//
//  Night591MaximumDayTests.swift
//  OpenIntelligenceTests
//
//  The day a Maximum run counts for (5.9.1). Through the first 5.9.1 builds a run asked at 23:58 and answered at 00:02
//  took one of the new day's three, and every version since the limit began gave three more runs to a clock set back a
//  day. Not covered: a clock stepped forward a day at a time, which still gives each day its three.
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
        XCTAssertEqual(left(store, try december(10, 23, 59)), 1, "yesterday has two used")
    }

    /// The day a run was asked can be used up by the time its answer comes back, and today isn't.
    func testARunAskedOnAUsedUpDayTakesNothingFromToday() throws {
        let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
        for _ in 0..<limit { _ = store.consumeIfAllowed(limit: limit, now: try december(10)) }
        _ = store.consumeIfAllowed(limit: limit, now: try december(11, 0, 2), askedAt: try december(10, 23, 58))
        XCTAssertEqual(left(store, try december(11, 0, 3)), 3)
    }

    func testSettingTheClockBackGivesNoRuns() throws {
        let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
        for _ in 0..<limit { _ = store.consumeIfAllowed(limit: limit, now: try december(11)) }
        for day in [10, 11, 9, 10, 11] { XCTAssertEqual(left(store, try december(day)), 0, "December \(day)") }
        XCTAssertEqual(left(store, try december(12)), 3, "the next day")
    }

    func testARunWithTheClockSetBackCountsForTheRealDayToo() throws {
        let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
        _ = store.consumeIfAllowed(limit: limit, now: try december(11))
        XCTAssertEqual(left(store, try december(10)), 2)
        _ = store.consumeIfAllowed(limit: limit, now: try december(10, 13))
        XCTAssertEqual(left(store, try december(11, 13)), 1)

        // Set back while the answer is being written, and then set right again.
        _ = store.consumeIfAllowed(limit: limit, now: try december(10, 14), askedAt: try december(11, 14))
        XCTAssertEqual(left(store, try december(10, 15)), 0)
        XCTAssertEqual(left(store, try december(11, 15)), 0)
    }

    /// Three in Tokyo just after midnight, then a flight to Los Angeles, where it's still the day before. That day has
    /// its own runs, and the one already used up has no more when it comes round again.
    func testAFlightWestIsNotAClockSetBack() throws {
        let defaults = try makeDefaults()
        let tokyo = MaximumModeQuotaStore(defaults: defaults, calendar: try calendar("Asia/Tokyo"))
        let angeles = MaximumModeQuotaStore(defaults: defaults, calendar: try calendar("America/Los_Angeles"))
        for _ in 0..<limit { _ = tokyo.consumeIfAllowed(limit: limit, now: try december(10, 15, 30)) }
        XCTAssertEqual(left(angeles, try december(11, 1, 30)), 3)
        XCTAssertEqual(left(angeles, try december(11, 20)), 0)
    }

    /// A clock that was a year ahead by mistake costs the day it's put right, not the year.
    func testAClockOnceFarAheadDoesNotUseUpTheDaysAfter() throws {
        let store = MaximumModeQuotaStore(defaults: try makeDefaults(), calendar: try calendar())
        let ahead = try december(10).addingTimeInterval(365 * 24 * 60 * 60)
        for _ in 0..<limit { _ = store.consumeIfAllowed(limit: limit, now: ahead) }
        XCTAssertEqual(left(store, try december(10)), 0)
        XCTAssertEqual(left(store, try december(11)), 3)
    }

    /// 5.9 saved one day and its count. That count still holds after the update, with the clock set back too.
    func testTheCountSavedByTheLastVersionIsKept() throws {
        let defaults = try makeDefaults()
        defaults.set("2026-12-11", forKey: "entitlement.maximumMode.dayKey")
        defaults.set(limit, forKey: "entitlement.maximumMode.usedCount")
        let store = MaximumModeQuotaStore(defaults: defaults, calendar: try calendar())
        for day in [11, 10, 11] { XCTAssertEqual(left(store, try december(day)), 0, "December \(day)") }
        XCTAssertEqual(left(store, try december(12)), 3)
    }
}
