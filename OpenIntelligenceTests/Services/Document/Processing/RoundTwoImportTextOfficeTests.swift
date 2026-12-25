//
//  RoundTwoImportTextOfficeTests.swift
//  OpenIntelligenceTests
//
//  Office files that are damaged, or that hold numbers no real file has: what can be read is read, what can't is said, and
//  nothing closes the app (second round, 2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoImportTextOfficeTests: XCTestCase {

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("round-two-office-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Damaged files

    private let relationships = """
        <Relationships><Relationship Id="rId1" Type="x/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
        """

    private func workbook(named name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try StoredZipWriter.write(
            entries: [
                .init(
                    path: "xl/workbook.xml",
                    contents: #"<workbook><sheets><sheet name="Costs" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
                .init(path: "xl/_rels/workbook.xml.rels", contents: relationships),
                .init(
                    path: "xl/sharedStrings.xml",
                    contents: "<sst><si><t>Filter</t></si><si><t>Bracket</t></si></sst>"),
                .init(
                    path: "xl/worksheets/sheet1.xml",
                    contents: """
                        <worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1"><v>412</v></c></row>\
                        <row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2"><v>87</v></c></row></sheetData></worksheet>
                        """),
            ],
            to: url)
        return url
    }

    func testAnIntactWorkbookIsReadWithNoWarning() async throws {
        let text = try await DocumentProcessor().extractTextFromOfficeDocument(url: workbook(named: "ok.xlsx"), type: .excel)
        XCTAssertTrue(text.contains("| Filter | 412 |"), text)
        XCTAssertFalse(text.contains("damaged"), text)
    }

    /// A workbook whose words can't be read came in as numbers with no labels, and nothing said so.
    func testAWorkbookWithADamagedPartSaysWhatIsMissing() async throws {
        let url = try workbook(named: "damaged.xlsx")
        var data = try Data(contentsOf: url)
        let label = try XCTUnwrap(data.range(of: Data("Bracket".utf8)))
        data[label.lowerBound] = 0x58
        try data.write(to: url)

        let text = try await DocumentProcessor().extractTextFromOfficeDocument(url: url, type: .excel)
        XCTAssertTrue(text.hasPrefix("[This file is damaged. Not all of it could be read: the words in the cells.]"), text)
        XCTAssertTrue(text.contains("412"), text)
        XCTAssertTrue(text.contains("87"), text)
    }

    /// A file cut short isn't one that only needs saving in a newer format.
    func testAFileCutShortIsCalledDamaged() async throws {
        let url = try workbook(named: "cut.xlsx")
        let data = try Data(contentsOf: url)
        try data.prefix(data.count / 2).write(to: url)
        do {
            _ = try await DocumentProcessor().extractTextFromOfficeDocument(url: url, type: .excel)
            XCTFail("half a file was read")
        } catch DocumentProcessingError.corruptedFile {
        }
    }

    // MARK: - Numbers no real file has

    func testACellPastTheLastColumnIsSkipped() {
        XCTAssertEqual(DocumentProcessor.spreadsheetColumnIndex("XFD"), 16_383)
        XCTAssertEqual(DocumentProcessor.spreadsheetColumnIndex("ZZZZZZZZZZZZZZZZZZZZ"), Int.max)
        let text = DocumentProcessor().extractTextFromExcelSheet(
            """
            <sheetData><row r="1"><c r="A1"><v>5</v></c><c r="ZZZZZZZZZZZZZZZZZZZZ1"><v>6</v></c><c r="B1"><v>7</v></c></row>\
            <row r="2"><c r="A2"><v>8</v></c><c r="XFE2"><v>9</v></c></row></sheetData>
            """, sharedStrings: [])
        XCTAssertTrue(text.contains("| 5 | 7 |"), text)
        XCTAssertTrue(text.contains("8"), text)
        XCTAssertLessThan(text.count, 200)
    }

    func testAHugeDurationStaysANumber() {
        XCTAssertEqual(DocumentProcessor.spreadsheetDisplayValue("1.5", kind: .duration, date1904: false), "36:00:00")
        XCTAssertTrue(
            DocumentProcessor.spreadsheetDisplayValue("1E300", kind: .duration, date1904: false).lowercased().contains("e+300"))
    }

    func testAHugeListStartIsHeldToALimit() {
        let numbering = """
            <w:abstractNum w:abstractNumId="1"><w:lvl w:ilvl="0"><w:start w:val="-9223372036854775808"/>\
            <w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/></w:lvl></w:abstractNum>\
            <w:num w:numId="1"><w:abstractNumId w:val="1"/></w:num>
            """
        let paragraph = """
            <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>Check the oil</w:t></w:r></w:p>
            """
        let text = DocumentProcessor().extractTextFromWordXML(
            paragraph, styles: DocumentProcessor.wordParagraphStyles(stylesXML: nil, numberingXML: numbering))
        XCTAssertTrue(text.contains("Check the oil"), text)
        XCTAssertEqual(DocumentProcessor.wordListNumber(28, format: "lowerLetter"), "bb")
        XCTAssertEqual(DocumentProcessor.wordListNumber(9_000_000, format: "lowerLetter"), "9000000")
    }

    // MARK: - Word tables

    /// A cell that spans two columns moved every value after it one column to the left.
    func testAWordTableWithMergedCellsKeepsItsColumns() {
        func cell(_ text: String, span: Int = 1) -> String {
            "<w:tc><w:tcPr>\(span > 1 ? "<w:gridSpan w:val=\"\(span)\"/>" : "")</w:tcPr><w:p><w:r><w:t>\(text)</w:t></w:r></w:p></w:tc>"
        }
        let text = DocumentProcessor().extractTextFromWordXML(
            """
            <w:body><w:tbl><w:tr>\(cell("Prices 2026", span: 3))</w:tr>\
            <w:tr>\(cell("Item"))\(cell("Size"))\(cell("Price"))</w:tr>\
            <w:tr>\(cell("Pump", span: 2))\(cell("40 euros"))</w:tr>\
            <w:tr><w:trPr><w:gridBefore w:val="2"/></w:trPr>\(cell("9 euros"))</w:tr></w:tbl></w:body>
            """)
        for line in ["Prices 2026", "| Item | Size | Price |", "| Pump |  | 40 euros |", "|  |  | 9 euros |"] {
            XCTAssertTrue(text.contains(line), "\(line) is missing from \(text)")
        }
        XCTAssertFalse(text.contains("| Prices 2026"), text)
    }
}
