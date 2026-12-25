//
//  Night591TranslationTests.swift
//  OpenIntelligenceTests
//
//  How Translate keeps an answer's layout, citations, bold, code and links, which languages it picks, and when it says
//  "Translated on this device" (5.9.1). Stand-ins take the place of Apple's translator, which doesn't run in the
//  Simulator. Not covered: the sheet itself, and how good a translation is.
//

import Foundation
import SwiftUI
import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591TranslationTests: XCTestCase {
    private let table = """
        ## Rent

        | Item | Amount |
        |---|---|
        | Rent | $2,150 |

        1. Pay by the **first** [S1].
        - Late fees apply.
        """

    private let code = """
        Set the rent:

        ```swift
        let rent = 2150 // the rent
        ```
        Then run `git status` [S2].
        """

    private let marked = "**Notice:** give *sixty days* [S1][S3], or [ask](https://a.test/c) at https://b.test/d."

    private func words(in answer: String) -> [String] { AnswerTranslation.words(in: AnswerTranslation.pieces(of: answer)) }

    // MARK: - Layout

    func testAnAnswerComesBackAsItWasWhenNothingIsTranslated() {
        for text in [table, code, marked, "", "\n\n", "Plain words.", "  indented  ", "| a | b |", "2,150", "[S1]"] {
            let pieces = AnswerTranslation.pieces(of: text)
            XCTAssertEqual(AnswerTranslation.joined(pieces, words: AnswerTranslation.words(in: pieces)), text)
            for line in AnswerTranslation.words(in: pieces) {
                let parts = AnswerTranslation.parts(of: line)
                XCTAssertEqual(AnswerTranslation.joined(parts, words: AnswerTranslation.words(in: parts)), line)
            }
        }
    }

    func testOnlyWordsAreSent() {
        XCTAssertEqual(
            words(in: table), ["Rent", "Item", "Amount", "Rent", "Pay by the **first** [S1].", "Late fees apply."])
        XCTAssertEqual(words(in: code), ["Set the rent:", "Then run `git status` [S2]."], "a code block isn't words")
        XCTAssertEqual(words(in: "| $75 | [S5] | `rent` |"), [], "nor is a citation or code on its own")
        XCTAssertEqual(
            AnswerTranslation.words(in: AnswerTranslation.parts(of: marked)), ["Notice:", "give", "sixty days", "or", "ask", "at"])
    }

    func testAShortOrLongReplyFromTheTranslatorIsNotPutTogether() async throws {
        let short = try await AnswerTranslation.translation(of: "One.\nTwo.") { _ in ["Uno."] }
        XCTAssertNil(short)
        let long = try await AnswerTranslation.translation(of: "One.\nTwo.") { _ in ["Uno.", "Dos.", "Tres."] }
        XCTAssertNil(long)
    }

    // MARK: - Citations and formatting

    /// A translator that drops every mark still can't lose one: the lines it damaged go again between their marks.
    func testNoMarkIsLostToATranslatorThatDropsThemAll() async throws {
        var requests: [[String]] = []
        let answer = table + "\n" + code + "\n" + marked
        let translated = try await AnswerTranslation.translation(of: answer) { texts in
            requests.append(texts)
            return texts.map { text in
                text.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|[*`]"#, with: "", options: .regularExpression)
                    .uppercased()
            }
        }
        let text = try XCTUnwrap(translated)
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(text.contains("| ITEM | AMOUNT |\n|---|---|\n| RENT | $2,150 |"), text)
        XCTAssertTrue(text.contains("1. PAY BY THE **FIRST** [S1]."), text)
        XCTAssertTrue(text.contains("```swift\nlet rent = 2150 // the rent\n```"), text)
        XCTAssertTrue(text.contains("THEN RUN `git status` [S2]."), text)
        XCTAssertTrue(text.contains("**NOTICE:** GIVE *SIXTY DAYS* [S1][S3], OR [ASK](https://a.test/c) AT https://b.test/d."), text)
    }

    func testALineThatKeptItsMarksIsNotSentAgain() async throws {
        var requests = 0
        let translated = try await AnswerTranslation.translation(of: "The rent is **$2,150** [S1].") { _ in
            requests += 1
            return ["El alquiler es de **2.150 $** [S1]."]
        }
        XCTAssertEqual(translated, "El alquiler es de **2.150 $** [S1].")
        XCTAssertEqual(requests, 1)
    }

    func testWhatCountsAsKeptMarks() {
        func kept(_ line: String, _ translated: String) -> String? {
            AnswerTranslation.keepingMarks(of: line, in: translated)
        }
        // As Apple's translator returned it in Japanese on 2026-12-24.
        XCTAssertEqual(kept("Two lesions [S2, S4].", "2つの病変[S2、S4]。"), "2つの病変[S2, S4]。")
        XCTAssertEqual(kept("A [S1] b [S2].", "b [S2] A [S1]."), "b [S2] A [S1].", "a translation moves words")
        XCTAssertNil(kept("A [S1] b [S2].", "A [S1] b [S1]."), "another passage")
        XCTAssertNil(kept("A [S1].", "A."), "lost")
        XCTAssertNil(kept("Plain.", "Plain [S1]."), "added")
        XCTAssertNil(kept("**Notice:** give it.", "**予告期間:**入居者は"), "marks that are there but wouldn't draw as bold")
        XCTAssertNil(kept("Run `git status`.", "Ejecuta `estado de git`."), "translated code")
    }

    // MARK: - Languages

    private func languages(_ identifiers: [String]) -> [Locale.Language] {
        identifiers.map { Locale.Language(identifier: $0) }
    }

    func testTheSheetOpensInALanguageTheAnswerIsNotIn() {
        func first(_ answer: String?, last: String = "", preferred: [String]) -> String? {
            AnswerTranslation.firstTarget(
                answerLanguage: answer.map { Locale.Language(identifier: $0) }, lastPicked: last, preferred: preferred,
                supported: languages(["en", "es", "fr", "zh", "zh-TW"]))?.minimalIdentifier
        }
        XCTAssertEqual(first("en", preferred: ["en-US", "es-MX"]), "es")
        XCTAssertEqual(first("en", last: "fr", preferred: ["en-US", "es-MX"]), "fr")
        XCTAssertEqual(first("fr", last: "fr", preferred: ["en-US"]), "en")
        XCTAssertNil(first("en", preferred: ["en-US"]), "the person picks")
        XCTAssertNil(first("en", preferred: ["el-GR"]), "Greek isn't offered here")
        XCTAssertEqual(first(nil, preferred: ["es-MX"]), "es", "the answer's language isn't clear")
        XCTAssertEqual(first("en", preferred: ["zh-Hant-US"]), "zh-TW", "the script the person reads")
        XCTAssertEqual(first("en", preferred: ["zh-Hans-US"]), "zh")
        XCTAssertEqual(first("zh", preferred: ["zh-Hant-US", "es"]), "es", "Apple translates no Chinese into Chinese")
    }

    func testTheAnswersLanguageIsReadFromItsWordsOrLeftToApple() {
        XCTAssertEqual(AnswerTranslation.language(of: table)?.languageCode?.identifier, "en")
        XCTAssertEqual(
            AnswerTranslation.language(of: "Le loyer est de **2 150 $** par mois [S1].")?.languageCode?.identifier, "fr")
        XCTAssertNil(AnswerTranslation.language(of: "| 2,150 | [S1] |"), "no words")
    }

    func testArabicAndHebrewReadFromTheRight() {
        for identifier in ["ar", "ar-SA", "he"] {
            XCTAssertEqual(
                AnswerTranslation.layoutDirection(of: Locale.Language(identifier: identifier)), LayoutDirection.rightToLeft)
        }
        for identifier in ["en", "ja", "zh-TW"] {
            XCTAssertEqual(
                AnswerTranslation.layoutDirection(of: Locale.Language(identifier: identifier)), LayoutDirection.leftToRight)
        }
        XCTAssertEqual(AnswerTranslation.layoutDirection(of: nil), LayoutDirection.leftToRight)
    }

    // MARK: - What the sheet says

    func testTheSheetSaysTranslatedOnlyOfATranslation() {
        XCTAssertNil(AnswerTranslation.caption(for: nil), "translating, no language picked, or it failed")
        XCTAssertEqual(AnswerTranslation.caption(for: "Hola."),
            "Translated on this device. Check numbers against the original answer.")
    }

    func testTryAgainIsThereWhenTheListOfLanguagesDidNotCome() {
        XCTAssertTrue(AnswerTranslation.offersRetry(target: nil, languages: []))
        XCTAssertTrue(AnswerTranslation.offersRetry(target: Locale.Language(identifier: "es"), languages: languages(["es"])))
        XCTAssertFalse(AnswerTranslation.offersRetry(target: nil, languages: languages(["es"])), "the person has to pick")
    }
}
