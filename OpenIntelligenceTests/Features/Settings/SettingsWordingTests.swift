//
//  SettingsWordingTests.swift
//  OpenIntelligenceTests
//
//  Words on Settings, Plain English and the Private Cloud Compute sheet that said something the code does not do
//  (2026-12-24). Each check names the code that decides it.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class SettingsWordingTests: XCTestCase {
    // MARK: - Intelligence Mode

    private func detail(_ id: String) -> String {
        IntelligenceModeCard(
            mode: .maximum, windowTokens: 8_192, windowDescription: "8,192 tokens", deepThinkTarget: 95, maximumLimit: nil,
            privateCloudComputeCompiledIn: true, callout: { _ in "" }, onSelect: { _ in }
        ).steps.first { $0.id == id }?.detail ?? ""
    }

    /// `AgenticOrchestrator+Maximum` returns before its own expansion block can run.
    func testMaximumsLoopDoesNotClaimToSearchMore() {
        XCTAssertFalse(detail("phrasings").isEmpty)
        XCTAssertFalse(detail("phrasings").contains("when its findings stall"))
    }

    /// The loop reads each passage once, 3 a session, and can stop from the sixth.
    func testMaximumsSessionsMatchTheLoop() {
        XCTAssertTrue(detail("fifty").contains("5 to 50"))
        XCTAssertFalse(detail("fifty").contains("one and a half times"))
    }

    /// Library Settings has no switch for this.
    func testNoLibrarySettingIsClaimedForWithholding() {
        XCTAssertFalse(detail("withhold").isEmpty)
        XCTAssertFalse(detail("withhold").contains("library does not allow"))
    }

    /// Standard's call to `VerificationGateService.verify` passes no answer intent, so gate H judges nothing there.
    func testStandardIsNotSaidToRunTheCompletenessCheck() {
        let step = IntelligenceModeCard(
            mode: .standard, windowTokens: 8_192, windowDescription: "8,192 tokens", deepThinkTarget: 95, maximumLimit: nil,
            privateCloudComputeCompiledIn: true, callout: { _ in "" }, onSelect: { _ in }
        ).steps.first { $0.id == "withhold" }
        XCTAssertEqual(step?.modes, [.standard])
        XCTAssertFalse(step?.engine.contains("A to I") ?? true)
        XCTAssertTrue(GlossaryTermID.verificationGates.definition.technical.contains("without judging in Standard"))
    }

    // MARK: - Plain English

    func testSearchVectorsNameOnlyTheModelsThatRun() {
        let technical = GlossaryTermID.vector.definition.technical
        XCTAssertFalse(technical.contains("three other embedding providers"))
        XCTAssertTrue(technical.contains("384"))
        XCTAssertFalse(GlossaryTermID.embedBatch.definition.technical.contains("CoreAI"))
        XCTAssertFalse(GlossaryTermID.embedBatch.definition.plain.contains("Mac"))
    }

    /// `optimizedAgenticConfig` aims for one figure on every device that can run it.
    func testDeepThinksTargetIsNotGivenAsARange() {
        let technical = GlossaryTermID.selfRAG.definition.technical
        XCTAssertTrue(technical.contains("95%"))
        XCTAssertFalse(technical.contains("85% to 95%"))
    }

    /// The four labels are `SourceFidelityStatus`'s.
    func testEveryFidelityLabelIsExplained() {
        let term = GlossaryTermID.fidelity.definition
        for label in ["Source-Locked", "Partially Supported", "Not Enough Evidence", "Not Checked"] {
            XCTAssertTrue(term.plain.contains(label), "\(label) is not in the plain text")
            XCTAssertTrue(term.technical.contains(label), "\(label) is not in the technical text")
        }
        XCTAssertFalse(term.technical.contains("Standard mode's default"))
    }

    /// Every mode runs the gates on a written answer, so no entry may say a mode unlocks them.
    func testTheChecksAreNotSaidToBelongToTwoModes() {
        XCTAssertFalse(GlossaryTermID.qualityMode.definition.technical.contains("unlock"))
        XCTAssertFalse(GlossaryTermID.verificationGates.definition.plain.contains("Deep Think and Maximum run"))
        XCTAssertTrue(GlossaryTermID.verificationGates.definition.technical.contains("every mode"))
    }

    // MARK: - The Private Cloud Compute sheet

    /// The planner gives these three for an answer that would leave the device (`ModelExecutionPlanner`).
    func testTheSheetSaysWhyInWords() throws {
        for reason in [ModelRouteReason.userRequiredCloud, .localContextExceeded, .complexSynthesis] {
            let words = try XCTUnwrap(CloudConsentPromptView.plainReason(reason))
            XCTAssertNotEqual(words, reason.rawValue)
            XCTAssertTrue(words.contains(" "), "\(words) reads like a code name")
        }
    }

    func testAReasonToStayOnTheDeviceIsNotShown() {
        for reason in [ModelRouteReason.userRequiredLocal, .localContextFits, .networkUnavailable, .fallback] {
            XCTAssertNil(CloudConsentPromptView.plainReason(reason))
        }
    }
}
