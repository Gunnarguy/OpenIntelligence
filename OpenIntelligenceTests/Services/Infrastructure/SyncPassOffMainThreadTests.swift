//
//  SyncPassOffMainThreadTests.swift
//  OpenIntelligenceTests
//
//  A sync pass must never hold the main thread. With approachable concurrency on (the project's
//  `SWIFT_APPROACHABLE_CONCURRENCY = YES`), a `nonisolated async` function runs on its caller's actor, so
//  `synchronizeConfiguredLibraries`, called from the main-actor `WorkspaceSyncService`, ran its file coordination on
//  the main thread. On the owner's iPhone on 2026-11-16 (build 150) iOS killed the app in the background for it
//  (0x8BADF00D, scene-update watchdog, 10 s), stopped inside `coordinatedMergeData` from
//  `WorkspaceSyncService+LibrarySync.swift:263`.
//
//  The test holds `containers.json` with another coordinator, as iCloud does, runs a pass from the main actor, and lets
//  the file go once the main actor has run five times meanwhile. A pass that holds the main thread never lets it, and the
//  file is let go after 20 s instead. Until 2026-12-24 the hold was a fixed 1.5 s and the runs were counted, which a busy
//  Mac failed with the pass where it belongs.
//

import XCTest
import os

@testable import OpenIntelligence

@MainActor
final class SyncPassOffMainThreadTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("syncmain-\(UUID().uuidString)")
        for name in ["local", "shared"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testASyncPassWaitingOnAHeldFileLeavesTheMainThreadFree() async throws {
        let localRoot = root.appendingPathComponent("local")
        let sharedRoot = root.appendingPathComponent("shared")
        let held = localRoot.appendingPathComponent("containers.json")
        try Data("[]".utf8).write(to: held)

        let suite = "SyncPassOffMainThreadTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = WorkspaceSyncService(defaults: defaults)

        let empty = WorkspaceInventory(containers: [], documents: [])
        try await assertTheMainActorRuns(whileWaitingFor: held) {
            try await service.synchronizeConfiguredLibraries(
                localRoot: localRoot,
                sharedRoot: sharedRoot,
                localInventory: empty,
                sharedInventory: empty,
                strategy: .mergeLibraries
            )
        }
    }

    /// Which of iCloud's libraries this device can take is asked in each pass before the pass itself, and waited for
    /// iCloud's list of deleted libraries on the main thread (found 2026-12-25).
    func testAskingWhichLibrariesToTakeLeavesTheMainThreadFree() async throws {
        let sharedRoot = root.appendingPathComponent("shared")
        let held = sharedRoot.appendingPathComponent(WorkspaceSyncService.deletedLibrariesFileName)
        try Data("[]".utf8).write(to: held)

        let suite = "SyncPassOffMainThreadTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = WorkspaceSyncService(defaults: defaults)

        let empty = WorkspaceInventory(containers: [], documents: [])
        try await assertTheMainActorRuns(whileWaitingFor: held) {
            _ = try await service.librariesToTake(from: empty, localInventory: empty, sharedRoot: sharedRoot)
        }
    }

    /// Runs `work` while another writer holds the file, until the main actor has run five times or for 20 s.
    private func assertTheMainActorRuns(whileWaitingFor held: URL, _ work: () async throws -> Void) async throws {
        let acquired = DispatchSemaphore(value: 0)
        let ranFiveTimes = DispatchSemaphore(value: 0)
        let letGo = OSAllocatedUnfairLock<(byTheMainActor: Bool, at: Date)?>(initialState: nil)
        Thread.detachNewThread {
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: held, options: [], error: &error) { _ in
                acquired.signal()
                let inTime = ranFiveTimes.wait(timeout: .now() + 20) == .success
                letGo.withLock { $0 = (inTime, Date()) }
            }
        }
        acquired.wait()

        let ticker = Task { @MainActor in
            for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(50)) }
            ranFiveTimes.signal()
        }

        try await work()
        let finished = Date()
        ticker.cancel()

        let release = try XCTUnwrap(letGo.withLock { $0 }, "The pass didn't wait for the held file; the test proves nothing.")
        XCTAssertGreaterThanOrEqual(finished, release.at)
        XCTAssertTrue(release.byTheMainActor, "The main actor did not run five times in the 20 s the pass waited.")
    }
}
