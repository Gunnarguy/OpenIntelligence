//
//  RAGService+ImportQueue.swift
//  OpenIntelligence
//
//  Part of RAGService, moved from RAGService+Import.swift on 2026-11-07 (5.8 split); only access keywords changed.
//

import Combine
import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    // For `NSApplication.isActive`, the AppKit equivalent of the foreground check that gates
    // Private Cloud Compute. Without it the macOS branch had no foreground check at all.
    import AppKit
#endif

#if canImport(FoundationModels)
    import FoundationModels
#endif

extension RAGService {
    @MainActor
    @discardableResult
    /// - Parameter containerId: library to ingest into. Defaults to the active one, which
    ///   is right for a user-initiated import and wrong for anything the app decides to
    ///   import on its own: an automatic sample refresh fired while "Library 2" happened
    ///   to be selected would drop the samples into Library 2.
    func enqueueDocuments(
        _ urls: [URL],
        context: IngestionContext = .userInitiated,
        containerId: UUID? = nil
    ) -> [UUID] {
        guard !urls.isEmpty else { return [] }
        var activeContainerId = containerId ?? containerService.activeContainerId
        // The guide library takes the app's guides only (5.8). What the person adds while it is open goes to their
        // own first library, which is opened so they see it arrive.
        if context != .onboarding, containerService.isGuideLibrary(activeContainerId),
            let own = containerService.libraryForOwnFiles(requested: activeContainerId)
        {
            activeContainerId = own
            if containerId == nil { containerService.setActive(own) }
        }
        VerificationJournal.record(
            "import.enqueue",
            ["count": "\(urls.count)", "context": "\(context)", "library": VerificationJournal.anon(activeContainerId),
                "types": Set(urls.map { $0.pathExtension.lowercased() }).sorted().joined(separator: ","),
                "guide": "\(containerService.isGuideLibrary(activeContainerId))",
                "counted": "\(countedDocumentCount)", "ownLibraries": "\(containerService.countedLibraryCount)",
                "voiceOver": "\(VerificationJournal.voiceOverOn)"])
        if context == .userInitiated {
            clearSelfHealingSuppression(for: activeContainerId)
        }
        // A failed file's row stays until the panel is dismissed. With nothing importing, this starts a new import, and
        // those rows are not part of it (`currentImportItems`).
        if !ingestionItems.contains(where: { !$0.stage.isTerminal && !Self.isAnotherDevicesItem($0) }) {
            Self.failedInEarlierImports.formUnion(ingestionItems.filter { $0.stage == .failed }.map(\.id))
        }
        let device = WorkspaceSyncService.currentDeviceID()
        let newItems = urls.map { url in
            // It names this device from the start, with no live lease until its turn (`deviceAtWork(onWaiting:)`).
            let item = IngestionItem(
                url: url,
                containerId: activeContainerId,
                leaseOwnerDeviceId: device,
                stage: .queued,
                detail: "Queued"
            )
            ingestionContexts[item.id] = context
            return item
        }
        ingestionItems.append(contentsOf: newItems)
        if ingestionItems.filter({ $0.stage != .failed }).count > 1 {
            suppressProcessingSummary = true
        }
        savePersistedIngestionQueueState()
        if context == .userInitiated {
            liveActivityTrackedIngestionIds.formUnion(newItems.map(\.id))
            let subtitle =
                newItems.count == 1
                ? newItems[0].filename
                : "\(newItems.count) documents"
            IngestionRuntimeBridge.shared.beginUserInitiatedIngestion(
                title: "Importing documents",
                subtitle: subtitle
            )
            syncIngestionLiveActivity()
        }
        startIngestionTaskIfNeeded()
        return newItems.map { $0.id }
    }

    /// - Parameter containerId: library to ingest into. `nil` uses the active library.
    func ingestDocuments(
        _ urls: [URL],
        context: IngestionContext = .userInitiated,
        containerId: UUID? = nil
    ) async -> IngestionBatchResult {
        let ids = await MainActor.run {
            enqueueDocuments(urls, context: context, containerId: containerId)
        }
        return await waitForIngestionCompletion(ids: ids)
    }

    @MainActor
    func startIngestionTaskIfNeeded() {
        guard ingestionTask == nil else { return }
        ingestionLoopID += 1
        let loopID = ingestionLoopID
        let unwinding = ingestionTaskUnwinding
        ingestionTask = Task.detached(priority: .userInitiated) { [weak self] in
            // A cancelled loop is still inside its import until the next cancellation check.
            // Starting before it has ended would put two loops on the same queued file.
            await unwinding?.value
            guard let self else { return }
            // Kept until here: a Cancel on the new queue waits for the old loop too (`removeCommittedPieces`).
            await MainActor.run {
                if self.ingestionTaskUnwinding == unwinding { self.ingestionTaskUnwinding = nil }
            }
            await self.runIngestionLoop(loopID: loopID)
        }
    }

    @MainActor
    func runPendingIngestionQueue() async -> Bool {
        // Paused files wait for the person. A file added after the pause runs, and counted with them it lost its
        // background time at once (found 2026-12-24).
        let ids =
            ingestionItems
            .filter {
                !$0.stage.isTerminal && $0.stage != .paused && !Self.isAnotherDevicesItem($0) && !waitsForItsLibrary($0)
            }
            .map(\.id)

        guard !ids.isEmpty else {
            guard ingestionItems.contains(where: { $0.stage == .paused }) else { return true }
            Log.info(
                "[RAGService] Pending ingestion queue is paused; waiting for user decision",
                category: .ingestion)
            return false
        }
        startIngestionTaskIfNeeded()
        let result = await waitForIngestionCompletion(ids: ids)
        return result.failureCount == 0 && result.completedIds.count == ids.count
    }

    @MainActor
    func cancelIngestionItem(_ id: UUID) {
        guard let index = ingestionItems.firstIndex(where: { $0.id == id }) else { return }
        let item = ingestionItems[index]
        // Another device's import is that device's to cancel: taken here, this stopped whatever this device was importing.
        guard !item.stage.isTerminal, !Self.isAnotherDevicesItem(item) else { return }
        recordIngestionQueueTombstones(for: [item])
        if Self.isAutomaticSelfHealingItem(item), let containerId = item.containerId {
            suppressSelfHealing(for: [containerId])
        }

        if isWaiting(item) {
            updateIngestionItem(
                id: id,
                filename: item.filename,
                stage: .cancelled,
                detail: "Cancelled"
            )
            removeWhatCancelledImportsLeft([item])
            finalizeCancelledIngestionTracking(for: [id])
            pruneCompletedIngestionItems()
            return
        }

        requestedIngestionCancellationIds.insert(id)
        // A rebuild is not the queue's task: it reads the request before it clears a document's passages or stores new
        // ones (`reembedDocuments`). A document whose passages are cleared has to finish, and its row says so.
        if !item.metrics.isRebuild {
            ingestionTask?.cancel()
        } else if Self.rebuildsInHand[id]?.passagesCleared == true {
            sayItFinishesFirst(id)
        }
    }

    /// Whether nothing is working on a queue item, so it can be taken off at once. A document in hand can read Queued for
    /// a moment, and is not waiting: through 5.9 Cancel in that moment marked the row, and the import went on.
    @MainActor
    private func isWaiting(_ item: IngestionItem) -> Bool {
        (item.stage == .queued || item.stage == .paused) && Self.rebuildsInHand[item.id] == nil && importInHand != item.id
    }

