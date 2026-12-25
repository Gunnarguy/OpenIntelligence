//
//  DatabaseSearchTextTests.swift
//  OpenIntelligenceTests
//
//  What the Database page's search shows: the keyword index marks matches with <b> tags, which through 5.9 were printed
//  as they are, and a full page of results was counted as if it were all of them (2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class DatabaseSearchTextTests: XCTestCase {

    private func strong(_ text: AttributedString) -> [String] {
        text.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(text[$0.range].characters) }
    }

    func testMatchesAreBoldAndTheTagsAreGone() {
        let shown = SearchSnippet.attributed("the <b>pump</b> stops when the <b>valve</b> closes")
        XCTAssertEqual(String(shown.characters), "the pump stops when the valve closes")
        XCTAssertEqual(strong(shown), ["pump", "valve"])
    }

    func testTextWithoutAMatchIsUnchanged() {
        let shown = SearchSnippet.attributed("a < b and *not* markdown")
        XCTAssertEqual(String(shown.characters), "a < b and *not* markdown")
        XCTAssertEqual(strong(shown), [])
    }

    /// The index cuts a snippet to a length, so a tag can lose its partner. Nothing of the document may go with it.
    func testATagWithoutItsPartnerLosesNoText() {
        let shown = SearchSnippet.attributed("the <b>pump</b> and the <b>valve")
        XCTAssertEqual(String(shown.characters), "the pump and the <b>valve")
        XCTAssertEqual(strong(shown), ["pump"])
    }

    func testTheCountSaysWhenItIsOnlyTheFirstPage() {
        XCTAssertEqual(DatabaseDashboardView.matchCountText(1), "1 match")
        XCTAssertEqual(DatabaseDashboardView.matchCountText(12), "12 matches")
        XCTAssertEqual(
            DatabaseDashboardView.matchCountText(DatabaseDashboardView.searchResultLimit), "First 50 matches")
    }
}
