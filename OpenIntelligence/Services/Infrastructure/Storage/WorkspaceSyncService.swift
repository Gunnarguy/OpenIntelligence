import Combine
import CryptoKit
@preconcurrency import Foundation
import os

extension Notification.Name {
    nonisolated static let localWorkspaceDidChange = Notification.Name("openIntelligence.workspaceSync.localWorkspaceDidChange")
}


enum SyncBootstrapChoice: Sendable {
    case mergeLibraries
    case useICloudWorkspace
}

enum BootstrapBehavior: Sendable {
    case promptUser
    case autoMergeLibraries
}

enum SyncResolutionStrategy: Sendable, Equatable {
    case mergeLibraries
    case useICloudWorkspace
    case importExistingICloudLibraries

    nonisolated static func == (lhs: SyncResolutionStrategy, rhs: SyncResolutionStrategy) -> Bool {
        switch (lhs, rhs) {
        case (.mergeLibraries, .mergeLibraries): return true
        case (.useICloudWorkspace, .useICloudWorkspace): return true
        case (.importExistingICloudLibraries, .importExistingICloudLibraries): return true
        default: return false
        }
    }
}

/// Failures that must abort a sync pass rather than be absorbed into a merge.
///
/// The merge in `synchronizeVectorStore` is destructive by design: whatever it
/// resolves to becomes the new truth on both roots, and an empty resolution
/// deletes the stores. That is only safe when every input was genuinely read.
/// A shared store that exists in iCloud but has not been materialized on this
/// device reads as zero chunks, which is indistinguishable from "the library is
/// empty" unless we refuse to continue — so we refuse.
enum WorkspaceSyncError: LocalizedError {
    /// A shared vector store exists in iCloud but its contents did not download in time.
    case sharedVectorStoreUnavailable(containerIDs: [UUID])
    /// iCloud's list of libraries moved off it isn't on this device yet. A pass without it could put one back.
    case movedOffListUnavailable
    /// One of iCloud's lists, named as a person reads it, isn't on this device, or is missing though iCloud holds what
    /// it should name (`requireICloudsLists`). Taken for empty, it was written over and its files were removed.
    case listUnavailable(String)
    /// A store's files don't belong together, as when a new list of passages arrived before its vectors. It loads empty.
    case searchIndexIncomplete
    /// Another device moved a library off iCloud while this pass was at work on it, and the pass would put it back.
    case movedOffMeanwhile
    /// One of iCloud's lists is damaged, or a newer version of the app wrote what this one can't read.
    case listUnreadable

    var errorDescription: String? {
        switch self {
        case .movedOffListUnavailable:
            return "iCloud hasn't finished downloading its list of libraries that were moved off iCloud, so sync waited. It will try again."
        case let .listUnavailable(list):
            return "iCloud hasn't finished downloading its \(list), so sync waited. It will try again."
        case .searchIndexIncomplete:
            return "Part of a search index hasn't arrived yet, so it was left as it is."
        case .movedOffMeanwhile:
            return "Another device moved a library off iCloud during this sync, so it stopped. It will try again."
        case .listUnreadable:
            return "One of iCloud's lists can't be read here, so sync stopped before changing anything. If another device has a newer version of OpenIntelligence, update this one. If they have the same version, use Send Feedback in Settings."
        case let .sharedVectorStoreUnavailable(containerIDs):
            return "iCloud has not finished downloading the search index for \(containerIDs.count) library(s). Sync was stopped so the existing index is not overwritten."
        }
    }
}

struct SyncPendingBootstrapConflict: Sendable {
    let localLibraryCount: Int
    let localDocumentCount: Int
    let sharedLibraryCount: Int
    let sharedDocumentCount: Int
    let mergedLibraryCount: Int
    let mergedDocumentCount: Int
    let localOnlyLibraryIDs: [UUID]
    let localOnlyLibraryNames: [String]
    let sharedOnlyLibraryNames: [String]
}

struct WorkspaceInventory {
    let containers: [KnowledgeContainer]
    let documents: [Document]
    /// Libraries with an import this device had not finished when the inventory was read.
    /// The import queue is read before `documents`, so an import that finishes while a pass
    /// runs is still listed here even when its document is missing from `documents`.
    var librariesWithUnfinishedImports: Set<UUID> = []
}

