//
//  Night591VectorStoreFilesTests.swift
//  OpenIntelligenceTests
//
//  Two ways a library's search index lost passages through 5.9. Files that could not be read for a moment made the store
//  call itself empty, and leaving the app then saved that emptiness over the whole files. And a store told to read its
//  files again dropped the passages it had not saved yet.
//

import XCTest

@testable import OpenIntelligenceEngine

@MainActor
final class Night591VectorStoreFilesTests: XCTestCase {
    private let dimension = 4
    private var directory: URL!
    private var storageURL: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("night591-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        storageURL = directory.appendingPathComponent("vector_database_test.json")
    }

    override func tearDown() async throws {
        try? setReadable(true)
        try? FileManager.default.removeItem(at: directory)
    }

    private var files: [URL] {
        ["meta.json", "vectors.bin", "norms.bin"].map { directory.appendingPathComponent("vector_database_test_\($0)") }
    }

    private func setReadable(_ readable: Bool) throws {
        for file in files where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.setAttributes([.posixPermissions: readable ? 0o644 : 0o000], ofItemAtPath: file.path)
        }
    }

    private func passages(_ numbers: Range<Int>, of document: UUID = UUID()) -> [DocumentChunk] {
        numbers.map { number in
            DocumentChunk(
                documentId: document, content: "passage \(number)",
                embedding: (0..<dimension).map { $0 == number % dimension ? 1 : 0.01 * Float(number + 1) },
                metadata: ChunkMetadata(chunkIndex: number))
        }
    }

    private func openStore() -> BNNSVectorDatabase { BNNSVectorDatabase(dimension: dimension, storageURL: storageURL) }

    private func assertHolds(
        _ store: BNNSVectorDatabase, _ expected: [DocumentChunk], file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let held = try await store.allChunks()
        XCTAssertEqual(held.map(\.content), expected.map(\.content), file: file, line: line)
        let vectors = await store.getEmbeddings(forIndices: Array(expected.indices))
        XCTAssertEqual(vectors, expected.map(\.embedding), file: file, line: line)
    }

    // MARK: - Files that cannot be read for a moment

    func testLeavingTheAppAfterAFailedReadKeepsTheFiles() async throws {
        let stored = passages(0..<3)
        let first = openStore()
        try await first.storeBatch(chunks: stored)
        try await first.persist()
        let before = try files.map { try Data(contentsOf: $0) }

        try setReadable(false)
        let store = openStore()
        try await store.persist()
        try setReadable(true)

        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
        try await assertHolds(store, stored)
    }

    /// A count of 0 has the library rebuilt, and storing would write one document over all the others.
    func testAStoreThatCannotReadItsFilesSaysSoAndStoresNothing() async throws {
        let stored = passages(0..<3)
        let first = openStore()
        try await first.storeBatch(chunks: stored)
        try await first.persist()

        try setReadable(false)
        let store = openStore()
        do {
            let count = try await store.count()
            XCTFail("counted \(count) passages in files it could not read")
        } catch {}
        do {
            try await store.storeBatch(chunks: passages(3..<5))
            XCTFail("took passages for files it could not read")
        } catch {}
        try setReadable(true)

        let added = passages(3..<5)
        try await store.storeBatch(chunks: added)
        try await store.persist()
        try await assertHolds(openStore(), stored + added)
    }

    /// Files that do not belong together load empty, as they did. Only storing something writes them again.
    func testAStoreThatLoadedEmptySavesNothingOfItsOwnAccord() async throws {
        let document = UUID()
        let first = openStore()
        try await first.storeBatch(chunks: passages(0..<3, of: document))
        try await first.persist()
        let handle = try FileHandle(forWritingTo: files[1])
        try handle.truncate(atOffset: UInt64(2 * dimension * MemoryLayout<Float>.size))
        try handle.close()
        let before = try files.map { try Data(contentsOf: $0) }

        let store = openStore()
        let count = try await store.count()
        XCTAssertEqual(count, 0)
        try await store.persist()
        try await store.deleteChunks(forDocument: document)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    // MARK: - Reading the files again

    /// Sync finished, or another library was deleted, between two parts of an import.
    func testReadingAgainKeepsPassagesThatAreNotSavedYet() async throws {
        let saved = passages(0..<2)
        let waiting = passages(2..<5)
        let store = openStore()
        try await store.storeBatch(chunks: saved)
        try await store.persist()
        try await store.storeBatch(chunks: waiting)

        try await store.reload()
        try await assertHolds(store, saved + waiting)
        try await store.persist()
        try await assertHolds(openStore(), saved + waiting)
    }

    func testReadingAgainTakesInWhatSyncWroteAndKeepsWhatIsNotSavedYet() async throws {
        let saved = passages(0..<2)
        let fromAnotherDevice = passages(2..<4)
        let waiting = passages(4..<7)
        let store = openStore()
        try await store.storeBatch(chunks: saved)
        try await store.persist()
        try await store.storeBatch(chunks: waiting)
        let sync = openStore()
        try await sync.storeBatch(chunks: fromAnotherDevice)
        try await sync.persist()

        try await store.reload()
        try await assertHolds(store, saved + fromAnotherDevice + waiting)
        try await store.persist()
        try await assertHolds(openStore(), saved + fromAnotherDevice + waiting)
    }

    /// The files changed, and cannot be read or do not belong together at that moment.
    func testReadingAgainFromFilesThatCannotBeUsedLosesNothing() async throws {
        let saved = passages(0..<3)
        let waiting = passages(3..<5)
        let store = openStore()
        try await store.storeBatch(chunks: saved)
        try await store.persist()
        try await store.storeBatch(chunks: waiting)
        let sync = openStore()
        let fromAnotherDevice = passages(5..<6)
        try await sync.storeBatch(chunks: fromAnotherDevice)
        try await sync.persist()

        try setReadable(false)
        try await store.reload()
        try setReadable(true)
        try await assertHolds(store, saved + fromAnotherDevice + waiting)

        let handle = try FileHandle(forWritingTo: files[1])
        try handle.truncate(atOffset: UInt64(dimension * MemoryLayout<Float>.size))
        try handle.close()
        try await store.reload()
        try await assertHolds(store, saved + fromAnotherDevice + waiting)
        try await store.persist()
        try await assertHolds(openStore(), saved + fromAnotherDevice + waiting)
    }

    #if DEBUG
    /// A save that stopped between its two files left the store's own files changed. The passages are still waiting.
    func testReadingAgainAfterASaveThatFailedKeepsItsPassages() async throws {
        struct CutOff: Error {}
        let saved = passages(0..<2)
        let waiting = passages(2..<4)
        let store = openStore()
        try await store.storeBatch(chunks: saved)
        try await store.persist()
        try await store.storeBatch(chunks: waiting)
        await store.interruptMetadataWrites { _ in throw CutOff() }
        do {
            try await store.persist()
            XCTFail("the save was meant to fail")
        } catch is CutOff {}
        await store.interruptMetadataWrites(nil)

        try await store.reload()
        try await assertHolds(store, saved + waiting)
        try await store.persist()
        try await assertHolds(openStore(), saved + waiting)
    }
    #endif
}
