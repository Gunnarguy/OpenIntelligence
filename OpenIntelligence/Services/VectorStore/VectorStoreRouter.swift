//  VectorStoreRouter.swift
//  OpenIntelligence
//
//  Provides per-container VectorDatabase instances, routing to the correct
//  backend (persistent JSON by default; Vectura when available) and honoring
//  container-specific embedding dimensions.
//
//  MainActor-isolated for safe UI state coordination and VectorDatabase creation.
//
//  Container isolation is preserved at this layer: each library gets its own
//  dimension-aware vector store, cache entry, and persistence path.
//
//  See also: https://developer.apple.com/documentation/accelerate/simd
//            https://developer.apple.com/documentation/accelerate/bnns
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif
import Accelerate

/// Routes vector database access per container with type and dimension awareness.
/// MainActor-isolated since VectorDatabase implementations are also MainActor.
@MainActor
final class VectorStoreRouter {
    private var stores: [UUID: VectorDatabase] = [:]

    /// Every persistent store this router has created, held weakly, by library (5.8). A store dropped from `stores`
    /// (memory-pressure eviction, `invalidate`) stays alive while an import or a self-healing rebuild still holds it,
    /// and still saves. Creating a second store for the same library then left two stores replacing one file: each
    /// save renames its file into place and maps the path again, so a store could map the other's file with offsets
    /// computed for its own. That is "a passage's place in the metadata file is out of range", then the Mac crash of
    /// 2026-11-03 (roadmap row `40e49a74d54f81099f05c28eb6c091f1`). A live store of the same dimension is used again.
    private final class WeakStore {
        weak var store: BNNSVectorDatabase?
        init(_ store: BNNSVectorDatabase) { self.store = store }
    }
    private var liveStores: [UUID: WeakStore] = [:]
    /// The library whose store `persistentStore(for:)` last handed back alive rather than made, for `db(for:)`.
    private var reusedStoreFor: UUID?

    /// The library's persistent store: the one still alive from before when its dimension matches, else a new one.
    private func persistentStore(for container: KnowledgeContainer) -> BNNSVectorDatabase {
        if let alive = liveStores[container.id]?.store, alive.dimension == container.embeddingDim {
            Log.info(
                "[VectorStoreRouter] Reusing the live store for container \(container.id) instead of opening a second one on its files",
                category: .vectorDB)
            reusedStoreFor = container.id
            return alive
        }
        let url = AppSupportPaths.vectorsFileURL(containerId: container.id)
        let store = BNNSVectorDatabase(dimension: container.embeddingDim, storageURL: url)
        liveStores[container.id] = WeakStore(store)
        return store
    }
    private var memoryWarningObserver: NSObjectProtocol?

    /// Track which container is currently active to preserve it during memory pressure
    var activeContainerId: UUID?

    init() {
        setupMemoryWarningObserver()
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Listens for memory warnings and evicts non-active container caches
    private func setupMemoryWarningObserver() {
        #if canImport(UIKit)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let strongSelf = self else { return }
            // Dispatch directly on MainActor since we're already on .main queue
            MainActor.assumeIsolated {
                strongSelf.handleMemoryPressure()
            }
        }
        #endif
    }

    /// Evict non-active container stores to free memory
    /// Persistent stores will be reloaded on next access
    private func handleMemoryPressure() {
        let evictableIds = stores.keys.filter { $0 != activeContainerId }
        if evictableIds.isEmpty { return }

        // Persist BEFORE evicting, and only evict what disk now holds.
        //
        // This used to remove stores from the cache unconditionally. A store whose writes were
        // still buffered (`storeBatch` defers persistence) lost those chunks with nothing ever
        // reaching disk — while document metadata, saved eagerly elsewhere, survived. That is the
        // exact "documents present, 0 chunks" phantom this app has produced repeatedly, and
        // on-device generation is precisely when memory warnings fire, so a fresh import queried
        // under Deep Think was the likeliest store to die. Observed end to end on 2026-08-20:
        // 197 searchable chunks answering queries, then `no vector store yet` after relaunch.
        //
        // `persist()` no-ops on clean stores, so the extra cost lands only on dirty ones — the
        // ones that must not be dropped. On a persist failure the store stays cached: keeping
        // memory over losing data is the whole point of this cache existing.
        Log.warning("[VectorStoreRouter] Memory pressure - persisting then evicting \(evictableIds.count) inactive container stores", category: .vectorDB)
        for id in evictableIds {
            guard let store = stores[id] else { continue }
            Task { @MainActor [weak self] in
                do {
                    try await store.persist()
                    self?.stores.removeValue(forKey: id)
                } catch {
                    Log.error(
                        "[VectorStoreRouter] Refusing to evict container \(id): persist failed (\(error.localizedDescription)). Keeping it in memory rather than losing buffered chunks.",
                        category: .vectorDB
                    )
                }
            }
        }
    }

