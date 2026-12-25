//
//  Night591FilesReadInPiecesTests.swift
//  OpenIntelligenceTests
//
//  PDFs over 10 MB and text files over 8 MB are read in pieces, and through 5.9 they got no overview, tags or learned
//  words, and importing one again gave it none either. From 5.9.1 they get them from a sample of their stored
//  passages, and so do the ones 5.9 imported. The tests that run the waiting work do it with documents and libraries
//  they make and remove, so none runs on a Mac, where the app's storage is the person's. The two imports wait for an
//  overview, which the Simulator writes with the Mac's model or without one. Not covered: memory on an iPhone, the tags,
//  which take the model, which words are learned in the Simulator, and which thread picks the sample.
//

import CoreText
import NaturalLanguage
import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591FilesReadInPiecesTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "Night591FilesReadInPiecesTests"

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            defaults = UserDefaults(suiteName: suite)
            defaults.removePersistentDomain(forName: suite)
        #endif
    }

    override func tearDown() async throws {
        guard defaults != nil else { return }
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
    }

    // MARK: - The waiting list

    func testTheListSaysWhichFilesWereReadInPieces() {
        let library = UUID()
        let whole = UUID()
        let inPieces = UUID()
        RAGService.deferEnrichment(of: whole, in: library, defaults: defaults)
        RAGService.deferEnrichment(of: inPieces, in: library, readInPieces: true, defaults: defaults)
        // Work that was interrupted is listed again without saying so.
        RAGService.deferEnrichment(of: inPieces, in: library, defaults: defaults)

        let waiting = RAGService.deferredEnrichments(defaults: defaults)
        XCTAssertEqual(waiting.map(\.document), [whole, inPieces])
        XCTAssertEqual(waiting.map(\.library), [library, library])
        XCTAssertEqual(waiting.map(\.readInPieces), [false, true])

        RAGService.finishDeferredEnrichment(of: whole, defaults: defaults)
        RAGService.finishDeferredEnrichment(of: inPieces, defaults: defaults)
        XCTAssertTrue(RAGService.deferredEnrichments(defaults: defaults).isEmpty)
        XCTAssertEqual(
            defaults.stringArray(forKey: RAGService.enrichedFromSampleKey), [inPieces.uuidString],
            "only a file read in pieces is remembered as done")
    }

    func testADocumentDroppedFromTheListIsNotRecordedAsDone() {
        let away = UUID()
        RAGService.deferEnrichment(of: away, in: UUID(), readInPieces: true, defaults: defaults)
        RAGService.dropDeferredEnrichment(of: away, defaults: defaults)
        XCTAssertTrue(RAGService.deferredEnrichments(defaults: defaults).isEmpty)
        XCTAssertNil(defaults.stringArray(forKey: RAGService.enrichedFromSampleKey))
    }

    func testOnlyFilesReadInPiecesThatMissedTheWorkAreListed() async throws {
        let engine = try await loadedEngine()
        let library = try XCTUnwrap(engine.containerService.containers.first).id
        func document(
            _ name: String, in library: UUID?, passages: Int = 1, metadata: ProcessingMetadata? = nil,
            tags: [String]? = nil
        ) -> Document {
            Document(
                filename: "\(name)-\(UUID().uuidString.prefix(6)).txt", fileURL: URL(fileURLWithPath: "/tmp/\(name).txt"),
                contentType: .text, totalChunks: passages, processingMetadata: metadata, containerId: library,
                contentTags: tags)
        }
        let missed = document("missed", in: library)
        let readWhole = document(
            "read-whole", in: library,
            metadata: ProcessingMetadata(
                fileSizeMB: 0.1, totalCharacters: 10, totalWords: 2, extractionTimeSeconds: 0, chunkingTimeSeconds: 0,
                embeddingTimeSeconds: 0, totalProcessingTimeSeconds: 0, pagesProcessed: nil, ocrPagesCount: nil,
                chunkStats: ChunkStatistics(averageChars: 10, minChars: 10, maxChars: 10)))
        let tagged = document("tagged", in: library, tags: ["pumps"])
        let done = document("done", in: library)
        let unsaved = document("unsaved", in: library)
        let nowhere = document("library-gone", in: UUID())
        let empty = document("no-passages", in: library, passages: 0)
        let mine = [missed, readWhole, tagged, done, unsaved, nowhere, empty]
        let before = engine.documents
        engine.documents += mine
        RAGService.documentsNotRecorded.insert(unsaved.id)
        defaults.set([done.id.uuidString], forKey: RAGService.enrichedFromSampleKey)
        defer {
            engine.documents = before
            RAGService.documentsNotRecorded.remove(unsaved.id)
        }

        engine.deferEnrichmentMissedByFilesReadInPieces(defaults: defaults)
        engine.deferEnrichmentMissedByFilesReadInPieces(defaults: defaults)

        let waiting = RAGService.deferredEnrichments(defaults: defaults).filter { entry in
            mine.contains { $0.id == entry.document }
        }
        XCTAssertEqual(waiting.map(\.document), [missed.id])
        XCTAssertEqual(waiting.map(\.readInPieces), [true])
    }

    // MARK: - The sample

    func testTheSampleIsSpreadOverTheDocumentWithBothEnds() {
        XCTAssertEqual(RAGService.enrichmentSampleIndices(count: 0, limit: 400), [])
        XCTAssertEqual(RAGService.enrichmentSampleIndices(count: 3, limit: 400), [0, 1, 2])
        for count in [401, 799, 5_000, 189_579] {
            let picked = RAGService.enrichmentSampleIndices(count: count, limit: 400)
            XCTAssertEqual(picked.count, 400, "\(count)")
            XCTAssertEqual(picked.first, 0, "\(count)")
            XCTAssertEqual(picked.last, count - 1, "\(count)")
            XCTAssertEqual(picked, Array(Set(picked)).sorted(), "\(count): in order, none twice")
            let widest = zip(picked, picked.dropFirst()).map { $1 - $0 }.max() ?? 0
            XCTAssertLessThanOrEqual(widest, count / 399 + 2, "\(count): a stretch was skipped")
        }
    }

    func testOnlyTheSampleOfADocumentIsRead() async throws {
        let store = InMemoryVectorDatabase(dimension: 4)
        let document = UUID()
        func passage(_ index: Int, of document: UUID, level: ChunkAbstractionLevel = .detail) -> DocumentChunk {
            DocumentChunk(
                documentId: document, content: "Passage \(index)", embedding: [1, 0, 0, 0],
                metadata: ChunkMetadata(chunkIndex: index, abstractionLevel: level))
        }
        try await store.storeBatch(
            chunks: (0..<1_000).shuffled().map { passage($0, of: document) } + (0..<50).map { passage($0, of: UUID()) })

        let sample = try await RAGService.passagesToEnrich(of: document, in: store, limit: 400)
        XCTAssertEqual(sample.passages.count, 400)
        XCTAssertTrue(sample.passages.allSatisfy { $0.documentId == document })
        let places = sample.passages.map(\.metadata.chunkIndex)
        XCTAssertEqual(places, places.sorted(), "the passages are not in the document's order")
        XCTAssertEqual([places.first, places.last], [0, 999])
        XCTAssertFalse(sample.hasOverview)

        try await store.storeBatch(chunks: [passage(-1, of: document, level: .documentSummary)])
        let again = try await RAGService.passagesToEnrich(of: document, in: store, limit: 400)
        XCTAssertTrue(again.hasOverview)
        XCTAssertFalse(again.passages.contains { $0.metadata.abstractionLevel.isSummary }, "the overview was read as text")
        let whole = try await RAGService.passagesToEnrich(of: document, in: store)
        XCTAssertEqual(whole.passages.count, 1_000)
    }

    /// Its model calls waited for an answer by themselves, and reading the passages before them didn't.
    func testTheWaitingWorkWaitsForAnAnswer() async throws {
        let (engine, library) = try await engineWithALibrary()
        let away = UUID()
        RAGService.deferEnrichment(of: away, in: library.id, readInPieces: true)
        func waits() -> Bool { RAGService.deferredEnrichments().contains { $0.document == away } }
        AnswerModelPriority.answerStarted()
        engine.runDeferredEnrichmentsIfNeeded()
        // Nothing says that work hasn't begun, so this is a plain wait. With no answer in the way it's done at once.
        try? await Task.sleep(for: .seconds(1))
        let waited = waits()
        AnswerModelPriority.answerEnded()
        XCTAssertTrue(waited, "it began while an answer was being written")
        await runTheWaitingWork(by: engine) { !RAGService.deferredEnrichments().contains { $0.document == away } }
        XCTAssertFalse(waits(), "it didn't go on after the answer")
    }

    /// The list of those done is each device's own, so two can write an overview of one iCloud document before either
    /// has the other's. The library ends with one.
    func testTwoDevicesOverviewsOfADocumentBecomeOne() {
        let document = UUID()
        func passage(_ index: Int, _ text: String, made: TimeInterval, level: ChunkAbstractionLevel) -> DocumentChunk {
            DocumentChunk(
                documentId: document, content: text, embedding: [1, 0, 0, 0],
                metadata: ChunkMetadata(
                    chunkIndex: index, createdAt: Date(timeIntervalSince1970: made), abstractionLevel: level))
        }
        let text = passage(0, "Passage", made: 0, level: .detail)
        let phones = passage(-1, "The phone's overview", made: 100, level: .documentSummary)
        let macs = passage(-1, "The Mac's overview", made: 200, level: .documentSummary)
        for (shared, local) in [([text, phones], [text, macs]), ([text, macs], [text, phones])] {
            let merged = WorkspaceSyncService.mergeVectorChunks(
                shared: shared, local: local, allowedDocumentIds: [document])
            XCTAssertEqual(merged.map(\.content), ["The Mac's overview", "Passage"])
        }
    }

    // MARK: - The imports

    private static let pages = [
        "Harbor pump manual. The QBX7 pump moves water from the dock to the tank. Check the pump each morning.",
        "The filter of the pump is changed every ninety days. A worn filter makes the pump run hot and loud.",
        "Store the QBX7 pump in a dry room in winter, with the valve open and the tank empty.",
    ]

    /// Through the app's own import, as a file attached in Chat goes: no queue runs it, and through 5.9 the app then
    /// read as busy for good, so no waiting work started.
    func testAPDFOver10MBGetsItsOverviewAndItsWords() async throws {
        let (engine, library) = try await engineWithALibrary()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("night591-\(UUID().uuidString).pdf")
        try Self.pdf(pages: Self.pages, over: 10 * 1_048_576).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try await engine.addDocument(at: url, containerId: library.id)

        XCTAssertFalse(engine.isProcessing, "the app still reads as busy after the import")
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library.id })
        XCTAssertNil(document.processingMetadata, "the file was read whole, so this tests nothing")
        try await finishTheWaitingWork(of: document.id, by: engine)
        try await engine.waitForOverview(of: document.id, in: library.id)
        await assertItsWordsWereLearned(library.id)
        XCTAssertFalse(RAGService.deferredEnrichments().contains { $0.document == document.id })
    }

    /// A document as 5.9 left it: stored, and on no list.
    func testAFile59ReadInPiecesGetsItsOverviewWithoutBeingImportedAgain() async throws {
        let (engine, library) = try await engineWithALibrary()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("night591-\(UUID().uuidString).txt")
        try Data(Self.pages.joined(separator: "\n\n").utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try await engine.importLargeTextStreamed(
            at: url, trackingId: UUID(), filename: url.lastPathComponent, activeContainerId: library.id,
            documentType: .text, chunkOverride: nil, providerId: library.embeddingProviderId,
            containerEmbeddingService: EmbeddingService.forProvider(
                id: library.embeddingProviderId, targetDimension: library.embeddingDim, allowFallback: true))
        let document = try XCTUnwrap(engine.documents.first { $0.containerId == library.id })
        XCTAssertEqual(
            RAGService.deferredEnrichments().filter { $0.document == document.id }.map(\.readInPieces), [true])
        UserDefaults.standard.removeObject(forKey: RAGService.deferredEnrichmentKey)
        let store = try await engine.dbForContainer(library.id)
        let imported = try await store.chunkCount(forDocument: document.id)
        XCTAssertGreaterThan(imported, 0)

        try await finishTheWaitingWork(of: document.id, by: engine)

        try await engine.waitForOverview(of: document.id, in: library.id)
        await assertItsWordsWereLearned(library.id)
        let withOverview = try await store.chunkCount(forDocument: document.id)
        XCTAssertEqual(withOverview, imported + 1)

        // The next launch finds nothing to do, with or without tags.
        engine.deferEnrichmentMissedByFilesReadInPieces()
        XCTAssertFalse(RAGService.deferredEnrichments().contains { $0.document == document.id })
    }

    /// A scan over 10 MB as 5.9 stored it, one blank passage for each batch of pages. An overview would be made from
    /// little but its name, and an answer could cite it.
    func testAScanWithNoWordsGetsNoOverviewAndLeavesTheList() async throws {
        let (engine, library) = try await engineWithALibrary()
        let notHereYet = listed("not-here-yet", passages: 3, in: library.id, of: engine)
        let scan = listed("scan", passages: 2, in: library.id, of: engine)
        let empty = listed("empty", passages: 0, in: library.id, of: engine)
        await engine.saveDocumentsToDisk()
        let store = try await engine.dbForContainer(library.id)
        var embedding = [Float](repeating: 0, count: library.embeddingDim)
        embedding[0] = 1
        try await store.storeBatch(
            chunks: ["", " \n "].enumerated().map { index, text in
                DocumentChunk(
                    documentId: scan.id, content: text, embedding: embedding, metadata: ChunkMetadata(chunkIndex: index))
            })
        RAGService.deferEnrichment(of: notHereYet.id, in: library.id, readInPieces: true)
        RAGService.deferEnrichment(of: scan.id, in: library.id, readInPieces: true)
        RAGService.deferEnrichment(of: empty.id, in: library.id, readInPieces: true)

        try await finishTheWaitingWork(of: scan.id, by: engine)
        try await finishTheWaitingWork(of: empty.id, by: engine)

        let stored = try await store.chunkCount(forDocument: scan.id)
        XCTAssertEqual(stored, 2, "an overview of a wordless scan was stored")
        let waiting = RAGService.deferredEnrichments().map(\.document)
        XCTAssertFalse(waiting.contains(scan.id))
        XCTAssertFalse(waiting.contains(empty.id), "a document with no passages waits for good")
        XCTAssertTrue(waiting.contains(notHereYet.id), "one whose passages aren't here yet was given up")
    }

    /// Off the saved list for a while, as a document another device is still sending can be, it is done when it is back.
    func testADocumentNoListNamesLeavesWithoutBeingRecordedAsDone() async throws {
        let (engine, library) = try await engineWithALibrary()
        let away = UUID()
        RAGService.deferEnrichment(of: away, in: library.id, readInPieces: true)
        await runTheWaitingWork(by: engine) { !RAGService.deferredEnrichments().contains { $0.document == away } }
        XCTAssertFalse(RAGService.deferredEnrichments().contains { $0.document == away })
        XCTAssertFalse(isDone(away), "nothing was done for it")
    }

    func testADeletedDocumentLeavesTheListOfThoseDone() async throws {
        let (engine, library) = try await engineWithALibrary()
        let document = listed("deleted-later", passages: 1, in: library.id, of: engine)
        await engine.saveDocumentsToDisk()
        let away = UUID()
        UserDefaults.standard.set([document.id.uuidString, away.uuidString], forKey: RAGService.enrichedFromSampleKey)

        engine.deferEnrichmentMissedByFilesReadInPieces()
        XCTAssertTrue(isDone(document.id), "a listed document was forgotten")
        try await engine.removeDocument(document)
        engine.deferEnrichmentMissedByFilesReadInPieces()
        XCTAssertFalse(isDone(document.id), "a deleted document stays on the list for good")
        XCTAssertTrue(isDone(away), "one that isn't recorded as deleted can come back")
    }

    // MARK: - Helpers

    private func loadedEngine() async throws -> RAGService {
        let engine = RAGService()
        for _ in 0..<600 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(50)) }
        guard engine.hasLoadedDocumentsFromDisk else { throw XCTSkip("the document list wasn't read in 30 seconds") }
        return engine
    }

    /// An engine with a library of its own, on the plan with room for it, and the app's lists put back afterwards.
    private func engineWithALibrary() async throws -> (RAGService, KnowledgeContainer) {
        let heat = ProcessInfo.processInfo.thermalState
        try XCTSkipIf(heat == .serious || heat == .critical, "the waiting work is held off while the device is hot")
        keepTheAppsSavedImportQueue()
        let tierKey = "entitlement.activeTier"
        let tier = UserDefaults.standard.string(forKey: tierKey)
        let waiting = UserDefaults.standard.stringArray(forKey: RAGService.deferredEnrichmentKey)
        let done = UserDefaults.standard.stringArray(forKey: RAGService.enrichedFromSampleKey)
        addTeardownBlock { @MainActor in
            UserDefaults.standard.set(tier, forKey: tierKey)
            UserDefaults.standard.set(waiting, forKey: RAGService.deferredEnrichmentKey)
            UserDefaults.standard.set(done, forKey: RAGService.enrichedFromSampleKey)
        }
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        UserDefaults.standard.removeObject(forKey: RAGService.deferredEnrichmentKey)
        let engine = try await loadedEngine()
        // The app these tests run in starts a run of its own at launch, and only one goes on at a time. A run that ends
        // starts the presented engine's.
        let presented = RAGService.activePresentedInstance
        RAGService.activePresentedInstance = engine
        addTeardownBlock { @MainActor in RAGService.activePresentedInstance = presented }
        let library = try engine.containerService.createContainer(name: "In pieces \(UUID().uuidString.prefix(8))")
        let id = library.id
        // Before the block above: they run last first.
        addTeardownBlock { @MainActor [engine] in
            for document in engine.documents where document.containerId == id {
                try? await engine.removeDocument(document)
            }
            engine.containerService.deleteContainer(id: id)
        }
        return (engine, library)
    }

    /// A document with this many passages by its record, on the engine's list.
    private func listed(_ name: String, passages: Int, in library: UUID, of engine: RAGService) -> Document {
        let document = Document(
            filename: "\(name)-\(UUID().uuidString.prefix(6)).pdf", fileURL: URL(fileURLWithPath: "/tmp/\(name).pdf"),
            contentType: .pdf, totalChunks: passages, containerId: library)
        engine.listImportedDocument(document)
        return document
    }

    nonisolated private func isDone(_ document: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: RAGService.enrichedFromSampleKey) ?? []).contains(document.uuidString)
    }

    /// Starts the waiting work and waits until its lists, which the app's settings hold, are as they should be.
    private func runTheWaitingWork(by engine: RAGService, until isAsItShouldBe: @escaping @Sendable () -> Bool) async {
        guard !isAsItShouldBe() else { return }
        let changed = expectation(forNotification: UserDefaults.didChangeNotification, object: nil) { _ in
            isAsItShouldBe()
        }
        // More than one change can find it so.
        changed.assertForOverFulfill = false
        engine.runDeferredEnrichmentsIfNeeded()
        // The Simulator can have the Mac's own model, and each overview is then written for real.
        await fulfillment(of: [changed], timeout: 180)
    }

    private func finishTheWaitingWork(
        of document: UUID, by engine: RAGService, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        await runTheWaitingWork(by: engine) { [self] in isDone(document) }
        XCTAssertTrue(isDone(document), "the waiting work wasn't done", file: file, line: line)
    }

    /// The two counts come from the waiting work alone for a file read in pieces (`RAGService.learnWords`), as the name
    /// does. The words themselves are checked only where the system tells nouns and verbs apart, since the vocabulary
    /// keeps nothing else: the iOS 27 Simulator has no such model and learns none from any document, where a Mac does
    /// (measured 2026-12-25). Xcode Cloud's lists the scheme and tags no word with it, so a word is tried.
    private func assertItsWordsWereLearned(_ library: UUID, file: StaticString = #filePath, line: UInt = #line) async {
        let vocabulary = await ContainerVocabularyService.shared.vocabulary(for: library)
        XCTAssertEqual(vocabulary.documentCount, 1, "documents in the vocabulary", file: file, line: line)
        XCTAssertGreaterThan(vocabulary.chunkCount, 0, "passages in the vocabulary", file: file, line: line)
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        let sentence = "The pump moves water."
        tagger.string = sentence
        if let word = sentence.range(of: "pump"), tagger.tag(at: word.lowerBound, unit: .word, scheme: .lexicalClass).0 == .noun {
            XCTAssertGreaterThan(vocabulary.termFrequencies["pump"] ?? 0, 0, "vocabulary", file: file, line: line)
        }
        let names = await GazetteerService.shared.matchingTerms(for: "Where is the QBX7 kept?").map(\.term)
        XCTAssertTrue(names.contains("QBX7"), "names: \(names)", file: file, line: line)
    }

    /// A PDF of these pages with comment lines before its ending, which a reader skips, to make it larger than `bytes`.
    private static func pdf(pages: [String], over bytes: Int) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        for page in pages {
            context.beginPDFPage(nil)
            let text = NSAttributedString(
                string: page, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let frame = CTFramesetterCreateFrame(
                CTFramesetterCreateWithAttributedString(text), CFRange(),
                CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
        }
        context.closePDF()
        var file = data as Data
        let ending = try XCTUnwrap(file.range(of: Data("startxref".utf8), options: .backwards)).lowerBound
        let last = Data(file[ending...])
        let comment = Data("%".utf8) + Data(repeating: UInt8(ascii: "x"), count: 1_022) + Data("\n".utf8)
        file.append(Data("\n".utf8))
        while file.count <= bytes { file.append(comment) }
        file.append(last)
        return file
    }
}