    /// Whether an import waits for a library this device doesn't list yet. Only a reload can bring it, so nothing here
    /// waits for the file, and it keeps saying what it waits for (`resumeImportsWaitingForTheirLibrary` looks for that).
    @MainActor
    func waitsForItsLibrary(_ item: IngestionItem) -> Bool {
        guard item.stage == .queued, item.detail == Self.waitingForLibraryDetail, importInHand != item.id,
            let library = item.containerId
        else { return false }
        return !containerService.containers.contains { $0.id == library }
            && !ContainerService.deletedContainerIds().contains(library)
    }

    /// Takes out what stopped imports stored before they were listed, with their page checkpoints. An import set aside
    /// may still be in its last save, which lists the document, and nothing stops that save. So this waits for it to end
    /// and looks at the documents again (`purgeStreamedImport`): a document that arrived keeps its pages.
    /// Returns that wait. The checkpoint is found by the file's own contents, so nothing may remove the file before it
    /// ends: removed first, the passages and the checkpoint stayed (found 2026-12-24, before it shipped).
    @MainActor
    @discardableResult
    func removeCommittedPieces(of items: [IngestionItem]) -> Task<Void, Never>? {
        let imports = items.filter { !$0.metrics.isRebuild }
        guard !imports.isEmpty else { return nil }
        guard let unwinding = ingestionTaskUnwinding else {
            for item in imports { removeStoredPieces(of: item) }
            return nil
        }
        let removal = Task { @MainActor [weak self] in
            await unwinding.value
            guard let self else { return }
            // A file queued again in the meantime goes on from what is stored.
            for item in imports where !ingestionItems.contains(where: { !$0.stage.isTerminal && $0.url == item.url }) {
                await removeStoredPieces(of: item)?.value
            }
        }
        Self.keepUntilDone(removal)
        return removal
    }

    /// The removals of stopped imports' passages that haven't ended. Deleting a library waits for them, because nothing
    /// can reach its stores afterwards and the passages would stay for good (found 2026-12-24).
    @MainActor private static var removalsOfPieces: Task<Void, Never>?

    @MainActor
    private static func keepUntilDone(_ removal: Task<Void, Never>) {
        let earlier = removalsOfPieces
        removalsOfPieces = Task {
            await earlier?.value
            await removal.value
        }
    }

    /// Takes out what a stopped import stored before it was listed, and then its page checkpoint. A rebuild's item is a
    /// document the person already has, under the id its checkpoint names, so its passages stay. Before the stored
    /// documents are read nothing says whether that document is listed, so the passages stay, and a launch that has read
    /// them takes out what no document names (`removeTextOfUnfinishedImports`, which passes over anything a checkpoint
    /// names). Returns the removal of the passages.
    @MainActor
    @discardableResult
    private func removeStoredPieces(of item: IngestionItem) -> Task<Void, Never>? {
        guard !item.metrics.isRebuild else { return nil }
        defer { documentProcessor.cleanCheckpoints(for: item.url) }
        guard hasAppliedLoadedDocuments else {
            Log.info("[RAGService] Kept a stopped import's passages: the documents are not loaded yet", category: .ingestion)
            return nil
        }
        let removal = purgeStreamedImport(
            for: item.url, containerId: item.containerId ?? containerService.containers.first?.id)
        if let removal { Self.keepUntilDone(removal) }
        return removal
    }

    /// A rebuild's document in hand, by the row that shows it. A rebuild is its own task, so Pause doesn't stop one
    /// part-way, and Cancel only until its old passages are cleared.
    struct RebuildInHand {
        var passagesCleared = false
        /// Pause or Cancel was tapped and the document finishes all the same.
        var finishesFirst = false
    }
    @MainActor static var rebuildsInHand: [UUID: RebuildInHand] = [:]

    /// The libraries being rebuilt, each with its rebuild: from the moment the library leaves its waiting list until the
    /// rebuild ends, however it ends. For every engine of the app, since they write the same files. Through 5.9 a rebuild
    /// showed only once its rows were in the queue, so a library that had lost its index was rebuilt twice at the same
    /// time (found 2026-12-25).
    @MainActor private(set) static var librariesBeingRebuilt: [UUID: UUID] = [:]

    @MainActor static func isBeingRebuilt(_ library: UUID) -> Bool { librariesBeingRebuilt[library] != nil }

    /// Notes that a rebuild has a library. False while another one has it.
    @MainActor static func beginRebuild(_ rebuild: UUID, of library: UUID) -> Bool {
        if let other = librariesBeingRebuilt[library] { return other == rebuild }
        librariesBeingRebuilt[library] = rebuild
        return true
    }

    /// Notes that a rebuild is done with a library, or with every one it has. Another rebuild's are left.
    @MainActor static func endRebuild(_ rebuild: UUID, of library: UUID? = nil) {
        librariesBeingRebuilt = librariesBeingRebuilt.filter { $1 != rebuild || library != nil && $0 != library }
    }

    /// What the row of a rebuild's document in hand says when the document goes on after Pause or Cancel.
    static let finishesDocumentFirstDetail = "Finishing this document first"

    @MainActor
    func sayItFinishesFirst(_ id: UUID) {
        guard Self.rebuildsInHand[id] != nil, let index = ingestionItems.firstIndex(where: { $0.id == id }),
            !ingestionItems[index].stage.isTerminal
        else { return }
        Self.rebuildsInHand[id]?.finishesFirst = true
        let stage = ingestionItems[index].stage
        ingestionItems[index].detail = Self.finishesDocumentFirstDetail
        ingestionItems[index].events.append(
            IngestionEvent(stage: stage, title: stage.displayName, detail: Self.finishesDocumentFirstDetail))
    }

    /// What a cancelled import leaves once nothing reads its file: its stored pages, their checkpoints and the app's own
    /// copy. Through 5.9 Cancel left the last two, as Stop once did, so the same file added again came in as
    /// "Report-2.pdf" (found 2026-12-24). A rebuild's file is its document's own.
    @MainActor
    private func removeWhatCancelledImportsLeft(_ items: [IngestionItem]) {
        let pieces = removeCommittedPieces(of: items)
        removeImportedCopies(
            of: items.filter { !$0.metrics.isRebuild }.map(\.url), after: pieces ?? ingestionTaskUnwinding)
    }

    @MainActor
    func cancelAllIngestion() {
        let activeItems = ingestionItems.filter { !$0.stage.isTerminal && !Self.isAnotherDevicesItem($0) }
        let activeIds =
            activeItems
            .map(\.id)

        guard !activeIds.isEmpty else { return }
        recordIngestionQueueTombstones(for: activeItems)
        stopWaitingRebuilds(of: activeItems)
        suppressSelfHealing(
            for: Set(
                activeItems.compactMap { item in
                    Self.isAutomaticSelfHealingItem(item) ? item.containerId : nil
                }))

        let waitingItems = activeItems.filter { isWaiting($0) }
        for item in waitingItems {
            updateIngestionItem(
                id: item.id,
                filename: item.filename,
                stage: .cancelled,
                detail: "Cancelled"
            )
        }
        removeWhatCancelledImportsLeft(waitingItems)

        let activeNonQueuedIds =
            activeItems
            .filter { !isWaiting($0) }
            .map(\.id)

        if activeNonQueuedIds.isEmpty {
            finalizeCancelledIngestionTracking(for: activeIds)
            pruneCompletedIngestionItems()
            return
        }

        requestedIngestionCancellationIds.formUnion(activeNonQueuedIds)
        for id in activeNonQueuedIds where Self.rebuildsInHand[id]?.passagesCleared == true { sayItFinishesFirst(id) }
        // A rebuild is not the queue's task (`cancelIngestionItem`).
        if activeItems.contains(where: { activeNonQueuedIds.contains($0.id) && !$0.metrics.isRebuild }) {
            ingestionTask?.cancel()
        }
    }

