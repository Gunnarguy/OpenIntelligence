//
//  Night591UnreadableIndexTests.swift
//  OpenIntelligenceTests
//
//  A library whose search index can't be read, and not only for a moment. Deleting a document still deletes it, and its
//  passages go once the index can be read. The rebuild banner appears after a second failed read, and the person's own
//  Rebuild moves the files aside and works from the keyword index. An unfinished import of such a library stays in the
//  queue. The import runs in one engine and everything else in a second one, which opens the files for the first time,
//  as the app does at launch. Files that open and are damaged count as unreadable too. A rebuild of a document takes
//  nothing away until what replaces it is ready. Not covered: iCloud, and a file that turns unreadable on a real device.
//

import CoreText
import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591UnreadableIndexTests: XCTestCase {
    private let tierKey = "entitlement.activeTier"
    private var savedTier: Any?
    private var library: UUID!
    private var engine: RAGService!

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            keepTheAppsSavedImportQueue()
            savedTier = UserDefaults.standard.object(forKey: tierKey)
            UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        #endif
    }

    override func tearDown() async throws {
        #if !os(macOS)
            RAGService.secondReadPause = .seconds(60)
            if let engine, let library {
                setReadable(true)
                engine.suppressSelfHealing(for: [library])
                engine.ingestionItems = []
                for document in engine.documents where document.containerId == library {
                    try? await engine.removeDocument(document)
                }
                VectorStoreRouter.removeFilesSetAside(for: library)
                RAGService.passagesOwedRemoval[library] = nil
                engine.librariesNeedingIndexRebuild.remove(library)
                engine.containerService.deleteContainer(id: library)
                engine.clearSelfHealingSuppression(for: library)
            }
            engine = nil
            UserDefaults.standard.set(savedTier, forKey: tierKey)
        #endif
    }

    private var files: [URL] {
        BNNSVectorDatabase.binaryFileURLs(from: AppSupportPaths.vectorsFileURL(containerId: library))
    }

    private func setReadable(_ readable: Bool) {
        for file in files where FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.setAttributes([.posixPermissions: readable ? 0o644 : 0o000], ofItemAtPath: file.path)
        }
    }

    /// Imports short notes into a library of its own, makes its files unreadable, and opens a second engine on them.
    @discardableResult
    private func openLibraryWithAnUnreadableIndex(
        notes: Int, parts: Int = 1, breaking: ((RAGService) async throws -> Void)? = nil
    ) async throws -> [Document] {
        let first = RAGService()
        library = try first.containerService.createContainer(name: "Unreadable \(UUID().uuidString.prefix(8))").id
        let urls = try (0..<notes).map { number in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "unreadable-\(UUID().uuidString.prefix(8))-\(number).txt")
            let text = (0..<parts).map { part in
                (["Quillberry note \(number), part \(part): meter \(4100 + number) is read on the first of each month."]
                    + (0..<(parts > 1 ? 30 : 0)).map { "Reading \(part * 100 + $0) was taken by hand and written in the log." })
                    .joined(separator: " ")
            }
            try Data(text.joined(separator: "\n\n").utf8).write(to: url)
            return url
        }
        let imported = await first.ingestDocuments(urls, containerId: library)
        XCTAssertEqual(imported.successCount, notes)
        // The overview an import leaves for later is saved with the index, and that made the files readable again.
        for document in first.documentsForContainer(library) { RAGService.dropDeferredEnrichment(of: document.id) }
        for _ in 0..<1_800 where deferredEnrichmentIsRunning { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(deferredEnrichmentIsRunning, "an overview is still being written")
        try await first.dbForContainer(library).persist()
        if let breaking { try await breaking(first) } else { setReadable(false) }

        engine = RAGService()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        let documents = engine.documentsForContainer(library)
        XCTAssertEqual(documents.count, notes)
        do {
            _ = try await engine.dbForContainer(library).count()
            XCTFail("the files could be read, so this tests nothing")
        } catch VectorDatabaseError.filesUnreadable {}
        return documents
    }

    private func passages(of document: Document) async throws -> Int {
        try await engine.dbForContainer(library).chunkCount(forDocument: document.id)
    }

    /// Without the overview, which is stored a moment after the import is done.
    private func passagesOfItsText(_ document: Document) async throws -> Set<UUID> {
        let all = try await engine.dbForContainer(library).allChunks()
        return Set(all.filter { $0.documentId == document.id && $0.metadata.chunkIndex >= 0 }.map(\.id))
    }

    /// Cuts the vectors file short, so its size no longer fits the list of passages.
    private func damageTheFiles() throws {
        let vectors = try XCTUnwrap(files.first { $0.lastPathComponent.hasSuffix("_vectors.bin") })
        let whole = try Data(contentsOf: vectors)
        try whole.prefix(whole.count / 2).write(to: vectors)
    }

    // MARK: - Deleting

    /// Through 5.9 a damaged store loaded empty, so the deletion found nothing to remove and its text stayed on the device.
    func testADeletionFromADamagedIndexIsRemembered() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 2) { _ in try self.damageTheFiles() }
        try XCTSkipUnless(
            engine.documentProcessor.unfinishedImportDocumentIds().isEmpty, "an unfinished import elsewhere keeps the files")

        try await engine.removeDocument(documents[0])
        XCTAssertEqual(RAGService.passagesOwedRemoval[library], [documents[0].id])

        try await engine.removeDocument(documents[1])
        XCTAssertEqual(files.filter { FileManager.default.fileExists(atPath: $0.path) }, [], "no document is left, and its files are")
        XCTAssertNil(RAGService.passagesOwedRemoval[library])
    }

    func testADocumentIsDeletedAndItsPassagesGoWhenTheIndexCanBeRead() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 2)
        let deleted = documents[0]
        let textBefore = await SQLiteFullTextService.shared.retrieve(for: deleted.id)
        XCTAssertNotNil(textBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: deleted.fileURL.path))

        try await engine.removeDocument(deleted)

        XCTAssertEqual(engine.documentsForContainer(library).map(\.id), [documents[1].id])
        let text = await SQLiteFullTextService.shared.retrieve(for: deleted.id)
        XCTAssertNil(text, "its text is still on the device")
        let rows = await SQLiteFullTextService.shared.retrieveChunks(for: deleted.id)
        XCTAssertTrue(rows.isEmpty, "its keyword rows are still on the device")
        XCTAssertFalse(FileManager.default.fileExists(atPath: deleted.fileURL.path), "its file is still on the device")
        XCTAssertEqual(RAGService.passagesOwedRemoval[library], [deleted.id])

        await engine.evaluateSemanticIndexHealth(for: library)
        XCTAssertEqual(RAGService.passagesOwedRemoval[library], [deleted.id], "forgotten while the files can't be read")

        setReadable(true)
        await engine.evaluateSemanticIndexHealth(for: library)
        XCTAssertNil(RAGService.passagesOwedRemoval[library])
        let left = try await passages(of: deleted)
        XCTAssertEqual(left, 0)
        let kept = try await passages(of: documents[1])
        XCTAssertGreaterThan(kept, 0, "the other document lost its passages")
    }

    /// Nothing else is in the files then, so they need not be read to be removed.
    func testTheLastDocumentOfALibraryTakesItsUnreadableFilesWithIt() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 1)
        try XCTSkipUnless(
            engine.documentProcessor.unfinishedImportDocumentIds().isEmpty, "an unfinished import elsewhere keeps the files")

        try await engine.removeDocument(documents[0])

        XCTAssertEqual(files.filter { FileManager.default.fileExists(atPath: $0.path) }, [])
        XCTAssertNil(RAGService.passagesOwedRemoval[library])
    }

    // MARK: - Rebuilding

    func testTheBannerComesAfterASecondFailedReadAndNothingIsRebuiltByItself() async throws {
        RAGService.secondReadPause = .seconds(3)
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 1)

        await engine.evaluateSemanticIndexHealth(for: library)
        await engine.evaluateSemanticIndexHealth(for: library)
        XCTAssertFalse(engine.librariesNeedingIndexRebuild.contains(library), "two reads in one moment are one failure")

        for _ in 0..<100 where !engine.librariesNeedingIndexRebuild.contains(library) {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(engine.librariesNeedingIndexRebuild.contains(library), "nothing offers a rebuild")
        XCTAssertFalse(engine.pendingSelfHealingContainerIds.contains(library))
        XCTAssertFalse(engine.ingestionItems.contains { $0.metrics.isRebuild && $0.containerId == library })
        XCTAssertFalse(VectorStoreRouter.hasFilesSetAside(for: library))

        setReadable(true)
        await engine.evaluateSemanticIndexHealth(for: library)
        XCTAssertFalse(engine.librariesNeedingIndexRebuild.contains(library), "the banner stayed")
        let kept = try await passages(of: documents[0])
        XCTAssertGreaterThan(kept, 0)
    }

    /// The person's own rebuild, to its end. Gives how many passages each document has then.
    private func rebuild(_ documents: [Document]) async throws -> [Int] {
        engine.rebuildSemanticIndex(for: library)
        var counts: [Int] = []
        for _ in 0..<600 {
            counts = []
            for document in documents { counts.append((try? await passages(of: document)) ?? 0) }
            if counts.allSatisfy({ $0 > 0 }), !engine.isProcessing { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return counts
    }

    /// Takes the keyword rows of a document away from the third on, as when an import could not write them.
    private func dropKeywordRows(of document: UUID) async -> Int {
        await SQLiteFullTextService.shared.execute(
            sql: "DELETE FROM chunks WHERE document_id = '\(document.uuidString)' AND chunk_index >= 2")
        return await SQLiteFullTextService.shared.retrieveChunks(for: document).filter { $0.chunkIndex >= 0 }.count
    }

    /// Through 5.9 the document had the two passages from then on, and the row said "Vectors rebuilt".
    func testARebuildReadsTheFileAgainWhenKeywordRowsAreMissing() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 1, parts: 8)
        try XCTSkipUnless(documents[0].totalChunks > 2, "the note is too short for this test")
        let rows = await dropKeywordRows(of: documents[0].id)
        XCTAssertEqual(rows, 2)

        let counts = try await rebuild(documents)
        XCTAssertGreaterThanOrEqual(counts[0], documents[0].totalChunks)
        let keywordRows = await SQLiteFullTextService.shared.retrieveChunks(for: documents[0].id)
        XCTAssertGreaterThanOrEqual(keywordRows.count, documents[0].totalChunks)
    }

    /// With the file gone too, the document keeps the two, its row says so, and the old files stay.
    func testARebuildWithoutTheFileSaysThatPassagesAreMissing() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 1, parts: 8)
        try XCTSkipUnless(documents[0].totalChunks > 2, "the note is too short for this test")
        _ = await dropKeywordRows(of: documents[0].id)
        let away = documents[0].fileURL.appendingPathExtension("away")
        try FileManager.default.moveItem(at: documents[0].fileURL, to: away)
        defer { try? FileManager.default.moveItem(at: away, to: documents[0].fileURL) }

        let counts = try await rebuild(documents)
        XCTAssertGreaterThan(counts[0], 0)
        XCTAssertLessThan(counts[0], documents[0].totalChunks)
        let details = engine.ingestionItems.filter { $0.containerId == library }.map(\.detail)
        XCTAssertTrue(details.contains { $0.hasPrefix("Rebuilt with 2 of \(documents[0].totalChunks) passages") }, "\(details)")
        await engine.evaluateSemanticIndexHealth(for: library)
        XCTAssertTrue(VectorStoreRouter.hasFilesSetAside(for: library), "the only copy of the missing passages is gone")
    }

    // MARK: - What a rebuild leaves when it can't finish

    /// Opens an engine and imports one note of this many parts into a library of its own.
    private func openLibraryWithANote(parts: Int) async throws -> Document {
        engine = RAGService()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        library = try engine.containerService.createContainer(name: "Rebuild \(UUID().uuidString.prefix(8))").id
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rebuild-\(UUID().uuidString.prefix(8)).txt")
        let text = (0..<parts).map { part in
            "Quillberry meter \(part).\n" + (0..<30).map { "Reading \(part * 100 + $0) was taken by hand and written in the log." }.joined(separator: " ")
        }
        try Data(text.joined(separator: "\n\n").utf8).write(to: url)
        let imported = await engine.ingestDocuments([url], containerId: library)
        XCTAssertEqual(imported.successCount, 1)
        return try XCTUnwrap(engine.documentsForContainer(library).first)
    }

    private func setReadable(_ readable: Bool, _ file: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: readable ? 0o644 : 0o000], ofItemAtPath: file.path)
    }

    /// The text, the pages and the keyword rows were deleted before the file was read. The rows that were put back had no
    /// vectors and were tried again at each launch, and an app closed in between had nothing left of the document.
    func testAFileThatCannotBeReadTakesNothingAwayAndIsReadOnceItCanBe() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 1, parts: 8)
        let document = documents[0]
        try XCTSkipUnless(document.totalChunks > 2, "the note is too short for this test")
        let text = await SQLiteFullTextService.shared.retrieve(for: document.id)
        _ = await dropKeywordRows(of: document.id)
        setReadable(false, document.fileURL)
        defer { setReadable(true, document.fileURL) }

        let counts = try await rebuild(documents)

        XCTAssertGreaterThanOrEqual(counts[0], 2, "the passages there are have no vectors")
        XCTAssertLessThan(counts[0], document.totalChunks)
        let kept = await SQLiteFullTextService.shared.retrieve(for: document.id)
        XCTAssertEqual(kept, text)
        let details = engine.ingestionItems.filter { $0.containerId == library }.map(\.detail)
        XCTAssertTrue(
            details.contains("Rebuilt with 2 of \(document.totalChunks) passages (source file couldn't be read)"), "\(details)")

        // The file is back. Its two passages were taken for the whole document from then on.
        setReadable(true, document.fileURL)
        engine.rebuildSemanticIndex(for: library)
        var passagesNow = 0
        for _ in 0..<600 where passagesNow < document.totalChunks {
            try await Task.sleep(for: .milliseconds(100))
            passagesNow = (try? await passages(of: document)) ?? 0
        }
        XCTAssertGreaterThanOrEqual(passagesNow, document.totalChunks)
    }

    /// Each page's text as a PDF of its own size, which the import reads in batches when it is told to.
    private func pdf(pages: Int) throws -> URL {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data as CFMutableData)), mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        for page in 1...pages {
            context.beginPDFPage(nil)
            let words = NSAttributedString(
                string: "Page \(page) of the orchard report says how many trees stand in field \(page * 7) and who counts them.",
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            CTFrameDraw(
                CTFramesetterCreateFrame(
                    CTFramesetterCreateWithAttributedString(words), CFRange(),
                    CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil), context)
            context.endPDFPage()
        }
        context.closePDF()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("orchard-\(UUID().uuidString.prefix(8)).pdf")
        try (data as Data).write(to: url)
        return url
    }

    /// Stopped after some batches, the document had those and had lost the larger set it had before.
    func testALargePDFsRebuildCutShortLeavesTheDocumentAsItWas() async throws {
        let document = try await openLibraryWithANote(parts: 4)
        let text = await SQLiteFullTextService.shared.retrieve(for: document.id)
        let before = try await passagesOfItsText(document)
        XCTAssertGreaterThan(before.count, 1)
        let url = try pdf(pages: 45)
        defer { try? FileManager.default.removeItem(at: url) }
        let container = try XCTUnwrap(engine.containerService.containers.first { $0.id == library })
        let engine = try XCTUnwrap(engine)
        let row = IngestionItem(url: url, containerId: library, stage: .extracting)
        engine.ingestionItems.append(row)
        func rebuildFromThePDF() async throws {
            try await engine.importLargePDFStreamed(
                at: url, trackingId: row.id, filename: url.lastPathComponent, activeContainerId: container.id,
                chunkOverride: nil, providerId: container.embeddingProviderId, embeddingDim: container.embeddingDim,
                containerEmbeddingService: EmbeddingService.forProvider(
                    id: container.embeddingProviderId, targetDimension: container.embeddingDim, allowFallback: true),
                documentId: document.id)
        }

        let cutShort = Task { try await rebuildFromThePDF() }
        for _ in 0..<12_000 {
            if engine.ingestionItems.first(where: { $0.id == row.id })?.detail.hasPrefix("Batch 3") ?? true { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        cutShort.cancel()
        if case .success = await cutShort.result { throw XCTSkip("it ended before it could be stopped") }
        let after = try await passagesOfItsText(document)
        XCTAssertEqual(after, before)
        let kept = await SQLiteFullTextService.shared.retrieve(for: document.id)
        XCTAssertEqual(kept, text)

        try await rebuildFromThePDF()
        let rows = await SQLiteFullTextService.shared.retrieveChunks(for: document.id).filter { $0.chunkIndex >= 0 }
        let replaced = try await passages(of: document)
        XCTAssertEqual(rows.count, replaced)
        XCTAssertEqual(Set(rows.map(\.chunkIndex)).count, rows.count)
        let whole = await SQLiteFullTextService.shared.retrieve(for: document.id) ?? ""
        XCTAssertTrue(whole.contains("Page 1 of the orchard") && whole.contains("Page 45 of the orchard"), whole)
        XCTAssertFalse(whole.contains("Quillberry"), "the text it replaces is still there")
    }

    /// The files hold every passage's text, and a new vector size deleted them.
    func testANewVectorSizeSetsTheFilesAsideUntilTheRebuildIsDone() async throws {
        let document = try await openLibraryWithANote(parts: 8)
        engine.invalidateVectorStore(for: library)

        XCTAssertTrue(VectorStoreRouter.hasFilesSetAside(for: library), "the files are gone")
        let left = try await passages(of: document)
        XCTAssertEqual(left, 0)
        await engine.removeOwedPassages(in: library)
        XCTAssertTrue(VectorStoreRouter.hasFilesSetAside(for: library), "gone before the document is back")

        try XCTSkipUnless(
            engine.documentProcessor.unfinishedImportDocumentIds().isEmpty, "an unfinished import elsewhere keeps the files")
        let counts = try await rebuild([document])
        XCTAssertGreaterThanOrEqual(counts[0], document.totalChunks)
        for _ in 0..<100 where VectorStoreRouter.hasFilesSetAside(for: library) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(VectorStoreRouter.hasFilesSetAside(for: library), "they stay for good")
    }

    /// The passages were all there and the end of the text was not, and the pages before the position are not read again.
    func testALargePDFWhoseTextLostItsEndStartsFromItsFirstPage() async throws {
        _ = try await openLibraryWithANote(parts: 1)
        let container = try XCTUnwrap(engine.containerService.containers.first { $0.id == library })
        let store = try await engine.dbForContainer(container.id)
        let unfinished = UUID()
        await SQLiteFullTextService.shared.store(text: "Page one.", for: unfinished, containerId: container.id)
        try await store.storeBatch(chunks: [
            DocumentChunk(
                documentId: unfinished, content: "Page one.",
                embedding: (0..<container.embeddingDim).map { $0 == 0 ? 1 : 0 }, metadata: ChunkMetadata(chunkIndex: 0))
        ])
        func goesOn(after bytes: Int) async throws -> Bool {
            try await engine.isStillStored(
                StreamingIngestionState(
                    documentId: unfinished, lastCompletedPage: 14, totalChunks: 1, totalWords: 2, totalChars: 9,
                    containerId: container.id, storedPassages: 1, storedTextBytes: bytes),
                in: container.id, filename: "long.pdf")
        }

        let whole = try await goesOn(after: 9)
        XCTAssertTrue(whole)
        let short = try await goesOn(after: 40)
        XCTAssertFalse(short)
        let left = try await store.chunkCount(forDocument: unfinished)
        XCTAssertEqual(left, 0)
        let text = await SQLiteFullTextService.shared.retrieve(for: unfinished)
        XCTAssertNil(text)
    }

    /// There is nothing to rebuild from and nobody to ask, and an import has to work.
    func testAnEmptyLibraryWithDamagedFilesShowsNoBannerAndTakesAnImport() async throws {
        RAGService.secondReadPause = .seconds(1)
        try await openLibraryWithAnUnreadableIndex(notes: 1) { _ in try self.damageTheFiles() }
        try XCTSkipUnless(
            engine.documentProcessor.unfinishedImportDocumentIds().isEmpty, "an unfinished import elsewhere keeps the files")
        let listed = engine.documents
        engine.documents.removeAll { $0.containerId == library }
        defer { engine.documents = listed + engine.documents.filter { new in !listed.contains { $0.id == new.id } } }

        for _ in 0..<3 {
            await engine.evaluateSemanticIndexHealth(for: library)
            XCTAssertFalse(engine.librariesNeedingIndexRebuild.contains(library), "a banner over an empty library")
            try await Task.sleep(for: .milliseconds(1_200))
        }

        let count = try await engine.dbForContainer(library).count()
        XCTAssertEqual(count, 0, "an import into this library would fail")
        XCTAssertTrue(
            !VectorStoreRouter.hasFilesSetAside(for: library) || RAGService.passagesOwedRemoval[library] == [library],
            "nothing takes the files set aside away")
    }

    func testThePersonsRebuildMovesTheFilesAsideAndBringsEveryDocumentBack() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 2)
        try XCTSkipUnless(
            engine.documentProcessor.unfinishedImportDocumentIds().isEmpty, "an unfinished import elsewhere keeps the files")

        let counts = try await rebuild(documents)
        XCTAssertTrue(counts.allSatisfy { $0 > 0 }, "passages after the rebuild: \(counts)")
        XCTAssertTrue(VectorStoreRouter.hasFilesSetAside(for: library), "the old files are gone")

        // The old files hold every document's text, the deleted one's too.
        try await engine.removeDocument(documents[0])
        XCTAssertFalse(VectorStoreRouter.hasFilesSetAside(for: library), "the deleted document is still in the old files")
        let kept = try await passages(of: documents[1])
        XCTAssertGreaterThan(kept, 0)
    }

    /// The next read may work, so a rebuild the app starts leaves the files where they are.
    func testARebuildTheAppStartsLeavesTheFiles() async throws {
        let documents = try await openLibraryWithAnUnreadableIndex(notes: 1)

        try? await engine.reembedDocuments(in: library, reason: "Self-healing: empty vector store")

        XCTAssertFalse(VectorStoreRouter.hasFilesSetAside(for: library))
        setReadable(true)
        let kept = try await passages(of: documents[0])
        XCTAssertGreaterThan(kept, 0)
    }

    // MARK: - The import queue

    /// Listed with no passages counted, so only the index could say whether its import finished.
    func testAnUnfinishedImportStaysInTheQueuePaused() async throws {
        try await openLibraryWithAnUnreadableIndex(notes: 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("unfinished-\(UUID().uuidString).txt")
        try Data("Quillberry lease, page one.".utf8).write(to: url)
        let hash = "hash-\(UUID().uuidString)"
        engine.documents.append(
            Document(
                filename: url.lastPathComponent, fileURL: url, fileHash: hash, contentType: .text, totalChunks: 0,
                containerId: library))
        let item = IngestionItem(url: url, containerId: library, documentHash: hash, stage: .embedding)
        let state = RAGService.PersistedIngestionQueueState(
            items: [item], contexts: [RAGService.PersistedIngestionContext(id: item.id, context: .userInitiated)],
            tombstones: [], updatedAt: Date())
        try JSONEncoder().encode(state).write(to: AppSupportPaths.ingestionQueueURL(), options: .atomic)
        engine.ingestionItems = []

        await engine.restorePersistedIngestionQueueIfNeeded()

        XCTAssertEqual(engine.ingestionItems.first { $0.id == item.id }?.stage, .paused, "the import was dropped")
    }
}
