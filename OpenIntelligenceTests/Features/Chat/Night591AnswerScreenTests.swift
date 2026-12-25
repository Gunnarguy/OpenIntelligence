//
//  Night591AnswerScreenTests.swift
//  OpenIntelligenceTests
//
//  Which answers use one of the free plan's Maximum runs, that the chat counts each one, what the plan's limit messages
//  say, and when a failed Mac save is told (5.9.1). Not covered: the count moving as a real answer arrives, which takes
//  Apple's model.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591AnswerScreenTests: XCTestCase {
    private func answer(_ mode: String?, gating: String? = nil) -> ResponseMetadata {
        ResponseMetadata(
            totalGenerationTime: 1, tokensGenerated: 10, modelUsed: "Apple Foundation Model", retrievalTime: 0,
            gatingDecision: gating, qualityModeName: mode)
    }

    // MARK: - Maximum runs

    func testOnlyAnAnswerMaximumWroteUsesARun() {
        XCTAssertTrue(QuotaPolicy.countsAsMaximumRun(answer("Maximum")))
        XCTAssertTrue(QuotaPolicy.countsAsMaximumRun(answer("Maximum", gating: "passed")))
        XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(answer("Deep Think")))
        XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(answer("Standard")), "handed to Standard")
        XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(answer(nil)), "an answer saved before modes were recorded")
    }

    func testExcerptsShownBecauseTheModelCouldNotRunUseNoRun() {
        for count in [0, 3] {
            XCTAssertFalse(
                QuotaPolicy.countsAsMaximumRun(
                    answer("Maximum", gating: RAGService.excerptsGatingDecision(excerptCount: count))))
        }
    }

    func testTheFreeLimitItselfIsUnchanged() {
        XCTAssertEqual(QuotaPolicy.freeMaximumModeDailyLimit, 3)
    }

    func testEachMaximumAnswerThatArrivesUsesOneRun() throws {
        let suite = "Night591AnswerScreenTests.runs"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EntitlementStore(billingService: StoreKitBillingService(), defaults: defaults)
        XCTAssertEqual(store.effectiveTier, .free)
        XCTAssertEqual(store.maximumModeRemainingUses, 3)

        ChatScreen.countMaximumRun(answer("Maximum"), askedAt: Date(), in: store)
        XCTAssertEqual(store.maximumModeRemainingUses, 2)
        ChatScreen.countMaximumRun(answer("Standard"), askedAt: Date(), in: store)
        ChatScreen.countMaximumRun(
            answer("Maximum", gating: RAGService.excerptsGatingDecision(excerptCount: 3)), askedAt: Date(), in: store)
        XCTAssertEqual(store.maximumModeRemainingUses, 2, "Maximum didn't write either of those")
        ChatScreen.countMaximumRun(answer("Maximum"), askedAt: Date(), in: store)
        ChatScreen.countMaximumRun(answer("Maximum"), askedAt: Date(), in: store)
        XCTAssertFalse(store.canUseMaximumModeNow)
    }

    /// A Maximum answer the app ended before saving is shown after a relaunch, and uses its run then: on the day it was
    /// asked, and only when Maximum's model wrote it.
    func testARestoredMaximumAnswerUsesItsRun() throws {
        let suite = "Night591AnswerScreenTests.restored"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EntitlementStore(billingService: StoreKitBillingService(), defaults: defaults)
        let saved = PendingAnswerStore.current
        defer { if let saved { PendingAnswerStore.save(saved) } else { PendingAnswerStore.clear() } }

        func kept(_ mode: RAGQualityMode, fromLongRun: Bool, askedAt: Date = Date()) throws -> PendingAnswerStore.Record {
            let id = UUID()
            PendingAnswerStore.save(
                PendingAnswerStore.Record(
                    messageId: id, question: "When is rent due?", mode: mode.rawValue, containerId: nil,
                    askedAt: askedAt, resumed: false))
            PendingAnswerStore.keepAnswer("On the first.", forQuestion: id, fromLongRun: fromLongRun)
            return try XCTUnwrap(PendingAnswerStore.current)
        }
        ChatScreen.countRestoredMaximumRun(try kept(.deepThink, fromLongRun: true), in: store)
        ChatScreen.countRestoredMaximumRun(try kept(.maximum, fromLongRun: false), in: store)
        XCTAssertEqual(store.maximumModeRemainingUses, 3, "Maximum's model wrote neither")
        let yesterday = Date(timeIntervalSinceNow: -24 * 60 * 60)
        ChatScreen.countRestoredMaximumRun(try kept(.maximum, fromLongRun: true, askedAt: yesterday), in: store)
        XCTAssertEqual(store.maximumModeRemainingUses, 3, "yesterday's run isn't one of today's")
        ChatScreen.countRestoredMaximumRun(try kept(.maximum, fromLongRun: true), in: store)
        XCTAssertEqual(store.maximumModeRemainingUses, 2)
    }

    /// Both ways the chat gets an answer, a question and Go Deeper, count it once it's in the conversation, and nothing
    /// else on a screen spends a run. Read from the source: running either takes Apple's model.
    func testTheChatCountsAnAnswerOnceItIsInTheConversation() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let screens = root.appendingPathComponent("OpenIntelligence/Features")
        guard let files = FileManager.default.enumerator(at: screens, includingPropertiesForKeys: nil) else {
            throw XCTSkip("The source isn't reachable from here")
        }
        var counting: [String: String] = [:]
        var spending: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            if source.contains("self.countMaximumRun(") { counting[file.lastPathComponent] = source }
            for _ in source.components(separatedBy: "consumeMaximumModeUseIfNeeded(").dropFirst() {
                spending.append(file.lastPathComponent)
            }
        }
        guard !spending.isEmpty || !counting.isEmpty else { throw XCTSkip("The source isn't reachable from here") }
        XCTAssertEqual(spending, ["ChatScreen+Sending.swift"], "only countMaximumRun spends one")
        XCTAssertEqual(counting.keys.sorted(), ["ChatScreen+Actions.swift", "ChatScreen+Sending.swift"])
        for (name, source) in counting {
            let parts = source.components(separatedBy: "self.countMaximumRun(response.metadata, askedAt: askedAt)")
            XCTAssertEqual(parts.count, 2, name)
            var lines = parts[0].split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) }
            // A sent question's record goes first, so an app that ends here can't count its answer again.
            if name == "ChatScreen+Sending.swift" {
                XCTAssertTrue(lines.popLast()?.contains("self.finishPendingQuestion(questionId, with: assistant)") == true)
            }
            let before = lines.last ?? ""
            XCTAssertTrue(before.contains("self.appendAndPersistMessage("), "\(name): \(before)")
        }
    }

    // MARK: - Limit messages

    func testTheLimitMessagesSayConversationsAndNothingAboutMerging() {
        let conversations = EvidenceThreadQuotaError(limit: 5, tier: .free)
        XCTAssertEqual(
            conversations.errorDescription, "You've reached the Free plan's limit of 5 conversations in a library.")
        let libraries = LibraryQuotaError(limit: 1, attemptedCount: nil, tier: .free)
        let texts = [
            conversations.errorDescription, conversations.recoverySuggestion, libraries.errorDescription,
            libraries.recoverySuggestion,
        ].compactMap { $0?.lowercased() }
        XCTAssertEqual(texts.count, 4)
        for text in texts {
            XCTAssertFalse(text.contains("thread"), text)
            XCTAssertFalse(text.contains("merg"), text)
        }
    }

    func testLifetimeIsNotToldToUpgrade() {
        func advice(_ tier: WorkspaceTier?) -> String {
            LibraryQuotaError(limit: 20, attemptedCount: 21, tier: tier).recoverySuggestion ?? ""
        }
        XCTAssertEqual(advice(.lifetime), "Delete a library to make room.")
        for tier: WorkspaceTier? in [.free, .pro, nil] { XCTAssertTrue(advice(tier).contains("upgrade")) }
    }

    // MARK: - Saving on a Mac

    #if os(macOS)
        func testASavePanelThatDoesNotOpenIsNotTakenForCancel() {
            XCTAssertTrue(MacSavePanel.didNotOpen(.abort))
            XCTAssertFalse(MacSavePanel.didNotOpen(.cancel))
            XCTAssertFalse(MacSavePanel.didNotOpen(.OK))
        }
    #endif
}
