//
//  BackgroundTaskService.swift
//  OpenIntelligence
//
//  Manages background processing tasks for index maintenance, Spotlight
//  re-indexing, and cache warmup using BGTaskScheduler.
//

#if os(iOS)
import BackgroundTasks
import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// Completes a background task once, from any thread (5.8, 2026-11-19). Apple: "Not calling setTaskCompleted(success:)
/// before the time for the task expires may result in the system killing your app." Every expiration handler here
/// handed the completion to the main actor, which can be busy mid-answer, and on the owner's iPhone the app was ended
/// four times that day with an answer's task expiring (12:00:50, 13:06:34, 13:43:37, and a Deep Think answer at 13:47),
/// with no crash or memory report and the expiry's own log line never written; reopening asked the question again.
/// Each handler now completes its task before it returns, and the later bookkeeping finds it done.
nonisolated enum BGTaskCompletion {
    private static let lock = NSLock()
    /// Weak, so a task that is gone leaves the table. A set of addresses kept it, and a later task given the same
    /// address would have counted as finished already.
    private nonisolated(unsafe) static let completed = NSHashTable<AnyObject>.weakObjects()

    static func complete(_ task: BGTask, success: Bool) {
        // 5.8 and 5.9 called this same function here instead of Apple's, so no background task was ever reported
        // finished (found 2026-12-24).
        once(task) { task.setTaskCompleted(success: success) }
    }

    /// Runs `finish` the first time it is asked to for this object, and never again.
    static func once(_ object: AnyObject, _ finish: () -> Void) {
        let first = lock.withLock {
            guard !completed.contains(object) else { return false }
            completed.add(object)
            return true
        }
        if first { finish() }
    }
}

private enum ContinuedIngestionPhase: String, Codable, Sendable {
    case idle
    case submitted
    case foregroundFallback
    case running
    case submissionFailed
    case expired
    case completed
    case failed
}

private enum ContinuedQueryPhase: String, Codable, Sendable {
    case idle
    case submitted
    case foregroundFallback
    case running
    case submissionFailed
    case expired
    case completed
    case failed
    case cancelled
}

private enum ContinuedIngestionExecutionMode: String, Codable, Sendable {
    case efficiency
    case balanced
    case backgroundGPU
}

private struct ContinuedIngestionPolicySnapshot: Codable, Sendable {
    let deviceTier: String
    let chipName: String
    let formFactor: String
    let requestedGPUAccelerationLevel: Double
    let activeGPUAccelerationLevel: Double
    let backgroundGPUSupported: Bool
    let backgroundGPURequested: Bool
    let lowPowerModeEnabled: Bool
    let thermalState: String
    let memoryPressure: String
    let isCharging: Bool
    let batteryPercent: Int
    let submissionStrategy: String
    let executionMode: ContinuedIngestionExecutionMode
    let rationale: [String]
}

private struct ContinuedIngestionStatusSnapshot: Codable, Sendable {
    let phase: ContinuedIngestionPhase
    let title: String
    let subtitle: String
    let progressFraction: Double
    let updatedAt: Date
    let startedAt: Date?
    let completedAt: Date?
    let lastError: String?
    let policy: ContinuedIngestionPolicySnapshot?

    static let idle = ContinuedIngestionStatusSnapshot(
        phase: .idle,
        title: "",
        subtitle: "",
        progressFraction: 0,
        updatedAt: Date(),
        startedAt: nil,
        completedAt: nil,
        lastError: nil,
        policy: nil
    )
}

private struct ContinuedIngestionRequestContext: Sendable {
    let requestIdentifier: String
    let title: String
    let subtitle: String
    let policy: ContinuedIngestionPolicySnapshot
    let submittedAt: Date
}

private struct ContinuedQueryStatusSnapshot: Codable, Sendable {
    let phase: ContinuedQueryPhase
    let title: String
    let subtitle: String
    let progressFraction: Double
    let updatedAt: Date
    let startedAt: Date?
    let completedAt: Date?
    let lastError: String?
    let policy: ContinuedIngestionPolicySnapshot?

    static let idle = ContinuedQueryStatusSnapshot(
        phase: .idle,
        title: "",
        subtitle: "",
        progressFraction: 0,
        updatedAt: Date(),
        startedAt: nil,
        completedAt: nil,
        lastError: nil,
        policy: nil
    )
}

private struct ContinuedQueryRequestContext: Sendable {
    let requestIdentifier: String
    let title: String
    let subtitle: String
    let policy: ContinuedIngestionPolicySnapshot
    let submittedAt: Date
}

/// Handles background task execution for maintenance operations
final class BackgroundTaskService: Sendable {
    static let shared = BackgroundTaskService()

    // Task identifiers (must match Info.plist BGTaskSchedulerPermittedIdentifiers)
    static let indexMaintenanceIdentifier = "com.openintelligence.index-maintenance"
    static let spotlightReindexIdentifier = "com.openintelligence.spotlight-reindex"
    static let appRefreshIdentifier = "com.openintelligence.app-refresh"
    static let continuedIngestionIdentifier = "com.openintelligence.document-ingestion"
    static let continuedQueryIdentifier = "com.openintelligence.rag-query"

    @MainActor private var continuedIngestionRunner: (@MainActor () async -> Bool)?
    @MainActor private var continuedIngestionExpirationHandler: (@MainActor () -> Void)?
#if !targetEnvironment(macCatalyst)
    @MainActor private var activeContinuedIngestionTask: BGContinuedProcessingTask?
#else
    @MainActor private var activeContinuedIngestionTask: BGTask?
#endif
    @MainActor private var activeContinuedIngestionWorker: Task<Void, Never>?
    @MainActor private var continuedIngestionRequestSubmitted = false
    @MainActor private var activeContinuedIngestionRequestContext: ContinuedIngestionRequestContext?
    @MainActor private var continuedIngestionStatus = ContinuedIngestionStatusSnapshot.idle
    @MainActor private var lastPersistedProgressBucket = -1
    @MainActor private var continuedQueryRunner: (@MainActor () async -> Bool)?
    @MainActor private var continuedQueryExpirationHandler: (@MainActor () -> Void)?
    /// When the answer's task last showed more progress; an expiry records how long before it that was (5.8).
    @MainActor private var lastQueryProgressAt: Date?
    /// While the answer waits for the app to come back (5.8, `RAGService.answerPausedNotification`).
    @MainActor private var continuedQueryIsPaused = false
    static let pausedQuerySubtitle = "Paused. Tap to resume."

    /// The subtitle the task showed before a pause, put back when the answer goes on.
    @MainActor private var lastQuerySubtitle = ""

    @MainActor
    func setContinuedQueryPaused(_ paused: Bool) {
        continuedQueryIsPaused = paused
        #if !targetEnvironment(macCatalyst)
            if #available(iOS 26.0, *), let task = activeContinuedQueryTask {
                task.updateTitle(task.title, subtitle: paused ? Self.pausedQuerySubtitle : lastQuerySubtitle)
            }
        #endif
    }
#if !targetEnvironment(macCatalyst)
    @MainActor private var activeContinuedQueryTask: BGContinuedProcessingTask?
#else
    @MainActor private var activeContinuedQueryTask: BGTask?
#endif
    @MainActor private var activeContinuedQueryWorker: Task<Void, Never>?
    @MainActor private var continuedQueryRequestSubmitted = false
    /// Whether iOS holds this answer's continued-processing task, whose own progress card is on the Lock Screen (5.8).
    /// The app's Live Activity stands aside then: with every answer asking for the task (2026-11-19) both cards showed,
    /// one above the other, on the owner's iPhone.
    @MainActor var holdsContinuedQueryTask: Bool { activeContinuedQueryTask != nil || continuedQueryRequestSubmitted }
    @MainActor private var activeContinuedQueryRequestContext: ContinuedQueryRequestContext?
    @MainActor private var continuedQueryStatus = ContinuedQueryStatusSnapshot.idle
    @MainActor private var lastPersistedQueryProgressBucket = -1

