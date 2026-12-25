//
//  ImportTextReviewTests.swift
//  OpenIntelligenceTests
//
//  What a second reading, a cut or a length limit must not lose: a page's weakly read tables, the name and the last
//  value of a section in a large XML file, and a number of one to three digits (2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ImportTextReviewTests: XCTestCase {

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("import-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Tables read a second time

    private func table(_ rows: [[String]]) -> DocumentProcessor.StructuredElementWrapper {
        let data = TableData(pageNumber: 1, rows: rows, headerRow: nil, caption: nil, detectedEntities: [])
        return .init(
            text: data.textRepresentation, elementType: "table", pageNumber: 1, isAtomicChunk: true, tableData: data)
    }

    private func tables(
        after rescued: [DocumentProcessor.StructuredElementWrapper],
        replacing existing: [DocumentProcessor.StructuredElementWrapper]
    ) -> [[[String]]] {
        let payload = DocumentProcessor.RegionCropRescuePayload(
            elements: rescued, pageText: "", tableCount: rescued.count, listCount: 0, figureCount: 0)
        return DocumentProcessor().preferredElementsWithRegionCropRescue(
            existingElements: existing, rescuePayload: payload, existingPageText: "Readings", pageNumber: 1
        ).elements.compactMap { $0.tableData?.rows }
    }

    /// One good reading took the place of every weakly read table on the page.
    func testWeaklyReadTablesStayWhenTheSecondReadingFindsFewer() throws {
        let weak = [table([["#"], ["~"]]), table([["+"], ["="]]), table([["%"], ["*"]])]
        for element in weak {
            XCTAssertLessThan(DocumentProcessor().tableQualityScore(try XCTUnwrap(element.tableData)), 0.42)
        }
        let good = table([["Dose", "Interval"], ["10 mg", "8 hours"], ["20 mg", "12 hours"]])
        let other = table([["Part", "Torque"], ["Bolt", "35 Nm"], ["Nut", "14 Nm"]])
        let third = table([["Room", "Area"], ["Kitchen", "12 m"], ["Bath", "6 m"]])
        let existingRows = weak.compactMap { $0.tableData?.rows }
        XCTAssertEqual(tables(after: [good], replacing: weak), existingRows)
        XCTAssertEqual(tables(after: [good, other], replacing: weak), existingRows)

        let better = [good, other, third]
        XCTAssertEqual(tables(after: better, replacing: weak), better.compactMap { $0.tableData?.rows })
        XCTAssertEqual(tables(after: [good], replacing: []), [good].compactMap { $0.tableData?.rows })
    }

    // MARK: - Large XML

    private func passages(ofXML xml: String) throws -> [StreamingXMLProcessor.StreamingXMLChunk] {
        let url = folder.appendingPathComponent("\(UUID().uuidString).xml")
        try Data(xml.utf8).write(to: url)
        return try StreamingXMLProcessor().processLargeXML(at: url)
    }

    /// Only the first passage of a section cut inside it had the section's name, and its last lines went to the next.
    func testEveryPassageOfALongSectionKeepsItsName() throws {
        func section(_ title: String, _ line: String) -> String {
            let paragraphs = (1...100).map { "<para>\(line), step \($0) of the procedure in this part.</para>" }
            return "<section title=\"\(title)\">\(paragraphs.joined())</section>"
        }
        let chunks = try passages(
            ofXML: "<manual>\(section("Safety", "Keep both hands away from the blade"))"
                + "\(section("Storage", "Put the machine on a dry shelf"))</manual>")
        let safety = chunks.filter { $0.text.contains("blade") }
        let storage = chunks.filter { $0.text.contains("shelf") }
        XCTAssertGreaterThan(safety.count, 2)
        XCTAssertGreaterThan(storage.count, 2)
        XCTAssertEqual(safety.count + storage.count, chunks.count, "a passage holds both sections")
        for chunk in safety { XCTAssertEqual(chunk.section, "Safety") }
        for chunk in storage { XCTAssertEqual(chunk.section, "Storage") }
    }

    func testTheLastShortValueOfAFileIsKept() throws {
        let note = String(repeating: "The order was packed and checked. ", count: 60)
        let notes = String(repeating: "<Note>\(note)</Note>", count: 3)
        let chunks = try passages(ofXML: "<Order>\(notes)<Total>400 euros</Total></Order>")
        XCTAssertEqual(chunks.count, 3)
        XCTAssertEqual(chunks.last?.text.hasSuffix("400 euros"), true)
        XCTAssertEqual(chunks.map { $0.index }, [0, 1, 2])

        let alone = try passages(ofXML: "<Order><Total>400 euros</Total></Order>")
        XCTAssertEqual(alone.map { $0.text }, ["400 euros"])
    }

    // MARK: - Short numbers

    func testAShortNumberIsKeptAndAShortScrapIsNot() {
        for text in ["350", "35", "7", "4821", "None"] {
            XCTAssertTrue(StructuredDocumentParser.isWorthKeeping(recovered: text), text)
        }
        for text in ["#n=", "|", "abc", ""] {
            XCTAssertFalse(StructuredDocumentParser.isWorthKeeping(recovered: text), text)
        }
        let processor = DocumentProcessor()
        XCTAssertEqual(processor.sanitizeStructuredNarrativeText("35", edgeLines: (head: 0, tail: 0)), "35")
        XCTAssertNil(processor.sanitizeStructuredNarrativeText("ab", edgeLines: (head: 0, tail: 0)))
        XCTAssertNil(
            processor.sanitizeStructuredNarrativeText("12", edgeLines: (head: 0, tail: 2)), "a page number, last on its page")
    }

    /// A number in the middle of a page is no body text, so the page's title is not taken for a running header; a page
    /// number under the body still goes.
    func testAShortNumberDoesNotTurnATitleIntoARunningHeader() {
        let title = CGRect(x: 0.1, y: 0.93, width: 0.4, height: 0.02)
        let middle = CGRect(x: 0.4, y: 0.5, width: 0.05, height: 0.02)
        XCTAssertEqual(
            StructuredDocumentParser.marginalia(
                elements: [.title(text: "Delivery note", pageNumber: 1), .paragraph(text: "350", pageNumber: 1)],
                boxes: [title, middle]),
            [])
        XCTAssertEqual(
            StructuredDocumentParser.marginalia(
                elements: [
                    .paragraph(text: "The pump was checked and found in order.", pageNumber: 1),
                    .paragraph(text: "12", pageNumber: 1),
                ],
                boxes: [
                    CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6), CGRect(x: 0.48, y: 0.05, width: 0.04, height: 0.015),
                ]),
            [1])
    }

    func testASentenceIsJoinedAcrossATableAndAShortNumber() {
        let start = StructuredElement.paragraph(
            text: "Exposure led to a significant increase in respect to untreated cells", pageNumber: 1)
        let end = StructuredElement.paragraph(text: "in every group that was measured.", pageNumber: 1)
        let number = StructuredElement.paragraph(text: "12", pageNumber: 1)
        let cells = StructuredElement.table(
            TableData(
                pageNumber: 1, rows: [["Group", "Rate"], ["A", "3"]], headerRow: nil, caption: nil, detectedEntities: []))
        func order(_ elements: [StructuredElement]) -> [Int] {
            StructuredDocumentParser.withFootnotesLastAndSentencesJoined(
                order: Array(elements.indices), elements: elements, boxes: elements.map { _ in nil }, words: [])
        }
        XCTAssertEqual(order([start, cells, end]), [0, 2, 1])
        XCTAssertEqual(order([start, cells, number, end]), [0, 3, 1, 2])
        XCTAssertEqual(order([start, number, cells, end]), [0, 3, 1, 2])
        XCTAssertEqual(order([start, number, end]), [0, 1, 2], "with no table between them nothing moves")
    }
}
