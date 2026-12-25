//
//  ImportTextPassageTests.swift
//  OpenIntelligenceTests
//
//  How a text is cut into passages: the heading a passage carries is the one its own text is under, a line of data is
//  not a heading, and Chinese or Japanese text is cut where a sentence ends (2026-12-24).
//

import NaturalLanguage
import XCTest

@testable import OpenIntelligenceEngine

final class ImportTextPassageTests: XCTestCase {

    private func config(target: Int, min: Int, max: Int, overlap: Int) -> SemanticChunker.ChunkingConfig {
        var config = SemanticChunker.ChunkingConfig()
        config.targetSize = target
        config.minSize = min
        config.maxSize = max
        config.overlap = overlap
        config.useTopicDetection = false
        return config
    }

    // MARK: - Headings

    /// Each passage starts a few words back, inside the one before it. Through 5.9 the heading was looked up there, so
    /// the first passage of a section carried the title of the section before it.
    func testAPassageCarriesTheHeadingItsOwnTextIsUnder() {
        let sections = [
            ("Cleaning", "Wipe the casing with a damp cloth and let it dry before the next use."),
            ("Storage", "Keep the unit in a dry room away from direct sunlight and strong magnets."),
            ("Disposal", "Take the battery out and hand it in at a collection point near you."),
        ]
        let text = sections.map { title, sentence in
            "## \(title)\n\n" + Array(repeating: sentence, count: 14).joined(separator: " ")
        }.joined(separator: "\n\n")

        let chunks = SemanticChunker().chunkText(
            text, documentId: UUID(), config: config(target: 100, min: 40, max: 150, overlap: 20))

        XCTAssertGreaterThan(chunks.count, 3)
        for (title, _) in sections {
            let opening = chunks.first { $0.content.contains("## \(title)") }
            XCTAssertEqual(opening?.metadata.sectionTitle, title, "the passage that opens \(title)")
        }
    }

    func testALineOfDataIsNotAHeading() {
        let data = [
            "0.05 indicates a significant difference", "0.34 ± 0.1 g/g", "65 kDa band", "187341 Included in the review",
            "10 mm bolts", "17. Landes SD, London AS. Self-reported sleep", "6. Müller AB, Weber C. Sleep in winter",
        ]
        for line in data {
            XCTAssertTrue(SemanticChunker.isNumberedDataLine(line), line)
        }
        let headings = [
            "0.1 General", "1.2 Scope", "3. Install the filter", "2024 Annual Report", "2 Materials and Methods",
            "4. Dr. Smith's Notes", "7. World War II. Causes", "1.1.2 IEC 60601, General", "8. Use USB, HDMI or VGA",
        ]
        for line in headings {
            XCTAssertFalse(SemanticChunker.isNumberedDataLine(line), line)
        }
    }

    // MARK: - Text without spaces

    /// A page of Chinese or Japanese is one word when it is split at spaces, so every passage ran on to its largest
    /// size and was cut there, in the middle of a sentence.
    func testTextWithoutSpacesIsCutWhereASentenceEnds() {
        let texts = [
            "zh": (1...160).map { "第\($0)条规定，租客应当在每月第一天支付房租，并且保持房屋干净整洁。" }.joined(),
            "ja": (1...160).map { "第\($0)条により、借主は毎月一日に家賃を支払い、部屋を清潔に保つものとする。" }.joined(),
        ]
        let settings = config(target: 260, min: 120, max: 340, overlap: 40)
        let tokenizer = NLTokenizer(unit: .word)
        for (language, text) in texts {
            let chunks = SemanticChunker().chunkText(text, documentId: UUID(), config: settings)
            XCTAssertGreaterThan(chunks.count, 3, language)
            for chunk in chunks {
                XCTAssertEqual(chunk.content.last, "。", "\(language) ends inside a sentence: \(chunk.content.suffix(20))")
                tokenizer.string = chunk.content
                let words = tokenizer.tokens(for: chunk.content.startIndex..<chunk.content.endIndex).count
                XCTAssertLessThanOrEqual(words, settings.maxSize, language)
            }
        }
    }

    /// Korean is in the same list of scripts and is written with spaces, so its passages stay as they were.
    func testKoreanStillCountsItsWordsAtSpaces() {
        let text = Array(repeating: "세입자는 매월 첫째 날에 집세를 내고 방을 깨끗하게 유지해야 합니다.", count: 120).joined(separator: " ")
        let chunks = SemanticChunker().chunkText(
            text, documentId: UUID(), config: config(target: 100, min: 40, max: 200, overlap: 20))
        XCTAssertGreaterThan(chunks.count, 3)
        for chunk in chunks.dropLast() {
            XCTAssertGreaterThan(chunk.content.split(separator: " ").count, 60)
        }
    }
}
