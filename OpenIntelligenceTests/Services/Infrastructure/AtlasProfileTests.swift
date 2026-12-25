//
//  AtlasProfileTests.swift
//  OpenIntelligenceTests
//
//  What the Atlas says about a library matches the library as it is now (2026-12-24): it notices one document replaced
//  by another, its list of most used passages survives a sampled library and a deleted document, and a document is
//  called the one behind most questions only when it is.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AtlasProfileTests: XCTestCase {
    private let longAgo = Date(timeIntervalSinceNow: -90 * 86_400)

    private func document(_ name: String, id: UUID = UUID(), passages: Int = 1, addedAt: Date? = nil) -> Document {
        Document(
            id: id, filename: name, fileURL: URL(fileURLWithPath: "/tmp/\(name)"), contentType: .text,
            addedAt: addedAt ?? longAgo, totalChunks: passages)
    }

    private func passages(_ count: Int, of document: Document) -> [DocumentChunk] {
        (0..<count).map {
            DocumentChunk(
                documentId: document.id, content: "\(document.filename) passage \($0)", embedding: [],
                metadata: ChunkMetadata(chunkIndex: $0, wordCount: 20))
        }
    }

    private func question(finding found: [DocumentChunk], source: String = "Old name.txt") -> RetrievalLogEntry {
        RetrievalLogEntry(
            timestamp: Date(), query: "When is the rent due?", containerId: UUID(), containerName: "Home",
            chunks: found.enumerated().map { rank, chunk in
                RetrievedChunk(chunk: chunk, similarityScore: 0.8, rank: rank, sourceDocument: source)
            })
    }

    // MARK: What the page loads for

    func testReplacingADocumentChangesWhatTheAtlasLoadsFor() {
        let library = KnowledgeContainer(name: "Home")
        let lease = document("Lease.txt"), manual = document("Manual.txt"), notes = document("Notes.txt")
        let loaded = AtlasContentKey.contents(documents: [lease, manual], libraries: [library])

        XCTAssertEqual(loaded, AtlasContentKey.contents(documents: [manual, lease], libraries: [library]), "order is not a change")
        XCTAssertNotEqual(loaded, AtlasContentKey.contents(documents: [lease, notes], libraries: [library]))

        // Indexed again: the same document with a new time, or vectors from another model.
        let again = document("Manual.txt", id: manual.id, addedAt: Date())
        XCTAssertNotEqual(loaded, AtlasContentKey.contents(documents: [lease, again], libraries: [library]))
        var moved = library
        moved.embeddingFingerprint = "another model"
        XCTAssertNotEqual(loaded, AtlasContentKey.contents(documents: [lease, manual], libraries: [moved]))

        let before = AtlasContentKey(containerId: library.id, documentCount: 2, importing: false, contents: loaded)
        let after = AtlasContentKey(containerId: library.id, documentCount: 2, importing: false, contents: loaded &+ 1)
        XCTAssertNotEqual(before, after)
        XCTAssertTrue(after.settlesFirst(after: before))
    }

    func testAStoredProfileIsNotUsedAfterTheLibraryIsIndexedAgain() {
        let library = UUID()
        let lease = document("Lease.txt")
        func key(_ document: Document, model: String?) -> String {
            LibraryVisualizationEngine.diskKey(
                containerId: library, documents: [document], libraryPassageCount: 1, historyCount: 0, newestHistory: nil,
                embeddingFingerprint: model)
        }
        XCTAssertEqual(key(lease, model: "a"), key(lease, model: "a"))
        XCTAssertNotEqual(key(lease, model: "a"), key(document("Lease.txt", id: lease.id, addedAt: Date()), model: "a"))
        XCTAssertNotEqual(key(lease, model: "a"), key(lease, model: "b"))
    }

    /// An analysis still running for another library took this one's profile off the screen when it ended, and the page
    /// then said "Analyzing your library..." with nothing running.
    func testALibraryShownFromDiskStaysWhenAnotherLibrarysAnalysisWasRunning() async throws {
        let engine = LibraryVisualizationEngine.shared
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("atlas-profiles-\(UUID().uuidString)", isDirectory: true)
        let savedFolder = LibraryVisualizationEngine.storedProfilesFolder
        LibraryVisualizationEngine.storedProfilesFolder = { folder }
        let open = UUID(), other = UUID()
        defer {
            engine.invalidateCache(for: open)
            engine.invalidateCache(for: other)
            LibraryVisualizationEngine.storedProfilesFolder = savedFolder
            try? FileManager.default.removeItem(at: folder)
        }

        let lease = document("Lease.txt", passages: 4)
        let openInputs = AnyHashable("open"), otherInputs = AnyHashable("other")
        await engine.analyze(
            containerId: open, documents: [lease], chunks: passages(4, of: lease), retrievalHistory: [],
            inputs: openInputs, diskKey: "open")
        await engine.waitForRunningAnalysis()
        var stored = false
        for _ in 0..<400 where !stored {
            stored = await engine.showStoredProfile(containerId: open, key: "open", inputs: openInputs)
            if !stored { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertTrue(stored, "the profile was written")

        // Large enough to be running still when the first library is opened again.
        let manual = document("Manual.txt", passages: 1_500)
        let words = String(repeating: "The boiler valve closes when the pressure in the tank falls. ", count: 8)
        let many = (0..<1_500).map {
            DocumentChunk(
                documentId: manual.id, content: "\(words) Step \($0).", embedding: [],
                metadata: ChunkMetadata(chunkIndex: $0, wordCount: 80))
        }
        await engine.analyze(
            containerId: other, documents: [manual], chunks: many, retrievalHistory: [], inputs: otherInputs,
            diskKey: "other")
        for _ in 0..<400 where !engine.isAnalyzing { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertTrue(engine.isAnalyzing(inputs: otherInputs))

        let shown = await engine.showStoredProfile(containerId: open, key: "open", inputs: openInputs)
        XCTAssertTrue(shown)
        XCTAssertFalse(engine.isAnalyzing, "nothing runs for a library that isn't open")
        XCTAssertTrue(engine.hasProfile(builtFrom: openInputs))

        for _ in 0..<300 where engine.currentProfile?.containerId == open {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(engine.currentProfile?.containerId, open, "the other analysis ended and changed nothing")
        XCTAssertTrue(engine.hasProfile(builtFrom: openInputs))
    }

    // MARK: What the questions used

    func testADeletedDocumentTakesNoPlaceAmongTheMostUsed() {
        let lease = document("Lease.txt"), deleted = document("Deleted.txt")
        let kept = passages(2, of: lease), gone = passages(5, of: deleted)
        let history = (0..<3).map { _ in question(finding: gone) } + [question(finding: [kept[0]])]

        let use = LibraryVisualizationEngine.analyzeRetrieval(
            chunks: kept, documents: [lease], isSampled: false, history: history)
        XCTAssertEqual(use.hotChunks.map(\.id), [kept[0].id])
        XCTAssertEqual(use.hotChunks.first?.documentName, "Lease.txt", "the document's name now")
        XCTAssertEqual(use.retrievalCount, 1)
        XCTAssertEqual(use.coldZones, 1)
        XCTAssertEqual(use.topSource, TopSource(documentName: "Lease.txt", questions: 1, ofQuestions: 4))
    }

    func testASampledLibraryStillListsWhatQuestionsUsed() {
        let lease = document("Lease.txt"), deleted = document("Deleted.txt")
        let whole = passages(10, of: lease)
        let history = [question(finding: [whole[9]]), question(finding: [whole[9]] + passages(1, of: deleted))]

        let use = LibraryVisualizationEngine.analyzeRetrieval(
            chunks: Array(whole.prefix(2)), documents: [lease], isSampled: true, history: history)
        XCTAssertEqual(use.hotChunks.map(\.id), [whole[9].id], "a passage outside the sample, and not the deleted document's")
        XCTAssertEqual(use.hotChunks.first?.retrievalCount, 2)
        XCTAssertEqual(use.hotChunks.first?.snippet, "Lease.txt passage 9")
        XCTAssertEqual(use.retrievalCount, 2)
        XCTAssertEqual(use.coldZones, 2)
    }

    // MARK: What it says

    private func analysed(
        _ chunks: [DocumentChunk], documents: [Document], history: [RetrievalLogEntry], libraryPassageCount: Int
    ) async throws -> (profile: LibraryProfile, insights: [VisualizationInsight]) {
        let engine = LibraryVisualizationEngine.shared
        let library = UUID()
        await engine.analyze(
            containerId: library, documents: documents, chunks: chunks, retrievalHistory: history,
            libraryPassageCount: libraryPassageCount)
        for _ in 0..<400 {
            if let profile = engine.currentProfile, profile.containerId == library { return (profile, engine.insights) }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("the profile was not built")
        throw CancellationError()
    }

    func testUnusedIsACountOfAWholeLibraryAndAShareOfASampledOne() async throws {
        let lease = document("Lease.txt", passages: 40)
        let chunks = passages(40, of: lease)
        let history = [question(finding: [chunks[0]])]

        let whole = try await analysed(chunks, documents: [lease], history: history, libraryPassageCount: 40).profile
        XCTAssertEqual(whole.unusedText, "39")
        XCTAssertEqual(whole.usedText, "1")

        let sampled = try await analysed(chunks, documents: [lease], history: history, libraryPassageCount: 1_000).profile
        XCTAssertEqual(sampled.unusedText, "97%")
        XCTAssertEqual(sampled.usedText, "2%")
    }

    func testASampleThatMissesEveryUsedPassageDoesNotSayNoneWasUsed() async throws {
        let lease = document("Lease.txt", passages: 41)
        let whole = passages(41, of: lease)
        let read = Array(whole.prefix(40))

        let used = try await analysed(
            read, documents: [lease], history: [question(finding: [whole[40]])], libraryPassageCount: 10_000)
        XCTAssertEqual(used.profile.hotChunks.map(\.id), [whole[40].id])
        XCTAssertEqual(used.profile.usedText, "<1%")
        XCTAssertEqual(used.profile.unusedText, ">99%")
        let untapped = try XCTUnwrap(used.insights.first { $0.title == "Not Used Yet" })
        XCTAssertEqual(untapped.subtitle, ">99% of your library hasn't been retrieved yet")
        XCTAssertEqual(untapped.metrics.first?.value, ">99%")

        let unasked = try await analysed(read, documents: [lease], history: [], libraryPassageCount: 10_000).profile
        XCTAssertEqual(unasked.usedText, "0%")
        XCTAssertEqual(unasked.unusedText, "100%")
    }

    func testTheHotspotsCardCountsTheDocumentItNames() async throws {
        let lease = document("Lease.txt", passages: 12), manual = document("Manual.txt", passages: 12)
        let leasePassages = passages(12, of: lease), manualPassages = passages(12, of: manual)
        // One passage of the lease in 10 questions; the manual in 12, through a different passage each time.
        let history =
            (0..<10).map { _ in question(finding: [leasePassages[0]]) }
            + manualPassages.map { question(finding: [$0]) }

        let result = try await analysed(
            leasePassages + manualPassages, documents: [lease, manual], history: history, libraryPassageCount: 24)
        XCTAssertEqual(result.profile.hotChunks.first?.documentName, "Lease.txt", "the most retrieved single passage")
        let card = try XCTUnwrap(result.insights.first { $0.type == .retrievalHotspots })
        XCTAssertEqual(card.subtitle, "Manual.txt is your most-referenced source")
        XCTAssertEqual(card.metrics.first?.value, "12")
        XCTAssertEqual(card.metrics.first?.label, "Questions that used it")
    }

    func testBalanceNeedsTwoTopics() async throws {
        let lease = document("Lease.txt", passages: 8)
        let one = try await analysed(passages(8, of: lease), documents: [lease], history: [], libraryPassageCount: 8).profile
        XCTAssertEqual(one.dominantTopics.count, 1)
        XCTAssertEqual(one.balanceText, "–")

        let manual = document("Manual.txt", passages: 40)
        let halves = (0..<40).map { index in
            DocumentChunk(
                documentId: manual.id, content: "Manual passage \(index)", embedding: index < 20 ? [1, 0] : [0, 1],
                metadata: ChunkMetadata(chunkIndex: index, wordCount: 20))
        }
        let two = try await analysed(halves, documents: [manual], history: [], libraryPassageCount: 40).profile
        XCTAssertEqual(two.dominantTopics.count, 2)
        XCTAssertEqual(two.balanceText, "100%")
    }

    func testADocumentIsTheAnchorOnlyWhenMostQuestionsUsedIt() async throws {
        let lease = document("Lease.txt", passages: 5), manual = document("Manual.txt", passages: 5)
        let leasePassages = passages(5, of: lease), manualPassages = passages(5, of: manual)
        let documents = [lease, manual], chunks = leasePassages + manualPassages

        // One question that found five passages of the lease counts it once, not five times.
        let split =
            (0..<7).map { _ in question(finding: leasePassages) } + (0..<7).map { _ in question(finding: manualPassages) }
        let even = try await analysed(chunks, documents: documents, history: split, libraryPassageCount: 10)
        XCTAssertFalse(even.insights.contains { $0.type == .anchorDocument })

        let most = (0..<9).map { _ in question(finding: [leasePassages[0]]) } + [question(finding: [manualPassages[0]])]
        let anchored = try await analysed(chunks, documents: documents, history: most, libraryPassageCount: 10)
        let anchor = try XCTUnwrap(anchored.insights.first { $0.type == .anchorDocument })
        XCTAssertEqual(anchor.subtitle, "Most of your questions used Lease.txt")
        XCTAssertEqual(anchor.metrics.first?.value, "90%")
    }

    func testAnEmptyLibraryIsOfferedNoKindsOfWriting() async throws {
        let lease = document("Lease.txt", passages: 4)
        _ = try await analysed(passages(4, of: lease), documents: [lease], history: [], libraryPassageCount: 4)
        XCTAssertTrue(LibraryVisualizationEngine.shared.recommendedViews.contains { $0.type == .contentBreakdown })
        _ = try await analysed([], documents: [], history: [], libraryPassageCount: 0)
        XCTAssertFalse(LibraryVisualizationEngine.shared.recommendedViews.contains { $0.type == .contentBreakdown })
    }
}
