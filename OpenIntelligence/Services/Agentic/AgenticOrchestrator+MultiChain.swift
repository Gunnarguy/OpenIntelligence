//
//  AgenticOrchestrator+MultiChain.swift
//  OpenIntelligence
//
//  Part of AgenticOrchestrator, moved unchanged from AgenticOrchestrator.swift on 2026-11-05 (5.8 split).
//  Holds the shared chain helpers: passage gathering for Maximum, chain and session prompts, insight extraction,
//  answer cleanup. The parallel per-cluster multi-chain path that gave the file its name had no caller and was
//  removed 2026-11-06; Maximum runs executeTrueUnlimitedReasoning (AgenticOrchestrator+Maximum.swift).
//

import Foundation
import os

extension AgenticOrchestrator {
    /// Gather ALL relevant chunks from the library for comprehensive multi-chain analysis
    /// This retrieves more chunks than the initial search to enable thorough cluster analysis
    func gatherAllRelevantChunks(
        query: String,
        initialChunks: [RetrievedChunk],
        ragService: RAGService,
        onDetailedEvent: (@Sendable (ThinkingEvent.Kind, String, String) async -> Void)? = nil
    ) async throws -> [RetrievedChunk] {
        Log.info("[MultiChain] Gathering comprehensive chunks for multi-chain analysis", category: .retrieval)

        await onDetailedEvent?(.agentic, "Maximum mode", "Gathering comprehensive evidence")

        // Start with initial chunks
        var allChunks = initialChunks

        // Get broader retrieval - up to 50 chunks for comprehensive coverage
        await onDetailedEvent?(.retrieval, "Broad search", "Expanding to 50 top chunks")
        let broadChunks = try await ragService.executeFullRetrievalPipeline(
            query: query,
            topK: 50,
            minSimilarity: RetrievalPolicyService.agenticMinSimilarity(for: qualityMode, stage: .coverageExpansion),
            qualityMode: qualityMode,
            onDetailedEvent: onDetailedEvent
        )

        // Merge unique chunks
        for chunk in broadChunks {
            if !allChunks.contains(where: { $0.chunk.id == chunk.chunk.id }) {
                allChunks.append(chunk)
            }
        }

        await onDetailedEvent?(.retrieval, "After broad search", "\(allChunks.count) unique chunks")

        // Also try some query variations to catch different aspects
        let queryVariations = generateQueryVariations(query: query)
        for (idx, variation) in queryVariations.prefix(3).enumerated() {  // Limit to 3 variations
            await onDetailedEvent?(.retrieval, "Variation \(idx + 1)/3", "\"\(variation.prefix(30))...\"")
            let variantChunks = try await ragService.executeFullRetrievalPipeline(
                query: variation,
                topK: 20,
                minSimilarity: RetrievalPolicyService.agenticMinSimilarity(for: qualityMode, stage: .queryVariation),
                qualityMode: qualityMode,
                onDetailedEvent: onDetailedEvent
            )
            for chunk in variantChunks {
                if !allChunks.contains(where: { $0.chunk.id == chunk.chunk.id }) {
                    allChunks.append(chunk)
                }
            }
        }

        await onDetailedEvent?(.retrieval, "Gathering complete", "\(allChunks.count) chunks for analysis")

        Log.info(
            "[MultiChain] Gathered \(allChunks.count) total chunks for multi-chain processing", category: .retrieval)
        return allChunks
    }

    /// Generate query variations to improve retrieval coverage
    private func generateQueryVariations(query: String) -> [String] {
        var variations: [String] = []

        // Extract key terms for variation
        let words = query.lowercased().split(separator: " ").map(String.init)
        let stopWords = Set(["what", "are", "the", "all", "of", "in", "is", "a", "an", "for", "to", "and", "or"])
        let keyTerms = words.filter { !stopWords.contains($0) && $0.count > 3 }

        // Create focused variations
        if keyTerms.count >= 2 {
            variations.append(keyTerms.prefix(3).joined(separator: " "))
            variations.append(keyTerms.suffix(3).joined(separator: " "))
        }

        // Add common research-oriented variations
        let researchPrefixes = ["findings about", "research on", "evidence for", "studies of"]
        if let mainTopic = keyTerms.first {
            for prefix in researchPrefixes.prefix(2) {
                variations.append("\(prefix) \(mainTopic)")
            }
        }

        return variations
    }

    /// Generate EXPANSION queries based on what FactBank has learned
    /// Uses unanswered sub-questions for GAP-AWARE retrieval
    /// This enables truly unlimited retrieval - we discover new search directions
    func generateExpansionQueries(
        originalQuery: String,
        factBank: FactBank
    ) -> [String] {
        var queries: [String] = []

        // PRIORITY 1: Use unanswered sub-questions directly
        // These are the GAPS we haven't filled yet
        for unanswered in factBank.unansweredQuestions.prefix(3) {
            // Combine original query topic with the gap
            let queryCore = originalQuery.split(separator: " ").suffix(4).joined(separator: " ")
            queries.append("\(queryCore) \(unanswered)")
        }

        // PRIORITY 2: Extract new entities from accumulated facts
        let factText = factBank.coreFacts.joined(separator: " ")
        let words = factText.lowercased().split(separator: " ").map(String.init)
        let factWords = Set(words.filter { $0.count > 4 })

        // Find NEW terms that appeared in facts but not original query
        let originalTerms = Set(originalQuery.lowercased().split(separator: " ").map(String.init))
        let newTerms = factWords.subtracting(originalTerms)
            .filter { term in
                !["about", "which", "these", "there", "their", "would", "could", "should", "found", "showed"].contains(
                    term)
            }

        // Build expansion queries from new terms (only if we have room)
        if queries.count < 4 {
            let topNewTerms = Array(newTerms.prefix(3))
            let originalCore = originalQuery.split(separator: " ").prefix(4).joined(separator: " ")
            for term in topNewTerms.prefix(4 - queries.count) {
                queries.append("\(originalCore) \(term)")
            }
        }

        // PRIORITY 3: Gap-filling queries for research completeness
        if queries.count < 5 {
            let gapPatterns = [
                "limitations of",
                "conflicting evidence",
                "alternative view",
            ]
            let queryCore = originalQuery.split(separator: " ").suffix(3).joined(separator: " ")
            for pattern in gapPatterns.prefix(5 - queries.count) {
                queries.append("\(pattern) \(queryCore)")
            }
        }

        Log.info(
            "[Expansion] Generated \(queries.count) queries: \(factBank.unansweredQuestions.count) gaps + new terms",
            category: .llm)
        return queries
    }

