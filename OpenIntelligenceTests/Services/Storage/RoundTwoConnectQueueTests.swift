//
//  RoundTwoConnectQueueTests.swift
//  OpenIntelligenceTests
//
//  What the second round of 2026-12-24's fixes left for files another area owned: a library saved with an icon that is
//  no symbol, a cancelled import that iOS was told had failed, a repair started here while another device was still
//  importing into the library, and an action's engine that counted the app's guides toward the plan. Sync passes run
//  between temporary folders; the health check runs on a library of its own that is deleted after. Not covered: iCloud
//  itself, two real devices, the check two minutes after another device's import, and the overviews that start when
//  Apple's model becomes ready.
//

import Combine
import XCTest

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@testable import OpenIntelligence

@MainActor
final class RoundTwoConnectQueueTests: XCTestCase {
    private let tierKey = "entitlement.activeTier"
    private var root: URL!
    private var savedTier: Any?

    override func setUp() async throws {
        keepTheAppsSavedImportQueue()
        savedTier = UserDefaults.standard.object(forKey: tierKey)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RoundTwoConnect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedTier, forKey: tierKey)
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Icons that are no symbols

    private let replacements = [
        "microscope": "cross.vial", "anchor.circle.fill": "ferry.fill", "measuring.tape": "ruler.fill",
    ]

    private func isDrawn(_ name: String) -> Bool {
        #if canImport(UIKit)
            UIImage(systemName: name) != nil
        #else
            NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #endif
    }

    private func iconReadBack(_ icon: String) throws -> String {
        let saved = try JSONEncoder().encode(KnowledgeContainer(name: "Samples", icon: icon))
        return try JSONDecoder().decode(KnowledgeContainer.self, from: saved).icon
    }

    func testALibrarySavedWithAnIconThatIsNoSymbolGetsOneTheAppOffers() throws {
        let suggested = Set(
            LibraryIconSuggestionService.ContentDomain.allCases.flatMap {
                LibraryIconSuggestionService.iconsForDomain($0)
            })
        for (old, new) in replacements {
            XCTAssertFalse(isDrawn(old), "\(old) is a symbol now, so it needs no replacement")
            XCTAssertEqual(try iconReadBack(old), new)
            XCTAssertTrue(isDrawn(new), new)
            XCTAssertTrue(suggested.contains(new), "\(new) is not offered")
        }
        XCTAssertEqual(try iconReadBack("folder.fill"), "folder.fill")
    }

    /// Two devices that both hold the old name settle on the new one, and iCloud's list is then left alone.
    func testTheReplacedIconIsSentToICloudOnce() async throws {
        let suite = "RoundTwoConnectQueueTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(WorkspaceTier.pro.rawValue, forKey: tierKey)

        let library = KnowledgeContainer(name: "Samples", icon: "microscope", syncMode: .iCloudShared)
        let sides = ["phone", "mac", "icloud"].map { root.appendingPathComponent($0) }
        for side in sides {
            try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true)
            try JSONEncoder().encode([library]).write(to: side.appendingPathComponent("containers.json"))
        }
        let shared = sides[2].appendingPathComponent("containers.json")
        func libraries(_ side: URL) throws -> [KnowledgeContainer] {
            try JSONDecoder().decode(
                [KnowledgeContainer].self, from: Data(contentsOf: side.appendingPathComponent("containers.json")))
        }
        func pass(from device: URL) async throws {
            try await WorkspaceSyncService(defaults: defaults).synchronizeConfiguredLibraries(
                localRoot: device, sharedRoot: sides[2],
                localInventory: WorkspaceInventory(containers: try libraries(device), documents: []),
                sharedInventory: WorkspaceInventory(containers: try libraries(sides[2]), documents: []),
                strategy: .mergeLibraries)
        }

        try await pass(from: sides[0])
        let settled = try Data(contentsOf: shared)
        let text = String(decoding: settled, as: UTF8.self)
        XCTAssertTrue(text.contains("cross.vial"), "the new name reached iCloud")
        XCTAssertFalse(text.contains("microscope"))

