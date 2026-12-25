//
//  DeferredEnrichmentTests.swift
//  OpenIntelligenceTests
//
//  An import saves its document before the model work that improves it (the overview, the tags, the
//  suggested questions), and in the background that work waits for the app to be in front (5.7). On
//  2026-10-15 iOS ended a background import 53 s in, during that work, part of which came before the save.
//  These pin the list the waiting work is kept in. Not covered: an import ended by iOS on a device,
//  which is what closes the row.
//

import XCTest

@testable import OpenIntelligence

final class DeferredEnrichmentTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "DeferredEnrichmentTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    func testADocumentWaitsOnceAndLeavesWhenDone() {
        let library = UUID()
        let first = UUID()
        let second = UUID()
        RAGService.deferEnrichment(of: first, in: library, defaults: defaults)
        RAGService.deferEnrichment(of: first, in: library, defaults: defaults)
        RAGService.deferEnrichment(of: second, in: library, defaults: defaults)

        let waiting = RAGService.deferredEnrichments(defaults: defaults)
        XCTAssertEqual(waiting.map { $0.document }, [first, second], "each document is listed once, in order")
        XCTAssertTrue(waiting.allSatisfy { $0.library == library })

        RAGService.finishDeferredEnrichment(of: first, defaults: defaults)
        XCTAssertEqual(RAGService.deferredEnrichments(defaults: defaults).map { $0.document }, [second])
    }

    func testAnEntryThatCannotBeReadIsSkipped() {
        defaults.set(["not two ids", "\(UUID().uuidString) \(UUID().uuidString)"], forKey: RAGService.deferredEnrichmentKey)
        XCTAssertEqual(RAGService.deferredEnrichments(defaults: defaults).count, 1)
    }

    /// From 5.8 a file's model work waits while other files are queued, so the queue isn't held up to 20 s a
    /// document for it, and runs when the queue empties. The last or only file is still enriched as it lands.
    func testTheModelWorkWaits_inTheBackground_orWhileOtherFilesAreQueued() {
        XCTAssertTrue(RAGService.shouldDeferEnrichment(appIsInBackground: true, otherFilesQueued: false, isOnboarding: false))
        XCTAssertTrue(RAGService.shouldDeferEnrichment(appIsInBackground: false, otherFilesQueued: true, isOnboarding: false))
        XCTAssertTrue(RAGService.shouldDeferEnrichment(appIsInBackground: true, otherFilesQueued: true, isOnboarding: false))
    }

    func testTheLastOrOnlyFile_inFront_isEnrichedAtOnce() {
        XCTAssertFalse(RAGService.shouldDeferEnrichment(appIsInBackground: false, otherFilesQueued: false, isOnboarding: false))
        // A file the queue manages waits for the queue to empty, so it reads Complete once it is searchable (5.8).
        XCTAssertTrue(
            RAGService.shouldDeferEnrichment(
                appIsInBackground: false, otherFilesQueued: false, isOnboarding: false, managedByQueue: true))
        XCTAssertFalse(
            RAGService.shouldDeferEnrichment(
                appIsInBackground: false, otherFilesQueued: false, isOnboarding: true, managedByQueue: true))
    }

    /// A Shortcut's engine runs the waiting work too. It dropped what the app's own engine had just imported, as
    /// deleted, so the document never got an overview (found 2026-12-24).
    @MainActor
    func testAnotherEnginesDocumentIsNotDroppedAsDeleted() async throws {
        keepTheAppsSavedImportQueue()
        let tierKey = "entitlement.activeTier"
        let savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        defer { UserDefaults.standard.set(savedTier, forKey: tierKey) }
        // A hot Mac holds the waiting work off, and a document an earlier test left waiting would go first.
        let heat = ProcessInfo.processInfo.thermalState
        try XCTSkipIf(heat == .serious || heat == .critical, "the waiting work is held off while the device is hot")
        let savedWaiting = UserDefaults.standard.stringArray(forKey: RAGService.deferredEnrichmentKey)
        UserDefaults.standard.removeObject(forKey: RAGService.deferredEnrichmentKey)
        defer { UserDefaults.standard.set(savedWaiting, forKey: RAGService.deferredEnrichmentKey) }

        let shortcuts = RAGService()
        for _ in 0..<600 where !shortcuts.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(shortcuts.hasLoadedDocumentsFromDisk)

        let app = RAGService()
        let library = try app.containerService.createContainer(name: "Two engines \(UUID().uuidString.prefix(8))")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("two-engines-\(UUID().uuidString).txt")
        try Data("Quillberry pump: the filter is changed every ninety days.".utf8).write(to: url)
        let result = await app.ingestDocuments([url], containerId: library.id)
        XCTAssertEqual(result.successCount, 1)
        let document = try XCTUnwrap(app.documents.first { $0.containerId == library.id })
        try await app.waitForOverview(of: document.id, in: library.id)
        try await waitForTheRunToEnd()

        let deleted = UUID()
        RAGService.deferEnrichment(of: document.id, in: library.id)
        RAGService.deferEnrichment(of: deleted, in: library.id)
        XCTAssertFalse(shortcuts.documents.contains { $0.id == document.id })
        shortcuts.runDeferredEnrichmentsIfNeeded()
        try await waitForTheRunToEnd()
        let waiting = RAGService.deferredEnrichments().map(\.document)
        XCTAssertTrue(waiting.contains(document.id), "the app's document was dropped by an engine that doesn't list it")
        XCTAssertFalse(waiting.contains(deleted), "one no list names is deleted, and leaves")

        RAGService.finishDeferredEnrichment(of: document.id)
        try await app.removeDocument(document)
        app.containerService.deleteContainer(id: library.id)
    }

    @MainActor
    private func waitForTheRunToEnd() async throws {
        for _ in 0..<600 where deferredEnrichmentIsRunning { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(deferredEnrichmentIsRunning)
    }

    func testAnOnboardingSample_neverWaits() {
        XCTAssertFalse(RAGService.shouldDeferEnrichment(appIsInBackground: true, otherFilesQueued: true, isOnboarding: true))
    }
}