    /// Build prompt for a specific position in the reasoning chain.
    /// CRITICAL: The prompt INCLUDES the context (DOCUMENTS section).
    /// Do NOT pass context separately to generateWithProperConsent — that would double it.
    ///
    /// Token budget (4096 total):
    ///   System prompt: ~80 tokens
    ///   LLMService wrapper: ~30 tokens
    ///   Output (maxTokens): 500 tokens
    ///   Available for prompt: ~3486 tokens ≈ 4880 chars
    ///   Session 1 (no insights): context ≤ 4000 chars, prompt text ~300 chars
    ///   Session 2+ (with insights): context ≤ 2000 chars + insights ≤ 1500 chars + prompt ~300 chars

    /// One compact line naming what the chain still has not answered.
    ///
    /// Carried into each session prompt beside PRIOR FINDINGS. The prose summary says what was
    /// found and costs up to 1200 characters of a 3500 character budget; this says what is still
    /// missing and costs about eighty. It is the difference between telling a session what has been
    /// read and telling it what to go and look for.
    ///
    /// Returns nil when the decomposition produced nothing or everything is answered, so no budget
    /// is spent saying "nothing outstanding".
    func evidenceStateLine(_ factBank: FactBank) -> String? {
        let total = factBank.subQuestions.count
        guard total > 0 else { return nil }
        let open = factBank.unansweredQuestions
        guard !open.isEmpty else { return nil }
        let answered = total - open.count
        let listed = open.prefix(3).joined(separator: "; ")
        return "STILL UNANSWERED (\(answered)/\(total) covered): \(listed)"
    }

    func buildChainPrompt(
        sessionIndex: Int,
        sessionCount: Int,
        query: String,
        context: String,
        previousInsights: [String],
        maxInsightLength: Int,
        sessionObjective: String? = nil,
        evidenceState: String? = nil,
        wholeChunkContext: Bool = false
    ) -> (prompt: String, systemPrompt: String) {
        // FIXED: Reduced insight budget from 2500 to 1200 chars.
        // With context doubling fix, real budget is:
        //   4096 tokens - 80 (system) - 30 (wrapper) - 500 (output) = 3486 tokens ≈ 4880 chars
        //   Session 1: 4000 chars context + 300 prompt = 4300 (fits)
        //   Session 2+: 2200 context + 1200 insights + 300 prompt = 3700 (fits)
        let maxInsightSummaryChars = 1200

        let insightSummary: String
        if previousInsights.isEmpty {
            insightSummary = ""
        } else {
            // For sessions with insights, provide a CONCISE summary of findings so far.
            // Don't dump the full text — just the key answer and supporting details.
            let rawSummary =
                "PRIOR FINDINGS:\n"
                + previousInsights.enumerated()
                .map { "[\($0.offset + 1)] \(truncateAtSentenceBoundary($0.element, limit: 400))" }
                .joined(separator: "\n")

            if rawSummary.count > maxInsightSummaryChars {
                insightSummary = truncateAtSentenceBoundary(rawSummary, limit: maxInsightSummaryChars)
                Log.debug(
                    "[ReasoningChain] Truncated insight summary from \(rawSummary.count) to \(maxInsightSummaryChars) chars",
                    category: .llm)
            } else {
                insightSummary = rawSummary
            }
        }

        // A structured statement of what is still open, carried alongside the prose.
        //
        // PRIOR FINDINGS is free text and it degrades: device captures show it decaying into
        // "[S1] contains a section titled" and, twice, into the session's own system prompt. It
        // also costs up to 1200 of a 3500 character budget. The FactBank already knows precisely
        // which sub-questions remain unanswered, and saying so costs about eighty characters and
        // cannot rot into filler. It tells the session what to hunt rather than what was found.
        let evidenceStateBlock = evidenceState.map { "\($0)\n" } ?? ""

        let objectiveBlock =
            sessionObjective.map {
                """
                SESSION OBJECTIVE:
                \($0)

                """
            } ?? ""

        // Context budget: session 1 gets full context, later sessions share with insights.
        // A whole-chunk context was sized in tokens against the live window before it got here
        // (`SessionEvidencePlan`), so it is not cut again by characters.
        let contextForPrompt =
            wholeChunkContext
            ? context
            : (previousInsights.isEmpty ? String(context.prefix(4000)) : String(context.prefix(2200)))

        switch sessionIndex {
        case 0:
            // SESSION 1: Extract ALL relevant information from documents
            // CRITICAL: Don't say "find THE answer" — questions can have multiple parts.
            // "What does pressing the button do?" might have 5+ answers (record, stop, connect, reset, etc.)
            let systemPrompt =
                "You are a document analysis assistant. Extract all relevant information from the provided documents in clear, detailed prose. Write in complete sentences and natural paragraphs."
            let prompt = """
                QUESTION: \(query)

                \(objectiveBlock)DOCUMENTS:
                \(contextForPrompt)

                Write a detailed answer using the information found in these documents.
                Include every relevant detail, value, specification, and procedure.
                Write in complete sentences and natural paragraphs — not just bullet points.
                Use bullet points only for actual lists of items (like steps or specifications).
                Cite each fact with the [S#] label of the passage it came from, written exactly as it is labeled above.
                """
            return (prompt, systemPrompt)

        case 1:
            // SESSION 2: Add NEW details not yet covered
            let systemPrompt =
                "You are a document analyst. Write ONLY new details from these documents. Never restate prior findings."
            let prompt = """
                QUESTION: \(query)

                \(evidenceStateBlock)\(insightSummary)
                \(objectiveBlock)ADDITIONAL DOCUMENTS:
                \(contextForPrompt)

                Using these additional documents, write ONLY new details about: "\(query)"
                Do NOT repeat or rephrase anything from prior findings above.
                Focus exclusively on details, values, or procedures NOT already covered.
                Write in complete sentences and full paragraphs. Cite each fact with the [S#] label of the passage it came from, written exactly as it is labeled above.
                """
            return (prompt, systemPrompt)

        case sessionCount - 1:
            // FINAL SESSION: Clean synthesis of ALL accumulated findings
            let systemPrompt =
                "Combine all research findings into one comprehensive, well-written answer. Write in detailed prose with complete sentences and natural paragraphs. Use ### headers to organize sections. Use **bold** sparingly for key terms only."
            let prompt = """
                QUESTION: \(query)

                \(evidenceStateBlock)\(insightSummary)
                \(objectiveBlock)DOCUMENTS:
                \(contextForPrompt)

                Write a comprehensive answer to: "\(query)"
                Combine ALL findings into detailed, flowing prose.
                Use ### section headers to organize topics. Use **bold** sparingly for key terms only.
                Write in complete sentences and full paragraphs — not just bullet lists.
                Use bullet points only for actual sequential steps or specification lists.
                Include every relevant detail found. Cite each fact with the [S#] label of the passage it came from, written exactly as it is labeled above.
                """
            return (prompt, systemPrompt)

        default:
            // MIDDLE SESSIONS: Enrich and expand on prior findings with new document evidence
            // CRITICAL: Frame as ENRICHMENT, not just "find new stuff".
            // Apple FM tends to give up and say "No new information" when asked only for novelty.
            // Instead, ask it to ADD DEPTH and DETAIL using the new documents as evidence.
            // But also explicitly tell it NOT to repeat prior findings verbatim to avoid dedup waste.
            // Phrasing note: an earlier version asked for "NEW details", and the
            // on-device model answered with `{ "document_analysis": { "new_details":
            // [ ... ` — inventing a schema whose key mirrored the instruction. The
            // wording below avoids naming a field, and the output format is stated
            // outright rather than implied.
            let systemPrompt =
                "You are a document analyst. Describe what these documents add beyond the prior findings. Do not repeat what was already found. Reply with plain prose only — never JSON, key-value pairs, or tool-call syntax."
            let prompt = """
                QUESTION: \(query)

                \(evidenceStateBlock)\(insightSummary)
                \(objectiveBlock)ADDITIONAL DOCUMENTS:
                \(contextForPrompt)

                Using these additional documents, describe what they add about: "\(query)"
                Write details, values, procedures, or context from these documents that are NOT already in prior findings.
                Do NOT repeat or rephrase information already covered above.
                If the documents contain relevant details not yet mentioned, describe them thoroughly.
                Write in complete sentences and full paragraphs, as plain prose.
                Do not reply with JSON, field names, or any structured format. Cite each fact with the [S#] label of the passage it came from, written exactly as it is labeled above.
                """
            return (prompt, systemPrompt)
        }
    }

