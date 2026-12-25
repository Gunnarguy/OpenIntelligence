//
//  Night591StoredNameTests.swift
//  OpenIntelligenceTests
//
//  The name an added file is stored under. Through 5.9 only a file could take a name, so a file with the name of a
//  listed document whose own file wasn't on the device read as "Already imported" (found 2026-12-25).
//  Not covered: the import that follows, sync's own naming, and how often a drop reads the saved list.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591StoredNameTests: XCTestCase {
    private let stem = "Night591-\(UUID().uuidString.prefix(8))"
    private let folder = AppSupportPaths.importedDocumentsDirectoryURL()
    private var sources: URL!
    private var wanted: String { "\(stem).txt" }

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("The names are looked up in the app's own folder, which on a Mac is the owner's library.")
        #else
            sources = FileManager.default.temporaryDirectory.appendingPathComponent(stem, isDirectory: true)
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        #endif
    }

    override func tearDown() async throws {
        guard let sources else { return }
        try? FileManager.default.removeItem(at: sources)
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasPrefix(stem) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    private func file(_ text: String) throws -> URL {
        let file = sources.appendingPathComponent("\(UUID().uuidString).txt")
        try Data(text.utf8).write(to: file)
        return file
    }

    private func listed(as name: String, hash: String?) -> Document {
        Document(
            filename: name, fileURL: folder.appendingPathComponent(name), fileHash: hash, contentType: .text, totalChunks: 1)
    }

    /// Runs `body` with this as the saved list. Nothing else gets a turn on the main actor before it's put back.
    private func with<T>(savedList: Data, _ body: () throws -> T) throws -> T {
        let list = AppSupportPaths.documentsMetadataURL()
        let before = FileManager.default.fileExists(atPath: list.path) ? try Data(contentsOf: list) : nil
        defer {
            if let before { try? before.write(to: list, options: .atomic) } else { try? FileManager.default.removeItem(at: list) }
        }
        try savedList.write(to: list, options: .atomic)
        return try body()
    }

    /// The names one file gets from a copy and from saved text, with this list.
    private func names(for text: String, savedList: Data) throws -> [String] {
        let source = try file(text)
        return try [
            { try IntentSupport.copyIntoImports(source, preferredFileName: self.wanted) },
            { try IntentSupport.store(Data(text.utf8), preferredFileName: self.wanted) },
        ].map { (add: () throws -> URL) in
            let stored = try with(savedList: savedList, add)
            defer { try? FileManager.default.removeItem(at: stored) }
            XCTAssertEqual(try String(contentsOf: stored, encoding: .utf8), text)
            return stored.lastPathComponent
        }
    }

    func testANameNobodyHasIsKept() throws {
        XCTAssertEqual(try names(for: "The rent is 900 dollars.", savedList: Data("[]".utf8)), [wanted, wanted])
    }

    func testAnotherFileLeavesTheNameToTheListedDocument() throws {
        for listedName in [wanted, wanted.uppercased()] {
            let list = try JSONEncoder().encode([listed(as: listedName, hash: "another file's")])
            XCTAssertEqual(
                try names(for: "The rent is 900 dollars.", savedList: list), ["\(stem)-2.txt", "\(stem)-2.txt"], listedName)
        }
    }

    /// Adding a document's own file or text again puts it back where the document looks for it.
    func testTheSameFileOrTextGetsItsNameBack() async throws {
        let text = "The rent is 900 dollars."
        let own = try await RAGService.computeDocumentHash(for: file(text))
        let list = try JSONEncoder().encode([listed(as: wanted, hash: own)])
        XCTAssertEqual(try names(for: text, savedList: list), [wanted, wanted])
    }

    /// Documents from before the app kept a hash can't be told apart, so nothing changes for them.
    func testADocumentWithoutAHashTakesNoName() throws {
        let list = try JSONEncoder().encode([listed(as: wanted, hash: nil)])
        XCTAssertEqual(try names(for: "The rent is 900 dollars.", savedList: list), [wanted, wanted])
    }

    func testEntriesThatCantBeReadLeaveTheOthersProtected() throws {
        let known = try JSONSerialization.jsonObject(with: JSONEncoder().encode([listed(as: wanted, hash: "another file's")]))
        let entries: [Any] = [5, NSNull(), "text", ["storageRelativePath": 7, "fileHash": []] as [String: Any], [Any]()]
        let list = try JSONSerialization.data(withJSONObject: entries + XCTUnwrap(known as? [Any]) + entries)
        XCTAssertEqual(try names(for: "The rent is 900 dollars.", savedList: list), ["\(stem)-2.txt", "\(stem)-2.txt"])
    }

    /// Any name can be a document's then, so a file never gets the one it came with.
    func testWithAListThatCantBeReadAFileGetsTheNextNumber() throws {
        for list in ["", "{", "{\"documents\": []}"] {
            XCTAssertEqual(
                try names(for: "The rent is 900 dollars.", savedList: Data(list.utf8)), ["\(stem)-2.txt", "\(stem)-2.txt"],
                "a list holding \"\(list)\"")
        }
    }

    /// The numbered name was given out as long as no file had it.
    func testANumberTheUnreadableListHoldsIsPassedOver() throws {
        let list = "{\"documents\": [{\"storageRelativePath\": \"ImportedDocuments\\/\(stem.uppercased())-2.txt\"}]}"
        XCTAssertEqual(
            try names(for: "The rent is 900 dollars.", savedList: Data(list.utf8)), ["\(stem)-3.txt", "\(stem)-3.txt"])
    }

    /// Nothing holds a name between the choice and the copy. The second file failed, and saved text replaced the first.
    func testFilesOfOneNameAddedAtOnceAllArrive() async throws {
        for round in 0..<20 {
            let name = "\(stem)-round\(round).txt"
            let texts = (0..<8).map { "File \($0) of round \(round)." }
            let copied = try texts.prefix(4).map { (text: $0, source: try file($0)) }
            let stored = try await withThrowingTaskGroup(of: (String, URL).self) { group in
                for (text, source) in copied {
                    group.addTask { (text, try IntentSupport.copyIntoImports(source, preferredFileName: name)) }
                }
                for text in texts.suffix(4) {
                    group.addTask { (text, try IntentSupport.store(Data(text.utf8), preferredFileName: name)) }
                }
                return try await group.reduce(into: [String: URL]()) { $0[$1.0] = $1.1 }
            }
            XCTAssertEqual(Set(stored.values).count, 8, "round \(round): two files have one place")
            for text in texts {
                let place = try XCTUnwrap(stored[text])
                XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), text, "round \(round)")
            }
        }
    }

    /// 5.9 could store a link in place of the file it led to. One that leads nowhere now still has the name.
    func testALinkThatLeadsNowhereDoesntStopTheNextFile() throws {
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent(wanted), withDestinationURL: sources.appendingPathComponent("gone.txt"))
        XCTAssertEqual(
            try names(for: "The rent is 900 dollars.", savedList: Data("[]".utf8)), ["\(stem)-2.txt", "\(stem)-2.txt"])
    }
}
