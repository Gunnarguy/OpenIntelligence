//
//  ContentView.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 10/9/25.
//

import AppIntents
import Combine
import CoreSpotlight
import StoreKit
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    // The app's own, shared by every window (5.8, `AppServices`).
    @ObservedObject private var workspaceSyncService: WorkspaceSyncService
    @ObservedObject private var containerService: ContainerService
    @ObservedObject private var ragService: RAGService
    @ObservedObject private var settingsStore: SettingsStore
    @ObservedObject private var modelResolutionService: ModelResolutionService
    @StateObject private var onboardingStore: OnboardingStateStore
    @StateObject private var whatsNewStore: WhatsNewStore
    @ObservedObject private var entitlementStore: EntitlementStore
    /// Asks for a rating with Apple's sheet after a good answer; see ReviewPromptService for when.
    @ObservedObject private var reviewPrompt = ReviewPromptService.shared
    /// Answers that finished while another tab was showing; badges the Chat tab.
    @ObservedObject private var chatAnswerNotice = ChatAnswerNotice.shared
    /// A Private Cloud Compute consent request from an engine the chat does not show, such as the one
    /// an action builds for its question (5.7). The window in front shows it (`CloudConsentTurn`).
    @ObservedObject private var consentRelay = CloudConsentRelay.shared
    @StateObject private var relayedConsent = CloudConsentTurn()
    #if DEBUG
        @State private var uiTestSource: UITestSource?
    #endif
    @State private var windowID = UUID()
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL
    /// A crash report saved since the app last offered one (`CrashReports`, 5.7).
    @State private var crashReportToOffer: URL?
    /// The crash report being emailed, with its file attached (`CrashReportMail`, 5.9).
    @State private var crashReportMail: CrashReportMail?
    /// What could not be added of what was shared from another app's share sheet, and what was (5.7).
    @State private var sharedItemsMessage: SharedItemsMessage?
    @State private var selectedTab: Tab = .chat
    /// Rebuilds the Chat tab's stack when Chat goes blank under its own tab (5.8, `checkChatStillShown`).
    @State private var chatStackID = UUID()
    @State private var chatOnScreen = false
    @State private var chatRebuiltAt: Date?
    @State private var previousScenePhase: ScenePhase = .inactive
    @State private var showVisualValidationDashboard = false
    @State private var showOnboardingPlans = false
    #if os(macOS)
        /// The Mac window's sidebar row (5.8 Mac redesign, `macWindowContent`).
        @State private var macSidebarSelection: MacSidebarItem? = .area(.chat)
        /// The areas built so far; each is kept once built.
        @State private var macBuiltAreas: Set<Tab> = [.chat]
        /// The area to return to when Settings is asked for (it opens its own window).
        @State private var previousMacArea: Tab = .chat
        @Environment(\.openSettings) private var openSettings
        /// This window's requests between the sidebar, the menu bar and the screens (`MacShellCommands`).
        @StateObject private var macCommands = MacShellCommands()
    #elseif os(iOS)
        /// This window, among an iPad's, for what a link, a notification or an action asks for.
        @State private var windowRequests = WindowRequests()
    #endif
    private let screenshotMode: ScreenshotMode

    /// This window, for the sheet of an action's request.
    private var consentWindow: ConsentWindow {
        #if os(macOS)
            return ConsentWindow(id: windowID, of: macCommands)
        #else
            return ConsentWindow(id: windowID, of: windowRequests)
        #endif
    }

    init() {
        // One engine and one sync for the app, whatever the number of windows (5.8, `AppServices`).
        let services = AppServices.shared
        self.screenshotMode = services.screenshotMode
        workspaceSyncService = services.workspaceSyncService
        containerService = services.containerService
        ragService = services.ragService
        settingsStore = services.settingsStore
        modelResolutionService = services.modelResolutionService
        entitlementStore = services.entitlementStore
        if screenshotMode.isEnabled {
            let suite = "OpenIntelligence.Screenshots"
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            defaults.removePersistentDomain(forName: suite)
            _onboardingStore = StateObject(wrappedValue: OnboardingStateStore(defaults: defaults))
            _whatsNewStore = StateObject(wrappedValue: WhatsNewStore(defaults: defaults))
        } else {
            _onboardingStore = StateObject(wrappedValue: services.onboardingStore)
            _whatsNewStore = StateObject(wrappedValue: WhatsNewStore())
        }
        if let initialTab = screenshotMode.initialTab {
            _selectedTab = State(initialValue: initialTab)
        }
    }

    enum Tab {
        case chat, documents, visualizations, database, settings
    }

    private var libraryNames: [String] {
        containerService.containers.map { "\($0.id.uuidString):\($0.name)" }
    }

    private var shouldShowChecklistLauncher: Bool {
        guard !screenshotMode.isEnabled else { return false }
        return onboardingStore.hasOutstandingSteps && !onboardingStore.isChecklistVisible
    }

    private var hasICloudSyncAccess: Bool {
        entitlementStore.effectiveTier.isAtLeast(.pro)
    }

    /// Computed accent color from settings, with system default fallback
    private var appAccentColor: Color {
        if let hex = settingsStore.appAccentColorHex, let color = Color(hex: hex) {
            return color
        }
        return .accentColor
    }

    /// Hands the rating request to StoreKit two seconds on, and only while the app is in front. Until 5.8 it was
    /// made, and recorded as made for this version, even when the person had already switched away, where no sheet
    /// can show: that spent the version's one ask on nothing. Held instead, it is made on the next return.
    private func askForRatingWhenInFront() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard reviewPrompt.wantsPrompt else { return }
            guard scenePhase == .active else {
                VerificationJournal.record("review.held", ["why": "notInFront"])
                return
            }
            requestReview()
            // Apple decides whether the sheet shows; this records only that it was asked (5.8).
            VerificationJournal.record("review.requested")
            reviewPrompt.didAsk()
        }
    }

    var body: some View {
        ZStack {
            #if os(macOS)
                macWindowContent
            #else
                tabViewContent
            #endif

            if onboardingStore.isChecklistVisible, !screenshotMode.isEnabled {
                OnboardingChecklistView(
                    ragService: ragService,
                    onOpenSettings: { selectedTab = .settings },
                    onOpenChat: { selectedTab = .chat }
                )
                // Modal for VoiceOver (5.7): the welcome screen covers Chat, and VoiceOver should stay on it.
                // `accessibilityHidden` on the tabs did not take Chat out of Apple's audit, and this does not either
                // (it still lists Chat's pills behind the welcome screen); what VoiceOver does here is not checked on a
                // device.
                .accessibilityAddTraits(.isModal)
                .transition(.opacity.combined(with: .scale))
                .zIndex(1)
            }
        }
        .tint(appAccentColor)
        #if os(iOS) && canImport(ActivityKit) && !targetEnvironment(macCatalyst)
            // The widgets and Live Activities draw in this color too (5.8), read from the app group.
            .onChange(of: settingsStore.appAccentColorHex, initial: true) { _, chosen in
                LiveActivityTint.share(chosen: chosen)
            }
        #endif
        .task {
            // The first check of a launch, once the library list has had a moment to load. No scene change fires
            // at launch.
            try? await Task.sleep(for: .seconds(3))
            Task { await checkWatchedFolders() }
            // The overviews and tags still waiting when the app closed, and those of files 5.9 read in pieces. Nothing
            // starts before the documents are read.
            while !ragService.hasLoadedDocumentsFromDisk, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            ragService.runDeferredEnrichmentsIfNeeded()
        }
        .task {
            RAGService.importEnded = { ImportedFileStaging.importEnded(of: $0, error: $1) }
            await offerFilesLeftFromAnEarlierRun()
        }
        #if DEBUG
            .task {
                await UITestSupport.runSourceScreens(engine: ragService) { document, chunk in
                    uiTestSource = UITestSource(document: document, chunk: chunk)
                }
            }
            .sheet(item: $uiTestSource) { source in
                SourceTextView(
                    document: source.document, passage: source.chunk.chunk.content, chunk: source.chunk, lookup: nil)
            }
        #endif
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            // A Spotlight result: open the library or the document that was tapped. Through 5.6 this
            // read a "containerId" the index never wrote, so it always fell back to the Documents tab
            // of whatever library was active.
            guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
            VerificationJournal.record(
                "spotlight.open", ["kind": identifier.split(separator: "-").first.map(String.init) ?? "?"])
            wasHandedSomething()
            Self.openedFromSpotlight = Date()
            AppNavigationRequest.post(AppLink.destination(forSpotlightIdentifier: identifier) ?? .documents)
        }
        // Handoff: what another of the person's devices had open (5.7).
        .onContinueUserActivity(AppActivity.chat, perform: continueActivity)
        .onContinueUserActivity(AppActivity.documents, perform: continueActivity)
        .onContinueUserActivity(AppActivity.viewingDocument, perform: continueActivity)
        .onReceive(AppNavigationRequest.shared.changes) { waiting in
            // With several windows open, the one in front (2026-12-24).
            #if os(macOS)
                guard macCommands.takesRequests else { return }
            #elseif os(iOS)
                guard windowRequests.takesRequests else { return }
            #endif
            // One at a time, oldest first. A request this view finishes is removed, which sends the
            // next one; a request a screen has to finish stays first until that screen takes it.
            if let destination = waiting.first { route(destination) }
        }
        .onAppear {
            // Shows each request's tab and library as it is posted, whichever screen takes it.
            #if os(macOS)
                AppNavigationRequest.shared.onPost = { destination in
                    if let front = MacShellCommands.front { front.posted.send(destination) } else { show(destination) }
                }
            #elseif os(iOS)
                AppNavigationRequest.shared.onPost = { destination in
                    if let front = WindowRequests.front, front !== windowRequests {
                        front.posted.send(destination)
                    } else {
                        show(destination)
                    }
                }
                windowRequests.cameForward()
            #endif
        }
        // What the tour's rules read (5.8): whether the welcome is closed, and how many documents and libraries
        // there are. Someone who asked before 5.8 counts as having had an answer, so the composer's tip is for new
        // people only.
        .onChange(of: onboardingStore.isChecklistVisible, initial: true) { _, visible in
            // Screenshot runs never show the welcome, so nothing is over the tips there.
            TourContext.welcomeClosed = !visible || screenshotMode.isEnabled
            if onboardingStore.hasAskedFirstQuery, TourContext.answers == 0 { TourContext.answers = 1 }
        }
        .onChange(of: libraryNames, initial: true) { old, libraries in
            TourContext.libraries = libraries.count
            // Siri's phrases name libraries too: one made, renamed or deleted without a document added or removed was not
            // known to them until the next launch (2026-12-24).
            if old != libraries { RAGAppShortcutsProvider.updateAppShortcutParameters() }
        }
        .onChange(of: ragService.documents.count, initial: true) { _, _ in
            TourContext.documents = ragService.documents.count
            // Siri's phrases that name a document or a library ("Summarize Lease.pdf in ...") are
            // built from the items that exist. Nothing told the system when they changed.
            RAGAppShortcutsProvider.updateAppShortcutParameters()
        }
        .onOpenURL { url in
            handleOpenURL(url)
        }
        .overlay(alignment: .bottomTrailing) {
            if shouldShowChecklistLauncher {
                OnboardingChecklistLauncher(
                    completedSteps: onboardingStore.completedStepCount,
                    totalSteps: onboardingStore.totalStepCount,
                    action: onboardingStore.refreshChecklistVisibilityIfNeeded,
                    onDismissPermanently: onboardingStore.skipPermanently
                )
                .padding(.trailing, 24)
                .padding(.bottom, 28)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        // The one-time "Setting up search" card, on every tab, while the reranker compiles after an install (5.8).
        .overlay(alignment: .top) {
            if !screenshotMode.isEnabled {
                // The X-Ray legend steps aside while this card is up (`FloatingLegendWindowManager`), so the card
                // keeps one place at the top.
                RerankerSetupCard()
                    .padding(.top, DSSpacing.sm)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: onboardingStore.isChecklistVisible)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: onboardingStore.hasDismissedPermanently)
        #if canImport(UIKit)
            // The hardware legend floats in its own window above everything. It waits for the
            // welcome screen to close before it first shows up.
            .onChange(of: onboardingStore.isChecklistVisible && !screenshotMode.isEnabled, initial: true) {
                _, visible in
                FloatingLegendWindowManager.shared.setWelcomeScreenVisible(visible)
            }
        #endif
        .environmentObject(onboardingStore)
        .environmentObject(entitlementStore)
        .environmentObject(workspaceSyncService)
        .environmentObject(containerService)
        .sheet(isPresented: $showVisualValidationDashboard) {
            #if DEBUG
                ValidationDashboardView(ragService: ragService, settingsStore: settingsStore)
            #else
                EmptyView()
            #endif
        }
        // `DocumentLibraryView` (and other tabs) relies on SettingsStore via @EnvironmentObject.
        // Previously we only injected it on the Settings tab, which caused a runtime crash when
        // Documents tried to create a new library (it reads settings.defaultEmbeddingProvider).
        .environmentObject(settingsStore)
        .environmentObject(modelResolutionService)
        // The rating request, two seconds after a verified answer has landed so
        // the sheet never covers the answer itself. StoreKit decides whether
        // it actually appears (at most three times a year).
        .onChange(of: reviewPrompt.wantsPrompt) { _, wants in
            guard wants else { return }
            askForRatingWhenInFront()
        }
        // The one look at the plans that comes at the end of setup rather than at a limit.
        // Only when the checklist was finished (not skipped), free tier only, once per install,
        // and a beat after the chat appears so it never lands on top of the transition.
        .onChange(of: onboardingStore.hasDismissedPermanently) { _, dismissed in
            guard dismissed, onboardingStore.wasCompletedProperly, !screenshotMode.isEnabled else { return }
            let isFree = !entitlementStore.effectiveTier.isAtLeast(.pro)
            guard PlanAskService.shared.noteOnboardingCompleted(isFreeTier: isFree) else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                showOnboardingPlans = true
            }
        }
        .sheet(isPresented: $showOnboardingPlans) {
            // Attached below the .environmentObject block, so this sheet inherits none of it, and
            // PlanUpgradeSheet reads EntitlementStore as it draws. Without this line SwiftUI traps:
            // build 469 crashed 1.5 s after setup's "Start Asking" (simulator, 2026-09-22).
            PlanUpgradeSheet(entryPoint: .onboarding)
                .environmentObject(entitlementStore)
        }
        // Proactively refresh StoreKit products once the root view appears.
        // In production this fetches App Store Connect products; in DEBUG/simulator,
        // this will emit a single warning if no StoreKit configuration is present.
        // `onDismiss` rather than a callback from the Done button: a sheet can also be
        // swiped away, which is how most people close one, and that path never invoked
        // the button's action — so the sheet would return on the next launch. Marking
        // seen here covers every route out.
        .sheet(
            item: $whatsNewStore.pendingRelease,
            onDismiss: {
                whatsNewStore.markSeen()
            }
        ) { release in
            WhatsNewView(release: release)
        }
        .onReceive(NotificationCenter.default.publisher(for: CrashReports.didSave)) { _ in
            offerCrashReportIfAny()
        }
        .alert(
            "OpenIntelligence closed unexpectedly",
            isPresented: Binding(get: { crashReportToOffer != nil }, set: { if !$0 { crashReportToOffer = nil } }),
            presenting: crashReportToOffer
        ) { report in
            Button("Email Report") {
                crashReportMail = CrashReportMail(report: report)
            }
            Button("Not Now", role: .cancel) {}
        } message: { _ in
            Text(
                "A report of where it stopped was saved on this device. It has the app and system versions, the device model and the app's code that was running, and none of your documents, questions or answers. You can also email or share it later from Settings, About."
            )
        }
        .crashReportMail($crashReportMail)
        .modifier(SharedItemsAlert(message: $sharedItemsMessage))
        .relayedConsentSheet(for: consentRelay.request?.record, turn: relayedConsent, in: consentWindow)
        .task {
            // Screenshot runs wipe their defaults suite on launch, which would read as
            // a fresh install and stay silent anyway; skipping keeps captures clean.
            if !screenshotMode.isEnabled {
                whatsNewStore.evaluateOnLaunch()
            }
            offerCrashReportIfAny()
            // A Focus that changed while the app was closed (5.7). Not awaited here, so nothing
            // below waits on the system's answer.
            if !screenshotMode.isEnabled {
                let libraries = containerService
                Task { await LibraryFocusFilterIntent.applyCurrent(to: libraries) }
                // Once: a tap on a document's or a library's entry made by 5.7 to 5.9 may not open it.
                Task { await SpotlightIndexService.shared.rewriteEntriesOnce() }
                SpotlightIndexService.shared.removeEntriesLeftBehindOnce()
            }
            #if DEBUG
                let environment = ProcessInfo.processInfo.environment
                let arguments = ProcessInfo.processInfo.arguments
                let shouldRunGenerationAudit =
                    environment["OPENINTELLIGENCE_RUN_GENERATION_AUDIT"] == "1"
                    || arguments.contains("-OPENINTELLIGENCE_RUN_GENERATION_AUDIT")
                if shouldRunGenerationAudit {
                    Log.warning(
                        "[GenerationAudit] Startup audit flag ignored in this build configuration", category: .llm)
                    exit(0)
                }

                if DebugRAGValidationHarness.isEnabled {
                    if DebugRAGValidationHarness.isVisualModeEnabled {
                        ragService.clearIngestionQueue()
                        selectedTab = .documents

                        Task.detached(priority: .userInitiated) {
                            do {
                                let _ = try await DebugRAGValidationHarness.runIfNeeded(
                                    ragService: ragService,
                                    settingsStore: settingsStore
                                )
                                await MainActor.run {
                                    showVisualValidationDashboard = true
                                }
                            } catch {
                                await MainActor.run {
                                    showVisualValidationDashboard = true
                                }
                            }
                        }
                    } else {
                        // Whichever path wins the run gate is the one that must print and exit.
                        // `runHeadlessIfNeeded` in `App.init` does the same, and on macOS it is
                        // usually the winner. On the simulator this task claims the gate first, so
                        // without the exit here the process would finish the validation and then sit
                        // there forever, which is indistinguishable from a hung run to the caller
                        // driving it through `simctl launch`.
                        if let report = try? await DebugRAGValidationHarness.runIfNeeded(
                            ragService: ragService,
                            settingsStore: settingsStore
                        ) {
                            print(report)
                            fflush(stdout)
                            exit(0)
                        }
                        return
                    }
                }
            #endif

            await entitlementStore.billingService.refreshProducts()
            // Auto-reconcile existing purchases on launch so paid users
            // are recognized immediately after reinstall or device change.
            await entitlementStore.reconcileEntitlementsOnLaunch()
            recordBillingTier(trigger: "launch", from: nil)

            // Timed (5.8): an 8-second launch freeze on the owner's iPhone on 2026-11-13 began right after the line above.
            let refreshStarted = Date()
            await refreshSharedWorkspaceIfNeeded(forceReload: true)
            VerificationJournal.record(
                "launch.workspaceRefresh", .ok, durationMs: Date().timeIntervalSince(refreshStarted) * 1000)

            if screenshotMode.shouldImportSamples {
                await importSamplesIfNeeded()
            }
        }
        #if DEBUG
            .onChange(of: entitlementStore.effectiveTier) { old, _ in
                recordBillingTier(trigger: "change", from: old)
            }
        #endif
        .onChange(of: ragService.isProcessing) { _, isWorking in
            #if canImport(UIKit) && !os(visionOS)
                // An import or a rebuild can run for many minutes with nobody touching the screen.
                // Once the phone locks, iOS gives the app about half a minute before it stops it.
                UIApplication.shared.isIdleTimerDisabled = isWorking
            #endif
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // A rating request held because the app wasn't in front is made when it comes back (5.8).
            if newPhase == .active, reviewPrompt.wantsPrompt { askForRatingWhenInFront() }
            handleScenePhaseChange(from: oldPhase, to: newPhase)
        }
        // The "Your Library" widget shows the open library and its document count (5.7, `WidgetSnapshot`), written
        // once an import ends rather than for every document it adds.
        .onChange(of: widgetLibrary, initial: true) { _, library in
            guard !library.importing else { return }
            WidgetSnapshot.recordLibrary(id: library.id, name: library.name, documentCount: library.documentCount)
        }
        .onChange(
            of: containerService.containers.map { "\($0.id.uuidString):\($0.syncMode.rawValue)" }.joined(separator: "|")
        ) { _, _ in
            Task { @MainActor in
                await refreshSharedWorkspaceIfNeeded(forceReload: true)
            }
        }
        // Throttled (5.8, `ObservedChangeThrottle`): a pass's own writes into iCloud come back as a change.
        .onChange(of: workspaceSyncService.observedWorkspaceChangeCount) { _, _ in
            ObservedChangeThrottle.run("contentView.workspaceRefresh") {
                await refreshSharedWorkspaceIfNeeded(forceReload: true)
            }
        }
        .onChange(of: selectedTab) { oldTab, newTab in
            // Stamp the tap so the destination can report how long it took to become
            // usable. Every previous measurement of the Documents tab timed work that
            // happens *after* the view appears, which is why they all came back fast
            // while the tab still felt slow.
            NavigationTiming.begin(String(describing: newTab))
            Log.warning("[TabBar] Selected tab changed from \(oldTab) to \(newTab)", category: .ui)
            VerificationJournal.record(
                "ui.tab",
                [
                    "to": "\(newTab)", "from": "\(oldTab)", "textSize": Self.journalTextSize(),
                    "scheme": Self.journalScheme(),
                ])
            DSHaptics.tabChanged()
        }
        .onReceive(settingsStore.$hasUserPrimaryOverride) { hasOverride in
            guard hasOverride else { return }
            onboardingStore.markModelSelectionAcknowledged()
        }
    }

    /// The tabs, declared with SwiftUI's `Tab` (iOS 18, macOS 15) in place of `.tabItem` (5.7, roadmap row
    /// "Liquid Glass UI Refresh"). The older form kept the tab bar from the iOS 26 behaviours, among them
    /// shrinking while a list scrolls on iPhone (`tabBarMinimizeBehavior`), which this turns on. It is
    /// `SwiftUI.Tab` because this view has a `Tab` of its own, the selection's type.
    @ViewBuilder
    private var tabViewContent: some View {
        TabView(selection: $selectedTab) {
            SwiftUI.Tab("Chat", systemImage: "bubble.left.and.bubble.right", value: Tab.chat) {
                chatArea
            }
            .badge(chatAnswerNotice.unseenAnswers)

            SwiftUI.Tab("Documents", systemImage: "doc.text.magnifyingglass", value: Tab.documents) {
                documentsArea
            }

            SwiftUI.Tab("Atlas", systemImage: "globe.americas", value: Tab.visualizations) {
                atlasArea
            }

            SwiftUI.Tab("Database", systemImage: "cylinder.split.1x2", value: Tab.database) {
                databaseArea
            }

            SwiftUI.Tab("Settings", systemImage: "gearshape", value: Tab.settings) {
                NavigationStack {
                    SettingsView(ragService: ragService)
                }
                .environmentObject(settingsStore)
                .environmentObject(entitlementStore)
            }
        }
        #if os(iOS)
            .tabBarMinimizeBehavior(.onScrollDown)
            .modifier(WindowRequestsShown(requests: windowRequests, show: { destination in show(destination) }))
            // A page scanned from the Lock Screen can be handed over just after the app comes forward (2026-12-24).
            .task { await LockedCaptureImport.whenAFolderArrives { takeLockedCaptures() } }
        #endif
    }

    #if os(macOS)
        /// The Mac window (5.8 Mac redesign): a sidebar of the four areas, the libraries and the open library's
        /// conversations (`MacSidebar`), and the chosen area beside it. Settings is a window of its own, opened with
        /// Command-comma (`OpenIntelligenceApp`). Each area is built the first time it is chosen and then kept, as a
        /// tab is: rebuilding Chat on every switch would end an answer being written. Only the area in front is
        /// drawn, takes clicks, is read by VoiceOver and gives the window its toolbar items (`macAreaIsActive`).
        private var macWindowContent: some View {
            NavigationSplitView {
                MacSidebar(
                    selection: $macSidebarSelection,
                    commands: macCommands,
                    ragService: ragService,
                    containerService: containerService,
                    unseenAnswers: chatAnswerNotice.unseenAnswers
                )
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
            } detail: {
                ZStack {
                    ForEach(Self.macAreas, id: \.self) { area in
                        if macBuiltAreas.contains(area) {
                            macArea(area)
                                .opacity(selectedTab == area ? 1 : 0)
                                .allowsHitTesting(selectedTab == area)
                                // Nor keyboard focus: Delete in a hidden document table removed documents unseen.
                                .disabled(selectedTab != area)
                                .accessibilityHidden(selectedTab != area)
                                .environment(\.macAreaIsActive, selectedTab == area)
                                .zIndex(selectedTab == area ? 1 : 0)
                        }
                    }
                }
            }
            .frame(minWidth: 760, minHeight: 480)
            .environment(\.macWindowTitle, Self.macAreaTitle(selectedTab))
            .environment(\.macShellCommands, macCommands)
            .focusedSceneObject(macCommands)
            .modifier(MacWindowRequests(commands: macCommands, show: { destination in show(destination) }))
            .onChange(of: macSidebarSelection) { _, item in
                guard let item else { return }
                switch item {
                case .area(let area):
                    selectedTab = area
                case .library(let id):
                    if containerService.activeContainerId != id {
                        NavigationTiming.begin("library")
                        containerService.setActive(id)
                    }
                    if macCommands.libraryCommand != nil {
                        // A library action from the row's menu (settings, storage, delete) runs on the Documents screen.
                        selectedTab = .documents
                    } else {
                        // A click opens the library in the area in front (5.8, 2026-11-19): Chat asks it, Documents lists
                        // it. It always went to Documents, so asking another library took a click on it and then on Chat,
                        // which the owner found clunky. The area's row stays selected; the open library's row is bold.
                        macSidebarSelection = .area(selectedTab)
                    }
                case .thread(let id):
                    selectedTab = .chat
                    if (macCommands.openThread ?? ragService.activeThreadId) != id {
                        macCommands.threadToOpen = id
                    }
                }
            }
            // A menu command, a link or an action moved to another area: the sidebar follows, unless its row already
            // shows that area (a library row is Documents, a conversation row is Chat).
            .onChange(of: selectedTab, initial: true) { _, area in
                if area == .settings {
                    // Settings is not an area on the Mac; a request for it opens the Settings window.
                    selectedTab = Self.macAreas.contains(previousMacArea) ? previousMacArea : .chat
                    openSettings()
                    return
                }
                previousMacArea = area
                macBuiltAreas.insert(area)
                // The Atlas is the one area not kept: its 3D map would go on drawing behind the others. Its analysis is
                // kept on disk, so building it again is quick.
                if area != .visualizations { macBuiltAreas.remove(.visualizations) }
                switch macSidebarSelection {
                case .area(let shown) where shown == area: break
                case .library where area == .documents: break
                case .thread where area == .chat: break
                default: macSidebarSelection = .area(area)
                }
            }
            .onChange(of: containerService.activeContainerId) { _, id in
                if case .library = macSidebarSelection { macSidebarSelection = .library(id) }
            }
            .onReceive(macCommands.$areaRequest) { area in
                guard let area else { return }
                macCommands.clear(\.areaRequest)
                selectedTab = area
            }
            // The open conversation changed (a new one, or one deleted): a conversation row follows it.
            .onChange(of: macCommands.openThread ?? ragService.activeThreadId) { _, id in
                guard case .thread = macSidebarSelection else { return }
                macSidebarSelection = id.map { .thread($0) } ?? .area(.chat)
            }
            // This window's Chat kept its conversation, because its answer is being written: the row picked here goes
            // back to it (2026-12-24).
            .onReceive(NotificationCenter.default.publisher(for: .macConversationRefused)) { refused in
                guard (refused.object as? MacShellCommands) === macCommands, case .thread = macSidebarSelection
                else { return }
                macSidebarSelection = macCommands.openThread.map { .thread($0) } ?? .area(.chat)
            }
        }

        private static let macAreas: [Tab] = [.chat, .documents, .visualizations, .database]

        private static func macAreaTitle(_ area: Tab) -> String {
            switch area {
            case .chat, .settings: return "Chat"
            case .documents: return "Documents"
            case .visualizations: return "Atlas"
            case .database: return "Database"
            }
        }

        @ViewBuilder
        private func macArea(_ area: Tab) -> some View {
            switch area {
            case .chat: chatArea
            case .documents: documentsArea
            case .visualizations: atlasArea
            case .database, .settings: databaseArea
            }
        }
    #endif

    // MARK: - Areas (each tab's content, and on the Mac each sidebar area's)

    private var chatArea: some View {
        NavigationStack {
            ChatScreen(ragService: ragService)
                .safeAreaInset(edge: .top, spacing: 0) { if !screenshotMode.isEnabled { LaunchSaleBanner() } }
                .onAppear { chatOnScreen = true }
                .onDisappear {
                    chatOnScreen = false
                    checkChatStillShown()
                }
        }
        .id(chatStackID)
    }

    private var documentsArea: some View {
        NavigationStack {
            DocumentLibraryView(
                ragService: ragService,
                containerService: containerService,
                onViewVisualizations: { selectedTab = .visualizations }
            )
            .safeAreaInset(edge: .top, spacing: 0) { if !screenshotMode.isEnabled { LaunchSaleBanner() } }
        }
    }

    private var atlasArea: some View {
        NavigationStack {
            AdaptiveVisualizationsView()
                .environmentObject(ragService)
                .environmentObject(containerService)
        }
    }

    private var databaseArea: some View {
        NavigationStack {
            DatabaseDashboardView()
                .environmentObject(ragService)
                .environmentObject(containerService)
        }
    }

    /// Chat went blank under its own tab on the owner's iPhone on 2026-11-05 and twice on 2026-11-07: a back chevron in
    /// the bar where the new-chat button belongs, and after tapping it a white screen, with `chat.disappear` recorded
    /// while Chat stayed the selected tab and no tab change. What pushes the chevron is not known (nothing in Chat
    /// pushes a screen). When Chat disappears while it is still the selected tab, the app is in front and nothing is
    /// presented over it, the Chat stack is built again and the journal records each tab's navigation depth (5.8).
    private func checkChatStillShown() {
        #if os(iOS)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                guard !chatOnScreen, selectedTab == .chat, scenePhase == .active,
                    !NavigationProbe.somethingIsPresented()
                else { return }
                // Once per 10 seconds at most, so a container that keeps dropping Chat cannot loop it.
                if let last = chatRebuiltAt, Date().timeIntervalSince(last) < 10 {
                    VerificationJournal.record("chat.blankRebuildSkipped", ["nav": NavigationProbe.summary()])
                    return
                }
                chatRebuiltAt = Date()
                VerificationJournal.record("chat.blankRebuilt", ["nav": NavigationProbe.summary()])
                Log.warning("[ContentView] Chat disappeared under its own tab; rebuilding its stack", category: .ui)
                chatStackID = UUID()
            }
        #endif
    }

    @MainActor
    private func importSamplesIfNeeded() async {
        guard ragService.documents.isEmpty else { return }
        do {
            try await SampleDocumentManager.shared.importSamples(into: ragService)
        } catch {
            // Screenshot mode should never block the UI if samples fail.
        }
    }

    // MARK: - Scene Phase Handling for Transcript Persistence

    /// The open library's name and document count, for the "Your Library" widget (5.7).
    private struct WidgetLibrary: Equatable {
        let id: UUID
        let name: String
        let documentCount: Int
        let importing: Bool
    }

    /// Counted as the library screen counts (`DocumentLibraryView.filteredDocuments`): a document with no library is
    /// in the first one. Not counted while an import runs, when the count changes with every document.
    private var widgetLibrary: WidgetLibrary {
        let activeId = containerService.activeContainerId
        let name = containerService.activeContainer?.name ?? "Library"
        guard !ragService.isProcessing else {
            return WidgetLibrary(id: activeId, name: name, documentCount: 0, importing: true)
        }
        let firstId = containerService.containers.first?.id
        let count = ragService.documents.reduce(0) { $0 + (($1.containerId ?? firstId) == activeId ? 1 : 0) }
        return WidgetLibrary(id: activeId, name: name, documentCount: count, importing: false)
    }

    /// The text size and appearance the system has now, read when `ui.tab` is written (5.8 journal): the audit row
    /// asks for the largest text size in light and dark. Read at event time rather than held as environment values
    /// the view would track in every build.
    private static func journalTextSize() -> String {
        #if canImport(UIKit)
            let category =
                UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
                .traitCollection.preferredContentSizeCategory ?? UIApplication.shared.preferredContentSizeCategory
            return DynamicTypeSize(category).map { "\($0)" } ?? "unknown"
        #else
            return "notApplicable"
        #endif
    }

    private static func journalScheme() -> String {
        #if canImport(UIKit)
            let style = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
                .traitCollection.userInterfaceStyle
            return style == .dark ? "dark" : "light"
        #elseif canImport(AppKit)
            return NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? "dark" : "light"
        #else
            return "unknown"
        #endif
    }

    /// The plan the app shows and where it came from (5.8 journal): at launch after the purchases are read, and on
    /// each change. Tier and protection names only.
    private func recordBillingTier(trigger: String, from old: WorkspaceTier?) {
        var fields = [
            "tier": "\(entitlementStore.effectiveTier)", "storeTier": "\(entitlementStore.activeTier)",
            "protection": "\(entitlementStore.legacyProtectionState)", "trigger": trigger,
        ]
        if let old { fields["from"] = "\(old)" }
        VerificationJournal.record("billing.tier", fields)
    }

    #if canImport(UIKit)
        /// The windows in front, by `windowID`.
        private static var windowsInFront: Set<UUID> = []
    #endif

    /// Whether the app stays in front when this window leaves. A window's scene phase is its own, and through 5.9 one of
    /// two windows closed on an iPad put the whole app in its background state: embedding without the GPU, no planning
    /// by Apple's model, and no more Undo on a deletion (2026-12-24).
    private var anotherWindowIsInFront: Bool {
        #if os(macOS)
            return macCommands.anotherWindowIsOnScreen
        #elseif canImport(UIKit)
            // Both have to say so: a window wrongly remembered here must not keep the app from its background state.
            return Self.windowsInFront.contains { $0 != windowID }
                && UIApplication.shared.connectedScenes.contains {
                    $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
                }
        #else
            return false
        #endif
    }

    /// Handle app lifecycle transitions for transcript persistence.
    ///
    /// - Saves transcript when app backgrounds (preserves conversation state)
    /// - Restores transcript when app returns to foreground (resumes conversation)
    private func handleScenePhaseChange(from oldPhase: ScenePhase, to newPhase: ScenePhase) {
        VerificationJournal.record("app.phase", ["from": "\(oldPhase)", "to": "\(newPhase)"])
        #if canImport(UIKit)
            if newPhase == .background { Self.windowsInFront.remove(windowID) } else { Self.windowsInFront.insert(windowID) }
        #endif
        #if os(iOS)
            if newPhase == .active { windowRequests.becameActive() }
        #endif
        if newPhase == .background { VerificationJournal.backgroundEntries += 1 }
        if newPhase == .active, oldPhase != .active {
            VerificationJournal.record("a11y.voiceOver", ["on": "\(VerificationJournal.voiceOverOn)"])
        }
        switch newPhase {
        case .background:
            let appStaysInFront = anotherWindowIsInFront
            // Save the current session transcript before backgrounding
            // This ensures conversation state is preserved if the app is terminated
            Task { @MainActor in
                // Flush buffered vector-store writes FIRST. Everything else in this block was
                // already persisted on backgrounding — the transcript, the ingestion queue, an
                // FTS5 checkpoint — while the vector stores, whose writes are deliberately
                // deferred for batching, were not. A fresh import queried before ever being
                // flushed therefore lived only in memory, and if the process died back here the
                // library came back as documents-with-no-vector-store. Observed end to end on
                // 2026-08-20 (container FE9E86BF: 197 searchable chunks at night, `no vector
                // store yet` at next launch).
                await ragService.persistAllVectorStores()
                ragService.persistIngestionQueueState()
                ragService.saveSessionTranscript()
                guard !appStaysInFront else { return }
                // A deletion still in its undo seconds runs now (5.7, `RAGService.scheduleRemoval`): after the
                // flush above, so a slow removal cannot hold it up, and flushed again after, for the stores it
                // changed. If iOS ends the app before it finishes, the next launch runs it.
                if ragService.hasUnfinishedRemovals {
                    await ragService.commitPendingRemovals()
                    await ragService.persistAllVectorStores()
                }
                #if os(iOS)
                    // Last, so that nothing above waits on it. Not on the Mac: a hidden or
                    // minimised window would pay a full decode at its next question, and
                    // macOS does not end a background app for the memory it holds.
                    await ragService.releaseDecodedPassagesInVectorStores()
                #endif
                Log.debug(
                    "[App] Scene entered background - persisted vector stores, saved transcript",
                    category: .initialization)
            }

            // The rest is for the app leaving, not one window of it.
            guard !appStaysInFront else { return }

            // Begin ingestion handoff if processing
            if ragService.isProcessing {
                IngestionRuntimeBridge.shared.beginForegroundFallbackIngestion(reason: "Active Ingestion Handoff")
            }

            #if os(iOS)
                // Any embed from here runs without the GPU (`CoreMLSentenceEmbeddingProvider.loadedModels()`).
                DeviceCapabilityService.setAppInBackground(true)
            #endif
            // An import the system is carrying in the background runs on the reduced profile
            // from here, and on the full one again when the app is back in front.
            BackgroundTaskService.shared.applyIngestionExecutionProfileForCurrentState()

            // Checkpoint and close database connection before app suspension
            Task {
                await SQLiteFullTextService.shared.shutdown()
            }

            // Schedule background tasks if enabled
            if settingsStore.enableBackgroundMaintenance {
                BackgroundTaskService.shared.scheduleIndexMaintenance()
                BackgroundTaskService.shared.scheduleAppRefresh()
                if settingsStore.enableSpotlightIndexing {
                    BackgroundTaskService.shared.scheduleSpotlightReindex()
                }
            }

        case .active:
            entitlementStore.refreshTransientState()
            DeviceCapabilityService.setAppInBackground(false)
            // The search models get ready as soon as the app is in front, once per launch (5.8): a launch into the
            // background skipped them, and the first question paid about a minute after an install.
            #if DEBUG
                if !DebugRAGValidationHarness.isEnabled {
                    EmbeddingModelWarmup.scheduleOnForeground()
                    RerankerWarmup.scheduleOnForeground()
                }
            #else
                EmbeddingModelWarmup.scheduleOnForeground()
                RerankerWarmup.scheduleOnForeground()
            #endif
            BackgroundTaskService.shared.applyIngestionExecutionProfileForCurrentState()
            // What finished while the app was away is on screen now (5.7): its notifications and the Lock Screen's
            // card for a finished import or answer go, where they stayed for up to ten minutes after the person was back.
            CompletionNotificationService.shared.clearDelivered()
            IngestionLiveActivityService.shared.dismissFinished(
                importIsMoving: ImportLiveActivityRule.importIsMoving(
                    stages: ragService.ingestionItems.map(\.stage), pausedByPerson: ragService.ingestionPausedByPerson))
            #if os(iOS) && canImport(ActivityKit) && !targetEnvironment(macCatalyst)
                QueryLiveActivityService.shared.endLeftovers()
            #endif
            // An import that a background limit stopped continues without being asked.
            ragService.resumeIngestionStoppedInBackgroundIfNeeded()
            // Apple's model, if it became ready while the app was away (5.8, `reconnectAppleModelIfNowAvailable`).
            Task { await ragService.reconnectAppleModelIfNowAvailable() }
            // What arrived in a watched folder while the app was away (5.8).
            Task { await checkWatchedFolders() }
            // The overview, tags and suggested questions of documents imported in the background (5.7).
            ragService.runDeferredEnrichmentsIfNeeded()
            // Web pages and text shared from another app's share sheet while the app was away (5.7).
            takeSharedItems()
            // Pages scanned from the Lock Screen while the app was away (5.7).
            takeLockedCaptures()
            // The storefront's country, for a sale's regular price where it differs by territory (5.7).
            Task { await StorefrontTerritory.shared.refresh() }
            Task { @MainActor in
                await refreshSharedWorkspaceIfNeeded(forceReload: workspaceSyncService.isUsingSharedWorkspace)
            }
            // Restore transcript when returning to foreground
            // Only restore if coming from background (not on initial launch)
            if oldPhase == .background {
                Task { @MainActor in
                    if ragService.restoreSessionTranscript() {
                        Log.debug("[App] Scene became active - restored transcript", category: .initialization)
                    }
                }
            }

        case .inactive:
            Task { @MainActor in
                ragService.persistIngestionQueueState()
                ragService.saveSessionTranscript()
                Log.debug(
                    "[App] Scene became inactive - checkpointed transcript and ingestion state",
                    category: .initialization)
            }

        @unknown default:
            break
        }
    }

    /// What was shared to OpenIntelligence from another app's share sheet (`SharedInbox`, 5.7), stored the way the
    /// Documents screen's Paste button stores a copied address or text and handed to that screen at once for its plan
    /// check and import review. What could not be stored is said in an alert afterwards.
    private func takeSharedItems() {
        guard let folder = SharedInbox.defaultFolder, SharedInbox.hasItems(in: folder) else { return }
        Task { @MainActor in
            // Only what the plan has room for: the rest waits in the inbox, and the app says so once for each new
            // number waiting (review of 2026-10-17).
            let taken = await SharedInboxImport.takeAndStage(from: folder, room: documentRoom())
            let outcome = taken.outcome
            VerificationJournal.record(
                "share.inbox",
                [
                    "staged": "\(outcome.staged.count)", "failed": "\(outcome.failures.count)",
                    "waiting": "\(taken.waiting)",
                ])
            if !outcome.staged.isEmpty { AppNavigationRequest.post(.importFiles(outcome.staged)) }
            var lines = outcome.failures
            if taken.waiting > Self.sharedItemsSaidWaiting {
                let things =
                    taken.waiting == 1 ? "One thing you shared waits" : "\(taken.waiting) things you shared wait"
                lines.append(
                    "\(things) in OpenIntelligence, because your plan has room for no more documents. Remove a document "
                        + "or upgrade, and \(taken.waiting == 1 ? "it's" : "they're") added the next time you open "
                        + "OpenIntelligence.")
            }
            Self.sharedItemsSaidWaiting = taken.waiting
            if !lines.isEmpty {
                sharedItemsMessage = SharedItemsMessage(
                    addedSome: !outcome.staged.isEmpty, failures: lines,
                    customTitle: outcome.failures.isEmpty ? "Waiting for Room in Your Plan" : nil)
            }
        }
    }

    /// The number of shared items the app last said were waiting, so it says so once and not at every return.
    @MainActor private static var sharedItemsSaidWaiting = 0

    /// Pages scanned with the Lock Screen's "Scan into Library" (`LockedCaptureImport`, 5.7), handed to the Documents
    /// screen for its plan check and import review, into the library that is open. Only as many as the plan has room
    /// for: the rest wait in the camera's folder, and the app says so once for each new number waiting.
    private func takeLockedCaptures() {
        Task { @MainActor in
            let room = documentRoom()
            let taken = await LockedCaptureImport.takeFromTheLockScreen(atMost: room)
            VerificationJournal.record(
                "lockscreen.scan", ["staged": "\(taken.staged.count)", "waiting": "\(taken.waiting)"])
            if !taken.staged.isEmpty { AppNavigationRequest.post(.importFiles(taken.staged)) }
            if taken.waiting > Self.lockScreenPagesSaidWaiting {
                sharedItemsMessage = Self.lockScreenPagesMessage(
                    waiting: taken.waiting, stored: taken.staged.count, room: room)
            }
            Self.lockScreenPagesSaidWaiting = taken.waiting
        }
    }

    /// Why Lock Screen pages still wait. With room left in the plan, a page waits because it couldn't be copied, which a
    /// full iPhone causes; through 5.9 that was put down to the plan too (2026-12-24).
    static func lockScreenPagesMessage(waiting: Int, stored: Int, room: Int) -> SharedItemsMessage {
        let pages =
            waiting == 1
            ? "A page you scanned from the Lock Screen waits"
            : "\(waiting) pages you scanned from the Lock Screen wait"
        let they = waiting == 1 ? "it's" : "they're"
        guard stored >= room else {
            return SharedItemsMessage(
                addedSome: stored > 0,
                failures: [
                    "\(pages) in OpenIntelligence's camera, because \(waiting == 1 ? "it" : "they") couldn't be copied "
                        + "into the app. Check that your device has free storage, and \(they) added the next time you "
                        + "open OpenIntelligence."
                ],
                customTitle: "Lock Screen Pages Not Added")
        }
        return SharedItemsMessage(
            addedSome: stored > 0,
            failures: [
                "\(pages) in OpenIntelligence's camera, because your plan has room for no more documents. "
                    + "Remove a document or upgrade, and \(they) added the next time you open OpenIntelligence."
            ],
            customTitle: "Waiting for Room in Your Plan")
    }

    /// The number of Lock Screen pages the app last said were waiting, so it says so once and not at every return.
    @MainActor private static var lockScreenPagesSaidWaiting = 0

    /// How many more documents the plan takes, counted up to `cap` (5.7). The Documents screen removes a handed-over file
    /// it can't add, so what's taken from the Lock Screen camera or the share inbox is only what fits (review of
    /// 2026-10-17).
    private func documentRoom(cap: Int = 1_000) -> Int {
        let count = ragService.countedDocumentCount
        var room = 0
        while room < cap, entitlementStore.canAddDocument(currentCount: count + room) { room += 1 }
        return room
    }

    @MainActor
    private func refreshSharedWorkspaceIfNeeded(forceReload: Bool = false) async {
        let didChangeWorkspaceRoots = await workspaceSyncService.reconfigureIfNeeded()
        // A library that was being moved off iCloud when the app ended (5.9.1).
        let didMoveLibrary = await workspaceSyncService.goOnWithUnfinishedMoves { containerService.setLocalOnly($0) }
        guard
            didChangeWorkspaceRoots || didMoveLibrary || forceReload
                || (hasICloudSyncAccess && workspaceSyncService.isUsingSharedWorkspace)
        else {
            return
        }

        ragService.takeConversationsChangedElsewhere()

        guard !ragService.importHoldsBackReload else {
            // The import saves the whole list of libraries from memory, and put back a sync mode a pass had changed.
            workspaceSyncService.takeModesSetBySync(into: containerService)
            return
        }

        let oldContainers = containerService.containers
        containerService.reloadFromDisk()
        workspaceSyncService.takeModesSetBySync(into: containerService)
        let newContainers = containerService.containers
        let removedContainerIDs = Set(oldContainers.map(\.id)).subtracting(newContainers.map(\.id))
        for containerId in removedContainerIDs {
            // The analysis and vocabulary kept on disk for a library removed on another device.
            LibraryIntelligenceCache.remove(containerId: containerId)
            LibraryVisualizationEngine.shared.invalidateCache(for: containerId)
            await ClusterLabelService.shared.invalidateCache(for: containerId)
            await SuggestedQuestionsService.shared.invalidateCache(for: containerId)
            SpotlightIndexService.shared.deindexAllDocuments(in: containerId)
            SpotlightIndexService.shared.deindexContainer(id: containerId)
        }

        ragService.reloadWorkspaceData()
        // A conversation deleted on another device is gone from here now; so is its answer on the widget (5.7).
        WidgetSnapshot.forgetAnswer(unlessConversationExists: { threadId, libraryId in
            (try? ragService.threadStore.getThread(id: threadId, containerId: libraryId)) != nil
        })
    }

    /// The system gave this window a link, a file or an activity to open, so this window shows it.
    private func wasHandedSomething() {
        #if os(iOS)
            windowRequests.cameForward()
        #endif
    }

    @MainActor
    private func handleOpenURL(_ url: URL) {
        wasHandedSomething()
        if url.isFileURL {
            VerificationJournal.record("open.file", ["type": url.pathExtension.lowercased()])
            importOpenedFile(url)
            return
        }
        VerificationJournal.record(
            "open.url",
            [
                "scheme": url.scheme ?? "nil", "host": url.host ?? "nil",
                "path": url.pathComponents.dropFirst().first ?? "",
            ])
        Log.info("[DeepLink] Received \(url.scheme ?? "nil")://\(url.host ?? "nil")\(url.path)", category: .ui)
        #if os(macOS)
            // This window was opened for Go > Atlas or Go > Database (`MacShellCommands.show`).
            if let area = MacShellCommands.area(for: url) {
                selectedTab = area
                return
            }
        #endif
        guard let destination = AppLink.destination(for: url) else {
            Log.warning("[DeepLink] Not one of this app's links; ignored", category: .ui)
            return
        }
        AppNavigationRequest.post(destination)
    }

    /// Offers a crash report saved since the last offer, once: the first window to ask takes it.
    /// Not during screenshot runs.
    private func offerCrashReportIfAny() {
        guard !screenshotMode.isEnabled, crashReportToOffer == nil else { return }
        crashReportToOffer = CrashReports.takePending()
    }

    /// An activity continued from another device: the library it names, then its screen.
    private func continueActivity(_ activity: NSUserActivity) {
        wasHandedSomething()
        let destinations = AppActivity.destinations(type: activity.activityType, userInfo: activity.userInfo)
        VerificationJournal.record(
            "handoff.continue", ["type": activity.activityType, "steps": "\(destinations.count)"])
        Log.info("[Handoff] Continuing \(activity.activityType): \(destinations.count) step(s)", category: .ui)
        destinations.forEach(AppNavigationRequest.post)
    }

    /// A file another app handed over: "Open in OpenIntelligence" from Files, Mail or a share
    /// sheet, a file dropped on the Mac's Dock icon, or an AirDrop. It is copied into the app at
    /// once, while access to it is certain, and the Documents screen shows the copy before
    /// anything is added (`OpenedFilesSheet`, 5.7), then runs its usual plan check and import
    /// review on it. Through 5.6 the app declared no document types, so it
    /// was never offered a file, and a file address reaching this handler was discarded.
    private func importOpenedFile(_ url: URL) {
        Log.info("[OpenIn] Received a file: \(url.pathExtension.lowercased())", category: .ingestion)
        // Copied off the main actor (5.7): on the Mac the address can be a file in iCloud Drive that
        // is downloaded while it is copied. It waits in the viewing folder, which iCloud sync never
        // sweeps, until the person adds it (`ImportedFileStaging.viewingFolder`).
        Task {
            let staged = await ImportedFileStaging.copyForViewingOffMainActor([url])
            // Before the system's copy goes: with no copy of ours, that one is the only one here (2026-12-24).
            guard !staged.isEmpty else {
                Log.error("[OpenIn] The file could not be copied into the app", category: .ingestion)
                sharedItemsMessage = SharedItemsMessage(
                    addedSome: false,
                    failures: [
                        "OpenIntelligence couldn't copy \(url.lastPathComponent). Check that your device has free "
                            + "storage, then open the file again."
                    ],
                    customTitle: "File Not Opened")
                return
            }
            // On iPhone and iPad the system leaves its own copy in this app's Documents/Inbox. Ours is
            // made, so that one would only sit in the Files app. On the Mac the address is the
            // person's own file, opened in place, and is never removed.
            #if os(iOS)
                if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                    url.deletingLastPathComponent().standardizedFileURL
                        == documents.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL
                {
                    try? FileManager.default.removeItem(at: url)
                }
            #endif
            AppNavigationRequest.post(.openedFiles(staged))
        }
    }

    /// Shows the files another app handed over that were neither added nor refused before the app closed, once a launch
    /// (`ImportedFileStaging.leftFromAnEarlierRun`).
    private func offerFilesLeftFromAnEarlierRun() async {
        guard !screenshotMode.isEnabled, await !ImportedFileStaging.leftFromAnEarlierRun().isEmpty,
            !Self.isOfferingFilesLeft
        else { return }
        Self.isOfferingFilesLeft = true
        defer { Self.isOfferingFilesLeft = false }
        var pause = 1.0
        var tries = 0
        // The panel says when it has shown them (`OpenedFilesSheet.hasShownEarlierFiles`): a request can be lost to
        // another sheet on the Documents screen.
        while !OpenedFilesSheet.hasShownEarlierFiles, tries < 3 {
            try? await Task.sleep(for: .seconds(pause))
            if Task.isCancelled { return }
            // Someone who opened the app on a document gets that document. The files wait for the next launch.
            if Self.wasSentToADocument { return }
            pause = min(pause * 1.5, 15)
            // After what else a launch can show, once the documents the plan counts are read, and never beside a file
            // opened just now, whose Don't Add would take these too.
            guard !launchHasMoreToShow, ragService.hasLoadedDocumentsFromDisk, !RAGService.appIsInBackground,
                await !ImportedFileStaging.holdsFilesOfThisRun()
            else { continue }
            let left = ImportedFileStaging.undecided(
                await ImportedFileStaging.leftFromAnEarlierRun(), documents: ragService.documents.map(\.fileURL),
                importing: ragService.ingestionItems.filter { !$0.stage.isTerminal }.map(\.url))
            guard !left.isEmpty else { return }
            // With no room the Documents screen would show the plans in their place. They wait, and the app says so once
            // for each new number waiting, at this launch or a later one.
            let said = UserDefaults.standard.integer(forKey: Self.openedFilesSaidWaitingKey)
            guard documentRoom(cap: 1) > 0 else {
                if left.count > said { sharedItemsMessage = Self.openedFilesMessage(waiting: left.count) }
                if left.count != said { UserDefaults.standard.set(left.count, forKey: Self.openedFilesSaidWaitingKey) }
                await planHasRoom()
                pause = 1
                continue
            }
            UserDefaults.standard.removeObject(forKey: Self.openedFilesSaidWaitingKey)
            VerificationJournal.record("openedFiles.offeredAgain", ["files": "\(left.count)"])
            AppNavigationRequest.post(.openedFiles(left))
            tries += 1
            pause = 5
        }
    }

    /// Returns once the plan has room for a document: one was removed, or the plan changed.
    private func planHasRoom() async {
        let changes = ragService.$documents.map { _ in () }
            .merge(with: entitlementStore.objectWillChange.map { _ in () })
            .buffer(size: 1, prefetch: .byRequest, whenFull: .dropOldest)
        for await _ in changes.values where documentRoom(cap: 1) > 0 { return }
    }

    /// Whether a launch still has a screen or a message of its own up.
    private var launchHasMoreToShow: Bool {
        onboardingStore.isChecklistVisible || showOnboardingPlans || whatsNewStore.pendingRelease != nil
            || crashReportToOffer != nil || crashReportMail != nil || relayedConsent.shown != nil || sharedItemsMessage != nil
    }

    /// Set while one window offers them, so that a second one doesn't too.
    @MainActor private static var isOfferingFilesLeft = false

    /// Something outside the app's screens asked for a document since launch: Spotlight, an action or a link.
    @MainActor private static var wasSentToADocument = false

    /// The number of opened files the app last said were waiting for room.
    private static let openedFilesSaidWaitingKey = "openedFilesSaidWaiting"

    /// Why files opened from another app aren't shown again yet.
    static func openedFilesMessage(waiting: Int) -> SharedItemsMessage {
        let files = waiting == 1 ? "A file you opened waits" : "\(waiting) files you opened wait"
        return SharedItemsMessage(
            addedSome: false,
            failures: [
                "\(files) in OpenIntelligence, because your plan has room for no more documents. Remove a document or "
                    + "upgrade, and OpenIntelligence shows \(waiting == 1 ? "it" : "them") to you again."
            ],
            customTitle: "Waiting for Room in Your Plan")
    }

    /// When a Spotlight result last opened the app.
    @MainActor private static var openedFromSpotlight: Date?

    /// Looks for new files in the watched folders, now that the app is in front. They're imported with the import card
    /// up, and right after a tap on a Spotlight result that looks like the tap started it, so the look waits then
    /// (5.9.1).
    private func checkWatchedFolders() async {
        // The tap can reach this window just after the app is in front.
        try? await Task.sleep(for: .seconds(1))
        if let wait = Self.watchedFoldersWait(afterSpotlightTap: Self.openedFromSpotlight) {
            try? await Task.sleep(for: wait)
            // They're looked at when the app is next in front.
            guard !RAGService.appIsInBackground else { return }
        }
        WatchedFolderService.shared.appCameForward(engine: ragService, entitlements: entitlementStore)
    }

    /// A minute when the app was opened from Spotlight in the last 15 seconds, or nil for no wait.
    static func watchedFoldersWait(afterSpotlightTap tap: Date?, now: Date = Date()) -> Duration? {
        guard let tap, now.timeIntervalSince(tap) < 15 else { return nil }
        return .seconds(60)
    }

    /// The tab and the library a request is for, as it is posted (`AppNavigationRequest.onPost`).
    /// Nothing is taken here; `route` and the screens do that.
    private func show(_ destination: AppDestination) {
        switch destination {
        case .chat, .scanDocument:
            selectedTab = .chat
        case .newConversation(let libraryId), .ask(_, _, _, let libraryId), .continueAnswer(_, _, let libraryId):
            if let libraryId { containerService.setActive(libraryId) }
            selectedTab = .chat
        case .documents, .addDocument, .importFiles, .openedFiles, .search, .searchFor, .importQueue:
            selectedTab = .documents
        case .settings:
            selectedTab = .settings
        case .library(let id):
            containerService.setActive(id)
            selectedTab = .documents
        case .document(let id):
            Self.wasSentToADocument = true
            if let libraryId = ragService.documents.first(where: { $0.id == id })?.containerId {
                containerService.setActive(libraryId)
            }
            selectedTab = .documents
        }
    }

    /// Acts on the oldest waiting request: the tab and the library here. A request that ends here is
    /// removed. One whose last step belongs to a screen (the file picker, the camera, a new
    /// conversation, an import) is left for that screen, which this brings forward.
    private func route(_ destination: AppDestination) {
        switch destination {
        case .chat:
            selectedTab = .chat
        case .documents:
            selectedTab = .documents
        case .settings:
            selectedTab = .settings
        case .importQueue:
            selectedTab = .documents
            NotificationCenter.default.post(
                name: NSNotification.Name("com.openintelligence.showIngestionQueue"), object: nil)
        case .library(let id):
            containerService.setActive(id)
            selectedTab = .documents
        case .document(let id):
            if let libraryId = ragService.documents.first(where: { $0.id == id })?.containerId {
                containerService.setActive(libraryId)
            }
            selectedTab = .documents
            // The Documents screen opens the document's page (5.7).
            return
        case .addDocument, .importFiles, .openedFiles, .search, .searchFor:
            selectedTab = .documents
            return
        case .scanDocument, .ask, .continueAnswer:
            selectedTab = .chat
            return
        case .newConversation(let libraryId):
            if let libraryId { containerService.setActive(libraryId) }
            selectedTab = .chat
            return
        }
        _ = AppNavigationRequest.shared.take { $0 == destination }
    }
}

