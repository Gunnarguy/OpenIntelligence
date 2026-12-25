//
//  OpenIntelligenceApp.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 10/9/25.
//

#if os(iOS)
import BackgroundTasks
#endif
import Combine
import SwiftUI
import TipKit

@main
struct OpenIntelligenceApp: App {
    #if os(iOS)
    /// For Home Screen quick actions only; see `QuickActions.swift`.
    @UIApplicationDelegateAdaptor(OpenIntelligenceAppDelegate.self) private var appDelegate
    #elseif os(macOS)
    /// For the Services menu only; see `MacServicesProvider.swift`.
    @NSApplicationDelegateAdaptor(OpenIntelligenceMacAppDelegate.self) private var macAppDelegate
    /// The menu bar item, which Settings, Appearance turns off (`MenuBarAsk`).
    @AppStorage(MenuBarAsk.visibilityKey) private var showsMenuBarItem = true
    #endif

    init() {
        #if DEBUG
        // `--probe-pcc-reasoning` asks Private Cloud Compute one fixed question at each reasoning level and quits,
        // before any service, scene or cache step runs (5.8; `DebugPCCReasoningProbe`).
        DebugPCCReasoningProbe.runAndExitIfRequested()
        #endif

        // Before anything can load a model: Core ML's old compiled copies go once per app version (5.8).
        ModelCompileCache.clearOncePerVersion()

        #if DEBUG
        DebugRAGValidationHarness.runHeadlessIfNeeded()
        DebugEmbeddingBench.runIfRequested()
        DebugEmbeddingBench.runProvidersIfRequested()
        UITestSupport.configure()
        #endif

        #if targetEnvironment(macCatalyst)
        // Disable automatic window tabbing on macOS to prevent duplicate window tabs
        if let nsWindowClass = NSClassFromString("NSWindow") as? NSObject.Type {
            nsWindowClass.setValue(false, forKey: "allowsAutomaticWindowTabbing")
        }
        #endif

        // Which documents are the app's guides, for every engine: an action builds its own.
        RAGService.appGuideCheck = { SampleDocumentManager.shared.isGuide(filename: $0.filename) }

        configureIngestionRuntimeBridge()
        configureQueryRuntimeBridge()

        // Routes a tapped notification to the screen its result is on.
        CompletionNotificationService.shared.install()

        // Starts the monitor that reads iOS 27's request to scale back, so the import and
        // reasoning loops see it from launch and not from the first screen that shows the HUD.
        _ = SystemStateMonitor.shared

        // Prepares the embedding model for this device when the system's cache has no entry for it.
        // Not under the validation harness, whose timings it would sit beside.
        // And the reranker, whose first load after an install compiles it for the Neural Engine (5.8).
        #if DEBUG
            if !DebugRAGValidationHarness.isEnabled {
                EmbeddingModelWarmup.scheduleAfterLaunch()
                RerankerWarmup.scheduleAfterLaunch()
            }
        #else
            EmbeddingModelWarmup.scheduleAfterLaunch()
            RerankerWarmup.scheduleAfterLaunch()
        #endif

        // Configure TipKit for contextual user guidance
        AppTipConfiguration.configure()

        MetricDiagnostics.start()

        // Register background tasks for index maintenance
        #if os(iOS)
        registerBackgroundTasks()
        // "Scan into Library" on an iPhone that isn't locked runs in the app, not in its Lock Screen camera: it opens
        // the app's scanner then (5.7).
        ScanIntoLibraryIntent.openCaptureInApp = { AppNavigationRequest.post(.scanDocument) }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .macWithoutFocusRings()
        }
        .commands {
            OpenIntelligenceCommands()
            #if os(macOS)
                // View > Show/Hide Sidebar and the toolbar's commands, as every Mac app with a sidebar has them (5.8).
                SidebarCommands()
                ToolbarCommands()
            #endif
        }
        #if os(macOS)
            // A new window opens at 70% of the screen's width and 75% of its usable height, centred (5.8). With
            // no default the first window took its content's smallest size, about 900 by 450 points on the
            // owner's Mac. macOS restores the size a person last left a window at, so this decides only the
            // first launch and windows opened with File > New Window where none is remembered.
            .defaultWindowPlacement { _, context in
                let visible = context.defaultDisplay.visibleRect
                let size = CGSize(width: visible.width * 0.7, height: visible.height * 0.75)
                return WindowPlacement(
                    CGPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2), size: size)
            }
        #endif
        #if os(macOS)
        // Settings is its own window on the Mac, opened from the app menu or with Command-comma (5.8 Mac redesign;
        // Human Interface Guidelines, "Settings", read 2026-11-18). It was a tab of the main window.
        Settings {
            MacSettingsWindowRoot()
        }
        .windowResizability(.contentMinSize)
        Window("Semantic Atlas", id: MacAtlasWindowRoot.windowID) {
            MacAtlasWindowRoot()
        }
        .defaultSize(width: 1100, height: 760)
        #endif
        #if os(macOS)
        MenuBarExtra(isInserted: $showsMenuBarItem) {
            MenuBarAsk()
        } label: {
            Image(nsImage: MenuBarAsk.icon)
                .accessibilityLabel("OpenIntelligence")
        }
        .menuBarExtraStyle(.window)
        #endif
    }

    private func configureIngestionRuntimeBridge() {
        IngestionRuntimeBridge.shared.configureContinuedIngestionHandler = { run, expiration in
            BackgroundTaskService.shared.configureContinuedIngestion(
                run: run,
                expiration: expiration
            )
        }
        IngestionRuntimeBridge.shared.beginUserInitiatedIngestionHandler = { title, subtitle in
            AppStateReporting.importBegan()
            BackgroundTaskService.shared.beginUserInitiatedIngestion(
                title: title,
                subtitle: subtitle
            )
        }
        IngestionRuntimeBridge.shared.updateContinuedIngestionProgressHandler = { title, subtitle, fraction in
            BackgroundTaskService.shared.updateContinuedIngestionProgress(
                title: title,
                subtitle: subtitle,
                fraction: fraction
            )
        }
        IngestionRuntimeBridge.shared.completeUserInitiatedIngestionHandler = { success, stoppedByPerson in
            AppStateReporting.importEnded()
            BackgroundTaskService.shared.completeUserInitiatedIngestion(
                success: success, stoppedByPerson: stoppedByPerson)
            // The list still holds what ended here (`syncIngestionLiveActivity`).
            let ended = RAGService.activePresentedInstance?.currentImportItems ?? []
            CompletionNotificationService.shared.importFinished(
                success: success, isRebuild: ImportProgress.isRebuild(ended))
        }
        IngestionRuntimeBridge.shared.beginForegroundFallbackIngestionHandler = { reason in
            BackgroundTaskService.shared.beginForegroundFallbackIngestionExtensionIfNeeded(reason: reason)
        }
        IngestionRuntimeBridge.shared.endForegroundFallbackIngestionHandler = {
            BackgroundTaskService.shared.endForegroundFallbackIngestionExtension()
        }
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
        if #available(iOS 17.0, *) {
            IngestionRuntimeBridge.shared.restoreLiveActivityHandler = {
                IngestionLiveActivityService.shared.restoreExistingActivityIfNeeded()
            }
            IngestionRuntimeBridge.shared.syncLiveActivityHandler = { items, containerName in
                IngestionLiveActivityService.shared.sync(items: items, containerName: containerName)
            }
            IngestionRuntimeBridge.shared.finishLiveActivityHandler = { items, containerName in
                IngestionLiveActivityService.shared.finish(items: items, containerName: containerName)
            }
            IngestionRuntimeBridge.shared.endLiveActivityHandler = {
                // Called when the import's tracked items are gone without finishing (stopped,
                // dismissed or cleared), where the complete handler is not, so the import's state
                // ends here too.
                AppStateReporting.importEnded()
                BackgroundTaskService.shared.importWasStopped()
                IngestionLiveActivityService.shared.endCurrentActivity(finalState: nil)
            }
        } else {
            IngestionRuntimeBridge.shared.restoreLiveActivityHandler = nil
            IngestionRuntimeBridge.shared.syncLiveActivityHandler = nil
            IngestionRuntimeBridge.shared.finishLiveActivityHandler = nil
            IngestionRuntimeBridge.shared.endLiveActivityHandler = { AppStateReporting.importEnded() }
        }
