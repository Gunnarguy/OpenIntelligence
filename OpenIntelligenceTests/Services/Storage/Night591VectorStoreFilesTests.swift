//
//  Night591VectorStoreFilesTests.swift
//  OpenIntelligenceTests
//
//  Two ways a library's search index lost passages through 5.9. Files that could not be read for a moment made the store
//  call itself empty, and leaving the app then saved that emptiness over the whole files. And a store told to read its
//  files again dropped the passages it had not saved yet. Files that stay unreadable are moved aside when the person asks
//  for a rebuild, and `Night591UnreadableIndexTests` has the rest of that.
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

    /// Files of another model's vector size load empty, as they did, so a library can move to a new model. Only storing
    /// something writes them again.
    func testAStoreThatLoadedEmptySavesNothingOfItsOwnAccord() async throws {
        let document = UUID()
        let first = BNNSVectorDatabase(dimension: 512, storageURL: storageURL)
        try await first.storeBatch(chunks: (0..<2).map { number in
            DocumentChunk(
                documentId: document, content: "passage \(number)", embedding: [Float](repeating: 0.5, count: 512),
                metadata: ChunkMetadata(chunkIndex: number))
        })
        try await first.persist()
        let before = try files.map { try Data(contentsOf: $0) }

        let store = BNNSVectorDatabase(dimension: 384, storageURL: storageURL)
        let count = try await store.count()
        XCTAssertEqual(count, 0)
        try await store.persist()
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    // MARK: - Damaged files

    /// What an app that was closed during a delete leaves, a list cut short, a list alone, and part of a vector.
    private enum Damage: CaseIterable { case fewerVectors, listCutShort, vectorsGone, partOfAVector }

    private func damage(_ damage: Damage) throws {
        switch damage {
        case .fewerVectors: try cut(files[1], to: 2 * dimension * MemoryLayout<Float>.size)
        case .listCutShort: try cut(files[0], to: try Data(contentsOf: files[0]).count / 2)
        case .vectorsGone: try FileManager.default.removeItem(at: files[1])
        case .partOfAVector: try cut(files[1], to: 3 * dimension * MemoryLayout<Float>.size - 3)
        }
    }

    private func cut(_ file: URL, to length: Int) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(length))
        try handle.close()
    }

    /// Counted as an empty store, they had the app rebuild the library over them, with every passage's text still in the
    /// list. A deletion that "worked" left the document's text in them, and nothing noted it.
    func testDamagedFilesCountAsUnreadableAndAreLeftAlone() async throws {
        for kind in Damage.allCases {
            let document = UUID()
            let first = openStore()
            try await first.clear()
            try await first.storeBatch(chunks: passages(0..<3, of: document))
            try await first.persist()
            try damage(kind)
            let before = files.map { try? Data(contentsOf: $0) }

            let store = openStore()
            for _ in 0..<2 {
                do {
                    let count = try await store.count()
                    XCTFail("\(kind): counted \(count) passages")
                } catch VectorDatabaseError.filesUnreadable {}
            }
            do {
                try await store.deleteChunks(forDocument: document)
                XCTFail("\(kind): said the document's passages are gone")
            } catch VectorDatabaseError.filesUnreadable {}
            do {
                try await store.storeBatch(chunks: passages(3..<4))
                XCTFail("\(kind): took passages for damaged files")
            } catch VectorDatabaseError.filesUnreadable {}
            try await store.persist()
            XCTAssertEqual(files.map { try? Data(contentsOf: $0) }, before, "\(kind)")
            let isDamaged = await store.filesAreDamaged
            XCTAssertTrue(isDamaged, "\(kind)")

            // The last document of the library was deleted, so nothing in them is anyone's.
            try await store.clear()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [], "\(kind)")
            let count = try await store.count()
            XCTAssertEqual(count, 0, "\(kind)")
        }
    }

    /// Another device's files are put in place one at a time, the list first. Cut off there, a shorter list stood beside
    /// the vectors of the longer one before it. Through 5.9 that loaded as a save cut off, each passage with a vector of
    /// another. The norms file still belongs to the vectors, which tells the two apart.
    func testAShorterListBesideTheOldVectorsIsDamaged() async throws {
        let old = openStore()
        try await old.storeBatch(chunks: passages(0..<5))
        try await old.persist()
        let elsewhere = directory.appendingPathComponent("other.json")
        let other = BNNSVectorDatabase(dimension: dimension, storageURL: elsewhere)
        let shorter = passages(5..<8)
        try await other.storeBatch(chunks: shorter)
        try await other.persist()
        let arrived = ["meta.json", "vectors.bin", "norms.bin"].map { directory.appendingPathComponent("other_\($0)") }

        func replace(_ place: Int) throws { try Data(contentsOf: arrived[place]).write(to: files[place], options: .atomic) }
        try replace(0)
        do {
            let count = try await openStore().count()
            XCTFail("took \(count) passages with the vectors of others")
        } catch VectorDatabaseError.filesUnreadable {}
        try replace(1)
        try replace(2)
        try await assertHolds(openStore(), shorter)
    }

    /// Three vectors of 512 values take the room of four of 384. Read as a save cut off, the store of a library that
    /// moved to the smaller model had three passages with parts of the old vectors. And a save of the smaller model
    /// that was cut off is not the larger one's.
    func testAnotherModelsVectorsAreNotTakenForASaveCutOff() async throws {
        func stored(_ size: Int, _ numbers: Range<Int>) -> [DocumentChunk] {
            numbers.map { number in
                DocumentChunk(
                    documentId: UUID(), content: "passage \(number)",
                    embedding: (0..<size).map { sin(Float($0 * (number + 2))) }, metadata: ChunkMetadata(chunkIndex: number))
            }
        }
        let larger = BNNSVectorDatabase(dimension: 512, storageURL: storageURL)
        try await larger.storeBatch(chunks: stored(512, 0..<3))
        try await larger.persist()
        let count = try await BNNSVectorDatabase(dimension: 384, storageURL: storageURL).count()
        XCTAssertEqual(count, 0, "the library's rebuild replaces them")

        let smaller = BNNSVectorDatabase(dimension: 384, storageURL: storageURL)
        let kept = stored(384, 0..<3)
        try await smaller.storeBatch(chunks: kept)
        try await smaller.persist()
        let handle = try FileHandle(forWritingTo: files[1])
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(count: 384 * MemoryLayout<Float>.size))
        try handle.close()
        try await assertHolds(BNNSVectorDatabase(dimension: 384, storageURL: storageURL), kept)
    }

    /// Sync or another save wrote whole files where damaged ones were.
    func testDamagedFilesAreReadAgainOnceSomethingWroteThem() async throws {
        let first = openStore()
        try await first.storeBatch(chunks: passages(0..<3))
        try await first.persist()
        let whole = try files.map { try Data(contentsOf: $0) }
        try damage(.fewerVectors)
        let store = openStore()
        let countWhileDamaged = try? await store.count()
        XCTAssertNil(countWhileDamaged)

        for (file, data) in zip(files, whole) { try data.write(to: file, options: .atomic) }
        let count = try await store.count()
        XCTAssertEqual(count, 3)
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

    /// The files changed, and cannot be read or are damaged at that moment. The store still holds everything it read.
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

    /// A rebuild gave a passage a new vector, and sync then wrote the files from another device's older copy of it.
    func testReadingAgainKeepsTheNewerOfTwoCopiesOfAPassage() async throws {
        func copy(_ id: UUID, _ content: String, at seconds: TimeInterval, _ embedding: [Float]) -> DocumentChunk {
            DocumentChunk(
                id: id, documentId: UUID(), content: content, embedding: embedding,
                metadata: ChunkMetadata(chunkIndex: 0, createdAt: Date(timeIntervalSince1970: seconds)))
        }
        let newer = UUID(), older = UUID(), sameAge = UUID()
        let store = openStore()
        try await store.storeBatch(chunks: [
            copy(newer, "newer, unsaved", at: 200, [1, 0, 0, 0]), copy(older, "older, unsaved", at: 100, [0, 1, 0, 0]),
            copy(sameAge, "as old, unsaved", at: 100, [0, 0, 1, 0]),
        ])
        let sync = openStore()
        let other = passages(3..<4)
        try await sync.storeBatch(chunks: [
            copy(newer, "older, in the file", at: 100, [0, 0, 0, 1]), copy(older, "newer, in the file", at: 200, [0, 0, 1, 1]),
            copy(sameAge, "as old, in the file", at: 100, [0, 1, 1, 0]),
        ] + other)
        try await sync.persist()

        try await store.reload()
        try await store.persist()

        for held in [store, openStore()] {
            let all = try await held.allChunks()
            XCTAssertEqual(
                all.map(\.content), ["newer, in the file", "as old, in the file", "passage 3", "newer, unsaved"])
            let vectors = await held.getEmbeddings(forIndices: Array(all.indices))
            XCTAssertEqual(vectors, [[0, 0, 1, 1], [0, 1, 1, 0], other[0].embedding, [1, 0, 0, 0]])
        }
    }

    /// Sync took a deleted document out of the files while this store had something of its own to save.
    func testReadingAgainBringsNothingBackThatSyncRemoved() async throws {
        let deleted = UUID()
        let kept = passages(3..<5)
        let store = openStore()
        try await store.storeBatch(chunks: passages(0..<3, of: deleted) + kept)
        try await store.persist()
        let waiting = passages(5..<6)
        try await store.storeBatch(chunks: waiting)
        let sync = openStore()
        try await sync.deleteChunks(forDocument: deleted)

        try await store.reload()
        try await assertHolds(store, kept + waiting)
        try await store.persist()
        try await assertHolds(openStore(), kept + waiting)
    }

    // MARK: - Files that stay unreadable

    private var aside: [URL] { files.map { $0.appendingPathExtension("unreadable") } }
    private var asideLater: [URL] { files.map { $0.appendingPathExtension("unreadable-latest") } }

    func testARebuildMovesUnreadableFilesAsideAndTheStoreGoesOn() async throws {
        let first = openStore()
        try await first.storeBatch(chunks: passages(0..<3))
        try await first.persist()
        let before = try files.map { try Data(contentsOf: $0) }

        try setReadable(false)
        let store = openStore()
        let moved = try await store.setAsideUnreadableFiles()
        XCTAssertTrue(moved)
        let count = try await store.count()
        XCTAssertEqual(count, 0, "still says its files can't be read")

        let rebuilt = passages(0..<2)
        try await store.storeBatch(chunks: rebuilt)
        try await store.persist()
        try await assertHolds(openStore(), rebuilt)
        for file in aside {
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        XCTAssertEqual(try aside.map { try Data(contentsOf: $0) }, before, "the old files changed")
    }

    func testOnlyUnreadableFilesAreMoved() async throws {
        let store = openStore()
        let stored = passages(0..<3)
        try await store.storeBatch(chunks: stored)
        try await store.persist()
        let movedReadable = try await store.setAsideUnreadableFiles()
        XCTAssertFalse(movedReadable)
        try await assertHolds(openStore(), stored)

        // Unreadable when the banner went up, and readable by the time the person taps Rebuild.
        try setReadable(false)
        let again = openStore()
        let countWhileUnreadable = try? await again.count()
        XCTAssertNil(countWhileUnreadable)
        try setReadable(true)
        let movedAfterAll = try await again.setAsideUnreadableFiles()
        XCTAssertFalse(movedAfterAll)
        try await assertHolds(again, stored)

        // Read as damaged once, and whole on the last read, with the same size and date.
        let whole = try Data(contentsOf: files[0])
        func writeList(_ data: Data) throws {
            try data.write(to: files[0])
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_800_000_000)], ofItemAtPath: files[0].path)
        }
        try writeList(Data(repeating: 0, count: whole.count))
        let misread = openStore()
        let countWhileDamaged = try? await misread.count()
        XCTAssertNil(countWhileDamaged)
        try writeList(whole)
        let movedWhole = try await misread.setAsideUnreadableFiles()
        XCTAssertFalse(movedWhole)
        try await assertHolds(misread, stored)
        XCTAssertFalse((aside + asideLater).contains { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// The first set can be the only copy of something, and a second Rebuild used to write over it.
    func testTheFirstSetAndTheLatestAreKept() async throws {
        var sets: [[Data?]] = []
        for number in 0..<3 {
            let store = openStore()
            try await store.storeBatch(chunks: passages(number..<(number + 2)))
            try await store.persist()
            try cut(files[1], to: dimension * MemoryLayout<Float>.size)
            // The last one has no norms file, so the one of the set before it belongs to nothing.
            if number == 2 { try FileManager.default.removeItem(at: files[2]) }
            sets.append(files.map { try? Data(contentsOf: $0) })
            let moved = try await openStore().setAsideUnreadableFiles()
            XCTAssertTrue(moved)
            XCTAssertEqual(files.map { FileManager.default.fileExists(atPath: $0.path) }, [false, false, false])
            XCTAssertEqual(aside.map { try? Data(contentsOf: $0) }, sets[0], "the first set changed")
            if number > 0 { XCTAssertEqual(asideLater.map { try? Data(contentsOf: $0) }, sets[number]) }
        }
    }

    /// The files set aside hold the text of documents too, so emptying a library takes them.
    func testEmptyingTheStoreTakesTheFilesSetAside() async throws {
        let first = openStore()
        try await first.storeBatch(chunks: passages(0..<3))
        try await first.persist()
        try setReadable(false)
        let store = openStore()
        _ = try await store.setAsideUnreadableFiles()
        try await store.storeBatch(chunks: passages(0..<3))
        try await store.persist()
        try cut(files[1], to: 1)
        let later = openStore()
        _ = try await later.setAsideUnreadableFiles()
        XCTAssertTrue((aside + asideLater).allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        try await later.clear()

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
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
