//
//  StorageConversationTests.swift
//  OpenIntelligenceTests
//
//  How a conversation is kept (`RAGService.persistChatHistory`, `loadThread`) and what makes a question's saved search
//  fresh, all found wrong on 2026-12-24 in 5.9's code: a conversation lost its oldest messages past 200 and took its
//  title from what was left, its Date Created was the time of its last save, opening another conversation kept the
//  previous one's turns, and a question asked again ignored a moved Exact Words and Meaning slider. Runs on an engine of
//  its own, in libraries no one has. Not covered: the chat screen's own list, which is by hand.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class StorageConversationTests: XCTestCase {
    private var engine: RAGService!
    private var used: [UUID] = []

    override func setUp() async throws {
        engine = RAGService()
    }

    override func tearDown() async throws {
        for library in used {
            for thread in engine.listThreads(for: library) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: library)
            }
            ConversationMemoryService.shared.removeMemory(for: library)
        }
        engine = nil
    }

    private func library() -> UUID {
        let id = UUID()
        used.append(id)
        return id
    }

    func testALongConversationKeepsItsFirstMessagesAndItsTitle() throws {
        let library = library()
        let messages = (0..<250).map { number in
            ChatMessage(role: number.isMultiple(of: 2) ? .user : .assistant, content: "Message \(number)")
        }

        let id = engine.persistChatHistory(messages, for: library)

        let saved = try engine.threadStore.getThread(id: id, containerId: library)
        XCTAssertEqual(saved.messages.map(\.content), messages.map(\.content))
        XCTAssertEqual(saved.title, "Message 0")
    }

    func testAConversationKeepsTheDateItBegan() throws {
        let library = library()
        let began = Date(timeIntervalSinceNow: -86_400)
        var messages = [ChatMessage(role: .user, content: "Yesterday's question", timestamp: began)]
        let id = engine.persistChatHistory(messages, for: library)

        messages.append(ChatMessage(role: .assistant, content: "Today's answer"))
        XCTAssertEqual(engine.persistChatHistory(messages, for: library), id)

        let saved = try engine.threadStore.getThread(id: id, containerId: library)
        XCTAssertEqual(saved.createdAt.timeIntervalSince(began), 0, accuracy: 1)
        XCTAssertGreaterThan(saved.updatedAt.timeIntervalSince(began), 80_000)
    }

    func testOpeningAnotherConversationForgetsTheTurnsOfTheOneBefore() async throws {
        let library = library()
        let first = engine.persistChatHistory([ChatMessage(role: .user, content: "About the boiler")], for: library)
        try engine.createNewThread(for: library)
        let second = engine.persistChatHistory([ChatMessage(role: .user, content: "About the lease")], for: library)
        XCTAssertNotEqual(first, second)
        let memory = ConversationMemoryService.shared
        await memory.addTurn(userQuery: "About the lease", assistantResponse: "It ends in May.", for: library)

        // The open conversation, opened again, keeps its turns.
        _ = engine.loadThread(second, for: library)
        XCTAssertEqual(memory.memory(for: library).recentTurns.count, 1)

        XCTAssertEqual(engine.loadThread(first, for: library).map(\.content), ["About the boiler"])
        XCTAssertTrue(memory.memory(for: library).recentTurns.isEmpty, "the lease's turn stayed for the boiler's questions")
    }

    func testMovingTheSearchWeightsGivesAQuestionAFreshSearch() {
        func key(_ weights: (meaning: Float, words: Float)?) -> String {
            RAGService.queryCacheKey(
                "how much is the deposit", documents: [(UUID(uuidString: "7B0C1C1E-6A0B-4B53-9D1F-0C6E4F3B2A10")!, 12)],
                embeddingProviderId: "coreml_sentence_embedding", dimension: 384, weights: weights)
        }
        XCTAssertEqual(key((0.7, 0.3)), key((0.7, 0.3)))
        XCTAssertNotEqual(key((0.7, 0.3)), key((0.4, 0.6)))
        XCTAssertNotEqual(key(nil), key((0.7, 0.3)))
    }
}
