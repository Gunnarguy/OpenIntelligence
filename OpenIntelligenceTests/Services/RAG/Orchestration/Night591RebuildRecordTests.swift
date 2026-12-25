//
//  Night591RebuildRecordTests.swift
//  OpenIntelligenceTests
//
//  The record of which libraries are being rebuilt (`RAGService.librariesBeingRebuilt`, 5.9.1). It is made as a library
//  leaves its waiting list, holds for every engine, and goes however the rebuild ends: one that stayed would keep the
//  library from being rebuilt until the app is opened again.
//  Not covered: a Mac, where the suite runs in the person's own container.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591RebuildRecordTests: XCTestCase {
    private var engine: RAGService!
    private var library: UUID!
    private var rebuilds: Night591SeenRebuilds!

    override func tearDown() async throws {
        rebuilds = nil
        engine = nil
    }

    private func makeLibrary(documents: Int = 1) async throws {
        engine = try await night591RebuildEngine()
        library = try night591LibraryWithoutItsIndex(documents: documents, in: engine)
        EmbeddingModelRecord.record(EmbeddingService.sharedCoreMLProvider.modelRevision, for: library)
        rebuilds = Night591SeenRebuilds(of: library, in: engine)
    }

    /// Queues the library's rebuild, which is recorded before it runs.
    private func startRebuild() {
        engine.enqueuePendingReembed(containerId: library)
        XCTAssertTrue(engine.pendingReembedContainerIds.isEmpty)
        XCTAssertTrue(RAGService.isBeingRebuilt(library), "nothing says the library is being rebuilt")
    }

    private func assertTheRecordGoes(_ message: String = "", line: UInt = #line) async throws {
        for _ in 0..<600 where RAGService.isBeingRebuilt(library) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(RAGService.isBeingRebuilt(library), "the record stayed \(message)", line: line)
    }

    // MARK: - While it runs

    func testAnotherEnginesHealthCheckStartsNoSecondRebuild() async throws {
        try await makeLibrary()
        let other = try await night591RebuildEngine()
        for document in engine.documentsForContainer(library) { other.listImportedDocument(document) }
        other.containerService.reloadFromDisk()
        XCTAssertTrue(other.containerService.containers.contains { $0.id == self.library })

        startRebuild()
        await other.evaluateSemanticIndexHealth(for: library)

        XCTAssertTrue(other.pendingSelfHealingContainerIds.isEmpty)
        XCTAssertNil(other.selfHealingRebuildTask)
        XCTAssertFalse(other.librariesNeedingIndexRebuild.contains(library))
        try await assertTheRecordGoes()
        other.documents.removeAll { $0.containerId == self.library }
    }

    func testASecondRebuildWaitsAndCanBeCancelledMeanwhile() async throws {
        try await makeLibrary()
        let first = UUID()
        XCTAssertTrue(RAGService.beginRebuild(first, of: library))
        defer { RAGService.endRebuild(first) }

        let second = Task { @MainActor in try await engine.reembedDocuments(in: library, reason: "test") }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(rebuilds.ids, [], "it didn't wait")
        second.cancel()
        do {
            try await second.value
            XCTFail("it was cancelled")
        } catch is CancellationError {}

        XCTAssertEqual(RAGService.librariesBeingRebuilt[library], first, "it took the first one's record")
    }

    /// Two queues can each hold a library the other one waits for, unless a queue does its own first.
    func testAQueueRebuildsItsFreeLibrariesBeforeItWaitsForOne() async throws {
        try await makeLibrary()
        let free = try night591LibraryWithoutItsIndex(in: engine)
        let freeRebuilds = Night591SeenRebuilds(of: free, in: engine)
        let elsewhere = UUID()
        XCTAssertTrue(RAGService.beginRebuild(elsewhere, of: library))

        engine.pendingReembedContainerIds.insert(library)
        engine.enqueuePendingReembed(containerId: free)
        for _ in 0..<600 where RAGService.isBeingRebuilt(free) { try await Task.sleep(for: .milliseconds(100)) }

        XCTAssertEqual(freeRebuilds.ids.count, 1)
        XCTAssertEqual(rebuilds.ids.count, 0)
        RAGService.endRebuild(elsewhere)
        try await night591RebuildsEnd(in: engine)
        XCTAssertEqual(rebuilds.ids.count, 1)
        try await assertTheRecordGoes()
    }

    // MARK: - However it ends

    func testItGoesWhenTheRebuildFinishes() async throws {
        try await makeLibrary()
        startRebuild()
        try await assertTheRecordGoes()

        try await engine.reembedDocuments(in: library, reason: "test")
        XCTAssertEqual(rebuilds.ids.count, 2, "the library can't be rebuilt again")
        try await assertTheRecordGoes()
    }

    /// An unfinished import of the document's file refuses the rebuild before it has a row.
    func testItGoesWhenTheRebuildFailsAndTheRebuildIsOffered() async throws {
        try await makeLibrary()
        let file = try XCTUnwrap(engine.documentsForContainer(library).first).fileURL
        engine.ingestionItems.append(IngestionItem(url: file, containerId: library, stage: .paused, detail: "Paused"))

        startRebuild()
        try await assertTheRecordGoes()

        try await night591RebuildsEnd(in: engine)
        XCTAssertEqual(rebuilds.ids, [])
        XCTAssertTrue(engine.librariesNeedingIndexRebuild.contains(library), "nothing offers the rebuild")
    }

    func testItStaysThroughAPauseAndGoesWhenThePersonStopsTheRebuild() async throws {
        try await makeLibrary(documents: 5)
        startRebuild()
        for _ in 0..<5_000 where rebuilds.ids.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        engine.pauseIngestionQueue()
        XCTAssertTrue(engine.ingestionItems.contains { $0.containerId == self.library && $0.stage == .paused })
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(RAGService.isBeingRebuilt(library), "a paused rebuild goes on after Continue")

        engine.stopAndDismissIngestionQueue()
        try await assertTheRecordGoes()
    }

    func testItGoesWhenTheLibraryIsDeleted() async throws {
        try await makeLibrary()
        startRebuild()
        engine.containerService.deleteContainer(id: library)
        try await assertTheRecordGoes()
    }

    func testItGoesOnceACancelledRebuildHasStopped() async throws {
        try await makeLibrary()
        startRebuild()
        engine.clearPendingReembeds()
        XCTAssertTrue(RAGService.isBeingRebuilt(library), "its task hasn't stopped yet")
        try await assertTheRecordGoes()
    }

    /// Whether the engine is gone before its rebuild starts is up to what else holds it. Either way the record goes.
    func testItGoesWhenTheEngineIsLetGo() async throws {
        try await makeLibrary()
        var other: RAGService? = try await night591RebuildEngine()
        other?.enqueuePendingReembed(containerId: library)
        XCTAssertTrue(RAGService.isBeingRebuilt(library))
        other = nil
        try await assertTheRecordGoes()
    }

    func testEndingARebuildLeavesAnothersRecord() {
        let (one, two) = (UUID(), UUID())
        let libraries = (0..<3).map { _ in UUID() }
        defer { [one, two].forEach { RAGService.endRebuild($0) } }
        XCTAssertTrue(RAGService.beginRebuild(one, of: libraries[0]))
        XCTAssertTrue(RAGService.beginRebuild(one, of: libraries[0]), "it has it already")
        XCTAssertTrue(RAGService.beginRebuild(one, of: libraries[1]))
        XCTAssertTrue(RAGService.beginRebuild(two, of: libraries[2]))
        XCTAssertFalse(RAGService.beginRebuild(two, of: libraries[0]))

        RAGService.endRebuild(two, of: libraries[0])
        XCTAssertEqual(libraries.map(RAGService.isBeingRebuilt), [true, true, true], "that one wasn't its own")
        RAGService.endRebuild(one, of: libraries[0])
        XCTAssertEqual(libraries.map(RAGService.isBeingRebuilt), [false, true, true])
        RAGService.endRebuild(one)
        XCTAssertEqual(libraries.map(RAGService.isBeingRebuilt), [false, false, true])
    }
}
