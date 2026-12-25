//
//  RoundTwoRagSourcesTests.swift
//  OpenIntelligenceTests
//
//  What an answer's source labels point at, and the records around a question, corrected 2026-12-24. No model runs.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoRagSourcesTests: XCTestCase {
    private func passage(
        _ text: String, _ document: String = "Lease.pdf", level: ChunkAbstractionLevel = .detail
    ) -> RetrievedChunk {
        RetrievedChunk(
            chunk: DocumentChunk(
                documentId: UUID(), content: text, embedding: [0],
                metadata: ChunkMetadata(chunkIndex: 0, abstractionLevel: level)),
            similarityScore: 0.4, rank: 3, sourceDocument: document, pageNumber: 1)
    }

    private func linked(_ answer: String, _ chunks: [RetrievedChunk]) -> String {
        CitationLinker.linkedMarkdown(answer, evidence: [], retrievedChunks: chunks)
    }

    private func link(_ label: String, _ chunk: RetrievedChunk) -> String {
        "[[\(label)]](citation://chunk/\(chunk.chunk.id.uuidString))"
    }

    // MARK: Links

    func testATimeAnIntervalAndCodeAreNotSources() {
        let chunks = (1...12).map { passage("Passage \($0)") }
        for text in [
            "At [10:30] the speaker starts.", "The ratio was [1:4].", "It was 23, 95% CI [12, 45].",
            "It was 5, 95% CI [2, 9].", "See [1, 40].", "Read `rows[1]` first.", "A long one [S40: Lease.pdf].",
        ] {
            XCTAssertEqual(linked(text, chunks), text)
        }
        XCTAssertEqual(linked("Both say so [1, 3].", chunks), "Both say so \(link("1", chunks[0])) \(link("3", chunks[2])).")
    }

    func testAPapersOwnNumberInAnExcerptIsNotASource() {
        let chunks = (1...4).map { passage("Passage \($0)", "Paper.pdf") }
        XCTAssertEqual(
            linked("• MFN2 disruption uncouples them [3]. [S1: Paper.pdf]", chunks),
            "• MFN2 disruption uncouples them [3]. \(link("S1", chunks[0]))")
    }

    func testAFileNameWithACommaOrALongOneStillLinks() {
        let chunks = [passage("One"), passage("Two")]
        let long = String(repeating: "Annual report ", count: 12) + "2024.pdf"
        for name in ["Smith, John Lease.pdf", "Minutes, 12, March.pdf", long] {
            XCTAssertEqual(linked("It is due then. [S1: \(name)]", chunks), "It is due then. \(link("S1", chunks[0]))")
        }
        XCTAssertEqual(
            linked("It is due then. [S1: a.pdf, S2: b.pdf]", chunks),
            "It is due then. \(link("S1", chunks[0])) \(link("S2", chunks[1]))")
    }

    // MARK: Quotes only

    func testAnOverviewTheImportWroteIsNotQuoted() {
        let engine = RAGService()
        let overview = passage("An overview: the tenant gives notice before moving out.", level: .documentSummary)
        let detail = passage("The tenant must give sixty (60) days written notice.", "Lease [final].pdf")
        XCTAssertEqual(
            engine.excerptBullets(question: "How much notice must the tenant give?", passages: [overview, detail]),
            ["• The tenant must give sixty (60) days written notice. [S2: Lease (final).pdf]"])

        let response = engine.quotesOnlyResponse(
            question: "How much notice must the tenant give?", passages: [overview, detail], queryId: UUID(),
            retrievalTime: 0, retrievalConfig: .default, embeddingProviderId: "test")
        XCTAssertFalse(response.generatedResponse.contains("An overview"), response.generatedResponse)
        XCTAssertTrue(response.generatedResponse.contains("[S1: Lease (final).pdf]"), response.generatedResponse)
        XCTAssertEqual(response.retrievedChunks.map(\.chunk.id), [detail.chunk.id])
    }

    // MARK: Records

    func testAnImagesTextSentWithAQuestionIsNotAWeakMatch() {
        let sent = [passage("Total due: $40"), passage("Table 4")]
        let marked = RAGService.asSentWithTheQuestion(sent)
        XCTAssertEqual(marked.map(\.chunk.id), sent.map(\.chunk.id))
        XCTAssertEqual(marked.map(\.similarityScore), [1, 1])
    }

    func testAddingAFileAgainClearsBothRecordsOfItsDeletion() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let added = UUID()
        let other = UUID()
        let files = ["deleted_documents.json", WorkspaceSyncService.localDeletionsFileName]
            .map { folder.appendingPathComponent($0) }
        for file in files { try JSONEncoder().encode([added.uuidString, other.uuidString]).write(to: file) }

        RAGService.clearDeletionTombstones(for: [added], in: folder)

        for file in files {
            XCTAssertEqual(
                try JSONDecoder().decode([String].self, from: Data(contentsOf: file)), [other.uuidString],
                file.lastPathComponent)
        }
    }

    func testCompiledModelsLeftFromAnEarlierLaunchAreFound() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let cache = parent.appendingPathComponent(ModelCompileCache.folderName, isDirectory: true)
        let left = parent.appendingPathComponent("\(ModelCompileCache.folderName).retired-1", isDirectory: true)
        let another = parent.appendingPathComponent("another.cache", isDirectory: true)
        for folder in [cache, left, another] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: parent) }

        XCTAssertEqual(
            ModelCompileCache.setAsideFolders(beside: cache).map(\.lastPathComponent), [left.lastPathComponent],
            "the cache in use and other folders stay")
    }

    // MARK: Consent

    func testAStoppedQuestionTakesItsRequestDownAndRemembersNothing() async throws {
        let engine = RAGService()
        engine.asksThroughRelay = true
        let before = engine.cloudConsent[.applePCC] ?? .notDetermined
        engine.setCloudConsentState(.notDetermined, for: .applePCC)
        addTeardownBlock { @MainActor in engine.setCloudConsentState(before, for: .applePCC) }
        let record = CloudTransmissionRecord(
            provider: .applePCC, modelName: "Apple Private Cloud Compute", promptPreview: "How much is the deposit?",
            promptCharacterCount: 24, contextChunkCount: 2, contextHashes: [], estimatedBytes: 2_000)
        let asking = Task { await engine.cloudConsentDecision(for: .applePCC, record: record) }
        for _ in 0..<100 where engine.pendingCloudConsent?.id != record.id {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(engine.pendingCloudConsent?.id, record.id)

        asking.cancel()

        let decision = await asking.value
        XCTAssertEqual(decision, .deny)
        XCTAssertNil(engine.pendingCloudConsent)
        XCTAssertNotEqual(CloudConsentRelay.shared.request?.id, record.id)
        XCTAssertEqual(engine.cloudConsent[.applePCC] ?? .notDetermined, .notDetermined, "nobody chose Don't Allow")
    }
}
