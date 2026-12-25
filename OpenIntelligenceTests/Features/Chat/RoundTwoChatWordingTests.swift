//
//  RoundTwoChatWordingTests.swift
//  OpenIntelligenceTests
//
//  Response Details' line about an answer's claims, found wrong on 2026-12-24: "Some of this answer could not be fully
//  verified. Fact Check supports 1 of its 1 claims.", which says two opposite things.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoChatWordingTests: XCTestCase {
    private func detail(
        _ level: SourceFidelityStatus.FidelityLevel, _ verdicts: [StructuredAnswer.Claim.VerificationVerdict?]
    ) -> String {
        SourceFidelityStatus.detail(
            for: level,
            claims: verdicts.map {
                StructuredAnswer.Claim(
                    claim: "A claim.", evidenceIds: [], confidence: 0.5, isExtracted: false, verificationVerdict: $0,
                    verificationDetails: nil)
            }, gaveNoAnswer: false)
    }

    func testEveryClaimSupportedDoesNotReadAsSomeUnverified() {
        for line in [detail(.partiallySupported, [.supported]), detail(.partiallySupported, [.supported, .supported])] {
            XCTAssertFalse(line.contains("couldn't be fully verified"), line)
            XCTAssertTrue(line.contains("didn't pass every check"), line)
        }
    }

    func testOneClaimIsNotCountedAsOneOfOne() {
        for verdict in [StructuredAnswer.Claim.VerificationVerdict.supported, .partial, .unsupported] {
            for level in [SourceFidelityStatus.FidelityLevel.partiallySupported, .sourceLocked] {
                XCTAssertFalse(detail(level, [verdict]).contains("1 claims"), detail(level, [verdict]))
            }
        }
        XCTAssertTrue(detail(.partiallySupported, [.partial]).contains("doesn't fully support its one claim"))
    }

    func testSomeClaimsAreStillCounted() {
        XCTAssertTrue(detail(.partiallySupported, [.supported, .partial, nil]).contains("1 of its 3 claims"))
    }
}
