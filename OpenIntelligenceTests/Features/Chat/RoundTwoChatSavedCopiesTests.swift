//
//  RoundTwoChatSavedCopiesTests.swift
//  OpenIntelligenceTests
//
//  What the chat keeps, found wrong on 2026-12-24. A saved answer dropped a passage that Fact Check quotes when it
//  stood past the 12th and no label named it, so the quote opened nothing after a relaunch. Exported conversations,
//  shared answer images and traces stayed in the temporary folder, whatever was deleted in the app.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoChatSavedCopiesTests: XCTestCase {
    // MARK: - Saved passages

    private func passages(_ count: Int) -> [RetrievedChunk] {
        (1...count).map { index in
            RetrievedChunk(
                chunk: DocumentChunk(
                    documentId: UUID(), content: "Passage number \(index).", embedding: [0],
                    metadata: ChunkMetadata(chunkIndex: index - 1)),
                similarityScore: 0.9, rank: index, sourceDocument: "Manual.pdf", pageNumber: nil)
        }
    }

    private func answer(quoting passages: [RetrievedChunk]) -> StructuredAnswer {
        let builder = StructuredAnswer.Builder().setAnswer("Rent is due on the 1st [S1].")
        for passage in passages {
            _ = builder.addEvidence(
                id: passage.chunk.id.uuidString, page: nil, quote: passage.chunk.content, documentName: "Manual.pdf",
                sectionPath: nil)
        }
        return builder.build()
    }

    private func saved(_ found: [RetrievedChunk], quoting: [Int]) -> [RetrievedChunk] {
        ChatMessage(
            role: .assistant, content: "Rent is due on the 1st [S1].", retrievedChunks: found,
            structuredAnswer: answer(quoting: quoting.map { found[$0 - 1] })
        ).sanitizedForPersistence().retrievedChunks ?? []
    }

    func testTheLastPassageFactCheckQuotesIsSavedInItsPlace() {
        let found = passages(22)
        let kept = saved(found, quoting: [2, 17])
        XCTAssertEqual(kept.map { $0.chunk.id }, found.prefix(17).map { $0.chunk.id }, "a label is a place in it")
    }

    func testAnAnswerQuotingItsFirstPassagesKeepsTwelve() {
        XCTAssertEqual(saved(passages(22), quoting: [2, 5]).count, 12)
        XCTAssertEqual(saved(passages(5), quoting: [5]).count, 5)
        XCTAssertEqual(saved(passages(100), quoting: [90]).count, 12, "past the bound on what one answer saves")
    }

    func testASavedAnswerOpensAgainWithThem() throws {
        let found = passages(22)
        let message = ChatMessage(
            role: .assistant, content: "Rent is due on the 1st [S1].", retrievedChunks: found,
            structuredAnswer: answer(quoting: [found[13]]))
        let data = try JSONEncoder().encode(message.sanitizedForPersistence())
        let opened = try JSONDecoder().decode(ChatMessage.self, from: data)
        let quoted = try XCTUnwrap(opened.structuredAnswer?.evidence.first?.evidenceId)
        XCTAssertTrue(opened.retrievedChunks?.contains { $0.chunk.id.uuidString == quoted } == true)
    }

    // MARK: - Temporary copies

    private var folder = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RoundTwoChat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ path: String) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("text".utf8).write(to: url)
        return url
    }

    private func isThere(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testOnlyTheAppsOwnCopiesGoAndOnlyAfterADay() throws {
        let copies = [
            try write("ConversationExports/Lease.pdf"), try write("AnswerCards/ONE/OpenIntelligence Answer.png"),
            try write("pipeline_trace_2026.txt"),
        ]
        let others = [try write("Import/Lease.pdf"), try write("notes.txt"), try write("pipeline_trace_2026.json")]

        TemporaryExports.removeOld(in: folder, now: Date().addingTimeInterval(60 * 60))
        XCTAssertTrue(copies.allSatisfy { isThere($0) }, "a share sheet may still hold them")

        TemporaryExports.removeOld(in: folder, now: Date().addingTimeInterval(25 * 60 * 60))
        XCTAssertFalse(copies.contains { isThere($0) })
        XCTAssertTrue(others.allSatisfy { isThere($0) }, "not the app's share copies")
    }

    func testAnEmptyTemporaryFolderIsFine() {
        TemporaryExports.removeOld(in: folder, now: .distantFuture)
        XCTAssertTrue(isThere(folder))
    }
}