struct ContainerMergeResult {
    let containers: [KnowledgeContainer]
    let sourceToCanonical: [UUID: UUID]
    let canonicalToSources: [UUID: [UUID]]
}

struct DocumentMergeResult {
    let documents: [Document]
    let sourceToCanonical: [UUID: UUID]
}

struct PendingBootstrapPlan {
    let localRoot: URL
    let sharedRoot: URL
    let localInventory: WorkspaceInventory
    let sharedInventory: WorkspaceInventory
}

struct SourcedDocument {
    let document: Document
    let sourceRoot: URL
}

/// A file some record names, and its contents' SHA-256 when the record has it.
nonisolated struct NamedFile: Sendable {
    let path: String
    let hash: String?
}

/// Which document has which file in one folder, so that no two different files get one name (5.9.1).
nonisolated struct DocumentFileNames {
    nonisolated private struct Owner {
        let document: UUID?
        let hash: String?
    }

    private var paths: [UUID: String] = [:]
    /// By path in lowercase: some disks take two spellings for one file.
    private var owners: [String: [Owner]] = [:]

    init(_ others: [NamedFile]) {
        for file in others { owners[file.path.lowercased(), default: []].append(Owner(document: nil, hash: file.hash)) }
    }

    var taken: Set<String> { Set(owners.keys) }

    func path(of document: UUID) -> String? { paths[document] }

    /// Whether every other record that names this path has the same contents. One file can be in two libraries.
    func isFree(_ path: String, for document: UUID, hash: String?) -> Bool {
        (owners[path.lowercased()] ?? []).allSatisfy { $0.document == document || ($0.hash != nil && $0.hash == hash) }
    }

    mutating func give(_ path: String, to document: UUID, hash: String?) {
        if let before = paths[document] { owners[before.lowercased()]?.removeAll { $0.document == document } }
        paths[document] = path
        owners[path.lowercased(), default: []].append(Owner(document: document, hash: hash))
    }
}

/// A library as it is named to a person, such as one iCloud lists that isn't on this device.
nonisolated struct ICloudLibrary: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
}

/// One line on the iCloud Sync card in Documents. Kept by what it says and of which libraries, so a later line takes the
/// place of the one it makes untrue (5.9.1).
nonisolated struct SyncNotice: Codable, Equatable, Sendable {
    /// In the order they are read.
    nonisolated enum Kind: String, Codable, Sendable, CaseIterable {
        /// How moving a library off iCloud from Library Settings went, in `text`.
        case moved
        case movedOffElsewhere
        case pausedNoPlanShown
        case paused
        case resumed
        case leftInICloud
        /// Another device deleted these and this one keeps them, by the document's or the conversation's own id.
        case keptLibraries
        case keptDocuments
        case keptConversations
        /// Deleted on one device and gone on with on another. It has a new id.
        case continuedConversations
    }
    let kind: Kind
    var libraries: [ICloudLibrary]
    var text: String?
}

/// What a sync pass found that a person should be told of, besides the names it returns.
nonisolated struct SyncPassFindings: Sendable {
    /// Libraries that became Local Only here because another device moved them off iCloud.
    var movedOffElsewhere: [ICloudLibrary] = []
    /// Libraries left in iCloud because the plan has no room for them here. Nil when the pass didn't get that far.
    var leftInICloud: [ICloudLibrary]?
    /// Libraries whose search index couldn't be synced this time. Everything else of theirs was.
    var indexesWaiting: [String] = []
    /// Libraries left in iCloud because sync doesn't take the kind of search index they have.
    var unsupportedInICloud: [String] = []
    /// What another device deleted and this one keeps (`MirroredItems`).
    var keptLibraries: [ICloudLibrary] = []
    var keptDocuments: [ICloudLibrary] = []
    var keptConversations: [ICloudLibrary] = []
    /// What this device or another deleted, and iCloud's copy had newer messages of.
    var continuedConversations: [ICloudLibrary] = []
    /// Conversations iCloud had at the last pass, had no longer, and got back from this device, by "<library>/<id>".
    var putBackInICloud: Set<String> = []
}

