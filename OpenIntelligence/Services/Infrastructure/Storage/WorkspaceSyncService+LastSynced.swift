//
//  WorkspaceSyncService+LastSynced.swift
//  OpenIntelligence
//
//  What a deletion made on another device may take from this one (5.9.1).
//
//  A finished pass notes what iCloud held of the libraries it synced: the documents, and the messages of each
//  conversation. Another device's deletion takes that and no more. What a person kept, continued or added here stays: a
//  document or a conversation under a new id, which the record of the deletion doesn't name, and a library as Local Only.
//  A library that wasn't syncing here at the last pass, because it was Local Only or paused, has nothing in the note, so
//  all of it stays.
//
//  Through 5.9 a chat gone on with here, or a document of a library that was Local Only for a while, was removed at the
//  next pass because another device had deleted its own copy (found 2026-12-25).
//

import CryptoKit
@preconcurrency import Foundation
import os

/// The note, `last_synced.json` in this device's folder. It is never sent to iCloud.
nonisolated struct LastSynced: Codable, Equatable, Sendable {
    nonisolated struct Conversation: Codable, Equatable, Sendable {
        /// Of iCloud's file, so one that hasn't changed isn't read again.
        let size: Int64
        let modified: Date
        /// How long each message's text was, by the message's id.
        let messages: [String: Int]
        /// Since when iCloud didn't have it at the end of a pass, or had it back from this device alone. Another device's
        /// deletion can be on its way then, and the lengths above are what that device knew of.
        var missing: Date?
    }

    var documents: Set<String> = []
    /// By "<library>/<conversation>".
    var conversations: [String: Conversation] = [:]
}

/// What this device and iCloud both had when the last pass finished.
nonisolated struct MirroredItems: Sendable {
    let libraries: Set<String>
    /// Nil before the first pass of 5.9.1. Then the dates tell.
    let noted: LastSynced?
    let before: Date

    func has(_ document: Document, in library: UUID) -> Bool {
        guard libraries.contains(library.uuidString) else { return false }
        return noted.map { $0.documents.contains(document.id.uuidString) } ?? (document.addedAt < before)
    }

    /// Whether this device knows what iCloud held of this conversation. Where it doesn't, iCloud's copy of a deleted one
    /// says nothing of what was added since.
    func knows(_ thread: String, in library: UUID) -> Bool {
        libraries.contains(library.uuidString) && noted?.conversations["\(library.uuidString)/\(thread)"] != nil
    }

    /// Whether iCloud had every message of this copy, with all of its text.
    func has(_ copy: ConversationJoin.Copy, modified: Date, named thread: String, in library: UUID) -> Bool {
        guard libraries.contains(library.uuidString) else { return false }
        guard let noted else { return modified < before }
        guard let known = noted.conversations["\(library.uuidString)/\(thread)"]?.messages else { return false }
        return copy.textLengths.allSatisfy { message, length in known[message].map { length <= $0 } ?? false }
    }
}

extension WorkspaceSyncService {
    nonisolated static let lastSyncedFileName = "last_synced.json"
    nonisolated private static let lastSyncedLock = OSAllocatedUnfairLock()

    nonisolated private static func lastSynced(in localRoot: URL) -> LastSynced? {
        (try? Data(contentsOf: localRoot.appendingPathComponent(lastSyncedFileName)))
            .flatMap { try? JSONDecoder().decode(LastSynced.self, from: $0) }
    }

    /// Adds the messages of a conversation the person deletes here to the note. A pass can have put them in iCloud and
    /// ended before it noted so, and they would then read as another device's (`keepConversation`). Messages just kept
    /// under a new id are added too: they aren't kept again when the person deletes that one.
    nonisolated static func noteDeletion(of file: URL, named thread: String, in library: UUID, localRoot: URL) {
        guard let lengths = (try? coordinatedReadData(from: file)).flatMap(ConversationJoin.Copy.init)?.textLengths else { return }
        let key = "\(library.uuidString)/\(thread)"
        lastSyncedLock.withLock {
            guard var note = lastSynced(in: localRoot), let known = note.conversations[key] else { return }
            let messages = known.messages.merging(lengths) { max($0, $1) }
            guard messages != known.messages else { return }
            note.conversations[key] = LastSynced.Conversation(
                size: known.size, modified: known.modified, messages: messages, missing: known.missing)
            // Without it the conversation can come back once, under a new id.
            try? JSONEncoder().encode(note).write(to: localRoot.appendingPathComponent(lastSyncedFileName), options: .atomic)
        }
    }

