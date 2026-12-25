//
//  Night591TwoQuestionsConsentTests.swift
//  OpenIntelligenceTests
//
//  Two questions on the one engine every window shares, and what the person says about each (5.9.1). Through 5.9 a Just
//  Once was kept on the engine: another window's question found it and went to Private Cloud Compute unasked, and a new
//  question took it away from a run still going. A second request also answered the first one's open sheet with Don't
//  Allow. These run the engine's own consent step inside `answeringOneQuestion`, which `query` runs every question in.
//  Not covered: a question answered by Private Cloud Compute, which needs a device that has it.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591TwoQuestionsConsentTests: XCTestCase {
    private var engine: RAGService!

    override func setUp() async throws {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        engine.asksThroughRelay = false
        let before = engine.cloudConsent[.applePCC] ?? .notDetermined
        engine.setCloudConsentState(.notDetermined, for: .applePCC)
        addTeardownBlock { @MainActor in engine.setCloudConsentState(before, for: .applePCC) }
        self.engine = engine
    }

    override func tearDown() async throws { engine = nil }

    private func record(_ question: String) -> CloudTransmissionRecord {
        CloudTransmissionRecord(
            provider: .applePCC, modelName: "Apple Private Cloud Compute", promptPreview: question,
            promptCharacterCount: question.count, contextChunkCount: 1, contextHashes: [], estimatedBytes: 1_000)
    }

    private func waitForSheet(_ record: CloudTransmissionRecord, opens: Bool = true) async throws {
        for _ in 0..<150 where engine.pendingCloudConsent?.id != record.id {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(engine.pendingCloudConsent?.id, record.id, "\(record.promptPreview): its sheet never came up")
        if opens { openConsentSheet(for: record) }
    }

    private func waitInLine(_ record: CloudTransmissionRecord) async throws {
        for _ in 0..<150 where !RAGService.consentLine.contains(record.id) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(RAGService.consentLine.contains(record.id), "\(record.promptPreview) isn't in the line")
    }

    private func ask(_ record: CloudTransmissionRecord) async -> CloudConsentDecision {
        await engine.cloudConsentDecision(for: .applePCC, record: record)
    }

    /// Asks for one record as a question of its own.
    private func question(_ record: CloudTransmissionRecord) -> Task<CloudConsentDecision, Never> {
        Task { await engine.answeringOneQuestion { await self.ask(record) } }
    }

    private func shortenTheLimit(to limit: Duration) {
        let saved = RAGService.consentSheetLimit
        RAGService.consentSheetLimit = limit
        addTeardownBlock { @MainActor in RAGService.consentSheetLimit = saved }
    }

    // MARK: Just Once

    /// Fails on 5.9's engine, where the second question finds the first one's Just Once.
    func testJustOnceCoversEveryStepOfItsQuestionAndNoOther() async throws {
        let (first, second) = (record("first"), record("second"))
        let laterSteps = [record("a later step"), record("a step in a task of its own")]
        let runs = Task {
            await engine.answeringOneQuestion {
                var decisions = [await self.ask(first)]
                try? await Task.sleep(for: .milliseconds(600))
                decisions.append(await self.ask(laterSteps[0]))
                decisions.append(await Task { await self.ask(laterSteps[1]) }.value)
                return decisions
            }
        }
        try await waitForSheet(first)
        let other = question(second)
        try await waitInLine(second)
        XCTAssertEqual(engine.pendingCloudConsent?.id, first.id, "the second question took the first one's sheet")

        await engine.resolveCloudConsent(first.id, decision: .allowOnce)
        try await waitForSheet(second)
        // The long run goes on while the other question's sheet is up, and doesn't ask again.
        let decisions = try await within { await runs.value }
        XCTAssertEqual(decisions, [.allowOnce, .allowOnce, .allowOnce])
        XCTAssertEqual(engine.pendingCloudConsent?.id, second.id, "the first one's Just Once answered the second")

        await engine.resolveCloudConsent(second.id, decision: .allowOnce)
        let decision = try await within { await other.value }
        XCTAssertEqual(decision, .allowOnce)
    }

    private struct Failed: Error {}

    func testJustOnceIsGoneOnceTheQuestionEnds() async throws {
        for ending in ["answered", "failed", "stopped"] {
            let first = record(ending)
            var asked: QuestionInProgress?
            let run = Task {
                try await engine.answeringOneQuestion {
                    asked = RAGService.questionInProgress
                    _ = await self.ask(first)
                    if ending == "failed" { throw Failed() }
                    if ending == "stopped" { try await Task.sleep(for: .seconds(60)) }
                }
            }
            try await waitForSheet(first)
            await engine.resolveCloudConsent(first.id, decision: .allowOnce)
            if ending == "stopped" {
                for _ in 0..<100 where asked?.allows(.applePCC) != true { try await Task.sleep(for: .milliseconds(20)) }
                XCTAssertEqual(asked?.allows(.applePCC), true)
                run.cancel()
            }
            _ = try await within { await run.result }
            XCTAssertEqual(asked?.hasEnded, true, ending)
            XCTAssertEqual(asked?.allows(.applePCC), false, ending)

            // Also for a step left over from it, which runs as a question of its own.
            let left = record("after \(ending)")
            let leftover = Task {
                await RAGService.$questionInProgress.withValue(asked) {
                    await engine.answeringOneQuestion { await self.ask(left) }
                }
            }
            try await waitForSheet(left)
            await engine.resolveCloudConsent(left.id, decision: .allowOnce)
            _ = try await within { await leftover.value }
        }
    }

    /// Never, saved while a question with a Just Once is running, stops its next step.
    func testNeverWinsOverAJustOnce() async throws {
        let asked = QuestionInProgress()
        asked.allowOnce(.applePCC)
        engine.setCloudConsentState(.denied, for: .applePCC)
        let step = record("a later step")
        let decision = try await within {
            await RAGService.$questionInProgress.withValue(asked) { await self.ask(step) }
        }
        XCTAssertEqual(decision, .deny)
    }

    // MARK: The line

    /// Fails on 5.9's engine, where the second request answers the first with Don't Allow.
    func testRequestsAreShownInTheOrderTheyWereAskedAndAStoppedOneLeaves() async throws {
        let records = ["first", "stopped", "third"].map { record($0) }
        let first = question(records[0])
        try await waitForSheet(records[0])
        let stopped = question(records[1])
        try await waitInLine(records[1])
        let third = question(records[2])
        try await waitInLine(records[2])
        XCTAssertEqual(RAGService.consentLine.filter(records.map(\.id).contains), records.map(\.id))

        stopped.cancel()
        let left = try await within { await stopped.value }
        XCTAssertEqual(left, .deny)
        XCTAssertFalse(RAGService.consentLine.contains(records[1].id), "a stopped question kept its place")
        XCTAssertEqual(engine.pendingCloudConsent?.id, records[0].id, "stopping the second closed the first one's sheet")

        await engine.resolveCloudConsent(records[0].id, decision: .allowOnce)
        let decision = try await within { await first.value }
        XCTAssertEqual(decision, .allowOnce)
        try await waitForSheet(records[2])
        await engine.resolveCloudConsent(records[2].id, decision: .allowOnce)
        _ = try await within { await third.value }
        XCTAssertEqual(engine.cloudConsent[.applePCC] ?? .notDetermined, .notDetermined, "a choice was saved")
    }

    /// The person reads the first sheet for longer than a request may go unshown. The second one's time starts after it.
    func testTheTimeToShowASheetStartsWithItsTurn() async throws {
        shortenTheLimit(to: .milliseconds(800))
        let (first, second) = (record("first"), record("second"))
        let reading = question(first)
        try await waitForSheet(first)
        let waiting = question(second)
        try await waitInLine(second)
        try await Task.sleep(for: .milliseconds(1_800))
        XCTAssertEqual(engine.pendingCloudConsent?.id, first.id, "an open sheet waits for the person")
        XCTAssertTrue(RAGService.consentLine.contains(second.id), "it was given up while it waited its turn")

        await engine.resolveCloudConsent(first.id, decision: .allowOnce)
        _ = try await within { await reading.value }
        try await waitForSheet(second, opens: false)
        // No window opens this one.
        let decision = try await within { await waiting.value }
        XCTAssertEqual(decision, .deny)
        XCTAssertNil(engine.pendingCloudConsent)
        RAGService.unseenConsentRequests.remove(second.id)
    }

    /// A sheet nobody saw is asked for once in a question, and the next question asks again.
    func testASheetNobodySawIsAboutItsOwnQuestion() async throws {
        shortenTheLimit(to: .seconds(1))
        let steps = [record("first step"), record("second step")]
        let run = Task {
            await engine.answeringOneQuestion {
                let first = await self.ask(steps[0])
                let started = ContinuousClock.now
                let second = await self.ask(steps[1])
                return (first, second, ContinuousClock.now - started)
            }
        }
        let (first, second, wait) = try await within { await run.value }
        XCTAssertEqual([first, second], [.deny, .deny])
        XCTAssertLessThan(wait, .milliseconds(500), "every step of a long run would wait for a sheet nobody sees")
        steps.forEach { RAGService.unseenConsentRequests.remove($0.id) }
        XCTAssertEqual(engine.cloudConsent[.applePCC] ?? .notDetermined, .notDetermined, "a choice was saved")

        shortenTheLimit(to: .seconds(15))
        let next = record("the next question")
        let asking = question(next)
        try await waitForSheet(next)
        await engine.resolveCloudConsent(next.id, decision: .allowOnce)
        let decision = try await within { await asking.value }
        XCTAssertEqual(decision, .allowOnce)
    }

    // MARK: Finishing early

    /// Through 5.9 Stop on a finished text ended the checks of whichever answer the engine was on.
    func testFinishingOneAnswerLeavesTheOthersChecksAlone() async throws {
        let (first, second) = (QuestionInProgress(), QuestionInProgress())
        func checks(_ question: QuestionInProgress) -> Task<Bool, Error> {
            Task {
                try await RAGService.$questionInProgress.withValue(question) {
                    try await engine.runFinishableStage {
                        try await Task.sleep(for: .milliseconds(700))
                        return true
                    } ?? false
                }
            }
        }
        let (one, two) = (checks(first), checks(second))
        try await Task.sleep(for: .milliseconds(100))
        first.finishAnswerNow()
        let ended = try await within { try await one.value }
        let ran = try await within { try await two.value }
        XCTAssertFalse(ended)
        XCTAssertTrue(ran, "Stop in one window ended the checks of the other's answer")
        XCTAssertFalse(second.finishRequested)
    }
}
