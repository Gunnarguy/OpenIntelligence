//
//  RoundTwoAppEngineTests.swift
//  OpenIntelligenceTests
//
//  The engine another app can build in, by its public calls (2026-12-24): the documents it lists right after a launch, two
//  engines with different folders, and what it says of an answer no document is behind. In folders of the tests' own.
//  Not covered: importing, asking and removing, which need the language model or write outside those folders, and making
//  a second library, which the engine's plan of one library refuses.
//

import XCTest

@testable import OpenIntelligenceEngine

@MainActor
final class RoundTwoAppEngineTests: XCTestCase {
    private var engine: OIEngine!
    private var folder: URL!
    private var folderStays = false

    private func newFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RoundTwoAppEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    override func setUp() async throws {
        folder = try newFolder()
        engine = OIEngine(configuration: OIEngineConfiguration(storageURL: folder))
    }

    override func tearDown() async throws {
        engine = nil
        if !folderStays { try? FileManager.default.removeItem(at: folder) }
    }

    /// Through 5.9 the first call after a launch said the library was empty.
    func testTheFirstCallAfterALaunchListsTheSavedDocuments() throws {
        // Listing starts the search service, which uses the folder for seconds after its engine is gone.
        folderStays = true
        let library = try XCTUnwrap(engine.listLibraries().first)
        let saved = Document(
            filename: "Lease.txt", fileURL: folder.appendingPathComponent("Lease.txt"), contentType: .text,
            containerId: library.id)
        try JSONEncoder().encode([saved]).write(to: AppSupportPaths.documentsMetadataURL())

        XCTAssertEqual(try engine.listDocuments(in: library.id).map(\.filename), ["Lease.txt"])
        XCTAssertThrowsError(try engine.listDocuments(in: UUID()), "a library that isn't there")
    }

    /// Through 5.9 the second engine moved the first one's libraries to its own folder.
    func testASecondEngineWithAnotherFolderIsRefusedAndTheFirstKeepsItsOwn() throws {
        let otherFolder = try newFolder()
        defer { try? FileManager.default.removeItem(at: otherFolder) }
        let libraries = engine.listLibraries().map(\.id)
        XCTAssertFalse(libraries.isEmpty)

        let other = OIEngine(configuration: OIEngineConfiguration(storageURL: otherFolder))
        XCTAssertTrue(other.listLibraries().isEmpty)
        XCTAssertThrowsError(try other.createLibrary(name: "Second")) { error in
            guard case OpenIntelligenceEngineError.invalidRequest(let message) = error else {
                XCTFail("Expected invalidRequest error but got \(error)")
                return
            }
            XCTAssertTrue(message.contains("storage folder"), message)
        }
        XCTAssertEqual(AppSupportPaths.baseDir().standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(engine.listLibraries().map(\.id), libraries)

        // One with the same folder shares it.
        let same = OIEngine(configuration: OIEngineConfiguration(storageURL: folder))
        XCTAssertEqual(same.listLibraries().map(\.id), libraries)
    }

    func testAFolderIsFreeOnceItsEngineIsGone() throws {
        engine = nil
        let otherFolder = try newFolder()
        defer { try? FileManager.default.removeItem(at: otherFolder) }
        let next = OIEngine(configuration: OIEngineConfiguration(storageURL: otherFolder))
        XCTAssertFalse(next.listLibraries().isEmpty)
        XCTAssertEqual(AppSupportPaths.baseDir().standardizedFileURL, otherFolder.standardizedFileURL)
    }

    /// The services that keep a folder of their own keep it in the storage folder a host gave.
    func testAServicesFolderIsInTheStorageFolder() {
        let service = OpenIntelligenceRuntimePaths.serviceFolder("OpenIntelligence/Gazetteers")
        XCTAssertEqual(
            service.standardizedFileURL,
            folder.appendingPathComponent("OpenIntelligence/Gazetteers", isDirectory: true).standardizedFileURL)
    }

    /// An answer from no passage came back with full confidence.
    func testAnAnswerWithNoDocumentsBehindItIsKnownByItsGatingDecision() {
        XCTAssertTrue(OIEngine.answeredWithoutDocuments("no_documents"))
        XCTAssertTrue(OIEngine.answeredWithoutDocuments("lenient, no_documents"))
        for decision in [nil, "", "verified", "no_documents_matched"] {
            XCTAssertFalse(OIEngine.answeredWithoutDocuments(decision), decision ?? "none")
        }
    }

    /// A refusal over an empty library carries the same decision, and through the first 5.9.1 builds it was also said to
    /// have been answered.
    func testOnlyAnAnswerIsWarnedAboutHavingNoPassage() {
        XCTAssertEqual(
            OIEngine.noPassageWarnings("no_documents", abstained: false),
            ["Answered without any passage from your documents."])
        XCTAssertEqual(OIEngine.noPassageWarnings("no_documents", abstained: true), [])
        XCTAssertEqual(OIEngine.noPassageWarnings("verified", abstained: false), [])
    }
}
