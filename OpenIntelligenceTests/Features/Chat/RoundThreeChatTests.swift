//
//  RoundThreeChatTests.swift
//  OpenIntelligenceTests
//
//  What a review of round two found in Chat on 2026-12-24: Stop in one window ended the long answer of another, the plans
//  screen counted a conversation the limit leaves out, and Maximum kept a paragraph written again after a list. Runs on
//  engines of its own in the app the suite runs in, with conversations it makes and removes. Not covered, since each needs
//  the chat on screen: a menu bar question asked in another library, the follow-up suggestions, Go Deeper.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundThreeChatTests: XCTestCase {
    // MARK: Stop, New Chat and Clear Chat

    func testStoppingInOneWindowLeavesTheLongAnswerOfAnother() {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        let run = Task<RAGResponse, Error> {
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        }
        engine.activeAgenticTask = run
        let screen = ChatScreen(ragService: engine)
        let answer = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
        defer {
            ChatScreen.longAnswer = nil
            run.cancel()
            answer.cancel()
        }

        ChatScreen.longAnswer = ChatScreen.LongAnswer(
            window: UUID(), session: UUID(), task: answer, windowIsOpen: { true })
        screen.endEngineRun()
        XCTAssertFalse(run.isCancelled, "the other window's answer was ended")
        XCTAssertNotNil(engine.activeAgenticTask)

        ChatScreen.longAnswer = nil
        screen.endEngineRun()
        XCTAssertTrue(run.isCancelled, "with no other window's answer, the run is this window's")
        XCTAssertNil(engine.activeAgenticTask)
    }

    // MARK: The plan's count

    func testThePlansScreenCountsTheConversationsTheLimitCounts() throws {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        let library = UUID()
        let older = AppSupportPaths.chatHistoryURL(containerId: library)
        defer {
            for thread in engine.listThreads(for: library) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: library)
            }
            try? FileManager.default.removeItem(at: older)
            UserDefaults.standard.removeObject(forKey: "chatFromBefore44.\(library.uuidString)")
        }
        let asked = Date(timeIntervalSinceNow: -9_000)
        try JSONEncoder().encode([ChatMessage(role: .user, content: "What is the warranty?", timestamp: asked)])
            .write(to: older, options: .atomic)
        for question in ["First", "Second"] {
            engine.persistChatHistory([ChatMessage(role: .user, content: question)], for: library, threadId: UUID())
        }

        XCTAssertEqual(engine.listThreads(for: library).count, 3, "the chat from before 4.4 is listed")
        XCTAssertEqual(engine.countedThreadCount(for: library), 2)
    }

    // MARK: A paragraph written again

    private let warranty =
        "The standard warranty covers parts and labor for the period stated in the agreement, provided that the equipment "
        + "was serviced on schedule"
    private let rent = "The tenant pays rent on the first of the month."

    func testMaximumDropsAParagraphWrittenAgainAfterAList() {
        let engine = RAGService()
        let orchestrator = AgenticOrchestrator(ragService: engine)
        for list in ["Key terms:\n- Term: two years\n- Deposit: $500", "Key terms:\n\n- Term: two years"] {
            XCTAssertEqual(
                orchestrator.deduplicateSynthesizedAnswer("\(warranty) [S1].\n\n\(list)\n\n\(warranty) [S2]."),
                "\(warranty) [S1].\n\n\(list)")
        }
    }

    func testMaximumKeepsWhatIsAnotherFact() {
        let engine = RAGService()
        let orchestrator = AgenticOrchestrator(ragService: engine)
        for answer in [
            // Another figure at the end, under a list item.
            "\(warranty), and lasts 2 years.\n\n- Model B\n\n\(warranty), and lasts 3 years.",
            // Right under a label, which is what the label is for.
            "\(rent) [S1]\n\nLease B:\n\n\(rent) [S2]",
            "1. Lease A\n\n\(rent) [S1]\n\n2. Lease B\n\n\(rent) [S2]",
            "- No pets\n- No smoking\n\nLease B:\n\n- No pets\n- No smoking",
        ] {
            XCTAssertEqual(orchestrator.deduplicateSynthesizedAnswer(answer), answer)
        }
    }
}
