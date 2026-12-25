//
//  Night591ConversationJoinTests.swift
//  OpenIntelligenceTests
//
//  One conversation continued on two devices before they sync (5.9.1): joined message by message, by id, in time order,
//  and a message taken out stays out. Through 5.9 the file saved last replaced the other. Not covered: iCloud itself. The
//  tests of the open conversation use the app's own engine, so they don't run on a Mac.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591ConversationJoinTests: Night591SyncTestCase {
    private let id = UUID()
    private var shelf: KnowledgeContainer!

    override func setUpWithError() throws {
        try super.setUpWithError()
        shelf = KnowledgeContainer(name: "Shelf", syncMode: .iCloudShared)
    }

    private func at(_ second: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + second) }

    private func message(_ text: String, _ second: TimeInterval, role: ChatMessage.Role = .user) -> ChatMessage {
        ChatMessage(role: role, content: text, timestamp: at(second))
    }

    private func conversation(
        _ messages: [ChatMessage], saved second: TimeInterval, removed: [ChatMessage] = [], restored: [ChatMessage] = []
    ) -> EvidenceThread {
        var metadata: [String: String] = [:]
        if !removed.isEmpty { metadata[ConversationJoin.removedMessagesKey] = removed.map(\.id.uuidString).joined(separator: " ") }
        if !restored.isEmpty { metadata[ConversationJoin.restoredMessagesKey] = restored.map(\.id.uuidString).joined(separator: " ") }
        return EvidenceThread(
            id: id, containerId: shelf.id, title: "Title at \(Int(second))", createdAt: at(0), updatedAt: at(second),
            messages: messages, metadata: metadata)
    }

    private func copy(_ thread: EvidenceThread) throws -> ConversationJoin.Copy {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try XCTUnwrap(ConversationJoin.Copy(encoder.encode(thread)))
    }

    private func texts(_ copy: ConversationJoin.Copy) -> [String] { copy.messages.compactMap { $0["content"] as? String } }

    /// Joined either way round, and once more with each copy, the result is the same.
    private func joined(_ first: EvidenceThread, _ second: EvidenceThread, line: UInt = #line) throws -> ConversationJoin.Copy {
        let (a, b) = (try copy(first), try copy(second))
        let result = ConversationJoin.joined(a, b)
        XCTAssertEqual(ConversationJoin.joined(b, a).canonical, result.canonical, "the two devices disagree", line: line)
        XCTAssertEqual(ConversationJoin.joined(result, a).canonical, result.canonical, "joined again, it changed", line: line)
        XCTAssertEqual(ConversationJoin.joined(b, result).canonical, result.canonical, "joined again, it changed", line: line)
        return result
    }

    // MARK: - The join

    func testBothDevicesTurnsAreKeptInTimeOrder() throws {
        let first = message("First", 1)
        let phone = conversation([first, message("Phone", 20), message("Phone answer", 21, role: .assistant)], saved: 22)
        let mac = conversation([first, message("Mac", 10), message("Mac answer", 11, role: .assistant)], saved: 30)

        let result = try joined(phone, mac)

        XCTAssertEqual(texts(result), ["First", "Mac", "Mac answer", "Phone", "Phone answer"])
        XCTAssertEqual(result.fields["title"] as? String, "Title at 30")
    }

    func testAMessageTakenOutStaysOutWhicheverCopyIsLater() throws {
        let question = message("Question", 1)
        let answer = message("Old answer", 2, role: .assistant)
        let newer = message("New answer", 9, role: .assistant)
        let followUp = message("Asked on the Mac", 5)
        for macSaved in [TimeInterval(6), 40] {
            let phone = conversation([question, newer], saved: 10, removed: [answer])
            let mac = conversation([question, answer, followUp], saved: macSaved)
            XCTAssertEqual(texts(try joined(phone, mac)), ["Question", "New answer", "Asked on the Mac"], "\(macSaved)")
        }
    }

    /// Ask Again takes the message before an answer for its question, so by time alone it would ask the wrong one.
    func testQuestionsAskedAtOneMomentKeepTheirAnswers() throws {
        let phone = conversation([message("Q1", 10), message("A1", 14, role: .assistant)], saved: 15)
        let mac = conversation([message("Q2", 11), message("A2", 13, role: .assistant)], saved: 14)
        XCTAssertEqual(texts(try joined(phone, mac)), ["Q1", "A1", "Q2", "A2"])
    }

    /// An answer saved while it was being written, by the device that saved last.
    func testTheLongerTextOfOneMessageStaysAndIsNotTakenForTheShorter() throws {
        let question = message("Question", 1)
        let whole = message("The whole answer", 2, role: .assistant)
        let begun = ChatMessage(id: whole.id, role: .assistant, content: "The whole", timestamp: whole.timestamp)
        let phone = conversation([question, begun], saved: 20)
        let mac = conversation([question, whole], saved: 10)

        XCTAssertEqual(texts(try joined(phone, mac)), ["Question", "The whole answer"])
        XCTAssertFalse(ConversationJoin.holds(try copy(phone), everythingIn: try copy(mac)))
        XCTAssertTrue(ConversationJoin.holds(try copy(mac), everythingIn: try copy(phone)))
    }

    func testAMessagePutBackIsKeptAndOneTakenOutAgainIsNot() throws {
        let question = message("Question", 1)
        let answer = message("Answer", 2, role: .assistant)
        let mac = conversation([question], saved: 10, removed: [answer])
        XCTAssertEqual(
            texts(try joined(conversation([question, answer], saved: 20, restored: [answer]), mac)), ["Question", "Answer"])
        XCTAssertEqual(
            texts(
                try joined(
                    conversation([question, answer], saved: 20, restored: [answer]),
                    conversation([question], saved: 30, removed: [answer]))), ["Question"])
    }

    /// A field a later version adds, in the conversation and in a message, goes along.
    func testWhatThisVersionDoesNotKnowIsKept() throws {
        let shared = message("Shared", 1)
        func with(_ thread: EvidenceThread, _ change: (inout [String: Any]) -> Void) throws -> ConversationJoin.Copy {
            var fields = try copy(thread).fields
            change(&fields)
            return try XCTUnwrap(ConversationJoin.Copy(JSONSerialization.data(withJSONObject: fields)))
        }
        let earlier = try with(conversation([shared, message("Earlier", 2)], saved: 5)) { fields in
            var messages = fields["messages"] as? [[String: Any]] ?? []
            messages[1]["laterField"] = "kept"
            fields["messages"] = messages
        }
        let later = try with(conversation([shared, message("Later", 3)], saved: 6)) { $0["pinned"] = true }

        let result = ConversationJoin.joined(earlier, later)

        XCTAssertEqual(result.fields["pinned"] as? Bool, true)
        XCTAssertEqual(result.messages.first { $0["content"] as? String == "Earlier" }?["laterField"] as? String, "kept")
    }

    func testAFileThatIsNoConversationIsNotRead() {
        XCTAssertNil(ConversationJoin.Copy(Data("{}".utf8)))
        XCTAssertNil(ConversationJoin.Copy(Data("not json".utf8)))
    }

    // MARK: - Two devices and iCloud

    private func twoDevices() async throws -> (phone: Device, mac: Device) {
        let phone = try device("phone")
        let mac = try device("mac")
        for device in [phone, mac] { try write([shelf], "containers.json", to: device.root) }
        return (phone, mac)
    }

    func testTwoDevicesEndWithTheSameConversationAndThenLeaveItAlone() async throws {
        let (phone, mac) = try await twoDevices()
        let first = message("First", 1)
        try save(conversation([first], saved: 2), on: phone.root)
        try await sync(phone)
        try await sync(mac)
        try save(conversation([first, message("Phone", 10)], saved: 11), on: phone.root)
        try save(conversation([first, message("Mac", 20)], saved: 21), on: mac.root)

        try await sync(phone)
        try await sync(mac)
        try await sync(phone)

        for side in [phone.root, mac.root, iCloud] {
            XCTAssertEqual(
                thread(id, in: shelf.id, on: side)?.messages.map(\.content), ["First", "Phone", "Mac"], side.lastPathComponent)
        }
        let file = iCloud.appendingPathComponent(threadPath(id, in: shelf.id))
        let settled = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        try await sync(mac)
        try await sync(phone)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, settled)
    }

    /// 5.9 writes no record of what was taken out, and its save drops the one that was there. The phone's own file has it.
    func testAMessageTakenOutStaysOutAfterADeviceOn59Saves() async throws {
        let (phone, _) = try await twoDevices()
        let question = message("Question", 1)
        let old = message("Old answer", 2, role: .assistant)
        let new = message("New answer", 9, role: .assistant)
        try save(conversation([question, new], saved: 10, removed: [old]), on: phone.root)
        try await sync(phone)

        let asked = message("Asked on 5.9", 20)
        try save(conversation([question, old, asked], saved: 21), on: iCloud)
        try await sync(phone)

        for side in [phone.root, iCloud] {
            XCTAssertEqual(
                thread(id, in: shelf.id, on: side)?.messages.map(\.content), ["Question", "New answer", "Asked on 5.9"],
                side.lastPathComponent)
        }
        // 5.9 keeps whichever file is newer, so the joined one has to be.
        let modified = try FileManager.default.attributesOfItem(
            atPath: iCloud.appendingPathComponent(threadPath(id, in: shelf.id)).path)[.modificationDate] as? Date
        XCTAssertLessThan(try XCTUnwrap(modified).timeIntervalSinceNow.magnitude, 60)
    }

    /// An older file that can't be read gives way, and a newer one, which a later version may have written, stays.
    func testAFileThatCannotBeReadIsReplacedOnlyWhenItIsOlder() async throws {
        let (phone, _) = try await twoDevices()
        let good = conversation([message("Good", 1)], saved: 2)
        let path = threadPath(id, in: shelf.id)
        try save(good, on: phone.root, modified: at(100))
        try save(good, on: iCloud)
        let file = iCloud.appendingPathComponent(path)

        try Data("cut".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: at(50)], ofItemAtPath: file.path)
        try await sync(phone)
        XCTAssertEqual(thread(id, in: shelf.id, on: iCloud)?.messages.map(\.content), ["Good"])

        try Data("newer format".utf8).write(to: file)
        try await sync(phone)
        XCTAssertEqual(try Data(contentsOf: file), Data("newer format".utf8))
        XCTAssertEqual(thread(id, in: shelf.id, on: phone.root)?.messages.map(\.content), ["Good"])
    }

    // MARK: - The open conversation

    /// The pass joined the Mac's turn into this device's file and kept this device's later date.
    func testAJoinedFileIsTakenInAndTheNextQuestionKeepsIt() throws {
        try skipOnAMac()
        let engine = RAGService()
        let library = UUID()
        defer {
            for thread in engine.listThreads(for: library) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: library)
            }
        }
        let mine = ChatMessage(role: .user, content: "Mine", timestamp: Date(timeIntervalSinceNow: -60))
        let answer = ChatMessage(role: .assistant, content: "Answer", timestamp: Date(timeIntervalSinceNow: -59))
        let thread = engine.persistChatHistory([mine, answer], for: library)
        let theirs = ChatMessage(role: .user, content: "Theirs", timestamp: Date(timeIntervalSinceNow: -120))
        let theirAnswer = ChatMessage(role: .assistant, content: "Their answer", timestamp: Date(timeIntervalSinceNow: -119))
        func join() throws {
            var file = try engine.threadStore.getThread(id: thread, containerId: library)
            file.messages = [theirs, theirAnswer] + file.messages.filter { $0.id != theirs.id && $0.id != theirAnswer.id }
            try engine.threadStore.saveThread(file, modified: Date(timeIntervalSinceNow: 30))
        }

        try join()
        engine.takeConversationsChangedElsewhere()
        XCTAssertEqual(engine.chatHistories[library]?.map(\.content), ["Theirs", "Their answer", "Mine", "Answer"])

        let next = ChatMessage(role: .user, content: "Next")
        engine.persistChatHistory((engine.chatHistories[library] ?? []) + [next], for: library, threadId: thread)
        XCTAssertEqual(
            try engine.threadStore.getThread(id: thread, containerId: library).messages.map(\.content),
            ["Theirs", "Their answer", "Mine", "Answer", "Next"])
    }

    /// Fails when the chat orders message by message, as it did before 5.9.1: question, question, answer, answer.
    func testTheChatKeepsEachAnswerUnderItsQuestion() {
        let (mine, answer) = (message("Mine", 10), message("Answer", 40, role: .assistant))
        let (theirs, theirAnswer) = (message("Theirs", 20), message("Their answer", 30, role: .assistant))
        XCTAssertEqual(
            RAGService.inTurns([mine, answer], adding: [theirs, theirAnswer], from: [theirs, theirAnswer]).map(\.content),
            ["Mine", "Answer", "Theirs", "Their answer"])
        XCTAssertEqual(
            RAGService.inTurns([theirs, theirAnswer], adding: [mine, answer], from: [mine, answer]).map(\.content),
            ["Mine", "Answer", "Theirs", "Their answer"])
        XCTAssertEqual(
            RAGService.inTurns([mine, theirs, theirAnswer], adding: [answer], from: [mine, answer]).map(\.content),
            ["Mine", "Answer", "Theirs", "Their answer"], "the answer came later, and its question was here already")
    }

    func testANewQuestionDoesNotSaveOverWhatThePassJoinedIn() throws {
        try skipOnAMac()
        let engine = RAGService()
        let library = UUID()
        defer {
            for thread in engine.listThreads(for: library) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: library)
            }
        }
        let mine = ChatMessage(role: .user, content: "Mine", timestamp: Date(timeIntervalSinceNow: -60))
        let thread = engine.persistChatHistory([mine], for: library)
        var file = try engine.threadStore.getThread(id: thread, containerId: library)
        file.messages.insert(ChatMessage(role: .user, content: "Theirs", timestamp: Date(timeIntervalSinceNow: -120)), at: 0)
        try engine.threadStore.saveThread(file, modified: Date(timeIntervalSinceNow: 30))

        let next = ChatMessage(role: .user, content: "Next")
        engine.persistChatHistory([mine, next], for: library, threadId: thread)

        XCTAssertEqual(
            try engine.threadStore.getThread(id: thread, containerId: library).messages.map(\.content), ["Theirs", "Mine", "Next"])
    }

    func testAMessagePutBackIsRecordedAsPutBack() throws {
        try skipOnAMac()
        let engine = RAGService()
        let library = UUID()
        defer {
            for thread in engine.listThreads(for: library) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: library)
            }
        }
        let question = ChatMessage(role: .user, content: "Question", timestamp: Date(timeIntervalSinceNow: -60))
        let answer = ChatMessage(role: .assistant, content: "Answer", timestamp: Date(timeIntervalSinceNow: -59))
        let thread = engine.persistChatHistory([question, answer], for: library)

        engine.persistChatHistory([question], for: library, threadId: thread, removing: [answer.id])
        var saved = try engine.threadStore.getThread(id: thread, containerId: library)
        XCTAssertEqual(saved.metadata[ConversationJoin.removedMessagesKey], answer.id.uuidString)

        engine.persistChatHistory([question, answer], for: library, threadId: thread)
        saved = try engine.threadStore.getThread(id: thread, containerId: library)
        XCTAssertNil(saved.metadata[ConversationJoin.removedMessagesKey])
        XCTAssertEqual(saved.metadata[ConversationJoin.restoredMessagesKey], answer.id.uuidString)
    }
}
