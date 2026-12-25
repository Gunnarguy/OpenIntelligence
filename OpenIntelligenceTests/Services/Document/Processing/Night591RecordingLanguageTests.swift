//
//  Night591RecordingLanguageTests.swift
//  OpenIntelligenceTests
//
//  Which language a recording is read in when its name states none (5.9.1). Through 5.9's working tree an English
//  lecture on a German iPhone was read in German. The figures are the English model's own, measured on a Mac with
//  macOS 27.2 on 2026-12-24. Not covered: the samples themselves, which need Speech Recognition allowed and a second
//  language's model on the device, and how sure any model but the English one is of anything.
//

import XCTest

@testable import OpenIntelligence

final class Night591RecordingLanguageTests: XCTestCase {
    // MARK: - Which languages are tried

    func testADeviceInEnglishTakesNoSample() {
        for preferred in [["en-US"], ["en-GB", "de-DE"], ["en-IN", "hi-IN", "fr-FR"], []] {
            XCTAssertEqual(DocumentProcessor.likelySpeechLanguages(forPreferredLanguages: preferred), [], "\(preferred)")
        }
    }

    func testADeviceInAnotherLanguageTriesItsOwnAndThenEnglish() {
        XCTAssertEqual(
            DocumentProcessor.likelySpeechLanguages(forPreferredLanguages: ["de-DE"]), [["de-DE"], ["en-US"]])
        XCTAssertEqual(
            DocumentProcessor.likelySpeechLanguages(forPreferredLanguages: ["fr-US"]), [["fr-US", "fr-FR"], ["en-US"]])
    }

    func testAtMostTwoOfThePersonsLanguagesAreTriedAndEachOnce() {
        XCTAssertEqual(
            DocumentProcessor.likelySpeechLanguages(forPreferredLanguages: ["de-DE", "fr-FR", "es-ES"]),
            [["de-DE"], ["fr-FR"], ["en-US"]])
        XCTAssertEqual(
            DocumentProcessor.likelySpeechLanguages(forPreferredLanguages: ["de-DE", "en-GB", "fr-FR"]),
            [["de-DE"], ["fr-FR"], ["en-US"]], "English is tried once, as en-US")
        XCTAssertEqual(
            DocumentProcessor.likelySpeechLanguages(forPreferredLanguages: ["de-DE", "de-AT"]).count, 2)
    }

    // MARK: - Which one is chosen

