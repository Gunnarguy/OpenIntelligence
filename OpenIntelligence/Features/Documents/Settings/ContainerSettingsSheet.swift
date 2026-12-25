//
//  ContainerSettingsSheet.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 10/9/25.
//

import Foundation
import NaturalLanguage
import SwiftUI

struct ContainerSettingsSheet: View {
    @ObservedObject var containerService: ContainerService
    @ObservedObject var ragService: RAGService
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject private var entitlementStore: EntitlementStore
    @EnvironmentObject private var workspaceSyncService: WorkspaceSyncService
    @Environment(\.dismiss) var dismiss
    @State var name: String = ""
    @State var icon: String = "folder.fill"
    @State var colorHex: String = "#4F46E5"
    @State var syncMode: LibrarySyncMode = .localOnly
    @State var providerId: String = "coreml_sentence_embedding"
    @State var dim: Int = 384
    /// The library's embedding model and vector size as the sheet read them, to tell a pick from what was there.
    @State private var openedProviderId = ""
    @State private var openedDim = 0
    /// The settings and the sync choice as the sheet read them, so Save writes only what the person changed.
    @State private var openedForm: LibrarySettingsForm?
    @State private var openedSyncMode: LibrarySyncMode = .localOnly
    @State var dbKind: VectorDBKind = .persistentJSON
    @State var autoAdaptDimension: Bool = true
    @State var pendingReembedContext: ReembedContext?
    @State var showingReembedConfirmation = false
    @State var isReembedding = false
    /// The rebuild waits for another one of this library, and hasn't begun.
    @State var rebuildIsWaiting = false
    @State private var rebuildTask: Task<Void, Never>?
    @State var reembedProgress: ReembedProgress?
    @State var reembedError: String?
    @State private var reembedErrorTitle = "Re-embed failed"
    @State var hasInitialized = false
    @State private var showingLeaveICloudConfirmation = false
    @State private var showingPlanSheet = false
    @State private var planEntryPoint: PlanUpgradeEntryPoint = .iCloudSync
    @State var showingDeleteConfirmation = false
    /// Why a delete did not happen, shown in an alert.
    ///
    /// Needed because this sheet no longer dismisses before the work runs, so a refusal from
    /// iCloud now has a surface to report on instead of being logged and ignored.
    @State var deleteError: String?

    // Retrieval configuration
    @State var retrievalConfig: RetrievalConfig = .default

    // Chunking configuration
    @State var chunkingStrategy: String = "balanced"
    @State var targetWordWindow: Int = SemanticChunker.ChunkingConfig.maxTargetSize
    @State var overlapWords: Int = SemanticChunker.ChunkingConfig.maxOverlap

    // Library Deep Stats (Nerd Mode)
    @State var showNerdStats: Bool = false
    @State var containerFTSStats: [SQLiteFullTextService.DocumentStat] = []
    @State var containerTopTerms: [SQLiteFullTextService.TermFrequency] = []
    @State var isLoadingNerdStats: Bool = false

    // Per-library AI feature overrides
    @State var autoTagOnIngestion: Bool = true
    @State var preferredTranslationLanguage: String = "auto"

    var activeContainer: KnowledgeContainer? {
        containerService.containers.first(where: { $0.id == containerService.activeContainerId })
    }

    var activeIntelligenceReport: LibraryIntelligenceCenter.IntelligenceReport? {
        ragService.intelligenceReport(for: activeContainer?.id)
    }

    private var deleteMessageText: String {
        guard let lib = activeContainer else {
            return "This will permanently delete this library and all documents inside it."
        }
        let docCount = ragService.documents.filter { $0.containerId == lib.id }.count
        let suffix = docCount == 1 ? "" : "s"
        if lib.syncMode == .iCloudShared {
            return
                "This will permanently delete \"\(lib.name)\" from iCloud Sync and remove it from every device using that shared library, along with all \(docCount) document\(suffix). This can't be undone."
        } else if workspaceSyncService.hasCopyLeftInICloud(lib.id) {
            return
                "This will permanently delete \"\(lib.name)\" on this device, along with all \(docCount) document\(suffix) inside it. iCloud can still have a copy of it. This can't be undone."
        } else {
            return
                "This will permanently delete \"\(lib.name)\" only on this device, along with all \(docCount) document\(suffix) inside it. This can't be undone."
        }
    }

    private var hasICloudSyncAccess: Bool {
        entitlementStore.effectiveTier.isAtLeast(.pro)
    }

