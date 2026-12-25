//
//  AnswersTextLoopTests.swift
//  OpenIntelligenceTests
//
//  Loops of short lines, and short lists written on one line (found 2026-12-24). The clean-up has to take a loop out
//  without taking a document's own short values with it.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersTextLoopTests: XCTestCase {
    private func kept(_ lines: [String]) -> [String] { AnswerTextCleanup.droppingRepeatedLines(lines).lines }

    func testShortLinesWrittenInTurnsAreKeptOnce() {
        let loop = Array(repeating: ["- Model A", "- Model B"], count: 20).flatMap { $0 }
        let result = AnswerTextCleanup.droppingRepeatedLines(["The guide lists two models:"] + loop)
        XCTAssertEqual(result.lines, ["The guide lists two models:", "- Model A", "- Model B"])
        XCTAssertEqual(result.dropped, 38)
        // Cut off partway through a copy.
        XCTAssertEqual(kept(loop + ["- Model A"]), ["- Model A", "- Model B"])
    }

    func testALineAfterTheLoopStays() {
        let loop = Array(repeating: ["Red", "", "Green", "", "Blue", ""], count: 6).flatMap { $0 }
        XCTAssertEqual(
            kept(loop + ["That is all."]).filter { !$0.isEmpty }, ["Red", "Green", "Blue", "That is all."])
    }

    func testADocumentsOwnShortValuesStay() {
        for lines in [
            Array(repeating: ["Yes", "No"], count: 4).flatMap { $0 },
            Array(repeating: ["1", "0"], count: 8).flatMap { $0 },
            ["- Qty: 1", "- Unit: each", "- Qty: 2", "- Unit: each", "- Qty: 3", "- Unit: each"],
        ] {
            XCTAssertEqual(kept(lines), lines)
        }
    }

    func testATwoItemListOnOneLineIsConvertedWhole() {
        XCTAssertEqual(AnswerTextCleanup.convertingInlineBullets("Modes: * Eco * Sport").text, "Modes: Eco. Sport")
        XCTAssertEqual(AnswerTextCleanup.convertingInlineBullets("Modes: * Eco").text, "Modes: Eco")
        let product = "Dose: * weight * days"
        let result = AnswerTextCleanup.convertingInlineBullets(product)
        XCTAssertEqual(result.text, product)
        XCTAssertEqual(result.converted, 0)
    }
}
