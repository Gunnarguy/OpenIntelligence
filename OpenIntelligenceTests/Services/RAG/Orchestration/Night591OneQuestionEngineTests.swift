//
//  Night591OneQuestionEngineTests.swift
//  OpenIntelligenceTests
//
//  A question from Siri or Shortcuts runs on an engine made for it. Through 5.9, with the app closed, that engine also
//  read the saved imports back and started the rebuilds among them, and the system's card for the action said only "5%
//  completed", so a question looked like an import (found 2026-12-24). The other actions that add nothing did the same.
//  Covers what an engine starts by itself, the rebuild it leaves to the app, the index it doesn't search because another
//  model made it, what an action says about the saved imports, and what the card is told; not covered: a library that
//  translates before it is indexed, how the system draws the card, the checks three seconds after
//  launch and after a switch of library, a saved queue iCloud has taken off the device, and a Mac, where the suite would
//  save over the person's own import queue.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591OneQuestionEngineTests: XCTestCase {
    private var file: URL!
    private var holder: RAGService?
    /// Whether an action's engine carried its mark when its own work could begin.
    private var markedInTime: Bool?

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            keepTheAppsSavedImportQueue()
            holder = RAGService.activePresentedInstance
            RAGService.activePresentedInstance = nil
            file = FileManager.default.temporaryDirectory.appendingPathComponent("Night591-\(UUID().uuidString).txt")
            try Data("A note that was importing when the app closed.".utf8).write(to: file)
        #endif
    }

    override func tearDown() async throws {
        guard file != nil else { return }
        RAGService.activePresentedInstance = holder
        holder = nil
        try? FileManager.default.removeItem(at: file)
    }

    private func encodedQueue(_ items: [IngestionItem]) throws -> Data {
        try JSONEncoder().encode(
            RAGService.PersistedIngestionQueueState(
                items: items,
                contexts: items.map { RAGService.PersistedIngestionContext(id: $0.id, context: .userInitiated) },
                tombstones: [], updatedAt: Date()))
    }

    private func saveQueue(_ items: [IngestionItem]) throws {
        try encodedQueue(items).write(to: AppSupportPaths.ingestionQueueURL(), options: .atomic)
    }

    /// Saves an import cut short halfway, as the last run of the app left it.
    private func saveAnInterruptedImport() throws -> UUID {
        let item = IngestionItem(url: file, stage: .embedding)
        try saveQueue([item])
        return item.id
    }

    /// Whether the engine reads the import back, which it does in its first moments or not at all.
    private func readsBack(_ id: UUID, _ engine: RAGService, within seconds: Double) async throws -> Bool {
        for _ in 0..<Int(seconds * 10) {
            if engine.ingestionItems.contains(where: { $0.id == id }) { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// The control comes last: a queue no engine can read would make the first check pass by itself.
    func testAQuestionsEngineLeavesTheSavedImportsAlone() async throws {
        let id = try saveAnInterruptedImport()
        let question = RAGService()
        question.asksThroughRelay = true
        let wasRead = try await readsBack(id, question, within: 3)
        XCTAssertFalse(wasRead, "a question read the interrupted import back")
        XCTAssertNil(RAGService.activePresentedInstance, "a question's engine stands in for the app's")

        let other = RAGService()
        defer { other.ingestionItems = [] }
        let isRead = try await readsBack(id, other, within: 20)
        XCTAssertTrue(isRead, "no engine reads this queue, so the check above shows nothing")
        XCTAssertEqual(other.ingestionItems.first { $0.id == id }?.stage, .paused, "it waits for the person")
        XCTAssertTrue(RAGService.activePresentedInstance === other)
    }

    /// The app opened while an action's engine holds its place, set up as `AppServices` does it.
    func testTheAppsOwnEngineReadsThemAtItsNextLaunch() async throws {
        let id = try saveAnInterruptedImport()
        let action = RAGService()
        action.asksThroughRelay = true
        RAGService.activePresentedInstance = action

        let app = RAGService()
        RAGService.activePresentedInstance = app
        app.isTheAppsEngine = true
        defer { app.ingestionItems = [] }

        let isRead = try await readsBack(id, app, within: 20)
        XCTAssertTrue(isRead, "the interrupted import is offered nowhere")
        XCTAssertFalse(action.ingestionItems.contains { $0.id == id })
    }

    private final class StandInModel: LLMService {
        var toolHandler: RAGToolHandler?
        var isAvailable: Bool { true }
        var modelName: String { "Stand-in" }
        func generate(prompt: String, context: String?, config: InferenceConfig) async throws -> LLMResponse {
            throw LLMError.modelUnavailable
        }
    }

    /// An engine starts its own work as soon as the step that makes it ends, so it has to be marked in that step. The
    /// task here is queued right behind the engine's own.
    func testAnActionMarksItsEngineBeforeItStartsAnything() async throws {
        AskActionRunner.makeEngine = {
            let engine = RAGService(llmService: StandInModel())
            Task { @MainActor in self.markedInTime = engine.asksThroughRelay }
            return engine
        }
        addTeardownBlock { @MainActor in AskActionRunner.makeEngine = { RAGService() } }

        // It names a document no library has, so it ends before a model is asked.
        _ = try? await AskActionRunner.ask("How much is the rent?", mode: .standard, documentIds: [UUID()])
        for _ in 0..<50 where markedInTime == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(markedInTime, true)
    }

    // MARK: - The actions that ask no question

    /// List Documents, Find Passages, Check a Claim, Check Import Status, Delete Documents and the two conversation
    /// actions take their engine from here. An action that adds a file reads the imports back, and is the control.
    func testTheOtherActionsLeaveTheSavedImportsAloneToo() async throws {
        let id = try saveAnInterruptedImport()
        let made = IntentSupport.engineForOneAction()
        XCTAssertTrue(made.asksThroughRelay)
        XCTAssertNil(made._llmService.toolHandler, "the two would keep each other in memory")
        let wasRead = try await readsBack(id, made, within: 3)
        XCTAssertFalse(wasRead, "an action that adds nothing read the interrupted import back")
        XCTAssertNil(RAGService.activePresentedInstance, "it stands in for the app's")

        let adding = IntentSupport.engine()
        defer { adding.ingestionItems = [] }
        XCTAssertFalse(adding.asksThroughRelay)
        let isRead = try await readsBack(id, adding, within: 20)
        XCTAssertTrue(isRead, "no engine reads this queue, so the check above shows nothing")
        XCTAssertTrue(IntentSupport.engineForOneAction() === adding, "with an engine in place, that one is used")
    }

    /// Through 5.9 a question about an image ran on the chat's engine, whose consent sheet only the chat shows.
    func testAQuestionAboutAnImageHasAMarkedEngineOfItsOwn() async throws {
        try saveQueue([])
        let app = RAGService(llmService: StandInModel())
        app.isTheAppsEngine = true
        RAGService.activePresentedInstance = app
        var made: [RAGService] = []
        AskActionRunner.makeEngine = {
            let engine = RAGService(llmService: StandInModel())
            made.append(engine)
            Task { @MainActor in self.markedInTime = engine.asksThroughRelay }
            return engine
        }
        addTeardownBlock { @MainActor in AskActionRunner.makeEngine = { RAGService() } }

        _ = try? await ImageQuestion.ask("What is the total?", imageText: "Total: 40 dollars", topK: 3)
        XCTAssertEqual(made.count, 1)
        let asked = try XCTUnwrap(made.first)
        XCTAssertFalse(asked === app)
        XCTAssertTrue(asked.asksThroughRelay)
        XCTAssertEqual(markedInTime, true, "it was marked after its own work could begin")
        XCTAssertNil(asked._llmService.toolHandler)
    }

    /// The relay is busy with another sheet, so this request is given up at once, as one no window shows is after 15
    /// seconds.
    func testARequestNobodySeesSavesNoChoice() async throws {
        func record() -> CloudTransmissionRecord {
            CloudTransmissionRecord(
                provider: .applePCC, modelName: "Apple Private Cloud Compute", promptPreview: "What is the total?",
                promptCharacterCount: 18, contextChunkCount: 1, contextHashes: [], estimatedBytes: 1_000)
        }
        let engine = IntentSupport.engineForOneAction()
        let before = engine.cloudConsent[.applePCC] ?? .notDetermined
        engine.setCloudConsentState(.notDetermined, for: .applePCC)
        addTeardownBlock { @MainActor in engine.setCloudConsentState(before, for: .applePCC) }
        let relay = CloudConsentRelay.shared
        let other = record()
        relay.post(other, resolve: { _ in }, abandon: {})
        let window = CloudConsentTurn()
        window.opened(other.id)

        let asked = record()
        let decision = try await within { await engine.cloudConsentDecision(for: .applePCC, record: asked) }
        await relay.decide(other.id, .allowOnce)
        withExtendedLifetime(window) {}
        XCTAssertEqual(decision, .deny, "the question goes on without Private Cloud Compute")
        XCTAssertNotNil(RAGService.unseenConsentRequests.remove(asked.id), "it would be told the person said no")
        XCTAssertNil(engine.pendingCloudConsent)
        XCTAssertEqual(engine.cloudConsent[.applePCC] ?? .notDetermined, .notDetermined, "a choice was saved")
    }

    // MARK: - A library that needs a rebuild

    /// An engine made for one action, with a library of its own that lists one document. The library goes with the test.
    private func engineWithALibrary(embeddingDim: Int = 384) async throws -> (engine: RAGService, library: UUID) {
        let engine = IntentSupport.engineForOneAction()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
        let tierKey = "entitlement.activeTier"
        let savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        addTeardownBlock { UserDefaults.standard.set(savedTier, forKey: tierKey) }
        let library = try engine.containerService.createContainer(
            name: "One action \(UUID().uuidString.prefix(8))", embeddingDim: embeddingDim
        ).id
        // A rebuild that is asked for stays in the list these tests read.
        engine.suppressReembedKicks = true
        addTeardownBlock { @MainActor in
            engine.asksThroughRelay = true
            engine.pendingReembedContainerIds = []
            engine.documents.removeAll { $0.containerId == library }
            engine.containerService.deleteContainer(id: library)
            Self.forgetTheModel(of: library)
            for key in [
                RAGService.olderVectorsKey(library), RAGService.modelCheckedWholeKey(library), Self.checkKey(library),
            ] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        engine.documents.append(
            Document(
                filename: "Lease.txt", fileURL: file, fileHash: "lease-hash", contentType: .text, totalChunks: 3,
                containerId: library))
        return (engine, library)
    }

    private static func checkKey(_ library: UUID) -> String { "storedVectorModelCheck.\(library.uuidString)" }

    /// Lists one more document in the library.
    private func listAnother(in library: UUID, of engine: RAGService) -> UUID {
        let document = Document(
            filename: "Receipt.txt", fileURL: file, contentType: .text, totalChunks: 1, containerId: library)
        engine.documents.append(document)
        return document.id
    }

    private static func forgetTheModel(of library: UUID) {
        var recorded = UserDefaults.standard.dictionary(forKey: EmbeddingModelRecord.defaultsKey) ?? [:]
        recorded[library.uuidString] = nil
        UserDefaults.standard.set(recorded, forKey: EmbeddingModelRecord.defaultsKey)
    }

    /// Vectors another model wrote, and a library with no record of its pipeline. Asked again without the mark, the same
    /// engine is the app's kind and still finds the rebuild to do.
    func testAnActionLeavesARebuildForTheAppToFind() async throws {
        let (engine, library) = try await engineWithALibrary()
        func current() throws -> KnowledgeContainer {
            try XCTUnwrap(engine.containerService.containers.first { $0.id == library })
        }
        for stored in ["an-older-pipeline", nil] {
            var older = try current()
            older.embeddingFingerprint = stored
            engine.containerService.updateContainer(older)
            Self.forgetTheModel(of: library)
            engine.pendingReembedContainerIds = []

            engine.asksThroughRelay = true
            let used = await engine.resolveEmbeddingContext(preferredContainerId: library)
            XCTAssertEqual(used.containerId, library)
            XCTAssertEqual(try current().embeddingFingerprint, stored, "the app can no longer tell the index is old")
            XCTAssertNil(EmbeddingModelRecord.recorded(for: library))
            XCTAssertFalse(engine.pendingReembedContainerIds.contains(library), "an action asked for a rebuild")
            XCTAssertFalse(engine.librariesNeedingIndexRebuild.contains(library))

            engine.asksThroughRelay = false
            _ = await engine.resolveEmbeddingContext(preferredContainerId: library)
            XCTAssertNotEqual(try current().embeddingFingerprint, stored)
            XCTAssertTrue(engine.pendingReembedContainerIds.contains(library), "the app doesn't see the rebuild")
        }
    }

    /// Vectors of another size can't be searched, and the app clears them for the rebuild. An action keeps them.
    func testAnActionNeverClearsAnIndex() async throws {
        let (engine, library) = try await engineWithALibrary(embeddingDim: 512)
        let text = "The rent is due on the fifth."
        let passage = DocumentChunk(
            documentId: UUID(), content: text, embedding: [Float](repeating: 0.1, count: 512),
            metadata: ChunkMetadata(
                chunkIndex: 0, pageNumber: 1, sectionTitle: nil, keywords: [], hasNumericData: false,
                hasListStructure: false, wordCount: 7, characterCount: text.count))
        let store = try await engine.dbForContainer(library)
        try await store.storeBatch(chunks: [passage])
        try await store.persist()

        let used = await engine.resolveEmbeddingContext(preferredContainerId: library)
        XCTAssertNotEqual(used.dimension, 512, "this model writes 512 numbers, so nothing here needs a rebuild")
        XCTAssertEqual(engine.containerService.containers.first { $0.id == library }?.embeddingDim, 512)
        XCTAssertFalse(engine.pendingReembedContainerIds.contains(library))
        let kept = try await engine.dbForContainer(library).count()
        XCTAssertEqual(kept, 1, "an action cleared the index")

        engine.asksThroughRelay = false
        _ = await engine.resolveEmbeddingContext(preferredContainerId: library)
        XCTAssertTrue(engine.pendingReembedContainerIds.contains(library), "the app doesn't see the rebuild")
        XCTAssertEqual(engine.containerService.containers.first { $0.id == library }?.embeddingDim, used.dimension)
    }

    /// The app's own engine, asked by an action before its document list is read. Every library looks empty then, so it
    /// recorded the new model and queued nothing, and no later check found a rebuild to do.
    func testTheAppRecordsNoNewModelBeforeItsListIsRead() async throws {
        let (engine, library) = try await engineWithALibrary()
        engine.asksThroughRelay = false
        let documents = engine.documents
        addTeardownBlock { @MainActor in engine.hasAppliedLoadedDocuments = true }
        for stored in ["an-older-pipeline", nil] {
            try setPipeline(stored, of: library, in: engine)
            Self.forgetTheModel(of: library)
            engine.pendingReembedContainerIds = []
            engine.hasAppliedLoadedDocuments = false
            engine.documents = []
            _ = await engine.resolveEmbeddingContext(preferredContainerId: library)
            let early = engine.containerService.containers.first { $0.id == library }
            XCTAssertEqual(early?.embeddingFingerprint, stored, "it recorded the new pipeline")
            XCTAssertNil(EmbeddingModelRecord.recorded(for: library), "it recorded the new model")

            engine.documents = documents
            engine.hasAppliedLoadedDocuments = true
            _ = await engine.resolveEmbeddingContext(preferredContainerId: library)
            XCTAssertTrue(engine.pendingReembedContainerIds.contains(library), "the rebuild never comes")
        }
    }

    /// The same with vectors of another size, whose store the app clears for the rebuild that follows.
    func testTheAppClearsNoIndexBeforeItsListIsRead() async throws {
        let (engine, library) = try await engineWithALibrary(embeddingDim: 512)
        try await add("The rent is due on the fifth.", vector: [Float](repeating: 0.1, count: 512), to: library, in: engine)
        engine.asksThroughRelay = false
        let documents = engine.documents
        engine.hasAppliedLoadedDocuments = false
        engine.documents = []
        _ = await engine.resolveEmbeddingContext(preferredContainerId: library)
        engine.documents = documents
        engine.hasAppliedLoadedDocuments = true
        XCTAssertEqual(engine.containerService.containers.first { $0.id == library }?.embeddingDim, 512)
        let kept = try await engine.dbForContainer(library).count()
        XCTAssertEqual(kept, 1, "the index was cleared with no rebuild to follow")
    }

    // MARK: - An index another model made

    private static let longPassage =
        "The tenant pays the rent on the fifth day of each month, by bank transfer, and gets a receipt from the landlord "
        + "within a week of the payment."

    /// The vector the search model itself writes for `longPassage`. The library's record names that model from here on.
    private func liveVector(for library: UUID, in engine: RAGService) async throws -> [Float] {
        let service = await engine.resolveEmbeddingContext(preferredContainerId: library).service
        EmbeddingModelRecord.record(service.modelRevision, for: library)
        let vectors = try await service.generateEmbeddings(for: [Self.longPassage])
        let live = try XCTUnwrap(vectors.first)
        try XCTSkipIf(!EmbeddingVectorCheck.isUsable(live), "this Simulator's model writes zero vectors")
        return live
    }

    private static let notUpToDate =
        "This library's search index isn't up to date, so it can't be searched yet. Open the library in OpenIntelligence, "
        + "which brings it up to date, then ask again when that's done."

    /// A passage in the library's store. With no document given it is the listed one's.
    private func add(
        _ text: String, vector: [Float], of document: UUID? = nil, to library: UUID, in engine: RAGService
    ) async throws {
        let listed = try XCTUnwrap(engine.documents.first { $0.containerId == library }).id
        let passage = DocumentChunk(
            documentId: document ?? listed, content: text, embedding: vector,
            metadata: ChunkMetadata(chunkIndex: 0, pageNumber: 1, wordCount: 7, characterCount: text.count))
        let store = try await engine.dbForContainer(library)
        try await store.storeBatch(chunks: [passage])
        try await store.persist()
    }

    private func setPipeline(_ stored: String?, of library: UUID, in engine: RAGService) throws {
        var changed = try XCTUnwrap(engine.containerService.containers.first { $0.id == library })
        changed.embeddingFingerprint = stored
        engine.containerService.updateContainer(changed)
        engine.vectorsFoundToMatch = [:]
    }

    /// Through the first 5.9.1 builds an action searched these vectors with the new model's and answered from what came up.
    func testAnActionStopsAtAnIndexAnotherModelMade() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary()
        for stored in ["an-older-pipeline", nil] {
            try setPipeline(stored, of: library, in: engine)
            Self.forgetTheModel(of: library)
            let empty = await engine.outdatedIndexReason(for: library, again: "ask")
            XCTAssertNil(empty, "a library with no passages says something else")
        }
        try await add("The rent is due on the fifth.", vector: [Float](repeating: 0.1, count: 384), to: library, in: engine)
        for stored in ["an-older-pipeline", nil] {
            try setPipeline(stored, of: library, in: engine)
            Self.forgetTheModel(of: library)
            let used = await engine.resolveEmbeddingContext(preferredContainerId: library)
            XCTAssertTrue(used.vectorsAreAnotherModels)
            let asked = await engine.outdatedIndexReason(for: library, again: "ask")
            XCTAssertEqual(asked, Self.notUpToDate)
            let searched = await engine.reasonNotToSearch(library, again: "search")
            XCTAssertEqual(searched, Self.notUpToDate.replacingOccurrences(of: "ask again", with: "search again"))
        }

        // The same model with another pipeline: older vectors, still in the space the question is in.
        EmbeddingModelRecord.record(EmbeddingService.sharedCoreMLProvider.modelRevision, for: library)
        try setPipeline("an-older-pipeline", of: library, in: engine)
        let sameModel = await engine.resolveEmbeddingContext(preferredContainerId: library)
        XCTAssertFalse(sameModel.vectorsAreAnotherModels)
        let searchable = await engine.reasonNotToSearch(library, again: "ask")
        XCTAssertNil(searchable)
    }

    /// The search failed with an error about vector sizes here.
    func testAnActionStopsAtVectorsOfAnotherSize() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary(embeddingDim: 512)
        try await add("The rent is due on the fifth.", vector: [Float](repeating: 0.1, count: 512), to: library, in: engine)
        let asked = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(asked, Self.notUpToDate)
        let kept = try await engine.dbForContainer(library).count()
        XCTAssertEqual(kept, 1)
    }

    /// The comparison reads every passage and embeds two of each document. A question resolves its library many times.
    func testAnActionComparesALibrarysVectorsOnce() async throws {
        let (engine, library) = try await engineWithALibrary()
        try await add("The rent is due on the fifth.", vector: [Float](repeating: 0.1, count: 384), to: library, in: engine)
        try setPipeline("an-older-pipeline", of: library, in: engine)
        Self.forgetTheModel(of: library)
        _ = await engine.resolveEmbeddingContext(preferredContainerId: library)
        XCTAssertEqual(engine.vectorsFoundToMatch, [library: false])

        // Another answer than a comparison would give, to see which one is used.
        engine.vectorsFoundToMatch = [library: true]
        let again = await engine.resolveEmbeddingContext(preferredContainerId: library)
        XCTAssertFalse(again.vectorsAreAnotherModels, "it compared them again")

        // The app's engine lives on while a sync or a rebuild changes them, so it compares each time.
        try setPipeline("an-older-pipeline", of: library, in: engine)
        Self.forgetTheModel(of: library)
        engine.vectorsFoundToMatch = [library: true]
        engine.asksThroughRelay = false
        _ = await engine.resolveEmbeddingContext(preferredContainerId: library)
        XCTAssertTrue(engine.pendingReembedContainerIds.contains(library))
        XCTAssertEqual(engine.vectorsFoundToMatch, [library: true])
    }

    /// The library's record names the new model as soon as its rebuild begins, so one that was cut short looked finished.
    /// Compares with the search model itself.
    func testAnActionStopsWhileARebuildForAnotherModelIsUnfinished() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary()
        let key = RAGService.olderVectorsKey(library)
        let checkKey = Self.checkKey(library)
        addTeardownBlock { @MainActor in engine.clearSelfHealingSuppression(for: library) }
        let text = Self.longPassage
        let live = try await liveVector(for: library, in: engine)
        let revision = EmbeddingService.sharedCoreMLProvider.modelRevision

        engine.modelChangeRebuildContainerIds.insert(library)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key), "it has to outlast the app")
        try await add(text, vector: live, to: library, in: engine)
        let done = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertNil(done, "every document has the live model's vectors")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: key), "it would be compared at every question")

        engine.modelChangeRebuildContainerIds.remove(library)
        engine.modelChangeRebuildContainerIds.insert(library)
        let waiting = listAnother(in: library, of: engine)
        try await add(text, vector: live.map { -$0 }, of: waiting, to: library, in: engine)
        let cutShort = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(cutShort, Self.notUpToDate)
        try saveQueue([row(library, hash: "lease-hash", rebuild: true)])
        let queued = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(
            queued,
            "This library's search index isn't finished. Open OpenIntelligence to finish it, then ask again when that's done.")

        // The app shows its Rebuild button for these two instead of starting one.
        let button =
            "This library's search index needs a rebuild before it can answer. Open the library in Documents and tap "
            + "Rebuild, then ask again when that's done."
        try saveQueue([])
        UserDefaults.standard.set("attempted|\(revision)", forKey: checkKey)
        let repairedOnce = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(repairedOnce, button)
        UserDefaults.standard.removeObject(forKey: checkKey)
        engine.suppressSelfHealing(for: [library])
        let stopped = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(stopped, button)

        try await engine.dbForContainer(library).deleteChunks(forDocument: waiting)
        try await add(text, vector: live, of: waiting, to: library, in: engine)
        engine.modelChangeRebuildContainerIds.remove(library)
        let ended = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertNil(ended, "the rebuild ended")
    }

    /// An iCloud library keeps the passages of a document it doesn't list, and a rebuild never reaches them. Both checks
    /// counted them, so one with an older model's vectors had every action refuse the library for good.
    func testAnUnlistedDocumentsPassagesDontStopAnAction() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary()
        let live = try await liveVector(for: library, in: engine)
        try await add(Self.longPassage, vector: live, to: library, in: engine)
        try await add(Self.longPassage, vector: live.map { -$0 }, of: UUID(), to: library, in: engine)
        UserDefaults.standard.set(true, forKey: RAGService.olderVectorsKey(library))
        let asked = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertNil(asked)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: RAGService.olderVectorsKey(library)))

        // The app's own check, which has passed nothing yet by these defaults.
        let suite = "Night591-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        UserDefaults.standard.set(true, forKey: RAGService.olderVectorsKey(library))
        let container = try XCTUnwrap(engine.containerService.containers.first { $0.id == library })
        let store = try await engine.dbForContainer(library)
        let records = try await store.passageRecords()
        XCTAssertEqual(records.count, 2)
        let acted = await engine.storedVectorsAreAnotherModels(in: container, db: store, records: records, defaults: defaults)
        XCTAssertFalse(acted, "it repairs a library that needs nothing")
        XCTAssertFalse(
            StoredVectorModelCheck.checkIsDue(
                library: library, revision: EmbeddingService.sharedCoreMLProvider.modelRevision, defaults: defaults),
            "it compared nothing, so the check above shows nothing")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: RAGService.olderVectorsKey(library)), "its note stays for good")
    }

    /// The library's record names an older model, and its vectors are the live one's, as iCloud brings them from a device
    /// that rebuilt it. One document's only passage is too short to compare, and that used to refuse the whole library.
    func testADocumentTooShortToCompareDoesNotStopAnAction() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary()
        let live = try await liveVector(for: library, in: engine)
        try await add(Self.longPassage, vector: live, to: library, in: engine)
        try await add("Paid.", vector: live, of: listAnother(in: library, of: engine), to: library, in: engine)
        for stored in ["an-older-pipeline", nil] {
            try setPipeline(stored, of: library, in: engine)
            Self.forgetTheModel(of: library)
            UserDefaults.standard.removeObject(forKey: Self.checkKey(library))
            let asked = await engine.outdatedIndexReason(for: library, again: "ask")
            XCTAssertNil(asked)
            let after = engine.containerService.containers.first { $0.id == library }
            XCTAssertEqual(after?.embeddingFingerprint, stored, "the app would make no check of its own")
            XCTAssertNil(EmbeddingModelRecord.recorded(for: library))
        }

        // One that can be compared, and fails.
        let older = listAnother(in: library, of: engine)
        try await add(Self.longPassage, vector: live.map { -$0 }, of: older, to: library, in: engine)
        engine.vectorsFoundToMatch = [:]
        UserDefaults.standard.removeObject(forKey: Self.checkKey(library))
        let refused = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(refused, Self.notUpToDate)
    }

    /// A rebuild for a new model that was cut short leaves documents no comparison can judge: one with only short passages,
    /// and all of them in a library that translates. The check called the library finished and they kept the old vectors.
    /// The person's Stop is on, so the check puts the Rebuild button up and nothing is rebuilt while this runs.
    func testWhatCannotBeComparedIsNotCalledFinishedAfterARebuildWasCutShort() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary()
        let key = RAGService.olderVectorsKey(library)
        let revision = EmbeddingService.sharedCoreMLProvider.modelRevision
        let suite = "Night591-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        engine.suppressSelfHealing(for: [library])
        addTeardownBlock { @MainActor in
            engine.clearSelfHealingSuppression(for: library)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let live = try await liveVector(for: library, in: engine)
        let service = await engine.resolveEmbeddingContext(preferredContainerId: library).service
        try await add(Self.longPassage, vector: live, to: library, in: engine)
        try await add("Paid.", vector: live.map { -$0 }, of: listAnother(in: library, of: engine), to: library, in: engine)
        let store = try await engine.dbForContainer(library)
        let records = try await store.passageRecords()
        func check() async throws -> Bool {
            engine.indexRepairsTriedThisLaunch.remove("model:\(library.uuidString)")
            engine.librariesNeedingIndexRebuild.remove(library)
            let container = try XCTUnwrap(engine.containerService.containers.first { $0.id == library })
            return await engine.storedVectorsAreAnotherModels(
                in: container, db: store, records: records, defaults: defaults)
        }

        UserDefaults.standard.set(true, forKey: key)
        let container = try XCTUnwrap(engine.containerService.containers.first { $0.id == library })
        let matches = await engine.documentsMatchLiveModel(in: container, service: service)
        XCTAssertEqual(matches, true, "an action still searches it")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key), "an action called the rebuild finished")
        let shortLeftOut = try await check()
        XCTAssertTrue(shortLeftOut)
        XCTAssertTrue(engine.librariesNeedingIndexRebuild.contains(library))
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key))
        XCTAssertTrue(StoredVectorModelCheck.checkIsDue(library: library, revision: revision, defaults: defaults))

        var translated = container
        translated.preferredTranslationLanguage = "en"
        engine.containerService.updateContainer(translated)
        let notTranslatedYet = try await check()
        XCTAssertTrue(notTranslatedYet)
        XCTAssertTrue(engine.librariesNeedingIndexRebuild.contains(library))
        UserDefaults.standard.removeObject(forKey: Self.checkKey(library))
        engine.clearSelfHealingSuppression(for: library)
        let refused = await engine.someVectorsAreAnotherModels(in: library, service: service)
        engine.suppressSelfHealing(for: [library])
        XCTAssertTrue(refused, "an action searched a half-finished rebuild")
        // The person stopped the app's repairs, so nothing would finish it: an action searches what there is.
        let afterStop = await engine.someVectorsAreAnotherModels(in: library, service: service)
        XCTAssertFalse(afterStop)
        // The app's one repair was tried and the person has the Rebuild button, so an action isn't refused for good.
        UserDefaults.standard.set("attempted|\(revision)", forKey: Self.checkKey(library))
        engine.clearSelfHealingSuppression(for: library)
        let afterTheRepair = await engine.someVectorsAreAnotherModels(in: library, service: service)
        engine.suppressSelfHealing(for: [library])
        XCTAssertFalse(afterTheRepair)

        // With no rebuild cut short, neither says anything.
        UserDefaults.standard.removeObject(forKey: key)
        let untouched = try await check()
        XCTAssertFalse(untouched)
        engine.containerService.updateContainer(container)
        let compared = try await check()
        XCTAssertFalse(compared)
        XCTAssertFalse(StoredVectorModelCheck.checkIsDue(library: library, revision: revision, defaults: defaults))
    }

    /// 5.9 left some libraries with both models' vectors and nothing to say so: a rebuild that stopped partway, or more
    /// than 64 documents, of which it compared the same 64 each time. An action answered from those.
    func testAnActionComparesALibraryNoCheckHasPassed() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary()
        let live = try await liveVector(for: library, in: engine)
        let revision = EmbeddingService.sharedCoreMLProvider.modelRevision
        try await add(Self.longPassage, vector: live, to: library, in: engine)
        let older = listAnother(in: library, of: engine)
        try await add(Self.longPassage, vector: live.map { -$0 }, of: older, to: library, in: engine)
        let mixed = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(mixed, Self.notUpToDate)
        XCTAssertTrue(StoredVectorModelCheck.checkIsDue(library: library, revision: revision), "the app wouldn't look")

        let store = try await engine.dbForContainer(library)
        try await store.deleteChunks(forDocument: older)
        try await add(Self.longPassage, vector: live, of: older, to: library, in: engine)
        let whole = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertNil(whole)
        XCTAssertFalse(StoredVectorModelCheck.checkIsDue(library: library, revision: revision))

        // Vectors a second comparison would stop at, to see that there is none.
        let later = listAnother(in: library, of: engine)
        try await add(Self.longPassage, vector: live.map { -$0 }, of: later, to: library, in: engine)
        let remembered = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertNil(remembered, "every action would compare the whole library")

        // With more than 64 documents, that pass was 5.9's and says nothing about the rest.
        for _ in 0..<RAGService.modelCheckDocumentLimit { _ = listAnother(in: library, of: engine) }
        let large = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertEqual(large, Self.notUpToDate)
        try await store.deleteChunks(forDocument: later)
        try await add(Self.longPassage, vector: live, of: later, to: library, in: engine)
        let largeAndWhole = await engine.outdatedIndexReason(for: library, again: "ask")
        XCTAssertNil(largeAndWhole)
        XCTAssertTrue(RAGService.modelCheckPassed(for: library, documents: RAGService.modelCheckDocumentLimit + 1))
    }

    /// Through the first 5.9.1 builds these two said "No passages matched." and "Not found". The app is open here, and the
    /// person stopped its repairs, so nothing starts one while this runs.
    func testFindPassagesAndCheckAClaimStopAtAnIndexThatIsNotReady() async throws {
        try saveQueue([])
        let (engine, library) = try await engineWithALibrary()
        let openBefore = engine.containerService.activeContainerId
        engine.suppressSelfHealing(for: [library])
        EmbeddingModelRecord.record(EmbeddingService.sharedCoreMLProvider.modelRevision, for: library)
        engine.asksThroughRelay = false
        engine.containerService.setActive(library)
        RAGService.activePresentedInstance = engine
        addTeardownBlock { @MainActor in
            engine.clearSelfHealingSuppression(for: library)
            engine.containerService.setActive(openBefore)
        }
        func message(_ run: () async throws -> Void) async -> String? {
            do {
                try await run()
                return nil
            } catch {
                return (error as? OIIntentError)?.message
            }
        }
        let start =
            "This library's search index needs a rebuild before it can answer. Open the library in Documents and tap "
            + "Rebuild, then "
        let find = SearchPassagesIntent()
        find.query = "How much is the rent?"
        find.limit = 3
        let found = await message { _ = try await find.perform() }
        XCTAssertEqual(found, start + "search again when that's done.")
        let check = CheckClaimIntent()
        check.claim = "The rent is due on the fifth."
        let checked = await message { _ = try await check.perform() }
        XCTAssertEqual(checked, start + "check again when that's done.")
    }

    /// Through the first 5.9.1 builds an action that came before the list was read said there were no documents, or that
    /// the one it was given was gone.
    func testAListThatWasNotReadIsNotCalledEmpty() async throws {
        let engine = IntentSupport.engineForOneAction()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        let documents = engine.documents
        engine.hasAppliedLoadedDocuments = false
        engine.documents = []
        defer {
            engine.documents = documents
            engine.hasAppliedLoadedDocuments = true
        }
        do {
            _ = try await DocumentDeletion.documents([UUID()], in: engine, attempts: 1)
            XCTFail("a list that wasn't read held the document")
        } catch let error as OIIntentError {
            XCTAssertEqual(error.message, "Your documents couldn't be read just now. Try again in a moment.")
        }
    }

    // MARK: - What an action says about the saved imports

    private func row(
        _ library: UUID, stage: IngestionStage = .embedding, isHere: Bool = true, hash: String? = nil,
        rebuild: Bool = false, elsewhereFor seconds: TimeInterval? = nil
    ) -> IngestionItem {
        var metrics = PipelineMetrics()
        metrics.isRebuild = rebuild
        let here: URL = file
        let gone = here.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).txt")
        return IngestionItem(
            url: isHere ? here : gone,
            containerId: library, documentHash: hash, leaseOwnerDeviceId: seconds == nil ? nil : "another-device",
            leaseExpiresAt: seconds.map { Date(timeIntervalSinceNow: $0) }, stage: stage, metrics: metrics)
    }

    /// Nothing runs with the app closed, so an action doesn't say that something does.
    func testWithTheAppClosedAnActionSaysWhatWaitsAndWhatGoesOnElsewhere() async throws {
        let (engine, library) = try await engineWithALibrary()
        func state(_ rows: [IngestionItem]) throws -> RAGService.LibraryWithoutPassages {
            try saveQueue(rows)
            return engine.stateWithoutPassages(of: library)
        }
        XCTAssertEqual(try state([]), .indexWaitsForTheApp)
        engine.suppressSelfHealing(for: [library])
        XCTAssertEqual(try state([]), .indexNeedsRebuild, "its repairs were stopped, so it shows its Rebuild button")
        engine.clearSelfHealingSuppression(for: library)
        XCTAssertEqual(try state([row(library)]), .importWaits)
        XCTAssertEqual(try state([row(library, stage: .queued)]), .importWaits)
        XCTAssertEqual(
            try state([row(library, isHere: false, elsewhereFor: 3_600)]), .addingDocuments, "another device is at work")
        XCTAssertEqual(try state([row(library, hash: "lease-hash", rebuild: true)]), .rebuildWaits)
        XCTAssertEqual(
            try state([row(library, isHere: false, hash: "lease-hash", rebuild: true, elsewhereFor: 3_600)]),
            .rebuildingIndex)

        // What the app drops when it opens isn't waiting for anything.
        XCTAssertEqual(try state([row(library, hash: "lease-hash")]), .indexWaitsForTheApp, "it is imported already")
        XCTAssertEqual(try state([row(library, isHere: false)]), .indexWaitsForTheApp, "its file is gone")
        XCTAssertEqual(try state([row(library, isHere: false, elsewhereFor: -60)]), .indexWaitsForTheApp)
        XCTAssertEqual(try state([row(library, stage: .complete)]), .indexWaitsForTheApp)
        XCTAssertEqual(try state([row(UUID())]), .indexWaitsForTheApp, "another library's")
        XCTAssertTrue(engine.ingestionItems.isEmpty, "asking read an import back")

        try saveQueue([row(library)])
        engine.asksThroughRelay = false
        XCTAssertTrue(engine.unfinishedSavedImports().isEmpty, "the app has read its queue and asks its own rows")
    }

    func testAnActionWithNoDocumentsAtAllSaysHowToFinishTheImport() async throws {
        let (engine, library) = try await engineWithALibrary()
        try saveQueue([row(library)])
        XCTAssertEqual(
            engine.unfinishedImportReason(verb: "Search"),
            "Adding your documents isn't finished. Open OpenIntelligence, tap Continue if it's paused, and search again "
                + "when that's done.")
        try saveQueue([row(library, isHere: false, elsewhereFor: 3_600)])
        XCTAssertEqual(
            engine.unfinishedImportReason(verb: "Search"),
            "Your documents are still being added. Search again when that's done.")
        try saveQueue([row(library, hash: "lease-hash", rebuild: true)])
        XCTAssertNil(engine.unfinishedImportReason(verb: "Search"), "a rebuild adds nothing")
    }

    /// A stage a later version added, on another device. Through the first 5.9.1 builds the whole queue counted as empty.
    func testAnEntryThisVersionCantReadDoesNotHideTheRest() async throws {
        let (engine, library) = try await engineWithALibrary()
        let folder = UnreadableList.folder
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        addTeardownBlock {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !before.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        let encoded = try encodedQueue([row(library, stage: .indexing), row(library)])
        let text = String(decoding: encoded, as: UTF8.self)
        let later = text.replacingOccurrences(of: "\"indexing\"", with: "\"a stage from later\"")
        XCTAssertNotEqual(later, text)
        try Data(later.utf8).write(to: AppSupportPaths.ingestionQueueURL(), options: .atomic)

        XCTAssertEqual(engine.unfinishedSavedImports().count, 1)
        XCTAssertEqual(engine.stateWithoutPassages(of: library), .importWaits)
    }

    func testCheckImportStatusReadsTheSavedQueueAndStartsNothing() async throws {
        let (engine, library) = try await engineWithALibrary()
        func status(_ rows: [IngestionItem]) async throws -> DocumentImportStatusSnapshot? {
            try saveQueue(rows)
            return await DocumentImportStatusSnapshot.now(in: engine)
        }
        let nothing = try await status([])
        XCTAssertNil(nothing)

        let name = file.lastPathComponent
        let one = try await status([row(library)])
        XCTAssertEqual(
            one?.spokenResponse,
            "One document import isn't finished: \(name). Open OpenIntelligence and tap Continue to finish it.")
        XCTAssertEqual(one?.currentStage, "Not finished")
        let two = try await status([row(library), row(library), row(library, hash: "lease-hash", rebuild: true)])
        XCTAssertEqual(
            two?.spokenResponse,
            "2 document imports aren't finished. Open OpenIntelligence and tap Continue to finish them.")
        let rebuild = try await status([row(library, hash: "lease-hash", rebuild: true)])
        XCTAssertEqual(
            rebuild?.spokenResponse,
            "One document is left in a library rebuild: \(name). Open OpenIntelligence to finish it.")
        XCTAssertEqual(rebuild?.title, "Library Rebuild")
        let elsewhere = try await status([row(library, elsewhereFor: 3_600)])
        XCTAssertEqual(elsewhere?.spokenResponse, "One document is being imported on another device: \(name).")
        XCTAssertTrue(engine.ingestionItems.isEmpty, "asking for the status read an import back")
        XCTAssertNil(RAGService.activePresentedInstance)
    }

    /// A row can stay in the queue after its document has its passages. The app drops it when it opens.
    func testCheckImportStatusLeavesOutARebuildThatIsOver() async throws {
        let (engine, library) = try await engineWithALibrary()
        let rebuild = row(library, hash: "lease-hash", rebuild: true)
        try saveQueue([rebuild])
        let unfinished = await DocumentImportStatusSnapshot.now(in: engine)
        XCTAssertEqual(unfinished?.title, "Library Rebuild", "the row isn't read, so the next check shows nothing")

        try await add("The rent is due on the fifth.", vector: [Float](repeating: 0.1, count: 384), to: library, in: engine)
        let over = await DocumentImportStatusSnapshot.now(in: engine)
        XCTAssertNil(over)
        try saveQueue([rebuild, row(library)])
        let beside = await DocumentImportStatusSnapshot.now(in: engine)
        XCTAssertEqual(beside?.title, "Document Import")
        XCTAssertEqual(beside?.activeCount, 1)
    }

    /// A new model's rebuild keeps each document's passages while it waits its turn, so having some says nothing.
    func testCheckImportStatusKeepsANewModelsRebuildUntilItEnds() async throws {
        let (engine, library) = try await engineWithALibrary()
        try saveQueue([row(library, hash: "lease-hash", rebuild: true)])
        try await add("The rent is due on the fifth.", vector: [Float](repeating: 0.1, count: 384), to: library, in: engine)
        engine.modelChangeRebuildContainerIds.insert(library)
        let unfinished = await DocumentImportStatusSnapshot.now(in: engine)
        XCTAssertEqual(unfinished?.title, "Library Rebuild")
        engine.modelChangeRebuildContainerIds.remove(library)
        let over = await DocumentImportStatusSnapshot.now(in: engine)
        XCTAssertNil(over)
    }

    /// Through 5.9 a rebuild was "2 document imports are pending".
    func testCheckImportStatusCallsARebuildARebuild() throws {
        let library = UUID()
        let rows = [row(library, rebuild: true), row(library, stage: .queued, rebuild: true)]
        let rebuild = try XCTUnwrap(DocumentImportStatusSnapshot.underWay(rows))
        XCTAssertEqual(rebuild.title, "Library Rebuild")
        XCTAssertTrue(
            rebuild.spokenResponse.hasPrefix("2 documents are left in a library rebuild. Current stage: embedding for "),
            rebuild.spokenResponse)
        XCTAssertTrue(rebuild.spokenResponse.hasSuffix("% of the rebuild is done."), rebuild.spokenResponse)

        let added = try XCTUnwrap(DocumentImportStatusSnapshot.underWay([row(library)]))
        XCTAssertEqual(added.title, "Document Import")
        XCTAssertTrue(added.spokenResponse.hasPrefix("One document import is embedding: "), added.spokenResponse)
        XCTAssertTrue(added.spokenResponse.hasSuffix("% of the import is done."), added.spokenResponse)
    }

    /// Delete Documents doesn't read the queue. A row of the deleted document stays in the file, no action counts it, and
    /// the app drops it when it opens, because its file is gone.
    func testADeletedDocumentsRowIsDroppedByTheAppsNextLaunch() async throws {
        let (engine, library) = try await engineWithALibrary()
        engine.documents.removeAll { $0.containerId == library }
        let folder = AppSupportPaths.importedDocumentsDirectoryURL()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("Night591-\(UUID().uuidString).txt")
        try Data("A lease.".utf8).write(to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        let document = Document(filename: "Lease.txt", fileURL: copy, contentType: .text, totalChunks: 1, containerId: library)
        engine.documents.append(document)
        var metrics = PipelineMetrics()
        metrics.isRebuild = true
        let itsRow = IngestionItem(url: copy, containerId: library, stage: .queued, metrics: metrics)
        let control = row(library)
        try saveQueue([itsRow, control])
        XCTAssertEqual(engine.unfinishedSavedImports().map(\.item.id), [itsRow.id, control.id])

        try await engine.removeDocument(document)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(engine.unfinishedSavedImports().map(\.item.id), [control.id])

        let app = RAGService()
        defer { app.ingestionItems = [] }
        let isRead = try await readsBack(control.id, app, within: 20)
        XCTAssertTrue(isRead, "no engine reads this queue, so the next check shows nothing")
        XCTAssertFalse(app.ingestionItems.contains { $0.id == itsRow.id }, "the deleted document's rebuild came back")
    }

    // MARK: - What the system's card says

    func testTheCardSaysWhatTheActionIsDoingFromTheStart() async throws {
        AskActionRunner.makeEngine = { RAGService(llmService: StandInModel()) }
        addTeardownBlock { @MainActor in AskActionRunner.makeEngine = { RAGService() } }
        let progress = Progress()
        _ = try? await AskActionRunner.ask(
            "Summarize it", doing: "Summarizing Lease.pdf", mode: .standard, documentIds: [UUID()],
            control: AskControl(progress: progress))
        XCTAssertEqual(progress.localizedDescription, "Summarizing Lease.pdf")
    }

    /// The engine's status line can name a file it is importing, which isn't what the action does.
    func testAStatusMovesTheBarAndLeavesTheWords() {
        let progress = Progress()
        let control = AskControl(progress: progress)
        control.begin("Summarizing Lease.pdf")
        XCTAssertEqual(progress.completedUnitCount, 0)
        control.report("Taxes.pdf: reading page 3")
        XCTAssertEqual(progress.localizedDescription, "Summarizing Lease.pdf")
        XCTAssertEqual(progress.completedUnitCount, 5)
    }
}
