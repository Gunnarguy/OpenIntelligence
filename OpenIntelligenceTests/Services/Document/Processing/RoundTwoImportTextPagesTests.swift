//
//  RoundTwoImportTextPagesTests.swift
//  OpenIntelligenceTests
//
//  What a page must not lose between being read and becoming passages: a number in a form's box, a long title, the words
//  in a figure, a formula's letter, and the page a passage came from (second round, 2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoImportTextPagesTests: XCTestCase {

    private func element(_ text: String, _ type: String = "paragraph", page: Int = 1)
        -> DocumentProcessor.StructuredElementWrapper
    {
        .init(text: text, elementType: type, pageNumber: page, isAtomicChunk: ["table", "list", "figure"].contains(type))
    }

    private func passages(of elements: [DocumentProcessor.StructuredElementWrapper]) -> [DocumentProcessor.ProcessedChunk] {
        DocumentProcessor().createStructureAwareChunks(
            elements: elements, fullText: "", config: SemanticChunker.ChunkingConfig(), documentId: UUID(),
            pageInfo: DocumentProcessor.PageInfo(totalPages: 2, ocrPagesUsed: 0, pageNumbers: []),
            filename: "note.pdf", documentCategory: .general)
    }

    // MARK: - Numbers that stand alone

    /// A number is a page number by its place on the page, not by how few lines the page has.
    func testANumberInThePagesBodyIsToldFromAPageNumber() {
        let body = CGRect(x: 0.4, y: 0.5, width: 0.05, height: 0.02)
        let elements: [StructuredElement] = [
            .title(text: "Delivery note", pageNumber: 1), .paragraph(text: "350", pageNumber: 1),
            .paragraph(text: "4,821.50", pageNumber: 1), .paragraph(text: "Pallet 4", pageNumber: 1),
            .paragraph(text: "12", pageNumber: 1), .paragraph(text: "7", pageNumber: 1), .paragraph(text: "9", pageNumber: 1),
        ]
        let boxes: [CGRect?] = [
            CGRect(x: 0.1, y: 0.93, width: 0.4, height: 0.02), body, body, body,
            CGRect(x: 0.48, y: 0.05, width: 0.04, height: 0.015), CGRect(x: 0.9, y: 0.95, width: 0.02, height: 0.015), nil,
        ]
        XCTAssertEqual(StructuredDocumentParser.bodyNumbers(elements: elements, boxes: boxes), [1, 2])
        XCTAssertEqual(StructuredDocumentParser.bodyNumbers(elements: elements, boxes: []), [])
    }

    /// The parser's step had taken the page numbers out, and the next step looked for them again among what was left.
    func testANumberKeptByTheFirstStepIsKeptByTheSecond() {
        var number = element("350")
        XCTAssertEqual(DocumentProcessor.pageEdgeLines(of: [element("Delivery note", "title"), number])[1].tail, 2)
        number.edgesCleaned = true
        let elements = [element("Delivery note", "title"), number]
        let edges = DocumentProcessor.pageEdgeLines(of: elements)[1]
        XCTAssertEqual(edges.head, 0)
        XCTAssertEqual(edges.tail, 0)
        XCTAssertTrue(passages(of: elements).contains { $0.text.contains("350") })
    }

    /// A table or a list under a number stands between it and the bottom of the page.
    func testTablesAndListsCountTowardAPagesEdge() {
        let table = element("Item Count\nBolts 40\nNuts 38\nWashers 12", "table")
        let list = element("Cloth\nWarm water\nSoap", "list")
        let edges = DocumentProcessor.pageEdgeLines(of: [table, element("350"), list])
        XCTAssertEqual(edges[1].head, 0)
        XCTAssertEqual(edges[1].tail, 0)
        let below = DocumentProcessor.pageEdgeLines(of: [table, element("12")])
        XCTAssertEqual(below[1].tail, 2, "nothing is under it, so it can be a page number")
    }

    // MARK: - Saved pages

    func testAPageSavedBeforeThisVersionStillOpens() throws {
        var number = element("350")
        number.edgesCleaned = true
        let saved = try JSONEncoder().encode(DocumentProcessor.CodableStructuredElement(number))
        XCTAssertTrue(
            try JSONDecoder().decode(DocumentProcessor.CodableStructuredElement.self, from: saved).toWrapper().edgesCleaned)

        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertNotNil(fields.removeValue(forKey: "edgesCleaned"))
        let older = try JSONDecoder().decode(
            DocumentProcessor.CodableStructuredElement.self, from: JSONSerialization.data(withJSONObject: fields)
        ).toWrapper()
        XCTAssertEqual(older.text, "350")
        XCTAssertFalse(older.edgesCleaned)
    }

    /// An empty page that was saved stayed empty when the import went on.
    func testAPageThatCameBackEmptyIsNotSaved() {
        XCTAssertFalse(DocumentProcessor.isWorthSaving(elements: [], pageText: " \n"))
        XCTAssertTrue(DocumentProcessor.isWorthSaving(elements: [], pageText: "350"))
        XCTAssertTrue(DocumentProcessor.isWorthSaving(elements: [element("A pump", "figure")], pageText: ""))
    }

    // MARK: - Long titles

    func testATitleTooLongToNameASectionIsKeptAsText() {
        let processor = DocumentProcessor()
        let title = "Effects of a daily walk on the sleep of adults who work at night in hospitals"
        let page = "\(title)\n\nWe asked forty adults to walk for an hour every day."
        XCTAssertEqual(processor.longPageTitleText(title, paragraphs: [], pageText: page), title)
        XCTAssertNil(processor.longPageTitleText(title, paragraphs: [page], pageText: page), "a paragraph has it already")
        XCTAssertNil(processor.longPageTitleText("Sleep of night workers", paragraphs: [], pageText: page), "names a section")
        XCTAssertNil(
            processor.longPageTitleText(title, paragraphs: [], pageText: "Invoice for two pumps and a filter"),
            "the page doesn't print it")
    }

    // MARK: - Figures

    func testWordsReadInAFigureReachAPassage() {
        let chunks = passages(of: [
            element("Inlet valve, 35 bar, closed when idle", "figure"),
            element("[Visual Content on Page 1]\nFigure 2. The pump", "figure"),
        ])
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first?.text.contains("35 bar"), true)
        XCTAssertEqual(chunks.first?.metadata.pageNumber, 1)
    }

    // MARK: - Letters and zeros

    func testAnOInAFormulaStaysALetter() {
        let parser = StructuredDocumentParser.shared
        for text in ["H2O2 was added", "C6H12O6 per litre", "Lot A4O5"] {
            XCTAssertEqual(parser.cleanOCRText(text), text)
        }
        XCTAssertEqual(parser.cleanOCRText("4O5 units"), "405 units")
        XCTAssertEqual(parser.cleanOCRText("Fe2O3 at 1O5 degrees"), "Fe2O3 at 105 degrees")
    }

    // MARK: - The page a passage came from

    func testPagesAreFoundInTheTextThatIsCutIntoPassages() throws {
        let pages: [(pageNumber: Int, content: String)] = [(31, "Same words."), (33, "Same words."), (34, "The last page.")]
        let text = pages.map { $0.content }.joined(separator: "\n\n")
        let ranges = DocumentProcessor.pageRanges(of: pages, in: text)
        XCTAssertEqual(ranges.keys.sorted(), [31, 33, 34])
        XCTAssertEqual(try XCTUnwrap(ranges[31]).lowerBound, text.startIndex)
        XCTAssertGreaterThan(try XCTUnwrap(ranges[33]).lowerBound, try XCTUnwrap(ranges[31]).upperBound)
        XCTAssertEqual(text[try XCTUnwrap(ranges[34])], "The last page.")
    }
}
