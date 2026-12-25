//
//  RoundTwoAppWindowRequestsTests.swift
//  OpenIntelligenceTests
//
//  Which of an iPad's windows shows what a link, a notification or an action asks for (2026-12-24): the one in use, not
//  the one opened last. Not covered: real windows, and when iPadOS says one has the focus.
//

#if os(iOS)
    import XCTest

    @testable import OpenIntelligence

    @MainActor
    final class RoundTwoAppWindowRequestsTests: XCTestCase {
        /// The windows, in the order they came forward.
        private func front(_ windows: [String], closed: Set<String> = [], focus: Set<String> = []) -> String? {
            WindowRequests.frontmost(of: windows, isOpen: { !closed.contains($0) }, hasFocus: { focus.contains($0) })
        }

        func testTheWindowInUseShowsARequestAndNotTheOneOpenedLast() {
            XCTAssertEqual(front(["used", "opened last"], focus: ["used"]), "used")
            XCTAssertEqual(front(["opened last", "used"], focus: ["used"]), "used")
        }

        func testWithTheAppAwayTheWindowLastInUseShowsIt() {
            XCTAssertEqual(front(["opened last", "used"]), "used")
        }

        func testAClosedWindowNeverTakesARequest() {
            XCTAssertEqual(front(["open", "closed"], closed: ["closed"], focus: ["closed"]), "open")
            XCTAssertNil(front(["closed"], closed: ["closed"]))
            XCTAssertNil(front([]))
        }
    }
#endif
