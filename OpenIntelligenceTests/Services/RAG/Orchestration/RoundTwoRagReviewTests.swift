//
//  RoundTwoRagReviewTests.swift
//  OpenIntelligenceTests
//
//  What a review of the 2026-12-24 corrections found in them: a paper's own reference numbers stayed after a value and
//  became links to other sources, an answer cut in the middle of a number was shown as whole, a stray list number was
//  taken for a date, a year worked out from a passage was called wrong, and "sections 3,4" was read as 3.4. No model
//  runs.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoRagReviewTests: XCTestCase {
    private func passage(_ text: String) -> RetrievedChunk {
        RetrievedChunk(
            chunk: DocumentChunk(
                documentId: UUID(), content: text, embedding: [0], metadata: ChunkMetadata(chunkIndex: 0)),
            similarityScore: 0.9, rank: 1, sourceDocument: "Paper.pdf", pageNumber: 1)
    }

    /// The text an answer keeps, and that text with its links, for an answer whose first passage is `held`.
    private func finished(_ answer: String, held: String, sources: Int = 6) -> (text: String, linked: String) {
        let chunks = [passage(held)] + (2...sources).map { passage("Passage \($0)") }
        let text = RAGService.removingCopiedReferenceNumbers(answer, sources: chunks.map(\.chunk.contextText)).text
        return (text, CitationLinker.linkedMarkdown(text, evidence: [], retrievedChunks: chunks))
    }

    // MARK: Brackets of two numbers

    func testAPapersOwnPairAfterAValueComesOff() {
        for (written, kept) in [
            ("It reduced pain by 12% [3, 4].", "It reduced pain by 12%."),
            ("It was tried in 16 men [205, 206].", "It was tried in 16 men."),
            ("Healing took 5 days [3, 4].", "Healing took 5 days."),
            ("One group was small, n = 32 [2, 5].", "One group was small, n = 32."),
            ("It was first seen in 2019 [3-5].", "It was first seen in 2019."),
            ("It reduced pain by 12% [3-5].", "It reduced pain by 12%."),
        ] {
            let result = finished(written, held: written)
            XCTAssertEqual(result.text, kept)
            XCTAssertEqual(result.linked, kept)
        }
    }

    func testARangeOrAnIntervalAPassageWritesStaysAndIsNoLink() {
        for text in [
            "The normal range is [4, 6].", "The change was 5 (95% CI [2, 6]).", "The 95% confidence interval was [2, 6].",
            "Glucose was 95 mg/dL [70-99].", "Glucose was 400 mg/dL [70-99].", "Platelets were 250 [150-400].",
            "Take [2, 4] mg a day.",
        ] {
            let result = finished(text, held: text)
            XCTAssertEqual(result.text, text)
            XCTAssertEqual(result.linked, text)
        }
    }

    func testTwoSourcesNamedAfterARangeAreCitations() {
        for lead in ["Your hemoglobin is within the normal range", "The change interval", "The result was normal"] {
            let result = finished("\(lead) [2, 4].", held: "Hemoglobin 14 g/dL")
            XCTAssertEqual(result.text, "\(lead) [S2, S4].")
            XCTAssertEqual(result.linked.components(separatedBy: "citation://").count - 1, 2, result.linked)
        }
    }

    // MARK: The number in front of an answer

    func testAStrayListNumberIsNotADay() {
        XCTAssertEqual(
            RAGService.strippingStrayLeadingListNumber("1. In 2019 the company went public [S1]."),
            "In 2019 the company went public [S1].")
        XCTAssertEqual(
            RAGService.strippingStrayLeadingListNumber("1. About 1500 participants enrolled."),
            "About 1500 participants enrolled.")
        for date in ["1. Jänner 2024", "12. března 2024", "6. joulukuuta 2024", "12. 3. 2026 ist der Termin."] {
            XCTAssertEqual(RAGService.strippingStrayLeadingListNumber(date), date)
        }
    }

    // MARK: The last line

    func testAnAnswerCutAfterAFullSentenceEndsAtThatSentence() {
        let whole = "Rent is due on the first of each month."
        for cut in [
            " The tenant pays a deposit of $1,4", " The deposit is $1,4", " The deposit is $500",
            " The tenant pays $500 before the 1st and the landlord shall", "\nThe tenant pays a deposit of $1,4",
            "\nDeposit: $1,4", "\nThe tenant pays $500 before",
        ] {
            XCTAssertEqual(RAGService.trimIncompleteResponseTail(whole + cut), whole, cut)
        }
        // A line of a few words too: the number can be the part that was cut ("$500").
        XCTAssertEqual(
            RAGService.trimIncompleteResponseTail("Everything is refundable. Deposit $5"), "Everything is refundable.")
    }

    func testAShortOrLabelledValueOnItsOwnLineStays() {
        for line in [
            "Deposit: $1,400", "The notice is 60 days", "Deductible: $500 for each claim in the policy year",
            "Landlord: Dr. Jane Smith", "Due: 5 May", "Rent | $900 | first of the month",
        ] {
            let text = "These are the terms of the lease.\n" + line
            XCTAssertEqual(RAGService.trimIncompleteResponseTail(text), text)
        }
    }

    // MARK: Years

    func testAYearWorkedOutFromThePassageIsNotDenied() {
        func contradicted(_ claim: String, by text: String) -> String? {
            VerificationGateService.contradictedYear(
                in: claim, passage: text, corpus: text.lowercased(),
                evidence: NumericValueExtractor.evidence(from: [text])
            ).map { "\($0.written) for \($0.stated)" }
        }
        XCTAssertNil(contradicted("The three-year lease ends in 2027.", by: "The three-year lease starts in 2024."))
        XCTAssertNil(contradicted("The lease ends March 5, 2027.", by: "The lease starts March 5, 2024."))
        XCTAssertEqual(
            contradicted("In 1998 the company was founded.", by: "The company was founded in 1989."), "1998 for 1989")
        XCTAssertEqual(
            contradicted("The company was founded in 1998 by two brothers.", by: "The company was founded in 1989."),
            "1998 for 1989")
    }

    // MARK: Decimal commas

    func testAListWithoutSpacesIsNotADecimal() {
        let cases: [(answer: String, passage: String, stated: Bool)] = [
            ("The value is 3.4.", "For more, see sections 3,4 and 7.", false),
            ("The value is 12.13.", "This was shown before (refs 12,13).", false),
            ("The dose is 2.5 mg.", "Die Dosis beträgt 2,5 mg.", true),
            ("The price is 2.50.", "Der Preis beträgt €2,50.", true),
            ("The probability is 0.05.", "Das Niveau war p = 0,05.", true),
            ("The factor is 3.4.", "Summe 1.234,56 bei Faktor 3,4", true),
        ]
        for (answer, passage, stated) in cases {
            let evidence = NumericValueExtractor.evidence(from: [passage])
            XCTAssertEqual(
                NumericValueExtractor.firstUnsupportedMention(in: answer, evidence: evidence) == nil, stated, passage)
        }
        XCTAssertFalse(SourceOnlyAnswerService.quantity("3.4", isStatedIn: "See sections 3,4 and 7."))
        XCTAssertTrue(SourceOnlyAnswerService.quantity("3.4", isStatedIn: "Summe 1.234,56 bei Faktor 3,4"))
    }
}
