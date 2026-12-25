//
//  RoundTwoImportTextTablesTests.swift
//  OpenIntelligenceTests
//
//  Tables read or rebuilt from a page's text: a second reading takes the place of its own table only, a header isn't the
//  first row, and a value keeps its dash (second round, 2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoImportTextTablesTests: XCTestCase {

    private func table(_ rows: [[String]]) -> DocumentProcessor.StructuredElementWrapper {
        let data = TableData(pageNumber: 1, rows: rows, headerRow: nil, caption: nil, detectedEntities: [])
        return .init(
            text: data.textRepresentation, elementType: "table", pageNumber: 1, isAtomicChunk: true, tableData: data)
    }

    private func holds(_ value: String, _ elements: [DocumentProcessor.StructuredElementWrapper]) -> Bool {
        elements.contains { $0.tableData?.rows.contains { $0.contains(value) } ?? false }
    }

    private func tables(in text: String) -> [TableData] {
        DocumentProcessor().detectStructuredElementsInExtractedText(
            text, pageInfo: DocumentProcessor.PageInfo(totalPages: 1, ocrPagesUsed: 0, pageNumbers: [1]), documentType: .text
        ).elements.compactMap { $0.tableData }
    }

    private let doses = [["Dose", "Interval"], ["10 mg", "8 hours"], ["20 mg", "12 hours"], ["40 mg", "24 hours"]]

    // MARK: - Two tables on a page

    /// The page's text layer held one good table, and it took the place of every table that was read from the picture.
    func testATableReadFromTheTextLayerReplacesOnlyItsOwn() {
        let badlyRead = table([["Dose", "", ""], ["10 mg", "~", ""], ["20 mg", "", "^"], ["40 mg", "|", ""]])
        let other = table([["Torque", "", ""], ["Bolt", "35 Nm", ""], ["Nut", "", "14 Nm"], ["Cap", "", ""]])
        let layout = TableRegion(boundingBox: CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.2), rows: doses, pageNumber: 1)
        let result = DocumentProcessor().preferredElementsWithLayoutTables(
            existingElements: [badlyRead, other], layoutTables: [layout], pageNumber: 1)
        XCTAssertTrue(result.didPromote)
        XCTAssertEqual(result.elements.count, 2)
        XCTAssertTrue(holds("24 hours", result.elements))
        XCTAssertTrue(holds("35 Nm", result.elements))
        XCTAssertFalse(holds("~", result.elements))
    }

    /// The same for the crops of a page that are read again: a readable table no crop holds stays.
    func testATableReadFromACropReplacesOnlyItsOwn() throws {
        let processor = DocumentProcessor()
        let readable = table([["Torque", "", "", ""], ["Bolt", "35 Nm", "", ""], ["", "", "", "14 Nm"]])
        let scraps = table([["#"], ["~"]])
        let score = processor.tableQualityScore(try XCTUnwrap(readable.tableData))
        XCTAssertGreaterThanOrEqual(score, 0.42)
        XCTAssertLessThan(score, 0.8)
        let rescued = [table(doses), table([["Room", "Area"], ["Kitchen", "12 m"], ["Bath", "6 m"], ["Hall", "9 m"]])]
        let payload = DocumentProcessor.RegionCropRescuePayload(
            elements: rescued, pageText: "", tableCount: 2, listCount: 0, figureCount: 0)
        let result = processor.preferredElementsWithRegionCropRescue(
            existingElements: [readable, scraps], rescuePayload: payload, existingPageText: "Readings", pageNumber: 1)
        XCTAssertTrue(holds("35 Nm", result.elements))
        XCTAssertTrue(holds("24 hours", result.elements))
        XCTAssertTrue(holds("Kitchen", result.elements))
        XCTAssertFalse(holds("~", result.elements))
    }

    // MARK: - Labels and values

    func testALabelEndsAtItsColonNotAtADashInTheValue() throws {
        let table = try XCTUnwrap(tables(in: "Temperature: 20 - 25 C\nHumidity: 40 - 60 %\nModel - PX 200").first)
        XCTAssertEqual(table.rows, [["Temperature", "20 - 25 C"], ["Humidity", "40 - 60 %"], ["Model", "PX 200"]])
    }

    /// Two lists printed one after the other, each under its heading. The first pair was taken for the header and left out.
    func testTwoListsBecomeATableWithItsFirstPair() throws {
        let text = """
            LED Code
            Overheated motor casing
            Blocked water inlet
            Unbalanced washing load
            What To Do
            Switch off and wait an hour
            Close the tap and clean the filter
            Open the door and spread the load
            """
        let table = try XCTUnwrap(tables(in: text).first)
        XCTAssertEqual(table.headerRow, ["LED Code", "What To Do"])
        XCTAssertEqual(table.rows.first, table.headerRow)
        XCTAssertEqual(
            DocumentProcessor().dataRows(for: table),
            [
                ["Overheated motor casing", "Switch off and wait an hour"],
                ["Blocked water inlet", "Close the tap and clean the filter"],
                ["Unbalanced washing load", "Open the door and spread the load"],
            ])
    }

    // MARK: - Light tables

    private let lights = """
        Indicator Light
        Solid Red
        Flashing Red
        Solid Green
        Flashing Green
        Solid Blue
        Charger Status
        Battery is empty
        Battery is damaged
        Battery is full
        Battery is charging
        Charger is updating
        """

    /// Every light table was headed "Color of Light" and "PLAUD Status", whatever the page said, and a page where no table
    /// had been found got none.
    func testALightTableTakesThePagesOwnHeadings() throws {
        let result = DocumentProcessor().preferredElementsWithRecoveredParallelKeyValueTable(
            existingElements: [], pageText: lights, pageNumber: 4)
        XCTAssertTrue(result.didPromote)
        let table = try XCTUnwrap(result.elements.first?.tableData)
        XCTAssertEqual(table.headerRow, ["Indicator Light", "Charger Status"])
        XCTAssertEqual(DocumentProcessor().dataRows(for: table).count, 5)
        XCTAssertEqual(DocumentProcessor().dataRows(for: table).first, ["Solid Red", "Battery is empty"])
        XCTAssertFalse(try XCTUnwrap(result.elements.first).text.contains("PLAUD"))
    }

    /// Any other page with no table still gets none.
    func testAPageWithoutATableIsNotGivenOne() {
        let text = lights.replacingOccurrences(of: "Indicator Light", with: "Parts In Stock")
            .replacingOccurrences(of: "Charger Status", with: "Shelf In Store")
        let result = DocumentProcessor().preferredElementsWithRecoveredParallelKeyValueTable(
            existingElements: [], pageText: text, pageNumber: 4)
        XCTAssertFalse(result.didPromote)
        XCTAssertTrue(result.elements.isEmpty)
    }

    // MARK: - Text beside a table

    /// Rows read outside a table are dropped only when the page's tables hold their words.
    func testARowBesideATableIsKeptUnlessTheTableHoldsIt() {
        let processor = DocumentProcessor()
        let row = "Pump A | 35 bar | checked on Monday | Pump B | 40 bar | checked on Tuesday | Pump C | 12 bar | not checked"
        XCTAssertEqual(processor.sanitizeStructuredNarrativeText(row, tableWords: ["pump", "torque"]), row)
        XCTAssertNil(
            processor.sanitizeStructuredNarrativeText(row, tableWords: Set(DocumentProcessor.wordsForTableCheck(row))))
    }

    func testAParagraphInAnotherLanguageAndAShortCodeAreKept() {
        let processor = DocumentProcessor()
        let spanish = "El arrendatario pagará la renta el primer día de cada mes y mantendrá la vivienda limpia."
        XCTAssertEqual(processor.sanitizeStructuredNarrativeText(spanish), spanish)
        XCTAssertEqual(processor.sanitizeStructuredNarrativeText("DNA"), "DNA")
        XCTAssertNil(processor.sanitizeStructuredNarrativeText("[OCR unclear] ~~ ## ||"))
    }
}
