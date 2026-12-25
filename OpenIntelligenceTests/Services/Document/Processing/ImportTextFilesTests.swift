//
//  ImportTextFilesTests.swift
//  OpenIntelligenceTests
//
//  Reading Office, XML and image files whole: slides in the order they are shown, a workbook that prefixes its tags, a
//  large XML file's words, attributes and errors, and every page of a scanned TIFF (2026-12-24).
//

import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import OpenIntelligence

@MainActor
final class ImportTextFilesTests: XCTestCase {

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("import-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Presentations

    private let slideType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide"
    private let notesType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide"

    func testSlidesAreReadInTheOrderTheyAreShown() {
        let presentation = """
            <p:presentation xmlns:r="r"><p:sldIdLst><p:sldId id="257" r:id="rId3"/><p:sldId id="256" r:id="rId2"/>\
            </p:sldIdLst></p:presentation>
            """
        let relationships = """
            <Relationships><Relationship Id="rId1" Type="x/slideMaster" Target="slideMasters/slideMaster1.xml"/>\
            <Relationship Id="rId2" Type="\(slideType)" Target="slides/slide1.xml"/>\
            <Relationship Id="rId3" Type="\(slideType)" Target="/ppt/slides/slide4.xml"/></Relationships>
            """
        XCTAssertEqual(
            DocumentProcessor.presentationSlides(presentationXML: presentation, relationshipsXML: relationships),
            ["ppt/slides/slide4.xml", "ppt/slides/slide1.xml"])
    }

    func testASlidesNotesAreTheOnesItNames() {
        let named = """
            <Relationships><Relationship Id="rId2" Type="\(notesType)" Target="../notesSlides/notesSlide1.xml"/></Relationships>
            """
        XCTAssertEqual(
            DocumentProcessor.notesPath(slideFile: "slide4.xml", slideRelationshipsXML: named),
            "ppt/notesSlides/notesSlide1.xml")
        XCTAssertNil(DocumentProcessor.notesPath(slideFile: "slide4.xml", slideRelationshipsXML: "<Relationships/>"))
        XCTAssertEqual(
            DocumentProcessor.notesPath(slideFile: "slide4.xml", slideRelationshipsXML: nil),
            "ppt/notesSlides/notesSlide4.xml")
    }

    func testAMovedSlideIsReadInItsPlaceWithItsOwnNotes() async throws {
        func slide(_ text: String) -> String {
            "<p:sld><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>\(text)</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>"
        }
        func relationship(toNotes number: Int) -> String {
            """
            <Relationships><Relationship Id="rId1" Type="\(notesType)" Target="../notesSlides/notesSlide\(number).xml"/></Relationships>
            """
        }
        let url = folder.appendingPathComponent("moved.pptx")
        try StoredZipWriter.write(
            entries: [
                .init(
                    path: "ppt/presentation.xml",
                    contents: """
                        <p:presentation><p:sldIdLst><p:sldId id="257" r:id="rId3"/><p:sldId id="256" r:id="rId2"/></p:sldIdLst></p:presentation>
                        """),
                .init(
                    path: "ppt/_rels/presentation.xml.rels",
                    contents: """
                        <Relationships><Relationship Id="rId2" Type="\(slideType)" Target="slides/slide1.xml"/>\
                        <Relationship Id="rId3" Type="\(slideType)" Target="slides/slide2.xml"/></Relationships>
                        """),
                .init(path: "ppt/slides/slide1.xml", contents: slide("Budget for the year")),
                .init(path: "ppt/slides/slide2.xml", contents: slide("Welcome and agenda")),
                .init(path: "ppt/slides/_rels/slide1.xml.rels", contents: relationship(toNotes: 2)),
                .init(path: "ppt/slides/_rels/slide2.xml.rels", contents: relationship(toNotes: 1)),
                .init(path: "ppt/notesSlides/notesSlide1.xml", contents: slide("Thank everyone for coming")),
                .init(path: "ppt/notesSlides/notesSlide2.xml", contents: slide("Mention the travel savings")),
            ],
            to: url)
        let text = try await DocumentProcessor().extractTextFromOfficeDocument(url: url, type: .powerpoint)
        let order = ["Welcome and agenda", "Thank everyone for coming", "Budget for the year", "Mention the travel savings"]
        let places = order.compactMap { text.range(of: $0)?.lowerBound }
        XCTAssertEqual(places.count, order.count, text)
        XCTAssertEqual(places, places.sorted(), text)
    }

    // MARK: - Workbooks

    func testAWorkbookThatPrefixesItsTagsIsRead() {
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let strings = DocumentProcessor.sharedStringsFromExcel(
            #"<x:sst xmlns:x="\#(main)"><x:si><x:t>Item</x:t></x:si><x:si><x:t>Price</x:t></x:si></x:sst>"#)
        XCTAssertEqual(strings, ["Item", "Price"])
        let sheet = """
            <x:worksheet xmlns:x="\(main)"><x:sheetData>\
            <x:row r="1"><x:c r="A1" t="s"><x:v>0</x:v></x:c><x:c r="B1" t="s"><x:v>1</x:v></x:c></x:row>\
            <x:row r="2"><x:c r="A2" t="inlineStr"><x:is><x:t>Filter</x:t></x:is></x:c><x:c r="B2"><x:v>12</x:v></x:c></x:row>\
            </x:sheetData></x:worksheet>
            """
        let text = DocumentProcessor().extractTextFromExcelSheet(sheet, sharedStrings: strings)
        XCTAssertTrue(text.contains("| Item | Price |"), text)
        XCTAssertTrue(text.contains("| Filter | 12 |"), text)
    }

    // MARK: - Large XML

    private func passages(ofXML xml: String) throws -> String {
        let url = folder.appendingPathComponent("\(UUID().uuidString).xml")
        try Data(xml.utf8).write(to: url)
        return try StreamingXMLProcessor().processLargeXML(at: url).map { $0.text }.joined(separator: "\n")
    }

    func testAWordWithAnAccentOrAnAmpersandStaysOneWord() throws {
        let text = try passages(
            ofXML: "<notes><note>The café at AT&amp;T said naïve things about the résumé.</note></notes>")
        XCTAssertTrue(text.contains("The café at AT&T said naïve things about the résumé."), text)
    }

    func testValuesHeldInAttributesAreKept() throws {
        let text = try passages(
            ofXML: #"<parts><part number="4471-B" torque="35 Nm"/><part number="4472-A" torque="14 Nm">Rear</part></parts>"#)
        for value in ["4471-B", "35 Nm", "4472-A", "14 Nm", "Rear"] {
            XCTAssertTrue(text.contains(value), "\(value) is missing from \(text)")
        }
    }

    func testAFileWithNoMajorElementsStillGivesSeveralPassages() throws {
        let orders = (1...400).map { "<Order><Buyer>Customer number \($0)</Buyer><Total>\($0) euros</Total></Order>" }
        let url = folder.appendingPathComponent("orders.xml")
        try Data("<Orders>\(orders.joined())</Orders>".utf8).write(to: url)
        let chunks = try StreamingXMLProcessor().processLargeXML(at: url)
        XCTAssertGreaterThan(chunks.count, 5)
        XCTAssertLessThan(chunks.map { $0.text.count }.max() ?? 0, 4_000)
        XCTAssertTrue(chunks.last?.text.contains("Customer number 400") == true)
    }

    func testAFileCutShortIsRefusedNotStoredInPart() throws {
        let entries = (1...300).map { "<entry>Entry \($0) says that the pump was checked and found in order.</entry>" }
        let url = folder.appendingPathComponent("cut.xml")
        try Data("<log>\(entries.joined())<entry>The last one".utf8).write(to: url)
        XCTAssertThrowsError(try StreamingXMLProcessor().processLargeXML(at: url)) { error in
            guard case DocumentProcessingError.corruptedFile = error else { return XCTFail("\(error)") }
        }
    }

    // MARK: - Images with several pages

    private func tiff(sizes: [CGSize]) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).tiff")
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, sizes.count, nil))
        for size in sizes {
            let context = try XCTUnwrap(
                CGContext(
                    data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testEveryPageOfAScannedTIFFIsFound() throws {
        let page = CGSize(width: 850, height: 1_100)
        let url = try tiff(sizes: [page, CGSize(width: 120, height: 160), page, page])
        XCTAssertEqual(DocumentProcessor.furtherTIFFPages(of: url), [2, 3], "the small one is a preview")
        XCTAssertEqual(DocumentProcessor.tiffPage(3, of: url)?.extent.size, page)
        XCTAssertNil(DocumentProcessor.tiffPage(4, of: url))
        XCTAssertEqual(DocumentProcessor.furtherTIFFPages(of: try tiff(sizes: [page])), [])
    }

    /// A photo's words are read twice, once as a page and once as a picture, and both readings used to be stored.
    func testAPhotosWordsAreStoredOnce() {
        let analysis = StandaloneImageAnalysis(
            classifications: [], contentType: .photograph, extractedText: "Total due: $42.10\nPay by 1 May",
            aiDescription: nil, classificationDescription: nil,
            structuredText: "Image Type: photograph\nText:\nTotal due: $42.10\nPay by 1 May\n",
            textBlock: "Text:\nTotal due: $42.10\nPay by 1 May")
        XCTAssertEqual(analysis.text(besides: "Invoice\ntotal due $42.10\npay by 1 May"), "Image Type: photograph")
        let partly = analysis.text(besides: "Total due: $42.10")
        XCTAssertTrue(partly.contains("Pay by 1 May"), partly)
        XCTAssertFalse(partly.contains("42.10"), partly)
        XCTAssertEqual(analysis.text(besides: "").components(separatedBy: "Total due").count, 2)
    }
}
