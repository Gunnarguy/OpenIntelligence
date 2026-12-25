//
//  Night591GuideWordingTests.swift
//  OpenIntelligenceTests
//
//  The sample guides in plain words, and right about what 5.9.1 changed: where Illustrate makes its pictures, and what
//  an empty library is told.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591GuideWordingTests: XCTestCase {
    private var guides: String {
        SampleDocumentManager.shared.sampleBodiesByName.values.joined(separator: "\n")
    }

    func testTheGuidesMakeNoSalesClaims() {
        let guides = guides
        for gone in [
            "stands apart", "not a wrapper", "Apple-native", "The short version", "beats a bigger model",
            "without pretending", "giant prompt", "multi-project", "locked-down office", "privacy-preserving",
            "zero-retention", "more headroom", "You can audit it", "It is fast",
        ] {
            XCTAssertFalse(guides.contains(gone), gone)
        }
    }

    func testTheGuidesUseNoDashesOrSemicolons() {
        for (name, body) in SampleDocumentManager.shared.sampleBodiesByName {
            for mark in ["\u{2014}", "\u{2013}", ";"] {
                let line = body.components(separatedBy: "\n").first { $0.contains(mark) }
                XCTAssertNil(line, "\(name): \(line ?? "")")
            }
        }
    }

    func testTheGuidesSayWhereIllustrateMakesItsPictures() throws {
        guard SamplePCCCopy.compiledIn else { throw XCTSkip("This build has no Private Cloud Compute") }
        XCTAssertTrue(SamplePCCCopy.productGuideBullet.contains("Illustrate"))
        XCTAssertTrue(SamplePCCCopy.staysOnDeviceIntro.contains("Illustrate"))
        XCTAssertEqual(IllustrateGate.sourceLimit, 1000)
        XCTAssertTrue(
            SamplePCCCopy.availabilitySection.contains(
                "Up to 1,000 characters of the answer and a few words picked from them go to Apple's Image Playground"))
        XCTAssertTrue(SamplePCCCopy.privacyLines.contains("Illustrate"))
    }

    func testTheGuidesSayWhatAnEmptyLibraryIsTold() {
        XCTAssertTrue(guides.contains("doesn't answer from the model's own knowledge"))
        // And the exception, as the code has it.
        XCTAssertTrue(guides.contains("A greeting or a question to the app itself, such as \"What can you do?\", still gets a reply"))
        for question in ["Hello", "What can you do?"] {
            XCTAssertTrue(RAGService.mayAnswerWithoutPassages(question, allowUngroundedFallback: true), question)
        }
        XCTAssertFalse(RAGService.mayAnswerWithoutPassages("What is the rent?", allowUngroundedFallback: true))
    }
}
