//
//  Night591FormulaLinesTests.swift
//  OpenIntelligenceTests
//
//  An import writes CO₂ as CO_2. The search found such a passage from 5.9.1's first builds on, and then the lines picked
//  for the answer and the section titles were still compared letter by letter, so CO2 found none of them. A text without
//  small digits is compared as it was, and a line comes out as it is stored.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591FormulaLinesTests: XCTestCase {
    func testASectionTitleIsFoundHoweverItsDigitsAreWritten() {
        for title in ["CO_2 uptake in leaves", "CO₂ uptake in leaves", "CO2 uptake in leaves"] {
            XCTAssertEqual(RAGService.trustedSectionTokens(from: title), ["co2", "uptake", "in", "leaves"], title)
        }
        XCTAssertEqual(RAGService.trustedSectionTokens(from: "Methods^2 and data"), ["methods", "and", "data"])
        // A file's name is no title, as before.
        XCTAssertNil(RAGService.trustedSectionTokens(from: "report_final_v2"))
        XCTAssertNil(RAGService.trustedSectionTokens(from: "Results | Discussion"))
    }

    func testARowOfATableIsFoundHoweverItsDigitsAreWritten() {
        let asked = [["co2"], ["emission", "emissions"]]
        for row in ["CO_2 | emissions | 412", "CO₂ | emissions | 412", "CO2 | emissions | 412"] {
            let found = EvidenceScoringPolicyService.specSniperScore(
                content: row, structureType: "table", queryConceptAliases: asked)
            XCTAssertEqual(found?.matchCount, 2, row)
        }
    }

    func testALineIsPickedForTheAnswerHoweverItsDigitsAreWritten() async throws {
        #if os(macOS)
            throw XCTSkip("an engine opens the person's own library on a Mac")
        #else
            for (question, line) in [
                ("How much CO2 is released?", "The kiln lets out 412 tonnes of CO_2 a year."),
                ("How much CO₂ is released?", "The kiln lets out 412 tonnes of CO2 a year."),
            ] {
                let passage = DocumentChunk(
                    documentId: UUID(), content: "The gate opens at eight and closes at six.\n\(line)\nVisitors sign the book.",
                    embedding: [1], metadata: ChunkMetadata(chunkIndex: 0))
                let result = await RAGService().extractRelevantSentences(
                    from: [
                        RetrievedChunk(chunk: passage, similarityScore: 0.8, rank: 0, sourceDocument: "kiln.txt", pageNumber: 1)
                    ], query: question, maxChars: 2_000, compact: true)
                XCTAssertTrue(result.context.contains(line), "\(question): \(result.context)")
            }
        #endif
    }

    /// What the comparisons above are made of. Names, codes, lists, tables, other scripts, accents and marks that look
    /// like small digits to a careless rule all stay as they are.
    func testATextWithoutSmallDigitsIsComparedAsItWas() {
        for text in [
            "The lease ends on May 31, 2026, and the deposit is $1,250.00.", "SAE 0W-20, part no. AB-1234 (rev. 3)",
            "See report_2, IMG_2034, step_1 and snake_case_name.", "| Item | Qty |\n| --- | --- |\n| Bolt M8 | 12 |",
            "x ^ y, a_b, __init__, ^caret and 100% of 5-10 °C", "Prix\u{00A0}: 12\u{00A0}€ à l’été, « déjà vu », naïve café, ½ cup, ª and º",
            "Größe, Straße, ÄÖÜ, 5 µm ± 0.1", "Москва 2026, Ελλάδα 7, 東京都2丁目, ร้าน 3", "“Quoted” … and – dashes — • bullets ™ ©",
            "", "\n\t ", "e\u{0301}te\u{0301} 1️⃣ 👩‍🔬 2",
        ] {
            XCTAssertEqual(Array(KeywordText.plainDigits(text, footnotes: false).unicodeScalars), Array(text.unicodeScalars), text)
            XCTAssertEqual(Array(KeywordText.plainDigits(text).unicodeScalars), Array(text.unicodeScalars), text)
            XCTAssertEqual(Array(KeywordText.scripted(text).unicodeScalars), Array(text.unicodeScalars), text)
        }
        // And one with them is not.
        XCTAssertEqual(KeywordText.plainDigits("CO_2 and m^2 in patients^2", footnotes: false), "CO2 and m2 in patients^2")
    }
}
