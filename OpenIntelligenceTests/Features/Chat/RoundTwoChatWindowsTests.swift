//
//  RoundTwoChatWindowsTests.swift
//  OpenIntelligenceTests
//
//  Two windows on one conversation, found wrong on 2026-12-24: while the first wrote an answer, the second said "This
//  answer didn't finish." and offered to ask the question again. Tests which window may offer that; not covered: the
//  windows themselves.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoChatWindowsTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()

    func testAQuestionBeingAnsweredIsOfferedAgainOnlyWhereItWasAsked() {
        let questions = QuestionsBeingAnswered()
        let question = UUID()
        XCTAssertFalse(questions.isAnswered(question, outside: second), "nothing is running")
        questions.begin(question, in: first)
        XCTAssertTrue(questions.isAnswered(question, outside: second))
        XCTAssertFalse(questions.isAnswered(question, outside: first), "its own window knows by itself")
        XCTAssertFalse(questions.isAnswered(UUID(), outside: second), "another question")
    }

    func testAnAnswerThatEndedLeavesTheQuestionToEveryWindow() {
        let questions = QuestionsBeingAnswered()
        let stopped = UUID()
        let running = UUID()
        questions.begin(stopped, in: first)
        questions.begin(running, in: second)
        questions.end(stopped)
        questions.end(stopped)
        XCTAssertFalse(questions.isAnswered(stopped, outside: second))
        XCTAssertTrue(questions.isAnswered(running, outside: first), "the other window's goes on")
    }
}
