//
//  ImportTextNamesAndSpeechTests.swift
//  OpenIntelligenceTests
//
//  The names learned from a document go when the document is deleted, and a recording is accepted under every extension
//  the app offers and read in the language it is likely to be in (2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ImportTextNamesAndSpeechTests: XCTestCase {

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("import-names-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Names

    private func names(_ question: String, in service: GazetteerService) async -> Set<String> {
        Set(await service.matchingTerms(for: question).map { $0.term })
    }

    func testADeletedDocumentsNamesGoAndAnothersStay() async throws {
        let file = folder.appendingPathComponent("names.json")
        let question = "What did Ada Brown and Carl Weiss sign?"
        let service = GazetteerService(fileURL: file)
        await service.addTerms(["Ada Brown", "Carl Weiss"], label: "Person", source: "lease")
        await service.addTerms(["Carl Weiss"], label: "Person", source: "invoice")
        let before = await names(question, in: service)
        XCTAssertEqual(before, ["Ada Brown", "Carl Weiss"])

        await service.removeTerms(source: "lease")
        let after = await names(question, in: service)
        XCTAssertEqual(after, ["Carl Weiss"], "the other document still holds this name")

        // The file on disk has lost the name as well, and the next launch reads what is left.
        let stored = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(stored.contains("Ada Brown"), stored)
        let nextLaunch = await names(question, in: GazetteerService(fileURL: file))
        XCTAssertEqual(nextLaunch, ["Carl Weiss"])
    }

    /// The list 5.9 kept doesn't say which document a name came from, so it can't be cleaned and is removed.
    func testTheEarlierListWithoutDocumentsIsRemoved() async throws {
        let file = folder.appendingPathComponent("names.json")
        try Data(#"{"Person":["Ada Brown"],"Place":["Leeds"]}"#.utf8).write(to: file)
        let found = await names("Where does Ada Brown live, in Leeds?", in: GazetteerService(fileURL: file))
        XCTAssertEqual(found, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: - Recordings

    func testEveryAudioExtensionTheAppOffersIsAccepted() {
        for fileExtension in ["m4a", "aac", "mp3", "wav", "wave", "caf", "aiff", "aif", "mp4", "mov", "m4v", "WAV"] {
            let url = folder.appendingPathComponent("recording.\(fileExtension)")
            XCTAssertTrue(SpeechAnalyzerService.shared.canAnalyze(url: url), fileExtension)
            XCTAssertTrue(AudioTranscriptionService.shared.canTranscribe(url: url), fileExtension)
        }
        XCTAssertFalse(SpeechAnalyzerService.shared.canAnalyze(url: folder.appendingPathComponent("notes.txt")))
    }

    func testTheDevicesLanguageIsNamedAsATranscriberNamesIt() {
        let expected: [String: [String]] = [
            "fr-FR": ["fr-FR"], "fr-US": ["fr-US", "fr-FR"], "de": ["de-DE"], "pt-BR": ["pt-BR"],
            "zh-Hans-CN": ["zh-CN"], "zh-Hant-TW": ["zh-TW"], "en-GB": [], "en": [],
        ]
        for (language, names) in expected {
            XCTAssertEqual(DocumentProcessor.speechLanguages(forPreferredLanguage: language), names, language)
        }
        XCTAssertEqual(DocumentProcessor.speechLanguages(forPreferredLanguage: nil), [])
    }

    func testAFilesNameDecidesBeforeTheDevicesLanguage() {
        XCTAssertEqual(DocumentProcessor.speechLanguage(forFilename: "voice memo 3.m4a", otherwise: "fr-FR"), "fr-FR")
        XCTAssertEqual(DocumentProcessor.speechLanguage(forFilename: "lecture_en.m4a", otherwise: "fr-FR"), "en-US")
        XCTAssertEqual(DocumentProcessor.speechLanguage(forFilename: "English lesson.m4a", otherwise: "de-DE"), "en-US")
        XCTAssertEqual(DocumentProcessor.speechLanguage(forFilename: "talk-de.mp3", otherwise: "fr-FR"), "de-DE")
        XCTAssertEqual(DocumentProcessor.speechLanguage(forFilename: "voice memo 3.m4a"), "en-US")
    }
}
