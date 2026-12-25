//
//  Night591PendingAnswerTests.swift
//  OpenIntelligenceTests
//
//  The question the chat keeps until its answer is saved (5.9.1): what a failed save leaves, whose question Stop and
//  Clear Chat forget, when a Stop finishes an answer, and which words a Maximum run wrote. Not covered: a full disk, on
//  which the kept record may fail to be written too, and the relaunch itself.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591PendingAnswerTests: XCTestCase {
    private var before: PendingAnswerStore.Record?

    override func setUp() async throws {
        before = PendingAnswerStore.current
        PendingAnswerStore.clear()
    }

    override func tearDown() async throws {
        if let before { PendingAnswerStore.save(before) } else { PendingAnswerStore.clear() }
    }

    private let library = UUID()

    /// A Maximum question whose answer was written and not yet saved.
    private func keepWrittenAnswer() -> UUID {
        let question = UUID()
        PendingAnswerStore.save(
            PendingAnswerStore.Record(
                messageId: question, question: "When is rent due?", mode: RAGQualityMode.maximum.rawValue,
                containerId: library, askedAt: Date(), resumed: true))
        PendingAnswerStore.keepAnswer("On the first.", forQuestion: question, fromLongRun: true)
        return question
    }

    // MARK: A save that fails

    /// Through 5.9 the record was cleared whether or not the conversation was saved.
    func testAnAnswerThatCouldNotBeSavedIsKeptAndItsRunIsNotCountedAgain() throws {
        let question = keepWrittenAnswer()
        XCTAssertEqual(PendingAnswerStore.current?.maximumWroteIt, true)
        let (message, thread) = (UUID(), UUID())
        PendingAnswerStore.finish(
            question: question, answer: "On the first of the month.", message: message, threadId: thread, isSaved: false)
        let kept = try XCTUnwrap(PendingAnswerStore.current)
        XCTAssertEqual(kept.answer, "On the first of the month.")
        XCTAssertNil(kept.maximumWroteIt, "the chat counts the run right after this")
        XCTAssertTrue(kept.restoredNote.contains("couldn't save the conversation"), kept.restoredNote)

        // Its answer is shown after a relaunch, in whatever mode is picked then, and though it was asked twice.
        XCTAssertNotNil(
            PendingAnswerStore.resumable(
                kept, lastMessageId: question, lastMessageIsQuestion: true, containerId: library, mode: .standard))

        PendingAnswerStore.forgetOnceSaved { _ in false }
        XCTAssertNotNil(PendingAnswerStore.current)
        PendingAnswerStore.forgetOnceSaved { $0 == message }
        XCTAssertNil(PendingAnswerStore.current, "a later save holds it")
    }

    func testAnAnswerThatWasSavedIsForgotten() {
        let question = keepWrittenAnswer()
        PendingAnswerStore.finish(
            question: UUID(), answer: "Another.", message: UUID(), threadId: nil, isSaved: true)
        XCTAssertEqual(PendingAnswerStore.current?.messageId, question, "another question's answer")
        PendingAnswerStore.finish(
            question: question, answer: "On the first.", message: UUID(), threadId: nil, isSaved: true)
        XCTAssertNil(PendingAnswerStore.current)
    }

    /// The question is in the same save as its answer, so it can be missing after the relaunch too.
    func testTheQuestionIsPutBackOnlyInItsOwnConversation() throws {
        let question = keepWrittenAnswer()
        let thread = UUID()
        func putBack(_ messages: [UUID], _ open: UUID?, _ container: UUID) -> ChatMessage? {
            PendingAnswerStore.unsavedQuestion(
                PendingAnswerStore.current, among: messages, threadId: open, containerId: container)
        }
        XCTAssertNil(putBack([], nil, library), "nothing failed to save")
        PendingAnswerStore.finish(
            question: question, answer: "On the first.", message: UUID(), threadId: thread, isSaved: false)
        let asked = try XCTUnwrap(putBack([UUID()], thread, library))
        XCTAssertEqual(asked.id, question)
        XCTAssertEqual(asked.role, .user)
        XCTAssertEqual(asked.content, "When is rent due?")
        XCTAssertNotNil(putBack([], nil, library), "its conversation was never saved, so an empty one opens")
        XCTAssertNil(putBack([question], thread, library), "it's there")
        XCTAssertNil(putBack([UUID()], UUID(), library), "another conversation is open")
        XCTAssertNil(putBack([], nil, UUID()), "another library is open")
    }

    /// The engine's own word on whether a save worked. A file where the library's folder goes makes it fail.
    func testTheEngineKnowsASaveThatFailed() throws {
        try skipWhereTheLibraryIsAPersons()
        keepTheAppsSavedImportQueue()
        let root = EvidenceThreadStore.defaultRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = root.appendingPathComponent(library.uuidString)
        try Data("in the way".utf8).write(to: folder)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }

        let engine = RAGService()
        let asked = ChatMessage(role: .user, content: "When is rent due?")
        let answer = ChatMessage(role: .assistant, content: "On the first.")
        let thread = engine.persistChatHistory([asked, answer], for: library)
        XCTAssertFalse(engine.isSaved(answer.id), "the save can't have worked")

        try FileManager.default.removeItem(at: folder)
        engine.persistChatHistory([asked, answer], for: library, threadId: thread)
        XCTAssertTrue(engine.isSaved(answer.id))
        XCTAssertFalse(engine.isSaved(UUID()))
    }

    // MARK: Another window's question

    func testAWindowForgetsOnlyItsOwnQuestion() {
        let question = keepWrittenAnswer()
        let windows = QuestionsBeingAnswered()
        let (first, second) = (UUID(), UUID())
        windows.begin(question, in: first)
        PendingAnswerStore.clear { windows.isAnswered($0, in: second) }
        XCTAssertEqual(PendingAnswerStore.current?.messageId, question, "the second window's Stop")
        PendingAnswerStore.clear { windows.isAnswered($0, in: first) }
        XCTAssertNil(PendingAnswerStore.current)
    }

    // MARK: Stop

    func testAnAnswerWhoseLastWordsAreStillBeingDrawnIsComplete() {
        func complete(_ finished: Bool, drawn: String, waiting: String, processing: Bool = true) -> Bool {
            ChatScreen.isAnswerTextComplete(
                isProcessing: processing, isStreamFinished: finished, drawn: drawn, waiting: waiting)
        }
        XCTAssertTrue(complete(true, drawn: "On the", waiting: " first."), "Stop here used to cut the sources off")
        XCTAssertTrue(complete(true, drawn: "", waiting: "On the first."))
        XCTAssertTrue(complete(true, drawn: "On the first.", waiting: ""))
        XCTAssertFalse(complete(false, drawn: "On the", waiting: " first."), "more is coming")
        XCTAssertFalse(complete(true, drawn: "", waiting: ""), "nothing was written")
        XCTAssertFalse(complete(true, drawn: "On the first.", waiting: "", processing: false))
    }

    /// Stop and Clear Chat themselves, read from the source, since pressing either takes a running answer.
    func testStopFinishesACompleteAnswerAndNeitherForgetsEveryWindowsQuestion() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent(
            "OpenIntelligence/Features/Chat/Conversation/ChatScreen+Actions.swift")
        guard let source = try? String(contentsOf: file, encoding: .utf8) else {
            throw XCTSkip("The source isn't reachable from here")
        }
        XCTAssertFalse(source.contains("PendingAnswerStore.clear()"))
        let stop = try XCTUnwrap(source.components(separatedBy: "func stopGeneration()").last)
        let cancel = try XCTUnwrap(stop.range(of: "cancelInFlightQueryWork()"))
        let beforeCancel = stop[..<cancel.lowerBound]
        for step in ["if isAnswerTextComplete {", "flushStreamingBufferToVisibleText()", "ragService.finishAnswerNow()"] {
            XCTAssertTrue(beforeCancel.contains(step), step)
        }
    }

    // MARK: What a long run wrote

    @MainActor private final class Marks { var seen: [Bool] = [] }

    /// A Maximum question handed to Standard streams outside the orchestrator, so its words carry no mark, whatever an
    /// earlier run or another window left in the engine.
    func testOnlyWordsWrittenInsideALongRunAreMarked() async throws {
        let marks = Marks()
        let handler: LLMStreamHandler = { event in
            await MainActor.run { marks.seen.append(event.isFromLongRun) }
        }
        func waitForMarks(_ count: Int) async throws {
            for _ in 0..<150 where marks.seen.count < count { try await Task.sleep(for: .milliseconds(20)) }
        }
        LLMStreamingContext.$handler.withValue(handler) { LLMStreamingContext.emit(text: "On", isFinal: false) }
        try await waitForMarks(1)
        LLMStreamingContext.$finalAnswerHandler.withValue(handler) {
            LLMStreamingContext.$handler.withValue(LLMStreamingContext.answerHandler) {
                LLMStreamingContext.emit(text: "On", isFinal: false)
            }
        }
        try await waitForMarks(2)
        XCTAssertEqual(marks.seen, [false, true])

        let question = keepWrittenAnswer()
        PendingAnswerStore.keepAnswer("On the first.", forQuestion: question)
        XCTAssertEqual(PendingAnswerStore.current?.maximumWroteIt, false, "Standard wrote it")
    }
}
