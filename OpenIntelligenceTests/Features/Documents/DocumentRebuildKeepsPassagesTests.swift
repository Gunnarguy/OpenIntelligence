//
//  DocumentRebuildKeepsPassagesTests.swift
//  OpenIntelligenceTests
//
//  A rebuild for a new translation language or passage size keeps each stored passage until its document's turn
//  (2026-12-24). Through 5.9 Library Settings deleted the whole store first: a passage came back from the keyword index
//  without its keywords and the text around it, and a document whose file was gone could come back with none. Does what
//  `ContainerSettingsSheet.startReembedding` does for those two (`ReembedContext.dropVectors`), with a real import on an
//  engine of its own, on a paid plan for the length of the test, like `RebuildKeepsDocumentIdTests`. Not covered: the
//  sheet, and translation itself.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class DocumentRebuildKeepsPassagesTests: XCTestCase {
    private let tierKey = "entitlement.activeTier"
    private var savedTier: Any?

    override func setUp() async throws {
        savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedTier, forKey: tierKey)
    }

    func testPassagesKeepTheirDetailsWhenTheVectorsAreNotCleared() async throws {
        let engine = RAGService()
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        let library = try engine.containerService.createContainer(name: "Rebuild keeps \(UUID().uuidString.prefix(8))")
        let name = "rebuild-keeps-passages-\(UUID().uuidString.prefix(8))"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).txt")
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: url)
            for document in engine.documents where document.containerId == library.id {
                try? await engine.removeDocument(document)
            }
            engine.containerService.deleteContainer(id: library.id)
        }

        // A capitalised name is a keyword without the word-class data a new Simulator lacks.
        try Data("The Quillberry Boiler in the test flat is serviced every March by the building's own engineer.".utf8)
            .write(to: url)
        let result = await engine.ingestDocuments([url], containerId: library.id)
        XCTAssertEqual(result.successCount, 1, "the note was imported")
        let document = try XCTUnwrap(engine.documents.first { $0.filename.hasPrefix(name) })

        func passages() async throws -> [DocumentChunk] {
            let store = try await engine.dbForContainer(library.id)
            return try await store.chunks(forDocument: document.id)
                .filter { !$0.metadata.abstractionLevel.isSummary }
                .sorted { $0.metadata.chunkIndex < $1.metadata.chunkIndex }
        }
        try await engine.waitForOverview(of: document.id, in: library.id)
        let before = try await passages()
        XCTAssertTrue(before.contains { !$0.metadata.keywords.isEmpty }, "nothing here could be lost")

        // With the file gone, what the store holds is all there is to rebuild from.
        try FileManager.default.removeItem(at: document.fileURL)
        for context in [
            ReembedContext(
                containerId: library.id, reason: "translation target", documentCount: 1, changesTranslation: true,
                translationLanguage: "es"),
            ReembedContext(containerId: library.id, reason: "chunking settings", documentCount: 1),
        ] {
            context.dropVectors(in: engine)
        }
        let kept = try await passages()
        XCTAssertEqual(kept.map(\.id), before.map(\.id), "the passages went before the rebuild began")

        try await engine.reembedDocuments(in: library.id, reason: "test")

        let after = try await passages()
        XCTAssertEqual(after.map(\.content), before.map(\.content))
        XCTAssertEqual(after.map(\.parentContent), before.map(\.parentContent))
        XCTAssertEqual(after.map(\.metadata.keywords), before.map(\.metadata.keywords))
    }

    func testOnlyAnotherModelOrVectorSizeClearsTheVectors() {
        let library = UUID()
        XCTAssertTrue(
            ReembedContext(containerId: library, reason: "test", providerChanged: true, documentCount: 1).clearsVectors)
        XCTAssertTrue(
            ReembedContext(containerId: library, reason: "test", dimensionChanged: true, documentCount: 1).clearsVectors)
        XCTAssertFalse(
            ReembedContext(containerId: library, reason: "test", documentCount: 1, changesTranslation: true).clearsVectors)
    }
}
