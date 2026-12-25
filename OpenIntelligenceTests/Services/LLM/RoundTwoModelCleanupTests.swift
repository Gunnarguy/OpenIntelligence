//
//  RoundTwoModelCleanupTests.swift
//  OpenIntelligenceTests
//
//  The same words under two headings are two facts, and the clean-up keeps both. Until 2026-12-24 the second of two
//  leases, medicines or plans lost its only sentence or table, so the answer read as if the documents said nothing
//  about it. A plain "Lease A:" or a list item can be the heading too. A loop is still cut, up to twelve short lines
//  long. These run the service's own clean-up on whole answers.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoModelCleanupTests: XCTestCase {
    private let rent = "Rent is due on the first of the month."

    private func cleaned(_ text: String) -> String { AppleFoundationLLMService.cleanedAnswer(text) }

    private func count(_ words: String, in text: String) -> Int { text.components(separatedBy: words).count - 1 }

    // MARK: - The same words in two places stay

    func testTheSameSentenceUnderTwoOrFourHeadingsStays() {
        for names in [["A", "B"], ["A", "B", "C", "D"]] {
            for answer in [
                names.map { "## Lease \($0)\n\(rent)" }.joined(separator: "\n\n"),
                names.map { "**Lease \($0)**\n\(rent)" }.joined(separator: "\n"),
                names.map { "- **Lease \($0)**\n  - \(rent)" }.joined(separator: "\n"),
            ] {
                XCTAssertEqual(cleaned(answer), answer)
            }
        }
    }

    func testTheSameTableUnderTwoOrFourHeadingsStays() {
        let table = "| Seats | Price |\n|---|---|\n| 1 | 10 |"
        for names in [["A", "B"], ["A", "B", "C", "D"]] {
            for answer in [
                names.map { "## Plan \($0)\n\n\(table)" }.joined(separator: "\n\n"),
                names.map { "Plan \($0):\n\(table)" }.joined(separator: "\n\n"),
                names.enumerated().map { "\($0.offset + 1). Plan \($0.element)\n\n\(table)" }.joined(separator: "\n\n"),
            ] {
                XCTAssertEqual(cleaned(answer), answer)
            }
        }
    }

    func testTheSameSentenceUnderTwoOrFourPlainLabelsStays() {
        for names in [["A", "B"], ["A", "B", "C", "D"]] {
            for answer in [
                names.map { "Lease \($0):\n\(rent)" }.joined(separator: "\n\n"),
                names.map { "Lease \($0):\n\(rent)" }.joined(separator: "\n"),
                names.map { "- Lease \($0):\n- \(rent)" }.joined(separator: "\n"),
                names.map { "- Lease \($0)\n  Rent:\n  \(rent)" }.joined(separator: "\n"),
            ] {
                XCTAssertEqual(cleaned(answer), answer)
            }
        }
    }

    func testTheSameSentenceUnderTwoOrFourListItemsStays() {
        for names in [["A", "B"], ["A", "B", "C", "D"]] {
            let items = names.enumerated().map { "\($0.offset + 1). Lease \($0.element)" }
            for answer in [
                items.map { "\($0)\n\(rent)" }.joined(separator: "\n"),
                items.map { "\($0)\n\n\(rent)" }.joined(separator: "\n\n"),
                items.map { "\($0):\n\(rent)" }.joined(separator: "\n"),
            ] {
                XCTAssertEqual(cleaned(answer), answer)
            }
        }
    }

    func testTheSameItemNestedUnderTwoItemsStays() {
        let answer = ["A", "B", "C", "D"].enumerated()
            .map { "\($0.offset + 1). Tablet \($0.element)\n   - Take one tablet by mouth daily" }
            .joined(separator: "\n")
        XCTAssertEqual(cleaned(answer), answer)
    }

    func testSentencesThatBeginAlikeUnderSeveralHeadingsAreNotMerged() {
        for headings in [
            ["## Lease 1", "## Lease 2", "## Lease 3"], ["Lease 1:", "Lease 2:", "Lease 3:"],
            ["1. Oak Street", "2. Elm Street", "3. High Street"],
        ] {
            let answer = zip(headings, ["repairs", "utilities", "water"])
                .map { "\($0)\nIt runs for one year. The tenant pays for all \($1)." }
                .joined(separator: "\n\n")
            XCTAssertEqual(cleaned(answer), answer)
        }
    }

    // MARK: - A repeat in one place still goes

    func testARepeatUnderOneHeadingIsCut() {
        let answer = "## Lease A\n\(rent)\n\(rent)\n\n## Lease B\n\(rent)\n\n\(rent)"
        XCTAssertEqual(cleaned(answer), "## Lease A\n\(rent)\n\n## Lease B\n\(rent)")
    }

    func testALoopOfWholeSectionsIsCut() {
        let sections = "## Lease A\n\(rent)\n\n## Lease B\nThe deposit is two months of rent.\n\n"
        let result = cleaned(String(repeating: sections, count: 6))
        XCTAssertEqual(count(rent, in: result), 1)
        XCTAssertEqual(count("The deposit is two months of rent.", in: result), 1)
    }

    func testASentenceThatTakesOverAnAnswerIsCutToOne() {
        let answer = ["A", "B", "C", "D", "E"].map { "The filter is changed once every year. Note \($0)" }
        let result = cleaned(answer.joined(separator: "\n\n"))
        XCTAssertEqual(count("The filter is changed once every year", in: result), 1)
    }

    func testASentenceIsCutOnlyInThePlaceThatRepeatsIt() {
        let sentence = "The filter is changed once every year."
        let notes = ["A", "B", "C", "D", "E"].map { "\(sentence) Note \($0)" }.joined(separator: "\n\n")
        XCTAssertEqual(
            cleaned("## Summary\n\(sentence)\n\n## Details\n\(notes)"),
            "## Summary\n\(sentence)\n\n## Details\n\(sentence) Note A\n\nNote B\n\nNote C\n\nNote D\n\nNote E")
        // Part of a longer sentence is no copy of it.
        let longer = "- The filter is changed once every year in summer."
        let list = "- \(sentence)\n- \(sentence)\n\(longer)"
        XCTAssertEqual(
            AnswerTextCleanup.keepingOneCopy(of: "The filter is changed once every year", under: [""], in: list),
            "- \(sentence)\n\(longer)")
    }

    func testALoopThatStartsWithASentenceIsCut() {
        for unit in ["\(rent)\n- Eco\n- Sport\n", "\(rent)\n\nModes:\n- Eco\n- Sport\n\n"] {
            XCTAssertEqual(count(rent, in: cleaned(String(repeating: unit, count: 6))), 1, unit)
        }
    }

    func testARepeatUnderOneLabelOrItemIsCut() {
        XCTAssertEqual(
            cleaned("Lease A:\n\(rent)\n\(rent)\n\nLease B:\n\(rent)\n\n\(rent)"),
            "Lease A:\n\(rent)\n\nLease B:\n\(rent)")
        XCTAssertEqual(
            cleaned("1. Lease A\n\(rent)\n\(rent)\n2. Lease B\n\(rent)\n\n\(rent)"),
            "1. Lease A\n\(rent)\n2. Lease B\n\(rent)")
    }

    func testALoopOfSixShortLinesIsCut() {
        let modes = ["- Eco", "- Sport", "- Tow", "- Snow", "- Sand", "- Comfort"]
        let once = ["The car has six drive modes:"] + modes
        // Nine copies, and a tenth cut off partway.
        let copies = Array(repeating: modes, count: 8).flatMap { $0 }
        let loop: [String] = once + copies + Array(modes.prefix(4))
        XCTAssertEqual(AnswerTextCleanup.droppingRepeatedLines(loop).lines, once)
        XCTAssertEqual(cleaned(loop.joined(separator: "\n")), once.joined(separator: "\n"))
    }

    func testFourCopiesOfAShortListStay() {
        let days = ["- Monday", "- Tuesday", "- Friday", "- Saturday", "- Sunday"]
        let lines = Array(repeating: days, count: 4).flatMap { $0 }
        XCTAssertEqual(AnswerTextCleanup.droppingRepeatedLines(lines).lines, lines)
    }

    // MARK: - What is a heading

    func testHeadings() {
        for (line, level) in [
            ("# Rent", 1), ("### Rent", 3), ("**Rent**", 7), ("2. **Rent**:", 7), ("- **Rent**", 7), ("Rent:", 8),
            ("\u{5BB6}\u{8CC3}\u{FF1A}", 8), ("2. Rent:", 9),
        ] {
            XCTAssertEqual(AnswerTextCleanup.headingLevel(line), level, line)
        }
        for line in [
            "#Rent", "**Rent is due.**", "**Rent:** due on the first", "**Rent:** 500 **Deposit:** 900", "- Rent",
            "Rent", "Rent: 500", String(repeating: "Rent is due ", count: 8) + "on:",
        ] {
            XCTAssertNil(AnswerTextCleanup.headingLevel(line), line)
        }
    }
}
