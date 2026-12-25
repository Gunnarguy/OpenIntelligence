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
            passage(3, "Pets need written permission.", near: true),
        ])
        let search = HybridSearchService(vectorDatabase: store)
        for (question, expected) in [("保証", 1), ("CO2", 2), ("CO₂", 2), ("Pets permission", 3)] {
            let results = try await RAGQueryScope.$documentIds.withValue([document]) {
                try await search.search(query: question, embedding: [1, 0, 0, 0], topK: 4)
            }
            XCTAssertEqual(results.first?.chunk.metadata.chunkIndex, expected, question)
        }
    }
}
