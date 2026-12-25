//
//  RAGService+QueryAnswer.swift
//  OpenIntelligence
//
//  Part of RAGService, moved from RAGService+QueryPipeline.swift on 2026-11-07 (5.8 split); only access keywords changed.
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
    /// Step 6 (start): logs the generation step, applies the adaptive cooldown and starts the generation clock.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func beginGenerationStep(contextWords: Int) async -> Date {
        // Step 6: Generate response using LLM with augmented context
        Log.section("Step 6: LLM Generation", level: .info, category: .pipeline)

        // Pipeline Trace: Step 6
        let llmModelName = llmService.modelName
        Log.pipelineStep(
            "6", title: "LLM Generation",
            details: [
                ("model", llmModelName),
                ("context", "\(contextWords)w"),
            ])

        // Apply thermal cooldown before heavy LLM generation if device is under pressure
        // This prevents throttling and improves generation quality on hot devices
        await AdaptivePipelineOptimizer.shared.applyCooldown()

        let generationStartTime = Date()
        return generationStartTime
    }

    /// Step 6 (citations): retries once for a cited answer when citations are required and missing.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func retryForMissingCitations(
        llmResponse: inout LLMResponse, requiresCitations: Bool, allowUngroundedFallback: Bool, selectedName: String,
        question: String, genConfig: InferenceConfig, usedOverflowRetry: Bool, generationContext: String,
        generationChunks: [DocumentChunk]
    ) async -> (responseText: String, preserveStreamingResponse: Bool) {
        var responseText = llmResponse.text
        // A paper's own reference numbers, copied from its passages, come out before the answer's labels are looked for.
        let references = Self.removingCopiedReferenceNumbers(
            responseText, sources: generationChunks.map(\.contextText))
        // The text is taken whether or not anything was removed: a bare "[2]" written out as "[S2]" changes it too (on
        // the owner's iPhone at 17:20 the labels were written out only after this step had already found none).
        responseText = references.text
        if references.removed > 0 {
            Log.info("[RAG] Removed \(references.removed) reference number(s) copied from the passages", category: .llm)
            VerificationJournal.record("answer.referenceNumbersRemoved", ["removed": "\(references.removed)"])
        }

        let preserveStreamingResponse = LLMStreamingContext.handler != nil
        if requiresCitations, !responseHasCitations(responseText) {
            let missingCitationDetail =
                (preserveStreamingResponse || allowUngroundedFallback)
                ? "Using best available answer"
                : "Retrying with strict citation requirement"
            emitThinkingEvent(
                .warning,
                title: "Missing citations",
                detail: missingCitationDetail
            )
            TelemetryCenter.emit(
                .generation,
                severity: .warning,
                title: "Missing citations",
                metadata: [
                    "model": llmService.modelName,
                    "container": selectedName,
                ]
            )
            if preserveStreamingResponse || allowUngroundedFallback {
                Log.warning(
                    "Missing citations; preserving streamed response",
                    category: .llm
                )
                // Labels from the context the model was given, with no model call and no word changed (5.8,
                // `CitationAttribution`). Development builds can switch it off for a paired run.
                if !RetrievalAblation.isOff(.citationAttribution) {
                    let attributed = CitationAttribution.attach(to: responseText, context: generationContext)
                    if attributed.attached > 0 { responseText = attributed.text }
                    Log.info(
                        "[RAG] Missing citations: attached \(attributed.attached) label(s) to \(attributed.sentences) sentence(s) from the context",
                        category: .llm)
                    VerificationJournal.record(
                        "answer.citationsAttached", attributed.attached > 0 ? .ok : .failed,
                        [
                            "sentences": "\(attributed.sentences)", "attached": "\(attributed.attached)",
                            "streamed": "\(preserveStreamingResponse)",
                        ])
                }
            } else {
                let retryPrompt =
                    question
                    + "\n\nYou must cite sources using bracket ids like [S1], [S2]. "
                    + "If you cannot support the answer with citations, respond exactly: "
                    + "\"Insufficient evidence in provided sources.\" "
                    + "Answer directly with no preamble."
                var retryConfig = genConfig
                retryConfig.temperature = min(retryConfig.temperature, 0.2)
                if usedOverflowRetry {
                    retryConfig.maxTokens = min(retryConfig.maxTokens, 1024)
                }
                if let retryResponse = try? await generateWithFallback(
                    prompt: retryPrompt,
                    context: generationContext,
                    config: retryConfig,
                    sourceChunks: generationChunks
                ) {
                    llmResponse = retryResponse
                    responseText = retryResponse.text
                }
            }
        }
        return (responseText: responseText, preserveStreamingResponse: preserveStreamingResponse)
    }

    /// Step 6 (integrity): normalizes malformed output and runs one grounded repair pass when needed.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func repairResponseIntegrity(
        responseText: inout String, question: String, answerIntent: AnswerIntent, genConfig: InferenceConfig,
        requiresCitations: Bool, generationContext: String, generationChunks: [DocumentChunk],
        llmResponse: inout LLMResponse
    ) async {
        // Universal output integrity gate:
        // Detect malformed generation artifacts (placeholder lists, repetition loops,
        // dangling markdown) and attempt one grounded repair pass.
        var integrityIssues = responseIntegrityIssues(responseText)
        if !integrityIssues.isEmpty {
            Log.warning(
                "[RAG] Output integrity issues detected: \(integrityIssues.joined(separator: ", "))",
                category: .llm
            )
            emitThinkingEvent(
                .warning,
                title: "Output integrity repair",
                detail: "Detected malformed answer shape; repairing"
            )

            // Deterministic cleanup first (cheap, no extra model call). Only an answer that repeats itself is condensed:
            // through 5.9 one unfinished "**" at the end had the whole answer cut up and put in another order.
            var cleanedResponse = normalizeMalformedResponseArtifacts(responseText)
            if Self.isRepetition(responseIntegrityIssues(cleanedResponse)) {
                cleanedResponse = compactDegenerateResponse(
                    cleanedResponse,
                    question: question,
                    answerIntent: answerIntent
                )
            }
            let cleanedIssues = responseIntegrityIssues(cleanedResponse)

            // If still malformed, perform a grounded one-shot repair ONLY for non-repetition issues.
            // Repetition loops are handled better by deterministic compaction than another model pass.
            let shouldTryModelRepair =
                !cleanedIssues.isEmpty
                && cleanedIssues.contains { $0 != "dominant_repetition" }

            if shouldTryModelRepair {
                var repairConfig = genConfig
                repairConfig.temperature = min(repairConfig.temperature, 0.15)
                repairConfig.skipContinuation = true
                repairConfig.maxTokens = min(max(repairConfig.maxTokens, 192), 420)

                let repairPrompt = buildIntegrityRepairPrompt(
                    question: question,
                    issueLabels: cleanedIssues,
                    answerIntent: answerIntent,
                    requiresCitations: requiresCitations
                )

                if let repaired = try? await generateWithFallback(
                    prompt: repairPrompt,
                    context: generationContext,
                    config: repairConfig,
                    sourceChunks: generationChunks
                ) {
                    var candidate = normalizeMalformedResponseArtifacts(repaired.text)
                    if Self.isRepetition(responseIntegrityIssues(candidate)) {
                        candidate = compactDegenerateResponse(
                            candidate, question: question, answerIntent: answerIntent)
                    }
                    if isResponseIntegrityImproved(original: responseText, candidate: candidate) {
                        llmResponse = repaired
                        responseText = candidate
                        integrityIssues = responseIntegrityIssues(responseText)
                        Log.info("[RAG] Integrity repair succeeded", category: .llm)
                    } else {
                        Log.warning(
                            "[RAG] Integrity repair candidate rejected (no improvement)", category: .llm)
                        responseText = cleanedResponse
                        integrityIssues = cleanedIssues
                    }
                } else {
                    responseText = cleanedResponse
                    integrityIssues = cleanedIssues
                }
            } else {
                responseText = cleanedResponse
                integrityIssues = cleanedIssues
            }

            // Hard stop: if repetition still remains, deterministically compact once more
            // and accept that output rather than spinning another expensive model pass.
            if integrityIssues.contains("dominant_repetition") {
                let compacted = compactDegenerateResponse(
                    responseText,
                    question: question,
                    answerIntent: answerIntent
                )
                if isResponseIntegrityImproved(original: responseText, candidate: compacted) {
                    responseText = compacted
                    integrityIssues = responseIntegrityIssues(responseText)
                }
            }

            if !integrityIssues.isEmpty {
                Log.warning(
                    "[RAG] Residual integrity issues after repair: \(integrityIssues.joined(separator: ", "))",
                    category: .llm)
            }
        }
    }

    /// Step 6g (override): replaces the answer with the source-locked precision-lookup value when the model did not state it.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func applyPrecisionLookupOverride(
        answerIntentIsExtractive: Bool, question: String, answerIntent: AnswerIntent,
        generationRetrievedChunks: [RetrievedChunk], responseText: inout String
    ) async -> Bool {
        var sourceLockedFinalResponse = false
        if answerIntentIsExtractive || isPrecisionValueQuery(question),
            let extractiveOverride = await highPrecisionLookupOverride(
                question: question,
                answerIntent: answerIntent,
                retrievedChunks: generationRetrievedChunks
            )
        {
            let normalizedLLM = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedOverride = extractiveOverride.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            // The model's answer stands when it already states the value the extractor found (5.7):
            // it can answer the rest of the question, and the gates check it. On 2026-10-19 "What is
            // the harbor lantern code, and where is it kept?" had its answer replaced by the
            // extractor's text, which began mid-word and left out where the code is kept.
            if Self.answerStates(value: extractiveOverride.value, in: normalizedLLM) {
                Log.info(
                    "[ExtractiveQA] Kept the model's answer: it states the extracted value \"\(extractiveOverride.value)\"",
                    category: .retrieval)
            } else {
                sourceLockedFinalResponse = true
                if normalizedLLM != normalizedOverride {
                    Log.info(
                        "[ExtractiveQA] Overriding lookup response with direct source extraction",
                        category: .retrieval)
                    responseText = normalizedOverride
                }
            }
        }
        return sourceLockedFinalResponse
    }

    /// Step 7: scores answer confidence and quality warnings.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func assessAnswerQuality(
        generationRetrievedChunks: [RetrievedChunk], engine: RAGEngine, question: String, auditTopSim: Float
    ) async -> (confidenceScore: Float, qualityWarnings: [String]) {
        // Step 7: Calculate confidence score and quality warnings
        Log.section("Step 7: Quality Assessment", level: .info, category: .pipeline)
        HardwareTelemetryState.shared.reportRAGPipeline(stage: "Quality Assessment")

        // Pipeline Trace: Step 7
        Log.pipelineStep(
            "7", title: "Quality Assessment",
            details: [
                ("sources", "\(generationRetrievedChunks.count)")
            ])
        let totalDocsCount = await snapshotDocumentsCount()
        let (confidenceScore, qualityWarnings) = await engine.assessResponseQuality(
            chunks: generationRetrievedChunks,
            query: question,
            totalDocs: totalDocsCount,
            topScoreOverride: auditTopSim > 0 ? auditTopSim : nil  // Use actual reranked score
        )

        if !qualityWarnings.isEmpty {
            Log.warning("⚠️  Quality Warnings:", category: .pipeline)
            for warning in qualityWarnings {
                Log.warning("   • \(warning)", category: .pipeline)
            }
        }

        Log.info(
            "📊 Confidence Score: \(String(format: "%.1f", confidenceScore * 100))%",
            category: .pipeline
        )
        TelemetryCenter.emit(
            .system,
            title: "Response evaluated",
            metadata: [
                "confidence": String(format: "%.2f", confidenceScore)
            ]
        )
        return (confidenceScore: confidenceScore, qualityWarnings: qualityWarnings)
    }

    /// Step 7.5 (run): runs verification gates A-G against the answer and the evidence embeddings.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func verifyAnswerAgainstEvidence(
        question: String, answerIntent: AnswerIntent, qualityMode: RAGQualityMode, auditAvgTop5: Float,
        auditSecondSim: Float, auditTopSim: Float, responseText: String, queryEmbeddingService: EmbeddingService,
        generationRetrievedChunks: [RetrievedChunk], vdb: any VectorDatabase,
        verificationResult: inout RAGVerificationResult?, contextCandidates: [RetrievedChunk], queryEmbedding: [Float],
        llmResponse: LLMResponse, verificationTime: inout TimeInterval, passageVectorsMayBeAnotherModels: Bool = false
    ) async -> (confidencePolicy: QueryConfidencePolicy, verificationService: VerificationGateService) {
        Log.section("Step 7.5: Verification Gates", level: .info, category: .pipeline)

        let confidencePolicy = ConfidencePolicyService.policy(
            for: question,
            answerIntent: answerIntent,
            qualityMode: qualityMode
        )
        let verificationService = VerificationGateService(config: confidencePolicy.verificationConfig)

        let verificationStartTime = Date()
        // Use the TOP reranked scores from the pipeline (auditTopSim, auditSecondSim, etc.)
        // NOT the scores from generationRetrievedChunks which may be sibling chunks with discounted scores
        let topScores = [auditTopSim, auditSecondSim, auditAvgTop5].filter { $0 > 0 }

        // SEMANTIC GROUNDING: Embed the LLM response to check if its meaning
        // is actually grounded in source chunk embeddings. This is the primary
        // hallucination detector — catches fabricated content that string-matching
        // (number checks, keyword overlap) would miss.
        let responseEmbedding: [Float]?
        let responseForEmbedding = boundedVerificationResponseText(
            responseText,
            answerIntent: answerIntent
        )
        do {
            responseEmbedding = try await queryEmbeddingService.generateEmbedding(
                for: responseForEmbedding)
        } catch {
            Log.warning(
                "[RAG] Could not embed response for grounding check: \(error.localizedDescription)",
                category: .pipeline)
            responseEmbedding = nil
        }

        // Fetch ACTUAL chunk embeddings from the vector database mmap file.
        // BNNSVectorDatabase returns embedding: [] in search results to save memory,
        // so Gate E must load them explicitly for cosine similarity grounding checks.
        let chunkIDs = generationRetrievedChunks.map { $0.chunk.id }
        let chunkEmbeddings = await vdb.getEmbeddings(forChunkIDs: chunkIDs)
        let validChunkEmbeddings = chunkEmbeddings.filter { !$0.isEmpty }

        if validChunkEmbeddings.isEmpty && responseEmbedding != nil {
            Log.warning(
                "[RAG] Gate E: No chunk embeddings loaded — vector DB may not support getEmbeddings. Gate E will be skipped.",
                category: .pipeline)
        }

        verificationResult = await verificationService.verify(
            response: responseText,
            query: question,
            retrievedChunks: generationRetrievedChunks,
            topScores: topScores,
            allCandidateChunks: contextCandidates,
            responseEmbedding: responseEmbedding,
            queryEmbedding: queryEmbedding,
            chunkEmbeddings: validChunkEmbeddings.isEmpty ? nil : chunkEmbeddings,
            structuredClaims: llmResponse.structuredRAGGeneration?.claims,
            passageVectorsMayBeAnotherModels: passageVectorsMayBeAnotherModels
        )
        verificationTime = Date().timeIntervalSince(verificationStartTime)
        return (confidencePolicy: confidencePolicy, verificationService: verificationService)
    }

    /// Step 9 (source-only): checks an extractive answer against its sources when the Standard gates flagged it.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func applySourceOnlyCheck(
        answerIntentIsExtractive: Bool, question: String, qualityMode: RAGQualityMode,
        verificationResult: RAGVerificationResult?, answerIntent: AnswerIntent, responseText: String,
        generationRetrievedChunks: [RetrievedChunk], sourceLockedFinalResponse: Bool, finalResponseText: inout String,
        structuredAnswer: inout StructuredAnswer, gatingSummary: inout String?, finalWarnings: inout [String],
        finalConfidenceScore: inout Float, confidenceScore: Float
    ) async {
        #if canImport(FoundationModels)
            // Standard checks an extractive answer against its sources only when the
            // verification gates flagged it. The check is two sequential structured
            // model calls after the last word, and until 2026-09-23 it ran on every
            // extractive Standard answer; "what", "which" and "how many" questions
            // were all classified extractive that day. Measured on the macOS Debug
            // build, four such questions whose gates had passed finished 19.4, 37.6,
            // 58.3 and 163.8 seconds after their last streamed word (the 163.8 ended
            // in "exceeded the model's context size"), with a blinking cursor and a
            // locked composer throughout, and the check replaced none of the four
            // answers. A passing answer has already been through the nine verification
            // gates. Deep Think and Maximum are not skipped here; since 5.8 they, like every mode, skip
            // only where `sourceOnlyOutcomeIfNeeded` shows the check could not replace the answer.
            let sourceOnlyApplies = answerIntentIsExtractive || isPrecisionValueQuery(question)
            let standardGatesPassed = Self.standardSkipsSourceOnlyCheck(
                qualityMode: qualityMode,
                gatesPassed: verificationResult?.passed
            )
            if sourceOnlyApplies, standardGatesPassed {
                Log.info(
                    "[SourceOnly] Skipped — Standard answer passed the verification gates "
                        + "(confidence \(String(format: "%.2f", verificationResult?.overallConfidence ?? 0))). "
                        + "intent=\(answerIntent), answerChars=\(responseText.count)",
                    category: .llm
                )
            }
            Self.questionInProgress?.sourceOnlyUnsupportedClaims = nil
            if #available(iOS 26.0, *),
                sourceOnlyApplies,
                !standardGatesPassed,
                let sourceOnlyOutcome = await sourceOnlyOutcomeIfNeeded(
                    query: question,
                    candidateAnswer: responseText,
                    retrievedChunks: generationRetrievedChunks,
                    answerIntent: answerIntent,
                    verificationResult: verificationResult,
                    isSourceLocked: sourceLockedFinalResponse
                )
            {
                finalResponseText = sourceOnlyOutcome.finalAnswer
                structuredAnswer = sourceOnlyOutcome.structuredAnswer
                gatingSummary = appendedGatingDecision(
                    gatingSummary,
                    sourceOnlyOutcome.shouldAbstain ? "source_only_abstained" : "source_only_refined"
                )
                finalWarnings.append(contentsOf: sourceOnlyOutcome.warnings)
                if sourceOnlyOutcome.shouldAbstain,
                    let abstentionReason = sourceOnlyOutcome.abstentionReason
                {
                    finalWarnings.append(abstentionReason)
                }
                finalConfidenceScore =
                    sourceOnlyOutcome.shouldAbstain
                    ? min(confidenceScore, 0.35)
                    : min(confidenceScore, max(sourceOnlyOutcome.fidelityScore, 0.75))
            } else if let unsupported = Self.questionInProgress?.sourceOnlyUnsupportedClaims {
                // The check supported none of the claims and kept the answer: labelled as in Deep Think and Maximum
                // (`queryAgentic`). Standard dropped this until 2026-12-24.
                gatingSummary = appendedGatingDecision(gatingSummary, "source_only_unsupported")
                finalWarnings.append(
                    "Not verified: the source check found none of this answer's claims in the passages it cites.")
                for claim in unsupported.prefix(3) {
                    finalWarnings.append("Not found in the sources: \(claim)")
                }
                finalConfidenceScore = min(confidenceScore, 0.5)
            }
        #endif
    }

    /// The rule both of Standard's answer prompts carry (5.9, 2026-11-23): a value answers only when its excerpt names
    /// it as the thing asked. Asked for the warranty coverage of a battery pack no document describes, Standard
    /// answered "45 C [S20]" in 4 of 18 asks, a value its table gave as "Primary answer"; the Evidence-First prompt it
    /// was given also lacked the sentence saying to state when a value is not in the excerpts
    /// (`Docs/ai/plans/consistent-answers.md`, item 3).
    nonisolated static let valueMustBeNamedRule =
        "A value answers the question only when its excerpt names it as the thing asked (its label, table row or sentence says so). A value an excerpt gives for something else is not the answer: say the excerpts do not state what was asked."

    /// Whether a question asks for yes or no, read from its first word in English (5.9, 2026-12-01). "Can you tell me ..."
    /// and a question holding "how much" or "how many" ask for something else. A question in another language keeps the
    /// rules below.
    nonisolated static func asksYesOrNo(_ question: String) -> Bool {
        let lower = question.lowercased()
        guard !lower.contains("how much"), !lower.contains("how many") else { return false }
        let words = lower.split(whereSeparator: { !$0.isLetter })
        guard let first = words.first, yesNoVerbs.contains(String(first)) else { return false }
        return words.dropFirst().first != "you"
    }

    nonisolated private static let yesNoVerbs: Set<String> = [
        "is", "are", "was", "were", "do", "does", "did", "can", "could", "will", "would", "has", "have", "had", "should",
        "may", "must", "am",
    ]

    /// `valueMustBeNamedRule` on its own line, and nothing for a yes/no question, which asks for no value. With it,
    /// Standard answered "Do they build a dataset of rumors?" with "The excerpts do not explicitly state ... However, they
    /// created their own dataset" where 5.8 said yes. On 22 yes/no questions of QASPER (3 and 10 papers, two runs): 5.8 62
    /// of 88 right, with the rule 56, without it on those questions 62 (`BenchmarkRuns/2026-11-30-named-rule`).
    nonisolated static func namedValueRule(for question: String) -> String {
        asksYesOrNo(question) ? "" : "\n" + valueMustBeNamedRule
    }

    /// The Evidence-First prompt's sentence about a value the excerpts do not hold, left out of a yes/no question.
    nonisolated static func missingValueSentence(for question: String) -> String {
        asksYesOrNo(question) ? "" : " If a specific value is not in the excerpts, state that clearly."
    }

    /// Whether a lookup question gets the "State the exact count FIRST" instruction: "how many" only (5.8). "How much"
    /// asks for an amount, and with the count instruction the on-device model opened all three of the owner's answers
    /// to "How much lysine is present?" on 2026-11-09 with a count: "1. **Value not specified**", "1", "**ONE**".
    nonisolated static func getsCountInstruction(_ lowerQuestion: String) -> Bool {
        lowerQuestion.contains("how many")
    }

    /// Step 6 (prompt): writes the intent-specific system prompt and the temperature caps into the generation config.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func composeStandardGenerationConfig(
        inferenceConfig: InferenceConfig, includedChunks: [DocumentChunk], question: String, answerIntent: AnswerIntent,
        contextualDefinitionLookup: Bool, useEvidenceFirstMode: Bool, qualityModeTemperature: Float,
        retrievalConfig: RetrievalConfig
    ) -> InferenceConfig {
        var genConfig = inferenceConfig

        // ═══════════════════════════════════════════════════════════════
        // Context Homogeneity Detection
        // ═══════════════════════════════════════════════════════════════
        // If retrieved chunks are >55% similar to each other (Jaccard),
        // the source content is repetitive (e.g., inspection reports with
        // repeated dates/entries). Inject synthesis-focused instructions
        // into the system prompt to prevent the LLM from enumerating
        // each chunk separately (which causes repetition loops).
        let contextIsHomogeneous = detectContextHomogeneity(chunks: includedChunks)

        // Set explicit system prompt for RAG to ensure comprehensive, ACCURATE answers
        // Keep concise to maximize context budget (every 100 chars = ~70 tokens)

        // Customize system prompt based on answer intent (AppleRAG §3)
        // BUDGET-CONSCIOUS: Every 100 chars ≈ 70 tokens. Keep prompts tight.
        let lowerQuestion = question.lowercased()
        let isBehavioralOutcomeQuery =
            lowerQuestion.contains("happens if")
            || lowerQuestion.contains("happens when")
            || lowerQuestion.contains("what does")
            || lowerQuestion.contains("what do")
            || lowerQuestion.contains("do when")

        let intentSpecificInstructions: String
        switch answerIntent {
        case .lookup, .tableLookup:
            // Detect count/enumeration queries that slipped through to lookup
            // (e.g., "how many quarts" — single-value with unit)
            if Self.getsCountInstruction(lowerQuestion) {
                intentSpecificInstructions = """
                    Begin with one sentence that answers the question. Never begin with a list number.
                    If an excerpt states the number, give that number exactly as the excerpt writes it, with the group, study or item it belongs to.
                    If different excerpts give different numbers for different groups or studies, give each number with its group and its citation. Never add numbers from different excerpts together, and never state a total the excerpts do not state.
                    Only when the excerpts list the items without stating how many there are, count them: say the count, then list the items by name.
                    Keep each bullet brief. Copy names, labels, and values VERBATIM from the excerpts. Never duplicate items. Never invent items not in the source.
                    Use only the minimum citations needed.
                    """
            } else if contextualDefinitionLookup {
                intentSpecificInstructions = """
                    Define the subject directly in the first sentence.
                    Then explain the most relevant grounded context or significance from the excerpts.
                    Use concise prose, but allow 2-4 sentences when the excerpts support a fuller explanation.
                    Do not collapse a research concept into a nearby product, delivery form, or adjacent therapy unless the excerpts explicitly equate them.
                    If the excerpts distinguish the subject from similar items, state that distinction clearly.
                    Use the minimum citations needed — usually one citation cluster at the end of a sentence or short paragraph.
                    """
            } else {
                intentSpecificInstructions = """
                    Answer only the exact question being asked.
                    Start with the direct answer in the first sentence.
                    If the excerpts support additional details that materially answer the question, include them instead of collapsing everything into a one-line reply.
                    Use concise prose by default, but allow 2-4 sentences when needed for a complete grounded answer.
                    Keep it to one short paragraph unless bullets materially improve clarity.
                    Copy numbers, units, and codes VERBATIM.
                    Use the minimum citations needed — usually one citation cluster at the end of the sentence or paragraph. Do not repeat citations after every clause or restated fact.
                    Many excerpts say similar things in different words — combine them into one cohesive explanation. Never repeat the same fact twice.
                    If the question assumes a mapping or condition that the excerpts contradict, correct the premise explicitly using the exact source mapping instead of accepting the user's wording.
                    """
            }
        case .procedure:
            if isBehavioralOutcomeQuery {
                intentSpecificInstructions = """
                    Answer with the direct outcome FIRST in 1-2 clear sentences. If excerpts include explicit steps, include only the relevant steps in source order.
                    Do NOT force a long numbered list when the question asks what happens.
                    """
            } else {
                intentSpecificInstructions = """
                    List relevant steps in source order. Number steps only when explicit ordered steps exist in the excerpts.
                    Include warnings and prerequisites when present in source text.
                    """
            }
        case .compare:
            intentSpecificInstructions = """
                Compare the options found. Use a structured format. Copy exact product codes and specs from excerpts.
                """
        case .summarize:
            // Detect enumeration queries routed here ("how many X are available")
            let isSummarizeEnumeration = lowerQuestion.contains("how many")
            if isSummarizeEnumeration {
                intentSpecificInstructions = """
                    The user asked for a COUNT and LIST. Follow these rules STRICTLY:
                    1. Count ONLY items explicitly named in the excerpts below.
                    2. List EVERY distinct item by name using bullets — copy names VERBATIM.
                    3. Include a brief description for each item when available.
                    4. State the count as "There are N [items]" where N is YOUR count of the bullets below it.
                    5. If the excerpts don't contain a complete list, say "The excerpts mention N of the following" — NEVER guess the total.
                    6. NEVER state a number larger than the items you actually list.
                    """
            } else {
                intentSpecificInstructions = """
                    Provide a comprehensive overview covering all major points. Organize by theme.
                    """
            }
        case .investigate, .compute:
            intentSpecificInstructions = """
                Synthesize across sources. Show reasoning and connections. Copy specific values VERBATIM.
                """
        case .findings:
            intentSpecificInstructions = """
                Summarize key findings, thesis, evidence, and methodology. Name researchers and contributions.
                """
        }

        genConfig.systemPrompt = """
            Answer using document excerpts [S1], [S2], etc.
            \(intentSpecificInstructions)
            Rules: Cite sources [S1]/[S2] using the minimum citations needed to support the answer. Copy values VERBATIM. Answer exactly what was asked; be complete for the request, not exhaustive. If the excerpts do not address the user's question, say so clearly — briefly state what the excerpts cover and that the requested topic is not in the documents. Do NOT fabricate answers from unrelated context. If the question is vague, interpret it from document topics.
            CRITICAL: NEVER invent numbers, measurements, or values. Use ONLY values that appear in the excerpts. If a specific value is not in the excerpts, state that clearly.\(Self.namedValueRule(for: question))
            ABBREVIATIONS: If an [Abbreviations] glossary appears in the context, use those EXACT definitions when expanding abbreviations. Never expand an abbreviation differently than the glossary defines it. Example: if glossary says "ED = Emotional Dysregulation", NEVER write "oppositional defiant disorder (ED)".
            Format: Write naturally and match format to the question. Use ### headers only for multi-topic answers or explicit summaries. Use **bold** sparingly for key terms only. Use bullets only for actual lists, sequential steps, or specifications the user asked to enumerate. Write prose paragraphs for direct explanations and factual lookups. Combine overlapping excerpts into unified sentences — never repeat the same fact. For direct factual questions, prefer concise prose over sections or lists, but include all materially supported details. When multiple grounded facts are needed, use 2-4 sentences rather than a one-line reply.
            \(contextIsHomogeneous ? "IMPORTANT: The source excerpts contain highly repetitive or redundant entries. SYNTHESIZE across all excerpts into a SINGLE unified answer. Do NOT list or enumerate each excerpt separately. Mention each unique fact, date, or value ONCE. Combine similar entries." : "")
            """

        // Evidence-First mode: cautious prompt for low retrieval confidence
        if useEvidenceFirstMode {
            genConfig.systemPrompt = """
                EVIDENCE-FIRST MODE (low confidence retrieval). Use ONLY excerpts [S1], [S2], etc.
                \(intentSpecificInstructions)
                Rules: Cite only the minimum supporting sources needed for each grounded point. Copy values VERBATIM. Answer exactly what was asked. Do NOT fill gaps with assumptions. NEVER invent numbers.\(Self.missingValueSentence(for: question))\(Self.namedValueRule(for: question))
                ABBREVIATIONS: If an [Abbreviations] glossary appears, use those EXACT definitions. Never expand abbreviations differently.
                For procedures: preserve exact order, never omit steps, include feedback indicators.
                Format: Write naturally. Use ### headers only for multi-topic answers. Use **bold** sparingly for key terms only. Use bullets only for actual lists or sequential steps. Write prose paragraphs for explanations and direct factual answers. Merge overlapping excerpts into unified sentences. For direct factual questions, stay concise but include all materially supported details. Do not force a one-line answer when the evidence supports a fuller grounded explanation.
                \(contextIsHomogeneous ? "IMPORTANT: Excerpts contain repetitive entries. SYNTHESIZE into ONE answer. Mention each fact ONCE." : "")
                If the excerpts leave part of the question unanswered, end with one plain sentence saying what they do not cover. Do not name source ids in that sentence, and do not add a heading, a summary or a confidence note.
                """
            // Lower temperature for more conservative output
            genConfig.temperature = min(genConfig.temperature, 0.2)
            Log.info("[RAG] Using Evidence-First prompt (cautious mode)", category: .llm)
        }

        // Use adaptive mode's temperature
        genConfig.temperature = min(genConfig.temperature, qualityModeTemperature)

        // High Accuracy retrieval config overrides quality mode. By style, so the cap holds while the library
        // reads as High Precision in Library Settings (5.7).
        if retrievalConfig.style == .precise {
            genConfig.temperature = min(genConfig.temperature, 0.2)
        }
        return genConfig
    }

    /// Step 6 (output budget): caps maxTokens to the room left after the context and applies the procedural and trivial adjustments.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func capGenerationTokens(
        baseWindowTokens: Int, contextTokens: Int, promptOverheadTokens: Int, questionTokens: Int,
        globalSafetyFactor: Double, genConfig: inout InferenceConfig, isProceduralQuery: Bool, allowLargeContext: Bool,
        isTrivial: Bool
    ) {
        let availableForOutput = max(
            128,
            Int(
                Double(baseWindowTokens - promptOverheadTokens - questionTokens - contextTokens)
                    * globalSafetyFactor)
        )
        if genConfig.maxTokens > availableForOutput {
            genConfig.maxTokens = availableForOutput
        }

        // For procedural queries, ensure adequate tokens to avoid continuation chains
        // Continuations increase hallucination risk as second pass "fills gaps" creatively
        if isProceduralQuery, genConfig.maxTokens < 600 {
            let boosted = min(availableForOutput, 600)
            if boosted > genConfig.maxTokens {
                Log.info(
                    "[RAG] Procedural query - boosting maxTokens \(genConfig.maxTokens) → \(boosted) to avoid continuations",
                    category: .llm)
                genConfig.maxTokens = boosted
            }
        }

        if isTrivial, !allowLargeContext {
            let capped = min(genConfig.maxTokens, 384)
            if capped != genConfig.maxTokens {
                Log.info(
                    "[RAG] Trivial query detected - limiting response to \(capped) tokens",
                    category: .llm
                )
            }
            genConfig.maxTokens = capped
        }
    }

    /// What stands in front of the earlier turns in a prompt (5.8, 2026-11-13). They went in under markdown headings
    /// ("## Conversation Context", "### Recent Conversation") with nothing saying what they were for, and the on-device
    /// model answered them: on the owner's iPhone "What regulates mitochondrial quality?" came back opening with a
    /// "Recent Conversation" section saying the sources hold nothing about a creatine mix, the question before.
    nonisolated static let earlierTurnsFraming =
        "(Earlier turns of this conversation follow, for reference only, in case the question points back at them. "
        + "Do not answer them, repeat them or mention them, and write no heading for them.)\n"

    /// Text with its markdown heading marks taken off each line, so a block of context does not read as a section of
    /// the answer to be written.
    nonisolated static func withoutHeadingMarks(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?m)^[ \t]{0,3}#{1,6}[ \t]+"#, with: "", options: .regularExpression)
    }

    /// Step 6 (history): adds conversation history or memory to the prompt and decides whether citations are required.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func buildGenerationPrompt(
        selectedId: UUID, question: String, retrievalConfig: RetrievalConfig, qualityModeRequiresCitations: Bool
    ) -> (promptForGeneration: String, requiresCitations: Bool) {
        let requiresCitations =
            retrievalConfig.requireExplicitCitations
            || qualityModeRequiresCitations
        // A scoped ask goes alone: no memory and no chat history (5.9, `ConversationContextRules.usesConversation`).
        guard ConversationContextRules.usesConversation(scope: RAGQueryScope.documentIds) else {
            Log.info("[ConversationMemory] Scoped ask: the question goes without earlier turns", category: .retrieval)
            return (promptForGeneration: question, requiresCitations: requiresCitations)
        }
        // Inject conversational history to support follow-up questions
        // e.g. "What is it?" uses history to resolve "it"
        let history = chatHistory(for: selectedId)

        // Only drop the last message if it matches the current question (avoid duplicating)
        // or if we know for sure ChatScreen persisted it. Safest is to check content match.
        let lastMsg = history.last
        let dropsCurrent =
            lastMsg?.content.trimmingCharacters(in: .whitespacesAndNewlines)
            == question.trimmingCharacters(in: .whitespacesAndNewlines)

        // No refused or failed answer, and nothing from before the library's documents last changed (5.8,
        // `ConversationContextRules`).
        let documentsChangedAt = LibraryDocumentChanges.shared.changedAt(selectedId)
        let previousMessages =
            ConversationContextRules.usableEarlierMessages(
                Array(history.dropLast(dropsCurrent ? 1 : 0)), documentsChangedAt: documentsChangedAt
            )
            .suffix(4)  // Keep last 4 turns (2 User, 2 Assistant)

        // Use ConversationMemoryService for enhanced context if enabled
        let useConversationMemory = settingsStore?.enableConversationMemory ?? true
        var historyContext = ""

        if #available(iOS 26.0, *), useConversationMemory {
            // Get intelligent memory context with summarization
            // DYNAMIC: Pass question for semantic relevance scoring and adaptive budgeting
            let memoryContext = ConversationMemoryService.shared.contextInjection(
                for: selectedId, query: question, documentsChangedAt: documentsChangedAt)
            if !memoryContext.isEmpty {
                historyContext =
                    Self.earlierTurnsFraming + Self.withoutHeadingMarks(memoryContext) + "\nCURRENT QUESTION: "
                Log.debug(
                    "[ConversationMemory] Injected memory context (\(memoryContext.count) chars)",
                    category: .retrieval)
            }
        }

        // Fallback to simple history if memory service didn't provide context
        if historyContext.isEmpty, !previousMessages.isEmpty {
            historyContext =
                Self.earlierTurnsFraming
                + previousMessages.map {
                    let role = $0.role == .user ? "User" : "Assistant"
                    // Truncate long history items to preserve token budget for RAG context
                    let content = $0.content.replacingOccurrences(of: "\n", with: " ")
                    let truncated = content.count > 300 ? String(content.prefix(300)) + "..." : content
                    return "\(role): \(truncated)"
                }.joined(separator: "\n") + "\n\nCURRENT QUESTION: "
        }

        // System prompt already contains citation and format instructions
        // Don't add conflicting instructions that cause overly brief responses
        let promptForGeneration: String = historyContext + question
        return (promptForGeneration: promptForGeneration, requiresCitations: requiresCitations)
    }

    /// Step 6 (chain gate): decides whether the developer-forced reasoning chain runs.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func decideReasoningChain(
        initialQueryProfile: QueryProfile, qualityMode: RAGQualityMode, useEvidenceFirstMode: Bool, isTrivial: Bool,
        bestRetrievalSim: Float, contextSize: Int, includedRetrievedChunks: [RetrievedChunk]
    ) -> (useReasoningChain: Bool, standardComplexity: QueryComplexityResult, reasoningTraceForMetadata: [String]?) {
        // Track reasoning trace from chained sessions (for UI display)
        var reasoningTraceForMetadata: [String]? = nil

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // REASONING CHAIN: Developer override only in Standard pipeline.
        // Deep Think/Maximum use the agentic path (returned early at L4022).
        // This code path is only reachable when forceReasoningChain is ON,
        // which lets developers test multi-session reasoning from Standard mode.
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        let forceChain = settingsStore?.forceReasoningChain ?? false
        let standardComplexity = initialQueryProfile.reasoningComplexity
        let useReasoningChain: Bool = {
            // Only use for Apple Foundation Models (reasoning chain uses FM-specific features)
            guard llmService is AppleFoundationLLMService else { return false }

            // Standard stays single-pass unless a developer explicitly forces chaining.
            guard forceChain else { return false }
            guard qualityMode.canonical == .standard else { return false }

            Log.info("[RAG] Reasoning chain FORCED via settings", category: .pipeline)

            // Skip if evidence is weak (Evidence-First mode handles this)
            guard !useEvidenceFirstMode else { return false }

            // Skip trivial queries - they don't benefit from multi-session
            guard !isTrivial else { return false }

            guard standardComplexity.complexity != .simple else { return false }

            // Need some retrieval quality
            guard bestRetrievalSim >= 0.30 else { return false }

            // Need some context to benefit from chaining
            guard contextSize > 900 else { return false }

            // Need enough evidence to distribute across sessions
            guard includedRetrievedChunks.count >= 3 else { return false }

            return true
        }()
        return (
            useReasoningChain: useReasoningChain, standardComplexity: standardComplexity,
            reasoningTraceForMetadata: reasoningTraceForMetadata
        )
    }

    /// Step 6 (telemetry): measures the generation time and emits the 'Response generated' events.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func emitGenerationTelemetry(
        generationStartTime: Date, responseText: String, llmResponse: LLMResponse, selectedName: String,
        selectedId: UUID
    ) -> (generationTime: TimeInterval, responseWordCount: Int) {
        let generationTime = Date().timeIntervalSince(generationStartTime)
        let responseWordCount = wordCount(of: responseText)
        TelemetryCenter.emit(
            .generation,
            title: "Response generated",
            metadata: [
                "model": llmService.modelName,
                "tokens": "\(llmResponse.tokensGenerated)",
                "container": selectedName,
                "containerId": selectedId.uuidString,
                "words": "\(responseWordCount)",
                "characters": "\(responseText.count)",
            ],
            duration: generationTime
        )

        emitThinkingEvent(
            .generation,
            title: "Answer composed",
            detail: "\(llmResponse.tokensGenerated) tokens in \(String(format: "%.2f", generationTime))s"
        )
        return (generationTime: generationTime, responseWordCount: responseWordCount)
    }

    /// Step 6g (log): logs the model, timing, length and token rate of the generated answer.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func logGeneratedResponse(
        generationTime: TimeInterval, responseText: String, responseWordCount: Int, llmResponse: LLMResponse
    ) {
        Log.info("✓ Response generated", category: .llm)
        Log.info("  Model: \(llmService.modelName)", category: .llm)
        Log.info(
            "  Generation time: \(String(format: "%.2f", generationTime))s",
            category: .performance
        )

        // Access response text safely
        Log.debug("  Response length: \(responseText.count) chars", category: .llm)
        #if DEBUG
            // Development builds record the answer's opening so a run can be reviewed from the trace; the question is
            // already in "Query received". Release builds never write it.
            Log.debug(
                "  Response text: \(String(responseText.prefix(400)).replacingOccurrences(of: "\n", with: " ⏎ "))",
                category: .llm)
        #endif
        Log.debug("  Words: \(responseWordCount)", category: .llm)

        if llmResponse.tokensGenerated > 0 {
            Log.debug("  Tokens: \(llmResponse.tokensGenerated)", category: .llm)
            if let tps = llmResponse.tokensPerSecond {
                Log.debug(
                    "  Speed: \(String(format: "%.1f", tps)) tokens/sec",
                    category: .performance
                )
            }
        }
    }

    /// Step 8: calibrates confidence and logs and emits the pipeline completion.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func calibrateConfidenceAndLogCompletion(
        pipelineStartTime: Date, question: String, answerIntent: AnswerIntent, qualityMode: RAGQualityMode,
        generationRetrievedChunks: [RetrievedChunk], verificationResult: RAGVerificationResult?, confidenceScore: Float,
        expansionTime: TimeInterval, embeddingTime: TimeInterval, retrievalTime: TimeInterval, rerankTime: TimeInterval,
        mmrTime: TimeInterval, verificationTime: TimeInterval, generationTime: TimeInterval, selectedName: String,
        selectedId: UUID
    ) {
        // Step 8: Package results
        let pipelineTotalTime = Date().timeIntervalSince(pipelineStartTime)

        // Step 8.1: Calibrated Confidence (AppleRAG §7)
        // P(correct) = σ(α*s_max + β*m + γ*log(1+n_evidence) - δ)
        let confidencePolicy = ConfidencePolicyService.policy(
            for: question,
            answerIntent: answerIntent,
            qualityMode: qualityMode
        )
        let calibrationService = ConfidenceCalibrationService(
            params: confidencePolicy.calibrationParameters,
            abstentionThreshold: confidencePolicy.calibrationAbstentionThreshold,
            touchyThreshold: confidencePolicy.calibrationTouchyThreshold
        )
        let calibratedConfidence = calibrationService.calibrate(
            chunks: generationRetrievedChunks,
            verification: verificationResult,
            isTouchyQuery: confidencePolicy.isTouchyQuery
        )
        Log.info(
            "📊 Calibrated confidence: \(String(format: "%.1f", calibratedConfidence.probability * 100))% (\(calibratedConfidence.level.rawValue))",
            category: .pipeline
        )

        // Emit calibrated confidence thinking event
        emitThinkingEvent(
            .confidence,
            title: "Confidence: \(calibratedConfidence.level.rawValue)",
            detail: "\(String(format: "%.0f", calibratedConfidence.probability * 100))% P(correct)"
        )

        // Pipeline Trace: Completion summary
        Log.pipelineComplete(
            totalDuration: pipelineTotalTime,
            chunksRetrieved: generationRetrievedChunks.count,
            tokensUsed: nil,
            confidence: Double(confidenceScore)
        )

        Log.box(
            "ENHANCED PIPELINE COMPLETE ✓",
            level: .info,
            category: .pipeline,
            content: [
                "Total time: \(String(format: "%.2f", pipelineTotalTime))s",
                "  - Query Expansion: \(String(format: "%.0f", expansionTime * 1000))ms",
                "  - Embedding: \(String(format: "%.0f", embeddingTime * 1000))ms",
                "  - Hybrid Retrieval: \(String(format: "%.0f", retrievalTime * 1000))ms",
                "  - Re-ranking: \(String(format: "%.0f", rerankTime * 1000))ms",
                "  - MMR Diversification: \(String(format: "%.0f", mmrTime * 1000))ms",
                "  - Quality Assessment: <1ms",
                "  - Verification Gates: \(String(format: "%.0f", verificationTime * 1000))ms",
                "  - Generation: \(String(format: "%.2f", generationTime))s",
            ]
        )
        TelemetryCenter.emit(
            .system,
            title: "Query complete",
            metadata: [
                "duration": String(format: "%.2f", pipelineTotalTime),
                "chunks": "\(generationRetrievedChunks.count)",
                "container": selectedName,
                "containerId": selectedId.uuidString,
            ],
            duration: pipelineTotalTime
        )
    }

    /// `gatingDecision` marked as a refusal (`ConversationContextRules.refusedToken`) when the answer refuses and no
    /// gate recorded it (5.8, 2026-11-16): Standard's not-found text, the planner's abstention, a guardrail that cut the
    /// answer off, or the model refusing in its own words. Through 5.8's first builds these went back into the next
    /// prompts and the query rewriter as answers. Unchanged otherwise; Standard and Deep Think both call it.
    nonisolated static func markingUngatedRefusal(
        _ gatingDecision: String?, answer: String, cutOffByGuardrail: Bool, refused: Bool = false
    ) -> String? {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let refuses =
            refused || cutOffByGuardrail || trimmed == notFoundAnswer
            || trimmed == plannerAbstention.trimmingCharacters(in: .whitespacesAndNewlines)
            || ConversationContextRules.refusesInItsOwnWords(trimmed)
        return refuses ? ConversationContextRules.markingRefusal(gatingDecision) : gatingDecision
    }

    /// Step 9 (gating): builds the gating summary, final warnings and the structured answer.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func summarizeGatingAndWarnings(
        acceptanceOverride: Bool, lenient: Bool, verificationResult: RAGVerificationResult?, qualityWarnings: [String],
        responseText: String, confidenceScore: Float, generationRetrievedChunks: [RetrievedChunk],
        answerIntent: AnswerIntent, llmResponse: LLMResponse, reasoningTraceForMetadata: [String]?,
        allowUngroundedFallback: Bool
    ) -> (
        finalResponseText: String, structuredAnswer: StructuredAnswer, gatingSummary: String?, finalWarnings: [String],
        finalConfidenceScore: Float
    ) {
        // Step 9: Create response metadata
        var gatingSummary: String? =
            acceptanceOverride
            ? "acceptance_override" : lenient ? "lenient" : nil

        // Append verification result to gating summary (only if gates were run)
        if let vResult = verificationResult {
            // One builder for every mode (5.8): it also names a gate that could not judge (`not_checked:`).
            let verifySummary = Self.verificationSummary(for: vResult)
            gatingSummary = gatingSummary.map { "\($0),\(verifySummary)" } ?? verifySummary
        } else {
            // Verification gates were skipped
            gatingSummary = gatingSummary.map { "\($0),verification_skipped" } ?? "verification_skipped"
        }

        // Include verification warnings in quality warnings (only if gates were run)
        var finalWarnings = qualityWarnings
        if let vResult = verificationResult, !vResult.passed {
            for gateResult in vResult.gateResults where !gateResult.passed {
                finalWarnings.append("Verification \(gateResult.gate.rawValue): \(gateResult.details)")
            }
        }

        // Generate structured answer for rich UI rendering (AppleRAG §6)
        var finalResponseText = responseText
        var finalConfidenceScore = confidenceScore
        var structuredAnswer = StructuredAnswer.from(
            response: responseText,
            retrievedChunks: generationRetrievedChunks,
            answerIntent: answerIntent,
            verificationResult: verificationResult,
            structuredGeneration: llmResponse.structuredRAGGeneration,
            loops: reasoningTraceForMetadata?.count ?? 1,
            allowUngroundedFallback: allowUngroundedFallback
        )
        return (
            finalResponseText: finalResponseText, structuredAnswer: structuredAnswer, gatingSummary: gatingSummary,
            finalWarnings: finalWarnings, finalConfidenceScore: finalConfidenceScore
        )
    }

    /// Step 9 (response): builds the response metadata and the RAGResponse and logs the total time.
    /// Moved unchanged from `queryInternal` on 2026-11-06 (`BenchmarkRuns/2026-11-06-decomposition`).
    func buildStandardResponse(
        llmResponse: LLMResponse, retrievalTime: TimeInterval, retrievalConfig: RetrievalConfig, gatingSummary: String?,
        embeddingProviderId: String, qualityMode: RAGQualityMode, question: String,
        reasoningTraceForMetadata: [String]?, runtimeContext: QueryRuntimeContext, generationContext: String,
        finalResponseText: String, structuredAnswer: StructuredAnswer, ragQueryValue: RAGQuery,
        generationRetrievedChunks: [RetrievedChunk], finalConfidenceScore: Float, finalWarnings: [String],
        pipelineStartTime: Date
    ) -> RAGResponse {
        let metadata = ResponseMetadata(
            timeToFirstToken: llmResponse.timeToFirstToken,
            totalGenerationTime: llmResponse.totalTime,
            tokensGenerated: llmResponse.tokensGenerated,
            tokensPerSecond: llmResponse.tokensPerSecond,
            modelUsed: llmResponse.modelName ?? llmService.modelName,
            retrievalTime: retrievalTime,
            retrievalConfigSummary: retrievalConfig.summary,
            gatingDecision: gatingSummary,
            toolCallsMade: llmResponse.toolCallsMade,
            embeddingProvider: embeddingProviderId,
            usedAgenticMode: false,  // Single-pass mode
            qualityModeName: qualityMode.displayName,
            originalQuery: question,  // For "Go Deeper" re-query
            reasoningTrace: reasoningTraceForMetadata,  // Chained session insights
            executionRoute: llmResponse.executionReceipt?.route ?? runtimeContext.executionRoute,
            tokenBudget: ResponseMetadata.TokenBudget(
                totalLimit: runtimeContext.tokenBudget.totalLimit,
                systemPrompt: runtimeContext.tokenBudget.systemPrompt,
                retrievedContext: FoundationModelTokenBudget.estimateTokens(
                    for: generationContext,
                    isAppleFMOnDevice: runtimeContext.inferenceConfig.executionContext == .onDeviceOnly),
                generation: llmResponse.tokensGenerated,
                remaining: runtimeContext.tokenBudget.totalLimit - runtimeContext.tokenBudget.systemPrompt
                    - FoundationModelTokenBudget.estimateTokens(
                        for: generationContext,
                        isAppleFMOnDevice: runtimeContext.inferenceConfig.executionContext == .onDeviceOnly)
                    - llmResponse.tokensGenerated
            ),
            executionReceipt: llmResponse.executionReceipt
        )

        let displayResponseText = resolvedDisplayResponse(
            fallback: finalResponseText,
            structuredAnswer: structuredAnswer
        )

        // Log structured answer summary
        Log.debug(
            "[StructuredAnswer] type=\(structuredAnswer.answerType.rawValue), claims=\(structuredAnswer.claims.count), evidence=\(structuredAnswer.evidence.count), gaps=\(structuredAnswer.missing.count)",
            category: .pipeline
        )

        let response = RAGResponse(
            queryId: ragQueryValue.id,
            retrievedChunks: generationRetrievedChunks,
            generatedResponse: displayResponseText,
            metadata: metadata,
            confidenceScore: finalConfidenceScore,
            qualityWarnings: finalWarnings,
            structuredAnswer: structuredAnswer
        )

        let totalTime = Date().timeIntervalSince(pipelineStartTime)
        Log.info(
            "✅ Enhanced RAG pipeline complete in \(String(format: "%.2f", totalTime))s",
            category: .pipeline
        )
        return response
    }

}

