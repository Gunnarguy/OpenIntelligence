//
//  RoundTwoVisualsAtlasProfileTests.swift
//  OpenIntelligenceTests
//
//  The Atlas's profile of a library (2026-12-24): passages that can't be read don't stop the app and are told apart from
//  an empty library, a new document that wasn't compared gets no fit score, a deleted library's or document's profile
//  file goes and stays gone, and a library's first document loads the page while the import still runs.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoVisualsAtlasProfileTests: XCTestCase {
    private let longAgo = Date(timeIntervalSinceNow: -90 * 86_400)
    private var folder = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("round-two-atlas-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func document(_ name: String, passages: Int, addedAt: Date? = nil) -> Document {
        Document(
            id: UUID(), filename: name, fileURL: URL(fileURLWithPath: "/tmp/\(name)"), contentType: .text,
            addedAt: addedAt ?? longAgo, totalChunks: passages)
    }

    private func passages(_ count: Int, of document: Document) -> [DocumentChunk] {
        (0..<count).map {
            DocumentChunk(
                documentId: document.id, content: "\(document.filename) passage \($0)", embedding: [1, 0],
                metadata: ChunkMetadata(chunkIndex: $0, wordCount: 20))
        }
    }

    private func analysed(
        _ chunks: [DocumentChunk], documents: [Document], libraryPassageCount: Int
    ) async throws -> (profile: LibraryProfile, insights: [VisualizationInsight]) {
        let engine = LibraryVisualizationEngine.shared
        let library = UUID()
        await engine.analyze(
            containerId: library, documents: documents, chunks: chunks, retrievalHistory: [],
            libraryPassageCount: libraryPassageCount)
        for _ in 0..<400 {
            if let profile = engine.currentProfile, profile.containerId == library { return (profile, engine.insights) }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("the profile was not built")
        throw CancellationError()
    }

    // MARK: Passages that could not be read

    /// The store counts one passage and none comes back. The word count was then worked out from nothing divided by
    /// nothing, which stopped the app. The page no longer asks for this profile (`couldNotRead`).
    func testAnAnalysisOfPassagesThatCannotBeReadDoesNotStopTheApp() async throws {
        let lease = document("Lease.txt", passages: 1)
        let result = try await analysed([], documents: [lease], libraryPassageCount: 1)
        XCTAssertEqual(result.profile.totalWords, 0)
        XCTAssertEqual(result.profile.chunkCount, 0)
        XCTAssertEqual(result.profile.documentCount, 1)
        XCTAssertFalse(result.insights.contains { $0.title == "Mapped from a sample" }, "no map was drawn")
    }

    func testPassagesThatCannotBeReadAreToldApartFromNone() {
        let lease = document("Lease.txt", passages: 4), photo = document("Blank photo.png", passages: 0)
        func couldNotRead(_ chunks: [DocumentChunk], held: Int, _ documents: [Document]) -> Bool {
            AdaptiveVisualizationsView.couldNotRead(chunks, libraryPassageCount: held, documents: documents)
        }
        XCTAssertTrue(couldNotRead([], held: 4, [lease]))
        XCTAssertTrue(couldNotRead([], held: 0, [lease]), "a store that can't be read counts none")
        XCTAssertFalse(couldNotRead(passages(4, of: lease), held: 4, [lease]))
        XCTAssertFalse(couldNotRead([], held: 0, [photo]), "nothing was found in it to read")
        XCTAssertFalse(couldNotRead([], held: 0, []))
    }

    /// The map waits for a running answer until its library has a profile.
    func testALibraryHasAProfileOnlyWhenItsOwnPassagesMadeIt() async throws {
        let engine = LibraryVisualizationEngine.shared
        let lease = document("Lease.txt", passages: 4)
        let read = try await analysed(passages(4, of: lease), documents: [lease], libraryPassageCount: 4).profile
        XCTAssertTrue(engine.hasProfile(of: read.containerId))
        XCTAssertFalse(engine.hasProfile(of: UUID()))

        let empty = try await analysed([], documents: [], libraryPassageCount: 0).profile
        XCTAssertFalse(engine.hasProfile(of: empty.containerId))
    }

    // MARK: The fit score

    func testADocumentThatWasNotComparedGetsNoFitScore() async throws {
        let manual = document("Manual.txt", passages: 40)
        let letter = document("Letter.txt", passages: 5, addedAt: Date())
        // The letter is in the library and none of its passages is in the sample.
        let result = try await analysed(passages(40, of: manual), documents: [manual, letter], libraryPassageCount: 6_000)
        XCTAssertEqual(result.profile.recentAdditions.map(\.documentName), ["Letter.txt"])
        XCTAssertNil(result.profile.recentAdditions.first?.integrationScore)
        XCTAssertFalse(result.insights.contains { $0.type == .newContentFit })
    }

    func testTheNewContentCardIsForTheNewestDocumentThatWasCompared() async throws {
        let manual = document("Manual.txt", passages: 40)
        let notes = document("Notes.txt", passages: 5, addedAt: Date(timeIntervalSinceNow: -3_600))
        let letter = document("Letter.txt", passages: 5, addedAt: Date())
        let result = try await analysed(
            passages(40, of: manual) + passages(5, of: notes), documents: [manual, notes, letter],
            libraryPassageCount: 6_000)
        let card = try XCTUnwrap(result.insights.first { $0.type == .newContentFit })
        XCTAssertEqual(card.subtitle, "Notes.txt fits well with your library")
        XCTAssertEqual(card.metrics.first?.value, "100%")
    }

    // MARK: The files kept on disk

    private func names() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    private func write(_ names: String...) throws {
        for name in names { try Data("{}".utf8).write(to: folder.appendingPathComponent(name)) }
    }

    func testTheProfileOfALibraryThatIsGoneIsRemovedAndNothingElse() throws {
        let kept = UUID(), gone = UUID()
        let keptFile = "atlas_profile_\(kept.uuidString).json", goneFile = "atlas_profile_\(gone.uuidString).json"
        try write(keptFile, goneFile, "atlas_profile_notes.json", "watched_folders.json", "\(gone.uuidString).json")

        LibraryVisualizationEngine.sweepStoredProfiles(keeping: [], in: folder)
        XCTAssertEqual(try names().count, 5, "a list of libraries that is empty can be one not read yet")

        LibraryVisualizationEngine.sweepStoredProfiles(keeping: [kept], in: folder)
        XCTAssertEqual(
            try names(), [keptFile, "atlas_profile_notes.json", "watched_folders.json", "\(gone.uuidString).json"])
    }

    func testAProfileGoesWhenItsLibrarysDocumentsChange() throws {
        let savedFolder = LibraryVisualizationEngine.storedProfilesFolder
        let testFolder = folder
        LibraryVisualizationEngine.storedProfilesFolder = { testFolder }
        defer { LibraryVisualizationEngine.storedProfilesFolder = savedFolder }

        let changed = UUID(), other = UUID()
        try write("atlas_profile_\(changed.uuidString).json", "atlas_profile_\(other.uuidString).json")
        // What removing a document and Remove All Documents call.
        ProjectionCache.shared.invalidate(forContainer: changed)
        XCTAssertEqual(try names(), ["atlas_profile_\(other.uuidString).json"])
    }

    /// A document deleted while its library was analysed came back to disk, by name and with its extracts, when the
    /// analysis ended.
    func testAnAnalysisThatWasRunningWhenADocumentWentIsShownAndNotKept() async throws {
        let engine = LibraryVisualizationEngine.shared
        let savedFolder = LibraryVisualizationEngine.storedProfilesFolder
        let testFolder = folder
        LibraryVisualizationEngine.storedProfilesFolder = { testFolder }
        defer { LibraryVisualizationEngine.storedProfilesFolder = savedFolder }

        let library = UUID()
        let file = "atlas_profile_\(library.uuidString).json"
        let lease = document("Lease.txt", passages: 4)
        func analyse() async {
            await engine.analyze(
                containerId: library, documents: [lease], chunks: passages(4, of: lease), retrievalHistory: [],
                diskKey: "key")
        }

        await analyse()
        ProjectionCache.shared.invalidate(forContainer: library)
        await engine.waitForRunningAnalysis()
        XCTAssertEqual(engine.currentProfile?.containerId, library, "the page waits for it")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try names(), [])

        // The next one, with nothing changed while it ran, is kept.
        await analyse()
        await engine.waitForRunningAnalysis()
        var stored = false
        for _ in 0..<400 where !stored {
            stored = try names().contains(file)
            if !stored { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertEqual(try names(), [file])
    }

    // MARK: A library's first import

    func testTheFirstDocumentOfAnImportLoadsThePageAndTheNextOnesWait() {
        let library = UUID()
        let empty = AtlasContentKey(containerId: library, documentCount: 3, importing: false, variant: "empty")
        let started = AtlasContentKey(containerId: library, documentCount: 3, importing: true, variant: "empty")
        let firstIn = AtlasContentKey(containerId: library, documentCount: 4, importing: true)
        let secondIn = AtlasContentKey(containerId: library, documentCount: 5, importing: true)
        let ended = AtlasContentKey(containerId: library, documentCount: 5, importing: false)

        XCTAssertTrue(started.onlyStartsAnImport(after: empty), "nothing is in the library yet")
        XCTAssertNotEqual(firstIn, started)
        XCTAssertFalse(firstIn.onlyStartsAnImport(after: empty))
        XCTAssertFalse(firstIn.settlesFirst(after: empty))
        XCTAssertEqual(secondIn, firstIn, "the rest of the queue loads once, when it ends")
        XCTAssertTrue(ended.settlesFirst(after: firstIn))
    }
}