#else
        IngestionRuntimeBridge.shared.restoreLiveActivityHandler = nil
        IngestionRuntimeBridge.shared.syncLiveActivityHandler = nil
        IngestionRuntimeBridge.shared.finishLiveActivityHandler = nil
        // No Live Activity here; the hook still says the import's tracked items are gone.
        IngestionRuntimeBridge.shared.endLiveActivityHandler = { AppStateReporting.importEnded() }
#endif
    }

    private func configureQueryRuntimeBridge() {
        #if os(iOS) && canImport(ActivityKit) && !targetEnvironment(macCatalyst)
            QueryLiveActivityService.shared.endLeftovers()
            // Search setup's Live Activity (5.8): the status type is compiled into the engine framework too, which
            // has no Live Activities, so the app hands it this.
            RerankerSetupStatus.shared.onLiveEvent = { event in
                switch event {
                case .started: SearchSetupLiveActivity.shared.watch()
                case .finished: SearchSetupLiveActivity.shared.finished()
                case .paused: SearchSetupLiveActivity.shared.paused()
                }
            }
        #endif
        QueryRuntimeBridge.shared.configureContinuedQueryHandler = { run, expiration in
            BackgroundTaskService.shared.configureContinuedQuery(
                run: run,
                expiration: expiration
            )
        }
        QueryRuntimeBridge.shared.beginUserInitiatedQueryHandler = { title, subtitle in
            AppStateReporting.answerBegan()
            // Every answer asks iOS for continued background time (5.8, 2026-11-19), on-device answers included.
            // From 2026-11-04 an answer kept on the device asked for none, because iOS rate-limits Apple's model for an
            // app in the background and the extra time bought one more model call. The answer then had the usual 30 s
            // after the app left and paused until it was opened: on the owner's iPhone on 2026-11-19 answers asked while
            // leaving paused at 10:36:58 and 10:41:01, where they had finished in the background before 11-04. Retrieval,
            // embedding and reranking are not rate-limited (the Neural Engine is allowed in the background with the
            // continued-processing inference entitlement), and in the background an answer now makes one model call
            // (`RAGService.answerIsInBackground`), which the system's budget allowed at 10:39:26.
            VerificationJournal.record("bgtask.answer.request", ["asked": "true"])
            BackgroundTaskService.shared.beginUserInitiatedQuery(
                title: title,
                subtitle: subtitle
            )
            CompletionNotificationService.shared.answerBegan()
            #if os(iOS) && canImport(ActivityKit) && !targetEnvironment(macCatalyst)
                QueryLiveActivityService.shared.begin(title: title, subtitle: subtitle)
            #endif
        }
        QueryRuntimeBridge.shared.updateContinuedQueryProgressHandler = { title, subtitle, fraction in
            BackgroundTaskService.shared.updateContinuedQueryProgress(
                title: title,
                subtitle: subtitle,
                fraction: fraction
            )
            #if os(iOS) && canImport(ActivityKit) && !targetEnvironment(macCatalyst)
                QueryLiveActivityService.shared.update(title: title, subtitle: subtitle, fraction: fraction)
            #endif
        }
        QueryRuntimeBridge.shared.completeUserInitiatedQueryHandler = { success, stoppedByPerson in
            AppStateReporting.answerEnded()
            BackgroundTaskService.shared.completeUserInitiatedQuery(success: success, stoppedByPerson: stoppedByPerson)
            CompletionNotificationService.shared.answerFinished(success: success)
            #if os(iOS) && canImport(ActivityKit) && !targetEnvironment(macCatalyst)
                QueryLiveActivityService.shared.complete(success: success)
            #endif
        }
        // An answer waiting for the app to come back says so on the Lock Screen and in the system's card (5.8).
        NotificationCenter.default.addObserver(
            forName: RAGService.answerPausedNotification, object: nil, queue: .main
        ) { note in
            let paused = (note.userInfo?["paused"] as? Bool) ?? false
            MainActor.assumeIsolated {
                BackgroundTaskService.shared.setContinuedQueryPaused(paused)
                #if os(iOS) && canImport(ActivityKit) && !targetEnvironment(macCatalyst)
                    QueryLiveActivityService.shared.setPaused(paused)
                #endif
            }
        }
        QueryRuntimeBridge.shared.beginForegroundFallbackQueryHandler = { reason in
            BackgroundTaskService.shared.beginForegroundFallbackQueryExtensionIfNeeded(reason: reason)
        }
        QueryRuntimeBridge.shared.endForegroundFallbackQueryHandler = {
            BackgroundTaskService.shared.endForegroundFallbackQueryExtension()
        }
    }

    // MARK: - Background Tasks

    /// Register background processing and refresh tasks
    #if os(iOS)
    private func registerBackgroundTasks() {
        #if !targetEnvironment(macCatalyst)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: BackgroundTaskService.continuedIngestionIdentifier,
            using: nil
        ) { task in
                guard let continuedTask = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }

                BackgroundTaskService.shared.handleContinuedIngestion(task: continuedTask)
            }

            BGTaskScheduler.shared.register(
                forTaskWithIdentifier: BackgroundTaskService.continuedQueryIdentifier,
                using: nil
            ) { task in
                guard let continuedTask = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }

                BackgroundTaskService.shared.handleContinuedQuery(task: continuedTask)
            }
        #endif

        // These three on the main queue: their handlers run on the main actor, and `nil` is a background queue.
        // Background index maintenance (vector DB compaction, entity index cleanup)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: "com.openintelligence.index-maintenance",
            using: DispatchQueue.main
        ) { task in
            guard let processingTask = task as? BGProcessingTask else { return task.setTaskCompleted(success: false) }
            BackgroundTaskService.shared.handleIndexMaintenance(task: processingTask)
        }

        // Background Spotlight re-index (keeps system search up to date)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: "com.openintelligence.spotlight-reindex",
            using: DispatchQueue.main
        ) { task in
            guard let processingTask = task as? BGProcessingTask else { return task.setTaskCompleted(success: false) }
            BackgroundTaskService.shared.handleSpotlightReindex(task: processingTask)
        }

        // Periodic app refresh (precompute embeddings, cache warmup)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: "com.openintelligence.app-refresh",
            using: DispatchQueue.main
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else { return task.setTaskCompleted(success: false) }
            BackgroundTaskService.shared.handleAppRefresh(task: refreshTask)
        }

    }
    #endif
}
