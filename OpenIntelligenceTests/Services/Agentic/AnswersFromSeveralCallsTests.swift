//
//  AnswersFromSeveralCallsTests.swift
//  OpenIntelligenceTests
//
//  Deep Think and Maximum write an answer in several model calls. These pin what the calls hand on (found 2026-12-24):
//  whole words, one numbering for the passages, where the answer was written, and an honest note when it stopped.
//  Not covered: that the query pipeline itself asks for a replaced answer without its claims.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersFromSeveralCallsTests: XCTestCase {
    private func passage(_ text: String, id: UUID = UUID()) -> RetrievedChunk {
        RetrievedChunk(
            chunk: DocumentChunk(
                id: id, documentId: UUID(), content: text, embedding: [], metadata: ChunkMetadata(chunkIndex: 0)),
            similarityScore: 0.9, rank: 1, sourceDocument: "Manual.pdf")
    }

    // MARK: - Words

    func testAnAnswersOwnLabelsStayWhole() {
        for line in ["Warning: hot surface.", "Weight: 12 kg", "Height: 40 cm", "Diagnosis: asthma", "Reason: overdue"] {
            XCTAssertEqual(AgenticOrchestrator.removingLeakedMarkers(line), line)
        }
    }

    func testAPromptsHeadingComesOff() {
        XCTAssertEqual(
            AgenticOrchestrator.removingLeakedMarkers("INSIGHT: The pump runs at 40 psi."), "The pump runs at 40 psi.")
    }

    // MARK: - Labels

    func testASecondSearchNumbersOnFromTheFirst() {
        let first = [passage("a"), passage("b")]
        let second = [passage("c"), first[1], passage("d")]
        XCTAssertEqual(AgenticOrchestrator.passageLabels(for: first, addedTo: []), [1, 2])
        XCTAssertEqual(AgenticOrchestrator.passageLabels(for: second, addedTo: first), [3, 2, 4])
    }

    func testPassagesSentToTheCloudKeepTheAnswersNumbers() {
        let order = [passage("a"), passage("b"), passage("c")]
        let item = CloudEvidenceItem(
            sourceID: order[2].chunk.id.uuidString, documentName: "Manual.pdf", pageNumber: 4, text: "c")
        let envelope = CloudEvidenceEnvelope(
            planID: UUID(), query: "q", evidence: [item], omittedChunkCount: 2, characterCount: 1)
        XCTAssertEqual(RAGService.cloudEvidenceText(envelope, labelledBy: order), "[S3] Manual.pdf p. 4\nc")
        XCTAssertEqual(RAGService.cloudEvidenceText(envelope, labelledBy: nil), "[S1] Manual.pdf p. 4\nc")
    }

    // MARK: - Where it was written

    private func receipt(
        intended: ModelExecutionTarget, completed: ModelExecutionTarget
    ) -> ModelExecutionReceipt {
        ModelExecutionReceipt(
            planID: UUID(), policyVersion: "test", intendedTarget: intended,
            attempts: [ModelExecutionAttempt(target: completed, startedAt: Date(), result: .succeeded)],
            actualTarget: completed, completedTarget: completed, pccQuotaAtPlanning: .belowLimit)
    }

    private func badge(for receipts: [ModelExecutionReceipt]) -> ResponseRouteBadgeKind? {
        ResponseRouteBadgeDescriptor(
            metadata: ResponseMetadata(
                totalGenerationTime: 1, tokensGenerated: 1, modelUsed: "x", retrievalTime: 0,
                executionReceipt: ModelExecutionReceipt.standing(for: receipts)))?.kind
    }

    func testOneCloudCallMakesItACloudAnswer() {
        let cloud = receipt(intended: .privateCloudCompute, completed: .privateCloudCompute)
        let device = receipt(intended: .onDevice, completed: .onDevice)
        XCTAssertEqual(badge(for: [cloud, device]), .privateCloudCompute)
        XCTAssertEqual(cloud.route.path, "Private Cloud Compute")
        XCTAssertEqual(badge(for: [device, device]), .onDevice)
        XCTAssertEqual(device.route.path, "On-Device")
    }

    func testAFailedCloudCallIsAFallback() {
        let fellBack = receipt(intended: .privateCloudCompute, completed: .onDevice)
        let device = receipt(intended: .onDevice, completed: .onDevice)
        XCTAssertEqual(badge(for: [fellBack, device]), .onDeviceFallback)
        XCTAssertNil(ModelExecutionReceipt.standing(for: []))
    }

    func testTheTimeToFirstWordIsTheFinalCalls() {
        let draft = String(repeating: "The draft names the pump and its pressure. ", count: 4)
        let final = String(repeating: "The final answer names the valve and its size. ", count: 4)
        let calls = [
            AnswerWritingSpeed.Call(text: draft, tokensPerSecond: 10, streamedToChat: false, timeToFirstToken: 9),
            AnswerWritingSpeed.Call(text: final, tokensPerSecond: 20, streamedToChat: true, timeToFirstToken: 2),
        ]
        XCTAssertEqual(AnswerWritingSpeed.finalAnswerCall(finalAnswer: final, calls: calls)?.timeToFirstToken, 2)
        XCTAssertEqual(AnswerWritingSpeed.finalAnswerCall(finalAnswer: draft, calls: calls)?.timeToFirstToken, 9)
    }

    // MARK: - An answer that stopped

    func testTheNoteNamesTheBackgroundOnlyWhenTheAppWasThere() {
        let away = RAGService.stopNote(rateLimited: true, inBackground: true, onDevice: true)
        XCTAssertTrue(away.contains("in the background"))
        for note in [
            RAGService.stopNote(rateLimited: true, inBackground: false, onDevice: true),
            RAGService.stopNote(rateLimited: true, inBackground: true, onDevice: false),
            RAGService.stopNote(rateLimited: false, inBackground: true, onDevice: true),
        ] {
            XCTAssertFalse(note.contains("background"), note)
            XCTAssertTrue(note.contains("Ask again"), note)
        }
    }

    func testTheNoteComesOffAStepsText() {
        for rateLimited in [true, false] {
            let note = RAGService.stopNote(rateLimited: rateLimited, inBackground: false, onDevice: true)
            XCTAssertEqual(RAGService.removingStopNote("The pump runs at" + note), "The pump runs at")
        }
        XCTAssertEqual(RAGService.removingStopNote("Nothing stopped."), "Nothing stopped.")
    }

    // MARK: - Claims of an answer that was replaced

    func testAReplacedAnswerDropsTheModelsClaims() {
        let claims = StructuredRAGGeneration(
            reasoning: nil, answer: "45 C", confidence: 90, citations: ["S1"], matchedTerms: [],
            claims: [StructuredRAGClaim(claim: "45 C", citations: ["S1"], isExtracted: true)])
        let response = LLMResponse(
            text: "45 C", tokensGenerated: 3, timeToFirstToken: 1, totalTime: 2, modelName: "x", toolCallsMade: 0,
            structuredRAGGeneration: claims, streamCutOff: true)
        let replaced = response.replacingText("60 C", keepingClaims: false)
        XCTAssertEqual(replaced.text, "60 C")
        XCTAssertNil(replaced.structuredRAGGeneration)
        XCTAssertTrue(replaced.streamCutOff)
        // Cleaned-up wording of the same answer keeps them.
        XCTAssertEqual(response.replacingText("60 C").structuredRAGGeneration?.claims.count, 1)
    }
}
