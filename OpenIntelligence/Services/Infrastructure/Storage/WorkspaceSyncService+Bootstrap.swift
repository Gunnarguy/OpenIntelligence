//
//  WorkspaceSyncService+Bootstrap.swift
//  OpenIntelligence
//
//  Part of WorkspaceSyncService, moved from WorkspaceSyncService.swift on 2026-11-05 (5.8 split); only access keywords changed.
//
import Combine
import CryptoKit
@preconcurrency import Foundation
import os

extension WorkspaceSyncService {
    @discardableResult
    func reconfigureIfNeeded() async -> Bool {
        await reconfigureIfNeeded(bootstrapBehavior: .promptUser)
    }

    @discardableResult
    func reconfigureForExplicitICloudOptIn() async -> Bool {
        await reconfigureIfNeeded(bootstrapBehavior: .autoMergeLibraries)
    }

    @discardableResult
    func reconfigureIfNeeded(bootstrapBehavior: BootstrapBehavior) async -> Bool {
        if isReconfigureInProgress {
            needsReconfigurePass = true
            return false
        }

        Self.isSyncWriteInProgress = true
        isReconfigureInProgress = true
        defer {
            isReconfigureInProgress = false
            Self.isSyncWriteInProgress = false
        }

        var anyWorkspaceChange = false

        repeat {
            needsReconfigurePass = false
            let didChange = await performReconfigureIfNeeded(bootstrapBehavior: bootstrapBehavior)
            anyWorkspaceChange = anyWorkspaceChange || didChange
        } while needsReconfigurePass

        return anyWorkspaceChange
    }