/// `[S#]` labels for a streamed answer that came back with none (5.8).
///
/// On the owner's iPhone 8 of 28 Standard answers from 2026-11-07 to 11-12 had no inline citation
/// ("Missing citations; preserving streamed response"): a streamed answer cannot be asked again without replacing
/// text the person has already read, so `retryForMissingCitations` kept it as it was. This adds labels without a
/// model call and without changing a word: each sentence gets the label of the passage in the model's own context
/// that holds every number in it (read as values by `NumericValueExtractor`, the numeric gate's matcher) and a share
/// of its words, and a sentence no passage clearly supports gets none. Passage headers (file names, pages, similarity)
/// and the context's closing "Cite only sources" line are not passage text. Sentences that deny something, table
/// rows and code are left bare. The labels are read from the context the model was given, so they resolve as a label
/// the model wrote would.
nonisolated enum CitationAttribution {
    /// A sentence with numbers needs them all in one passage and this share of its words there.
    static let overlapWithNumbers = 0.3
    /// A sentence without numbers needs this share of its words in one passage, and at least `minimumSharedWords`.
    static let overlapWithoutNumbers = 0.6
    static let minimumSharedWords = 3

    struct Result: Equatable, Sendable {
        let text: String
        let sentences: Int
        let attached: Int
    }

    /// The context's passages by label, header lines left out. A label counts only the first time it starts a line
    /// and, when the context names its range ("Cite only sources S1 to S5."), only inside it: a reference list in a
    /// paper that starts lines "[S1] Smith 2020" stays text of the passage it is in.
    static func passages(in context: String) -> [Int: String] {
        let bound = context.firstMatch(of: /Cite only sources S1 to S(\d+)/).flatMap { Int($0.output.1) }
        var starts: [(label: Int, range: Range<String.Index>)] = []
        var seen = Set<Int>()
        for match in context.matches(of: /(?m)^\[S(\d+)\]/) {
            guard let label = Int(match.output.1), label > 0, bound.map({ label <= $0 }) ?? true,
                seen.insert(label).inserted
            else { continue }
            starts.append((label, match.range))
        }
        var result: [Int: String] = [:]
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1].range.lowerBound : context.endIndex
            result[start.label] = body(of: String(context[start.range.upperBound..<end]))
        }
        return result
    }

    /// A passage's text without its header: the full form's "source p.4 • sim 0.734" line, a section tag
    /// "[Results]", a "(file.pdf)" prefix, a "source.pdf p.4" line, and the closing "Cite only sources" line.
    static func body(of block: String) -> String {
        var lines = block.components(separatedBy: "\n")
        lines.removeAll { $0.trimmingCharacters(in: .whitespaces).hasPrefix("Cite only sources") }
        guard var first = lines.first else { return "" }
        if first.contains(" • sim ") {
            lines.removeFirst()
            return lines.joined(separator: "\n")
        }
        first = first.replacing(/^(\s*\[[^\]]*\])+/, with: "")
        first = first.replacing(/^\s*\([^)]*\)\s*/, with: "")
        if lines.count > 1, first.count < 160,
            first.trimmingCharacters(in: .whitespaces).wholeMatch(of: /.*\.[A-Za-z0-9]{2,5}( p\.\d+)?/) != nil
        {
            first = ""
        }
        lines[0] = first
        return lines.joined(separator: "\n")
    }

    /// The answer with a label after each sentence one passage clearly supports. An answer that already has a label
    /// is returned unchanged.
    static func attach(to answer: String, context: String) -> Result {
        let sources = passages(in: context)
        guard !sources.isEmpty, answer.firstMatch(of: /\[S\d+/) == nil else {
            return Result(text: answer, sentences: 0, attached: 0)
        }
        let labels = sources.keys.sorted()
        let sourceWords = sources.mapValues(words(in:))
        let sourceEvidence = sources.mapValues { NumericValueExtractor.evidence(from: [$0]) }
        let skipped = tableAndCodeRanges(in: answer)
        var insertions: [(String.Index, Int)] = []
        var sentences = 0
        answer.enumerateSubstrings(in: answer.startIndex..., options: .bySentences) { sentence, range, _, _ in
            guard let sentence, !skipped.contains(where: { $0.overlaps(range) }) else { return }
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !denies(trimmed) else { return }
            let sentenceWords = words(in: trimmed)
            let mentions = NumericValueExtractor.mentions(inAnswer: trimmed)
            guard sentenceWords.count >= 4 || (!mentions.isEmpty && sentenceWords.count >= 2) else { return }
            sentences += 1
            var best: (label: Int, overlap: Double)?
            for label in labels {
                guard let evidence = sourceEvidence[label],
                    mentions.allSatisfy({ NumericValueExtractor.isSupported($0, by: evidence) })
                else { continue }
                let shared = sentenceWords.intersection(sourceWords[label] ?? []).count
                let overlap = Double(shared) / Double(max(1, sentenceWords.count))
                let enough =
                    mentions.isEmpty
                    ? overlap >= overlapWithoutNumbers && shared >= minimumSharedWords
                    : overlap >= overlapWithNumbers
                if enough, overlap > (best?.overlap ?? -1) { best = (label, overlap) }
            }
            if let best { insertions.append((insertionPoint(in: answer, sentence: range), best.label)) }
        }
        var text = answer
        for (index, label) in insertions.sorted(by: { $0.0 > $1.0 }) {
            text.insert(contentsOf: " [S\(label)]", at: index)
        }
        return Result(text: text, sentences: sentences, attached: insertions.count)
    }

    /// A sentence that says something is not so ("does not", "no", "never") is not credited to a passage that holds
    /// its words.
    static func denies(_ sentence: String) -> Bool {
        let padded = " " + sentence.lowercased().replacing(/[^a-z']+/, with: " ") + " "
        return [" not ", "n't ", " no ", " never ", " neither ", " nor ", " cannot ", " none "].contains {
            padded.contains($0)
        }
    }

    /// Lines of a Markdown table and of a fenced code block, where a label would break the layout.
    static func tableAndCodeRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var inFence = false
        text.enumerateSubstrings(in: text.startIndex..., options: .byLines) { line, range, _, _ in
            let trimmed = (line ?? "").trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                ranges.append(range)
            } else if inFence || trimmed.hasPrefix("|") {
                ranges.append(range)
            }
        }
        return ranges
    }

    /// Before the sentence's closing punctuation and any trailing space: "is 14.3 US gal [S1]." After it when the last
    /// word holds a period of its own ("7:00 a.m."), so an abbreviation keeps its period.
    private static func insertionPoint(in text: String, sentence range: Range<String.Index>) -> String.Index {
        var end = range.upperBound
        while end > range.lowerBound, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        let afterPunctuation = end
        while end > range.lowerBound, ".!?:;".contains(text[text.index(before: end)]) {
            end = text.index(before: end)
        }
        var wordStart = end
        while wordStart > range.lowerBound, !text[text.index(before: wordStart)].isWhitespace {
            wordStart = text.index(before: wordStart)
        }
        return text[wordStart..<end].contains(".") ? afterPunctuation : end
    }

    private static let stopwords: Set<String> = [
        "that", "this", "with", "from", "have", "were", "which", "their", "there", "these", "those", "into", "than",
        "then", "they", "been", "also", "such", "each", "only", "what", "when", "where", "while", "would", "could",
        "should", "about", "under", "over", "most", "more", "some", "other", "within", "between", "document",
        "documents", "excerpts", "provided", "according", "stated", "states", "given", "value", "values",
    ]

    static func words(in text: String) -> Set<String> {
        Set(
            text.lowercased().split { !$0.isLetter }.map(String.init)
                .filter { $0.count >= 4 && !stopwords.contains($0) })
    }
}
