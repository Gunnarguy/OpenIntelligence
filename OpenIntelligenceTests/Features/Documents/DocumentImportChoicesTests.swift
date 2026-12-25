//
//  DocumentImportChoicesTests.swift
//  OpenIntelligenceTests
//
//  What the Documents screen lets a person choose, and what it says about files that won't come in (2026-12-24).
//  Through 5.9 the pickers took FLAC and AVI, which always failed to import, and a file that couldn't be copied, or a
//  folder's files past the limit, were left out with no word said. Not covered: the pickers and alerts themselves, and
//  the copy into the app's folder, which would write to the real one.
//

import UniformTypeIdentifiers
import XCTest

@testable import OpenIntelligence

@MainActor
final class DocumentImportChoicesTests: XCTestCase {

    private func canChoose(_ ext: String) -> Bool {
        guard let type = UTType(filenameExtension: ext) else { return false }
        return ImportedFileStaging.importableTypes.contains { type.conforms(to: $0) }
    }

    /// The pickers, a folder's files and a watched folder offer exactly the audio and video the transcriber takes.
    func testAudioAndVideoThatCanBeChosenCanBeTranscribed() {
        for ext in SpeechAnalyzerService.shared.supportedExtensions {
            XCTAssertTrue(canChoose(ext), ext)
        }
        for ext in ["flac", "avi", "m4b", "ogg", "mpg"] {
            XCTAssertFalse(canChoose(ext), ext)
            XCTAssertFalse(SpeechAnalyzerService.shared.supportedExtensions.contains(ext), ext)
        }
    }

    func testDocumentsAreStillOffered() {
        for ext in ["pdf", "docx", "xlsx", "pptx", "txt", "md", "csv", "html", "json", "png", "heic", "swift"] {
            XCTAssertTrue(canChoose(ext), ext)
        }
    }

    func testNothingIsSaidWhenEverythingCameIn() {
        let staged = ImportedFileStaging.Staged(files: [URL(fileURLWithPath: "/tmp/Lease.pdf")])
        XCTAssertEqual(staged.shortfall(folderLimit: 500), [])
    }

    func testFilesThatCouldNotBeCopiedAreNamed() {
        var staged = ImportedFileStaging.Staged(files: [URL(fileURLWithPath: "/tmp/Lease.pdf")])
        staged.failures = (1...5).map { "File \($0).pdf: no permission" }
        let said = staged.shortfall(folderLimit: 500)
        XCTAssertEqual(said.count, 1)
        XCTAssertTrue(said[0].contains("File 1.pdf: no permission"))
        XCTAssertTrue(said[0].contains("And 2 more."))
        XCTAssertFalse(said[0].contains("File 4.pdf"))
    }

    /// The reason given is the limit that applied: the plan's room, or 500 files at a time.
    func testAFolderPastTheLimitSaysWhichLimit() {
        var staged = ImportedFileStaging.Staged(files: [URL(fileURLWithPath: "/tmp/Lease.pdf")])
        staged.folderHadMore = true
        XCTAssertEqual(
            staged.shortfall(folderLimit: 1),
            ["Your plan has room for 1 more document. The folder's other files weren't added."])
        XCTAssertEqual(
            staged.shortfall(folderLimit: 500),
            ["At most 500 files come from folders at a time. The others weren't added."])
    }

    func testAFolderWithNothingToImportSaysSo() {
        XCTAssertEqual(ImportedFileStaging.Staged().shortfall(folderLimit: 500).count, 1)
    }

    /// Old Office and iWork files always fail, so the review says so before anything is added.
    func testTheReviewSaysWhichFilesCannotBeRead() {
        let review = DocumentImportReview(urls: [
            URL(fileURLWithPath: "/tmp/Budget.xls"), URL(fileURLWithPath: "/tmp/Letter.pages"),
            URL(fileURLWithPath: "/tmp/Song.flac"),
        ])
        XCTAssertTrue(review.needsReview)
        XCTAssertTrue(review.message.contains("Can't be read as they are: Budget.xls, Letter.pages."))
        XCTAssertTrue(review.message.contains("Can't be transcribed: Song.flac."))
        XCTAssertFalse(review.message.contains("Transcript only"))
    }

    func testOrdinaryFilesNeedNoReview() {
        XCTAssertFalse(DocumentImportReview(urls: [URL(fileURLWithPath: "/tmp/Lease.pdf")]).needsReview)
    }

    /// Only one alert can be up at a time, so the review also carries what the same choice left out.
    func testTheReviewCarriesWhatWasLeftOut() {
        let review = DocumentImportReview(
            urls: [URL(fileURLWithPath: "/tmp/Memo.m4a")], notAdded: ["Scan.pdf: no permission"])
        XCTAssertTrue(review.needsReview)
        XCTAssertTrue(review.message.contains("Transcript only: Memo.m4a."))
        XCTAssertTrue(review.message.contains("Not added:\nScan.pdf: no permission"))
    }
}
