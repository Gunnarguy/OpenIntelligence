//
//  AppleFoundationLLMService.swift
//  OpenIntelligence
//
//  Moved from LLMService.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import CoreML
import Foundation
import NaturalLanguage
import os

#if canImport(UIKit)
    import UIKit
#endif



#if canImport(AppIntents) && !OPENINTELLIGENCE_ENGINE_SDK
    import AppIntents
#endif

// MARK: - Apple Foundation Models (iOS 26+) - REAL Apple Intelligence LLM

// This is Apple's on-device language model with automatic Private Cloud Compute fallback
// Announced at WWDC 2025 - sessions 286, 301, 259
// Requires iOS 26.0+, A17 Pro / M1 or later
// Zero data retention, end-to-end encrypted when using Private Cloud Compute

#if canImport(FoundationModels)
    import FoundationModels

    @available(iOS 26.0, *)
    class AppleFoundationLLMService: LLMService {
        private var session: LanguageModelSession?
        private var currentSystemPrompt: String?

        /// Pending transcript to restore on next session creation.
        /// Set via `restoreFromTranscript(_:)` and consumed by `ensureSession()`.
        private var pendingTranscript: Transcript?

        /// Tool handler for agentic RAG function calling
        var toolHandler: RAGToolHandler?

        /// Guards against concurrent warmup calls that cause "Session in Canceled state" warnings
        private var isWarmingUp = false

        private func sanitizeForLanguageDetection(_ text: String) -> String {
            return FoundationModelPromptCompiler.sanitizeForLanguageDetection(text)
        }

        func resetSession(clearTools: Bool = false) {
            if clearTools {
                toolHandler = nil
            }
            session = nil
            currentSystemPrompt = nil
            pendingTranscript = nil
        }

        /// Restore session state from a previously saved transcript.
        ///
        /// The transcript will be applied on the next `ensureSession()` call,
        /// giving the model full context of the previous conversation.
        ///
        /// - Parameter transcript: The transcript to restore from
        /// - Returns: `true` if transcript was queued for restoration
        @MainActor
        @discardableResult
        func restoreFromTranscript(_ transcript: Transcript) -> Bool {
            guard Thread.isMainThread else {
                Log.error("[AppleFM] Must call restoreFromTranscript from main thread", category: .llm)
                return false
            }

            // Clear current session so next ensureSession() creates a new one with transcript
            session = nil
            pendingTranscript = transcript

            Log.info(
                "[AppleFM] Queued transcript with \(transcript.count) entries for session restoration", category: .llm)
            return true
        }

        // Lazy model access - only initialize when actually needed and ensure main thread
        private var _model: SystemLanguageModel?
        private var model: SystemLanguageModel {
            if let existing = _model {
                return existing
            }

            // CRITICAL: SystemLanguageModel.default MUST be accessed on main thread
            guard Thread.isMainThread else {
                assertionFailure(
                    "AppleFoundationLLMService must access SystemLanguageModel.default from main thread"
                )
                // In Release, attempt access anyway — the system framework's own
                // diagnostics are preferable to a guaranteed crash.
                let model = SystemLanguageModel.default
                _model = model
                return model
            }

            let model = SystemLanguageModel.default
            _model = model
            return model
        }

        var isAvailable: Bool {
            #if targetEnvironment(simulator)
                // Foundation Models + PCC are not available inside the simulator runtime
                Log.debug("AppleFoundationLLMService unavailable on Simulator", category: .llm)
                return false
            #else
                // Quick check without accessing the model
                // This prevents crashes during init when called from background thread
                guard Thread.isMainThread else {
                    Log.debug("AppleFoundationLLMService.isAvailable checked from background thread", category: .llm)
                    return false
                }

                // Use the detailed availability enum for better diagnostics
                switch model.availability {
                case .available:
                    return true
                case .unavailable:
                    return false
                }
            #endif
        }

        var modelName: String {
            return "Apple Intelligence"
        }

        /// Get specific reason why Foundation Models are unavailable (if applicable)
        var unavailabilityReason: String? {
            guard Thread.isMainThread else {
                return "Cannot check availability from background thread"
            }

            switch model.availability {
            case .available:
                return nil
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return "Device not eligible. Apple Intelligence needs \(AppleIntelligenceCopy.supportedDevices)."
                case .appleIntelligenceNotEnabled:
                    return
                        "Apple Intelligence not enabled (go to Settings > Apple Intelligence & Siri)"
                case .modelNotReady:
                    return "Model is downloading or initializing (please wait a moment)"
                @unknown default:
                    return "Foundation Models unavailable (unknown reason)"
                }
            }
        }

        // MARK: - Language Support (iOS 26+)

        /// Check if a specific locale is supported
        func supportsLocale(_ locale: Locale) -> Bool {
            guard Thread.isMainThread else { return false }
            return model.supportsLocale(locale)
        }

        /// Get all supported languages for display in UI
        var supportedLanguages: Set<Locale.Language> {
            guard Thread.isMainThread else { return [] }
            return model.supportedLanguages
        }

        /// Conservative PCC context-window value for synchronous compatibility callers.
        /// Runtime routing obtains the live SDK value asynchronously through
        /// `LiveFoundationModelCapabilityProvider`.
        static var pccContextWindowSize: Int {
            32768
        }

        /// Approximate token count for a string.
        /// Uses empirically validated 1.4 chars/token for Apple FM (observed across real prompts).
        /// Previous 2.5 ratio underestimated by ~44%, causing context overflow retries.
        static func estimateTokens(for text: String) -> Int {
            return FoundationModelTokenBudget.estimateTokens(for: text, isAppleFMOnDevice: true)
        }

        // MARK: - Transcript Access (iOS 26+)

        /// Access the session transcript for debugging/replay
        /// Contains all prompts, responses, and tool calls in order
        var transcript: Transcript? {
            guard Thread.isMainThread else { return nil }
            return session?.transcript
        }

        // MARK: - Real-time Generation State (iOS 26+)

        /// Whether the session is currently generating a response.
        ///
        /// This property reflects the actual state of the FoundationModels session,
        /// providing real-time feedback for UI indicators. The session is Observable,
        /// so this value updates automatically during generation.
        var isResponding: Bool {
            guard Thread.isMainThread, let session = session else { return false }
            return session.isResponding
        }

        /// Get a text representation of the current conversation history
        /// Transcript conforms to Collection, so iterate directly over it
        var transcriptDescription: String {
            guard let transcript = transcript else { return "No transcript available" }
            var description = "Session Transcript (\(transcript.count) entries):\n"
            for (index, entry) in transcript.enumerated() {
                switch entry {
                case .instructions(let inst):
                    description += "[\(index + 1)] Instructions: \(String(describing: inst).prefix(80))...\n"
                case .prompt(let prompt):
                    description += "[\(index + 1)] Prompt: \(String(describing: prompt).prefix(80))...\n"
                case .response(let resp):
                    description += "[\(index + 1)] Response: \(String(describing: resp).prefix(80))...\n"
                case .toolCalls(let calls):
                    description += "[\(index + 1)] ToolCalls: \(calls.count) call(s)\n"
                case .toolOutput(let output):
                    description += "[\(index + 1)] ToolOutput: \(String(describing: output).prefix(80))...\n"
                #if compiler(>=6.4)
                    case .reasoning(let reasoning):
                        description += "[\(index + 1)] Reasoning: \(String(describing: reasoning).prefix(80))...\n"
                #endif
                @unknown default:
                    description += "[\(index + 1)] Unknown entry type\n"
                }
            }
            return description
        }

        // MARK: - Transcript Token Estimation (iOS 26+)

        /// Estimate the token count of the current session transcript.
        /// This is critical for context budget calculation to avoid overflow.
        /// Uses conservative 1.4 chars/token ratio (empirically validated for Apple FM).
        var estimatedTranscriptTokens: Int {
            guard Thread.isMainThread, let transcript = transcript else { return 0 }
            return FoundationModelTranscriptStore.estimateTranscriptTokens(transcript)
        }

        /// Estimate tokens for a pending transcript (before session creation)
        static func estimateTranscriptTokens(_ transcript: Transcript) -> Int {
            return FoundationModelTranscriptStore.estimateTranscriptTokens(transcript)
        }

        // MARK: - Feedback API (iOS 26+)

        /// Records feedback on the last response. Nothing is sent to Apple.
        /// Returns serialized feedback data suitable for Feedback Assistant attachment
        func logFeedback(
            sentiment: LanguageModelFeedback.Sentiment,
            issues: [LanguageModelFeedback.Issue] = [],
            desiredOutput: Transcript.Entry? = nil
        ) -> Data? {
            guard Thread.isMainThread, let session = session else { return nil }
            let feedbackData = session.logFeedbackAttachment(
                sentiment: sentiment,
                issues: issues,
                desiredOutput: desiredOutput
            )
            Log.debug("[FM] Feedback logged: \(sentiment)", category: .llm)
            return feedbackData
        }

        /// Convenience: Submit positive feedback
        func submitPositiveFeedback() -> Data? {
            return logFeedback(sentiment: .positive)
        }

        /// Convenience: Submit negative feedback with optional issue details
        func submitNegativeFeedback(
            category: LanguageModelFeedback.Issue.Category? = nil,
            explanation: String? = nil
        ) -> Data? {
            var issues: [LanguageModelFeedback.Issue] = []
            if let category = category {
                issues.append(
                    LanguageModelFeedback.Issue(
                        category: category,
                        explanation: explanation
                    ))
            }
            return logFeedback(sentiment: .negative, issues: issues)
        }

        init() {
            Log.debug("AppleFoundationLLMService initialized (model will be loaded on first use)", category: .llm)
        }

        /// Start model warm-up (call this after init from an async context)
        func startWarmup() {
            guard !isWarmingUp else {
                Log.debug("[Warm-up] Already warming up, skipping duplicate request", category: .llm)
                return
            }

            isWarmingUp = true

            Task {
                await self.warmUpModel()
                await MainActor.run { self.isWarmingUp = false }
            }
        }

        /// Preload the Foundation Model to eliminate first-query latency
        @MainActor
        private func warmUpModel() async {
            Log.debug("[Warm-up] Starting Foundation Model preload...", category: .llm)
            let startTime = Date()

            do {
                // Create session (this loads the model into memory)
                _ = try ensureSession(route: .automatic)

                guard let session = session else {
                    Log.warning("[Warm-up] Session unavailable", category: .llm)
                    return
                }

                // Use official prewarm() API - no wasted tokens!
                let ragPromptPrefix = Prompt("Based on the following document content, please answer:")
                session.prewarm(promptPrefix: ragPromptPrefix)

                let loadTime = Date().timeIntervalSince(startTime)
                Log.info(
                    "[Warm-up] Foundation Model preloaded in \(String(format: "%.2f", loadTime))s (using prewarm API)",
                    category: .llm)

            } catch {
                let failTime = Date().timeIntervalSince(startTime)
                Log.warning(
                    "[Warm-up] Model preload failed after \(String(format: "%.2f", failTime))s: \(error)",
                    category: .llm)
            }
        }

        /// Lazy session creation. Returns the route **and the session itself**.
        ///
        /// Returning the session is what makes multi-session reasoning safe.
        /// `generate` is `@MainActor async`, and async actor methods interleave
        /// at every `await` — so when Deep Think or Maximum issue 4-8 generate
        /// calls, they share this instance's mutable `session` property. One
        /// call's `session = nil` (the force-statelessness reset, or a system
        /// prompt change) could land between another call's `ensureSession` and
        /// its read of `session`, so the reader saw `nil` and threw
        /// `modelUnavailable` — surfacing to the user as "The selected model
        /// isn't available right now."
        ///
        /// Standard mode never hit this because it issues a single call with
        /// nothing to interleave with. Handing the session back means callers
        /// use the instance they created rather than re-reading state a
        /// reentrant call may already have cleared.
        /// Apple's accounting for the work just done, or `nil` where the API does not exist.
        ///
        /// Read from the **session** rather than a `Response`, which is what makes this usable on
        /// both generation paths. The streaming path never sees a `Response` object, so a
        /// `Response.usage`-only approach would have covered the structured path and silently
        /// skipped the streaming one, which is the same shape as the reasoning-level omission this
        /// helper exists to let us measure.
        ///
        /// Call it immediately after generation finishes and before any other work reuses the
        /// session. Apple's `usage` is "the total accumulated usage across all responses generated by
        /// this session" (developer.apple.com, read 2026-11-12), not the last response's: it reads as
        /// one call's only because each `generate` starts a new session ("Force statelessness"), so a
        /// call's continuation pass is inside its count.
        private func readUsage(from session: LanguageModelSession) -> GenerationUsage? {
            #if compiler(>=6.4)
                if #available(iOS 27.0, macOS 27.0, *) {
                    let u = session.usage
                    return GenerationUsage(
                        outputTokens: u.output.totalTokenCount,
                        reasoningTokens: u.output.reasoningTokenCount,
                        inputTokens: u.input.totalTokenCount,
                        cachedInputTokens: u.input.cachedTokenCount
                    )
                }
            #endif
            return nil
        }

        /// A streamed call's two phases for `model.usage` (2026-11-12), in ms: `firstTokenMs` (to the stream's first
        /// snapshot, which holds reading the prompt), `writingMs` (the rest) and `outputPerSecond` (output tokens over
        /// `writingMs`, left out when `outputTokens` is 0). Only `totalMs` when the stream sent no snapshot.
        nonisolated static func phaseFields(firstToken: TimeInterval?, total: TimeInterval, outputTokens: Int)
            -> [String: String]
        {
            guard let firstToken, total >= firstToken else { return ["totalMs": "\(Int(total * 1000))"] }
            let writing = total - firstToken
            var fields = [
                "firstTokenMs": "\(Int(firstToken * 1000))", "writingMs": "\(Int(writing * 1000))",
                "totalMs": "\(Int(total * 1000))",
            ]
            if writing > 0, outputTokens > 0 {
                fields["outputPerSecond"] = String(format: "%.1f", Double(outputTokens) / writing)
            }
            return fields
        }

        /// The sampling, temperature and length a person's settings ask for. One function for every answer, because the
        /// structured path passed none of them until 2026-12-24, so "Same wording each time" did not reach it.
        static func generationOptions(for config: InferenceConfig) -> GenerationOptions {
            // Build the sampling mode from the user's explicit choice.
            //
            // This used to infer it: `if topK > 0 && topK < 100` won, otherwise `topP`,
            // otherwise nil. Every chat query passes `topK: 40` (ChatScreen), so the
            // first branch always matched and the Top-P slider in Settings was read,
            // threaded all the way through `InferenceConfig`, and then silently
            // discarded. `greedy` was unreachable by the same logic.
            //
            // The seed is passed through on both random modes. Apple accepts one and the
            // app never sent it, so identical inputs could not reproduce an answer.
            let samplingMode: GenerationOptions.SamplingMode?
            switch config.samplingStrategy {
            case .greedy:
                samplingMode = .greedy
            case .topK:
                samplingMode =
                    config.topK > 0
                    ? .random(top: config.topK, seed: config.seed)
                    : nil
            case .topP:
                samplingMode =
                    (config.topP > 0.0 && config.topP < 1.0)
                    ? .random(probabilityThreshold: Double(config.topP), seed: config.seed)
                    : nil
            }

            // Benchmark determinism override, applied here because this is the only place an
            // `InferenceConfig` becomes `GenerationOptions` for the on-device model. There are a
            // dozen `InferenceConfig` construction sites and overriding at each of them is the
            // mistake this repository keeps making: a rule applied to a subset of call sites is not
            // applied. The streamed answer and the structured one both build their options here.
            //
            // Without it, no two benchmark runs are comparable. A single case moved 3613, then 68,
            // then 3357 characters across three runs whose code differences cannot explain the
            // swing, because `samplingStrategy` defaults to `.topK` with `seed` nil. That noise is
            // larger than most effects being measured, so it makes an A/B unreadable rather than
            // merely imprecise.
            //
            // Set only by `DebugRAGValidationHarness` from launch arguments. Absent in a shipped
            // app, where the user's own settings are authoritative.
            let benchmarkSampling = UserDefaults.standard.string(forKey: "benchmarkSamplingStrategy")
            let benchmarkTemperature = UserDefaults.standard.object(forKey: "benchmarkTemperature") as? Double
            // A seed is what makes a *stochastic* run reproducible. `greedy` needs no seed and
            // ignores temperature entirely, since it always takes the highest-probability token, so
            // a temperature comparison run under greedy would produce identical output in both arms
            // and a null result that means nothing. Comparing temperatures requires random sampling
            // with the draws held fixed, which is this.
            let benchmarkSeed = (UserDefaults.standard.object(forKey: "benchmarkSamplingSeed") as? NSNumber)
                .map { UInt64(truncating: $0) }

            var effectiveSampling = samplingMode
            if let benchmarkSampling {
                switch benchmarkSampling {
                case "greedy":
                    effectiveSampling = .greedy
                case "topk":
                    effectiveSampling = .random(
                        top: config.topK > 0 ? config.topK : 40,
                        seed: benchmarkSeed ?? config.seed
                    )
                case "topp":
                    effectiveSampling = .random(
                        probabilityThreshold: Double(config.topP > 0 ? config.topP : 0.9),
                        seed: benchmarkSeed ?? config.seed
                    )
                default:
                    break
                }
            }
            let effectiveTemperature = benchmarkTemperature ?? Double(config.temperature)

            if benchmarkSampling != nil || benchmarkTemperature != nil {
                Log.debug(
                    "[FM] Benchmark sampling override: strategy=\(benchmarkSampling ?? "<config>") "
                        + "temperature=\(effectiveTemperature) (config had \(config.temperature))",
                    category: .llm
                )
            }

            #if compiler(>=6.4)
                return GenerationOptions(
                    samplingMode: effectiveSampling,
                    temperature: effectiveTemperature,
                    maximumResponseTokens: config.maxTokens > 0 ? config.maxTokens : nil
                )
            #else
                return GenerationOptions(
                    sampling: effectiveSampling,
                    temperature: effectiveTemperature,
                    maximumResponseTokens: config.maxTokens > 0 ? config.maxTokens : nil
                )
            #endif
        }

        private func ensureSession(
            route: AppleFoundationModelRoute,
            systemPrompt: String? = nil,
            disableTools: Bool = false
        ) throws -> (route: AppleFoundationModelRoute, session: LanguageModelSession) {
            guard Thread.isMainThread else {
                throw LLMError.modelUnavailable
            }

            if let existing = session {
                return (route, existing)
            }

            let result = try FoundationModelSessionFactory.createSession(
                route: route,
                toolHandler: toolHandler,
                systemPrompt: systemPrompt,
                disableTools: disableTools,
                pendingTranscript: pendingTranscript
            )

            session = result.session
            currentSystemPrompt = result.currentSystemPrompt
            if result.pendingTranscriptConsumed {
                pendingTranscript = nil
            } else if disableTools && pendingTranscript != nil {
                pendingTranscript = nil
            }

            return (result.actualRoute, result.session)
        }

        @MainActor
        func generate(
            prompt: String, context: String?, config: InferenceConfig
        ) async throws
            -> LLMResponse
        {
            let __spGenerate = PipelineSignposts.synthesis.beginInterval("Generate")
            defer { PipelineSignposts.synthesis.endInterval("Generate", __spGenerate) }
            // Force statelessness
            session = nil

            // Check if system prompt changed
            if let newPrompt = config.systemPrompt, newPrompt != currentSystemPrompt {
                Log.info("System prompt changed, recreating session", category: .llm)
                session = nil
            }

            // AUTO-TRIM TRANSCRIPT
            if let transcript = pendingTranscript, !transcript.isEmpty {
                pendingTranscript = FoundationModelTranscriptStore.trimTranscript(
                    transcript,
                    context: context,
                    prompt: prompt,
                    config: config
                )
            }

            // Construct augmented prompt with RAG context
            let fullPrompt = FoundationModelPromptCompiler.compilePrompt(
                prompt: prompt,
                context: context,
                systemPrompt: config.systemPrompt,
                disableTools: config.disableTools
            )

            // Estimate token count for routing decisions.
            //
            // `isAppleFMOnDevice` selects the chars/token ratio: true gives the
            // on-device 1.4, false gives the cloud 2.5. This was previously passed
            // `!config.allowPrivateCloudCompute`, which inverted the meaning of the
            // resulting number. `determineRoute` compares it against the *on-device*
            // context limit to decide whether the prompt is too big to stay local, so
            // the estimate has to be in on-device tokens no matter where it ends up
            // running. Passing the cloud ratio whenever PCC was allowed produced an
            // estimate ~44% low and compared it against an on-device limit, so the
            // escalation check was least likely to fire in exactly the case where
            // escalation was available. Always estimate on-device here; the decision
            // being made is "does this fit locally", not "where will this run".
            _ = fullPrompt.count
            let estimatedTokens = FoundationModelTokenBudget.estimateTokens(for: fullPrompt, isAppleFMOnDevice: true)
            Log.debug("Generation: ~\(estimatedTokens) tokens, exec=\(config.executionContext)", category: .llm)

            // Route policy
            let queryType: FoundationModelRoutePolicy.QueryType
            switch config.qualityMode.canonical {
            case .standard: queryType = .standard
            case .deepThink: queryType = .deepThink
            case .maximum: queryType = .maximum
            default: queryType = .standard
            }

            let targetRoute = FoundationModelRoutePolicy.determineRoute(
                queryType: queryType,
                estimatedContextTokens: estimatedTokens,
                config: config
            )

            // Ensure session is created with correct route
            // Use the session handed back by ensureSession. Re-reading the
            // shared `session` property here raced with reentrant generate
            // calls during multi-session reasoning (see ensureSession).
            let (actualRoute, session) = try ensureSession(
                route: targetRoute, systemPrompt: config.systemPrompt, disableTools: config.disableTools)

            // The one line a TestFlight build writes to the unified log about routing. Everything
            // else in this function logs through the `Log` facade, which a Release build never
            // shows anyone; see RouteLog.swift for why this bypasses it and what it may carry.
            RouteLog.started(route: actualRoute, plan: config.modelExecutionPlan)

            let executionBasedModelName: String
            switch actualRoute {
            case .onDevice:
                executionBasedModelName = "Apple Intelligence (On-Device)"
            case .onDeviceAdvanced:
                executionBasedModelName = "Apple Intelligence (On-Device)"
            case .privateCloudCompute:
                executionBasedModelName = "Apple Intelligence (PCC)"
            case .automatic:
                executionBasedModelName = modelName
            }

            // Post notification for route resolution in real-time
            NotificationCenter.default.post(
                name: NSNotification.Name("ActiveModelRouteResolved"),
                object: nil,
                userInfo: [
                    "modelName": executionBasedModelName,
                    "executionPath": {
                        if case .privateCloudCompute = actualRoute { return "privateCloudCompute" }
                        return "onDevice"
                    }(),
                    "planID": config.modelExecutionPlan?.id.uuidString ?? "direct",
                    "intendedPath": config.modelExecutionPlan?.intendedTarget.rawValue ?? "direct",
                ]
            )

            let startTime = Date()
            TelemetryCenter.emit(
                .generation,
                title: "Apple FM: Generation started",
                metadata: [
                    "temperature": "\(config.temperature)",
                    "maxTokens": "\(config.maxTokens)",
                    "pccAllowed": "\(config.allowPrivateCloudCompute)",
                    "execPref": "\(config.executionContext)",
                    "route": "\(actualRoute)",
                ]
            )

            // Generate response using streaming API with execution context
            var responseText = ""
            var tokenCount = 0
            var firstTokenTime: TimeInterval?
            // The answer's writing window (5.8, `AnswerWritingSpeed`): when its first and latest visible text arrived,
            // in seconds from `startTime`. `firstTokenTime` is the first snapshot of any kind, reasoning included.
            var firstTextTime: TimeInterval?
            var lastTextTime: TimeInterval?
            var resumedAfterPause = false

            let actualExecutionLocation: String

            switch actualRoute {
            case .onDevice:
                actualExecutionLocation = "📱 On-Device"
            case .onDeviceAdvanced:
                actualExecutionLocation = "📱 On-Device"
            case .privateCloudCompute(let reasoning):
                // The reasoning level is part of the route, so the location string names it.
                // Section 8 of the source of truth permits public target names and reason codes
                // in telemetry and forbids reasoning *content*; a level is the former.
                actualExecutionLocation =
                    reasoning == .none
                    ? "☁️ Private Cloud Compute (Server)"
                    : "☁️ Private Cloud Compute (Server, \(reasoning.rawValue) reasoning)"
            case .automatic:
                actualExecutionLocation = "Unknown"
            }

            let options = Self.generationOptions(for: config)

            let responseStream: LanguageModelSession.ResponseStream<String>
            #if compiler(>=6.4)
                // The mapping lives on the route (see `AppleFoundationModelRoute.reasoningLevel`)
                // so that this site and the structured and continuation sites cannot drift. The
                // old inline switch here carried an unreachable `case .none` behind a guard that
                // had already excluded it.
                if #available(iOS 27.0, macOS 27.0, *),
                    let contextOptions = actualRoute.contextOptions()
                {
                    responseStream = session.streamResponse(
                        to: fullPrompt,
                        options: options,
                        contextOptions: contextOptions
                    )
                } else {
                    responseStream = session.streamResponse(to: fullPrompt, options: options)
                }
            #else
                responseStream = session.streamResponse(to: fullPrompt, options: options)
            #endif

            var snapshotCount = 0
            var guardrailViolation = false
            var unsupportedLanguage = false

            // Report Neural Engine activity - LLM inference starting.
            //
            // The explicit `sustain(false)` calls below still switch the indicator off
            // as soon as streaming ends, which matters because this function can go on
            // to run a continuation pass. The `defer` is a backstop for the paths they
            // miss: the `catch` on this `do` only matches
            // `LanguageModelSession.GenerationError`, so a cancellation thrown out of
            // `for try await` — exactly what the composer's Stop button produces —
            // reached neither, and left the HUD's Neural Engine indicator lit for the
            // rest of the session. `sustain` is idempotent, so the double call is safe.
            // A Private Cloud Compute answer is written on Apple's servers, so it lights no chip on this device; it lit
            // the Neural Engine until 5.7. On the device, Apple's 2024 research article names its neural engines for
            // the model's key-value cache (machinelearning.apple.com/research/introducing-apple-foundation-models).
            if case .privateCloudCompute = actualRoute {
            } else {
                HardwareTelemetryReporter.reportLLMInference(active: true)
            }
            defer { HardwareTelemetryReporter.sustain(.llmInference, active: false) }

            var lastTokenTimestamp = Date()

            // Apple pauses the on-device model for an app in the background ("rate limited"), and an answer that was
            // streaming stopped there and was kept half-written, with nothing to say so (the owner's iPhone,
            // 2026-11-17 18:08: he left the app to take a screenshot). A rate limit after part of the answer has
            // streamed now waits for the app to be back on screen and continues the same answer from where it stopped
            // (`resumeAfterPause`); only if that fails does the error go on, with the partial answer, as before.
            do {
                do {
                    for try await snapshot in responseStream {
                        snapshotCount += 1

                        if firstTokenTime == nil {
                            firstTokenTime = Date().timeIntervalSince(startTime)

                            if let ttft = firstTokenTime {
                                Log.info(
                                    "[FM] First token in \(String(format: "%.2f", ttft))s (\(actualExecutionLocation))",
                                    category: .llm)
                            }
                        }

                        // Detect phase from transcript
                        if let lastEntry = session.transcript.last {
                            switch lastEntry {
                            case .response:
                                // Update response text from snapshot
                                let previousLength = responseText.count
                                responseText = snapshot.content
                                let newChars = responseText.count - previousLength

                                if newChars > 0 {
                                    let chunk = String(responseText.suffix(newChars))
                                    LLMStreamingContext.emit(text: chunk, isFinal: false)
                                    let textTime = Date().timeIntervalSince(startTime)
                                    if firstTextTime == nil { firstTextTime = textTime }
                                    lastTextTime = textTime
                                }

                            default:
                                // For other entry types, we don't stream to the chat bubble yet
                                break
                            }
                        }

                        // Update token metrics (approximate based on total generated so far)
                        let currentTokenEstimate = max(1, Int(ceil(Double(snapshot.content.count) / 1.4)))
                        let newTokens = currentTokenEstimate - tokenCount
                        if newTokens > 0 {
                            tokenCount = currentTokenEstimate

                            // Drive the Silicon HUD from real generation. The token reporter
                            // had no call sites anywhere, so `totalLLMTokensGenerated` and
                            // `lastLLMTokenLatencyMs` were permanently zero and the Neural
                            // Engine bar never moved while an answer was being written.
                            //
                            // Reported once per snapshot with a count, never once per token:
                            // the reporter is `nonisolated static` and hops to the main actor
                            // through its own `Task(priority: .high)`, so a per-token call
                            // would enqueue one high-priority main-actor task per token, each
                            // running a `withAnimation`.
                            let now = Date()
                            let perTokenMs = now.timeIntervalSince(lastTokenTimestamp) * 1000 / Double(newTokens)
                            lastTokenTimestamp = now
                            // Not for a Private Cloud Compute answer, as above: these figures are this device's.
                            if case .privateCloudCompute = actualRoute {
                            } else {
                                HardwareTelemetryReporter.reportLLMTokens(
                                    count: newTokens, tokenLatencyMs: perTokenMs)
                            }
                        }
                    }
                } catch let error as LanguageModelSession.GenerationError {
                    // Stop Neural Engine activity on error
                    HardwareTelemetryReporter.sustain(.llmInference, active: false)

                    // Capture the SDK error in full BEFORE mapping. The mapper
                    // converts it into one of our own LLMError cases, so the
                    // original case and its associated Context — which is where
                    // Apple puts the actual reason, and often the offending
                    // content — is unrecoverable after this point. Logging only
                    // `localizedDescription` downstream is why a decodingFailure
                    // reads as the bare string "Failed to parse generated content".
                    Log.error(
                        "[FM] GenerationError before mapping:\n"
                            + "     case: \(String(describing: error))\n"
                            + "     desc: \(error.localizedDescription)\n"
                            + "     estimatedTokens: \(estimatedTokens) maxTokens: \(config.maxTokens) route: \(actualRoute)",
                        category: .llm
                    )

                    let mapped = FoundationModelErrorMapper.mapError(
                        error, isStructured: false, estimatedTokens: estimatedTokens)
                    switch mapped {
                    case .throwError(let mappedError):
                        throw mappedError
                    case .setFlags(let violation, let unsupported):
                        guardrailViolation = violation
                        unsupportedLanguage = unsupported
                    }
                } catch {
                    // Anything that is NOT a LanguageModelSession.GenerationError reached this point
                    // with nothing but its localizedDescription intact, and the pre-mapping log above
                    // never ran. That is why "Failed to parse generated content" has been undiagnosable:
                    // the one line designed to reveal Apple's actual reason sits behind a typed catch
                    // that the error does not match. The comment earlier in this function already
                    // records the same class of miss for cancellation thrown out of `for try await`.
                    //
                    // Device evidence 2026-08-14: a plain 64 token prose request (title routing, no
                    // schema, `context: nil`) failed with `ParsingError` / "Failed to parse generated
                    // content", which is the same error the final synthesis fails with. That ruled out
                    // both hypotheses acted on earlier the same day, rate limiting and guided generation
                    // against a @Generable schema, and left nothing behind to replace them.
                    //
                    // Diagnostics only. The error is rethrown unchanged.
                    // Log what the stream actually produced before it failed.
                    //
                    // An Instruments capture on 2026-08-14 shows these requests are not empty at the
                    // framework level: Apple records `Error Count: 0`, a non-zero `generatedTokenCount`
                    // of 21 to 49, and `deltasCount: 2`, while the final `Response` in
                    // `ModelInferenceTable` is the empty string. So tokens are emitted and then resolve
                    // to nothing. `responseText` accumulates `snapshot.content` from the stream and is
                    // still in scope here, which means the app has been holding those tokens the whole
                    // time and throwing them away unread. Whatever they are is the remaining unknown in
                    // this failure, and printing them costs nothing.
                    // iOS 27 replaced `GenerationError` with four separate types, and none of them
                    // match the typed catch above. A device capture on 2026-08-16 was 17 of 17
                    // `GeneratedContent.ParsingError`, every one falling to this handler with only its
                    // `localizedDescription` intact. `mapModernError` returns nil for anything that is
                    // not one of the new types, so the original behaviour below is unchanged.
                    if let mapped = FoundationModelErrorMapper.mapModernError(
                        error,
                        isStructured: false,
                        estimatedTokens: estimatedTokens
                    ) {
                        HardwareTelemetryReporter.sustain(.llmInference, active: false)
                        switch mapped {
                        case .throwError(let mappedError):
                            throw mappedError
                        case .setFlags(let violation, let unsupported):
                            guardrailViolation = violation
                            unsupportedLanguage = unsupported
                        }
                    } else {

                        let partial = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
                        Log.error(
                            "[FM] Non-GenerationError escaped generation:\n"
                                + "     type: \(type(of: error))\n"
                                + "     case: \(String(describing: error))\n"
                                + "     desc: \(error.localizedDescription)\n"
                                + "     estimatedTokens: \(estimatedTokens) maxTokens: \(config.maxTokens)\n"
                                + "     partialTextChars: \(partial.count)\n"
                                + "     partialText: \(partial.isEmpty ? "<nothing streamed>" : String(partial.prefix(400)))",
                            category: .llm
                        )
                        throw error
                    }
                }
            } catch LLMError.rateLimited(let message)
                where !responseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                HardwareTelemetryReporter.sustain(.llmInference, active: false)
                guard
                    let resumed = await resumeAfterPause(
                        session: session, originalPrompt: fullPrompt, partial: responseText, options: options,
                        route: actualRoute)
                else {
                    throw LLMError.rateLimited(message)
                }
                responseText = Self.joiningContinuation(responseText, resumed)
                // The wait for the app to come back is inside any window from here, so this answer has no writing
                // speed to report (5.8).
                resumedAfterPause = true
            }

            // Stop Neural Engine activity indicator
            HardwareTelemetryReporter.sustain(.llmInference, active: false)

            // Handle generation errors with user-friendly messages
            if guardrailViolation {
                throw LLMError.generationFailed(ModelErrorClassifier.guardrailMessage)
            }

            if unsupportedLanguage {
                // Accents and addresses are folded only for a text Apple's detector refused (2026-12-24). A folded text
                // folds to itself, so this resends once.
                let foldedPrompt = sanitizeForLanguageDetection(prompt)
                let foldedContext = context.map { sanitizeForLanguageDetection($0) }
                if responseText.isEmpty, foldedPrompt != prompt || foldedContext != context {
                    Log.warning("[FM] Prompt refused for its language, resending without accents", category: .llm)
                    return try await generate(prompt: foldedPrompt, context: foldedContext, config: config)
                }
                // The list is this device's model's, so a refusal in the cloud names no language.
                var supported = supportedLanguages
                if case .privateCloudCompute = actualRoute { supported = [] }
                throw LLMError.generationFailed(
                    Self.languageRefusalMessage(for: [prompt, context ?? ""], supported: supported))
            }

            Log.debug("[FM] Stream complete: \(snapshotCount) snapshots, \(responseText.count) chars", category: .llm)

            let totalTime = Date().timeIntervalSince(startTime)
            var finalTokenCount = responseText.split(separator: " ").count
            // The text the writing window covers, before any continuation pass adds to it.
            let streamedAnswerText = responseText

            Log.info(
                "[FM] Generation complete: \(finalTokenCount) words in \(String(format: "%.2f", totalTime))s (\(actualExecutionLocation))",
                category: .llm)

            // Using executionBasedModelName resolved at the start of generation

            TelemetryCenter.emit(
                .generation,
                title: "Apple FM: Generation complete",
                metadata: [
                    "ttft": firstTokenTime != nil ? String(format: "%.2f", firstTokenTime!) : "n/a",
                    "totalTime": String(format: "%.2f", totalTime),
                    "exec": executionBasedModelName,
                    "tokens": "\(finalTokenCount)",
                ],
                duration: totalTime
            )

            // Response continuation
            let needsContinuation = !config.skipContinuation && responseNeedsContinuation(responseText)
            if needsContinuation {
                Log.info("[FM] Response appears incomplete - attempting continuation", category: .llm)
                let continuedText = try await continueGeneration(
                    session: session,
                    currentResponse: responseText,
                    options: options,
                    route: actualRoute,
                    config: config
                )
                if !continuedText.isEmpty {
                    responseText = Self.joiningContinuation(responseText, continuedText)
                    Log.info("[FM] Continuation added \(continuedText.count) chars", category: .llm)
                }
            }

            responseText = Self.cleanedAnswer(responseText)

            LLMStreamingContext.emit(text: "", isFinal: true)
            finalTokenCount = responseText.split(separator: " ").count

            let toolCalls = await ToolCallCounter.shared.takeAndReset()
            let actualTarget: ModelExecutionTarget
            if case .privateCloudCompute = actualRoute {
                actualTarget = .privateCloudCompute
            } else {
                actualTarget = .onDevice
            }
            // Where an answer was written, against where it was planned (5.8): what the rows about Private Cloud
            // Compute close on.
            VerificationJournal.record(
                "model.generate", .ok, durationMs: Date().timeIntervalSince(startTime) * 1000,
                ["actual": "\(actualTarget)", "intended": config.modelExecutionPlan.map { "\($0.intendedTarget)" } ?? "noPlan",
                    "toolCalls": "\(toolCalls)", "words": "\(finalTokenCount)"])
            let executionReceipt = config.modelExecutionPlan.map { plan in
                ModelExecutionReceipt(
                    planID: plan.id,
                    policyVersion: plan.policyVersion,
                    intendedTarget: plan.intendedTarget,
                    attempts: [
                        ModelExecutionAttempt(
                            target: actualTarget,
                            startedAt: startTime,
                            result: .succeeded
                        )
                    ],
                    actualTarget: actualTarget,
                    completedTarget: actualTarget,
                    fallbackReason: plan.intendedTarget == actualTarget
                        ? nil
                        : (plan.plannerFallbackReason ?? plan.fallback.reason),
                    pccQuotaAtPlanning: plan.pccQuotaAtPlanning
                )
            }
            RouteLog.completed(actualTarget: actualTarget, receipt: executionReceipt)
            let usage = readUsage(from: session)
            AnswerUsageTally.current?.add(usage)
            if let usage {
                // Logged next to the route because the two answer different questions: the route
                // is what the app asked for, reasoning tokens are what the model actually spent.
                // A PCC route with zero reasoning tokens on a Deep Think query is the signal that
                // something fell back without saying so.
                Log.info(
                    "[FM] usage \(usage.summary) route=\(actualRoute) path=streaming",
                    category: .llm
                )
                // With the quality mode, which the log line lacks (5.8): a Deep Think call told from a Standard one.
                // And the call's two phases (2026-11-12): `firstTokenMs` is the time to the stream's first snapshot,
                // which holds reading the prompt (prefill); `writingMs` is the rest, and
                // `outputPerSecond` is output tokens over it. Apple's API reports no phase times, so this is the split
                // the stream allows; the Instruments Foundation Models template splits a call exactly. The times run to
                // here, so a continuation pass is inside them; `continued` says so, and its writing rate is left out
                // (the continuation reads a prompt of its own inside `writingMs`).
                let callTime = Date().timeIntervalSince(startTime)
                VerificationJournal.record(
                    "model.usage", .ok, durationMs: callTime * 1000,
                    ["actual": "\(actualTarget)", "mode": "\(config.qualityMode.canonical)", "path": "streaming",
                        "reasoning": "\(usage.reasoningTokens)", "output": "\(usage.outputTokens)",
                        "input": "\(usage.inputTokens)", "cachedInput": "\(usage.cachedInputTokens)"]
                        .merging(
                            Self.phaseFields(
                                firstToken: firstTokenTime, total: callTime,
                                outputTokens: needsContinuation ? 0 : usage.outputTokens)
                        ) { $1 }
                        .merging(["continued": "\(needsContinuation)"]) { $1 })
            }
            // How fast the answer's text was written (5.8): its tokens from its first visible text to its last.
            // Apple's count when it covers only that text (no tool calls, continuation or resumed tail).
            let onDeviceRoute: Bool = {
                if case .privateCloudCompute = actualRoute { return false }
                return true
            }()
            let writtenTokens = AnswerWritingSpeed.writtenTokens(
                usage: usage, usageCoversText: !needsContinuation && toolCalls == 0, text: streamedAnswerText,
                onDevice: onDeviceRoute)
            let writingSpeed: LLMResponse.WritingSpeed =
                resumedAfterPause
                ? .measured(nil)
                : .measured(
                    AnswerWritingSpeed.tokensPerSecond(
                        writtenTokens: writtenTokens, firstTextAt: firstTextTime, lastTextAt: lastTextTime))
            return LLMResponse(
                text: responseText,
                tokensGenerated: finalTokenCount,
                timeToFirstToken: firstTokenTime,
                totalTime: totalTime,
                modelName: executionBasedModelName,
                toolCallsMade: toolCalls,
                executionReceipt: executionReceipt,
                usage: usage,
                writingSpeed: writingSpeed
            )
        }

        @MainActor
        func generateStructuredRAGAnswer(
            prompt: String,
            context: String,
            config: InferenceConfig,
            sourceCount: Int,
            mode: StructuredRAGMode = .direct
        ) async throws -> LLMResponse {
            session = nil
            if let newPrompt = config.systemPrompt, newPrompt != currentSystemPrompt {
                currentSystemPrompt = nil
            }

            var structuredConfig = config
            structuredConfig.disableTools = true

            // On-device ratio unconditionally, for the reason documented at the
            // streaming call site above: this number is compared against the
            // on-device context limit, so it must be in on-device tokens.
            let estimatedTokens = FoundationModelTokenBudget.estimateTokens(
                for: prompt + context, isAppleFMOnDevice: true)
            let queryType: FoundationModelRoutePolicy.QueryType
            switch config.qualityMode.canonical {
            case .standard: queryType = .standard
            case .deepThink: queryType = .deepThink
            case .maximum: queryType = .maximum
            default: queryType = .standard
            }
            let targetRoute = FoundationModelRoutePolicy.determineRoute(
                queryType: queryType,
                estimatedContextTokens: estimatedTokens,
                config: config
            )

            // Same reentrancy fix as the streaming path above.
            let (actualRoute, session) = try ensureSession(
                route: targetRoute, systemPrompt: structuredConfig.systemPrompt, disableTools: true)

            // Same unified-log line as the streaming path; see RouteLog.swift.
            RouteLog.started(route: actualRoute, plan: config.modelExecutionPlan)

            let executionBasedModelName: String
            switch actualRoute {
            case .onDevice:
                executionBasedModelName = "Apple Intelligence (On-Device)"
            case .onDeviceAdvanced:
                executionBasedModelName = "Apple Intelligence (On-Device)"
            case .privateCloudCompute:
                executionBasedModelName = "Apple Intelligence (PCC)"
            case .automatic:
                executionBasedModelName = modelName
            }

            // Post notification for route resolution in real-time
            NotificationCenter.default.post(
                name: NSNotification.Name("ActiveModelRouteResolved"),
                object: nil,
                userInfo: [
                    "modelName": executionBasedModelName,
                    "executionPath": {
                        if case .privateCloudCompute = actualRoute { return "privateCloudCompute" }
                        return "onDevice"
                    }(),
                    "planID": config.modelExecutionPlan?.id.uuidString ?? "direct",
                    "intendedPath": config.modelExecutionPlan?.intendedTarget.rawValue ?? "direct",
                ]
            )

            let generationStartedAt = Date()
            let response = try await FoundationModelStructuredGenerator.generateStructuredRAGAnswer(
                session: session,
                modelName: executionBasedModelName,
                prompt: prompt,
                context: context,
                config: config,
                sourceCount: sourceCount,
                route: actualRoute,
                mode: mode
            )
            let actualTarget: ModelExecutionTarget
            if case .privateCloudCompute = actualRoute {
                actualTarget = .privateCloudCompute
            } else {
                actualTarget = .onDevice
            }
            let executionReceipt = config.modelExecutionPlan.map { plan in
                ModelExecutionReceipt(
                    planID: plan.id,
                    policyVersion: plan.policyVersion,
                    intendedTarget: plan.intendedTarget,
                    attempts: [
                        ModelExecutionAttempt(
                            target: actualTarget,
                            startedAt: generationStartedAt,
                            result: .succeeded
                        )
                    ],
                    actualTarget: actualTarget,
                    completedTarget: actualTarget,
                    fallbackReason: plan.intendedTarget == actualTarget
                        ? nil
                        : (plan.plannerFallbackReason ?? plan.fallback.reason),
                    pccQuotaAtPlanning: plan.pccQuotaAtPlanning
                )
            }
            RouteLog.completed(actualTarget: actualTarget, receipt: executionReceipt)
            let usage = readUsage(from: session)
            AnswerUsageTally.current?.add(usage)
            if let usage {
                Log.info(
                    "[FM] usage \(usage.summary) route=\(actualRoute) path=structured",
                    category: .llm
                )
                // A structured answer arrives whole, so only its total is known (2026-11-12).
                VerificationJournal.record(
                    "model.usage", .ok, durationMs: Date().timeIntervalSince(generationStartedAt) * 1000,
                    ["actual": "\(actualTarget)", "mode": "\(config.qualityMode.canonical)", "path": "structured",
                        "reasoning": "\(usage.reasoningTokens)", "output": "\(usage.outputTokens)",
                        "input": "\(usage.inputTokens)", "cachedInput": "\(usage.cachedInputTokens)",
                        "totalMs": "\(Int(Date().timeIntervalSince(generationStartedAt) * 1000))"])
            }
            return LLMResponse(
                text: response.text,
                tokensGenerated: response.tokensGenerated,
                timeToFirstToken: response.timeToFirstToken,
                totalTime: response.totalTime,
                modelName: response.modelName,
                toolCallsMade: response.toolCallsMade,
                structuredRAGGeneration: response.structuredRAGGeneration,
                executionReceipt: executionReceipt,
                usage: usage,
                writingSpeed: response.writingSpeed
            )
        }
        /// Detects if a response was cut off mid-sentence or mid-thought
        /// The answer with its continuation after it (5.8, 2026-11-19). The two were concatenated, so a continuation that
        /// opened a new sentence ran into the last word: on the owner's iPhone an answer ending on the list item
        /// "- 1 personal item" was continued with "The document lists the same allowance for each traveler." and showed
        /// "1 personal itemThe document lists". A continuation that starts a new sentence (a capital letter or a digit
        /// right after a letter, digit or closing mark) gets a space, or a paragraph break after a list item; one that
        /// carries on a word (a lowercase letter) or starts with punctuation or white space is joined as it was.
        nonisolated static func joiningContinuation(_ text: String, _ continuation: String) -> String {
            guard let last = text.last, let first = continuation.first else { return text + continuation }
            guard !last.isWhitespace, !first.isWhitespace else { return text + continuation }
            let afterSentenceEnd = ".!?:;)]\"'*".contains(last)
            // A digit or a capital right after a digit or a capital can be one number or one acronym split in two
            // ("$1,6" and "75", "PC" and "C"), and a number must never gain a space; those are joined as they were.
            let startsSentence =
                (first.isUppercase && !(last.isUppercase || last.isNumber))
                || (first.isNumber && afterSentenceEnd)
                || first == "*" || first == "-" || first == "•"
            guard startsSentence, last.isLetter || last.isNumber || afterSentenceEnd else { return text + continuation }
            let lastLine = text.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? text
            let trimmedLine = lastLine.trimmingCharacters(in: .whitespaces)
            let endsOnListItem =
                ["- ", "* ", "• "].contains(where: { trimmedLine.hasPrefix($0) })
                || trimmedLine.range(of: #"^\d+[.)] "#, options: .regularExpression) != nil
            let startsListItem = first == "-" || first == "•" || (first == "*" && continuation.dropFirst().first == " ")
            if startsListItem { return text + "\n" + continuation }
            if endsOnListItem { return text + "\n\n" + continuation }
            return text + " " + continuation
        }

        private func responseNeedsContinuation(_ text: String) -> Bool {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }

            let terminalPunctuation: Set<Character> = [".", "!", "?", ":", ";", "\"", "'", ")", "]", "}"]
            guard let lastChar = trimmed.last else { return false }
            let lastLine =
                trimmed.components(separatedBy: .newlines).last?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? trimmed
            let listPrefixes = ["- ", "* ", "• "]
            let incompleteMarkers: Set<String> = ["and", "or", "but", "the", "a", "an", "to", "of"]
            let lastWord = String(trimmed.split(separator: " ").last ?? "").lowercased()
            let looksStandaloneValue = wordCountLooksLikeStandaloneValue(trimmed)

            // Very short value answers are usually complete even without a final period.
            // For other short answers, still allow continuation when they clearly end mid-thought.
            let wordCount = trimmed.split(separator: " ").count
            if wordCount < 15 {
                if looksStandaloneValue {
                    return false
                }

                if !terminalPunctuation.contains(lastChar) {
                    return true
                }

                if listPrefixes.contains(where: { lastLine.hasPrefix($0) }) && !terminalPunctuation.contains(lastChar) {
                    return true
                }

                if incompleteMarkers.contains(lastWord) {
                    return true
                }

                return false
            }

            // If response contains repetition already, do NOT continue — it'll only get worse
            if containsRepetition(trimmed) { return false }

            // Check for obvious truncation indicators
            // Response ends mid-sentence (no terminal punctuation)
            if !terminalPunctuation.contains(lastChar) {
                // But not if it's a code block or explicit newline termination
                if !trimmed.hasSuffix("```") && !trimmed.hasSuffix("\n") {
                    return true
                }
            }

            // Incomplete bullet/list lines are strong evidence of truncation even in long answers.
            if listPrefixes.contains(where: { lastLine.hasPrefix($0) }) && !terminalPunctuation.contains(lastChar) {
                return true
            }

            // Response ends with incomplete conjunction/article (genuine mid-sentence cutoff)
            if incompleteMarkers.contains(lastWord) {
                return true
            }

            // Once the answer is already very long and doesn't show cutoff markers,
            // continuation tends to introduce repetition instead of completing content.
            if wordCount > 300 {
                return false
            }

            return false
        }

        private func wordCountLooksLikeStandaloneValue(_ text: String) -> Bool {
            text.range(
                of:
                    #"^\s*(?:[A-Z]{2,}|\d+(?:[.,]\d+)?(?:\s*[A-Za-z%/.-]+){0,3}|[A-Za-z]+\s*:\s*\d+(?:[.,]\d+)?(?:\s*[A-Za-z%/.-]+){0,3})(?:\s*\[[^\]]+\])?\s*$"#,
                options: [.regularExpression, .caseInsensitive]
            ) != nil
        }

        /// Detects if text contains significant repetition (same phrase appearing multiple times)
        private func containsRepetition(_ text: String) -> Bool {
            let sentences = text.components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { $0.count > 20 }

            guard sentences.count >= 3 else { return false }

            // Check if any sentence appears more than twice
            var seen: [String: Int] = [:]
            for sentence in sentences {
                // Normalize whitespace for comparison
                let normalized = sentence.split(separator: " ").joined(separator: " ")
                seen[normalized, default: 0] += 1
                if seen[normalized, default: 0] >= 3 {
                    return true
                }
            }

            // Check for high substring overlap: take 40-char windows and look for repeats
            let flat = text.lowercased()
            if flat.count > 200 {
                let windowSize = 40
                var windows: [String: Int] = [:]
                let chars = Array(flat)
                let stride = 20
                for i in Swift.stride(from: 0, to: max(0, chars.count - windowSize), by: stride) {
                    let window = String(chars[i..<min(i + windowSize, chars.count)])
                    windows[window, default: 0] += 1
                }
                let repeatedWindows = windows.values.filter { $0 >= 3 }.count
                let totalWindows = max(1, windows.count)
                if Double(repeatedWindows) / Double(totalWindows) > 0.3 {
                    return true
                }
            }

            return false
        }

        /// Continues generation from where it left off using the session's context
        ///
        /// `route` is threaded in so the continuation asks for the same reasoning level as the
        /// answer it is continuing. Without it, a Deep Think answer that ran out of tokens
        /// finished at Apple's default effort, and the seam was invisible in the output.
        private func continueGeneration(
            session: LanguageModelSession,
            currentResponse: String,
            options: GenerationOptions,
            route: AppleFoundationModelRoute,
            config _: InferenceConfig
        ) async throws -> String {
            // Use a simple continuation prompt
            let continuationPrompt =
                "Continue exactly from the last incomplete sentence or bullet. Do not restart the answer or repeat earlier content."

            var continuedText = ""
            // The window is the limit, not a character count (5.8). Each continuation was capped at 1,600 more
            // characters, one fixed size on every window, device and route, and the cap broke the stream wherever it
            // fell. No archived trace shows it binding: the owner's iPhone continuations ran 20 to 602 characters, and
            // two answers were still incomplete after both continuations (2026-11-13 14:03, 2026-11-16 15:19)
            // [evidence_level: measured, confidence: high, evidence_source: phone pipeline_trace.log pulled
            // 2026-11-17 15:43]. Each continuation now gets the room left in this session's
            // window, counted by Apple's tokenizer, as its `maximumResponseTokens`, so the model ends where the window
            // ends instead of where the app stopped reading. Repetition and the turn count still guard against loops.
            let maxContinuations = 3
            var continuationCount = 0

            while continuationCount < maxContinuations {
                continuationCount += 1

                let roomLeft = await Self.continuationTokenRoom(session: session, route: route)
                guard roomLeft >= Self.minimumContinuationTokens else {
                    Log.info(
                        "[FM] Continuation stopped: \(roomLeft) tokens left in the window", category: .llm)
                    break
                }
                var continuationOptions = options
                continuationOptions.maximumResponseTokens = roomLeft
                Log.info("[FM] Continuation \(continuationCount): up to \(roomLeft) tokens", category: .llm)

                var chunkText = ""
                do {
                    let stream: LanguageModelSession.ResponseStream<String>
                    #if compiler(>=6.4)
                        if #available(iOS 27.0, macOS 27.0, *),
                            let contextOptions = route.contextOptions()
                        {
                            stream = session.streamResponse(
                                to: continuationPrompt,
                                options: continuationOptions,
                                contextOptions: contextOptions
                            )
                        } else {
                            stream = session.streamResponse(to: continuationPrompt, options: continuationOptions)
                        }
                    #else
                        stream = session.streamResponse(to: continuationPrompt, options: continuationOptions)
                    #endif

                    for try await snapshot in stream {
                        let newContent = snapshot.content
                        if newContent.count > chunkText.count {
                            let delta = String(newContent.dropFirst(chunkText.count))
                            LLMStreamingContext.emit(text: delta, isFinal: false)
                        }
                        chunkText = newContent
                    }

                    if chunkText.isEmpty {
                        break  // No more content
                    }

                    // CRITICAL: Check if continuation is just repeating the original response
                    let combinedSoFar = currentResponse + continuedText
                    if isRepetitiveContent(newText: chunkText, existingText: combinedSoFar) {
                        Log.warning("[FM] Continuation detected as repetitive - stopping", category: .llm)
                        break
                    }

                    continuedText = Self.joiningContinuation(continuedText, chunkText)

                    // Check if this continuation is complete
                    if !responseNeedsContinuation(continuedText) {
                        break
                    }

                    Log.debug(
                        "[FM] Continuation \(continuationCount) added \(chunkText.count) chars, still incomplete",
                        category: .llm)

                } catch {
                    // Keep what streamed before the error (a full window, a rate limit): it was already shown, and
                    // dropping it left the answer shorter than what the person had just read.
                    let combinedSoFar = currentResponse + continuedText
                    if !chunkText.isEmpty, !isRepetitiveContent(newText: chunkText, existingText: combinedSoFar) {
                        continuedText = Self.joiningContinuation(continuedText, chunkText)
                    }
                    Log.warning("[FM] Continuation failed: \(error)", category: .llm)
                    break
                }
            }

            return continuedText
        }

        /// Continues an answer Apple's model stopped part way with a rate limit (5.8). Apple documents `rateLimited` as
        /// too many requests or system load, recovered "by spacing your requests or reducing system load"
        /// (`LanguageModelError.rateLimited(_:)`, fetched 2026-11-17); on the owner's iPhone it came 23 seconds after the
        /// app left the screen. So: wait until the app is in front again (iOS; up to ten minutes), then ask the same
        /// session to continue. The failed turn was reverted (the session's default transcript policy, measured
        /// 2026-10-09), so the prompt carries the original question and context plus the answer so far. Up to three
        /// tries, 3, 10 and 30 seconds apart. Returns the added text, streamed to the bubble as it comes, or nil.
        private func resumeAfterPause(
            session: LanguageModelSession, originalPrompt: String, partial: String, options: GenerationOptions,
            route: AppleFoundationModelRoute
        ) async -> String? {
            let waits: [UInt64] = [3, 10, 30]
            for (attempt, seconds) in waits.enumerated() {
                #if canImport(UIKit) && !os(watchOS)
                    var waited = 0
                    while await MainActor.run(body: { UIApplication.shared.applicationState != .active }), waited < 600 {
                        if Task.isCancelled { return nil }
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        waited += 1
                    }
                #endif
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                if Task.isCancelled { return nil }
                Log.info("[FM] Paused answer: resuming, try \(attempt + 1) of \(waits.count)", category: .llm)
                let prompt =
                    originalPrompt
                    + "\n\nYOUR ANSWER SO FAR (it was interrupted):\n" + partial
                    + "\n\nContinue the answer exactly where it stops, mid-sentence if it stops mid-sentence. "
                    + "Do not repeat any of it and do not start over."
                var resumeOptions = options
                let room = await Self.continuationTokenRoom(session: session, route: route)
                if room >= Self.minimumContinuationTokens { resumeOptions.maximumResponseTokens = room }
                var added = ""
                do {
                    let stream: LanguageModelSession.ResponseStream<String>
                    #if compiler(>=6.4)
                        if #available(iOS 27.0, macOS 27.0, *), let contextOptions = route.contextOptions() {
                            stream = session.streamResponse(
                                to: prompt, options: resumeOptions, contextOptions: contextOptions)
                        } else {
                            stream = session.streamResponse(to: prompt, options: resumeOptions)
                        }
                    #else
                        stream = session.streamResponse(to: prompt, options: resumeOptions)
                    #endif
                    for try await snapshot in stream {
                        let content = snapshot.content
                        if content.count > added.count {
                            LLMStreamingContext.emit(text: String(content.dropFirst(added.count)), isFinal: false)
                        }
                        added = content
                    }
                } catch {
                    Log.warning("[FM] Paused answer: try \(attempt + 1) failed: \(error)", category: .llm)
                    if !added.isEmpty, !isRepetitiveContent(newText: added, existingText: partial) {
                        return Self.joinedContinuation(added, after: partial)
                    }
                    continue
                }
                if added.isEmpty || isRepetitiveContent(newText: added, existingText: partial) {
                    Log.warning("[FM] Paused answer: the model restarted instead of continuing", category: .llm)
                    return nil
                }
                Log.info("[FM] Paused answer: resumed with \(added.count) chars", category: .llm)
                return Self.joinedContinuation(added, after: partial)
            }
            return nil
        }

        /// A space between the two parts when neither side brings one.
        private static func joinedContinuation(_ added: String, after partial: String) -> String {
            guard let last = partial.last, let first = added.first else { return added }
            return last.isWhitespace || first.isWhitespace || first.isPunctuation ? added : " " + added
        }

        /// Below this, a continuation has no room to finish a sentence, so it is not attempted.
        private static let minimumContinuationTokens = 96

        /// Tokens left in this session's window for one more continuation: the route's window less the transcript so
        /// far (Apple's tokenizer, `SystemLanguageModel.tokenCount(for:)`, iOS and macOS 26.4) less room for the
        /// continuation prompt. The on-device window is the one this device reports (8,192 on an M3 Pro Mac and on an
        /// iPhone 16 Pro Max on iOS 27.2.1, measured 2026-11-17); Private Cloud Compute's is 32,768. Where the count is
        /// unavailable, a quarter of the window, which is still larger than the 1,600 characters this replaced.
        private static func continuationTokenRoom(
            session: LanguageModelSession, route: AppleFoundationModelRoute
        ) async -> Int {
            let isPCC: Bool
            if case .privateCloudCompute = route { isPCC = true } else { isPCC = false }
            let window = FoundationModelTokenBudget.contextSize(isAppleFMOnDevice: !isPCC)
            let promptReserve = 64
            if #available(iOS 26.4, macOS 26.4, *) {
                if let used = try? await SystemLanguageModel.default.tokenCount(for: session.transcript) {
                    return max(0, window - used - promptReserve)
                }
            }
            return window / 4
        }

        /// Checks if new text is substantially repeating content from existing text
        private func isRepetitiveContent(newText: String, existingText: String) -> Bool {
            let newLower = newText.lowercased()
            let existingLower = existingText.lowercased()

            // Quick check: if >50% of the new text's 30-char windows exist in the original, it's repetitive
            let windowSize = 30
            let newChars = Array(newLower)
            guard newChars.count >= windowSize else { return false }

            var matchCount = 0
            var totalWindows = 0
            let stride = 15

            for i in Swift.stride(from: 0, to: max(0, newChars.count - windowSize), by: stride) {
                let window = String(newChars[i..<min(i + windowSize, newChars.count)])
                totalWindows += 1
                if existingLower.contains(window) {
                    matchCount += 1
                }
            }

            guard totalWindows > 0 else { return false }
            let overlapRatio = Double(matchCount) / Double(totalWindows)

            if overlapRatio > 0.5 {
                Log.debug("[FM] Repetition ratio: \(String(format: "%.1f%%", overlapRatio * 100))", category: .llm)
                return true
            }

            return false
        }

        /// The clean-up every finished answer goes through. Code blocks and tables stay as the model wrote them.
        static func cleanedAnswer(_ text: String) -> String {
            let taken = AnswerTextCleanup.takingOutBlocks(text)
            let cleaned = deduplicateResponse(convertInlineBulletsToProseFlow(taken.text))
            return stripExcessiveBolding(AnswerTextCleanup.puttingBack(taken.blocks, into: cleaned) ?? text)
        }

        /// What a person reads when the model refuses a text for its language. The refusal can be a false one, so the
        /// language is named only when it's recognized beyond doubt and the model doesn't list it.
        static func languageRefusalMessage(for texts: [String], supported: Set<Locale.Language>) -> String {
            let lead = "Apple Intelligence couldn't process this query. "
            let settings = "Settings, Model & Privacy lists the languages it answers in."
            // Norwegian goes by three codes.
            func code(of language: Locale.Language) -> String? {
                guard let code = language.languageCode?.identifier else { return nil }
                return code == "nb" || code == "nn" ? "no" : code
            }
            let known = Set(supported.compactMap { code(of: $0) })
            for text in texts where !known.isEmpty {
                let recognizer = NLLanguageRecognizer()
                recognizer.processString(text)
                guard let best = recognizer.languageHypotheses(withMaximum: 1).first,
                    best.key != .undetermined, best.value >= 0.9,
                    let found = code(of: Locale.Language(identifier: best.key.rawValue)), !known.contains(found),
                    let name = Locale.current.localizedString(forLanguageCode: found)
                else { continue }
                return lead + "\(ModelErrorClassifier.unsupportedLanguageWords) \(name). " + settings
            }
            return lead + "Try rephrasing with more context (e.g., 'Tell me about X' or 'What is X?'). " + settings
        }

        /// Removes repeated sentences/lines from LLM output.
        /// LLMs sometimes enter degenerate repetition loops where the same fact
        /// is stated 5-20 times. This strips duplicates while preserving order.
        private static func deduplicateResponse(_ text: String) -> String {
            let lines = text.components(separatedBy: CharacterSet.newlines)
            let sentencePieces = text.components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            let hasEnoughStructure = lines.count > 3 || sentencePieces.count > 6
            guard hasEnoughStructure else { return text }

            let totalNonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            let (result, dedupCount) = AnswerTextCleanup.droppingRepeatedLines(lines)

            // Safety: only reject line-dedup if it would leave fewer than 3 meaningful lines.
            // When 48/59 lines are truly identical (exact match), the 11 unique lines are the
            // correct output — falling back to the original would preserve degenerate repetition.
            let keptNonEmpty = result.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            let linePassTooAggressive = keptNonEmpty < 3 && totalNonEmpty > 5
            if linePassTooAggressive {
                Log.warning(
                    "[FM] Deduplication line-pass aggressive (\(dedupCount) of \(totalNonEmpty) lines) — using sentence-pass cleanup",
                    category: .llm)
            }

            if dedupCount > 0 {
                Log.info("[FM] Deduplication removed \(dedupCount) repeated lines from response", category: .llm)
            }

            var normalized = linePassTooAggressive ? text : result.joined(separator: "\n")
            normalized = collapseRepeatedSentenceRuns(in: normalized)
            normalized = collapseFuzzySimilarSentences(in: normalized)
            normalized = collapseRepetitiveTemplates(in: normalized)
            normalized = trimDominantRepeatedSentence(in: normalized)
            normalized = cleanMalformedListArtifacts(in: normalized)
            return normalized
        }

        /// Removes degenerate numbered-list artifacts like "2. . 3. ." left by unstable generations.
        private static func cleanMalformedListArtifacts(in text: String) -> String {
            var output = text

            // Remove standalone empty numbered lines: "2." or "2. ."
            let lines = output.components(separatedBy: .newlines)
            let filteredLines = lines.filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return true }
                if trimmed.range(of: #"^\d+\.\s*(\.)?$"#, options: .regularExpression) != nil {
                    return false
                }
                return true
            }
            output = filteredLines.joined(separator: "\n")

            // Remove inline placeholder runs: "2. . 3. . 4. ."
            output = output.replacingOccurrences(
                of: #"(?:\b\d+\.\s*\.\s*){2,}"#,
                with: "",
                options: .regularExpression
            )

            // Remove leading/trailing quote wrappers that can appear around truncated fragments
            output = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if output.hasPrefix("\"") && output.hasSuffix("\"") && output.count >= 2 {
                output.removeFirst()
                output.removeLast()
            }

            // Drop dangling UNCLOSED bold markers from truncated headings, e.g., "**Expected"
            // Only strip if the bold is unclosed (no matching **), preserving valid "**term**" at end
            let trailingBoldPattern = #"\*\*[A-Za-z][A-Za-z\s]{0,30}$"#
            if let trailingMatch = output.range(of: trailingBoldPattern, options: .regularExpression) {
                let candidate = String(output[trailingMatch])
                // Only strip if it's truly unclosed — no closing ** in the candidate
                let innerContent = candidate.dropFirst(2)  // Remove leading **
                if !innerContent.contains("**") {
                    output.replaceSubrange(trailingMatch, with: "")
                }
            }

            // Normalize excessive whitespace/newlines after cleanup
            output = output.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            // Between words only: at the start of a line it is a nested list's indentation.
            output = output.replacingOccurrences(of: #"(?<=\S)[ \t]{2,}"#, with: " ", options: .regularExpression)
            return output.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Convert inline bullet markers to flowing prose.
        /// Apple FM often puts bullet lists all on one line: "intro: * item1 * item2 * item3"
        /// This removes the * markers so the text reads as natural prose.
        /// Cleans only genuinely malformed inline bullets (e.g., "situations: * Cruise Control")
        /// while preserving legitimate markdown list formatting.
        private static func convertInlineBulletsToProseFlow(_ text: String) -> String {
            let (output, totalConverted) = AnswerTextCleanup.convertingInlineBullets(text)
            if totalConverted > 0 {
                Log.info("[FM] Converted \(totalConverted) inline bullet artifacts to prose flow", category: .llm)
            }

            return output.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Normalize markdown bolding from FM output using smart deduplication.
        /// Instead of all-or-nothing stripping, this keeps the FIRST occurrence of each
        /// unique bold phrase and removes duplicates. Caps total unique bold terms at 8.
        /// This is the universal safety net — works regardless of what the LLM produces.
        private static func stripExcessiveBolding(_ text: String) -> String {
            let boldPattern = #"\*\*([^*]+?)\*\*"#
            guard let boldRegex = try? NSRegularExpression(pattern: boldPattern) else { return text }
            let matches = boldRegex.matches(in: text, range: NSRange(text.startIndex..., in: text))

            guard !matches.isEmpty else { return text }

            let boldCount = matches.count
            let wordCount = text.split(separator: " ").count
            let boldDensity = wordCount > 0 ? Double(boldCount) * 100.0 / Double(wordCount) : 0

            // Truly catastrophic — LLM bolded everything. Nuclear strip.
            if boldCount > 25 || boldDensity > 20.0 {
                let stripped = text.replacingOccurrences(
                    of: boldPattern,
                    with: "$1",
                    options: .regularExpression
                )
                Log.info(
                    "[FM] Nuclear bold strip: \(boldCount) spans (density: \(String(format: "%.1f", boldDensity))%)",
                    category: .llm)
                return stripped
            }

            // Reasonable bolding — keep it all
            if boldCount <= 8 && boldDensity <= 12.0 {
                return text
            }

            // Smart deduplication: keep first occurrence of each unique bold phrase, strip repeats.
            // Scale cap proportionally: longer responses can have more bold terms.
            var seenPhrases: Set<String> = []
            var uniqueKept = 0
            let maxUniqueBold = min(12, max(4, wordCount / 25))

            var result = text
            // Process matches in reverse to preserve string indices
            for match in matches.reversed() {
                guard let phraseRange = Range(match.range(at: 1), in: result) else { continue }
                guard let fullRange = Range(match.range, in: result) else { continue }
                let phrase = String(result[phraseRange]).lowercased().trimmingCharacters(in: .whitespaces)

                if seenPhrases.contains(phrase) || uniqueKept >= maxUniqueBold {
                    // Duplicate or over cap — strip the bold markers, keep the text
                    result.replaceSubrange(fullRange, with: String(result[phraseRange]))
                } else {
                    // First occurrence — keep it bold
                    seenPhrases.insert(phrase)
                    uniqueKept += 1
                }
            }

            let stripped = boldCount - uniqueKept
            if stripped > 0 {
                Log.info(
                    "[FM] Bold normalization: kept \(uniqueKept) unique, stripped \(stripped) duplicates (was \(boldCount) total, density: \(String(format: "%.1f", boldDensity))%)",
                    category: .llm)
            }

            return result
        }

        /// Collapse sentences that share a 5+ word prefix template into one combined sentence.
        /// "X is A. X is B. X is C." → "X is A, B, or C."
        /// Catches owner-manual boilerplate where the same sentence frame is copied with different values.
        private static func collapseRepetitiveTemplates(in text: String) -> String {
            // Sentences keep their own text and punctuation (`AnswerSentenceSplitter`). Until 5.6
            // this split on every "." and joined with ". ", which cut "$300.00" into "$300. 00",
            // and it dropped any sentence under 15 characters from the rebuilt answer.
            let allSentences = AnswerSentenceSplitter.sentences(in: text)
            let closingPunctuation = CharacterSet(charactersIn: ".!?").union(.whitespacesAndNewlines)
            // Without closing punctuation, for comparing and merging only.
            let rawSentences = allSentences.map { $0.trimmingCharacters(in: closingPunctuation) }

            guard rawSentences.filter({ $0.count >= 15 }).count >= 4 else { return text }

            // What each sentence stands under: only sentences in one place are merged. Read by line, since the "2." of
            // "2. Lease B" is a sentence of its own here.
            let linePlaces = AnswerTextCleanup.places(of: text.components(separatedBy: "\n"))
            var line = 0
            var end = text.startIndex
            let places = allSentences.map { sentence -> String in
                guard let found = text.range(of: sentence, options: .literal, range: end..<text.endIndex) else {
                    return ""
                }
                line += text[end..<found.upperBound].filter { $0 == "\n" }.count
                end = found.upperBound
                return linePlaces.indices.contains(line) ? linePlaces[line] : ""
            }

            // Group sentences by their first 5 lowercased words
            var prefixGroups: [String: [Int]] = [:]
            for (i, sentence) in rawSentences.enumerated() where sentence.count >= 15 {
                let words = sentence.lowercased()
                    .split(separator: " ")
                    .map(String.init)
                guard words.count >= 5 else { continue }
                let key = places[i] + "\n\n" + words.prefix(5).joined(separator: " ")
                prefixGroups[key, default: []].append(i)
            }

            var mergedIndices: Set<Int> = []
            var replacements: [Int: String] = [:]

            for (_, indices) in prefixGroups where indices.count >= 3 {
                // Merging "X is A. X is B. X is C." into "X is A, B, or C" turns three statements
                // into one alternative. When the sentences carry numbers or codes that is a change
                // of meaning, so those groups are left as written.
                guard indices.allSatisfy({ AnswerSentenceSplitter.identifierTokens(in: rawSentences[$0]).isEmpty }) else {
                    continue
                }
                // Compute exact shared prefix across all sentences
                let wordArrays = indices.map { idx in
                    rawSentences[idx].split(separator: " ").map(String.init)
                }
                var prefixLen = wordArrays[0].count
                for words in wordArrays.dropFirst() {
                    var common = 0
                    for (a, b) in zip(wordArrays[0], words) {
                        if a.lowercased() == b.lowercased() { common += 1 } else { break }
                    }
                    prefixLen = min(prefixLen, common)
                }
                guard prefixLen >= 5 else { continue }

                let prefixText = wordArrays[0].prefix(prefixLen).joined(separator: " ")
                let suffixes = indices.compactMap { idx -> String? in
                    let suffix = rawSentences[idx].split(separator: " ")
                        .dropFirst(prefixLen)
                        .joined(separator: " ")
                    return suffix.isEmpty ? nil : suffix
                }

                guard suffixes.count >= 2 else { continue }

                let merged: String
                if suffixes.count == 2 {
                    merged = prefixText + " " + suffixes[0] + " or " + suffixes[1]
                } else {
                    let allButLast = suffixes.dropLast().joined(separator: ", ")
                    merged = prefixText + " " + allButLast + ", or " + (suffixes.last ?? "")
                }

                replacements[indices[0]] = merged
                for idx in indices.dropFirst() { mergedIndices.insert(idx) }
                Log.info("[FM] Collapsed \(indices.count) template-repetitive sentences into one", category: .llm)
            }

            guard !replacements.isEmpty else { return text }

            var result: [String] = []
            for (i, sentence) in allSentences.enumerated() {
                if let merged = replacements[i] {
                    result.append(merged + ".")
                } else if !mergedIndices.contains(i) {
                    // Untouched sentences go back exactly as written, punctuation included.
                    result.append(sentence)
                }
            }

            return result.joined(separator: " ")
        }

        /// Collapses contiguous repeated sentence runs (e.g., same sentence repeated 10x).
        private static func collapseRepeatedSentenceRuns(in text: String) -> String {
            // Split into lines first, preserving markdown structure
            let lines = text.components(separatedBy: "\n")
            var resultLines: [String] = []
            var proseBuffer: [String] = []

            // Markdown line patterns that should NEVER be deduped or restructured
            let markdownLinePattern = #"^\s*(#{1,6}\s|[-*•]\s|\d+[.)\]]\s|>\s|```|~~~|---+|\*\*\*+|___+)"#

            func flushProseBuffer() {
                guard !proseBuffer.isEmpty else { return }
                let proseText = proseBuffer.joined(separator: "\n")
                let deduped = deduplicateProseBlock(proseText)
                resultLines.append(deduped)
                proseBuffer.removeAll()
            }

            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    flushProseBuffer()
                    resultLines.append("")
                } else if trimmed.range(of: markdownLinePattern, options: .regularExpression) != nil
                    || AnswerTextCleanup.headingLevel(trimmed) != nil
                {
                    // Markdown structural line — preserve exactly, do not dedup
                    flushProseBuffer()
                    resultLines.append(line)
                } else {
                    proseBuffer.append(line)
                }
            }
            flushProseBuffer()

            return resultLines.joined(separator: "\n")
        }

        /// Dedup only within a prose block — never across markdown structural elements
        private static func deduplicateProseBlock(_ text: String) -> String {
            // Until 5.6 this matched `[^.!?\n]+[.!?]?` and joined every match with a space, repeats
            // or not, so every answer had "$300.00" rewritten as "$300. 00".
            let sentences = AnswerSentenceSplitter.sentences(in: text)

            var rebuilt: [String] = []
            rebuilt.reserveCapacity(sentences.count)

            var seenKeys: Set<String> = []
            for sentence in sentences {
                let key = normalizedSentenceKey(sentence)
                if !key.isEmpty, seenKeys.contains(key) {
                    continue
                }

                seenKeys.insert(key)
                rebuilt.append(sentence)
            }

            // Nothing repeated: the block goes back exactly as it was written.
            guard !rebuilt.isEmpty, rebuilt.count < sentences.count else { return text }
            return rebuilt.joined(separator: " ")
        }

        /// Remove near-duplicate sentences using Jaccard word-set similarity.
        /// Catches paraphrased sentences like "activated when the driver presses"
        /// vs "activated by pressing" that share >65% of meaningful words.
        /// Preserves markdown structural lines (headers, bullets, code fences, block quotes).
        private static func collapseFuzzySimilarSentences(in text: String) -> String {
            // Common stop words to exclude from similarity comparison
            let stopWords: Set<String> = [
                "a", "an", "the", "is", "are", "was", "were", "be", "been", "being",
                "have", "has", "had", "do", "does", "did", "will", "would", "could",
                "should", "may", "might", "can", "to", "of", "in", "for", "on", "with",
                "at", "by", "from", "as", "into", "through", "it", "its", "that", "this",
                "or", "and", "but", "if", "not", "no", "so", "than", "also", "only",
            ]

            // Split by lines first to preserve markdown structure
            let lines = text.components(separatedBy: "\n")
            let markdownLinePattern = #"^\s*(#{1,6}\s|[-*•]\s|\d+[.)\]]\s|>\s|```|~~~|---+|\*\*\*+|___+)"#
            var resultParts: [String] = []
            var proseBuffer: [String] = []

            func flushProse() {
                guard !proseBuffer.isEmpty else { return }
                // Sentences keep their own text and punctuation, and the block is rebuilt only when a
                // near-duplicate is dropped. Until 5.6 every block of three or more pieces was
                // rebuilt from a split on ".!?", which lost "m" from "10:00 p.m." and every sentence
                // under 15 characters.
                let sentences = AnswerSentenceSplitter.sentences(in: proseBuffer.joined(separator: " "))

                if sentences.count < 3 {
                    resultParts.append(proseBuffer.joined(separator: "\n"))
                    proseBuffer.removeAll()
                    return
                }

                let wordSets: [Set<String>] = sentences.map { sentence in
                    Set(
                        sentence.lowercased()
                            .components(separatedBy: CharacterSet.alphanumerics.inverted)
                            .filter { $0.count > 2 && !stopWords.contains($0) }
                    )
                }

                // Sentences that name different numbers or codes state different facts and are
                // never near-duplicates, whatever their word overlap.
                let identifiers = sentences.map { AnswerSentenceSplitter.identifierTokens(in: $0) }

                var kept: [Int] = []
                for (i, words) in wordSets.enumerated() {
                    guard words.count >= 3 else {
                        kept.append(i)
                        continue
                    }
                    var isFuzzyDup = false
                    for j in kept {
                        let keptWords = wordSets[j]
                        guard keptWords.count >= 3 else { continue }
                        guard identifiers[i] == identifiers[j] else { continue }
                        let intersection = words.intersection(keptWords).count
                        let union = words.union(keptWords).count
                        let jaccard = Double(intersection) / Double(max(1, union))
                        if jaccard > 0.65 {
                            if sentences[i].count > sentences[j].count {
                                if let idx = kept.firstIndex(of: j) {
                                    kept[idx] = i
                                }
                            }
                            isFuzzyDup = true
                            break
                        }
                    }
                    if !isFuzzyDup {
                        kept.append(i)
                    }
                }

                let fuzzyRemoved = sentences.count - kept.count
                if fuzzyRemoved > 0, !kept.isEmpty {
                    Log.info("[FM] Fuzzy dedup removed \(fuzzyRemoved) near-duplicate sentences", category: .llm)
                    resultParts.append(kept.map { sentences[$0] }.joined(separator: " "))
                } else {
                    resultParts.append(proseBuffer.joined(separator: "\n"))
                }
                proseBuffer.removeAll()
            }

            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    flushProse()
                    resultParts.append("")
                } else if trimmed.range(of: markdownLinePattern, options: .regularExpression) != nil
                    || AnswerTextCleanup.headingLevel(trimmed) != nil
                {
                    flushProse()
                    resultParts.append(line)
                } else {
                    proseBuffer.append(line)
                }
            }
            flushProse()

            return resultParts.joined(separator: "\n")
        }

        /// If one sentence dominates the response by heavy repetition, keep its first copy only. Four copies in one
        /// place are a loop, and only those are cut: a copy under another heading belongs to that heading and stays.
        private static func trimDominantRepeatedSentence(in text: String) -> String {
            let rawSentences = AnswerTextCleanup.longPieces(in: text)

            guard rawSentences.count >= 4 else { return text }

            var counts: [String: Int] = [:]
            var representative: [String: String] = [:]
            var copies: [String: [String: Int]] = [:]
            for (sentence, above) in rawSentences {
                let key = normalizedSentenceKey(sentence)
                // Source labels or numbers alone are no repeat (`AnswerSentenceSplitter.repeatKey`).
                guard !key.isEmpty else { continue }
                counts[key, default: 0] += 1
                representative[key] = sentence
                copies[key, default: [:]][above, default: 0] += 1
            }

            let looping = counts.filter { entry in
                let most: Int = copies[entry.key]?.values.max() ?? 0
                return most >= 4
            }
            guard let (dominantKey, dominantCount) = looping.max(by: { $0.value < $1.value }) else {
                return text
            }

            let dominance = Double(dominantCount) / Double(rawSentences.count)
            guard dominance >= 0.5, let dominantSentence = representative[dominantKey] else { return text }

            let places = (copies[dominantKey] ?? [:]).filter { $0.value >= 4 }.keys
            return AnswerTextCleanup.keepingOneCopy(of: dominantSentence, under: Set(places), in: text)
        }

        private static func normalizedSentenceKey(_ sentence: String) -> String {
            AnswerSentenceSplitter.repeatKey(sentence)
        }
    }

// NOTE: Private Cloud Compute (PCC) is AUTOMATIC in Foundation Models
// The system intelligently decides when to use on-device vs. Apple's PCC servers
// based on query complexity and available resources. PCC provides:
// - Apple Silicon servers (same architecture as device)
// - Cryptographic zero-retention guarantee
// - End-to-end encryption
// - Seamless fallback for complex queries
// You don't need a separate service - it's built into AppleFoundationLLMService above

#endif
