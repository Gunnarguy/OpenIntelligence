//
//  RoundTwoStorageIndexTests.swift
//  OpenIntelligenceTests
//
//  The keyword index and what decides that it is written again, found wrong on 2026-12-24: "1.5 mg" and "15 mg" shared
//  one saved search, a document's rows were removed before the new ones were written, a large PDF stopped part-way
//  stored a batch's text twice, and one document from another device had every document written again. Rows are stored
//  under ids of their own and removed after. Not covered: a full disk, and a real PDF stopped part-way.
//

import CryptoKit
import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoStorageIndexTests: XCTestCase {
    private var stored: [UUID] = []

    override func tearDown() async throws {
        for document in stored {
            await SQLiteFullTextService.shared.delete(for: document)
            await SQLiteFullTextService.shared.deleteChunks(for: document)
        }
    }

    private func document() -> UUID {
        let id = UUID()
        stored.append(id)
        return id
    }

    private func rows(_ texts: [String], from first: Int = 0) -> [SQLiteFullTextService.ChunkRow] {
        texts.enumerated().map { place, text in
            (
                chunkIndex: first + place, pageNumber: 1, sectionTitle: nil, sectionPath: nil, structureType: nil,
                chunkType: nil, tableTitle: nil, content: text, structuredMetadata: nil
            )
        }
    }

    func testANumbersPointKeepsTwoQuestionsApart() {
        let key = SQLiteFullTextService.normalizeQuery
        for (one, other) in [("Is 1.5 mg safe?", "Is 15 mg safe?"), ("a .5 inch bolt", "a 5 inch bolt"), ("section 3.1", "section 31"), ("2.5% fee", "25% fee"), ("1,5 l", "15 l")] {
            XCTAssertNotEqual(key(one), key(other), "\(one) and \(other)")
        }
        XCTAssertEqual(key("What is the deposit?"), key("what is the deposit"))
        XCTAssertEqual(key("The deposit, please."), key("the deposit please"))
    }

    func testADocumentIsWrittenInPlaceOfItsOldRows() async {
        let index = SQLiteFullTextService.shared
        let library = UUID()
        let document = document()
        for words in [["old one", "old two", "old three"], ["new one", "new two"]] {
            let written = await index.replaceDocument(
                document, containerId: library, text: words.joined(separator: " "),
                pages: [(pageNumber: 1, content: words[0])], chunks: rows(words))
            XCTAssertTrue(written)
        }

        let passages = await index.retrieveChunks(for: document)
        XCTAssertEqual(passages.map(\.content).sorted(), ["new one", "new two"])
        let text = await index.retrieve(for: document)
        XCTAssertEqual(text, "new one new two")
        let pages = await index.retrieveAllPages(for: document)
        XCTAssertEqual(pages.map(\.content), ["new one"])
    }

    func testPassagesStoredAgainTakeTheOldOnesPlace() async {
        let index = SQLiteFullTextService.shared
        let library = UUID()
        let document = document()
        let first = await index.storeChunks(documentId: document, containerId: library, chunks: rows(["a", "b", "c"]))
        let second = await index.storeChunks(documentId: document, containerId: library, chunks: rows(["d"]))
        let added = await index.storeChunks(
            documentId: document, containerId: library, chunks: rows(["e"], from: 1), append: true)
        XCTAssertEqual([first, second, added], [true, true, true])
        let passages = await index.retrieveChunks(for: document)
        XCTAssertEqual(passages.map(\.content).sorted(), ["d", "e"])
    }

    func testWhatABatchCutShortLeftIsTakenOut() async {
        let index = SQLiteFullTextService.shared
        let library = UUID()
        let document = document()
        let firstBatch = "Caf\u{E9} \u{20AC}5, pages one to fifteen."
        await index.store(text: firstBatch, for: document, containerId: library)
        await index.storeChunks(documentId: document, containerId: library, chunks: rows(["one", "two"]))
        let bytes = await index.storedTextBytes(for: document)
        XCTAssertEqual(bytes, firstBatch.utf8.count)

        await index.store(text: "Pages sixteen to thirty.", for: document, containerId: library, append: true)
        await index.storeChunks(documentId: document, containerId: library, chunks: rows(["three", "four"], from: 2), append: true)
        let cut = await index.cutBack(document, toTextBytes: bytes, firstChunk: 2)

        XCTAssertTrue(cut)
        let text = await index.retrieve(for: document)
        XCTAssertEqual(text, firstBatch)
        let passages = await index.retrieveChunks(for: document)
        XCTAssertEqual(passages.map(\.content).sorted(), ["one", "two"])
    }

    // MARK: - Which documents are written again

    private func listed(_ name: String, passages: Int = 3) -> Document {
        Document(
            filename: name, fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(name),
            contentType: .text, totalChunks: passages, containerId: UUID())
    }

    func testOnlyADocumentThatCameOrChangedIsWrittenAgain() {
        let engine = RAGService()
        let known = [listed("Lease.txt"), listed("Manual; part 2.txt")]
        let before = engine.localIndexSyncFingerprint(for: known)
        let new = listed("New.txt")

        XCTAssertEqual(RAGService.documentsChanged(in: known, since: before), [])
        XCTAssertEqual(RAGService.documentsChanged(in: known + [new], since: before), [new.id])
        XCTAssertEqual(RAGService.documentsChanged(in: known, since: nil), Set(known.map(\.id)))
        XCTAssertEqual(RAGService.documentsChanged(in: [known[1]], since: before), [], "one that went leaves the rest alone")
    }

    // MARK: - The file and its record

    func testAFilesHashIsOfAllOfItAndAnUnreadableFileHasNone() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("round-two-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data((0..<2_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try data.write(to: file)

        let hash = try await RAGService.computeDocumentHash(for: file)

        XCTAssertEqual(hash, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        do {
            _ = try await RAGService.computeDocumentHash(for: file.appendingPathExtension("missing"))
            XCTFail("a file that isn't there got a hash")
        } catch {}
    }

    /// A rebuild that stopped leaves its position, and the document can be deleted before the file is added again.
    func testAPositionOfADeletedDocumentIsNotGoneOnWith() async throws {
        let engine = RAGService()
        let deleted = listed("Deleted.pdf")
        func position(of id: UUID) -> StreamingIngestionState {
            StreamingIngestionState(documentId: id, lastCompletedPage: -1, totalChunks: 0, totalWords: 0, totalChars: 0)
        }
        engine.registerDeletedDocuments([deleted])
        addTeardownBlock { @MainActor in engine.clearDeletionTombstones(for: [deleted.id]) }

        let library = engine.containerService.activeContainerId
        let goesOn = try await engine.isStillStored(position(of: UUID()), in: library, filename: "Other.pdf")
        let comesBack = try await engine.isStillStored(position(of: deleted.id), in: library, filename: "Deleted.pdf")

        XCTAssertTrue(goesOn)
        XCTAssertFalse(comesBack, "its id is recorded as deleted, so it would be gone at the next launch")
    }

    // MARK: - A rebuild that was stopped, and the work after an import

    func testTheDocumentsAStoppedRebuildLeftOutAreRemembered() {
        let library = UUID()
        let left: Set<UUID> = [UUID(), UUID()]
        addTeardownBlock { @MainActor in RAGService.documentsOwedNewSettings[library] = nil }

        RAGService.documentsOwedNewSettings[library] = left
        XCTAssertEqual(RAGService.documentsOwedNewSettings[library], left)
        for document in left { RAGService.documentsOwedNewSettings[library]?.remove(document) }
        XCTAssertNil(RAGService.documentsOwedNewSettings[library], "an empty library stayed in the list")
    }

    func testWaitingWorkHoldsOffOnAHotDeviceAndIsShortInLowPowerMode() {
        func allowed(_ heat: ProcessInfo.ThermalState, low: Bool = false, less: Bool = false) -> Int? {
            RAGService.waitingWorkAllowed(thermalState: heat, lowPowerMode: low, systemAsksForLess: less)
        }
        XCTAssertNil(allowed(.nominal))
        XCTAssertNil(allowed(.fair))
        XCTAssertEqual(allowed(.fair, low: true), 3)
        XCTAssertEqual(allowed(.nominal, less: true), 3)
        XCTAssertEqual(allowed(.serious), 0)
        XCTAssertEqual(allowed(.critical, low: true, less: true), 0)
    }
}
