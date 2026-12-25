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

        ChatScreen.countMaximumRun(answer("Maximum"), in: store)
        XCTAssertEqual(store.maximumModeRemainingUses, 2)
        ChatScreen.countMaximumRun(answer("Standard"), in: store)
        ChatScreen.countMaximumRun(
            answer("Maximum", gating: RAGService.excerptsGatingDecision(excerptCount: 3)), in: store)
        XCTAssertEqual(store.maximumModeRemainingUses, 2, "Maximum didn't write either of those")
        ChatScreen.countMaximumRun(answer("Maximum"), in: store)
        ChatScreen.countMaximumRun(answer("Maximum"), in: store)
        XCTAssertFalse(store.canUseMaximumModeNow)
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
            for _ in source.components(separatedBy: "consumeMaximumModeUseIfNeeded()").dropFirst() {
                spending.append(file.lastPathComponent)
            }
        }
        guard !spending.isEmpty || !counting.isEmpty else { throw XCTSkip("The source isn't reachable from here") }
        XCTAssertEqual(spending, ["ChatScreen+Sending.swift"], "only countMaximumRun spends one")
        XCTAssertEqual(counting.keys.sorted(), ["ChatScreen+Actions.swift", "ChatScreen+Sending.swift"])
        for (name, source) in counting {
            let parts = source.components(separatedBy: "self.countMaximumRun(response.metadata)")
            XCTAssertEqual(parts.count, 2, name)
            let before = parts[0].split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) } ?? ""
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
