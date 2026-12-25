//
//  VersionHistoryParagraphTests.swift
//  OpenIntelligenceTests
//
//  The version history screen kept only the first line of a release's summary and dropped every later paragraph and
//  the `####` headings (2026-12-24). These read the whole paragraph.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class VersionHistoryParagraphTests: XCTestCase {
    func testASummaryKeepsEveryLine() {
        let release = VersionHistoryLoader.parse(
            """
            ## v9.9 - January 1, 2030

            The first line of the summary runs
            over a second line
            and a third.

            ### Fixed

            *   **A lead.** Its detail.
            """
        ).first

        XCTAssertEqual(release?.summary, "The first line of the summary runs over a second line and a third.")
        XCTAssertEqual(release?.sections.map(\.heading), ["Fixed"])
        XCTAssertEqual(release?.sections.first?.items.map(\.title), ["A lead."])
    }

    func testALaterParagraphIsAnItem() {
        let release = VersionHistoryLoader.parse(
            """
            ## v9.9
            The summary.

            A second paragraph
            on two lines.

            ### Fixed

            A paragraph under a heading.

            *   A bullet.
            """
        ).first

        XCTAssertEqual(release?.summary, "The summary.")
        XCTAssertEqual(release?.sections.first?.heading, nil)
        XCTAssertEqual(release?.sections.first?.items.map(\.title), ["A second paragraph on two lines."])
        XCTAssertEqual(release?.sections.last?.heading, "Fixed")
        XCTAssertEqual(release?.sections.last?.items.map(\.title), ["A paragraph under a heading.", "A bullet."])
    }

    func testAFourthLevelHeadingStartsASection() {
        let release = VersionHistoryLoader.parse(
            """
            ## v9.9
            The summary.

            #### Search

            *   A bullet.
            """
        ).first

        XCTAssertEqual(release?.sections.map(\.heading), ["Search"])
        XCTAssertEqual(release?.sections.first?.items.map(\.title), ["A bullet."])
    }

    /// Every plain line of the shipped history reaches the screen.
    func testNoLineOfTheShippedHistoryIsLost() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "VersionHistory", withExtension: "md")
                ?? Bundle.main.url(forResource: "VersionHistory", withExtension: "md"))
        let text = try String(contentsOf: url, encoding: .utf8)
        var shown = ""
        for release in VersionHistoryLoader.parse(text) {
            shown += (release.summary ?? "") + "\n"
            for item in release.sections.flatMap(\.items) {
                shown += item.title + "\n" + (item.detail ?? "") + "\n"
            }
        }

        var insideARelease = false
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                insideARelease = true
                continue
            }
            guard insideARelease, !line.isEmpty else { continue }
            if ["#", "*   ", "- ", ">", "---"].contains(where: { line.hasPrefix($0) }) { continue }
            let plain = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
            XCTAssertTrue(shown.contains(plain), "The version history screen loses: \(plain.prefix(80))")
        }
    }
}
