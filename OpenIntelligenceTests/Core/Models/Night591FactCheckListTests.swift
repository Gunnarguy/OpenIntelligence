//
//  Night591FactCheckListTests.swift
//  OpenIntelligenceTests
//
//  Standard's Fact Check lists every claim it checked (5.9.1). Through 5.9 a claim the passages didn't support was left
//  out of the list while the answer kept its sentence, so "2 Verified" could stand under three claims. Deep Think and
//  Maximum already listed them. Not covered: whether a verdict is right, which needs a measured set, and the drawn card.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591FactCheckListTests: XCTestCase {
    private let warranty = "The warranty lasts for two years."
    private let returns = "Returns are taken for thirty days."
    private let shipping = "Shipping is free on every order."

    private func chunk(_ text: String) -> RetrievedChunk {
        let metadata = ChunkMetadata(
            chunkIndex: 0, pageNumber: 1, sectionTitle: nil, keywords: [], hasNumericData: false, hasListStructure: false,
            wordCount: text.split(separator: " ").count, characterCount: text.count)
        return RetrievedChunk(
            chunk: DocumentChunk(documentId: UUID(), content: text, embedding: [0], metadata: metadata),
            similarityScore: 0.9, rank: 1, sourceDocument: "Warranty.pdf", pageNumber: 1)
    }

    private func answer(
        _ verdicts: [(String, RAGVerificationResult.ClaimResult.Verdict)], reason: String? = nil
    ) -> StructuredAnswer {
        StructuredAnswer.from(
            response: verdicts.map { "- \($0.0)" }.joined(separator: "\n"),
            retrievedChunks: [chunk("\(warranty) \(returns)")], answerIntent: .investigate,
            verificationResult: RAGVerificationResult(
                passed: true, gateResults: [],
                claimResults: verdicts.map {
                    RAGVerificationResult.ClaimResult(
                        claim: $0.0, verdict: $0.1, confidence: 0.5, details: "", citations: [], resolvedEvidenceIds: [])
                },
                overallConfidence: 0.6, shouldAbstain: reason != nil, abstainReason: reason))
    }

    func testAnUnsupportedClaimIsListedWithTheOthers() {
        let checked = answer([(warranty, .supported), (returns, .partial), (shipping, .unsupported)])
        XCTAssertFalse(checked.refuse)
        XCTAssertEqual(checked.claims.map(\.claim), [warranty, returns, shipping])
        XCTAssertEqual(checked.claims.map(\.verificationVerdict), [.supported, .partial, .unsupported])
    }

    /// The list names it, so Information Gaps doesn't name it again. `missing` still does, for the SDK's warnings.
    func testAnUnsupportedClaimIsNamedOnceOnTheCard() {
        let checked = answer([(warranty, .supported), (returns, .supported), (shipping, .unsupported)], reason: "One gap.")
        XCTAssertTrue(checked.missing.contains(StructuredAnswer.unsupportedClaimGap(shipping)), "\(checked.missing)")
        XCTAssertFalse(checked.gapsBesideFactCheck.contains { $0.contains("Shipping is free") })
        XCTAssertTrue(checked.gapsBesideFactCheck.contains("One gap."), "another gap stays")
    }

    private func claim(
        _ text: String, _ verdict: StructuredAnswer.Claim.VerificationVerdict
    ) -> StructuredAnswer.Claim {
        StructuredAnswer.Claim(
            claim: text, evidenceIds: ["a"], confidence: 0.4, isExtracted: false, verificationVerdict: verdict,
            verificationDetails: nil)
    }

    /// The other lines a claim can get, for its evidence and its citation, name it a second time too.
    func testEveryLineAboutAnUnsupportedClaimIsLeftOutBesideFactCheck() {
        let checked = StructuredAnswer(
            refuse: false, answerType: .investigate, answer: "\(warranty) \(shipping)",
            claims: [claim(warranty, .supported), claim(shipping, .unsupported)], evidence: [],
            missing: [
                "Claim missing citation: \(shipping)", "Citation couldn't be resolved for: \(shipping)",
                "Support not found for: \(shipping)", "Verification couldn't support claim: \(shipping)",
                "Claim missing citation: \(warranty)", "One gap.",
            ], debug: answer([(warranty, .supported)]).debug)
        XCTAssertEqual(checked.gapsBesideFactCheck, ["Claim missing citation: \(warranty)", "One gap."])
        XCTAssertEqual(checked.missing.count, 6, "the SDK's warnings keep them")
    }

    /// Two claims that begin alike give the same cut line, and one of them has support. The line may be about that one.
    func testALineAnotherClaimGivesTooIsKept() {
        let start = "The tenant pays the landlord a late fee of fifty dollars for each week that the rent"
        let supported = start + " is overdue."
        let unsupported = start + " is overdue, and the landlord may also change the locks."
        XCTAssertEqual(
            StructuredAnswer.missingCitationGap(supported), StructuredAnswer.missingCitationGap(unsupported),
            "the two lines have to be alike for this to test anything")
        func gaps(_ claims: [StructuredAnswer.Claim]) -> [String] {
            StructuredAnswer(
                refuse: false, answerType: .investigate, answer: claims.map(\.claim).joined(separator: " "),
                claims: claims, evidence: [], missing: [StructuredAnswer.missingCitationGap(supported)],
                debug: answer([(warranty, .supported)]).debug
            ).gapsBesideFactCheck
        }
        XCTAssertEqual(
            gaps([claim(supported, .supported), claim(unsupported, .unsupported)]),
            [StructuredAnswer.missingCitationGap(supported)])
        XCTAssertEqual(gaps([claim(unsupported, .unsupported)]), [])
    }

    /// Details shows three claims. With four, the one with no support was the one cut off, and nothing else named it.
    func testDetailsListsAClaimWithNoSupportFirst() {
        let four = [
            claim(warranty, .supported), claim(returns, .supported), claim("Repairs take ten days.", .partial),
            claim(shipping, .unsupported),
        ]
        let listed = ChatResponseDetailsView.listedClaims(four)
        XCTAssertEqual(listed.map(\.claim.claim), [shipping, warranty, returns])
        XCTAssertEqual(listed.map(\.number), [4, 1, 2], "each keeps its place in the answer's list")

        let checked = StructuredAnswer(
            refuse: false, answerType: .investigate, answer: four.map(\.claim).joined(separator: " "), claims: four,
            evidence: [], missing: [StructuredAnswer.unsupportedClaimGap(shipping)],
            debug: answer([(warranty, .supported)]).debug)
        XCTAssertEqual(checked.gapsBesideFactCheck, [])
        XCTAssertEqual(ChatResponseDetailsView.gapCount(checked), 1, "a green 0 stood over a claim with no support")

        let unsupported = (1...5).map { claim("Claim number \($0).", .unsupported) }
        XCTAssertEqual(ChatResponseDetailsView.listedClaims(unsupported).count, 5, "every one is named")
        XCTAssertEqual(ChatResponseDetailsView.listedClaims(Array(four.prefix(2))).map(\.number), [1, 2])
    }

    /// A refusal can quote the draft it withholds. A gap whose words are somewhere in it is still a gap.
    func testAGapWhoseWordsAreInTheQuotedDraftIsKept() {
        let reason = "I couldn't verify this draft:\n- The payment date is the first of the month [S1].\n- Rent is $900 [S2]."
        let refusal = StructuredAnswer.refusal(
            reason: RAGService.refusalText(reason: reason, gatingDecision: "verification_gates_failed"),
            missing: [reason, "Payment date"])
        XCTAssertEqual(refusal.gapsBesideFactCheck, ["Payment date"], "the reason's own lines are shown once")
    }

    /// A refusal's text gives its reason, so Information Gaps doesn't give it again.
    func testARefusalsReasonIsShownOnce() {
        let reason = "This library has no documents yet."
        let refusal = StructuredAnswer.refusal(
            reason: RAGService.refusalText(reason: reason, gatingDecision: "no_documents"),
            missing: [reason, "Another gap."])
        XCTAssertTrue(refusal.refuse)
        XCTAssertEqual(refusal.gapsBesideFactCheck, ["Another gap."])
        XCTAssertTrue(refusal.missing.contains(reason))
    }

    /// The checks passed, one claim got no verdict and the other isn't in the passages. Through 5.9 the second was left off
    /// the list and the answer read Verified. It's listed now, and with no supported claim the answer reads Unverified.
    func testAnAnswerWhoseOnlyVerdictIsNotFoundReadsUnverified() {
        let checked = StructuredAnswer.from(
            response: "- \(warranty)\n- \(shipping)", retrievedChunks: [chunk("\(warranty) \(returns)")],
            answerIntent: .investigate,
            verificationResult: RAGVerificationResult(
                passed: true, gateResults: [],
                claimResults: [
                    RAGVerificationResult.ClaimResult(
                        claim: shipping, verdict: .unsupported, confidence: 0.2, details: "", citations: [],
                        resolvedEvidenceIds: [])
                ],
                overallConfidence: 0.8, shouldAbstain: false, abstainReason: nil))
        XCTAssertFalse(checked.refuse)
        XCTAssertEqual(checked.claims.map(\.verificationVerdict), [nil, .unsupported])
        XCTAssertEqual(
            VerificationOutcome.from(gatingDecision: "verified:80%", claims: checked.claims), .notSupported)
        // What 5.9 kept of the list, and one supported claim, both leave the badge as the checks had it.
        XCTAssertEqual(
            VerificationOutcome.from(gatingDecision: "verified:80%", claims: [checked.claims[0]]), .supported)
        XCTAssertEqual(
            VerificationOutcome.from(
                gatingDecision: "verified:80%", claims: checked.claims + [claim(returns, .supported)]), .supported)
    }

    func testAnUnsupportedClaimShowsNoEvidenceCount() {
        func figures(_ verdict: StructuredAnswer.Claim.VerificationVerdict?) -> String {
            ChatResponseDetailsView.claimFigures(
                StructuredAnswer.Claim(
                    claim: shipping, evidenceIds: ["a", "b"], confidence: 0.5, isExtracted: false,
                    verificationVerdict: verdict, verificationDetails: nil))
        }
        XCTAssertEqual(figures(.unsupported), "Confidence: 50%")
        XCTAssertEqual(figures(.supported), "Evidence: 2 \u{2022} Confidence: 50%")
        XCTAssertEqual(figures(nil), "Evidence: 2 \u{2022} Confidence: 50%")
    }

    func testAnAnswerWithNoSupportedClaimIsStillWithdrawn() {
        let checked = answer([(warranty, .unsupported), (shipping, .unsupported)])
        XCTAssertTrue(checked.refuse)
        XCTAssertTrue(checked.claims.isEmpty)
    }
}
