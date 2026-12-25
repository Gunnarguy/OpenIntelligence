//
//  DocumentLibraryView+Actions.swift
//  OpenIntelligence
//
//  Part of DocumentLibraryView, moved from DocumentLibraryView.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import AppIntents
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

extension DocumentLibraryView {
    /// Launches the file picker if the user still has document quota remaining.
    ///
    /// macOS opens `NSOpenPanel` directly rather than presenting `DocumentPicker`
    /// in a sheet. A sheet would stack two windows for one action, and its
    /// `onAppear` runs inside a CATransaction commit, where AppKit refuses to
    /// start a modal panel at all.
    @MainActor
    func presentDocumentPickerOrUpgrade() {
        let allowed = entitlementStore.canAddDocument(currentCount: ragService.countedDocumentCount)
        // What the plan counted when Add was asked for (5.8 journal): row "The app's guides take three of a free
        // plan's five documents".
        VerificationJournal.record(
            "plan.documentCheck",
            ["counted": "\(ragService.countedDocumentCount)", "limit": "\(entitlementStore.documentLimit)",
                "unlimited": "\(entitlementStore.hasUnlimitedDocuments)", "allowed": "\(allowed)"])
        guard allowed else {
            presentPlanSheet(for: .documentLimit)
            return
        }
        #if os(macOS)
        let room = folderFileRoom
        let library = libraryForNewFiles
        MacDocumentImportPanel.present(folderFileLimit: room) { staged in
            if let staged { takeStaged(staged, folderLimit: room, into: library) }
        }
        #else
        showingFilePicker = true
        #endif
    }

    /// Imports files dragged from Finder onto the library.
    ///
    /// Drops hand back the file's original location, so they take the same
    /// copy-into-workspace path as the open panel rather than being referenced
    /// in place. Returns `false` when nothing usable was dropped, which is what
    /// makes the system play the standard rejection animation.
    @MainActor
    @discardableResult
    func handleDroppedFiles(_ urls: [URL]) -> Bool {
        Tour.used(.dragAndDrop)
        // A folder is not a document: it brings in the files inside it that the app imports, through
        // its subfolders (5.7). Through 5.6 a dropped folder was filtered out here and refused.
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return false }

        guard entitlementStore.canAddDocument(currentCount: ragService.countedDocumentCount) else {
            presentPlanSheet(for: .documentLimit)
            return false
        }