    nonisolated func mirroredItems(localRoot: URL) -> MirroredItems {
        let noted = Self.lastSynced(in: localRoot)
        // Ten minutes before the last pass ended: what was saved while it ran can have missed it. Every version that
        // lists the libraries it synced dates its passes too, so there is always a date.
        let ended = defaults.object(forKey: Self.lastSuccessfulSyncDefaultsKey) as? Date
        return MirroredItems(
            libraries: savedIds(Self.syncedLibraryIdsDefaultsKey), noted: noted,
            before: ended?.addingTimeInterval(-600) ?? .distantFuture)
    }

    /// Written before the list of synced libraries is, so a pass cut short in between leaves more to keep and not less.
    ///
    /// iCloud's files and its list of deleted conversations arrive one by one. So a conversation that iCloud had and has
    /// no longer keeps its lines for 90 days, on the device that deleted it too: another device can put it back with more
    /// in it before the deletion reaches that one. The device that puts it back keeps the old lengths for a day, or it
    /// would take its own new messages for ones the deletion covers.
    nonisolated func noteWhatIsSynced(
        documents: [Document], libraries: Set<UUID>, localRoot: URL, sharedRoot: URL, now date: Date = Date()
    ) {
        let before = mirroredItems(localRoot: localRoot).noted
        let putBack = passFindings.withLock { $0.putBackInICloud }
        let deletions = localRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)
        let deleted = Set((try? Self.readJSONIfPresent([String].self, from: deletions)) ?? [])
        var now = LastSynced(documents: Set(documents.map(\.id.uuidString)))
        for library in libraries {
            let folder = sharedRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)
            for name in namesInICloud(folder) where name.hasSuffix(".json") {
                let thread = String(name.dropLast(".json".count))
                let key = "\(library.uuidString)/\(thread)"
                let file = folder.appendingPathComponent(name)
                var known = before?.conversations[key]
                // A deleted one that is still there wasn't here yet, or couldn't be read. The next pass looks at it again.
                guard let (size, modified) = sizeAndDate(of: file),
                    !EvidenceThreadStore.isDeleted(thread, in: [library], entries: deleted)
                else {
                    now.conversations[key] = known
                    continue
                }
                if putBack.contains(key) { known?.missing = date }
                if let known, let missing = known.missing, date.timeIntervalSince(missing) < 86_400 {
                    now.conversations[key] = known
                } else if let known, known.missing == nil, known.size == size, known.modified == modified {
                    now.conversations[key] = known
                } else if let copy = (try? Self.coordinatedReadData(from: file)).flatMap(ConversationJoin.Copy.init) {
                    now.conversations[key] = LastSynced.Conversation(size: size, modified: modified, messages: copy.textLengths)
                }
            }
        }
        let synced = Set(libraries.map(\.uuidString))
        for (key, var known) in before?.conversations ?? [:]
        where now.conversations[key] == nil && synced.contains(String(key.prefix { $0 != "/" })) {
            let missing = known.missing ?? date
            guard date.timeIntervalSince(missing) < 90 * 86_400 else { continue }
            known.missing = missing
            now.conversations[key] = known
        }
        guard now != before else { return }
        do {
            let data = try JSONEncoder().encode(now)
            try Self.lastSyncedLock.withLock {
                try data.write(to: localRoot.appendingPathComponent(Self.lastSyncedFileName), options: .atomic)
            }
        } catch {
            Log.error("[WorkspaceSync] What this pass synced could not be noted: \(error.localizedDescription)", category: .ingestion)
        }
    }

    /// The id something keeps when a deletion on record names its own. Made from that one, so a pass cut short, or
    /// another device that kept it too, comes to the same id and the copies are joined.
    nonisolated static func idKept(insteadOf id: String, deleted: (String) -> Bool) -> UUID {
        var id = id
        while true {
            let hash = Array(SHA256.hash(data: Data("kept/\(id)".utf8)))
            let kept = UUID(
                uuid: (
                    hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                    hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]
                ))
            // Deleted since, and gone on with once more.
            guard deleted(kept.uuidString) else { return kept }
            id = kept.uuidString
        }
    }

    /// A library another device deleted stays when it holds a document or a message iCloud never had, or an import of this
    /// device's that hasn't finished or failed and can be tried again.
    nonisolated func hasMoreThanICloudHad(
        _ library: UUID, documents: [Document], isImporting: Bool, mirrored: MirroredItems, localRoot: URL
    ) -> Bool {
        if isImporting || documents.contains(where: { !mirrored.has($0, in: library) }) { return true }
        let queue = localRoot.appendingPathComponent("ingestion_queue.json")
        let imports = (try? Self.readJSONIfPresent(PersistedIngestionQueueStateRecord.self, from: queue))?.items ?? []
        let device = Self.currentDeviceID(defaults: defaults)
        if imports.contains(where: { $0.containerId == library && $0.leaseOwnerDeviceId == device && RAGService.isSavedFailure($0) }) {
            return true
        }
        let folder = localRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)
        let files = (try? fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.contains { file in
            guard file.pathExtension == "json" else { return false }
            do {
                guard let copy = try Self.conversation(at: file) else { return false }
                let name = file.deletingPathExtension().lastPathComponent
                return !mirrored.has(copy, modified: modificationDate(for: file), named: name, in: library)
            } catch {
                // One this version can't read isn't one iCloud is known to have had.
                return true
            }
        }
    }

    /// A conversation's file, or nil when it holds no message. Throws when it holds something this version can't read.
    nonisolated private static func conversation(at file: URL) throws -> ConversationJoin.Copy? {
        let data = try coordinatedReadData(from: file)
        if let copy = ConversationJoin.Copy(data) { return copy.messages.isEmpty ? nil : copy }
        let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let fields, (fields["messages"] as? [Any] ?? []).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return nil
    }

    /// Saves a copy of a conversation that has more than iCloud held at this device's last pass, this device's or iCloud's
    /// own, under a new id, beside the one a deletion names, which the caller then removes. Returns nil when the deletion
    /// holds: iCloud had all of it, or there's nothing in it.
    nonisolated func keepConversation(
        at file: URL, named thread: String, in library: UUID, deleted: Set<String>, mirrored: MirroredItems
    ) throws -> ICloudLibrary? {
        guard let copy = try Self.conversation(at: file),
            !mirrored.has(copy, modified: modificationDate(for: file), named: thread, in: library)
        else { return nil }
        let id = Self.idKept(insteadOf: thread) { EvidenceThreadStore.isDeleted($0, in: [library], entries: deleted) }
        var fields = copy.fields
        fields["id"] = id.uuidString
        guard let kept = ConversationJoin.Copy(try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]))
        else { throw CocoaError(.fileReadCorruptFile) }
        let new = file.deletingLastPathComponent().appendingPathComponent("\(id.uuidString).json")
        try Self.coordinatedMergeData(at: new) { existing in
            existing.flatMap(ConversationJoin.Copy.init).map { ConversationJoin.joined($0, kept).data } ?? kept.data
        }
        return ICloudLibrary(id: id, name: fields["title"] as? String ?? "")
    }

    /// Keeps iCloud's copy of a deleted conversation for 30 days in the holding folder, when this device can't tell what
    /// iCloud held of it at the last pass and the copy changed since. That is the case at the first pass of 5.9.1, and on a
    /// device the conversation never reached. It can hold what another device added, or only what the person deleted, so it
    /// isn't shown and isn't removed unread.
    nonisolated func holdUnknownCopy(
        at file: URL, named thread: String, in library: UUID, mirrored: MirroredItems, localRoot: URL
    ) throws {
        let data = try Self.coordinatedReadData(from: file)
        if let copy = ConversationJoin.Copy(data),
            copy.messages.isEmpty || mirrored.has(copy, modified: modificationDate(for: file), named: thread, in: library)
        {
            return
        }
        let holding = localRoot.appendingPathComponent(Self.orphanedDocumentsFolderName, isDirectory: true)
        try ensureDirectory(holding)
        let mark = SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
        try data.write(to: holding.appendingPathComponent("Deleted-\(mark)-\(thread).json"), options: .atomic)
        Log.info("[WorkspaceSync] Holding iCloud's copy of a deleted conversation for 30 days", category: .ingestion)
    }

    nonisolated static func keptConversationsMessage(_ names: [String]) -> String {
        names.count == 1
            ? "The conversation \(listed(names)) was deleted on another device. This device had its own copy, so it's kept here."
            : "The conversations \(listed(names)) were deleted on another device. This device had its own copies, so they're kept here."
    }

    nonisolated static func continuedConversationsMessage(_ names: [String]) -> String {
        names.count == 1
            ? "The conversation \(listed(names)) was deleted on one device and continued on another, so it's kept."
            : "The conversations \(listed(names)) were deleted on one device and continued on another, so they're kept."
    }

    nonisolated static func keptDocumentsMessage(_ names: [String]) -> String {
        names.count == 1
            ? "\(listed(names)) was deleted on another device. This device had its own copy, so it's kept here."
            : "\(listed(names)) were deleted on another device. This device had its own copies, so they're kept here."
    }
}