    // MARK: Imports that failed

    /// Whether an import that failed keeps its row, across launches too, until the person goes on with it or closes it.
    /// Its file is the app's own copy, and a scan has no other. Through 5.9 the row left the saved queue 15 minutes later,
    /// and iCloud sync sets aside a file nothing names and deletes it after 30 days (found 2026-12-25). Not a rebuild's,
    /// whose document is listed, nor a guide's, which comes with the app, nor `importsWithAnotherCopy`.
    @MainActor
    func isKeptFailure(_ item: IngestionItem) -> Bool {
        ingestionContexts[item.id] != .onboarding && !Self.importsWithAnotherCopy.contains(item.id)
            && Self.isKeptFailure(item)
    }

    /// Paused with a reason, it's one the app offers again: after a relaunch, or for a plan with no room.
    private nonisolated static func isKeptFailure(_ item: IngestionItem) -> Bool {
        (item.stage == .failed || item.stage == .paused && item.errorMessage != nil) && !item.metrics.isRebuild
            && AppSupportPaths.isImportedCopy(item.url)
    }

    /// The failed imports whose panel was closed since the app opened. Each save of the queue holds them, and they come
    /// back at the next launch.
    @MainActor static var failuresPutAway: [(item: IngestionItem, context: IngestionContext)] = []

    /// The imports whose file is somewhere else too, which has its own way to offer it again: a watched folder, or the
    /// copy the app shows of a file opened with it.
    @MainActor static var importsWithAnotherCopy: Set<UUID> = []

    /// Whether a row of the saved queue is one `savedFailure` made.
    nonisolated static func isSavedFailure(_ item: IngestionItem) -> Bool {
        item.stage == .failed && item.finishedAt == nil && isKeptFailure(item)
    }

    /// Its row in the saved queue. Failed, since a waiting import there keeps iCloud sync from the library's search index.
    /// With no time it ended, since sync drops rows that ended over 15 minutes ago. With this device's name, whose file it is.
    @MainActor
    static func savedFailure(_ item: IngestionItem) -> IngestionItem {
        var saved = item
        saved.stage = .failed
        saved.finishedAt = nil
        saved.clearLease()
        saved.leaseOwnerDeviceId = WorkspaceSyncService.currentDeviceID()
        return saved
    }

    nonisolated static let failedLastTimeDetail = "Wasn't imported last time"
    nonisolated static let waitingForRoomDetail = "Waiting for room in your plan"

    /// Another try at one, as a new row: sync takes a failed row and a waiting one of the same id for one import that has
    /// ended, and goes by the failed one.
    @MainActor
    private func anotherTry(of failed: IngestionItem) -> IngestionItem {
        let item = IngestionItem(
            url: failed.url, containerId: failed.containerId, documentHash: failed.documentHash, stage: .paused,
            metrics: Self.metricsKeptForResume(failed.metrics), events: failed.events)
        recordIngestionQueueTombstones(for: [failed])
        ingestionContexts[item.id] = ingestionContexts.removeValue(forKey: failed.id) ?? .userInitiated
        liveActivityTrackedIngestionIds.remove(failed.id)
        liveActivityTrackedIngestionIds.insert(item.id)
        return item
    }

    /// Puts files the plan has no room for in the import panel, paused, where Continue adds them once there is room and
    /// Discard removes them. Through 5.9 they were deleted, a scan among them (found 2026-12-25).
    @MainActor
    func keepUntilThereIsRoom(_ copies: [URL], containerId: UUID? = nil) {
        guard !copies.isEmpty else { return }
        let device = WorkspaceSyncService.currentDeviceID()
        let limit = entitlementStore?.documentLimit ?? EntitlementStore.savedDocumentAllowance().limit
        // The guide library takes the app's guides only (`enqueueDocuments`).
        let requested = containerId ?? containerService.activeContainerId
        let library = containerService.libraryForOwnFiles(requested: requested) ?? requested
        let items = copies.map { copy in
            IngestionItem(
                url: copy, containerId: library, leaseOwnerDeviceId: device,
                stage: .paused, detail: Self.waitingForRoomDetail,
                errorMessage: DocumentQuotaError(limit: limit).localizedDescription)
        }
        for item in items { ingestionContexts[item.id] = .userInitiated }
        ingestionItems.append(contentsOf: items)
        savePersistedIngestionQueueState()
        // The panel may have been closed over a finished import.
        NotificationCenter.default.post(name: NSNotification.Name("com.openintelligence.showIngestionQueue"), object: nil)
    }

    @MainActor
    func continuePausedIngestionQueue() {
        let continuedFromPause = ingestionPausedByPerson
        ingestionPausedByPerson = false
        for item in ingestionItems where !requestedIngestionCancellationIds.contains(item.id) {
            Self.rebuildsInHand[item.id]?.finishesFirst = false
        }
        let pausedIndices = ingestionItems.indices.filter { ingestionItems[$0].stage == .paused }
        guard !pausedIndices.isEmpty else {
            startIngestionTaskIfNeeded()
            return
        }

        for index in pausedIndices {
            var item = ingestionItems[index]
            let failedBefore = isKeptFailure(item)
            if failedBefore { item = anotherTry(of: item) }
            if let containerId = item.containerId {
                clearSelfHealingSuppression(for: containerId)
            }
            item.stage = .queued
            item.detail = "Queued"
            item.progress = nil
            item.startedAt = nil
            item.finishedAt = nil
            item.errorMessage = nil
            item.clearLease()
            item.leaseOwnerDeviceId = WorkspaceSyncService.currentDeviceID()
            item.events.append(
                IngestionEvent(
                    stage: .queued, title: "Queued",
                    detail: failedBefore
                        ? "Trying again" : continuedFromPause ? "Continued after a pause" : "Resumed after app restart"))
            ingestionItems[index] = item
        }

        Log.info("[RAGService] User resumed \(pausedIndices.count) interrupted ingestion item(s)", category: .ingestion)
        savePersistedIngestionQueueState()
        resumeUserInitiatedIngestionBackgroundSupportIfNeeded(
            restoredItems: ingestionItems.filter { !$0.stage.isTerminal })
        syncIngestionLiveActivity()
        startIngestionTaskIfNeeded()
    }

    @MainActor
    func discardPausedIngestionQueue() {
        ingestionPausedByPerson = false
        let pausedItems = ingestionItems.filter { $0.stage == .paused }
        let pausedIds = Set(pausedItems.map(\.id))
        guard !pausedIds.isEmpty else { return }

        recordIngestionQueueTombstones(for: pausedItems)
        stopWaitingRebuilds(of: pausedItems)
        suppressSelfHealing(
            for: Set(
                pausedItems.compactMap { item in
                    Self.isAutomaticSelfHealingItem(item) ? item.containerId : nil
                }))

        ingestionItems.removeAll { pausedIds.contains($0.id) }
        ingestionContexts = ingestionContexts.filter { id, _ in !pausedIds.contains(id) }
        liveActivityTrackedIngestionIds.subtract(pausedIds)
        requestedIngestionCancellationIds.subtract(pausedIds)

        Log.info("[RAGService] User discarded \(pausedIds.count) interrupted ingestion item(s)", category: .ingestion)

        // Takes out the files still waiting, as Cancel does, and nothing that is in the library. Through 5.9 this also
        // deleted a listed document with the same contents or file: every document a paused rebuild had not reached,
        // here and on synced devices, and one added again and finished while its interrupted row was still here. During
        // an import's last save it left a document without its file (all found 2026-12-24).
        removeWhatCancelledImportsLeft(pausedItems)

        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
    }