#if DEBUG
    /// The passage `UITestSupport.runSourceScreens` opens.
    private struct UITestSource: Identifiable {
        let document: Document
        let chunk: RetrievedChunk
        var id: UUID { chunk.chunk.id }
    }
#endif

/// Internal since 5.8: `AppServices` reads it once per launch.
struct ScreenshotMode {
    let isEnabled: Bool
    let initialTab: ContentView.Tab?
    let shouldImportSamples: Bool

    static var current: ScreenshotMode {
        #if DEBUG
            let enabled = LaunchArguments.has("--screenshot") || LaunchArguments.has("screenshot")
            let tabRaw =
                LaunchArguments.valueEither(for: "screenshot-tab")
                ?? LaunchArguments.valueEither(for: "tab")
            let initialTab: ContentView.Tab? = {
                guard let t = tabRaw?.lowercased() else { return nil }
                switch t {
                case "chat": return .chat
                case "documents", "docs": return .documents
                case "visualizations", "telemetry", "atlas": return .visualizations
                case "database", "db", "sqlite", "fts5": return .database
                case "settings": return .settings
                default: return nil
                }
            }()
            let importSamples =
                LaunchArguments.has("--screenshot-import-samples")
                || LaunchArguments.has("screenshot-import-samples")
            return ScreenshotMode(
                isEnabled: enabled, initialTab: initialTab, shouldImportSamples: enabled && importSamples)
        #else
            return ScreenshotMode(isEnabled: false, initialTab: nil, shouldImportSamples: false)
        #endif
    }
}