    /// Persist every cached store that has pending data. `persist()` no-ops on clean stores.
    ///
    /// Called when the app leaves the foreground: buffered chunks must not depend on the process
    /// surviving until the next explicit persist. See `handleMemoryPressure` for the data-loss
    /// history behind this.
    func persistAll() async {
        for (id, store) in stores {
            do { try await store.persist() } catch {
                Log.error(
                    "[VectorStoreRouter] Terminal persist failed for container \(id): \(error.localizedDescription)",
                    category: .vectorDB
                )
            }
        }
    }

    /// Has every cached store let go of the passages it has decoded. Nothing is lost: they are
    /// in each store's file and are read back when next asked for. Called when the app leaves
    /// the foreground, after `persistAll`.
    func releaseDecodedPassages() async {
        for store in stores.values {
            await (store as? BNNSVectorDatabase)?.releaseDecodedPassages(because: "the app left the foreground")
        }
    }

    /// Get or create a VectorDatabase for the specified container.
    /// Routes based on container's vectorDBKind and dimension.
    /// If an existing cached store has mismatched dimensions/type, it will be invalidated and recreated.
    func db(for container: KnowledgeContainer) -> VectorDatabase {
        if let existing = stores[container.id] {
            // Validate cached store still matches container config
            let existingDim = existing.dimension
            let existingKind = describeKind(existing)
            let expectedKind = container.vectorDBKind.rawValue

            if existingDim == container.embeddingDim, existingKind == expectedKind {
                return existing
            }

            // Config mismatch - invalidate and recreate. Persist the outgoing store first: a
            // dimension or kind change arriving while writes are still buffered (SelfTuning can
            // adjust configuration right after an import) otherwise drops those chunks silently —
            // the same loss class as the eviction path above. The persist task holds its own
            // strong reference, so the data survives the cache removal below; the recreated
            // store's lazy load can in principle race the persist, which is loud in the log and
            // strictly better than the guaranteed loss this replaces.
            let outgoing = existing
            Task { @MainActor in
                do { try await outgoing.persist() } catch {
                    Log.error(
                        "[VectorStoreRouter] Persist of outgoing mismatched store \(container.id) failed: \(error.localizedDescription)",
                        category: .vectorDB
                    )
                }
            }
            Log.warning("[VectorStoreRouter] Cached store mismatch for container \(container.id): dim \(existingDim)->\(container.embeddingDim), kind \(existingKind)->\(expectedKind). Recreating.", category: .vectorDB)
            stores.removeValue(forKey: container.id)
        }

        let created: VectorDatabase

        switch container.vectorDBKind {
        case .persistentJSON:
            // Default: per-container JSON file (persistent), accelerated via BNNS
            created = persistentStore(for: container)

        case .inMemory:
            // Volatile in-memory database (per app session), accelerated via BNNS
            created = BNNSVectorDatabase(dimension: container.embeddingDim)

        case .vecturaHNSW:
            #if canImport(VecturaKit)
            // One Vectura index per container (dimension-aware)
            created = VecturaVectorDatabase(dimension: container.embeddingDim)
            #else
            // Fallback to persistent BNNS when VecturaKit is unavailable
            created = persistentStore(for: container)
            #endif
        }

        stores[container.id] = created
        // A store used again did not read its files now (refuting review, 2026-11-10): while it was out of the cache,
        // `clearAll` did not see it, so a file changed meanwhile (by sync) is read back here, as `clearAll` would.
        if reusedStoreFor == container.id {
            reusedStoreFor = nil
            let signature = Self.diskSignature(for: container.id)
            if lastSeenDiskSignature[container.id] != signature {
                lastSeenDiskSignature[container.id] = signature
                Task { try? await created.reload() }
            }
            return created
        }
        // A store reads its files when it is created, so what is on disk now is what it holds.
        // Without this the first `clearAll()` after launch found no recorded signature for the
        // store and read it again: a second full decode on every launch, 3 s for a library of
        // 144,247 passages.
        lastSeenDiskSignature[container.id] = Self.diskSignature(for: container.id)
        return created
    }

