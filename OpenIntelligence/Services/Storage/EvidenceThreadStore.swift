//
//  EvidenceThreadStore.swift
//  OpenIntelligence
//

import Foundation
import os.log

/// The store for Evidence Threads, the app's saved conversations: one JSON file per thread in
/// `<base>/EvidenceThreads/<containerId>/`, where `<base>` is `OpenIntelligenceRuntimePaths.baseDirectory()`,
/// `<Application Support>/OpenIntelligence` in the app. That is the folder iCloud sync reads and writes for
/// a library set to iCloud Drive (`WorkspaceSyncService.synchronizeEvidenceThreads`), as it does for the
/// chat history and the conversation memory beside it.
///
/// Through the first 5.7 builds threads were saved one level up, in `<Application Support>/EvidenceThreads/`,
/// a folder sync never read, so a conversation stayed on the device it was had on. Threads found there, or in
/// the older `<Application Support>/LocalCache/EvidenceThreads/`, are moved here when a store is made, with
/// their modification dates, which sync compares; when a thread is in both places the newer copy is kept, joined with
/// the messages only the older one has.
///
/// A deleted conversation is recorded in `deleted_threads.json` beside the threads folder, and sync removes
/// it on every device instead of copying it back from iCloud (`WorkspaceSyncService.synchronizeEvidenceThreads`).
final class EvidenceThreadStore: Sendable {
    /// The list of deleted conversations' ids, beside the threads folder, as `deleted_documents.json` is
    /// for documents.
    nonisolated static let deletedThreadsFileName = "deleted_threads.json"

    private let logger = Logger(subsystem: "com.openintelligence", category: "EvidenceThreadStore")
    private let root: URL

    /// - Parameters:
    ///   - root: the folder that holds one folder per library.
    ///   - legacyRoots: folders threads were saved in before; their threads are moved into `root`.
    init(root: URL = EvidenceThreadStore.defaultRoot(), legacyRoots: [URL]? = nil) {
        self.root = root
        moveThreads(from: legacyRoots ?? Self.legacyRoots(for: root))
    }

    /// `<base>/EvidenceThreads`, the folder iCloud sync reads.
    static func defaultRoot() -> URL {
        OpenIntelligenceRuntimePaths.baseDirectory().appendingPathComponent("EvidenceThreads", isDirectory: true)
    }

