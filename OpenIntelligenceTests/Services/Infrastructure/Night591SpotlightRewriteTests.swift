//
//  Night591SpotlightRewriteTests.swift
//  OpenIntelligenceTests
//
//  The first launch of 5.9.1 writes every library's and document's Spotlight entry again. Through the first 5.9.1 builds
//  it read every document's first lines before it wrote anything, began again when it was cut short, ran once per
//  window, and wrote back the entry of a document deleted meanwhile, which never expires. The background task refreshed
//  the old entries without it, a list of libraries that couldn't be read ended it as done, one document this version
//  can't read hid the others from it, and an undone deletion left its document out. The rest of a run the time limit cut
//  off waited for another launch though a window had asked for it. The records and the index are stand-ins here; not
//  covered: Spotlight itself, the background task's own time limit, and a Mac, where the run would
//  also remove the person's own activities.
//

import CoreSpotlight
import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591SpotlightRewriteTests: XCTestCase {
    private let suite = "Night591SpotlightRewriteTests"
    private var defaults: UserDefaults!
    private var library: KnowledgeContainer!
    /// What the document list on disk holds, a batch and a half of documents.
    private var listed: [Document] = []
    private var written: [[String]] = []
    private var removed: [String] = []
    /// The run a test stops, and one that asks while it is under way.
    private var stopped: Task<Void, Never>?
    private var second: Task<Void, Never>?

    override func setUp() async throws {
        try skipWhereTheLibraryIsAPersons()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let home = KnowledgeContainer(name: "Home")
        library = home
        listed = (0..<(SpotlightIndexService.entriesPerWrite * 3 / 2)).map {
            Document(
                filename: "Lease \($0).txt",
                fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("Lease \($0).txt"),
                contentType: .text, containerId: home.id)
        }
    }

    override func tearDown() async throws {
        defaults?.removePersistentDomain(forName: suite)
    }

    /// `duringWrite` runs while the index takes a batch, with the number of batches it has taken before.
    private func makeService(
        duringWrite: @escaping @MainActor (SpotlightIndexService, Int) async throws -> Void = { _, _ in }
    ) -> SpotlightIndexService {
        let service = SpotlightIndexService()
        service.records = { [unowned self] in (libraries: [self.library!], documents: self.listed) }
        service.writeEntries = { [unowned self, unowned service] items in
            try await duringWrite(service, self.written.count)
            self.written.append(items.map { $0.uniqueIdentifier })
        }
        service.removeEntries = { [unowned self] identifiers in self.removed += identifiers }
        return service
    }

    private func identifier(_ document: Document) -> String { "document-\(document.id.uuidString)" }

    private var everyIdentifier: [String] {
        (["container-\(library.id.uuidString)"] + listed.map { identifier($0) }).sorted()
    }

    /// In the order the entries are written.
    private var inOrder: [Document] { listed.sorted { identifier($0) < identifier($1) } }

    func testEveryEntryIsWrittenOnceAndTheRunCountsAsDone() async throws {
        await makeService().rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.count, 2, "in batches")
        XCTAssertEqual(written.flatMap { $0 }, everyIdentifier)
        XCTAssertEqual(removed, [])
        XCTAssertTrue(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
        XCTAssertNil(defaults.string(forKey: SpotlightIndexService.rewrittenUpToKey))

        await makeService().rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.count, 2, "it ran again")
    }

    func testADocumentDeletedBeforeItsBatchIsNotWrittenBack() async throws {
        let deleted = try XCTUnwrap(inOrder.last)
        let service = makeService { _, batch in
            if batch == 0 { self.listed.removeAll { $0.id == deleted.id } }
        }
        await service.rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.flatMap { $0 }, everyIdentifier)
        XCTAssertFalse(written.flatMap { $0 }.contains(identifier(deleted)))
        XCTAssertTrue(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
    }

    /// The first is in the middle of being deleted, its entry gone and its record not yet. The second is gone from both.
    func testADocumentDeletedWhileItsBatchIsWrittenIsRemovedAgain() async throws {
        let halfway = inOrder[0]
        let gone = inOrder[1]
        let service = makeService { service, batch in
            guard batch == 0 else { return }
            service.deindexDocument(id: halfway.id)
            self.listed.removeAll { $0.id == gone.id }
        }
        await service.rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.first?.contains(identifier(halfway)), true, "it was written before it was removed")
        XCTAssertEqual(removed.sorted(), [identifier(halfway), identifier(gone)].sorted())
    }

    /// A batch still to come, with the record still listed.
    func testADocumentBeingDeletedIsLeftOutOfALaterBatch() async throws {
        let halfway = try XCTUnwrap(inOrder.last)
        let service = makeService { service, batch in
            if batch == 0 { service.deindexDocument(id: halfway.id) }
        }
        await service.rewriteEntriesOnce(defaults: defaults)
        XCTAssertFalse(written.flatMap { $0 }.contains(identifier(halfway)))
        XCTAssertEqual(removed, [])
    }

    func testARunCutShortGoesOnWhereItStopped() async throws {
        let all = everyIdentifier
        let first = makeService { _, batch in
            if batch == 1 { throw CocoaError(.fileWriteUnknown) }
        }
        await first.rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.count, 1)
        XCTAssertFalse(defaults.bool(forKey: SpotlightIndexService.rewrittenKey), "it isn't finished")
        XCTAssertEqual(defaults.string(forKey: SpotlightIndexService.rewrittenUpToKey), written.first?.last)

        await makeService().rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.flatMap { $0 }, all, "each entry is written once over the two launches")
        XCTAssertTrue(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
    }

    /// Each window asks for the run when it opens. The second one here asks while the first batch is being written.
    func testASecondWindowDoesNotStartASecondRun() async throws {
        let all = everyIdentifier
        let service = makeService { service, _ in
            guard self.second == nil else { return }
            self.second = Task { await service.rewriteEntriesOnce(defaults: self.defaults) }
            try await Task.sleep(for: .milliseconds(100))
        }
        await service.rewriteEntriesOnce(defaults: defaults)
        XCTAssertNotNil(second)
        await second?.value
        XCTAssertEqual(written.flatMap { $0 }, all)
    }

    /// The app opens while the background task's run is under way, and that run's time is up then. The window's call used
    /// to return at once, so only the first batch was written.
    func testAWindowGoesOnWithARunTheTimeLimitCutOff() async throws {
        let all = everyIdentifier
        let service = makeService { service, batch in
            guard batch == 0 else { return }
            self.second = Task { await service.rewriteEntriesOnce(defaults: self.defaults) }
            try await Task.sleep(for: .milliseconds(100))
            self.stopped?.cancel()
        }
        stopped = Task { await service.refreshInBackground(defaults: self.defaults) }
        await stopped?.value
        await second?.value
        XCTAssertEqual(written.count, 2)
        XCTAssertEqual(written.flatMap { $0 }, all, "each entry is written once, by the two runs together")
        XCTAssertTrue(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
    }

    /// The first lines of a whole batch used to be read after the time was up, and the batch written.
    func testTheTimeLimitStopsARunBetweenTwoDocumentsTexts() async throws {
        let service = makeService()
        service.records = { [unowned self] in
            // Runs once the run first waits for something, which is the text of its first document.
            Task { self.stopped?.cancel() }
            return (libraries: [self.library!], documents: self.listed)
        }
        stopped = Task { await service.refreshInBackground(defaults: self.defaults) }
        await stopped?.value
        XCTAssertEqual(written, [])
        XCTAssertNil(defaults.string(forKey: SpotlightIndexService.rewrittenUpToKey))
        XCTAssertFalse(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
    }

    /// A list that can't be read comes back empty, and that isn't every document deleted.
    func testAListThatCantBeReadHalfwayRemovesNothing() async throws {
        let service = makeService { _, batch in
            if batch == 0 { self.listed = [] }
        }
        await service.rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(removed, [])
        XCTAssertFalse(defaults.bool(forKey: SpotlightIndexService.rewrittenKey), "the rest is still to be written")
    }

    /// There is always a library, so none means the list couldn't be read: at the start, and after the first batch.
    func testLibrariesThatCantBeReadLeaveTheRunUnfinished() async throws {
        let home: KnowledgeContainer = library
        var libraries: [KnowledgeContainer] = []
        let service = makeService { _, batch in
            if batch == 0 { libraries = [] }
        }
        service.records = { [unowned self] in (libraries: libraries, documents: self.listed) }
        await service.rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written, [])
        XCTAssertFalse(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
        XCTAssertNil(defaults.string(forKey: SpotlightIndexService.rewrittenUpToKey))

        libraries = [home]
        await service.rewriteEntriesOnce(defaults: defaults)
        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(removed, [])
        XCTAssertFalse(defaults.bool(forKey: SpotlightIndexService.rewrittenKey), "the rest is still to be written")
        XCTAssertEqual(defaults.string(forKey: SpotlightIndexService.rewrittenUpToKey), written.first?.last)
    }

    // MARK: - The background task

    /// A refresh keeps what an entry carries, so after an update it kept 5.9's app items until the app was opened.
    func testTheBackgroundTaskRewritesBeforeItRefreshes() async throws {
        let service = makeService()
        let write = service.writeEntries
        var updates: [Bool] = []
        service.writeEntries = { items in
            updates.append(items.contains { $0.isUpdate })
            try await write(items)
        }
        await service.refreshInBackground(defaults: defaults)
        XCTAssertEqual(updates, [false, false, true, true], "each entry is written whole before any is updated")
        XCTAssertEqual(written.prefix(2).flatMap { $0 }, everyIdentifier)
        XCTAssertTrue(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))

        updates = []
        await service.refreshInBackground(defaults: defaults)
        XCTAssertEqual(updates, [true, true], "the rewrite ran again")
    }

    func testARewriteTheTimeLimitStopsGoesOnAtTheNextTask() async throws {
        let all = everyIdentifier
        var task: Task<Void, Never>?
        let service = makeService { _, _ in task?.cancel() }
        task = Task { await service.refreshInBackground(defaults: self.defaults) }
        await task?.value
        XCTAssertEqual(written.count, 1, "it went on after its time was up")
        XCTAssertFalse(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
        XCTAssertEqual(defaults.string(forKey: SpotlightIndexService.rewrittenUpToKey), written.first?.last)

        await makeService().refreshInBackground(defaults: defaults)
        XCTAssertEqual(written.prefix(2).flatMap { $0 }, all)
        XCTAssertTrue(defaults.bool(forKey: SpotlightIndexService.rewrittenKey))
    }

    // MARK: - What the records list

    /// Puts a list with one entry this version can't read in the app's place for the length of `read`.
    private func withAnUnreadableEntry<Entry: Encodable>(in list: [Entry], at url: URL, read: () throws -> Void) throws {
        let folder = UnreadableList.folder
        let kept = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        let saved = try? Data(contentsOf: url)
        defer {
            if let saved { try? saved.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(list))
        var entries = try XCTUnwrap(encoded as? [[String: Any]])
        entries[1]["id"] = "an id from a later version"
        try JSONSerialization.data(withJSONObject: entries).write(to: url)
        try read()
    }

    /// Siri, Shortcuts and Spotlight read these two lists. Through 5.9 one such entry emptied them.
    func testAnEntryThatCantBeReadHidesOnlyItself() throws {
        let documents = Array(listed.prefix(3))
        try withAnUnreadableEntry(in: documents, at: AppSupportPaths.documentsMetadataURL()) {
            XCTAssertEqual(OIDocumentEntityQuery.loadDocumentRecords().map(\.id), [documents[0].id, documents[2].id])
        }
        let libraries = ["Home", "Work", "Taxes"].map { KnowledgeContainer(name: $0) }
        try withAnUnreadableEntry(in: libraries, at: AppSupportPaths.containersListURL()) {
            XCTAssertEqual(OILibraryEntityQuery.loadContainers().map(\.id), [libraries[0].id, libraries[2].id])
        }
    }

    /// A document in its undo seconds isn't among the records, so a list written then has lost it.
    func testAnUndoneDeletionIsListedAgain() async throws {
        let shared = SpotlightIndexService.shared
        let records = shared.records
        let writeEntries = shared.writeEntries
        let removeEntries = shared.removeEntries
        addTeardownBlock { @MainActor in
            shared.records = records
            shared.writeEntries = writeEntries
            shared.removeEntries = removeEntries
        }
        let engine = RAGService()
        engine.asksThroughRelay = true
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        let home = try XCTUnwrap(engine.containerService.activeContainer)
        let document = Document(
            filename: "Lease.txt", fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("Lease.txt"),
            contentType: .text, totalChunks: 3, containerId: home.id)
        engine.documents.append(document)
        addTeardownBlock { @MainActor in engine.documents.removeAll { $0.id == document.id } }
        shared.records = {
            let hidden = PendingDocumentRemovalLedger.allIds()
            return (libraries: [home], documents: [document].filter { !hidden.contains($0.id) })
        }
        shared.writeEntries = { items in self.written.append(items.map { $0.uniqueIdentifier }) }
        shared.removeEntries = { _ in }

        let removal = try XCTUnwrap(engine.scheduleRemoval(of: [document], window: .seconds(60)))
        await shared.reindexFromStoredRecords(documentIds: [document.id])
        XCTAssertFalse(written.flatMap { $0 }.contains(identifier(document)), "it is out of the records, or this shows nothing")
        XCTAssertTrue(engine.undoRemoval(removal))
        for _ in 0..<100 where written.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(written.flatMap { $0 }, [identifier(document)])
    }
}
