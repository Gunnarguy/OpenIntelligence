//
//  RoundTwoRagAnswerEndingTests.swift
//  OpenIntelligenceTests
//
//  The rules that finish an answer's text, corrected 2026-12-24. Until then a last line without a full stop lost its
//  value, a web address lost its closing bracket or the sentence's full stop, an interval such as "[70-99]" was taken
//  for a citation, and an answer that repeated itself was put back together in another order.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoRagAnswerEndingTests: XCTestCase {
    // MARK: The last line

    func testAFinishedLastLineStays() {
        for text in [
            "The policy pays after the deductible.\n**Deductible: $500**",
            "These are the fees for the year.\nRent | $900",
            "The lease is in the library.\nIt is Lease.pdf",
            "Write to the office about it.\noffice@example.com",
            "The form is online.\nhttps://example.com/form",
            "The landlord signs the lease.\nLandlord: Jane Smith",
            "Run this command to list them.\n```\nlist --all\n```",
        ] {
            XCTAssertEqual(RAGService.trimIncompleteResponseTail(text), text)
        }
    }

    func testACutSentenceIsStillTakenOff() {
        let whole = "The notice period for either party is 60 days in writing."
        for cut in [
            " The tenant must also give the landlord a copy of",
            " The tenant must also return the keys before movin",
            " The tenant must also return the keys [S2] before movin",
        ] {
            XCTAssertEqual(RAGService.trimIncompleteResponseTail(whole + cut), whole)
        }
    }

    func testTheParagraphsAboveACutLineStayApart() {
        let kept = "The first paragraph ends here.\n\nThe second paragraph ends here."
        XCTAssertEqual(RAGService.trimIncompleteResponseTail(kept + "\n\nAnd then the"), kept)
    }

    // MARK: Web addresses

    func testAnAddressKeepsItsBracketAndTheSentenceItsMarks() {
        let engine = RAGService()
        for text in [
            "See https://example.com/form.",
            "It is online (see https://example.com/form), and on paper.",
            "Read https://en.wikipedia.org/wiki/Mercury_(planet) first.",
            "Read https://en.wikipedia.org/wiki/Mercury_(planet).",
            "Read [Torque](https://en.wikipedia.org/wiki/Torque_(physics)).",
        ] {
            XCTAssertEqual(engine.repairMalformedURLs(text), text)
        }
        XCTAssertEqual(
            engine.repairMalformedURLs("[Form](https://example.com/the form)"), "[Form](https://example.com/theform)")
    }

    // MARK: Numbers at the front and repeated readings

    func testADateOrAnOrdinalKeepsItsNumber() {
        for text in ["12. März 2024 [S1].", "5. juni 2024", "12. 3. 2026 is the date."] {
            XCTAssertEqual(RAGService.strippingStrayLeadingListNumber(text), text)
        }
        let quarter = "3. Quartal war das beste [S1]."
        XCTAssertEqual(
            RAGService.strippingStrayLeadingListNumber(quarter, sources: ["Im 3. Quartal stieg der Umsatz."]), quarter)
        XCTAssertEqual(RAGService.strippingStrayLeadingListNumber("3. **49**", sources: ["Page 49."]), "**49**")
    }

    func testARepeatedReadingIsNotALoop() {
        for reading in ["30 minutes", "9:00 am", "120/80 mmHg", "95 mg/dL"] {
            let line = "The values written down each day were " + Array(repeating: reading, count: 8).joined(separator: ", ")
            XCTAssertNil(RAGService.collapsingTrailingRun(line + "."), reading)
        }
    }

    // MARK: Brackets that are not citations

    func testAnIntervalAYearAndAnIndexStayAsWritten() {
        let sources = ["one", "two", "three"]
        for text in [
            "Glucose was 95 mg/dL [70-99].",
            "The difference was 23 (95% CI [12, 45]).",
            "Rate it on a [1-5] scale.",
            "People aged [18-65] could join.",
            "[1932] AC 562 decided it.",
            "Read `argv[1]` first.",
        ] {
            let result = RAGService.removingCopiedReferenceNumbers(text, sources: sources)
            XCTAssertEqual(result.text, text)
            XCTAssertEqual(result.removed, 0, text)
        }
    }

    func testAPapersOwnNumbersStillComeOffAndTheModelsShorthandIsWrittenOut() {
        let copied = RAGService.removingCopiedReferenceNumbers(
            "MFN2 disruption uncouples them [205, 206].", sources: ["MFN2 disruption uncouples them [205,206]."])
        XCTAssertEqual(copied.text, "MFN2 disruption uncouples them.")
        XCTAssertEqual(
            RAGService.removingCopiedReferenceNumbers("It is sixty days [2].", sources: ["one", "sixty days"]).text,
            "It is sixty days [S2].")
    }

    // MARK: An answer that repeats itself

    func testRepeatsComeOutAndTheOrderAndTheNumbersStay() {
        let engine = RAGService()
        let pump = "The pump moves 2.5 litres a minute. [S1]"
        XCTAssertEqual(
            engine.compactDegenerateResponse(
                [pump, pump, "The filter is changed each spring.", "[S2]", pump].joined(separator: "\n"),
                question: "When is the filter changed?", answerIntent: .lookup),
            "\(pump)\n\nThe filter is changed each spring.")
        XCTAssertEqual(
            engine.compactDegenerateResponse(
                "Dates\n02/23/2024\n03/15/2024\n02/23/2024", question: "Which dates?", answerIntent: .lookup),
            "Dates\n02/23/2024\n03/15/2024")
    }

    func testOnlyARepeatedAnswerIsCondensed() {
        XCTAssertFalse(RAGService.isRepetition(["dangling_markdown", "empty_numbered_items"]))
        XCTAssertTrue(RAGService.isRepetition(["dangling_markdown", "dominant_repetition"]))
    }
}
