//
//  AnswersPassagePlacesTests.swift
//  OpenIntelligenceTests
//
//  "See page 12" and "[S1]" each name one place (found 2026-12-24). The graph that gathers a passage's neighbours read
//  the whole library as one document, and a tapped label could open the passage of another document.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersPassagePlacesTests: XCTestCase {
    private func passage(_ text: String, document: UUID, page: Int, section: [String]? = nil) -> DocumentChunk {
        DocumentChunk(
            documentId: document, content: text, embedding: [],
            metadata: ChunkMetadata(
                chunkIndex: page, pageNumber: page, wordCount: text.split(separator: " ").count,
                characterCount: text.count, sectionPath: section))
    }

    func testAGraphStaysInsideEachDocument() throws {
        let lease = UUID()
        let manual = UUID()
        let chunks = [
            passage("The deposit is set out below, see page 2.", document: lease, page: 1, section: ["Terms"]),
            passage("The deposit is $300.", document: lease, page: 2, section: ["Terms", "Deposit"]),
            passage("Switch the pump on.", document: manual, page: 1, section: ["Terms"]),
            passage("Clean the filter weekly.", document: manual, page: 2, section: ["Terms", "Filter"]),
        ]
        let edges = RAGService.graphEdges(byDocument: chunks, using: GraphIndexService())
        let owner = Dictionary(uniqueKeysWithValues: chunks.map { ($0.id, $0.documentId) })
        XCTAssertEqual(edges.count, 4)
        for chunk in chunks {
            let edge = try XCTUnwrap(edges[chunk.id])
            let linked =
                [edge.prevChunkId, edge.nextChunkId, edge.parentChunkId].compactMap { $0 }
                + edge.childChunkIds + edge.referencedChunkIds + edge.referencedByChunkIds
            for id in linked { XCTAssertEqual(owner[id], chunk.documentId) }
        }
        XCTAssertEqual(edges[chunks[0].id]?.nextChunkId, chunks[1].id)
        XCTAssertNil(edges[chunks[1].id]?.nextChunkId)
        XCTAssertEqual(edges[chunks[0].id]?.referencedChunkIds, [chunks[1].id])
    }

    func testALabelNoWordDecidesOpensThePromptsPassage() {
        let lease = passage("Rent is due on the first of the month.", document: UUID(), page: 1)
        let rules = passage("Quiet hours start at ten.", document: UUID(), page: 1)
        let chunks = [lease, rules].map {
            RetrievedChunk(chunk: $0, similarityScore: 0.9, rank: 1, sourceDocument: "A.pdf", pageNumber: 1)
        }
        let evidence = [
            StructuredAnswer.Evidence(
                evidenceId: rules.id.uuidString, page: 1, quote: rules.content, documentName: "A.pdf", sectionPath: nil)
        ]
        XCTAssertEqual(
            CitationLinker.linkedMarkdown("Sources: [S1]", evidence: evidence, retrievedChunks: chunks),
            "Sources: [[S1]](citation://chunk/\(lease.id.uuidString))")
    }
}
