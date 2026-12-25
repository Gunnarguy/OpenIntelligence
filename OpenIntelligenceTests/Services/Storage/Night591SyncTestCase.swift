//
//  Night591SyncTestCase.swift
//  OpenIntelligenceTests
//
//  Devices that sync through one folder, for the 5.9.1 sync tests. A device is a temporary folder with settings of its
//  own, and another temporary folder stands for iCloud. A pass reads both sides' lists from disk, as the app does.
//  Not covered: iCloud itself, so nothing here is ever still downloading or uploading.
//

import XCTest

@testable import OpenIntelligence

@MainActor
class Night591SyncTestCase: XCTestCase {
    struct Device {
        let root: URL
        let defaults: UserDefaults
        let suite: String
        @MainActor var service: WorkspaceSyncService { WorkspaceSyncService(defaults: defaults) }
    }

    private(set) var root: URL!
    private var suites: [(UserDefaults, String)] = []
    var iCloud: URL { root.appendingPathComponent("icloud") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("night591sync-\(UUID().uuidString)")
        try makeFolders(in: iCloud)
    }

    override func tearDownWithError() throws {
        for (defaults, suite) in suites { defaults.removePersistentDomain(forName: suite) }
        suites = []
        try? FileManager.default.removeItem(at: root)
    }

    private func makeFolders(in side: URL) throws {
        try FileManager.default.createDirectory(
            at: side.appendingPathComponent("ImportedDocuments"), withIntermediateDirectories: true)
    }

    func device(_ name: String, tier: WorkspaceTier = .pro) throws -> Device {
        let suite = "Night591Sync-\(name)-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(tier.rawValue, forKey: "entitlement.activeTier")
        suites.append((defaults, suite))
        let folder = root.appendingPathComponent(name)
        try makeFolders(in: folder)
        return Device(root: folder, defaults: defaults, suite: suite)
    }

    // MARK: - Files

    func write<T: Encodable>(_ value: T, _ name: String, to side: URL) throws {
        try JSONEncoder().encode(value).write(to: side.appendingPathComponent(name))
    }

    func read<T: Decodable>(_ type: T.Type, _ name: String, from side: URL) -> T? {
        (try? Data(contentsOf: side.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func exists(_ path: String, on side: URL) -> Bool {
        FileManager.default.fileExists(atPath: side.appendingPathComponent(path).path)
    }

    /// An hour ago, so no pass takes the file for one still arriving.
    func age(_ url: URL, by seconds: TimeInterval = 3_600) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -seconds)], ofItemAtPath: url.path)
    }

    func libraries(on side: URL) -> [KnowledgeContainer] {
        read([KnowledgeContainer].self, "containers.json", from: side) ?? []
    }

    func library(_ name: String, on side: URL) -> KnowledgeContainer? {
        libraries(on: side).first { $0.name == name }
    }

    func names(on side: URL) -> [String] { libraries(on: side).map(\.name).sorted() }

    func documents(on side: URL) -> [Document] {
        read([Document].self, "documents_metadata.json", from: side) ?? []
    }

    func filenames(on side: URL) -> [String] { documents(on: side).map(\.filename).sorted() }

    func movedOff() -> Set<String> {
        Set(read([String].self, WorkspaceSyncService.movedOffLibrariesFileName, from: iCloud) ?? [])
    }

    // MARK: - What a library holds

    func passages(of library: UUID, on side: URL) -> BNNSVectorDatabase {
        BNNSVectorDatabase(dimension: 384, storageURL: side.appendingPathComponent("vector_database_\(library.uuidString).json"))
    }

    func passageCount(of library: UUID, on side: URL) async throws -> Int {
        try await passages(of: library, on: side).allChunks().count
    }

    /// Adds a document to a library on a device: its file, its line in the list, and one passage.
    @discardableResult
    func add(_ name: String, to library: KnowledgeContainer, on side: URL) async throws -> Document {
        let path = "ImportedDocuments/\(name)"
        let file = side.appendingPathComponent(path)
        try Data("The text of \(name)".utf8).write(to: file)
        try age(file)
        let document = Document(
            filename: name, fileURL: file, storageRelativePath: path, contentType: .text, totalChunks: 1,
            containerId: library.id)
        try write(documents(on: side) + [document], "documents_metadata.json", to: side)
        let store = passages(of: library.id, on: side)
        try await store.storeBatch(chunks: [
            DocumentChunk(
                documentId: document.id, content: name, embedding: (0..<384).map { $0 == 0 ? 1 : 0.01 },
                metadata: ChunkMetadata(chunkIndex: 0))
        ])
        try await store.persist()
        return document
    }

    func threadPath(_ id: UUID, in library: UUID) -> String { "EvidenceThreads/\(library.uuidString)/\(id.uuidString).json" }

    func save(_ thread: EvidenceThread, on side: URL, modified: Date? = nil) throws {
        let url = side.appendingPathComponent(threadPath(thread.id, in: thread.containerId))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(thread).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
    }

    func thread(_ id: UUID, in library: UUID, on side: URL) -> EvidenceThread? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: side.appendingPathComponent(threadPath(id, in: library))))
            .flatMap { try? decoder.decode(EvidenceThread.self, from: $0) }
    }

    // MARK: - Passes

    /// One sync pass of a device, and what it found.
    @discardableResult
    func sync(_ device: Device) async throws -> SyncPassFindings {
        let service = device.service
        let here = libraries(on: device.root)
        WorkspaceSyncService.updateSyncedLibraryIds(
            syncedNow: Set(here.filter { $0.syncMode == .iCloudShared }.map(\.id.uuidString)), in: device.defaults)
        _ = try await service.synchronizeConfiguredLibraries(
            localRoot: device.root, sharedRoot: iCloud,
            localInventory: WorkspaceInventory(containers: here, documents: documents(on: device.root)),
            sharedInventory: WorkspaceInventory(containers: libraries(on: iCloud), documents: documents(on: iCloud)),
            strategy: .mergeLibraries)
        return service.passFindings.withLock { $0 }
    }

    func set(_ mode: LibrarySyncMode, for library: UUID, on device: Device, chosen: Bool = true) throws {
        try device.service.setSyncMode(mode, of: [library], localRoot: device.root)
        if chosen { device.service.noteSyncModeChosen(mode, for: library) }
    }
}
