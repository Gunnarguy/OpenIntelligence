//
//  AnswersPointToWhatIsThereTests.swift
//  OpenIntelligenceTests
//
//  A refusal has to point to something the person can see, and an old answer's label to the passage it came from
//  (found 2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersPointToWhatIsThereTests: XCTestCase {

    private func refusal(_ gate: VerificationGate, askedInChat: Bool) -> String {
        VerificationGateService.shared.generateAbstentionResponse(
            query: "How long is the lease?",
            verificationResult: RAGVerificationResult(
                passed: false,
                gateResults: [.init(gate: gate, passed: false, confidence: 0.2, details: "")],
                claimResults: [], overallConfidence: 0.2, shouldAbstain: true, abstainReason: nil),
            retrievedChunks: [], askedInChat: askedInChat)
    }

    func testOnlyAChatRefusalPointsToItsMessage() {
        for gate in [VerificationGate.numericSanity, .contradictionSweep] {
            XCTAssertTrue(refusal(gate, askedInChat: true).contains("then Details"))
            let outside = refusal(gate, askedInChat: false)
            XCTAssertFalse(outside.contains("message"), outside)
            XCTAssertTrue(outside.contains("check"), outside)
        }
    }

    private func passage(_ text: String, _ document: String) -> RetrievedChunk {
        RetrievedChunk(
            chunk: DocumentChunk(
                documentId: UUID(), content: text, embedding: [], metadata: ChunkMetadata(chunkIndex: 0)),
            similarityScore: 0.9, rank: 1, sourceDocument: document)
    }

    /// An answer saved by an old version numbers its labels by evidence. A word like "with" in the other passage is no
    /// sign that the sentence came from it.
    func testACommonWordDoesNotDecideAnOldAnswersLabel() {
        let chunks = [
            passage("Tenants with pets pay a deposit.", "Lease.pdf"),
            passage("Damage from a burst pipe is covered.", "Policy.pdf"),
        ]
        let evidence = chunks.reversed().map {
            StructuredAnswer.Evidence(
                evidenceId: $0.chunk.id.uuidString, page: 1, quote: $0.chunk.content,
                documentName: $0.sourceDocument, sectionPath: nil)
        }
        func opened(_ sentence: String) -> Bool {
            CitationLinker.linkedMarkdown(sentence + " [S1].", evidence: evidence, retrievedChunks: chunks)
                .contains(chunks[1].chunk.id.uuidString)
        }
        XCTAssertTrue(opened("A burst pipe with water damage is covered"))
        // Today's answers number the prompt's passages, so a real word in common keeps the label there.
        XCTAssertFalse(opened("The deposit is not covered by a burst pipe"))
    }
}
