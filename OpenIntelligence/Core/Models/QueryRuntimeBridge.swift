import Foundation

@MainActor
final class QueryRuntimeBridge {
    typealias ContinuedQueryRun = @MainActor () async -> Bool
    typealias ContinuedQueryExpiration = @MainActor () -> Void
    typealias ConfigureContinuedQueryHandler = (
        _ run: @escaping ContinuedQueryRun,
        _ expiration: @escaping ContinuedQueryExpiration
    ) -> Void
    typealias BeginUserInitiatedQueryHandler = (_ title: String, _ subtitle: String) -> Void
    typealias UpdateProgressHandler = (_ title: String, _ subtitle: String, _ fraction: Double) -> Void
    typealias CompleteUserInitiatedQueryHandler = (_ success: Bool, _ stoppedByPerson: Bool) -> Void
    typealias BeginForegroundFallbackHandler = (_ reason: String) -> Void
    typealias VoidHandler = () -> Void

    static let shared = QueryRuntimeBridge()

    var configureContinuedQueryHandler: ConfigureContinuedQueryHandler?
    var beginUserInitiatedQueryHandler: BeginUserInitiatedQueryHandler?
    var updateContinuedQueryProgressHandler: UpdateProgressHandler?
    var completeUserInitiatedQueryHandler: CompleteUserInitiatedQueryHandler?
    var beginForegroundFallbackQueryHandler: BeginForegroundFallbackHandler?
    var endForegroundFallbackQueryHandler: VoidHandler?

    /// The answer being written, whichever window asked for it, and how the last one ended.
    private var answerIsRunning = false
    private var lastAnswerSucceeded: Bool?

    private init() {}

    /// Each chat window hands over a runner of its own and the newest is the one kept, whose window may have no answer.
    /// Through 5.9 it then ended the background task of the answer another window was writing (found 2026-12-24), so the
    /// runner passed on waits for the answer that is running.
    func configureContinuedQuery(
        run: @escaping ContinuedQueryRun,
        expiration: @escaping ContinuedQueryExpiration
    ) {
        configureContinuedQueryHandler?(
            { [weak self] in
                let ownResult = await run()
                while let self, self.answerIsRunning, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                return self?.lastAnswerSucceeded ?? ownResult
            },
            expiration)
    }

    func beginUserInitiatedQuery(title: String, subtitle: String) {
        answerIsRunning = true
        lastAnswerSucceeded = nil
        beginUserInitiatedQueryHandler?(title, subtitle)
    }

    func updateContinuedQueryProgress(title: String, subtitle: String, fraction: Double) {
        updateContinuedQueryProgressHandler?(title, subtitle, fraction)
    }

    /// - Parameter stoppedByPerson: they pressed Stop or moved on, so iOS is not told that the answer failed.
    func completeUserInitiatedQuery(success: Bool, stoppedByPerson: Bool = false) {
        answerIsRunning = false
        lastAnswerSucceeded = success
        completeUserInitiatedQueryHandler?(success, stoppedByPerson)
    }

    func beginForegroundFallbackQueryExtensionIfNeeded(reason: String) {
        beginForegroundFallbackQueryHandler?(reason)
    }

    func endForegroundFallbackQueryExtension() {
        endForegroundFallbackQueryHandler?()
    }
}
