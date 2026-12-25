//
//  Night591AppleFeatureTests.swift
//  OpenIntelligenceTests
//
//  Which Apple Intelligence features Settings shows as unavailable, and the reason it gives (5.9.1).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591AppleFeatureTests: XCTestCase {
    func testNothingIsUnavailableWhereEverythingRuns() {
        let all = AppleFeatureAvailability(modelRuns: true)
        XCTAssertNil(all.writingTools)
        XCTAssertNil(all.screenAwareness)
        XCTAssertNil(all.contentTagging)
        XCTAssertNil(all.imagePlayground)
        XCTAssertNil(all.smartReplies)
        XCTAssertFalse(all.modelNeverRuns)
    }

    func testAFeatureThatNeedsTheModelGivesTheModelsReason() {
        for reason: AppleIntelligenceUnavailability? in [.deviceNotEligible, .notEnabled, .modelNotReady, .unknown, nil] {
            let none = AppleFeatureAvailability(modelRuns: false, modelReason: reason)
            let expected = AppleIntelligenceCopy.status(for: reason)
            XCTAssertEqual(none.writingTools, expected)
            XCTAssertEqual(none.screenAwareness, expected)
            XCTAssertEqual(none.contentTagging, expected)
            XCTAssertEqual(none.imagePlayground, expected)
            XCTAssertNil(none.smartReplies, "they come from the answer's structure too")
            XCTAssertEqual(none.modelNeverRuns, reason == .deviceNotEligible, "only then is the switch fixed")
        }
    }

    func testAFeatureTheSystemRefusesSaysSoWithTheModelRunning() {
        XCTAssertEqual(
            AppleFeatureAvailability(modelRuns: true, systemWritingTools: false).writingTools,
            "Not supported on this device")
        XCTAssertEqual(
            AppleFeatureAvailability(modelRuns: true, systemImagePlayground: false).imagePlayground,
            "Image Playground isn't available right now")
    }

    func testAPrivacyChoiceThatStopsIllustrateIsTheReasonShown() {
        XCTAssertEqual(
            AppleFeatureAvailability(modelRuns: true, illustrateRefusal: .onDevicePicked).imagePlayground,
            "Needs Private Cloud Compute, and On-Device is picked")
        XCTAssertEqual(
            AppleFeatureAvailability(modelRuns: true, illustrateRefusal: .neverAllowed).imagePlayground,
            "Needs Private Cloud Compute, and its permission is Never")
    }

    func testQuotesOnlyMakesNoSmartReplies() {
        XCTAssertNotNil(AppleFeatureAvailability(modelRuns: true, quotesOnly: true).smartReplies)
    }
}
