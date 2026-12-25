//
//  Night591TwoWindowConversationTests.swift
//  OpenIntelligenceTests
//
//  One conversation open in two windows of the app, which share an engine (5.9.1). Through the first 5.9.1 builds a
//  turn from another device that only one window had read was recorded as removed by the other window's next save, and
//  then left every device. A conversation cleared or deleted in one window came back whole with the other's next
//  question, as it did in 5.9. Not covered: the windows themselves. `ChatScreen` is a view, so what it does with
//  `SavedConversation` is read in the source, and the sync pass is `Night591ConversationJoinTests`.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591TwoWindowConversationTests: XCTestCase {
    private var engine: RAGService!
    private let library = UUID()

    override func setUp() async throws {
        try skipWhereTheLibraryIsAPersons()
        keepTheAppsSavedImportQueue()
        engine = RAGService()
    }

    override func tearDown() async throws {
        guard let engine else { return }
        UserDefaults.standard.removeObject(forKey: RAGService.unsavedNewThreadKey(library))
        // Adds nothing to the deletion list other devices read.
        engine.threadStore.deleteThreads(ofDeletedLibrary: library)
        self.engine = nil
    }

    private func message(_ role: ChatMessage.Role, _ text: String, _ seconds: TimeInterval) -> ChatMessage {
        ChatMessage(role: role, content: text, timestamp: Date(timeIntervalSinceNow: seconds))
    }

    private func file(_ thread: UUID) throws -> EvidenceThread {
        try engine.threadStore.getThread(id: thread, containerId: library)
    }

    private func removed(_ thread: UUID) throws -> Set<String> {
        Set(ConversationJoin.ids(try file(thread).metadata[ConversationJoin.removedMessagesKey]))
    }

    /// The conversations' files as the app told its windows about them.
    private final class Told: @unchecked Sendable {
        var saved: [SavedConversation] = []
    }

    private func listen() -> Told {
        let told = Told()
        let observer = NotificationCenter.default.addObserver(forName: .chatConversationSaved, object: nil, queue: nil) {
            if let saved = $0.object as? SavedConversation { told.saved.append(saved) }
        }
        addTeardownBlock { NotificationCenter.default.removeObserver(observer) }
        return told
    }

    // MARK: A turn from another device

    /// The second window shows a conversation. The first opens another one, the iPhone's turn reaches the file, and the
    /// first window opens the conversation and reads it.
    private func aTurnOnlyTheFirstWindowHasRead() throws -> (thread: UUID, shown: [ChatMessage], theirs: [ChatMessage]) {
        let shown = [message(.user, "Asked here", -100), message(.assistant, "Answered here", -99)]
        let thread = engine.persistChatHistory(shown, for: library)
        engine.persistChatHistory([message(.user, "Another conversation", -90)], for: library, threadId: UUID())
        let theirs = [message(.user, "Asked on the iPhone", -80), message(.assistant, "Answered there", -79)]
        var onDisk = try file(thread)
        onDisk.messages += theirs
        let arrives = Date(timeIntervalSinceNow: 30)
        onDisk.updatedAt = arrives
        try engine.threadStore.saveThread(onDisk, modified: arrives)

        engine.takeConversationsChangedElsewhere()
        XCTAssertEqual(engine.loadThread(thread, for: library).count, 4)
        return (thread, shown, theirs)
    }

    func testATurnOnlyTheOtherWindowHasReadIsKept() throws {
        let (thread, shown, theirs) = try aTurnOnlyTheFirstWindowHasRead()
        let next = message(.user, "Asked in the second window", 40)

        engine.persistChatHistory(shown + [next], for: library, threadId: thread, writer: UUID())

        let all = (shown + theirs + [next]).map(\.id)
        XCTAssertEqual(try file(thread).messages.map(\.id), all)
        XCTAssertEqual(engine.chatHistory(for: library).map(\.id), all, "the window takes the turn it lacked")
        XCTAssertEqual(try removed(thread), [], "the next pass would take the turn out of iCloud and the iPhone")
    }

    func testAskAgainRecordsOnlyWhatItTookOut() throws {
        let (thread, shown, theirs) = try aTurnOnlyTheFirstWindowHasRead()
        let again = message(.user, "Asked here", 40)

        engine.persistChatHistory([again], for: library, threadId: thread, removing: Set(shown.map(\.id)))

        XCTAssertEqual(try file(thread).messages.map(\.id), (theirs + [again]).map(\.id))
        XCTAssertEqual(try removed(thread), Set(shown.map(\.id.uuidString)))
    }

    /// A message that is only missing from a copy is no removal, even with nothing added elsewhere.
    func testAMessageNobodyTookOutIsNotRemoved() throws {
        let shown = [message(.user, "Question", -10), message(.assistant, "Answer", -9)]
        let thread = engine.persistChatHistory(shown, for: library)
        engine.persistChatHistory([shown[0]], for: library, threadId: thread)
        XCTAssertEqual(try file(thread).messages.map(\.id), shown.map(\.id))
        XCTAssertEqual(try removed(thread), [])
    }

    /// A window says once what was taken out. A file where the library's folder goes makes that save fail.
    func testARemovalWhoseSaveFailedIsRecordedByTheNextOne() throws {
        let shown = [message(.user, "Question", -10), message(.assistant, "Answer", -9)]
        let thread = engine.persistChatHistory(shown, for: library)
        let folder = EvidenceThreadStore.defaultRoot().appendingPathComponent(library.uuidString)
        let aside = folder.appendingPathExtension("aside")
        try FileManager.default.moveItem(at: folder, to: aside)
        try Data("in the way".utf8).write(to: folder)
        engine.persistChatHistory([shown[0]], for: library, threadId: thread, removing: [shown[1].id])
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: aside, to: folder)

        engine.persistChatHistory([shown[0], message(.user, "Next", 1)], for: library, threadId: thread)

        XCTAssertEqual(try file(thread).messages.map(\.content), ["Question", "Next"])
        XCTAssertEqual(try removed(thread), [shown[1].id.uuidString])
    }

    // MARK: A conversation deleted in another window

    func testAConversationDeletedInOneWindowClosesInTheOther() throws {
        for clears in [true, false] {
            let old = [message(.user, "Old question", -20), message(.assistant, "Old answer", -19)]
            let thread = engine.persistChatHistory(old, for: library, threadId: UUID())
            let told = listen()
            if clears {
                engine.clearChatHistory(for: library, threadId: thread)
            } else {
                engine.deleteConversation(thread, in: library)
            }
            XCTAssertTrue(
                told.saved.contains { $0.threadId == thread && $0.isDeleted && $0.messages.isEmpty },
                "the other window was told nothing")
            XCTAssertTrue(engine.chatHistory(for: library).isEmpty)
            XCTAssertNil(engine.activeThreadIds[library])

            // The other window goes on naming the conversation it showed.
            let next = message(.user, "Asked afterwards", 1)
            let new = engine.persistChatHistory([next], for: library, threadId: thread)
            XCTAssertNotEqual(new, thread)
            XCTAssertEqual(engine.listThreads(for: library).map(\.id), [new])
            XCTAssertEqual(try file(new).messages.map(\.id), [next.id])
            engine.threadStore.deleteThreads(ofDeletedLibrary: library)
        }
    }

    /// A window that missed the news, or another device's deletion that arrives while its question is being answered.
    func testOnlyTheLastQuestionLeavesADeletedConversation() throws {
        let old = [message(.user, "Old question", -20), message(.assistant, "Old answer", -19)]
        let thread = engine.persistChatHistory(old, for: library)
        try engine.threadStore.deleteThread(id: thread, containerId: library)
        let next = [message(.user, "Asked afterwards", 1), message(.assistant, "Its answer", 2)]

        let new = engine.persistChatHistory(old + next, for: library, threadId: thread)

        XCTAssertEqual(try file(new).messages.map(\.id), next.map(\.id), "the deleted messages came back")
        XCTAssertEqual(engine.chatHistory(for: library).map(\.id), next.map(\.id))
    }

    /// Deleting a conversation that isn't the open one leaves the open one open.
    func testDeletingAnotherConversationLeavesTheOpenOne() throws {
        let other = engine.persistChatHistory([message(.user, "Older", -20)], for: library)
        let open = engine.persistChatHistory([message(.user, "Open", -10)], for: library, threadId: UUID())
        engine.deleteConversation(other, in: library)
        XCTAssertEqual(engine.activeThreadIds[library], open)
        XCTAssertEqual(engine.chatHistory(for: library).map(\.content), ["Open"])
    }

    /// Every way the app deletes a conversation tells the other windows, and the chat empties for it.
    func testTheScreensDeleteThroughTheEngine() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        func source(_ path: String) throws -> String {
            guard let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else {
                throw XCTSkip("The source isn't reachable from here")
            }
            return text
        }
        for path in ["App/MacShell.swift", "Features/Chat/Conversation/ThreadSidebarView.swift"] {
            let text = try source("OpenIntelligence/\(path)")
            XCTAssertTrue(text.contains("ragService.deleteConversation("), path)
            XCTAssertFalse(text.contains("threadStore.deleteThread("), path)
        }
        let actions = try source("OpenIntelligence/Features/Chat/Conversation/ChatScreen+Actions.swift")
        XCTAssertTrue(actions.contains("if saved.isDeleted { endDeletedConversationsWork() }"))
    }
}
