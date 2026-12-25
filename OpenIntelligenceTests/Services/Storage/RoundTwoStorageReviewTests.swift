//
//  RoundTwoStorageReviewTests.swift
//  OpenIntelligenceTests
//
//  What a review of round two's storage changes found on 2026-12-24: Ask Again on one device was undone by the other,
//  a document whose passages aren't here was dropped from the keyword index's list or looked for at every refresh, the
//  first pages of a large PDF cut short were stored twice, a document recorded late never got its overview, and the chat
//  an update brings back used up a place in the plan. Runs on engines of its own in the app the suite runs in, with
//  documents and conversations it makes and removes. Not covered: iCloud, a full disk, the model's download.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoStorageReviewTests: XCTestCase {
    private var engine: RAGService!
    private var library: KnowledgeContainer!
    private var made: [UUID] = []
    private var used: [UUID] = []
    private var checkpoint: URL?
    private var owedBefore: Set<String> = []
    private var missingBefore: [UUID: (files: [String: String]?, documents: Set<String>)] = [:]

    override func setUp() async throws {
        engine = RAGService()
        for _ in 0..<100 where !engine.hasAppliedLoadedDocuments {
            try await Task.sleep(for: .milliseconds(100))
        }
        library = try XCTUnwrap(engine.containerService.containers.first)
        guard engine.hasAppliedLoadedDocuments else {
            throw XCTSkip("The document list wasn't read in 10 seconds")
        }
        owedBefore = RAGService.keywordIndexOwed
        missingBefore = RAGService.keywordPassagesMissing
    }

    override func tearDown() async throws {
        guard let engine, let library else { return }
        RAGService.keywordIndexOwed = owedBefore
        RAGService.keywordPassagesMissing = missingBefore
        let store = try await engine.dbForContainer(library.id)
        for id in made {
            try? await store.deleteChunks(forDocument: id)
            await SQLiteFullTextService.shared.delete(for: id)
            await SQLiteFullTextService.shared.deleteChunks(for: id)
        }
        for id in used {
            for thread in engine.listThreads(for: id) {
                try? engine.threadStore.deleteThread(id: thread.id, containerId: id)
            }
            ConversationMemoryService.shared.removeMemory(for: id)
            try? FileManager.default.removeItem(at: AppSupportPaths.chatHistoryURL(containerId: id))
            UserDefaults.standard.removeObject(forKey: "chatFromBefore44.\(id.uuidString)")
        }
        if let checkpoint { try? FileManager.default.removeItem(at: checkpoint) }
        self.engine = nil
    }

    // MARK: - Ask Again on two devices

    private func conversationLibrary() -> UUID {
        let id = UUID()
        used.append(id)
        return id
    }

    private func turn(_ question: String, _ answer: String, in seconds: TimeInterval) -> [ChatMessage] {
        let date = Date(timeIntervalSinceNow: seconds)
        return [
            ChatMessage(role: .user, content: question, timestamp: date),
            ChatMessage(role: .assistant, content: answer, timestamp: date.addingTimeInterval(1)),
        ]
    }

    /// The other device opens the conversation, asks its question again, and its copy arrives here half a minute later.
    private func askAgainElsewhere(_ id: UUID, in library: UUID, with messages: [ChatMessage]) throws {
        let other = RAGService()
        let replaced = other.loadThread(id, for: library)
        XCTAssertEqual(replaced.count, 2)
        other.persistChatHistory(messages, for: library, threadId: id, removing: Set(replaced.map(\.id)))
        var file = try engine.threadStore.getThread(id: id, containerId: library)
        let arrives = Date(timeIntervalSinceNow: 30)
        file.updatedAt = arrives
        try engine.threadStore.saveThread(file, modified: arrives)
    }

    private func saved(_ id: UUID, in library: UUID) throws -> [String] {
        try engine.threadStore.getThread(id: id, containerId: library).messages.map(\.content)
    }

    func testAskAgainOnTheOtherDeviceIsNotUndoneHere() throws {
        let library = conversationLibrary()
        let id = engine.persistChatHistory(turn("Question", "First answer", in: -60), for: library)
        try askAgainElsewhere(id, in: library, with: turn("Question", "Second answer", in: 5))

        engine.takeConversationsChangedElsewhere()

        XCTAssertEqual(engine.chatHistories[library]?.map(\.content), ["Question", "Second answer"])
        XCTAssertEqual(try saved(id, in: library), ["Question", "Second answer"])
    }

    func testAskAgainOnTheOtherDeviceIsNotUndoneByAnAnswerSavedHere() throws {
        let library = conversationLibrary()
        let first = turn("Question", "First answer", in: -60)
        let id = engine.persistChatHistory(first, for: library)
        try askAgainElsewhere(id, in: library, with: turn("Question", "Second answer", in: 5))

        engine.persistChatHistory(first + turn("Another", "Its answer", in: 10), for: library, threadId: id)

        XCTAssertEqual(try saved(id, in: library), ["Question", "Second answer", "Another", "Its answer"])
    }

    func testAskAgainHereIsNotUndoneByTheOtherDevicesOlderCopy() throws {
        let library = conversationLibrary()
        let first = turn("Question", "First answer", in: -60)
        let id = engine.persistChatHistory(first, for: library)
        engine.persistChatHistory(
            turn("Question", "Second answer", in: -20), for: library, threadId: id, removing: Set(first.map(\.id)))
        let arrives = Date(timeIntervalSinceNow: 30)
        try engine.threadStore.saveThread(
            EvidenceThread(
                id: id, containerId: library, title: "Elsewhere", createdAt: first[0].timestamp, updatedAt: arrives,
                messages: first + turn("Asked there", "Only there", in: -10)),
            modified: arrives)

        engine.takeConversationsChangedElsewhere()

        let both = ["Question", "Second answer", "Asked there", "Only there"]
        XCTAssertEqual(engine.chatHistories[library]?.map(\.content), both)
        XCTAssertEqual(try saved(id, in: library), both)
    }

    /// Ask Again that couldn't start puts the messages back, and they are saved with the next answer.
    func testMessagesPutBackAreNotKeptAsRemoved() throws {
        let library = conversationLibrary()
        let first = turn("Question", "First answer", in: -60)
        let second = turn("Another", "Its answer", in: -30)
        let id = engine.persistChatHistory(first + second, for: library)
        engine.persistChatHistory(first, for: library, threadId: id, removing: Set(second.map(\.id)))
        XCTAssertNotNil(
            try engine.threadStore.getThread(id: id, containerId: library)
                .metadata[ConversationJoin.removedMessagesKey])

        engine.persistChatHistory(first + second, for: library, threadId: id)

        // Since 5.9.1 the file also says what was put back, for a device that already took the removal in.
        let metadata = try engine.threadStore.getThread(id: id, containerId: library).metadata
        XCTAssertNil(metadata[ConversationJoin.removedMessagesKey])
        XCTAssertEqual(
            Set(ConversationJoin.ids(metadata[ConversationJoin.restoredMessagesKey])),
            Set(second.map(\.id.uuidString)))
        XCTAssertEqual(try saved(id, in: library).count, 4)
    }

    // MARK: - The plan's count

    func testTheChatFromBefore44TakesNoPlaceOfThePlans() throws {
        let limit = QuotaPolicy.evidenceThreadLimit(for: EntitlementStore.currentEffectiveTier())
        try XCTSkipIf(limit > 20, "this plan has no limit")
        let library = conversationLibrary()
        try JSONEncoder().encode(turn("What is the warranty?", "Two years.", in: -9_000))
            .write(to: AppSupportPaths.chatHistoryURL(containerId: library), options: .atomic)
        for number in 1..<limit {
            engine.persistChatHistory(
                [ChatMessage(role: .user, content: "Question \(number)")], for: library, threadId: UUID())
        }
        XCTAssertEqual(engine.listThreads(for: library).count, limit)

        XCTAssertNoThrow(try engine.createNewThread(for: library))
        engine.persistChatHistory([ChatMessage(role: .user, content: "The last one")], for: library)

        XCTAssertThrowsError(try engine.createNewThread(for: library), "the plan's own limit went")
    }

    // MARK: - The keyword index's list

    private func document() -> UUID {
        let id = UUID()
        made.append(id)
        return id
    }

    private func listed(_ name: String, in library: UUID, metadata: ProcessingMetadata? = nil) -> Document {
        let document = Document(
            filename: "\(name)-\(UUID().uuidString.prefix(6)).txt", fileURL: URL(fileURLWithPath: "/tmp/\(name).txt"),
            contentType: .text, totalChunks: 1, processingMetadata: metadata, containerId: library)
        made.append(document.id)
        return document
    }

    private func passages(_ texts: [String], of document: UUID) -> [DocumentChunk] {
        texts.enumerated().map { index, text in
            var vector = [Float](repeating: 0, count: library.embeddingDim)
            vector[(index + 1) % library.embeddingDim] = 1
            return DocumentChunk(
                documentId: document, content: text, embedding: vector,
                metadata: ChunkMetadata(chunkIndex: index, pageNumber: 1))
        }
    }

    func testADocumentWhosePassagesAreNotHereWaitsForThem() async throws {
        let store = try await engine.dbForContainer(library.id)
        try await store.storeBatch(chunks: passages(["Another document's passage."], of: document()))
        try await store.persist()
        engine.vectorRouter.clearAll(signatures: nil)
        let waiting = listed("waiting", in: library.id)
        let id = waiting.id.uuidString
        RAGService.keywordIndexOwed = [id]
        XCTAssertEqual(engine.keywordRowsToWrite(for: [waiting]), [id])

        _ = await engine.rebuildLocalSearchIndexesFromCanonicalState(documents: [waiting], onlyOwed: true)
        XCTAssertEqual(RAGService.keywordIndexOwed, [id], "nothing would write its rows once its passages came")
        XCTAssertEqual(engine.keywordRowsToWrite(for: [waiting]), [], "every refresh would look for them again")

        try await store.storeBatch(chunks: passages(["Its passage arrived."], of: waiting.id))
        try await store.persist()
        engine.vectorRouter.clearAll(signatures: nil)
        XCTAssertEqual(engine.keywordRowsToWrite(for: [waiting]), [id])

        _ = await engine.rebuildLocalSearchIndexesFromCanonicalState(documents: [waiting], onlyOwed: true)
        let rows = await SQLiteFullTextService.shared.retrieveChunks(for: waiting.id)
        XCTAssertEqual(rows.map(\.content), ["Its passage arrived."])
        XCTAssertEqual(RAGService.keywordIndexOwed, [])
    }

    func testAPausedImportStaysOwedAndADocumentOfNoLibraryStartsNoPass() async throws {
        let paused = document()
        let folder = engine.documentProcessor.checkpointDirectoryURL(for: "RoundTwoStorageReviewTests-\(UUID().uuidString)")
        checkpoint = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(position(of: paused, page: 14, stored: 3))
            .write(to: folder.appendingPathComponent(StreamingIngestionState.fileName))
        let elsewhere = listed("elsewhere", in: UUID())
        let gone = UUID().uuidString
        RAGService.keywordIndexOwed = [paused.uuidString, elsewhere.id.uuidString, gone]

        XCTAssertEqual(engine.keywordRowsToWrite(for: [elsewhere]), [])
        _ = await engine.rebuildLocalSearchIndexesFromCanonicalState(documents: [elsewhere], onlyOwed: true)

        XCTAssertEqual(RAGService.keywordIndexOwed, [paused.uuidString, elsewhere.id.uuidString])
    }

    // MARK: - A large PDF stopped in its first pages

    private func position(of document: UUID, page: Int, stored: Int) -> StreamingIngestionState {
        StreamingIngestionState(
            documentId: document, lastCompletedPage: page, totalChunks: stored, totalWords: 0, totalChars: 0,
            containerId: library.id, storedPassages: stored)
    }

    func testTheFirstPagesOfAStoppedPDFAreNotStoredTwice() async throws {
        let store = try await engine.dbForContainer(library.id)
        let pdf = document()
        let begun = position(of: pdf, page: -1, stored: 0)

        let nothingStored = try await engine.isStillStored(begun, in: library.id, filename: "long.pdf")
        XCTAssertTrue(nothingStored)
        try await store.storeBatch(chunks: passages(["One.", "Two."], of: pdf))
        let goesOn = try await engine.isStillStored(begun, in: library.id, filename: "long.pdf")

        XCTAssertFalse(goesOn)
        let left = try await store.chunkCount(forDocument: pdf)
        XCTAssertEqual(left, 0)
    }

    /// The same file added anew after a rebuild of the document stopped in its first pages.
    func testAListedDocumentsPassagesStayWhenItsRebuildStopped() async throws {
        let store = try await engine.dbForContainer(library.id)
        let rebuilt = listed("rebuilt", in: library.id)
        engine.documents.append(rebuilt)
        addTeardownBlock { @MainActor [engine] in engine?.documents.removeAll { $0.id == rebuilt.id } }
        try await store.storeBatch(chunks: passages(["One.", "Two."], of: rebuilt.id))

        let goesOn = try await engine.isStillStored(
            position(of: rebuilt.id, page: -1, stored: 0), in: library.id, filename: "long.pdf")

        XCTAssertFalse(goesOn)
        let left = try await store.chunkCount(forDocument: rebuilt.id)
        XCTAssertEqual(left, 2)
    }

    // MARK: - A document recorded late

    func testADocumentRecordedLateGetsItsOverviewAndTags() async throws {
        let readWhole = listed(
            "read-whole", in: library.id,
            metadata: ProcessingMetadata(
                fileSizeMB: 0.1, totalCharacters: 10, totalWords: 2, extractionTimeSeconds: 0, chunkingTimeSeconds: 0,
                embeddingTimeSeconds: 0, totalProcessingTimeSeconds: 0, pagesProcessed: nil, ocrPagesCount: nil,
                chunkStats: ChunkStatistics(averageChars: 10, minChars: 10, maxChars: 10)))
        let inPieces = listed("in-pieces", in: library.id)
        let both = [readWhole, inPieces]
        engine.documents += both
        RAGService.documentsNotRecorded.formUnion(both.map(\.id))
        // The queue is still going, so the work waits and nothing is asked of the model.
        engine.isProcessing = true
        addTeardownBlock { @MainActor [engine] in
            engine?.isProcessing = false
            for document in both {
                RAGService.documentsNotRecorded.remove(document.id)
                RAGService.finishDeferredEnrichment(of: document.id)
                try? await engine?.removeDocument(document)
            }
        }

        let recorded = await engine.saveDocumentsToDisk()

        XCTAssertTrue(recorded)
        XCTAssertTrue(RAGService.documentsNotRecorded.isDisjoint(with: both.map(\.id)))
        let waiting = Set(RAGService.deferredEnrichments().map(\.document))
        XCTAssertTrue(waiting.contains(readWhole.id))
        XCTAssertFalse(waiting.contains(inPieces.id), "a file read in pieces isn't queued here (it is by `deferEnrichmentMissedByFilesReadInPieces`)")
    }
}
