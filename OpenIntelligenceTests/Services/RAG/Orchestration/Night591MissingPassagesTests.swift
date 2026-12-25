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
    func testARebuildReadsTheFileAgainWhenKeywordRowsAreMissing() {
        for (rows, listed, areOwed, fileExists, use) in [
            (12, 12, false, true, RAGService.KeywordRowsUse.whole), (12, 12, false, false, .whole),
            (9, 12, false, true, .readFileAgain), (12, 12, true, true, .readFileAgain),
            (9, 12, false, false, .partOfTheDocument), (9, 12, true, false, .partOfTheDocument),
            // Nothing says how many there were, as in a document listed by a very old version.
            (9, 0, false, true, .whole), (12, 12, true, false, .whole),
        ] {
            XCTAssertEqual(
                RAGService.useOfKeywordRows(rows, listed: listed, areOwed: areOwed, fileExists: fileExists), use,
                "\(rows) of \(listed), owed: \(areOwed), file: \(fileExists)")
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
