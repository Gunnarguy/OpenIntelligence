//
//  RoundTwoConnectImportsTests.swift
//  OpenIntelligenceTests
//
//  What imports and deletions leave behind, found on 2026-12-24: which deletions stay on this device, the words of
//  deleted libraries, whether a large PDF had words before its rebuild, and the names kept for each document. Files are
//  in a temporary folder; the last test lists a made-up document in the app the suite runs in and deletes it. Not
//  covered: iCloud, a launch, a large PDF's import.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoConnectImportsTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoundTwoImports-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func document(in library: UUID?, passages: Int = 1, words: Int? = nil) -> Document {
        let details = words.map {
            ProcessingMetadata(
                fileSizeMB: 1, totalCharacters: $0 * 6, totalWords: $0, extractionTimeSeconds: 0,
                chunkingTimeSeconds: 0, embeddingTimeSeconds: 0, totalProcessingTimeSeconds: 0, pagesProcessed: 1,
                ocrPagesCount: nil, chunkStats: ChunkStatistics(averageChars: 0, minChars: 0, maxChars: 0))
        }
        return Document(
            filename: "scan.pdf", fileURL: folder.appendingPathComponent("scan.pdf"), contentType: .pdf,
            totalChunks: passages, processingMetadata: details, containerId: library)
    }

    // MARK: - Deletions that stay on this device

    func testOnlyALocalOnlyLibrarysDeletionsStayHere() {
        let local = UUID()
        let shared = UUID()
        let another = UUID().uuidString
        let localDocument = document(in: local)
        let sharedDocument = document(in: shared)
        func kept(_ known: [String], _ deleted: [Document], first: UUID? = nil) -> Set<String> {
            Set(
                RAGService.deletionsKeptHere(
                    known: known, deleted: deleted, localOnly: [local], shared: [shared], firstLibrary: first))
        }

        XCTAssertEqual(kept([another], [localDocument, sharedDocument]), [another, localDocument.id.uuidString])
        // Deleted here while its library was Local Only, brought back by iCloud, and deleted again.
        XCTAssertEqual(kept([another, sharedDocument.id.uuidString], [sharedDocument]), [another])
        // A record from before libraries is in the first one.
        let early = document(in: nil)
        XCTAssertEqual(kept([], [early], first: local), [early.id.uuidString])
        XCTAssertEqual(kept([early.id.uuidString], [early], first: shared), [])
        // Nothing says which kind a library no longer listed was, so its deletion isn't sent now.
        let orphan = document(in: UUID())
        XCTAssertEqual(kept([orphan.id.uuidString], [orphan]), [orphan.id.uuidString])
        XCTAssertEqual(kept([], [orphan]), [])
    }

    // MARK: - Words of deleted libraries

    func testOnlyDeletedLibrariesLoseTheirWords() async throws {
        let deleted = UUID()
        let listed = UUID()
        let service = ContainerVocabularyService(folder: folder)
        for library in [deleted, listed] {
            let document = UUID()
            await service.learnFromDetectedEntities(
                [(type: "email", value: "ann@example.com")], documentId: document, containerId: library)
            await service.documentIngested(document, containerId: library, listed: [document])
        }
        // The one file a library had through 5.9.
        let earlier = UUID()
        try JSONEncoder().encode(
            ContainerVocabulary(
                containerId: earlier, lastUpdated: Date(), termFrequencies: ["old": 4], specificationCodes: [],
                namedEntities: ["Quillberry"], technicalPhrases: [], documentCount: 1, chunkCount: 1)
        ).write(to: folder.appendingPathComponent("\(earlier.uuidString).json"))

        let nextLaunch = ContainerVocabularyService(folder: folder)
        await nextLaunch.sweep(deletedLibraries: [deleted, earlier, UUID()])

        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(left.contains { $0.hasPrefix(deleted.uuidString) || $0.hasPrefix(earlier.uuidString) }, "\(left)")
        let kept = await nextLaunch.vocabulary(for: listed)
        XCTAssertTrue(kept.namedEntities.contains("ann@example.com"))
    }

    // MARK: - A large PDF's rebuild

    /// Through 5.9 a large PDF with no text was listed with one blank passage for each batch of pages.
    func testWhetherALargePDFHadWordsBeforeItsRebuild() {
        let library = UUID()
        XCTAssertFalse(RAGService.hadReadableText(document(in: library, passages: 20), batches: 20))
        XCTAssertTrue(RAGService.hadReadableText(document(in: library, passages: 21), batches: 20))
        XCTAssertTrue(RAGService.hadReadableText(document(in: library, passages: 1, words: 240), batches: 20))
        XCTAssertFalse(RAGService.hadReadableText(document(in: library, passages: 0), batches: 20))
        XCTAssertFalse(RAGService.hadReadableText(nil, batches: 20))
    }

    /// A one-page letter scanned at over 10 MB is one passage in one batch, which its record can't tell from a blank one.
    func testTheStoredPassagesSayWhetherALargePDFHadWords() {
        func passage(_ text: String) -> DocumentChunk {
            DocumentChunk(
                documentId: UUID(), content: text, embedding: [],
                metadata: ChunkMetadata(chunkIndex: 0, characterCount: text.count))
        }
        XCTAssertFalse(RAGService.hadReadableText(document(in: UUID(), passages: 1), batches: 1))
        XCTAssertTrue(RAGService.anyHasWords([passage("Dear Ann, the lease ends in May.")]))
        XCTAssertTrue(RAGService.anyHasWords([passage(""), passage("Page two")]))
        XCTAssertFalse(RAGService.anyHasWords([passage(""), passage(" \n")]))
        XCTAssertFalse(RAGService.anyHasWords([]))
    }

    // MARK: - Names

    /// A rebuild reads a document's names again under the same id.
    func testReadingADocumentAgainNeitherLosesNorDoublesItsNames() async {
        let service = GazetteerService(fileURL: folder.appendingPathComponent("names.json"))
        let id = UUID().uuidString
        // Words with a capital inside are found without the name data a new Simulator lacks.
        let text = "The QuillBerry boiler is covered by the HNSW plan."
        await service.extractAndAddTerms(from: text, source: id)
        let before = await service.matchingTerms(for: text).map(\.term)
        XCTAssertTrue(Set(before).isSuperset(of: ["QuillBerry", "HNSW"]), "\(before)")

        await service.extractAndAddTerms(from: text, source: id)

        let after = await service.matchingTerms(for: text).map(\.term)
        XCTAssertEqual(after, before)
    }

    func testAQuestionsNamesComeInTheSameOrderInWhateverOrderTheyWereRead() async {
        let names = ["Weiss", "Brown", "Adams", "Clark", "Smith", "SMITH", "Jones", "Young"]
        let question = "Did Young, Weiss, Smith, Jones, Clark, Brown or Adams sign?"
        for (number, order) in [names, names.reversed(), names.shuffled()].enumerated() {
            let service = GazetteerService(fileURL: folder.appendingPathComponent("names-\(number).json"))
            await service.addTerms(order, label: "Person", source: "lease")
            let found = await service.matchingTerms(for: question).map(\.term)
            XCTAssertEqual(found, ["Adams", "Brown", "Clark", "Jones", "Smith", "Weiss", "Young"])
        }
    }

    /// A document's names go when it is deleted, also when that was while they were read.
    func testADeletedDocumentsNamesAreNotKept() async throws {
        let engine = RAGService()
        // The list read at launch replaces what is in memory.
        for _ in 0..<100 where !engine.hasAppliedLoadedDocuments {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard engine.hasAppliedLoadedDocuments else {
            throw XCTSkip("The document list wasn't read in 10 seconds")
        }
        let library = try XCTUnwrap(engine.containerService.containers.first)
        let name = "QuillBerry\(UUID().uuidString.prefix(6).lowercased())X"
        let text = "The \(name) boiler is in the flat."
        func isKept() async -> Bool {
            await GazetteerService.shared.matchingTerms(for: text).contains { $0.term == name }
        }

        await engine.keepNames(in: text, of: UUID())
        let whenAlreadyGone = await isKept()
        XCTAssertFalse(whenAlreadyGone)

        let listed = document(in: library.id)
        engine.documents.append(listed)
        await engine.keepNames(in: text, of: listed.id)
        let whileListed = await isKept()
        XCTAssertTrue(whileListed)

        try await engine.removeDocument(listed)
        let afterItsDeletion = await isKept()
        XCTAssertFalse(afterItsDeletion)

        // A deletion under way: it is recorded, its names are out, and the document is still listed.
        engine.documents.append(listed)
        await engine.keepNames(in: text, of: listed.id)
        engine.documents.removeAll { $0.id == listed.id }
        let whileBeingDeleted = await isKept()
        XCTAssertFalse(whileBeingDeleted, "a deleted document's names came back")
    }
}