    var lastSelfTuneSummary: String? {
        guard let stamp = activeContainer?.lastSelfTuneAt else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: stamp, relativeTo: Date())
    }

    /// Get supported dimensions for a provider ID
    private func supportedDimensions(for provider: String) -> [Int] {
        guard let option = embeddingProviderOptions.first(where: { $0.id == provider && $0.isSelectable }) else {
            return [512]  // Safe fallback
        }
        return option.supportedDimensions.sorted()
    }

    /// Documents in the active container
    var activeContainerDocuments: [Document] {
        guard let containerId = activeContainer?.id else { return [] }
        return documents(for: containerId)
    }

    private func documents(for containerId: UUID) -> [Document] {
        let defaultContainerId = containerService.containers.first?.id
        return ragService.documents.filter { document in
            if let docContainer = document.containerId {
                return docContainer == containerId
            } else {
                return containerId == defaultContainerId
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if isGuideLibrary {
                    // The guide library is a permanent part of the app (5.8, 2026-11-18): nothing here changes it. What
                    // it is, and with Technical Details on, its diagnostics to read.
                    SeparatelyBuilt { guideLibrarySection }
                    if settings.showTechnicalDetails {
                        SeparatelyBuilt { libraryNerdStatsSection }
                    }
                } else {
                    // Each section is built in its own update (`SeparatelyBuilt`): built together in this body they ran
                    // the main thread out of stack on an iPhone (5.8 build 150, Technical Details on).
                    SeparatelyBuilt { identitySection }
                    SeparatelyBuilt { storageSection }
                    WatchedFolderSection(
                        library: activeContainer,
                        ragService: ragService,
                        hasAccess: hasICloudSyncAccess,
                        showPlans: {
                            planEntryPoint = .watchedFolder
                            showingPlanSheet = true
                        }
                    )
                    // What a person can change first, each with what it means; the library's analysis, its embedding model
                    // and its diagnostics only with Technical Details on (Settings, Appearance), as the Settings pages do
                    // (5.8 premium pass). They sat between the everyday settings, with developer rows among them.
                    SeparatelyBuilt { searchSection }
                    SeparatelyBuilt { chunkingSection }
                    SeparatelyBuilt { aiFeatureOverridesSection }
                    SeparatelyBuilt { privateCloudComputeSection }
                    if settings.showTechnicalDetails {
                        SeparatelyBuilt { intelligenceSection }
                        SeparatelyBuilt { accuracyDefaultsSection }
                        SeparatelyBuilt { embeddingProviderSection }
                        SeparatelyBuilt { libraryNerdStatsSection }
                    }
                    SeparatelyBuilt { deleteLibrarySection }
                }
            }
            .macGroupedForm()
            .navigationTitle("Library Settings")
            .iOSNavigationBarInline()
            .toolbar {
                if isGuideLibrary {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            handleSave()
                        }
                        .disabled(isReembedding)
                    }
                }
            }
            .onAppear {
                guard !hasInitialized else { return }
                hasInitialized = true

                if let c = activeContainer {
                    Log.info(
                        "[ContainerSettings] onAppear: Loading container '\(c.name)' with provider=\(c.embeddingProviderId), dim=\(c.embeddingDim)",
                        category: .embedding)
                    let opened = LibrarySettingsForm(c, taggingDefault: settings.enableContentTagging)
                    openedForm = opened
                    name = opened.name
                    icon = opened.icon
                    colorHex = opened.colorHex
                    syncMode = c.syncMode
                    openedSyncMode = c.syncMode
                    providerId = c.embeddingProviderId
                    // Validate dimension for provider before setting
                    let validDims = supportedDimensions(for: c.embeddingProviderId)
                    // Shown as stored, even when this device doesn't offer that size: a provider unavailable here lists
                    // a stand-in size, and through 5.7 opening this sheet saved that over the library's real one, which
                    // the engine then treats as a mismatch and answers by wiping the library's vectors. Reading a
                    // setting must never change it.
                    dim = c.embeddingDim
                    openedProviderId = c.embeddingProviderId
                    openedDim = c.embeddingDim
                    if !validDims.contains(c.embeddingDim) {
                        Log.warning(
                            "[ContainerSettings] Library dimension \(c.embeddingDim) isn't offered for \(c.embeddingProviderId) on this device",
                            category: .embedding)
                    }
                    dbKind = c.vectorDBKind
                    retrievalConfig = opened.retrievalConfig
                    autoAdaptDimension = opened.autoAdaptDimension

                    // Load per-library AI feature overrides
                    autoTagOnIngestion = opened.autoTagOnIngestion
                    preferredTranslationLanguage = opened.preferredTranslationLanguage

                    // Load chunking settings
                    chunkingStrategy = opened.chunkingStrategy
                    targetWordWindow = opened.targetWordWindow
                    overlapWords = opened.overlapWords
                } else {
                    Log.warning("[ContainerSettings] onAppear: No active container found", category: .embedding)
                }

                if let containerId = activeContainer?.id {
                    ragService.refreshIntelligence(for: containerId)
                } else {
                    ragService.refreshIntelligence(for: nil)
                }
            }
            .onChange(of: providerId) { oldProvider, newProvider in
                guard oldProvider != newProvider else { return }
                // The library's own model is no pick, though this runs as the sheet reads it in. Swapped here for one
                // that can be picked, a retired one made saving a new name ask for a rebuild (2026-12-24).
                guard newProvider != openedProviderId else {
                    dim = openedDim
                    return
                }
                Log.info("[ContainerSettings] Provider changed: \(oldProvider) → \(newProvider)", category: .embedding)
                normalizeProviderAndDimension()
            }
            .onChange(of: containerService.activeContainerId) { _, newValue in
                // The fields below hold the library the sheet opened on, so Save would write them over this one.
                // A menu command, a Shortcut or a link can change the library while the sheet is open (5.8).
                ragService.refreshIntelligence(for: newValue)
                dismiss()
            }
            // Asked before the copy in iCloud goes, as the Documents page asks (2026-12-24: Save removed it unasked).
            .alert(
                "Move \"\(activeContainer?.name ?? "this library")\" off iCloud?",
                isPresented: $showingLeaveICloudConfirmation
            ) {
                Button("Cancel", role: .cancel) {}
                Button("Move Off iCloud", role: .destructive) {
                    // Once this alert has closed: the rebuild question Save can ask next is often missed while one closes.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(50))
                        handleSave(leavingICloudConfirmed: true)
                    }
                }
            } message: {
                Text(WorkspaceSyncService.movingOffExplanation)
            }
            .confirmationDialog(
                "Rebuild embeddings now?",
                isPresented: $showingReembedConfirmation,
                presenting: pendingReembedContext
            ) { context in
                Button("Rebuild now (\(context.documentCount) docs)") {
                    startReembedding(context)
                }
                Button("Later", role: .cancel) {
                    pendingReembedContext = nil
                    showingReembedConfirmation = false
                    dismiss()
                }
            } message: { context in
                Text(
                    "You changed the \(context.reason). The app rebuilds \(context.documentCount) document\(context.documentCount == 1 ? "" : "s") so search uses the new settings."
                        + (context.changesTranslation
                            ? " If you choose Later, the translation language stays as it was." : "")
                )
            }
            .alert(
                reembedErrorTitle,
                isPresented: Binding(
                    get: { reembedError != nil },
                    set: { if !$0 { reembedError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                if let message = reembedError {
                    Text(message)
                }
            }
            .sheet(isPresented: $showingPlanSheet) {
                PlanUpgradeSheet(entryPoint: planEntryPoint)
                    .environmentObject(entitlementStore)
            }
            .alert(
                "Library not deleted",
                isPresented: Binding(
                    get: { deleteError != nil },
                    set: { if !$0 { deleteError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                if let deleteError {
                    Text(deleteError)
                }
            }
            .alert("Delete Library?", isPresented: $showingDeleteConfirmation) {
                Button("Cancel", role: .cancel) {}
                if activeContainer?.syncMode == .iCloudShared {
                    Button("Delete from iCloud", role: .destructive) {
                        confirmDeleteLibrary()
                    }
                } else {
                    Button("Delete Locally", role: .destructive) {
                        confirmDeleteLibrary()
                    }
                }
            } message: {
                Text(deleteMessageText)
            }
        }
        // One that has begun goes on with the screen closed. One still waiting is left to the library's banner.
        .onDisappear { if rebuildIsWaiting { rebuildTask?.cancel() } }
        #if os(macOS)
            // A sheet with no explicit size is laid out from its content's intrinsic width,
            // which for a Form full of cards and metrics collapses to a column narrow enough
            // to hyphenate "Documents" into "Doc ume nts". iOS sheets fill the screen and
            // never showed this. Sized here rather than at the call site so every presenter
            // gets it.
            .frame(
                minWidth: 620, idealWidth: 760, maxWidth: 900,
                minHeight: 560, idealHeight: 760, maxHeight: .infinity)
        #endif
    }

    @ViewBuilder
    private var storageSection: some View {
        Section("Storage & Sync") {
            Picker("Library Storage", selection: $syncMode) {
                ForEach(LibrarySyncMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isMovingOffICloud)

            if isMovingOffICloud, let library = activeContainer {
                Text(WorkspaceSyncService.movingMessage(library.name))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // "Stays on this device" isn't so while iCloud can have a copy.
            let hasCopyLeft = activeContainer.map {
                syncMode == .localOnly && $0.syncMode == .localOnly && workspaceSyncService.hasCopyLeftInICloud($0.id)
            } ?? false
            Text(
                hasCopyLeft
                    ? "This library doesn't sync on this device. Some or all of it can still be in iCloud."
                    : syncMode.shortDescription
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            // The Local Only line said again what `shortDescription` says just above it (5.8 premium pass).
            if syncMode == .iCloudShared {
                Text(
                    "This setting is for this library only. Your Local Only libraries don't sync."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let library = activeContainer, library.syncMode == .localOnly {
                // The way to take it out needs iCloud Sync, so it's only said with a plan that has it.
                if hasCopyLeft, hasICloudSyncAccess {
                    Text(
                        "To take it out of iCloud, set the library to iCloud Sync, let it finish, and set it to Local Only again."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if !hasICloudSyncAccess, !workspaceSyncService.pausedLibraries(in: [library]).isEmpty {
                    Text(workspaceSyncService.pausedExplanation([library]))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Keep Local Only") {
                        workspaceSyncService.noteSyncModeChosen(.localOnly, for: library.id)
                    }
                }
            }
        }
    }

    var embeddingProviderOptions: [EmbeddingProviderOption] {
        [
            // MARK: - CoreML Sentence Embedding (Primary)

            // Core ML model: IBM granite-embedding-small-english-r2 (Apache 2.0) since 5.8, 384-dim output, its CLS token
            // L2-normalized inside the model (`CoreMLSentenceEmbeddingProvider.poolingRecipe`). MiniLM, mean-pooled, through 5.7.
            EmbeddingProviderOption(
                id: "coreml_sentence_embedding",
                icon: "cpu.fill",
                title: "Neural Engine (Granite)",
                tagline: "granite-embedding-small-english-r2 • 384-dim",
                detail:
                    "IBM's Granite embedding model, licensed Apache 2.0. Produces 384-dimensional vectors from its CLS token, normalized inside the model. Core ML plans 485 of its 1,071 operations on the Neural Engine on an M3 Pro. In the iOS Simulator it runs on the CPU.",
                isSelectable: true,
                // The badge follows the platform default since 5.7: Core ML on iPhone and iPad,
                // Core AI on macOS 27 (`EmbeddingProviderDefaults`).
                badgeText: EmbeddingProviderDefaults.preferredSentenceProviderId == EmbeddingProviderDefaults.coreML
                    ? "✓ Default" : nil,
                supportedDimensions: [384],
                metrics: [
                    // Was "ANE accelerated". Every device setting gives this model the Neural Engine
                    // (`DeviceCapabilityService.coreMLComputeUnits`: .cpuAndNeuralEngine or .all; background imports
                    // .cpuAndNeuralEngine). For Granite (5.8) Core ML plans 485 of its 1,071 operations there on an M3
                    // Pro (CHANGELOG 5.8, the Granite entry), under half, so "Uses" rather than "Runs on"; the 150 of 161
                    // in BenchmarkRuns/2026-10-18-compute-plan was MiniLM. The iOS Simulator runs it on the CPU only.
                    OptionMetric(icon: "bolt.fill", text: "Uses the Neural Engine", tint: .accentColor),
                    // "High semantic accuracy" was an unmeasured superlative, and the first
                    // measurement contradicts it: over 25 QASPER cases the dense arm ranked
                    // the gold document first in 8% of cases against BM25's 60%. Replaced
                    // with the verifiable property rather than deleted outright, since the
                    // figure is corpus-dependent and QASPER favours lexical matching.
                    OptionMetric(icon: "target", text: "384-dim"),
                    OptionMetric(icon: "iphone", text: "100% on-device"),
                ],
                alert: nil
            ),
            // The Core AI copy of all-MiniLM-L6-v2, retired in 5.8 and not in the app since, so it can't be picked
            // (2026-12-24: the card could be, and Save then put the library back on Granite). Listed so a person whose
            // library was built with it can read what happened to it.
            EmbeddingProviderOption(
                id: "coreai_sentence_embedding",
                icon: "sparkles",
                title: "Core AI Sentence",
                tagline: "Retired in 5.8 • 384-dim",
                detail:
                    "Retired in 5.8. It ran a Core AI copy of all-MiniLM-L6-v2, whose training data allows non-commercial use only, and there is no Core AI copy of the Granite model. A library built with it is rebuilt with Neural Engine (Granite).",
                isSelectable: false,
                badgeText: "Retired",
                supportedDimensions: [384],
                metrics: [],
                alert: nil
            ),
        ]
    }

    /// Alerts for the model this library has chosen only (5.8 premium pass). The retired Core AI option's build alert
    /// ("Build Toolchain Issue... Rebuild the application using Xcode 27") showed in every library that doesn't use it.
    var providerAlerts: [ProviderAvailabilityAlert] {
        embeddingProviderOptions.filter { $0.id == providerId }.compactMap { $0.alert }
    }

    private func normalizeProviderAndDimension() {
        guard let option = embeddingProviderOptions.first(where: { $0.id == providerId }) else {
            if let fallback = embeddingProviderOptions.first(where: { $0.isSelectable }) {
                providerId = fallback.id
                dim = fallback.supportedDimensions.first ?? dim
            }
            return
        }

        guard option.isSelectable else {
            if let fallback = embeddingProviderOptions.first(where: { $0.isSelectable }) {
                if providerId != fallback.id {
                    providerId = fallback.id
                }
                dim = fallback.supportedDimensions.first ?? dim
            }
            return
        }

        if !option.supportedDimensions.contains(dim) {
            dim = option.supportedDimensions.first ?? dim
        }
    }

    /// The settings as the sheet has them now.
    private var form: LibrarySettingsForm {
        LibrarySettingsForm(
            name: name, icon: icon, colorHex: colorHex, retrievalConfig: retrievalConfig,
            autoAdaptDimension: autoAdaptDimension, autoTagOnIngestion: autoTagOnIngestion,
            preferredTranslationLanguage: preferredTranslationLanguage, chunkingStrategy: chunkingStrategy,
            targetWordWindow: targetWordWindow, overlapWords: overlapWords)
    }

    /// How many files the import queue still holds that would keep a library's old translation language: a rebuild leaves
    /// out a document that is in the queue, and an import or a rebuild under way goes on with the language it started
    /// with. `documents` are the library's. Another device's import counts only when it holds one of them.
    static func filesInProgress(
        in library: UUID, documents: [Document], items: [IngestionItem], firstLibrary: UUID?
    ) -> Int {
        let listed = Set(documents.map(\.fileURL))
        return items.filter { item in
            guard !item.stage.isTerminal else { return false }
            if listed.contains(item.url) { return true }
            return !RAGService.isAnotherDevicesItem(item) && (item.containerId ?? firstLibrary) == library
        }.count
    }

    /// Whether a new translation language has to wait for the import queue. Saved while it was busy, questions were
    /// translated and searched against passages still in the old language, and Save offered no rebuild again (2026-12-24).
    private func languageHasToWait(in library: UUID) -> Bool {
        ragService.libraryRebuildProgress?.libraryId == library
            || Self.filesInProgress(
                in: library, documents: documents(for: library), items: ragService.ingestionItems,
                firstLibrary: containerService.containers.first?.id) > 0
    }

    private func sayLanguageHasToWait(nothingSaved: Bool) {
        reembedErrorTitle = "Language not changed"
        reembedError =
            "Some of this library's files are still being imported or rebuilt, and they'd keep the old translation language."
            + (nothingSaved ? " Nothing was saved." : "") + " Save again when the import queue is clear."
    }

    private var isMovingOffICloud: Bool {
        workspaceSyncService.libraryMovingOffICloud != nil
            && workspaceSyncService.libraryMovingOffICloud?.id == activeContainer?.id
    }

    private func handleSave(leavingICloudConfirmed: Bool = false) {
        guard var container = activeContainer, let opened = openedForm else { return }
        // Asked first, so nothing is saved and the sheet keeps what was changed.
        if preferredTranslationLanguage != opened.preferredTranslationLanguage,
            preferredTranslationLanguage != container.preferredTranslationLanguage ?? "auto",
            languageHasToWait(in: container.id)
        {
            sayLanguageHasToWait(nothingSaved: true)
            return
        }
        let previous = container
        let previousSyncMode = container.syncMode
        // Not changed here, so it stays as the library has it now: a sync pass can have moved it while this was open.
        if syncMode == openedSyncMode { syncMode = previousSyncMode }

        if previousSyncMode != .iCloudShared,
            syncMode == .iCloudShared,
            !hasICloudSyncAccess
        {
            syncMode = previousSyncMode
            planEntryPoint = .iCloudSync
            showingPlanSheet = true
            return
        }

        if previousSyncMode == .iCloudShared, syncMode == .localOnly, !leavingICloudConfirmed {
            showingLeaveICloudConfirmation = true
            return
        }

        let previousProvider = container.embeddingProviderId
        let previousDim = container.embeddingDim
        let previousDB = container.vectorDBKind
        let previousAutoAdapt = container.autoAdaptDimension
        let previousChunking = container.chunkingDirective
        let previousTranslationLanguage = container.preferredTranslationLanguage

        let saved = form
        saved.write(to: &container, opened: opened, taggingDefault: settings.enableContentTagging)
        openedForm = saved
        container.syncMode = syncMode
        openedSyncMode = syncMode
        // Only a model picked here: the check at launch can move the library off a retired one while this sheet is open.
        if providerId != openedProviderId || dim != openedDim {
            container.embeddingProviderId = providerId
            container.embeddingDim = dim
            // The sheet stays open when a rebuild fails, and the next Save compares with what this one stored.
            openedProviderId = providerId
            openedDim = dim
        }
        container.vectorDBKind = dbKind

        // A new translation language waits for the rebuild it needs, and Later drops it. Saved here, questions were
        // searched in the new language against passages made in the old one, and nothing said so (2026-12-24).
        let resolvedTranslationLanguage = container.preferredTranslationLanguage
        let translationChanged = previousTranslationLanguage != resolvedTranslationLanguage
        if translationChanged, !activeContainerDocuments.isEmpty {
            container.preferredTranslationLanguage = previousTranslationLanguage
            openedForm?.preferredTranslationLanguage = opened.preferredTranslationLanguage
        }

        let resolvedChunkingDirective = container.chunkingDirective
        if container.autoAdaptDimension, !previousAutoAdapt {
            container.lastSelfTuneAt = nil
        }

        let providerChanged = previousProvider != container.embeddingProviderId
        let syncModeChanged = previousSyncMode != syncMode
        let dimensionChanged = previousDim != container.embeddingDim
        let dbKindChanged = previousDB != dbKind
        let chunkingModeChanged = previousAutoAdapt != container.autoAdaptDimension
        let chunkingChanged =
            chunkingModeChanged || previousChunking?.source != resolvedChunkingDirective?.source
            || previousChunking?.targetWordWindow != resolvedChunkingDirective?.targetWordWindow
            || previousChunking?.overlapWords != resolvedChunkingDirective?.overlapWords
            || previousChunking?.strategy != resolvedChunkingDirective?.strategy

        // Mark as user-configured to prevent auto-adapt from immediately overriding
        let userConfiguredChunking = !container.autoAdaptDimension && chunkingChanged
        if providerChanged || dimensionChanged || userConfiguredChunking {
            container.lastSelfTuneAt = Date()
            var manualChanges: [String] = []
            if providerChanged || dimensionChanged {
                manualChanges.append("embeddings \(providerId) @ \(dim)D")
            }
            if userConfiguredChunking {
                manualChanges.append("chunking \(chunkingStrategy) \(targetWordWindow)w/\(overlapWords)w")
            }
            Log.info(
                "[ContainerSettings] User manually configured \(manualChanges.joined(separator: " • "))",
                category: .ingestion)
        }

        // CRITICAL: Invalidate the cached vector store BEFORE updating the container, so the
        // router builds a fresh database with the correct dimensions.
        //
        // `clearStorage` is deliberately false here. It was `dimensionChanged || providerChanged`,
        // which reaches `VectorStoreRouter.invalidateAndClearStorage` and unlinks `_meta.json`,
        // `_vectors.bin` and `_norms.bin`. That ran roughly fifty lines before the "Rebuild
        // embeddings now?" dialog was even shown, and that dialog's "Later" button only
        // dismisses, so answering Later left the library holding documents with no vectors.
        // Recovery then depended on the self-healing rebuild, which is skipped whenever
        // `isSelfHealingSuppressed` is set for the container, and five separate dismissal paths
        // set it.
        //
        // Dropping the cache is not destructive and still has to happen now. Deleting the vectors
        // is destructive and now happens in `startReembedding`, after the user has agreed to
        // rebuild them.
        if dimensionChanged || providerChanged || dbKindChanged {
            Log.info(
                "[ContainerSettings] Config changed - invalidating vector store cache for container \(container.id)",
                category: .vectorDB)
            ragService.invalidateVectorStore(for: container.id, clearStorage: false)
        }

        // Dated only when a setting changed: the later date wins on every device, so turning on sync here, or a Save with
        // nothing changed, put this device's old name over a newer one (2026-12-24).
        if LibrarySettingsForm.differ(previous, container) { container.settingsEditedAt = Date() }
        if syncModeChanged {
            if syncMode == .iCloudShared {
                workspaceSyncService.noteSyncModeChosen(.iCloudShared, for: container.id)
            } else {
                // Still iCloud Sync until its files have been checked (`WorkspaceSyncService.moveLibraryOffICloud`).
                container.syncMode = previousSyncMode
            }
        }
        containerService.updateContainer(container)

        if syncModeChanged {
            let library = container
            Task { @MainActor in
                if syncMode == .iCloudShared {
                    _ = await workspaceSyncService.reconfigureForExplicitICloudOptIn()
                } else {
                    // What became of it is on the iCloud Sync card in Documents: this sheet has closed by then.
                    _ = await workspaceSyncService.moveLibraryOffICloud(library) {
                        containerService.setLocalOnly(library.id)
                    }
                    _ = await workspaceSyncService.reconfigureIfNeeded()
                }
                workspaceSyncService.reload(containerService, ragService)
            }
        }

        if container.autoAdaptDimension, !previousAutoAdapt {
            ragService.refreshIntelligence(for: container.id, force: true)
        }

        if dimensionChanged {
            Log.info(
                "[ContainerSettings] Embedding dimension changed from \(previousDim) to \(dim). Re-embedding required.",
                category: .embedding)
        }
        if dbKindChanged {
            Log.info("[ContainerSettings] Vector DB changed to \(dbKind.rawValue).", category: .vectorDB)
        }

        let needsReembed =
            (providerChanged || dimensionChanged || translationChanged) && !activeContainerDocuments.isEmpty
        let needsRechunk = chunkingChanged && !activeContainerDocuments.isEmpty && !needsReembed

        if needsReembed {
            pendingReembedContext = ReembedContext(
                containerId: container.id,
                reason: reembedReason(
                    providerChanged: providerChanged, dimensionChanged: dimensionChanged,
                    translationChanged: translationChanged),
                providerChanged: providerChanged,
                dimensionChanged: dimensionChanged,
                documentCount: activeContainerDocuments.count,
                changesTranslation: translationChanged,
                translationLanguage: resolvedTranslationLanguage
            )
            showingReembedConfirmation = true
        } else if needsRechunk {
            pendingReembedContext = ReembedContext(
                containerId: container.id,
                reason: "chunking settings",
                documentCount: activeContainerDocuments.count
            )
            showingReembedConfirmation = true
        } else {
            dismiss()
        }
    }

    @MainActor
    /// Deletes through `LibraryDeletion`, and dismisses only once it has actually happened.
    ///
    /// Two behaviours changed here, and both were required before this could share the Documents
    /// screen's implementation.
    ///
    /// It used to `dismiss()` immediately, before the work started. That was survivable only
    /// because it also swallowed an iCloud failure with a `Log.error` and deleted locally anyway,
    /// so from the user's side something always appeared to happen. The shared path aborts
    /// instead, since deleting locally while the shared copy survives means the next sync brings
    /// the library back. An aborted delete needs somewhere to say so, and a sheet that has
    /// already dismissed has nowhere, so the dismiss now waits for a `.deleted` outcome.
    private func confirmDeleteLibrary() {
        guard let container = activeContainer else { return }

        DSHaptics.delete()

        Task {
            let outcome = await LibraryDeletion.delete(
                container,
                ragService: ragService,
                containerService: containerService,
                workspaceSyncService: workspaceSyncService
            )

            switch outcome {
            case .deleted:
                dismiss()
            case .iCloudDeleteFailed(let message):
                deleteError = "\(container.name) wasn't deleted, because iCloud refused: \(message)"
            case .refusedLastLibrary:
                deleteError = "\(container.name) is your only library, so it wasn't deleted."
            }
        }
    }

    private func reembedReason(providerChanged: Bool, dimensionChanged: Bool, translationChanged: Bool) -> String {
        switch (providerChanged, dimensionChanged, translationChanged) {
        case (true, true, _):
            return "provider & resolution"
        case (true, false, true):
            return "embedding provider & translation target"
        case (true, false, false):
            return "embedding provider"
        case (false, true, true):
            return "vector resolution & translation target"
        case (false, true, false):
            return "vector resolution"
        case (false, false, true):
            return "translation target"
        default:
            return "configuration"
        }
    }

    private func startReembedding(_ context: ReembedContext) {
        pendingReembedContext = nil
        showingReembedConfirmation = false
        // A watched folder can have queued a file while the question was up.
        if context.changesTranslation, languageHasToWait(in: context.containerId) {
            Task { @MainActor in
                // Once the question has closed: an alert set while one closes is often missed.
                try? await Task.sleep(for: .milliseconds(50))
                sayLanguageHasToWait(nothingSaved: false)
            }
            return
        }
        isReembedding = true
        reembedProgress = ReembedProgress(completed: 0, total: context.documentCount, currentFilename: "")

        if context.changesTranslation,
            var library = containerService.containers.first(where: { $0.id == context.containerId })
        {
            library.preferredTranslationLanguage = context.translationLanguage
            library.settingsEditedAt = Date()
            containerService.updateContainer(library)
            openedForm?.preferredTranslationLanguage = context.translationLanguage ?? "auto"
            Log.info(
                "[ContainerSettings] Retrieval translation target changed to \(context.translationLanguage ?? "none").",
                category: .retrieval)
        }

        // Delete the old vectors here, not in `handleSave`.
        //
        // They are unusable once the provider or dimension has changed, so they do have to go,
        // but only once the user has chosen to rebuild them. Doing it in `handleSave` meant
        // "Later" left the library with documents and no vectors.
        //
        // Only for those two. For a new translation language or passage size the stored passages stay until each
        // document's turn: cleared first, as through 5.9, they came back from the keyword index without the text around
        // them, their keywords and their table titles, and a document whose file is gone came back with none.
        context.dropVectors(in: ragService)

        rebuildIsWaiting = RAGService.isBeingRebuilt(context.containerId)
        rebuildTask = Task {
            do {
                try await ragService.reembedDocuments(in: context.containerId) { progress in
                    rebuildIsWaiting = false
                    reembedProgress = progress
                }
                await MainActor.run {
                    isReembedding = false
                    dismiss()
                }
            } catch {
                if Task.isCancelled { return isReembedding = false }
                await MainActor.run {
                    reembedErrorTitle = "Re-embed failed"
                    reembedError = error.localizedDescription
                    isReembedding = false
                }
            }
        }
    }

    // MARK: - Nerd Stats Loading

    /// Load comprehensive library statistics for power users
    func loadNerdStats() {
        guard let container = activeContainer else { return }
        isLoadingNerdStats = true

        Task {
            // Load FTS document stats for this container
            let ftsDocStats = await SQLiteFullTextService.shared.getDocumentStats(containerId: container.id)

            // Load top terms for this library only
            let topTerms = await SQLiteFullTextService.shared.getTopTermsForContainer(
                containerId: container.id, limit: 20)

            await MainActor.run {
                containerFTSStats = ftsDocStats
                containerTopTerms = topTerms
                isLoadingNerdStats = false
            }
        }
    }
}

// MARK: - Settings Helpers

struct EmbeddingProviderOption: Identifiable {
    let id: String
    let icon: String
    let title: String
    let tagline: String
    let detail: String
    let isSelectable: Bool
    let badgeText: String?
    let supportedDimensions: [Int]
    let metrics: [OptionMetric]
    let alert: ProviderAvailabilityAlert?
}

struct ProviderAvailabilityAlert: Identifiable {
    let id: String
    let icon: String
    let title: String
    let description: String
    let bullets: [String]
    let accent: Color
}

struct ReembedContext: Identifiable {
    let containerId: UUID
    let reason: String
    /// Another model, or another vector size: the stored vectors are of no use to it.
    var providerChanged = false
    var dimensionChanged = false
    let documentCount: Int
    /// Whether the rebuild is for a new translation language, saved only when the person starts it (nil is none).
    var changesTranslation = false
    var translationLanguage: String?

    var id: UUID { containerId }
    var clearsVectors: Bool { providerChanged || dimensionChanged }

    /// Drops the library's open store before the rebuild, and what it holds only when that can't be used again.
    @MainActor func dropVectors(in service: RAGService) {
        service.invalidateVectorStore(for: containerId, clearStorage: clearsVectors)
    }
}

/// The settings Library Settings shows that a sync merges by the date they were saved
/// (`WorkspaceSyncService.mergeContainer`), as the sheet shows them. Save writes only what differs from the form the
/// sheet opened with: written back whole, an old name undid a rename made on another device (2026-12-24).
struct LibrarySettingsForm: Equatable {
    var name: String
    var icon: String
    var colorHex: String
    var retrievalConfig: RetrievalConfig
    var autoAdaptDimension: Bool
    var autoTagOnIngestion: Bool
    /// "auto" for none.
    var preferredTranslationLanguage: String
    var chunkingStrategy: String
    var targetWordWindow: Int
    var overlapWords: Int
}

extension LibrarySettingsForm {
    /// `taggingDefault` is this device's own setting, which a library with no choice of its own follows.
    init(_ library: KnowledgeContainer, taggingDefault: Bool) {
        let directive = library.chunkingDirective
        let words = SemanticChunker.ChunkingConfig.maxTargetSize
        let overlap = SemanticChunker.ChunkingConfig.maxOverlap
        self.init(
            name: library.name, icon: library.icon, colorHex: library.colorHex,
            retrievalConfig: library.retrievalConfig, autoAdaptDimension: library.autoAdaptDimension,
            autoTagOnIngestion: library.autoTagOnIngestion ?? taggingDefault,
            preferredTranslationLanguage: library.preferredTranslationLanguage ?? "auto",
            chunkingStrategy: directive?.strategy ?? "balanced",
            // What import uses: it cuts a larger saved value to these limits.
            targetWordWindow: min(directive?.targetWordWindow ?? words, words),
            overlapWords: min(directive?.overlapWords ?? overlap, overlap))
    }

    /// Writes what differs from `opened` into `library`, which is the library as it is now.
    func write(to library: inout KnowledgeContainer, opened: LibrarySettingsForm, taggingDefault: Bool) {
        // A name with nothing in it keeps the old one: a library with no name can't be told from another.
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != opened.name, !trimmedName.isEmpty { library.name = trimmedName }
        if icon != opened.icon { library.icon = icon }
        if colorHex != opened.colorHex { library.colorHex = colorHex }
        if retrievalConfig != opened.retrievalConfig { library.retrievalConfig = retrievalConfig }
        if autoTagOnIngestion != opened.autoTagOnIngestion {
            library.autoTagOnIngestion = autoTagOnIngestion == taggingDefault ? nil : autoTagOnIngestion
        }
        if preferredTranslationLanguage != opened.preferredTranslationLanguage {
            library.preferredTranslationLanguage =
                preferredTranslationLanguage == "auto" ? nil : preferredTranslationLanguage
        }
        if autoAdaptDimension != opened.autoAdaptDimension || chunkingStrategy != opened.chunkingStrategy
            || targetWordWindow != opened.targetWordWindow || overlapWords != opened.overlapWords
        {
            library.autoAdaptDimension = autoAdaptDimension
            library.chunkingDirective = chunkingDirective(replacing: library.chunkingDirective)
        }
    }

    private func chunkingDirective(replacing current: ChunkingDirective?) -> ChunkingDirective? {
        if autoAdaptDimension { return current?.source == .auto ? current : nil }
        if let current, current.source == .manual, current.strategy == chunkingStrategy,
            min(current.targetWordWindow, SemanticChunker.ChunkingConfig.maxTargetSize) == targetWordWindow,
            min(current.overlapWords, SemanticChunker.ChunkingConfig.maxOverlap) == overlapWords
        {
            // Left as it was. A value saved over the limit reads as the limit here, and saving that would look like a
            // change and offer a rebuild that alters nothing.
            return current
        }
        return ChunkingDirective(
            source: .manual, strategy: chunkingStrategy, targetWordWindow: targetWordWindow,
            overlapWords: overlapWords, rationale: ["Manually configured by user"])
    }

    /// Whether two versions of a library differ in one of these settings.
    static func differ(_ one: KnowledgeContainer, _ other: KnowledgeContainer) -> Bool {
        one.name != other.name || one.icon != other.icon || one.colorHex != other.colorHex
            || one.retrievalConfig != other.retrievalConfig || one.autoAdaptDimension != other.autoAdaptDimension
            || one.autoTagOnIngestion != other.autoTagOnIngestion
            || one.preferredTranslationLanguage != other.preferredTranslationLanguage
            || one.chunkingDirective != other.chunkingDirective
    }
}

struct SelectableOptionCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let detail: String
    let isActive: Bool
    var badgeText: String? = nil
    var isDisabled: Bool = false
    var metrics: [OptionMetric] = []
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: DSSpacing.md) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(iconColor)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    HStack(spacing: DSSpacing.sm) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(primaryTextColor)

                        if isActive {
                            Pill(text: "ACTIVE", color: .accentColor)
                        } else if let badge = badgeText {
                            Pill(text: badge, color: .secondary)
                        }
                    }

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)

                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)

                    if !metrics.isEmpty {
                        VStack(alignment: .leading, spacing: DSSpacing.xs) {
                            ForEach(metrics) { metric in
                                HStack(spacing: DSSpacing.xs) {
                                    Image(systemName: metric.icon)
                                        .font(.caption)
                                        .foregroundStyle(metric.tint)
                                    Text(metric.text)
                                        .font(.caption)
                                        .foregroundStyle(metric.tint)
                                }
                            }
                        }
                        .padding(.top, DSSpacing.xxs)
                    }
                }

                Spacer()

                Image(systemName: isActive ? "checkmark.circle.fill" : (isDisabled ? "lock.circle" : "circle"))
                    .foregroundStyle(trailingIconColor)
                    .imageScale(.large)
            }
            .padding(DSSpacing.md)
            .background(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) embedding provider. \(subtitle)")
        .accessibilityValue(isActive ? "Currently active" : (isDisabled ? "Unavailable" : "Available"))
        .accessibilityHint(
            isDisabled
                ? "This model can't be picked" : "Double tap to select this embedding provider"
        )
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    private var iconColor: Color {
        if isDisabled { return .secondary.opacity(0.4) }
        return isActive ? .accentColor : .secondary
    }

    private var primaryTextColor: Color {
        isDisabled ? .secondary.opacity(0.7) : .primary
    }

    private var secondaryTextColor: Color {
        isDisabled ? .secondary.opacity(0.6) : .secondary
    }

    private var trailingIconColor: Color {
        if isDisabled { return .secondary.opacity(0.6) }
        return isActive ? .accentColor : .secondary
    }

    private var backgroundColor: Color {
        if isActive { return Color.accentColor.opacity(0.08) }
        if isDisabled { return DSColors.surface.opacity(0.7) }
        return DSColors.surface
    }

    private var borderColor: Color {
        if isActive { return Color.accentColor.opacity(0.6) }
        if isDisabled { return Color.secondary.opacity(0.2) }
        return Color.secondary.opacity(0.15)
    }

    private struct Pill: View {
        let text: String
        let color: Color

        var body: some View {
            Text(text.uppercased())
                .font(.caption)
                .foregroundStyle(color)
                .padding(.horizontal, DSSpacing.xs)
                .padding(.vertical, DSSpacing.xxs)
                .background(color.opacity(0.12))
                .clipShape(Capsule())
        }
    }
}

struct OptionMetric: Identifiable {
    let id = UUID()
    let icon: String
    let text: String
    var tint: Color = .secondary
}

struct SettingHelpCallout: View {
    let icon: String
    let title: String
    let description: String
    let bullets: [String]
    var accent: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.sm) {
                Image(systemName: icon)
                    .foregroundStyle(accent)
                Text(title)
                    .font(.headline)
            }

            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                ForEach(Array(bullets.enumerated()), id: \.offset) { _, bullet in
                    HStack(alignment: .top, spacing: DSSpacing.xs) {
                        Text("•")
                            .font(.caption)
                            .foregroundStyle(accent)
                            .padding(.top, DSSpacing.xxs)
                        Text(bullet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(DSSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(accent.opacity(0.08))
        )
    }
}

struct AutoIntelligencePanel: View {
    let report: LibraryIntelligenceCenter.IntelligenceReport
    /// The saved library's model. The Embeddings line shows this, not `report.embedding`: the analysis's pick is never
    /// applied (see `libraryModelCard` in ContainerSettingsSheet+Search.swift), so showing it read as the library's model.
    var libraryEmbedding: (providerId: String, dimension: Int)? = nil
    /// The library's search settings, which are what search uses. `report.retrieval` is a plan nothing applies, and its
    /// weights read as the library's own on this same sheet (2026-12-24).
    var libraryRetrieval: RetrievalConfig? = nil
    let isAutoEnabled: Bool
    var onToggleAuto: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Label(
                        isAutoEnabled ? "Auto Intelligence is on" : "Latest analysis",
                        systemImage: "wand.and.stars"
                    )
                    .font(.subheadline.weight(.semibold))

                    Text(headline)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(relationshipSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let onToggleAuto {
                    Button(isAutoEnabled ? "Switch to manual" : "Use Auto Intelligence", action: onToggleAuto)
                        .buttonStyle(.borderedProminent)
                        .font(.caption)
                        .tint(isAutoEnabled ? .secondary : .accentColor)
                }
            }

            Divider()

            InsightLine(
                icon: "square.stack.3d.down.right",
                title: "Chunking",
                value:
                    "\(report.chunking.strategy.displayName) • \(min(report.chunking.targetWordWindow, SemanticChunker.ChunkingConfig.maxTargetSize))w window / \(min(report.chunking.overlapWords, SemanticChunker.ChunkingConfig.maxOverlap)) overlap",
                detail: report.chunking.rationales.joined(separator: " · ")
            )

            InsightLine(
                icon: "point.3.connected.trianglepath.dotted",
                title: "Embeddings",
                value: libraryEmbedding.map { "\(friendlyProviderName($0.providerId)) • \($0.dimension)D" }
                    ?? "Not set",
                detail: "The library keeps this model. The analysis doesn't change it."
            )

            if let libraryRetrieval {
                InsightLine(
                    icon: "line.3.horizontal.decrease.circle",
                    title: "Retrieval",
                    value:
                        "\(libraryRetrieval.summary) • vector \(percentage(Double(libraryRetrieval.vectorWeight))) / lexical \(percentage(Double(libraryRetrieval.lexicalWeight)))",
                    detail: "These are this library's search settings. The analysis doesn't change them."
                )
            }

            if let languageDetail = dominantLanguageDetail {
                InsightLine(
                    icon: "globe",
                    title: "Languages",
                    value: languageDetail,
                    detail: report.corpus.multilingualScore > 0.5
                        // Were "We're mapping cross-language references automatically" and "optimizing for nuance":
                        // nothing here does either. This line reads the analysis's score only (5.8 premium pass).
                        ? "Passages here are written in more than one language."
                        : "Passages here are mostly in one language."
                )
            }

            if !report.documents.isEmpty {
                Divider()
                DocumentContextSummary(documents: report.documents)
            }

            if !report.alerts.isEmpty {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    ForEach(report.alerts, id: \.self) { alert in
                        HStack(alignment: .top, spacing: DSSpacing.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Text(alert)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(DSSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous).fill(Color.orange.opacity(0.08)))
            }
        }
        .padding(DSSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
    }

    private var headline: String {
        let corpus = report.corpus
        guard corpus.documentCount > 0 else {
            return "No documents yet. Add some and the app profiles them."
        }
        if corpus.hasMath && corpus.technicalDensity > 0.55 {
            return "These documents hold math and many technical terms."
        }
        if corpus.hasCode {
            return "These documents hold code as well as prose."
        }
        if corpus.multilingualScore > 0.6 {
            return "These documents are in more than one language."
        }
        if corpus.documentCount >= 5 && corpus.vocabularyRichness < 0.35 {
            return "These documents use many of the same words."
        }
        return "No code or strong mix of languages was found."
    }

    private var relationshipSummary: String {
        let corpus = report.corpus
        if corpus.documentCount == 0 {
            return "The analysis appears here after the first import."
        }
        let docWord = corpus.documentCount == 1 ? "document" : "documents"
        let chunkWord = corpus.chunkCount == 1 ? "chunk" : "chunks"
        var fragments = ["\(corpus.documentCount) \(docWord)", "\(corpus.chunkCount) \(chunkWord)"]
        if corpus.structuredRatio > 0.3 {
            fragments.append("many lists")
        }
        if corpus.hasMath {
            fragments.append("math detected")
        }
        if corpus.hasCode {
            fragments.append("code + prose")
        }
        return fragments.joined(separator: " • ")
            // Was "We'll keep rebalancing windows and embeddings": the splitting style follows each new file
            // (`prescanChunkingPlan`), the embedding model never follows the analysis (`libraryModelCard`).
            + ". New files get a splitting style picked from their text. The embedding model stays as it is."
    }

    private var dominantLanguageDetail: String? {
        guard let dominant = report.corpus.languageHypotheses.max(by: { $0.value < $1.value }) else {
            return nil
        }
        let code = dominant.key.rawValue
        let readable = Locale.current.localizedString(forLanguageCode: code) ?? code
        let extra =
            report.corpus.languageHypotheses.count > 1
            ? " + \(report.corpus.languageHypotheses.count - 1) others"
            : ""
        return "\(readable)\(extra) (\(percentage(dominant.value)))"
    }

    private func friendlyProviderName(_ providerId: String) -> String {
        switch providerId {
        case "coreml_sentence_embedding":
            // The option's own title in Embedding Model (was "Core ML Sentence").
            return "Neural Engine (Granite)"
        // A Core AI library fell to the default and read "Apple Natural Language" on every Mac with macOS 27,
        // where Core AI is the default for a new library (5.7).
        case "coreai_sentence_embedding":
            return "Core AI Sentence"
        case "apple_fm_embed":
            return "Apple Foundation Model"
        default:
            return "Apple Natural Language"
        }
    }

    private func percentage(_ value: Double) -> String {
        let clamped = max(0, min(value, 1))
        return String(format: "%.0f%%", clamped * 100)
    }
}

private struct InsightLine: View {
    let icon: String
    let title: String
    let value: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack(alignment: .center, spacing: DSSpacing.sm) {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }

            Text(value)
                .font(.callout)
                .foregroundStyle(.primary)

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DocumentContextSummary: View {
    let documents: [LibraryIntelligenceCenter.DocumentProfile]

    private var featuredDocuments: [LibraryIntelligenceCenter.DocumentProfile] {
        Array(documents.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            Label("Document context", systemImage: "books.vertical")
                .font(.subheadline.weight(.semibold))

            ForEach(featuredDocuments) { profile in
                DocumentProfileRow(profile: profile)
                if profile.id != featuredDocuments.last?.id {
                    Divider()
                }
            }

            if documents.count > featuredDocuments.count {
                Text("+\(documents.count - featuredDocuments.count) more in this library")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DocumentProfileRow: View {
    let profile: LibraryIntelligenceCenter.DocumentProfile

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(profile.name)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }

            Text(profile.descriptor)
                .font(.caption)
                .foregroundStyle(.secondary)

            if !profile.keyTopics.isEmpty {
                HStack(spacing: DSSpacing.xs) {
                    ForEach(profile.keyTopics.prefix(3), id: \.self) { topic in
                        TopicChip(text: topic)
                    }
                }
            }

            if !profile.preview.isEmpty {
                Text(profile.preview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}

private struct TopicChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, DSSpacing.sm)
            .padding(.vertical, DSSpacing.xs)
            .background(
                Capsule()
                    .fill(Color.accentColor.opacity(0.15))
            )
            .foregroundStyle(Color.accentColor)
    }
}

extension LibraryIntelligenceCenter.ChunkingPlan.Strategy {
    fileprivate var displayName: String {
        switch self {
        case .balanced: return "Balanced"
        case .densePrecision: return "Precision"
        case .elastic: return "Elastic"
        }
    }
}

struct ReembedStatusBanner: View {
    let progress: ReembedProgress
    /// Another rebuild of the library runs first (`RAGService.librariesBeingRebuilt`).
    var isWaiting = false

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack {
                Label(
                    isWaiting ? "Waiting to rebuild" : "Rebuilding embeddings",
                    systemImage: isWaiting ? "hourglass" : "arrow.triangle.2.circlepath"
                )
                .font(.subheadline.weight(.semibold))
                Spacer()
                if progress.total > 0, !isWaiting {
                    Text("\(progress.completed)/\(progress.total)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !isWaiting {
                ProgressView(value: progress.percentage)
                    .tint(.orange)
            }

            if !progress.currentFilename.isEmpty {
                Text(progress.currentFilename)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(
                isWaiting
                    ? "Another rebuild of this library is running. This one starts when it ends. If you close this screen first, the library offers the rebuild again."
                    : "The app is rebuilding these documents so search uses the new settings."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DSSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
    }
}

#Preview {
    ContainerSettingsSheet(
        containerService: ContainerService(),
        ragService: RAGService()
    )
    .environmentObject(SettingsStore(ragService: RAGService()))
}

// MARK: - The guide library (5.8)

extension ContainerSettingsSheet {
    /// The guide library, a permanent part of the app (5.8, 2026-11-18): its settings show what it is and change nothing.
    var isGuideLibrary: Bool {
        containerService.isGuideLibrary(activeContainer?.id)
    }

    var guideLibrarySection: some View {
        Section {
            Label {
                Text(
                    "The OpenIntelligence Guide comes with the app and stays as it is. Its guides can't be changed, removed or added to, and the library can't be deleted. Ask it how the app works. Your own files go in your own libraries."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "book.closed.fill")
                    .foregroundStyle(Color.accentColor)
            }
        } header: {
            Text(activeContainer?.name ?? ContainerService.guideLibraryName)
        }
    }
}