    @discardableResult
    private func performReconfigureIfNeeded(bootstrapBehavior: BootstrapBehavior) async -> Bool {
        let localRoot = localWorkspaceRoot

        var localInventory: WorkspaceInventory
        do {
            localInventory = try await workspaceInventory(at: localRoot)
        } catch {
            lastErrorMessage = error.localizedDescription
            return activateLocalWorkspace(reason: "Could not load local libraries for iCloud sync.")
        }

        Self.updateSyncedLibraryIds(
            syncedNow: Set(localInventory.containers.filter { $0.syncMode == .iCloudShared }.map(\.id.uuidString)),
            in: defaults)
        let listReadInFull = !localInventory.containers.isEmpty
            && !UnreadableList.isKept(localRoot.appendingPathComponent("containers.json"))
        if listReadInFull { refreshNotices(with: localInventory.containers) }
        // Here and not in a pass, which doesn't run while nothing syncs. Not while a benchmark holds the folders.
        if !OpenIntelligenceRuntimePaths.areOverridesPinned, foldersForTesting == nil {
            await Self.removeLeftovers(
                localRoot: localRoot, snapshots: Self.recoverySnapshotsFolder,
                deletedHere: ContainerService.deletedContainerIds(defaults: defaults),
                listed: listReadInFull ? Set(localInventory.containers.map(\.id)) : nil)
        }

        // Entitlement Demotion Check: iCloud sync requires at least Pro status.
        let effectiveTier = EntitlementStore.currentEffectiveTier(defaults: self.defaults)
        guard effectiveTier.isAtLeast(.pro) else {
            let hasSyncedLibraries = localInventory.containers.contains(where: { $0.syncMode == .iCloudShared })
            if hasSyncedLibraries || isUsingSharedWorkspace {
                let end = Self.planEnd(defaults: defaults)
                // One empty answer from the App Store can be a bad moment and not the end of a plan. Sync waits, and the
                // libraries keep their setting until a later launch gets the same answer, or a purchase says it ended.
                guard end != .unconfirmed || !hasSyncedLibraries else {
                    clearPendingBootstrapState()
                    lastErrorMessage = nil
                    return activateLocalWorkspace(
                        reason: "The App Store shows no plan on this device right now, so iCloud Sync is waiting.")
                }
                // One that can't be saved is tried again at the next pass; the app goes on with this device's libraries.
                let libraries = localInventory.containers
                let paused = try? await Self.offTheMainActor {
                    try self.pauseSyncedLibraries(libraries, localRoot: localRoot)
                }
                if let paused, !paused.isEmpty {
                    noteSync(end == .ended ? .paused : .pausedNoPlanShown, Self.named(paused))
                    // The list on screen is read again, which a plan that ended while the app was open didn't do.
                    observedWorkspaceChangeCount += 1
                }

                defaults.removeObject(forKey: Self.hasBootstrappedSharedWorkspaceDefaultsKey)
                defaults.removeObject(forKey: Self.syncedLibraryIdsDefaultsKey)
                clearPendingBootstrapState()
                unsupportedSyncContainerNames = []
                lastErrorMessage = nil

                return activateLocalWorkspace(reason: "iCloud Sync is part of Pro and Lifetime.")
            }

            clearPendingBootstrapState()
            unsupportedSyncContainerNames = []
            return activateLocalWorkspace(reason: "All libraries are local only.")
        }

        // The plan is back: what it paused syncs again. Said once a pass has done it.
        let librariesHere = localInventory.containers
        let resumed = try? await Self.offTheMainActor {
            try self.resumePausedLibraries(librariesHere, localRoot: localRoot)
        }
        if let resumed, !resumed.isEmpty {
            withdrawPausedNotices(of: Set(resumed.map(\.id)))
            observedWorkspaceChangeCount += 1
            localInventory = (try? await workspaceInventory(at: localRoot)) ?? localInventory
        }

        let localSyncedInventory = syncedInventory(from: localInventory)

        guard !localSyncedInventory.containers.isEmpty else {
            lastErrorMessage = nil
            clearPendingBootstrapState()
            unsupportedSyncContainerNames = []
            defaults.removeObject(forKey: Self.hasBootstrappedSharedWorkspaceDefaultsKey)
            lookForICloudLibraries()
            return activateLocalWorkspace(reason: "All libraries are local only.")
        }
        // A device that syncs gets the rest in its passes.
        if !librariesFoundInICloud.isEmpty { librariesFoundInICloud = [] }
        // One that synced before the plan ended isn't asked how to connect a second time.
        let paused = savedIds(Self.pausedLibraryIdsDefaultsKey)
        let isReturning = localSyncedInventory.containers.contains { paused.contains($0.id.uuidString) }

        recordSyncAttempt()
        statusMessage = "Preparing iCloud libraries..."
        lastErrorMessage = nil

        let sharedRoot: URL
        switch await iCloudFolder() {
        case .noAccount:
            lastErrorMessage = "iCloud Sync is unavailable for the current Apple account."
            return activateLocalWorkspace(reason: "iCloud Sync is unavailable on this device.")
        case .noAnswer:
            lastErrorMessage = "The iCloud ubiquity container could not be resolved."
            return activateLocalWorkspace(reason: "Unable to reach the iCloud workspace right now.")
        case .found(let url): sharedRoot = url
        }

        do {
            let unsupportedHere = unsupportedSyncContainerNames(
                localInventory: localSyncedInventory, sharedInventory: WorkspaceInventory(containers: [], documents: []))
            guard unsupportedHere.isEmpty else {
                unsupportedSyncContainerNames = unsupportedHere
                clearPendingBootstrapState()
                lastErrorMessage = syncCompatibilityMessage
                return activateLocalWorkspace(reason: "iCloud library sync needs Standard Vector Store libraries.")
            }
            let sharedInventory = try await readICloudsLists(in: sharedRoot, localInventory: localInventory)
            // What this device can take. The card named libraries a pass then left in iCloud (found 2026-12-24).
            let offered = try await librariesToTake(from: sharedInventory, localInventory: localInventory, sharedRoot: sharedRoot)

            if let bootstrapPlan = pendingBootstrapPlan(
                localRoot: localRoot,
                sharedRoot: sharedRoot,
                localInventory: localSyncedInventory,
                sharedInventory: offered
            ) {
                let knowsICloud = isReturning || isUsingSharedWorkspace
                    || defaults.bool(forKey: Self.hasBootstrappedSharedWorkspaceDefaultsKey)
                if bootstrapBehavior == .promptUser, !knowsICloud {
                    pendingBootstrapPlan = bootstrapPlan
                    pendingBootstrapConflict = makePendingBootstrapConflict(from: bootstrapPlan)
                    lastErrorMessage = nil
                    return activateLocalWorkspace(reason: "Choose how to connect this device's iCloud libraries. Local Only libraries stay local.")
                }
            }

            clearPendingBootstrapState()
            try await synchronizeConfiguredLibraries(
                localRoot: localRoot,
                sharedRoot: sharedRoot,
                localInventory: localInventory,
                sharedInventory: sharedInventory,
                strategy: .mergeLibraries
            )
            recordResolvedBootstrap(for: localSyncedInventory, sharedInventory: offered)
            passFinished()
            return activateSharedWorkspace(root: sharedRoot, reason: "Syncing selected iCloud libraries through iCloud Sync.")
        } catch {
            passFailed(error)
            return activateLocalWorkspace(reason: "iCloud sync didn't finish. It will try again.")
        }
    }

