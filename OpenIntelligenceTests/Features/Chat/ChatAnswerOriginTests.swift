//
//  ChatAnswerOriginTests.swift
//  OpenIntelligenceTests
//
//  What Response Details says about where an answer came from and how well it checked out. Through 5.9 a refusal and
//  Quotes only read "AI-Generated", and an answer with one unsupported claim read "All claims are fully verified".
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ChatAnswerOriginTests: XCTestCase {
    private func origin(
        _ model: String, _ decision: String?, refused: Bool = false, hasPassages: Bool = true
    ) -> AnswerOrigin {
        AnswerOrigin.of(
            ResponseMetadata(
                totalGenerationTime: 1, tokensGenerated: 0, modelUsed: model, retrievalTime: 0, gatingDecision: decision),
            structuredAnswer: refused ? StructuredAnswer.refusal(reason: "Nothing matched.") : nil,
            hasPassages: hasPassages)
    }

    private func claim(_ verdict: StructuredAnswer.Claim.VerificationVerdict?) -> StructuredAnswer.Claim {
        StructuredAnswer.Claim(
            claim: "A claim.", evidenceIds: [], confidence: 0.5, isExtracted: false, verificationVerdict: verdict,
            verificationDetails: nil)
    }

    func testARefusalIsNotAnAnswer() {
        XCTAssertEqual(origin("none", "relevance_gate_failed", refused: true, hasPassages: false), .noAnswer)
        XCTAssertEqual(origin("Apple Foundation Model", "low_confidence", refused: true), .noAnswer)
        XCTAssertEqual(origin("Apple Foundation Model", "no_documents", refused: true, hasPassages: false), .noAnswer)
        XCTAssertEqual(
            origin("Quotes only", RAGService.excerptsGatingDecision(excerptCount: 0)), .noAnswer, "it found no words")
        XCTAssertEqual(
            origin("Apple Foundation Model (Agentic)", ConversationContextRules.markingRefusal(nil), hasPassages: false),
            .noAnswer, "Deep Think's not-found exit")
    }

    func testTheDocumentsOwnWordsAreQuoted() {
        XCTAssertEqual(origin("Quotes only", RAGService.excerptsGatingDecision(excerptCount: 3)), .quoted)
        XCTAssertEqual(origin("Apple Foundation Model", "excerpts_only"), .quoted, "excerpts shown when it couldn't run")
        XCTAssertEqual(origin("Direct Source Extraction", "reliability_extractive_override"), .quoted)
        XCTAssertEqual(origin("extractive", "extractive_intent"), .quoted)
    }

    func testAModelsAnswerStaysOne() {
        XCTAssertEqual(origin("Apple Foundation Model", "verified:92%"), .model)
        XCTAssertEqual(origin("Apple Foundation Model", "no_documents", hasPassages: false), .model, "an empty library")
        XCTAssertEqual(
            origin("Direct Source Extraction (Deep Think)", "agentic_precision_extractive_override,source_only_refined"),
            .model, "the source-only check rewrote it")
    }

    func testAllClaimsIsSaidOnlyWhenAllAreSupported() {
        let all = SourceFidelityStatus.detail(
            for: .sourceLocked, claims: [claim(.supported), claim(.supported)], gaveNoAnswer: false)
        XCTAssertTrue(all.contains("every claim"), all)
        let some = SourceFidelityStatus.detail(
            for: .sourceLocked, claims: [claim(.supported), claim(.partial), claim(nil)], gaveNoAnswer: false)
        XCTAssertFalse(some.contains("every claim"), some)
        XCTAssertTrue(some.contains("1 of its 3 claims"), some)
        let none = SourceFidelityStatus.detail(for: .sourceLocked, claims: [], gaveNoAnswer: false)
        XCTAssertFalse(none.contains("claims"), none)
        let refusal = SourceFidelityStatus.detail(for: .insufficientEvidence, claims: [], gaveNoAnswer: true)
        XCTAssertTrue(refusal.hasPrefix("No answer was given"), refusal)
    }

    func testAnUnverifiedAnswerNamesTheChecksThatFailed() {
        let two = VerificationOutcome.notSupportedSummary(
            gatingDecision: "unverified:Gate C: Numeric Sanity+Gate H: Answer Completeness")
        XCTAssertTrue(two.contains("2 checks didn't pass"), two)
        XCTAssertTrue(two.contains("a number in the answer isn't in the passages"), two)
        let unanswered = VerificationOutcome.notSupportedSummary(gatingDecision: "verified:92%,answers:none")
        XCTAssertTrue(unanswered.contains("may not answer the question"), unanswered)
        XCTAssertFalse(unanswered.contains("didn't pass"), unanswered)
    }

    func testALookForAnExactValueIsNotACheckOfTheAnswer() {
        let grounding = VerificationGatesOverlayView.VerificationGate(
            id: 7, title: "Semantic Grounding", kind: .grounding, secondaryKind: .verification)
        XCTAssertFalse(
            VerificationGatesOverlayView.belongs(ThinkingEvent(kind: .verification, title: "Precision lookup"), to: grounding))
        XCTAssertTrue(
            VerificationGatesOverlayView.belongs(ThinkingEvent(kind: .verification, title: "Gates passed"), to: grounding))
        XCTAssertFalse(VerificationGatesOverlayView.belongs(ThinkingEvent(kind: .rrf, title: "Fusion"), to: grounding))
    }
}
