//
//  QuestionInProgress.swift
//  OpenIntelligence
//

import Foundation

/// One question from the moment it is asked until its answer is back, and what the person said about that question alone
/// (5.9.1).
///
/// Every window shares one engine. Through 5.9 the engine itself held these: a Just Once given in one window sent the
/// question of another to Private Cloud Compute unasked, a question asked in a second window took the first one's Just
/// Once away in the middle of its run, Stop on a finished text ended the checks of the other window's answer, and a Go
/// Deeper could turn another window's question into a Deep Think run. The question's own task carries this, so every step
/// of a long run finds it, and no other question does (`RAGService.questionInProgress`).
@MainActor
final class QuestionInProgress {
    /// The chat window it was asked in, where its consent sheet opens. Nil for an action's.
    let window: UUID?
    /// Asked with Go Deeper, so it runs in Deep Think or Maximum whatever mode is selected.
    let goesDeeper: Bool
    /// The mode it runs in, once that is known.
    var mode: RAGQualityMode?

    private(set) var hasEnded = false
    private var allowedOnce: Set<CloudProvider> = []
    /// No window showed its sheet in time. The rest of it goes on without Private Cloud Compute, where each of a long
    /// run's steps would wait for a sheet again.
    private(set) var consentWentUnseen = false

    init(window: UUID? = nil, goesDeeper: Bool = false) {
        self.window = window
        self.goesDeeper = goesDeeper
    }

    // MARK: Private Cloud Compute

    /// Just Once covers this question, all of its own steps, and nothing after it.
    func allowOnce(_ provider: CloudProvider) {
        guard !hasEnded else { return }
        allowedOnce.insert(provider)
    }

    func allows(_ provider: CloudProvider) -> Bool { allowedOnce.contains(provider) }

    func consentWasNotSeen() { consentWentUnseen = true }

    /// The question is over: answered, failed or stopped. A step still winding down finds no permission.
    func end() {
        guard !hasEnded else { return }
        hasEnded = true
        VerificationJournal.record(
            "consent.grantCleared",
            ["mode": mode.map { "\($0.canonical)" } ?? "none", "had": "\(!allowedOnce.isEmpty)"])
        allowedOnce.removeAll()
    }

    // MARK: Finishing early

    /// The person asked for the answer as it stands (`finishAnswerNow`).
    private(set) var finishRequested = false
    /// The source-only check in flight, held so that `finishAnswerNow()` can cancel it.
    var sourceOnlyCheck: Task<SourceOnlyAnswerOutcome?, Never>?
    /// Cancels the finishable stage in flight, and any it was started inside (`RAGService.runFinishableStage`).
    var cancelFinishableStage: (() -> Void)?
    /// The claims the last source-only check found unsupported when it supported none and was not allowed to replace the
    /// answer (5.9): the answer stands as written and is labelled not supported. Nil when the check did not run,
    /// supported a claim, or replaced the answer. Read right after `sourceOnlyOutcomeIfNeeded` returns.
    var sourceOnlyUnsupportedClaims: [String]?

    /// Ends the checks that run after an answer's text is complete, and keeps the answer.
    ///
    /// The chat screen calls this when the person stops, or sends the next question, while the
    /// last answer is still being checked. Cancelling the query instead would discard the finished
    /// answer's sources and metadata, because the response that carries them is built only once
    /// the checks return. This lets the pipeline return that response now, unrefined.
    ///
    /// The source-only check is the stage that listens, and it was the whole of the wait: on
    /// 2026-09-23, four Standard lookup questions on the macOS Debug build finished 19.4, 37.6,
    /// 58.3 and 163.8 seconds after their last streamed word, nearly all of it in that check, and
    /// the check changed none of the four answers. A question that skips it finished 0.12 seconds
    /// after its last word.
    func finishAnswerNow() {
        finishRequested = true
        sourceOnlyCheck?.cancel()
        cancelFinishableStage?()
    }
}

extension RAGService {
    /// The question the current task is answering. Every step of a run reads it here, in a task of its own too, and a
    /// step of another question finds that question's.
    @TaskLocal static var questionInProgress: QuestionInProgress?

    /// Runs `work` as a step of the question this task is answering, or of a new one, and ends that question with it:
    /// answered, failed or stopped.
    func answeringOneQuestion<T>(_ work: () async throws -> T) async rethrows -> T {
        // A task started by a question that is over has nothing left of it.
        let question = Self.questionInProgress.flatMap { $0.hasEnded ? nil : $0 } ?? QuestionInProgress()
        defer { question.end() }
        return try await Self.$questionInProgress.withValue(question) { try await work() }
    }
}