    func buildSessionObjective(
        query: String,
        factBank: FactBank,
        sessionIndex: Int,
        sessionCount: Int
    ) -> String? {
        guard sessionIndex > 0 else { return nil }

        let unanswered = Array(factBank.unansweredQuestions.prefix(3))

        if sessionIndex == sessionCount - 1 {
            if unanswered.isEmpty {
                return
                    "Synthesize only what is supported by the accumulated evidence. If any detail is still weakly supported, qualify it instead of guessing."
            }

            return
                "Before final synthesis, verify whether these remaining gaps are actually answered: \(unanswered.joined(separator: "; ")). If not, state that the documents do not fully resolve them instead of inferring beyond the evidence."
        }

        if unanswered.isEmpty {
            return
                "Pressure-test the current answer. Look for contradictions, missing qualifiers, numeric details, edge cases, and source-backed caveats instead of repeating the same summary."
        }

        return
            "Prioritize coverage for these unresolved sub-questions: \(unanswered.joined(separator: "; ")). Surface contradictions or missing evidence explicitly instead of repeating prior findings."
    }

    /// Extract insight from response - keep FULL content, just clean up formatting
    /// We want ALL the details the model found, not truncated snippets!
    func extractInsight(from text: String, maxLength: Int) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // If there's REASONING: → INSIGHT:, skip the reasoning part. Before the clean-up, which removes both headings.
        if let afterArrow = Self.afterReasoningArrow(result), afterArrow.count > 100 {
            result = afterArrow
        }

        // Clean up common LLM artifacts and markers, by the answer's own rule, which leaves "Air conditioning:" whole
        result = Self.removingLeakedMarkers(result)

        // Clean up again, for a heading that followed another
        result = Self.removingLeakedMarkers(result)

        // Remove empty lines and normalize whitespace
        result = result.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        // Only truncate if REALLY necessary (way over budget)
        // maxLength is now 1500-2500, so this is a safety valve not a bottleneck
        if result.count > maxLength {
            // Try to truncate at a sentence boundary
            let truncated = String(result.prefix(maxLength))
            if let lastPeriod = truncated.lastIndex(of: ".") {
                return String(truncated[...lastPeriod])
            }
            return truncated + "..."
        }

