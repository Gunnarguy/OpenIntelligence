//
//  RoundTwoAppTests.swift
//  OpenIntelligenceTests
//
//  Defects found in 5.9's code on 2026-12-24 in the app's own shell: a device kept on excerpts by a choice nobody made,
//  an iCloud change that waited for an import another device was doing, a second window that ended the first one's answer
//  in the background, and two conversations open at once. Not covered: real windows, iOS's background tasks, two devices.
//  The conversation test uses the app's own store, so never run this class on the Mac.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoAppTests: XCTestCase {
    // MARK: Quotes only that nobody chose

    /// 5.7 and earlier saved "the person chose a model" at every launch, and 5.9 believed it after the first repair.
    func testALaunchesOwnMarkDoesNotKeepADeviceOnQuotesOnly() throws {
        let suite = "RoundTwoAppTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(LLMModelType.onDeviceAnalysis.rawValue, forKey: "selectedLLMModel")
        defaults.set(true, forKey: "primaryModelUserOverride")
        defaults.set(true, forKey: "quotesOnlyOverrideReviewed58")

        let store = SettingsStore(defaults: defaults, ragService: RAGService())
        // Moved at once where Apple's model is ready; elsewhere it moves when the model is.
        XCTAssertTrue(store.selectedModel == .appleIntelligence || store.quotesOnlyOnlyBecauseModelWasNotReady)
    }

    // MARK: Reading the libraries again after an iCloud change

    private func item(_ stage: IngestionStage, owner: String? = nil, detail: String = "") -> IngestionItem {
        IngestionItem(
            url: URL(fileURLWithPath: "/tmp/round-two.txt"), containerId: UUID(), leaseOwnerDeviceId: owner, stage: stage,
            detail: detail)
    }

    func testOnlyThisDevicesRunningImportHoldsAReloadBack() {
        func holds(_ items: [IngestionItem], nothingInHand: Bool = true) -> Bool {
            RAGService.holdsBackReload(items, nothingInHand: nothingInHand, device: "here")
        }
        XCTAssertFalse(holds([]))
        XCTAssertTrue(holds([item(.embedding, owner: "here")]))
        XCTAssertTrue(holds([item(.queued)]))
        XCTAssertFalse(holds([item(.complete), item(.failed), item(.cancelled)]), "finished rows")
        XCTAssertFalse(holds([item(.embedding, owner: "there")]), "another device's import")
        XCTAssertTrue(holds([item(.embedding, owner: "there"), item(.embedding, owner: "here")]))
    }

    func testAnImportFoundPausedAtLaunchDoesNotHoldAReloadBackAndOnePausedNowDoes() {
        let paused = [item(.paused, owner: "here")]
        XCTAssertFalse(RAGService.holdsBackReload(paused, nothingInHand: true, device: "here"))
        XCTAssertTrue(RAGService.holdsBackReload(paused, nothingInHand: false, device: "here"))
    }

    func testAFileThatWaitsForItsLibraryDoesNotHoldBackTheReloadThatBringsIt() {
        let waiting = [item(.queued, owner: "here", detail: RAGService.waitingForLibraryDetail)]
        XCTAssertFalse(RAGService.holdsBackReload(waiting, nothingInHand: true, device: "here"))
        XCTAssertFalse(RAGService.holdsBackReload(waiting, nothingInHand: false, device: "here"))
    }

    // MARK: An answer that goes on in the background

    private final class Flag {
        var isSet = false
    }

    /// Every chat window hands over a runner, and only the last is kept. Its window may have no answer of its own.
    func testABackgroundTaskWaitsForTheAnswerAnotherWindowIsWriting() async throws {
        let bridge = QueryRuntimeBridge.shared
        let handlers = (
            bridge.configureContinuedQueryHandler, bridge.beginUserInitiatedQueryHandler, bridge.completeUserInitiatedQueryHandler
        )
        defer {
            bridge.configureContinuedQueryHandler = handlers.0
            bridge.beginUserInitiatedQueryHandler = handlers.1
            bridge.completeUserInitiatedQueryHandler = handlers.2
        }
        var kept: QueryRuntimeBridge.ContinuedQueryRun?
        bridge.configureContinuedQueryHandler = { run, _ in kept = run }
        bridge.beginUserInitiatedQueryHandler = { _, _ in }
        bridge.completeUserInitiatedQueryHandler = { _, _ in }

        bridge.configureContinuedQuery(run: { true }, expiration: {})
        let run = try XCTUnwrap(kept)
        bridge.beginUserInitiatedQuery(title: "Asked in the other window", subtitle: "")
        let ended = Flag()
        let task = Task { @MainActor in
            let result = await run()
            ended.isSet = true
            return result
        }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(ended.isSet, "the answer is still being written")
        bridge.completeUserInitiatedQuery(success: false)
        let succeeded = await task.value
        XCTAssertFalse(succeeded, "the task reports how the answer ended, not what the other window's runner said")
    }

    func testStoppingAnAnswerOrAnImportIsPassedOnAsStopped() {
        let queries = QueryRuntimeBridge.shared
        let imports = IngestionRuntimeBridge.shared
        let handlers = (queries.completeUserInitiatedQueryHandler, imports.completeUserInitiatedIngestionHandler)
        defer {
            queries.completeUserInitiatedQueryHandler = handlers.0
            imports.completeUserInitiatedIngestionHandler = handlers.1
        }
        var told: [String] = []
        queries.completeUserInitiatedQueryHandler = { told.append("answer \($0) \($1)") }
        imports.completeUserInitiatedIngestionHandler = { told.append("import \($0) \($1)") }
        queries.completeUserInitiatedQuery(success: false, stoppedByPerson: true)
        queries.completeUserInitiatedQuery(success: false)
        imports.completeUserInitiatedIngestion(success: false, stoppedByPerson: true)
        imports.completeUserInitiatedIngestion(success: true)
        XCTAssertEqual(told, ["answer false true", "answer false false", "import false true", "import true false"])
    }

    // MARK: Two windows, two conversations of one library

    func testTwoConversationsSavedInTurnKeepTheirOwnMessages() throws {
        let engine = RAGService()
        let library = UUID()
        defer { engine.threadStore.deleteThreads(ofDeletedLibrary: library) }
        func message(_ role: ChatMessage.Role, _ text: String, _ time: TimeInterval) -> ChatMessage {
            ChatMessage(role: role, content: text, timestamp: Date(timeIntervalSinceNow: time))
        }
        var first = [message(.user, "First window", -40)]
        var second = [message(.user, "Second window", -30)]
        let one = engine.persistChatHistory(first, for: library)
        let two = engine.persistChatHistory(second, for: library, threadId: UUID())
        XCTAssertNotEqual(one, two)

        // The first window's answer arrives while the second window's conversation is the library's open one.
        first.append(message(.assistant, "First answer", -20))
        XCTAssertEqual(engine.persistChatHistory(first, for: library, threadId: one), one)
        second.append(message(.assistant, "Second answer", -10))
        XCTAssertEqual(engine.persistChatHistory(second, for: library, threadId: two), two)

        XCTAssertEqual(
            try engine.threadStore.getThread(id: one, containerId: library).messages.map(\.content),
            ["First window", "First answer"])
        XCTAssertEqual(
            try engine.threadStore.getThread(id: two, containerId: library).messages.map(\.content),
            ["Second window", "Second answer"])
    }
}
