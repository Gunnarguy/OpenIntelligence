//
//  Night591MovingOffICloudTests.swift
//  OpenIntelligenceTests
//
//  Setting an iCloud library to Local Only (5.9.1): its copy leaves iCloud once, after every file is confirmed here,
//  the app can end between any two steps, other devices keep what they hold, and no later pass deletes from iCloud what
//  is Local Only here. Runs two devices over one folder (`Night591SyncTestCase`). Not covered: iCloud's own timing, and
//  the wait for the list to be uploaded.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591MovingOffICloudTests: Night591SyncTestCase {
    /// Everything iCloud lists can be had from it.
    private func assertWhatICloudListsIsThere(_ message: String, line: UInt = #line) {
        for document in documents(on: iCloud) {
            XCTAssertTrue(
                exists(document.storageRelativePath ?? "none", on: iCloud), "\(message): \(document.filename)", line: line)
        }
    }

    private func confirm(on device: Device) async throws -> ConfirmedICloudCopy {
        let copy = try await device.service.confirmICloudCopy(of: papers.id, localRoot: device.root, sharedRoot: iCloud)
        return try XCTUnwrap(copy)
    }

    // MARK: - A Local Only library and iCloud

    /// Through 5.9 every pass of a device that had a library as Local Only took it out of iCloud with its files.
    func testAPassLeavesInICloudWhatIsLocalOnlyHere() async throws {
        try await makeSyncedDevices()
        try set(.localOnly, for: papers.id, on: mac)

        for _ in 0..<2 { try await sync(mac) }

        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"])
        try await assertComplete(on: iCloud, "iCloud")
        try await assertComplete(on: mac.root, "the Mac")
        try await sync(phone)
        try await assertComplete(on: phone.root, "the phone")
    }

    func testAConversationDeletedInALocalOnlyLibraryStaysOnTheOtherDevices() async throws {
        try await makeSyncedDevices()
        try mac.service.makeLocalOnlyOnDisk(papers.id, localRoot: mac.root)
        try await sync(mac)
        try FileManager.default.removeItem(at: mac.root.appendingPathComponent(threadPath(chat, in: papers.id)))
        try write([chat.uuidString], EvidenceThreadStore.deletedThreadsFileName, to: mac.root)

        try await sync(mac)
        try await sync(phone)

        XCTAssertNotNil(thread(chat, in: papers.id, on: phone.root))
        XCTAssertNotNil(thread(chat, in: papers.id, on: iCloud))

        // Set to iCloud Sync again: gone here, and still not deleted there.
        try set(.iCloudShared, for: papers.id, on: mac)
        try await sync(mac)
        try await sync(phone)
        XCTAssertNil(thread(chat, in: papers.id, on: mac.root))
        XCTAssertNotNil(thread(chat, in: papers.id, on: phone.root))
    }

    func testAConversationDeletedElsewhereStaysInALocalOnlyLibrary() async throws {
        try await makeSyncedDevices()
        try set(.localOnly, for: papers.id, on: mac)
        try FileManager.default.removeItem(at: phone.root.appendingPathComponent(threadPath(chat, in: papers.id)))
        try write([chat.uuidString], EvidenceThreadStore.deletedThreadsFileName, to: phone.root)
        try await sync(phone)
        XCTAssertNil(thread(chat, in: papers.id, on: iCloud))

        try await sync(mac)

        XCTAssertNotNil(thread(chat, in: papers.id, on: mac.root))
        let hidden = read([String].self, EvidenceThreadStore.deletedThreadsFileName, from: mac.root) ?? []
        XCTAssertFalse(hidden.contains(chat.uuidString), "the file is there and the chat list would hide it")
    }

    // MARK: - The switch

    func testTheCopyLeavesICloudOnceAndEverythingStaysHere() async throws {
        try await makeSyncedDevices()
        let copy = try await confirm(on: phone)
        try phone.service.makeLocalOnlyOnDisk(papers.id, localRoot: phone.root)

        let left = try await phone.service.removeFromICloud(copy, sharedRoot: iCloud)

        XCTAssertEqual(left, 0)
        XCTAssertEqual(names(on: iCloud), ["Other"])
        XCTAssertEqual(filenames(on: iCloud), ["other.txt"])
        XCTAssertEqual(movedOff(), [papers.id.uuidString])
        XCTAssertFalse(exists("ImportedDocuments/paper.txt", on: iCloud))
        XCTAssertFalse(exists("EvidenceThreads/\(papers.id.uuidString)", on: iCloud))
        let names = try FileManager.default.contentsOfDirectory(atPath: iCloud.path)
        XCTAssertEqual(names.filter { $0.contains(papers.id.uuidString) }, [])
        XCTAssertTrue(exists("ImportedDocuments/other.txt", on: iCloud), "the other library's file")
        try await assertComplete(on: phone.root, "the phone")
        XCTAssertEqual(library("Papers", on: phone.root)?.syncMode, .localOnly)

        try await sync(phone)
        try await assertComplete(on: phone.root, "the phone after a pass")
        XCTAssertEqual(self.names(on: iCloud), ["Other"])
    }

    func testTheOtherDeviceKeepsItAsLocalOnlyAndSaysSoOnce() async throws {
        try await makeSyncedDevices()
        let copy = try await confirm(on: phone)
        try phone.service.makeLocalOnlyOnDisk(papers.id, localRoot: phone.root)
        _ = try await phone.service.removeFromICloud(copy, sharedRoot: iCloud)

        let first = try await sync(mac)

        XCTAssertEqual(first.movedOffElsewhere.map(\.name), ["Papers"])
        XCTAssertEqual(library("Papers", on: mac.root)?.syncMode, .localOnly)
        try await assertComplete(on: mac.root, "the Mac")
        XCTAssertEqual(names(on: iCloud), ["Other"], "the Mac put it back")

        let second = try await sync(mac)
        XCTAssertEqual(second.movedOffElsewhere, [])
        try await assertComplete(on: mac.root, "the Mac after a second pass")

        // A device that never had it isn't given it.
        let iPad = try device("ipad")
        try write([KnowledgeContainer(name: "Mine", syncMode: .iCloudShared)], "containers.json", to: iPad.root)
        try await sync(iPad)
        XCTAssertEqual(names(on: iPad.root), ["Mine", "Other"])
    }

    /// The app ends after each number of steps, and the Mac syncs before it's opened again. What iCloud lists can be had
    /// from it meanwhile. The move then goes on by itself and ends as one that ran through: this device has everything,
    /// the Mac keeps its own copy, and iCloud has none. Before, a library whose check was cut short stayed in sync, and
    /// what a later step had left in iCloud stayed there.
    func testAMoveCutShortAfterAnyStepGoesOnAtTheNextLaunch() async throws {
        for steps in 0...5 {
            try? FileManager.default.removeItem(at: root)
            try setUpWithError()
            try await makeSyncedDevices()
            let service = phone.service
            let copy = try await confirm(on: phone)
            service.changeSavedIds(WorkspaceSyncService.unfinishedMovesDefaultsKey) { _ = $0.insert(papers.id.uuidString) }
            if steps > 0 { try service.makeLocalOnlyOnDisk(papers.id, localRoot: phone.root) }
            if steps > 1 { try service.markMovedOffICloud(papers.id, sharedRoot: iCloud) }
            if steps > 2 { try service.removeDocumentsFromICloudsList(copy, sharedRoot: iCloud) }
            if steps > 3 { try service.removeLibraryFromICloudsList(papers.id, sharedRoot: iCloud) }
            // Within step 6: one file is gone and the rest are still there.
            if steps > 4 {
                let one = ConfirmedICloudCopy(
                    library: copy.library, documents: copy.documents, files: Array(copy.files.prefix(1)))
                service.removeFilesFromICloud(one, sharedRoot: iCloud)
            }

            assertWhatICloudListsIsThere("after \(steps) steps")
            try await sync(mac)
            assertWhatICloudListsIsThere("after \(steps) steps and the Mac's pass")
            try await assertComplete(on: phone.root, "the phone after \(steps) steps")

            let opened = phone.service
            let wentOn = await opened.goOnWithUnfinishedMoves { _ in }

            XCTAssertTrue(wentOn)
            XCTAssertEqual(
                opened.syncNotice, WorkspaceSyncService.movedOffMessage("Papers", problem: nil), "after \(steps) steps")
            XCTAssertEqual(opened.savedIds(WorkspaceSyncService.unfinishedMovesDefaultsKey), [])
            XCTAssertFalse(opened.hasCopyLeftInICloud(papers.id), "after \(steps) steps")
            for _ in 0..<2 {
                try await sync(phone)
                try await sync(mac)
            }
            try await assertComplete(on: phone.root, "the phone after \(steps) steps")
            try await assertComplete(on: mac.root, "the Mac after \(steps) steps")
            XCTAssertEqual(library("Papers", on: phone.root)?.syncMode, .localOnly, "after \(steps) steps")
            XCTAssertEqual(library("Papers", on: mac.root)?.syncMode, .localOnly, "after \(steps) steps")
            XCTAssertEqual(names(on: iCloud), ["Other"], "after \(steps) steps")
            XCTAssertEqual(originals(on: iCloud), ["other.txt"], "after \(steps) steps")
            let left = try FileManager.default.contentsOfDirectory(atPath: iCloud.path)
            XCTAssertEqual(left.filter { $0.contains(papers.id.uuidString) }, [], "after \(steps) steps")
        }
    }

    /// No other library syncs, so the launch has no pass that finds iCloud's folder.
    func testAMoveOfTheOnlyLibraryThatSyncedGoesOn() async throws {
        try await makeSyncedDevices()
        try set(.localOnly, for: other.id, on: phone)
        try phone.service.makeLocalOnlyOnDisk(papers.id, localRoot: phone.root)
        phone.service.changeSavedIds(WorkspaceSyncService.unfinishedMovesDefaultsKey) { _ = $0.insert(papers.id.uuidString) }

        let service = phone.service
        await service.goOnWithUnfinishedMoves { _ in }

        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.movedOffMessage("Papers", problem: nil))
        XCTAssertEqual(names(on: iCloud), ["Other"])
        XCTAssertEqual(originals(on: iCloud), ["other.txt"])
        try await assertComplete(on: phone.root, "the phone")
    }

    /// Setting it back to iCloud Sync takes the move back, and one that can't go on ends as a move that failed.
    func testAMoveTakenBackDoesNotGoOnAndOneThatCantIsSaid() async throws {
        try await makeSyncedDevices()
        let service = phone.service
        let key = WorkspaceSyncService.unfinishedMovesDefaultsKey
        service.changeSavedIds(key) { _ = $0.insert(papers.id.uuidString) }
        service.noteSyncModeChosen(.iCloudShared, for: papers.id)
        let wentOn = await service.goOnWithUnfinishedMoves { _ in XCTFail("it went on") }
        XCTAssertFalse(wentOn)

        service.changeSavedIds(key) { _ = $0.insert(papers.id.uuidString) }
        try cutVectorsShort(of: papers.id, on: iCloud)
        await service.goOnWithUnfinishedMoves { _ in }

        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.movedOffMessage("Papers", problem: .stillDownloading))
        XCTAssertEqual(library("Papers", on: phone.root)?.syncMode, .localOnly)
        XCTAssertTrue(service.hasCopyLeftInICloud(papers.id))
        XCTAssertEqual(service.savedIds(key), [])
        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"])
    }

    /// The Mac's pass read iCloud's lists before the phone moved the library off, and wrote them after. The library went
    /// back in iCloud, and the phone went on saying its copy was removed.
    func testAPassThatBeganBeforeTheMoveDoesNotPutTheLibraryBack() async throws {
        try await makeSyncedDevices()
        let copy = try await confirm(on: phone)
        try phone.service.makeLocalOnlyOnDisk(papers.id, localRoot: phone.root)
        // The Mac's pass waits for its own list, which it writes between the two.
        let list = mac.root.appendingPathComponent("containers.json")
        let isHeld = DispatchSemaphore(value: 0)
        let letGo = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: list, options: [], error: &error) { _ in
                isHeld.signal()
                _ = letGo.wait(timeout: .now() + 20)
            }
        }
        // In a function of its own: an async one can't call `wait`.
        func untilHeld() { isHeld.wait() }
        untilHeld()
        let pass = Task { () -> Bool in (try? await sync(mac)) != nil }
        try await Task.sleep(for: .seconds(1))
        _ = try await phone.service.removeFromICloud(copy, sharedRoot: iCloud)
        letGo.signal()
        _ = await pass.value

        XCTAssertEqual(names(on: iCloud), ["Other"])
        for _ in 0..<2 {
            try await sync(mac)
            try await sync(phone)
        }
        XCTAssertEqual(names(on: iCloud), ["Other"])
        XCTAssertEqual(library("Papers", on: mac.root)?.syncMode, .localOnly)
        try await assertComplete(on: mac.root, "the Mac")
        XCTAssertFalse(phone.service.hasCopyLeftInICloud(papers.id))
    }

    // MARK: - What stops it

    private func assertTheMoveStops(
        _ expected: MoveOffICloudProblem, because change: () async throws -> Void, line: UInt = #line
    ) async throws {
        try await change()
        let before = try FileManager.default.subpathsOfDirectory(atPath: iCloud.path).sorted()
        do {
            _ = try await confirm(on: phone)
            XCTFail("confirmed", line: line)
        } catch {
            XCTAssertEqual(error as? MoveOffICloudProblem, expected, line: line)
        }
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: iCloud.path).sorted(), before, line: line)
        XCTAssertEqual(movedOff(), [], line: line)
    }

    func testADocumentThatIsNotListedHereStopsIt() async throws {
        try await makeSyncedDevices()
        try await assertTheMoveStops(.notHere("paper.txt")) {
            try write(documents(on: phone.root).filter { $0.id != paper.id }, "documents_metadata.json", to: phone.root)
        }
    }

    func testAFileThatDiffersStopsIt() async throws {
        try await makeSyncedDevices()
        try await assertTheMoveStops(.differs("paper.txt")) {
            try Data("cut short".utf8).write(to: phone.root.appendingPathComponent("ImportedDocuments/paper.txt"))
        }
    }

    func testAPassageThatIsNotHereStopsIt() async throws {
        try await makeSyncedDevices()
        try await assertTheMoveStops(.passagesNotHere) {
            let store = passages(of: papers.id, on: phone.root)
            try await store.clear()
        }
    }

    func testAMessageThatIsNotHereStopsIt() async throws {
        try await makeSyncedDevices()
        try await assertTheMoveStops(.conversationsNotHere) {
            var there = try XCTUnwrap(thread(chat, in: papers.id, on: iCloud))
            there.messages.append(ChatMessage(role: .user, content: "Asked on the Mac"))
            try save(there, on: iCloud)
        }
    }

    func testAnUnfinishedImportStopsIt() async throws {
        try await makeSyncedDevices()
        try await assertTheMoveStops(.importUnfinished) {
            let item = IngestionItem(
                url: iCloud.appendingPathComponent("ImportedDocuments/new.txt"),
                storageRelativePath: "ImportedDocuments/new.txt", containerId: papers.id)
            try write(
                PersistedIngestionQueueStateRecord(items: [item], contexts: [], updatedAt: Date()), "ingestion_queue.json",
                to: iCloud)
        }
    }

    /// The Mac adds a document between the check and the removal.
    func testADocumentAddedMeanwhileKeepsTheWholeCopy() async throws {
        try await makeSyncedDevices()
        let copy = try await confirm(on: phone)
        try await add("new.txt", to: papers, on: iCloud)

        do {
            _ = try await phone.service.removeFromICloud(copy, sharedRoot: iCloud)
            XCTFail("removed a library with a document that isn't here")
        } catch {
            XCTAssertEqual(error as? MoveOffICloudProblem, .changedMeanwhile)
        }

        XCTAssertEqual(filenames(on: iCloud), ["new.txt", "other.txt", "paper.txt"])
        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"])
        XCTAssertTrue(exists("ImportedDocuments/paper.txt", on: iCloud))
        XCTAssertEqual(movedOff(), [], "the Mac would stop syncing it")
    }

    /// The same number of bytes as before, so only the date and the contents tell.
    func testAFileChangedSinceTheCheckStays() async throws {
        try await makeSyncedDevices()
        let copy = try await confirm(on: phone)
        try Data("Another device's text".utf8).write(to: iCloud.appendingPathComponent("ImportedDocuments/paper.txt"))

        let left = try await phone.service.removeFromICloud(copy, sharedRoot: iCloud)

        XCTAssertEqual(left, 1)
        XCTAssertTrue(exists("ImportedDocuments/paper.txt", on: iCloud))
    }

    func testALibraryDeletedFromICloudHasNothingToRemove() async throws {
        try await makeSyncedDevices()
        try write([papers.id.uuidString], WorkspaceSyncService.deletedLibrariesFileName, to: iCloud)
        let copy = try await phone.service.confirmICloudCopy(of: papers.id, localRoot: phone.root, sharedRoot: iCloud)
        XCTAssertNil(copy)
    }

    // MARK: - After it

    /// 5.9 doesn't know the list: it syncs its own copy and puts it back in iCloud.
    func testACopyADeviceOn59PutsBackIsLeftAlone() async throws {
        try await makeSyncedDevices()
        let oldLibraries = libraries(on: iCloud)
        let oldDocuments = documents(on: iCloud)
        let copy = try await confirm(on: phone)
        try phone.service.makeLocalOnlyOnDisk(papers.id, localRoot: phone.root)
        _ = try await phone.service.removeFromICloud(copy, sharedRoot: iCloud)

        try write(oldLibraries, "containers.json", to: iCloud)
        try write(oldDocuments, "documents_metadata.json", to: iCloud)
        try FileManager.default.copyItem(
            at: phone.root.appendingPathComponent("ImportedDocuments/paper.txt"),
            to: iCloud.appendingPathComponent("ImportedDocuments/paper.txt"))
        for _ in 0..<2 {
            try await sync(phone)
            try await sync(mac)
        }

        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"])
        XCTAssertTrue(exists("ImportedDocuments/paper.txt", on: iCloud), "the device on 5.9 can have the only other copy")
        XCTAssertEqual(library("Papers", on: phone.root)?.syncMode, .localOnly)
        XCTAssertEqual(library("Papers", on: mac.root)?.syncMode, .localOnly)
        try await assertComplete(on: phone.root, "the phone")
        try await assertComplete(on: mac.root, "the Mac")
        // Library Settings said nothing of it.
        XCTAssertTrue(phone.service.hasCopyLeftInICloud(papers.id))
        XCTAssertTrue(mac.service.hasCopyLeftInICloud(papers.id))

        // A device where nothing syncs has no passes, and finds it when it looks for libraries.
        let iPad = try device("ipad")
        var here = papers!
        here.syncMode = .localOnly
        try write([here], "containers.json", to: iPad.root)
        _ = await iPad.service.librariesOnlyInICloud(localRoot: iPad.root, sharedRoot: iCloud)
        XCTAssertTrue(iPad.service.hasCopyLeftInICloud(papers.id))
    }

    func testChoosingICloudSyncAgainPublishesItAndTheOldModeAloneDoesNot() async throws {
        try await makeSyncedDevices()
        let copy = try await confirm(on: phone)
        try phone.service.makeLocalOnlyOnDisk(papers.id, localRoot: phone.root)
        _ = try await phone.service.removeFromICloud(copy, sharedRoot: iCloud)

        // The list on screen, saved from before the switch, says iCloud Sync. Nobody chose it.
        try set(.iCloudShared, for: papers.id, on: phone, chosen: false)
        try await sync(phone)
        XCTAssertEqual(library("Papers", on: phone.root)?.syncMode, .localOnly)
        XCTAssertEqual(names(on: iCloud), ["Other"])

        try set(.iCloudShared, for: papers.id, on: phone)
        try await sync(phone)
        XCTAssertEqual(library("Papers", on: phone.root)?.syncMode, .iCloudShared)
        XCTAssertEqual(movedOff(), [])
        try await assertComplete(on: iCloud, "iCloud")
        XCTAssertEqual(phone.service.savedIds(WorkspaceSyncService.chosenForICloudDefaultsKey), [])

        try await sync(mac)
        try await assertComplete(on: mac.root, "the Mac")
    }

    func testWhatIsSaidMatchesWhatHappened() {
        let done = WorkspaceSyncService.movedOffMessage("Papers", problem: nil)
        XCTAssertEqual(done, "Papers is now Local Only and stays on this device. Its copy in iCloud is removed.")
        let problems: [MoveOffICloudProblem] = [
            .lastSyncDidNotFinish, .stillDownloading, .importUnfinished, .notHere("a.pdf"), .differs("a.pdf"),
            .passagesNotHere, .conversationsNotHere, .unreadable, .changedMeanwhile, .iCloudNotReached,
        ]
        for problem in problems {
            let said = WorkspaceSyncService.movedOffMessage("Papers", problem: problem)
            XCTAssertTrue(said.contains("Any copy it has in iCloud is still there because"), said)
        }
        XCTAssertTrue(
            WorkspaceSyncService.movedOffMessage("Papers", problem: .someFilesStayed).contains("still has part of it"))
        XCTAssertEqual(
            WorkspaceSyncService.movedOffMessage("Papers", problem: .couldNotSave),
            "Papers couldn't be saved as Local Only on this device, so it may go on syncing. Nothing was removed from iCloud.")
        XCTAssertFalse(
            WorkspaceSyncService.movingOffExplanation.contains("stops appearing"),
            "the other devices keep it, as the question has to say")
    }
}
