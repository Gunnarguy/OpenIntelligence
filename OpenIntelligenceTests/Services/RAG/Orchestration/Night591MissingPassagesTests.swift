//
//  Night591MissingPassagesTests.swift
//  OpenIntelligenceTests
//
//  How the app tells a document that is all there from one that lost a part of its text: a rebuild that works from the
//  keyword index, the files a rebuild set aside, and a large text import that goes on from its saved place. Nothing here
//  opens a library, so it runs on a Mac too. What the app does then is in `Night591UnreadableIndexTests`.
//

import XCTest

@testable import OpenIntelligence

final class Night591MissingPassagesTests: XCTestCase {
    /// Through 5.9 a rebuild took the rows there were for the whole document.
    func testARebuildReadsTheFileAgainWhenPassagesAreMissing() {
        for (rows, listed, fileExists, use) in [
            (12, 12, true, RAGService.KeywordRowsUse.whole), (12, 12, false, .whole),
            (9, 12, true, .readFileAgain), (9, 12, false, .partOfTheDocument),
            // Nothing says how many there were, as in a document listed by a very old version.
            (9, 0, true, .whole),
        ] {
            XCTAssertEqual(
                RAGService.useOfKeywordRows(rows, listed: listed, fileExists: fileExists), use,
                "\(rows) of \(listed), file: \(fileExists)")
        }
    }

    /// The document's record counts its own passages, so its overview does not make up for one that is missing.
    func testTheOverviewIsNotOneOfADocumentsPassages() {
        let document = UUID()
        let passages = [-1, 0, 1, 1].map { number in
            DocumentChunk(
                documentId: document, content: "passage", embedding: [1], metadata: ChunkMetadata(chunkIndex: number))
        }
        // Through 5.6 each batch of a large PDF numbered its passages from zero, so two can have one number.
        XCTAssertEqual(RAGService.ownPassageCount(passages), 3)
    }

    /// Only then do the passages there are have to do. A full disk or a model that isn't there says nothing about the file.
    func testOnlyAFileThatCannotBeReadCountsAsOne() {
        for (error, cannotBeRead) in [
            (DocumentProcessingError.emptyDocument, true), (CocoaError(.fileReadNoPermission), true),
            (CocoaError(.fileReadCorruptFile), true), (CocoaError(.ubiquitousFileUnavailable), true),
            (POSIXError(.EACCES), true), (POSIXError(.ENOSPC), false), (CocoaError(.fileWriteOutOfSpace), false),
            (TranscriptionError.unsupportedFormat, true), (TranscriptionError.cancelled, false),
            (EmbeddingError.modelUnavailable, false), (RAGServiceError.importLibraryGone, false),
        ] as [(any Error, Bool)] {
            XCTAssertEqual(RAGService.saysTheFileCannotBeRead(error), cannotBeRead, "\(error)")
        }
    }

    /// The files set aside can hold the passages the store is short of.
    func testADocumentShortOfPassagesIsNamed() {
        func document(_ passages: Int) -> Document {
            Document(filename: "a.txt", fileURL: URL(fileURLWithPath: "/a.txt"), contentType: .text, totalChunks: passages)
        }
        let whole = document(4), short = document(4), empty = document(4), never = document(0)
        let found = RAGService.documentsShortOfPassages(
            [whole, short, empty, never], passagesByDocument: [whole.id: 4, short.id: 3])
        XCTAssertEqual(found.map(\.id), [short.id, empty.id])
        // Its file gives three passages and its record says four, so reading it again would never end.
        let left = RAGService.documentsShortOfPassages(
            [whole, short, empty, never], passagesByDocument: [whole.id: 4, short.id: 3],
            readInFull: [short.id.uuidString: 3])
        XCTAssertEqual(left.map(\.id), [empty.id])
        // Another device read the same scan into three, and this one into two. Each read it again at every launch.
        let elsewhere = RAGService.documentsShortOfPassages(
            [short], passagesByDocument: [short.id: 3], readInFull: [short.id.uuidString: 2])
        XCTAssertTrue(elsewhere.isEmpty)
        let lost = RAGService.documentsShortOfPassages(
            [short], passagesByDocument: [short.id: 1], readInFull: [short.id.uuidString: 2])
        XCTAssertEqual(lost.map(\.id), [short.id])
    }

    /// Such a document was embedded again at every launch.
    @MainActor
    func testAFileThatCouldNotBeReadIsTriedAgainAfterAWeekOrAChange() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("unread-\(UUID().uuidString).txt")
        try Data("first".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let document = Document(filename: "a.txt", fileURL: file, contentType: .text, totalChunks: 4)
        let saved = UserDefaults.standard.object(forKey: "filesNotRead")
        defer { UserDefaults.standard.set(saved, forKey: "filesNotRead") }
        XCTAssertFalse(RAGService.fileCouldNotBeRead(of: document))
        let now = Date()
        RAGService.noteFileCouldNotBeRead(of: document, now: now)
        XCTAssertTrue(RAGService.fileCouldNotBeRead(of: document, now: now.addingTimeInterval(86_400)))
        XCTAssertFalse(RAGService.fileCouldNotBeRead(of: document, now: now.addingTimeInterval(8 * 86_400)))
        // A clock that was ahead then doesn't keep it from being tried.
        XCTAssertFalse(RAGService.fileCouldNotBeRead(of: document, now: now.addingTimeInterval(-86_400)))
        try Data("another".utf8).write(to: file)
        XCTAssertFalse(RAGService.fileCouldNotBeRead(of: document, now: now.addingTimeInterval(60)))
    }

    /// Through 5.9 the saved place was trusted, so an import went on after pieces the store no longer had.
    func testATextImportGoesOnOnlyWhenItsEarlierPartsAreStillThere() {
        var committed = TextStreamingIngestionState.Progress()
        XCTAssertTrue(TextStreamingIngestionState.isStillStored(committed, vectorChunks: 0, keptTextBytes: nil))
        committed.completedPieces = 2
        committed.totalChunks = 900
        committed.keptTextBytes = 4_000
        for (passages, bytes, isThere) in [
            (900, 4_000, true), (900, 5_200, true), (0, 4_000, false), (450, 4_000, false), (900, 3_999, false), (900, nil, false),
        ] as [(Int, Int?, Bool)] {
            XCTAssertEqual(
                TextStreamingIngestionState.isStillStored(committed, vectorChunks: passages, keptTextBytes: bytes), isThere,
                "\(passages) passages, \(bytes ?? -1) bytes")
        }
    }
}