#if canImport(UIKit)
    @MainActor private var foregroundFallbackTaskID: UIBackgroundTaskIdentifier = .invalid
    @MainActor private var foregroundFallbackQueryTaskID: UIBackgroundTaskIdentifier = .invalid
#endif

    private init() {}

    /// The start of every name an import's continued-processing task is submitted under. The
    /// Info.plist lists it with a trailing "*".
    ///
    /// Apple's rule for these tasks (the comments in BGTaskRequest.h of the iOS 27 SDK, and
    /// "Performing long-running tasks on iOS and iPadOS" on developer.apple.com, both read
    /// 2026-10-09): the name starts with the app's bundle ID, the permitted identifier ends in
    /// ".*", each job is submitted under a name of its own, and its handler is registered under
    /// that name when it is submitted. Until this change the app submitted the fixed name
    /// "com.openintelligence.document-ingestion", which is neither. The system accepted the
    /// request and never started the task: on an iPhone on 2026-10-09 the status stayed
    /// "submitted" through four imports, so leaving the app left them the half minute of the
    /// fallback below and nothing else.
    static var continuedIngestionIdentifierStem: String {
        "\(Bundle.main.bundleIdentifier ?? "Gunndamental.OpenIntelligence").document-ingestion."
    }

    private static func continuedIngestionRequestIdentifier() -> String {
        continuedIngestionIdentifierStem + UUID().uuidString
    }

    /// One line on the device's state, for the record of an expired task.
    @MainActor
    private static func expiryConditions(startedAt: Date?) -> String {
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        #if canImport(UIKit)
            let appState: String
            switch UIApplication.shared.applicationState {
            case .active: appState = "in front"
            case .inactive: appState = "inactive"
            case .background: appState = "in the background"
            @unknown default: appState = "unknown"
            }
        #else
            let appState = "unknown"
        #endif
        let running = startedAt.map { "\(Int(Date().timeIntervalSince($0))) s after it started" } ?? "start time unknown"
        return "Thermal state \(thermal), low power mode \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off"), "
            + "system asked for reduced use: \(SystemResourceAdvice.prefersReducedUsage ? "yes" : "no"), app \(appState), \(running)."
    }

    /// The units the system's task counts an import's progress in. The system expires a task
    /// that shows no progress (on an iPhone on 2026-10-09, thirty seconds after the app left the
    /// front with the count unchanged). In thousandths, a step of a large import was too small to
    /// change the count: one sixteenth of a piece of a 45-piece file is about one part in 10,000.
    static let continuedIngestionProgressUnits: Int64 = 100_000

    /// The start of every name an answer's continued-processing task is submitted under, by the
    /// same rule as `continuedIngestionIdentifierStem` (5.7). Through 5.6 an answer was submitted
    /// under the fixed name "com.openintelligence.rag-query", the shape the import's task had when
    /// it was seen accepted and never started on an iPhone on 2026-10-09.
    static var continuedQueryIdentifierStem: String {
        "\(Bundle.main.bundleIdentifier ?? "Gunndamental.OpenIntelligence").rag-query."
    }

    private static func continuedQueryRequestIdentifier() -> String {
        continuedQueryIdentifierStem + UUID().uuidString
    }

    // MARK: - Task Scheduling

    /// The Settings switch "Background Maintenance", on until the person turns it off.
    nonisolated static func maintenanceIsOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: "enableBackgroundMaintenance") as? Bool ?? true
    }

    /// Withdraws the maintenance work iOS already holds, when the switch is turned off. Through 5.9 it still ran, and
    /// each run asked for the next (2026-12-24).
    func cancelMaintenance() {
        for identifier in [Self.indexMaintenanceIdentifier, Self.spotlightReindexIdentifier, Self.appRefreshIdentifier] {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
    }

    /// Schedule index maintenance (runs when device is idle + charging)
    func scheduleIndexMaintenance() {
        let request = BGProcessingTaskRequest(identifier: Self.indexMaintenanceIdentifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = true  // Only when charging
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600) // 4 hours from now

        do {
            try BGTaskScheduler.shared.submit(request)
            Log.debug("[BackgroundTasks] Scheduled index maintenance", category: .initialization)
        } catch {
            Log.error("[BackgroundTasks] Failed to schedule index maintenance: \(error.localizedDescription)", category: .initialization)
        }
    }

    /// Schedule Spotlight re-indexing
    func scheduleSpotlightReindex() {
        let request = BGProcessingTaskRequest(identifier: Self.spotlightReindexIdentifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 3600) // 2 hours from now

        do {
            try BGTaskScheduler.shared.submit(request)
            Log.debug("[BackgroundTasks] Scheduled Spotlight reindex", category: .initialization)
        } catch {
            Log.error("[BackgroundTasks] Failed to schedule Spotlight reindex: \(error.localizedDescription)", category: .initialization)
        }
    }

    /// Schedule periodic app refresh (lightweight, runs frequently)
    func scheduleAppRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.appRefreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60) // 30 minutes from now

        do {
            try BGTaskScheduler.shared.submit(request)
            Log.debug("[BackgroundTasks] Scheduled app refresh", category: .initialization)
        } catch {
            Log.error("[BackgroundTasks] Failed to schedule app refresh: \(error.localizedDescription)", category: .initialization)
        }
    }

    @MainActor
    func configureContinuedIngestion(
        run: @escaping @MainActor () async -> Bool,
        expiration: @escaping @MainActor () -> Void
    ) {
        continuedIngestionRunner = run
        continuedIngestionExpirationHandler = expiration
    }

    @MainActor
    func configureContinuedQuery(
        run: @escaping @MainActor () async -> Bool,
        expiration: @escaping @MainActor () -> Void
    ) {
        continuedQueryRunner = run
        continuedQueryExpirationHandler = expiration
    }

    @MainActor
    func beginUserInitiatedIngestion(title: String, subtitle: String) {
#if targetEnvironment(macCatalyst)
        return
#else
        guard #available(iOS 26.0, *) else { return }
        guard activeContinuedIngestionTask == nil, activeContinuedIngestionWorker == nil, !continuedIngestionRequestSubmitted else {
            return
        }

        let displayTitle = tunedTitle(base: title)
        let displaySubtitle = tunedSubtitle(base: subtitle)
        let policy = continuedProcessingPolicy()
        let requestIdentifier = Self.continuedIngestionRequestIdentifier()
        activeContinuedIngestionRequestContext = ContinuedIngestionRequestContext(
            requestIdentifier: requestIdentifier,
            title: displayTitle,
            subtitle: displaySubtitle,
            policy: policy,
            submittedAt: Date()
        )

        let request = BGContinuedProcessingTaskRequest(
            identifier: requestIdentifier,
            title: displayTitle,
            subtitle: displaySubtitle
        )
        request.strategy = preferredSubmissionStrategy()
        if policy.backgroundGPURequested {
            request.requiredResources = .gpu
        }

        // The handler for this job, under this job's name. On the main queue, because the handler
        // is main-actor code.
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: requestIdentifier, using: DispatchQueue.main
        ) { task in
            guard let continuedTask = task as? BGContinuedProcessingTask else {
                BGTaskCompletion.complete(task, success: false)
                return
            }
            MainActor.assumeIsolated {
                BackgroundTaskService.shared.handleContinuedIngestion(task: continuedTask)
            }
        }
        if !registered {
            Log.warning(
                "[BackgroundTasks] The system refused a handler for \(requestIdentifier); the import has no background task",
                category: .initialization)
        }

        do {
            continuedIngestionRequestSubmitted = true
            try BGTaskScheduler.shared.submit(request)
            recordContinuedIngestionStatus(
                phase: .submitted,
                title: displayTitle,
                subtitle: displaySubtitle,
                fraction: 0,
                policy: policy,
                errorMessage: nil,
                startedAt: nil,
                completedAt: nil
            )
            TelemetryCenter.emit(
                .system,
                title: "Continued ingestion submitted",
                metadata: continuedIngestionTelemetryMetadata(
                    title: displayTitle,
                    subtitle: displaySubtitle,
                    policy: policy,
                    errorMessage: nil
                )
            )
            Log.info("[BackgroundTasks] Submitted continued ingestion task", category: .initialization)
        } catch {
            continuedIngestionRequestSubmitted = false
            recordContinuedIngestionStatus(
                phase: .submissionFailed,
                title: displayTitle,
                subtitle: displaySubtitle,
                fraction: 0,
                policy: policy,
                errorMessage: error.localizedDescription,
                startedAt: nil,
                completedAt: nil
            )
            TelemetryCenter.emit(
                .system,
                severity: .warning,
                title: "Continued ingestion submission failed",
                metadata: continuedIngestionTelemetryMetadata(
                    title: displayTitle,
                    subtitle: displaySubtitle,
                    policy: policy,
                    errorMessage: error.localizedDescription
                )
            )
            Log.warning("[BackgroundTasks] Failed to submit continued ingestion task: \(error.localizedDescription)", category: .initialization)
        }
