//
//  Night591KeptImportsTests.swift
//  OpenIntelligenceTests
//
//  Imports whose row in the saved queue was dropped, with the app's copy of the file left for iCloud sync to delete
//  (found 2026-12-25 in 5.9's code): one into a library that wasn't listed at launch, and one that failed. And files the
//  plan has no room for, which were deleted: 5.9 did that in `DocumentLibraryView.importOpenedFiles`, which no test
//  reaches, so the test here is of what it calls now.
//  Not covered: a Mac, where the suite runs in the person's own container, two real devices, and the sync pass that
//  spares these files.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591KeptImportsTests: XCTestCase {
    private var engine: RAGService!
    private var library: UUID!
    private var file: URL!
    private let anHourAgo = Date(timeIntervalSinceNow: -3_600)
    private var isThere: Bool { FileManager.default.fileExists(atPath: file.path) }

    override func setUp() async throws {
        engine = try await night591RebuildEngine()
        engine.asksThroughRelay = true  // Doesn't check the libraries' index and rebuild it.
        engine.ingestionItems = []
        library = try engine.containerService.createContainer(name: "Kept \(UUID().uuidString.prefix(8))").id
        file = AppSupportPaths.importedDocumentsDirectoryURL().appendingPathComponent("scan \(UUID().uuidString).txt")
        try Data("Quillberry note: the meter is read on the first of each month.".utf8).write(to: file)
    }

    override func tearDown() async throws {
        guard let engine, let library, let file else { return }
        engine.stopAndDismissIngestionQueue()
        RAGService.failuresPutAway = []
        for document in engine.documents where document.containerId == library { try? await engine.removeDocument(document) }
        engine.containerService.deleteContainer(id: library)
        try? FileManager.default.removeItem(at: file)
        self.engine = nil
    }

    private func save(_ rows: [IngestionItem]) throws {
        let state = RAGService.PersistedIngestionQueueState(
            items: rows, contexts: rows.map { .init(id: $0.id, context: .userInitiated) }, tombstones: [], updatedAt: Date())
        try JSONEncoder().encode(state).write(to: AppSupportPaths.ingestionQueueURL(), options: .atomic)
    }

    private func savedRows() throws -> [IngestionItem] {
        try JSONDecoder().decode(
            RAGService.PersistedIngestionQueueState.self, from: Data(contentsOf: AppSupportPaths.ingestionQueueURL())
        ).items
    }

    /// What a relaunch finds, with nothing in memory.
    private func relaunch() async {
        engine.ingestionItems = []
        RAGService.failuresPutAway = []
        await engine.restorePersistedIngestionQueueIfNeeded()
    }

    private func failed(metrics: PipelineMetrics = PipelineMetrics()) -> IngestionItem {
        IngestionItem(
            url: file, containerId: library, stage: .failed, detail: "Failed", startedAt: anHourAgo, finishedAt: anHourAgo,
            errorMessage: "It can't be read.", metrics: metrics)
    }

    private func importsEnd() async throws {
        for _ in 0..<1_200 where engine.ingestionItems.contains(where: { !$0.stage.isTerminal }) {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - One that failed

    /// 5.9 dropped the row at the first save 15 minutes after it failed.
    func testAFailedImportIsOfferedAgainAfterARelaunch() async throws {
        let row = failed()
        engine.ingestionItems = [row]
        engine.savePersistedIngestionQueueState()

        let saved = try XCTUnwrap(savedRows().first { $0.id == row.id }, "the row left the saved queue")
        XCTAssertEqual(saved.storageRelativePath, "ImportedDocuments/\(file.lastPathComponent)")
        XCTAssertNil(saved.finishedAt, "sync drops a row that ended over 15 minutes ago")
        let forSync = try JSONDecoder().decode(
            PersistedIngestionQueueStateRecord.self, from: Data(contentsOf: AppSupportPaths.ingestionQueueURL()))
        XCTAssertFalse(
            WorkspaceSyncService.librariesWithUnfinishedImports(
                in: forSync, deviceID: WorkspaceSyncService.currentDeviceID(), defaultContainerId: nil
            ).contains(library), "it keeps sync from the library's search index")

        await relaunch()
        let offered = try XCTUnwrap(engine.ingestionItems.first { $0.id == row.id })
        XCTAssertEqual(offered.stage, .paused)
        XCTAssertEqual(offered.errorMessage, "It can't be read.")
        XCTAssertEqual(IngestionQueueOverlay(items: [offered]).headerTitle, "Try the import again?")
        XCTAssertTrue(try savedRows().contains { $0.id == row.id && $0.stage == .failed }, "one relaunch and it's gone")
        engine.removeUnusedCopies(at: [file])
        XCTAssertTrue(isThere)

        engine.continuePausedIngestionQueue()
        XCTAssertFalse(engine.ingestionItems.contains { $0.id == row.id }, "for sync, a row that failed has ended")
        try await importsEnd()
        XCTAssertEqual(engine.documentsForContainer(library).map(\.filename), [file.lastPathComponent])
        XCTAssertFalse(try savedRows().contains { $0.id == row.id || $0.stage == .failed })
    }

    /// Closing the panel says nothing about giving the file up, and it can be the only copy.
    func testClosingThePanelKeepsAFailedImportForTheNextLaunch() async throws {
        let row = failed()
        engine.ingestionItems = [row]
        engine.stopAndDismissIngestionQueue()
        XCTAssertEqual(engine.ingestionItems.count, 0)
        XCTAssertEqual(try savedRows().map(\.id), [row.id])
        engine.savePersistedIngestionQueueState()
        XCTAssertEqual(try savedRows().map(\.id), [row.id], "the next save dropped it")
        engine.removeUnusedCopies(at: [file])
        XCTAssertTrue(isThere)

        await engine.restorePersistedIngestionQueueIfNeeded()
        XCTAssertEqual(engine.ingestionItems.count, 0, "the panel came straight back")
        await relaunch()
        XCTAssertEqual(engine.ingestionItems.map(\.stage), [.paused])
    }

    func testDiscardRemovesAFailedImport() async throws {
        engine.ingestionItems = [failed()]
        engine.savePersistedIngestionQueueState()
        await relaunch()
        XCTAssertEqual(engine.ingestionItems.count, 1)
        engine.discardPausedIngestionQueue()
        for _ in 0..<40 where isThere { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(isThere, "Discard left the app's copy")
        await relaunch()
        XCTAssertEqual(engine.ingestionItems.count, 0)
    }

    /// Their files are kept, or offered again, some other way.
    func testOtherFailuresLeaveTheSavedQueueAsBefore() throws {
        var rebuild = PipelineMetrics()
        rebuild.isRebuild = true
        let guide = failed()
        let watched = failed()
        engine.ingestionContexts[guide.id] = .onboarding
        RAGService.importsWithAnotherCopy.insert(watched.id)
        defer { RAGService.importsWithAnotherCopy.remove(watched.id) }
        let elsewhere = IngestionItem(
            url: FileManager.default.temporaryDirectory.appendingPathComponent("elsewhere.txt"), containerId: library,
            stage: .failed, finishedAt: anHourAgo, errorMessage: "It can't be read.")

        engine.ingestionItems = [failed(metrics: rebuild), guide, watched, elsewhere]
        engine.savePersistedIngestionQueueState()

        XCTAssertEqual(try savedRows().count, 0)
    }

    // MARK: - One into a library that isn't listed

    /// 5.9 left it out at launch, and the next save dropped it.
    func testAnImportWaitsForItsLibraryToBeListedAgain() async throws {
        let early: RAGService = engine
        let later = try await night591RebuildEngine()
        let other = try later.containerService.createContainer(name: "Listed later \(UUID().uuidString.prefix(8))").id
        defer { later.containerService.deleteContainer(id: other) }
        XCTAssertFalse(early.containerService.containers.contains { $0.id == other })
        let row = IngestionItem(url: file, containerId: other, stage: .queued)
        try save([row])

        await relaunch()
        XCTAssertFalse(early.ingestionItems.contains { $0.id == row.id })
        early.savePersistedIngestionQueueState()
        later.savePersistedIngestionQueueState()
        XCTAssertEqual(try savedRows().filter { $0.id == row.id }.count, 1, "the next save dropped it")
        early.removeUnusedCopies(at: [file])
        XCTAssertTrue(isThere, "its file went")

        early.containerService.reloadFromDisk()
        await relaunch()
        XCTAssertEqual(early.ingestionItems.first { $0.id == row.id }?.stage, .paused, "it isn't offered")
        early.discardPausedIngestionQueue()
        XCTAssertFalse(try savedRows().contains { $0.id == row.id })
    }

    func testAnImportIntoADeletedLibraryDoesntWait() async throws {
        let gone = try engine.containerService.createContainer(name: "Deleted \(UUID().uuidString.prefix(8))").id
        engine.containerService.deleteContainer(id: gone)
        XCTAssertTrue(ContainerService.deletedContainerIds().contains(gone))
        try save([
            IngestionItem(
                url: file, containerId: gone, leaseOwnerDeviceId: WorkspaceSyncService.currentDeviceID(), stage: .queued)
        ])
        await relaunch()
        engine.savePersistedIngestionQueueState()
        XCTAssertEqual(try savedRows().count, 0)
    }

    // MARK: - No room in the plan

    func testAFileWithNoRoomWaitsForContinue() async throws {
        engine.keepUntilThereIsRoom([file], containerId: library)

        let row = try XCTUnwrap(engine.ingestionItems.first { $0.url == file })
        XCTAssertEqual(row.stage, .paused)
        XCTAssertEqual(row.containerId, library)
        XCTAssertTrue(row.errorMessage?.contains("limit") == true, row.errorMessage ?? "no reason")
        engine.removeUnusedCopies(at: [file])
        XCTAssertTrue(isThere)
        await relaunch()
        XCTAssertEqual(engine.ingestionItems.first { $0.url == file }?.stage, .paused, "a relaunch lost it")

        // The test's plan has room.
        engine.continuePausedIngestionQueue()
        try await importsEnd()
        XCTAssertEqual(engine.documentsForContainer(library).map(\.filename), [file.lastPathComponent])
        XCTAssertTrue(isThere)
    }
}
