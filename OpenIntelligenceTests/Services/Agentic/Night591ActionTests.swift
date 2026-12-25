//
//  Night591ActionTests.swift
//  OpenIntelligenceTests
//
//  Two rules for the Siri and Shortcuts actions (5.9.1). An action that hands back text from the person's documents or
//  conversations, or their files' names, or deletes a document, needs the device unlocked. And a Maximum question counts
//  toward the free plan's daily runs only when Maximum answered it, by the rule the chat uses too. Not covered: the
//  system asking for the unlock, and a Find action on a locked device, which need one.
//

import AppIntents
import XCTest

@testable import OpenIntelligence

@available(iOS 26.0, macOS 26.0, *)
@MainActor
final class Night591ActionTests: XCTestCase {
    func testActionsThatHandBackDocumentTextNeedTheDeviceUnlocked() {
        let policies: [(String, IntentAuthenticationPolicy)] = [
            ("Ask My Documents", QueryDocumentsIntent.authenticationPolicy),
            ("List Documents", ListDocumentsIntent.authenticationPolicy),
            ("Ask About a Document", AskDocumentIntent.authenticationPolicy),
            ("Summarize a Document", SummarizeDocumentIntent.authenticationPolicy),
            ("Compare Two Documents", CompareDocumentsIntent.authenticationPolicy),
            ("Ask a Library", SearchLibraryIntent.authenticationPolicy),
            ("List Conversations", ListEvidenceThreadsIntent.authenticationPolicy),
            ("Find Passages", SearchPassagesIntent.authenticationPolicy),
            ("Check a Claim", CheckClaimIntent.authenticationPolicy),
            ("Delete Documents", DeleteDocumentsIntent.authenticationPolicy),
            ("Ask About an Image", AnalyzeImageIntent.authenticationPolicy),
            ("Search with a Photo", VisualSearchIntent.authenticationPolicy),
            ("Check Import Status", DocumentImportStatusIntent.authenticationPolicy),
        ]
        for (name, policy) in policies { XCTAssertEqual(policy, .requiresAuthentication, name) }
    }

    func testExportConversationNeedsTheDeviceUnlocked() {
        XCTAssertEqual(ExportConversationIntent.authenticationPolicy, .requiresAuthentication)
    }

    func testActionsThatOnlyOpenTheAppOrAddToItRunLocked() {
        XCTAssertEqual(AddToLibraryIntent.authenticationPolicy, .alwaysAllowed)
        XCTAssertEqual(OpenLibraryIntent.authenticationPolicy, .alwaysAllowed)
        XCTAssertEqual(AskFollowUpIntent.authenticationPolicy, .alwaysAllowed)
    }

    /// Find Documents is Apple's action and can't ask for the unlock, so a document it returns keeps its file here while
    /// the device is locked.
    func testADocumentsFileIsNotHandedOverFromALockedDevice() async {
        let real = DocumentHandover.isUnlocked
        addTeardownBlock { @MainActor in DocumentHandover.isUnlocked = real }
        DocumentHandover.isUnlocked = { false }
        do {
            _ = try await OIDocumentEntityQuery.storedFileURL(for: UUID())
            XCTFail("the file was looked up")
        } catch {
            XCTAssertTrue(error is OIIntentError, "\(error)")
        }

        DocumentHandover.isUnlocked = { true }
        do {
            _ = try await OIDocumentEntityQuery.storedFileURL(for: UUID())
            XCTFail("no such document is stored")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile, "it got as far as looking")
        }
    }

    // MARK: Maximum's daily runs

    private func answer(_ mode: RAGQualityMode, gating: String? = nil, tokens: Int = 1) -> ResponseMetadata {
        ResponseMetadata(
            totalGenerationTime: 1, tokensGenerated: tokens, modelUsed: "Stand-in", retrievalTime: 0, gatingDecision: gating,
            qualityModeName: mode.displayName)
    }

    func testOnlyAnAnswerMaximumWroteUsesARun() throws {
        let suite = "Night591ActionTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let store = MaximumModeQuotaStore(defaults: defaults)
        var used: Int { store.currentState(limit: QuotaPolicy.freeMaximumModeDailyLimit).usedCount }

        ShortcutsPlanGate.countMaximumAnswer(answer(.standard), askedAt: Date(), store: store, metered: true)
        XCTAssertEqual(used, 0, "Standard finished it")
        ShortcutsPlanGate.countMaximumAnswer(
            answer(.maximum, gating: "excerpts_only"), askedAt: Date(), store: store, metered: true)
        XCTAssertEqual(used, 0, "it was the documents' own words")
        ShortcutsPlanGate.countMaximumAnswer(
            answer(.maximum, gating: "agentic_precision_extractive_override", tokens: 0), askedAt: Date(), store: store, metered: true)
        XCTAssertEqual(used, 0, "no model wrote it")
        ShortcutsPlanGate.countMaximumAnswer(answer(.maximum), askedAt: Date(), store: store, metered: false)
        XCTAssertEqual(used, 0, "a paid plan has no count")

        ShortcutsPlanGate.countMaximumAnswer(answer(.maximum), askedAt: Date(), store: store, metered: true)
        XCTAssertEqual(used, 1)
    }

    /// The chat reads this rule directly and the actions through `countMaximumAnswer`.
    func testARunIsCountedOnlyWhenTheModelWroteSomething() {
        XCTAssertTrue(QuotaPolicy.countsAsMaximumRun(answer(.maximum)))
        XCTAssertTrue(
            QuotaPolicy.countsAsMaximumRun(answer(.maximum, gating: "no_sources", tokens: 50)),
            "it searched and found nothing")
        XCTAssertFalse(
            QuotaPolicy.countsAsMaximumRun(
                answer(.maximum, gating: "agentic_precision_extractive_override", tokens: 0)), "the precision lookup")
        XCTAssertFalse(
            QuotaPolicy.countsAsMaximumRun(answer(.maximum, gating: "no_documents", tokens: 6)), "an empty library")
        XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(answer(.maximum, gating: "excerpts_only", tokens: 6)))
        XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(answer(.deepThink, tokens: 50)))
    }
}
