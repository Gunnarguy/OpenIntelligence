//
//  WorkspaceSyncService+Conversations.swift
//  OpenIntelligence
//
//  How a sync pass makes one conversation of this device's copy and iCloud's (5.9.1). Through 5.9 the file saved last
//  replaced the other whole, so what was asked on two devices before they synced was kept from one of them only.
//

@preconcurrency import Foundation

/// Two copies of one conversation joined message by message.
///
/// It works on the files' JSON, so a field this version doesn't know goes along. Both devices reach the same result
/// whichever copy they call their own, and joining it again changes nothing, so two devices never write in turn.
nonisolated enum ConversationJoin {
    /// Where a conversation's file keeps the ids of messages taken out of it (Ask Again), separated by spaces. Without
    /// them a device that still holds those messages can't tell them from ones the other never received.
    static let removedMessagesKey = "removedMessages"
    /// The ids of messages put back after they were taken out, as when Ask Again couldn't start.
    static let restoredMessagesKey = "restoredMessages"

    static func ids(_ value: String?) -> Set<String> {
        Set((value ?? "").split(separator: " ").map { $0.uppercased() })
    }

    /// One copy, as read from its file. Nil when the file is no conversation.
    nonisolated struct Copy {
        let data: Data
        let fields: [String: Any]
        let messages: [[String: Any]]
        /// The same bytes for the same content, however the file was written.
        let canonical: Data

        init?(_ data: Data) {
            guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                let messages = fields["messages"] as? [[String: Any]], fields["updatedAt"] is String,
                messages.allSatisfy({ ConversationJoin.id(of: $0) != nil }),
                let canonical = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
            else { return nil }
            self.data = data
            self.fields = fields
            self.messages = messages
            self.canonical = canonical
        }

        /// A date as `EvidenceThreadStore` writes it, "2026-12-24T09:30:00Z", which sorts as text.
        var updatedAt: String { fields["updatedAt"] as? String ?? "" }
        var metadata: [String: Any] { fields["metadata"] as? [String: Any] ?? [:] }
        var removed: Set<String> { ConversationJoin.ids(metadata[ConversationJoin.removedMessagesKey] as? String) }
        var restored: Set<String> { ConversationJoin.ids(metadata[ConversationJoin.restoredMessagesKey] as? String) }
        var messageIds: Set<String> { Set(messages.compactMap(ConversationJoin.id(of:))) }
    }

    private static func id(of message: [String: Any]) -> String? { (message["id"] as? String)?.uppercased() }

    /// The conversation both copies make. It is one of the two as it is when that one holds everything already.
    ///
    /// The copy saved last gives the title, the order and the words of a message both have. A message only the other has
    /// is added in time order. One either copy says was taken out stays out, unless the copy saved last put it back.
    static func joined(_ first: Copy, _ second: Copy) -> Copy {
        guard first.canonical != second.canonical else { return first }
        let firstIsLater =
            first.updatedAt == second.updatedAt
            ? second.canonical.lexicographicallyPrecedes(first.canonical) : first.updatedAt > second.updatedAt
        let later = firstIsLater ? first : second
        let earlier = firstIsLater ? second : first

        let removed = later.removed.union(earlier.removed.subtracting(later.restored))
        let restored = later.restored.union(earlier.restored.subtracting(later.removed))
        let known = later.messageIds.union(removed)
        let kept = later.messages.filter { !removed.contains(id(of: $0) ?? "") }
        let added = earlier.messages.filter { !known.contains(id(of: $0) ?? "") }
        if added.isEmpty, kept.count == later.messages.count, removed == later.removed, restored == later.restored {
            return later
        }

        var fields = later.fields
        fields["messages"] = added.isEmpty ? kept : inTimeOrder(kept + added)
        // 5.9 wrote the time of each save here, so the earliest is the nearest to when it began.
        if let created = [later, earlier].compactMap({ $0.fields["createdAt"] as? String }).min() {
            fields["createdAt"] = created
        }
        var metadata = later.metadata
        metadata[removedMessagesKey] = removed.isEmpty ? nil : removed.sorted().joined(separator: " ")
        metadata[restoredMessagesKey] = restored.isEmpty ? nil : restored.sorted().joined(separator: " ")
        fields["metadata"] = metadata
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return later }
        return Copy(data) ?? later
    }

    /// By time, and in the order given within one second, which is as fine as the files' dates are: a question stays
    /// ahead of an answer that came at once.
    private static func inTimeOrder(_ messages: [[String: Any]]) -> [[String: Any]] {
        let times: [String] = messages.map { ($0["timestamp"] as? String) ?? "" }
        let order: [Int] = messages.indices.sorted { (first: Int, second: Int) -> Bool in
            times[first] == times[second] ? first < second : times[first] < times[second]
        }
        return order.map { messages[$0] }
    }

    /// Whether `copy` has every message `other` has, or says it was taken out.
    static func holds(_ copy: Copy, everythingIn other: Copy) -> Bool {
        other.messageIds.isSubset(of: copy.messageIds.union(copy.removed))
    }
}

