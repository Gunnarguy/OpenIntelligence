//
//  Night591OneRebuildTests.swift
//  OpenIntelligenceTests
//
//  A library is rebuilt once at a time (5.9.1). Through 5.9 a health check that found an empty index and no record of its
//  embedding model started two rebuilds of the library, which ran together (found 2026-12-25). This file uses nothing
//  5.9 didn't have, so it can be run on that code. `Night591RebuildRecordTests` covers how it is kept to one.
//  Not covered: a Mac, where the suite runs in the person's own container.
//

import Combine
import XCTest

@testable import OpenIntelligence

/// The rebuilds of a library of one document, by its rows in the queue.
@MainActor
final class Night591SeenRebuilds {
    private(set) var ids: [UUID] = []
    private(set) var ranTogether = false
    private var watching: AnyCancellable?

    init(of library: UUID, in engine: RAGService) {
        watching = engine.$ingestionItems.sink { [weak self] items in
            guard let self else { return }
            let rows = items.filter { $0.metrics.isRebuild && $0.containerId == library }
            for row in rows where !self.ids.contains(row.id) { self.ids.append(row.id) }
            if rows.filter({ !$0.stage.isTerminal }).count > 1 { self.ranTogether = true }
        }
    }
}

extension XCTestCase {
    /// Skips on a Mac, holds a paid plan, and gives an engine that has read its documents.
    @MainActor
    func night591RebuildEngine() async throws -> RAGService {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            keepTheAppsSavedImportQueue()
            let tierKey = "entitlement.activeTier"
            let tier = UserDefaults.standard.object(forKey: tierKey)
            UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
            addTeardownBlock { UserDefaults.standard.set(tier, forKey: tierKey) }
            let engine = RAGService()
            for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
            UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
            return engine
        #endif
    }

    /// A library that lists documents whose files are here and has no passages, removed after the test.
    @MainActor
    func night591LibraryWithoutItsIndex(documents count: Int = 1, in engine: RAGService) throws -> UUID {
        let library = try engine.containerService.createContainer(name: "One rebuild \(UUID().uuidString.prefix(8))").id
        addTeardownBlock { @MainActor in
            for document in engine.documents where document.containerId == library {
                try? await engine.removeDocument(document)
            }
            engine.ingestionItems.removeAll { $0.containerId == library }
            engine.librariesNeedingIndexRebuild.remove(library)
            engine.containerService.deleteContainer(id: library)
            engine.clearSelfHealingSuppression(for: library)
            var recorded = UserDefaults.standard.dictionary(forKey: EmbeddingModelRecord.defaultsKey) ?? [:]
            recorded[library.uuidString] = nil
            UserDefaults.standard.set(recorded, forKey: EmbeddingModelRecord.defaultsKey)
        }
        for number in 0..<count {
            let name = "one-rebuild-\(UUID().uuidString.prefix(8))-\(number).txt"
            let file = AppSupportPaths.importedDocumentsDirectoryURL().appendingPathComponent(name)
            try Data("Quillberry note \(number): meter \(4100 + number) is read on the first of each month.".utf8)
                .write(to: file)
            engine.listImportedDocument(
                Document(
                    filename: name, fileURL: file, storageRelativePath: "ImportedDocuments/\(name)", contentType: .text,
                    totalChunks: 1, containerId: library))
        }
        return library
    }

    /// Waits until this engine has no rebuild running or waiting.
    @MainActor
    func night591RebuildsEnd(in engine: RAGService) async throws {
        for _ in 0..<600
        where engine.pendingReembedTask != nil || engine.selfHealingRebuildTask != nil || engine.isProcessing {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(engine.pendingReembedTask, "a rebuild didn't end in a minute")
        XCTAssertNil(engine.selfHealingRebuildTask, "a rebuild didn't end in a minute")
    }
}

@MainActor
final class Night591OneRebuildTests: XCTestCase {
    func testALibraryWithoutItsIndexIsRebuiltOnce() async throws {
        let engine = try await night591RebuildEngine()
        let library = try night591LibraryWithoutItsIndex(in: engine)
        let document = try XCTUnwrap(engine.documentsForContainer(library).first)
        XCTAssertNil(EmbeddingModelRecord.recorded(for: library))
        let rebuilds = Night591SeenRebuilds(of: library, in: engine)

        await engine.evaluateSemanticIndexHealth(for: library)
        try await night591RebuildsEnd(in: engine)

        XCTAssertEqual(rebuilds.ids.count, 1)
        let passages = try await engine.dbForContainer(library).chunkCount(forDocument: document.id)
        XCTAssertGreaterThan(passages, 0, "the document wasn't rebuilt")
        XCTAssertFalse(engine.librariesNeedingIndexRebuild.contains(library), "it still asks for a rebuild")
    }

    /// The person's Rebuild during another one runs after it. Through 5.9 it did nothing once that one had rows, and ran
    /// beside it before then.
    func testThePersonsRebuildRunsAfterTheOneUnderWay() async throws {
        let engine = try await night591RebuildEngine()
        for hasRows in [false, true] {
            let library = try night591LibraryWithoutItsIndex(in: engine)
            EmbeddingModelRecord.record(EmbeddingService.sharedCoreMLProvider.modelRevision, for: library)
            let rebuilds = Night591SeenRebuilds(of: library, in: engine)

            engine.enqueuePendingReembed(containerId: library)
            for _ in 0..<5_000 where hasRows && rebuilds.ids.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
            engine.rebuildSemanticIndex(for: library)

            XCTAssertEqual(engine.librariesWaitingForRebuild, [library], "it isn't shown as waiting, rows: \(hasRows)")
            try await night591RebuildsEnd(in: engine)
            XCTAssertEqual(rebuilds.ids.count, 2, "rows: \(hasRows)")
            XCTAssertFalse(rebuilds.ranTogether, "both ran at once, rows: \(hasRows)")
        }
    }
}
