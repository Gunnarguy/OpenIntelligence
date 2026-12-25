//
//  RAGService+AgenticQuery.swift
//  OpenIntelligence
//
//  Part of RAGService, moved unchanged from RAGService.swift on 2026-11-05 (5.8 split).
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
    // MARK: - Thinking Timeline Helpers

    /// A model's note as one plain line for the status row: list marks, heading marks and bold marks off, one space
    /// between its lines ("- The document mentions..." showed its dash on the owner's iPhone, 2026-11-13).
    nonisolated static func plainStatusText(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { line -> String in
                var line = line.trimmingCharacters(in: .whitespaces)
                if let mark = line.range(of: #"^(#{1,6}|[-*•]|\d{1,2}[.)])\s+"#, options: .regularExpression) {
                    line.removeSubrange(mark)
                }
                return line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    @MainActor
    func resetThinkingTimeline() {
        thinkingEvents.removeAll(keepingCapacity: false)
    }

    func emitThinkingEvent(
        _ kind: ThinkingEvent.Kind,
        title: String,
        detail: String? = nil
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.thinkingEvents.count >= Self.thinkingEventLimit {
                let overflow = self.thinkingEvents.count - Self.thinkingEventLimit + 1
                if overflow > 0 {
                    self.thinkingEvents.removeFirst(overflow)
                }
            }
            self.thinkingEvents.append(ThinkingEvent(kind: kind, title: title, detail: detail))
        }
    }

    @MainActor
    private func beginSelfTuning(for containerId: UUID) -> Bool {
        if selfTuningInFlight.contains(containerId) {
            return false
        }
        selfTuningInFlight.insert(containerId)
        return true
    }

    @MainActor
    private func finishSelfTuning(for containerId: UUID) {
        selfTuningInFlight.remove(containerId)
    }

    private func handleSelfTuning(
        for containerId: UUID,
        report: LibraryIntelligenceCenter.IntelligenceReport,
        triggerAllowsScheduling: Bool
    ) async {
        // IMPORTANT:
        // Self-tuning rebuilds call `reembedDocuments()`, which removes and re-adds documents.
        // `addDocument()` triggers `refreshIntelligence(force: true)`, which can re-enter this
        // method. Without a guard, we can accidentally schedule a *new* rebuild while the
        // current rebuild is still running, creating an infinite “re-upload/re-embed” loop.
        let isSelfTuningInFlight = await MainActor.run { self.selfTuningInFlight.contains(containerId) }
        if isSelfTuningInFlight {
            return
        }

        // CRITICAL FIX: Skip self-tuning if we just finished ingesting documents.
        // This prevents the scenario where processing a large PDF completes and then
        // immediately triggers re-embedding of ALL documents including what was just processed.
        // Self-tuning should wait until the user's batch is fully complete.
        let isInCooldown = await MainActor.run { () -> Bool in
            if let lastCompletion = self.lastIngestionCompletionTime[containerId] {
                let elapsed = Date().timeIntervalSince(lastCompletion)
                if elapsed < Self.selfTuningCooldownSeconds {
                    Log.info(
                        "[SelfTuning] Skipping auto-rebuild for container \(containerId) - "
                            + "in cooldown period (\(String(format: "%.1f", elapsed))s < \(Self.selfTuningCooldownSeconds)s)",
                        category: .ingestion
                    )
                    return true
                }
            }
            return false
        }
        if isInCooldown {
            return
        }

        guard
            let container = await MainActor.run(
                resultType: KnowledgeContainer?.self,
                body: {
                    self.containerService.containers.first { $0.id == containerId }
                }
            )
        else { return }
        guard container.autoAdaptDimension else { return }

        let (updated, reasons) = Self.resolveAutoAdjustments(for: container, report: report)
        if updated != container {
            await MainActor.run {
                self.containerService.updateContainer(updated)
            }
        }

        if triggerAllowsScheduling, !reasons.isEmpty, !report.corpus.isEstimate {
            scheduleSelfTuningRebuild(for: containerId, reasons: reasons)
        }
    }

    private func executeAgenticPrecisionLookupIfAvailable(
        question: String,
        containerId: UUID,
        qualityMode: RAGQualityMode,
        startTime: Date
    ) async throws -> RAGResponse? {
        let answerIntent = QueryEnhancementService().classifyAnswerIntent(question)
        guard !isConceptualLookupQuery(question),
            answerIntent.isExtractiveFirst || isPrecisionValueQuery(question)
        else {
            return nil
        }

        emitThinkingEvent(
            .retrieval,
            title: "Precision lookup",
            detail: "Checking exact source values before multi-session reasoning"
        )

        func buildPrecisionResponse(
            directAnswer: String,
            precisionChunks: [RetrievedChunk],
            retrievalTime: TimeInterval,
            strategy: String
        ) async -> RAGResponse? {
            // A value lifted from a source skips the whole reasoning run, so it has to answer the question: a page
            // range or a table cell can match "how much" and say nothing (`AnswerResponsivenessJudge`). One that does
            // not answer falls through to the full run.
            let directJudgment = await judgeResponsiveness(question: question, answer: directAnswer, stage: "extracted")
            if directJudgment?.verdict == AnswerResponsiveness.none {
                emitThinkingEvent(
                    .retrieval,
                    title: "Exact value set aside",
                    detail: "It doesn't answer the question. Reasoning it out instead"
                )
                return nil
            }
            emitThinkingEvent(
                .generation,
                title: "Direct answer locked",
                detail: "Exact value extracted from retrieved source"
            )
            let precisionConfidence = max(0.90, precisionChunks.first?.similarityScore ?? 0.0)
            emitThinkingEvent(
                .confidence,
                title: "Confidence: very high",
                detail: "\(String(format: "%.0f%%", precisionConfidence * 100)) source-locked"
            )

            var precisionAnswer = directAnswer
            var precisionWarnings: [String] = []
            var gatingDecision = "agentic_precision_extractive_override"
            var finalConfidence = precisionConfidence
            var structuredAnswer = StructuredAnswer.from(
                response: directAnswer,
                retrievedChunks: precisionChunks,
                answerIntent: answerIntent,
                verificationResult: nil,
                loops: 1
            )

            #if canImport(FoundationModels)
                if #available(iOS 26.0, *),
                    let sourceOnlyOutcome = await sourceOnlyOutcomeIfNeeded(
                        query: question,
                        candidateAnswer: directAnswer,
                        retrievedChunks: precisionChunks,
                        answerIntent: answerIntent,
                        verificationResult: nil,
                        isSourceLocked: true
                    )
                {
                    precisionAnswer = sourceOnlyOutcome.finalAnswer
                    structuredAnswer = sourceOnlyOutcome.structuredAnswer
                    gatingDecision = appendedGatingDecision(
                        gatingDecision,
                        sourceOnlyOutcome.shouldAbstain ? "source_only_abstained" : "source_only_refined"
                    )
                    precisionWarnings.append(contentsOf: sourceOnlyOutcome.warnings)
                    if sourceOnlyOutcome.shouldAbstain,
                        let abstentionReason = sourceOnlyOutcome.abstentionReason
                    {
                        precisionWarnings.append(abstentionReason)
                    }
                    finalConfidence =
                        sourceOnlyOutcome.shouldAbstain
                        ? min(precisionConfidence, 0.35)
                        : min(precisionConfidence, max(sourceOnlyOutcome.fidelityScore, 0.75))
                }
            #endif

            let precisionJudgment =
                precisionAnswer == directAnswer
                ? directJudgment
                : await judgeResponsiveness(question: question, answer: precisionAnswer, stage: "final")
            if let precisionJudgment {
                gatingDecision = appendedGatingDecision(gatingDecision, precisionJudgment.gatingToken)
                if precisionJudgment.verdict != .full, !precisionJudgment.missing.isEmpty {
                    precisionWarnings.append("May not fully answer the question: \(precisionJudgment.missing)")
                }
            }

            let metadata = ResponseMetadata(
                timeToFirstToken: retrievalTime,
                totalGenerationTime: Date().timeIntervalSince(startTime),
                tokensGenerated: 0,
                tokensPerSecond: nil,
                modelUsed: "Direct Source Extraction (\(qualityMode.displayName))",
                retrievalTime: retrievalTime,
                retrievalConfigSummary: strategy,
                gatingDecision: gatingDecision,
                toolCallsMade: 0,
                usedAgenticMode: true,
                qualityModeName: qualityMode.displayName,
                originalQuery: question,
                reasoningTrace: [
                    "Precision lookup: found a high-confidence numeric source span and skipped multi-session synthesis."
                ]
            )

            await MainActor.run {
                self.deepThinkLiveSteps = 1
                self.deepThinkLiveConfidence = precisionConfidence
                self.deepThinkLiveTokens = 0
            }

            return RAGResponse(
                queryId: UUID(),
                retrievedChunks: precisionChunks,
                generatedResponse: resolvedDisplayResponse(
                    fallback: precisionAnswer,
                    structuredAnswer: structuredAnswer
                ),
                metadata: metadata,
                confidenceScore: finalConfidence,
                qualityWarnings: precisionWarnings,
                structuredAnswer: structuredAnswer
            )
        }

        let retrievalStart = Date()

        let embeddingContext = await resolveEmbeddingContext()
        let db = await dbFor(embeddingContext.containerId)
        let allChunks = RAGQueryScope.apply(to: try await db.readableChunks())  // narrowed when the question names documents
        let sniperChunks = specTableSniper(
            query: question,
            allChunks: allChunks,
            excludeIds: []
        )
        if let directAnswer = await highPrecisionLookupOverrideAnswer(
            question: question,
            answerIntent: answerIntent,
            retrievedChunks: sniperChunks
        ) {
            let retrievalTime = Date().timeIntervalSince(retrievalStart)
            emitThinkingEvent(
                .retrieval,
                title: "Spec sniper",
                detail: "+\(sniperChunks.count) targeted chunks via keyword+number co-occurrence"
            )
            return await buildPrecisionResponse(
                directAnswer: directAnswer,
                precisionChunks: sniperChunks,
                retrievalTime: retrievalTime,
                strategy: "Agentic precision lookup"
            )
        }

        let precisionChunks = try await executeFullRetrievalPipeline(
            query: question,
            topK: max(24, qualityMode.initialTopK),
            minSimilarity: 0.03,
            qualityMode: qualityMode,
            onDetailedEvent: nil
        )
        let retrievalTime = Date().timeIntervalSince(retrievalStart)

        guard
            let directAnswer = await highPrecisionLookupOverrideAnswer(
                question: question,
                answerIntent: answerIntent,
                retrievedChunks: precisionChunks
            )
        else {
            emitThinkingEvent(
                .verification,
                title: "Precision lookup",
                detail: "No high-confidence source span locked"
            )
            return nil
        }

        return await buildPrecisionResponse(
            directAnswer: directAnswer,
            precisionChunks: precisionChunks,
            retrievalTime: retrievalTime,
            strategy: "Agentic precision lookup"
        )
    }

    // MARK: - Agentic Query Execution

    /// Execute a multi-session agentic query for complex reasoning
    /// This bypasses the single-session 4K limit by orchestrating multiple focused LLM calls

    /// Log which document each `[Sn]` label the model was shown actually resolves to.
    ///
    /// Nothing printed this, which is why citation labels could point at the wrong document for an
    /// unknown length of time while every guard passed: the indices were in range, the chunks were
    /// real, and only the mapping was wrong. With this line a cited answer can be checked against
    /// its sources by reading one entry.
    ///
    /// Shared between the standard and agentic routes on purpose. The first version lived inline in
    /// the standard path only, and the first device capture after it shipped contained zero citation
    /// maps, because Deep Think does not take that path. Writing a second copy for the agentic route
    /// is how five call sites came to independently assume `prefix(used)`; there is one copy.
    func logCitationMap(_ chunks: [RetrievedChunk], rescued: Int = 0, route: String) {
        guard !chunks.isEmpty else { return }
        let map = chunks.enumerated().map { index, chunk -> String in
            let name = URL(fileURLWithPath: chunk.sourceDocument).lastPathComponent
            let page = chunk.pageNumber.map { " p.\($0)" } ?? ""
            let section = chunk.chunk.metadata.sectionTitle.map { " \($0)" } ?? ""
            return "S\(index + 1)=\(name.isEmpty ? "?" : name)\(page)\(section)"
        }.joined(separator: " | ")
        Log.info(
            "[RAG] Citation map (\(route), \(chunks.count) sources"
                + "\(rescued == 0 ? "" : ", \(rescued) via rescue")): \(map)",
            category: .retrieval
        )
    }

    /// The answer of a Deep Think or Maximum run whose searches found no passages (5.9.1): Standard's refusal, with its
    /// words and its badge. It keeps the run's tokens, so a finished Maximum run that found nothing is still counted
    /// (`QuotaPolicy.countsAsMaximumRun`). They are the run's own estimate, so they are left out where no model can run.
    private func nothingFoundResponse(
        to question: String, run: AgenticResult, totalTime: TimeInterval, qualityModeName: String,
        retrievalConfig: RetrievalConfig, receipt: ModelExecutionReceipt?
    ) async -> RAGResponse {
        let refusal = await makeGroundedAbstainResponse(
            question: question, ragQuery: RAGQuery(query: question), retrievedChunks: [], retrievalTime: 0,
            retrievalConfig: retrievalConfig, embeddingProviderId: "agentic", reason: Self.nothingFoundReason,
            gatingDecision: "no_sources")
        return RAGResponse(
            queryId: refusal.queryId,
            retrievedChunks: [],
            generatedResponse: refusal.generatedResponse,
            metadata: ResponseMetadata(
                totalGenerationTime: totalTime,
                tokensGenerated: llmService.isAvailable ? run.totalTokens : 0,
                modelUsed: "Apple Foundation Model (Agentic)",
                retrievalTime: 0,
                retrievalConfigSummary: "Agentic",
                gatingDecision: refusal.metadata.gatingDecision,
                toolCallsMade: 0,
                usedAgenticMode: true,
                qualityModeName: qualityModeName,
                originalQuery: question,
                executionRoute: receipt?.route,
                executionReceipt: receipt),
            confidenceScore: refusal.confidenceScore,
            qualityWarnings: refusal.qualityWarnings,
            structuredAnswer: refusal.structuredAnswer)
    }

    func executeAgenticQuery(
        question: String,
        containerId: UUID,
        config: InferenceConfig?,
        qualityMode: RAGQualityMode,
        runtimeContext: QueryRuntimeContext
    ) async throws -> RAGResponse {
        // Deep Think and Maximum search through `resolveEmbeddingContext()`, which reads this and
        // falls back to the active library. Standard sets it further down; this path returned
        // before that line, so a question aimed at another library searched the active one. Only
        // the chat reached this path through 5.6, always with the active library.
        await MainActor.run { self.currentQueryContainerId = containerId }
        defer {
            Task { await MainActor.run { self.currentQueryContainerId = nil } }
        }

        // Capture the user's routing choice for the whole query. Every generation
        // in the agentic path reads this back; without it the model picker has no
        // effect on Deep Think or Maximum at all.
        await MainActor.run {
            self.activeUserRoutingPreference = UserRoutingPreference(config: config)
        }
        let routingPreference = await MainActor.run { self.activeUserRoutingPreference }

        // Adaptive generation profile for this query, if the owner turned the feature on. Resolved
        // here rather than in the caller because Deep Think and Maximum return into this function
        // before the Standard path's gate is reached, which is why the feature used to apply to
        // Standard only.
        //
        // Cleared on the way out so a later query that is not agentic, or runs with the toggle off,
        // cannot pick up a stale profile from this one.
        #if canImport(FoundationModels)
            let agenticProfile: FoundationModelGenerationProfile? =
                UserDefaults.standard.bool(forKey: "adaptiveInferenceProfiles")
                ? FoundationModelDynamicProfileRegistry
                    .profile(for: runtimeContext.queryProfile.answerIntent).generation
                : nil
            await MainActor.run { self.activeAdaptiveProfile = agenticProfile }
            defer { Task { @MainActor in self.activeAdaptiveProfile = nil } }
            if let agenticProfile {
                Log.info(
                    "[AdaptiveProfile] agentic intent=\(runtimeContext.queryProfile.answerIntent.rawValue) "
                        + "temperature=\(agenticProfile.temperature) [\(agenticProfile.rationale)]",
                    category: .llm
                )
            }
        #endif
        Log.info(
            "[QueryRuntime] User routing preference: \(routingPreference.fmPreference.rawValue) "
                + "(execContext=\(routingPreference.executionContext), "
                + "allowPCC=\(routingPreference.allowPrivateCloudCompute), "
                + "resolvesTo=\(routingPreference.requiresOnDevice ? "on-device only" : routingPreference.explicitlyPrefersPCC ? "PCC preferred" : "hybrid"))",
            category: .pipeline
        )

        let selectedContainer = await MainActor.run {
            self.containerService.containers.first { $0.id == containerId }
        }
        let selectedContainerName = selectedContainer?.name ?? "Library"
        let selectedRetrievalConfig = selectedContainer?.retrievalConfig ?? .default

        // Check if user selected Maximum (unlimited) mode
        let isUnlimitedMode = qualityMode.isUnlimitedMode
        let modeLabel = isUnlimitedMode ? "MAXIMUM REASONING MODE" : "AGENTIC REASONING MODE"

        // Pipeline Trace: Agentic mode header
        let raptorSummariesEnabled = await MainActor.run { settingsStore?.enableDocumentSummaries ?? true }
        let raptorRoutingEnabled = await MainActor.run { settingsStore?.enableQueryRouting ?? true }
        Log.pipelineHeader(
            mode: isUnlimitedMode ? "Maximum" : "Deep Think",
            raptorSummaries: raptorSummariesEnabled,
            raptorRouting: raptorRoutingEnabled
        )

        // Pipeline Trace: Agentic orchestration step
        Log.pipelineStep(
            "A", title: "Agentic Orchestration",
            details: [
                ("type", isUnlimitedMode ? "unlimited" : "multi-session"),
                ("confTarget", isUnlimitedMode ? "98%" : "85%"),
            ])

        Log.box(
            modeLabel,
            level: .info,
            category: .pipeline,
            content: [
                "📝 Query: \(question)",
                "🧠 Multi-session orchestration active",
                isUnlimitedMode ? "🔥 Unlimited reasoning until 98% confident" : "⚡ Bypassing 4K single-session limit",
            ]
        )

        // Use unlimited config for Maximum mode, otherwise device-optimized
        let deviceService = DeviceCapabilityService.shared
        let optimizedConfig: AgenticConfig
        if isUnlimitedMode {
            optimizedConfig = qualityMode.agenticConfig  // .unlimited config
            Log.info(
                "[Pipeline] Using MAXIMUM mode (unlimited reasoning, 98% confidence threshold)", category: .pipeline)
        } else {
            optimizedConfig = deviceService.optimizedAgenticConfig()
        }

        let modeTitle = isUnlimitedMode ? "Maximum Mode" : "Deep Think Mode"
        // Sessions, not the orchestrator's step budget (5.7): Deep Think's chain stops at 8 sessions on every device
        // (`AgenticPolicyService.maxSessionsForMode`), where this printed 5 on an iPhone 15 Pro and 13 on an 18 GB M3
        // Pro; what differs by device is the confidence it aims for. Maximum's step budget is its 50 sessions.
        let modeDetail =
            isUnlimitedMode
            // Maximum's 98% target is unreachable by the code's own comment, and the loop stops when its findings stop
            // changing (`executeTrueUnlimitedReasoning`), so the timeline says that (5.8).
            ? "Reasoning in up to \(optimizedConfig.maxSteps) sessions, until its findings stop changing"
            : "Starting multi-step reasoning (a chain of up to 8 sessions, aiming for \(Int(optimizedConfig.confidenceThreshold * 100))% confidence on the \(deviceService.chipName))"

        // Always start agentic work from a clean FM session.
        // Reusing transcript state across Go Deeper or repeated Deep Think queries
        // is what causes the visible freezes in chat.
        await MainActor.run {
            self.cancelActiveGeneration(resetSession: true)
        }

        emitThinkingEvent(
            .planning,
            title: modeTitle,
            detail: modeDetail
        )

        let startTime = Date()

        do {
            if let precisionResponse = try await executeAgenticPrecisionLookupIfAvailable(
                question: question,
                containerId: containerId,
                qualityMode: qualityMode,
                startTime: startTime
            ) {
                return precisionResponse
            }
        } catch {
            Log.warning(
                "[AgenticPrecision] Direct lookup failed, continuing with agentic reasoning: \(error.localizedDescription)",
                category: .retrieval)
            emitThinkingEvent(.warning, title: "Precision lookup fallback", detail: "Continuing with Deep Think")
        }

        let orchestrator = AgenticOrchestrator(ragService: self, config: optimizedConfig, qualityMode: qualityMode)
        // This answer's live counters start at zero (5.8): they were reset only on clearing the chat or switching mode
        // or library, so the panel carried counts over from earlier answers.
        await MainActor.run {
            self.deepThinkLiveTokens = 0
            self.deepThinkLiveSteps = 0
            self.deepThinkLiveConfidence = 0
        }

        // Wrap execution in a tracked task so it can be cancelled by subsequent queries
        let agenticTask = Task<RAGResponse, Error> { [weak self] in
            try Task.checkCancellation()
            guard let self else { throw CancellationError() }

            // Every synthesis call's writing speed, so the answer reports its final answer's (5.8).
            let writingMeter = AgenticAnswerWritingMeter()
            let result = try await AgenticAnswerWritingMeter.$current.withValue(writingMeter) {
                try await orchestrator.execute(
                    query: question,
                    initialContext: "",
                    onStep: { [weak self] step in
                        // Stream thinking steps to UI AND update live counters
                        await MainActor.run {
                            // Update live token counter for real-time UI (reset when this answer started, below)
                            self?.deepThinkLiveTokens += step.tokensUsed

                            // Only count actual LLM reasoning sessions, NOT pipeline events
                            // Pipeline events have tokensUsed == 0 (they're just status updates)
                            // Retrieval steps (.searching, .expanding) don't count as reasoning sessions
                            let isLLMReasoningSession: Bool = {
                                switch step.type {
                                case .planning, .analyzing, .synthesizing, .refining, .reformulating, .verifying:
                                    return step.tokensUsed > 0  // Must have actual tokens to count
                                case .searching, .expanding:
                                    return false  // Retrieval, not reasoning
                                }
                            }()

                            if isLLMReasoningSession {
                                self?.deepThinkLiveSteps += 1
                            }

                            // Update live confidence for Maximum mode
                            if let confidence = step.confidence {
                                self?.deepThinkLiveConfidence = confidence
                            }

                            // Check if this is a detailed sub-step (pipeline internals)
                            // Detailed steps from makeDetailedEventForwarder use format: "KIND|Title: Detail"
                            // This preserves the original ThinkingEvent.Kind (e.g., .vectorSearch, .bm25, .mmr)
                            // Only a real kind before the bar is that format: the self-check's own line
                            // ("Relevance: 80% | Citations: 3/4 verified") and a quoted table row hold bars too.
                            if let pipeIndex = step.output.firstIndex(of: "|"),
                                let eventKind = ThinkingEvent.Kind(rawValue: String(step.output[..<pipeIndex]))
                            {
                                let rest = String(step.output[step.output.index(after: pipeIndex)...])

                                // Parse title and detail from "Title: Detail" format
                                let parts = rest.split(separator: ":", maxSplits: 1)
                                let title = String(parts.first ?? "Processing")
                                let detail =
                                    parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""

                                self?.emitThinkingEvent(eventKind, title: title, detail: detail)
                            } else if step.tokensUsed == 0 && step.output.contains(": ") && !step.output.contains("|") {
                                // Legacy format without kind encoding (fallback)
                                let parts = step.output.split(separator: ":", maxSplits: 1)
                                let title = String(parts.first ?? "Processing")
                                let detail =
                                    parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
                                self?.emitThinkingEvent(
                                    step.type.thinkingKind,
                                    title: title,
                                    detail: detail
                                )
                            } else if step.input.hasPrefix("Session ") {
                                // This is a reasoning session from Maximum mode - show session details
                                let sessionInfo = step.input  // e.g., "Session 5/25"
                                let confidence = step.confidence ?? 0
                                // The session's own words and how sure it is; its token count and a "deep"/"scanning"
                                // word from that count were internal values (owner, 2026-11-13).
                                let metricsString = "\(Int(confidence * 100))% confident"
                                let cleanOutput = Self.plainStatusText(step.output)
                                let detail = cleanOutput.isEmpty ? metricsString : "\(cleanOutput) • \(metricsString)"

                                self?.emitThinkingEvent(
                                    step.type.thinkingKind,
                                    title: sessionInfo,
                                    detail: detail
                                )
                            } else {
                                // Regular reasoning step - use standard format
                                // Plain words only (5.8): "Tokens: 4, Duration: 0.2s" read as internal values, and the
                                // durations were constants the steps set (0.2 s, 0.5 s), never measured.
                                var metrics: [String] = []
                                // No token count: "Chose 5 of 25 sections to read • 5 tokens" was the size of the model's
                                // reply, which tells the person nothing (owner, 2026-11-13).
                                if let confidence = step.confidence {
                                    metrics.append("\(Int(confidence * 100))% confident")
                                }
                                let metricsString = metrics.joined(separator: " • ")

                                let cleanOutput = Self.plainStatusText(step.output)
                                let detail =
                                    metricsString.isEmpty
                                    ? cleanOutput
                                    : (cleanOutput.isEmpty ? metricsString : "\(cleanOutput) • \(metricsString)")

                                self?.emitThinkingEvent(
                                    step.type.thinkingKind,
                                    title: step.type.displayName,
                                    detail: detail
                                )
                            }
                        }
                    }
                )
            }

            let totalTime = Date().timeIntervalSince(startTime)

            logCitationMap(result.retrievedChunks, route: "agentic")
            Log.info(
                "[Agentic] Complete: \(result.steps.count) steps, \(result.totalTokens) tokens, \(String(format: "%.1f", totalTime))s",
                category: .pipeline)

            // Pipeline Trace: Agentic completion
            Log.pipelineComplete(
                totalDuration: totalTime,
                chunksRetrieved: result.steps.count,  // Steps as "chunks" for agentic
                tokensUsed: result.totalTokens,
                confidence: Double(result.confidence)
            )

            // The ring shows the answer's own confidence once there is one: it had kept the last session's figure, so
            // a finished Maximum answer read 70% on the ring and 53% in the line under it (owner's iPhone, 2026-11-13).
            deepThinkLiveConfidence = result.confidence
            emitThinkingEvent(
                .generation,
                title: "Synthesis complete",
                detail:
                    "\(result.steps.count) reasoning steps, confidence: \(String(format: "%.0f%%", result.confidence * 100))"
            )

            // Set audit snapshot for UI with agentic-appropriate values
            // Agentic mode uses multiple small calls - show TOTAL usage across all calls
            // This makes the UI reflect the true "thinking" capacity used
            let totalTokensUsed = result.totalTokens
            let estimatedContextChars = totalTokensUsed * 3  // ~3 chars per token

            // Count LLM calls from step types (each non-search step = 1 LLM call)
            let llmCallCount = result.steps.filter { step in
                switch step.type {
                case .planning, .analyzing, .synthesizing, .refining, .reformulating, .verifying:
                    return true
                case .searching, .expanding:
                    return false  // These are retrieval, not LLM calls
                }
            }.count

            // Similarity telemetry, measured rather than asserted.
            //
            // These three were hardcoded to 0.7 / 0.5 / 0.5 on the agentic path, so every Deep Think
            // and Maximum answer displayed the same constant match score in the UI, and an 83-case
            // benchmark recorded `top_similarity` of exactly 0.7 on all 82 rows while the standard
            // path varied between 0.80 and 1.27. A number the user reads as a measurement has to be
            // one.
            let agenticSims = result.retrievedChunks
                .map(\.similarityScore)
                .sorted(by: >)
            let agenticTopSim = agenticSims.first ?? 0
            let agenticSecondSim = agenticSims.count > 1 ? agenticSims[1] : 0
            let agenticAvgTop5 =
                agenticSims.isEmpty
                ? 0
                : agenticSims.prefix(5).reduce(0, +) / Float(min(5, agenticSims.count))

            let storedPassages = (try? await dbFor(containerId).count()) ?? result.retrievedChunks.count
            let agenticAudit = RAGAuditSnapshot(
                timestamp: Date(),
                query: question,
                containerId: containerId,
                containerName: selectedContainerName,
                // The library's own, as on the Standard path (2026-12-24: these were fixed figures, "512-dim").
                embeddingProviderId: selectedContainer?.embeddingProviderId ?? "agentic",
                embeddingDim: selectedContainer?.embeddingDim ?? 0,
                vectorDBKind: selectedContainer?.vectorDBKind ?? .persistentJSON,
                chunkingTargetWords: selectedContainer?.chunkingDirective?.targetWordWindow
                    ?? self.documentProcessor.targetChunkSize,
                chunkingOverlapWords: selectedContainer?.chunkingDirective?.overlapWords
                    ?? self.documentProcessor.chunkOverlap,
                chunkingSource: selectedContainer?.chunkingDirective?.source.rawValue ?? "baseline",
                qualityModeName: isUnlimitedMode ? "Maximum" : "Deep Think",
                retrievalConfig: selectedRetrievalConfig,
                lenientRetrieval: true,
                dynamicMin: 0.3,
                topSim: agenticTopSim,
                secondSim: agenticSecondSim,
                avgTop5: agenticAvgTop5,
                acceptanceOverride: false,
                totalStoredChunks: storedPassages,
                candidatesCount: result.retrievedChunks.count,
                rerankedCount: result.retrievedChunks.count,
                filteredCount: 0,
                droppedCount: 0,
                mmrSelectedCount: result.retrievedChunks.count,
                uniqueDocCount: Set(result.retrievedChunks.map { $0.chunk.documentId }).count,
                contextStrategy: "recursive_rag",
                contextChars: estimatedContextChars,  // Total chars across all calls
                contextWords: totalTokensUsed / 2,
                contextChunksUsed: result.retrievedChunks.count,
                maxContextChars: 0,  // Not meaningful for recursive RAG
                baseWindowTokens: FoundationModelTokenBudget.contextSize(isAppleFMOnDevice: true),  // Per call
                safetyTokens: 200,
                promptOverheadTokens: 100,
                questionTokens: question.count / 4,
                reservedOutputTokens: 800,
                availableContextTokens: FoundationModelTokenBudget.contextSize(isAppleFMOnDevice: true),  // Per call
                executionContext: routingPreference.executionContext,
                allowPrivateCloudCompute: !routingPreference.requiresOnDevice,
                networkConnected: NetworkMonitor.shared.isConnected,
                wantsCloudContext: !routingPreference.requiresOnDevice,
                reliabilityModeEnabled: true,
                allowUngroundedFallback: false,
                modelName: "Apple Foundation Model (Agentic)",
                featureFlags: RAGAuditFeatureFlags(
                    answerIntent: isUnlimitedMode ? "maximum_agentic" : "deep_think_agentic",
                    queryWasRewritten: result.steps.contains { $0.type == .reformulating },
                    queryExpansionCount: 0,
                    usedHyDE: false,
                    usedIterativeRetrieval: false,
                    iterativePassCount: 0,
                    usedQueryRouting: raptorRoutingEnabled,
                    usedSummaryRouting: false,
                    usedParentDocumentRetrieval: false,
                    usedCorrectiveRetrieval: false,
                    usedContextualCompression: false,
                    usedGraphPacking: result.steps.contains { $0.type == .expanding },
                    usedRetrievalCascade: result.steps.contains { $0.type == .reformulating },
                    usedSupplementaryVectorSearch: false,
                    usedFullUnlimitedReasoning: isUnlimitedMode && llmCallCount >= 8
                ),
                isRecursiveRAG: true,  // This tells UI to show tokens, not percentage
                totalTokensAcrossCalls: totalTokensUsed,
                llmCallCount: max(1, llmCallCount)
            )
            await MainActor.run {
                self.lastAuditSnapshot = agenticAudit
            }

            // Nothing was found, so there is no answer for the checks below to read.
            if result.foundNothing {
                // A greeting gets the chat reply Standard gives it (`handleNoRetrievedPassages`), and not a refusal.
                let allowsChat =
                    runtimeContext.reliabilityModeEnabled || settingsStore?.developerRAGTuningEnabled == true
                if Self.mayAnswerWithoutPassages(question, allowUngroundedFallback: allowsChat) {
                    let reply = try await generateDirectChatResponse(
                        question: question, ragQuery: RAGQuery(query: question),
                        inferenceConfig: runtimeContext.inferenceConfig, pipelineStartTime: startTime,
                        retrievalTime: 0,
                        fallbackNote: "No relevant document context found; replied without RAG context.")
                    return await finalizeResponse(
                        query: question, containerId: containerId, containerName: selectedContainerName, response: reply)
                }
                return await nothingFoundResponse(
                    to: question, run: result, totalTime: totalTime,
                    qualityModeName: isUnlimitedMode ? "Maximum" : "Deep Think",
                    retrievalConfig: selectedRetrievalConfig,
                    receipt: ModelExecutionReceipt.standing(for: writingMeter.receipts))
            }

            // Build RAGResponse from agentic result - include collected chunks for UI
            // Extract reasoning trace from steps for UI display (like Standard mode does)
            let reasoningTrace: [String]? = {
                // Filter to analysis/synthesis steps (not searching/expanding)
                let reasoningSteps = result.steps.filter { step in
                    switch step.type {
                    case .analyzing, .synthesizing, .refining, .reformulating, .verifying:
                        return true
                    case .planning, .searching, .expanding:
                        return false  // Skip retrieval steps
                    }
                }

                guard reasoningSteps.count > 1 else { return nil }

                // Each step under its own name; the first four were named by position, whatever they did.
                return reasoningSteps.dropLast().map { step in
                    let label = step.type.displayName
                    let cleanInsight = step.output
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "INSIGHT:", with: "")
                        .replacingOccurrences(of: "REASONING:", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return "\(label): \(cleanInsight)"
                }
            }()

            // The reasoning trace is shown to the user and included in the exported pipeline
            // trace, but `verifyCitations` only ever inspected the final answer, so a citation
            // here pointing past the end of the source list reached the screen unchecked. Device
            // 2026-08-19 displayed `[S13]` and `[S17]` against a 12-source list in silence.
            //
            // This logs rather than rewrites: a dangling citation means the source list and the
            // labels have diverged, and silently renumbering would hide that divergence instead
            // of surfacing it.
            if let reasoningTrace {
                let dangling = AgenticOrchestrator.danglingCitations(
                    in: reasoningTrace.joined(separator: "\n"),
                    sourceCount: result.retrievedChunks.count
                )
                if !dangling.isEmpty {
                    Log.warning(
                        "[RAGService] Reasoning trace cites \(dangling.map { "[S\($0)]" }.joined(separator: ", ")) "
                            + "against \(result.retrievedChunks.count) source(s). The labels and the reported source "
                            + "list have diverged; the citations are unresolvable for the reader.",
                        category: .llm
                    )
                }
            }

            let agenticAnswerIntent = QueryEnhancementService().classifyAnswerIntent(question)
            // A paper's own reference numbers, copied from its passages, come off as they do in Standard: left in, "[3]"
            // was drawn as a link to the answer's third source (found 2026-12-24).
            let readPassages = result.retrievedChunks.map(\.chunk.contextText)
            let references = Self.removingCopiedReferenceNumbers(result.finalAnswer, sources: readPassages)
            if references.removed > 0 {
                VerificationJournal.record("answer.referenceNumbersRemoved", ["removed": "\(references.removed)"])
            }
            let generatedAgenticAnswer = Self.namingTheCitedDocument(
                repairMalformedURLs(cleanupResponseText(references.text, sources: readPassages)), question: question,
                sourceNames: result.retrievedChunks.map(\.sourceDocument))
            var extractiveAgenticAnswer = await highPrecisionLookupOverrideAnswer(
                question: question,
                answerIntent: agenticAnswerIntent,
                retrievedChunks: result.retrievedChunks
            )
            // The run's own answer stands when the extracted value does not answer the question (5.8): a value lifted
            // from a source can be a page range or a table cell of another row.
            if let extracted = extractiveAgenticAnswer,
                await judgeResponsiveness(question: question, answer: extracted, stage: "extracted")?.verdict
                    == AnswerResponsiveness.none
            {
                Log.info(
                    "[Responsiveness] The extracted value does not answer the question; keeping the run's answer",
                    category: .llm)
                extractiveAgenticAnswer = nil
            }
            let baseAgenticAnswer = extractiveAgenticAnswer ?? generatedAgenticAnswer
            var agenticAnswer = baseAgenticAnswer
            var agenticWarnings: [String] = []
            var agenticConfidence = result.confidence
            var gatingDecision: String?
            var structuredAnswer = StructuredAnswer.from(
                response: baseAgenticAnswer,
                retrievedChunks: result.retrievedChunks,
                answerIntent: agenticAnswerIntent,
                verificationResult: nil,
                loops: max(1, result.steps.count)
            )
            // The claims the source-only check found unsupported when it supported none and kept the answer (5.9).
            var sourceOnlyUnsupportedClaims: [String]?

            #if canImport(FoundationModels)
                if #available(iOS 26.0, *),
                    let sourceOnlyOutcome = await sourceOnlyOutcomeIfNeeded(
                        query: question,
                        candidateAnswer: baseAgenticAnswer,
                        retrievedChunks: result.retrievedChunks,
                        answerIntent: agenticAnswerIntent,
                        verificationResult: nil,
                        isSourceLocked: extractiveAgenticAnswer != nil
                    )
                {
                    agenticAnswer = sourceOnlyOutcome.finalAnswer
                    structuredAnswer = sourceOnlyOutcome.structuredAnswer
                    gatingDecision = sourceOnlyOutcome.shouldAbstain ? "source_only_abstained" : "source_only_refined"
                    agenticWarnings.append(contentsOf: sourceOnlyOutcome.warnings)
                    if sourceOnlyOutcome.shouldAbstain,
                        let abstentionReason = sourceOnlyOutcome.abstentionReason
                    {
                        agenticWarnings.append(abstentionReason)
                    }
                    agenticConfidence =
                        sourceOnlyOutcome.shouldAbstain
                        ? min(result.confidence, 0.35)
                        : min(result.confidence, max(sourceOnlyOutcome.fidelityScore, 0.75))
                }
                if #available(iOS 26.0, *) {
                    sourceOnlyUnsupportedClaims = Self.questionInProgress?.sourceOnlyUnsupportedClaims
                }
            #endif

            // Deep Think and Maximum run the verification gates too (5.7, roadmap row "The Verified
            // badge shows for answers whose checks failed or never ran, and Deep Think and Maximum
            // run no verification gates"). Every mode was listed as verifying
            // (`RAGQualityMode.usesVerificationGates`), and these two returned before the gates, so
            // their answers read Not Checked unless the source-only check ran. The gates label the
            // answer and leave it as written: the badge and the warnings say what passed. Standard
            // abstains when its gates fail, but these answers took minutes, and a structured answer
            // rebuilt from a failed check can turn into a refusal (`resolvedDisplayResponse`), so the
            // result is not passed into it. Skipped when the source-only check replaced the answer, which is a check;
            // a check that kept it leaves the gates to run (5.9 note: the comment said "ran" until then).
            var ranAgenticGates = false
            if gatingDecision == nil, qualityMode.usesVerificationGates {
                ranAgenticGates = true
                let gated = await verifyAgenticAnswer(
                    question: question,
                    answer: agenticAnswer,
                    chunks: result.retrievedChunks,
                    containerId: containerId,
                    answerIntent: agenticAnswerIntent,
                    qualityMode: qualityMode)
                gatingDecision = gated.summary
                if let gates = gated.result, !gates.passed {
                    for gateResult in gates.gateResults where !gateResult.passed {
                        agenticWarnings.append("Verification \(gateResult.gate.rawValue): \(gateResult.details)")
                    }
                }
            }

            // A source-only check that supported none of the answer's claims labels it not supported, whatever the gates
            // said, and names the claims; the answer stays as written (5.9, `sourceOnlyFindsNothingSupported`).
            if let unsupported = sourceOnlyUnsupportedClaims {
                gatingDecision = appendedGatingDecision(gatingDecision, "source_only_unsupported")
                agenticWarnings.append(
                    "Not verified: the source check found none of this answer's claims in the passages it cites.")
                for claim in unsupported.prefix(3) {
                    agenticWarnings.append("Not found in the sources: \(claim)")
                }
                agenticConfidence = min(agenticConfidence, 0.5)
            }

            let displayResponseText = resolvedDisplayResponse(
                fallback: agenticAnswer,
                structuredAnswer: structuredAnswer
            )
            // Whether the answer shown answers the question (5.8, `AnswerResponsivenessJudge`). Deep Think and Maximum
            // are labelled and not rewritten: their answer took minutes, and the verdict goes on the badge and warnings.
            if let judgment = await judgeResponsiveness(question: question, answer: displayResponseText, stage: "final")
            {
                // With no check behind the answer, only a "none" is written: "answers:full" alone would turn an
                // answer that `ReviewPromptService` counts as verified (no string, sources found) into Not Checked.
                if gatingDecision != nil || judgment.verdict == .none {
                    gatingDecision = appendedGatingDecision(gatingDecision, judgment.gatingToken)
                }
                if judgment.verdict != .full, !judgment.missing.isEmpty {
                    agenticWarnings.append("May not fully answer the question: \(judgment.missing)")
                }
            }
            // A refusal no gate recorded (5.8, 2026-11-16): the not-found exit, the planner's abstention, or the model
            // refusing in its own words. It never goes back into a prompt or the query rewriter.
            gatingDecision = Self.markingUngatedRefusal(
                gatingDecision, answer: displayResponseText, cutOffByGuardrail: false, refused: result.refused)
            // Fact Check for the claims the answer lists (5.8, 2026-11-07), after the displayed text is fixed so the
            // answer the user reads is unchanged. Only where the gates ran: the source-only check builds its own.
            if ranAgenticGates {
                structuredAnswer = await factCheckedAgenticAnswer(
                    structuredAnswer, answer: agenticAnswer, chunks: result.retrievedChunks, question: question,
                    answerIntent: agenticAnswerIntent, qualityMode: qualityMode)
            }

            // Where the run's model calls ran, for the badge and Response Details, as Standard's single call has it.
            let executionReceipt = ModelExecutionReceipt.standing(for: writingMeter.receipts)
            return RAGResponse(
                queryId: UUID(),
                retrievedChunks: result.retrievedChunks,
                generatedResponse: displayResponseText,
                metadata: ResponseMetadata(
                    timeToFirstToken: AnswerWritingSpeed.finalAnswerCall(
                        finalAnswer: result.finalAnswer, calls: writingMeter.calls)?.timeToFirstToken,
                    totalGenerationTime: totalTime,
                    // The run's own estimate, which counts a planned search as written by the model even where none
                    // can run (5.9.1, `QuotaPolicy.countsAsMaximumRun`).
                    tokensGenerated: llmService.isAvailable ? result.totalTokens : 0,
                    // The final answer's writing speed (5.8): its tokens from its first text to its last. Until 5.8
                    // every call's tokens over the whole run, which read 1 to 5 tokens a second.
                    tokensPerSecond: AnswerWritingSpeed.finalAnswerSpeed(
                        finalAnswer: result.finalAnswer, calls: writingMeter.calls),
                    modelUsed: "Apple Foundation Model (Agentic)",
                    retrievalTime: 0,
                    retrievalConfigSummary: "Agentic",
                    gatingDecision: gatingDecision,
                    toolCallsMade: 0,  // Its model calls carry no tools; its searches are in the trace
                    usedAgenticMode: true,  // Agentic (deep) mode was used
                    qualityModeName: isUnlimitedMode ? "Maximum" : "Deep Think",
                    originalQuery: question,
                    reasoningTrace: reasoningTrace,  // Now includes the thinking steps!
                    executionRoute: executionReceipt?.route ?? runtimeContext.executionRoute,
                    tokenBudget: ResponseMetadata.TokenBudget(
                        totalLimit: runtimeContext.tokenBudget.totalLimit,
                        systemPrompt: runtimeContext.tokenBudget.systemPrompt,
                        retrievedContext: 0,  // Agentic context varies per step
                        generation: result.totalTokens,
                        remaining: runtimeContext.tokenBudget.totalLimit - runtimeContext.tokenBudget.systemPrompt
                            - result.totalTokens
                    ),
                    executionReceipt: executionReceipt
                ),
                confidenceScore: agenticConfidence,
                qualityWarnings: agenticWarnings,
                structuredAnswer: structuredAnswer
            )
        }

        // Track this task so subsequent queries can cancel it
        await MainActor.run {
            self.activeAgenticTask = agenticTask
        }

        do {
            let response = try await withTaskCancellationHandler {
                try await agenticTask.value
            } onCancel: {
                agenticTask.cancel()
                Task { @MainActor [weak self] in
                    guard self?.activeAgenticTask == agenticTask else { return }
                    self?.cancelActiveGeneration(resetSession: true)
                }
            }
            await MainActor.run { if self.activeAgenticTask == agenticTask { self.activeAgenticTask = nil } }

            if response.metadata.usedAgenticMode {
                return await finalizeResponse(
                    query: question,
                    containerId: containerId,
                    containerName: selectedContainerName,
                    response: response
                )
            }

            return response
        } catch is CancellationError {
            // Its own run only. A run stopped by the next question ends after that one has started, and through 5.9 it
            // then cancelled the new run too (found 2026-12-24).
            await MainActor.run {
                if self.activeAgenticTask == agenticTask { self.cancelActiveGeneration(resetSession: true) }
            }
            Log.info("[Agentic] Query cancelled (user sent new message)", category: .pipeline)
            throw CancellationError()
        } catch {
            await MainActor.run { if self.activeAgenticTask == agenticTask { self.activeAgenticTask = nil } }
            if shouldFallbackAgenticPrecisionQuery(error: error, question: question) {
                Log.warning(
                    "[Agentic] Precision lookup fallback: rerouting to standard retrieval pipeline", category: .pipeline
                )
                await MainActor.run {
                    self.resetThinkingTimeline()
                }
                return try await self.queryInternal(
                    question,
                    topK: 3,
                    config: config,
                    containerId: containerId,
                    qualityModeOverride: .standard
                )
            }
            // Log the FULL error, not just localizedDescription. Apple's
            // FoundationModels errors carry their diagnostic payload in
            // associated values — GenerationError.decodingFailure(Context)
            // reduces to the bare string "Failed to parse generated content"
            // under localizedDescription, discarding the reason and the
            // offending content. String(describing:) preserves the case and
            // its associated values, which is what makes these debuggable.
            Log.error(
                "[Agentic] Failed: \(error.localizedDescription)\n"
                    + "         type: \(type(of: error))\n"
                    + "         full: \(String(describing: error))",
                category: .pipeline
            )
            throw error
        }
    }

}
