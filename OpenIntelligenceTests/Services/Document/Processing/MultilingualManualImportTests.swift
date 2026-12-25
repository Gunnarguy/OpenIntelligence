//
//  MultilingualManualImportTests.swift
//  OpenIntelligenceTests
//
//  5.9, 2026-12-03 (`Docs/ai/plans/multilingual-manual-import.md`). A 246-page instructions-for-use manual holding one
//  booklet in about fifteen languages answered "What page is cleaning on?" with the symbols glossary on page 244:
//  the Korean "cleaning" heading on page 240 labelled every later page, the English heading on page 16 was eight
//  U+FFFD in the text layer, bold text was stored doubled ("WWaarrnniinngg::"), and Deep Think's answer read verified
//  over a source-only check that supported none of its claims. These pin each rule. The manual itself is the
//  manufacturer's and is not committed; its lines below are copied as PDFKit gave them.
//

import CoreImage
import NaturalLanguage
import PDFKit
import XCTest
#if canImport(UIKit)
    import UIKit
#endif

@testable import OpenIntelligence

@MainActor
final class MultilingualManualImportTests: XCTestCase {
    private let fffd = "\u{FFFD}"

    // MARK: - Text layer repair

    func testDoubledBoldTextIsCollapsed() {
        XCTAssertEqual(
            TextLayerRepair.repair("1. 2. 3. 4. 5. WWaarrnniinngg:: The hardware must"),
            "1. 2. 3. 4. 5. Warning: The hardware must")
        XCTAssertEqual(
            TextLayerRepair.repair("FFiigguurree 1199.. DDiissaasssseemmbblliinngg tthhee pump"),
            "Figure 19. Disassembling the pump")
        XCTAssertEqual(TextLayerRepair.repair("sshheeaatthh aanndd oouutteerr sshheeaatthh"), "sheath and outer sheath")
        XCTAssertEqual(TextLayerRepair.repair("경경고고비뇨기과 하드웨어는"), "경고 비뇨기과 하드웨어는")
        XCTAssertEqual(TextLayerRepair.repair("224499.."), "249.")
        // Bold printed against the next word with no space; the space comes back except in Chinese and Japanese.
        XCTAssertEqual(
            TextLayerRepair.repair("ausrichten. WWaarrnnhhiinnwweeiissDen sichtbar"), "ausrichten. Warnhinweis Den sichtbar")
        XCTAssertEqual(TextLayerRepair.repair("WWaaaarrsscchhuuwwiinnggzorg"), "Waarschuwing zorg")
        XCTAssertEqual(TextLayerRepair.repair("ΠΠρροοεειιδδοοπποοίίηησσηηΒεβαιωθείτε"), "Προειδοποίηση Βεβαιωθείτε")
        XCTAssertEqual(
            TextLayerRepair.repair("を払ってください。連連続続フフロロ--型型子子宮宮鏡鏡検検査査でで発発生生すする"),
            "を払ってください。連続フロ-型子宮鏡検査で発生する")
    }

    func testRealDoubleLettersAndNumbersAreKept() {
        for line in [
            "the bookkeeper paid 1100 dollars", "Luettelonumero; Partijcode; AA batteries", "高高兴兴 地 走",
            "Mississippi, coffee, 2200 ml, aabbcc", "Warning: 22.. no", "Schifffahrt and Kaffee", "#aabbcc ffeedd",
            "#aabbccdd", "skooppiin käyttöoppaassa", "Contents ........ 12 ------", "11223344 phone", "114433",
        ] {
            XCTAssertEqual(TextLayerRepair.repair(line), line, line)
        }
        // A real number next to bold text is not halved.
        XCTAssertEqual(TextLayerRepair.repair("WWaarrnniinngg 1100 volts"), "Warning 1100 volts")
    }