#endif
    }

    @MainActor
    func beginUserInitiatedQuery(title: String, subtitle: String) {
#if targetEnvironment(macCatalyst)
        return
#else
        guard #available(iOS 26.0, *) else { return }
        guard activeContinuedQueryTask == nil, activeContinuedQueryWorker == nil, !continuedQueryRequestSubmitted else {
            return
        }

        let displayTitle = tunedTitle(base: title)
        let displaySubtitle = tunedSubtitle(base: subtitle)
        let policy = continuedProcessingPolicy()
        let requestIdentifier = Self.continuedQueryRequestIdentifier()
        activeContinuedQueryRequestContext = ContinuedQueryRequestContext(
            requestIdentifier: requestIdentifier,
            title: displayTitle,
            subtitle: displaySubtitle,
            policy: policy,
            submittedAt: Date()
        )

        let request = BGContinuedProcessingTaskRequest(
            identifier: requestIdentifier,
            title: displayTitle,
            subtitle: displaySubtitle
        )
        request.strategy = preferredSubmissionStrategy()
        if policy.backgroundGPURequested {
            request.requiredResources = .gpu
        }

        // The handler for this answer, under this answer's name, as the import does it.
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: requestIdentifier, using: DispatchQueue.main
        ) { task in
            guard let continuedTask = task as? BGContinuedProcessingTask else {
                BGTaskCompletion.complete(task, success: false)
                return
            }
            MainActor.assumeIsolated {
                BackgroundTaskService.shared.handleContinuedQuery(task: continuedTask)
            }
        }
        if !registered {
            Log.warning(
                "[BackgroundTasks] The system refused a handler for \(requestIdentifier); the answer has no background task",
                category: .pipeline)
        }

        do {
            continuedQueryRequestSubmitted = true
            try BGTaskScheduler.shared.submit(request)
            recordContinuedQueryStatus(
                phase: .submitted,
                title: displayTitle,
                subtitle: displaySubtitle,
                fraction: 0,
                policy: policy,
                errorMessage: nil,
                startedAt: nil,
                completedAt: nil
            )
            TelemetryCenter.emit(
                .system,
                title: "Continued query submitted",
                metadata: continuedQueryTelemetryMetadata(
                    title: displayTitle,
                    subtitle: displaySubtitle,
                    policy: policy,
                    errorMessage: nil
                )
            )
            // `.pipeline` rather than `.initialization` so these four lifecycle lines reach
            // the trace a user can share. `LoggingConfiguration.fileLogCategories` does not
            // include `.initialization`, and the only way to settle whether a long answer
            // survives backgrounding is a device run whose evidence is exactly these lines.
            // A closing condition that cannot produce shareable proof is not a closing
            // condition; that lesson cost three device runs on the source-only gate.
            Log.info("[BackgroundTasks] Submitted continued query task", category: .pipeline)
        } catch {
            continuedQueryRequestSubmitted = false
            recordContinuedQueryStatus(
                phase: .submissionFailed,
                title: displayTitle,
                subtitle: displaySubtitle,
                fraction: 0,
                policy: policy,
                errorMessage: error.localizedDescription,
                startedAt: nil,
                completedAt: nil
            )
            TelemetryCenter.emit(
                .system,
                severity: .warning,
                title: "Continued query submission failed",
                metadata: continuedQueryTelemetryMetadata(
                    title: displayTitle,
                    subtitle: displaySubtitle,
                    policy: policy,
                    errorMessage: error.localizedDescription
                )
            )
            Log.warning("[BackgroundTasks] Failed to submit continued query task: \(error.localizedDescription)", category: .pipeline)
        }
#endif
    }

#if canImport(UIKit)
    @MainActor
    func beginForegroundFallbackIngestionExtensionIfNeeded(reason: String) {
        guard foregroundFallbackTaskID == .invalid else { return }
        guard activeContinuedIngestionTask == nil else { return }

        // iOS calls this on the main thread and may end the app if the time isn't given back before it returns, so all of
        // it runs here. Through 5.9 a later task did it, here and in the answer's (2026-12-24).
        let taskID = UIApplication.shared.beginBackgroundTask(withName: "DocumentIngestionHandoff") { [weak self] in
            guard let self else { return }
            let context = self.activeContinuedIngestionRequestContext
            self.continuedIngestionExpirationHandler?()
            self.recordContinuedIngestionStatus(
                phase: .expired,
                title: context?.title,
                subtitle: context?.subtitle,
                fraction: self.continuedIngestionStatus.progressFraction,
                policy: context?.policy,
                errorMessage: "Foreground background-time handoff expired before a continued task could take over.",
                startedAt: self.continuedIngestionStatus.startedAt,
                completedAt: Date()
            )
            TelemetryCenter.emit(
                .system,
                severity: .warning,
                title: "Foreground ingestion handoff expired",
                metadata: self.continuedIngestionTelemetryMetadata(
                    title: context?.title,
                    subtitle: context?.subtitle,
                    policy: context?.policy,
                    errorMessage: "fallback-expired"
                )
            )
            self.endForegroundFallbackIngestionExtension()
            Log.warning("[BackgroundTasks] Foreground ingestion handoff expired", category: .initialization)
        }

        guard taskID != .invalid else { return }
        foregroundFallbackTaskID = taskID
        recordContinuedIngestionStatus(
            phase: .foregroundFallback,
            title: activeContinuedIngestionRequestContext?.title,
            subtitle: activeContinuedIngestionRequestContext?.subtitle ?? tunedSubtitle(base: reason),
            fraction: continuedIngestionStatus.progressFraction,
            policy: activeContinuedIngestionRequestContext?.policy,
            errorMessage: nil,
            startedAt: continuedIngestionStatus.startedAt,
            completedAt: nil
        )
        TelemetryCenter.emit(
            .system,
            title: "Foreground ingestion handoff started",
            metadata: ["reason": reason]
        )
        Log.info("[BackgroundTasks] Started foreground ingestion handoff", category: .initialization)
    }

    @MainActor
    func beginForegroundFallbackQueryExtensionIfNeeded(reason: String) {
        guard foregroundFallbackQueryTaskID == .invalid else { return }
        guard activeContinuedQueryTask == nil else { return }

        let taskID = UIApplication.shared.beginBackgroundTask(withName: "RAGQueryHandoff") { [weak self] in
            guard let self else { return }
            let context = self.activeContinuedQueryRequestContext
            // The answer is not stopped here either (5.8): the app is suspended with it, and it goes on when
            // the app is opened. See the continued task's expiration handler. Its Live Activity says so.
            NotificationCenter.default.post(
                name: RAGService.answerPausedNotification, object: nil, userInfo: ["paused": true])
            self.recordContinuedQueryStatus(
                phase: .expired,
                title: context?.title,
                subtitle: context?.subtitle,
                fraction: self.continuedQueryStatus.progressFraction,
                policy: context?.policy,
                errorMessage: "Foreground background-time handoff expired before a continued query task could take over.",
                startedAt: self.continuedQueryStatus.startedAt,
                completedAt: Date()
            )
            TelemetryCenter.emit(
                .system,
                severity: .warning,
                title: "Foreground query handoff expired",
                metadata: self.continuedQueryTelemetryMetadata(
                    title: context?.title,
                    subtitle: context?.subtitle,
                    policy: context?.policy,
                    errorMessage: "fallback-expired"
                )
            )
            self.endForegroundFallbackQueryExtension()
            Log.warning("[BackgroundTasks] Foreground query handoff expired", category: .initialization)
        }

        guard taskID != .invalid else { return }
        foregroundFallbackQueryTaskID = taskID
        recordContinuedQueryStatus(
            phase: .foregroundFallback,
            title: activeContinuedQueryRequestContext?.title,
            subtitle: activeContinuedQueryRequestContext?.subtitle ?? tunedSubtitle(base: reason),
            fraction: continuedQueryStatus.progressFraction,
            policy: activeContinuedQueryRequestContext?.policy,
            errorMessage: nil,
            startedAt: continuedQueryStatus.startedAt,
            completedAt: nil
        )
        TelemetryCenter.emit(
            .system,
            title: "Foreground query handoff started",
            metadata: ["reason": reason]
        )
        Log.info("[BackgroundTasks] Started foreground query handoff", category: .initialization)
    }

    @MainActor
    func endForegroundFallbackIngestionExtension() {
        guard foregroundFallbackTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(foregroundFallbackTaskID)
        foregroundFallbackTaskID = .invalid
    }

    @MainActor
    func endForegroundFallbackQueryExtension() {
        guard foregroundFallbackQueryTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(foregroundFallbackQueryTaskID)
        foregroundFallbackQueryTaskID = .invalid
    }
