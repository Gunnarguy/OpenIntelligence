//
//  Night591SyncPlanTests.swift
//  OpenIntelligenceTests
//
//  The plan and iCloud Sync (5.9.1): the guide library takes no room, more libraries in iCloud than fit don't stop the
//  rest, a plan that ends and comes back puts sync back, and a device where nothing syncs finds what iCloud has. Runs
//  over temporary folders (`Night591SyncTestCase`). Not covered: StoreKit.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591SyncPlanTests: Night591SyncTestCase {
    private func made(_ name: String, _ mode: LibrarySyncMode = .iCloudShared, at time: TimeInterval) -> KnowledgeContainer {
        KnowledgeContainer(name: name, createdAt: Date(timeIntervalSince1970: time), syncMode: mode)
    }

    // MARK: - Item 7: the guide library

    /// Through 5.9 ten libraries of a person's own and the guide counted as eleven, and none of them synced.
    func testTenLibrariesAndTheGuideSync() async throws {
        let phone = try device("phone")
        let guide = made("Guide", .localOnly, at: 0)
        let own = (1...10).map { made("Library \($0)", at: TimeInterval($0)) }
        phone.defaults.set(guide.id.uuidString, forKey: ContainerService.guideLibraryIdKey)
        try write([guide] + own, "containers.json", to: phone.root)

        try await sync(phone)

        XCTAssertEqual(libraries(on: iCloud).count, 10)
        XCTAssertFalse(names(on: iCloud).contains("Guide"))
        XCTAssertEqual(libraries(on: phone.root).count, 11)
    }

    func testAnEleventhLibraryOfOnesOwnIsStillOverTheLimit() throws {
        let phone = try device("phone")
        let guide = made("Guide", .localOnly, at: 0)
        phone.defaults.set(guide.id.uuidString, forKey: ContainerService.guideLibraryIdKey)
        let own = (1...11).map { made("Library \($0)", at: TimeInterval($0)) }

        XCTAssertNoThrow(try phone.service.enforceLibraryLimit(for: [guide] + own.dropLast()))
        XCTAssertThrowsError(try phone.service.enforceLibraryLimit(for: [guide] + own)) { error in
            XCTAssertEqual((error as? LibraryQuotaError)?.attemptedCount, 11)
        }
    }

    // MARK: - Item 11: what iCloud has

    func testAsManyAsFitComeInOldestFirstAndTheRestStayInICloud() async throws {
        let mac = try device("mac")
        let own = (1...8).map { made("Mine \($0)", $0 == 1 ? .iCloudShared : .localOnly, at: TimeInterval(100 + $0)) }
        try write(own, "containers.json", to: mac.root)
        let theirs = [made("Third", at: 30), made("First", at: 10), made("Second", at: 20)]
        try write(theirs, "containers.json", to: iCloud)
        for library in theirs { try await add("\(library.name).txt", to: library, on: iCloud) }
        let waiting = IngestionItem(
            url: iCloud.appendingPathComponent("ImportedDocuments/waiting.txt"),
            storageRelativePath: "ImportedDocuments/waiting.txt", containerId: theirs[0].id)
        try write(
            PersistedIngestionQueueStateRecord(items: [waiting], contexts: [], updatedAt: Date()), "ingestion_queue.json",
            to: iCloud)

        for _ in 0..<2 {
            let found = try await sync(mac)
            XCTAssertEqual(found.leftInICloud?.map(\.name), ["Third"])
        }

        XCTAssertEqual(libraries(on: mac.root).count, 10)
        XCTAssertEqual(filenames(on: mac.root), ["First.txt", "Second.txt"])
        XCTAssertEqual(names(on: iCloud), ["First", "Mine 1", "Second", "Third"])
        XCTAssertEqual(filenames(on: iCloud), ["First.txt", "Second.txt", "Third.txt"])
        XCTAssertTrue(exists("ImportedDocuments/Third.txt", on: iCloud))
        let count = try await passageCount(of: theirs[0].id, on: iCloud)
        XCTAssertEqual(count, 1)
        let queue = read(PersistedIngestionQueueStateRecord.self, "ingestion_queue.json", from: iCloud)
        XCTAssertEqual(queue?.items.map(\.id), [waiting.id], "the import waiting for another device")
    }

    /// One that was moved off iCloud and is listed there again is found too: a device on 5.9 put it back.
    func testADeviceWhereNothingSyncsFindsWhatItLacks() async throws {
        let phone = try device("phone")
        let here = made("Here", .localOnly, at: 1)
        let missing = made("Missing", at: 3)
        let older = made("Older", at: 2)
        let deletedThere = made("Deleted there", at: 4)
        let withdrawn = made("Moved off", at: 5)
        try write([here], "containers.json", to: phone.root)
        try write([here, missing, older, deletedThere, withdrawn], "containers.json", to: iCloud)
        try write([deletedThere.id.uuidString], WorkspaceSyncService.deletedLibrariesFileName, to: iCloud)
        try write([withdrawn.id.uuidString], WorkspaceSyncService.movedOffLibrariesFileName, to: iCloud)
        let before = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()

        let found = await phone.service.librariesOnlyInICloud(localRoot: phone.root, sharedRoot: iCloud)

        XCTAssertEqual(found?.map(\.name), ["Older", "Missing", "Moved off"])
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted(), before, "looking wrote something")
    }

    /// On a new device the list can still be on its way, so a missing one is asked for again.
    func testAnEmptyListIsAnAnswerAndAMissingOrDamagedOneIsNot() async throws {
        let phone = try device("phone")
        try write([made("Here", .localOnly, at: 1)], "containers.json", to: phone.root)
        let missing = await phone.service.librariesOnlyInICloud(localRoot: phone.root, sharedRoot: iCloud)
        XCTAssertNil(missing)

        try write([KnowledgeContainer](), "containers.json", to: iCloud)
        let nothing = await phone.service.librariesOnlyInICloud(localRoot: phone.root, sharedRoot: iCloud)
        XCTAssertEqual(nothing, [])

        try Data("[{".utf8).write(to: iCloud.appendingPathComponent("containers.json"))
        let unknown = await phone.service.librariesOnlyInICloud(localRoot: phone.root, sharedRoot: iCloud)
        XCTAssertNil(unknown)
    }

    func testNotNowIsRememberedUntilAnotherLibraryAppears() throws {
        let phone = try device("phone")
        let service = phone.service
        let first = ICloudLibrary(id: UUID(), name: "First")
        service.librariesFoundInICloud = [first]
        XCTAssertEqual(service.librariesToOffer, [first])
        service.declineFoundLibraries()
        XCTAssertEqual(service.librariesToOffer, [])
        XCTAssertEqual(service.librariesFoundInICloud, [first], "Settings still lists it")

        let second = ICloudLibrary(id: UUID(), name: "Second")
        service.librariesFoundInICloud = [first, second]
        XCTAssertEqual(service.librariesToOffer, [first, second])
    }

    func testTheOfferSaysHowManyFit() {
        let names = ["A", "B", "C"]
        XCTAssertFalse(WorkspaceSyncService.foundMessage(names, room: 3).contains("Your plan"))
        XCTAssertTrue(WorkspaceSyncService.foundMessage(names, room: 2).contains("room for 2 of them"))
        XCTAssertTrue(WorkspaceSyncService.foundMessage(names, room: 0).contains("no room"))
        XCTAssertEqual(WorkspaceSyncService.listed(["A", "B", "C", "D"]), "\u{201C}A\u{201D}, \u{201C}B\u{201D} and 2 more")
    }

    // MARK: - Item 8: a plan that ends and comes back

    func testALapseRemembersWhatSyncedAndTheReturnPutsItBack() async throws {
        let phone = try device("phone")
        let synced = made("Synced", at: 1)
        let local = made("Local", .localOnly, at: 2)
        try write([synced, local], "containers.json", to: phone.root)
        try await add("paper.txt", to: synced, on: phone.root)
        try await sync(phone)
        let inICloud = try FileManager.default.subpathsOfDirectory(atPath: iCloud.path).sorted()

        let paused = try phone.service.pauseSyncedLibraries(libraries(on: phone.root), localRoot: phone.root)

        XCTAssertEqual(paused.map(\.name), ["Synced"])
        XCTAssertEqual(libraries(on: phone.root).map(\.syncMode), [.localOnly, .localOnly])
        XCTAssertEqual(phone.service.pausedLibraries(in: libraries(on: phone.root)).map(\.name), ["Synced"])
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: iCloud.path).sorted(), inICloud)
        XCTAssertEqual(filenames(on: phone.root), ["paper.txt"])

        let resumed = try phone.service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root)

        XCTAssertEqual(resumed.map(\.name), ["Synced"])
        XCTAssertEqual(library("Synced", on: phone.root)?.syncMode, .iCloudShared)
        XCTAssertEqual(library("Local", on: phone.root)?.syncMode, .localOnly, "it never synced")
    }

    /// Deleted during the lapse, in a library that synced and in one that was Local Only already. Neither goes from
    /// another device when sync is back.
    func testAConversationDeletedDuringALapseStaysOnTheOtherDevices() async throws {
        let phone = try device("phone")
        let synced = made("Synced", at: 1)
        let local = made("Local", .localOnly, at: 2)
        try write([synced, local], "containers.json", to: phone.root)
        let chats = [synced, local].map { library in
            EvidenceThread(
                containerId: library.id, title: library.name,
                messages: [ChatMessage(role: .user, content: "Asked", timestamp: Date(timeIntervalSince1970: 9_000))])
        }
        for chat in chats { try save(chat, on: phone.root) }
        // Another device syncs the library that is Local Only here.
        try write([local], "containers.json", to: iCloud)
        try save(chats[1], on: iCloud)
        try await sync(phone)
        XCTAssertNotNil(thread(chats[0].id, in: synced.id, on: iCloud))

        _ = try phone.service.pauseSyncedLibraries(libraries(on: phone.root), localRoot: phone.root)
        for chat in chats {
            try FileManager.default.removeItem(at: phone.root.appendingPathComponent(threadPath(chat.id, in: chat.containerId)))
        }
        try write(chats.map(\.id.uuidString), EvidenceThreadStore.deletedThreadsFileName, to: phone.root)
        _ = try phone.service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root)
        try await sync(phone)

        for chat in chats { XCTAssertNotNil(thread(chat.id, in: chat.containerId, on: iCloud), chat.title) }
        XCTAssertEqual(read([String].self, EvidenceThreadStore.deletedThreadsFileName, from: iCloud) ?? [], [])
    }

    /// The list on screen, saved from memory while the first pass runs, says Local Only again.
    func testAnOldListSavedOverTheReturnIsPutRightAgain() async throws {
        let phone = try device("phone")
        let synced = made("Synced", at: 1)
        try write([synced], "containers.json", to: phone.root)
        try await sync(phone)
        let service = phone.service
        _ = try service.pauseSyncedLibraries(libraries(on: phone.root), localRoot: phone.root)
        phone.defaults.removeObject(forKey: WorkspaceSyncService.syncedLibraryIdsDefaultsKey)
        _ = try service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root)
        try set(.localOnly, for: synced.id, on: phone, chosen: false)

        XCTAssertEqual(
            try service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root).map(\.name), ["Synced"])
        try await sync(phone)
        _ = try service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root)
        XCTAssertEqual(
            service.savedIds(WorkspaceSyncService.pausedLibraryIdsDefaultsKey), [synced.id.uuidString],
            "the app's own list can still say Local Only and be saved")

        // The app's list has taken the mode (`takeModesSetBySync`).
        phone.defaults.removeObject(forKey: WorkspaceSyncService.modesSetBySyncDefaultsKey)
        _ = try service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root)
        XCTAssertEqual(service.savedIds(WorkspaceSyncService.pausedLibraryIdsDefaultsKey), [], "a whole pass has synced it")

        // From here Local Only is what a person chose.
        try set(.localOnly, for: synced.id, on: phone)
        XCTAssertEqual(try service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root).count, 0)
    }

    func testAPausedLibraryKeptLocalOnlyByThePersonStaysSo() async throws {
        let phone = try device("phone")
        let synced = made("Synced", at: 1)
        try write([synced], "containers.json", to: phone.root)
        let service = phone.service
        _ = try service.pauseSyncedLibraries(libraries(on: phone.root), localRoot: phone.root)
        service.noteSyncModeChosen(.localOnly, for: synced.id)

        XCTAssertEqual(service.pausedLibraries(in: libraries(on: phone.root)).count, 0)
        XCTAssertEqual(try service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root).count, 0)
        XCTAssertEqual(library("Synced", on: phone.root)?.syncMode, .localOnly)
    }

    /// Moved off iCloud on another device while this one's plan had ended.
    func testAPausedLibraryMovedOffElsewhereStaysLocalOnly() async throws {
        let phone = try device("phone")
        let synced = made("Synced", at: 1)
        let other = made("Other", at: 2)
        try write([synced, other], "containers.json", to: phone.root)
        try await add("paper.txt", to: synced, on: phone.root)
        try await sync(phone)
        let service = phone.service
        _ = try service.pauseSyncedLibraries(libraries(on: phone.root), localRoot: phone.root)
        try write([synced.id.uuidString], WorkspaceSyncService.movedOffLibrariesFileName, to: iCloud)
        _ = try service.resumePausedLibraries(libraries(on: phone.root), localRoot: phone.root)

        let found = try await sync(phone)

        XCTAssertEqual(found.movedOffElsewhere.map(\.name), ["Synced"])
        XCTAssertEqual(library("Synced", on: phone.root)?.syncMode, .localOnly)
        XCTAssertEqual(filenames(on: phone.root), ["paper.txt"])
        XCTAssertFalse(service.savedIds(WorkspaceSyncService.pausedLibraryIdsDefaultsKey).contains(synced.id.uuidString))
    }

    // MARK: - What is said

    func testANoticeStaysUntilItIsAnsweredAndTheReturnReplacesTheLapse() throws {
        let phone = try device("phone")
        let service = phone.service
        let a = ICloudLibrary(id: UUID(), name: "A")
        let paused = WorkspaceSyncService.pausedMessage(["A"])
        service.noteSync(.paused, [a])
        service.noteSync(.paused, [a])
        XCTAssertEqual(service.syncNotice, paused)
        XCTAssertEqual(phone.service.syncNotice, paused, "gone at the next launch")

        service.noteSync(.resumed, [a])
        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.resumedMessage(["A"]))
        service.dismissSyncNotice()
        XCTAssertNil(phone.service.syncNotice)
        service.noteSync(.resumed, [a])
        XCTAssertNil(service.syncNotice, "answered, and said again")
    }

    /// The line follows a new name, and goes when the library does or a person sets its mode.
    func testANoticeFollowsItsLibrary() throws {
        let service = try device("phone").service
        var library = made("A", .localOnly, at: 1)
        let second = made("B", .localOnly, at: 2)
        service.noteSync(.paused, WorkspaceSyncService.named([library, second]))
        library.name = "New name"

        service.refreshNotices(with: [library, second])
        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.pausedMessage(["New name", "B"]))
        service.noteSyncModeChosen(.localOnly, for: second.id)
        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.pausedMessage(["New name"]))
        service.refreshNotices(with: [second])
        XCTAssertNil(service.syncNotice)
    }

    func testLibrariesLeftInICloudAreNamedOnce() throws {
        let service = try device("phone").service
        let left = ICloudLibrary(id: UUID(), name: "Left")
        service.passFindings.withLock { $0 = SyncPassFindings(leftInICloud: [left]) }
        service.notePassFindings()
        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.leftInICloudMessage(["Left"]))
        service.dismissSyncNotice()

        service.passFindings.withLock { $0 = SyncPassFindings(leftInICloud: [left]) }
        service.notePassFindings()
        XCTAssertNil(service.syncNotice)
    }
}
