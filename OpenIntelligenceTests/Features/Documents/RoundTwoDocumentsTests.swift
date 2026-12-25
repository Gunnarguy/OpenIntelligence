//
//  RoundTwoDocumentsTests.swift
//  OpenIntelligenceTests
//
//  Files that wait for the import review, an import from a watched folder that ends the app, and what the Documents
//  screen and the guides say (2026-12-24). Not covered: a real sync pass, an app that ends, and which Mac window acts.
//

import XCTest

@testable import OpenIntelligence

final class RoundTwoDocumentsWaitingFilesTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RoundTwoDocuments-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func modified(_ file: URL) throws -> Date {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        return try XCTUnwrap(attributes[.modificationDate] as? Date)
    }

    /// iCloud sync moves a file no document or queued import names once its date is 900 seconds old.
    func testAFileHeldForTheReviewIsNeverOldEnoughToBeMoved() throws {
        let file = folder.appendingPathComponent("talk.mp4")
        try Data("x".utf8).write(to: file)
        let chosen = Date(timeIntervalSince1970: 1_800_000_000)

        ImportedFileStaging.hold([file], now: chosen)
        // A review left open on a Mac over a long weekend.
        let fourDaysLater = chosen.addingTimeInterval(4 * 86_400)
        XCTAssertLessThan(fourDaysLater.timeIntervalSince(try modified(file)), 900)

        ImportedFileStaging.release([file], now: fourDaysLater)
        XCTAssertEqual(try modified(file).timeIntervalSince(fourDaysLater), 0, accuracy: 1)
        XCTAssertEqual(try Data(contentsOf: file), Data("x".utf8))
    }

    func testAFileThatIsGoneIsPassedOver() {
        ImportedFileStaging.hold([folder.appendingPathComponent("gone.txt")])
        ImportedFileStaging.release([folder.appendingPathComponent("gone.txt")])
    }
}

final class RoundTwoDocumentsWatchedFolderTriesTests: XCTestCase {
    private func seen(tries: Int? = nil, at progress: Double? = nil) -> WatchedFolder.SeenFile {
        var file = WatchedFolder.SeenFile(size: 1, modified: Date(timeIntervalSince1970: 0), hash: "h")
        file.tries = tries
        file.triedAtProgress = progress
        return file
    }

    func testAnImportThatSavesNothingIsContinuedThreeTimes() throws {
        var file = seen()
        for expected in 1...3 {
            file = try XCTUnwrap(WatchedFolderChanges.continued(file, savedProgress: 0, savedBytes: 0))
            XCTAssertEqual(file.tries, expected)
        }
        XCTAssertNil(WatchedFolderChanges.continued(file, savedProgress: 0, savedBytes: 0))
    }

    /// A long PDF stopped by the system at each launch, and further along each time, is never given up on.
    func testAnImportThatSavesMoreStartsTheCountAgain() throws {
        var file = seen()
        for launch in 1...10 {
            file = try XCTUnwrap(
                WatchedFolderChanges.continued(file, savedProgress: Double(launch) / 20, savedBytes: 0))
            XCTAssertEqual(file.tries, 1)
        }
        for _ in 1...2 {
            file = try XCTUnwrap(WatchedFolderChanges.continued(file, savedProgress: 0.5, savedBytes: 0))
        }
        XCTAssertNil(
            WatchedFolderChanges.continued(file, savedProgress: 0.5, savedBytes: 0), "stuck at the same page three times")
    }

    /// A PDF of 10 MB or less has no progress after a restart. Its pages, and then its passages' vectors, are kept in
    /// its checkpoint folder, and more of them at each launch is an import that goes on.
    func testASmallPDFThatKeepsMorePagesStartsTheCountAgain() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RoundTwoDocuments-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func keep(_ name: String, _ bytes: Int) throws {
            try Data(count: bytes).write(to: folder.appendingPathComponent(name))
        }

        var file = seen()
        func launch() throws -> Int? {
            file = try XCTUnwrap(
                WatchedFolderChanges.continued(
                    file, savedProgress: 0, savedBytes: WatchedFolderService.savedBytes(in: folder)))
            return file.tries
        }
        for page in 0..<6 {
            try keep("page_\(page).json", 200)
            XCTAssertEqual(try launch(), 1)
        }
        try keep("embeddings-a.bin", 1_536)
        XCTAssertEqual(try launch(), 1)

