//
//  Night591FileLossTests.swift
//  OpenIntelligenceTests
//
//  What could be lost through iCloud Sync before 5.9.1: a list that hasn't arrived taken for an empty one, two files
//  with one name, half of a search index taken for a whole one. And the opposite mistake: what a person deletes really
//  leaves iCloud and the other devices, wherever the app was closed in the middle. Runs two devices over one folder
//  (`Night591SyncTestCase`). Not covered: iCloud's own timing, and the versions it keeps when two devices save one list
//  at once (`NSFileVersion`), which a plain folder doesn't have.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591FileLossTests: Night591SyncTestCase {
    /// A pass or a check that has to wait for one of iCloud's lists.
    private func assertItWaits(
        for list: String, _ message: String = "", line: UInt = #line, _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("\(message): it went on without the \(list)", line: line)
        } catch WorkspaceSyncError.listUnavailable(let missing) {
            XCTAssertEqual(missing, list, message, line: line)
        } catch {
            XCTFail("\(message): \(error)", line: line)
        }
    }

    // MARK: - A list that hasn't arrived

    /// Through 5.9 the pass wrote this device's list over the late one and deleted every original it doesn't have.
    func testAMissingListIsWaitedForAndNothingIsWrittenOrRemoved() async throws {
        for (file, list) in [("documents_metadata.json", "list of documents"), ("containers.json", "list of libraries")] {
            try? FileManager.default.removeItem(at: root)
            try setUpWithError()
            try await makeSyncedDevices()
            // Only the Mac and iCloud have this one, and it's old enough for any clean-up.
            try await add("only on the mac.txt", to: papers, on: mac.root)
            try await sync(mac)
            try ageFiles(on: iCloud)
            let late = try Data(contentsOf: iCloud.appendingPathComponent(file))
            try remove(file, from: iCloud)
            let before = try contents(of: iCloud)
            let phoneBefore = try contents(of: phone.root)

            for _ in 0..<2 { await assertItWaits(for: list, file) { try await sync(phone) } }

            XCTAssertEqual(try contents(of: iCloud), before, "\(file): iCloud changed")
            XCTAssertEqual(try contents(of: phone.root), phoneBefore, "\(file): the phone changed")

            // It arrives, and everything is there for both.
            try late.write(to: iCloud.appendingPathComponent(file))
            try await sync(phone)
            try await sync(mac)
            for side in [iCloud, phone.root, mac.root] {
                XCTAssertEqual(filenames(on: side), ["only on the mac.txt", "other.txt", "paper.txt"], file)
                XCTAssertEqual(originals(on: side), ["only on the mac.txt", "other.txt", "paper.txt"], file)
            }
        }
    }

    /// A list that never comes, as when somebody removed it by hand. The clock isn't trusted for more than a day at once.
    func testTheWaitForAListEndsAfterSevenDaysOfUseAndStillRemovesNothing() async throws {
        try await makeSyncedDevices()
        try await add("only on the mac.txt", to: papers, on: mac.root)
        try await sync(mac)
        try ageFiles(on: iCloud)
        try remove("documents_metadata.json", from: iCloud)
        let service = phone.service
        let here = Set([papers.id, other.id])
        let start = Date()
        func look(onDay day: Int) async throws {
            try await service.requireICloudsLists(
                in: iCloud, here: here, now: start.addingTimeInterval(TimeInterval(day) * 86_400))
        }
        for day in [0, 400, 401, 402, 403, 404, 405] {
            await assertItWaits(for: "list of documents", "day \(day)") { try await look(onDay: day) }
        }
        try await look(onDay: 406)

        // The phone never had the Mac's document. Its file stays, and the Mac lists it again.
        try await sync(phone)
        XCTAssertEqual(originals(on: iCloud), ["only on the mac.txt", "other.txt", "paper.txt"])
        try await sync(mac)
        XCTAssertEqual(filenames(on: iCloud), ["only on the mac.txt", "other.txt", "paper.txt"])
        XCTAssertEqual(originals(on: mac.root), ["only on the mac.txt", "other.txt", "paper.txt"])
    }

    /// Nothing there at all is a first sync, and it has to work.
    func testAnEmptyFolderIsAFirstSync() async throws {
        try await makeSyncedDevices()
        try await assertComplete(on: iCloud, "iCloud")
    }

    /// Originals that no list names stay, however old they are.
    func testAFileNoListNamesStaysInICloud() async throws {
        try await makeSyncedDevices()
        let file = iCloud.appendingPathComponent("ImportedDocuments/nobody.txt")
        try Data("An original whose line hasn't arrived".utf8).write(to: file)
        try age(file, by: 90 * 86_400)
        for device in [phone!, mac!] { try await sync(device) }
        XCTAssertTrue(exists("ImportedDocuments/nobody.txt", on: iCloud))
    }

    func testADeletionIsRefusedWhileAListIsMissing() async throws {
        try await makeSyncedDevices()
        try remove("documents_metadata.json", from: iCloud)
        let before = try contents(of: iCloud)
        let service = phone.service

        do {
            try await service.deleteSharedLibrary(papers)
            XCTFail("deleted")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "iCloud is still downloading its list of documents. The shared library was not deleted. Try again in a moment.")
        }
        do {
            try await service.deleteDocumentFromICloud(paper)
            XCTFail("deleted")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "iCloud is still downloading its list of documents. The document was not deleted from iCloud. Try again in a moment.")
        }
        XCTAssertEqual(try contents(of: iCloud), before)
    }

    // MARK: - An original that is nowhere

    /// iCloud lists the document and shows no file, and this device has none either. The check passed over it.
    func testAnOriginalMissingHereAndInICloudStopsTheMove() async throws {
        try await makeSyncedDevices()
        for side in [phone.root, iCloud] { try remove("ImportedDocuments/paper.txt", from: side) }

        do {
            _ = try await phone.service.confirmICloudCopy(of: papers.id, localRoot: phone.root, sharedRoot: iCloud)
            XCTFail("confirmed")
        } catch {
            XCTAssertEqual(error as? MoveOffICloudProblem, .notHere("paper.txt"))
        }

        // The whole switch: the library is Local Only here, and iCloud keeps it for the Mac, which has the file.
        let service = phone.service
        let said = await service.moveLibraryOffICloud(papers) {}
        XCTAssertEqual(said, WorkspaceSyncService.movedOffMessage("Papers", problem: .notHere("paper.txt")))
        XCTAssertTrue(service.hasCopyLeftInICloud(papers.id))
        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"])
        XCTAssertEqual(movedOff(), [])
        try await sync(mac)
        try await assertComplete(on: iCloud, "iCloud, from the Mac")
    }

    /// A question asked on the Mac arrives between the check and the removal. The folder went whole before.
    func testAConversationAddedAfterTheCheckStaysInICloud() async throws {
        try await makeSyncedDevices()
        let copy = try await phone.service.confirmICloudCopy(of: papers.id, localRoot: phone.root, sharedRoot: iCloud)
        let confirmed = try XCTUnwrap(copy)
        let new = EvidenceThread(
            containerId: papers.id, title: "New", messages: [ChatMessage(role: .user, content: "Asked on the Mac")])
        try save(new, on: iCloud)

        _ = try await phone.service.removeFromICloud(confirmed, sharedRoot: iCloud)

        XCTAssertNotNil(thread(new.id, in: papers.id, on: iCloud))
        XCTAssertNil(thread(chat, in: papers.id, on: iCloud))
    }

    /// The same message with more text in iCloud isn't "here".
    func testALongerAnswerInICloudStopsTheMove() async throws {
        try await makeSyncedDevices()
        var there = try XCTUnwrap(thread(chat, in: papers.id, on: iCloud))
        let first = there.messages[0]
        there.messages[0] = ChatMessage(id: first.id, role: first.role, content: first.content + ", and more", timestamp: first.timestamp)
        try save(there, on: iCloud)
        do {
            _ = try await phone.service.confirmICloudCopy(of: papers.id, localRoot: phone.root, sharedRoot: iCloud)
            XCTFail("confirmed")
        } catch {
            XCTAssertEqual(error as? MoveOffICloudProblem, .conversationsNotHere)
        }
    }

    // MARK: - Two files with one name

    private func assertEachOpensItsOwn(_ texts: [UUID: String], on sides: [URL], _ message: String, line: UInt = #line) {
        for side in sides {
            for (document, text) in texts {
                XCTAssertEqual(self.text(of: document, on: side), text, "\(message), \(side.lastPathComponent)", line: line)
            }
        }
    }

    /// Two devices each add another "Lease.pdf" before they sync.
    func testTwoFilesWithOneNameAreBothKeptAndDeletingOneLeavesTheOther() async throws {
        try await makeSyncedDevices()
        let first = try await add("Lease.pdf", text: "The first lease", hashed: true, to: papers, on: phone.root)
        let second = try await add("Lease.pdf", text: "Another lease!!", hashed: true, to: other, on: mac.root)
        for _ in 0..<2 {
            try await sync(phone)
            try await sync(mac)
        }
        let sides: [URL] = [phone.root, mac.root, iCloud]
        assertEachOpensItsOwn([first.id: "The first lease", second.id: "Another lease!!"], on: sides, "synced")
        for side in sides { try ageFiles(on: side) }

        try await phone.service.deleteDocumentFromICloud(first)
        for _ in 0..<2 {
            try await sync(phone)
            try await sync(mac)
        }

        assertEachOpensItsOwn([second.id: "Another lease!!"], on: sides, "after the deletion")
        for side in sides {
            XCTAssertFalse(documents(on: side).contains { $0.id == first.id })
            let left = originals(on: side).compactMap {
                try? String(contentsOf: side.appendingPathComponent("ImportedDocuments/\($0)"), encoding: .utf8)
            }
            XCTAssertFalse(left.contains("The first lease"), "\(side.lastPathComponent) kept the deleted file")
        }
    }

    /// What 5.9 left in iCloud: two records with one path, and one of the two files.
    func testTwoRecordsThat59GaveOneFileAreTakenApart() async throws {
        try await makeSyncedDevices()
        let first = try await add("Lease.pdf", text: "The first lease", hashed: true, to: papers, on: phone.root)
        try await sync(phone)
        let second = try await add("Lease.pdf", text: "Another lease!!", hashed: true, to: other, on: mac.root)
        try write(documents(on: iCloud) + [second], "documents_metadata.json", to: iCloud)
        XCTAssertEqual(Set(documents(on: iCloud).filter { $0.filename == "Lease.pdf" }.map(\.storageRelativePath)).count, 1)

        for _ in 0..<2 {
            try await sync(mac)
            try await sync(phone)
        }

        assertEachOpensItsOwn(
            [first.id: "The first lease", second.id: "Another lease!!"], on: [phone.root, mac.root, iCloud], "taken apart")
    }

    /// One file in two libraries stays one file, and deleting one of its documents leaves it for the other.
    func testAFileTwoDocumentsNameStaysWhenOneIsDeleted() async throws {
        try await makeSyncedDevices()
        let first = try await add("shared.txt", text: "One file", hashed: true, to: papers, on: phone.root)
        let second = try await add("shared.txt", text: "One file", hashed: true, to: other, on: phone.root)
        try await sync(phone)
        XCTAssertEqual(originals(on: iCloud), ["other.txt", "paper.txt", "shared.txt"])
        for side in [phone.root, iCloud] { try ageFiles(on: side) }

        try await phone.service.deleteDocumentFromICloud(first)
        try await sync(phone)

        assertEachOpensItsOwn([second.id: "One file"], on: [phone.root, iCloud], "after the deletion")
    }

    // MARK: - Half of a search index

    /// The list of passages arrived and their vectors didn't. Loaded as empty, it was written over.
    func testHalfAnIndexInICloudIsLeftAloneOnBothSides() async throws {
        try await makeSyncedDevices()
        try cutVectorsShort(of: papers.id, on: iCloud)
        let there = indexFiles(of: papers.id, on: iCloud).map { try? Data(contentsOf: $0) }
        let here = indexFiles(of: papers.id, on: phone.root).map { try? Data(contentsOf: $0) }

        let found = try await sync(phone)

        XCTAssertEqual(found.indexesWaiting, ["Papers"])
        XCTAssertEqual(indexFiles(of: papers.id, on: iCloud).map { try? Data(contentsOf: $0) }, there)
        XCTAssertEqual(indexFiles(of: papers.id, on: phone.root).map { try? Data(contentsOf: $0) }, here)
        do {
            _ = try await phone.service.confirmICloudCopy(of: papers.id, localRoot: phone.root, sharedRoot: iCloud)
            XCTFail("confirmed")
        } catch {
            XCTAssertEqual(error as? MoveOffICloudProblem, .stillDownloading)
        }
    }

    /// One library's index can't be read here. It alone waits, in both directions, and the next library is synced whole.
    func testAnUnreadableIndexCostsOnlyItsOwnLibrary() async throws {
        try await makeSyncedDevices()
        try cutVectorsShort(of: papers.id, on: phone.root)
        try await add("later.txt", to: other, on: phone.root)
        let later = EvidenceThread(
            containerId: other.id, title: "Later", messages: [ChatMessage(role: .user, content: "Asked in the other library")])
        try save(later, on: phone.root)
        let there = indexFiles(of: papers.id, on: iCloud).map { try? Data(contentsOf: $0) }

        let found = try await sync(phone)

        XCTAssertEqual(found.indexesWaiting, ["Papers"])
        XCTAssertEqual(indexFiles(of: papers.id, on: iCloud).map { try? Data(contentsOf: $0) }, there, "iCloud's was written")
        let count = try await passageCount(of: other.id, on: iCloud)
        XCTAssertEqual(count, 2, "the library after it")
        XCTAssertNotNil(thread(later.id, in: other.id, on: iCloud))
        XCTAssertEqual(
            WorkspaceSyncService.waitingIndexMessage(found.indexesWaiting),
            "The search index of \u{201C}Papers\u{201D} couldn't be synced yet. It will try again.")
    }

    /// The app was closed while it wrote this device's index. iCloud's was written first, so it comes back from there.
    func testAnIndexCutShortByThisDeviceComesBackFromICloud() async throws {
        try await makeSyncedDevices()
        try cutVectorsShort(of: papers.id, on: phone.root)
        phone.defaults.set([papers.id.uuidString], forKey: WorkspaceSyncService.indexBeingWrittenDefaultsKey)

        let found = try await sync(phone)

        XCTAssertEqual(found.indexesWaiting, [])
        try await assertComplete(on: phone.root, "the phone")
        try await assertComplete(on: iCloud, "iCloud")
        XCTAssertEqual(phone.service.savedIds(WorkspaceSyncService.indexBeingWrittenDefaultsKey), [])
    }

    /// Deleted on the phone while the Mac has files a Rebuild set aside, or an index it can't read: the text in them is
    /// noted, to go when it can.
    func testADeletionFromAnotherDeviceIsOwedWhereItsTextIsStillHeld() async throws {
        for isSetAside in [true, false] {
            try? FileManager.default.removeItem(at: root)
            try setUpWithError()
            try await makeSyncedDevices()
            let library: UUID = papers.id
            defer { RAGService.passagesOwedRemoval[library] = nil }
            if isSetAside {
                let aside = BNNSVectorDatabase.setAsideSets(from: indexURL(of: library, on: mac.root)).first
                for (file, kept) in zip(indexFiles(of: library, on: mac.root), aside) {
                    try FileManager.default.copyItem(at: file, to: kept)
                }
            } else {
                try cutVectorsShort(of: library, on: mac.root)
            }

            try await phone.service.deleteDocumentFromICloud(paper)
            try await sync(mac)

            XCTAssertEqual(RAGService.passagesOwedRemoval[library], [paper.id], "set aside: \(isSetAside)")
        }
    }

    // MARK: - What is deleted leaves

    private func assertPaperIsGone(_ message: String, line: UInt = #line) async throws {
        for side in [iCloud, phone.root, mac.root] {
            let name = "\(message), \(side.lastPathComponent)"
            XCTAssertEqual(filenames(on: side), ["other.txt"], name, line: line)
            XCTAssertEqual(originals(on: side), ["other.txt"], name, line: line)
            let others = try await passageCount(of: other.id, on: side)
            XCTAssertEqual(others, 1, name, line: line)
            let passages = try await passageCount(of: papers.id, on: side)
            XCTAssertEqual(passages, 0, name, line: line)
        }
        // Each device keeps its own file for 30 days.
        for device in [phone!, mac!] {
            XCTAssertTrue(exists("OrphanedDocuments/paper.txt", on: device.root), message, line: line)
        }
    }

    /// The app is closed after each step of a deletion. A pass of either device finishes it.
    func testADocumentsDeletionIsFinishedWhereverItWasCutOff() async throws {
        for steps in 1...3 {
            try? FileManager.default.removeItem(at: root)
            try setUpWithError()
            try await makeSyncedDevices()
            let service = phone.service
            try service.recordDeletedDocument(paper.id, sharedRoot: iCloud)
            if steps > 1 {
                try service.takeDeletedOffICloudsLists(sharedRoot: iCloud, documents: [paper.id.uuidString], libraries: [])
            }
            if steps > 2 { await service.removeFilesOfDeletedDocuments(in: iCloud) }

            for _ in 0..<2 {
                try await sync(mac)
                try await sync(phone)
            }

            try await assertPaperIsGone("after \(steps) steps")
            XCTAssertEqual(names(on: iCloud), ["Other", "Papers"], "the library stays")
        }
    }

    func testADeletedDocumentLeavesICloudAtOnceAndTheOtherDeviceAtItsNextPass() async throws {
        try await makeSyncedDevices()

        try await phone.service.deleteDocumentFromICloud(paper)

        XCTAssertEqual(filenames(on: iCloud), ["other.txt"])
        XCTAssertEqual(originals(on: iCloud), ["other.txt"])
        XCTAssertEqual(try phone.service.deletedDocumentFiles(in: iCloud), [], "the record of its file is done with")
        for device in [mac!, phone!] { try await sync(device) }
        try await assertPaperIsGone("deleted")
    }

    /// A file that took the deleted one's place in iCloud isn't the deleted one.
    func testAnotherFileUnderTheDeletedOnesNameStays() async throws {
        try await makeSyncedDevices()
        let service = phone.service
        try service.recordDeletedDocument(paper.id, sharedRoot: iCloud)
        try service.takeDeletedOffICloudsLists(sharedRoot: iCloud, documents: [paper.id.uuidString], libraries: [])
        let file = iCloud.appendingPathComponent("ImportedDocuments/paper.txt")
        try Data("Another device's text".utf8).write(to: file)

        await service.removeFilesOfDeletedDocuments(in: iCloud)

        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Another device's text")
    }

    private func assertPapersLibraryIsGone(_ message: String, line: UInt = #line) async throws {
        for side in [iCloud, phone.root, mac.root] {
            let name = "\(message), \(side.lastPathComponent)"
            XCTAssertEqual(names(on: side), ["Other"], name, line: line)
            XCTAssertEqual(filenames(on: side), ["other.txt"], name, line: line)
            XCTAssertEqual(originals(on: side), ["other.txt"], name, line: line)
            XCTAssertFalse(exists("EvidenceThreads/\(papers.id.uuidString)", on: side), name, line: line)
            for file in indexFiles(of: papers.id, on: side) {
                XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "\(name): \(file.lastPathComponent)", line: line)
            }
            let others = try await passageCount(of: other.id, on: side)
            XCTAssertEqual(others, 1, name, line: line)
        }
        for device in [phone!, mac!] {
            for held in ["paper.txt", "Conversations-\(papers.id.uuidString)"] {
                XCTAssertTrue(exists("OrphanedDocuments/\(held)", on: device.root), "\(message): \(held)", line: line)
            }
        }
    }

    func testALibrarysDeletionIsFinishedWhereverItWasCutOff() async throws {
        for steps in 1...3 {
            try? FileManager.default.removeItem(at: root)
            try setUpWithError()
            try await makeSyncedDevices()
            let service = phone.service
            let deleted = try service.recordDeletedLibrary(papers.id, localRoot: phone.root, sharedRoot: iCloud)
            XCTAssertEqual(deleted, [papers.id])
            if steps > 1 { try service.takeDeletedOffICloudsLists(sharedRoot: iCloud, documents: [], libraries: deleted) }
            if steps > 2 { await service.cleanupSharedWorkspace(sharedRoot: iCloud, deletedContainerIDs: deleted) }

            for _ in 0..<2 {
                try await sync(mac)
                try await sync(phone)
            }

            try await assertPapersLibraryIsGone("after \(steps) steps")
        }
    }

    func testADeletedLibraryLeavesICloudAtOnceAndTheOtherDeviceAtItsNextPass() async throws {
        try await makeSyncedDevices()

        try await phone.service.deleteSharedLibrary(papers)

        XCTAssertEqual(names(on: iCloud), ["Other"])
        XCTAssertEqual(originals(on: iCloud), ["other.txt"])
        XCTAssertFalse(exists("EvidenceThreads/\(papers.id.uuidString)", on: iCloud))
        for device in [mac!, phone!] { try await sync(device) }
        try await assertPapersLibraryIsGone("deleted")
    }

    // MARK: - The notes of deletions on this device

    /// Read as empty, a note with an entry this version can't read was written over.
    func testAnUnreadableNoteOfDeletionsIsKeptAside() throws {
        try skipOnAMac()
        let folder = try device("phone").root
        AppSupportPaths.configureBaseDir(folder)
        defer { AppSupportPaths.configureBaseDir(nil) }
        let note = folder.appendingPathComponent(WorkspaceSyncService.localDeletionsFileName)
        let written = Data(#"[{"later":"format"},"A"]"#.utf8)
        try written.write(to: note)

        try WorkspaceSyncService.changeIds(at: note, inICloud: false) { $0.insert("B") }

        XCTAssertEqual(try WorkspaceSyncService.idsOnThisDevice(at: note), ["A", "B"])
        let kept = try FileManager.default.contentsOfDirectory(at: UnreadableList.folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [written])
    }
}