    /// Describe the kind of a VectorDatabase for comparison
    private func describeKind(_ db: VectorDatabase) -> String {
        if let bnns = db as? BNNSVectorDatabase {
            return bnns.persistenceKind.rawValue
        } else if db is InMemoryVectorDatabase {
            return VectorDBKind.inMemory.rawValue
        }
        #if canImport(VecturaKit)
            if db is VecturaVectorDatabase {
                return VectorDBKind.vecturaHNSW.rawValue
            }
        #endif
        return "unknown"
    }

    /// Remove a cached store for a container (e.g., when deleted).
    func invalidate(containerId: UUID) {
        stores.removeValue(forKey: containerId)
    }

    /// Invalidate cache AND delete persisted vector data for a container.
    /// Call this when embedding dimension or provider changes to ensure a fresh start.
    func invalidateAndClearStorage(containerId: UUID) {
        // Remove from cache. Its files are deleted below, so a store still alive must not be used again.
        stores.removeValue(forKey: containerId)
        liveStores.removeValue(forKey: containerId)
        // Drop the remembered signature too. Keeping it would let a later re-add be compared
        // against the pre-deletion state and skip a reload it genuinely needs.
        lastSeenDiskSignature.removeValue(forKey: containerId)

        // Delete all persisted vector database files (binary + legacy JSON)
        let legacyURL = AppSupportPaths.vectorsFileURL(containerId: containerId)
        let allFiles = BNNSVectorDatabase.binaryFileURLs(from: legacyURL)
        for fileURL in allFiles {
            do {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                    Log.info("[VectorStoreRouter] Deleted vector file: \(fileURL.lastPathComponent)", category: .vectorDB)
                }
            } catch {
                Log.error("[VectorStoreRouter] Failed to delete \(fileURL.lastPathComponent): \(error.localizedDescription)", category: .vectorDB)
            }
        }
    }

    /// Invalidate the cache and move a library's vector files out of the way, for an embedder with another vector size.
    /// The files hold every passage's text, so they stay until the library's documents are whole again
    /// (`RAGService.removeOwedPassages`). Through 5.9 they were deleted (2026-12-25).
    /// - Returns: false when there were none, or they could not be moved.
    func invalidateAndSetFilesAside(containerId: UUID) -> Bool {
        // As in `invalidateAndClearStorage`.
        stores.removeValue(forKey: containerId)
        liveStores.removeValue(forKey: containerId)
        lastSeenDiskSignature.removeValue(forKey: containerId)
        return ((try? BNNSVectorDatabase.moveAside(filesAt: AppSupportPaths.vectorsFileURL(containerId: containerId))) ?? 0) > 0
    }

    /// Whether files a Rebuild couldn't read, or of another vector size, are still kept beside a library's store.
    nonisolated static func hasFilesSetAside(for containerId: UUID) -> Bool {
        setAsideFiles(of: containerId).contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated static func removeFilesSetAside(for containerId: UUID) {
        for file in setAsideFiles(of: containerId) { try? FileManager.default.removeItem(at: file) }
    }

    nonisolated private static func setAsideFiles(of containerId: UUID) -> [URL] {
        BNNSVectorDatabase.setAsideFileURLs(from: AppSupportPaths.vectorsFileURL(containerId: containerId))
    }

    /// On-disk signature of a store's backing files, used to skip reloads that would be no-ops. A store's own save
    /// changes it too, and the store then has nothing to read (`BNNSVectorDatabase.reload`).
    private var lastSeenDiskSignature: [UUID: [String: String]] = [:]

    /// The files a library's store was last read from, for a caller that has to know whether it changed since.
    func filesLastRead(for containerId: UUID) -> [String: String]? { lastSeenDiskSignature[containerId] }

    /// Number of consecutive `clearAll()` calls that found nothing changed. Logged when it becomes
    /// large, because a silent no-op repeated hundreds of times is indistinguishable from a working
    /// cache until someone reads a trace.
    private var consecutiveNoOpSweeps: Int = 0

    /// Current on-disk signature for a container's vector files, or `nil` if none exist yet.
    nonisolated static func diskSignature(for containerId: UUID) -> [String: String] {
        BNNSVectorDatabase.signature(ofFilesAt: AppSupportPaths.vectorsFileURL(containerId: containerId))
    }

    /// Refresh cached stores from disk.
    ///
    /// **Reloads only the stores whose files actually changed.** The instances themselves are never
    /// evicted: `BNNSVectorDatabase` is memory-mapped, and dropping one while a caller still holds a
    /// reference would allow two live instances mapping the same file. That invariant is why this
    /// method reloads in place rather than clearing the dictionary, and it must be preserved.
    ///
    /// The check exists because this is called from `reloadWorkspaceData()`, which on 2026-08-29 was
    /// observed firing every 1.68 seconds indefinitely while the app sat idle — a workspace timer
    /// meeting a container whose orphaned state never resolves. Each call reloaded *every* cached
    /// store unconditionally, producing 2,848 vector loads in 164 idle seconds with the same store
    /// re-read 288 times. Comparing the on-disk signature first makes the idle case free while a
    /// genuine sync-driven change still reloads immediately.
    ///
    /// This bounds the damage; it does not fix the cause. The 1.68s trigger lives in
    /// `WorkspaceSyncService`.
    func clearAll() {
        clearAll(signatures: nil)
    }

    /// The libraries whose stores are open, for a caller that reads their files' signatures off the main
    /// thread and hands them to `clearAll(signatures:)` (5.8).
    var openContainerIds: [UUID] { Array(stores.keys) }

    /// `clearAll()` with the files' signatures already read. A store with none given opened after the read,
    /// and is skipped: it recorded its signature when it opened. The
    /// reads are a file-attribute call per file, and on the owner's iPhone on 2026-11-04 the sweep took
    /// 1,211 ms on the main thread while iCloud and the model were busy.
    func clearAll(signatures precomputed: [UUID: [String: String]]?) {
        var reloaded = 0
        for (containerId, db) in stores {
            let signature: [String: String]
            if let precomputed {
                // A store opened after the read recorded its signature when it opened.
                guard let read = precomputed[containerId] else { continue }
                signature = read
            } else {
                signature = Self.diskSignature(for: containerId)
            }
            guard lastSeenDiskSignature[containerId] != signature else { continue }
            lastSeenDiskSignature[containerId] = signature
            reloaded += 1
            Task {
                try? await db.reload()
            }
        }

        if reloaded == 0 {
            consecutiveNoOpSweeps += 1
            // Powers of two, so a runaway caller is visible in the log without the log becoming the
            // new source of churn.
            if consecutiveNoOpSweeps > 8, consecutiveNoOpSweeps & (consecutiveNoOpSweeps - 1) == 0 {
                Log.info(
                    "[VectorStoreRouter] \(consecutiveNoOpSweeps) consecutive refreshes found no on-disk change across \(stores.count) store(s); something is calling clearAll() repeatedly",
                    category: .vectorDB
                )
            }
        } else {
            if consecutiveNoOpSweeps > 0 {
                Log.debug("[VectorStoreRouter] Refreshed \(reloaded)/\(stores.count) store(s) after \(consecutiveNoOpSweeps) no-op sweep(s)", category: .vectorDB)
            }
            consecutiveNoOpSweeps = 0
        }
    }

    /// Check if a store is already cached for a container.
    func hasStore(for containerId: UUID) -> Bool {
        return stores[containerId] != nil
    }

    /// Get statistics across all active stores.
    func aggregateStatistics() async -> [UUID: VectorDatabaseStats] {
        let snapshot = stores

        var results: [UUID: VectorDatabaseStats] = [:]
        for (id, db) in snapshot {
            results[id] = await db.statistics()
        }
        return results
    }
}
