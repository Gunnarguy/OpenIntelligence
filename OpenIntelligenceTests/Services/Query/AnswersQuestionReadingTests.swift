//
//  AnswersQuestionReadingTests.swift
//  OpenIntelligenceTests
//
//  How a question is read before anything is searched, and what is suggested after it (found 2026-12-24). Rules that
//  matched pieces of words took "history" for a greeting and "a cancelled lease" for a question about an LED.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersQuestionReadingTests: XCTestCase {

    func testOnlyAWholeGreetingSkipsTheDocuments() {
        for greeting in ["Hi", "hello!", "Thanks"] {
            XCTAssertTrue(QueryExecutionPlannerService.isConversational(greeting), greeting)
        }
        for question in ["history", "Highlights of the report", "hi, what is the deposit?", "Thanksgiving menu"] {
            XCTAssertFalse(QueryExecutionPlannerService.isConversational(question), question)
        }
    }

    func testAnOrdinaryQuestionIsNotAboutALight() {
        for question in [
            "What is the effect of controlled breathing compared with usual care?",
            "What is the required deposit for a cancelled lease?",
            "What is covered if my flight is cancelled?",
        ] {
            XCTAssertFalse(EvidenceScoringPolicyService.isStateLookupQuery(question), question)
        }
        XCTAssertEqual(
            QueryEnhancementService().classifyAnswerIntent(
                "Compare controlled breathing with usual care: what is the measured difference?"), .compare)
    }

    func testAQuestionAboutALightStillIs() {
        for question in [
            "What does the flashing red light mean?", "What do two amber LEDs indicate?",
            "What does a solid blue status indicator mean?", "What does the blinking headlight mean?",
        ] {
            XCTAssertTrue(EvidenceScoringPolicyService.isStateLookupQuery(question), question)
            XCTAssertEqual(QueryEnhancementService().classifyAnswerIntent(question), .lookup, question)
        }
    }

    func testAFollowUpIsNotKeptForTheSameWordsLater() {
        XCTAssertTrue(ConversationContextRules.searchNeedsConversation("How long does it last?", hasConversation: true))
        XCTAssertFalse(ConversationContextRules.searchNeedsConversation("How long does it last?", hasConversation: false))
        XCTAssertFalse(
            ConversationContextRules.searchNeedsConversation(
                "Who owns Project M1 and what is its reporting deadline?", hasConversation: true))
    }

    func testEverySuggestionFromAnAnswerCanBeShownAndAsked() async {
        let answer = """
            ## Pet deposit
            The lease says "refundable pet deposit" and does not mention cats.
            **Move-out inspection**
            """
        let suggestions = await SmartReplyService.shared.followUpsFromAnswerShape(answer: answer, queryTerms: [])
        XCTAssertFalse(suggestions.isEmpty)
        for suggestion in suggestions {
            let usable = await SmartReplyService.shared.isUsableSuggestionText(suggestion.text)
            XCTAssertTrue(usable, suggestion.text)
            XCTAssertFalse(suggestion.text.contains("other libraries"), suggestion.text)
        }
    }

    func testTwoPhotosAskTwoQuestions() {
        let pump = VisualSearchIntent.question(forPhotoText: "Pump MX450\nMade in Ohio")
        let bill = VisualSearchIntent.question(forPhotoText: "Water bill, account 7781-B")
        XCTAssertNotEqual(pump, bill)
        XCTAssertTrue(pump.contains("mx450"), pump)
        XCTAssertTrue(bill.contains("7781-b"), bill)
        XCTAssertTrue(VisualSearchIntent.question(forPhotoText: "42").contains("42"))
    }
}
