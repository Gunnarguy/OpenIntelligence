//
//  RoundTwoConnectChatTests.swift
//  OpenIntelligenceTests
//
//  What the second round's areas needed from each other in Chat, found wrong on 2026-12-24: a Deep Think question in one
//  window ended the one being answered in another, a New Chat left empty in another window opened at the next launch,
//  signs between digits went missing in exports and sources, and an action's engine stayed in memory. Not covered: the
//  windows themselves, the Mac's sidebar and which iPad window takes a request.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoConnectChatTests: XCTestCase {
    // MARK: A long answer in another window

    private let first = UUID()
    private let second = UUID()

    private func longAnswer(windowIsOpen: Bool = true) -> ChatScreen.LongAnswer {
        ChatScreen.LongAnswer(
            window: first, session: UUID(), task: Task { try? await Task.sleep(for: .seconds(60)) },
            windowIsOpen: { windowIsOpen })
    }

    func testALongAnswerHoldsBackOnlyTheOtherWindows() {
        let answer = longAnswer()
        XCTAssertTrue(answer.isBeingWritten(outside: second))
        XCTAssertFalse(answer.isBeingWritten(outside: first), "a window may replace its own answer")
        answer.task.cancel()
        XCTAssertFalse(answer.isBeingWritten(outside: second), "it was stopped")
    }

    func testTheAnswerOfAClosedWindowHoldsNothingBack() {
        let answer = longAnswer(windowIsOpen: false)
        XCTAssertFalse(answer.isBeingWritten(outside: second))
        answer.task.cancel()
    }

    // MARK: A New Chat left empty in another window

    func testAQuestionInOneWindowForgetsTheEmptyNewChatOfAnother() throws {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        let library = UUID()
        defer {
            UserDefaults.standard.removeObject(forKey: RAGService.unsavedNewThreadKey(library))
            for thread in engine.listThreads(for: library) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: library)
            }
        }
        let question = ChatMessage(role: .user, content: "First window")
        let asked = engine.persistChatHistory([question], for: library)
        try engine.createNewThread(for: library)
        XCTAssertNotNil(RAGService.unsavedNewThread(for: library, savedThreadIds: [asked]), "the New Chat is kept")

        engine.persistChatHistory(
            [question, ChatMessage(role: .assistant, content: "Its answer")], for: library, threadId: asked)

        XCTAssertNil(
            RAGService.unsavedNewThread(for: library, savedThreadIds: [asked]),
            "the next launch opened the empty one, not the conversation asked in since")
    }

    // MARK: Signs between digits

    private let signs = ["Take 5~10 mg, then 20~30 mg", "2*3*4 is 24"]

    func testAnExportAndAClaimKeepTheSignsBetweenDigits() {
        for text in signs {
            XCTAssertEqual(ConversationExporter.plain(text), text)
            XCTAssertEqual(String(GroundedAnswerView.inlineMarkdown(text).characters), text)
        }
        XCTAssertEqual(ConversationExporter.plain("**60 days**, 5~10 mg, 20~30 mg"), "60 days, 5~10 mg, 20~30 mg")
    }

    func testAWebAddressIsLeftAsItIs() {
        for address in [
            "https://example.com/2024~2025/a", "https://example.com/1*2*3", "HTTP://example.com/1~2",
            "www.example.com/1*2",
        ] {
            XCTAssertEqual(InlineMarkdownSigns.escapingBetweenDigits("See \(address)"), "See \(address)")
        }
        XCTAssertEqual(
            InlineMarkdownSigns.escapingBetweenDigits("See https://example.com/1~2 and 2*3*4"),
            #"See https://example.com/1~2 and 2\*3\*4"#, "what follows the address is still escaped")
    }

    // MARK: An action's engine

    private final class StandInModel: LLMService {
        var toolHandler: RAGToolHandler?
        var isAvailable: Bool { true }
        var modelName: String { "Stand-in" }
        func generate(prompt: String, context: String?, config: InferenceConfig) async throws -> LLMResponse {
            throw LLMError.modelUnavailable
        }
    }

    /// Apple's model is connected to the engine that holds it, as here. The question names a document no library has, so
    /// it ends before any model is asked. The engine is held weakly, so anything that still holds it shows.
    func testAnActionLetsGoOfItsEngineWhenItsQuestionEnds() async throws {
        keepTheAppsSavedImportQueue()
        let model = StandInModel()
        weak var engine: RAGService?
        var enginesMade = 0
        AskActionRunner.makeEngine = {
            let made = RAGService(llmService: model)
            model.toolHandler = made
            engine = made
            enginesMade += 1
            return made
        }
        addTeardownBlock { @MainActor in AskActionRunner.makeEngine = { RAGService() } }

        let outcome = try? await AskActionRunner.ask("How much is the rent?", mode: .standard, documentIds: [UUID()])

        XCTAssertNil(outcome)
        XCTAssertEqual(enginesMade, 1)
        // What an engine starts when it is made, reading the documents and the open library's analysis, holds it until done.
        for _ in 0..<600 where engine != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(model.toolHandler, "the engine and its model hold each other")
        XCTAssertNil(engine, "the action's engine is still in memory")
    }
}
