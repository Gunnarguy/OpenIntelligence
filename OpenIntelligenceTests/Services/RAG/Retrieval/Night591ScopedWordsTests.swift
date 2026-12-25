//
//  Night591ScopedWordsTests.swift
//  OpenIntelligenceTests
//
//  A question about one document compares its words with each passage, and through 5.9 only words of three characters or
//  more. Most Japanese and Chinese words have two, so their questions were ranked by meaning alone. CO2 did not count as
//  a word of a passage that says CO₂.
//

import XCTest

@testable import OpenIntelligenceEngine

@MainActor
final class Night591ScopedWordsTests: XCTestCase {
    /// The passage with the word points further from the question than two others, so only the word can put it first.
    func testAShortWordAndAFormulaCountInAQuestionAboutOneDocument() async throws {
        let document = UUID()
        func passage(_ number: Int, _ text: String, near: Bool) -> DocumentChunk {
            DocumentChunk(
                documentId: document, content: text, embedding: near ? [0.9, 0.1, 0, 0] : [0.5, 0.5, 0, 0],
                metadata: ChunkMetadata(chunkIndex: number))
        }
        let store = BNNSVectorDatabase(dimension: 4)
        try await store.storeBatch(chunks: [
            passage(0, "吸い込み口は水で洗わず、乾いた布で拭いてください。", near: true),
            passage(1, "この掃除機の保証は二年間です。", near: false),
            passage(2, "The plant emits CO₂ all year.", near: false),
            passage(4, "Peroxide is H_2O_2 in water.", near: false),
            passage(3, "Pets need written permission.", near: true),
        ])
        let search = HybridSearchService(vectorDatabase: store)
        for (question, expected) in [("保証", 1), ("CO2", 2), ("CO₂", 2), ("CO_2", 2), ("H2O2", 4), ("H₂O₂", 4), ("Pets permission", 3)] {
            let results = try await RAGQueryScope.$documentIds.withValue([document]) {
                try await search.search(query: question, embedding: [1, 0, 0, 0], topK: 4)
            }
            XCTAssertEqual(results.first?.chunk.metadata.chunkIndex, expected, question)
        }
    }

    /// A question with a number is matched only with passages that have it. A footnote's mark is none, and there is room
    /// for a hundred, so a report with a footnote on every page left out the passage the question was about.
    func testAFootnoteDoesNotStandForTheNumberOfAQuestion() async throws {
        for (footnote, formula) in [("²", "CO₂"), ("^2", "CO_2")] {
            let document = UUID()
            var passages = (0..<150).map { "Patients\(footnote) on page \(["one", "three", "four"][$0 % 3]) reported emissions." }
            passages += ["Exactly 2 patients left the study.", "The \(formula) emissions fell."]
            let store = BNNSVectorDatabase(dimension: 4)
            try await store.storeBatch(chunks: passages.enumerated().map { number, text in
                DocumentChunk(
                    documentId: document, content: text, embedding: number < 150 ? [0.9, 0.1, 0, 0] : [0, 0, 1, 0],
                    metadata: ChunkMetadata(chunkIndex: number))
            })
            let search = HybridSearchService(vectorDatabase: store)
            for (question, expected) in [("Why did 2 patients leave?", 150), ("CO2 emissions", 151), ("CO₂ emissions", 151)] {
                let found = try await search.search(query: question, embedding: [1, 0, 0, 0], topK: 4)
                XCTAssertTrue(found.contains { $0.chunk.metadata.chunkIndex == expected }, "\(question), with \(footnote)")
            }
        }
    }

    /// 10³ is a thousand and 103 is not, whichever of them the question asks for.
    func testAPowerIsNotTakenForAPlainNumber() async throws {
        for power in ["10³", "10^3"] {
            let document = UUID()
            func passage(_ number: Int, _ text: String, near: Bool) -> DocumentChunk {
                DocumentChunk(
                    documentId: document, content: text, embedding: near ? [0.9, 0.1, 0, 0] : [0.5, 0.5, 0, 0],
                    metadata: ChunkMetadata(chunkIndex: number))
            }
            let store = BNNSVectorDatabase(dimension: 4)
            try await store.storeBatch(chunks: [
                passage(0, "Pets need written permission.", near: true),
                passage(1, "The tank holds \(power) liters.", near: false),
                passage(2, "The tank holds 103 liters.", near: false),
            ])
            let search = HybridSearchService(vectorDatabase: store)
            for (question, expected) in [("10³", 1), ("10^3", 1), ("103", 2)] {
                let results = try await RAGQueryScope.$documentIds.withValue([document]) {
                    try await search.search(query: question, embedding: [1, 0, 0, 0], topK: 3)
                }
                XCTAssertEqual(results.first?.chunk.metadata.chunkIndex, expected, "\(question) with \(power)")
            }
        }
    }
}
