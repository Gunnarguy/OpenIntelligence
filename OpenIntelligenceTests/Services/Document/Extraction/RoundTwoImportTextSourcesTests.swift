//
//  RoundTwoImportTextSourcesTests.swift
//  OpenIntelligenceTests
//
//  Files fetched from a web address, transcripts, the language of a question and the words of a summary (second round,
//  2026-12-24). Not covered: a recording in a language this device can't read, which needs the speech service.
//

import NaturalLanguage
import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoImportTextSourcesTests: XCTestCase {

    // MARK: - Web addresses

    private func fetched(_ data: Data, type: String?, address: String) throws -> WebPageFetchService.Fetched {
        let url = try XCTUnwrap(URL(string: address))
        return try WebPageFetchService.fetched(
            from: data,
            response: URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: nil),
            requestedURL: url)
    }

    /// Many sites send a PDF or a Word file as "some file", and the app refused it.
    func testAFileSentWithNoTypeIsKnownByItsContentOrItsName() throws {
        let pdf = Data("%PDF-1.7 and the rest".utf8)
        for type in ["application/octet-stream", "binary/octet-stream", "application/x-download"] {
            XCTAssertTrue(try fetched(pdf, type: type, address: "https://example.com/get?id=1").fileName.hasSuffix(".pdf"), type)
            XCTAssertTrue(
                try fetched(Data([1, 2, 3]), type: type, address: "https://example.com/lease.docx").fileName.hasSuffix(".docx"),
                type)
            XCTAssertThrowsError(try fetched(Data([1, 2, 3]), type: type, address: "https://example.com/setup.bin")) { error in
                XCTAssertEqual(error as? WebPageFetchService.FetchError, .unsupportedContent(type))
            }
        }
        let sheet = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        XCTAssertTrue(
            try fetched(Data([1]), type: sheet, address: "https://example.com/export").fileName.hasSuffix(".xlsx"))
    }

    /// A download is stopped at the limit, and the size named was the limit's own: "That is 20 MB, over the limit (20 MB)".
    func testTheSizeMessageNamesTheLimitsOnly() {
        XCTAssertEqual(
            WebPageFetchService.FetchError.tooLarge(bytes: 20 * 1_048_576 + 1).errorDescription,
            "That is over the limit (5 MB for a web page, 20 MB for a file).")
    }

    func testAListStartNoPageHasDoesNotStopTheReading() {
        let text = WebPageFetchService.readableText(
            fromHTML: """
                <p>Steps</p><ol start="9223372036854775807"><li>Open the valve</li><li>Close the valve</li></ol>\
                <ol start="3"><li>Check the oil</li><li value="-9223372036854775808">Check the belt</li></ol>
                """
        ).text
        for line in ["Open the valve", "Close the valve", "3. Check the oil", "Check the belt"] {
            XCTAssertTrue(text.contains(line), "\(line) is missing from \(text)")
        }
    }

    // MARK: - Transcripts

    private func transcript(speakers: Int) -> String {
        SpeechAnalyzerService.shared.analysisToDocument(
            SpeechAnalysisResult(
                text: "Good morning. Thank you for coming.", duration: 65, language: .english, utterances: [], confidence: 0,
                speakerCount: speakers),
            sourceFile: "interview.m4a")
    }

    /// Neither transcriber tells speakers apart, so an interview's transcript said "Speakers: 1".
    func testATranscriptNamesNoSpeakerCountItDoesNotKnow() {
        XCTAssertFalse(transcript(speakers: 1).contains("Speakers"))
        XCTAssertTrue(transcript(speakers: 1).contains("Good morning. Thank you for coming."))
        XCTAssertTrue(transcript(speakers: 2).contains("Speakers: 2"))
    }

    // MARK: - The language of a question

    /// Japanese and Thai have no spaces, so a whole question was "under five words" and called English.
    func testAShortQuestionInAnotherLanguageIsKnown() {
        let service = LanguageDetectionService.shared
        XCTAssertEqual(service.detectQueryLanguage("保証期間はどのくらいですか").code, .japanese)
        XCTAssertEqual(service.detectQueryLanguage("ค่าเช่ารายเดือนเท่าไหร่").code, .thai)
        XCTAssertEqual(service.detectQueryLanguage("¿Cuál es la franquicia?").code, .spanish)
        XCTAssertEqual(service.detectQueryLanguage("Summarize my lease").code, .english)
        XCTAssertEqual(service.detectQueryLanguage("").code, .english)
    }

    // MARK: - Summaries

    func testASummaryIsCutAtItsWordLimitInEveryScript() throws {
        XCTAssertNil(DocumentSummaryService.firstWords(4, of: "The rent is due"))
        XCTAssertEqual(DocumentSummaryService.firstWords(4, of: "The rent is due on Monday"), "The rent is due")

        let japanese = String(repeating: "借主は毎月一日に家賃を支払い、部屋を清潔に保つものとする。", count: 60)
        let cut = try XCTUnwrap(DocumentSummaryService.firstWords(150, of: japanese))
        XCTAssertTrue(japanese.hasPrefix(cut))
        XCTAssertLessThan(cut.count, japanese.count / 2)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = cut
        XCTAssertLessThanOrEqual(tokenizer.tokens(for: cut.startIndex..<cut.endIndex).count, 151)
    }

    /// Words used equally often came in another order at every launch, so the same summary gave other keywords.
    func testKeywordsKeepOneOrder() {
        XCTAssertEqual(
            DocumentSummaryService.extractKeywords(
                from: "zebra apple mango peach lemon grape melon berry olive guava papaya zebra"),
            ["zebra", "apple", "berry", "grape", "guava", "lemon", "mango", "melon", "olive", "papaya"])
    }
}