    /// Stops the visible queue and records deletion-wins state so iCloud cannot
    /// resurrect the exact discarded work item on another workspace reload.
    @MainActor
    func stopAndDismissIngestionQueue() {
        // Another device's import leaves this screen and goes on there: it is not stopped or retired from here, and the
        // next reload does not bring it back.
        Self.otherDevicesImportsPutAway.formUnion(
            ingestionItems.filter { Self.isAnotherDevicesItem($0) }.map(\.id))
        // Closing the panel doesn't answer for a file that failed: nothing there says it would be given up. The next launch
        // asks about it.
        Self.failuresPutAway += ingestionItems.filter { $0.stage == .failed && isKeptFailure($0) }
            .map { (Self.savedFailure($0), ingestionContexts[$0.id] ?? .userInitiated) }
        let activeItems = ingestionItems.filter { !$0.stage.isTerminal && !Self.isAnotherDevicesItem($0) }
        guard !activeItems.isEmpty else {
            clearRuntimeIngestionQueueState()
            savePersistedIngestionQueueState()
            return
        }

        let activeIds = Set(activeItems.map(\.id))
        let selfHealingContainerIds = Set(
            activeItems.compactMap { item in
                Self.isAutomaticSelfHealingItem(item) ? item.containerId : nil
            })
        recordIngestionQueueTombstones(for: activeItems)
        stopWaitingRebuilds(of: activeItems)
        suppressSelfHealing(for: selfHealingContainerIds)
        if ingestionTask != nil {
            requestedIngestionCancellationIds.formUnion(activeIds)
        }
        cancelIngestionTaskAndSetItAside()

        // Not a rebuild's: its passages are its document's, and a rebuild may be reading its file from that folder.
        let stopped = activeItems.filter { isWaiting($0) }

        // The whole panel is dismissed, so its finished and failed rows go too.
        ingestionItems.removeAll {
            activeIds.contains($0.id) || $0.stage.isTerminal || Self.isAnotherDevicesItem($0)
        }
        ingestionContexts = ingestionContexts.filter { id, _ in !activeIds.contains(id) }
        liveActivityTrackedIngestionIds.subtract(activeIds)
        isProcessing = false
        processingStatus = ""
        // Nothing is paused once the queue is gone (5.7). Left set, it made the next import's end of background time
        // return early in `handleContinuedIngestionExpiration`, so that import was neither set aside nor queued again.
        ingestionPausedByPerson = false
        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
        Log.info(
            "[RAGService] User stopped and dismissed \(activeIds.count) ingestion item(s); automatic self-healing is suppressed for \(selfHealingContainerIds.count) library/libraries",
            category: .ingestion
        )
        let pieces = removeCommittedPieces(of: stopped)
        // Not a rebuild's file, which is its document's own.
        removeImportedCopies(
            of: activeItems.filter { !$0.metrics.isRebuild }.map(\.url), after: pieces ?? ingestionTaskUnwinding)
    }

    /// The app's own copies of files whose imports were stopped, once the import that was running has stopped
    /// reading its file (5.7). "Discard" on interrupted imports always removed them; Stop and dismiss did not, so the
    /// copy stayed in ImportedDocuments with no document, and the same file chosen again came in as "Support
    /// Tickets-2.jsonl" (demo copy of 37330a9 in the iOS 27 Simulator, 2026-10-20). A copy that a stored document or a
    /// queued import still names stays, and so does that of a document deleted a moment ago that Undo can still bring
    /// back: through 5.9 it came back without its file (found 2026-12-24).
    /// - Returns: the removal, for a caller that gives one of these names out again.
    @MainActor
    @discardableResult
    func removeImportedCopies(of urls: [URL], after unwinding: Task<Void, Never>?) -> Task<Void, Never>? {
        let copies = urls.filter(AppSupportPaths.isImportedCopy)
        guard !copies.isEmpty else { return nil }
        return Task { @MainActor [weak self] in
            await unwinding?.value
            self?.removeUnusedCopies(at: copies)
        }
    }

    /// Whether a queue item is this device's to retire for a library deleted here (5.8): it carries this device's lease,
    /// live or run out. A tombstone reaches every device through iCloud's copy of the queue, and the list of deleted
    /// libraries is this device's, so an item never leased or leased by another device is left alone: in memory, on
    /// disk, and without a tombstone.
    nonisolated static func isThisDevicesItem(_ item: IngestionItem, device: String) -> Bool {
        item.leaseOwnerDeviceId == device
    }

    /// Whether a queue item is an import running on another of the person's devices, shown here while it runs
    /// ("Processing on another device"). It is not this device's work: nothing here waits for it, pauses it or stops it.
    nonisolated static func isAnotherDevicesItem(
        _ item: IngestionItem, device: String = WorkspaceSyncService.currentDeviceID()
    ) -> Bool {
        guard let owner = item.leaseOwnerDeviceId, !owner.isEmpty else { return false }
        return owner != device
    }

    /// Another device's imports whose rows the person closed here. They go on there, so they get no tombstone.
    @MainActor static var otherDevicesImportsPutAway: Set<UUID> = []

    /// The other devices importing from a saved queue: each holds the live lease of the file it is on.
    static func otherDevicesAtWork(in items: [IngestionItem], device: String, now: Date) -> Set<String> {
        var devices = Set<String>()
        for item in items where !item.stage.isTerminal && item.hasActiveLease(at: now) {
            if let owner = item.leaseOwnerDeviceId, owner != device { devices.insert(owner) }
        }
        return devices
    }

    /// The other device whose turn a saved waiting import is waiting for, if there is one. Only the file being imported
    /// has a live lease, so the rest of a Mac's import showed here as interrupted imports (found 2026-12-24). An item
    /// 5.9 or earlier queued names no device: in a library that syncs, it goes with the device at work.
    static func deviceAtWork(
        onWaiting item: IngestionItem, among devicesAtWork: Set<String>, libraryIsShared: Bool
    ) -> String? {
        guard item.stage == .queued else { return nil }
        guard let owner = item.leaseOwnerDeviceId, !owner.isEmpty else {
            return libraryIsShared ? devicesAtWork.sorted().first : nil
        }
        return devicesAtWork.contains(owner) ? owner : nil
    }

    /// Removes the waiting imports (queued or paused) of libraries known to be deleted (5.8) that carry this device's
    /// lease (`isThisDevicesItem`), with a tombstone each so iCloud's copy of the queue loses them too. Runs at launch
    /// and on every workspace reload.
    ///
    /// Finished items stay, so a "library deleted" failure stays on screen until the queue prunes it. A file being
    /// imported is left to its import, which fails on its own (`resolveImportLibrary`), and a queued item never leased
    /// fails the same way when the queue reaches it.
    @MainActor
    @discardableResult
    func purgeQueueItemsOfDeletedLibraries(
        knownDeleted: Set<UUID> = ContainerService.deletedContainerIds()
    ) -> Int {
        let listed = Set(containerService.containers.map(\.id))
        let device = WorkspaceSyncService.currentDeviceID()
        let items = ingestionItems.filter { item in
            guard let library = item.containerId, knownDeleted.contains(library), !listed.contains(library),
                !item.stage.isTerminal, item.stage == .queued || item.stage == .paused
            else { return false }
            return Self.isThisDevicesItem(item, device: device)
        }
        guard !items.isEmpty else { return 0 }
        recordIngestionQueueTombstones(for: items)
        let ids = Set(items.map(\.id))
        ingestionItems.removeAll { ids.contains($0.id) }
        finalizeCancelledIngestionTracking(for: Array(ids))
        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
        VerificationJournal.record("queue.deletedLibraryPurged", ["items": "\(items.count)"])
        Log.info("[RAGService] Removed \(items.count) waiting import(s) of deleted libraries", category: .ingestion)
        return items.count
    }