        let room = folderFileRoom
        #if os(macOS)
            // Copied off the main actor, so the window keeps working while files still in iCloud are downloaded.
            let library = libraryForNewFiles
            Task { @MainActor in
                let staged = await ImportedFileStaging.stageExpandingFoldersOffMainActor(
                    fileURLs, limit: room, via: "drop")
                takeStaged(staged, folderLimit: room, into: library)
            }
            return true
        #else
            // Copied before returning: the access a drop gives is only certain until then.
            let staged = ImportedFileStaging.copyIntoWorkspaceExpandingFolders(fileURLs, limit: room, via: "drop")
            takeStaged(staged, folderLimit: room)
            return !staged.files.isEmpty
        #endif
    }

    /// Runs the import review on what was copied in and says what wasn't: in the review's own alert when it needs one,
    /// since only one alert can be up at a time, and in an alert of its own otherwise. `library` is the one that was open
    /// when the files were chosen, or nil for the open one.
    @MainActor
    func takeStaged(_ staged: ImportedFileStaging.Staged, folderLimit: Int = 500, into library: UUID? = nil) {
        let shortfall = staged.shortfall(folderLimit: folderLimit)
        if staged.files.isEmpty {
            show(DocumentsNotice(title: "Nothing Was Added", detail: shortfall.joined(separator: "\n\n")))
        } else {
            reviewAndEnqueueDocuments(staged.files, into: library, notAdded: shortfall)
        }
    }

    /// Shows a notice, or keeps it until the alert on screen has been answered.
    @MainActor
    func show(_ next: DocumentsNotice) {
        if documentsAlertIsUp {
            waitingAlerts.append(.notice(next))
            showNextWaitingAlert()
        } else {
            notice = next
        }
    }

    /// Shows what has waited longest, if the alert before it has closed. An alert set while another is closing is often
    /// missed, as with the new library's storage question, hence the short wait.
    @MainActor
    func showNextWaitingAlert() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            guard !waitingAlerts.isEmpty, !showingImportReview, notice == nil else { return }
            // A review that closed with no answer still holds its files, so it's asked again first.
            guard pendingImportReview == nil else {
                showingImportReview = true
                return
            }
            switch waitingAlerts.removeFirst() {
            case .notice(let next):
                notice = next
            case .review(let files, let library, let notAdded):
                reviewAndEnqueueDocuments(files, into: library, notAdded: notAdded)
            }
        }
    }

    /// Files another app handed over, already copied into the app. They get the same plan check
    /// and import review as a picked or dropped file. When the plan has no room they wait in the import panel, since a scan
    /// has no other copy (`RAGService.keepUntilThereIsRoom`). A file "Open in" handed over has its viewing copy, which is
    /// shown again at a later launch, so its copy here goes.
    @MainActor
    func importOpenedFiles(_ staged: [URL], into library: UUID? = nil, notAdded: [String] = []) {
        guard !staged.isEmpty else { return }
        guard entitlementStore.canAddDocument(currentCount: ragService.countedDocumentCount) else {
            let shownAgain = staged.filter { !ImportedFileStaging.viewingCopies(behind: [$0]).isEmpty }
            let waiting = staged.filter { !shownAgain.contains($0) }
            shownAgain.forEach { try? FileManager.default.removeItem(at: $0) }
            ImportedFileStaging.release(waiting)
            ragService.keepUntilThereIsRoom(waiting, containerId: library ?? libraryForNewFiles)
            presentPlanSheet(for: waiting.isEmpty ? .documentLimit : .filesWaitingForRoom)
            return
        }
        reviewAndEnqueueDocuments(staged, into: library, notAdded: notAdded)
    }

    /// Files "Open in" handed over: the plan check first, as for any import, then the viewer. Files
    /// that come while it is open join it. With no room the copies stay, since one can be the only copy on the device,
    /// and a later launch with room shows them again (`ImportedFileStaging.leftFromAnEarlierRun`).
    @MainActor
    func showOpenedFiles(_ staged: [URL]) {
        guard entitlementStore.canAddDocument(currentCount: ragService.countedDocumentCount) else {
            presentPlanSheet(for: .documentLimit)
            return
        }
        var files = openedFiles
        for file in staged where !files.contains(file) { files.append(file) }
        openedFiles = files
        showingOpenedFiles = true
    }

    /// When the viewer closes: Add to Library copies the files into the library's folder and runs the
    /// usual import review on them; Don't Add removes the app's copies. Either is about the files that were on screen,
    /// and one that came while the viewer was closing is shown next. Each viewing copy is kept until its own file is in
    /// the library (`ImportedFileStaging.importEnded`), so nothing is lost.
    @MainActor
    func finishOpenedFiles() {
        let files = OpenedFilesSheet.takeAnswered(from: openedFiles)
        let add = addOpenedFiles
        let library = openedFilesLibraryId
        guard !files.isEmpty else {
            // Closed with nothing tapped: the copies stay, and a later launch shows them again.
            if !showingOpenedFiles { openedFiles = [] }
            return
        }
        let later = openedFiles.filter { !files.contains($0) }
        openedFiles = []
        showingOpenedFiles = false
        addOpenedFiles = false
        openedFilesLibraryId = nil
        if !add { ImportedFileStaging.discardViewingCopies(files) }
        guard add || !later.isEmpty else { return }
        Task { @MainActor in
            if add { await addOpened(files, to: library) }
            guard !later.isEmpty else { return }
            // The review of what was added is an alert, and the viewer can't open over one.
            while documentsAlertIsUp { try? await Task.sleep(for: .milliseconds(300)) }
            showOpenedFiles(later)
        }
    }

    @MainActor
    private func addOpened(_ files: [URL], to library: UUID?) async {
        // What an earlier Add left of them, when the app closed before the queue had them or their import failed. With it
        // there, the same file came in as "Report-2.pdf". One a document or the queue uses stays.
        let leftBehind = files.compactMap { ImportedFileStaging.workspaceFile(madeFrom: $0) }
        // One whose review never ended is still dated ahead, which keeps it (`removeUnusedCopies`).
        ImportedFileStaging.release(leftBehind)
        await ragService.removeImportedCopies(of: leftBehind, after: nil)?.value
        let staged = await ImportedFileStaging.stageOpened(files)
        if !staged.failures.isEmpty {
            Log.error(
                "[OpenIn] \(staged.failures.count) opened file(s) could not be copied into the library; the copies are kept",
                category: .ingestion)
        }
        if staged.files.isEmpty {
            takeStaged(staged)
        } else {
            importOpenedFiles(staged.files, into: library, notAdded: staged.shortfall(folderLimit: 500))
        }
    }

    /// Opened files an import review ended without: the viewer asks about them again, so each is added or refused. Left
    /// unasked, they came back at every launch.
    @MainActor
    private func askAgain(about files: [URL]) {
        guard !files.isEmpty else { return }
        Task { @MainActor in
            // Once at least: a sheet set while the review is still closing can be missed, as an alert is, and an alert
            // that waited behind the review comes first.
            repeat { try? await Task.sleep(for: .milliseconds(300)) } while documentsAlertIsUp
            showOpenedFiles(files)
        }
    }

    /// Ingests a picked document and unlocks the onboarding step once any content exists.
    private func enqueueDocumentIngestion(_ urls: [URL], into library: UUID? = nil) {
        guard !urls.isEmpty else { return }
        DSHaptics.drop()  // Files dropped/selected feedback
        ImportedFileStaging.release(urls)
        // An opened file that fails is shown again from its viewing copy.
        let opened = zip(urls, ragService.enqueueDocuments(urls, containerId: library)).filter {
            !ImportedFileStaging.viewingCopies(behind: [$0.0]).isEmpty
        }
        RAGService.importsWithAnotherCopy.formUnion(opened.map(\.1))
        Task { @MainActor in
            onboardingStore.markSamplesImported()
        }
    }

    /// `notAdded` says which files of the same choice or drop couldn't be brought in, if any.
    @MainActor
    func reviewAndEnqueueDocuments(_ urls: [URL], into library: UUID? = nil, notAdded: [String] = []) {
        guard !urls.isEmpty else { return }

        let review = DocumentImportReview(urls: urls, notAdded: notAdded)
        if review.needsReview {
            ImportedFileStaging.hold(urls)
            guard !documentsAlertIsUp else {
                waitingAlerts.append(.review(files: urls, library: library ?? libraryForNewFiles, notAdded: notAdded))
                showNextWaitingAlert()
                return
            }
            pendingImportURLs = urls
            pendingImportLibraryId = library
            pendingImportReview = review
            showingImportReview = true
            return
        }

        enqueueDocumentIngestion(urls, into: library)
        if !notAdded.isEmpty {
            show(DocumentsNotice(title: "Some Files Weren't Added", detail: notAdded.joined(separator: "\n\n")))
        }
    }

    /// Imports the reviewed files that can be read. The copies of the others, which the review said are left out, go, as
    /// Cancel removes them all.
    @MainActor
    func confirmPendingImport() {
        let urls = pendingImportReview?.importable ?? pendingImportURLs
        let leftOut = pendingImportReview?.unreadable ?? []
        let library = pendingImportLibraryId
        pendingImportURLs = []
        pendingImportLibraryId = nil
        pendingImportReview = nil
        let opened = ImportedFileStaging.takeBack(leftOut)
        leftOut.forEach { try? FileManager.default.removeItem(at: $0) }
        enqueueDocumentIngestion(urls, into: library)
        askAgain(about: opened)
    }

    @MainActor
    func discardPendingImportFiles() {
        let fileManager = FileManager.default
        let opened = ImportedFileStaging.takeBack(pendingImportURLs)
        for url in pendingImportURLs {
            try? fileManager.removeItem(at: url)
        }
        pendingImportURLs = []
        pendingImportLibraryId = nil
        askAgain(about: opened)
    }

    /// Imports the curated onboarding workspace so the document list is not empty.
    @MainActor
    func importSampleWorkspace() {
        guard !isImportingSamples else { return }
        sampleImportError = nil
        sampleImportStatusMessage = nil

        // Nothing is imported when no guide is missing, so the library that has them is opened instead. Through 5.9 this
        // said "imported successfully" and the open library stayed empty (2026-12-24).
        if let library = SampleDocumentManager.shared.libraryWithEveryGuide(in: ragService) {
            onboardingStore.markSamplesImported()
            containerService.setActive(library)
            return
        }
        // Every guide is recorded in a library this device doesn't list yet, so importing would add nothing.
        guard !SampleDocumentManager.shared.everyGuideIsRecorded(in: ragService) else {
            sampleImportStatusMessage = "The guides are in a library that isn't on this device yet."
            return
        }

        // The guides use none of the plan's documents (5.8): they go in their own library, which counts toward neither
        // limit, so importing them needs no room. Through 5.7 they took three of a free plan's five.
        isImportingSamples = true

        Task {
            defer { isImportingSamples = false }
            do {
                try await SampleDocumentManager.shared.importSamples(into: ragService)
                onboardingStore.markSamplesImported()
                sampleImportStatusMessage = "Sample workspace imported successfully."
            } catch {
                sampleImportError = "Could not import the sample workspace. Please try again."
            }
        }
    }

    @MainActor
    func handleNewLibraryTapped() {
        // The guide library isn't one of the plan's libraries (5.8).
        let currentCount = containerService.countedLibraryCount
        guard entitlementStore.canAddLibrary(currentCount: currentCount) else {
            presentLibraryLimit()
            return
        }

        // Suggest a default name but let user customize. Ask the service for a name that is
        // actually free rather than deriving one from the count; see nextAvailableLibraryName.
        newLibraryName = containerService.nextAvailableLibraryName()
        pendingNewLibraryName = ""
        shouldShowStorageChoiceAfterDismissal = false
        showingNewLibraryPrompt = true
    }

    /// The plans, or on Lifetime, which has the most libraries a plan gives, the number itself: the plans screen has
    /// nothing left to sell there and doesn't say the limit is reached.
    @MainActor
    private func presentLibraryLimit() {
        guard entitlementStore.effectiveTier == .lifetime else {
            presentPlanSheet(for: .libraryCreation)
            return
        }
        show(
            DocumentsNotice(
                title: "You Have \(entitlementStore.libraryLimit) Libraries",
                detail: "That's the most any plan has. Delete one to make room for another."))
    }

    @MainActor
    func createNewLibrary(syncMode: LibrarySyncMode) {
        if syncMode == .iCloudShared, !hasICloudSyncAccess {
            pendingNewLibraryName = ""
            presentPlanSheet(for: .iCloudSync)
            return
        }

        let trimmedName = pendingNewLibraryName.isEmpty
            ? newLibraryName.trimmingCharacters(in: .whitespacesAndNewlines)
            : pendingNewLibraryName.trimmingCharacters(in: .whitespacesAndNewlines)
        let libraryName = trimmedName.isEmpty ? containerService.nextAvailableLibraryName() : trimmedName

        let embeddingService = EmbeddingService.forProvider(
            id: settings.defaultEmbeddingProvider,
            allowFallback: true
        )

        let newContainer: KnowledgeContainer
        do {
            newContainer = try containerService.createContainer(
                name: libraryName,
                embeddingProviderId: embeddingService.actualProviderId,
                embeddingDim: embeddingService.outputDimension,
                syncMode: syncMode
            )
        } catch is LibraryQuotaError {
            pendingNewLibraryName = ""
            presentLibraryLimit()
            return
        } catch {
            pendingNewLibraryName = ""
            return
        }

        containerService.setActive(newContainer.id)
        newLibraryName = "" // Reset for next time
        pendingNewLibraryName = ""

        if syncMode == .iCloudShared {
            Task { @MainActor in
                await publishExplicitICloudOptIn(library: newContainer.id, libraryName: newContainer.name)
            }
        }
    }

    @MainActor
    func handleSetLibrarySyncMode(
        _ container: KnowledgeContainer,
        _ syncMode: LibrarySyncMode,
        confirmed: Bool = false
    ) {
        // The guide library stays on each device whatever the plan (`ContainerService.updateContainer`).
        guard container.syncMode != syncMode, !containerService.isGuideLibrary(container.id) else { return }

        if syncMode == .iCloudShared, !hasICloudSyncAccess {
            presentPlanSheet(for: .iCloudSync)
            return
        }

        // Leaving iCloud takes this library's copy out of iCloud. Ask first.
        if syncMode == .localOnly, container.syncMode == .iCloudShared, !confirmed {
            pendingLocalOnlyLibrary = container
            return
        }

        guard syncMode == .iCloudShared else {
            Task { @MainActor in await moveOffICloud(container) }
            return
        }
        var updatedContainer = container
        updatedContainer.syncMode = syncMode
        workspaceSyncService.noteSyncModeChosen(syncMode, for: container.id)
        containerService.updateContainer(updatedContainer)
        Task { @MainActor in
            await publishExplicitICloudOptIn(library: updatedContainer.id, libraryName: updatedContainer.name)
        }
    }

    /// The library stays iCloud Sync until its files have been checked (`WorkspaceSyncService.moveLibraryOffICloud`).
    @MainActor
    private func moveOffICloud(_ library: KnowledgeContainer) async {
        isRefreshingSharedWorkspace = true
        sharedWorkspaceRefreshMessage = nil
        defer { isRefreshingSharedWorkspace = false }

        let outcome = await workspaceSyncService.moveLibraryOffICloud(library) {
            containerService.setLocalOnly(library.id)
        }
        _ = await workspaceSyncService.reconfigureIfNeeded()
        workspaceSyncService.reload(containerService, ragService)
        // What became of a move is on the iCloud Sync card. A second start says here that it did nothing.
        if workspaceSyncService.syncNotice?.contains(outcome) != true { sharedWorkspaceRefreshMessage = outcome }
    }

    /// Adds the libraries found in iCloud to this device, as many as the plan has room for.
    @MainActor
    func addLibrariesFromICloud() {
        guard !isRefreshingSharedWorkspace else { return }
        guard !ragService.importHoldsBackReload else {
            sharedWorkspaceRefreshMessage = "Finish the current import before adding libraries from iCloud."
            return
        }
        isRefreshingSharedWorkspace = true
        sharedWorkspaceRefreshMessage = nil
        Task { @MainActor in
            defer { isRefreshingSharedWorkspace = false }
            let outcome = await workspaceSyncService.connectExistingICloudLibraries()
            workspaceSyncService.reload(containerService, ragService)
            sharedWorkspaceRefreshMessage = outcome
        }
    }

    @MainActor
    private func publishExplicitICloudOptIn(library: UUID, libraryName: String) async {
        guard !isRefreshingSharedWorkspace else { return }

        isRefreshingSharedWorkspace = true
        sharedWorkspaceRefreshMessage = nil
        defer { isRefreshingSharedWorkspace = false }

        // While a pass runs, that call returns at once and the running pass has not looked at this library, so what is
        // said below could be untrue (2026-12-24).
        while workspaceSyncService.isReconfigureInProgress, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
        _ = await workspaceSyncService.reconfigureForExplicitICloudOptIn()

        workspaceSyncService.reload(containerService, ragService)

        if let kept = keptLocalMessage(for: [library]) {
            sharedWorkspaceRefreshMessage = kept
        } else if workspaceSyncService.isUsingSharedWorkspace {
            sharedWorkspaceRefreshMessage = "\(libraryName) now syncs through iCloud Sync."
        } else {
            sharedWorkspaceRefreshMessage = workspaceSyncService.lastErrorMessage ?? workspaceSyncService.statusMessage
        }
    }

    /// Why libraries asked to sync are Local Only after the pass that ran, or nil when they sync. Another device deleted
    /// them from iCloud. Read from the libraries, because a repeat pass clears `lastErrorMessage` (2026-12-24).
    @MainActor
    func keptLocalMessage(for libraries: Set<UUID>) -> String? {
        guard hasICloudSyncAccess else { return nil }
        return WorkspaceSyncService.keptLocalMessage(
            containerService.containers.filter { libraries.contains($0.id) && $0.syncMode != .iCloudShared }.map(\.name))
    }

    @MainActor
    func deleteConflictedLocalLibraries(_ conflict: WorkspaceSyncService.PendingBootstrapConflict) {
        // Never the guide library (5.8): it is on this device only by design and can't be deleted.
        let targetContainerIDs = Set(conflict.localOnlyLibraryIDs.filter { !containerService.isGuideLibrary($0) })
        guard !targetContainerIDs.isEmpty else { return }

        Task {
            await MainActor.run {
                showingSharedSyncReviewDialog = false
                isRefreshingSharedWorkspace = true
                sharedWorkspaceRefreshMessage = nil
            }
            // Through `LibraryDeletion`, which refuses the person's only library before it touches a document. Through 5.9
            // this emptied it, kept it and said it was deleted (2026-12-24).
            var deleted = 0
            var kept: [String] = []
            for library in containerService.containers.filter({ targetContainerIDs.contains($0.id) }) {
                let outcome = await LibraryDeletion.delete(
                    library,
                    ragService: ragService,
                    containerService: containerService,
                    workspaceSyncService: workspaceSyncService,
                    iCloudCopyIsGone: true
                )
                if outcome == .deleted { deleted += 1 } else { kept.append(library.name) }
            }
            let message = Self.conflictDeletionMessage(deleted: deleted, kept: kept)

            _ = await workspaceSyncService.reconfigureIfNeeded()

            await MainActor.run {
                containerService.reloadFromDisk()
                ragService.reloadWorkspaceData()
                isRefreshingSharedWorkspace = false
                sharedWorkspaceRefreshMessage = message
            }
        }
    }

    /// What Delete Here Too did: the libraries it deleted, and the person's only library, which it can't.
    static func conflictDeletionMessage(deleted: Int, kept: [String]) -> String? {
        var parts: [String] = []
        if deleted > 0 {
            parts.append(
                deleted == 1
                    ? "Deleted the library removed from iCloud on this device too."
                    : "Deleted the libraries removed from iCloud on this device too.")
        }
        parts += kept.map { "\($0) is your only library, so it wasn't deleted." }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Reads the documentation cache size.
    ///
    /// `statistics()` returns the count directly, so this does not materialise the whole index
    /// just to ask whether it is empty.
    func refreshCachedDocumentCount() async {
        cachedDocumentCount = await DocumentationCacheService.shared.statistics().count
    }

    @MainActor
    func handleDeleteLibrary(_ container: KnowledgeContainer) {
        // Can't delete the last library
        guard containerService.containers.count > 1 else { return }
        libraryToDelete = container
        showingDeleteConfirmation = true
    }

    @MainActor
    /// Deletes through `LibraryDeletion` and reports the outcome in this screen's status line.
    ///
    /// The teardown itself used to live here in full, with a near-identical copy in
    /// `ContainerSettingsSheet`. This screen's behaviour is the one that survived, including
    /// aborting when iCloud refuses. `resolvedLocalDeletionContainerIDs` and
    /// `containerDeletionMergeKey` went with it: the first's fallback compared a UUID string to
    /// itself, so it could only match the id the early return already handled.
    func confirmDeleteLibrary() {
        guard let container = libraryToDelete else { return }

        // Haptic for destructive action
        DSHaptics.delete()
        libraryToDelete = nil

        Task {
            let isShared = container.syncMode == .iCloudShared
            if isShared {
                isRefreshingSharedWorkspace = true
                sharedWorkspaceRefreshMessage = nil
            }

            let outcome = await LibraryDeletion.delete(
                container,
                ragService: ragService,
                containerService: containerService,
                workspaceSyncService: workspaceSyncService
            )

            isRefreshingSharedWorkspace = false
            switch outcome {
            case .deleted:
                sharedWorkspaceRefreshMessage = isShared
                    ? "\(container.name) was removed from this device and iCloud Sync."
                    : nil
            case .iCloudDeleteFailed(let message):
                sharedWorkspaceRefreshMessage = message
            case .refusedLastLibrary:
                sharedWorkspaceRefreshMessage = "\(container.name) is your only library, so it wasn't deleted."
            }
        }
    }

    @MainActor
    func presentPlanSheet(for entryPoint: PlanUpgradeEntryPoint) {
        activePaywallEntryPoint = entryPoint
        showingPlanSheet = true
        TelemetryCenter.emitBillingEvent(
            "Paywall presented",
            metadata: ["entryPoint": entryPoint.analyticsValue]
        )
    }
}
