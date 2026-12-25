//
//  AppServices.swift
//  OpenIntelligence
//
//  The app's engine and the services around it, built once per launch and shared by every window (5.8).
//
//  `ContentView.init` used to build its own engine, iCloud sync, library list, billing, plan and settings, and it runs
//  for each window and again whenever SwiftUI rebuilds the view. SwiftUI keeps the first set a window gets, but each set
//  starts its launch work as it is built (restoring the import queue, the passages check, a sync pass), so a set it
//  discarded kept working on the same files. On the owner's Mac on 2026-11-03, one launch with two windows logged the
//  relaunch check four times and started two rebuilds of the same 14 documents 29 ms apart, each clearing the same
//  document's passages. An iPad with two windows did the same.
//

import Combine
import Foundation

@MainActor
final class AppServices {
    static let shared = AppServices()

    let workspaceSyncService: WorkspaceSyncService
    let containerService: ContainerService
    let entitlementStore: EntitlementStore
    let ragService: RAGService
    let settingsStore: SettingsStore
    let modelResolutionService: ModelResolutionService
    let screenshotMode: ScreenshotMode
    /// The introduction's steps. The Mac's Settings window had a copy of its own through 5.9, so Replay Introduction
    /// there opened nothing (2026-12-24).
    let onboardingStore = OnboardingStateStore()
    private var observations: Set<AnyCancellable> = []
    #if os(macOS)
        private var keepAwake: NSObjectProtocol?
    #endif

    private init() {
        #if DEBUG
            DebugRAGValidationHarness.configureStorageIfNeeded()
            // The development journal's launch time and its main-thread watchdog (5.8): both start with the app. Not
            // in a test host, where a test's own main-thread work would write stalls into the journal it is checking.
            _ = VerificationJournal.launchedAt
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                MainThreadWatchdog.shared.start()
            }
        #endif
        let screenshotMode = ScreenshotMode.current
        self.screenshotMode = screenshotMode
        #if DEBUG
            if !screenshotMode.isEnabled {
                StoreKitTestHarness.startIfNeeded()
            }
        #endif
        workspaceSyncService = WorkspaceSyncService()
        containerService = ContainerService()
        let billingService = StoreKitBillingService()
        entitlementStore = EntitlementStore(billingService: billingService)
        let ragService = RAGService(containerService: containerService, entitlementStore: entitlementStore)
        // The app's engine is the one actions reach for imports, lists and conversations. It sets
        // itself here; an engine an action builds for one question registers only when none is set.
        RAGService.activePresentedInstance = ragService
        ragService.isTheAppsEngine = true
        // The app's guides don't count toward the plan's documents (5.8), wherever they were imported.
        ragService.isAppGuide = { SampleDocumentManager.shared.isGuide(filename: $0.filename) }
        self.ragService = ragService
        settingsStore = SettingsStore(ragService: ragService)
        modelResolutionService = ModelResolutionService(ragService: ragService, settingsStore: settingsStore)
        observeSwitches()
        #if os(macOS)
            // Keep the Mac from idle-sleeping or App Nap slowing an import, as `reembedDocuments` does for a rebuild
            // (2026-12-24). iPhone and iPad keep the screen on (`ContentView`).
            ragService.$isProcessing
                .removeDuplicates()
                .sink { [weak self] isWorking in self?.keepMacAwake(isWorking) }
                .store(in: &observations)
        #endif
    }

    /// What two switches in Settings undo when they are turned off. Here and not in the main window's view, which is
    /// gone when only the Mac's Settings window is open (2026-12-24).
    private func observeSwitches() {
        // Off removes what the app gave Spotlight and Siri; on lists the libraries again (5.7).
        settingsStore.$enableSpotlightIndexing
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { isOn in SpotlightIndexService.shared.indexingSwitched(on: isOn) }
            .store(in: &observations)
        settingsStore.$enableBackgroundMaintenance
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { isOn in if !isOn { BackgroundTaskService.shared.cancelMaintenance() } }
            .store(in: &observations)
    }

    #if os(macOS)
        private func keepMacAwake(_ isWorking: Bool) {
            if isWorking, keepAwake == nil {
                keepAwake = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleSystemSleepDisabled], reason: "Working on your documents")
            } else if !isWorking, let held = keepAwake {
                ProcessInfo.processInfo.endActivity(held)
                keepAwake = nil
            }
        }
    #endif
}

extension RAGService {
    /// Whether an import on this device keeps the libraries from being read again after an iCloud change. The two screens
    /// that do so counted every unfinished row through 5.9, so an import left paused, or another device's import shown
    /// here, kept changes from arriving until the app was reopened (2026-12-24).
    @MainActor
    var importHoldsBackReload: Bool {
        Self.holdsBackReload(ingestionItems, nothingInHand: ingestionTask == nil && !ingestionPausedByPerson)
    }

    /// - Parameter nothingInHand: no import has run and paused since the app opened. One paused at the person's word may
    ///   have passages in memory that a reload would drop; one found paused at launch has none.
    nonisolated static func holdsBackReload(
        _ items: [IngestionItem], nothingInHand: Bool, device: String = WorkspaceSyncService.currentDeviceID()
    ) -> Bool {
        items.contains { item in
            guard !item.stage.isTerminal, !isAnotherDevicesItem(item, device: device) else { return false }
            if item.stage == .paused { return !nothingInHand }
            // Waiting for a library that only the reload can bring.
            return !(item.stage == .queued && item.detail == waitingForLibraryDetail)
        }
    }
}