    /// Where threads were saved before 5.7, only for a store at the app's own location: a store a benchmark
    /// or a test points somewhere else never takes the person's threads.
    static func legacyRoots(for root: URL) -> [URL] {
        let appRoot = OpenIntelligenceRuntimePaths.applicationSupportRoot()
        guard root.standardizedFileURL == appRoot.appendingPathComponent("EvidenceThreads", isDirectory: true).standardizedFileURL
        else { return [] }
        let applicationSupport = appRoot.deletingLastPathComponent()
        return [
            applicationSupport.appendingPathComponent("LocalCache/EvidenceThreads", isDirectory: true),
            applicationSupport.appendingPathComponent("EvidenceThreads", isDirectory: true),
        ]
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private func moveThreads(from legacyRoots: [URL]) {
        let fileManager = FileManager.default
        var moved = 0
        for legacyRoot in legacyRoots
        where legacyRoot.standardizedFileURL != root.standardizedFileURL && fileManager.fileExists(atPath: legacyRoot.path) {
            do {
                let libraries = try fileManager.contentsOfDirectory(
                    at: legacyRoot, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
                for library in libraries where (try? library.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let target = root.appendingPathComponent(library.lastPathComponent, isDirectory: true)
                    try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                    let files = try fileManager.contentsOfDirectory(
                        at: library, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
                    for file in files where file.pathExtension == "json" {
                        let destination = target.appendingPathComponent(file.lastPathComponent)
                        if !fileManager.fileExists(atPath: destination.path) {
                            try fileManager.moveItem(at: file, to: destination)
                        } else {
                            // Each can have messages the other doesn't. One that can't be read stays where it is.
                            guard let old = (try? Data(contentsOf: file)).flatMap(ConversationJoin.Copy.init),
                                let here = (try? Data(contentsOf: destination)).flatMap(ConversationJoin.Copy.init)
                            else { continue }
                            let isOldLater = Self.modified(file) > Self.modified(destination)
                            let (newer, older) = isOldLater ? (old, here) : (here, old)
                            if !ConversationJoin.holds(newer, everythingIn: older) {
                                try ConversationJoin.joined(newer, older).data.write(to: destination, options: .atomic)
                                try fileManager.removeItem(at: file)
                            } else if isOldLater {
                                _ = try fileManager.replaceItemAt(destination, withItemAt: file)
                            } else {
                                try fileManager.removeItem(at: file)
                            }
                        }
                        moved += 1
                    }
                    if (try? fileManager.contentsOfDirectory(atPath: library.path))?.isEmpty == true {
                        try? fileManager.removeItem(at: library)
                    }
                }
                if (try? fileManager.contentsOfDirectory(atPath: legacyRoot.path))?.isEmpty == true {
                    try? fileManager.removeItem(at: legacyRoot)
                }
            } catch {
                logger.error("Could not move threads from \(legacyRoot.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if moved > 0 {
            logger.info("Moved \(moved) thread file(s) to the folder iCloud sync reads.")
            NotificationCenter.default.post(name: .localWorkspaceDidChange, object: nil)
        }
    }

    /// Returns the URL for a specific container's directory: `.../EvidenceThreads/<containerId>/`
    private func getContainerDirectoryURL(for containerId: UUID) -> URL {
        root.appendingPathComponent(containerId.uuidString, isDirectory: true)
    }

    /// Returns the URL for a specific thread's JSON file.
    private func getThreadFileURL(id: UUID, containerId: UUID) -> URL {
        getContainerDirectoryURL(for: containerId).appendingPathComponent("\(id.uuidString).json", isDirectory: false)
    }

    /// Ensures the directory for the given container exists.
    private func ensureDirectoryExists(for containerId: UUID) throws {
        let containerURL = getContainerDirectoryURL(for: containerId)
        if !FileManager.default.fileExists(atPath: containerURL.path) {
            try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true, attributes: nil)
        }
    }

    /// Saves the thread to disk as JSON.
    func saveThread(_ thread: EvidenceThread) throws {
        try ensureDirectoryExists(for: thread.containerId)
        let fileURL = getThreadFileURL(id: thread.id, containerId: thread.containerId)
        
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        
        let data = try encoder.encode(thread)
        let isNew = VerificationJournal.isEnabled && !FileManager.default.fileExists(atPath: fileURL.path)
        try WorkspaceSyncService.coordinatedWriteData(data, to: fileURL)
        // The conversation's id is the same on every device, so two devices' journals can be matched (5.8).
        VerificationJournal.record(
            "thread.saved",
            ["thread": VerificationJournal.anon(thread.id), "library": VerificationJournal.anon(thread.containerId),
                "new": "\(isNew)"])
        logger.debug("Successfully saved EvidenceThread \(thread.id) to local store.")
    }

    /// Retrieves a thread by ID and container ID.
    func getThread(id: UUID, containerId: UUID) throws -> EvidenceThread {
        let fileURL = getThreadFileURL(id: id, containerId: containerId)
        
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw Error.threadNotFound
        }
        
        let data = try WorkspaceSyncService.coordinatedReadData(from: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        
        return try decoder.decode(EvidenceThread.self, from: data)
    }

    /// When a conversation's file was last written, nil when it has none. A synced file keeps the other device's date.
    func modificationDate(id: UUID, containerId: UUID) -> Date? {
        let path = getThreadFileURL(id: id, containerId: containerId).path
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// Saves a conversation from an older version with the date it ended, which sync compares, so a copy of it that went
    /// on on another device wins over this one.
    func saveThread(_ thread: EvidenceThread, modified: Date) throws {
        try saveThread(thread)
        let path = getThreadFileURL(id: thread.id, containerId: thread.containerId).path
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: path)
    }

    /// Lists all threads within a specific container.
    func listThreads(containerId: UUID) throws -> [EvidenceThread] {
        let containerURL = getContainerDirectoryURL(for: containerId)
        
        guard FileManager.default.fileExists(atPath: containerURL.path) else {
            return [] // Container directory doesn't exist yet, so no threads.
        }
        
        let fileURLs = try FileManager.default.contentsOfDirectory(at: containerURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        
        var threads: [EvidenceThread] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        
        // A deleted conversation stays hidden even while a copy of it is still on its way out.
        let deleted = deletedThreadIDs()
        for url in fileURLs
        where url.pathExtension == "json"
            && !Self.isDeleted(url.deletingPathExtension().lastPathComponent, in: [containerId], entries: deleted)
        {
            do {
                let data = try WorkspaceSyncService.coordinatedReadData(from: url)
                let thread = try decoder.decode(EvidenceThread.self, from: data)
                threads.append(thread)
            } catch {
                logger.error("Failed to decode EvidenceThread at \(url.path): \(error.localizedDescription)")
            }
        }
        
        return threads.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Deletes a thread by ID and container ID, and records the deletion for iCloud sync, even when the
    /// file was already gone, so a copy in iCloud is removed too. Its questions still being answered are forgotten, with
    /// the text kept for them (5.9.1).
    func deleteThread(id: UUID, containerId: UUID) throws {
        let fileURL = getThreadFileURL(id: id, containerId: containerId)
        PendingAnswerStore.forget { $0.threadId == id }
        // 5.9 kept a question without its conversation.
        if PendingAnswerStore.records.contains(where: { $0.threadId == nil }),
            let messages = try? getThread(id: id, containerId: containerId).messages
        {
            PendingAnswerStore.clear { question in messages.contains { $0.id == question } }
        }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            WorkspaceSyncService.noteDeletion(
                of: fileURL, named: id.uuidString, in: containerId, localRoot: root.deletingLastPathComponent())
            try WorkspaceSyncService.coordinatedRemoveItem(at: fileURL)
            logger.debug("Successfully deleted EvidenceThread \(id).")
        }
        recordDeletion(of: id, in: containerId)
        VerificationJournal.record(
            "thread.deleted", ["thread": VerificationJournal.anon(id), "library": VerificationJournal.anon(containerId)])
    }

    /// Removes every conversation of a deleted library. No screen can open them once the library is gone, and through 5.9
    /// they stayed on the device, questions, answers and quoted passages included.
    func deleteThreads(ofDeletedLibrary containerId: UUID) {
        PendingAnswerStore.forget { $0.containerId == containerId }
        let folder = getContainerDirectoryURL(for: containerId)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try WorkspaceSyncService.coordinatedRemoveItem(at: folder)
        } catch {
            logger.error("Could not remove a deleted library's conversations: \(error.localizedDescription)")
        }
    }

    private var deletedThreadsURL: URL {
        root.deletingLastPathComponent().appendingPathComponent(Self.deletedThreadsFileName)
    }

    /// The ids of deleted conversations: this device's, and after a sync the other devices' too.
    func deletedThreadIDs() -> Set<String> {
        guard let data = try? Data(contentsOf: deletedThreadsURL),
            let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(ids)
    }

    /// Whether a conversation was deleted in this library.
    func isDeleted(_ id: UUID, in containerId: UUID) -> Bool {
        Self.isDeleted(id.uuidString, in: [containerId], entries: deletedThreadIDs())
    }

    /// Whether the list of deleted conversations covers a conversation of these libraries (one library can have an id on
    /// each device until sync joins them). An entry is a conversation's id, or `<library>/<conversation>`.
    nonisolated static func isDeleted(_ thread: String, in containerIds: [UUID], entries: Set<String>) -> Bool {
        entries.contains(thread) || containerIds.contains { entries.contains("\($0.uuidString)/\(thread)") }
    }

    /// Records a deletion by the conversation's id, as every version since 5.7 reads it. When another library has a
    /// conversation of the same id the entry names the library too: 5.8 and 5.9 could give two libraries' conversations
    /// one id (`RAGService.persistChatHistory`), and the id alone hid the other library's and removed its file from
    /// iCloud. Those versions skip an entry they don't know, so on a device still running one the deleted conversation
    /// can stay listed; nothing is lost there.
    private func recordDeletion(of id: UUID, in containerId: UUID) {
        let libraries =
            (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let isShared = libraries.contains {
            $0.lastPathComponent != containerId.uuidString
                && FileManager.default.fileExists(atPath: $0.appendingPathComponent("\(id.uuidString).json").path)
        }
        let entry = isShared ? "\(containerId.uuidString)/\(id.uuidString)" : id.uuidString
        do {
            // Added to the list as it is at that moment. One that can't be read in full is kept aside first: read as
            // empty, it was written over, and what it named came back.
            try WorkspaceSyncService.changeIds(at: deletedThreadsURL, inICloud: false) { _ = $0.insert(entry) }
        } catch {
            logger.error("Could not record the deleted thread \(id): \(error.localizedDescription)")
        }
    }

    public enum Error: Swift.Error {
        case directoryNotFound
        case threadNotFound
    }
}
