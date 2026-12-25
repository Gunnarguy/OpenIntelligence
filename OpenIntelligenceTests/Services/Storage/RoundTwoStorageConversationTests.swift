//
//  RoundTwoStorageConversationTests.swift
//  OpenIntelligenceTests
//
//  A conversation open on two devices, and the chat of a version before 4.4, found wrong on 2026-12-24: turns asked here
//  went when the other device's copy arrived, one deleted elsewhere came back as a new conversation, every refresh read
//  each open conversation again, and a chat from before 4.4 was never read. The other device is a second save into the
//  same folder. Runs on an engine of its own, in libraries no one has. Not covered: iCloud itself.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoStorageConversationTests: XCTestCase {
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
            try? FileManager.default.removeItem(at: AppSupportPaths.chatHistoryURL(containerId: library))
            UserDefaults.standard.removeObject(forKey: "chatFromBefore44.\(library.uuidString)")
        }
        engine = nil
    }

    private func library() -> UUID {
        let id = UUID()
        used.append(id)
        return id
    }

    private func turn(_ question: String, _ answer: String, at date: Date) -> [ChatMessage] {
        [
            ChatMessage(role: .user, content: question, timestamp: date),
            ChatMessage(role: .assistant, content: answer, timestamp: date.addingTimeInterval(1)),
        ]
    }

    private func saveElsewhere(_ messages: [ChatMessage], as id: UUID, in library: UUID, updated: Date, modified: Date) throws {
        try engine.threadStore.saveThread(
            EvidenceThread(
                id: id, containerId: library, title: "Elsewhere", createdAt: messages[0].timestamp, updatedAt: updated,
                messages: messages),
            modified: modified)
    }

    func testTurnsAskedHereStayWhenTheOtherDevicesCopyArrives() throws {
        let library = library()
        let shared = turn("Asked before", "Both have it", at: Date(timeIntervalSinceNow: -600))
        let mine = turn("Asked here", "Only here", at: Date(timeIntervalSinceNow: -60))
        let theirs = turn("Asked there", "Only there", at: Date(timeIntervalSinceNow: -30))
        let id = engine.persistChatHistory(shared + mine, for: library)
        let later = Date(timeIntervalSinceNow: 30)
        try saveElsewhere(shared + theirs, as: id, in: library, updated: later, modified: later)

        engine.takeConversationsChangedElsewhere()

        let all = (shared + mine + theirs).map(\.content)
        XCTAssertEqual(engine.chatHistories[library]?.map(\.content), all)
        XCTAssertEqual(try engine.threadStore.getThread(id: id, containerId: library).messages.map(\.content), all)
    }

    func testAConversationDeletedElsewhereCloses() throws {
        let library = library()
        let id = engine.persistChatHistory(turn("Old", "Answer", at: Date(timeIntervalSinceNow: -60)), for: library)
        try engine.threadStore.deleteThread(id: id, containerId: library)

        engine.takeConversationsChangedElsewhere()

        XCTAssertEqual(engine.chatHistories[library]?.count, 0)
        XCTAssertNil(engine.activeThreadIds[library])
        let next = engine.persistChatHistory([ChatMessage(role: .user, content: "New")], for: library)
        XCTAssertNotEqual(next, id)
        XCTAssertEqual(engine.listThreads(for: library).map(\.title), ["New"], "the deleted one came back with the question")
    }

    /// A file with the date it had when it was opened is not read, so what is in it is not taken either.
    func testAConversationIsReadAgainOnlyWhenItsFileChanged() throws {
        let library = library()
        let id = UUID()
        let opened = Date(timeIntervalSince1970: 1_700_000_000)
        let first = turn("First", "Answer", at: opened)
        let second = turn("Second", "Answer", at: opened.addingTimeInterval(60))
        try saveElsewhere(first, as: id, in: library, updated: opened, modified: opened)
        XCTAssertEqual(engine.loadThread(id, for: library).count, 2)

        let updated = opened.addingTimeInterval(120)
        try saveElsewhere(first + second, as: id, in: library, updated: updated, modified: opened)
        engine.takeConversationsChangedElsewhere()
        XCTAssertEqual(engine.chatHistories[library]?.count, 2, "an unchanged file was read")

        try saveElsewhere(first + second, as: id, in: library, updated: updated, modified: updated)
        engine.takeConversationsChangedElsewhere()
        XCTAssertEqual(engine.chatHistories[library]?.map(\.content), (first + second).map(\.content))
    }

    func testAChatFromBeforeVersion44ComesInOnce() throws {
        let library = library()
        let began = Date(timeIntervalSince1970: 1_750_000_000)
        let messages = turn("What is the warranty?", "Two years.", at: began)
        try JSONEncoder().encode(messages).write(to: AppSupportPaths.chatHistoryURL(containerId: library), options: .atomic)

        let listed = engine.listThreads(for: library)
        XCTAssertEqual(listed.map(\.title), ["What is the warranty?"])
        let thread = try XCTUnwrap(listed.first)
        XCTAssertEqual(thread.messages.map(\.content), ["What is the warranty?", "Two years."])
        XCTAssertEqual(thread.createdAt.timeIntervalSince(began), 0, accuracy: 1)
        XCTAssertEqual(thread.updatedAt.timeIntervalSince(began), 1, accuracy: 1)
        XCTAssertEqual(engine.listThreads(for: library).count, 1)

        // Deleted, it stays away, on a device that never brought it in too.
        try engine.threadStore.deleteThread(id: thread.id, containerId: library)
        UserDefaults.standard.removeObject(forKey: "chatFromBefore44.\(library.uuidString)")
        XCTAssertEqual(engine.listThreads(for: library).count, 0)
    }

    /// An answer's details were written another way then; its words are what matters.
    func testAnOlderChatThisVersionCannotReadInFullKeepsItsWords() throws {
        let library = library()
        let json = """
            [{"id":"\(UUID().uuidString)","role":"user","content":"When is the inspection?","timestamp":1000},
             {"id":"\(UUID().uuidString)","role":"assistant","content":"In May.","timestamp":1001,"metadata":"none"}]
            """
        try Data(json.utf8).write(to: AppSupportPaths.chatHistoryURL(containerId: library), options: .atomic)

        XCTAssertEqual(
            engine.listThreads(for: library).first?.messages.map(\.content), ["When is the inspection?", "In May."])
    }

    func testAConversationDeletedOverThePlansLimitLeavesTheOthersListed() throws {
        let first = library()
        let second = library()
        let kept = engine.persistChatHistory([ChatMessage(role: .user, content: "In the first library")], for: first)
        var ids: [UUID] = []
        for number in 0..<7 {
            engine.activeThreadIds[second] = nil
            ids.append(
                engine.persistChatHistory(
                    [ChatMessage(role: .user, content: "Question \(number)")], for: second, threadId: UUID()))
        }
        XCTAssertEqual(Set(ids).count, 7)

        engine.clearChatHistory(for: second, threadId: ids[6])

        XCTAssertEqual(Set(engine.listThreads(for: second).map(\.id)), Set(ids.dropLast()))
        XCTAssertEqual(engine.listThreads(for: first).map(\.id), [kept], "another library's conversation went with it")
    }
}
