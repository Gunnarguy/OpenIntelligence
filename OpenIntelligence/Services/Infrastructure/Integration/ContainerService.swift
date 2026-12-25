//  ContainerService.swift
//  OpenIntelligence
//
//  Manages KnowledgeContainer list, active selection, and persistence.
//  Ensures a default "General" container exists and provides CRUD operations.
//

import Foundation
import Combine
import CoreSpotlight

@MainActor
final class ContainerService: ObservableObject {
    @Published private(set) var containers: [KnowledgeContainer] = []
    @Published var activeContainerId: UUID

    private let fm = FileManager.default

    init() {
        // Load containers from disk, or create a default container
        let loaded = Self.loadContainers()
        if loaded.isEmpty {
            // Also where a list is there and could not be read: `saveContainers` then leaves the file alone, and the
            // next reload that can read it brings the libraries back.
            let def = Self.defaultContainer()
            containers = [def]
            activeContainerId = def.id
            Self.saveContainers(containers)
        } else {
            containers = Self.restoringLocalFingerprints(in: loaded)
            // Restore last active container if saved; otherwise use first
            if let savedActive = UserDefaults.standard.string(forKey: "activeContainerId"),
               let uuid = UUID(uuidString: savedActive),
               loaded.contains(where: { $0.id == uuid }) {
                activeContainerId = uuid
            } else {
                activeContainerId = loaded[0].id
            }
        }
        keepAnOwnLibrary()
        // Persist active ID
        UserDefaults.standard.set(activeContainerId.uuidString, forKey: "activeContainerId")
    }

    var activeContainer: KnowledgeContainer? {
        containers.first(where: { $0.id == activeContainerId })
    }

    func setActive(_ id: UUID) {
        guard containers.contains(where: { $0.id == id }) else { return }
        let wasChanged = activeContainerId != id
        activeContainerId = id
        UserDefaults.standard.set(id.uuidString, forKey: "activeContainerId")
        // No haptic here: rebuilds, Siri and imports switch libraries too. The pickers play it on a tap (5.8).
        if wasChanged {
            // Which library opened, for the event log (5.8): the Chat tab went blank on the owner's iPhone while he
            // switched libraries and a rebuild switched them too (2026-11-03).
            VerificationJournal.record("library.setActive", ["library": String(id.uuidString.prefix(8))])
        }
    }

    func reloadFromDisk() {
        let loaded = Self.loadContainers()
        // The libraries on screen stay when their list could not be read. Through 5.9 a failed read put one new,
        // empty library in their place and saved that over the list (found 2026-12-24).
        if loaded.isEmpty, Self.listCouldNotBeRead { return }
        // A damaged file, kept aside by now, is replaced with the libraries on screen.
        if loaded.isEmpty, Self.listWasDamaged {
            Self.saveContainers(containers)
            return
        }
        if loaded.isEmpty {
            let def = Self.defaultContainer()
            containers = [def]
            activeContainerId = def.id
            Self.saveContainers(containers)
        } else {
            let openBefore = activeContainerId
            apply(loaded: loaded)
            keepAnOwnLibrary(openIfGone: openBefore)
        }

        UserDefaults.standard.set(activeContainerId.uuidString, forKey: "activeContainerId")
    }

    /// An empty library of the person's own beside the guide library, when another device deleted the only one they had.
    /// What they added after that went into the guide library, where nothing can be deleted (found 2026-12-24).
    private func keepAnOwnLibrary(openIfGone open: UUID? = nil) {
        guard countedLibraryCount == 0 else { return }
        let own = Self.defaultContainer()
        containers.append(own)
        if let open, !containers.contains(where: { $0.id == open }) { activeContainerId = own.id }
        Self.saveContainers(containers)
    }

    /// A non-empty saved list put in place of this one, keeping the open library where it still exists.
    private func apply(loaded: [KnowledgeContainer]) {
        containers = Self.restoringLocalFingerprints(in: loaded)
        if !containers.contains(where: { $0.id == activeContainerId }) {
            if let savedActive = UserDefaults.standard.string(forKey: "activeContainerId"),
               let uuid = UUID(uuidString: savedActive),
               loaded.contains(where: { $0.id == uuid }) {
                activeContainerId = uuid
            } else if let first = loaded.first {
                activeContainerId = first.id
            }
        }
    }

