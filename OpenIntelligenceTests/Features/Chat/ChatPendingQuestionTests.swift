//
//  ChatPendingQuestionTests.swift
//  OpenIntelligenceTests
//
//  A question is forgotten when its own answer is saved. Through 5.9 its record stayed, so the next launch could ask a
//  question again that had been stopped or answered.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ChatPendingQuestionTests: XCTestCase {
    /// The record sits in the app's defaults, so what was there is put back.
    private var before: PendingAnswerStore.Record?

    override func setUp() async throws {
        before = PendingAnswerStore.current
    }

    override func tearDown() async throws {
        if let before { PendingAnswerStore.save(before) } else { PendingAnswerStore.clear() }
    }

    func testAnAnswerForgetsItsOwnQuestionOnly() {
        let asked = PendingAnswerStore.Record(
            messageId: UUID(), question: "When is rent due?", mode: RAGQualityMode.standard.rawValue, containerId: UUID(),
            askedAt: Date(), resumed: false)
        PendingAnswerStore.save(asked)
        PendingAnswerStore.clear(question: UUID())
        XCTAssertEqual(PendingAnswerStore.current?.messageId, asked.messageId, "an earlier answer leaves a newer question")
        PendingAnswerStore.clear(question: asked.messageId)
        XCTAssertNil(PendingAnswerStore.current)
    }
}
