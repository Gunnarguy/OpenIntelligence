//
//  RoundTwoAppTranscriptTests.swift
//  OpenIntelligenceTests
//
//  The model's saved session of a library: saved, read back, and cleared (2026-12-24). Clearing a chat removed the file,
//  and iCloud, which keeps the newest copy, brought the cleared one back. In a folder of the test's own. Not covered:
//  iCloud itself, and a deleted library, whose file is removed.
//

import FoundationModels
import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoAppTranscriptTests: XCTestCase {
    private var folder: URL!
    private let library = UUID()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RoundTwoAppTranscriptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var file: URL { folder.appendingPathComponent("transcript_\(library.uuidString).json") }

    private func transcript(_ question: String) -> Transcript {
        Transcript(entries: [
            .prompt(Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: question))]))
        ])
    }

    func testASavedTranscriptIsReadBackAndEachLibraryHasItsOwn() {
        let service = TranscriptPersistenceService(folder: folder)
        XCTAssertNil(service.loadTranscript(for: library))
        let saved = transcript("When is the lease up?")
        XCTAssertTrue(service.saveTranscript(saved, for: library))
        TranscriptPersistenceService.waitForWrites()
        XCTAssertEqual(service.loadTranscript(for: library), saved)
        XCTAssertNil(service.loadTranscript(for: UUID()))
    }

    func testAClearedChatLeavesAnEmptyTranscriptThatIsNewerThanTheOldOne() throws {
        let service = TranscriptPersistenceService(folder: folder)
        XCTAssertTrue(service.saveTranscript(transcript("When is the lease up?"), for: library))
        // Straight after the save, as a person who clears the chat they just left does.
        service.deleteTranscript(for: library)
        TranscriptPersistenceService.waitForWrites()
        XCTAssertNil(service.loadTranscript(for: library))
        let left = try JSONDecoder().decode(Transcript.self, from: Data(contentsOf: file))
        XCTAssertTrue(left.isEmpty, "nothing of the chat is left in the file iCloud copies")
    }

    func testClearingALibraryWithNoTranscriptWritesNothing() {
        TranscriptPersistenceService(folder: folder).deleteTranscript(for: library)
        TranscriptPersistenceService.waitForWrites()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