    /// The next unused default library name.
    ///
    /// Counting is not the same as numbering, and the difference is permanent once a library is
    /// deleted. The previous suggestion was `"Library \(containers.count + 1)"`, so a workspace
    /// holding General, Library 2, 3, 5 and 6 has a count of 5 and proposed "Library 6" — a name
    /// already in use, because Library 4 had been deleted. Nothing downstream rejected it, so
    /// accepting the suggestion produced two libraries with the same name, distinguishable only
    /// by UUID.
    ///
    /// This takes the highest existing `Library N` suffix rather than the count, then scans
    /// forward until the name is genuinely free, so it stays correct even for names typed by
    /// hand. Case- and whitespace-insensitive, because "library 6" collides for a reader even
    /// though it does not collide for `==`.
    func nextAvailableLibraryName() -> String {
        let taken = Set(containers.map {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })

        var candidate = containers
            .compactMap { container -> Int? in
                let name = container.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.lowercased().hasPrefix("library ") else { return nil }
                return Int(name.dropFirst("library ".count))
            }
            .max()
            // Own libraries only (5.8): counted with the guide library, a new install's second library was "Library 3".
            .map { $0 + 1 } ?? (countedLibraryCount + 1)

        while taken.contains("library \(candidate)") {
            candidate += 1
        }
        return "Library \(candidate)"
    }

    func createContainer(
        name: String,
        icon: String = "folder.fill",
        colorHex: String = "#4F46E5",
        description: String? = nil,
        embeddingProviderId: String = "coreml_sentence_embedding",
        embeddingDim: Int = 384,
        vectorDBKind: VectorDBKind = .persistentJSON,
        autoAdaptDimension: Bool = true,  // Enabled by default for optimal chunking
        syncMode: LibrarySyncMode = .localOnly,
        retrievalConfig: RetrievalConfig? = nil
    ) throws -> KnowledgeContainer {
        let limit = EntitlementStore.currentLibraryLimit()
        let tier = EntitlementStore.currentEffectiveTier()
        guard countedLibraryCount < limit else {
            throw LibraryQuotaError(limit: limit, attemptedCount: countedLibraryCount + 1, tier: tier)
        }

        let effectiveRetrievalConfig = retrievalConfig ?? .default
        let container = KnowledgeContainer(
            name: name,
            icon: icon,
            colorHex: colorHex,
            description: description,
            embeddingProviderId: embeddingProviderId,
            embeddingDim: embeddingDim,
            vectorDBKind: vectorDBKind,
            autoAdaptDimension: autoAdaptDimension,
            retrievalConfig: effectiveRetrievalConfig,
            syncMode: syncMode
        )
        containers.append(container)
        Self.saveContainers(containers)
        if UserDefaults.standard.object(forKey: "enableSpotlightIndexing") as? Bool ?? true {
            SpotlightIndexService.shared.indexContainer(container)
        }
        return container
    }

    // MARK: - The guide library (5.8)

    /// The library the app's own guides go in, which counts toward neither the library limit nor the document
    /// limit, so a free plan's one library and five documents are the person's own (the owner, 2026-11-03). It is a
    /// library on this device only, as each device has its own copy of the guides; its id is kept per device because
    /// a library's id is never reused once deleted (`deletedContainerIds`).
    nonisolated static let guideLibraryIdKey = "guideLibraryId"
    nonisolated static let guideLibraryName = "OpenIntelligence Guide"

    var guideLibraryId: UUID? {
        guard let raw = UserDefaults.standard.string(forKey: Self.guideLibraryIdKey), let id = UUID(uuidString: raw),
            containers.contains(where: { $0.id == id })
        else { return nil }
        return id
    }

    func isGuideLibrary(_ id: UUID?) -> Bool {
        guard let id else { return false }
        return id == guideLibraryId
    }

    /// The libraries the plan's library limit counts: all but the guide library.
    var countedLibraryCount: Int {
        containers.filter { !isGuideLibrary($0.id) }.count
    }

    /// The guide library, made the first time the guides are imported and again if it was deleted.
    func ensureGuideLibrary() -> UUID {
        if let id = guideLibraryId { return id }
        let container = KnowledgeContainer(
            name: Self.guideLibraryName,
            icon: "book.closed.fill",
            colorHex: "#0A84FF",
            description: "How OpenIntelligence works, in its own words. Ask it anything about the app.",
            embeddingProviderId: EmbeddingProviderDefaults.preferredSentenceProviderId,
            syncMode: .localOnly
        )
        containers.append(container)
        Self.saveContainers(containers)
        UserDefaults.standard.set(container.id.uuidString, forKey: Self.guideLibraryIdKey)
        return container.id
    }