        return result
    }

    /// What follows the arrow of a "REASONING: ... → INSIGHT: ..." reply, or nil when the reply has neither heading. Any
    /// other arrow is the text's own: until 2026-12-24 "open Settings → Filter" lost every word before the arrow.
    nonisolated static func afterReasoningArrow(_ text: String) -> String? {
        let arrow: Range<String.Index>
        if let toInsight = text.range(of: #"→[\s#*_]*INSIGHT"#, options: .regularExpression) {
            arrow = toInsight.lowerBound..<text.index(after: toInsight.lowerBound)
        } else if text.range(of: #"^[\s#*_]*REASONING"#, options: .regularExpression) != nil,
            let first = text.range(of: "→")
        {
            arrow = first
        } else {
            return nil
        }
        return String(text[arrow.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The answer in a last session's reply, in full. Words go only when the reply is laid out under headings of the
    /// app's own. Until 2026-12-24 "answer:" anywhere, in any case, dropped every word before it, and "reasoning:" every
    /// word after it, so an answer that quoted a question and answer page lost its beginning. When it isn't clear whose
    /// heading it is, or the words to go name a passage the rest doesn't, they stay. Only the model's own working goes
    /// whatever it names.
    nonisolated static func extractFinalAnswer(from text: String) -> String {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let anyCase: String.CompareOptions = [.regularExpression, .caseInsensitive]
        /// Nil when nothing follows the heading, as in a reply cut off there.
        func after(_ heading: Range<String.Index>, keepingCited: Bool) -> String? {
            let answer = String(reply[heading.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty, !keepingCited || namesNoOther(reply[..<heading.lowerBound], than: answer) else { return nil }
            return withoutReasoningAfter(answer)
        }

        // A reply that opens with its working: the answer follows the first answer heading, on its own line or after a
        // sentence of the working. "Analysis" can be a document's own heading.
        let answer = #"[ \t#*_]*(?:(?:your|final|direct|comprehensive|your comprehensive) )?answer:[*_]*"#
        if let heading = reply.range(of: "^" + answer, options: anyCase),
            let found = after(heading, keepingCited: false)
        {
            return found
        }
        let later = #"(?:\n|[.!?\])*_]\s+|</think>\s*)"# + answer
        for (working, isAnalysis) in [("<think>|(?:reasoning|thinking|thought process)[*_]*:", false), ("analysis[*_]*:", true)] {
            guard reply.range(of: #"^[\s#*_]*(?:"# + working + ")", options: anyCase) != nil,
                let heading = reply.range(of: later, options: anyCase),
                let found = after(heading, keepingCited: isAnalysis)
            else { continue }
            return found
        }

        // The app's own wording, or a final answer, further in. A worksheet can print it too, once for each question,
        // and then it heads nothing.
        for own in [#"(?m)^[ \t#*_]*YOUR (?:COMPREHENSIVE )?ANSWER:[*_]*"#, #"(?m)^[ \t#*_]*(?i:final answer):[*_]*"#] {
            guard let heading = reply.range(of: own, options: .regularExpression),
                reply.range(of: own, options: .regularExpression, range: heading.upperBound..<reply.endIndex) == nil,
                let found = after(heading, keepingCited: true)
            else { continue }
            return found
        }

        // "REASONING: ... → INSIGHT: ...", when what follows is long enough to be the answer
        if let afterArrow = afterReasoningArrow(reply), afterArrow.count > 50 { return afterArrow }
        return withoutReasoningAfter(reply)
    }

    /// The text without a part headed REASONING, in capitals on a line of its own, after enough words to be the answer.
    /// Whole when another line has such a heading (the facts, reasoning and conclusion of a case brief are its own), and
    /// when that part names a passage the answer doesn't.
    nonisolated static func withoutReasoningAfter(_ text: String) -> String {
        guard let heading = text.range(of: #"(?m)^[ \t#*_]*REASONING:"#, options: .regularExpression) else { return text }
        let before = String(text[..<heading.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let otherHeading = #"(?m)^[ \t#*_]*[A-Z][A-Z ]{2,}:"#
        guard before.count > 50, before.range(of: otherHeading, options: .regularExpression) == nil,
            text.range(of: otherHeading, options: .regularExpression, range: heading.upperBound..<text.endIndex) == nil,
            namesNoOther(text[heading.upperBound...], than: before)
        else { return text }
        return before
    }

    /// Whether every passage the words name, as in "[S2]", is named in the kept text too.
    nonisolated private static func namesNoOther(_ words: Substring, than kept: String) -> Bool {
        var rest = words
        while let mark = rest.range(of: #"\[S\d+"#, options: .regularExpression) {
            let name = rest[mark]
            guard kept.contains(name + "]") || kept.contains(name + ",") else { return false }
            rest = rest[mark.upperBound...]
        }
        return true
    }

    /// Deduplicate a synthesized answer by removing repeated paragraphs/sections
    /// This catches cross-pass duplication that per-LLM-call dedup can't see.
    func deduplicateSynthesizedAnswer(_ text: String) -> String {
        // Split into paragraphs (sections separated by blank lines)
        let paragraphs = text.components(separatedBy: "\n\n").filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard paragraphs.count > 1 else { return text }

        var kept: [String] = []
        // By what a paragraph stands under: the same words under "Lease A:" and "Lease B:" are two facts (2026-12-24).
        var seenFingerprints: [String: Set<String>] = [:]
        // The whole paragraphs, by the same places.
        var seenWhole: [String: Set<String>] = [:]
        var place = AnswerTextCleanup.Place()
        var followsLabel = false

        for paragraph in paragraphs {
            let lines = paragraph.components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let above = lines.first.map { place.read($0) } ?? ""
            let outside = place.outside
            // A heading, a label or a list item would stand above the next line. Text doesn't.
            var next = place
            let isText = !followsLabel && next.read("text") == above
            for line in lines.dropFirst() { _ = place.read(line) }
            if let last = lines.last?.trimmingCharacters(in: .whitespacesAndNewlines) {
                followsLabel = (AnswerTextCleanup.headingLevel(last) ?? 0) >= 8
            }
            let seenHere = seenFingerprints[above, default: []]

            // Create a fingerprint: lowercased, stripped of formatting, first 120 chars
            let stripped =
                paragraph
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "*", with: "")
                .lowercased()
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            let fingerprint = String(stripped.prefix(120))
            let whole = stripped.replacingOccurrences(
                of: #"\s*"# + VerificationGateService.citationMarkerPattern, with: "",
                options: [.regularExpression, .caseInsensitive])
            // One from before a list or a label, written again after it, as `droppingRepeatedLines` has it. The place is
            // a guess here, so only the source labels may differ: another figure at the end is another fact.
            let isBack = isText && whole.count >= 20 && seenWhole[outside, default: []].contains(whole)

            // Check for near-duplicate: if >70% of fingerprint matches any seen
            var isDuplicate = false
            if isBack || seenHere.contains(fingerprint) {
                isDuplicate = true
            } else {
                // Check fuzzy match — paragraphs that start the same way
                for seen in seenHere {
                    let shorter = min(fingerprint.count, seen.count)
                    guard shorter > 40 else { continue }
                    let prefix1 = String(fingerprint.prefix(shorter))
                    let prefix2 = String(seen.prefix(shorter))
                    if prefix1 == prefix2 {
                        isDuplicate = true
                        break
                    }
                }
            }

            if !isDuplicate {
                kept.append(paragraph)
                seenFingerprints[above, default: []].insert(fingerprint)
                seenWhole[above, default: []].insert(whole)
            } else {
                Log.debug("[Synthesis] Removed duplicate paragraph: \(String(paragraph.prefix(80)))...", category: .llm)
            }
        }

        // Safety: if we removed more than 60%, keep the original
        if kept.count < paragraphs.count * 2 / 5 {
            Log.info(
                "[Synthesis] Dedup would remove \(paragraphs.count - kept.count)/\(paragraphs.count) paragraphs — aborting",
                category: .llm)
            return text
        }

        return kept.joined(separator: "\n\n")
    }

    /// Characters still available for the supplementary findings block.
    ///
    /// Budgeted against the **on-device** window even when synthesis may escalate to
    /// PCC. Under-using a 32K window costs nothing; over-filling a 4096 one costs the
    /// entire answer, and an On-Device selection makes the small window mandatory.
    /// Output tokens reserved for the final synthesis, and passed as `maxTokens`.
    ///
    /// Was 1500, which starved the input it was protecting. A device run reserved
    /// 1500 and the model used ~362, while the reservation squeezed the supplementary
    /// findings from 1554 characters down to 166 — 32 sessions' worth of insight
    /// compressed into two sentences. The answer showed it: Dopamine, Glutamate and
    /// GABA were written out fully and Serotonin got "Document [S2] mentions
    /// serotonin." before stopping, because there was nothing left to write from.
    ///
    /// 1000 tokens is ~1400 characters, comfortably above every answer observed
    /// (507, 599, 793), and returns ~700 characters to the evidence.
    static let synthesisOutputTokenReserve = 1000

    func supplementaryCharBudget(factContextChars: Int, queryChars: Int) -> Int {
        let window = FoundationModelTokenBudget.contextSize(isAppleFMOnDevice: true)
        let outputReserveTokens = Self.synthesisOutputTokenReserve
        let serviceOverheadTokens = 200  // system prompt + LLMService wrapper
        let instructionChars = 900  // the fixed instruction text below the findings

        let inputTokens = max(0, window - outputReserveTokens - serviceOverheadTokens)
        let inputChars = Int(Double(inputTokens) * Double(FoundationModelTokenBudget.onDeviceCharsPerToken))
        return max(0, inputChars - factContextChars - queryChars - instructionChars)
    }

    /// True when a session produced text that cannot serve as a reasoning insight.
    ///
    /// Shared by both reasoning loops on purpose. This check previously existed only
    /// in `executeReasoningChain`, so Maximum's loop — which tested nothing beyond
    /// `tokensGenerated == 0` — happily stored non-answers as findings.
    ///
    /// The request-for-input cases are the ones worth naming. A device run recorded
    /// sessions 16 and 17 as *"I need additional context to determine what specific
    /// controls or mechanisms are mentioned... Please provide"* and *"Could you
    /// please"*. There is no human in this loop to answer. The model has slipped into
    /// conversational mode, and its question then enters the fact bank as a finding.
    func isUnusableInsight(_ insight: String) -> Bool {
        let text = insight.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.count < 30 { return true }

        // Nothing learned.
        let nonAnswers = [
            "no new information", "no new details", "no additional information",
            "i can't assist", "i cannot assist", "no relevant information",
        ]
        // Addressed to a user who is not there.
        let requestsForInput = [
            "please provide", "could you please", "can you provide",
            "i need additional context", "additional context is needed",
            "please share", "please specify", "let me know if",
        ]
        if nonAnswers.contains(where: { text.contains($0) }) { return true }
        if requestsForInput.contains(where: { text.contains($0) }) { return true }
        if text.hasPrefix("i'm sorry") || text.hasPrefix("i am sorry") { return true }
        return false
    }

    /// Truncate at the last sentence boundary at or before `limit`.
    ///
    /// A raw `String.prefix(limit)` cuts mid-sentence. In the reasoning chain that
    /// is not cosmetic: `buildChainPrompt` places PRIOR FINDINGS in the middle of
    /// the prompt, so a mid-sentence cut hands the model a prompt that stops in the
    /// middle of a thought and then resumes with `SESSION OBJECTIVE:`. Sessions 6-8
    /// of a real Deep Think run responded by completing the *prompt* rather than
    /// answering it, echoing those section headers back as their insight.
    func truncateAtSentenceBoundary(_ text: String, limit: Int) -> String {
        guard text.count > limit, limit > 0 else { return text }
        let head = String(text.prefix(limit))
        // Prefer a sentence end; fall back to a line break, then a word break, so a
        // findings block never ends mid-word.
        let terminators: [Character] = [".", "!", "?"]
        if let idx = head.lastIndex(where: { terminators.contains($0) }) {
            return String(head[...idx])
        }
        if let idx = head.lastIndex(of: "\n") {
            return String(head[..<idx])
        }
        if let idx = head.lastIndex(of: " ") {
            return String(head[..<idx])
        }
        return head
    }

    /// Strip prompt scaffolding and fabricated structured output out of a session insight.
    ///
    /// Across three device runs the on-device model repeatedly wrapped otherwise good
    /// analysis in a JSON envelope it never closed:
    ///
    ///     tool_call: {tool_name: "extract_new_details", arguments: {...}}
    ///     { "tool_call_status": "completed", "new_details_found": [ ...
    ///     { "document_analysis": { "new_details": [ "The two-tier context window ...
    ///
    /// No such tool or schema exists in this codebase, and tools are explicitly
    /// disabled for chain sessions (`disableToolsForSession = true`). The invented
    /// key names track the prompt's own wording — "add NEW details" produced
    /// `new_details` — so the phrasing was priming a structured response. The prompts
    /// now ask for prose explicitly; this is the safety net for when that is ignored.
    ///
    /// The prose inside those envelopes was on-topic and correctly cited every time,
    /// so salvage it rather than throwing away the session's work. Left unsanitized
    /// it also cascades: a contaminated insight becomes the next session's PRIOR
    /// FINDINGS and teaches the next model the same shape.
    func stripPromptEchoAndToolNoise(from text: String, systemPrompt: String? = nil) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var strippedEnvelope = false

        // 0a. Drop a leading echo of this session's own instructions.
        //
        // Device evidence, 2026-08-13: two Deep Think sessions recorded
        //   "You are a document analyst. Describe what these documents add about:"
        // as their insight. That is the session's own role instruction, not a finding. It
        // survived every rule below because those hunt JSON, tool calls and markup, and this
        // came back as ordinary prose. It then became the next session's PRIOR FINDINGS and was
        // condensed into the final generation prompt, which is the cascade this function exists
        // to stop.
        //
        // Matched by token overlap against the real system prompt rather than by literal prefix,
        // because what returned was a paraphrase: the prompt says "add beyond the prior findings"
        // and the echo said "add about". Bounded to two leading sentences and to short ones, so a
        // genuine finding that happens to reuse the prompt's vocabulary cannot be eaten.
        if let systemPrompt, !systemPrompt.isEmpty {
            func meaningfulWords(_ text: String) -> Set<String> {
                Set(
                    text.lowercased()
                        .split(whereSeparator: { !$0.isLetter })
                        .map(String.init)
                        .filter { $0.count > 2 }
                )
            }
            let promptWords = meaningfulWords(systemPrompt)
            var stripped = 0
            while stripped < 2,
                let sentenceEnd = result.firstIndex(where: { $0 == "." || $0 == "\n" })
            {
                let head = meaningfulWords(String(result[..<sentenceEnd]))
                guard !head.isEmpty, head.count <= 24,
                    Double(head.intersection(promptWords).count) / Double(head.count) >= 0.7
                else { break }
                result = String(result[result.index(after: sentenceEnd)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                stripped += 1
            }
        }

        // 0. Strip model-markup wrappers before anything else. Device runs showed
        //    eight of twelve Maximum sessions producing an insight that opened with
        //    one of these, and none were caught by the JSON-envelope rules below:
        //
        //      <think> I need to determine what controls impulse responses…
        //      <tool_call name="document_analyst"> { "documents": [ "[S1] mentions…
        //      ```json { "extracted_receptors": [ …
        //
        //    `<think>` is emitted *unclosed* (zero `</think>` across every captured
        //    log), so removing the tag and keeping the prose is right — the text
        //    after it is genuine reasoning. `<tool_call …>` payloads likewise carry
        //    real cited material, so drop only the tag and let the envelope rules
        //    below salvage what follows.
        for tag in ["</think>", "<think>", "</tool_call>", "```json", "```"] {
            result = result.replacingOccurrences(of: tag, with: " ")
        }
        if let toolTag = try? NSRegularExpression(pattern: "<tool_call\\b[^>]*>", options: [.caseInsensitive]) {
            result = toolTag.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: " "
            )
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Drop a leading tool-call blob, through its closing brace.
        let toolCallPrefixes = ["tool_call:", "tool call:", "{\"tool_call", "{ \"tool_call"]
        if let marker = toolCallPrefixes.first(where: { result.lowercased().hasPrefix($0) }) {
            _ = marker
            if let close = result.lastIndex(of: "}") {
                result = String(result[result.index(after: close)...])
            } else if let newline = result.firstIndex(of: "\n") {
                result = String(result[result.index(after: newline)...])
            }
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
            strippedEnvelope = true
        }

        // 2. Drop a leading JSON key path such as `{ "document_analysis": { "new_details": [ "`.
        //    Matches nested `"key":` pairs and their opening braces/brackets, then the
        //    opening quote of the first string value, leaving the prose intact.
        let envelopePattern = "^[\\s\\{\\[]*(?:\"[A-Za-z_][A-Za-z0-9_ ]*\"\\s*:\\s*[\\s\\{\\[]*)+\"?"
        if let regex = try? NSRegularExpression(pattern: envelopePattern),
            let match = regex.firstMatch(in: result, range: NSRange(result.startIndex..., in: result)),
            match.range.length > 0,
            let range = Range(match.range, in: result)
        {
            result = String(result[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            strippedEnvelope = true
        }

        if strippedEnvelope {
            // Trailing closers the model did emit, and the stray quotes it used to
            // separate array elements mid-prose (`... [S3]. "The document specifies`).
            while let last = result.last, "\"]}".contains(last) {
                result = String(result.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            result = result.replacingOccurrences(of: "\", \"", with: " ")
            result = result.replacingOccurrences(of: ". \"", with: ". ")
        }

        // 3. Cut at any echoed prompt section header. These strings are emitted only
        //    by `buildChainPrompt`; a model reproducing one is quoting its input.
        let promptMarkers = ["SESSION OBJECTIVE:", "ADDITIONAL DOCUMENTS:", "PRIOR FINDINGS:"]
        for marker in promptMarkers {
            if let range = result.range(of: marker) {
                result = String(result[..<range.lowerBound])
            }
        }

        // 4. Drop a conversational lead-in ("Got it, here's a detailed breakdown of…:")
        //    so it does not consume budget as a PRIOR FINDINGS prefix downstream.
        let preambleStarters = [
            "got it", "sure,", "sure!", "certainly", "of course", "absolutely", "here's", "here is",
        ]
        if let firstLineEnd = result.firstIndex(where: { $0 == "\n" }) {
            let firstLine = String(result[..<firstLineEnd]).trimmingCharacters(in: .whitespaces)
            let lowered = firstLine.lowercased()
            if preambleStarters.contains(where: { lowered.hasPrefix($0) }), firstLine.count < 240 {
                result = String(result[result.index(after: firstLineEnd)...])
            }
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Clean up final answer by removing raw LLM markers and artifacts
    /// - Parameter isFinalAnswer: when false, skip substitutions that replace the
    ///   text with user-facing help copy. Intermediate reasoning insights must stay
    ///   as the model wrote them: a session that honestly reports "I could not find
    ///   X in these documents" is making a correct observation the chain needs, and
    ///   swapping it for "This information may be in an image, diagram, or table…"
    ///   both destroys that observation and asserts a cause nobody established. A
    ///   device run showed exactly this at session 12, after which the help text
    ///   entered the fact bank as a finding.
    /// The answer without "[S#]", the prompt's own placeholder copied as if it were a citation (5.8, 2026-11-19). On the
    /// owner's iPhone a Deep Think synthesis wrote "as documented in [S#], [S#], and [S#]" and then ran on into hundreds
    /// of "[S#]," before it stopped, and the answer showed them: the prompts say "Cite each fact with the [S#] label of
    /// the passage", and the small model copied the placeholder. A real label has a number ("[S3]"), so nothing a reader
    /// can open is lost; the "as documented in" that only led into placeholders goes with them.
    nonisolated static func removingPlaceholderCitations(_ text: String) -> String {
        guard text.range(of: #"\[\s*S\s*#\s*\]"#, options: [.regularExpression, .caseInsensitive]) != nil else { return text }
        let placeholder = #"\[\s*S\s*#\s*\]"#
        let run =
            #"(?i)\s*,?\s*(?:as\s+(?:documented|outlined|described|noted|shown|stated|explained|detailed|discussed)\s+in\s+)?"#
            + "(?:" + placeholder + #"(?:\s*,\s*(?:and\s+)?|\s+and\s+|\s*\/\s*)?)+"#
        var result = text.replacingOccurrences(of: run, with: "", options: .regularExpression)
        // A cut-off run at the end ("[S#], [") and spacing the removal left before punctuation.
        result = result.replacingOccurrences(of: #",?\s*\[\s*S?\s*#?\s*$"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"[ \t]+([.,;:!?])"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text without the headings of the app's own prompts. Only whole headings, in the prompts' capitals, at the
    /// start of a line. Until 2026-12-24 pieces of them were removed anywhere in any case, so "Warning:" was shown as
    /// "War", "Weight:" as "We" and "Diagnosis:" as "Diagno".
    nonisolated static func removingLeakedMarkers(_ text: String) -> String {
        let headings = [
            "REASONING", "INSIGHT", "ANALYSIS", "OBSERVATION", "CONCLUSION", "CONCLUSIONS", "REFERENCES", "ANSWER",
            "ADDITIONAL SPECIFIC DETAILS", "ADDITIONAL INSIGHTS", "NEW DETAILS", "SUPPORTING DOCUMENTS", "PROCEDURE",
            "SPECIAL CASES", "RESPONSIBILITIES AND TASKS", "SPECIAL NOTES", "YOUR COMPREHENSIVE ANSWER",
            "COMPREHENSIVE ANSWER", "DIRECT ANSWER", "Re Reasoning",
            // Cut-off forms that are no word of their own.
            "ASONING", "SONING", "ONING", "NSIGHT", "YSIS",
        ].joined(separator: "|")
        var result = text.replacingOccurrences(
            of: #"(?m)^[ \t]*(?:#{1,6}[ \t]*)?[*_]{0,3}(?:"# + headings + #"):[*_]{0,3}[ \t]*"#, with: "",
            options: .regularExpression)
        // "Answer:" before the whole answer labels nothing. Further in, it can be the document's own word.
        result = result.replacingOccurrences(
            of: #"^\s*[*_]{0,3}(?:(?:your )?comprehensive )?answer:[*_]{0,3}\s*"#, with: "",
            options: [.regularExpression, .caseInsensitive])
        for marker in [
            "[new details found]", "[additional specifics]",
            "*(Generation stopped. Something went wrong. Please try again.)*",
            "*(Generation stopped", "Please try again.)*",
        ] {
            result = result.replacingOccurrences(of: marker, with: "", options: .caseInsensitive)
        }
        return result
    }

    func cleanupFinalAnswer(_ text: String, isFinalAnswer: Bool = true) -> String {
        // Strip fabricated structured output before anything else looks at the text.
        // This was previously applied only to intermediate reasoning-chain insights,
        // so final answers were unprotected — and a Maximum device run returned this
        // as its entire answer after 50 sessions, 20,182 tokens, and 26 minutes:
        //
        //     { "neurotransmitters_linked_to_actions": [ "neurotransmitter": "dopamine", …
        //
        // 268 characters of unclosed JSON, and `citations=0/0` because a JSON blob
        // carries no [S#] markers for the verifier to check. `cleanupFinalAnswer` has
        // sixteen call sites and covers every path that produces a user-visible
        // answer, so this is the right place for the guard rather than each caller.
        var result = Self.removingPlaceholderCitations(stripPromptEchoAndToolNoise(from: text))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // Handle "NOT FOUND" responses gracefully
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // A model that reports it could not find something has *answered*. That answer
        // is grounded in the documents, often carries citations, and is exactly the
        // behaviour this app promises. Replacing it with boilerplate destroys all of
        // that, and a device run showed the cost precisely:
        //
        //     [Synthesis] Final answer: 385 chars from 20 insights
        //     user received: 216 chars of template
        //
        // A real synthesis built from 20 insights and 11 claims was discarded for text
        // that asserted the information "may be in an image, diagram, or table" —
        // a cause nobody established, and wrong for a text-indexed corpus — and which
        // read "about about" because the topic it was given already began with "about".
        //
        // So: never replace. Append a short suggestion only when the model's own
        // answer is too thin to stand on its own, and say nothing about why the
        // information is missing, because that is not known.
        let upperText = result.uppercased()
        let reportsNotFound =
            upperText.contains("NOT FOUND IN DOCUMENTS")
            || upperText.contains("DOCUMENTS DO NOT CONTAIN")
            || upperText.contains("COULDN'T FIND")
            || upperText.contains("COULD NOT FIND")
            || upperText.contains("NO INFORMATION FOUND")
            || upperText.contains("NOT AVAILABLE IN")
        if isFinalAnswer, reportsNotFound, result.count < 160 {
            return result
                + "\n\nYou could try rephrasing the question, checking the original document directly, or adding a document that covers this topic."
        }

        // Handle refusal/ethics responses that snuck through
        let refusalPatterns = [
            "I'm sorry, but I can't continue with that request",
            "I'm here to provide helpful and informative content",
            "adhering to ethical guidelines",
            "If you have any other questions or need assistance",
        ]
        for pattern in refusalPatterns {
            if text.contains(pattern) {
                // Strip the refusal, keep any actual content
                result = result.replacingOccurrences(of: pattern, with: "")
            }
        }

        // Remove all reasoning/insight markers
        result = Self.removingLeakedMarkers(result)

        // NOTE: Markdown formatting (headers, lists, code fences) is now preserved
        // MarkdownText renders full block-level markdown as of v1.2

        // Remove lines that are just leaked prompt structure markers (single words like "Reasoning:" with no content)
        let promptLeakPatterns = [
            "reasoning", "insight", "analysis", "observation", "conclusion",
            "reasons", "new details", "additional", "procedure", "special cases",
            "executive summary", "key findings", "your comprehensive answer",
        ]
        result = result.components(separatedBy: .newlines)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces).lowercased()
                // Keep empty lines (they separate blocks)
                guard !trimmed.isEmpty else { return true }
                // Filter out lines that are JUST a leaked prompt marker (no real content)
                for pattern in promptLeakPatterns {
                    if trimmed == pattern || trimmed == pattern + ":" {
                        return false
                    }
                }
                return true
            }
            .joined(separator: "\n")

        // Collapse multiple blank lines into single
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }

        // Repair malformed URLs — fix spaces, encoding issues so links actually work
        result = repairMalformedURLs(result)

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Repair malformed URLs in LLM output so links are tappable and correct.
    /// Fixes: spaces within URLs, missing percent-encoding, whitespace before TLDs.
    /// Preserves valid markdown links and bare URLs. The rule for one address is `RAGService`'s: through 5.9 a copy here
    /// took the bracket off ".../wiki/Torque_(physics)" and the full stop off the sentence (2026-12-24).
    private func repairMalformedURLs(_ text: String) -> String {
        var result = text

        // 1. Fix markdown links [text](broken url) — repair the URL portion
        if let markdownLinkRegex = try? NSRegularExpression(
            pattern: #"\[([^\]]+)\]\((https?://(?:[^()]|\([^()]*\))*)\)"#,
            options: []
        ) {
            let nsRange = NSRange(result.startIndex..., in: result)
            let matches = markdownLinkRegex.matches(in: result, options: [], range: nsRange)
            for match in matches.reversed() {
                guard let fullRange = Range(match.range, in: result),
                    let labelRange = Range(match.range(at: 1), in: result),
                    let urlRange = Range(match.range(at: 2), in: result)
                else { continue }
                let label = String(result[labelRange])
                let rawURL = String(result[urlRange])
                let fixed = RAGService.repairURL(rawURL)
                result.replaceSubrange(fullRange, with: "[\(label)](\(fixed))")
            }
        }

        // 2. Fix bare URLs (not inside markdown link syntax)
        if let bareURLRegex = try? NSRegularExpression(
            pattern: #"(?<!\()https?://\S+"#,
            options: []
        ) {
            let nsRange = NSRange(result.startIndex..., in: result)
            let matches = bareURLRegex.matches(in: result, options: [], range: nsRange)
            for match in matches.reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                let (address, marks) = RAGService.splittingSentenceMarks(from: String(result[range]))
                result.replaceSubrange(range, with: RAGService.repairURL(address) + marks)
            }
        }

        return result
    }

    /// Parse confidence score from text
    func parseConfidence(from text: String) -> Float? {
        // Look for patterns like "confidence: 85" or "85%"
        let patterns = [
            #"confidence[:\s]+(\d+)"#,
            #"(\d+)%\s*confidence"#,
            #"(\d+)/100"#,
        ]

        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                let numRange = Range(match.range(at: 1), in: text),
                let value = Float(text[numRange])
            {
                return value > 1 ? value / 100 : value
            }
        }

        return nil
    }

    /// Description of what each session focuses on
    func sessionPromptDescription(_ index: Int, _ total: Int) -> String {
        switch index {
        case 0: return "Initial Analysis"
        case total - 1: return "Final Synthesis"
        case 1: return "Pattern Recognition"
        default: return "Deepening Understanding"
        }
    }
}
