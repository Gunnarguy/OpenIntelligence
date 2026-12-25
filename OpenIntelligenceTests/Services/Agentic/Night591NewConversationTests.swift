//
//  Night591NewConversationTests.swift
//  OpenIntelligenceTests
//
//  A new conversation started while an answer to the one before it was still being written, or right after it (5.9.1).
//  The first is asked through the engine, with an empty library and a stand-in model.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591NewConversationTests: XCTestCase {
    private final class StandInModel: LLMService {
        var toolHandler: RAGToolHandler?
        var isAvailable: Bool { true }
        var modelName: String { "Stand-in" }
        /// What another window does while this answer is written.
        var meanwhile: () -> Void = {}
        func generate(prompt: String, context: String?, config: InferenceConfig) async throws -> LLMResponse {
            meanwhile()
            return LLMResponse(
                text: "Hello. Ask me about your documents.", tokensGenerated: 6, timeToFirstToken: 0.01, totalTime: 0.01,
                modelName: modelName, toolCallsMade: 0)
        }
    }

    private func makeEmptyLibrary() throws -> UUID {
        keepTheAppsSavedImportQueue()
        let tierKey = "entitlement.activeTier"
        let savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        addTeardownBlock { UserDefaults.standard.set(savedTier, forKey: tierKey) }
        let libraries = IntentSupport.libraries()
        let empty = try libraries.createContainer(name: "Empty library \(UUID().uuidString.prefix(8))").id
        addTeardownBlock { @MainActor in libraries.deleteContainer(id: empty) }
        return empty
    }

    /// Through 5.9 the answer was added to the new conversation, whose first question was then asked with it.
    func testAnAnswerFromBeforeANewConversationIsNotAddedToIt() async throws {
        let library = try makeEmptyLibrary()
        let memory = ConversationMemoryService.shared
        let model = StandInModel()
        let engine = RAGService(llmService: model)
        func turns() -> [String] { memory.memory(for: library).recentTurns.map(\.userQuery) }

        model.meanwhile = { memory.clearMemory(for: library) }
        _ = try await engine.query("hi", containerId: library, qualityModeOverride: .standard)
        XCTAssertNotNil(memory.clearCounts[library], "the stand-in model wasn't asked")

        model.meanwhile = {}
        _ = try await engine.query("Thanks!", containerId: library, qualityModeOverride: .standard)
        // Each turn is added a moment after its answer.
        for _ in 0..<100 where !turns().contains("Thanks!") { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(turns(), ["Thanks!"])
    }

    /// One started right after the answer, before its turn is added.
    func testATurnFromBeforeAClearIsLeftOut() async {
        let library = UUID()
        let memory = ConversationMemoryService.shared
        defer { memory.removeMemory(for: library) }

        let whenAsked = memory.clearCounts[library, default: 0]
        memory.clearMemory(for: library)
        await memory.addTurn(
            userQuery: "What is the notice period?", assistantResponse: "Sixty days.", for: library,
            clearCount: whenAsked)
        XCTAssertTrue(memory.memory(for: library).recentTurns.isEmpty)

        await memory.addTurn(
            userQuery: "And the deposit?", assistantResponse: "500 dollars.", for: library,
            clearCount: memory.clearCounts[library])
        XCTAssertEqual(memory.memory(for: library).recentTurns.map(\.userQuery), ["And the deposit?"])
    }
}
