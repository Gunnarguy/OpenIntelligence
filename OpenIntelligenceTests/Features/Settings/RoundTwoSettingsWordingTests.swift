//
//  RoundTwoSettingsWordingTests.swift
//  OpenIntelligenceTests
//
//  Plain English's entry for the live checklist's red badge, the two links that went to the wrong page, and the
//  developer page's splitting check, found wrong on 2026-12-24.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoSettingsWordingTests: XCTestCase {
    /// The badge `VerificationGatesOverlayView` draws.
    func testTheRedBadgeIsFoundByTheWordsOnIt() {
        let found = Glossary.search("check failed").map(\.id)
        XCTAssertTrue(found.contains(.abstained))
        XCTAssertTrue(found.contains(.verificationGates))
        XCTAssertTrue(GlossaryTermID.abstained.definition.plain.contains("CHECK FAILED"))
        XCTAssertFalse(Glossary.all.contains { ($0.plain + $0.technical).contains("ABSTAINED") })
        XCTAssertTrue(Glossary.search("abstained").contains { $0.id == .abstained }, "its old name still finds it")
    }

    /// Onboarding's line and the Privacy Policy name all three; this entry, which that line opens, named the passages only.
    func testPrivateCloudComputeNamesEverythingThatIsSent() {
        let entry = GlossaryTermID.privateCloudCompute.definition
        for sent in ["question", "recent conversation", "passage"] {
            XCTAssertTrue(entry.plain.contains(sent), sent)
            XCTAssertTrue(entry.technical.contains(sent), sent)
        }
    }

    /// On a Mac the web address opens the browser, on a page with no way to write a review.
    func testWriteAReviewOpensTheAppStore() throws {
        let link = try XCTUnwrap(URLComponents(url: OpenIntelligenceLinks.writeReviewURL, resolvingAgainstBaseURL: false))
        #if os(macOS)
            XCTAssertEqual(link.scheme, "macappstore")
        #else
            XCTAssertEqual(link.scheme, "https")
        #endif
        XCTAssertEqual(link.host, "apps.apple.com")
        XCTAssertEqual(link.path, "/app/id\(OpenIntelligenceLinks.appStoreID)")
        XCTAssertEqual(link.query, "action=write-review")
    }

    func testTheRoadmapLinkIsThePublicPage() {
        XCTAssertEqual(OpenIntelligenceLinks.notionRoadmapURL.host, "gunzino.notion.site")
    }

    /// Its text was under the smallest passage size, so it came back whole whatever the splitting code did.
    func testTheSplittingCheckReachesTheSplittingCode() {
        XCTAssertTrue(CoreValidationView.splitsAText())
    }
}
