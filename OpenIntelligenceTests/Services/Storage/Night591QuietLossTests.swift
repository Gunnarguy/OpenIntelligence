//
//  Night591QuietLossTests.swift
//  OpenIntelligenceTests
//
//  What a pass wrote over or set aside without a word (5.9.1). Each was found on 2026-12-25 by reading the code. Not
//  covered: a row added to the import queue in the moment between a pass's read and its write, and a copy cut short.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591QuietLossTests: Night591SyncTestCase {
    /// The better record of the two decided the name, and its file was gone.
    func testTwoRecordsOfOneFileKeepTheNameWhoseFileIsThere() async throws {
        let phone = try device("phone")
        let library = KnowledgeContainer(name: "Papers")
        try Data("The text".utf8).write(to: phone.root.appendingPathComponent("ImportedDocuments/there.txt"))
        func record(_ name: String, passages: Int) -> Document {
            Document(
                filename: name, fileURL: phone.root.appendingPathComponent("ImportedDocuments/\(name)"),
                storageRelativePath: "ImportedDocuments/\(name)", fileHash: "one", contentType: .text, totalChunks: passages,
                containerId: library.id)
        }
        let records = [record("gone.txt", passages: 5), record("there.txt", passages: 1)]

        for order in [records, records.reversed()] {
            let joined = phone.service.deduplicatedDocuments(order, in: phone.root)
            XCTAssertEqual(joined.map(\.storageRelativePath), ["ImportedDocuments/there.txt"])
        }
    }

    /// Its bytes went when the copy that can be read was written over it.
    func testAConversationThatCantBeReadIsKeptAside() async throws {
        try await makeSyncedDevices()
        let bytes = Data("half of a conversation".utf8)
        let file = iCloud.appendingPathComponent(threadPath(chat, in: papers.id))
        try bytes.write(to: file)
        try age(file, by: 86_400)

        try await sync(phone)

        XCTAssertNotNil(thread(chat, in: papers.id, on: iCloud), "the copy that can be read")
        let holding = phone.root.appendingPathComponent(WorkspaceSyncService.orphanedDocumentsFolderName)
        let held = try FileManager.default.contentsOfDirectory(at: holding, includingPropertiesForKeys: nil)
            .compactMap { try? Data(contentsOf: $0) }
        XCTAssertTrue(held.contains(bytes), "written over with nothing kept")
    }

    /// Records from before paths were kept have only the file's name, and the sweep took the file for nobody's.
    func testTheFileOfARecordWithNoPathStays() async throws {
        try await makeSyncedDevices()
        let mine = KnowledgeContainer(name: "Mine")
        try write(libraries(on: phone.root) + [mine], "containers.json", to: phone.root)
        let file = phone.root.appendingPathComponent("ImportedDocuments/old.txt")
        try Data("The text".utf8).write(to: file)
        try age(file)
        let old = Document(
            filename: "old.txt", fileURL: file, storageRelativePath: nil, contentType: .text, totalChunks: 1,
            containerId: mine.id)
        try write(documents(on: phone.root) + [old], "documents_metadata.json", to: phone.root)

        try await sync(phone)

        XCTAssertTrue(exists("ImportedDocuments/old.txt", on: phone.root))
    }

    /// The person read "The data couldn't be read because it isn't in the correct format."
    func testADamagedListInICloudStopsAPassAndSaysWhatToDo() async throws {
        try await makeSyncedDevices()
        try Data("not a list".utf8).write(to: iCloud.appendingPathComponent("containers.json"))
        let before = try contents(of: iCloud)
        let service = phone.service

        await service.reconfigureIfNeeded()

        XCTAssertEqual(service.lastErrorMessage, WorkspaceSyncError.listUnreadable.errorDescription)
        XCTAssertEqual(try contents(of: iCloud), before)
        try await assertComplete(on: phone.root, "the phone")
    }

    /// The newer of the two files replaced the other, and what was asked only in the older one was gone.
    func testAConversationInTheOldFolderIsJoinedWithTheOneInTheNew() throws {
        let library = UUID()
        let id = UUID()
        let both = ChatMessage(role: .user, content: "Asked first", timestamp: Date(timeIntervalSince1970: 1_000))
        func conversation(with content: String, at time: TimeInterval) -> EvidenceThread {
            EvidenceThread(
                id: id, containerId: library, title: "Asked",
                messages: [both, ChatMessage(role: .user, content: content, timestamp: Date(timeIntervalSince1970: time))])
        }
        let old = root.appendingPathComponent("old")
        let new = root.appendingPathComponent("new")
        try save(conversation(with: "Only in the old folder", at: 2_000), on: old, modified: Date(timeIntervalSince1970: 5_000))
        try save(conversation(with: "Only in the new one", at: 3_000), on: new, modified: Date(timeIntervalSince1970: 6_000))

        _ = EvidenceThreadStore(
            root: new.appendingPathComponent("EvidenceThreads"), legacyRoots: [old.appendingPathComponent("EvidenceThreads")])

        XCTAssertEqual(
            thread(id, in: library, on: new)?.messages.map(\.content),
            ["Asked first", "Only in the old folder", "Only in the new one"])
        XCTAssertNil(thread(id, in: library, on: old))
    }
}
