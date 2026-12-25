//
//  StorageRebuildTests.swift
//  OpenIntelligenceTests
//
//  A library's rebuild against the queue panel's buttons, found wrong on 2026-12-24 in 5.9's code: Pause, Cancel and X
//  changed the rows and the rebuild went on, and a finished rebuild for a new embedding model still made the next one
//  ignore a new passage size. Runs real imports and rebuilds of short notes on an engine of its own, on a paid plan for
//  the length of the test, like `RebuildKeepsDocumentIdTests`.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class StorageRebuildTests: XCTestCase {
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

    /// A library of its own with short notes in it, removed after the test.
    private func library(notes: Int, in engine: RAGService) async throws -> UUID {
        let library = try engine.containerService.createContainer(name: "Rebuild \(UUID().uuidString.prefix(8))")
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
                "rebuild-\(UUID().uuidString.prefix(8))-\(number).txt")
            try Data("Quillberry note \(number): meter \(4100 + number) is read on the first of each month.".utf8).write(to: url)
            urls.append(url)
        }
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        let result = await engine.ingestDocuments(urls, containerId: library.id)
        XCTAssertEqual(result.successCount, notes)
        return library.id
    }

    func testARebuildWaitsWhilePausedAndStopsWithThePanel() async throws {
        let engine = RAGService()
        let library = try await library(notes: 5, in: engine)
        engine.modelChangeRebuildContainerIds.insert(library)

        let rebuild = Task { @MainActor in try await engine.reembedDocuments(in: library, reason: "test") }
        func rows() -> [IngestionItem] {
            engine.ingestionItems.filter { $0.metrics.isRebuild && $0.containerId == library }
        }
        for _ in 0..<2_000 where rows().isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        engine.pauseIngestionQueue()
        XCTAssertFalse(rows().filter { $0.stage == .paused }.isEmpty, "nothing was left to pause")

        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(rows().filter { $0.stage == .paused }.isEmpty, "the rebuild went on while it said Paused")

        engine.stopAndDismissIngestionQueue()
        try await rebuild.value

        XCTAssertTrue(rows().isEmpty)
        XCTAssertTrue(engine.librariesNeedingIndexRebuild.contains(library), "nothing offers to finish the rebuild")
        XCTAssertTrue(engine.modelChangeRebuildContainerIds.contains(library), "the rest still have the old model's vectors")
        let store = try await engine.dbForContainer(library)
        for document in engine.documents where document.containerId == library {
            let passages = try await store.chunkCount(forDocument: document.id)
            XCTAssertGreaterThan(passages, 0, "\(document.filename) lost its passages")
        }
    }

    func testAFinishedModelChangeRebuildIsNotTakenForTheNextOne() async throws {
        let engine = RAGService()
        let library = try await library(notes: 1, in: engine)
        engine.modelChangeRebuildContainerIds.insert(library)

        try await engine.reembedDocuments(in: library, reason: "test")

        XCTAssertFalse(engine.modelChangeRebuildContainerIds.contains(library))
    }
}