struct PersistedIngestionContextRecord: Codable, Sendable {
    let id: UUID
    let context: IngestionContext

    enum CodingKeys: String, CodingKey {
        case id
        case context
    }

    nonisolated init(id: UUID, context: IngestionContext) {
        self.id = id
        self.context = context
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.context = try container.decode(IngestionContext.self, forKey: .context)
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(context, forKey: .context)
    }
}

struct IngestionQueueTombstone: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let containerId: UUID?
    let discardedAt: Date

    nonisolated init(id: UUID, containerId: UUID?, discardedAt: Date = Date()) {
        self.id = id
        self.containerId = containerId
        self.discardedAt = discardedAt
    }
}

enum IngestionQueueTombstonePolicy {
    nonisolated static let maximumRetainedTombstones = 512

    nonisolated static func merged(
        _ first: [IngestionQueueTombstone],
        _ second: [IngestionQueueTombstone]
    ) -> [IngestionQueueTombstone] {
        var byID: [UUID: IngestionQueueTombstone] = [:]
        for tombstone in first + second {
            if let existing = byID[tombstone.id], existing.discardedAt >= tombstone.discardedAt {
                continue
            }
            byID[tombstone.id] = tombstone
        }
        // Newest first, and the id breaks a tie. Without the tie-break the order of tombstones that
        // share a `discardedAt` came from dictionary iteration, which differs between runs: on the
        // owner's Mac 59 of 73 tombstones shared one date, so every pass wrote a reordered
        // `ingestion_queue.json`, and past the retention cap the kept set itself could change.
        return byID.values
            .sorted { lhs, rhs in
                if lhs.discardedAt != rhs.discardedAt { return lhs.discardedAt > rhs.discardedAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            .prefix(maximumRetainedTombstones)
            .map { $0 }
    }

    nonisolated static func removingTombstonedItems(
        _ items: [IngestionItem],
        tombstones: [IngestionQueueTombstone]
    ) -> [IngestionItem] {
        let discardedIDs = Set(tombstones.map(\.id))
        return items.filter { !discardedIDs.contains($0.id) }
    }
}

struct PersistedIngestionQueueStateRecord: Codable, Sendable {
    let items: [IngestionItem]
    let contexts: [PersistedIngestionContextRecord]
    let tombstones: [IngestionQueueTombstone]
    let updatedAt: Date

    nonisolated var isEmpty: Bool {
        items.isEmpty && tombstones.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case items
        case contexts
        case tombstones
        case updatedAt
    }

    nonisolated init(
        items: [IngestionItem],
        contexts: [PersistedIngestionContextRecord],
        tombstones: [IngestionQueueTombstone] = [],
        updatedAt: Date
    ) {
        self.items = items
        self.contexts = contexts
        self.tombstones = tombstones
        self.updatedAt = updatedAt
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.items = try container.decode([IngestionItem].self, forKey: .items)
        self.contexts = try container.decode([PersistedIngestionContextRecord].self, forKey: .contexts)
        self.tombstones = try container.decodeIfPresent([IngestionQueueTombstone].self, forKey: .tombstones) ?? []
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encode(contexts, forKey: .contexts)
        try container.encode(tombstones, forKey: .tombstones)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

enum QueueFilterMode {
    case including(Set<UUID>)
    case excluding(Set<UUID>)
}

@MainActor
final class WorkspaceSyncService: ObservableObject {

    /// Signature of a container's vector artifacts at the moment a sync pass proved both
    /// its local and shared stores already matched the merged content.
    ///
    /// Why this exists. `synchronizeVectorStore` reads **every chunk of every library out of
    /// both roots** before it can decide whether a write is needed, and a sync pass runs on
    /// every `.localWorkspaceDidChange`. A device capture on 2026-08-24 measured the result:
    /// **128 store opens and 43,164 chunk records deserialised in one session, against zero
    /// writes** — and 64 of those opens, 21,582 records, happened before the app had drawn a
    /// screen. The decision to do nothing was costing a full read of the corpus, repeatedly,
    /// on the main actor.
    ///
    /// The comparison itself is deliberately exact and stays that way; the note above
    /// `vectorChunksAreIdentical` records why a count-only or id-only check is unsafe here and
    /// that reasoning is untouched. This only avoids *reaching* that comparison when nothing
    /// the comparison reads has changed.
    ///
    /// Correctness rests on the signature being conservative in the right direction: it is
    /// recorded **only** when a pass concluded both stores were already current, and any
    /// difference in file size, modification date, document set or source-container set
    /// invalidates it. An unreadable attribute yields `nil`, which never matches, so doubt
    /// always takes the full path. A cold start has an empty cache and behaves exactly as
    /// before.
    ///
    /// Since 2026-10-10 the record is kept across launches (as a digest, in `UserDefaults`). A
    /// cold start used to begin empty, so every launch decoded both copies of every synced
    /// library and compared them passage by passage: two 3 s decodes, every vector copied to
    /// the heap twice and a 144,247-passage comparison for the owner's largest library, to
    /// conclude nothing had changed. The rule above is unchanged and holds across a launch as
    /// it does within one: the same sizes, dates, documents, aliases and strategy.
    nonisolated let vectorStoreSyncSignatures = OSAllocatedUnfairLock<[UUID: String]>(
        initialState: WorkspaceSyncService.savedVectorStoreSignatureDigests())

    /// `.v2` since 2026-11-13 (at the owner's word for this file): the records saved under `.v1` said "these two copies
    /// matched", which was true under the old merge and kept the new one (one set of passages a document,
    /// `PassageGenerations`) from ever reading a library that already held two. A new key drops them once, so every
    /// library is compared once more; the old key's value is removed.
    nonisolated static let vectorStoreSignatureDigestsKey = "workspaceSync.vectorStoreSignatureDigests.v2"
    nonisolated static let retiredVectorStoreSignatureDigestsKey = "workspaceSync.vectorStoreSignatureDigests.v1"

    nonisolated static func vectorStoreSignatureDigest(_ signature: String) -> String {
        SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func savedVectorStoreSignatureDigests(defaults: UserDefaults = .standard) -> [UUID: String] {
        defaults.removeObject(forKey: retiredVectorStoreSignatureDigestsKey)
        guard let saved = defaults.dictionary(forKey: vectorStoreSignatureDigestsKey) as? [String: String] else {
            return [:]
        }
        var digests: [UUID: String] = [:]
        for (key, value) in saved {
            if let id = UUID(uuidString: key) { digests[id] = value }
        }
        return digests
    }

    nonisolated static func saveVectorStoreSignatureDigests(
        _ digests: [UUID: String], defaults: UserDefaults = .standard
    ) {
        var saved: [String: String] = [:]
        for (id, digest) in digests { saved[id.uuidString] = digest }
        defaults.set(saved, forKey: vectorStoreSignatureDigestsKey)
    }
    typealias BootstrapChoice = SyncBootstrapChoice
    typealias PendingBootstrapConflict = SyncPendingBootstrapConflict

    nonisolated static let syncEnabledDefaultsKey = "enableSharedWorkspaceSync"
    /// The ids of deleted documents whose library was Local Only, beside `deleted_documents.json`; never synced.
    nonisolated static let localDeletionsFileName = "deleted_documents_local.json"
    /// The libraries the last finished pass synced on this device.
    nonisolated static let syncedLibraryIdsDefaultsKey = "openIntelligence.workspaceSync.syncedLibraryIds"
    /// The libraries that synced when the plan ended, to sync again when it is back (5.9.1).
    nonisolated static let pausedLibraryIdsDefaultsKey = "openIntelligence.workspaceSync.pausedLibraryIds"
    /// The libraries a person set to iCloud Sync on this device that no finished pass has synced yet (5.9.1).
    nonisolated static let chosenForICloudDefaultsKey = "openIntelligence.workspaceSync.chosenForICloud"
    /// The libraries that are Local Only here and can still have a copy in iCloud, or part of one (5.9.1).
    nonisolated static let copiesLeftInICloudDefaultsKey = "openIntelligence.workspaceSync.copiesLeftInICloud"
    /// The libraries being moved off iCloud, so one the app's end cut short goes on at the next launch (5.9.1).
    nonisolated static let unfinishedMovesDefaultsKey = "openIntelligence.workspaceSync.unfinishedMoves"
    /// The libraries found in iCloud that a person answered Not Now to (5.9.1).
    nonisolated static let declinedICloudLibraryIdsDefaultsKey = "openIntelligence.workspaceSync.declinedICloudLibraryIds"
    /// The sync mode a pass gave a library, until the app's own list has it too (5.9.1).
    nonisolated static let modesSetBySyncDefaultsKey = "openIntelligence.workspaceSync.modesSetBySync"
    /// The ids of documents and libraries this device once took from a list iCloud gave a number (`mergeNumberedLists`).
    nonisolated static let takenFromNumberedListsDefaultsKey = "openIntelligence.workspaceSync.takenFromNumberedLists"
    nonisolated static let syncNoticesDefaultsKey = "openIntelligence.workspaceSync.notices"
    /// Which line was said last of each library, so none is said again after it was answered (5.9.1).
    nonisolated static let lastNoticeDefaultsKey = "openIntelligence.workspaceSync.lastNotice"
    nonisolated static let deviceIdentifierDefaultsKey = "openIntelligence.workspaceSync.deviceID"
    nonisolated static let lastSyncAttemptDefaultsKey = "openIntelligence.workspaceSync.lastAttemptAt"
    nonisolated static let lastSuccessfulSyncDefaultsKey = "openIntelligence.workspaceSync.lastSuccessfulSyncAt"
    nonisolated static let lastResolvedBootstrapLocalSignatureDefaultsKey = "openIntelligence.workspaceSync.lastResolvedBootstrapLocalSignature"
    nonisolated static let lastResolvedBootstrapSharedSignatureDefaultsKey = "openIntelligence.workspaceSync.lastResolvedBootstrapSharedSignature"
    nonisolated static let hasBootstrappedSharedWorkspaceDefaultsKey = "openIntelligence.workspaceSync.hasBootstrappedSharedWorkspace"

    nonisolated(unsafe) private static var _isSyncWriteInProgress = false
    nonisolated static var isSyncWriteInProgress: Bool {
        get {
            objc_sync_enter(WorkspaceSyncService.self)
            defer { objc_sync_exit(WorkspaceSyncService.self) }
            return _isSyncWriteInProgress
        }
        set {
            objc_sync_enter(WorkspaceSyncService.self)
            defer { objc_sync_exit(WorkspaceSyncService.self) }
            _isSyncWriteInProgress = newValue
        }
    }

    nonisolated static let workspaceFolderName = "OpenIntelligenceWorkspace"
    nonisolated static let importedDocumentsFolderName = "ImportedDocuments"
    nonisolated static let criticalMetadataFileNames: Set<String> = [
        "containers.json",
        "documents_metadata.json",
        "ingestion_queue.json"
    ]
    nonisolated static let localOnlyEntryNames: Set<String> = [
        "FTS5",
        "LocalCache",
        "continued_ingestion_status.json",
        "continued_query_state.json",
        "continued_query_status.json"
    ]

    @Published var isUsingSharedWorkspace = false
    @Published var statusMessage = "All libraries are local only."
    @Published var activeWorkspaceRoot: URL?
    @Published var lastErrorMessage: String?
    @Published var lastSyncAttemptAt: Date?
    @Published var lastSuccessfulSyncAt: Date?
    @Published var observedWorkspaceChangeCount: Int = 0
    @Published var pendingBootstrapConflict: PendingBootstrapConflict?
    @Published var unsupportedSyncContainerNames: [String] = []
    /// What a sync changed that a person should read. Unlike `lastErrorMessage`, which the next pass clears, it stays
    /// until they answer it (5.9.1).
    @Published private(set) var syncNotices: [SyncNotice] = []
    /// While `connectExistingICloudLibraries` runs.
    @Published var isAddingLibraries = false
    /// The libraries iCloud has and this device doesn't, looked for while nothing here syncs (5.9.1).
    @Published var librariesFoundInICloud: [ICloudLibrary] = []
    nonisolated let passFindings = OSAllocatedUnfairLock(initialState: SyncPassFindings())
    /// The library `moveLibraryOffICloud` is moving, for every screen that shows it.
    @Published var libraryMovingOffICloud: ICloudLibrary?
    /// This device's folder and iCloud's, set by a test to two folders of its own.
    var foldersForTesting: (local: URL, shared: URL)?
    /// Stands for the lists iCloud says it has, which a temporary folder can't. Nil from it is no answer.
    var knownListsForTesting: (() -> Set<String>?)?
    var localWorkspaceRoot: URL { foldersForTesting?.local ?? OpenIntelligenceRuntimePaths.applicationSupportRoot() }
    var iCloudLook: Task<Void, Never>?
    var lastICloudLookAt: Date?
    var syncRetry: Task<Void, Never>?
    var syncRetries = 0

    nonisolated(unsafe) let defaults: UserDefaults
    nonisolated(unsafe) let fileManager: FileManager
    private var ubiquityIdentityObserver: NSObjectProtocol?
    var metadataQuery: NSMetadataQuery?
    var metadataQueryObservers: [NSObjectProtocol] = []
    var monitoredWorkspaceRoot: URL?
    var lastObservedWorkspaceSignature: Int?
    var pendingBootstrapPlan: PendingBootstrapPlan?
    var isReconfigureInProgress = false
    var needsReconfigurePass = false
    private var cancellables = Set<AnyCancellable>()

    init(defaults: UserDefaults = .standard, fileManager: FileManager = .default) {
        self.defaults = defaults
        self.fileManager = fileManager
        self.lastSyncAttemptAt = defaults.object(forKey: Self.lastSyncAttemptDefaultsKey) as? Date
        self.lastSuccessfulSyncAt = defaults.object(forKey: Self.lastSuccessfulSyncDefaultsKey) as? Date
        self.syncNotices = defaults.data(forKey: Self.syncNoticesDefaultsKey)
            .flatMap { try? JSONDecoder().decode([SyncNotice].self, from: $0) } ?? []
        Self.ensureDeviceIdentifier(in: defaults)
        activateLocalWorkspace(reason: "All libraries are local only.")

        ubiquityIdentityObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSUbiquityIdentityDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = await self?.reconfigureIfNeeded()
            }
        }

        NotificationCenter.default.publisher(for: .localWorkspaceDidChange)
            .debounce(for: .seconds(2.0), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    // The notice is of the app's own folder, and a test's service has two others.
                    guard let self, foldersForTesting == nil else { return }
                    _ = await reconfigureIfNeeded(bootstrapBehavior: .autoMergeLibraries)
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        if let query = metadataQuery {
            query.stop()
        }

        let center = NotificationCenter.default
        for observer in metadataQueryObservers {
            center.removeObserver(observer)
        }

        if let ubiquityIdentityObserver {
            center.removeObserver(ubiquityIdentityObserver)
        }
    }

    func setSyncNotices(_ notices: [SyncNotice]) {
        guard notices != syncNotices else { return }
        syncNotices = notices
        defaults.set(try? JSONEncoder().encode(notices), forKey: Self.syncNoticesDefaultsKey)
    }

    func dismissSyncNotice() { setSyncNotices([]) }

    /// Changes a set of ids kept in the defaults, and writes it only when it changed.
    nonisolated func changeSavedIds(_ key: String, _ change: (inout Set<String>) -> Void) {
        let before = Set(defaults.stringArray(forKey: key) ?? [])
        var after = before
        change(&after)
        guard after != before else { return }
        // Written when empty too: `updateSyncedLibraryIds` fills in a key that isn't there.
        defaults.set(after.sorted(), forKey: key)
    }

    nonisolated func savedIds(_ key: String) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    var isSyncEnabled: Bool {
        configuredSyncedContainerIDs().isEmpty == false
    }

    var workspaceRootDescription: String? {
        activeWorkspaceRoot?.path
    }

    var requiresBootstrapDecision: Bool {
        pendingBootstrapConflict != nil
    }

    var syncCompatibilityMessage: String? {
        guard !unsupportedSyncContainerNames.isEmpty else { return nil }

        let containerList = unsupportedSyncContainerNames.joined(separator: ", ")
        return "Only libraries with the Standard Vector Store can sync with iCloud, so these don't: \(containerList)."
    }

}
