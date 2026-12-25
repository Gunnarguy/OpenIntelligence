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

/// The note, `last_synced.json` in this device's folder. It is never sent to iCloud.
nonisolated struct LastSynced: Codable, Equatable, Sendable {
    nonisolated struct Conversation: Codable, Equatable, Sendable {
        /// Of iCloud's file, so one that hasn't changed isn't read again.
        let size: Int64
        let modified: Date
        /// How long each message's text was, by the message's id.
        let messages: [String: Int]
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
        libraries.contains(library.uuidString)
            && (noted.map { $0.conversations["\(library.uuidString)/\(thread)"] != nil } ?? true)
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

    nonisolated func mirroredItems(localRoot: URL) -> MirroredItems {
        let noted = (try? Data(contentsOf: localRoot.appendingPathComponent(Self.lastSyncedFileName)))
            .flatMap { try? JSONDecoder().decode(LastSynced.self, from: $0) }
        // Ten minutes before the last pass ended: what was saved while it ran can have missed it. Every version that
        // lists the libraries it synced dates its passes too, so there is always a date.
        let ended = defaults.object(forKey: Self.lastSuccessfulSyncDefaultsKey) as? Date
        return MirroredItems(
            libraries: savedIds(Self.syncedLibraryIdsDefaultsKey), noted: noted,
            before: ended?.addingTimeInterval(-600) ?? .distantFuture)
    }

    /// Written before the list of synced libraries is, so a pass cut short in between leaves more to keep and not less.
    nonisolated func noteWhatIsSynced(documents: [Document], libraries: Set<UUID>, localRoot: URL, sharedRoot: URL) {
        let before = mirroredItems(localRoot: localRoot).noted
        var now = LastSynced(documents: Set(documents.map(\.id.uuidString)))
        for library in libraries {
            let folder = sharedRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)
            for name in namesInICloud(folder) where name.hasSuffix(".json") {
                let key = "\(library.uuidString)/\(name.dropLast(".json".count))"
                let file = folder.appendingPathComponent(name)
                let known = before?.conversations[key]
                guard let (size, modified) = sizeAndDate(of: file) else {
                    now.conversations[key] = known
                    continue
                }
                if let known, known.size == size, known.modified == modified {
                    now.conversations[key] = known
                } else if let copy = (try? Self.coordinatedReadData(from: file)).flatMap(ConversationJoin.Copy.init) {
                    now.conversations[key] = LastSynced.Conversation(size: size, modified: modified, messages: copy.textLengths)
                }
            }
        }
        guard now != before else { return }
        do {
            try JSONEncoder().encode(now).write(
                to: localRoot.appendingPathComponent(Self.lastSyncedFileName), options: .atomic)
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