extension WorkspaceSyncService {
    /// The conversations of the libraries that were Local Only at the last pass, and the ones among them deleted since.
    nonisolated static let localOnlyConversationsDefaultsKey = "openIntelligence.workspaceSync.localOnlyConversations"

    nonisolated func haveTheSameSizeAndDate(_ first: URL, _ second: URL) -> Bool {
        func values(_ url: URL) -> (Int64, Date)? {
            guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                let size = (attributes[.size] as? NSNumber)?.int64Value,
                let modified = attributes[.modificationDate] as? Date
            else { return nil }
            return (size, modified)
        }
        guard let first = values(first), let second = values(second) else { return false }
        return first == second
    }

    /// Leaves the same conversation on both sides. With one copy it goes to the side that lacks it. With two, both sides
    /// end with what `ConversationJoin` makes of them.
    ///
    /// A file no version of the app can read is replaced by a newer one that can be, and a newer one that can't be read
    /// here, which a later version may have written, is left alone on both sides.
    @concurrent nonisolated func joinConversation(from copies: [URL], local: URL, shared: URL) async throws {
        guard let newest = copies.max(by: { modificationDate(for: $0) < modificationDate(for: $1) }) else { return }
        if haveTheSameSizeAndDate(local, shared) || fileManager.contentsEqual(atPath: local.path, andPath: shared.path) { return }

        let targets = [shared, local]
        let read =
            copies.count == 1
            ? [] : try copies.map { (url: $0, copy: ConversationJoin.Copy(try Self.coordinatedReadData(from: $0))) }
        guard let newestCopy = read.first(where: { $0.url == newest })?.copy else {
            for target in targets where !fileManager.fileExists(atPath: target.path) {
                try await copyItem(at: newest, to: target)
            }
            return
        }

        let joined = read.compactMap(\.copy).reduce(newestCopy) { ConversationJoin.joined($0, $1) }
        let source = read.first { $0.copy?.canonical == joined.canonical }?.url
        for target in targets where read.first(where: { $0.url == target })?.copy?.canonical != joined.canonical {
            // The file as it is keeps its date. One written here is dated now: 5.9 keeps whichever file is newer, and
            // would put its own copy back over an older date.
            if let source, target == shared, modificationDate(for: source) > modificationDate(for: target) {
                try await copyItem(at: source, to: target)
                continue
            }
            // Joined with the file once more as it is written: the app can have saved a question since it was read.
            try Self.coordinatedMergeData(at: target) { existing in
                existing.flatMap(ConversationJoin.Copy.init).map { ConversationJoin.joined($0, joined).data } ?? joined.data
            }
        }
    }

    /// The conversations deleted on this device while their library was Local Only. iCloud isn't told of them, as it
    /// isn't of a document deleted then: another device can hold the same library, and kept it.
    ///
    /// The list of deleted conversations says an id and no library, so what the Local Only libraries hold is noted at
    /// each pass, and an id noted earlier that has since been deleted is one of these.
    nonisolated func conversationsDeletedWhileLocalOnly(localRoot: URL, localOnly: Set<UUID>) -> Set<String> {
        let list = localRoot.appendingPathComponent(EvidenceThreadStore.deletedThreadsFileName)
        let deleted = Set((try? Self.readJSONIfPresent([String].self, from: list)) ?? [])
        let held = localOnly.flatMap { library -> [String] in
            let folder = localRoot.appendingPathComponent("EvidenceThreads/\(library.uuidString)", isDirectory: true)
            let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.map { String($0.dropLast(".json".count)) }
        }
        changeSavedIds(Self.localOnlyConversationsDefaultsKey) { noted in
            noted = Set(held).union(noted.filter { id in deleted.contains { $0.hasSuffix(id) } })
        }
        let noted = savedIds(Self.localOnlyConversationsDefaultsKey)
        return deleted.filter { entry in noted.contains(String(entry.split(separator: "/").last ?? "")) }
    }
}
