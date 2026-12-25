//
//  ChatUnverifiedDraftTests.swift
//  OpenIntelligenceTests
//
//  The source-only check can refuse an answer and still show the draft, under "[Needs Verification]". Response Details
//  called that "No Answer Given" above an answer the person was reading.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ChatUnverifiedDraftTests: XCTestCase {
    private func origin(_ shown: String, _ decision: String) -> AnswerOrigin {
        AnswerOrigin.of(
            ResponseMetadata(
                totalGenerationTime: 1, tokensGenerated: 0, modelUsed: "Apple Foundation Model", retrievalTime: 0,
                gatingDecision: decision),
            structuredAnswer: StructuredAnswer.refusal(reason: shown), hasPassages: true)
    }

    private let draft =
        "⚠️ **\(SourceOnlyAnswerService.needsVerificationMark)** This answer was drafted but could not be strictly verified against the retrieved evidence:\n\nRent is due on the 5th.\n\n*(Reason: Insufficient evidence)*"

    func testADraftShownUnderItsWarningIsAModelsAnswer() {
        XCTAssertEqual(origin(draft, "source_only_abstained"), .model)
        XCTAssertEqual(origin(draft, "unverified:Gate C: Numeric Sanity,source_only_abstained"), .model)
    }

    func testARefusalWithNoDraftIsStillNoAnswer() {
        XCTAssertEqual(
            origin(
                "I couldn't verify a source-grounded answer from the retrieved evidence.", "source_only_abstained"),
            .noAnswer)
        XCTAssertEqual(
            origin("DOMAIN ISOLATION BREACH: Cannot answer reliably.", "verified:92%,source_only_abstained"), .noAnswer)
    }
}
