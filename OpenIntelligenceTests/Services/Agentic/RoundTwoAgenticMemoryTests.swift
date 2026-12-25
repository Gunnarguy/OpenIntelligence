//
//  RoundTwoAgenticMemoryTests.swift
//  OpenIntelligenceTests
//
//  What a library's conversation memory hands to the next question (found 2026-12-24): the newest turn is always
//  there, a turn asked while a summary was written is kept, and follow-ups and refusals are read in other languages.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoAgenticMemoryTests: XCTestCase {
    private func turn(_ question: String, minutesAgo: Double) -> MemoryTurn {
        MemoryTurn(
            userQuery: question, assistantResponse: "Answer to: \(question)",
            timestamp: Date(timeIntervalSinceNow: -60 * minutesAgo))
    }

    // MARK: - Summaries

    func testATurnAskedWhileTheSummaryWasWrittenIsKept() throws {
        let turns = (0..<5).map { turn("Question \($0)", minutesAgo: Double(10 - $0)) }
        var before = ConversationMemory(containerId: UUID())
        before.recentTurns = turns
        var now = before
        now.recentTurns.append(turn("Asked meanwhile", minutesAgo: 0))
        now.entities = ["Lease"]

        let updated = try XCTUnwrap(
            ConversationMemoryService.applying(
                summary: "They asked two questions.", of: [turns[0], turns[2]], startedFrom: before, to: now))
        XCTAssertEqual(
            updated.recentTurns.map(\.userQuery), ["Question 1", "Question 3", "Question 4", "Asked meanwhile"])
        XCTAssertEqual(updated.summary, "They asked two questions.")
        XCTAssertEqual(updated.totalTurnsSummarized, 2)
        XCTAssertEqual(updated.entities, ["Lease"])
    }

    func testASummaryTheMemoryHasMovedPastIsDropped() {
        let turns = (0..<5).map { turn("Question \($0)", minutesAgo: Double(10 - $0)) }
        var before = ConversationMemory(containerId: UUID())
        before.recentTurns = turns

        var summarisedAlready = before
        summarisedAlready.summary = "Another summary."
        XCTAssertNil(
            ConversationMemoryService.applying(
                summary: "x", of: [turns[0]], startedFrom: before, to: summarisedAlready))

        var turnGone = before
        turnGone.recentTurns.removeFirst()
        XCTAssertNil(
            ConversationMemoryService.applying(summary: "x", of: [turns[0]], startedFrom: before, to: turnGone))
    }

    // MARK: - The turns a question is given

    /// The memory is removed before its delayed save, so nothing reaches the disk.
    func testTheNewestTurnIsGivenAndTheTurnsAreInOrder() async throws {
        DirectModelCallsForTesting.disabled = true
        defer { DirectModelCallsForTesting.disabled = false }
        let memory = ConversationMemoryService.shared
        let library = UUID()
        defer { memory.removeMemory(for: library) }
        for (question, answer) in [
            ("How much is the pet deposit?", "The pet deposit is $300 [S1]."),
            ("Who pays the pet deposit?", "The tenant pays the pet deposit [S1]."),
            ("Is the pet deposit refundable?", "The pet deposit is refundable [S2]."),
            ("When does parking start?", "Parking starts in May [S3]."),
        ] {
            await memory.addTurn(userQuery: question, assistantResponse: answer, for: library)
        }

        let context = memory.contextInjection(for: library, query: "And how much is the pet deposit then?")
        let newest = try XCTUnwrap(context.range(of: "When does parking start?"), context)
        let first = try XCTUnwrap(context.range(of: "pet deposit?"), context)
        XCTAssertLessThan(first.lowerBound, newest.lowerBound, context)
        XCTAssertTrue(context.contains("User (1):"), context)
    }

    // MARK: - Follow-ups

    func testFollowUpsAreReadInOtherLanguages() {
        for question in [
            "Und wie lange dauert das genau?", "Et combien coûte la caution exactement ?",
            "¿Y cuánto cuesta el depósito?", "E il deposito cauzionale quanto è?", "Mas qual é o valor do aluguel?",
            "А какой размер залога по договору?", "それはいつまでですか", "那押金什么时候退还给租客？",
        ] {
            XCTAssertTrue(ConversationContextRules.pointsBack(question), question)
        }
    }

    func testQuestionsThatNameTheirSubjectStandAloneInEveryLanguage() {
        for question in [
            "Wie hoch ist die Kaution für die Wohnung?", "Quel est le montant de la caution ?", "保証期間は何年ですか",
            "押金什么时候退还给租客？", "MA security deposit law limits?", "Y axis label in the chart?",
        ] {
            XCTAssertFalse(ConversationContextRules.pointsBack(question), question)
        }
    }

    /// Japanese and Chinese leave "it" out, and their particles and verb endings are words to Apple's tokenizer.
    func testAShortQuestionThatNamesNothingPointsBackWithoutSpaces() {
        for question in [
            "いくらかかりますか", "いつ返ってきますか", "いつまでに支払わなければなりませんか", "もう少し詳しく説明していただけますか",
            "いつそれは終わりますか", "彼はいつ引っ越しますか", "什么时候能拿回来？", "需要多长时间", "他什么时候可以搬进这套公寓",
            "什麼時候可以拿回來",
        ] {
            XCTAssertTrue(ConversationContextRules.pointsBack(question), question)
        }
        for question in [
            "敷金はいくらですか", "敷金はいつ返ってきますか", "賃貸契約の敷金はいつ返ってきますか", "解約には何が必要ですか",
            "賃貸契約書の敷金の返還条件を教えてください", "租赁合同的押金是多少", "What does the word 押金 mean here?",
        ] {
            XCTAssertFalse(ConversationContextRules.pointsBack(question), question)
        }
    }

    // MARK: - Refusals

    func testARefusalIsReadInOtherLanguages() {
        for answer in [
            "In den Dokumenten steht dazu nichts.", "Ich konnte keine Angaben zur Kaution finden.",
            "Je n\u{2019}ai pas trouvé d'information sur la caution.", "Los documentos no contienen información sobre mascotas.",
            "Non ho trovato informazioni sulla cauzione.", "Não encontrei informações sobre o depósito.",
            "提供された文書には保証金に関する記載がありません。", "文档中没有提到押金。", "문서에 보증금에 대한 정보가 없습니다.",
            "申し訳ありませんが、文書には保証金に関する記載がありません。", "保証金に関する情報は文書に含まれていません。",
            "抱歉，在您的文件中没有找到相关信息。", "죄송하지만, 제공된 문서에서 보증금에 대한 정보를 찾을 수 없습니다.",
        ] {
            XCTAssertTrue(ConversationContextRules.refusesInItsOwnWords(answer), answer)
        }
    }

    func testAnAnswerThatSaysNoIsNotARefusal() {
        for answer in [
            "Der Mietvertrag erwähnt keine Haustiergebühr.", "Nein, die Dokumente enthalten keine Klausel.",
            "El contrato no menciona mascotas.", "No, los documentos no contienen esa cláusula.",
            "Le bail ne mentionne pas d'animaux.", "検査で欠陥は見つかりませんでした。", "合同没有提到宠物。",
            // About one kind of paper, or about something in the papers: a finding, not a refusal.
            "必要書類に印鑑証明書は含まれていません。", "提出する書類に印鑑証明書は含まれていません。", "申请文件中没有包含印章证明。",
            "제출 자료에 인감증명서는 포함되어 있지 않습니다.", "필요한 문서에는 인감증명서가 포함되어 있지 않습니다.",
            "提供された書類に不備は見つかりませんでした。", "文件中没有找到错误。", "문서에서 오류를 찾지 못했습니다.",
        ] {
            XCTAssertFalse(ConversationContextRules.refusesInItsOwnWords(answer), answer)
        }
    }
}
