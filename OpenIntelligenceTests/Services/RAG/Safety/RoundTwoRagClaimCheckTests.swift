//
//  RoundTwoRagClaimCheckTests.swift
//  OpenIntelligenceTests
//
//  The checks that compare an answer with its passages, corrected 2026-12-24: a wrong year read as Supported, and the
//  source-only check rejected right claims over spelling ("60 days" against "60-day") and over parts of words. No model
//  runs.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoRagClaimCheckTests: XCTestCase {
    private func passage(_ text: String) -> RetrievedChunk {
        RetrievedChunk(
            chunk: DocumentChunk(
                documentId: UUID(), content: text, embedding: [0], metadata: ChunkMetadata(chunkIndex: 0)),
            similarityScore: 0.9, rank: 1, sourceDocument: "Report.pdf", pageNumber: 1)
    }

    // MARK: Years

    private func contradictedYear(_ claim: String, against text: String) -> String? {
        VerificationGateService.contradictedYear(
            in: claim, passage: text, corpus: text.lowercased(), evidence: NumericValueExtractor.evidence(from: [text])
        ).map { "\($0.written) for \($0.stated)" }
    }

    func testAYearThePassageGivesDifferentlyIsNoticed() {
        XCTAssertEqual(
            contradictedYear("The company was founded in 1998.", against: "The company was founded in 1989."),
            "1998 for 1989")
        XCTAssertEqual(
            contradictedYear("The lease ends March 5, 2023.", against: "The lease ends March 5, 2024."), "2023 for 2024")
    }

    func testAYearThatIsStatedOrThatTheSentenceLeavesOutIsNot() {
        XCTAssertNil(contradictedYear("The company was founded in 1989.", against: "The company was founded in 1989."))
        XCTAssertNil(
            contradictedYear("In 2024 the rent was $1,200.", against: "The rent is $1,200 a month."),
            "a year the answer took from the document's own details")
        XCTAssertNil(
            contradictedYear(
                "It was founded in 1989 and sold in 2003.", against: "It was founded in 1989. It was sold in 2003."))
    }

    func testAWrongYearIsNotSupported() async {
        for (claim, expected) in [
            ("The company was founded in 1989.", true), ("The company was founded in 1998.", false),
        ] {
            let result = await VerificationGateService().verify(
                response: claim, query: "When was the company founded?",
                retrievedChunks: [passage("The company was founded in 1989.")], topScores: [0.9],
                structuredClaims: [StructuredRAGClaim(claim: claim, citations: ["S1"], isExtracted: true)])
            XCTAssertEqual(result.claimResults.map { $0.verdict == .supported }, [expected], claim)
        }
    }

    // MARK: Numbers with a decimal comma

    func testADecimalCommaInAPassageIsRead() {
        let cases: [(answer: String, passage: String, stated: Bool)] = [
            ("The dose is 2.5 mg.", "Die Dosis beträgt 2,5 mg.", true),
            ("The total is 1,234.56 EUR.", "Summe: 1.234,56 EUR", true),
            ("The dose is 3.5 mg.", "Die Dosis beträgt 2,5 mg.", false),
            ("The dose is 2.5 mg.", "Widget,2,5", false),
        ]
        for (answer, passage, stated) in cases {
            let evidence = NumericValueExtractor.evidence(from: [passage])
            XCTAssertEqual(NumericValueExtractor.firstUnsupportedMention(in: answer, evidence: evidence) == nil, stated, answer)
        }
    }

    // MARK: The source-only check

    func testAnAmountCountsHoweverTheDocumentWritesItsUnit() {
        for (amount, text) in [
            ("60 days", "at least sixty (60) days written notice"), ("60 days", "a 60-day notice"),
            ("60 days", "60 (sixty) days"), ("5 mg", "take 5mg daily"), ("10 minutes", "wait 10 min."),
            ("35 psi", "inflate to 35psi"), ("2.5 mg", "2,5 mg täglich"), ("2.5", "Dosis: 2,5 mg"),
        ] {
            XCTAssertTrue(SourceOnlyAnswerService.quantity(amount, isStatedIn: text), "\(amount) in \(text)")
        }
        for (amount, text) in [
            ("5 mg", "take 5 g daily"), ("60 days", "within 30 days"), ("60 days", "60 dollars"),
            ("10 minutes", "10 months"), ("1.50", "about 1,500 words"),
        ] {
            XCTAssertFalse(SourceOnlyAnswerService.quantity(amount, isStatedIn: text), "\(amount) in \(text)")
        }
    }

    func testAQuoteMatchesAPassageWithAccentsAndDashes() {
        let check = SourceOnlyAnswerService.shared
        XCTAssertTrue(
            check.foldedForComparison("Herr Müller arbeitet Montag–Freitag.")
                .contains(check.foldedForComparison("Muller arbeitet Montag-Freitag")))
        XCTAssertFalse(
            check.foldedForComparison("Herr Müller arbeitet Montag–Freitag.")
                .contains(check.foldedForComparison("Muller arbeitet Montag-Samstag")))
    }

    func testOrdinaryWordsAreNotARouteADurationOrADose() {
        for claim in ["42 participants reported it was given today.", "The Phase IV trial was completed."] {
            XCTAssertFalse(SourceOnlyAnswerService.claimMentionsRoute(claim), claim)
        }
        XCTAssertFalse(SourceOnlyAnswerService.claimMentionsDuration("It was reported today."))
        XCTAssertFalse(SourceOnlyAnswerService.claimMentionsDose("Smoking was forbidden."))
        for claim in ["It was given IV twice.", "An oral tablet was used.", "Mice were injected."] {
            XCTAssertTrue(SourceOnlyAnswerService.claimMentionsRoute(claim), claim)
        }
        XCTAssertTrue(SourceOnlyAnswerService.claimMentionsDuration("A 72-hour incubation."))
        XCTAssertTrue(SourceOnlyAnswerService.claimMentionsDose("They took 5 mg/kg each."))
    }

    func testARebuiltAnswersLabelCountsThePassagesShown() {
        let shown = [passage("General text."), passage("Rats lived in pairs."), passage("Mice lived alone.")]
        // The first passage was set aside by the domain filter, so the evidence starts at the second.
        XCTAssertEqual(
            SourceOnlyAnswerService.citationLabel(for: "E1", chunkId: shown[1].chunk.id, in: shown), "[S2]")
        XCTAssertEqual(
            SourceOnlyAnswerService.citationLabel(for: "E2", chunkId: shown[2].chunk.id, in: shown), "[S3]")
    }
}