#else
    @MainActor
    func beginForegroundFallbackIngestionExtensionIfNeeded(reason _: String) {}

    @MainActor
    func endForegroundFallbackIngestionExtension() {}

    @MainActor
    func beginForegroundFallbackQueryExtensionIfNeeded(reason _: String) {}

    @MainActor
    func endForegroundFallbackQueryExtension() {}
#endif

    #if !targetEnvironment(macCatalyst)
    @MainActor
    @available(iOS 26.0, *)
    func handleContinuedIngestion(task: BGContinuedProcessingTask) {
        Log.info("[BackgroundTasks] Starting continued ingestion task", category: .initialization)

        endForegroundFallbackIngestionExtension()
        continuedIngestionRequestSubmitted = false
        activeContinuedIngestionTask = task
        applyIngestionExecutionProfileForCurrentState()
        task.progress.totalUnitCount = Self.continuedIngestionProgressUnits
        task.progress.completedUnitCount = 0
        let context = activeContinuedIngestionRequestContext
        recordContinuedIngestionStatus(
            phase: .running,
            title: context?.title,
            subtitle: context?.subtitle,
            fraction: 0,
            policy: context?.policy,
            errorMessage: nil,
            startedAt: Date(),
            completedAt: nil
        )
        TelemetryCenter.emit(
            .system,
            title: "Continued ingestion started",
            metadata: continuedIngestionTelemetryMetadata(
                title: context?.title,
                subtitle: context?.subtitle,
                policy: context?.policy,
                errorMessage: nil
            )
        )

        task.expirationHandler = { [weak self] in
            // The import is not lost when the system takes the task back: its pages are saved and it continues
            // when the app is opened (`Back in front: continuing ...`). The system's banner said "Task failed" on the
            // owner's iPhone (2026-10-21), so the task says what happened before it ends (5.7).
            task.updateTitle(task.title, subtitle: "Paused. It continues where it left off when you open the app.")
            BGTaskCompletion.complete(task, success: false)
            Task { @MainActor [weak self] in
                guard let self else { return }
                // What the device was like when the system took the task back, kept with the
                // status and in the trace. The scheduler has a highest thermal pressure it lets
                // this kind of task run at, lower while the device is in use (the names are in
                // its daemon), and on 2026-10-09 it expired three imports within a minute of the
                // app leaving the front. This is the evidence for or against that being why.
                let conditions = Self.expiryConditions(startedAt: self.continuedIngestionStatus.startedAt)
                self.activeContinuedIngestionWorker?.cancel()
                self.continuedIngestionExpirationHandler?()
                self.finishContinuedIngestion(
                    success: false,
                    phase: .expired,
                    errorMessage: "The system expired the continued ingestion task before completion. \(conditions)"
                )
                Log.warning("[BackgroundTasks] The system expired the import's background task. \(conditions)", category: .ingestion)
            }
        }

        activeContinuedIngestionWorker?.cancel()
        activeContinuedIngestionWorker = Task { @MainActor [weak self] in
            guard let self else { return }
            let success = await self.continuedIngestionRunner?() ?? false
            // A stopped import's worker can end after the next import has its own task (2026-12-24).
            guard self.activeContinuedIngestionTask === task else { return }
            self.finishContinuedIngestion(
                success: success,
                phase: success ? .completed : .failed,
                errorMessage: success ? nil : "The ingestion pipeline reported failure while running under continued processing."
            )
        }
    }
    #endif

    @MainActor
    func applyIngestionExecutionProfileForCurrentState() {
        #if targetEnvironment(macCatalyst)
            DeviceCapabilityService.shared.setIngestionExecutionProfile(.interactive)
        #else
            guard #available(iOS 26.0, *) else {
                DeviceCapabilityService.shared.setIngestionExecutionProfile(.interactive)
                return
            }

            // The reduced profile (embedding on the CPU alone, half the concurrency, no Metal)
            // is for work the system is running while the app is in the background. It used to
            // be applied when the system started the task, which happens with the app still in
            // front, and it stayed until the import ended: on an iPhone on 2026-10-09 embedding
            // went from 96 passages in 2 s to 96 in about 5 s a minute into an import the owner
            // was watching. Now it follows where the app is, and `ContentView` calls this on
            // every change of scene phase.
            #if canImport(UIKit)
                let inBackground = UIApplication.shared.applicationState == .background
            #else
                let inBackground = false
            #endif
            guard activeContinuedIngestionTask != nil, inBackground else {
                DeviceCapabilityService.shared.setIngestionExecutionProfile(.interactive)
                return
            }

            let policy = activeContinuedIngestionRequestContext?.policy ?? continuedProcessingPolicy()
            applyIngestionExecutionProfile(policy: policy)
        #endif
    }

    @MainActor
    func clearIngestionExecutionProfile() {
        DeviceCapabilityService.shared.setIngestionExecutionProfile(.interactive)
    }

    @MainActor
    private func applyIngestionExecutionProfile(policy: ContinuedIngestionPolicySnapshot) {
        let profile: IngestionExecutionProfile = policy.backgroundGPURequested ? .continuedProcessingGPU : .continuedProcessingCPUOnly
        DeviceCapabilityService.shared.setIngestionExecutionProfile(profile)
    }

    /// Whether iOS offers this device the GPU for work that goes on in the background, which Settings states next to
    /// the GPU profiles (5.7). Apple: "Not all devices support background GPU use."
    @MainActor
    var systemOffersBackgroundGPU: Bool {
        #if targetEnvironment(macCatalyst)
            return false
        #else
            if #available(iOS 26.0, *) {
                return BGTaskScheduler.supportedResources.contains(.gpu)
            }
            return false
        #endif
    }

    #if !targetEnvironment(macCatalyst)
    @MainActor
    @available(iOS 26.0, *)
    func handleContinuedQuery(task: BGContinuedProcessingTask) {
        Log.info("[BackgroundTasks] Starting continued query task", category: .pipeline)

        endForegroundFallbackQueryExtension()
        continuedQueryRequestSubmitted = false
        activeContinuedQueryTask = task
        task.progress.totalUnitCount = 1000
        task.progress.completedUnitCount = 0
        lastQueryProgressAt = Date()
        let context = activeContinuedQueryRequestContext
        recordContinuedQueryStatus(
            phase: .running,
            title: context?.title,
            subtitle: context?.subtitle,
            fraction: 0,
            policy: context?.policy,
            errorMessage: nil,
            startedAt: Date(),
            completedAt: nil
        )
        TelemetryCenter.emit(
            .system,
            title: "Continued query started",
            metadata: continuedQueryTelemetryMetadata(
                title: context?.title,
                subtitle: context?.subtitle,
                policy: context?.policy,
                errorMessage: nil
            )
        )

        task.expirationHandler = { [weak self] in
            // Said and completed here, before the handler returns (`BGTaskCompletion`): ended as done, not failed.
            task.updateTitle(
                task.title,
                subtitle: DeviceCapabilityService.isAppInBackground ? "Paused. Tap to resume." : "Finishing in the app.")
            BGTaskCompletion.complete(task, success: true)
            Task { @MainActor [weak self] in
                guard let self else { return }
                #if canImport(UIKit)
                    let inBackground = UIApplication.shared.applicationState == .background
                #else
                    let inBackground = false
                #endif
                // How long the task had shown no new progress when the system ended it, the evidence for or
                // against Apple's rule that tasks showing minimal progress are ended first.
                let sinceProgress = self.lastQueryProgressAt.map { Date().timeIntervalSince($0) } ?? -1
                VerificationJournal.record(
                    "bgtask.answer.expiredDetail",
                    ["inBackground": "\(inBackground)", "sinceProgressS": String(format: "%.1f", sinceProgress),
                        "fraction": String(format: "%.3f", self.continuedQueryStatus.progressFraction)])
                // An expiry never stops the answer (5.8). In front it simply goes on. In the background iOS
                // rate-limits the on-device model (Apple: `GenerationError.rateLimited` "will only happen if your app
                // is running in the background and exceeds the system defined rate limit"), so the answer waits
                // there for the app to come back (`RAGService.waitWhileAppIsInBackground`) and finishes then. On the
                // owner's iPhone on 2026-11-04 every model call was refused from 09:14:30 to 09:19:39 with the app
                // in the background, and cancelling at the expiry threw away a Deep Think answer each time.
                let fraction = self.continuedQueryStatus.progressFraction
                // Ended as done, not failed: nothing failed, and the system's card said "Failed" on the owner's
                // iPhone for an answer that was only waiting for him (2026-11-04).
                self.finishContinuedQuery(
                    success: true,
                    phase: .expired,
                    errorMessage: inBackground
                        ? "The system expired the continued query task in the background; the answer waits for the app."
                        : "The system expired the continued query task with the app in front; the answer kept running."
                )
                if !inBackground {
                    self.beginForegroundFallbackQueryExtensionIfNeeded(
                        reason: "The system ended the answer's background task with the app in front."
                    )
                }
                VerificationJournal.record(
                    "bgtask.answer.keptRunning",
                    ["fraction": String(format: "%.2f", fraction), "inBackground": "\(inBackground)"])
                Log.warning(
                    "[BackgroundTasks] Continued query task expired (\(inBackground ? "background" : "front")); the answer goes on",
                    category: .pipeline)
            }
        }

        activeContinuedQueryWorker?.cancel()
        activeContinuedQueryWorker = Task { @MainActor [weak self] in
            guard let self else { return }
            let success = await self.continuedQueryRunner?() ?? false
            guard self.activeContinuedQueryTask === task else { return }
            self.finishContinuedQuery(
                success: success,
                phase: success ? .completed : .failed,
                errorMessage: success ? nil : "The RAG pipeline reported failure while running under continued processing."
            )
        }
    }
    #endif

    @MainActor
    func updateContinuedIngestionProgress(title: String, subtitle: String, fraction: Double) {
        #if targetEnvironment(macCatalyst)
            return
        #else
            guard #available(iOS 26.0, *), let task = activeContinuedIngestionTask else { return }
            let clampedFraction = max(0, min(1, fraction))
            let displayTitle = tunedTitle(base: title)
            let displaySubtitle = tunedSubtitle(base: subtitle)
            task.progress.totalUnitCount = Self.continuedIngestionProgressUnits
            task.progress.completedUnitCount = Int64(
                (clampedFraction * Double(Self.continuedIngestionProgressUnits)).rounded())
            task.updateTitle(displayTitle, subtitle: displaySubtitle)
            persistContinuedIngestionProgress(
                title: displayTitle,
                subtitle: displaySubtitle,
                fraction: clampedFraction
            )
        #endif
    }

    @MainActor
    func updateContinuedQueryProgress(title: String, subtitle: String, fraction: Double) {
        #if targetEnvironment(macCatalyst)
            return
        #else
            guard #available(iOS 26.0, *), let task = activeContinuedQueryTask else { return }
            let clampedFraction = max(0, min(1, fraction))
            let displayTitle = tunedTitle(base: title)
            let displaySubtitle = tunedSubtitle(base: subtitle)
            task.progress.totalUnitCount = 1000
            let units = Int64((clampedFraction * 1000).rounded())
            if units != task.progress.completedUnitCount { lastQueryProgressAt = Date() }
            task.progress.completedUnitCount = units
            lastQuerySubtitle = displaySubtitle
            task.updateTitle(
                displayTitle, subtitle: continuedQueryIsPaused ? Self.pausedQuerySubtitle : displaySubtitle)
            persistContinuedQueryProgress(
                title: displayTitle,
                subtitle: displaySubtitle,
                fraction: clampedFraction
            )
        #endif
    }

    /// The import's files left the queue because the person stopped it, so its task ends now and not as failed.
    @MainActor
    func importWasStopped() {
        guard activeContinuedIngestionTask != nil || continuedIngestionRequestSubmitted else { return }
        completeUserInitiatedIngestion(success: false, stoppedByPerson: true)
    }

    /// - Parameter stoppedByPerson: they cancelled it. iOS's card says "Failed" for a task ended without success, and
    ///   nothing failed (2026-12-24). Everything the app records and says itself still follows `success`.
    @MainActor
    func completeUserInitiatedIngestion(success: Bool, stoppedByPerson: Bool = false) {
        #if targetEnvironment(macCatalyst)
            _ = success
            activeContinuedIngestionWorker?.cancel()
            activeContinuedIngestionWorker = nil
            continuedIngestionRequestSubmitted = false
            clearIngestionExecutionProfile()
            activeContinuedIngestionRequestContext = nil
        #else
            guard #available(iOS 26.0, *) else { return }

            if activeContinuedIngestionTask != nil {
                finishContinuedIngestion(
                    success: success,
                    phase: success ? .completed : .failed,
                    errorMessage: success ? nil : "The ingestion pipeline completed with one or more failures.",
                    stoppedByPerson: stoppedByPerson
                )
                return
            }

            endForegroundFallbackIngestionExtension()
            activeContinuedIngestionWorker?.cancel()
            activeContinuedIngestionWorker = nil
            continuedIngestionRequestSubmitted = false
            clearIngestionExecutionProfile()
            let context = activeContinuedIngestionRequestContext
            if let requestIdentifier = context?.requestIdentifier {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: requestIdentifier)
            }
            recordContinuedIngestionStatus(
                phase: success ? .completed : .failed,
                title: context?.title,
                subtitle: context?.subtitle,
                fraction: success ? 1 : continuedIngestionStatus.progressFraction,
                policy: context?.policy,
                errorMessage: success ? nil : "Document ingestion finished without continued background support.",
                startedAt: continuedIngestionStatus.startedAt,
                completedAt: Date()
            )
            activeContinuedIngestionRequestContext = nil
        #endif
    }

    /// - Parameter stoppedByPerson: as in `completeUserInitiatedIngestion`.
    @MainActor
    func completeUserInitiatedQuery(success: Bool, stoppedByPerson: Bool = false) {
        #if targetEnvironment(macCatalyst)
            _ = success
            activeContinuedQueryWorker?.cancel()
            activeContinuedQueryWorker = nil
            continuedQueryRequestSubmitted = false
            activeContinuedQueryRequestContext = nil
        #else
            guard #available(iOS 26.0, *) else { return }

            if activeContinuedQueryTask != nil {
                finishContinuedQuery(
                    success: success,
                    phase: success ? .completed : .failed,
                    errorMessage: success ? nil : "The RAG pipeline completed with one or more failures.",
                    stoppedByPerson: stoppedByPerson
                )
                return
            }

            endForegroundFallbackQueryExtension()
            activeContinuedQueryWorker?.cancel()
            activeContinuedQueryWorker = nil
            continuedQueryRequestSubmitted = false
            let context = activeContinuedQueryRequestContext
            if let requestIdentifier = context?.requestIdentifier {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: requestIdentifier)
            }
            recordContinuedQueryStatus(
                phase: success ? .completed : .failed,
                title: context?.title,
                subtitle: context?.subtitle,
                fraction: success ? 1 : continuedQueryStatus.progressFraction,
                policy: context?.policy,
                errorMessage: success ? nil : "Question answering finished without continued background support.",
                startedAt: continuedQueryStatus.startedAt,
                completedAt: Date()
            )
            activeContinuedQueryRequestContext = nil
        #endif
    }

    #if !targetEnvironment(macCatalyst)
    @MainActor
    private func finishContinuedIngestion(
        success: Bool,
        phase: ContinuedIngestionPhase,
        errorMessage: String?,
        stoppedByPerson: Bool = false
    ) {
        guard #available(iOS 26.0, *) else { return }
        guard let task = activeContinuedIngestionTask else { return }

        let context = activeContinuedIngestionRequestContext
        activeContinuedIngestionTask = nil
        activeContinuedIngestionWorker = nil
        continuedIngestionRequestSubmitted = false
        endForegroundFallbackIngestionExtension()
        task.expirationHandler = nil
        if stoppedByPerson { task.updateTitle(task.title, subtitle: "Stopped.") }
        BGTaskCompletion.complete(task, success: success || stoppedByPerson)
        recordContinuedIngestionStatus(
            phase: phase,
            title: context?.title,
            subtitle: context?.subtitle,
            fraction: success ? 1 : continuedIngestionStatus.progressFraction,
            policy: context?.policy,
            errorMessage: errorMessage,
            startedAt: continuedIngestionStatus.startedAt ?? context?.submittedAt,
            completedAt: Date()
        )
        TelemetryCenter.emit(
            .system,
            severity: success ? .info : .warning,
            title: success ? "Continued ingestion finished" : "Continued ingestion ended early",
            metadata: continuedIngestionTelemetryMetadata(
                title: context?.title,
                subtitle: context?.subtitle,
                policy: context?.policy,
                errorMessage: errorMessage
            )
        )
        clearIngestionExecutionProfile()
        activeContinuedIngestionRequestContext = nil
    }

    @MainActor
    private func finishContinuedQuery(
        success: Bool,
        phase: ContinuedQueryPhase,
        errorMessage: String?,
        stoppedByPerson: Bool = false
    ) {
        guard #available(iOS 26.0, *) else { return }
        guard let task = activeContinuedQueryTask else { return }

        let context = activeContinuedQueryRequestContext
        activeContinuedQueryTask = nil
        activeContinuedQueryWorker = nil
        continuedQueryRequestSubmitted = false
        endForegroundFallbackQueryExtension()
        task.expirationHandler = nil
        if stoppedByPerson { task.updateTitle(task.title, subtitle: "Stopped.") }
        BGTaskCompletion.complete(task, success: success || stoppedByPerson)
        recordContinuedQueryStatus(
            phase: phase,
            title: context?.title,
            subtitle: context?.subtitle,
            fraction: success ? 1 : continuedQueryStatus.progressFraction,
            policy: context?.policy,
            errorMessage: errorMessage,
            startedAt: continuedQueryStatus.startedAt ?? context?.submittedAt,
            completedAt: Date()
        )
        TelemetryCenter.emit(
            .system,
            severity: success ? .info : .warning,
            title: success ? "Continued query finished" : "Continued query ended early",
            metadata: continuedQueryTelemetryMetadata(
                title: context?.title,
                subtitle: context?.subtitle,
                policy: context?.policy,
                errorMessage: errorMessage
            )
        )
        activeContinuedQueryRequestContext = nil
    }

    @MainActor
    @available(iOS 26.0, *)
    private func preferredSubmissionStrategy() -> BGContinuedProcessingTaskRequest.SubmissionStrategy {
        // Document ingestion should complete eventually after a user initiates it.
        // Prefer queueing over immediate failure when the system is resource constrained.
        .queue
    }

    @MainActor
    @available(iOS 26.0, *)
    private func continuedProcessingPolicy() -> ContinuedIngestionPolicySnapshot {
        let device = DeviceCapabilityService.shared
        let systemState = SystemStateMonitor.shared.currentState
        let backgroundGPUSupported = BGTaskScheduler.supportedResources.contains(.gpu)
        let requestedGPUAccelerationLevel = device.gpuAccelerationLevel
        let activeGPUAccelerationLevel = device.activeGPUAccelerationLevel
        // One rule with Settings, which states it for the device it runs on (5.7).
        let allowance = device.backgroundGPUAllowance
        let requiredGPUThreshold = allowance.requiredLevel
        let minimumBatteryPercent = allowance.minimumBatteryPercent

        var rationale: [String] = []
        var backgroundGPURequested = true

        if !backgroundGPUSupported {
            backgroundGPURequested = false
            rationale.append("This device does not advertise background GPU support.")
        }

        if activeGPUAccelerationLevel < requiredGPUThreshold {
            backgroundGPURequested = false
            rationale.append("Requested GPU level stays below the safe background threshold for this device profile.")
        }

        if systemState.isLowPowerModeEnabled {
            backgroundGPURequested = false
            rationale.append("Low Power Mode is enabled, so background GPU escalation is disabled.")
        }

        if systemState.systemPrefersReducedResourceUsage {
            backgroundGPURequested = false
            rationale.append("The system asked apps to reduce resource use, so background GPU escalation is disabled.")
        }

        if systemState.thermalState == .serious || systemState.thermalState == .critical {
            backgroundGPURequested = false
            rationale.append("Thermal pressure is above the safe continued-processing range.")
        }

        if systemState.memoryPressure == .critical {
            backgroundGPURequested = false
            rationale.append("Critical memory pressure requires the most conservative execution route.")
        }

        if allowance.chargingOnly,
           !systemState.isCharging {
            backgroundGPURequested = false
            rationale.append("Baseline iPhones only use background GPU when charging.")
        }

        if !systemState.isCharging,
           systemState.batteryPercent >= 0,
           systemState.batteryPercent < minimumBatteryPercent {
            backgroundGPURequested = false
            rationale.append("Battery reserve is below the device-specific threshold for sustained background GPU work.")
        }

        if backgroundGPURequested {
            rationale.append("Background GPU is safe enough for this device and current runtime state.")
        } else {
            rationale.append("Continue on CPU/ANE-first routing to maximize survivability under background constraints.")
        }

        let executionMode: ContinuedIngestionExecutionMode
        if backgroundGPURequested {
            executionMode = .backgroundGPU
        } else if activeGPUAccelerationLevel >= 0.3 {
            executionMode = .balanced
        } else {
            executionMode = .efficiency
        }

        return ContinuedIngestionPolicySnapshot(
            deviceTier: device.tier.rawValue,
            chipName: device.chipName,
            formFactor: device.formFactor.rawValue,
            requestedGPUAccelerationLevel: requestedGPUAccelerationLevel,
            activeGPUAccelerationLevel: activeGPUAccelerationLevel,
            backgroundGPUSupported: backgroundGPUSupported,
            backgroundGPURequested: backgroundGPURequested,
            lowPowerModeEnabled: systemState.isLowPowerModeEnabled,
            thermalState: systemState.thermalStateName,
            memoryPressure: systemState.memoryPressure.rawValue,
            isCharging: systemState.isCharging,
            batteryPercent: systemState.batteryPercent,
            submissionStrategy: "queue",
            executionMode: executionMode,
            rationale: rationale
        )
    }
    #endif

    @MainActor
    private func tunedTitle(base: String) -> String {
        trimmedDisplayText(base, maxLength: 22)
    }

    @MainActor
    private func tunedSubtitle(base: String) -> String {
        let normalized = base
            .replacingOccurrences(of: " • ", with: " · ")
            .replacingOccurrences(of: "  ", with: " ")

        if normalized.count <= 38 {
            return normalized
        }

        let segments = normalized
            .split(separator: "·", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        if segments.count >= 2 {
            let leading = trimmedDisplayText(String(segments[0]), maxLength: 14)
            let trailing = trimmedDisplayText(String(segments[1]), maxLength: 20)
            return "\(leading) · \(trailing)"
        }

        return trimmedDisplayText(normalized, maxLength: 38)
    }

    @MainActor
    private func trimmedDisplayText(_ text: String, maxLength: Int) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard collapsed.count > maxLength else { return collapsed }
        guard maxLength > 1 else { return String(collapsed.prefix(maxLength)) }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }

    @MainActor
    private func persistContinuedIngestionProgress(title: String, subtitle: String, fraction: Double) {
        let progressBucket = Int((fraction * 100).rounded())
        let titleChanged = title != continuedIngestionStatus.title
        let subtitleChanged = subtitle != continuedIngestionStatus.subtitle

        guard progressBucket != lastPersistedProgressBucket || titleChanged || subtitleChanged else {
            return
        }

        lastPersistedProgressBucket = progressBucket
        recordContinuedIngestionStatus(
            phase: .running,
            title: title,
            subtitle: subtitle,
            fraction: fraction,
            policy: activeContinuedIngestionRequestContext?.policy ?? continuedIngestionStatus.policy,
            errorMessage: nil,
            startedAt: continuedIngestionStatus.startedAt,
            completedAt: nil
        )
    }

    @MainActor
    private func persistContinuedQueryProgress(title: String, subtitle: String, fraction: Double) {
        let progressBucket = Int((fraction * 100).rounded())
        let titleChanged = title != continuedQueryStatus.title
        let subtitleChanged = subtitle != continuedQueryStatus.subtitle

        guard progressBucket != lastPersistedQueryProgressBucket || titleChanged || subtitleChanged else {
            return
        }

        lastPersistedQueryProgressBucket = progressBucket
        recordContinuedQueryStatus(
            phase: .running,
            title: title,
            subtitle: subtitle,
            fraction: fraction,
            policy: activeContinuedQueryRequestContext?.policy ?? continuedQueryStatus.policy,
            errorMessage: nil,
            startedAt: continuedQueryStatus.startedAt,
            completedAt: nil
        )
    }

    @MainActor
    private func recordContinuedIngestionStatus(
        phase: ContinuedIngestionPhase,
        title: String?,
        subtitle: String?,
        fraction: Double,
        policy: ContinuedIngestionPolicySnapshot?,
        errorMessage: String?,
        startedAt: Date?,
        completedAt: Date?
    ) {
        let snapshot = ContinuedIngestionStatusSnapshot(
            phase: phase,
            title: title ?? continuedIngestionStatus.title,
            subtitle: subtitle ?? continuedIngestionStatus.subtitle,
            progressFraction: max(0, min(1, fraction)),
            updatedAt: Date(),
            startedAt: startedAt ?? continuedIngestionStatus.startedAt,
            completedAt: completedAt,
            lastError: errorMessage,
            policy: policy ?? continuedIngestionStatus.policy
        )

        if phase != continuedIngestionStatus.phase || errorMessage != nil {
            // Each change of phase, not each progress step: submitted, running, expired, completed or failed (5.8).
            VerificationJournal.record(
                "bgtask.import", ["phase": "\(phase)", "fraction": String(format: "%.2f", snapshot.progressFraction),
                    "error": errorMessage == nil ? "none" : "yes"])
        }
        continuedIngestionStatus = snapshot
        persistContinuedIngestionStatus(snapshot)
    }

    @MainActor
    private func recordContinuedQueryStatus(
        phase: ContinuedQueryPhase,
        title: String?,
        subtitle: String?,
        fraction: Double,
        policy: ContinuedIngestionPolicySnapshot?,
        errorMessage: String?,
        startedAt: Date?,
        completedAt: Date?
    ) {
        let snapshot = ContinuedQueryStatusSnapshot(
            phase: phase,
            title: title ?? continuedQueryStatus.title,
            subtitle: subtitle ?? continuedQueryStatus.subtitle,
            progressFraction: max(0, min(1, fraction)),
            updatedAt: Date(),
            startedAt: startedAt ?? continuedQueryStatus.startedAt,
            completedAt: completedAt,
            lastError: errorMessage,
            policy: policy ?? continuedQueryStatus.policy
        )

        if phase != continuedQueryStatus.phase || errorMessage != nil {
            VerificationJournal.record(
                "bgtask.answer", ["phase": "\(phase)", "fraction": String(format: "%.2f", snapshot.progressFraction),
                    "error": errorMessage == nil ? "none" : "yes"])
        }
        continuedQueryStatus = snapshot
        persistContinuedQueryStatus(snapshot)
    }

    private func persistContinuedIngestionStatus(_ snapshot: ContinuedIngestionStatusSnapshot) {
        let url = AppSupportPaths.continuedIngestionStatusURL()

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            Log.error("[BackgroundTasks] Failed to persist continued ingestion status: \(error.localizedDescription)", category: .initialization)
        }
    }

    private func persistContinuedQueryStatus(_ snapshot: ContinuedQueryStatusSnapshot) {
        let url = AppSupportPaths.continuedQueryStatusURL()

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            Log.error("[BackgroundTasks] Failed to persist continued query status: \(error.localizedDescription)", category: .initialization)
        }
    }

    @MainActor
    private func continuedIngestionTelemetryMetadata(
        title: String?,
        subtitle: String?,
        policy: ContinuedIngestionPolicySnapshot?,
        errorMessage: String?
    ) -> [String: String] {
        var metadata: [String: String] = [:]

        if let title, !title.isEmpty {
            metadata["title"] = title
        }

        if let subtitle, !subtitle.isEmpty {
            metadata["subtitle"] = subtitle
        }

        if let errorMessage, !errorMessage.isEmpty {
            metadata["error"] = errorMessage
        }

        if let policy {
            metadata["chip"] = policy.chipName
            metadata["deviceTier"] = policy.deviceTier
            metadata["formFactor"] = policy.formFactor
            metadata["mode"] = policy.executionMode.rawValue
            metadata["backgroundGPU"] = policy.backgroundGPURequested ? "requested" : "disabled"
            metadata["thermal"] = policy.thermalState
            metadata["battery"] = "\(policy.batteryPercent)%"
            metadata["lowPowerMode"] = policy.lowPowerModeEnabled ? "on" : "off"
            metadata["rationale"] = policy.rationale.joined(separator: " | ")
        }

        return metadata
    }

    @MainActor
    private func continuedQueryTelemetryMetadata(
        title: String?,
        subtitle: String?,
        policy: ContinuedIngestionPolicySnapshot?,
        errorMessage: String?
    ) -> [String: String] {
        continuedIngestionTelemetryMetadata(
            title: title,
            subtitle: subtitle,
            policy: policy,
            errorMessage: errorMessage
        )
    }

    // MARK: - Task Handlers

    /// Handle index maintenance: compact vector databases, prune stale entity entries
    @MainActor
    func handleIndexMaintenance(task: BGProcessingTask) {
        guard Self.maintenanceIsOn() else { return BGTaskCompletion.complete(task, success: true) }
        Log.info("[BackgroundTasks] Starting index maintenance", category: .initialization)
        VerificationJournal.record("bgtask.maintenance", .started)
        HardwareTelemetryReporter.pulse(.ragOrchestration, intensity: 0.6, duration: 0.5)

        // Schedule next occurrence
        scheduleIndexMaintenance()

        let maintenanceTask = Task {
            // 1. Entity index health check
            let entityService = EntityIndexService.shared
            let stats = await entityService.statistics()
            Log.info("[BackgroundTasks] Entity index: \(stats.totalEntities) entities, \(stats.totalIndexedChunks) chunks", category: .initialization)

            // 2. Gazetteer vocabulary health check
            let gazetteerTerms = await GazetteerService.shared.termCount
            let gazetteerLabels = await GazetteerService.shared.labelCount
            Log.info("[BackgroundTasks] Gazetteer: \(gazetteerTerms) terms across \(gazetteerLabels) labels", category: .initialization)

            // 3. Flag maintenance timestamp for diagnostics
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastIndexMaintenanceTimestamp")
            UserDefaults.standard.set(stats.totalEntities, forKey: "lastMaintenanceEntityCount")

            HardwareTelemetryReporter.reportCPUOperation()
            Log.info("[BackgroundTasks] Index maintenance completed", category: .initialization)
            VerificationJournal.record("bgtask.maintenance", .ok)
            BGTaskCompletion.complete(task, success: true)
        }

        // Handle task expiration
        task.expirationHandler = {
            maintenanceTask.cancel()
            BGTaskCompletion.complete(task, success: false)
            VerificationJournal.record("bgtask.maintenance", .cancelled, ["reason": "expired"])
            Log.warning("[BackgroundTasks] Index maintenance expired", category: .initialization)
        }
    }

    /// Handle Spotlight re-indexing
    @MainActor
    func handleSpotlightReindex(task: BGProcessingTask) {
        guard Self.maintenanceIsOn(), SpotlightIndexService.isEnabled else {
            return BGTaskCompletion.complete(task, success: true)
        }
        Log.info("[BackgroundTasks] Starting Spotlight reindex", category: .initialization)
        VerificationJournal.record("bgtask.spotlight", .started)
        HardwareTelemetryReporter.pulse(.dataDecoding, intensity: 0.5, duration: 0.3)

        scheduleSpotlightReindex()

        // Through 5.6 this set a flag for the next launch that nothing read. The index is rebuilt
        // from the library and document records, which need no screen (5.7).
        let reindexTask = Task {
            await SpotlightIndexService.shared.reindexFromStoredRecords(asUpdate: true)
            VerificationJournal.record("bgtask.spotlight", Task.isCancelled ? .cancelled : .ok)
            BGTaskCompletion.complete(task, success: !Task.isCancelled)
        }

        task.expirationHandler = {
            reindexTask.cancel()
            BGTaskCompletion.complete(task, success: false)
        }
    }

    /// Handle lightweight app refresh (cache warmup, prediction updates)
    @MainActor
    func handleAppRefresh(task: BGAppRefreshTask) {
        guard Self.maintenanceIsOn() else { return BGTaskCompletion.complete(task, success: true) }
        Log.debug("[BackgroundTasks] App refresh triggered", category: .initialization)
        VerificationJournal.record("bgtask.refresh", .started)

        scheduleAppRefresh()

        let refreshTask = Task {
            // 1. Warm Gazetteer vocabulary cache (forces lazy data to load)
            let termCount = await GazetteerService.shared.termCount
            Log.debug("[BackgroundTasks] Gazetteer warmed: \(termCount) terms", category: .initialization)

            // 2. Record refresh timestamp
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastAppRefreshTimestamp")

            BGTaskCompletion.complete(task, success: true)
        }

        task.expirationHandler = {
            refreshTask.cancel()
            BGTaskCompletion.complete(task, success: false)
        }
    }
}
#else
import Foundation