    func testUnmappedGlyphsAreRemovedAndLettersKept() {
        XCTAssertEqual(TextLayerRepair.repair(String(repeating: fffd, count: 8)), "")
        XCTAssertEqual(TextLayerRepair.repair("세척" + String(repeating: fffd, count: 10)), "세척")
        XCTAssertEqual(TextLayerRepair.repair("a\u{E001}b"), "ab")
        XCTAssertTrue(TextLayerRepair.hasUnmappedRun("8\n" + String(repeating: fffd, count: 8) + "\nWarning"))
        XCTAssertTrue(TextLayerRepair.hasUnmappedRun("\(fffd)\(fffd) \(fffd)"))
        XCTAssertFalse(TextLayerRepair.hasUnmappedRun("a\(fffd)b\(fffd)c"))
        XCTAssertFalse(TextLayerRepair.hasUnmappedRun(nil))
    }

    func testTheGarbageFilterKeepsLettersBesideAnUnmappedRun() {
        let page = "9\n멸균" + String(repeating: fffd, count: 15) + "\n경고\nGreenLight 레이저와 함께 하드웨어를 사용할 때는"
        let filtered = OCRConfiguration.filterGarbageText(page, revertIfTooAggressive: false).cleaned
        XCTAssertTrue(filtered.contains("멸균"), filtered)
        XCTAssertFalse(filtered.contains(fffd), filtered)
    }

    func testNormalizedTextHoldsNoUnmappedOrDoubledText() {
        let normalized = OCRConfiguration.normalizeExtractedText(
            String(repeating: fffd, count: 8) + "\nWWaarrnniinngg:: The hardware must be cleaned")
        XCTAssertFalse(normalized.contains(fffd))
        XCTAssertTrue(normalized.contains("Warning: The hardware must be cleaned"), normalized)
    }

    func testAVisionTitleMatchesAHeadingTheTextLayerCouldNotGive() {
        let processor = DocumentProcessor()
        let pageText =
            "8\n" + String(repeating: fffd, count: 8) + "\nWarning: The hardware must be cleaned and sterilized"
        XCTAssertTrue(processor.titleMatchesTrustedPageText("Cleaning", pageText: pageText))
        // A title far longer than any unmapped run is not matched that way.
        XCTAssertFalse(processor.titleMatchesTrustedPageText("Disposal of electrical equipment", pageText: pageText))
        XCTAssertFalse(processor.titleMatchesTrustedPageText("Sterilization", pageText: "Warning: rinse the parts"))
    }

    // MARK: - Section scope

    func testASectionEndsAtAnEmptyPageAnALanguageChangeAndAnUnreadableHeading() {
        var scope = SectionScope()
        XCTAssertNil(scope.enterPage(16, language: .english))
        scope.open(title: "Cleaning", language: .english)
        XCTAssertNil(scope.enterPage(17, language: .english), "the next page in the same language carries the section")
        XCTAssertEqual(scope.title, "Cleaning")
        XCTAssertNil(scope.enterPage(18, language: nil), "a page whose language cannot be told carries it")
        XCTAssertEqual(scope.enterPage(19, language: .korean), .languageChange)
        XCTAssertNil(scope.title)

        scope.open(title: "세척", language: .korean)
        XCTAssertEqual(scope.enterPage(21, language: .korean), .emptyPage, "page 20 held nothing")
        XCTAssertNil(scope.title)

        scope.open(title: "멸균", language: .korean)
        XCTAssertEqual(scope.closeForUnreadableHeading(), .unreadableHeading)
        XCTAssertNil(scope.title)
        XCTAssertTrue(scope.path.isEmpty)
        XCTAssertNil(scope.closeForUnreadableHeading(), "nothing open, nothing to end")
    }

    func testPageLanguagesAreOnlyGivenWithConfidence() {
        let english = String(
            repeating: "Prepare an enzymatic detergent solution in warm water and rinse every part. ", count: 3)
        let korean = String(repeating: "온수에서 제조업체의 지침에 따라 효소 세정액을 준비하십시오. 모든 부품을 헹구십시오. ", count: 4)
        let glossary = "REF: Catalog number; Katalognummer; Número de referencia; Référence catalogue; カタログ番号; 产品目录编号"
        let languages = SectionScope.pageLanguages(of: [
            (1, "title", "Cleaning"), (1, "paragraph", english), (2, "paragraph", korean), (3, "table", glossary),
            (4, "paragraph", "12 34 56"),
        ])
        XCTAssertEqual(languages[1], .english)
        XCTAssertEqual(languages[2], .korean)
        XCTAssertNil(languages[3], "a short many-language glossary gets no language")
        XCTAssertNil(languages[4])
    }

