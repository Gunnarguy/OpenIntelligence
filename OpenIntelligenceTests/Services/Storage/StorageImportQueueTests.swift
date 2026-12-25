//
//  StorageImportQueueTests.swift
//  OpenIntelligenceTests
//
//  The import queue where it was found wrong on 2026-12-24 in 5.9's code: another device's import was paused, stopped
//  and waited for as if it ran here, a file that failed left the panel 4 seconds after the import, a cancelled file left
//  its copy, one entry a newer version saved deleted the whole saved queue, and a rebuild's rows lost their mark. Also
//  the start of a file the import reads before it. Runs on an engine of its own in the app the suite runs in; files are in
//  temporary folders. Not covered: two real devices, and a pause in the middle of a PDF.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class StorageImportQueueTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        keepTheAppsSavedImportQueue()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("StorageQueue-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, in subfolder: String? = nil) throws -> URL {
        var directory: URL = folder
        if let subfolder {
            directory = folder.appendingPathComponent(subfolder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let url = directory.appendingPathComponent(name)
        try Data("A note to import.".utf8).write(to: url)
        return url
    }

    /// The engine reads its stored documents and the saved queue after it starts.
    private func startedEngine() async throws -> RAGService {
        let engine = RAGService()
        for _ in 0..<200 where !engine.hasLoadedDocumentsFromDisk {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk, "the engine never read its stored documents")
        return engine
    }

    private func otherDevicesItem() -> IngestionItem {
        IngestionItem(
            url: folder.appendingPathComponent("Elsewhere.txt"), leaseOwnerDeviceId: "another-device",
            leaseExpiresAt: Date(timeIntervalSinceNow: 120), stage: .extracting, detail: "Processing on another device")
    }

    func testAnItemIsAnotherDevicesOnlyWhileAnotherDeviceHoldsIt() {
        var item = IngestionItem(url: folder.appendingPathComponent("Note.txt"))
        XCTAssertFalse(RAGService.isAnotherDevicesItem(item, device: "this-device"), "never taken")
        item.leaseOwnerDeviceId = "this-device"
        XCTAssertFalse(RAGService.isAnotherDevicesItem(item, device: "this-device"))
        item.leaseOwnerDeviceId = "another-device"
        XCTAssertTrue(RAGService.isAnotherDevicesItem(item, device: "this-device"))
    }

    func testPauseCancelAndStopLeaveAnotherDevicesImportAlone() async throws {
        let engine = try await startedEngine()
        let ids = engine.enqueueDocuments([try file("Mine.txt")])
        let other = otherDevicesItem()
        engine.ingestionItems.append(other)

        engine.pauseIngestionQueue()
        XCTAssertEqual(engine.ingestionItems.first { $0.id == ids[0] }?.stage, .paused)
        XCTAssertEqual(engine.ingestionItems.first { $0.id == other.id }?.stage, .extracting)

        engine.cancelIngestionItem(other.id)
        XCTAssertEqual(engine.ingestionItems.first { $0.id == other.id }?.stage, .extracting)

        engine.stopAndDismissIngestionQueue()
        XCTAssertTrue(engine.ingestionItems.isEmpty, "the panel is dismissed whole")
        XCTAssertFalse(
            engine.ingestionQueueTombstones.contains { $0.id == other.id }, "the other device's import was retired")
    }

    func testAFailedFileStaysUntilThePanelIsDismissed() async throws {
        let engine = try await startedEngine()
        let failed = IngestionItem(
            url: folder.appendingPathComponent("Broken.pdf"), stage: .failed, detail: "Failed", errorMessage: "It can't be read.")
        let done = IngestionItem(url: folder.appendingPathComponent("Fine.txt"), stage: .complete, detail: "Imported")
        engine.ingestionItems = [failed, done]

        engine.pruneCompletedIngestionItems(delay: 0.05)
        for _ in 0..<40 where engine.ingestionItems.contains(where: { $0.id == done.id }) {
            try await Task.sleep(for: .milliseconds(50))
        }

        XCTAssertFalse(engine.ingestionItems.contains { $0.id == done.id })
        XCTAssertTrue(engine.ingestionItems.contains { $0.id == failed.id }, "the failed file's row is gone")
        engine.stopAndDismissIngestionQueue()
        XCTAssertTrue(engine.ingestionItems.isEmpty)
    }

    /// A file directly in the app's own folder of copies, which is how one is told from the person's (5.9.1).
    private func appsCopy(_ name: String) throws -> URL {
        let folder = AppSupportPaths.importedDocumentsDirectoryURL()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(name) \(UUID().uuidString).txt")
        try Data("A note to import.".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testCancellingAWaitingFileRemovesTheAppsCopy() async throws {
        let copy = try appsCopy("Cancelled")
        let engine = try await startedEngine()
        let ids = engine.enqueueDocuments([copy])
        engine.pauseIngestionQueue()

        engine.cancelIngestionItem(ids[0])

        for _ in 0..<40 where FileManager.default.fileExists(atPath: copy.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the cancelled file's copy stayed")
        engine.stopAndDismissIngestionQueue()
    }

    /// The file being imported marks its own row Cancelled when it stops, and its copy has to go all the same. This one
    /// is queued from outside the app's folder, and the person's own file has to stay.
    func testCancellingTheFileBeingImportedRemovesTheAppsCopy() async throws {
        let engine = try await startedEngine()
        let source = folder.appendingPathComponent("Running \(UUID().uuidString).txt")
        let line = "Pump 4 was read at 212 liters a minute on the first day of the month, and the filter was changed.\n"
        try Data((0..<12_000).map { "\($0). \(line)" }.joined().utf8).write(to: source)
        let id = engine.enqueueDocuments([source])[0]
        func row() -> IngestionItem? { engine.ingestionItems.first { $0.id == id } }
        for _ in 0..<1_200 where row()?.storageRelativePath == nil { try await Task.sleep(for: .milliseconds(50)) }
        let path = try XCTUnwrap(row()?.storageRelativePath, "the import never made its copy")
        let copy = AppSupportPaths.documentURL(forRelativePath: path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))

        engine.cancelIngestionItem(id)

        for _ in 0..<1_200 where row().map({ !$0.stage.isTerminal }) ?? false { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotEqual(row()?.stage, .complete, "the import ended before the Cancel")
        for _ in 0..<200 where FileManager.default.fileExists(atPath: copy.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the cancelled file's copy stayed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the person's own file is not the app's to take")
    }

    /// Deleting a library takes the copies of the files still waiting to go into it.
    func testDeletingALibraryRemovesTheCopiesOfItsWaitingFiles() async throws {
        let engine = try await startedEngine()
        let copy = try appsCopy("Waiting")
        let library = UUID()
        engine.ingestionItems.append(
            IngestionItem(url: copy, containerId: library, stage: .paused, detail: "Paused"))
        var saveEnded = false
        engine.ingestionTaskUnwinding = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            saveEnded = true
        }

        await engine.cancelAndPurgeIngestion(for: library)

        XCTAssertTrue(saveEnded, "a paused import was still saving when the library went")
        XCTAssertFalse(engine.ingestionItems.contains { $0.containerId == library })
        for _ in 0..<200 where FileManager.default.fileExists(atPath: copy.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the waiting file's copy stayed")
    }

    func testAnEntryThisVersionCantReadLeavesTheRestOfTheSavedQueue() throws {
        let readable = IngestionItem(url: folder.appendingPathComponent("Readable.txt"), stage: .paused, detail: "Paused")
        let newer = IngestionItem(url: folder.appendingPathComponent("Newer.txt"), stage: .paused, detail: "Paused")
        let state = RAGService.PersistedIngestionQueueState(
            items: [readable, newer], contexts: [], tombstones: [IngestionQueueTombstone(id: UUID(), containerId: nil)],
            updatedAt: Date())
        var saved = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        var items = try XCTUnwrap(saved["items"] as? [[String: Any]])
        items[1]["stage"] = "aStageFromANewerVersion"
        saved["items"] = items
        let data = try JSONSerialization.data(withJSONObject: saved)
        let kept = folder.appendingPathComponent("Kept")

        let restored = try RAGService.savedIngestionQueue(
            in: data, of: folder.appendingPathComponent("ingestion_queue.json"), keepingIn: kept)

        XCTAssertEqual(restored.items.map(\.id), [readable.id])
        XCTAssertEqual(restored.tombstones.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: kept.path).count, 1, "the entries are kept whole")
        XCTAssertThrowsError(
            try RAGService.savedIngestionQueue(
                in: Data("not a queue".utf8), of: folder.appendingPathComponent("ingestion_queue.json"), keepingIn: kept))
    }

    func testAFileSetAsideKeepsThatItIsARebuild() {
        var metrics = PipelineMetrics()
        metrics.isRebuild = true
        metrics.rebuildReason = "New model"
        metrics.pageCount = 40
        metrics.chunkCount = 12

        let kept = RAGService.metricsKeptForResume(metrics)

        XCTAssertTrue(kept.isRebuild)
        XCTAssertEqual(kept.rebuildReason, "New model")
        XCTAssertEqual(kept.pageCount, 40)
        XCTAssertEqual(kept.chunkCount, 0, "what the stopped run counted starts again")
    }

    /// Three bytes to a character, so 64 KB ends inside one. The last byte is no text at all: read whole, the file
    /// would give nothing.
    func testTheStartOfAFileIsReadWithoutTheRest() async throws {
        let long = folder.appendingPathComponent("Long.txt")
        try (Data(String(repeating: "\u{20AC}", count: 30_000).utf8) + [0xFF]).write(to: long)
        XCTAssertEqual(RAGService.openingText(of: long), String(repeating: "\u{20AC}", count: 10_000))

        let short = try file("Short.txt")
        XCTAssertEqual(RAGService.openingText(of: short), "A note to import.")

        let notText = folder.appendingPathComponent("Old.txt")
        try Data([0x41, 0xFF, 0xFE, 0x42]).write(to: notText)
        XCTAssertEqual(RAGService.openingText(of: notText), "")

        let recording = await RAGService().extractPreviewText(from: short, documentType: .m4a)
        XCTAssertEqual(recording, "", "a recording has no text to look at")
    }

    func testTheModelCheckLooksAtEveryDocument() {
        let documents = (0..<200).map { _ in UUID() }
        let records = documents.flatMap { document in
            (0..<5).map {
                PassageRecord(id: UUID(), documentId: document, chunkIndex: $0, pageNumber: nil, abstractionLevel: .detail)
            }
        }
        let picked = Set(RAGService.modelCheckCandidateIds(from: records))
        XCTAssertEqual(Set(records.filter { picked.contains($0.id) }.map(\.documentId)), Set(documents))
    }
}
