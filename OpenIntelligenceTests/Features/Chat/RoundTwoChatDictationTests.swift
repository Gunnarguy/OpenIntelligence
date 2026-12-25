//
//  RoundTwoChatDictationTests.swift
//  OpenIntelligenceTests
//
//  Dictation listens for the person's own language. The app is shown in English only, so `Locale.current` is English on
//  every device, and a German iPhone's dictation listened for English (2026-12-24). A short list stands in for Apple's
//  languages, so nothing is downloaded and no microphone is used.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoChatDictationTests: XCTestCase {
    private func language(preferred: [String], current: String) async -> String? {
        let supported = ["de": "de_DE", "en": "en_US", "ja": "ja_JP"]
        return await VoiceDictation.spokenLocale(preferred: preferred, current: Locale(identifier: current)) { locale in
            (locale.language.languageCode?.identifier).flatMap { supported[$0] }.map(Locale.init(identifier:))
        }?.identifier
    }

    func testItListensForThePersonsFirstLanguage() async {
        let german = await language(preferred: ["de-DE", "en-US"], current: "en_DE")
        XCTAssertEqual(german, "de_DE")
        let american = await language(preferred: ["en-US"], current: "en_US")
        XCTAssertEqual(american, "en_US")
    }

    func testALanguageItDoesNotKnowGivesWayToTheNext() async {
        let next = await language(preferred: ["xx-YY", "ja-JP", "en-US"], current: "en_JP")
        XCTAssertEqual(next, "ja_JP")
        let shown = await language(preferred: ["xx-YY"], current: "en_US")
        XCTAssertEqual(shown, "en_US", "what it listened for before")
        let none = await language(preferred: ["xx-YY"], current: "xx_YY")
        XCTAssertNil(none)
    }
}