    /// The manual's case end to end through the chunk builder: a Korean cleaning section on page 240, its sterilization
    /// page with an unreadable heading, an empty page, and the symbols glossary as a table on page 244.
    func testTheGlossaryAfterAnEmptyPageCarriesNoSection() {
        let processor = DocumentProcessor()
        let korean = String(repeating: "온수에서 제조업체의 지침에 따라 효소 세정액을 준비하십시오. 모든 부품을 헹구십시오. ", count: 4)
        let glossary = TableData(
            pageNumber: 244,
            rows: [["REF", "Catalog number; Katalognummer"], ["LOT", "Batch code; Chargennummer"]],
            headerRow: nil, caption: nil, detectedEntities: [])
        let elements = [
            DocumentProcessor.StructuredElementWrapper(
                text: "A F(Cleaning)", elementType: "title", pageNumber: 240, isAtomicChunk: false),
            .init(text: korean, elementType: "paragraph", pageNumber: 240, isAtomicChunk: false),
            .init(text: String(repeating: fffd, count: 9), elementType: "title", pageNumber: 241, isAtomicChunk: false),
            .init(text: korean, elementType: "paragraph", pageNumber: 241, isAtomicChunk: false),
            .init(text: "Springfield, IL 62701 USA", elementType: "paragraph", pageNumber: 242, isAtomicChunk: false),
            .init(text: "REF LOT", elementType: "table", pageNumber: 244, isAtomicChunk: true, tableData: glossary),
        ]
        let chunks = processor.createStructureAwareChunks(
            elements: elements, fullText: "", config: SemanticChunker.ChunkingConfig(), documentId: UUID(),
            pageInfo: DocumentProcessor.PageInfo(totalPages: 246, ocrPagesUsed: 0, pageNumbers: []),
            filename: "Long Manual.pdf", documentCategory: .technicalManual)

        let glossaryChunks = chunks.filter { $0.metadata.pageNumber == 244 }
        XCTAssertFalse(glossaryChunks.isEmpty)
        for chunk in glossaryChunks {
            XCTAssertNil(chunk.metadata.sectionTitle, chunk.text)
            XCTAssertFalse(chunk.text.lowercased().contains("cleaning"), chunk.text)
            XCTAssertFalse((chunk.parentText ?? "").lowercased().contains("cleaning"), chunk.parentText ?? "")
        }
        for chunk in chunks where (chunk.metadata.pageNumber ?? 0) >= 241 {
            XCTAssertNotEqual(chunk.metadata.sectionTitle, "A F(Cleaning)", "page \(chunk.metadata.pageNumber ?? 0)")
        }
    }

    // MARK: - Unsupported answers

    func testAnAnswerTheCheckFoundUnsupportedIsNotVerified() {
        XCTAssertEqual(VerificationOutcome.from(gatingDecision: "verified:92%,source_only_unsupported"), .notSupported)
        XCTAssertEqual(
            VerificationOutcome.from(gatingDecision: "unverified:Gate E: Semantic Grounding,source_only_unsupported"),
            .notSupported, "a supported Fact Check claim cannot lift it either")
        XCTAssertEqual(VerificationOutcome.from(gatingDecision: "verified:92%"), .supported)
    }

    func testOnlyAnAnswerWithNothingSupportedIsLabelled() {
        XCTAssertTrue(
            RAGService.sourceOnlyFindsNothingSupported(
                shouldAbstain: true, supportedClaimCount: 0, unsupportedClaimCount: 2, coverage: 1.0))
        XCTAssertFalse(
            RAGService.sourceOnlyFindsNothingSupported(
                shouldAbstain: true, supportedClaimCount: 1, unsupportedClaimCount: 2, coverage: 1.0))
        XCTAssertFalse(
            RAGService.sourceOnlyFindsNothingSupported(
                shouldAbstain: true, supportedClaimCount: 0, unsupportedClaimCount: 0, coverage: 1.0),
            "no claims judged is not a finding")
        XCTAssertFalse(
            RAGService.sourceOnlyFindsNothingSupported(
                shouldAbstain: true, supportedClaimCount: 0, unsupportedClaimCount: 2, coverage: 0.4),
            "a check that saw too little of the answer cannot label it")
        XCTAssertFalse(
            RAGService.sourceOnlyFindsNothingSupported(
                shouldAbstain: false, supportedClaimCount: 0, unsupportedClaimCount: 2, coverage: 1.0))
    }