    /// Where something the person adds goes when `requested` is the guide library: their first own library.
    func libraryForOwnFiles(requested: UUID?) -> UUID? {
        guard isGuideLibrary(requested) else { return requested }
        return containers.first { !isGuideLibrary($0.id) }?.id
    }

    func updateContainer(_ updated: KnowledgeContainer) {
        guard let idx = containers.firstIndex(where: { $0.id == updated.id }) else { return }
        var updated = updated
        // The guide library stays on this device (5.8): synced, another device would take it for an ordinary
        // library, count it toward the plan, and hold its own copy of the guides beside it.
        if isGuideLibrary(updated.id) { updated.syncMode = .localOnly }
        containers[idx] = updated
        Self.saveContainers(containers)
        if UserDefaults.standard.object(forKey: "enableSpotlightIndexing") as? Bool ?? true {
            SpotlightIndexService.shared.indexContainer(updated)
        }
    }

    /// Whether a library may be deleted: one not in the list always may (5.8), so what it left behind is cleaned up
    /// and its id remembered; a listed one only while the person keeps another own library besides it. The guide
    /// library never may (5.8, 2026-11-18): it is a permanent part of the app for every person, so nothing deletes it,
    /// not the Documents screen, its menu, Library Settings, Siri, Shortcuts or the SDK (all come here through
    /// `deleteContainer` or `LibraryDeletion`). `LibraryDeletion` asks the same, so a library is never emptied and
    /// then kept.
    nonisolated static func mayDelete(listed: Bool, libraries: Int, isGuide: Bool, ownLibraries: Int) -> Bool {
        !listed || (!isGuide && libraries > 1 && ownLibraries > 1)
    }

    func mayDelete(id: UUID) -> Bool {
        Self.mayDelete(
            listed: containers.contains(where: { $0.id == id }), libraries: containers.count,
            isGuide: isGuideLibrary(id), ownLibraries: countedLibraryCount)
    }

    func deleteContainer(id: UUID) {
        // Prevent deleting the last container; ensure at least one remains. The guide library doesn't count (5.8):
        // the person's own last library stays, so what they add always has somewhere to go. A library already gone
        // from the list is remembered as deleted all the same (5.8): through the first 5.8 builds the one-library
        // case returned here without remembering it, so what it left behind was not known to be a deleted library's.
        guard mayDelete(id: id) else { return }
        Self.rememberDeleted(id)
        containers.removeAll { $0.id == id }
        VerificationJournal.record(
            "library.delete", .ok, ["library": VerificationJournal.anon(id), "remaining": "\(containers.count)"])
        if activeContainerId == id, let first = containers.first {
            activeContainerId = first.id
            UserDefaults.standard.set(first.id.uuidString, forKey: "activeContainerId")
        }
        Self.saveContainers(containers)
        Self.forgetLocalFingerprint(for: id)
        Self.forgetSettings(ofDeletedLibrary: id)
        // Always deindex on delete regardless of setting
        SpotlightIndexService.shared.deindexAllDocuments(in: id)
        SpotlightIndexService.shared.deindexContainer(id: id)
        // The analysis and the vocabulary kept on disk for the library hold previews and
        // snippets of its documents.
        LibraryIntelligenceCache.remove(containerId: id)
        // So do the words learned from them, also for a library the SDK deletes, which doesn't go through `LibraryDeletion`.
        Task { await ContainerVocabularyService.shared.clearVocabulary(for: id) }
        // Its conversation memory holds its questions and answers, and stayed on the device through 5.8's first builds.
        if #available(iOS 26.0, *) {
            ConversationMemoryService.shared.removeMemory(for: id)
            TranscriptPersistenceService.shared.deleteTranscript(for: id)
        }
        // So do its saved conversations, which stayed through 5.9.
        EvidenceThreadStore().deleteThreads(ofDeletedLibrary: id)