    /// What a queued item that waits for its library says (5.8), and how `resumeImportsWaitingForTheirLibrary` knows it.
    nonisolated static let waitingForLibraryDetail = "Waiting for its library to arrive on this device"

    /// Puts an item whose library isn't on this device yet back in the queue, unleased, to wait (5.8). It names this
    /// device, whose file it is, so no other device takes it off the queue.
    @MainActor
    func returnToQueueToWaitForItsLibrary(id: UUID) {
        guard let index = ingestionItems.firstIndex(where: { $0.id == id }) else { return }
        var item = ingestionItems[index]
        item.stage = .queued
        item.detail = Self.waitingForLibraryDetail
        item.progress = nil
        item.startedAt = nil
        item.errorMessage = nil
        item.clearLease()
        item.leaseOwnerDeviceId = WorkspaceSyncService.currentDeviceID()
        ingestionItems[index] = item
        if importInHand == id { importInHand = nil }
        savePersistedIngestionQueueState()
    }

    /// Starts the queue when an item that waited for its library can now go (5.8): its library is listed. Called on
    /// each workspace reload, which is where a library arriving from iCloud is listed. Only waiting items count: an
    /// item queued again when the background time ran out waits for the app to come back (`queuedForResumeDetail`).
    @MainActor
    func resumeImportsWaitingForTheirLibrary() {
        guard ingestionTask == nil else { return }
        let listed = Set(containerService.containers.map(\.id))
        let ready = ingestionItems.contains { item in
            guard item.stage == .queued, item.detail == Self.waitingForLibraryDetail, let library = item.containerId
            else { return false }
            return listed.contains(library)
        }
        if ready { startIngestionTaskIfNeeded() }
    }

    /// Ends a library's imports before the library is deleted, and takes out what the unfinished ones had stored: their
    /// passages, which nothing else removes (`deleteContainer` leaves the stores), their page checkpoints and the app's
    /// copies of their files. All of it stayed through 5.9 (found 2026-12-24).
    @MainActor
    func cancelAndPurgeIngestion(for containerId: UUID) async {
        // An import set aside may still be in its last save, which would list its document after the library is gone.
        // Its row can be gone already: Discard and X take it out at once.
        await ingestionTaskUnwinding?.value
        await Self.removalsOfPieces?.value
        let unfinished = ingestionItems.filter {
            $0.containerId == containerId && !$0.stage.isTerminal && !$0.metrics.isRebuild && !Self.isAnotherDevicesItem($0)
        }
        await endImports(ofLibrary: containerId)
        for item in unfinished { await removeStoredPieces(of: item)?.value }
        removeImportedCopies(of: unfinished.map(\.url), after: ingestionTaskUnwinding)
    }

    @MainActor
    private func endImports(ofLibrary containerId: UUID) async {
        let matchingItems = ingestionItems.filter { $0.containerId == containerId }
        guard !matchingItems.isEmpty else { return }
        recordIngestionQueueTombstones(for: matchingItems)
        suppressSelfHealing(for: [containerId])

        let immediateRemovalIds = Set(
            matchingItems
                // Nothing here runs another device's import, so nothing here would ever end it: through 5.9 deleting its
                // library waited for it, and with it this device's own queue (2026-12-24).
                .filter {
                    ($0.stage == .queued && $0.id != importInHand) || $0.stage == .paused || $0.stage.isTerminal
                        || Self.isAnotherDevicesItem($0)
                }
                .map(\.id)
        )

        if !immediateRemovalIds.isEmpty {
            ingestionItems.removeAll { immediateRemovalIds.contains($0.id) }
            finalizeCancelledIngestionTracking(for: Array(immediateRemovalIds))
        }

        let activeIds =
            matchingItems
            .filter { !immediateRemovalIds.contains($0.id) }
            .map(\.id)

        guard !activeIds.isEmpty else {
            savePersistedIngestionQueueState()
            syncIngestionLiveActivity()
            return
        }

        requestedIngestionCancellationIds.formUnion(activeIds)
        // A rebuild is not the queue's task. Through 5.9 deleting a library while it was being rebuilt also stopped an
        // import into another one (found 2026-12-24).
        if matchingItems.contains(where: { activeIds.contains($0.id) && !$0.metrics.isRebuild }) { ingestionTask?.cancel() }

        _ = await waitForIngestionCompletion(ids: activeIds)

        let settledIds =
            ingestionItems
            .filter { activeIds.contains($0.id) }
            .map(\.id)
        ingestionItems.removeAll { activeIds.contains($0.id) }
        finalizeCancelledIngestionTracking(for: settledIds)
        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
    }

    private func runIngestionLoop(loopID: Int) async {
        await MainActor.run { self.isProcessing = true }

        while true {
            guard let next = await MainActor.run(body: { self.nextQueuedIngestionItem(orEndingLoop: loopID) }) else { return }
            if Task.isCancelled {
                // Stopped before this file began.
                await MainActor.run {
                    if self.isIngestionCancellationRequested(next.id) { self.removeStoredPieces(of: next) }
                    self.endCancelledIngestionLoop(loopID, at: next.id)
                }
                return
            }
            let context = await MainActor.run { self.ingestionContexts[next.id] ?? .userInitiated }
            do {
                try await addDocument(
                    at: next.url,
                    context: context,
                    trackingId: next.id,
                    manageProcessingState: false,
                    containerId: next.containerId
                )
                if Task.isCancelled {
                    // The person's Cancel can land while the file is being stored, which then finishes. The rest of the
                    // queue goes on, as after any Cancel (through 5.9 it stayed at Queued).
                    await MainActor.run { self.endCancelledIngestionLoop(loopID, at: next.id) }
                    return
                }
            } catch let error where error is CancellationError || Task.isCancelled {
                // Any error thrown once the task is cancelled is the cancellation, whatever a
                // layer below has dressed it as. An import that was stopped is never "failed".
                await MainActor.run { self.endCancelledIngestionLoop(loopID, at: next.id, unfinished: true) }
                return
            } catch RAGServiceError.importLibraryNotHereYet {
                // Its library isn't on this device yet (5.8): the item waits, queued and marked, and the next reload
                // that lists the library starts it (`resumeImportsWaitingForTheirLibrary`). `nextQueuedIngestionItem`
                // passes a marked item over until then, so this loop doesn't take it again.
                let ended = await MainActor.run {
                    guard !self.isIngestionCancellationRequested(next.id) else {
                        self.endCancelledIngestionLoop(loopID, at: next.id)
                        return true
                    }
                    self.returnToQueueToWaitForItsLibrary(id: next.id)
                    return false
                }
                if ended { return }
            } catch {
                await MainActor.run {
                    self.markIngestionFailed(id: next.id, error: error)
                }
            }
        }
    }

    /// Ends a loop whose task was cancelled, in one step, so a Cancel on the next file can't land in between. Set aside
    /// (a pause, a stop, the end of the background time), the queue waits for the person or the app. After the person's
    /// Cancel the rest of the queue goes on.
    /// - Parameter unfinished: the file at hand was given up part-way.
    @MainActor
    private func endCancelledIngestionLoop(_ loopID: Int, at id: UUID, unfinished: Bool = false) {
        let cancelled = handleUserRequestedIngestionCancellation(activeItemId: id)
        // Not when a later loop has been started: the items are queued for it.
        if unfinished, !cancelled, ingestionLoopID == loopID { handleContinuedIngestionExpiration() }
        endIngestionLoop(loopID, startsAgain: cancelled || ingestionTask != nil)
    }