    func testEnglishSpeechOnAGermanDeviceIsReadInEnglish() {
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0.40), ("en-US", 0.934)]), "en-US")
        // The least sure of the English clips, one with a strong French accent.
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0.40), ("en-US", 0.591)]), "en-US")
    }

    func testGermanSpeechStaysInGerman() {
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0.90), ("en-US", 0.419)]), "de-DE")
        // The surest the English model was of another language's speech, against a German model that heard little.
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0.20), ("en-US", 0.419)]), "de-DE")
    }

    func testTheDevicesOwnLanguageWinsWhenNeitherIsClearlySurer() {
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0.85), ("en-US", 0.85)]), "de-DE")
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0.85), ("en-US", 0.90)]), "de-DE")
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0), ("en-US", 0)]), "de-DE", "a silent sample")
    }

    func testTheSurestOfThreeIsChosen() {
        XCTAssertEqual(
            SpeechAnalyzerService.surerLanguage([("de-DE", 0.3), ("fr-FR", 0.92), ("en-US", 0.6)]), "fr-FR")
    }

    func testOneLanguageIsTheAnswerAndNoneIsNone() {
        XCTAssertEqual(SpeechAnalyzerService.surerLanguage([("de-DE", 0.1)]), "de-DE")
        XCTAssertNil(SpeechAnalyzerService.surerLanguage([]))
    }

    // MARK: - Two samples

    private static let german: [(language: String, confidence: Float)] = [("de-DE", 0.90), ("en-US", 0.30)]
    private static let english: [(language: String, confidence: Float)] = [("de-DE", 0.30), ("en-US", 0.93)]
    private static let silence: [(language: String, confidence: Float)] = [("de-DE", 0), ("en-US", 0)]

    /// The language chosen on a German device from what each sample is heard as, and how many samples were heard.
    @MainActor
    private func chosen(
        from samples: [[(language: String, confidence: Float)]]
    ) async -> (language: String, samplesHeard: Int) {
        var heard = 0
        let language = await SpeechAnalyzerService.agreedLanguage(first: "de-DE", samples: samples.count) { index in
            heard += 1
            return samples[index]
        }
        return (language, heard)
    }

    /// One sample decided the whole recording at first, so a lecture with a clip in another language was lost.
    @MainActor
    func testAGermanLectureWithAnEnglishClipStaysInGerman() async {
        let clipFirst = await chosen(from: [Self.english, Self.german])
        XCTAssertEqual(clipFirst.language, "de-DE")
        XCTAssertEqual(clipFirst.samplesHeard, 2)
        let clipLater = await chosen(from: [Self.german, Self.english])
        XCTAssertEqual(clipLater.language, "de-DE")
        XCTAssertEqual(clipLater.samplesHeard, 1, "a second sample was read for nothing")
    }

    @MainActor
    func testAnotherLanguageTakesTwoSamplesThatAgree() async {
        let lecture = await chosen(from: [Self.english, Self.english])
        XCTAssertEqual(lecture.language, "en-US")
        let short = await chosen(from: [Self.english])
        XCTAssertEqual(short.language, "en-US", "a recording of 20 seconds or less is read whole, as one sample")
        let french = await chosen(from: [Self.english, [("de-DE", 0.3), ("fr-FR", 0.92), ("en-US", 0.4)]])
        XCTAssertEqual(french.language, "de-DE", "the samples name two languages")
    }

    @MainActor
    func testInDoubtTheDevicesLanguageStays() async {
        for second in [Self.silence, []] {
            let language = await chosen(from: [Self.english, second]).language
            XCTAssertEqual(language, "de-DE", "\(second)")
        }
        let unheard = await chosen(from: [[], Self.english])
        XCTAssertEqual(unheard.language, "de-DE")
        let none = await chosen(from: [])
        XCTAssertEqual(none.language, "de-DE")
    }

    func testTheSamplesAreFromDifferentPartsOfTheRecording() {
        let whole = SpeechAnalyzerService.languageSamples(of: 20)
        XCTAssertEqual(whole.count, 1)
        XCTAssertEqual(whole.first?.start, 0)
        XCTAssertEqual(whole.first?.seconds, 20)
        for duration in [20.5, 45, 60, 61, 3_600, 7_200] {
            let samples = SpeechAnalyzerService.languageSamples(of: duration)
            XCTAssertEqual(samples.count, 2, "\(duration)")
            guard let first = samples.first, let last = samples.last else { continue }
            XCTAssertGreaterThan(first.start, 0, "\(duration)")
            XCTAssertLessThanOrEqual(first.start + first.seconds, last.start + 0.001, "\(duration): they overlap")
            XCTAssertLessThan(last.start + last.seconds, duration, "\(duration)")
            XCTAssertLessThanOrEqual(first.seconds, SpeechAnalyzerService.languageSampleSeconds, "\(duration)")
        }
    }

    // MARK: - No speech

    /// Apple's header lists 1110 in this domain as "Failed to recognize any speech.". Its words come in the device's
    /// language, and through 5.9 only the English ones were matched.
    @MainActor
    func testNoSpeechIsKnownByItsCodeInAnyLanguage() {
        func error(_ code: Int) -> NSError {
            NSError(
                domain: "kAFAssistantErrorDomain", code: code,
                userInfo: [NSLocalizedDescriptionKey: "Es wurde keine Sprache erkannt."])
        }
        let service = AudioTranscriptionService.shared
        XCTAssertTrue(service.isNoSpeechError(error(1110)))
        XCTAssertFalse(service.isNoSpeechError(error(203)), "a failure")
        XCTAssertFalse(service.isNoSpeechError(error(1)), "stopped by the person")
        XCTAssertTrue(service.isNoSpeechError(TranscriptionError.transcriptionFailed("No speech detected")))
        XCTAssertFalse(service.isNoSpeechError(TranscriptionError.cancelled))
    }

    /// With one language there is nothing to compare, so the file isn't opened: this one doesn't exist.
    @MainActor
    func testNothingIsReadWhenOnlyOneLanguageCanBeTried() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("night591-\(UUID().uuidString).m4a")
        let one = try await SpeechAnalyzerService.shared.likeliestLanguage(of: missing, among: ["de-DE"])
        XCTAssertEqual(one, "de-DE")
        let none = try await SpeechAnalyzerService.shared.likeliestLanguage(of: missing, among: [])
        XCTAssertNil(none)
    }
}
