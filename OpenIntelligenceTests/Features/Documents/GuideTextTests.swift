//
//  GuideTextTests.swift
//  OpenIntelligenceTests
//
//  The three guides the app ships are cited back to people as fact, so a figure in them that no mode reads becomes a
//  wrong answer. These pin the lines corrected on 2026-12-24. Not covered: the guides' other claims.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class GuideTextTests: XCTestCase {

    private var guides: String {
        SampleDocumentManager.shared.sampleBodiesByName.values.joined(separator: "\n")
    }

    /// Passages are embedded through Core ML on every platform since 5.8.
    func testNoGuideSaysCoreAIMakesTheEmbeddings() {
        XCTAssertFalse(guides.contains("Core ML and Core AI"))
        XCTAssertTrue(guides.contains("Core ML for embeddings and re-ranking"))
    }

    /// Deep Think and Maximum don't read the per-mode figures the guide gave them through 5.9.
    func testTheModesAreDescribedByWhatTheyRun() throws {
        let body = try XCTUnwrap(SampleDocumentManager.shared.sampleBodiesByName["RAG Technical Architecture"])
        for gone in ["35 candidates", "50 candidates per step", "hypothetical answer", "up to 12 query variants"] {
            XCTAssertFalse(body.contains(gone), gone)
        }
        // Standard reads these, so they stay.
        XCTAssertTrue(body.contains("30 candidate passages, a similarity floor of 0.28"))
        XCTAssertTrue(body.contains("up to 5 phrasings of the question"))
    }

    /// The answer is on screen while it is checked, and Fact Check, not Response details, lists every claim.
    func testVerificationIsDescribedAsItHappens() {
        XCTAssertFalse(guides.contains("before showing it"))
        XCTAssertFalse(guides.contains("Response details list every claim"))
        XCTAssertTrue(guides.contains("Fact Check lists every claim"))
    }

    /// The Mac app's icon takes files; a folder goes on the Documents screen.
    func testTheGuideSendsAFolderToTheDocumentsScreen() {
        XCTAssertFalse(guides.contains("whole folder on the app's icon"))
    }
}