    /// The next file to import. When none is waiting, the loop ends in this same step. Through 5.9 it ended in a later
    /// one, and a file added between the two saw a loop still running: nothing started it, and it stayed at "Queued"
    /// until something else started the queue (found 2026-12-24).
    @MainActor
    private func nextQueuedIngestionItem(orEndingLoop loopID: Int) -> IngestionItem? {
        if let next = nextQueuedIngestionItem() {
            importInHand = next.id
            return next
        }
        endIngestionLoop(loopID, startsAgain: false)
        return nil
    }

    @MainActor
    private func endIngestionLoop(_ loopID: Int, startsAgain: Bool) {
        // A loop that was cancelled and set aside may end after a later one was started.
        // The queue's task is the later loop's then, and this one must not clear it.
        let isLatestLoop = ingestionLoopID == loopID
        isProcessing = false
        processingStatus = ""
        if isLatestLoop {
            ingestionTask = nil
            importInHand = nil
        }
        suppressProcessingSummary = false
        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
        pruneCompletedIngestionItems()
        kickPendingReembedIfNeeded()
        runDeferredEnrichmentsIfNeeded()
        if isLatestLoop, startsAgain,
            ingestionItems.contains(where: { $0.stage == .queued && !$0.metrics.isRebuild })
        {
            startIngestionTaskIfNeeded()
        }
    }

    @MainActor
    func enqueuePendingReembed(containerId: UUID) {
        pendingReembedContainerIds.insert(containerId)
        kickPendingReembedIfNeeded()
    }

    /// If we have queued re-embed work and the app is idle, run it.
    /// This prevents leaving a library with an empty index after a provider/dimension fallback.
    @MainActor
    func kickPendingReembedIfNeeded() {
        guard !suppressReembedKicks else { return }  // Suppress during onboarding
        guard !isProcessing else { return }
        guard pendingReembedTask == nil else { return }
        guard !pendingReembedContainerIds.isEmpty else { return }

        // The first is noted before the task starts: until then a health check finds the library on no list and with no
        // rows. The others stay on the list until their turn. Noted all at once, one whose turn hadn't come held up the
        // person's own Rebuild, which then ran after it as a second one (found 2026-12-25).
        let libraries = pendingReembedContainerIds
        let first = nextPendingReembed(among: libraries)

        pendingReembedTask = Task(priority: .utility) { [weak self] in
            defer { if let first { RAGService.endRebuild(first.rebuild) } }  // Also when the engine is gone.
            guard let self else { return }
            var left = libraries
            var turn = first
            while !Task.isCancelled {
                if let (id, rebuild, askedByPerson) = turn {
                    left.remove(id)
                    defer { RAGService.endRebuild(rebuild) }
                    do {
                        try await self.reembedDocuments(in: id, askedByPerson: askedByPerson, rebuild: rebuild)
                    } catch {
                        Log.error(
                            "[RAGService] Deferred re-embed failed for container \(id): \(error)", category: .embedding)
                        // An import that holds the library's files stops it before it has a row, and nothing else offers it.
                        if !(error is CancellationError) { self.librariesNeedingIndexRebuild.insert(id) }
                    }
                }
                left.formIntersection(self.pendingReembedContainerIds)
                // Not once cancelled: a library noted as being rebuilt here would never be let go.
                guard !left.isEmpty, !Task.isCancelled else { break }
                turn = self.nextPendingReembed(among: left)
                if turn == nil { try? await Task.sleep(for: .milliseconds(250)) }
            }
            // Cancelled, it isn't the task on record any more.
            guard !Task.isCancelled else { return }
            self.pendingReembedTask = nil
            // If anything queued up while we were running, kick again.
            self.kickPendingReembedIfNeeded()
        }
    }

    /// Takes a library off the list and notes that it's being rebuilt. Nil while each of them is being rebuilt already. A
    /// Rebuild waiting for the same library is done by this one, which covers every document with its settings of now.
    @MainActor
    private func nextPendingReembed(among libraries: Set<UUID>) -> (library: UUID, rebuild: UUID, askedByPerson: Bool)? {
        guard
            let library = libraries.first(where: { pendingReembedContainerIds.contains($0) && !Self.isBeingRebuilt($0) })
        else { return nil }
        let rebuild = UUID()
        _ = Self.beginRebuild(rebuild, of: library)
        pendingReembedContainerIds.remove(library)
        return (library, rebuild, takeOffWaitingRebuilds(library))
    }

    /// Stops the rebuilds still to come of the libraries whose rebuild was stopped, whoever asked for them. The banner
    /// offers each. Only the app's own repairs were taken off, so a Rebuild the person had asked for began right after
    /// their Stop (found 2026-12-25).
    @MainActor
    private func stopWaitingRebuilds(of stopped: [IngestionItem]) {
        for library in Set(stopped.filter(\.metrics.isRebuild).compactMap(\.containerId)) {
            if pendingReembedContainerIds.remove(library) != nil {
                oweNewSettings(in: library)
            } else if !pendingSelfHealingContainerIds.contains(library) {
                continue
            }
            takeOffWaitingRebuilds(library)
            librariesNeedingIndexRebuild.insert(library)
        }
    }

    /// Start suppressing automatic reembed kicks (call before batch onboarding import)
    @MainActor
    func beginOnboardingBatch() {
        suppressReembedKicks = true
        Log.info("[RAGService] Suppressing reembed kicks for onboarding batch", category: .ingestion)
    }

    /// Clear any pending reembed operations (used after onboarding to prevent unnecessary rebuilds)
    @MainActor
    func clearPendingReembeds() {
        suppressReembedKicks = false  // Re-enable kicks
        pendingReembedContainerIds.removeAll()
        pendingReembedTask?.cancel()
        pendingReembedTask = nil
        Log.info("[RAGService] Cleared pending reembed queue", category: .ingestion)
    }

    @MainActor
    private func nextQueuedIngestionItem() -> IngestionItem? {
        let now = Date()
        let currentDeviceID = WorkspaceSyncService.currentDeviceID()
        let listed = Set(containerService.containers.map(\.id))
        let deleted = ContainerService.deletedContainerIds()
        guard
            let index = ingestionItems.firstIndex(where: { item in
                // A rebuild's items are worked by the rebuild itself (`reembedDocuments`), not by this queue (5.8):
                // taken here, a rebuild's document was imported as a new file, skipped as already imported, and its
                // item marked done while the rebuild still waited on it.
                guard item.stage == .queued, !item.metrics.isRebuild else { return false }
                // An item already found waiting for its library (5.8, `returnToQueueToWaitForItsLibrary`) is passed over
                // until the library is listed; once it is deleted here instead, it is taken, and fails.
                if item.detail == Self.waitingForLibraryDetail, let library = item.containerId, !listed.contains(library),
                    !deleted.contains(library)
                {
                    return false
                }
                guard !Self.isAnotherDevicesItem(item, device: currentDeviceID) else { return false }
                return !item.hasActiveLease(at: now) || item.isLeased(to: currentDeviceID, at: now)
            })
        else {
            return nil
        }

        var item = ingestionItems[index]
        item.claimLease(ownerDeviceId: currentDeviceID, duration: Self.ingestionLeaseDuration, now: now)
        ingestionItems[index] = item
        savePersistedIngestionQueueState()
        return item
    }

    @MainActor
    func removeIngestionItem(id: UUID?) {
        guard let id else { return }
        ingestionItems.removeAll { $0.id == id }
    }

