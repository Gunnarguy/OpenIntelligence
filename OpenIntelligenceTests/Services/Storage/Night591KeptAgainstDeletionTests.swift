//
//  Night591KeptAgainstDeletionTests.swift
//  OpenIntelligenceTests
//
//  What another device's deletion may take, and what a pass may write over (5.9.1). Each was found on 2026-12-25 by
//  reading 5.9's code. Not covered: iCloud itself, and the notices as a person sees them.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591KeptAgainstDeletionTests: Night591SyncTestCase {
    private func startAgain() throws {
        try? FileManager.default.removeItem(at: root)
        try setUpWithError()
    }

    private func threads(in library: UUID, on side: URL) -> [UUID] {
        let folder = side.appendingPathComponent("EvidenceThreads/\(library.uuidString)").path
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .compactMap { UUID(uuidString: String($0.dropLast(".json".count))) }
    }

    private func keptId(of id: UUID) -> UUID { WorkspaceSyncService.idKept(insteadOf: id.uuidString) { _ in false } }

    /// As the app does: the conversation's file goes, and its id on this device's list. The entry names the library too
    /// when another library has a conversation of the same id.
    private func deleteChat(on device: Device, byIdAlone: Bool = false) throws {
        WorkspaceSyncService.noteDeletion(
            of: device.root.appendingPathComponent(threadPath(chat, in: papers.id)), named: chat.uuidString, in: papers.id,
            localRoot: device.root)
        try remove(threadPath(chat, in: papers.id), from: device.root)
        let entry = byIdAlone ? chat.uuidString : "\(papers.id.uuidString)/\(chat.uuidString)"
        try write([entry], EvidenceThreadStore.deletedThreadsFileName, to: device.root)
    }

    /// What the device holds for 30 days.
    private func held(on device: Device) -> [String] {
        let folder = device.root.appendingPathComponent("OrphanedDocuments").path
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }
    }

    private func askAgain(on device: Device) throws {
        let before = try XCTUnwrap(thread(chat, in: papers.id, on: device.root))
        try save(
            EvidenceThread(
                id: chat, containerId: papers.id, title: before.title,
                messages: before.messages
                    + [ChatMessage(role: .user, content: "Asked again on the Mac", timestamp: Date(timeIntervalSince1970: 9_500))]),
            on: device.root)
    }

    // MARK: - A conversation

    /// 5.9 removed the conversation from the Mac in each of these cases, with what was asked there.
    func testAConversationGoneOnWithHereStaysWhenAnotherDeviceDeletesIt() async throws {
        for (wasLocalOnly, wentOn) in [(true, true), (true, false), (false, true)] {
            try startAgain()
            try await makeSyncedDevices()
            let name = "local only: \(wasLocalOnly), gone on with: \(wentOn)"
            if wasLocalOnly {
                try set(.localOnly, for: papers.id, on: mac)
                try await sync(mac)
            }
            try deleteChat(on: phone)
            try await sync(phone)
            if wentOn { try askAgain(on: mac) }
            if wasLocalOnly { try set(.iCloudShared, for: papers.id, on: mac) }

            let found = try await sync(mac)

            let kept = keptId(of: chat)
            XCTAssertEqual(found.keptConversations, [ICloudLibrary(id: kept, name: "Asked")], name)
            XCTAssertEqual(threads(in: papers.id, on: mac.root), [kept], name)
            let asked = thread(kept, in: papers.id, on: mac.root)?.messages.map(\.content)
            XCTAssertEqual(asked, ["Asked on the phone"] + (wentOn ? ["Asked again on the Mac"] : []), name)

            // The other device gets it, and nobody is told a second time.
            try await sync(phone)
            XCTAssertEqual(threads(in: papers.id, on: phone.root), [kept], name)
            let next = try await sync(mac)
            XCTAssertEqual(next.keptConversations, [], name)
            XCTAssertEqual(threads(in: papers.id, on: mac.root), [kept], name)
        }
    }

    /// The phone deletes it while the Mac's next question is on its way. In 5.9 the phone's pass took iCloud's copy, and
    /// the Mac's next pass took the Mac's.
    func testAConversationGoneOnWithElsewhereStaysWhenThisDeviceDeletesIt() async throws {
        try await makeSyncedDevices()
        try deleteChat(on: phone)
        try askAgain(on: mac)
        try await sync(mac)

        let found = try await sync(phone)

        let kept = keptId(of: chat)
        XCTAssertEqual(found.keptConversations, [])
        XCTAssertEqual(found.continuedConversations, [ICloudLibrary(id: kept, name: "Asked")])
        for device in [mac!, phone!, mac!] {
            let next = try await sync(device)
            XCTAssertEqual(next.continuedConversations, [], "told once")
            XCTAssertEqual(next.keptConversations, [], "told once")
        }
        for side in [iCloud, phone.root, mac.root] {
            XCTAssertEqual(threads(in: papers.id, on: side), [kept], side.lastPathComponent)
            XCTAssertEqual(
                thread(kept, in: papers.id, on: side)?.messages.map(\.content), ["Asked on the phone", "Asked again on the Mac"])
        }
    }

    /// The phone's deletion took iCloud's copy, and the list that says so hasn't reached the Mac, which asks on and puts the
    /// conversation back. Whichever device passes next, what was asked on the Mac stays.
    func testAConversationPutBackBeforeTheDeletionArrivesStays() async throws {
        for (phoneIsNext, byIdAlone) in [(true, true), (true, false), (false, true), (false, false)] {
            let name = "\(phoneIsNext ? "the phone" : "the Mac") next, by its id alone: \(byIdAlone)"
            try startAgain()
            try await makeSyncedDevices()
            try deleteChat(on: phone, byIdAlone: byIdAlone)
            try await sync(phone)
            XCTAssertEqual(threads(in: papers.id, on: iCloud), [], name)
            let list = iCloud.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)
            let record = try Data(contentsOf: list)
            try FileManager.default.removeItem(at: list)
            try askAgain(on: mac)
            try await sync(mac)
            XCTAssertEqual(threads(in: papers.id, on: iCloud), [chat], "\(name): put back")
            // More than one pass can run before the list arrives.
            try await sync(mac)
            try record.write(to: list)

            let kept = keptId(of: chat)
            let next = phoneIsNext ? [phone!, mac!, phone!] : [mac!, phone!, mac!]
            try await sync(next[0])
            // The phone had removed iCloud's copy, so only the lines it kept tell it what is new in this one.
            if byIdAlone {
                XCTAssertEqual(threads(in: papers.id, on: next[0].root), [kept], "\(name): after one pass")
                XCTAssertEqual(threads(in: papers.id, on: iCloud), [kept], "\(name): after one pass")
            }
            for device in next.dropFirst() { try await sync(device) }

            for side in [iCloud, phone.root, mac.root] {
                XCTAssertEqual(threads(in: papers.id, on: side), [kept], "\(name): \(side.lastPathComponent)")
                XCTAssertEqual(
                    thread(kept, in: papers.id, on: side)?.messages.map(\.content),
                    ["Asked on the phone", "Asked again on the Mac"], "\(name): \(side.lastPathComponent)")
            }
        }
    }

    private func notedMessages(on device: Device) -> Int? {
        device.service.mirroredItems(localRoot: device.root).noted?
            .conversations["\(papers.id.uuidString)/\(chat.uuidString)"]?.messages.count
    }

    /// iCloud lost the file and nobody deleted the conversation. Its old lines are kept for a day, and not for good.
    func testTheLinesOfAConversationPutBackAreBroughtUpToDateAfterADay() async throws {
        try await makeSyncedDevices()
        try remove(threadPath(chat, in: papers.id), from: iCloud)
        try askAgain(on: mac)
        try await sync(mac)
        XCTAssertEqual(threads(in: papers.id, on: iCloud), [chat])
        XCTAssertEqual(notedMessages(on: mac), 1)
        mac.service.noteWhatIsSynced(
            documents: documents(on: iCloud), libraries: [papers.id, other.id], localRoot: mac.root, sharedRoot: iCloud,
            now: Date(timeIntervalSinceNow: 90_000))
        XCTAssertEqual(notedMessages(on: mac), 2)
    }

    /// The app closed after a pass had sent the last question and before it noted so, and the person deletes the
    /// conversation. Or no pass of 5.9.1 has ended yet.
    func testAConversationDeletedHereDoesNotReturnAsAnothersWhenThePassNotedNothing() async throws {
        for hasNote in [true, false] {
            let name = "a note from before: \(hasNote)"
            try startAgain()
            try await makeSyncedDevices()
            let note = phone.root.appendingPathComponent(WorkspaceSyncService.lastSyncedFileName)
            let before = try Data(contentsOf: note)
            try askAgain(on: phone)
            try await sync(phone)
            if hasNote { try before.write(to: note) } else { try FileManager.default.removeItem(at: note) }
            phone.defaults.set(Date(), forKey: WorkspaceSyncService.lastSuccessfulSyncDefaultsKey)

            try deleteChat(on: phone)
            let found = try await sync(phone)

            XCTAssertEqual(found.continuedConversations, [], name)
            for side in [iCloud, phone.root] { XCTAssertEqual(threads(in: papers.id, on: side), [], name) }
        }
    }

    /// Deleted in 5.9, gone on with on the Mac, and the phone updates before its next pass. It has no note then, so it can't
    /// tell the Mac's question from one deleted here, and keeps iCloud's copy for 30 days. One from before the last pass is
    /// what the person deleted.
    func testICloudsCopyIsHeldWhenThisDeviceCannotTellWhatWasAdded() async throws {
        for wentOn in [true, false] {
            try startAgain()
            try await makeSyncedDevices()
            try remove(WorkspaceSyncService.lastSyncedFileName, from: phone.root)
            phone.defaults.set(Date(), forKey: WorkspaceSyncService.lastSuccessfulSyncDefaultsKey)
            try deleteChat(on: phone, byIdAlone: true)
            if wentOn {
                try askAgain(on: mac)
                try await sync(mac)
            } else {
                try age(iCloud.appendingPathComponent(threadPath(chat, in: papers.id)))
            }

            let found = try await sync(phone)

            XCTAssertEqual(found.continuedConversations, [], "gone on with: \(wentOn)")
            for side in [iCloud, phone.root] { XCTAssertEqual(threads(in: papers.id, on: side), [], "gone on with: \(wentOn)") }
            let copies = held(on: phone)
            XCTAssertEqual(copies.count, wentOn ? 1 : 0, "gone on with: \(wentOn)")
            if let copy = copies.first {
                let text = try String(contentsOf: phone.root.appendingPathComponent("OrphanedDocuments/\(copy)"), encoding: .utf8)
                XCTAssertTrue(text.contains("Asked again on the Mac"))
            }
        }
    }

    /// A device on 5.9 doesn't know an entry that names the library, so it puts the conversation back and it stays in iCloud.
    /// What it adds is kept once. When the person deletes that too, it stays deleted.
    func testAKeptConversationThatIsDeletedStaysDeleted() async throws {
        try await makeSyncedDevices()
        try deleteChat(on: phone)
        try await sync(phone)
        try askAgain(on: mac)
        let old = try XCTUnwrap(thread(chat, in: papers.id, on: mac.root))
        try save(old, on: iCloud)
        let kept = keptId(of: chat)
        let found = try await sync(phone)
        XCTAssertEqual(found.continuedConversations.map(\.id), [kept])
        XCTAssertEqual(Set(threads(in: papers.id, on: iCloud)), [chat, kept], "5.9's copy stays, so it isn't put back forever")

        WorkspaceSyncService.noteDeletion(
            of: phone.root.appendingPathComponent(threadPath(kept, in: papers.id)), named: kept.uuidString, in: papers.id,
            localRoot: phone.root)
        try remove(threadPath(kept, in: papers.id), from: phone.root)
        try write(
            ["\(papers.id.uuidString)/\(chat.uuidString)", kept.uuidString], EvidenceThreadStore.deletedThreadsFileName,
            to: phone.root)

        for pass in 1...3 {
            let next = try await sync(phone)
            XCTAssertEqual(next.continuedConversations, [], "pass \(pass)")
            XCTAssertEqual(threads(in: papers.id, on: phone.root), [], "pass \(pass)")
            XCTAssertEqual(threads(in: papers.id, on: iCloud), [chat], "pass \(pass)")
        }
    }

    /// A device that joins later knows nothing of a conversation deleted before it came.
    func testADeviceThatNeverHadADeletedConversationBringsNothingBack() async throws {
        try await makeSyncedDevices()
        try write([chat.uuidString], EvidenceThreadStore.deletedThreadsFileName, to: iCloud)
        let tablet = try device("tablet")
        let found = try await sync(tablet)
        XCTAssertEqual(found.continuedConversations, [])
        XCTAssertEqual(found.keptConversations, [])
        XCTAssertEqual(threads(in: papers.id, on: tablet.root), [])
        XCTAssertEqual(threads(in: papers.id, on: iCloud), [])
    }

    func testAConversationThisDeviceOnlyMirroredGoesWithItsDeletion() async throws {
        try await makeSyncedDevices()
        try deleteChat(on: phone)
        try await sync(phone)
        let found = try await sync(mac)
        XCTAssertEqual(found.keptConversations, [])
        for side in [iCloud, phone.root, mac.root] { XCTAssertEqual(threads(in: papers.id, on: side), []) }
    }

    // MARK: - A document

    /// 5.9 took the document's line and set its original aside, for 30 days.
    func testADocumentOfALibraryThatWasLocalOnlyHereStaysWhenAnotherDeviceDeletesIt() async throws {
        try await makeSyncedDevices()
        try set(.localOnly, for: papers.id, on: mac)
        try await sync(mac)
        try await phone.service.deleteDocumentFromICloud(paper)
        try await sync(phone)
        try set(.iCloudShared, for: papers.id, on: mac)

        let found = try await sync(mac)

        let kept = keptId(of: paper.id)
        XCTAssertEqual(found.keptDocuments, [ICloudLibrary(id: kept, name: "paper.txt")])
        try await sync(phone)
        let next = try await sync(mac)
        XCTAssertEqual(next.keptDocuments, [], "told once")
        for side in [iCloud, phone.root, mac.root] {
            let name = side.lastPathComponent
            XCTAssertEqual(documents(on: side).first { $0.filename == "paper.txt" }?.id, kept, name)
            XCTAssertEqual(originals(on: side), ["other.txt", "paper.txt"], name)
            let passages = try await passages(of: papers.id, on: side).allChunks()
            XCTAssertEqual(passages.map(\.documentId), [kept], name)
        }
    }

    /// The two become one document, under iCloud's id. The pass gave the Mac's passage that id only in memory: the file kept
    /// the old one, which no document has, and the app clears such passages away.
    func testAFileAddedOnTwoDevicesHasItsPassagesOnBoth() async throws {
        try await makeSyncedDevices()
        let first = try await add("same.txt", hashed: true, to: papers, on: phone.root)
        try await sync(phone)
        let second = try await add("same.txt", hashed: true, to: papers, on: mac.root)
        XCTAssertNotEqual(first.id, second.id)

        try await sync(mac)
        try await sync(phone)

        for side in [iCloud, mac.root, phone.root] {
            let name = side.lastPathComponent
            XCTAssertEqual(documents(on: side).filter { $0.filename == "same.txt" }.map(\.id), [first.id], name)
            let passages = try await passages(of: papers.id, on: side).allChunks()
            XCTAssertEqual(passages.filter { $0.content == "same.txt" }.map(\.documentId), [first.id], name)
        }
    }

    // MARK: - A library

    /// 5.9 removed the library with a document no other device ever had.
    func testADeletedLibraryStaysWhereItHoldsWhatICloudNeverHad() async throws {
        for onlyHere in ["a document", "a message", "nothing"] {
            try startAgain()
            try await makeSyncedDevices()
            try await phone.service.deleteSharedLibrary(papers)
            switch onlyHere {
            case "a document": try await add("only here.txt", to: papers, on: mac.root)
            case "a message": try askAgain(on: mac)
            default: break
            }

            let found = try await sync(mac)

            guard onlyHere != "nothing" else {
                XCTAssertEqual(found.keptLibraries, [])
                XCTAssertEqual(names(on: mac.root), ["Other"])
                continue
            }
            XCTAssertEqual(found.keptLibraries, [ICloudLibrary(id: papers.id, name: "Papers")], onlyHere)
            XCTAssertEqual(library("Papers", on: mac.root)?.syncMode, .localOnly, onlyHere)
            try await sync(mac)
            XCTAssertTrue(filenames(on: mac.root).contains("paper.txt"), onlyHere)
            XCTAssertEqual(filenames(on: mac.root).contains("only here.txt"), onlyHere == "a document")
            XCTAssertEqual(threads(in: papers.id, on: mac.root), [chat], onlyHere)
            XCTAssertEqual(names(on: iCloud), ["Other"], "the deletion holds for iCloud")
        }
    }

    // MARK: - Lists that arrive late

    private func rename(_ name: String, to new: String) throws {
        try FileManager.default.moveItem(at: iCloud.appendingPathComponent(name), to: iCloud.appendingPathComponent(new))
    }

    /// 5.9 never read a numbered list, so a new device that wrote its own first hid every library from itself.
    func testListsICloudGaveANumberAreMerged() async throws {
        try await makeSyncedDevices()
        for list in ["containers", "documents_metadata"] {
            try rename("\(list).json", to: "\(list) 2.json")
            try Data("[]".utf8).write(to: iCloud.appendingPathComponent("\(list).json"))
        }
        // One whose document and library have nothing in iCloud: years old, or its files are still on their way.
        let old = KnowledgeContainer(name: "Old", syncMode: .iCloudShared)
        try write([old], "containers 3.json", to: iCloud)
        try write(
            [
                Document(
                    filename: "old.txt", fileURL: iCloud.appendingPathComponent("ImportedDocuments/old.txt"),
                    storageRelativePath: "ImportedDocuments/old.txt", contentType: .text, containerId: old.id)
            ], "documents_metadata 3.json", to: iCloud)

        try await phone.service.resolveSharedMetadataConflictsIfNeeded(in: iCloud)

        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"])
        XCTAssertEqual(filenames(on: iCloud), ["other.txt", "paper.txt"])
        for list in ["containers", "documents_metadata"] {
            XCTAssertFalse(exists("\(list) 2.json", on: iCloud), "\(list): all of it is in the app's own list")
            XCTAssertTrue(exists("\(list) 3.json", on: iCloud), "\(list): nothing of it was taken")
        }

        // The file arrives, and then the document and its library do.
        try Data("Old".utf8).write(to: iCloud.appendingPathComponent("ImportedDocuments/old.txt"))
        try await phone.service.resolveSharedMetadataConflictsIfNeeded(in: iCloud)
        XCTAssertEqual(names(on: iCloud), ["Old", "Other", "Papers"])
        XCTAssertEqual(filenames(on: iCloud), ["old.txt", "other.txt", "paper.txt"])
        for list in ["containers", "documents_metadata"] { XCTAssertFalse(exists("\(list) 3.json", on: iCloud), list) }
    }

    /// With the app's own list missing, a list made from an old numbered one ended the wait for it.
    /// The numbered list has to stay, since one of its files hasn't arrived. It also has a document the app's own list has
    /// under another id. Each pass added that one and joined the two again, and a list written starts the next pass.
    func testANumberedListThatStaysChangesNothingAtTheNextPass() async throws {
        try await makeSyncedDevices()
        let listed = try await add("twice.txt", hashed: true, to: papers, on: phone.root)
        try await sync(phone)
        XCTAssertEqual(documents(on: iCloud).filter { $0.filename == "twice.txt" }.count, 1)
        func document(_ name: String, hash: String?) -> Document {
            Document(
                filename: name, fileURL: iCloud.appendingPathComponent("ImportedDocuments/\(name)"),
                storageRelativePath: "ImportedDocuments/\(name)", fileHash: hash, contentType: .text, totalChunks: 1,
                containerId: papers.id)
        }
        try write(
            [document("twice.txt", hash: listed.fileHash), document("on its way.txt", hash: nil)],
            "documents_metadata 2.json", to: iCloud)
        // A pass of the app's reads the numbered lists first (`bringICloudsLists`).
        func pass() async throws {
            try await phone.service.resolveSharedMetadataConflictsIfNeeded(in: iCloud)
            try await sync(phone)
        }
        try await pass()
        try await pass()
        XCTAssertEqual(documents(on: iCloud).filter { $0.filename == "twice.txt" }.count, 1)
        let list = iCloud.appendingPathComponent("documents_metadata.json")
        try age(list)
        let before = try contents(of: iCloud)

        try await pass()

        XCTAssertEqual(try contents(of: iCloud), before)
        let written = try FileManager.default.attributesOfItem(atPath: list.path)[.modificationDate] as? Date
        XCTAssertLessThan(try XCTUnwrap(written), Date(timeIntervalSinceNow: -1_800), "the list was written again")
        XCTAssertTrue(exists("documents_metadata 2.json", on: iCloud), "one of its documents is in no other list")
    }

    func testANumberedListIsNoStandInForAMissingOne() async throws {
        try await makeSyncedDevices()
        for list in ["containers", "documents_metadata"] {
            try rename("\(list).json", to: "\(list) 2.json")
            try await phone.service.resolveSharedMetadataConflictsIfNeeded(in: iCloud)
            XCTAssertFalse(exists("\(list).json", on: iCloud), list)
            XCTAssertTrue(exists("\(list) 2.json", on: iCloud), list)
            try rename("\(list) 2.json", to: "\(list).json")
        }
    }

    /// An old list of deletions can name a document that was added back since.
    func testANumberedListOfDeletionsTakesNothingICloudStillLists() async throws {
        try await makeSyncedDevices()
        let gone = UUID().uuidString
        try write([paper.id.uuidString, gone], "deleted_documents 2.json", to: iCloud)

        try await phone.service.resolveSharedMetadataConflictsIfNeeded(in: iCloud)

        XCTAssertEqual(read([String].self, WorkspaceSyncService.deletedDocumentsFileName, from: iCloud), [gone])
        XCTAssertTrue(exists("deleted_documents 2.json", on: iCloud), "one of its deletions isn't on record")
        try await sync(mac)
        try await assertComplete(on: mac.root)
    }

    /// 5.9 wrote empty lists into a folder iCloud hadn't filled yet.
    func testADeviceWaitsForAListICloudKnowsOf() async throws {
        let tablet = try device("tablet")
        let service = tablet.service
        func waits() async -> Bool {
            do {
                try await service.requireICloudsLists(in: iCloud, here: [])
                return false
            } catch { return true }
        }
        service.knownListsForTesting = { ["containers.json"] }
        let waitsForAKnownList = await waits()
        XCTAssertTrue(waitsForAKnownList)
        service.knownListsForTesting = { nil }
        let waitsForAnAnswer = await waits()
        XCTAssertTrue(waitsForAnAnswer)
        service.knownListsForTesting = { [] }
        let waitsForNothing = await waits()
        XCTAssertFalse(waitsForNothing, "a first device has to get started")

        tablet.defaults.set(Date(), forKey: WorkspaceSyncService.lastSuccessfulSyncDefaultsKey)
        service.knownListsForTesting = { ["containers.json"] }
        let waitsAfterASync = await waits()
        XCTAssertTrue(waitsAfterASync, "one restored from a backup has the old device's date")
    }

    // MARK: - What a pass writes over

    /// 5.9 put the newer file in the other's place, and what that one held was gone.
    func testTwoChatsFromBefore44BothGoIntoTheConversation() async throws {
        try await makeSyncedDevices()
        let name = "chat_history_\(papers.id.uuidString).json"
        func message(_ text: String, _ time: TimeInterval) -> ChatMessage {
            ChatMessage(role: .user, content: text, timestamp: Date(timeIntervalSince1970: time))
        }
        try write([message("From the phone", 100)], name, to: phone.root)
        try age(phone.root.appendingPathComponent(name))
        try write([message("From the Mac, before", 50), message("From the Mac, after", 150)], name, to: iCloud)

        try await sync(phone)

        let id = UUID.deterministic(from: name)
        let texts = thread(id, in: papers.id, on: phone.root)?.messages.map(\.content)
        XCTAssertEqual(texts, ["From the Mac, before", "From the phone", "From the Mac, after"])
    }

    /// The pass read this device's list, then an import added a document. 5.9 wrote the index without its passages.
    func testPassagesOfADocumentImportedDuringThePassStay() async throws {
        try await makeSyncedDevices()
        try await add("before.txt", to: papers, on: phone.root)
        let read = WorkspaceInventory(containers: libraries(on: phone.root), documents: documents(on: phone.root))
        try await add("during.txt", to: papers, on: phone.root)
        XCTAssertEqual(read.documents.count, 3)

        _ = try await phone.service.synchronizeConfiguredLibraries(
            localRoot: phone.root, sharedRoot: iCloud, localInventory: read,
            sharedInventory: WorkspaceInventory(containers: libraries(on: iCloud), documents: documents(on: iCloud)),
            strategy: .mergeLibraries)

        let here = try await passageCount(of: papers.id, on: phone.root)
        XCTAssertEqual(here, 3)
        try await sync(phone)
        for side in [phone.root, iCloud] {
            let count = try await passageCount(of: papers.id, on: side)
            XCTAssertEqual(count, 3, side.lastPathComponent)
        }
    }

    /// One record says 12 passages and the other 9, and the index holds 9. 5.9 kept 12, so 3 counted as missing for good.
    func testADocumentsCountIsThatOfThePassagesThatStayed() async throws {
        try await makeSyncedDevices()
        let store = passages(of: papers.id, on: phone.root)
        try await store.storeBatch(
            chunks: (1..<9).map { place in
                DocumentChunk(
                    documentId: paper.id, content: "Passage \(place)", embedding: (0..<384).map { $0 == place ? 1 : 0.01 },
                    metadata: ChunkMetadata(chunkIndex: place))
            })
        try await store.persist()
        func setCount(_ count: Int, on side: URL) throws {
            try write(
                documents(on: side).map { document in
                    document.id != paper.id
                        ? document
                        : Document(
                            id: document.id, filename: document.filename, fileURL: document.fileURL,
                            storageRelativePath: document.storageRelativePath, contentType: document.contentType,
                            addedAt: document.addedAt, totalChunks: count, containerId: document.containerId)
                }, "documents_metadata.json", to: side)
        }
        try setCount(9, on: phone.root)
        try setCount(12, on: iCloud)
        try setCount(12, on: mac.root)

        for device in [phone!, mac!, phone!] { try await sync(device) }

        for side in [iCloud, phone.root, mac.root] {
            XCTAssertEqual(documents(on: side).first { $0.id == paper.id }?.totalChunks, 9, side.lastPathComponent)
            let count = try await passageCount(of: papers.id, on: side)
            XCTAssertEqual(count, 9, side.lastPathComponent)
        }
    }

    // MARK: - This device's list of libraries

    /// Through 5.9 a save wrote the list from memory, without a library a pass or another window had added.
    func testASaveKeepsALibraryOnlyTheFileHas() throws {
        let (mine, added, deleted) = (
            KnowledgeContainer(name: "Mine"), KnowledgeContainer(name: "Added by a pass"), KnowledgeContainer(name: "Deleted")
        )
        var edited = mine
        edited.name = "Renamed"

        let saved = ContainerService.savedList(
            try JSONEncoder().encode([edited]), withLibrariesOnlyIn: try JSONEncoder().encode([mine, added, deleted]),
            deleted: [deleted.id])

        XCTAssertEqual(try JSONDecoder().decode([KnowledgeContainer].self, from: saved).map(\.name), ["Renamed", "Added by a pass"])
    }

    // MARK: - The files of deleted documents

    /// The same file added again on another device arrives before the list that names it. 5.9.1's first builds removed it.
    func testAFileAddedAgainIsNotRemovedOnAnOldRecord() async throws {
        try await makeSyncedDevices()
        let service = phone.service
        try service.recordDeletedDocument(paper.id, sharedRoot: iCloud)
        try service.takeDeletedOffICloudsLists(sharedRoot: iCloud, documents: [paper.id.uuidString], libraries: [])
        let later = Date().addingTimeInterval(3_600)
        let listed = documents(on: iCloud)

        await service.removeFilesOfDeletedDocuments(in: iCloud, now: later)
        XCTAssertEqual(originals(on: iCloud), ["other.txt", "paper.txt"], "seen once")

        // The list that names it arrives.
        let again = Document(
            filename: "paper.txt", fileURL: iCloud.appendingPathComponent("ImportedDocuments/paper.txt"),
            storageRelativePath: "ImportedDocuments/paper.txt", contentType: .text, containerId: papers.id)
        try write(listed + [again], "documents_metadata.json", to: iCloud)
        for _ in 0..<2 { await service.removeFilesOfDeletedDocuments(in: iCloud, now: later) }
        XCTAssertEqual(originals(on: iCloud), ["other.txt", "paper.txt"])
    }

    func testAFileNobodyAddsAgainGoesAtTheSecondPass() async throws {
        try await makeSyncedDevices()
        let service = phone.service
        try service.recordDeletedDocument(paper.id, sharedRoot: iCloud)
        try service.takeDeletedOffICloudsLists(sharedRoot: iCloud, documents: [paper.id.uuidString], libraries: [])
        for _ in 0..<2 {
            await service.removeFilesOfDeletedDocuments(in: iCloud, now: Date().addingTimeInterval(3_600))
        }
        XCTAssertEqual(originals(on: iCloud), ["other.txt"])
    }

    // MARK: - An import that failed

    /// It waits for the person, with the only copy of its file. Another device's row for the same file, which has ended,
    /// took its place in the merge and was dropped 15 minutes later.
    func testAFailedImportKeepsItsRowAndItsFile() async throws {
        try await makeSyncedDevices()
        func row(_ owner: Device, ended: Date?) -> IngestionItem {
            IngestionItem(
                url: AppSupportPaths.documentURL(forRelativePath: "ImportedDocuments/scan.pdf"),
                storageRelativePath: "ImportedDocuments/scan.pdf", containerId: papers.id, documentHash: "same file",
                leaseOwnerDeviceId: WorkspaceSyncService.currentDeviceID(defaults: owner.defaults), stage: .failed,
                finishedAt: ended, errorMessage: "It couldn't be read")
        }
        func queue(_ item: IngestionItem) -> PersistedIngestionQueueStateRecord {
            PersistedIngestionQueueStateRecord(items: [item], contexts: [], updatedAt: Date())
        }
        let failed = row(phone, ended: nil)
        XCTAssertTrue(RAGService.isSavedFailure(failed))
        try write(queue(failed), "ingestion_queue.json", to: phone.root)
        try write(queue(row(mac, ended: Date())), "ingestion_queue.json", to: iCloud)
        for side in [phone.root, iCloud] {
            let file = side.appendingPathComponent("ImportedDocuments/scan.pdf")
            try Data("A scan".utf8).write(to: file)
            try age(file)
        }

        for device in [phone!, mac!, phone!] { try await sync(device) }

        for side in [phone.root, iCloud] {
            let rows = read(PersistedIngestionQueueStateRecord.self, "ingestion_queue.json", from: side)?.items ?? []
            XCTAssertEqual(rows.filter { $0.id == failed.id }.map(\.stage), [.failed], side.lastPathComponent)
            XCTAssertTrue(exists("ImportedDocuments/scan.pdf", on: side), side.lastPathComponent)
        }
        let named = try XCTUnwrap(phone.service.pathsNamedInICloud(iCloud))
        XCTAssertTrue(named.byImports.contains("importeddocuments/scan.pdf"), "a deletion on record would remove its file")

        // The library is deleted on the other device: it stays here, with the import in it.
        try await mac.service.deleteSharedLibrary(papers)
        let found = try await sync(phone)
        XCTAssertEqual(found.keptLibraries.map(\.id), [papers.id])
        XCTAssertTrue(exists("ImportedDocuments/scan.pdf", on: phone.root))
    }

    // MARK: - Deletions of a Local Only library

    /// Read as empty, an unreadable list took away the notes of what was deleted only here, and a later pass sent them.
    func testAnUnreadableListOfDeletedConversationsLeavesTheNotesAlone() async throws {
        try await makeSyncedDevices()
        let service = mac.service
        let entry = "\(papers.id.uuidString)/\(chat.uuidString)"
        _ = service.conversationsDeletedWhileLocalOnly(localRoot: mac.root, localOnly: [papers.id])
        try deleteChat(on: mac)
        let noted = service.conversationsDeletedWhileLocalOnly(localRoot: mac.root, localOnly: [papers.id])
        XCTAssertEqual(noted, [entry])
        let list = mac.root.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)
        let whole = try Data(contentsOf: list)
        try Data(whole.dropLast(3)).write(to: list)

        _ = service.conversationsDeletedWhileLocalOnly(localRoot: mac.root, localOnly: [papers.id])

        try whole.write(to: list)
        XCTAssertEqual(service.conversationsDeletedWhileLocalOnly(localRoot: mac.root, localOnly: [papers.id]), [entry])
    }
}
