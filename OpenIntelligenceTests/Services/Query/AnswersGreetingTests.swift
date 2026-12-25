//
//  AnswersGreetingTests.swift
//  OpenIntelligenceTests
//
//  A greeting with a word or two more is still a greeting, and never one with a question in it (found 2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersGreetingTests: XCTestCase {

    func testAGreetingWithSmallTalkSkipsTheDocuments() {
        for greeting in [
            "Hi there", "Thanks, that helps", "Thank you so much!", "Hi, how are you?", "Good morning",
            "What\u{2019}s your name?", "Thanks for the help", "Great, thanks",
        ] {
            XCTAssertTrue(QueryExecutionPlannerService.isConversational(greeting), greeting)
        }
    }

    func testAnythingThatAsksReadsTheDocuments() {
        for question in [
            "hi, what is the deposit?", "Thanks. Who pays the deposit?", "Help with the lease", "Is it all there?",
            "hi-fi", "Goodbye clause", "Good", "that", "Thank you letter from the landlord",
        ] {
            XCTAssertFalse(QueryExecutionPlannerService.isConversational(question), question)
        }
    }
}
