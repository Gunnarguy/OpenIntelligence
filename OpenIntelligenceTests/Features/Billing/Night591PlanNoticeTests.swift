//
//  Night591PlanNoticeTests.swift
//  OpenIntelligenceTests
//
//  What the plans screen says first on a device that can't run Apple's model (5.9.1).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591PlanNoticeTests: XCTestCase {
    func testNothingIsSaidWhereTheModelRuns() {
        XCTAssertNil(PlanDeviceNotice.text(for: nil, isAvailable: true))
    }

    func testEveryReasonSaysWhatNoPlanAdds() throws {
        for reason: AppleIntelligenceUnavailability? in [.deviceNotEligible, .notEnabled, .modelNotReady, .unknown, nil] {
            let text = try XCTUnwrap(PlanDeviceNotice.text(for: reason, isAvailable: false))
            XCTAssertTrue(text.contains("excerpts from your documents"), text)
            XCTAssertTrue(text.contains("Deep Think and Maximum can't run"), text)
            XCTAssertTrue(text.localizedCaseInsensitiveContains("every plan"), text)
        }
    }

    func testADeviceThatNeverCanSaysWhichDevicesCanAndWhatAPlanStillAdds() throws {
        let text = try XCTUnwrap(PlanDeviceNotice.text(for: .deviceNotEligible, isAvailable: false))
        XCTAssertTrue(text.contains(AppleIntelligenceCopy.supportedDevices))
        XCTAssertTrue(text.contains("documents, libraries and conversations, and watched folders"))
        XCTAssertFalse(text.contains("Settings"), "no setting turns it on")
        let off = try XCTUnwrap(PlanDeviceNotice.text(for: .notEnabled, isAvailable: false))
        XCTAssertTrue(off.contains("Settings > Apple Intelligence & Siri"))
    }

    func testTheLineUnderTheTableHoldsOnEveryDevice() {
        XCTAssertTrue(PlanBenefits.inEveryPlan.contains("on devices that can run them"))
    }
}