    // MARK: - Empty pages

    /// An empty page rendered whole is one colour and is never described or stored as a figure (5.9): eleven such pages
    /// of the manual were stored as "A blank white rectangle", and one was cited as the page of the cleaning steps.
    func testASingleColourImageIsBlankAndOneWithAnyMarkIsNot() {
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 560))
        XCTAssertTrue(ImageUnderstandingService.isVisuallyBlank(white))
        let grey = CIImage(color: CIColor(red: 0.9, green: 0.9, blue: 0.9)).cropped(to: CGRect(x: 0, y: 0, width: 50, height: 50))
        XCTAssertTrue(ImageUnderstandingService.isVisuallyBlank(grey), "a tinted empty page is still empty")
        let mark = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 10, y: 10, width: 3, height: 3))
        XCTAssertFalse(ImageUnderstandingService.isVisuallyBlank(mark.composited(over: white)), "one small mark is content")
        XCTAssertFalse(ImageUnderstandingService.isVisuallyBlank(CIImage(color: .white)), "an image with no edge is not judged")
    }

    /// The same check on an empty PDF page drawn the way the import draws it (rendered at 144 DPI, then the OCR
    /// preprocessing), at the manual's own page size. The first build of this check passed the test above and still
    /// stored all eleven of the manual's empty pages: 269.972 points is 539.94 pixels at 2x, so the image's last
    /// column was part-drawn grey (224), and the check now reads inside a margin.
    func testAnEmptyPdfPageRenderedForAnalysisIsBlank() throws {
        #if canImport(UIKit)
            let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 269.972, height: 648)).pdfData { context in
                context.beginPage()
            }
            let page = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
            let image = try XCTUnwrap(DocumentProcessor().renderPDFPageAsImage(page: page, scale: 2.0))
            let range = ImageUnderstandingService.colourRange(of: image)
            print("[BlankPage] extent \(image.extent) range \(String(describing: range))")
            XCTAssertTrue(ImageUnderstandingService.isVisuallyBlank(image), "range \(String(describing: range))")
        #endif
    }

    /// Run only on purpose (`TEST_RUNNER_OI_BLANK_PDF`, a PDF path): prints what the import's own image path measures
    /// and keeps for the first pages of a real document.
    func testPrintWhatImageAnalysisKeepsForARealDocument() async throws {
        guard let path = ProcessInfo.processInfo.environment["OI_BLANK_PDF"] else {
            throw XCTSkip("Set TEST_RUNNER_OI_BLANK_PDF to a PDF")
        }
        let document = try XCTUnwrap(PDFDocument(url: URL(fileURLWithPath: path)))
        let processor = DocumentProcessor()
        for index in 0..<min(6, document.pageCount) {
            guard let page = document.page(at: index), let image = processor.renderPDFPageAsImage(page: page, scale: 2.0)
            else { continue }
            print(
                "[BlankPage] page \(index + 1) text \((page.string ?? "").count) extent \(image.extent) range "
                    + "\(String(describing: ImageUnderstandingService.colourRange(of: image))) blank "
                    + "\(ImageUnderstandingService.isVisuallyBlank(image))")
        }
        if #available(iOS 26.0, *) {
            let elements = await processor.analyzeEmbeddedImages(
                pdfDocument: document, pageCount: 6, pages: 0..<min(6, document.pageCount))
            for element in elements {
                print("[BlankPage] kept page \(element.pageNumber): \(element.text.prefix(120).replacingOccurrences(of: "\n", with: " | "))")
            }
        }
    }
}
