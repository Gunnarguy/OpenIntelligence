//
//  AnswersCutOffPartsTests.swift
//  OpenIntelligenceTests
//
//  What a Deep Think or Maximum step hands on when the model stopped partway, and what its record says (found
//  2026-12-24): a half-written answer must say so, and a record must name the place the call ran.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersCutOffPartsTests: XCTestCase {

    // MARK: - The note

    func testTheNoteCanGoBackUnderTheText() {
        for rateLimited in [true, false] {
            let note = RAGService.stopNote(rateLimited: rateLimited, inBackground: false, onDevice: true)
            let parts = RAGService.splittingStopNote("The pump runs at" + note)
            XCTAssertEqual(parts.text, "The pump runs at")
            XCTAssertEqual(parts.note, note)
            XCTAssertEqual(parts.text + parts.note, "The pump runs at" + note)
        }
        let whole = RAGService.splittingStopNote("The pump runs at 40 psi.")
        XCTAssertEqual(whole.text, "The pump runs at 40 psi.")
        XCTAssertEqual(whole.note, "")
    }

    // MARK: - Where the call ran

    private func plan(_ target: ModelExecutionTarget, fallback: ModelExecutionTarget?) -> ModelExecutionPlan {
        ModelExecutionPlan(
            constraints: PreRetrievalConstraints(
                allowsPCC: true, requiresOnDevice: false, requiresPCC: false, networkAvailable: true,
                consentGranted: false, isForegroundInteractive: true, qualityMode: "Deep Think"),
            evidence: PostRetrievalEvidence(
                chunkCount: 4, topScore: 0.8, meanScore: 0.7, estimatedEvidenceTokens: 1200, hasContradictions: false,
                requiresExactExtraction: false, requiresMultiDocumentSynthesis: true),
            privacyBoundary: .pccEligibleAfterConsent,
            stages: [ModelExecutionStage(role: .synthesize, target: target, reason: .complexSynthesis)],
            fallback: ModelFallbackPlan(target: fallback, reason: .fallback, mayRetryPCC: false),
            verification: ModelVerificationPlan(
                verifyCitations: true, verifyEvidenceCoverage: true, maximumRepairAttempts: 1),
            contextBudget: ContextBudgetSnapshot(
                contextSize: 8192, instructions: 400, tools: 0, schema: 0, history: 0, evidence: 1200, output: 800,
                reasoning: 0, safety: 256, source: .sdkExact))
    }

    func testARefusedCloudCallRanOnTheDevice() {
        let cloud = plan(.privateCloudCompute, fallback: .onDevice)
        XCTAssertEqual(RAGService.targetThatRuns(cloud, in: .onDeviceOnly), .onDevice)
        XCTAssertEqual(RAGService.targetThatRuns(cloud, in: .automatic), .privateCloudCompute)
        XCTAssertEqual(RAGService.targetThatRuns(cloud, in: .cloudOnly), .privateCloudCompute)
        XCTAssertEqual(RAGService.targetThatRuns(plan(.onDevice, fallback: nil), in: .automatic), .onDevice)
    }

    // MARK: - Labels and words

    func testAPassageOutsideTheListNeverTakesAListedNumber() {
        let listed = RetrievedChunk(
            chunk: DocumentChunk(
                documentId: UUID(), content: "seventh", embedding: [], metadata: ChunkMetadata(chunkIndex: 6)),
            similarityScore: 0.9, rank: 7, sourceDocument: "Manual.pdf")
        func item(_ id: String, _ text: String) -> CloudEvidenceItem {
            CloudEvidenceItem(sourceID: id, documentName: "Manual.pdf", pageNumber: nil, text: text)
        }
        let envelope = CloudEvidenceEnvelope(
            planID: UUID(), query: "q",
            evidence: [
                item(UUID().uuidString, "first"), item(listed.chunk.id.uuidString, "seventh"),
                item(UUID().uuidString, "second"),
            ],
            omittedChunkCount: 0, characterCount: 18)
        XCTAssertEqual(
            RAGService.cloudEvidenceText(envelope, labelledBy: [listed]),
            ["[S2] Manual.pdf\nfirst", "[S1] Manual.pdf\nseventh", "[S3] Manual.pdf\nsecond"]
                .joined(separator: "\n\n---\n\n"))
    }

    /// The document's own "Answer:" and "reasoning:" are part of the answer (found 2026-12-24).
    func testAnAnswerThatQuotesAnAnswerStaysWhole() {
        let quoted = "The manual's quiz covers the filter on page 12 [S1].\nQuestion: How often is it changed?\nAnswer: Every 90 days."
        let court = "The appeal was allowed on both grounds, and the court gave its reasoning: the notice was late [S2]."
        let inline = "Page 4 prints the reply as \"answer: yes\" beside each of the twelve listed questions [S1]."
        let brief = "FACTS: The notice came on day 61, a day after the lease allows [S1].\nREASONING: The clause counts calendar days.\nCONCLUSION: The notice was late."
        let worksheet = "The worksheet asks two things [S1].\n1. Which filter?\nYOUR ANSWER: ____\n2. How often?\nYOUR ANSWER: ____"
        for reply in [quoted, court, inline, brief, worksheet] {
            XCTAssertEqual(AgenticOrchestrator.extractFinalAnswer(from: reply), reply)
        }
    }

    func testThePromptsOwnLayoutStillComesOff() {
        let answer = "The filter is changed every 90 days, or sooner in dusty rooms [S1]."
        for reply in [
            "YOUR COMPREHENSIVE ANSWER: \(answer)", "**Final Answer:** \(answer)", "Answer:\n\(answer)",
            "REASONING: page 12 gives it.\n\nANSWER: \(answer)", "**Reasoning:** page 12.\n**Final Answer:** \(answer)",
            "REASONING: page 12 gives it. → INSIGHT: \(answer)", "\(answer)\n\nREASONING: page 12 gives it.",
            "<think> I need the filter page.\nFinal Answer: \(answer)", "Answer: \(answer)\nREASONING: page 12 gives it.",
        ] {
            let extracted = AgenticOrchestrator.extractFinalAnswer(from: reply)
            XCTAssertEqual(
                AgenticOrchestrator.removingLeakedMarkers(extracted).trimmingCharacters(in: .whitespacesAndNewlines), answer,
                reply)
        }
    }

    /// The headings the model uses for its working, and a part that holds the only cited passage.
    func testWorkingComesOffAndCitedWordsStay() {
        for reply in [
            "Let me check S1 and the table.\n\n**Final Answer:** 40 psi", "**Analysis:** page 3 lists two pumps.\nAnswer: 40 psi",
            "Reasoning: S1 gives 40 psi. Answer: 40 psi", "<think> page 3 </think> Answer: 40 psi",
            "REASONING: page 3 [S1] gives it.\nANSWER: 40 psi",
        ] {
            XCTAssertEqual(AgenticOrchestrator.extractFinalAnswer(from: reply), "40 psi", reply)
        }
        XCTAssertEqual(
            AgenticOrchestrator.extractFinalAnswer(from: "Answer: Yes.\nREASONING: The lease allows pets under 25 lb [S2]."),
            "Yes.\nREASONING: The lease allows pets under 25 lb [S2].")
        let both = "Hold three seconds to record [S1]; tap twice to sync [S2].\n\nFrom the FAQ:\nAnswer: Yes, offline too [S3]."
        XCTAssertEqual(AgenticOrchestrator.extractFinalAnswer(from: "Reasoning: The manual covers both. Answer: " + both), both)
        let deposit = "The deposit is $1,200, returned within 30 days [S1].\n\nREASONING: Section 9 deducts cleaning [S4]."
        XCTAssertEqual(AgenticOrchestrator.extractFinalAnswer(from: "Answer: " + deposit), deposit)
        for reply in [
            "The worksheet asks which filter fits the pump [S1].\nYOUR ANSWER: ____",
            "The key prints two lines for question 4 [S1].\nFinal answer: 40 psi",
            "**Analysis:** The term is two years [S1]. The FAQ asks if repairs extend it. Answer: No [S3].",
            "Reasoning: the table on page 3 [S1] lists it.\n\nFinal answer:",
        ] {
            XCTAssertEqual(AgenticOrchestrator.extractFinalAnswer(from: reply), reply)
        }
    }

    func testAWordThatEndsLikeAHeadingStaysWhole() {
        for line in ["Air conditioning: 24 C", "Eyesight: 20/40", "Cost analysis: attached"] {
            XCTAssertEqual(AgenticOrchestrator.removingLeakedMarkers(line), line)
        }
    }
}
