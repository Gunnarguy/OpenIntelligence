//
//  RoundTwoRagStateQuestionTests.swift
//  OpenIntelligenceTests
//
//  A question about an indicator light is read as one in every tense (2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoRagStateQuestionTests: XCTestCase {
    func testAQuestionAboutALightIsReadAsOne() {
        for question in [
            "What does it mean when the LED flashed three times?", "Why has the indicator blinked twice?",
            "What does it mean when the light pulses slowly?", "What does a red flashlight mean?",
            "What does the spotlight flashing rapidly mean?",
        ] {
            XCTAssertTrue(EvidenceScoringPolicyService.isStateLookupQuery(question), question)
        }
    }

    func testALeaseAndAFlightAreNotLights() {
        for question in [
            "What is the required deposit for a cancelled lease?", "What is covered if my flight is cancelled?",
        ] {
            XCTAssertFalse(EvidenceScoringPolicyService.isStateLookupQuery(question), question)
        }
    }
}
