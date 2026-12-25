//
//  ConversationSafetyTests.swift
//  OpenIntelligenceTests
//
//  Which conversation a question and its answer are saved in (`RAGService.persistChatHistory`), found wrong on
//  2026-12-24 in 5.9's code: a library's first conversation took the previous library's id, a question asked in one
//  of two Mac windows was saved over the conversation the other had opened, and a conversation that could not be
//  opened left an empty chat that the next question saved over the open one. Also what Discard does to a paused
//  rebuild, and that a background task is told once that it is finished. Runs on an engine of its own in the app the
//  suite runs in. Not covered: the chat screen's own part (the list, Retry at the Maximum limit), which is by hand.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ConversationSafetyTests: XCTestCase {
    private var engine: RAGService!
    private var openLibrary: UUID!
    private var used: [UUID] = []

    override func setUp() async throws {
        keepTheAppsSavedImportQueue()
        engine = RAGService()
        openLibrary = engine.containerService.activeContainerId
    }

    override func tearDown() async throws {
        engine.containerService.activeContainerId = openLibrary
        for library in used {
            for thread in engine.listThreads(for: library) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: library)
            }
        }
        engine = nil
    }

    private func library() -> UUID {
        let id = UUID()
        used.append(id)
        return id
    }

    private func question(_ text: String) -> ChatMessage { ChatMessage(role: .user, content: text) }

    private func contents(_ thread: UUID, in library: UUID) throws -> [String] {
        try engine.threadStore.getThread(id: thread, containerId: library).messages.map(\.content)
    }

    func testALibrarysFirstConversationHasAnIdOfItsOwn() async throws {
        let first = library()
        let second = library()
        engine.containerService.activeContainerId = first
        let firstThread = engine.persistChatHistory([question("In the first library")], for: first)
        XCTAssertEqual(engine.activeThreadId, firstThread)

        // The second library is opened as the chat opens one. It has no conversation yet.
        engine.containerService.activeContainerId = second
        let opened = await engine.preloadChatHistory(for: second)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertNil(engine.activeThreadId, "the first library's conversation stayed the open one")
        let secondThread = engine.persistChatHistory([question("In the second library")], for: second)

        XCTAssertNotEqual(firstThread, secondThread)
        engine.clearChatHistory(for: second)
        XCTAssertEqual(try contents(firstThread, in: first), ["In the first library"])
        XCTAssertEqual(engine.listThreads(for: first).map(\.id), [firstThread])
        XCTAssertTrue(engine.listThreads(for: second).isEmpty)
    }

    /// Clear Chat leaves a library with no conversation, and coming back to it kept the other library's.
    func testALibraryClearedAndReopenedDoesNotTakeAnotherLibrarysConversation() async throws {
        let first = library()
        let second = library()
        engine.containerService.activeContainerId = second
        engine.persistChatHistory([question("Cleared")], for: second)
        engine.clearChatHistory(for: second)
        engine.containerService.activeContainerId = first
        let firstThread = engine.persistChatHistory([question("Kept")], for: first)

        engine.containerService.activeContainerId = second
        _ = await engine.preloadChatHistory(for: second)
        let again = engine.persistChatHistory([question("Asked after clearing")], for: second)

        XCTAssertNotEqual(again, firstThread)
        XCTAssertEqual(try contents(firstThread, in: first), ["Kept"])
    }

    /// Two windows, one engine: the question of the window showing the first conversation goes into the first.
    func testAWindowsQuestionIsSavedInTheConversationItShows() throws {
        let library = library()
        engine.containerService.activeContainerId = library
        let first = question("First window")
        let shownFirst = engine.persistChatHistory([first], for: library)
        try engine.createNewThread(for: library)
        let shownSecond = engine.persistChatHistory([question("Second window")], for: library)
        XCTAssertNotEqual(shownFirst, shownSecond)

        let saved = engine.persistChatHistory(
            [first, question("Asked in the first window")], for: library, threadId: shownFirst)

        XCTAssertEqual(saved, shownFirst)
        XCTAssertEqual(try contents(shownSecond, in: library), ["Second window"])
        XCTAssertEqual(try contents(shownFirst, in: library), ["First window", "Asked in the first window"])
    }

    /// A window whose chat is empty names no conversation: a follow-up from Siri's card for another library, or a chat
    /// cleared here while another window's is the library's open one.
    func testAnEmptyChatsQuestionIsNotSavedOverTheOpenConversation() throws {
        let library = library()
        engine.containerService.activeContainerId = library
        let first = question("Already saved")
        let open = engine.persistChatHistory([first], for: library)
        XCTAssertEqual(engine.persistChatHistory([first, question("Next")], for: library), open, "the same conversation")

        let handedOff = engine.persistChatHistory([question("From Siri"), question("Its follow-up")], for: library)

        XCTAssertNotEqual(handedOff, open)
        XCTAssertEqual(engine.activeThreadId, handedOff)
        XCTAssertEqual(try contents(open, in: library), ["Already saved", "Next"])
        XCTAssertEqual(try contents(handedOff, in: library), ["From Siri", "Its follow-up"])
    }

    /// The other windows are told what was saved, and by which window.
    func testASaveTellsTheOtherWindows() throws {
        let library = library()
        let writer = UUID()
        var heard: SavedConversation?
        let observer = NotificationCenter.default.addObserver(
            forName: .chatConversationSaved, object: nil, queue: nil
        ) { heard = $0.object as? SavedConversation }
        defer { NotificationCenter.default.removeObserver(observer) }

        let thread = engine.persistChatHistory([question("Said here")], for: library, writer: writer)

        XCTAssertEqual(heard?.threadId, thread)
        XCTAssertEqual(heard?.writer, writer)
        XCTAssertEqual(heard?.messages.map(\.content), ["Said here"])
    }

    /// A conversation deleted in another window is not saved into: its file would stay hidden.
    func testAQuestionAfterItsConversationWasDeletedStartsANewOne() throws {
        let library = library()
        let deleted = engine.persistChatHistory([question("Before")], for: library)
        try engine.threadStore.deleteThread(id: deleted, containerId: library)

        let saved = engine.persistChatHistory([question("Before"), question("After")], for: library, threadId: deleted)

        XCTAssertNotEqual(saved, deleted)
        XCTAssertEqual(engine.listThreads(for: library).map(\.id), [saved])
    }

    /// A conversation that cannot be opened leaves the open one open, with its messages, so nothing is saved over it.
    func testAConversationThatCannotBeOpenedLeavesTheOpenOne() throws {
        let library = library()
        let open = engine.persistChatHistory([question("Still here")], for: library)

        let shown = engine.loadThread(UUID(), for: library)

        XCTAssertEqual(shown.map(\.content), ["Still here"])
        XCTAssertEqual(engine.activeThreadIds[library], open)
    }

    /// New Chat still opens empty: its conversation has no file until something is asked.
    func testANewConversationOpensEmpty() throws {
        let library = library()
        engine.containerService.activeContainerId = library
        engine.persistChatHistory([question("Older")], for: library)
        try engine.createNewThread(for: library)
        let fresh = try XCTUnwrap(engine.activeThreadIds[library])

        XCTAssertTrue(engine.loadThread(fresh, for: library).isEmpty)
        XCTAssertEqual(engine.activeThreadIds[library], fresh)
    }

    /// Discard on a paused rebuild takes it off the queue. The documents it names are the person's own, and through 5.9
    /// each one it had not reached was deleted, file and record.
    func testDiscardingAPausedRebuildKeepsTheDocuments() async throws {
        for _ in 0..<200 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk, "the engine never read its stored documents")
        let folder = AppSupportPaths.importedDocumentsDirectoryURL()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Rebuilt \(UUID().uuidString).txt")
        try Data("A document the person already has.".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let document = Document(
            filename: file.lastPathComponent, fileURL: file, contentType: .text, containerId: openLibrary)
        engine.documents.append(document)
        defer { engine.documents.removeAll { $0.id == document.id } }
        var metrics = PipelineMetrics()
        metrics.isRebuild = true
        metrics.rebuildReason = "Library settings changed"
        let item = IngestionItem(
            id: UUID(), url: file, containerId: openLibrary, stage: .queued, detail: "Queued for rebuild", metrics: metrics)
        engine.ingestionItems.append(item)

        engine.pauseIngestionQueue()
        engine.discardPausedIngestionQueue()
        // The removal ran in a task of its own.
        try await Task.sleep(for: .milliseconds(500))

        XCTAssertFalse(engine.ingestionItems.contains { $0.id == item.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the document's file was deleted")
        XCTAssertTrue(engine.documents.contains { $0.id == document.id }, "the document's record was removed")
    }

    #if os(iOS)
        /// The helper that tells iOS a background task is finished called itself in 5.8 and 5.9, so it never did. A
        /// `BGTask` cannot be made in a test, so this covers what it does for any object: once each, and again for a
        /// later object that happens to reuse the address of one that is gone.
        func testABackgroundTaskIsFinishedOnce() {
            final class Task {}
            var finished = 0
            let first = Task()
            BGTaskCompletion.once(first) { finished += 1 }
            BGTaskCompletion.once(first) { finished += 1 }
            XCTAssertEqual(finished, 1)

            for _ in 0..<1_000 {
                autoreleasepool { BGTaskCompletion.once(Task()) { finished += 1 } }
            }
            XCTAssertEqual(finished, 1_001)
        }
    #endif
}