        // Optionally, clean up per-container files (documents + vectors)
        // Leave files in place for safety unless we add a confirmed destructive action elsewhere.
    }

    // MARK: - Stats update helpers

    func updateStats(
        for containerId: UUID,
        totalDocuments: Int? = nil,
        totalChunks: Int? = nil,
        dbSizeBytes: Int64? = nil,
        lastIndexedAt: Date? = nil
    ) {
        guard let idx = containers.firstIndex(where: { $0.id == containerId }) else { return }
        let current = containers[idx]

        var hasChanges = false
        if let d = totalDocuments, d != current.totalDocuments {
            hasChanges = true
        }
        if let t = totalChunks, t != current.totalChunks {
            hasChanges = true
        }
        if let s = dbSizeBytes, s != current.dbSizeBytes {
            hasChanges = true
        }
        if let li = lastIndexedAt {
            if current.lastIndexedAt == nil {
                hasChanges = true
            } else if let currentLi = current.lastIndexedAt {
                let indexedAtDelta: TimeInterval = li.timeIntervalSince(currentLi)
                if indexedAtDelta.magnitude > 0.001 {
                    hasChanges = true
                }
            }
        }

        guard hasChanges else { return }

        var c = current
        if let d = totalDocuments { c.totalDocuments = d }
        if let t = totalChunks { c.totalChunks = t }
        if let s = dbSizeBytes { c.dbSizeBytes = s }
        if let li = lastIndexedAt { c.lastIndexedAt = li }

        containers[idx] = c
        Self.saveContainers(containers)
    }

    // MARK: - Persistence

    // MARK: - Embedding fingerprints, kept on this device

    /// A library's embedding fingerprint says which pipeline wrote the vectors on this device. It
    /// lives in the library list, which is rewritten by every save and by workspace sync, and it
    /// was lost there: on the owner's iPhone on 2026-10-07 a fingerprint recorded at 16:08:32 was
    /// gone after the list was reloaded at 16:10:02, and the next question flagged a library built
    /// three minutes earlier for a rebuild. This record is the same value kept where neither a
    /// stale list nor a merged one can drop it.
    private static let localFingerprintsKey = "containerEmbeddingFingerprints.v1"

    /// The record's entry for a library: the fingerprint with the provider and dimension it was
    /// recorded under, so it is never restored onto a library whose embedder has since changed.
    nonisolated static func localFingerprintEntry(for container: KnowledgeContainer) -> String? {
        guard let fingerprint = container.embeddingFingerprint, !fingerprint.isEmpty else { return nil }
        return "\(container.embeddingProviderId)|\(container.embeddingDim)|\(fingerprint)"
    }

    /// `containers` with the fingerprints in `record` where the provider and dimension still match. The record wins over
    /// a fingerprint the list carries: every save here updates it, while a list merged from iCloud can hold an older
    /// one, which flagged a library for a rebuild again after each pass (found 2026-12-24).
    nonisolated static func restoringLocalFingerprints(
        in containers: [KnowledgeContainer], record: [String: String]
    ) -> [KnowledgeContainer] {
        containers.map { container in
            guard let entry = record[container.id.uuidString] else { return container }
            let parts = entry.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3, parts[0] == container.embeddingProviderId,
                Int(parts[1]) == container.embeddingDim, !parts[2].isEmpty
            else { return container }
            var restored = container
            restored.embeddingFingerprint = parts[2]
            return restored
        }
    }

    /// `record` with an entry for every library in `containers` that has a fingerprint. Entries of
    /// libraries without one are kept: keeping them is the point.
    nonisolated static func updatingLocalFingerprintRecord(
        _ record: [String: String], with containers: [KnowledgeContainer]
    ) -> [String: String] {
        var updated = record
        for container in containers {
            if let entry = localFingerprintEntry(for: container) {
                updated[container.id.uuidString] = entry
            }
        }
        return updated
    }

    private static func restoringLocalFingerprints(in containers: [KnowledgeContainer]) -> [KnowledgeContainer] {
        let record = UserDefaults.standard.dictionary(forKey: localFingerprintsKey) as? [String: String] ?? [:]
        let restored = restoringLocalFingerprints(in: containers, record: record)
        let count = zip(containers, restored).filter { $0.embeddingFingerprint != $1.embeddingFingerprint }.count
        if count > 0 {
            Log.info(
                "[ContainerService] Restored the embedding fingerprint of \(count) library(ies) from this device's record; "
                    + "the library list on disk held none or another one.",
                category: .initialization)
        }
        return restored
    }

    private static func recordLocalFingerprints(of containers: [KnowledgeContainer]) {
        let record = UserDefaults.standard.dictionary(forKey: localFingerprintsKey) as? [String: String] ?? [:]
        let updated = updatingLocalFingerprintRecord(record, with: containers)
        if updated != record {
            UserDefaults.standard.set(updated, forKey: localFingerprintsKey)
        }
    }

    /// The rest of what this device keeps under a library's id in its defaults: the Atlas's point limit, the stored
    /// vectors' check, a rebuild for a new model that isn't finished, and which model wrote them.
    nonisolated static func forgetSettings(ofDeletedLibrary id: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: "viz.sampleLimit.\(id.uuidString)")
        defaults.removeObject(forKey: "storedVectorModelCheck.\(id.uuidString)")
        defaults.removeObject(forKey: RAGService.olderVectorsKey(id))
        var models = defaults.dictionary(forKey: EmbeddingModelRecord.defaultsKey) as? [String: String] ?? [:]
        if models.removeValue(forKey: id.uuidString) != nil {
            defaults.set(models, forKey: EmbeddingModelRecord.defaultsKey)
        }
    }

    private static func forgetLocalFingerprint(for id: UUID) {
        var record = UserDefaults.standard.dictionary(forKey: localFingerprintsKey) as? [String: String] ?? [:]
        if record.removeValue(forKey: id.uuidString) != nil {
            UserDefaults.standard.set(record, forKey: localFingerprintsKey)
        }
    }

    /// Whether the saved library list holds `id`, read off the main thread (5.8). For a library this list doesn't
    /// hold yet (made on another device or by another engine) before reloading it: a reload reads the list on the
    /// main thread, so it is only worth doing when the library is there. Waits for the writes queued before it, as a
    /// load does.
    nonisolated static func savedListContains(_ id: UUID) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            listWriteQueue.sync {}
            let url = AppSupportPaths.containersListURL()
            guard FileManager.default.fileExists(atPath: url.path),
                let data = try? WorkspaceSyncService.coordinatedReadData(from: url),
                let saved = try? JSONDecoder().decode([SavedLibraryId].self, from: data)
            else { return false }
            return saved.contains { $0.id == id }
        }.value
    }

    /// A saved library's id and nothing else, decoded off the main thread.
    private nonisolated struct SavedLibraryId: Decodable {
        let id: UUID
    }

    /// Where a library named by an import or an action stands on this device (5.8).
    enum LibraryPresence: Equatable, Sendable {
        /// In this list (after reading the saved one again when it held the library).
        case listed
        /// Deleted on this device (`deletedContainerIds`).
        case deletedHere
        /// Neither: a library this device has not received yet, from iCloud or another device. Not called deleted.
        case notHereYet
    }

    /// Where `id` stands: listed; saved by another engine or device since this list was read, in which case this list
    /// is replaced by the saved one; deleted here; or not here yet (5.8). The saved list is read off the main thread
    /// first, and the list in memory is replaced only by a saved list that is not empty and holds the library, so this
    /// path never writes a default library.
    func libraryPresence(_ id: UUID) async -> LibraryPresence {
        if containers.contains(where: { $0.id == id }) { return .listed }
        if Self.deletedContainerIds().contains(id) { return .deletedHere }
        guard await Self.savedListContains(id) else { return .notHereYet }
        let loaded = Self.loadContainers()
        guard !loaded.isEmpty, loaded.contains(where: { $0.id == id }) else { return .notHereYet }
        apply(loaded: loaded)
        UserDefaults.standard.set(activeContainerId.uuidString, forKey: "activeContainerId")
        return containers.contains(where: { $0.id == id }) ? .listed : .notHereYet
    }

    private static func loadContainers() -> [KnowledgeContainer] {
        // Every write queued before this read lands first: the queue is serial, so an empty block
        // on it returns once they have. Without it, a reload right after a delete read the list
        // from before the delete.
        listWriteQueue.sync {}
        let url = AppSupportPaths.containersListURL()
        listCouldNotBeRead = false
        listWasDamaged = false
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            let data = try WorkspaceSyncService.coordinatedReadData(from: url)
            var decoded = try UnreadableList.entries(KnowledgeContainer.self, in: data, of: url)
            // A list with entries of which none can be read is a failed read, not a list of no libraries. A file that is
            // no list at all is damaged, and written over now that a copy is kept: left there, it stopped every save for
            // good (2026-12-24).
            if decoded.isEmpty {
                if (try? JSONSerialization.jsonObject(with: data)) is [Any] {
                    decoded = try JSONDecoder().decode([KnowledgeContainer].self, from: data)
                } else {
                    listWasDamaged = true
                }
            }
            // A library deleted here is left out, and the list is saved without it.
            let deleted = deletedContainerIds()
            let countBefore = decoded.count
            if !deleted.isEmpty { decoded.removeAll { deleted.contains($0.id) } }
            let leftOutDeleted = decoded.count != countBefore
            // Libraries deleted here that a write had put back in the file (5.8 journal): 0 is what the row wants.
            VerificationJournal.record(
                "library.listLoad", ["listed": "\(decoded.count)", "deletedInFile": "\(countBefore - decoded.count)"])

            // MIGRATION: Fix containers with incorrect embedding dimensions or unsupported providers
            // nl_contextual_embedding is not a supported provider - it falls back to CoreML at runtime
            // which causes dimension mismatch rebuilds after document import
            let validDimensions: Set<Int> = [384, 512, 1024]
            var needsSave = leftOutDeleted

            for (idx, container) in decoded.enumerated() {
                var fixed = container
                var didFix = false

                // Fix unsupported provider: nl_contextual_embedding → coreml_sentence_embedding
                if container.embeddingProviderId == "nl_contextual_embedding" {
                    Log.warning("[ContainerService] Migrating container '\(container.name)' from unsupported nl_contextual_embedding to coreml_sentence_embedding", category: .initialization)
                    fixed.embeddingProviderId = "coreml_sentence_embedding"
                    fixed.embeddingDim = 384
                    didFix = true
                }

                // Fix invalid dimensions (only if not already fixed above)
                if !didFix, !validDimensions.contains(container.embeddingDim) {
                    Log.warning("[ContainerService] Migrating container '\(container.name)' from invalid embeddingDim \(container.embeddingDim) to 384", category: .initialization)
                    fixed.embeddingDim = 384
                    didFix = true
                }

                if didFix {
                    decoded[idx] = fixed
                    needsSave = true
                }
            }

            let renamed = withFirstLibraryRenamed(decoded)
            if renamed.map(\.name) != decoded.map(\.name) || renamed.map(\.description) != decoded.map(\.description) {
                Log.info("[ContainerService] Renamed the first library from General to \(firstLibraryName)", category: .initialization)
                decoded = renamed
                needsSave = true
            }

            if needsSave {
                // With this device's fingerprints, which a save writes to their record.
                saveContainers(restoringLocalFingerprints(in: decoded))
                Log.info("[ContainerService] Migration complete - saved corrected containers", category: .initialization)
            }

            return decoded
        } catch {
            Log.error("[ContainerService] Failed to load containers: \(error.localizedDescription)", category: .initialization)
            listCouldNotBeRead = true
            return []
        }
    }

    /// Whether the last read of the saved list failed. While it is set nothing is written over the list.
    private static var listCouldNotBeRead = false
    /// Whether the last read found a file that is no list of libraries. `UnreadableList` has kept a copy of it.
    private static var listWasDamaged = false

    /// The order a person dragged the libraries into on this device (5.7): a library's chip dragged
    /// in a picker on iOS and macOS 27. It is kept apart from the stored list, in this device's
    /// settings, because the list keeps its own order: the workspace repair and sync put it back in
    /// creation order (`WorkspaceSyncService.mergeContainers`), and its first library is the home of
    /// documents stored before libraries existed. So the order stays on this device.
    static let libraryOrderKey = "libraryDisplayOrder"

    /// The libraries in the order they are shown.
    var orderedContainers: [KnowledgeContainer] {
        let stored = (UserDefaults.standard.array(forKey: Self.libraryOrderKey) as? [String] ?? [])
            .compactMap(UUID.init(uuidString:))
        let order = Self.ordered(containers.map(\.id), by: stored)
        let byId = Dictionary(containers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Self.guideFirst(order, guide: guideLibraryId).compactMap { byId[$0] }
    }

    /// The guide library always leads the row, far left, wherever it was made or dragged (the owner, 2026-11-18). Only
    /// the order shown changes; `containers` keeps its stored order, whose first entry is the default library.
    nonisolated static func guideFirst(_ order: [UUID], guide: UUID?) -> [UUID] {
        guard let guide, let index = order.firstIndex(of: guide), index > 0 else { return order }
        var moved = order
        moved.remove(at: index)
        moved.insert(guide, at: 0)
        return moved
    }

    /// Moves libraries before `target`, or to the end, in the order this device shows.
    func move(_ ids: [UUID], before target: UUID?) {
        let current = orderedContainers.map(\.id)
        let order = Self.reordered(current, moving: ids, before: target)
        guard order != current else { return }
        objectWillChange.send()
        UserDefaults.standard.set(order.map(\.uuidString), forKey: Self.libraryOrderKey)
    }

    /// `ids` with those `order` names first, in its order, and the rest after them in theirs: a
    /// library made after the last drag keeps its place at the end.
    nonisolated static func ordered(_ ids: [UUID], by order: [UUID]) -> [UUID] {
        guard !order.isEmpty else { return ids }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let named = ids.filter { rank[$0] != nil }.sorted { rank[$0, default: 0] < rank[$1, default: 0] }
        return named + ids.filter { rank[$0] == nil }
    }

    /// `items` with `moving` taken out, keeping their order, and put back before `target`, or at
    /// the end when `target` is nil or not in `items`. A drop on one of the moved items changes
    /// nothing.
    nonisolated static func reordered(_ items: [UUID], moving: [UUID], before target: UUID?) -> [UUID] {
        let movingSet = Set(moving).intersection(items)
        guard !movingSet.isEmpty else { return items }
        if let target, movingSet.contains(target) { return items }
        let moved = items.filter { movingSet.contains($0) }
        var rest = items.filter { !movingSet.contains($0) }
        if let target, let index = rest.firstIndex(of: target) {
            rest.insert(contentsOf: moved, at: index)
        } else {
            rest.append(contentsOf: moved)
        }
        return rest
    }

    /// Writes of the library list land in the order they were asked for.
    ///
    /// Each save used to start its own detached task. An import saves the list many times in a
    /// few seconds, and nothing ordered those tasks, so an older list could be written after a
    /// newer one. `reloadFromDisk`, which the Documents tab calls before every workspace reload,
    /// then replaced the libraries in memory with that older list.
    nonisolated private static let listWriteQueue = DispatchQueue(
        label: "Gunndamental.OpenIntelligence.container-list-write", qos: .utility)

    /// Libraries deleted on this device (5.7, roadmap row "Deleted library comes back").
    ///
    /// A deleted library could come back two ways. Each window on the Mac, and the SDK engine, holds
    /// its own list, so a window that did not do the delete wrote the library back with its next
    /// save. And a reload right after a delete could read the list from before it, because the
    /// delete's write is queued (`listWriteQueue`), and the next save wrote that back too. Saving
    /// and loading leave out every id here, and a load waits for the writes queued before it. A
    /// library's id is never reused, so an id stays; the newest 500 are kept. Its documents were
    /// already kept deleted (`deleted_documents.json`), so a library that came back came back empty.
    nonisolated private static let deletedIdsKey = "deletedContainerIds"
    private static let deletedIdsLimit = 500

    nonisolated static func deletedContainerIds(defaults: UserDefaults = .standard) -> Set<UUID> {
        Set((defaults.stringArray(forKey: deletedIdsKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    private static func rememberDeleted(_ id: UUID) {
        var ids = (UserDefaults.standard.stringArray(forKey: deletedIdsKey) ?? []).filter { $0 != id.uuidString }
        ids.append(id.uuidString)
        UserDefaults.standard.set(Array(ids.suffix(deletedIdsLimit)), forKey: deletedIdsKey)
    }

    /// `saved`, and after it the libraries only the file has: one a sync pass or another window added since this window
    /// read it. Through 5.9 the save dropped them (found 2026-12-25). One on record as deleted isn't put back.
    nonisolated static func savedList(_ saved: Data, withLibrariesOnlyIn existing: Data?, deleted: Set<UUID>) -> Data {
        guard let existing, let mine = try? JSONDecoder().decode([KnowledgeContainer].self, from: saved),
            let onDisk = try? JSONDecoder().decode([KnowledgeContainer].self, from: existing)
        else { return saved }
        let known = Set(mine.map(\.id)).union(deleted)
        let others = onDisk.filter { !known.contains($0.id) }
        guard !others.isEmpty else { return saved }
        return (try? WorkspaceSyncService.sortedJSON(mine + others)) ?? saved
    }

    private static func saveContainers(_ containers: [KnowledgeContainer]) {
        let url = AppSupportPaths.containersListURL()
        guard !listCouldNotBeRead else {
            Log.error("[ContainerService] The saved libraries could not be read, so they are not written over", category: .initialization)
            return
        }
        let deleted = deletedContainerIds()
        let droppedDeleted = containers.count
        let containers = deleted.isEmpty ? containers : containers.filter { !deleted.contains($0.id) }
        if droppedDeleted != containers.count {
            // A write that would have put a deleted library back (5.8 journal).
            VerificationJournal.record(
                "library.listSave", ["saved": "\(containers.count)", "droppedDeleted": "\(droppedDeleted - containers.count)"])
        }
        recordLocalFingerprints(of: containers)
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(containers)
            listWriteQueue.async {
                do {
                    let list = url.deletingLastPathComponent()
                        .appendingPathComponent(WorkspaceSyncService.deletedLibrariesFileName)
                    let deletedElsewhere = (try? Data(contentsOf: list))
                        .flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
                    let gone = deleted.union(deletedElsewhere.compactMap(UUID.init(uuidString:)))
                    try WorkspaceSyncService.coordinatedMergeData(at: url) { existing in
                        savedList(data, withLibrariesOnlyIn: existing, deleted: gone)
                    }
                } catch {
                    Log.error("[ContainerService] Failed to write containers: \(error.localizedDescription)", category: .initialization)
                }
            }
        } catch {
            Log.error("[ContainerService] Failed to encode containers: \(error.localizedDescription)", category: .initialization)
        }
    }

    // MARK: - Quick Accessors

    /// Get document count for a specific container
    /// How many documents a library holds, as the app shows it: the documents it lists (5.8), or the library's saved
    /// total before the list has loaded.
    ///
    /// Through 5.7 it was the saved total, and that can be higher than the library holds: iCloud's merge of a
    /// library's record keeps the larger of each device's total (`WorkspaceSyncService.mergeContainer`), and the
    /// app recounts only when its document list changes, so a total raised by a merge stayed. On the owner's iPhone
    /// on 2026-11-03 General read 4 and held 3. Saving the recount doesn't hold either, since the next merge keeps
    /// the larger again, so what is shown is counted from the documents.
    func documentCount(for containerId: UUID) -> Int {
        if let listed = listedDocumentCounts { return listed[containerId, default: 0] }
        return containers.first(where: { $0.id == containerId })?.totalDocuments ?? 0
    }

    /// Each library's listed documents, set by the engine whenever its list changes. Nil until it has loaded.
    @Published private(set) var listedDocumentCounts: [UUID: Int]?

    func setListedDocumentCounts(_ counts: [UUID: Int]) {
        guard counts != listedDocumentCounts else { return }
        listedDocumentCounts = counts
    }

    /// Counts by library, a document with no library counting toward the first one, as the Documents screen lists it.
    nonisolated static func documentCounts(of libraryIds: [UUID?], defaultLibrary: UUID?) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for id in libraryIds {
            guard let library = id ?? defaultLibrary else { continue }
            counts[library, default: 0] += 1
        }
        return counts
    }

    /// Get chunk count for a specific container
    func chunkCount(for containerId: UUID) -> Int {
        containers.first(where: { $0.id == containerId })?.totalChunks ?? 0
    }

    /// The first own library's name (5.8, 2026-11-18): "Library 1", so it reads as the first of the person's numbered
    /// libraries (the owner: "General" beside "Library 2" looked odd, now that the guides have their own library).
    nonisolated static let firstLibraryName = "Library 1"

    /// The default library's description before and after the rename (5.8). The old one marks the library the app made
    /// as "General"; the rename changes it, so the rename happens once, travels with the library through iCloud, and a
    /// library the person names "General" later keeps that name.
    nonisolated static let oldDefaultDescription = "Default library"
    nonisolated static let firstLibraryDescription = "Your first library"

    /// The app's own default library, still named "General", renamed "Library 1" (5.8), unless a library is already
    /// called that. Applied where the list is read (`loadContainers`) and where two devices' lists are merged
    /// (`WorkspaceSyncService.mergeContainers`), so both copies carry the same name and a sync pass has nothing to undo.
    nonisolated static func withFirstLibraryRenamed(_ libraries: [KnowledgeContainer]) -> [KnowledgeContainer] {
        let taken = libraries.contains {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == firstLibraryName.lowercased()
        }
        guard !taken else { return libraries }
        var renamed = libraries
        if let index = renamed.firstIndex(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == "General" && $0.description == oldDefaultDescription
        }) {
            renamed[index].name = firstLibraryName
            renamed[index].description = firstLibraryDescription
        }
        return renamed
    }

    private static func defaultContainer() -> KnowledgeContainer {
        let defaultProviderId = EmbeddingProviderDefaults.preferredSentenceProviderId

        return KnowledgeContainer(
            name: firstLibraryName,
            icon: "folder.fill",
            colorHex: "#4F46E5",
            description: firstLibraryDescription,
            embeddingProviderId: defaultProviderId,
            embeddingDim: 384,
            vectorDBKind: .persistentJSON,
            autoAdaptDimension: true,  // Enabled by default for optimal chunking
            retrievalConfig: .default
        )
    }
}
