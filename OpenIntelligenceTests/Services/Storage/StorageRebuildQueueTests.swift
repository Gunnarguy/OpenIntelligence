//
//  StorageRebuildQueueTests.swift
//  OpenIntelligenceTests
//
//  A rebuild's rows in the queue panel, found wrong on 2026-12-24 by the review of the change that made a rebuild read
//  Pause, Cancel and X: taking a row off removed the document's passages when an earlier import of its file had left a
//  checkpoint, a paused rebuild still counted as busy, a cancelled document left no offer to finish, and the document in
//  hand said "Paused" while it went on. Runs real imports and rebuilds of short notes on an engine of its own, like
//  `StorageRebuildTests`. Not covered: that a Mac may sleep during the pause (`pmset -g assertions` shows it).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class StorageRebuildQueueTests: XCTestCase {
    private let tierKey = "entitlement.activeTier"
    private var savedTier: Any?

    override func setUp() async throws {
        keepTheAppsSavedImportQueue()
        savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedTier, forKey: tierKey)
    }

    // MARK: - Helpers

    /// A library of its own with short notes in it, removed after the test.
    private func library(notes: Int, in engine: RAGService) async throws -> UUID {
        let library = try engine.containerService.createContainer(name: "Rebuild rows \(UUID().uuidString.prefix(8))")
        addTeardownBlock { @MainActor in
            for document in engine.documents where document.containerId == library.id {
                try? await engine.removeDocument(document)
            }
            engine.librariesNeedingIndexRebuild.remove(library.id)
            engine.containerService.deleteContainer(id: library.id)
        }
        var urls: [URL] = []
        for number in 0..<notes {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "rebuild-rows-\(UUID().uuidString.prefix(8))-\(number).txt")
            try Data("Quillberry note \(number): meter \(4100 + number) is read on the first of each month.".utf8).write(to: url)
            urls.append(url)
        }
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        let result = await engine.ingestDocuments(urls, containerId: library.id)
        XCTAssertEqual(result.successCount, notes)
        for document in engine.documents where document.containerId == library.id {
            try await engine.waitForOverview(of: document.id, in: library.id)
        }
        return library.id
    }

    private func rebuildRow(for url: URL, in library: UUID?, stage: IngestionStage) -> IngestionItem {
        var metrics = PipelineMetrics()
        metrics.isRebuild = true
        metrics.rebuildReason = "test"
        return IngestionItem(url: url, containerId: library, stage: stage, detail: "Queued", metrics: metrics)
    }

    private func passages(of document: Document, in library: UUID, engine: RAGService) async throws -> Int {
        let store = try await engine.dbForContainer(library)
        return try await store.chunkCount(forDocument: document.id)
    }

    /// Starts a rebuild and pauses it once its rows are there.
    private func pausedRebuild(of library: UUID, in engine: RAGService) async throws -> Task<Void, Error> {
        engine.modelChangeRebuildContainerIds.insert(library)
        let rebuild = Task { @MainActor in try await engine.reembedDocuments(in: library, reason: "test") }
        for _ in 0..<2_000 where rows(of: library, in: engine).isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        engine.pauseIngestionQueue()
        XCTAssertFalse(rows(of: library, in: engine).filter { $0.stage == .paused }.isEmpty, "nothing was left to pause")
        return rebuild
    }

    private func rows(of library: UUID, in engine: RAGService) -> [IngestionItem] {
        engine.ingestionItems.filter { $0.metrics.isRebuild && $0.containerId == library }
    }

    // MARK: - The document's passages

    func testTakingOffAPausedRebuildRowKeepsTheDocumentsPassages() async throws {
        let engine = RAGService()
        let library = try await library(notes: 1, in: engine)
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
        let before = try await passages(of: document, in: library, engine: engine)
        XCTAssertGreaterThan(before, 0)

        let processor = engine.documentProcessor
        let folder = processor.checkpointDirectoryURL(for: processor.computeDocumentFingerprint(at: document.fileURL))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let checkpoint = StreamingIngestionState(
            documentId: document.id, lastCompletedPage: 3, totalChunks: before, totalWords: 14, totalChars: 70,
            containerId: library, storedPassages: before)

        let ways: [(name: String, act: (UUID) -> Void)] = [
            ("Cancel", { engine.cancelIngestionItem($0) }),
            ("Cancel All", { _ in engine.cancelAllIngestion() }),
            ("X", { _ in engine.stopAndDismissIngestionQueue() }),
            ("Clear", { _ in engine.clearIngestionQueue() }),
            ("the purge itself", { _ in engine.purgeStreamedImport(for: document.fileURL, containerId: library) }),
        ]
        for way in ways {
            try JSONEncoder().encode(checkpoint).write(to: folder.appendingPathComponent(StreamingIngestionState.fileName))
            let row = rebuildRow(for: document.fileURL, in: library, stage: .paused)
            engine.ingestionItems.append(row)

            way.act(row.id)

            // The removal ran in a task of its own.
            try await Task.sleep(for: .milliseconds(500))
            let after = try await passages(of: document, in: library, engine: engine)
            XCTAssertEqual(after, before, "\(way.name) took the document's passages")
            engine.ingestionItems.removeAll { $0.id == row.id }
        }
    }

    /// A paused import can still be in its last save, which lists the document. Cancel then waits for that save before it
    /// takes anything out: a document that arrived keeps its passages and its file, and one that didn't leaves nothing.
    func testCancelDuringTheLastSaveOfAPausedImportKeepsWhatArrived() async throws {
        for (arrives, queueRunsAgain) in [(true, false), (true, true), (false, false)] {
            let engine = RAGService()
            let library = try await library(notes: 1, in: engine)
            let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
            let before = try await passages(of: document, in: library, engine: engine)
            let folder = try checkpoint(naming: document, passages: before, in: library, engine: engine)

            engine.documents.removeAll { $0.id == document.id }
            // Nor in the saved list, as an import that isn't done yet: a file that list names is kept.
            let saved = try JSONDecoder().decode([Document].self, from: Data(contentsOf: engine.documentsStorageURL))
            try JSONEncoder().encode(saved.filter { $0.id != document.id }).write(to: engine.documentsStorageURL, options: .atomic)
            engine.ingestionTaskUnwinding = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                if arrives { engine.documents.append(document) }
            }
            let row = IngestionItem(url: document.fileURL, containerId: library, stage: .paused, detail: "Paused")
            engine.ingestionItems.append(row)
            if queueRunsAgain { engine.startIngestionTaskIfNeeded() }
            engine.cancelIngestionItem(row.id)
            try await Task.sleep(for: .milliseconds(1_500))

            var after = try await passages(of: document, in: library, engine: engine)
            // A busy machine takes longer over the removal than the wait above.
            for _ in 0..<100 where !arrives && after > 0 {
                try await Task.sleep(for: .milliseconds(100))
                after = try await passages(of: document, in: library, engine: engine)
            }
            XCTAssertEqual(after, arrives ? before : 0, "arrives \(arrives), queue runs again \(queueRunsAgain)")
            XCTAssertEqual(FileManager.default.fileExists(atPath: document.fileURL.path), arrives)
            if !arrives {
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "the page checkpoint stayed")
            }
            engine.ingestionItems.removeAll { $0.id == row.id }
        }
    }

    /// Discard waits for that save too, and a document that arrived stays, with its file and passages. Through 5.9 it
    /// took the file at once and left the document without one.
    func testDiscardDuringTheLastSaveOfAPausedImportKeepsWhatArrived() async throws {
        let engine = RAGService()
        let library = try await library(notes: 1, in: engine)
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
        let before = try await passages(of: document, in: library, engine: engine)
        // It names the document, so only the look at the list keeps the passages.
        try checkpoint(naming: document, passages: before, in: library, engine: engine)
        engine.documents.removeAll { $0.id == document.id }
        engine.ingestionTaskUnwinding = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            engine.documents.append(document)
        }
        let row = pausedRow(like: document, in: library)
        engine.ingestionItems.append(row)

        engine.discardPausedIngestionQueue()

        XCTAssertFalse(engine.ingestionItems.contains { $0.id == row.id }, "the row leaves the panel at once")
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(engine.documents.contains { $0.id == document.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: document.fileURL.path), "the document's file went")
        let after = try await passages(of: document, in: library, engine: engine)
        XCTAssertEqual(after, before)
    }

    /// An interrupted import's row can still be there when the same file has been added again and finished. Discarding the
    /// row took that document too through 5.9, because its contents are the same.
    func testDiscardingAnInterruptedImportKeepsTheSameFileAddedAgain() async throws {
        let engine = RAGService()
        let library = try await library(notes: 1, in: engine)
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
        XCTAssertNotNil(document.fileHash)
        let before = try await passages(of: document, in: library, engine: engine)
        let copy = AppSupportPaths.importedDocumentsDirectoryURL().appendingPathComponent(
            "Interrupted \(UUID().uuidString).txt")
        try FileManager.default.copyItem(at: document.fileURL, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        let row = IngestionItem(
            url: copy, containerId: library, documentHash: document.fileHash, stage: .paused, detail: "Interrupted")
        engine.ingestionItems.append(row)

        engine.discardPausedIngestionQueue()
        for _ in 0..<100 where FileManager.default.fileExists(atPath: copy.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .seconds(1))

        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the interrupted import's own copy stayed")
        XCTAssertTrue(engine.documents.contains { $0.id == document.id }, "the finished document was deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: document.fileURL.path))
        let after = try await passages(of: document, in: library, engine: engine)
        XCTAssertEqual(after, before)
    }

    /// Before the documents are read, or when their list can't be, nothing says that a checkpoint's document is listed.
    func testDiscardBeforeTheDocumentsAreReadKeepsTheirPassages() async throws {
        let engine = RAGService()
        let library = try await library(notes: 1, in: engine)
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
        let before = try await passages(of: document, in: library, engine: engine)
        let folder = try checkpoint(naming: document, passages: before, in: library, engine: engine)
        engine.documents.removeAll { $0.id == document.id }
        engine.hasAppliedLoadedDocuments = false
        engine.ingestionItems.append(pausedRow(like: document, in: library))

        engine.discardPausedIngestionQueue()
        try await Task.sleep(for: .seconds(2))

        engine.documents.append(document)
        engine.hasAppliedLoadedDocuments = true
        let after = try await passages(of: document, in: library, engine: engine)
        XCTAssertEqual(after, before)
        // A launch that has read the documents removes passages no document names, except those a checkpoint names.
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "the page checkpoint stayed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: document.fileURL.path))
    }

    /// Deleting a library doesn't delete its stores, so an import that never ended has to take its own passages with it.
    func testDeletingALibraryTakesWhatItsUnfinishedImportStored() async throws {
        let engine = RAGService()
        let library = try await library(notes: 1, in: engine)
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
        let before = try await passages(of: document, in: library, engine: engine)
        XCTAssertGreaterThan(before, 0)
        let folder = try checkpoint(naming: document, passages: before, in: library, engine: engine)
        engine.documents.removeAll { $0.id == document.id }
        engine.ingestionItems.append(pausedRow(like: document, in: library))

        await engine.cancelAndPurgeIngestion(for: library)

        let after = try await passages(of: document, in: library, engine: engine)
        XCTAssertEqual(after, 0, "the passages were still there when the library went")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "the page checkpoint stayed")
    }

    /// Discard takes the row out at once, so the deletion can't go by the rows to know that a save is still running.
    func testDeletingALibraryWaitsForASaveWhoseRowIsGone() async throws {
        let engine = RAGService()
        let library = try await library(notes: 1, in: engine)
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
        engine.documents.removeAll { $0.id == document.id }
        engine.ingestionTaskUnwinding = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            engine.documents.append(document)
        }
        engine.ingestionItems.append(pausedRow(like: document, in: library))
        engine.discardPausedIngestionQueue()

        await engine.cancelAndPurgeIngestion(for: library)

        XCTAssertTrue(
            engine.documents.contains { $0.id == document.id },
            "the document has to be listed before the deletion goes through the library's documents")
    }

    /// Discard takes the row out and leaves the passages to a task of its own. Deleting the library right after has to wait
    /// for that task: with the library gone it can't reach them.
    func testDeletingALibraryWaitsForWhatDiscardIsStillRemoving() async throws {
        for saveStillRuns in [false, true] {
            let engine = RAGService()
            let library = try await library(notes: 1, in: engine)
            let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
            let before = try await passages(of: document, in: library, engine: engine)
            XCTAssertGreaterThan(before, 0)
            try checkpoint(naming: document, passages: before, in: library, engine: engine)
            engine.documents.removeAll { $0.id == document.id }
            if saveStillRuns {
                engine.ingestionTaskUnwinding = Task { try? await Task.sleep(for: .milliseconds(400)) }
            }
            engine.ingestionItems.append(pausedRow(like: document, in: library))
            engine.discardPausedIngestionQueue()

            await engine.cancelAndPurgeIngestion(for: library)

            let after = try await passages(of: document, in: library, engine: engine)
            XCTAssertEqual(after, 0, "still there when the library went, save still running \(saveStillRuns)")
        }
    }

    /// The page checkpoint of an import that had stored this document's passages. Returns its folder.
    @discardableResult
    private func checkpoint(naming document: Document, passages: Int, in library: UUID, engine: RAGService) throws -> URL {
        let processor = engine.documentProcessor
        let folder = processor.checkpointDirectoryURL(for: processor.computeDocumentFingerprint(at: document.fileURL))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try JSONEncoder().encode(
            StreamingIngestionState(
                documentId: document.id, lastCompletedPage: 3, totalChunks: passages, totalWords: 14, totalChars: 70,
                containerId: library, storedPassages: passages)
        ).write(to: folder.appendingPathComponent(StreamingIngestionState.fileName))
        return folder
    }

    private func pausedRow(like document: Document, in library: UUID) -> IngestionItem {
        IngestionItem(
            url: document.fileURL, containerId: library, documentHash: document.fileHash, stage: .paused, detail: "Paused")
    }

    /// X on the panel in the seconds a deletion can be undone keeps the document's file for the Undo, whether the row is
    /// a rebuild's or an import's. Through 5.9 it took the file, and Undo brought back a document without one.
    func testDismissingThePanelKeepsTheFileOfADocumentUndoCanBringBack() async throws {
        for isRebuild in [true, false] {
            let engine = RAGService()
            let library = try await library(notes: 1, in: engine)
            let document = try XCTUnwrap(engine.documents.first { $0.containerId == library })
            let row =
                isRebuild
                ? rebuildRow(for: document.fileURL, in: library, stage: .paused)
                : pausedRow(like: document, in: library)
            engine.ingestionItems.append(row)
            XCTAssertTrue(engine.hasAppliedLoadedDocuments, "with no documents read, every copy stays")
            let removal = try XCTUnwrap(engine.scheduleRemoval(of: [document], window: .seconds(60)))

            engine.stopAndDismissIngestionQueue()
            try await Task.sleep(for: .seconds(2))

            XCTAssertTrue(engine.undoRemoval(removal))
            XCTAssertTrue(engine.documents.contains { $0.id == document.id })
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: document.fileURL.path), "rebuild row \(isRebuild): the file went")
        }
    }

    // MARK: - A paused rebuild

    func testAPausedRebuildIsNotBusyAndGoesOnAfterContinue() async throws {
        let engine = RAGService()
        let library = try await library(notes: 5, in: engine)
        let rebuild = try await pausedRebuild(of: library, in: engine)

        for _ in 0..<600 where engine.isProcessing { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(engine.isProcessing, "the paused rebuild still counts as busy")
        XCTAssertFalse(rows(of: library, in: engine).filter { $0.stage == .paused }.isEmpty, "the rebuild didn't wait")

        engine.continuePausedIngestionQueue()
        try await rebuild.value

        XCTAssertFalse(engine.modelChangeRebuildContainerIds.contains(library), "the rebuild didn't finish")
        for document in engine.documents where document.containerId == library {
            let count = try await passages(of: document, in: library, engine: engine)
            XCTAssertGreaterThan(count, 0, "\(document.filename) lost its passages")
        }
    }

    func testACancelledDocumentLeavesTheOfferToFinishTheRebuild() async throws {
        let engine = RAGService()
        let library = try await library(notes: 4, in: engine)
        let rebuild = try await pausedRebuild(of: library, in: engine)
        engine.librariesNeedingIndexRebuild.remove(library)

        let waiting = try XCTUnwrap(rows(of: library, in: engine).last { $0.stage == .paused })
        engine.cancelIngestionItem(waiting.id)
        engine.continuePausedIngestionQueue()
        try await rebuild.value

        XCTAssertTrue(engine.librariesNeedingIndexRebuild.contains(library), "nothing offers to finish the rebuild")
        for document in engine.documents where document.containerId == library {
            let count = try await passages(of: document, in: library, engine: engine)
            XCTAssertGreaterThan(count, 0, "\(document.filename) lost its passages")
        }
    }

    // MARK: - The document in hand

    /// The row stands for a rebuild at work, which marks its document the same way.
    private func engineWithADocumentInHand() -> (engine: RAGService, row: IngestionItem) {
        let engine = RAGService()
        let row = rebuildRow(
            for: FileManager.default.temporaryDirectory.appendingPathComponent("In hand.txt"), in: nil, stage: .embedding)
        engine.ingestionItems = [row]
        let id = row.id
        RAGService.rebuildsInHand[id] = RAGService.RebuildInHand()
        addTeardownBlock { @MainActor in
            RAGService.rebuildsInHand[id] = nil
            engine.stopAndDismissIngestionQueue()
        }
        return (engine, row)
    }

    func testPauseSaysTheDocumentInHandFinishesFirst() throws {
        let (engine, row) = engineWithADocumentInHand()

        engine.pauseIngestionQueue()
        XCTAssertEqual(engine.ingestionItems.first?.stage, .embedding, "it goes on, so it isn't paused")
        XCTAssertEqual(engine.ingestionItems.first?.detail, RAGService.finishesDocumentFirstDetail)

        engine.updateIngestionItem(id: row.id, filename: row.filename, stage: .storing, detail: "Storing 3 passages")
        XCTAssertEqual(engine.ingestionItems.first?.stage, .storing)
        XCTAssertEqual(engine.ingestionItems.first?.detail, RAGService.finishesDocumentFirstDetail)

        engine.updateIngestionItem(id: row.id, filename: row.filename, stage: .complete, detail: "Rebuilt")
        XCTAssertEqual(engine.ingestionItems.first?.detail, "Rebuilt")
    }

    func testCancelIsKeptForTheRebuildAndSaysWhenTheDocumentHasToFinish() throws {
        let (engine, row) = engineWithADocumentInHand()

        engine.cancelIngestionItem(row.id)
        XCTAssertTrue(engine.requestedIngestionCancellationIds.contains(row.id), "the rebuild has nothing to read")
        XCTAssertNotEqual(engine.ingestionItems.first?.detail, RAGService.finishesDocumentFirstDetail)

        RAGService.rebuildsInHand[row.id]?.passagesCleared = true
        engine.cancelIngestionItem(row.id)
        XCTAssertEqual(engine.ingestionItems.first?.stage, .embedding)
        XCTAssertEqual(engine.ingestionItems.first?.detail, RAGService.finishesDocumentFirstDetail)
    }
}