    @MainActor
    func updateIngestionItem(
        id: UUID?,
        filename: String,
        stage: IngestionStage,
        detail: String,
        progress: Double? = nil,
        errorMessage: String? = nil,
        savesQueue: Bool = true,
        metricsUpdate: ((inout PipelineMetrics) -> Void)? = nil
    ) {
        // A file the person paused stays paused until Continue, Discard or its own Cancel (5.7). The task the pause
        // cancelled runs on to its next cancellation check, and its progress can land after the pause: on
        // 2026-10-16, in the Simulator, "Storing" replaced "Paused" on a file whose embedding had just finished, and
        // Continue, which takes the paused files, left that one at "Storing" with nothing importing it. An end still
        // lands: a store that finished before the check put the file in the library, and Cancel on a paused file
        // ends it through here.
        if let id, let index = ingestionItems.firstIndex(where: { $0.id == id }),
            ingestionItems[index].stage == .paused, stage != .paused, !stage.isTerminal
        {
            return
        }
        // Progress keeps coming for a rebuild's document that finishes after Pause or Cancel; the row keeps saying so.
        let finishesFirst = !stage.isTerminal && id.flatMap { Self.rebuildsInHand[$0] }?.finishesFirst == true
        let detail = finishesFirst ? Self.finishesDocumentFirstDetail : detail
        processingStatus = "\(filename) • \(detail)"
        guard let id, let index = ingestionItems.firstIndex(where: { $0.id == id }) else { return }

        // Haptic feedback for stage transitions
        let oldStage = ingestionItems[index].stage
        if oldStage != stage {
            triggerIngestionHaptic(for: stage, item: id)
            // Each stage a file reaches, with its type and the time since it started (5.8). No file name.
            VerificationJournal.record(
                "import.stage",
                stage == .failed ? .failed : stage == .cancelled ? .cancelled : stage == .complete ? .ok : .info,
                durationMs: ingestionItems[index].startedAt.map { Date().timeIntervalSince($0) * 1000 },
                Self.importStageFields(
                    ["item": VerificationJournal.anon(id), "from": oldStage.rawValue, "to": stage.rawValue,
                        "type": ingestionItems[index].url.pathExtension.lowercased(),
                        "background": "\(Self.appIsInBackground)",
                        "rebuild": "\(ingestionItems[index].metrics.isRebuild)"],
                    url: ingestionItems[index].url,
                    othersInLibrary: stage == .complete
                        ? documentsForContainer(ingestionItems[index].containerId ?? containerService.activeContainerId).count : nil))
        }

        var item = ingestionItems[index]
        let currentDeviceID = WorkspaceSyncService.currentDeviceID()
        item.stage = stage
        item.detail = detail
        item.progress = progress

        let event = IngestionEvent(
            stage: stage,
            title: stage.displayName,
            detail: detail
        )

        if let lastEvent = item.events.last, lastEvent.stage == stage && lastEvent.detail == detail {
            // Prevent duplicate events for pure progress updates
        } else {
            item.events.append(event)
            // Limit event history to prevent OOM / unbounded UI rendering for massive documents
            if item.events.count > 100 {
                item.events.removeFirst(item.events.count - 100)
            }
        }

        if item.startedAt == nil, stage != .queued && stage != .paused {
            item.startedAt = Date()
        }
        if stage.isTerminal {
            item.finishedAt = Date()
            if let startedAt = item.startedAt {
                item.metrics.totalTimeMs = Int(Date().timeIntervalSince(startedAt) * 1000)
            }
            item.clearLease()
        } else if stage == .queued || stage == .paused {
            // No lease, but still this device's: its file may be on no other.
            item.clearLease()
            item.leaseOwnerDeviceId = currentDeviceID
        } else {
            item.claimLease(ownerDeviceId: currentDeviceID, duration: Self.ingestionLeaseDuration)
        }
        if let errorMessage {
            item.errorMessage = errorMessage
        }
        if let metricsUpdate {
            metricsUpdate(&item.metrics)
        }
        ingestionItems[index] = item
        // Before the queue is saved without it: until then a later launch still knows the import.
        if stage == .complete, oldStage != .complete, !item.metrics.isRebuild { Self.importEnded?(item.url, nil) }
        // The queue file is in the workspace, which iCloud may be syncing, and it is written with
        // file coordination on the main actor. A caller that reports progress every few seconds
        // (the passages of a piece as they are embedded) leaves the file alone; what it reports
        // is not needed to continue.
        //
        // A change of stage, an end, or a pause is saved at once. Progress within a stage is saved at most once every
        // two seconds (5.9): on a scanned PDF it came two to six times a page, and each save encoded the whole queue,
        // every item with up to 100 log lines, and wrote it with file coordination on the main thread. A file stopped
        // between two saves resumes from its page checkpoints, which are written on their own.
        if savesQueue {
            if oldStage != stage || stage.isTerminal || stage == .paused || stage == .queued {
                queueSaveCoalescer.cancel()
                savePersistedIngestionQueueState()
            } else {
                queueSaveCoalescer.schedule { [weak self] in self?.savePersistedIngestionQueueState() }
            }
        }
        let importItems = currentImportItems
        let importFraction = ImportProgress.fraction(of: importItems)
        IngestionRuntimeBridge.shared.updateContinuedIngestionProgress(
            title: ImportProgress.title(of: importItems),
            subtitle: "\(filename) • \(stage.displayName)",
            fraction: importFraction
        )
        // Each whole-percent change of what the system's background task is told (5.8), so a journal shows whether
        // the import's progress moved while the app was in the background. No file name.
        let importPercent = Int((importFraction * 100).rounded())
        if importPercent != ImportProgressJournal.lastPercent {
            ImportProgressJournal.lastPercent = importPercent
            VerificationJournal.record(
                "import.progress",
                ["percent": "\(importPercent)", "stage": stage.rawValue, "item": VerificationJournal.anon(id),
                    "background": "\(Self.appIsInBackground)"])
        }
        syncIngestionLiveActivity()
    }

    /// One haptic per file, not one per stage of every file (5.8): a tick as each file goes in, the ingested
    /// haptic when the last file in the queue finishes, and a warning when one fails.
    @MainActor
    private func triggerIngestionHaptic(for stage: IngestionStage, item id: UUID) {
        switch stage {
        case .complete:
            let othersInFlight = ingestionItems.contains {
                $0.id != id && !$0.stage.isTerminal && $0.stage != .paused && !Self.isAnotherDevicesItem($0)
            }
            if othersInFlight { DSHaptics.tick() } else { DSHaptics.documentIngested() }
        case .failed:
            DSHaptics.warning()
        default:
            break
        }
    }

    /// Told when an import ends: its file, and why when it failed. The app's screens set it, since what they keep for a
    /// file until then is theirs (`ImportedFileStaging.importEnded`).
    @MainActor static var importEnded: ((URL, (any Error)?) -> Void)?

    @MainActor
    private func markIngestionFailed(id: UUID, error: Error) {
        if let item = ingestionItems.first(where: { $0.id == id }) {
            Self.importEnded?(item.url, error)
            updateIngestionItem(
                id: id,
                filename: item.filename,
                stage: .failed,
                detail: "Failed",
                errorMessage: error.localizedDescription
            )
        }
    }

