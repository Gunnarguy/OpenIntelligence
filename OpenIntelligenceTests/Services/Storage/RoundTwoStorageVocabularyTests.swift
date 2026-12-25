//
//  RoundTwoStorageVocabularyTests.swift
//  OpenIntelligenceTests
//
//  The words a library learns from its documents, found wrong on 2026-12-24: a deleted document's names and addresses
//  stayed in the library's file, a document read again counted twice, and which words joined a question changed with
//  every launch. Files are in a temporary folder.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoStorageVocabularyTests: XCTestCase {
    private var folder: URL!
    private let library = UUID()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoundTwoWords-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func learn(
        _ text: String, email: String, from document: UUID, listed: Set<UUID>, in service: ContainerVocabularyService
    ) async {
        await service.learnFromChunk(text, documentId: document, containerId: library)
        await service.learnFromDetectedEntities([(type: "email", value: email)], documentId: document, containerId: library)
        await service.documentIngested(document, containerId: library, listed: listed)
    }

    func testADeletedDocumentTakesItsWordsWithIt() async {
        let service = ContainerVocabularyService(folder: folder)
        let lease = UUID()
        let manual = UUID()
        await learn("The Quillberry Lease names a deposit.", email: "ann@example.com", from: lease, listed: [lease], in: service)
        await learn("The boiler needs a gasket.", email: "service@example.com", from: manual, listed: [lease, manual], in: service)
        let both = await service.vocabulary(for: library)
        XCTAssertTrue(both.namedEntities.isSuperset(of: ["ann@example.com", "service@example.com"]))
        XCTAssertEqual(both.documentCount, 2)

        await service.forget(lease, containerId: library, listed: [manual])

        // Now, and at the next launch.
        for reader in [service, ContainerVocabularyService(folder: folder)] {
            let words = await reader.vocabulary(for: library)
            XCTAssertFalse(words.namedEntities.contains("ann@example.com"))
            XCTAssertNil(words.termFrequencies["ann@example.com"])
            XCTAssertTrue(words.namedEntities.contains("service@example.com"))
            XCTAssertEqual(words.documentCount, 1)
            XCTAssertEqual(words.chunkCount, 1)
        }
    }

    func testADocumentReadAgainCountsOnce() async {
        let service = ContainerVocabularyService(folder: folder)
        let document = UUID()
        for _ in 0..<2 {
            await service.forget(document, containerId: library, listed: [document])
            await learn("The boiler needs a gasket.", email: "a@example.com", from: document, listed: [document], in: service)
        }
        let words = await service.vocabulary(for: library)
        XCTAssertEqual(words.termFrequencies["a@example.com"], 2, "a detected address counts two")
        XCTAssertEqual(words.chunkCount, 1)
        XCTAssertEqual(words.documentCount, 1)
    }

    /// 5.9's file doesn't say what came from which document, so it stays until each document has a file of its own.
    func testWordsFromAnEarlierVersionStayUntilEveryDocumentIsReadAgain() async throws {
        let earlier = ContainerVocabulary(
            containerId: library, lastUpdated: Date(timeIntervalSince1970: 0), termFrequencies: ["old": 4],
            specificationCodes: ["ISO 9001"], namedEntities: ["Quillberry"], technicalPhrases: [], documentCount: 2,
            chunkCount: 9)
        let file = folder.appendingPathComponent("\(library.uuidString).json")
        try JSONEncoder().encode(earlier).write(to: file)
        let service = ContainerVocabularyService(folder: folder)
        let one = UUID()
        let two = UUID()

        await learn("One.", email: "one@example.com", from: one, listed: [one, two], in: service)
        let half = await service.vocabulary(for: library)
        XCTAssertTrue(half.namedEntities.isSuperset(of: ["Quillberry", "one@example.com"]))

        await learn("Two.", email: "two@example.com", from: two, listed: [one, two], in: service)
        let whole = await service.vocabulary(for: library)
        XCTAssertFalse(whole.namedEntities.contains("Quillberry"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(whole.namedEntities.isSuperset(of: ["one@example.com", "two@example.com"]))
    }

    func testClearingALibraryRemovesItsFiles() async {
        let service = ContainerVocabularyService(folder: folder)
        let document = UUID()
        await learn("The boiler.", email: "a@example.com", from: document, listed: [document], in: service)

        await service.clearVocabulary(for: library)

        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [])
        let words = await service.vocabulary(for: library)
        XCTAssertTrue(words.termFrequencies.isEmpty)
    }

    func testAQuestionGetsTheSameWordsWhateverOrderTheyWereLearnedIn() async {
        let addresses = (10..<50).map { "office\($0)@example.com" }
        var added: [[String]] = []
        for (number, order) in [addresses, addresses.reversed(), addresses.shuffled()].enumerated() {
            let service = ContainerVocabularyService(folder: folder.appendingPathComponent("\(number)"))
            let document = UUID()
            await service.learnFromDetectedEntities(
                order.map { (type: "email", value: $0) }, documentId: document, containerId: library)
            await service.documentIngested(document, containerId: library, listed: [document])
            added.append(await service.expandQuery("which office answers", containerId: library))
        }
        XCTAssertEqual(added[0].count, 15)
        XCTAssertEqual(added[0], added[1])
        XCTAssertEqual(added[0], added[2])
    }
}