    // MARK: - Around a pass

    enum ICloudFolder {
        case noAccount
        case noAnswer
        case found(URL)
    }

    func iCloudFolder() async -> ICloudFolder {
        if let foldersForTesting { return .found(foldersForTesting.shared) }
        guard fileManager.ubiquityIdentityToken != nil else { return .noAccount }
        guard let container = await Self.resolveUbiquityContainerURL() else { return .noAnswer }
        return .found(sharedWorkspaceRootURL(for: container))
    }

    /// iCloud's lists, once they are all on this device and their other versions are merged. Read any earlier, a list
    /// that was late counted as an empty one.
    private func readICloudsLists(in sharedRoot: URL, localInventory: WorkspaceInventory) async throws -> WorkspaceInventory {
        do {
            try await bringICloudsLists(to: sharedRoot, here: Set(localInventory.containers.map(\.id)))
            return try await workspaceInventory(at: sharedRoot)
        } catch is DecodingError {
            throw WorkspaceSyncError.listUnreadable
        }
    }

    func bringICloudsLists(to sharedRoot: URL, here: Set<UUID>) async throws {
        try ensureDirectory(sharedRoot)
        await prepareWorkspaceDownloads(root: sharedRoot)
        // Before the folder is read (5.8): see `waitUntilSyncFilesAreFree`.
        await Self.waitUntilSyncFilesAreFree(in: [sharedRoot])
        try await resolveSharedMetadataConflictsIfNeeded(in: sharedRoot)
        try await requireICloudsLists(in: sharedRoot, here: here)
    }

    /// The libraries of iCloud's that a pass keeps on this device, by the rules `synchronizeConfiguredLibraries` goes by.
    /// Off the main actor: it waits for a list another writer holds, in each pass.
    @concurrent nonisolated func librariesToTake(
        from sharedInventory: WorkspaceInventory, localInventory: WorkspaceInventory, sharedRoot: URL
    ) async throws -> WorkspaceInventory {
        let deletedThere = Set(try deletedLibraries(in: sharedRoot).compactMap(UUID.init(uuidString:)))
        let movedOff = try await librariesMovedOffICloud(in: sharedRoot)
        let here = Dictionary(localInventory.containers.map { ($0.id, $0.syncMode) }, uniquingKeysWith: { first, _ in first })
        let leftOut = deletedThere.union(ContainerService.deletedContainerIds(defaults: defaults))
        let takeable = sortedContainers(sharedInventory.containers).filter { library in
            guard !leftOut.contains(library.id) else { return false }
            if let mode = here[library.id] { return mode == .iCloudShared }
            return !movedOff.contains(library.id) && library.vectorDBKind == .persistentJSON
        }
        let staying = localInventory.containers.filter { $0.syncMode == .localOnly || !deletedThere.contains($0.id) }
        let limit = await libraryLimit()
        let room = max(0, limit - countedLibraryCount(of: staying))
        let tooMany = Set(takeable.filter { here[$0.id] == nil }.dropFirst(room).map(\.id))
        let taken = takeable.filter { !tooMany.contains($0.id) }
        let ids = Set(taken.map(\.id))
        let first = sortedContainers(sharedInventory.containers.filter { !deletedThere.contains($0.id) }).first?.id
        return WorkspaceInventory(
            containers: taken,
            documents: sharedInventory.documents.filter { document in
                resolvedContainerID(for: document, defaultContainerId: first).map(ids.contains) ?? false
            })
    }

    /// On the main actor, where the engine framework's own `EntitlementStore` keeps it (`EngineSDKCompatibility`).
    private func libraryLimit() -> Int { EntitlementStore.currentLibraryLimit(defaults: defaults) }

    /// A pass got to its end: what a person reads of it, and another try when a search index had to wait.
    private func passFinished() {
        let (waiting, unsupported) = passFindings.withLock { ($0.indexesWaiting, $0.unsupportedInICloud) }
        lastErrorMessage = Self.waitingIndexMessage(waiting)
        unsupportedSyncContainerNames = unsupported
        notePassFindings()
        noteReturnedLibraries()
        if waiting.isEmpty { syncFinished() } else { retrySyncLater() }
    }

    /// A pass that stopped can have changed this device's lists before it did, so what it found is said all the same.
    private func passFailed(_ error: Error) {
        lastErrorMessage = error.localizedDescription
        notePassFindings()
        if !(error is LibraryQuotaError) { retrySyncLater() }
    }

