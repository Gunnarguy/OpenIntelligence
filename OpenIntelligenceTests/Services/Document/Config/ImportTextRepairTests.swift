//
//  ImportTextRepairTests.swift
//  OpenIntelligenceTests
//
//  Repairs that import makes to a document's text, and the text they used to spoil: a fraction beside a whole number,
//  a trademark sign, a Japanese long vowel, Dutch and Spanish words, a line that is only a serial number, a word that
//  reads as another one backwards, and a Russian word inside an English sentence (2026-12-24).
//

import XCTest

@testable import OpenIntelligenceEngine

@MainActor
final class ImportTextRepairTests: XCTestCase {

    // MARK: - Symbols

    func testAFractionStaysApartFromTheNumberBeforeIt() {
        let repaired = [
            "Drill a 1½ inch hole.": "Drill a 1 1/2 inch hole.",
            "Use 2¼ cups of flour.": "Use 2 1/4 cups of flour.",
            "A 5⅛ inch blade.": "A 5 1/8 inch blade.",
            "Add ½ cup of water.": "Add 1/2 cup of water.",
        ]
        for (text, expected) in repaired {
            XCTAssertEqual(OCRConfiguration.normalizeExtractedText(text), expected)
        }
    }

    func testATrademarkSignDoesNotJoinTheNameBeforeIt() {
        let text = OCRConfiguration.normalizeExtractedText("Take Tylenol™ with food.")
        XCTAssertTrue(text.contains("Tylenol (TM)"), text)
        XCTAssertFalse(text.contains("TylenolTM"), text)
    }

    func testAnOrdinalSignBeforeATemperatureScaleIsADegreeSign() {
        let text = OCRConfiguration.normalizeExtractedText("Store below 25 ºC at all times.")
        XCTAssertTrue(text.contains("25 °C"), text)
    }

    func testAJapaneseLongVowelIsNotAHyphen() {
        let japanese = "コンピューターのサーバーを再起動してください。"
        XCTAssertEqual(OCRConfiguration.normalizeExtractedText(japanese), japanese)
        let range = OCRConfiguration.normalizeExtractedText("Rinse for 2ー8 minutes.")
        XCTAssertTrue(range.contains("2-8 minutes"), range)
    }

    // MARK: - A lost second "l"

    func testTheMissingLetterRepairIsForEnglishOnly() {
        let dutch = String(
            repeating: "Hij wil niet alow of wil het later doen, en zij wil morgen met hun vrienden komen. ", count: 4)
        XCTAssertEqual(OCRConfiguration.repairLLLigature(dutch), dutch)
        let spanish = String(
            repeating: "El paciente debe tomar la medicina con los alimentos y no debe dejar el tratamiento. ", count: 4)
        XCTAssertEqual(OCRConfiguration.repairLLLigature(spanish), spanish)
        let english = String(
            repeating: "The pump wil stop when the alarm sounds, and the operator wil be told to folow the steps. ",
            count: 4)
        let repaired = OCRConfiguration.repairLLLigature(english)
        XCTAssertTrue(repaired.contains("will stop"), repaired)
        XCTAssertFalse(repaired.contains("wil "), repaired)
    }

    // MARK: - Lines that are only a code

    func testALineThatIsOnlyASerialNumberIsKept() {
        for code in ["1HGCM82633A004352", "SN4821907731", "ONQ5011001N"] {
            let page = "The unit is listed below.\n\(code)\nKeep this number with the warranty card."
            let lines = OCRConfiguration.normalizeExtractedText(page).components(separatedBy: "\n")
            XCTAssertTrue(lines.contains(code), "\(code) is gone from \(lines)")
        }
    }

    func testALineOfAbbreviationsIsNotGarbage() {
        XCTAssertFalse(OCRConfiguration.isGarbageText("HBV HCV HPV CMV"))
    }

    // MARK: - Numbers inside a page

    func testANumberInTheMiddleOfAPageIsNotItsPageNumber() {
        let page = """
            Meter readings for March
            The reading at the start of the month was
            4821
            The reading at the end of the month was
            4967
            Both were taken by the building manager.
            17
            """
        let lines = OCRConfiguration.normalizeExtractedText(page).components(separatedBy: "\n")
        XCTAssertTrue(lines.contains("4821"), "\(lines)")
        XCTAssertTrue(lines.contains("4967"), "\(lines)")
        XCTAssertFalse(lines.contains("17"), "the page's own number, on its last line: \(lines)")
    }

    /// A page read by its layout comes in parts, and a part is cleaned by itself. Through 5.9 a reading that was a part
    /// of its own was taken for the page number wherever it stood.
    func testAPartThatIsOnlyANumberIsKeptUnlessItIsAtThePagesEdge() {
        XCTAssertEqual(OCRConfiguration.normalizeExtractedText("4821", edgeLines: (head: 0, tail: 0)), "4821")
        XCTAssertEqual(OCRConfiguration.normalizeExtractedText("42", edgeLines: (head: 0, tail: 2)), "")
    }

    func testOnlyThePagesFirstAndLastPartsHaveItsEdgeLines() {
        let parts = ["Title\nSubtitle", "4821", "", "One\nTwo\nThree", "42"]
        let edges = OCRConfiguration.pageEdgeLineCounts(ofParts: parts)
        XCTAssertEqual(edges.map { $0.head }, [2, 0, 0, 0, 0])
        XCTAssertEqual(edges.map { $0.tail }, [0, 0, 0, 1, 2])
        let whole = OCRConfiguration.pageEdgeLineCounts(ofParts: ["4821"])
        XCTAssertEqual(whole.map { $0.head }, [2])
        XCTAssertEqual(whole.map { $0.tail }, [2])
    }

    // MARK: - Reversed and mixed-alphabet text

    func testAWordThatReadsAsAnotherOneBackwardsIsNotTurnedAround() {
        for text in ["DNA", "DNA yield", "SAH", "Era", "Ton", "Won", "Tub"] {
            XCTAssertEqual(StructuredDocumentParser.shared.fixReversedTextIfNeeded(text), text)
        }
    }

    func testAHeadingStoredBackwardsIsStillRepaired() {
        let repaired = StructuredDocumentParser.shared.fixReversedTextIfNeeded("noitceS ecnanetniam eht rof")
        XCTAssertTrue(repaired.lowercased().contains("section"), repaired)
    }

    func testARussianWordInAnEnglishSentenceIsKept() {
        let parser = StructuredDocumentParser.shared
        let mixed = "The office in Moscow (Москва) opens at nine."
        XCTAssertEqual(parser.deconfuseCyrillicLatin(mixed), mixed)
        XCTAssertEqual(
            parser.deconfuseCyrillicLatin("Vitamin \u{0421} supports the immune system."),
            "Vitamin C supports the immune system.", "one Cyrillic letter that only looks like the Latin one")
    }
}
