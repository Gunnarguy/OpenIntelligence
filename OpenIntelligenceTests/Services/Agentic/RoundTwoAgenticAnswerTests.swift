//
//  RoundTwoAgenticAnswerTests.swift
//  OpenIntelligenceTests
//
//  How Deep Think and Maximum hand text from one model call to the next (found 2026-12-24): each passage number still
//  opens its own passage, an arrow in the documents' words is not a heading, and a claim in any script is kept.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoAgenticAnswerTests: XCTestCase {
    // MARK: - Passage numbers

    func testASessionsNumbersBecomeTheAnswersNumbers() {
        let ids = (0..<5).map { _ in UUID() }
        let read = [ids[0], ids[1], ids[2]]
        let pool = [ids[3], ids[0], ids[4], ids[2], ids[1]]
        for (text, expected) in [
            ("The interval is 6 months [S1].", "The interval is 6 months [S2]."),
            ("Both [S1, S3] and [S2][S3] agree.", "Both [S2, S4] and [S5][S4] agree."),
            ("All three agree [S1-S3].", "All three agree [S2, S5, S4]."),
            ("Nothing is numbered nine [S9].", "Nothing is numbered nine."),
            ("Fit clip (S1) first.", "Fit clip (S1) first."),
        ] {
            XCTAssertEqual(AgenticOrchestrator.inPoolLabels(text, read: read, pool: pool), expected)
        }
    }

    func testTextShownWithoutItsPassagesLosesTheNumbers() {
        XCTAssertEqual(
            AgenticOrchestrator.inPoolLabels("The rent is $1,200 [S1], due on the first [S2, S3].", read: [], pool: []),
            "The rent is $1,200, due on the first.")
    }

    // MARK: - Arrows

    func testAnArrowInTheDocumentsWordsIsKept() {
        for text in [
            "Open Settings → Filter → Reset, then hold the button for five seconds.",
            "The reasoning is simple: heat → pressure → failure.",
        ] {
            XCTAssertNil(AgenticOrchestrator.afterReasoningArrow(text), text)
        }
    }

    func testTheReasoningBeforeAnInsightComesOff() {
        XCTAssertEqual(
            AgenticOrchestrator.afterReasoningArrow("REASONING: S1 gives it.\n→ INSIGHT: The filter lasts 6 months."),
            "INSIGHT: The filter lasts 6 months.")
        XCTAssertEqual(
            AgenticOrchestrator.afterReasoningArrow("**REASONING:** S1 gives it → The filter lasts 6 months."),
            "The filter lasts 6 months.")
        XCTAssertEqual(
            AgenticOrchestrator.afterReasoningArrow("S1 says Settings → Filter. → INSIGHT: Reset it there."),
            "INSIGHT: Reset it there.", "the arrow before the heading is the one that counts")
    }

    // MARK: - Maximum's claims

    func testAClaimInAnyScriptIsKeptOnce() {
        for claim in [
            "The warranty lasts twelve months from the purchase date.",
            "Гарантия действует двенадцать месяцев с даты покупки.",
            "保修期为自购买之日起十二个月，过期后需要付费维修，请保留收据。",
        ] {
            var bank = AgenticOrchestrator.FactBank()
            bank.initializeWithQuery(claim)
            XCTAssertEqual(bank.addFacts(from: claim).addedFacts, 1, claim)
            XCTAssertEqual(bank.addFacts(from: claim).addedFacts, 0, "the same claim twice: \(claim)")
        }
    }

    func testTheClaimListCanBeRewrittenBySession() {
        var bank = AgenticOrchestrator.FactBank()
        bank.initializeWithQuery("How long is the warranty?")
        _ = bank.addFacts(from: "The warranty lasts 12 months from the purchase date [S1].")
        XCTAssertTrue(bank.asContext().contains("[S1]"), bank.asContext())
        var sessions: [Int] = []
        let rewritten = bank.asContext { text, session in
            sessions.append(session)
            return text.replacingOccurrences(of: "[S1]", with: "[S7]")
        }
        XCTAssertEqual(sessions, [1])
        XCTAssertTrue(rewritten.contains("[S7]"), rewritten)
        XCTAssertFalse(rewritten.contains("[S1]"), rewritten)
    }

    // MARK: - Nothing found

    /// Deep Think's own not-found text is read as a refusal, so it is not handed to the next question as an answer.
    func testTheNotFoundTextIsReadAsARefusal() {
        XCTAssertTrue(ConversationContextRules.refusesInItsOwnWords(AgenticOrchestrator.nothingFoundAnswer))
    }

    // MARK: - The AI Hub

    /// A file name longer than the room left made a negative length, which stops the app (2026-12-24).
    func testTheAIHubReadsAPassageFromAFileWithAVeryLongName() throws {
        #if canImport(FoundationModels)
            let chunks = [String(repeating: "a", count: 2150), String(repeating: "b", count: 500)].map { text in
                RetrievedChunk(
                    chunk: DocumentChunk(
                        documentId: UUID(), content: text, embedding: [0],
                        metadata: ChunkMetadata(
                            chunkIndex: 0, pageNumber: 1, sectionTitle: nil, keywords: [], hasNumericData: false,
                            hasListStructure: false, wordCount: 1, characterCount: text.count)),
                    similarityScore: 0.9, rank: 1,
                    sourceDocument: text.hasPrefix("a") ? "a.pdf" : String(repeating: "n", count: 240) + ".pdf")
            }
            let read = ResponseTransformService().formatChunksForPrompt(chunks)
            XCTAssertTrue(read.isCut)
            XCTAssertTrue(read.text.contains("a.pdf"))
        #else
            throw XCTSkip("needs Foundation Models")
        #endif
    }

    func testTheAIHubSaysWhatItDidNotRead() throws {
        #if canImport(FoundationModels)
            XCTAssertEqual(
                ResponseTransformService.noting(answerCut: false, passagesCut: false, in: "Two gaps."), "Two gaps.")
            XCTAssertEqual(
                ResponseTransformService.noting(answerCut: true, passagesCut: false, in: "x"),
                "x\n\nOnly the first part of the answer was read for this.")
            XCTAssertEqual(
                ResponseTransformService.noting(answerCut: false, passagesCut: true, in: "x"),
                "x\n\nOnly the first part of the answer's passages was read for this.")
            XCTAssertEqual(
                ResponseTransformService.noting(answerCut: true, passagesCut: true, in: "x"),
                "x\n\nOnly the first part of the answer and its passages was read for this.")
        #else
            throw XCTSkip("needs Foundation Models")
        #endif
    }
}
