//
//  AnswersTextCleanupTests.swift
//  OpenIntelligenceTests
//
//  The clean-up after an answer is written takes out the model's loops and leaves what the answer says. Until 2026-12-24
//  it also took out values a list repeats, a second table's separator row and a code block's closing fence, and it
//  turned "0.5 * weight * days" into "0.5. weight. days".
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersTextCleanupTests: XCTestCase {

    // MARK: - A phrase written over and over

    func testRepeatedReadingsStay() {
        for line in [
            "Monthly readings from January to September were recorded as 12, 14, 12, 12, 12, 12, 12, 12, 15 [S2].",
            "Monthly readings from January to September were recorded as 12, 12, 12, 12, 12, 12, 12, 12, 12 [S2].",
            "The daily dose from Monday to Sunday was 50 mg, 50 mg, 50 mg, 50 mg, 50 mg, 50 mg, 50 mg [S1].",
        ] {
            XCTAssertNil(RAGService.collapsingTrailingRun(line), line)
            XCTAssertNil(RAGService.collapsingRepeatedWords(line), line)
        }
    }

    func testALoopAtTheEndOfALineIsCutToOne() {
        let date = "02/23/2024"
        let loop = "The inspections were on " + Array(repeating: date, count: 9).joined(separator: ", ")
        XCTAssertEqual(
            RAGService.collapsingTrailingRun(loop + " [S2], [S4]."), "The inspections were on 02/23/2024 [S2], [S4].")
        XCTAssertEqual(RAGService.collapsingTrailingRun(loop + ", 02/2"), "The inspections were on 02/23/2024.")
    }

    func testFiveOfAPhraseIsNotALoop() {
        XCTAssertNil(RAGService.collapsingTrailingRun("Shifts: day, night, day, day, day, day, day [S1]."))
    }

    func testARepeatedWordIsCutAndRepeatedNumbersAreNot() {
        XCTAssertEqual(
            RAGService.collapsingRepeatedWords("The data data data data data data ends"), "The data data ends")
        XCTAssertNil(RAGService.collapsingRepeatedWords("Row: 0 0 0 0 0 0 0 |  |  |  |  |  | end"))
        XCTAssertNil(RAGService.collapsingRepeatedWords("That that that that is"))
    }

    // MARK: - Tables and code blocks

    private let twoTables = """
        | Plan | Price |
        |---|---|
        | A | yes |

        | Plan | Seats |
        |---|---|
        | A | yes |
        """

    private let code = """
        ```json
        {
            "a": { "x": 1
            },
            "b": { "x": 1
            }
        }
        ```
        """

    /// The service's own clean-up, every pass in its order.
    private func cleaned(_ text: String) -> String { AppleFoundationLLMService.cleanedAnswer(text) }

    func testTwoTablesAndACodeBlockComeBackAsTheyWere() {
        let answer = "Two tables follow.\n\n" + twoTables + "\n\nAnd the file:\n\n" + code + "\n\nThat is all."
        XCTAssertEqual(cleaned(answer), answer)
    }

    func testATableWrittenTwiceIsKeptOnce() {
        let table = "| Plan | Price |\n|---|---|\n| A | 10 |"
        XCTAssertEqual(cleaned("Prices:\n\n\(table)\n\n\(table)"), "Prices:\n\n\(table)")
    }

    func testARowWrittenOverAndOverStopsAtTwo() {
        let taken = AnswerTextCleanup.takingOutBlocks("| A | 1 |\n" + Array(repeating: "| B | 2 |", count: 9).joined(separator: "\n"))
        XCTAssertEqual(taken.blocks, ["| A | 1 |\n| B | 2 |\n| B | 2 |"])
    }

    func testABlockWhosePlaceIsGoneIsReported() {
        XCTAssertNil(AnswerTextCleanup.puttingBack(["| A |"], into: "The place was removed."))
        XCTAssertEqual(AnswerTextCleanup.puttingBack([], into: "No blocks."), "No blocks.")
    }

    // MARK: - Repeated lines

    func testTheSameItemUnderTwoHeadingsStaysAndARepeatDoesNot() {
        let lines = [
            "## Metformin", "- Take one tablet by mouth daily", "## Lisinopril", "- Take one tablet by mouth daily",
            "- Take one tablet by mouth daily", "The office is closed on Sundays.", "The office is closed on Sundays.",
        ]
        let result = AnswerTextCleanup.droppingRepeatedLines(lines)
        XCTAssertEqual(result.lines, Array(lines[0...3]) + [lines[5]])
        XCTAssertEqual(result.dropped, 2)
    }

    func testAShortLineGoesOnlyTheThirdTimeInARow() {
        XCTAssertEqual(AnswerTextCleanup.droppingRepeatedLines(["Yes", "Yes", "Yes", "Yes"]).lines, ["Yes", "Yes"])
        XCTAssertEqual(AnswerTextCleanup.droppingRepeatedLines(["Yes", "No", "Yes", "No"]).dropped, 0)
    }

    // MARK: - Bullets on one line

    func testMultiplicationPathsAndEllipsesStay() {
        for text in [
            "Give 0.5 * weight * days, at most 40 mg.", "Area = L * W * H", "See ../config/app.json, lines 1..10...",
            "Modes:\n* Eco\n* Sport",
        ] {
            XCTAssertEqual(AnswerTextCleanup.convertingInlineBullets(text).text, text)
        }
    }

    func testAListOnOneLineBecomesSentences() {
        XCTAssertEqual(
            AnswerTextCleanup.convertingInlineBullets("Modes: * Eco * Sport * Tow").text, "Modes: Eco. Sport. Tow")
    }
}
