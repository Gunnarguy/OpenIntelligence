//
//  Night591OneQuestionEngineTests.swift
//  OpenIntelligenceTests
//
//  A question from Siri or Shortcuts runs on an engine made for it. Through 5.9, with the app closed, that engine also
//  read the saved imports back and started the rebuilds among them, and the system's card for the action said only "5%
//  completed", so a question looked like an import (found 2026-12-24). Covers what an engine starts by itself and what
//  the card is told; not covered: how the system draws the card, the check three seconds after launch, and a Mac, where
//  the suite would save over the person's own import queue.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591OneQuestionEngineTests: XCTestCase {
    private var file: URL!
    private var holder: RAGService?
    /// Whether an action's engine carried its mark when its own work could begin.
    private var markedInTime: Bool?

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            keepTheAppsSavedImportQueue()
            holder = RAGService.activePresentedInstance
            RAGService.activePresentedInstance = nil
            file = FileManager.default.temporaryDirectory.appendingPathComponent("Night591-\(UUID().uuidString).txt")
            try Data("A note that was importing when the app closed.".utf8).write(to: file)
        #endif
    }

    override func tearDown() async throws {
        guard file != nil else { return }
        RAGService.activePresentedInstance = holder
        holder = nil
        try? FileManager.default.removeItem(at: file)
    }

    /// Saves an import cut short halfway, as the last run of the app left it.
    private func saveAnInterruptedImport() throws -> UUID {
        let item = IngestionItem(url: file, stage: .embedding)
        let state = RAGService.PersistedIngestionQueueState(
            items: [item], contexts: [RAGService.PersistedIngestionContext(id: item.id, context: .userInitiated)],
            tombstones: [], updatedAt: Date())
        try JSONEncoder().encode(state).write(to: AppSupportPaths.ingestionQueueURL(), options: .atomic)
        return item.id
    }

    /// Whether the engine reads the import back, which it does in its first moments or not at all.
    private func readsBack(_ id: UUID, _ engine: RAGService, within seconds: Double) async throws -> Bool {
        for _ in 0..<Int(seconds * 10) {
            if engine.ingestionItems.contains(where: { $0.id == id }) { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// The control comes last: a queue no engine can read would make the first check pass by itself.
    func testAQuestionsEngineLeavesTheSavedImportsAlone() async throws {
        let id = try saveAnInterruptedImport()
        let question = RAGService()
        question.asksThroughRelay = true
        let wasRead = try await readsBack(id, question, within: 3)
        XCTAssertFalse(wasRead, "a question read the interrupted import back")
        XCTAssertNil(RAGService.activePresentedInstance, "a question's engine stands in for the app's")

        let other = RAGService()
        defer { other.ingestionItems = [] }
        let isRead = try await readsBack(id, other, within: 20)
        XCTAssertTrue(isRead, "no engine reads this queue, so the check above shows nothing")
        XCTAssertEqual(other.ingestionItems.first { $0.id == id }?.stage, .paused, "it waits for the person")
        XCTAssertTrue(RAGService.activePresentedInstance === other)
    }

    /// The app opened while an action's engine holds its place, set up as `AppServices` does it.
    func testTheAppsOwnEngineReadsThemAtItsNextLaunch() async throws {
        let id = try saveAnInterruptedImport()
        let action = RAGService()
        action.asksThroughRelay = true
        RAGService.activePresentedInstance = action

        let app = RAGService()
        RAGService.activePresentedInstance = app
        app.isTheAppsEngine = true
        defer { app.ingestionItems = [] }

        let isRead = try await readsBack(id, app, within: 20)
        XCTAssertTrue(isRead, "the interrupted import is offered nowhere")
        XCTAssertFalse(action.ingestionItems.contains { $0.id == id })
    }

    private final class StandInModel: LLMService {
        var toolHandler: RAGToolHandler?
        var isAvailable: Bool { true }
        var modelName: String { "Stand-in" }
        func generate(prompt: String, context: String?, config: InferenceConfig) async throws -> LLMResponse {
            throw LLMError.modelUnavailable
        }
    }

    /// An engine starts its own work as soon as the step that makes it ends, so it has to be marked in that step. The
    /// task here is queued right behind the engine's own.
    func testAnActionMarksItsEngineBeforeItStartsAnything() async throws {
        AskActionRunner.makeEngine = {
            let engine = RAGService(llmService: StandInModel())
            Task { @MainActor in self.markedInTime = engine.asksThroughRelay }
            return engine
        }
        addTeardownBlock { @MainActor in AskActionRunner.makeEngine = { RAGService() } }

        // It names a document no library has, so it ends before a model is asked.
        _ = try? await AskActionRunner.ask("How much is the rent?", mode: .standard, documentIds: [UUID()])
        for _ in 0..<50 where markedInTime == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(markedInTime, true)
    }

    // MARK: - What the system's card says

    func testTheCardSaysWhatTheActionIsDoingFromTheStart() async throws {
        AskActionRunner.makeEngine = { RAGService(llmService: StandInModel()) }
        addTeardownBlock { @MainActor in AskActionRunner.makeEngine = { RAGService() } }
        let progress = Progress()
        _ = try? await AskActionRunner.ask(
            "Summarize it", doing: "Summarizing Lease.pdf", mode: .standard, documentIds: [UUID()],
            control: AskControl(progress: progress))
        XCTAssertEqual(progress.localizedDescription, "Summarizing Lease.pdf")
    }

    /// The engine's status line can name a file it is importing, which isn't what the action does.
    func testAStatusMovesTheBarAndLeavesTheWords() {
        let progress = Progress()
        let control = AskControl(progress: progress)
        control.begin("Summarizing Lease.pdf")
        XCTAssertEqual(progress.completedUnitCount, 0)
        control.report("Taxes.pdf: reading page 3")
        XCTAssertEqual(progress.localizedDescription, "Summarizing Lease.pdf")
        XCTAssertEqual(progress.completedUnitCount, 5)
    }
}