        for device in [sides[1], sides[0], sides[1]] {
            try await pass(from: device)
            XCTAssertEqual(try Data(contentsOf: shared), settled, "\(device.lastPathComponent) wrote the list again")
        }
    }

    // MARK: - What iOS is told when an import ends

    func testACancelledImportIsReportedAsStoppedAndAFailedOneIsNot() {
        let bridge = IngestionRuntimeBridge.shared
        let handlers = (bridge.completeUserInitiatedIngestionHandler, bridge.finishLiveActivityHandler)
        defer {
            bridge.completeUserInitiatedIngestionHandler = handlers.0
            bridge.finishLiveActivityHandler = handlers.1
        }
        var told: [String] = []
        bridge.completeUserInitiatedIngestionHandler = { told.append("\($0) \($1)") }
        bridge.finishLiveActivityHandler = { _, _ in }

        let engine = RAGService()
        let endings: [[IngestionStage]] = [
            [.complete, .cancelled], [.cancelled], [.failed, .cancelled], [.complete, .failed], [.complete, .complete],
        ]
        for stages in endings {
            engine.ingestionItems = stages.map { item(in: nil, owner: nil, stage: $0) }
            engine.liveActivityTrackedIngestionIds = Set(engine.ingestionItems.map(\.id))
            engine.syncIngestionLiveActivity()
        }
        engine.ingestionItems = []
        XCTAssertEqual(told, ["false true", "false true", "false false", "false false", "true false"])
    }

    // MARK: - Another device's import

    /// Its file is not on this device, as another device's is not.
    private func item(
        in library: UUID?, owner: String?, leaseFor seconds: TimeInterval? = nil, stage: IngestionStage
    ) -> IngestionItem {
        IngestionItem(
            url: root.appendingPathComponent("\(UUID().uuidString).txt"), containerId: library,
            leaseOwnerDeviceId: owner, leaseExpiresAt: seconds.map { Date(timeIntervalSinceNow: $0) }, stage: stage)
    }

    private func saveQueue(_ items: [IngestionItem]) throws {
        let state = RAGService.PersistedIngestionQueueState(
            items: items,
            contexts: items.map { RAGService.PersistedIngestionContext(id: $0.id, context: .userInitiated) },
            tombstones: [], updatedAt: Date())
        try JSONEncoder().encode(state).write(to: AppSupportPaths.ingestionQueueURL(), options: .atomic)
    }

    /// An engine with a library that lists a document whose passages have not arrived. Its vectors are the live model's,
    /// so the health check does not start with a model change. Both go when the test ends.
    private func engineWithAnArrivingDocument() async throws -> (engine: RAGService, library: UUID) {
        #if os(macOS)
            let wouldAddToTheirOwnLibraries = true
        #else
            let wouldAddToTheirOwnLibraries = false
        #endif
        try XCTSkipIf(wouldAddToTheirOwnLibraries, "on a Mac the suite runs in the person's own container")
        let engine = RAGService()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        let library = try engine.containerService.createContainer(name: "Arriving \(UUID().uuidString.prefix(8))").id
        EmbeddingModelRecord.record(EmbeddingService.sharedCoreMLProvider.modelRevision, for: library)
        addTeardownBlock { @MainActor in
            engine.ingestionItems = []
            engine.documents.removeAll { $0.containerId == library }
            engine.clearSelfHealingSuppression(for: library)
            engine.containerService.deleteContainer(id: library)
            var recorded = UserDefaults.standard.dictionary(forKey: EmbeddingModelRecord.defaultsKey) ?? [:]
            recorded[library.uuidString] = nil
            UserDefaults.standard.set(recorded, forKey: EmbeddingModelRecord.defaultsKey)
        }
        engine.documents.append(
            Document(
                filename: "arriving.txt", fileURL: root.appendingPathComponent("arriving.txt"),
                storageRelativePath: "ImportedDocuments/arriving.txt", contentType: .text, totalChunks: 3,
                containerId: library))
        return (engine, library)
    }

    func testOnlyAnUnfinishedImportOfAnotherDeviceIntoThatLibraryCounts() throws {
        let engine = RAGService()
        defer { engine.ingestionItems = [] }
        let library = UUID()
        func importing(_ item: IngestionItem, into asked: UUID) -> Bool {
            engine.ingestionItems = [item]
            return engine.isAnotherDeviceImporting(into: asked)
        }
        XCTAssertTrue(importing(item(in: library, owner: "another-device", stage: .embedding), into: library))
        XCTAssertTrue(importing(item(in: library, owner: "another-device", stage: .queued), into: library))
        XCTAssertFalse(importing(item(in: library, owner: "another-device", stage: .complete), into: library))
        XCTAssertFalse(importing(item(in: UUID(), owner: "another-device", stage: .embedding), into: library))
        XCTAssertFalse(importing(item(in: library, owner: nil, stage: .embedding), into: library))
        XCTAssertFalse(
            importing(
                item(in: library, owner: WorkspaceSyncService.currentDeviceID(), stage: .embedding), into: library))

        let first = try XCTUnwrap(engine.containerService.containers.first?.id)
        XCTAssertTrue(
            importing(item(in: nil, owner: "another-device", stage: .embedding), into: first),
            "a file that names no library is the first one's")
    }

    /// The way another device's import is known here in use: its row is read from the saved queue, and its file is not on
    /// this device.
    func testAnotherDevicesImportCountsWhenItIsReadFromTheSavedQueue() async throws {
        let engine = RAGService()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
        defer { engine.ingestionItems = [] }
        let library = try XCTUnwrap(engine.containerService.containers.first?.id)
        let theirs = item(
            in: library, owner: "another-device-\(UUID().uuidString)", leaseFor: 3_600, stage: .embedding)
        engine.ingestionItems = []

        try saveQueue([theirs])
        await engine.restorePersistedIngestionQueueIfNeeded()
        XCTAssertTrue(engine.isAnotherDeviceImporting(into: library), "its passages are on their way")
        XCTAssertFalse(engine.isAnotherDeviceImporting(into: UUID()))
        XCTAssertFalse(engine.isImportRunning, "nothing is importing on this device")

        try saveQueue([])
        await engine.restorePersistedIngestionQueueIfNeeded()
        XCTAssertFalse(engine.isAnotherDeviceImporting(into: library), "that import has ended")
    }

    /// The person closed the row, or it is there for a rebuild, or that device stopped long ago.
    func testWhichOfAnotherDevicesSavedRowsCount() async throws {
        let engine = RAGService()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
        let library = try XCTUnwrap(engine.containerService.containers.first?.id)
        let device = "another-device-\(UUID().uuidString)"
        let closed = item(in: library, owner: device, leaseFor: 3_600, stage: .embedding)
        try Data("lease".utf8).write(to: closed.url)
        defer {
            engine.ingestionItems = []
            RAGService.otherDevicesImportsPutAway.remove(closed.id)
        }
        func counts(_ item: IngestionItem) async throws -> Bool {
            engine.ingestionItems = []
            try saveQueue([item])
            await engine.restorePersistedIngestionQueueIfNeeded()
            return engine.isAnotherDeviceImporting(into: library)
        }

        RAGService.otherDevicesImportsPutAway.insert(closed.id)
        let whenClosed = try await counts(closed)
        XCTAssertTrue(whenClosed, "it goes on there")
        XCTAssertFalse(engine.ingestionItems.contains { $0.id == closed.id }, "the closed row came back")

        var rebuild = item(in: library, owner: device, leaseFor: 3_600, stage: .embedding)
        rebuild.metrics.isRebuild = true
        let whenRebuilt = try await counts(rebuild)
        XCTAssertFalse(whenRebuilt)

        let whenAbandoned = try await counts(item(in: library, owner: device, leaseFor: -60, stage: .embedding))
        XCTAssertFalse(whenAbandoned, "a library would never be repaired again")
    }

    /// The other device removes the saved queue when its last import ends.
    func testAnotherDevicesRowGoesWithTheSavedQueue() async throws {
        let engine = RAGService()
        for _ in 0..<300 where !engine.hasLoadedDocumentsFromDisk { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(engine.hasLoadedDocumentsFromDisk)
        defer { engine.ingestionItems = [] }
        let library = try XCTUnwrap(engine.containerService.containers.first?.id)
        let theirs = item(
            in: library, owner: "another-device-\(UUID().uuidString)", leaseFor: 3_600, stage: .embedding)
        try Data("lease".utf8).write(to: theirs.url)
        engine.ingestionItems = []
        try saveQueue([theirs])
        await engine.restorePersistedIngestionQueueIfNeeded()
        XCTAssertTrue(engine.ingestionItems.contains { $0.id == theirs.id }, "nothing here could go")

        try FileManager.default.removeItem(at: AppSupportPaths.ingestionQueueURL())
        await engine.restorePersistedIngestionQueueIfNeeded()

        XCTAssertFalse(engine.ingestionItems.contains { $0.id == theirs.id }, "its row stayed until a relaunch")
        XCTAssertFalse(engine.isAnotherDeviceImporting(into: library), "the library is never checked again")
    }

    /// The person's own Rebuild does not wait. It is taken off the list again before its task starts, so nothing is
    /// rebuilt.
    func testThePersonsOwnRebuildRunsDuringAnotherDevicesImport() {
        let engine = RAGService()
        let library = UUID()
        defer {
            engine.ingestionItems = []
            engine.clearSelfHealingSuppression(for: library)
        }
        engine.ingestionItems = [item(in: library, owner: "another-device", leaseFor: 3_600, stage: .embedding)]
        XCTAssertTrue(engine.isAnotherDeviceImporting(into: library))

        engine.rebuildSemanticIndex(for: library)
        let waiting = engine.librariesWaitingForRebuild
        engine.suppressSelfHealing(for: [library])

        XCTAssertEqual(waiting, [library], "their Rebuild did nothing")
        XCTAssertTrue(engine.pendingSelfHealingContainerIds.isEmpty)
    }

    /// The other device's row can arrive while the check reads the store. Here it does as the check raises the banner,
    /// just before it asks for the repair, which is not stopped in this library.
    func testARepairIsRefusedWhenAnotherDevicesImportShowsUpDuringTheCheck() async throws {
        let (engine, library) = try await engineWithAnArrivingDocument()
        let theirs = item(in: library, owner: "another-device", leaseFor: 3_600, stage: .embedding)
        engine.ingestionItems = []
        var arrived = false
        var queued = false
        var watching = Set<AnyCancellable>()
        engine.$librariesNeedingIndexRebuild.sink { [weak engine] flagged in
            guard flagged.contains(library), !arrived else { return }
            arrived = true
            engine?.ingestionItems = [theirs]
        }.store(in: &watching)
        engine.$librariesWaitingForRebuild.sink { if $0.contains(library) { queued = true } }.store(in: &watching)

        await engine.evaluateSemanticIndexHealth(for: library)

        XCTAssertTrue(arrived, "the check never found the store empty")
        XCTAssertFalse(queued, "a document whose passages are on their way is being rebuilt")
        watching.removeAll()
    }

    /// The row can arrive before the check has read the store too. The task runs in the check's first wait.
    func testNoBannerIsRaisedWhenAnotherDevicesImportShowsUpWhileTheStoreIsRead() async throws {
        let (engine, library) = try await engineWithAnArrivingDocument()
        engine.suppressSelfHealing(for: [library])
        let theirs = item(in: library, owner: "another-device", leaseFor: 3_600, stage: .embedding)
        engine.ingestionItems = []
        let arrival = Task { @MainActor in engine.ingestionItems = [theirs] }

        await engine.evaluateSemanticIndexHealth(for: library)
        await arrival.value

        XCTAssertFalse(engine.librariesNeedingIndexRebuild.contains(library), "the passages are on their way")
        XCTAssertTrue(RAGService.healthChecksPutOff.contains(library), "nothing checks it when that import ends")
    }

    /// The library's repairs are stopped, so the check can only raise the banner: nothing is rebuilt and no model is
    /// loaded.
    func testTheHealthCheckWaitsForAnotherDevicesImport() async throws {
        let (engine, library) = try await engineWithAnArrivingDocument()
        engine.suppressSelfHealing(for: [library])

        engine.ingestionItems = [item(in: library, owner: "another-device", stage: .embedding)]
        await engine.evaluateSemanticIndexHealth(for: library)
        XCTAssertFalse(engine.librariesNeedingIndexRebuild.contains(library), "the passages are on their way")
        XCTAssertTrue(RAGService.healthChecksPutOff.contains(library))

        engine.ingestionItems = []
        await engine.evaluateSemanticIndexHealth(for: library)
        XCTAssertTrue(
            engine.librariesNeedingIndexRebuild.contains(library), "that import is over, and the passages are missing")
        XCTAssertFalse(RAGService.healthChecksPutOff.contains(library), "it was checked")
    }

    // MARK: - The app's guides

    func testEveryEngineAsksTheAppWhichDocumentsAreItsGuides() {
        let saved = RAGService.appGuideCheck
        defer { RAGService.appGuideCheck = saved }
        let guide = Document(
            filename: "guide.txt", fileURL: root.appendingPathComponent("guide.txt"),
            storageRelativePath: "ImportedDocuments/guide.txt", contentType: .text, totalChunks: 1, containerId: UUID())
        let engine = RAGService()
        RAGService.appGuideCheck = { $0.filename == "guide.txt" }
        XCTAssertTrue(engine.isAppGuide(guide), "an engine made before the app says so asks too")
        XCTAssertTrue(RAGService().isAppGuide(guide))
        RAGService.appGuideCheck = { _ in false }
        XCTAssertFalse(engine.isAppGuide(guide))
    }
}
