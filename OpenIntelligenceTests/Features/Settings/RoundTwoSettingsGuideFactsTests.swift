//
//  RoundTwoSettingsGuideFactsTests.swift
//  OpenIntelligenceTests
//
//  Figures the bundled guides and Plain English state, compared with the constants they come from, so a release that
//  changes one fails here until the text is changed too. The app cites the guides as fact. Not covered: claims with no
//  constant behind them.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoSettingsGuideFactsTests: XCTestCase {
    private func guide(_ name: String) throws -> String {
        try XCTUnwrap(SampleDocumentManager.shared.sampleBodiesByName[name], name)
    }

    /// The text from a heading to the next one of any level.
    private func section(_ heading: String, of body: String) throws -> String {
        let start = try XCTUnwrap(body.range(of: heading + "\n"), heading)
        let rest = body[start.upperBound...]
        return String(rest[..<(rest.range(of: "\n#")?.lowerBound ?? rest.endIndex)])
    }

    private func written(_ number: Int) -> String {
        number.formatted(.number.locale(Locale(identifier: "en_US")))
    }

    private func inWords(_ number: Int) throws -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        return try XCTUnwrap(formatter.string(from: NSNumber(value: number)))
    }

    // MARK: - Plans

    func testThePlansAreTheOnesTheAppEnforces() throws {
        let body = try guide("OpenIntelligence Product Guide")
        let free = try section("### Free", of: body)
        XCTAssertTrue(free.contains("- \(written(QuotaPolicy.freeDocumentLimit)) documents"))
        XCTAssertTrue(free.contains("- \(written(QuotaPolicy.freeLibraryLimit)) library"))
        let runs = try inWords(QuotaPolicy.freeMaximumModeDailyLimit)
        XCTAssertTrue(free.contains("limited to \(runs) runs a day"))

        let pro = try section("### Pro Monthly / Annual", of: body)
        XCTAssertTrue(pro.contains("Up to \(written(QuotaPolicy.proDocumentLimit)) documents"))
        XCTAssertTrue(pro.contains("Up to \(written(QuotaPolicy.proLibraryLimit)) libraries"))

        let lifetime = try section("### Lifetime", of: body)
        XCTAssertTrue(QuotaPolicy.isUnlimitedDocumentLimit(QuotaPolicy.lifetimeDocumentLimit))
        XCTAssertTrue(lifetime.contains("Unlimited documents"))
        XCTAssertTrue(lifetime.contains("Up to \(written(QuotaPolicy.lifetimeLibraryLimit)) libraries"))
    }

    // MARK: - Files

    func testEveryAudioAndVideoTypeNamedIsOneTheAppTranscribes() throws {
        let body = try guide("OpenIntelligence Product Guide")
        let service = AudioTranscriptionService.shared
        for kind in ["Audio", "Video"] {
            let line = try XCTUnwrap(body.split(separator: "\n").first { $0.hasPrefix("- **\(kind):** ") }, kind)
            let names = line.dropFirst("- **\(kind):** ".count).prefix { $0 != "." }.split(separator: ",")
            XCTAssertGreaterThan(names.count, 2, kind)
            for name in names {
                let type = name.trimmingCharacters(in: .whitespaces).lowercased()
                XCTAssertTrue(service.supportedExtensions.contains(type), "\(type) is named under \(kind)")
            }
        }
        let hours = try inWords(service.maxTotalDurationSeconds / 3600)
        XCTAssertTrue(body.contains("up to \(hours) hours per file"))
    }

    // MARK: - How it answers

    func testStandardsFiguresAreTheOnesItReads() throws {
        let body = try guide("RAG Technical Architecture")
        let mode = RAGQualityMode.standard
        let floor = String(format: "%.2f", mode.minSimilarity)
        let threshold = String(format: "%.2f", mode.verificationConfidenceThreshold)
        XCTAssertTrue(body.contains("\(mode.initialTopK) candidate passages, a similarity floor of \(floor)"))
        XCTAssertTrue(body.contains("Verification confidence threshold \(threshold)"))
    }

    func testTheGuideNamesTheEmbeddingModelThatRuns() throws {
        let revision = CoreMLSentenceEmbeddingProvider().modelRevision
        let model = String(revision.prefix { $0 != "@" })
        XCTAssertFalse(model.isEmpty)
        XCTAssertTrue(try guide("RAG Technical Architecture").contains(model), model)
    }

    func testPlainEnglishGivesDeepThinksOwnTarget() throws {
        let device = DeviceCapabilityService.shared
        try XCTSkipUnless(device.supportsAppleIntelligence, "Deep Think has its target where Apple Intelligence runs")
        let target = Int((device.optimizedAgenticConfig().confidenceThreshold * 100).rounded())
        XCTAssertTrue(GlossaryTermID.selfRAG.definition.technical.contains("aims for is \(target)%"))
    }
}
