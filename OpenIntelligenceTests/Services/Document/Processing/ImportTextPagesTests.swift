//
//  ImportTextPagesTests.swift
//  OpenIntelligenceTests
//
//  A page is drawn whole whichever way it is turned, a stamp on it is drawn at all, a line belongs to one column, and
//  a passage takes the section and the page numbers of its own page (2026-12-24).
//

import CoreImage
import PDFKit
import XCTest

@testable import OpenIntelligence

@MainActor
final class ImportTextPagesTests: XCTestCase {

    // MARK: - Drawing a page

    private let pageSize = CGSize(width: 200, height: 400)

    /// A page with a black square in each corner, turned by `rotation` degrees.
    private func pageWithCornerMarks(rotation: Int) throws -> PDFPage {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for x in [10, pageSize.width - 40] {
            for y in [10, pageSize.height - 40] {
                context.fill(CGRect(x: x, y: y, width: 30, height: 30))
            }
        }
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        let page = try XCTUnwrap(document.page(at: 0))
        page.rotation = rotation
        return page
    }

    /// How dark the image is around a point given as fractions of its size: 0 is black and 255 is white.
    private func brightness(of image: CIImage, x: CGFloat, y: CGFloat) -> Int {
        let area = CGRect(
            x: image.extent.minX + x * image.extent.width - 2, y: image.extent.minY + y * image.extent.height - 2,
            width: 4, height: 4)
        var pixels = [UInt8](repeating: 0, count: 4 * 4 * 4)
        CIContext(options: [.useSoftwareRenderer: true]).render(
            image, toBitmap: &pixels, rowBytes: 16, bounds: area, format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        return Int(pixels[4 * 5])
    }

    func testATurnedPageIsDrawnWhole() throws {
        for rotation in [0, 90, 180, 270] {
            let page = try pageWithCornerMarks(rotation: rotation)
            let isTurned = rotation % 180 != 0
            let shown = isTurned ? CGSize(width: pageSize.height, height: pageSize.width) : pageSize
            XCTAssertEqual(DocumentProcessor.displaySize(of: page, box: .cropBox), shown)
            let image = try XCTUnwrap(DocumentProcessor().renderPDFPageAsImage(page: page, scale: 2))
            XCTAssertEqual(image.extent.width, shown.width * 2, accuracy: 1)
            XCTAssertEqual(image.extent.height, shown.height * 2, accuracy: 1)
            let (dx, dy) = (25 / shown.width, 25 / shown.height)
            for (x, y) in [(dx, dy), (1 - dx, dy), (dx, 1 - dy), (1 - dx, 1 - dy)] {
                XCTAssertLessThan(brightness(of: image, x: x, y: y), 90, "corner \(x), \(y) at \(rotation) degrees")
            }
            XCTAssertGreaterThan(brightness(of: image, x: 0.5, y: 0.5), 200, "the middle is empty")
        }
    }

    /// The part of a page under a stamp came out white on iPhone and iPad, and nothing came out on the Mac.
    func testAPartOfAPageIsDrawn() throws {
        let page = try pageWithCornerMarks(rotation: 0)
        let topRight = CGRect(x: pageSize.width - 50, y: pageSize.height - 50, width: 50, height: 50)
        let image = try XCTUnwrap(DocumentProcessor().renderPDFRegion(page: page, region: topRight))
        XCTAssertEqual(image.extent.size, CGSize(width: 100, height: 100))
        XCTAssertLessThan(brightness(of: image, x: 0.5, y: 0.5), 90, "the corner's black square")
        XCTAssertGreaterThan(brightness(of: image, x: 0.05, y: 0.05), 200, "and the paper beside it")
        XCTAssertNil(
            DocumentProcessor().renderPDFRegion(page: page, region: CGRect(x: 900, y: 900, width: 10, height: 10)))
    }

    // MARK: - Columns

    /// A line that starts a little to the left of its column was put in both columns or in neither.
    func testALineBelongsToExactlyOneColumn() {
        let starts: [CGFloat] = [0.1, 0.5]
        let expected: [(CGFloat, Int)] = [(0.03, 0), (0.1, 0), (0.3, 0), (0.47, 0), (0.485, 1), (0.5, 1), (0.9, 1)]
        for (leftEdge, column) in expected {
            XCTAssertEqual(
                LayoutAwareExtractor.columnIndex(leftEdge: leftEdge, columnStarts: starts), column, "\(leftEdge)")
        }
    }

    // MARK: - Page numbers and sections

    private func element(_ text: String, _ type: String = "paragraph", page: Int)
        -> DocumentProcessor.StructuredElementWrapper
    {
        .init(text: text, elementType: type, pageNumber: page, isAtomicChunk: false)
    }

    func testOnlyAPagesFirstAndLastParagraphsAreAtItsEdge() {
        let elements = [
            element("Readings", "title", page: 1), element("First line\nSecond line\nThird line", page: 1),
            element("4821", page: 1), element("One\nTwo\nThree", page: 1), element("7", page: 2),
        ]
        let edges = DocumentProcessor.pageEdgeLines(of: elements)
        XCTAssertEqual(edges.map { $0.head }, [2, 2, 0, 0, 2])
        XCTAssertEqual(edges.map { $0.tail }, [0, 0, 0, 2, 2])
    }

    private func passages(of elements: [DocumentProcessor.StructuredElementWrapper]) -> [DocumentProcessor.ProcessedChunk] {
        DocumentProcessor().createStructureAwareChunks(
            elements: elements, fullText: "", config: SemanticChunker.ChunkingConfig(), documentId: UUID(),
            pageInfo: DocumentProcessor.PageInfo(totalPages: 3, ocrPagesUsed: 0, pageNumbers: []),
            filename: "handbook.pdf", documentCategory: .general)
    }

    /// The text after a table or a list is a passage of its own. Its heading stands before the table, and through 5.9
    /// such a passage was stored with no section at all.
    func testTextAfterAListKeepsTheSectionItIsIn() {
        let cleaning = String(repeating: "Wipe the casing with a damp cloth and let it dry before the next use. ", count: 45)
        let storage = String(repeating: "Keep the unit in a dry room away from direct sunlight and strong magnets. ", count: 45)
        let supplies = DocumentProcessor.StructuredElementWrapper(
            text: "Cloth\nWarm water", elementType: "list", pageNumber: 1, isAtomicChunk: true,
            listItems: ["Cloth", "Warm water"])
        let chunks = passages(of: [
            element("Cleaning", "title", page: 1), supplies, element(cleaning, page: 1),
            element("Storage", "title", page: 2), element(storage, page: 2),
        ])
        let onlyCleaning = chunks.filter { $0.text.contains("damp cloth") && !$0.text.contains("dry room") }
        let onlyStorage = chunks.filter { $0.text.contains("dry room") && !$0.text.contains("damp cloth") }
        XCTAssertFalse(onlyCleaning.isEmpty)
        XCTAssertFalse(onlyStorage.isEmpty)
        for chunk in onlyCleaning { XCTAssertEqual(chunk.metadata.sectionTitle, "Cleaning") }
        for chunk in onlyStorage { XCTAssertEqual(chunk.metadata.sectionTitle, "Storage") }
    }

    /// Pictures are read after every page, so they come last. Each took the section of the document's last page.
    func testAPictureTakesTheSectionOfItsOwnPage() {
        let picture = AnalyzedImage(
            imageId: UUID(), pageNumber: 1, boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1), classifications: [],
            description: "A pump with its cover off", associatedCaption: "Figure 1. The pump", contentType: .diagram,
            extractedText: "Inlet valve", precedingContext: nil, followingContext: nil)
        let chunks = passages(of: [
            element("Cleaning", "title", page: 1),
            element("Wipe the casing with a damp cloth and let it dry before the next use.", page: 1),
            element("Storage", "title", page: 2),
            element("Keep the unit in a dry room away from direct sunlight and strong magnets.", page: 2),
            .init(
                text: "Inlet valve", elementType: "figure", pageNumber: 1, isAtomicChunk: true, imageAnalysis: picture),
        ])
        let figure = chunks.first { $0.metadata.structureType == "figure" }
        XCTAssertEqual(figure?.metadata.pageNumber, 1)
        XCTAssertEqual(figure?.metadata.sectionTitle, "Cleaning")
    }