    /// Which libraries this device was syncing, brought up to date before a pass: one set to Local Only since the last
    /// pass is taken out. 5.9 kept no such list, so on a device that synced with it the list starts as what syncs now;
    /// without that, a library another device had deleted stayed here as Local Only after the update (2026-12-24).
    nonisolated static func updateSyncedLibraryIds(syncedNow: Set<String>, in defaults: UserDefaults) {
        if let before = defaults.stringArray(forKey: syncedLibraryIdsDefaultsKey) {
            let still = before.filter(syncedNow.contains)
            if still.count != before.count { defaults.set(still, forKey: syncedLibraryIdsDefaultsKey) }
        } else if defaults.bool(forKey: hasBootstrappedSharedWorkspaceDefaultsKey) {
            defaults.set(syncedNow.sorted(), forKey: syncedLibraryIdsDefaultsKey)
        }
    }

    nonisolated static func keptLocalMessage(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let list = names.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", ")
        return names.count == 1
            ? "\(list) was deleted from iCloud on another device, so it stays on this device as Local Only."
            : "\(list) were deleted from iCloud on another device, so they stay on this device as Local Only."
    }

    @discardableResult
    func resolvePendingBootstrap(using choice: BootstrapChoice) async -> Bool {
        guard isSyncEnabled else { return false }
        guard EntitlementStore.currentEffectiveTier(defaults: self.defaults).isAtLeast(.pro) else { return false }
        // With no pass beside it: two at once wrote the same lists in turn.
        return await withoutSyncPasses { await resolvePendingBootstrapNow(using: choice) }
    }

    private func resolvePendingBootstrapNow(using choice: BootstrapChoice) async -> Bool {
        // Nothing to answer, or a pass that was running has answered it. The next one starts right after this.
        guard let pendingBootstrapPlan else { return await reconfigureIfNeeded() }

        do {
            // Copies for looking into a bad merge. One that can't be made doesn't stop the person's choice (2026-12-24).
            try? await createRecoverySnapshot(at: pendingBootstrapPlan.localRoot, label: "local")
            try? await createRecoverySnapshot(at: pendingBootstrapPlan.sharedRoot, label: "icloud")
            let localInventory = try await workspaceInventory(at: pendingBootstrapPlan.localRoot)
            let sharedInventory = try await readICloudsLists(in: pendingBootstrapPlan.sharedRoot, localInventory: localInventory)

            switch choice {
            case .mergeLibraries:
                // The person was shown these by name and asked for them in iCloud, one moved off it elsewhere too.
                for library in pendingBootstrapConflict?.localOnlyLibraryIDs ?? [] {
                    noteSyncModeChosen(.iCloudShared, for: library)
                }
                try await synchronizeConfiguredLibraries(
                    localRoot: pendingBootstrapPlan.localRoot,
                    sharedRoot: pendingBootstrapPlan.sharedRoot,
                    localInventory: localInventory,
                    sharedInventory: sharedInventory,
                    strategy: .mergeLibraries
                )
                passFinished()
                recordResolvedBootstrap(for: pendingBootstrapPlan.localInventory, sharedInventory: pendingBootstrapPlan.sharedInventory)
                clearPendingBootstrapState()
                return activateSharedWorkspace(root: pendingBootstrapPlan.sharedRoot, reason: "Kept both sets of iCloud libraries in iCloud Sync.")

            case .useICloudWorkspace:
                try await synchronizeConfiguredLibraries(
                    localRoot: pendingBootstrapPlan.localRoot,
                    sharedRoot: pendingBootstrapPlan.sharedRoot,
                    localInventory: localInventory,
                    sharedInventory: sharedInventory,
                    strategy: .useICloudWorkspace
                )
                passFinished()
                recordResolvedBootstrap(for: pendingBootstrapPlan.localInventory, sharedInventory: pendingBootstrapPlan.sharedInventory)
                clearPendingBootstrapState()
                return activateSharedWorkspace(root: pendingBootstrapPlan.sharedRoot, reason: "Using the existing set of iCloud libraries from iCloud Sync.")
            }
        } catch {
            // The question stays on screen, and no later pass repeats the answer given.
            passFailed(error)
            return activateLocalWorkspace(reason: "iCloud sync didn't finish. Choose again to try once more.")
        }
    }

    /// Brings the libraries iCloud has to a device where nothing syncs, as many as the plan has room for, oldest first.
    /// This device's own Local Only libraries stay as they are, and nothing in iCloud changes. Returns what happened, to
    /// show.
    @discardableResult
    func connectExistingICloudLibraries() async -> String {
        guard !isAddingLibraries else { return Self.addingMessage }
        isAddingLibraries = true
        defer { isAddingLibraries = false }
        return await withoutSyncPasses { await connectExistingICloudLibrariesNow() }
    }

    private func connectExistingICloudLibrariesNow() async -> String {
        guard EntitlementStore.currentEffectiveTier(defaults: self.defaults).isAtLeast(.pro) else {
            return "iCloud Sync is part of Pro and Lifetime."
        }
        let localRoot = localWorkspaceRoot
        recordSyncAttempt()
        statusMessage = "Looking for existing iCloud libraries..."
        lastErrorMessage = nil

        let sharedRoot: URL
        switch await iCloudFolder() {
        case .noAccount:
            activateLocalWorkspace(reason: "iCloud Sync is unavailable on this device.")
            return "iCloud Sync is unavailable for the current Apple account."
        case .noAnswer:
            activateLocalWorkspace(reason: "Unable to reach iCloud Sync right now.")
            return "iCloud didn't answer. Try again in a moment."
        case .found(let url): sharedRoot = url
        }

        var before: Set<UUID> = []
        do {
            let localInventory = try await workspaceInventory(at: localRoot)
            before = Set(localInventory.containers.map(\.id))
            let sharedInventory = try await readICloudsLists(in: sharedRoot, localInventory: localInventory)
            guard !sharedInventory.containers.isEmpty else {
                librariesFoundInICloud = []
                activateLocalWorkspace(reason: "No existing iCloud libraries were found.")
                return "No existing iCloud libraries were found for this Apple account."
            }
            clearPendingBootstrapState()

            try await synchronizeConfiguredLibraries(
                localRoot: localRoot,
                sharedRoot: sharedRoot,
                localInventory: localInventory,
                sharedInventory: sharedInventory,
                // Not `.importExistingICloudLibraries`, which takes iCloud's side of everything: a library set to iCloud
                // Sync here a moment ago would lose what only this device has.
                strategy: .mergeLibraries,
                adding: true
            )

            let (waiting, unsupported) = passFindings.withLock { ($0.indexesWaiting, $0.unsupportedInICloud) }
            let left = passFindings.withLock { $0.leftInICloud ?? [] }
            passFinished()
            librariesFoundInICloud = []
            let added = await librariesAdded(since: before)
            // Why nothing was added.
            let isForWantOfRoom = added.isEmpty && unsupported.isEmpty && !left.isEmpty
            guard !savedIds(Self.syncedLibraryIdsDefaultsKey).isEmpty else {
                activateLocalWorkspace(reason: "All libraries are local only.")
                return isForWantOfRoom
                    ? Self.leftInICloudMessage(left.map(\.name))
                    : Self.addedMessage(added, stillDownloading: false, unsupported: unsupported)
            }
            activateSharedWorkspace(root: sharedRoot, reason: "Connected existing iCloud libraries to this device.")
            if isForWantOfRoom { return Self.leftInICloudMessage(left.map(\.name)) }
            return Self.addedMessage(added, stillDownloading: !waiting.isEmpty, unsupported: unsupported)
        } catch {
            passFailed(error)
            // This device's lists are written first, so the libraries can be here already. The next passes fetch the rest.
            let added = await librariesAdded(since: before)
            guard !added.isEmpty else {
                activateLocalWorkspace(reason: "Could not connect existing iCloud libraries.")
                return error.localizedDescription
            }
            librariesFoundInICloud = []
            defaults.set(true, forKey: Self.hasBootstrappedSharedWorkspaceDefaultsKey)
            activateLocalWorkspace(reason: "iCloud sync didn't finish. It will try again.")
            return Self.addedMessage(added, stillDownloading: true, unsupported: [])
        }
    }

    private func librariesAdded(since before: Set<UUID>) async -> [String] {
        guard let now = try? await workspaceInventory(at: localWorkspaceRoot) else { return [] }
        return sortedContainers(now.containers.filter { !before.contains($0.id) }).map(\.name)
    }

    // MARK: - A deletion

    /// Deletes a document from iCloud for every device.
    func deleteDocumentFromICloud(_ document: Document) async throws {
        guard isSyncEnabled else { return }
        try await withICloudsLists(notDone: "The document was not deleted from iCloud.") { sharedRoot in
            try recordDeletedDocument(document.id, sharedRoot: sharedRoot)
            try takeDeletedOffICloudsLists(sharedRoot: sharedRoot, documents: [document.id.uuidString], libraries: [])
            await removeFilesOfDeletedDocuments(in: sharedRoot)
        }
        Log.info("[WorkspaceSyncService] Deleted a document from iCloud")
    }

    /// Deletes a library from iCloud for every device. Refused while one of iCloud's lists isn't here: nothing is known
    /// then of what the library holds, or of what else the list names.
    func deleteSharedLibrary(_ container: KnowledgeContainer) async throws {
        guard container.syncMode == .iCloudShared else { return }
        let localRoot = localWorkspaceRoot
        try await withICloudsLists(notDone: "The shared library was not deleted.") { sharedRoot in
            let deleted = try recordDeletedLibrary(container.id, localRoot: localRoot, sharedRoot: sharedRoot)
            try takeDeletedOffICloudsLists(sharedRoot: sharedRoot, documents: [], libraries: deleted)
            await cleanupSharedWorkspace(sharedRoot: sharedRoot, deletedContainerIDs: deleted)
        }
        clearPendingBootstrapState()
        lastErrorMessage = nil
        statusMessage = "Removed \(container.name) from iCloud Sync."
    }

    /// Runs a deletion on iCloud's folder once its lists are here, with nothing watching the folder meanwhile.
    private func withICloudsLists(notDone: String, _ work: (URL) async throws -> Void) async throws {
        Self.isSyncWriteInProgress = true
        defer { Self.isSyncWriteInProgress = isReconfigureInProgress }
        recordSyncAttempt()

        func refusal(_ code: Int, _ message: String) -> NSError {
            NSError(domain: "WorkspaceSyncService", code: code, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let sharedRoot: URL
        switch await iCloudFolder() {
        case .noAccount: throw refusal(1, "iCloud Sync is unavailable on this device. \(notDone)")
        case .noAnswer: throw refusal(2, "Could not reach the iCloud workspace. \(notDone)")
        case .found(let url): sharedRoot = url
        }

        let shouldResumeObservation = isUsingSharedWorkspace
        if shouldResumeObservation { stopObservingSharedWorkspace() }
        defer { if shouldResumeObservation { startObservingSharedWorkspace(at: sharedRoot) } }

        do {
            let here = try await workspaceInventory(at: localWorkspaceRoot).containers.map(\.id)
            try await bringICloudsLists(to: sharedRoot, here: Set(here))
        } catch WorkspaceSyncError.listUnavailable(let list) {
            throw refusal(3, "iCloud is still downloading its \(list). \(notDone) Try again in a moment.")
        }
        try await work(sharedRoot)
        recordSuccessfulSync()
    }

    // The steps of a deletion. The record comes first, so a deletion the app was closed in is finished by the next pass
    // of any device, and no device puts back what it names.

    /// Step 1, for a document.
    nonisolated func recordDeletedDocument(_ document: UUID, sharedRoot: URL) throws {
        try Self.changeIds(at: sharedRoot.appendingPathComponent(Self.deletedDocumentsFileName), inICloud: true) {
            $0.insert(document.uuidString)
        }
    }

    /// Step 1, for a library. Returns every library on record as deleted.
    nonisolated func recordDeletedLibrary(_ library: UUID, localRoot: URL, sharedRoot: URL) throws -> Set<UUID> {
        let deletedBefore = Set(try deletedLibraries(in: sharedRoot).compactMap(UUID.init(uuidString:)))
        let listed = try Self.readJSONIfPresent(
            [KnowledgeContainer].self, from: sharedRoot.appendingPathComponent("containers.json")) ?? []
        // A document that names no library is the first one's, and would be the next one's once this is on record.
        if sortedContainers(listed.filter { !deletedBefore.contains($0.id) }).first?.id == library {
            let documents = try Self.readJSONIfPresent(
                [Document].self, from: sharedRoot.appendingPathComponent("documents_metadata.json")) ?? []
            let unnamed = documents.filter { $0.containerId == nil }.map(\.id.uuidString)
            if !unnamed.isEmpty {
                try Self.changeIds(at: sharedRoot.appendingPathComponent(Self.deletedDocumentsFileName), inICloud: true) {
                    $0.formUnion(unnamed)
                }
            }
        }
        try Self.changeIds(at: sharedRoot.appendingPathComponent(Self.deletedLibrariesFileName), inICloud: true) {
            $0.insert(library.uuidString)
        }
        return joinDeletedLibraries(localRoot: localRoot, sharedRoot: sharedRoot).union([library])
    }

    /// Step 2: which file each deleted document had goes on record, then the documents, the imports and the libraries
    /// leave iCloud's lists. Step 3 removes the files, in `cleanupSharedWorkspace` or `removeFilesOfDeletedDocuments`.
    nonisolated func takeDeletedOffICloudsLists(sharedRoot: URL, documents: Set<String>, libraries: Set<UUID>) throws {
        let recorded = try Self.idsInICloud(at: sharedRoot.appendingPathComponent(Self.deletedDocumentsFileName))
        let leaving = try recordFilesOfDeletedDocuments(
            in: sharedRoot, documents: recorded.union(documents), libraries: libraries)
        if !leaving.isEmpty {
            let url = sharedRoot.appendingPathComponent("documents_metadata.json")
            try Self.coordinatedMergeData(at: url) { existing in
                guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
                let listed = try UnreadableList.sharedEntries(ofList: [Document].self, in: existing, of: url)
                return try Self.sortedJSON(listed.filter { !leaving.contains($0.id) })
            }
        }
        guard !libraries.isEmpty else { return }

        let queueURL = sharedRoot.appendingPathComponent("ingestion_queue.json")
        if fileManager.fileExists(atPath: queueURL.path) {
            try Self.coordinatedMergeData(at: queueURL) { existing in
                guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
                let queue = try JSONDecoder().decode(PersistedIngestionQueueStateRecord.self, from: existing)
                let rest = filterIngestionQueueExcludingContainers(queue, containerIDs: libraries, defaultContainerId: nil)
                return try Self.sortedJSON(
                    rest ?? PersistedIngestionQueueStateRecord(items: [], contexts: [], updatedAt: queue.updatedAt))
            }
        }
        let librariesURL = sharedRoot.appendingPathComponent("containers.json")
        guard fileManager.fileExists(atPath: librariesURL.path) else { return }
        try Self.coordinatedMergeData(at: librariesURL) { existing in
            guard let existing else { throw CocoaError(.fileReadNoSuchFile) }
            let listed = try UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: existing, of: librariesURL)
            return try Self.sortedJSON(listed.filter { !libraries.contains($0.id) })
        }
    }

    nonisolated static func currentDeviceID(defaults: UserDefaults = .standard) -> String {
        ensureDeviceIdentifier(in: defaults)
        return defaults.string(forKey: deviceIdentifierDefaultsKey) ?? UUID().uuidString
    }

    @concurrent nonisolated static func ensureItemAvailableLocally(at url: URL, timeout: TimeInterval = 20) async throws {
        let fileManager = FileManager.default
        let placeholder = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).icloud")
        let hasPlaceholder = fileManager.fileExists(atPath: placeholder.path)

        // An evicted item is not reported as ubiquitous at its own path, because
        // nothing is there — only the placeholder beside it. Treat either signal
        // as "this item exists in iCloud and may need downloading".
        guard hasPlaceholder || fileManager.isUbiquitousItem(at: url) else { return }

        try? fileManager.startDownloadingUbiquitousItem(at: url)
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            // `resourceValues` throws while the item is still a placeholder, which
            // is the normal state for most of this loop. Keep polling instead of
            // surfacing that as the failure.
            // A new URL each time: one keeps the values it read before.
            if let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [
                .ubiquitousItemDownloadingStatusKey
            ]), values.ubiquitousItemDownloadingStatus == .current {
                return
            }

            try await Task.sleep(nanoseconds: 250_000_000)
        }

        throw CocoaError(.fileReadUnknown)
    }

    @discardableResult
    func activateLocalWorkspace(reason: String) -> Bool {
        let previousRoot = activeWorkspaceRoot
        let wasUsingSharedWorkspace = isUsingSharedWorkspace

        stopObservingSharedWorkspace()
        AppSupportPaths.configureBaseDir(nil)
        AppSupportPaths.configureLocalCacheDir(nil)
        activeWorkspaceRoot = nil
        isUsingSharedWorkspace = false
        statusMessage = reason

        return previousRoot != activeWorkspaceRoot || wasUsingSharedWorkspace
    }

    @discardableResult
    private func activateSharedWorkspace(root: URL, reason: String) -> Bool {
        let didChange = activeWorkspaceRoot != root || !isUsingSharedWorkspace

        AppSupportPaths.configureBaseDir(nil)
        AppSupportPaths.configureLocalCacheDir(nil)
        activeWorkspaceRoot = root
        isUsingSharedWorkspace = true
        statusMessage = reason

        startObservingSharedWorkspace(at: root)
        recordSuccessfulSync()
        defaults.set(true, forKey: Self.hasBootstrappedSharedWorkspaceDefaultsKey)
        return didChange
    }

    private func recordSyncAttempt() {
        let now = Date()
        lastSyncAttemptAt = now
        defaults.set(now, forKey: Self.lastSyncAttemptDefaultsKey)
    }

    func recordSuccessfulSync() {
        let now = Date()
        lastSuccessfulSyncAt = now
        defaults.set(now, forKey: Self.lastSuccessfulSyncDefaultsKey)
    }

    func sharedWorkspaceRootURL(for containerURL: URL) -> URL {
        containerURL
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(Self.workspaceFolderName, isDirectory: true)
    }

    private func clearPendingBootstrapState() {
        pendingBootstrapPlan = nil
        pendingBootstrapConflict = nil
    }

    private func recordResolvedBootstrap(for localInventory: WorkspaceInventory, sharedInventory: WorkspaceInventory) {
        defaults.set(inventorySignature(for: localInventory), forKey: Self.lastResolvedBootstrapLocalSignatureDefaultsKey)
        defaults.set(inventorySignature(for: sharedInventory), forKey: Self.lastResolvedBootstrapSharedSignatureDefaultsKey)
    }

    nonisolated func resolvedBootstrapLocalSignature() -> Int? {
        defaults.object(forKey: Self.lastResolvedBootstrapLocalSignatureDefaultsKey) as? Int
    }

    nonisolated func resolvedBootstrapSharedSignature() -> Int? {
        defaults.object(forKey: Self.lastResolvedBootstrapSharedSignatureDefaultsKey) as? Int
    }

    @concurrent nonisolated private func workspaceInventory(at root: URL) async throws -> WorkspaceInventory {
        try await Task.detached {
            try self.readWorkspaceInventorySync(at: root)
        }.value
    }

    nonisolated private func readWorkspaceInventorySync(at root: URL) throws -> WorkspaceInventory {
        guard fileManager.fileExists(atPath: root.path) else {
            return WorkspaceInventory(containers: [], documents: [])
        }

        // The import queue is read before the documents on purpose; see
        // `WorkspaceInventory.librariesWithUnfinishedImports`.
        let ingestionQueue = try Self.readJSONIfPresent(
            PersistedIngestionQueueStateRecord.self,
            from: root.appendingPathComponent("ingestion_queue.json")
        )

        let containers = try Self.readJSONIfPresent(
            [KnowledgeContainer].self,
            from: root.appendingPathComponent("containers.json")
        ) ?? []

        let documents = try Self.readJSONIfPresent(
            [Document].self,
            from: root.appendingPathComponent("documents_metadata.json")
        ) ?? []

        let repairResult = try repairWorkspaceMetadataIfNeeded(
            at: root,
            containers: containers,
            documents: documents,
            ingestionQueue: ingestionQueue
        )

        return WorkspaceInventory(
            containers: repairResult.containers,
            documents: repairResult.documents,
            librariesWithUnfinishedImports: Self.librariesWithUnfinishedImports(
                in: ingestionQueue,
                deviceID: Self.currentDeviceID(defaults: defaults),
                defaultContainerId: repairResult.containers.first?.id
            )
        )
    }

    func configuredSyncedContainerIDs() -> Set<UUID> {
        guard let containers = try? readWorkspaceInventorySync(at: localWorkspaceRoot).containers else {
            return []
        }

        return Set(containers.filter { $0.syncMode == .iCloudShared }.map(\.id))
    }

    private func syncedInventory(from inventory: WorkspaceInventory) -> WorkspaceInventory {
        let syncedContainers = sortedContainers(inventory.containers.filter { $0.syncMode == .iCloudShared })
        let syncedContainerIDs = Set(syncedContainers.map(\.id))
        let defaultContainerId = sortedContainers(inventory.containers).first?.id
        let syncedDocuments = inventory.documents.filter { document in
            guard let containerId = resolvedContainerID(for: document, defaultContainerId: defaultContainerId) else {
                return false
            }
            return syncedContainerIDs.contains(containerId)
        }

        return WorkspaceInventory(containers: syncedContainers, documents: syncedDocuments)
    }

    nonisolated func sortedContainers(_ containers: [KnowledgeContainer]) -> [KnowledgeContainer] {
        containers.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    nonisolated func sortedDocuments(_ documents: [Document]) -> [Document] {
        documents.sorted { lhs, rhs in
            if lhs.addedAt != rhs.addedAt {
                return lhs.addedAt < rhs.addedAt
            }
            return lhs.filename.localizedCaseInsensitiveCompare(rhs.filename) == .orderedAscending
        }
    }

    nonisolated func resolvedContainerID(for document: Document, defaultContainerId: UUID?) -> UUID? {
        document.containerId ?? defaultContainerId
    }

    nonisolated func normalizeSharedContainer(_ container: KnowledgeContainer) -> KnowledgeContainer {
        var normalized = container
        normalized.syncMode = .iCloudShared
        return normalized
    }

}
