//
//  TableCellLookupTests.swift
//  OpenIntelligenceTests
//
//  The table cell a question names, read from the import's own table lines (5.9). The passages are lines from the
//  2026-11-24 to 11-28 table runs, where Deep Think answered from a neighbouring row with these in front of it.
//

import XCTest

@testable import OpenIntelligenceEngine

final class TableCellLookupTests: XCTestCase {
    private let jamaSummary = """
        Chronic pulmonary disease, No. (%) Overall (N = 187 341): 10 452 (5.6)
        Chronic pulmonary disease, No. (%) ADHD diagnosis No ADHD (n = 184 315): 9963 (5.4)
        Chronic pulmonary disease, No. (%) ADHD (n = 3026): 489 (16.2)
        Chronic pulmonary disease, No. (%) |SMD|: 0.35
        Depression, No. (%) ADHD (n = 3026): 993 (32.8)
        Depression, No. (%) ADHD PRS Low (n = 37 469): 2491 (6.6)
        """

    private let pahRows = """
        TABLE: Table 6: Detection of PAHs in samples
        HEADERS: Compound | Samples detected | Detection Rate (%) | Concentration detected or range (mg/kg) | Average (mg/kg)
        ROW 2: NaP | Samples detected: 9 | Detection Rate (%): 12.3 | Average (mg/kg): 0.08
        ROW 3: AcPy | Samples detected: 6 | Detection Rate (%): 8.2 | Concentration detected or range (mg/kg): 0.07e0.94 | Average (mg/kg): 0.27
        SOURCE: Determination.pdf, page 8
        """

    func testASummaryLineGivesTheCellTheQuestionNames() {
        let cell = TableCellLookup.cell(
            for: "What value is given for Chronic pulmonary disease, No. (%) under ADHD (n = 3026)?",
            in: [(label: 6, text: jamaSummary)])
        XCTAssertEqual(cell?.value, "489 (16.2)")
        XCTAssertEqual(cell?.label, 6)
    }

    func testTheCountStaysWithItsPercentage() {
        let cell = TableCellLookup.cell(
            for: "What value is given for Depression, No. (%) under ADHD (n = 3026)?",
            in: [(label: 1, text: jamaSummary)])
        XCTAssertEqual(cell?.value, "993 (32.8)")
        XCTAssertFalse(TableCellLookup.answer("The value is 32.8%. [S1]", states: cell!))
        XCTAssertTrue(TableCellLookup.answer("It is 993 (32.8) [S1].", states: cell!))
    }

    func testARowLineGivesTheCellUnderItsColumn() {
        let cell = TableCellLookup.cell(
            for: "What value is given for AcPy under Average (mg/kg)?", in: [(label: 7, text: pahRows)])
        XCTAssertEqual(cell, TableCellLookup.Cell(row: "AcPy", column: "Average (mg/kg)", value: "0.27", label: 7))
    }

    func testAnotherRowIsNotTheCell() {
        let cell = TableCellLookup.cell(
            for: "What value is given for NaP under Average (mg/kg)?", in: [(label: 7, text: pahRows)])
        XCTAssertEqual(cell?.value, "0.08")
    }

    func testCellsThatDisagreeGiveNone() {
        let twoTables = pahRows + "\n" + "ROW 5: AcPy | Average (mg/kg): 0.31"
        XCTAssertNil(
            TableCellLookup.cell(
                for: "What value is given for AcPy under Average (mg/kg)?", in: [(label: 1, text: twoTables)]))
    }

    func testAQuestionTheLabelsBarelyCoverGivesNone() {
        XCTAssertNil(
            TableCellLookup.cell(
                for: "Compare the average concentration of AcPy across every sample and explain the trend",
                in: [(label: 1, text: pahRows)]))
    }

    func testProseIsNotATableLine() {
        let prose = "In animal mitochondria the pmf is mostly stored as membrane potential: about 150 mV."
        XCTAssertNil(TableCellLookup.cell(for: "What is the membrane potential?", in: [(label: 1, text: prose)]))
    }

    func testThePromptLineNamesTheCellAndItsLabel() {
        let cell = TableCellLookup.Cell(row: "AcPy", column: "Average (mg/kg)", value: "0.27", label: 7)
        XCTAssertEqual(
            TableCellLookup.promptLine(cell),
            "TABLE CELL THE QUESTION NAMES (from [S7], written as the table writes it): row \"AcPy\", column \"Average (mg/kg)\": 0.27"
        )
    }
}