    // MARK: - An import that stops and carries on

    func testACheckpointKeepsThePagesHeaderAndFooterLines() throws {
        var saved = element("The pump runs at 40 bar.", page: 3)
        saved.marginalLines = ["Service manual", "Page 3 of 20"]
        let data = try JSONEncoder().encode(DocumentProcessor.CodableStructuredElement(saved))
        let restored = try JSONDecoder().decode(DocumentProcessor.CodableStructuredElement.self, from: data).toWrapper()
        XCTAssertEqual(restored.text, saved.text)
        XCTAssertEqual(restored.marginalLines, saved.marginalLines)

        // A checkpoint an earlier version wrote has no such lines, and is still read.
        var earlier = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        earlier.removeValue(forKey: "marginalLines")
        let old = try JSONDecoder().decode(
            DocumentProcessor.CodableStructuredElement.self, from: JSONSerialization.data(withJSONObject: earlier))
        XCTAssertEqual(old.toWrapper().marginalLines, [])
    }

    func testAPDFThatGaveNoWordsHasNothingToRead() {
        let blankPages = "\n" + DocumentProcessor.pageBreakSentinel + "\n \n" + DocumentProcessor.pageBreakSentinel
        XCTAssertTrue(DocumentProcessor.hasNothingToRead(text: blankPages, elements: []))
        XCTAssertFalse(DocumentProcessor.hasNothingToRead(text: blankPages + "\nInvoice", elements: []))
        XCTAssertFalse(DocumentProcessor.hasNothingToRead(text: "", elements: [element("Invoice", page: 1)]))
    }
}
