//
//  Night591RebuildCardTests.swift
//  OpenIntelligenceTests
//
//  A library can start rebuilding by itself at launch. Through 5.9 the system's card for it read "Importing documents"
//  from its first progress on, and the app's own card and panel didn't say it was a rebuild, so it looked like an import
//  the person had started (found 2026-12-24). Covers the words; not covered: how the cards are drawn.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591RebuildCardTests: XCTestCase {
    private func item(_ stage: IngestionStage, rebuild: Bool, detail: String = "") -> IngestionItem {
        var item = IngestionItem(
            url: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt"), stage: stage,
            detail: detail)
        item.metrics.isRebuild = rebuild
        return item
    }

    func testTheSystemsCardKeepsSayingItIsARebuild() {
        XCTAssertEqual(
            ImportProgress.title(of: [item(.embedding, rebuild: true), item(.queued, rebuild: true)]),
            "Rebuilding a library")
        XCTAssertEqual(ImportProgress.title(of: [item(.complete, rebuild: true)]), "Rebuilding a library")
        XCTAssertEqual(ImportProgress.title(of: [item(.embedding, rebuild: false)]), "Importing documents")
        XCTAssertEqual(ImportProgress.title(of: []), "Importing documents")
    }

    /// A file the person added counts, whatever else is running, until it is done.
    func testAnImportBesideARebuildIsStillAnImport() {
        XCTAssertEqual(
            ImportProgress.title(of: [item(.embedding, rebuild: true), item(.queued, rebuild: false)]),
            "Importing documents")
        XCTAssertEqual(
            ImportProgress.title(of: [item(.complete, rebuild: false), item(.embedding, rebuild: true)]),
            "Rebuilding a library")
    }

    func testTheLiveActivitySaysItIsARebuild() {
        typealias Line = IngestionLiveActivityStageText
        XCTAssertEqual(Line.text(for: item(.embedding, rebuild: true)), "Rebuild: Embedding")
        XCTAssertEqual(Line.text(for: item(.embedding, rebuild: false)), "Embedding")
        XCTAssertEqual(Line.text(for: item(.complete, rebuild: true)), "Complete")
        let waiting = item(.queued, rebuild: true, detail: OpenIntelligence.IngestionItem.queuedForResumeDetail)
        XCTAssertEqual(Line.text(for: waiting), Line.pausedInBackground, "the card reads this line's first word")
        XCTAssertEqual(Line.text(for: item(.paused, rebuild: true)), "Paused")
    }

    /// Its card, its panel and its notification.
    func testARebuildEndsAsARebuild() throws {
        let one = ImportLiveActivityRule.ending(completed: 1, failed: 0, cancelled: 0, isRebuild: true)
        XCTAssertEqual(one.headline, "1 document rebuilt")
        XCTAssertEqual(one.stage, "Complete")
        XCTAssertEqual(
            ImportLiveActivityRule.ending(completed: 3, failed: 0, cancelled: 1, isRebuild: true).headline,
            "3 documents rebuilt")
        let stopped = ImportLiveActivityRule.ending(completed: 0, failed: 0, cancelled: 2, isRebuild: true)
        XCTAssertEqual(stopped.headline, "Rebuild cancelled")
        XCTAssertNotEqual(stopped.summary, "Nothing was added", "nothing was being added")
        let mixed = ImportLiveActivityRule.ending(completed: 2, failed: 1, cancelled: 0, isRebuild: true)
        XCTAssertEqual(mixed.headline, "2 rebuilt, 1 failed")
        XCTAssertEqual(ImportLiveActivityRule.ending(completed: 1, failed: 0, cancelled: 0).headline, "Import complete")

        XCTAssertEqual(IngestionQueueOverlay(items: [item(.cancelled, rebuild: true)]).headerTitle, "Rebuild cancelled")
        XCTAssertEqual(IngestionQueueOverlay(items: [item(.cancelled, rebuild: false)]).headerTitle, "Import cancelled")
        XCTAssertEqual(IngestionQueueOverlay(items: [item(.failed, rebuild: true)]).headerTitle, "Rebuild failed")

        for success in [true, false] {
            let said = try XCTUnwrap(
                CompletionNotificationPolicy.content(
                    for: .importFinished(success: success, isRebuild: true), isEnabled: true, appIsActive: false))
            XCTAssertFalse((said.title + said.body).lowercased().contains("import"), said.title)
        }
    }

    func testTheImportPanelSaysItIsARebuild() {
        XCTAssertEqual(
            IngestionQueueOverlay(items: [item(.embedding, rebuild: true)]).headerTitle, "Rebuilding a library")
        XCTAssertEqual(
            IngestionQueueOverlay(items: [item(.embedding, rebuild: true), item(.queued, rebuild: false)]).headerTitle,
            "Processing files")
    }
}
