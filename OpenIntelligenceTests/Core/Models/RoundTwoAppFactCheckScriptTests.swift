//
//  RoundTwoAppFactCheckScriptTests.swift
//  OpenIntelligenceTests
//
//  Fact Check in a script other than Latin (2026-12-24): a claim was matched by its letters a to z alone, so a Russian or
//  Japanese one had nothing to match by, and an answer was listed as one claim that read "Not Checked". Not covered:
//  whether the check itself judges such a claim right, which needs a measured set.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoAppFactCheckScriptTests: XCTestCase {
    private let pairs = [
        ("Гарантия действует два полных года.", "Возврат возможен в течение тридцати дней."),
        ("Η εγγύηση ισχύει για δύο χρόνια.", "Η επιστροφή γίνεται σε τριάντα ημέρες."),
        ("يستمر الضمان لمدة سنتين كاملتين.", "يمكن الإرجاع خلال ثلاثين يوما."),
        ("वारंटी दो साल तक चलती है और बढ़ सकती है", "वापसी तीस दिन के भीतर होती है"),
        ("保証期間は購入日から二年です。", "返品は三十日以内に受け付けます。"),
        ("보증 기간은 구입일부터 이 년입니다.", "반품은 삼십 일 안에 가능합니다."),
        ("การรับประกันมีอายุสองปี", "คืนสินค้าได้ภายในสามสิบวัน"),
        ("The warranty lasts for two years.", "Returns are taken for thirty days."),
    ]

    private func chunk(_ text: String) -> RetrievedChunk {
        let metadata = ChunkMetadata(
            chunkIndex: 0, pageNumber: 1, sectionTitle: nil, keywords: [], hasNumericData: false, hasListStructure: false,
            wordCount: text.split(separator: " ").count, characterCount: text.count)
        return RetrievedChunk(
            chunk: DocumentChunk(documentId: UUID(), content: text, embedding: [0], metadata: metadata),
            similarityScore: 0.9, rank: 1, sourceDocument: "Warranty.pdf", pageNumber: 1)
    }

    private func result(
        _ claim: String, _ verdict: RAGVerificationResult.ClaimResult.Verdict
    ) -> RAGVerificationResult.ClaimResult {
        RAGVerificationResult.ClaimResult(
            claim: claim, verdict: verdict, confidence: 0.5, details: "", citations: [], resolvedEvidenceIds: [])
    }

    func testEachClaimIsListedAndGetsItsOwnVerdictInAnyScript() {
        for (first, second) in pairs {
            let built = StructuredAnswer.from(
                response: "- \(first)\n- \(second)", retrievedChunks: [chunk("\(first) \(second)")],
                answerIntent: .investigate, verificationResult: nil)
            XCTAssertEqual(built.claims.count, 2, first)
            let checked = built.withClaimVerdicts([result(second, .partial), result(first, .supported)])
            XCTAssertEqual(checked.claims.map(\.verificationVerdict), [.supported, .partial], first)
        }
    }

    /// The check compares whole words and misses more of them in these languages, so it marks a claim and does not take
    /// the answer away, as it did not before the claims were matched.
    func testAnAnswerInAnotherScriptIsMarkedAndNotWithdrawn() {
        func built(_ pair: (String, String)) -> StructuredAnswer {
            StructuredAnswer.from(
                response: "- \(pair.0)\n- \(pair.1)", retrievedChunks: [chunk("\(pair.0) \(pair.1)")],
                answerIntent: .investigate,
                verificationResult: RAGVerificationResult(
                    passed: false, gateResults: [], claimResults: [result(pair.0, .unsupported), result(pair.1, .unsupported)],
                    overallConfidence: 0.2, shouldAbstain: false, abstainReason: nil))
        }
        let russian = built(pairs[0])
        XCTAssertFalse(russian.refuse)
        XCTAssertEqual(russian.claims.map(\.verificationVerdict), [.unsupported, .unsupported])
        XCTAssertTrue(russian.answer.contains(pairs[0].0))
        XCTAssertTrue(built(pairs[7]).refuse, "an English answer with no supported claim is withdrawn, as before")
    }
}
