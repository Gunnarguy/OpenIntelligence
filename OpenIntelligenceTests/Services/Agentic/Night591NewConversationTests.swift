//
//  Night591NewConversationTests.swift
//  OpenIntelligenceTests
//
//  A new conversation started before the last answer's turn was recorded (5.9.1).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591NewConversationTests: XCTestCase {
    /// Through 5.9 the turn was added after the clear, and the new conversation's first question was asked with it.
    func testATurnFromBeforeAClearIsLeftOut() async {
        let library = UUID()
        let memory = ConversationMemoryService.shared
        defer { memory.removeMemory(for: library) }

        let whenAnswered = memory.clearCount(for: library)
        memory.clearMemory(for: library)
        await memory.addTurn(
            userQuery: "What is the notice period?", assistantResponse: "Sixty days.", for: library,
            clearCount: whenAnswered)
        XCTAssertTrue(memory.memory(for: library).recentTurns.isEmpty)

        await memory.addTurn(
            userQuery: "And the deposit?", assistantResponse: "500 dollars.", for: library,
            clearCount: memory.clearCount(for: library))
        XCTAssertEqual(memory.memory(for: library).recentTurns.map(\.userQuery), ["And the deposit?"])
    }
}