#Preview {
    ContentView()
}

/// What the window's navigation looks like, for the journal (5.8): the stack depth of every navigation controller in
/// order and the presented one, if any. No titles, so nothing from the user's documents.
@MainActor
enum NavigationProbe {
    #if os(iOS)
        private static var root: UIViewController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            return (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.rootViewController
        }

        private static func navigationControllers(under controller: UIViewController) -> [UINavigationController] {
            var found: [UINavigationController] = []
            if let navigation = controller as? UINavigationController { found.append(navigation) }
            for child in controller.children { found += navigationControllers(under: child) }
            return found
        }

        static func somethingIsPresented() -> Bool { root?.presentedViewController != nil }

        private static func tabBarController(under controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children {
                if let tabs = tabBarController(under: child) { return tabs }
            }
            return nil
        }

        /// The tabs in `ContentView.tabViewContent`'s order, to name each tab's navigation depth.
        private static let tabNames = ["chat", "documents", "atlas", "database", "settings"]

        /// For example `depths=1,1,2,1,1 back=0,0,1,0,0 presented=none tabs=chat:1,documents:2,atlas:-,database:-,settings:-
        /// selected=0`, where `-` is a tab whose navigation has not been made yet.
        static func summary() -> String {
            guard let root else { return "noWindow" }
            let navigations = navigationControllers(under: root)
            let depths = navigations.map { "\($0.viewControllers.count)" }.joined(separator: ",")
            let backs = navigations.map { $0.navigationBar.backItem == nil ? "0" : "1" }.joined(separator: ",")
            let presented = root.presentedViewController.map { String(describing: type(of: $0)) } ?? "none"
            var tabsPart = ""
            if let tabs = tabBarController(under: root) {
                // SwiftUI's `Tab` builds `UITab`s (iOS 18), whose controllers are not in `viewControllers`: every
                // reading from 2026-11-07 to 11-09 had an empty `tabs=` (5.8). Each tab's own controller now names it.
                // Named by position in `tabNames` and by the tab's own identifier, so a tab with no controller yet
                // keeps its place instead of shifting the names after it.
                let entries: [(name: String, controller: UIViewController?)] =
                    (tabs.viewControllers?.isEmpty == false)
                    ? (tabs.viewControllers ?? []).enumerated().map { index, controller in
                        (index < tabNames.count ? tabNames[index] : "tab\(index)", controller)
                    }
                    : tabs.tabs.enumerated().map { index, tab in
                        (
                            "\(index < tabNames.count ? tabNames[index] : "tab\(index)")[\(tab.identifier.prefix(16))]",
                            tab.viewController
                        )
                    }
                let named = entries.map { entry in
                    let depth =
                        entry.controller.flatMap { navigationControllers(under: $0).first }
                        .map { "\($0.viewControllers.count)" } ?? "-"
                    return "\(entry.name):\(depth)"
                }
                let selected = tabs.selectedTab?.identifier ?? "\(tabs.selectedIndex)"
                tabsPart = " tabs=\(named.joined(separator: ",")) selected=\(selected)"
            }
            // What sits on top of each stack, so a pushed screen names itself (a stack 4 deep with no back item was
            // read with Chat selected on 2026-11-07 to 11-09, and nothing in Chat pushes a screen).
            let tops = navigations.map { navigation in
                navigation.topViewController.map { String(describing: type(of: $0)).prefix(40) } ?? "nil"
            }.joined(separator: ",")
            return "depths=\(depths) back=\(backs) presented=\(presented)\(tabsPart) tops=\(tops)"
        }
    #else
        static func summary() -> String { "n/a" }
    #endif
}