        // What an import writes again at every launch is not more of it.
        try keep("ingestion_state.json", 300)
        XCTAssertEqual(try launch(), 2)
        XCTAssertEqual(try launch(), 3)
        XCTAssertNil(
            WatchedFolderChanges.continued(
                file, savedProgress: 0, savedBytes: WatchedFolderService.savedBytes(in: folder)))
    }

    /// The vectors kept for one part of a large text file go when the part is in, and the share of the file grows.
    func testAPartThatWentInCountsThoughItsVectorsAreGone() throws {
        var file = seen(tries: 3, at: 0.2)
        file.triedAtBytes = 5_000
        XCTAssertEqual(WatchedFolderChanges.continued(file, savedProgress: 0.3, savedBytes: 0)?.tries, 1)
        XCTAssertNil(WatchedFolderChanges.continued(file, savedProgress: 0.2, savedBytes: 0))
    }

    func testAnImportWithNothingKeptHasNoSavedBytes() {
        let gone = FileManager.default.temporaryDirectory
            .appendingPathComponent("RoundTwoDocuments-\(UUID().uuidString)", isDirectory: true)
        XCTAssertEqual(WatchedFolderService.savedBytes(in: gone), 0)
    }

    func testTheNoteNamesTheFile() {
        XCTAssertEqual(
            WatchedFolderChanges.note(overLimit: 0, waitingForDownload: 1, stopped: "Scan.pdf"),
            "Importing Scan.pdf stopped early and didn't finish in 3 more tries, so the import queue is paused. Cancel that file there, or choose Continue to try again. 1 file is still downloading."
        )
    }

    /// A list saved by 5.9 has no count in it.
    func testAListFromBeforeTheCountStillReads() throws {
        let saved = Data(
            #"{"size":1,"modified":0,"hash":"h","ownsDocument":true,"queueItemId":"7D1F2C1E-2B0B-4B8A-9C55-0F6D2B1B7A11"}"#
                .utf8)
        let file = try JSONDecoder().decode(WatchedFolder.SeenFile.self, from: saved)
        XCTAssertNil(file.tries)
        XCTAssertNotNil(file.queueItemId)
        XCTAssertEqual(WatchedFolderChanges.continued(file, savedProgress: 0, savedBytes: 0)?.tries, 1)
    }
}

@MainActor
final class RoundTwoDocumentsWordingTests: XCTestCase {
    func testTheGuideRefreshNamesWhatChanged() {
        let one = DocumentLibraryView.sampleRefreshDetail(["Privacy Policy"])
        XCTAssertTrue(one.contains("The text of Privacy Policy changed"))
        XCTAssertTrue(one.contains("it was imported again"))

        let three = DocumentLibraryView.sampleRefreshDetail(["One", "Two", "Three"])
        for name in ["One", "Two", "Three"] { XCTAssertTrue(three.contains(name), name) }
        XCTAssertTrue(three.contains("they were imported again"))
    }

    func testDeleteHereTooSaysWhatItDid() {
        XCTAssertNil(DocumentLibraryView.conflictDeletionMessage(deleted: 0, kept: []))
        XCTAssertEqual(
            DocumentLibraryView.conflictDeletionMessage(deleted: 1, kept: []),
            "Deleted the library removed from iCloud on this device too.")
        XCTAssertEqual(
            DocumentLibraryView.conflictDeletionMessage(deleted: 2, kept: []),
            "Deleted the libraries removed from iCloud on this device too.")
        // The person's only library is never deleted, and the message no longer says it was.
        XCTAssertEqual(
            DocumentLibraryView.conflictDeletionMessage(deleted: 0, kept: ["Taxes"]),
            "Taxes is your only library, so it wasn't deleted.")
    }

    /// The guides are cited back to people, so what they say about Private Cloud Compute and the HUD has to hold.
    func testTheGuidesSayWhatPrivateCloudComputeAndTheHUDDo() {
        let guides = SampleDocumentManager.shared.sampleBodiesByName.values.joined(separator: "\n")
        for gone in [
            "only for the writing step", "one step only", "consented to per request", "approve one request",
            "on a Mac, and on a model without a layout",
        ] {
            XCTAssertFalse(guides.contains(gone), gone)
        }
        XCTAssertTrue(guides.contains("on iPhone and iPad only"))
        if SamplePCCCopy.compiledIn { XCTAssertTrue(guides.contains("Only when you allow it.")) }
    }
}
