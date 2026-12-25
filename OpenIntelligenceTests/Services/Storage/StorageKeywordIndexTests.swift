//
//  StorageKeywordIndexTests.swift
//  OpenIntelligenceTests
//
//  Two reads of the keyword index found wrong on 2026-12-24 in 5.9's code: a page search given a question as it is typed
//  found nothing, because a question mark or a hyphen is a syntax error in a full-text query, and a library's size in
//  characters was read from a table that does not exist. Rows are stored under ids of their own and removed after.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class StorageKeywordIndexTests: XCTestCase {
    func testAQuestionAsTypedFindsItsPageAndTheLibraryHasItsSize() async {
        let library = UUID()
        let document = UUID()
        let marker = "q" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let text = "The \(marker) valve is on the left."
        await DocumentProcessor.storeText(
            text, pages: [(pageNumber: 7, content: text)], for: document, containerId: library, append: false)

        let found = await SQLiteFullTextService.shared.searchPages(
            query: "What is the \(marker)-valve?", containerId: library)
        let size = await SQLiteFullTextService.shared.totalCharacterCount(for: library)
        let empty = await SQLiteFullTextService.shared.totalCharacterCount(for: UUID())
        await SQLiteFullTextService.shared.delete(for: document)

        XCTAssertEqual(found.map(\.pageNumber), [7])
        XCTAssertEqual(size, text.count)
        XCTAssertEqual(empty, 0)
    }
}
