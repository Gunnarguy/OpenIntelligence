//
//  RoundTwoImportTextReviewTests.swift
//  OpenIntelligenceTests
//
//  What the review of the second round found: a file with everything in its attributes, a page number beside a list, an
//  empty saved page, a rebuild that reads nothing, a figure without words and a table read badly (2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoImportTextReviewTests: XCTestCase {

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("round-two-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func element(_ text: String, _ type: String = "paragraph", wholePage: Bool = false)
        -> DocumentProcessor.StructuredElementWrapper
    {
        var element = DocumentProcessor.StructuredElementWrapper(
            text: text, elementType: type, pageNumber: 1, isAtomicChunk: type != "paragraph")
        element.isWholePage = wholePage
        return element
    }

    // MARK: - XML over the limit

    /// A map export: one sentence of text, and the rest in attributes. It was imported as that one sentence.
    func testAFileWithItsContentInAttributesIsRefusedNotReducedToItsText() throws {
        let nodes = (1...400).map { "<node ref=\"\($0)\" lat=\"51.50\($0)\" lon=\"-0.12\($0)\" street=\"Station Road\"/>" }
        let url = folder.appendingPathComponent("map.xml")
        try Data("<map><remark>Surveyed on foot in the spring.</remark>\(nodes.joined())</map>".utf8).write(to: url)
        XCTAssertGreaterThan(try StreamingXMLProcessor.chunks(ofXMLAt: url).count, 5)
        XCTAssertThrowsError(try StreamingXMLProcessor.chunks(ofXMLAt: url, maxOutputChunks: 5)) { error in
            guard case DocumentProcessingError.tooManyPassages(let limit) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(limit, 5)
        }
    }

    /// A file kept without its attribute values says so, once, and only then.
    func testAFileReadWithoutItsAttributesSaysSo() throws {
        let reason = String(repeating: "warehouse shelf bin pallet carton ", count: 8)
        let rows = (1...60).map { "<entry reason=\"\(reason)\">Entry \($0) was checked and found in order.</entry>" }
        let url = folder.appendingPathComponent("log.xml")
        try Data("<log>\(rows.joined())</log>".utf8).write(to: url)

        let note = StreamingXMLProcessor.attributesLeftOutNote(limit: 10)
        let textOnly = try StreamingXMLProcessor.chunks(ofXMLAt: url, maxOutputChunks: 10)
        XCTAssertEqual(textOnly.last?.text, note)
        XCTAssertEqual(textOnly.filter { $0.text == note }.count, 1)
        XCTAssertEqual(textOnly.map { $0.index }, Array(0..<textOnly.count))
        XCTAssertFalse(try StreamingXMLProcessor.chunks(ofXMLAt: url).contains { $0.text.contains("left out") })
    }

    // MARK: - Page numbers

    /// The layout text is the whole page, its lists too. With a list stored beside it, its last line was not the page's.
    func testAWholePagesTextKeepsItsEdgesBesideAList() throws {
        let page = element(
            "Cleaning the kettle\nWipe the case with a damp cloth every week.\nLet it dry before you use it again.\n12",
            wholePage: true)
        let list = element("Warm water\nSoft cloth\nMild soap", "list")
        for elements in [[page, list], [list, page]] {
            let edges = try XCTUnwrap(
                zip(elements, DocumentProcessor.pageEdgeLines(of: elements)).first { $0.0.isWholePage }?.1)
            XCTAssertEqual(edges.head, 2)
            XCTAssertEqual(edges.tail, 2)
            let chunks = DocumentProcessor().createStructureAwareChunks(
                elements: elements, fullText: "", config: SemanticChunker.ChunkingConfig(), documentId: UUID(),
                pageInfo: DocumentProcessor.PageInfo(totalPages: 1, ocrPagesUsed: 0, pageNumbers: []),
                filename: "kettle.pdf", documentCategory: .general)
            XCTAssertTrue(chunks.contains { $0.text.contains("damp cloth") })
            XCTAssertFalse(chunks.contains { $0.text.contains("12") })
        }
        // Read back from a saved page, it is still the whole page.
        let saved = try JSONEncoder().encode(DocumentProcessor.CodableStructuredElement(page))
        XCTAssertTrue(
            try JSONDecoder().decode(DocumentProcessor.CodableStructuredElement.self, from: saved).toWrapper().isWholePage)
    }

    // MARK: - Saved pages

    /// Through 5.9 a page that failed was saved empty, and the import that went on loaded it and never read the page.
    func testAnEmptySavedPageIsReadAgain() throws {
        func save(_ text: String, _ elements: [DocumentProcessor.StructuredElementWrapper], as name: String) throws -> URL {
            let page = DocumentProcessor.IngestionCheckpointPage(
                pageIndex: 3, elements: elements.map { DocumentProcessor.CodableStructuredElement($0) }, pageText: text,
                hasStructure: false, usedOCR: false, tablesFound: 0, listsFound: 0, headersFound: 0)
            let url = folder.appendingPathComponent(name)
            try JSONEncoder().encode(page).write(to: url)
            return url
        }
        let empty = try save("", [], as: "page_3.json")
        XCTAssertNil(DocumentProcessor.savedPage(at: empty))
        XCTAssertFalse(DocumentProcessor.hasSavedPage(at: empty))

        let short = try save("350", [element("350")], as: "page_4.json")
        XCTAssertEqual(DocumentProcessor.savedPage(at: short)?.pageText, "350")
        XCTAssertTrue(DocumentProcessor.hasSavedPage(at: short))

        let long = try save(String(repeating: "A line of the manual. ", count: 100), [], as: "page_5.json")
        XCTAssertNotNil(DocumentProcessor.savedPage(at: long))
        XCTAssertTrue(DocumentProcessor.hasSavedPage(at: long))
        XCTAssertFalse(DocumentProcessor.hasSavedPage(at: folder.appendingPathComponent("page_6.json")))
    }

    // MARK: - Rebuilds

    /// Only a document that had words before its rebuild fails when nothing can be read in it now.
    func testWhetherAListedDocumentHadWords() {
        func listed(words: Int?, passages: Int) -> Document {
            let details = words.map {
                ProcessingMetadata(
                    fileSizeMB: 1, totalCharacters: $0 * 6, totalWords: $0, extractionTimeSeconds: 0,
                    chunkingTimeSeconds: 0, embeddingTimeSeconds: 0, totalProcessingTimeSeconds: 0, pagesProcessed: 1,
                    ocrPagesCount: nil, chunkStats: ChunkStatistics(averageChars: 0, minChars: 0, maxChars: 0))
            }
            return Document(
                filename: "scan.pdf", fileURL: folder.appendingPathComponent("scan.pdf"), contentType: .pdf,
                totalChunks: passages, processingMetadata: details)
        }
        XCTAssertTrue(DocumentProcessor.hadReadableText(listed(words: 240, passages: 1)))
        XCTAssertTrue(DocumentProcessor.hadReadableText(listed(words: nil, passages: 12)))
        XCTAssertFalse(DocumentProcessor.hadReadableText(listed(words: 0, passages: 1)), "listed with one empty passage")
        XCTAssertFalse(DocumentProcessor.hadReadableText(listed(words: nil, passages: 0)))
        XCTAssertFalse(DocumentProcessor.hadReadableText(nil))
    }

    // MARK: - Figures

    private func rescue(caption: String?, words: String?) -> RegionRescueResult {
        let figure = ExtractedFigure(
            pageNumber: 1, boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.4), caption: caption,
            classification: "figure", description: words)
        return RegionRescueResult(
            pageNumber: 1, detectedRegions: [],
            content: StructuredDocumentContent(
                textBlocks: [], tables: [], figures: [figure], lists: [],
                metadata: DocumentStructureMetadata(
                    totalPages: 1, textBlockCount: 0, tableCount: 0, figureCount: 1, listCount: 0, estimatedWordCount: 0,
                    primaryLanguage: nil, contentTypes: [])),
            readingOrderText: "", averageConfidence: 0.9, modelUsed: "test", processingTimeMs: 0)
    }

    /// A boxed photo with no words in it became the passage "Figure: figure".
    func testAFigureGivesOnlyTheWordsThePagePrints() throws {
        let processor = DocumentProcessor()
        XCTAssertNil(processor.regionRescuePayload(from: rescue(caption: nil, words: nil), pageNumber: 1))
        let payload = try XCTUnwrap(
            processor.regionRescuePayload(from: rescue(caption: "The inlet valve", words: "35 bar"), pageNumber: 1))
        XCTAssertEqual(payload.elements.map { $0.text }, ["The inlet valve\n35 bar"])
        XCTAssertEqual(payload.figureCount, 1)
    }

    // MARK: - Tables

    /// Two crops were read as tables, neither of them this one, and its numbers went with it.
    func testATableReadBadlyStaysWhenNoCropHoldsItsWords() {
        func rescued(_ rows: [[String]]) -> DocumentProcessor.StructuredElementWrapper {
            let data = TableData(pageNumber: 1, rows: rows, headerRow: nil, caption: nil, detectedEntities: [])
            return .init(
                text: data.textRepresentation, elementType: "table", pageNumber: 1, isAtomicChunk: true, tableData: data)
        }
        let payload = DocumentProcessor.RegionCropRescuePayload(
            elements: [
                rescued([["Dose", "Interval"], ["10 mg", "8 hours"], ["20 mg", "12 hours"]]),
                rescued([["Dose", "Interval"], ["40 mg", "24 hours"], ["80 mg", "48 hours"]]),
            ], pageText: "", tableCount: 2, listCount: 0, figureCount: 0)
        let result = DocumentProcessor().preferredElementsWithRegionCropRescue(
            existingElements: [element("Bolt 35 Nm", "table"), element("Dose 10 mg", "table")], rescuePayload: payload,
            existingPageText: "Readings", pageNumber: 1)
        XCTAssertTrue(result.didPromote)
        XCTAssertTrue(result.elements.contains { $0.text == "Bolt 35 Nm" })
        XCTAssertFalse(result.elements.contains { $0.text == "Dose 10 mg" }, "the crops hold it")
        XCTAssertEqual(result.elements.filter { $0.elementType == "table" }.count, 3)
    }
}