final class BackgroundTaskService: Sendable {
    static let shared = BackgroundTaskService()

    static let indexMaintenanceIdentifier = "com.openintelligence.index-maintenance"
    static let spotlightReindexIdentifier = "com.openintelligence.spotlight-reindex"
    static let appRefreshIdentifier = "com.openintelligence.app-refresh"
    static let continuedIngestionIdentifier = "com.openintelligence.document-ingestion"
    static let continuedQueryIdentifier = "com.openintelligence.rag-query"

    private init() {}

    @MainActor func setContinuedQueryPaused(_ paused: Bool) {}

    func cancelMaintenance() {}
    func scheduleIndexMaintenance() {}
    func scheduleSpotlightReindex() {}
    func scheduleAppRefresh() {}

    @MainActor
    func configureContinuedIngestion(
        run: @escaping @MainActor () async -> Bool,
        expiration: @escaping @MainActor () -> Void
    ) {}

    @MainActor
    func configureContinuedQuery(
        run: @escaping @MainActor () async -> Bool,
        expiration: @escaping @MainActor () -> Void
    ) {}

    @MainActor
    func beginUserInitiatedIngestion(title: String, subtitle: String) {}

    @MainActor
    func beginUserInitiatedQuery(title: String, subtitle: String) {}

    @MainActor
    func beginForegroundFallbackIngestionExtensionIfNeeded(reason: String) {}

    @MainActor
    func endForegroundFallbackIngestionExtension() {}

    @MainActor
    func beginForegroundFallbackQueryExtensionIfNeeded(reason: String) {}

    @MainActor
    func endForegroundFallbackQueryExtension() {}

    @MainActor
    func applyIngestionExecutionProfileForCurrentState() {}

    @MainActor
    func clearIngestionExecutionProfile() {}

    @MainActor
    func updateContinuedIngestionProgress(title: String, subtitle: String, fraction: Double) {}

    @MainActor
    func updateContinuedQueryProgress(title: String, subtitle: String, fraction: Double) {}

    @MainActor
    func importWasStopped() {}

    @MainActor
    func completeUserInitiatedIngestion(success: Bool, stoppedByPerson: Bool = false) {}

    @MainActor
    func completeUserInitiatedQuery(success: Bool, stoppedByPerson: Bool = false) {}
}
#endif
