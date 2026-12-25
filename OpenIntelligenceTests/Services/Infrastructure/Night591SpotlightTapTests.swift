//
//  Night591SpotlightTapTests.swift
//  OpenIntelligenceTests
//
//  The owner searched for a document from the Home Screen on 2026-12-24 and tapped it, and something started in the
//  background. Why isn't proven. A document's Spotlight entry carried the document as its app item, and in the
//  Simulator a tap on such an entry never opened the document, while a passage, which carries none, did (2026-10-20).
//  A library's entry carried its app item the same way.
//  Covers what the app writes; not covered: what the system does with a tap (`Night591SpotlightTapUITests`), and the
//  "Viewing ..." activity, which SwiftUI builds.
//

import AppIntents
import CoreSpotlight
import XCTest

@testable import OpenIntelligence

extension XCTestCase {
    /// On a Mac the suite runs in the person's own container.
    func skipWhereTheLibraryIsAPersons() throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #endif
    }
}

@MainActor
final class Night591SpotlightTapTests: XCTestCase {
    /// Whether an entry names a document or a library as its app item, read from what the entry archives. A Mac on 27
    /// archives the type's name as UTF-8 and the iOS 27 Simulator as UTF-16, so both are looked for (measured
    /// 2026-12-25). `relatedAppEntityIdentifier` isn't asked: it read back nil on both, even right after it was set.
    private func carriesAnAppItem(_ item: CSSearchableItem) throws -> Bool {
        let archived = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        return try ["OIDocumentEntity", "OILibraryEntity"].contains { name in
            let utf16 = try XCTUnwrap(name.data(using: .utf16LittleEndian))
            return archived.range(of: Data(name.utf8)) != nil || archived.range(of: utf16) != nil
        }
    }

    func testADocumentsEntryLeavesTheTapToTheApp() throws {
        let document = OIDocumentEntity(id: UUID(), filename: "Lease.pdf", totalChunks: 4, libraryName: "Home")
        let linked = SpotlightIndexService.documentItem(document, domain: "oi.docs.home")
        linked.associateAppEntity(document)
        XCTAssertTrue(try carriesAnAppItem(linked), "this check can't see an app item, so the next one shows nothing")

        let entry = SpotlightIndexService.documentItem(document, domain: "oi.docs.home")
        XCTAssertFalse(try carriesAnAppItem(entry), "the entry carries an app item, which takes the tap")
        XCTAssertEqual(AppLink.destination(forSpotlightIdentifier: entry.uniqueIdentifier), .document(document.id))
    }

    /// New files in a watched folder are imported with the import card up. That began as the app came forward, so after a
    /// tap on a result it looked like the tap's doing.
    func testWatchedFoldersWaitAfterATapOnAResult() {
        let tap = Date()
        XCTAssertEqual(
            ContentView.watchedFoldersWait(afterSpotlightTap: tap, now: tap.addingTimeInterval(4)), Duration.seconds(60))
        XCTAssertNil(ContentView.watchedFoldersWait(afterSpotlightTap: tap, now: tap.addingTimeInterval(20)))
        XCTAssertNil(ContentView.watchedFoldersWait(afterSpotlightTap: nil, now: tap))
    }

    func testALibrarysEntryLeavesTheTapToTheApp() throws {
        let library = KnowledgeContainer(name: "Home")
        let linked = SpotlightIndexService.libraryItem(library, domain: "oi.docs")
        linked.associateAppEntity(OILibraryEntityQuery.entity(for: library))
        XCTAssertTrue(try carriesAnAppItem(linked), "this check can't see an app item, so the next one shows nothing")

        let entry = SpotlightIndexService.libraryItem(library, domain: "oi.docs")
        XCTAssertFalse(try carriesAnAppItem(entry), "the entry carries an app item, which takes the tap")
        XCTAssertEqual(AppLink.destination(forSpotlightIdentifier: entry.uniqueIdentifier), .library(library.id))
        XCTAssertEqual(entry.attributeSet.title, "Home")
        XCTAssertEqual(entry.expirationDate, .distantFuture)
        XCTAssertEqual(entry.attributeSet.keywords?.contains("home"), true, "the rewrite dropped these through 5.9")
    }

    /// A document of more than 2,000 passages had no first lines after a re-index, so Spotlight found it by name only.
    func testALongDocumentsFirstLinesAreReadWithoutTheRest() async throws {
        try skipWhereTheLibraryIsAPersons()
        let index = SQLiteFullTextService.shared
        let document = UUID()
        let start = "Bail résidentiel, 住宅租賃契約. The larkspur deposit is 500 dollars. "
        let text = start + String(repeating: "The rent is due on the fifth of each month. ", count: 5_000)
        await index.store(text: text, for: document, containerId: UUID())
        let first = await SpotlightIndexService.beginningOfText(of: document)
        let unknown = await SpotlightIndexService.beginningOfText(of: UUID())
        await index.delete(for: document)

        XCTAssertEqual(first, String(text.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertNil(unknown)
    }

    /// The entries 5.7 to 5.9 made are on people's devices with the app item in them.
    func testEntriesMadeBeforeAreWrittenAgainOnce() throws {
        try skipWhereTheLibraryIsAPersons()
        let suite = "Night591SpotlightTapTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(true, forKey: "spotlightEntriesRefreshedFor57")
        XCTAssertTrue(SpotlightIndexService.shouldRewriteEntries(in: defaults), "5.7's own rewrite doesn't count")
        defaults.set(false, forKey: "enableSpotlightIndexing")
        XCTAssertFalse(SpotlightIndexService.shouldRewriteEntries(in: defaults), "nothing is listed with the switch off")
        defaults.set(true, forKey: "enableSpotlightIndexing")
        XCTAssertTrue(SpotlightIndexService.shouldRewriteEntries(in: defaults))
        defaults.set(true, forKey: SpotlightIndexService.rewrittenKey)
        XCTAssertFalse(SpotlightIndexService.shouldRewriteEntries(in: defaults))
    }
}
