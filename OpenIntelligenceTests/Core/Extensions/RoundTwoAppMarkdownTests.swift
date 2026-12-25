//
//  RoundTwoAppMarkdownTests.swift
//  OpenIntelligenceTests
//
//  What an answer or a question looks like once its Markdown is read, found wrong on 2026-12-24: "BMI > 30" lost its
//  sign, a table with spaces in its rows was drawn as bars, code was changed on its way to the screen and its Copy
//  button, a code block after a list item ran into the item, and "2*3*4" read "234". Not covered: how it is drawn.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoAppMarkdownTests: XCTestCase {
    private func blocks(_ text: String) -> [String] {
        MarkdownParserTesting.blockSummary(text, promotesLabelBullets: false)
    }

    // MARK: A sentence stays a sentence

    func testSignsAndNumbersInASentenceStartNoBlock() {
        for text in [
            "Is a BMI > 30 obese?", "p > 0.05 and BMI > 30", "Pay invoice # 12345 now", "Open 9 a.m. - Midnight daily",
            "The bill was: 45. Then more came.", "yes | no | maybe", "So the distance is |x| and |y|", "#1 question", "#tag here",
        ] {
            XCTAssertEqual(blocks(text), ["p: \(text)"])
        }
        XCTAssertEqual(blocks("- BMI > 30\n- BMI < 18"), ["ul: BMI > 30 | BMI < 18"])
    }

    // MARK: Blocks written on one line are still taken apart

    func testAListWrittenOnOneLineIsStillAList() {
        XCTAssertEqual(blocks("Items: - Alpha. - Beta."), ["p: Items:", "ul: Alpha. | Beta."])
        XCTAssertEqual(blocks("Steps: 1. Open. 2. Close. 3. Done."), ["p: Steps:", "ol: 1. Open. | 2. Close. | 3. Done."])
        XCTAssertEqual(blocks("Here are the steps: 1. Open it\n2. Close it"), ["p: Here are the steps:", "ol: 1. Open it | 2. Close it"])
        XCTAssertEqual(
            blocks("### Title - **One**: text. - **Two**: text."), ["h3: Title", "ul: **One**: text. | **Two**: text."])
        XCTAssertEqual(blocks("Summary: ## Overview"), ["p: Summary:", "h2: Overview"])
    }

    // MARK: Tables

    func testATableWithSpacesInItsRowsIsATable() {
        let spaced = "| Name | Age |\n| --- | :---: |\n| Ann | 5 |\n| Bob |  |"
        XCTAssertEqual(blocks(spaced), ["table: Name | Age"])
        XCTAssertEqual(MarkdownParserTesting.tableRows(spaced), [[["Ann", "5"], ["Bob", ""]]])
        // A sign that means something at the start of a line means nothing in a cell.
        let signs = "| # | Name |\n|---|---|\n| 1 | Ann > Bob - **x** |"
        XCTAssertEqual(MarkdownParserTesting.tableRows(signs), [[["1", "Ann > Bob - **x**"]]])
    }

    func testATableWrittenOnOneLineIsStillTakenApart() {
        for text in [
            "| Name | Age | |---|---| | Ann | 5 | | Bob | 6 |", "|Name|Age| |---|---| |Ann|5| |Bob|6|",
            "| Name | Age |\n|---|---|\n| Ann | 5 | | Bob | 6 |",
        ] {
            XCTAssertEqual(blocks(text), ["table: Name | Age"], text)
            XCTAssertEqual(MarkdownParserTesting.tableRows(text), [[["Ann", "5"], ["Bob", "6"]]], text)
        }
        XCTAssertEqual(
            blocks("Here it is: | Name | Age |\n| --- | --- |\n| Ann | 5 |"), ["p: Here it is:", "table: Name | Age"])
    }

    /// An empty cell was taken for the end of a row when the table's header came after text on its line.
    func testAnEmptyCellIsKeptUnderAHeaderThatFollowsText() {
        let rows = "| Name | Age |\n|---|---|\n| Ann |  |\n| Bob | 6 |"
        for text in ["Here it is: \(rows)", "Here it is:\n\(rows)"] {
            XCTAssertEqual(blocks(text), ["p: Here it is:", "table: Name | Age"], text)
            XCTAssertEqual(MarkdownParserTesting.tableRows(text), [[["Ann", ""], ["Bob", "6"]]], text)
        }
        XCTAssertEqual(blocks("Here it is: | Name |  |\n|---|---|\n| Ann | 5 |"), ["p: Here it is:", "table: Name | "])
        XCTAssertEqual(blocks("Here it is: | Name | Age | |---|---|\n| Ann | 5 |"), ["p: Here it is:", "table: Name | Age"])
    }

    // MARK: Code

    func testCodeIsKeptAsWritten() {
        let code = "cat a.txt | grep x\nif a > b: # c\nprint(1) ## y - **z**"
        XCTAssertEqual(blocks("```sh\n\(code)\n```"), ["code: \(code)"])
        XCTAssertEqual(blocks("Run ```\n\(code)\n```"), ["p: Run", "code: \(code)"])
        XCTAssertEqual(blocks("~~~\n\(code)\n~~~\nafter"), ["code: \(code)", "p: after"])
        XCTAssertEqual(blocks("```\n\(code)"), ["code: \(code)"], "a block still being written")
    }

    // MARK: What follows a list item

    func testABlockRightAfterAListItemIsItsOwn() {
        XCTAssertEqual(blocks("1. Run this:\n```\ncd /x\n```\n2. Next"), ["ol: 1. Run this:", "code: cd /x", "ol: 2. Next"])
        XCTAssertEqual(blocks("- a\n> quoted\nmore"), ["ul: a", "quote: quoted", "p: more"])
        XCTAssertEqual(blocks("- a\n---\nafter"), ["ul: a", "hr", "p: after"])
        XCTAssertEqual(blocks("- a\n| x | y |\n|---|---|\n| 1 | 2 |"), ["ul: a", "table: x | y"])
        XCTAssertEqual(blocks("- a\ncontinues here"), ["ul: a continues here"], "plain text still goes on in the item")
    }

    // MARK: Signs between digits

    private func read(_ text: String) throws -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return String(
            try AttributedString(markdown: InlineMarkdownSigns.escapingBetweenDigits(text), options: options).characters)
    }

    func testSignsBetweenDigitsAreRead() throws {
        for text in [
            "what is 2*3*4?", "Take 5~10 mg, then 20~30 mg", "2**3 and 4**5", "5 * 3 * 2", "~50 mg to ~60 mg",
            "See https://example.com/2024~2025/a and https://example.com/1*2*3",
        ] {
            XCTAssertEqual(try read(text), text)
        }
    }

    func testEmphasisCodeAndLinksAreReadAsBefore() throws {
        XCTAssertEqual(try read("**60 days** and *June*"), "60 days and June")
        XCTAssertEqual(try read("\u{65E5}\u{672C}**5**\u{6708}"), "\u{65E5}\u{672C}5\u{6708}")
        XCTAssertEqual(try read("use `2*3*4` here"), "use 2*3*4 here")
        XCTAssertEqual(try read("[a](https://example.com/1*2*3) 2*3*4"), "a 2*3*4")
    }
}