    @MainActor
    private func handleUserRequestedIngestionCancellation(activeItemId: UUID) -> Bool {
        // A request for a rebuild's document is the rebuild's to read (`reembedDocuments`), and stays until the rebuild
        // ends, after its document has finished too.
        let rebuildIds = ingestionItems.filter { $0.metrics.isRebuild }.map(\.id)
        let idsToFinalize = requestedIngestionCancellationIds.subtracting(rebuildIds)
        guard !idsToFinalize.isEmpty else { return false }
        requestedIngestionCancellationIds.subtract(idsToFinalize)

        // The import has often marked its row Cancelled itself by now (`addDocument`), and its copy still has to go.
        if idsToFinalize.contains(activeItemId),
            let activeItem = ingestionItems.first(where: {
                $0.id == activeItemId && (!$0.stage.isTerminal || $0.stage == .cancelled)
            })
        {
            if !activeItem.stage.isTerminal {
                updateIngestionItem(
                    id: activeItemId,
                    filename: activeItem.filename,
                    stage: .cancelled,
                    detail: "Cancelled"
                )
            }
            removeWhatCancelledImportsLeft([activeItem])
        }

        finalizeCancelledIngestionTracking(for: Array(idsToFinalize))
        pruneCompletedIngestionItems()
        return true
    }

    @MainActor
    private func finalizeCancelledIngestionTracking(for ids: [UUID]) {
        guard !ids.isEmpty else { return }

        let idSet = Set(ids)
        ingestionContexts = ingestionContexts.filter { key, _ in !idSet.contains(key) }
        liveActivityTrackedIngestionIds.subtract(idSet)
        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
    }

    private func waitForIngestionCompletion(ids: [UUID]) async -> IngestionBatchResult {
        guard !ids.isEmpty else {
            return IngestionBatchResult(
                successCount: 0,
                failureCount: 0,
                totalCount: 0,
                completedIds: []
            )
        }
        // A set, and five looks a second: 500 queued files were compared with 500 ids twenty times a second on the main
        // thread.
        let ids = Set(ids)
        while true {
            if Task.isCancelled {
                let snapshot = await MainActor.run {
                    ingestionItems.filter { ids.contains($0.id) }
                }
                return IngestionBatchResult(
                    successCount: snapshot.filter { $0.stage == .complete }.count,
                    failureCount: snapshot.filter { !$0.stage.isTerminal }.count,
                    totalCount: snapshot.count,
                    completedIds: snapshot.filter { $0.stage.isTerminal }.map(\.id)
                )
            }
            let snapshot = await MainActor.run {
                ingestionItems.filter { ids.contains($0.id) }
            }
            // A file that waits for a library this device doesn't list yet won't end here.
            let allDone = await MainActor.run {
                snapshot.allSatisfy { $0.stage.isTerminal || self.waitsForItsLibrary($0) }
            }
            if allDone {
                let successCount = snapshot.filter { $0.stage == .complete }.count
                let failureCount = snapshot.filter { $0.stage == .failed }.count
                return IngestionBatchResult(
                    successCount: successCount,
                    failureCount: failureCount,
                    totalCount: snapshot.count,
                    completedIds: snapshot.filter { $0.stage.isTerminal }.map(\.id)
                )
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// The import the person is watching: the documents they started that the Live Activity follows,
    /// finished ones included until the whole import has finished, or every document in the queue
    /// when none is followed (an import resumed in the background), without those that failed in an
    /// earlier import. The background task, the Live Activity and "Check Import Status" all count this
    /// list (`ImportProgress`), so a document
    /// finished in an earlier import and not yet cleared from the queue is not counted as done.
    @MainActor
    var currentImportItems: [IngestionItem] {
        let followed = ingestionItems.filter { liveActivityTrackedIngestionIds.contains($0.id) }
        guard followed.isEmpty else { return followed }
        let current = ingestionItems.filter { !Self.failedInEarlierImports.contains($0.id) }
        return current.isEmpty ? ingestionItems : current
    }

    /// Files that failed in an import before the latest one, whose rows are still on screen.
    @MainActor static var failedInEarlierImports: Set<UUID> = []

    /// Clears the finished rows once nothing is importing. A failed file stays until the person dismisses the panel: the
    /// notification says to open the app to see which file failed, and through 5.9 its row was gone 4 seconds after the
    /// import ended (found 2026-12-24).
    @MainActor
    func pruneCompletedIngestionItems(delay: TimeInterval = 4.0) {
        guard ingestionItems.contains(where: { $0.stage.isTerminal && $0.stage != .failed }) else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            await MainActor.run { [weak self] in
                guard let self else { return }
                let hasActive = self.ingestionItems.contains {
                    !$0.stage.isTerminal && !Self.isAnotherDevicesItem($0)
                }
                if hasActive { return }
                self.ingestionItems.removeAll { $0.stage.isTerminal && $0.stage != .failed }
                self.ingestionContexts = self.ingestionContexts.filter { key, _ in
                    self.ingestionItems.contains(where: { $0.id == key })
                }
                self.liveActivityTrackedIngestionIds = self.liveActivityTrackedIngestionIds.filter { trackedId in
                    self.ingestionItems.contains(where: { $0.id == trackedId })
                }
                self.syncIngestionLiveActivity()
                self.savePersistedIngestionQueueState()
            }
        }
    }

    @MainActor
    func syncIngestionLiveActivity() {
        let trackedSnapshot = ingestionItems.filter { liveActivityTrackedIngestionIds.contains($0.id) }
        let containerName = containerService.activeContainer?.name
        if !trackedSnapshot.isEmpty, trackedSnapshot.allSatisfy({ $0.stage.isTerminal }) {
            let success = trackedSnapshot.allSatisfy { $0.stage == .complete }
            IngestionRuntimeBridge.shared.finishLiveActivity(items: trackedSnapshot, containerName: containerName)
            IngestionRuntimeBridge.shared.completeUserInitiatedIngestion(
                success: success,
                stoppedByPerson: !trackedSnapshot.contains { $0.stage == .failed }
                    && trackedSnapshot.contains { $0.stage == .cancelled })
            liveActivityTrackedIngestionIds.removeAll()
            return
        }

        // A document that has finished stays tracked until the whole import has (5.7). Through 5.6
        // it was dropped as it finished, so the Live Activity counted only what was left: three
        // documents read 0/3, then 0/2, then 0/1, and its bar went back as each one ended.
        liveActivityTrackedIngestionIds = liveActivityTrackedIngestionIds.filter { trackedId in
            ingestionItems.contains { $0.id == trackedId }
        }

        let trackedItems = ingestionItems.filter { liveActivityTrackedIngestionIds.contains($0.id) }
        if trackedItems.isEmpty {
            IngestionRuntimeBridge.shared.endLiveActivity()
        } else {
            IngestionRuntimeBridge.shared.syncLiveActivity(items: trackedItems, containerName: containerName)
        }
    }

}

/// The last import percent the journal recorded (`updateIngestionItem`, 5.8).
@MainActor
enum ImportProgressJournal {
    static var lastPercent = -1
}

/// Gathers the progress updates of an import into one save of the queue every two seconds (5.9,
/// `RAGService.updateIngestionItem`). A save that a change of stage makes at once cancels the one waiting. One per
/// engine, so one engine's change of stage never cancels another's waiting save.
@MainActor
final class IngestionQueueSaveCoalescer {
    nonisolated static let interval: Duration = .seconds(2)
    private var pending: Task<Void, Never>?
    /// The save the waiting task runs: always the latest one asked for.
    private var latestSave: (@MainActor () -> Void)?

    nonisolated init() {}

    var isPending: Bool { pending != nil }

    func schedule(_ save: @escaping @MainActor () -> Void) {
        latestSave = save
        guard pending == nil else { return }
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.interval)
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            let save = self.latestSave
            self.latestSave = nil
            save?()
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        latestSave = nil
    }
}
