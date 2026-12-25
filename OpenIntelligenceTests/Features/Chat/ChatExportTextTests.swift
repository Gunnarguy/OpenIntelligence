//
//  ChatExportTextTests.swift
//  OpenIntelligenceTests
//
//  The words a conversation leaves the app with: the PDF and Share as Image printed a table as rows of bars, and a
//  shared trace never said it holds the documents' own text.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ChatExportTextTests: XCTestCase {
    private let table = "### Costs\n| Item | Cost |\n|:---|---:|\n| Rent | **$900** |\n| Late fee |  |\n\n- Due on the 5th"

    func testATableReadsAsItsCells() {
        XCTAssertEqual(
            ConversationExporter.plain(table), "Costs\nItem · Cost\nRent · $900\nLate fee · \n\n• Due on the 5th")
        XCTAssertEqual(
            ConversationExporter.plain("| a \\| b | c |\n|---|---|"), "a | b · c", "an escaped bar belongs to its cell")
    }

    func testBarsThatAreNoTableStay() {
        XCTAssertEqual(ConversationExporter.plain("Use a | b here."), "Use a | b here.")
        XCTAssertEqual(ConversationExporter.plain("| lonely | row |"), "| lonely | row |", "no line of dashes under it")
    }

    func testThePictureKeepsEmphasisForItsOwnReader() {
        let text = ConversationExporter.withoutBlockMarks(table)
        XCTAssertTrue(text.contains("Rent · **$900**"), text)
        XCTAssertFalse(text.contains("###") || text.contains("---"), text)
    }

    func testATraceSaysWhatItHolds() {
        let answer = ChatMessage(role: .assistant, content: "Rent is due on the 5th.")
        XCTAssertTrue(PipelineTraceExporter.buildTrace(message: answer).contains(PipelineTraceExporter.contentsNote))
    }
}
