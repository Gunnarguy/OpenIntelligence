//
//  ImportAndIndexSafetyTests.swift
//  OpenIntelligenceTests
//
//  What a stopped large PDF does when it is imported again, and what rebuilding the keyword index leaves alone. Both lost
//  text in 5.9's code (found 2026-12-24). Runs on an engine of its own in the app the suite runs in, with documents it
//  makes and removes. Not covered: a real PDF over 10 MB stopped part-way, which is by hand.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class ImportAndIndexSafetyTests: XCTestCase {
    private var engine: RAGService!
    private var library: KnowledgeContainer!
    private var made: [UUID] = []
    private var checkpoint: URL?

    override func setUp() async throws {
        engine = RAGService()
        for _ in 0..<100 where !engine.hasAppliedLoadedDocuments {
            try await Task.sleep(for: .milliseconds(100))
        }
        library = try XCTUnwrap(engine.containerService.containers.first)
        // With no list read, the rebuild below would remove the text of every other document in this library.
        guard engine.hasAppliedLoadedDocuments else {
            throw XCTSkip("The document list wasn't read in 10 seconds")
        }
    }

    override func tearDown() async throws {
        let store = try await engine.dbForContainer(library.id)
        for id in made {
            try? await store.deleteChunks(forDocument: id)
            await SQLiteFullTextService.shared.delete(for: id)
            await SQLiteFullTextService.shared.deleteChunks(for: id)
        }
        if let checkpoint { try? FileManager.default.removeItem(at: checkpoint) }
        engine = nil
    }

    private func document() -> UUID {
        let id = UUID()
        made.append(id)
        return id
    }

    private func passages(_ texts: [String], of document: UUID, from first: Int = 0) -> [DocumentChunk] {
        texts.enumerated().map { index, text in
            var vector = [Float](repeating: 0, count: library.embeddingDim)
            vector[(first + index + 1) % library.embeddingDim] = 1
            return DocumentChunk(
                documentId: document, content: text, embedding: vector,
                metadata: ChunkMetadata(chunkIndex: first + index, pageNumber: 1))
        }
    }

    // MARK: - A large PDF stopped part-way

    private func position(of document: UUID, in library: UUID?, stored: Int?) -> StreamingIngestionState {
        StreamingIngestionState(
            documentId: document, lastCompletedPage: 14, totalChunks: 3, totalWords: 30, totalChars: 300,
            containerId: library, storedPassages: stored)
    }

    func testAnImportGoesOnOnlyWhileItsPagesAreStored() async throws {
        let store = try await engine.dbForContainer(library.id)
        let pdf = document()
        try await store.storeBatch(chunks: passages(["One.", "Two.", "Three."], of: pdf))

        let goesOn = try await engine.isStillStored(
            position(of: pdf, in: library.id, stored: 3), in: library.id, filename: "long.pdf")
        XCTAssertTrue(goesOn)
        // A position saved by 5.9 has no count: any stored passage is enough.
        let older = try await engine.isStillStored(position(of: pdf, in: nil, stored: nil), in: library.id, filename: "long.pdf")
        XCTAssertTrue(older)
        var left = try await store.chunkCount(forDocument: pdf)
        XCTAssertEqual(left, 3)

        // One passage short: what is left goes too, and the file starts from its first page.
        let short = try await engine.isStillStored(
            position(of: pdf, in: library.id, stored: 4), in: library.id, filename: "long.pdf")
        XCTAssertFalse(short)
        left = try await store.chunkCount(forDocument: pdf)
        XCTAssertEqual(left, 0)

        let nothing = try await engine.isStillStored(position(of: pdf, in: nil, stored: nil), in: library.id, filename: "long.pdf")
        XCTAssertFalse(nothing, "a 5.9 position whose pages are gone")
    }

    func testAFileOpenedInAnotherLibraryStartsFromItsFirstPage() async throws {
        let goesOn = try await engine.isStillStored(
            position(of: document(), in: UUID(), stored: 0), in: library.id, filename: "long.pdf")
        XCTAssertFalse(goesOn)
    }

    // MARK: - Rebuilding the keyword index

    func testARebuildKeepsTheTextThePagesTheTablesAndAnUnfinishedImport() async throws {
        let index = SQLiteFullTextService.shared
        let store = try await engine.dbForContainer(library.id)
        let listed = Document(
            filename: "rebuild-\(UUID().uuidString.prefix(8)).txt", fileURL: URL(fileURLWithPath: "/tmp/rebuild.txt"),
            contentType: .text, containerId: library.id)
        made.append(listed.id)
        let original = "The quillberry table follows. Dose is 5 mg."
        try await store.storeBatch(chunks: passages(["The quillberry table follows.", "table follows. Dose is 5 mg."], of: listed.id))
        await index.store(text: original, for: listed.id, containerId: library.id)
        await index.storePages(pages: [(pageNumber: 1, content: original)], for: listed.id, containerId: library.id)
        let table = SQLiteFullTextService.StructuredChunkMetadata(
            chunkType: "table", tableTitle: "Doses", headers: ["Drug", "Dose"], rows: [["Quillberry", "5 mg"], ["Larkroot", "7 mg"]],
            searchText: "Quillberry 5 mg Larkroot 7 mg", extractionQuality: 0.9, extractionSource: "test", lowQualityRowIndices: [1])
        await index.storeChunks(
            documentId: listed.id, containerId: library.id,
            chunks: [
                (
                    chunkIndex: 1, pageNumber: 1, sectionTitle: nil, sectionPath: nil, structureType: nil, chunkType: "table",
                    tableTitle: "Doses", content: "table follows. Dose is 5 mg.", structuredMetadata: table
                )
            ])

        // A large import that stopped part-way, and text no document or import owns.
        let unfinished = document()
        let leftOver = document()
        for id in [unfinished, leftOver] {
            await index.store(text: "Text of \(id.uuidString)", for: id, containerId: library.id)
            try await store.storeBatch(chunks: passages(["Text of \(id.uuidString)"], of: id))
        }
        let folder = engine.documentProcessor.checkpointDirectoryURL(for: "ImportAndIndexSafetyTests-\(UUID().uuidString)")
        checkpoint = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(position(of: unfinished, in: library.id, stored: 1))
            .write(to: folder.appendingPathComponent(StreamingIngestionState.fileName))

        let rebuilt = await engine.rebuildLocalSearchIndexesFromCanonicalState(documents: [listed])
        XCTAssertTrue(rebuilt)

        let text = await index.retrieve(for: listed.id)
        XCTAssertEqual(text, original, "not the passages joined, which hold the overlap twice")
        let pages = await index.retrieveAllPages(for: listed.id)
        XCTAssertEqual(pages.map(\.content), [original])
        let tables = await index.structuredMetadata(for: listed.id)
        XCTAssertEqual(tables[1]?.rows, table.rows)
        XCTAssertEqual(tables[1]?.headers, table.headers)
        XCTAssertEqual(tables[1]?.lowQualityRowIndices, [1])

        let keptText = await index.retrieve(for: unfinished)
        XCTAssertNotNil(keptText)
        let keptPassages = try await store.chunkCount(forDocument: unfinished)
        XCTAssertEqual(keptPassages, 1)
        let leftText = await index.retrieve(for: leftOver)
        XCTAssertNil(leftText)
        let leftPassages = try await store.chunkCount(forDocument: leftOver)
        XCTAssertEqual(leftPassages, 0)
    }

    func testNoRebuildRunsWhileAnImportDoes() async throws {
        let item = IngestionItem(
            url: URL(fileURLWithPath: "/tmp/importing.txt"), containerId: library.id, stage: .embedding, detail: "Embedding")
        engine.ingestionItems = [item]
        defer { engine.ingestionItems = [] }
        let rebuilt = await engine.rebuildLocalSearchIndexesFromCanonicalState(documents: [])
        XCTAssertFalse(rebuilt)
    }

    // MARK: - An engine made for one action

    func testAnActionsEngineLeavesTheAppsImportsAlone() async throws {
        try XCTSkipIf(RAGService.activePresentedInstance == nil, "the app's engine is not running")
        let bridge = IngestionRuntimeBridge.shared
        let handler = bridge.configureContinuedIngestionHandler
        defer { bridge.configureContinuedIngestionHandler = handler }
        var registered = 0
        bridge.configureContinuedIngestionHandler = { _, _ in registered += 1 }
        let second = RAGService()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(registered, 0)
        XCTAssertFalse(second.isTheAppsEngine)
    }
}
