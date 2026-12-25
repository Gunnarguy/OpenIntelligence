//
//  Night591UnsavedAnswerTests.swift
//  OpenIntelligenceTests
//
//  Answers the app wrote and never saved, because it closed or the disk was full (5.9.1). Each goes back into the
//  conversation it was asked in, once, and never into a deleted one. Through the first 5.9.1 builds it went into any
//  empty conversation, one record was kept for the whole device, Go Deeper kept none, and deleting a conversation or a
//  library left its question and answer in the app's settings file. Not covered: the relaunch itself. A record saved
//  here without being asked stands for one an earlier run left.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591UnsavedAnswerTests: XCTestCase {
    private var engine: RAGService!
    private var library: UUID!
    private var before: [PendingAnswerStore.Record] = []

    override func setUp() async throws {
        try skipWhereTheLibraryIsAPersons()
        keepTheAppsSavedImportQueue()
        before = PendingAnswerStore.records
        PendingAnswerStore.clear()
        engine = RAGService()
        let tierKey = "entitlement.activeTier"
        let savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        defer { UserDefaults.standard.set(savedTier, forKey: tierKey) }
        library = try engine.containerService.createContainer(
            name: "Unsaved \(UUID().uuidString.prefix(8))", embeddingDim: 384
        ).id
    }

    override func tearDown() async throws {
        guard let engine, let library else { return }
        engine.containerService.deleteContainer(id: library)
        PendingAnswerStore.clear()
        before.forEach(PendingAnswerStore.save)
        self.engine = nil
    }

    private func message(_ role: ChatMessage.Role, _ text: String, _ seconds: TimeInterval) -> ChatMessage {
        ChatMessage(role: role, content: text, timestamp: Date(timeIntervalSinceNow: seconds))
    }

    private func contents(_ thread: UUID) throws -> [String] {
        try engine.threadStore.getThread(id: thread, containerId: library).messages.map(\.content)
    }

    private func record(
        _ question: ChatMessage, in thread: UUID?, answer: String? = nil, unsaved: UUID? = nil, deepens: UUID? = nil,
        askedAt: Date = Date(timeIntervalSinceNow: -60)
    ) -> PendingAnswerStore.Record {
        PendingAnswerStore.Record(
            messageId: question.id, question: question.content, mode: RAGQualityMode.deepThink.rawValue,
            containerId: library, askedAt: askedAt, resumed: false, answer: answer, unsavedMessage: unsaved,
            threadId: thread, deepens: deepens)
    }

    // MARK: Its own conversation

    func testAnAnswerGoesIntoItsOwnConversationOnceWhateverIsOpen() throws {
        let question = message(.user, "When is rent due?", -60)
        let own = engine.persistChatHistory([question], for: library)
        try engine.createNewThread(for: library)
        let open = engine.activeThreadIds[library]
        PendingAnswerStore.save(record(question, in: own, answer: "On the first."))

        let putBack = engine.putBackUnsavedAnswers()

        XCTAssertEqual(putBack.map(\.messageId), [question.id])
        let expected = ["When is rent due?", "On the first." + PendingAnswerStore.Record.closedNote]
        XCTAssertEqual(try contents(own), expected)
        XCTAssertEqual(engine.activeThreadIds[library], open, "it opened another conversation")
        XCTAssertEqual(engine.chatHistory(for: library).count, 0, "it went into the empty conversation that was open")
        XCTAssertTrue(PendingAnswerStore.records.isEmpty)
        XCTAssertTrue(engine.putBackUnsavedAnswers().isEmpty)
        XCTAssertEqual(try contents(own), expected)
    }

    /// The question is in the same save as its conversation, so both can be missing.
    func testAConversationThatWasNeverSavedIsMadeAgain() throws {
        let question = message(.user, "When is rent due?", -60)
        let (own, answer) = (UUID(), UUID())
        PendingAnswerStore.save(record(question, in: own, answer: "On the first.", unsaved: answer))
        XCTAssertEqual(engine.putBackUnsavedAnswers().count, 1)
        let made = try engine.threadStore.getThread(id: own, containerId: library)
        XCTAssertEqual(made.title, "When is rent due?")
        XCTAssertEqual(made.messages.map(\.id), [question.id, answer])
        XCTAssertEqual(made.messages.last?.content, "On the first." + PendingAnswerStore.Record.unsavedNote)
    }

    /// The answer went into the open conversation in memory, and the next look took it for saved: its record was gone and
    /// the file never had it.
    func testOnAFullDiskTheRecordStaysUntilTheAnswerIsSaved() throws {
        let question = message(.user, "When is rent due?", -60)
        let own = engine.persistChatHistory([question], for: library)
        // A folder nothing can be written to stands for the full disk.
        let folder = EvidenceThreadStore.defaultRoot().appendingPathComponent(library.uuidString, isDirectory: true)
        func setWritable(_ writable: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: folder.path)
        }
        try setWritable(false)
        defer { try? setWritable(true) }
        PendingAnswerStore.save(record(question, in: own, answer: "On the first.", unsaved: UUID()))
        for _ in 0..<3 {
            XCTAssertTrue(engine.putBackUnsavedAnswers().isEmpty)
            XCTAssertEqual(PendingAnswerStore.records.map(\.messageId), [question.id], "the only copy of the answer is gone")
        }
        XCTAssertEqual(try contents(own), ["When is rent due?"])
        try setWritable(true)
        XCTAssertEqual(engine.putBackUnsavedAnswers().map(\.messageId), [question.id])
        XCTAssertEqual(try contents(own), ["When is rent due?", "On the first." + PendingAnswerStore.Record.unsavedNote])
        XCTAssertTrue(PendingAnswerStore.records.isEmpty)
    }

    func testADeletedConversationTakesNothing() throws {
        let question = message(.user, "When is rent due?", -60)
        let own = engine.persistChatHistory([question], for: library)
        engine.deleteConversation(own, in: library)
        // As when another device deleted it.
        PendingAnswerStore.save(record(question, in: own, answer: "On the first."))
        XCTAssertTrue(engine.putBackUnsavedAnswers().isEmpty)
        XCTAssertTrue(engine.listThreads(for: library).isEmpty)
        XCTAssertTrue(PendingAnswerStore.records.isEmpty)
    }

    func testAQuestionAnsweredOrTakenOutSinceIsLeftAsItIs() throws {
        let question = message(.user, "When is rent due?", -60)
        let own = engine.persistChatHistory([question, message(.assistant, "On the first.", -50)], for: library)
        PendingAnswerStore.save(record(question, in: own, answer: "An earlier try."))
        XCTAssertTrue(engine.putBackUnsavedAnswers().isEmpty)
        XCTAssertEqual(try contents(own), ["When is rent due?", "On the first."])

        engine.persistChatHistory(
            [message(.user, "When is rent due?", -5)], for: library, threadId: own,
            removing: Set(engine.chatHistory(for: library).map(\.id)))
        PendingAnswerStore.save(record(question, in: own, answer: "An earlier try."))
        XCTAssertTrue(engine.putBackUnsavedAnswers().isEmpty)
        XCTAssertEqual(try contents(own), ["When is rent due?"])
        XCTAssertTrue(PendingAnswerStore.records.isEmpty)
    }

    /// 5.9 saved one record by itself, with no conversation in it.
    func testTheRecordOf59IsReadAndFindsItsConversation() throws {
        let question = message(.user, "When is rent due?", -60)
        let own = engine.persistChatHistory([question], for: library)
        try engine.createNewThread(for: library)
        UserDefaults.standard.set(
            try JSONEncoder().encode(record(question, in: nil, answer: "On the first.")), forKey: "pendingAnswer.v1")
        XCTAssertEqual(PendingAnswerStore.records.map(\.messageId), [question.id])
        XCTAssertEqual(engine.putBackUnsavedAnswers().count, 1)
        XCTAssertEqual(try contents(own).count, 2)
    }

    /// An answer that arrives when its library has another conversation open.
    func testAnAnswerIsSavedInTheConversationItWasAskedIn() throws {
        let question = message(.user, "When is rent due?", -60)
        let own = engine.persistChatHistory([question], for: library)
        let open = engine.persistChatHistory([message(.user, "Something else", -30)], for: library, threadId: UUID())
        let answer = message(.assistant, "On the first.", 0)
        XCTAssertTrue(engine.addAnswer(answer, to: question.id, in: own, library: library))
        XCTAssertTrue(engine.isSaved(answer.id))
        XCTAssertEqual(try contents(own), ["When is rent due?", "On the first."])
        XCTAssertEqual(try contents(open), ["Something else"])
        XCTAssertEqual(engine.activeThreadIds[library], open)
    }

    // MARK: Go Deeper

    func testGoDeepersAnswerGoesUnderTheAnswerItWasAskedFor() throws {
        let asked = [message(.user, "When is rent due?", -60), message(.assistant, "On the first.", -59)]
        let later = [message(.user, "And the deposit?", -50), message(.assistant, "Two months.", -49)]
        let own = engine.persistChatHistory(asked + later, for: library)
        let run = message(.user, "When is rent due?", -40)
        PendingAnswerStore.save(record(run, in: own, answer: "On the first, by noon.", deepens: asked[1].id))
        XCTAssertEqual(engine.putBackUnsavedAnswers().map(\.messageId), [run.id])
        XCTAssertEqual(
            try contents(own),
            ["When is rent due?", "On the first.", "On the first, by noon." + PendingAnswerStore.Record.closedNote,
                "And the deposit?", "Two months."])
    }

    /// A run lost with nothing written is asked again by itself, while the answer it was for is still the last message.
    func testALostGoDeeperIsAskedAgainFromItsAnswer() {
        let answer = UUID()
        let lost = record(message(.user, "When is rent due?", -60), in: UUID(), deepens: answer)
        func resumes(_ last: UUID, isQuestion: Bool, _ record: PendingAnswerStore.Record) -> Bool {
            PendingAnswerStore.resumable(
                record, lastMessageId: last, lastMessageIsQuestion: isQuestion, containerId: library, mode: .deepThink)
                != nil
        }
        XCTAssertTrue(resumes(answer, isQuestion: false, lost))
        XCTAssertFalse(resumes(UUID(), isQuestion: false, lost), "something was said since")
        XCTAssertFalse(resumes(lost.messageId, isQuestion: true, lost))
        var written = lost
        written.answer = "On the first, by noon."
        XCTAssertFalse(resumes(answer, isQuestion: false, written), "its answer is shown, not asked for again")
    }

    /// Read from the source, since pressing Go Deeper takes Apple's model.
    func testGoDeeperKeepsARecord() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("OpenIntelligence/Features/Chat/Conversation/ChatScreen+Actions.swift")
        guard let source = try? String(contentsOf: file, encoding: .utf8) else {
            throw XCTSkip("The source isn't reachable from here")
        }
        let run = try XCTUnwrap(source.components(separatedBy: "func goDeeper(from").last)
        for step in [
            "threadId: conversation, deepens: message.id", "PendingAnswerStore.keepAnswer(",
            "self.finishPendingQuestion(runId, with: deeperMessage)", "PendingAnswerStore.clear(question: runId)",
            "streamHandler: keepWritten",
        ] {
            XCTAssertTrue(run.contains(step), step)
        }
    }

    // MARK: One record for each question

    func testEachQuestionKeepsItsOwnRecord() {
        let (first, second) = (UUID(), UUID())
        for id in [first, second] {
            PendingAnswerStore.record(
                messageId: id, question: "Q", mode: .standard, containerId: library, threadId: UUID())
        }
        XCTAssertEqual(PendingAnswerStore.records.map(\.messageId), [first, second], "a second question dropped the first")
        XCTAssertTrue(PendingAnswerStore.fromEarlierRuns.isEmpty, "both are being answered here")
        PendingAnswerStore.keepAnswer("Written.", forQuestion: first)
        PendingAnswerStore.finish(question: second, answer: "Done.", message: UUID(), isSaved: true)
        XCTAssertEqual(PendingAnswerStore.records.map(\.answer), ["Written."])

        for _ in 0..<20 {
            PendingAnswerStore.record(
                messageId: UUID(), question: "Q", mode: .standard, containerId: library, threadId: UUID())
        }
        XCTAssertEqual(PendingAnswerStore.records.count, PendingAnswerStore.limit)
        XCTAssertEqual(PendingAnswerStore.records.first?.messageId, first, "a written answer went before a bare question")
    }

    // MARK: Deleting

    private func isKept(_ text: String) -> Bool {
        UserDefaults.standard.data(forKey: "pendingAnswer.v1").map {
            String(decoding: $0, as: UTF8.self).contains(text)
        } ?? false
    }

    func testDeletingAConversationForgetsItsQuestionAndAnswer() throws {
        let kept = message(.user, "Kept question", -60)
        let deletions: [(UUID) throws -> Void] = [
            { self.engine.deleteConversation($0, in: self.library) },
            { self.engine.clearChatHistory(for: self.library, threadId: $0) },
            { try self.engine.threadStore.deleteThread(id: $0, containerId: self.library) },
        ]
        for delete in deletions {
            for knowsItsConversation in [true, false] {
                PendingAnswerStore.clear()
                let question = message(.user, "Private question", -60)
                let thread = engine.persistChatHistory([question], for: library, threadId: UUID())
                PendingAnswerStore.save(record(kept, in: UUID()))
                PendingAnswerStore.save(
                    record(question, in: knowsItsConversation ? thread : nil, answer: "Private answer"))
                try delete(thread)
                XCTAssertFalse(isKept("Private"), "the deleted text stayed on the device")
                XCTAssertEqual(PendingAnswerStore.records.map(\.messageId), [kept.id])
            }
        }
    }

    func testDeletingALibraryForgetsItsQuestions() {
        // Nothing was saved in it, so it has no folder of conversations either.
        PendingAnswerStore.save(record(message(.user, "Private question", -60), in: UUID(), answer: "Private answer"))
        engine.containerService.deleteContainer(id: library)
        XCTAssertFalse(isKept("Private"))
    }
}
