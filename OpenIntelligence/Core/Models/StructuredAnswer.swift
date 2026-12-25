//
//  StructuredAnswer.swift
//  OpenIntelligence
//
//  Created Feb 2026 – AppleRAG Spec Implementation
//
//  Structured answer format per AppleRAG spec §6.
//  Every answer outputs a structured object with evidence tracing.
//
//  This enables:
//  - 100% evidence traceability (every claim cites evidence_ids)
//  - Explicit uncertainty (refuse flag, missing fields)
//  - Verification-friendly format (claims can be validated)
//

import Foundation
import NaturalLanguage

private struct StructuredAnswerRenderableClaim {
    let claim: String
    let citations: [String]
    let verdict: StructuredAnswer.Claim.VerificationVerdict?
}

// MARK: - Structured Answer (AppleRAG §6)

/// Structured answer output per AppleRAG spec §6.
/// Every answer is decomposed into claims with explicit evidence citations.
nonisolated struct StructuredAnswer: Codable, Sendable {
    /// Whether the system refused to answer (insufficient evidence)
    let refuse: Bool

    /// The answer intent that was detected
    let answerType: AnswerType

    /// The final answer string (may be extractive span or synthesized)
    let answer: String

    /// Individual claims with evidence citations
    let claims: [Claim]

    /// Evidence passages used to support claims
    let evidence: [Evidence]

    /// Information that was requested but not found in corpus
    let missing: [String]

    /// Debug information for diagnostics
    let debug: DebugInfo

    /// Answer types matching AppleRAG intents
    enum AnswerType: String, Codable, Sendable {
        case lookup
        case tableLookup = "table_lookup"
        case procedure
        case compare
        case summarize
        case investigate
        case compute
        case refused
        case findings  // Research/author discovery queries
    }

    /// Individual claim with evidence citation
    struct Claim: Codable, Sendable {
        enum VerificationVerdict: String, Codable, Sendable {
            case supported
            case partial
            case unsupported
        }

        /// The claim text
        let claim: String

        /// Evidence IDs supporting this claim (chunk IDs)
        let evidenceIds: [String]

        /// Confidence in this claim (0.0-1.0)
        let confidence: Float

        /// Whether this claim was directly extracted vs synthesized
        let isExtracted: Bool

        /// Per-claim verification verdict from Gate B when available
        let verificationVerdict: VerificationVerdict?

        /// Short explanation of the claim-level verification outcome
        let verificationDetails: String?

        private enum CodingKeys: String, CodingKey {
            case claim
            case evidenceIds = "evidence_ids"
            case confidence
            case isExtracted = "is_extracted"
            case verificationVerdict = "verification_verdict"
            case verificationDetails = "verification_details"
        }
    }

    /// Evidence passage with source reference
    struct Evidence: Codable, Sendable {
        /// Unique evidence ID (chunk ID)
        let evidenceId: String

        /// Page number if available
        let page: Int?

        /// Quote from source (max 240 chars per spec)
        let quote: String

        /// Document name for display
        let documentName: String?

        /// Section path for context
        let sectionPath: [String]?

        private enum CodingKeys: String, CodingKey {
            case evidenceId = "evidence_id"
            case page
            case quote
            case documentName = "document_name"
            case sectionPath = "section_path"
        }
    }

    /// Debug information for diagnostics
    struct DebugInfo: Codable, Sendable {
        /// Top rerank score
        let topScore: Float

        /// Number of retrieval loops performed
        let loops: Int

        /// Answer intent detected
        let intent: String

        /// Verification gate results
        let gateResults: [String: Bool]?

        /// Time taken for answer generation (ms)
        let generationTimeMs: Int?

        private enum CodingKeys: String, CodingKey {
            case topScore = "top_score"
            case loops
            case intent
            case gateResults = "gate_results"
            case generationTimeMs = "generation_time_ms"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case refuse
        case answerType = "answer_type"
        case answer
        case claims
        case evidence
        case missing
        case debug
    }
}

// MARK: - Builder

extension StructuredAnswer {
    /// Builder for constructing structured answers incrementally
    nonisolated final class Builder {
        private var refuse: Bool = false
        private var answerType: AnswerType = .lookup
        private var answer: String = ""
        private var claims: [Claim] = []
        private var evidence: [Evidence] = []
        private var missing: [String] = []
        private var topScore: Float = 0
        private var loops: Int = 1
        private var intent: String = "lookup"
        private var gateResults: [String: Bool]?
        private var generationTimeMs: Int?

        func setRefuse(_ refuse: Bool) -> Builder {
            self.refuse = refuse
            if refuse { self.answerType = .refused }
            return self
        }

        func setAnswerType(_ type: AnswerType) -> Builder {
            self.answerType = type
            self.intent = type.rawValue
            return self
        }

        func setAnswer(_ answer: String) -> Builder {
            self.answer = answer
            return self
        }

        func addClaim(
            _ text: String,
            evidenceIds: [String],
            confidence: Float,
            isExtracted: Bool = true,
            verificationVerdict: Claim.VerificationVerdict? = nil,
            verificationDetails: String? = nil
        ) -> Builder {
            claims.append(Claim(
                claim: text,
                evidenceIds: evidenceIds,
                confidence: confidence,
                isExtracted: isExtracted,
                verificationVerdict: verificationVerdict,
                verificationDetails: verificationDetails
            ))
            return self
        }

        func addEvidence(id: String, page: Int?, quote: String, documentName: String?, sectionPath: [String]?) -> Builder {
            // Truncate quote to 240 chars per spec
            let truncatedQuote = quote.count > 240 ? String(quote.prefix(237)) + "..." : quote
            evidence.append(Evidence(
                evidenceId: id,
                page: page,
                quote: truncatedQuote,
                documentName: documentName,
                sectionPath: sectionPath
            ))
            return self
        }

        func addMissing(_ item: String) -> Builder {
            missing.append(item)
            return self
        }

        func setTopScore(_ score: Float) -> Builder {
            self.topScore = score
            return self
        }

        func setLoops(_ loops: Int) -> Builder {
            self.loops = loops
            return self
        }

        func setGateResults(_ results: [String: Bool]) -> Builder {
            self.gateResults = results
            return self
        }

        func setGenerationTime(_ ms: Int) -> Builder {
            self.generationTimeMs = ms
            return self
        }

        func build() -> StructuredAnswer {
            let uniqueMissing = missing.reduce(into: [String]()) { partial, item in
                if !partial.contains(item) {
                    partial.append(item)
                }
            }

            return StructuredAnswer(
                refuse: refuse,
                answerType: answerType,
                answer: answer,
                claims: claims,
                evidence: evidence,
                missing: uniqueMissing,
                debug: DebugInfo(
                    topScore: topScore,
                    loops: loops,
                    intent: intent,
                    gateResults: gateResults,
                    generationTimeMs: generationTimeMs
                )
            )
        }
    }

    /// Create a refusal response
    nonisolated static func refusal(
        reason: String,
        missing: [String] = [],
        topScore: Float = 0,
        loops: Int = 1,
        retrievedChunks: [RetrievedChunk] = [],
        verificationResult: RAGVerificationResult? = nil
    ) -> StructuredAnswer {
        let builder = Builder()
            .setRefuse(true)
            .setAnswer(reason)
            .setTopScore(topScore)
            .setLoops(loops)

        for item in missing.map(cleanClaimText).filter({ !$0.isEmpty }) {
            _ = builder.addMissing(item)
        }

        addEvidenceEntries(from: retrievedChunks, fallback: [], to: builder)
        applyVerification(verificationResult, to: builder)
        return builder.build()
    }
}

// MARK: - Conversion from RAGResponse

extension StructuredAnswer {
    nonisolated func updatingAnswer(_ updatedAnswer: String) -> StructuredAnswer {
        StructuredAnswer(
            refuse: refuse,
            answerType: answerType,
            answer: updatedAnswer,
            claims: claims,
            evidence: evidence,
            missing: missing,
            debug: debug
        )
    }

    nonisolated private static let claimStopWords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "by", "for", "from", "how", "in", "is", "it",
        "of", "on", "or", "that", "the", "this", "to", "was", "were", "what", "when", "where", "with"
    ]

    /// Convert a RAGResponse to StructuredAnswer format
    /// This bridges the existing response format to the AppleRAG spec format
    nonisolated static func from(
        response: String,
        retrievedChunks: [RetrievedChunk],
        answerIntent: AnswerIntent,
        verificationResult: RAGVerificationResult?,
        structuredGeneration: StructuredRAGGeneration? = nil,
        loops: Int = 1,
        includeInlineCitations: Bool = true,
        allowUngroundedFallback: Bool = false
    ) -> StructuredAnswer {
        let trimmedResponse = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedResponse.isEmpty else {
            return .refusal(
                reason: "The response was empty.",
                topScore: retrievedChunks.first?.similarityScore ?? 0,
                loops: loops,
                retrievedChunks: retrievedChunks,
                verificationResult: verificationResult
            )
        }

        if let structuredGeneration {
            return buildFromStructuredGeneration(
                response: trimmedResponse,
                retrievedChunks: retrievedChunks,
                answerIntent: answerIntent,
                verificationResult: verificationResult,
                structuredGeneration: structuredGeneration,
                loops: loops,
                includeInlineCitations: includeInlineCitations,
                allowUngroundedFallback: allowUngroundedFallback
            )
        }

        let answerText = trimmedResponse

        let builder = Builder()
            .setAnswerType(AnswerType(rawValue: answerIntent.rawValue) ?? .lookup)
            .setAnswer(answerText)
            .setLoops(loops)

        let topScore = retrievedChunks.first?.similarityScore ?? 0
        _ = builder.setTopScore(topScore)

        // Headings go before the cut to six, so a heading among the first six doesn't cost a claim (review, 2026-10-18).
        let candidateClaims: [StructuredRAGClaim]
        if let structuredGeneration, !structuredGeneration.claims.isEmpty {
            candidateClaims = structuredGeneration.claims
        } else {
            candidateClaims = extractClaims(from: answerText, answerIntent: answerIntent).map {
                StructuredRAGClaim(
                    claim: $0,
                    citations: [],
                    isExtracted: false
                )
            }
        }
        let claims = Array(droppingHeadings(candidateClaims, of: answerText).prefix(6))

        var selectedEvidence: [RetrievedChunk] = []
        var claimsByEvidence: [UUID: [String]] = [:]

        for claim in claims {
            let citedChunks = citedEvidence(for: claim.citations, in: retrievedChunks)
            let supportingChunks = citedChunks.isEmpty
                ? supportingEvidence(for: claim.claim, in: retrievedChunks)
                : citedChunks
            let evidenceIds = supportingChunks.map { $0.chunk.id.uuidString }
            for chunk in supportingChunks { claimsByEvidence[chunk.chunk.id, default: []].append(claim.claim) }
            let extractionConfidence = confidence(for: claim.claim, evidence: supportingChunks)
            let structuredConfidence = Float(structuredGeneration?.confidence ?? 0) / 100.0
            let claimConfidence = citedChunks.isEmpty
                ? extractionConfidence
                : min(1.0, max(0.2, (extractionConfidence * 0.7) + (structuredConfidence * 0.3)))
            let isExtracted = claim.isExtracted || isExtractiveClaim(
                claim.claim,
                evidence: supportingChunks,
                answerIntent: answerIntent
            )
            let verification = claimVerification(for: claim.claim, in: verificationResult)
            let adjustedClaimConfidence = calibratedClaimConfidence(claimConfidence, verification: verification)

            if evidenceIds.isEmpty {
                _ = builder.addMissing(noSupportGap(claim.claim))
            }

            _ = builder.addClaim(
                claim.claim,
                evidenceIds: evidenceIds,
                confidence: adjustedClaimConfidence,
                isExtracted: isExtracted,
                verificationVerdict: verification.map { mapVerificationVerdict($0.verdict) },
                verificationDetails: verification?.details
            )

            var seenEvidenceIds = Set(selectedEvidence.map { $0.chunk.id })
            for chunk in supportingChunks where !seenEvidenceIds.contains(chunk.chunk.id) {
                seenEvidenceIds.insert(chunk.chunk.id)
                selectedEvidence.append(chunk)
            }
        }

        if selectedEvidence.isEmpty {
            selectedEvidence = Array(retrievedChunks.prefix(3))
        }

        var seenPoolIds1 = Set<UUID>()
        let evidencePool = (selectedEvidence + retrievedChunks).reduce(into: [RetrievedChunk]()) { partial, chunk in
            if seenPoolIds1.insert(chunk.chunk.id).inserted {
                partial.append(chunk)
            }
        }

        for chunk in evidencePool.prefix(12) {  // Max 12 per spec
            let quoteSource = chunk.chunk.contextText
            _ = builder.addEvidence(
                id: chunk.chunk.id.uuidString,
                page: chunk.chunk.metadata.pageNumber,
                quote: quote(from: quoteSource, supporting: claimsByEvidence[chunk.chunk.id] ?? []),
                documentName: chunk.sourceDocument.isEmpty ? nil : chunk.sourceDocument,
                sectionPath: chunk.chunk.metadata.sectionPath
            )
        }

        applyVerification(verificationResult, to: builder)

        return sanitizeForVerification(
            builder.build(),
            answerIntent: answerIntent,
            verificationResult: verificationResult,
            includeInlineCitations: includeInlineCitations,
            allowUngroundedFallback: allowUngroundedFallback
        )
    }

    nonisolated private static func buildFromStructuredGeneration(
        response: String,
        retrievedChunks: [RetrievedChunk],
        answerIntent: AnswerIntent,
        verificationResult: RAGVerificationResult?,
        structuredGeneration: StructuredRAGGeneration,
        loops: Int,
        includeInlineCitations: Bool,
        allowUngroundedFallback: Bool
    ) -> StructuredAnswer {
        let preferredAnswer = structuredGeneration.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let answerText = preferredAnswer.isEmpty ? response : preferredAnswer

        let builder = Builder()
            .setAnswerType(AnswerType(rawValue: answerIntent.rawValue) ?? .lookup)
            .setAnswer(answerText)
            .setLoops(loops)

        _ = builder.setTopScore(retrievedChunks.first?.similarityScore ?? 0)

        let normalizedClaims: [StructuredRAGClaim] = {
            let candidates = structuredGeneration.claims.compactMap { claim -> StructuredRAGClaim? in
                let claimText = cleanClaimText(claim.claim)
                guard !claimText.isEmpty else { return nil }
                return StructuredRAGClaim(
                    claim: claimText,
                    citations: claim.citations,
                    isExtracted: claim.isExtracted
                )
            }
            .filter { !isQuestionLikeClaim($0.claim) }
            let headings = VerificationGateService.headingLines(in: answerText)
            var claims = candidates.filter { !headings.contains(VerificationGateService.headingKey($0.claim)) }
            if claims.isEmpty, !candidates.isEmpty {
                // Every structured claim is one of the answer's headings. The answer's own sentences are listed, which
                // are what Gate B checks then, and the headings only when it has none (second review, 2026-10-18).
                // Each keeps the sources its line cites, or it read as a claim missing its citation (third review).
                let cited = citationsBySentence(in: answerText)
                let sentences = extractClaims(from: answerText, answerIntent: answerIntent)
                    .filter { !headings.contains(VerificationGateService.headingKey($0)) }
                    .map { StructuredRAGClaim(claim: $0, citations: cited[normalizeForMatch($0)] ?? [], isExtracted: false) }
                claims = sentences.isEmpty ? candidates : sentences
            }

            if claims.isEmpty {
                return [StructuredRAGClaim(
                    claim: answerText,
                    citations: structuredGeneration.citations,
                    isExtracted: answerIntent.isExtractiveFirst
                )]
            }

            return Array(claims.prefix(6))
        }()

        let structuredConfidence = min(1.0, max(0.0, Float(structuredGeneration.confidence) / 100.0))
        var selectedEvidence: [RetrievedChunk] = []
        var claimsByEvidence: [UUID: [String]] = [:]

        appendUnique(
            citedEvidence(for: structuredGeneration.citations, in: retrievedChunks),
            to: &selectedEvidence
        )

        for claim in normalizedClaims {
            let citedChunks = citedEvidence(for: claim.citations, in: retrievedChunks)
            let supportingChunks = citedChunks.isEmpty
                ? supportingEvidence(for: claim.claim, in: retrievedChunks)
                : citedChunks
            let evidenceIds = supportingChunks.map { $0.chunk.id.uuidString }
            for chunk in supportingChunks { claimsByEvidence[chunk.chunk.id, default: []].append(claim.claim) }
            let evidenceConfidence = confidence(for: claim.claim, evidence: supportingChunks)

            let claimConfidence: Float
            if !claim.citations.isEmpty && !citedChunks.isEmpty {
                claimConfidence = min(1.0, max(0.25, (evidenceConfidence * 0.6) + (structuredConfidence * 0.4)))
            } else if !claim.citations.isEmpty {
                claimConfidence = min(0.55, max(0.2, evidenceConfidence))
                _ = builder.addMissing(unresolvedCitationGap(claim.claim))
            } else if !supportingChunks.isEmpty {
                claimConfidence = min(0.6, max(0.2, (evidenceConfidence * 0.7) + (structuredConfidence * 0.3)))
                _ = builder.addMissing(missingCitationGap(claim.claim))
            } else {
                claimConfidence = min(0.35, max(0.15, structuredConfidence * 0.5))
                _ = builder.addMissing(noSupportGap(claim.claim))
            }

            let verification = claimVerification(for: claim.claim, in: verificationResult)
            let adjustedClaimConfidence = calibratedClaimConfidence(claimConfidence, verification: verification)

            _ = builder.addClaim(
                claim.claim,
                evidenceIds: evidenceIds,
                confidence: adjustedClaimConfidence,
                isExtracted: claim.isExtracted || isExtractiveClaim(
                    claim.claim,
                    evidence: supportingChunks,
                    answerIntent: answerIntent
                ),
                verificationVerdict: verification.map { mapVerificationVerdict($0.verdict) },
                verificationDetails: verification?.details
            )

            appendUnique(supportingChunks, to: &selectedEvidence)
        }

        if selectedEvidence.isEmpty {
            appendUnique(Array(retrievedChunks.prefix(3)), to: &selectedEvidence)
        }

        addEvidenceEntries(
            from: selectedEvidence, fallback: retrievedChunks, claimsByEvidence: claimsByEvidence, to: builder)
        applyVerification(verificationResult, to: builder)
        return sanitizeForVerification(
            builder.build(),
            answerIntent: answerIntent,
            verificationResult: verificationResult,
            includeInlineCitations: includeInlineCitations,
            allowUngroundedFallback: allowUngroundedFallback
        )
    }

    nonisolated private static func extractClaims(from response: String, answerIntent: AnswerIntent) -> [String] {
        let lines = response
            .components(separatedBy: .newlines)
            .map { cleanClaimText($0) }
            .filter { !$0.isEmpty }

        let bulletClaims = lines.compactMap { line -> String? in
            let isBullet = line.hasPrefix("- ") || line.hasPrefix("• ") || line.range(of: #"^\d+[\.)]\s+"#, options: .regularExpression) != nil
            guard isBullet else { return nil }
            return cleanClaimText(line.replacingOccurrences(of: #"^([-•]\s+|\d+[\.)]\s+)"#, with: "", options: .regularExpression))
        }

        let filteredBulletClaims = uniqueClaims(bulletClaims).filter { !isQuestionLikeClaim($0) }

        // Not cut to six here (5.7): the caller cuts after taking out the answer's headings (review, 2026-10-18).
        if filteredBulletClaims.count >= 2 {
            return filteredBulletClaims
        }

        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = response
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: response.startIndex..<response.endIndex) { range, _ in
            // A list's dash or bullet is not part of a sentence read from a one-item list (5.7). It stays in
            // `cleanClaimText`, because the list above is found by its dashes after each line is cleaned.
            let sentence = cleanClaimText(String(response[range]))
                .replacingOccurrences(of: #"^[-\u2022]\s+"#, with: "", options: .regularExpression)
            if sentence.count >= minimumClaimLength(for: answerIntent) {
                sentences.append(sentence)
            }
            return true
        }

        let extracted = uniqueClaims(sentences).filter { !isQuestionLikeClaim($0) }
        if !extracted.isEmpty {
            return extracted
        }

        return [cleanClaimText(response)]
    }

    nonisolated private static func supportingEvidence(for claim: String, in retrievedChunks: [RetrievedChunk]) -> [RetrievedChunk] {
        let claimTokens = keywordTokens(from: claim)

        let scored = retrievedChunks.map { chunk -> (RetrievedChunk, Float) in
            let content = chunk.chunk.contextText
            let contentTokens = keywordTokens(from: content)
            let overlapCount = claimTokens.intersection(contentTokens).count
            let overlapScore = claimTokens.isEmpty ? 0 : Float(overlapCount) / Float(max(claimTokens.count, 1))
            let normalizedClaim = normalizeForMatch(claim)
            let normalizedContent = normalizeForMatch(content)
            let directMatch = !normalizedClaim.isEmpty && normalizedContent.contains(normalizedClaim)
            let directBoost: Float = directMatch ? 1.0 : 0.0
            let score = max(directBoost, min(1.0, (chunk.similarityScore * 0.35) + (overlapScore * 0.65)))
            return (chunk, score)
        }

        let filtered = scored
            .filter { $0.1 >= 0.18 }
            .sorted { lhs, rhs in
                if lhs.1 == rhs.1 {
                    return lhs.0.similarityScore > rhs.0.similarityScore
                }
                return lhs.1 > rhs.1
            }

        return Array(filtered.prefix(3).map { $0.0 })
    }

    nonisolated private static func citedEvidence(for citations: [String], in retrievedChunks: [RetrievedChunk]) -> [RetrievedChunk] {
        let resolved = citations.compactMap { citation -> RetrievedChunk? in
            guard let index = citationIndex(from: citation), retrievedChunks.indices.contains(index) else {
                return nil
            }
            return retrievedChunks[index]
        }

        var seenResolvedIds = Set<UUID>()
        return resolved.reduce(into: [RetrievedChunk]()) { partial, chunk in
            if seenResolvedIds.insert(chunk.chunk.id).inserted {
                partial.append(chunk)
            }
        }
    }

    nonisolated private static func confidence(for claim: String, evidence: [RetrievedChunk]) -> Float {
        guard !evidence.isEmpty else { return 0.15 }
        let topEvidence = evidence[0]
        let content = topEvidence.chunk.contextText
        let claimTokens = keywordTokens(from: claim)
        let contentTokens = keywordTokens(from: content)
        let overlap = claimTokens.isEmpty ? 0 : Float(claimTokens.intersection(contentTokens).count) / Float(max(claimTokens.count, 1))
        return min(1.0, max(0.2, (topEvidence.similarityScore * 0.5) + (overlap * 0.5)))
    }

    nonisolated private static func isExtractiveClaim(_ claim: String, evidence: [RetrievedChunk], answerIntent: AnswerIntent) -> Bool {
        guard answerIntent.isExtractiveFirst else { return false }
        let normalizedClaim = normalizeForMatch(claim)
        guard !normalizedClaim.isEmpty else { return false }
        return evidence.contains { chunk in
            let content = chunk.chunk.contextText
            return normalizeForMatch(content).contains(normalizedClaim)
        }
    }

    nonisolated private static func minimumClaimLength(for answerIntent: AnswerIntent) -> Int {
        StructuredAnswerParsing.minimumClaimLength(for: answerIntent)
    }

    nonisolated private static func keywordTokens(from text: String) -> Set<String> {
        Set(
            text.lowercased()
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
                .filter { $0.count > 2 && !claimStopWords.contains($0) }
        )
    }

    nonisolated private static func cleanClaimText(_ text: String) -> String {
        // A range of citations is read as one, with the word that led to it, as Gate B reads it: "are present in [S1]
        // through [S15]." is "are present." (`VerificationGateService.collapsingCitationRanges`, 5.7).
        let cleaned = VerificationGateService.collapsingCitationRanges(text)
            // A run of citations after an abbreviation's full stop and before the sentence's own keeps one of them:
            // "11:00 a.m. [S2]." is "11:00 a.m." (review, 2026-10-18), and so it does after a bold or an italic that ends
            // there: "by **9:00 a.m.** [S9]." read "by 9:00 a.m.." in Fact Check (demo copy of 3a9fcb8, 2026-10-20).
            .replacingOccurrences(of: #"\.(\*{1,3})?"# + citationRun + #"\s*\."#, with: ".$1", options: .regularExpression)
            // A comma, semicolon or colon a citation leaves before the sentence's last mark goes with it: "is
            // refundable, [S1]." is "is refundable." (second review, 2026-10-18).
            .replacingOccurrences(
                of: #"\s*[,;:]"# + citationRun + #"(?=\s*[.!?](?:\s|\*|$))"#, with: "", options: .regularExpression)
            // A run of citations goes with the space before it where a mark, a dash, a slash, an ellipsis, a space or
            // the end follows: "an emergency [S1]." read "an emergency ." in Fact Check (demo copy of 9c0d1dd,
            // 2026-10-18), and "the 5th [S1], [S2]." is "the 5th.". Before anything else it leaves one space. Nothing
            // else in the claim is touched, so "8000..8100" and an ellipsis stay as written (two reviews, 2026-10-18).
            .replacingOccurrences(
                of: citationRun + #"(?=[\s.,;:!?)\]*_"'\u201D\u2019\u2014\u2013\u2026/]|$)"#, with: "",
                options: .regularExpression)
            .replacingOccurrences(of: citationRun, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^#{1,6}\s*"#, with: "", options: .regularExpression)
            // Parentheses left with nothing in them: "(in [S2]\u2013[S4])" (review, 2026-10-20).
            .replacingOccurrences(of: #"\s*\(\s*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            // The same with no citation: "by **9:00 a.m.**." keeps the abbreviation's full stop alone (5.7).
            .replacingOccurrences(of: #"\.(\*{1,3})\s*\.(?=\s|$)"#, with: ".$1", options: .regularExpression)
        return withoutUnpairedBold(cleaned)
    }

    /// A claim quoted in Information Gaps: tidied as Fact Check tidies a claim, without bold markers (the line is drawn
    /// as plain text, and one quoting Gate B's claim showed them), and cut at the last word that fits in `limit`
    /// characters, with an ellipsis (5.7). The cut at 72 characters read "...about painting a bedroo" (demo copy of
    /// 3a9fcb8, 2026-10-20).
    nonisolated static func gapQuote(_ text: String, limit: Int = 72) -> String {
        let claim = cleanClaimText(text).replacingOccurrences(
            of: #"(?<![\p{L}\p{N}])\*\*|\*\*(?![\p{L}\p{N}])"#, with: "", options: .regularExpression)
        guard claim.count > limit else { return claim }
        let cut = claim.index(claim.startIndex, offsetBy: limit)
        // A cut that lands on a space keeps the word that ends there (review, 2026-10-20).
        let end = claim[cut] == " " ? cut : (claim[..<cut].lastIndex(of: " ") ?? cut)
        return claim[..<end].trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")) + "\u{2026}"
    }

    /// The Information Gaps line for a claim the gates found no support for.
    nonisolated static func unsupportedClaimGap(_ claim: String) -> String {
        "Verification couldn't support claim: \(gapQuote(claim))"
    }

    /// The other three lines a claim can get, for its evidence and its citation.
    nonisolated static func noSupportGap(_ claim: String) -> String { "Support not found for: \(gapQuote(claim))" }
    nonisolated static func unresolvedCitationGap(_ claim: String) -> String {
        "Citation couldn't be resolved for: \(gapQuote(claim))"
    }
    nonisolated static func missingCitationGap(_ claim: String) -> String {
        "Claim missing citation: \(gapQuote(claim))"
    }

    /// `missing` without what the card already says (5.9.1): the lines that name a claim Fact Check lists as not found,
    /// matched as a claim is matched to its verdict, and in a refusal the reason its own text gives. `missing` itself
    /// keeps them: the SDK returns it as warnings, and its callers get no claims list.
    ///
    /// A line holds only the start of a long claim, so one that a claim with another verdict gives too is kept: it may be
    /// about that one. In a refusal a gap goes only when whole lines of the text say it. Found anywhere in the text, the
    /// gap "Payment date" went whenever the draft a refusal quotes had those words in a sentence.
    nonisolated var gapsBesideFactCheck: [String] {
        let lines = [
            Self.unsupportedClaimGap, Self.noSupportGap, Self.unresolvedCitationGap, Self.missingCitationGap,
        ]
        func named(by claims: [Claim]) -> Set<String> {
            Set(claims.flatMap { claim in lines.map { Self.normalizeForMatch($0(claim.claim)) } })
        }
        let listed = named(by: claims.filter { $0.verificationVerdict == .unsupported })
            .subtracting(named(by: claims.filter { $0.verificationVerdict != .unsupported }))
        let said = refuse
            ? answer.components(separatedBy: .newlines).map { Self.normalizeForMatch(Self.cleanClaimText($0)) }
                .filter { !$0.isEmpty }
            : []
        return missing.filter {
            let line = Self.normalizeForMatch($0)
            return line.isEmpty || (!listed.contains(line) && !Self.isRun(of: said, line))
        }
    }

    /// Whether `text` is one of `lines`, or several in a row: a reason with a list in it is several.
    nonisolated private static func isRun(of lines: [String], _ text: String) -> Bool {
        lines.indices.contains { start in
            var rest = text[...]
            for line in lines[start...] {
                guard rest.hasPrefix(line) else { return false }
                rest = rest.dropFirst(line.count)
                if rest.isEmpty { return true }
            }
            return false
        }
    }

    /// A claim cut out of a bold phrase keeps one of its two markers, and Fact Check showed it as typed: the answer's
    /// "The action is to **Unplug. Contact Kestrel support; the unit needs service.**" became the claim "The action is
    /// to **Unplug." (demo copy of 3a9fcb8 in the iOS 27 Simulator, 2026-10-20), because the sentences are cut from the
    /// Markdown. A claim with an odd number of `**` is shown without them; a claim whose bold is whole keeps it (5.7).
    nonisolated static func withoutUnpairedBold(_ text: String) -> String {
        // Only a marker with a space, a mark or an end on one side can open or close bold: "2**10" is not bold and
        // keeps its asterisks (review, 2026-10-20).
        guard let marker = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])\*\*|\*\*(?![\p{L}\p{N}])"#) else {
            return text
        }
        let whole = NSRange(text.startIndex..., in: text)
        guard marker.numberOfMatches(in: text, range: whole) % 2 == 1 else { return text }
        return marker.stringByReplacingMatches(in: text, range: whole, withTemplate: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One or more citation markers in a row with the space before them, as "[S1]", "[S1, S2]" or "[S1], [S2]" (5.7).
    nonisolated private static let citationRun =
        #"\s*"# + VerificationGateService.citationMarkerPattern + #"(?:\s*[,;]?\s*"#
        + VerificationGateService.citationMarkerPattern + ")*"

    /// The claims that are not one of the answer's own headings (5.7), matched as Gate B matches them
    /// (`VerificationGateService.headingLines` and `headingKey`), so Fact Check neither lists a heading as
    /// "Not checked" nor counts it. A right answer read "1 of 2 Verified" for its heading "Notice to Enter" in 2 of 4
    /// takes of one question (demo copy of 9c0d1dd, 2026-10-18). When every claim would go, the list stays as it was:
    /// an answer is never left with no claims, which with the checks on turns it into a refusal (review, 2026-10-18).
    nonisolated private static func droppingHeadings(
        _ claims: [StructuredRAGClaim], of answerText: String
    ) -> [StructuredRAGClaim] {
        let headings = VerificationGateService.headingLines(in: answerText)
        guard !headings.isEmpty else { return claims }
        let kept = claims.filter { !headings.contains(VerificationGateService.headingKey($0.claim)) }
        return kept.isEmpty ? claims : kept
    }

    nonisolated private static func citationIndex(from citation: String) -> Int? {
        StructuredAnswerParsing.citationIndex(from: citation)
    }

    /// The citation labels each of the answer's lines and sentences carries ("S1", "S2"), keyed as `normalizeForMatch`
    /// keys its text once cleaned as `extractClaims` cleans it, so a sentence listed from the answer keeps the sources
    /// it cites (5.7).
    nonisolated private static func citationsBySentence(in answerText: String) -> [String: [String]] {
        var pieces = answerText.components(separatedBy: .newlines)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = answerText
        tokenizer.enumerateTokens(in: answerText.startIndex..<answerText.endIndex) { range, _ in
            pieces.append(String(answerText[range]))
            return true
        }
        guard let marker = try? NSRegularExpression(pattern: VerificationGateService.citationMarkerPattern) else {
            return [:]
        }
        var citations: [String: [String]] = [:]
        for piece in pieces {
            let nsPiece = piece as NSString
            var labels: [String] = []
            for match in marker.matches(in: piece, range: NSRange(location: 0, length: nsPiece.length)) {
                for number in nsPiece.substring(with: match.range).split(whereSeparator: { !$0.isNumber })
                where !labels.contains("S\(number)") {
                    labels.append("S\(number)")
                }
            }
            guard !labels.isEmpty else { continue }
            let text = cleanClaimText(piece)
                .replacingOccurrences(of: #"^([-\u2022]\s+|\d+[\.)]\s+)"#, with: "", options: .regularExpression)
            let key = normalizeForMatch(text)
            if !key.isEmpty, citations[key] == nil { citations[key] = labels }
        }
        return citations
    }

    /// The key a claim is matched by. Latin text keeps a to z and digits; other scripts keep their letters, vowel signs
    /// and digits, which through 5.9 were removed, so their claims had an empty key and no verdict (2026-12-24).
    nonisolated private static func normalizeForMatch(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
            // The micro sign is a Greek letter to one source and a symbol to another.
            .replacingOccurrences(of: "\u{00B5}", with: "\u{03BC}")
            .replacingOccurrences(
                of: #"[^a-z0-9\p{Nd}[[\p{L}\p{M}]--[\p{Latin}\p{Zyyy}\p{Zinh}]]]"#, with: "", options: .regularExpression)
    }

    nonisolated private static func uniqueClaims(_ claims: [String]) -> [String] {
        var seen: Set<String> = []
        var unique: [String] = []
        for claim in claims {
            let normalized = normalizeForMatch(claim)
            guard !normalized.isEmpty, !seen.contains(normalized) else { continue }
            seen.insert(normalized)
            unique.append(claim)
        }
        return unique
    }

    nonisolated private static func appendUnique(_ chunks: [RetrievedChunk], to selectedEvidence: inout [RetrievedChunk]) {
        var seenEvidenceIds2 = Set(selectedEvidence.map { $0.chunk.id })
        for chunk in chunks where !seenEvidenceIds2.contains(chunk.chunk.id) {
            seenEvidenceIds2.insert(chunk.chunk.id)
            selectedEvidence.append(chunk)
        }
    }

    /// The part of a passage that best matches the claims citing it: the line or sentence that shares
    /// the most words with them, and what follows it, up to `limit` characters (5.7).
    /// Through 5.6 every quote was the passage's first 240 characters, wherever the claim's words
    /// were, so Fact Check could show a claim beside text that never mentioned it (backlog row
    /// 3ec49a74d54f81059d22d46955b11bc4). With no claim, or no word in common, it is still the start.
    nonisolated static func quote(from text: String, supporting claims: [String], limit: Int = 240) -> String {
        let start = String(text.prefix(limit))
        let claimWords = quoteWords(of: claims.joined(separator: " "))
        guard !claimWords.isEmpty else { return start }
        let units = EvidenceLineSplitter.lines(in: text).flatMap(EvidenceLineSplitter.units(in:))
        var best = -1
        var bestScore = 0
        for (index, unit) in units.enumerated() {
            let score = quoteWords(of: unit).intersection(claimWords).count
            if score > bestScore {
                best = index
                bestScore = score
            }
        }
        guard best >= 0 else { return start }
        var quote = units[best]
        var next = best + 1
        while next < units.count, quote.count + 1 + units[next].count <= limit {
            quote += " " + units[next]
            next += 1
        }
        guard quote.count > limit else { return quote }
        let cut = quote.prefix(limit)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return String(atWord) + "…"
    }

    /// Words that can tie a claim to a sentence: three letters or more, any number, and none of
    /// the commonest English words.
    nonisolated private static func quoteWords(of text: String) -> Set<String> {
        let common: Set<String> = [
            "the", "and", "for", "with", "that", "this", "from", "are", "was", "were", "has", "have",
            "not", "but", "you", "your", "its", "their", "they", "will", "can", "may", "which", "what",
            "when", "there", "been", "also", "into", "than", "then", "each", "any", "all", "per",
        ]
        let tokens = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(tokens.filter { token in
            !common.contains(token) && (token.count >= 3 || token.allSatisfy(\.isNumber))
        })
    }

    nonisolated private static func addEvidenceEntries(
        from preferredChunks: [RetrievedChunk], fallback: [RetrievedChunk],
        claimsByEvidence: [UUID: [String]] = [:], to builder: Builder
    ) {
        var seenPoolIds2 = Set<UUID>()
        let evidencePool = (preferredChunks + fallback).reduce(into: [RetrievedChunk]()) { partial, chunk in
            if seenPoolIds2.insert(chunk.chunk.id).inserted {
                partial.append(chunk)
            }
        }

        for chunk in evidencePool.prefix(12) {
            let quoteSource = chunk.chunk.contextText
            _ = builder.addEvidence(
                id: chunk.chunk.id.uuidString,
                page: chunk.chunk.metadata.pageNumber,
                quote: quote(from: quoteSource, supporting: claimsByEvidence[chunk.chunk.id] ?? []),
                documentName: chunk.sourceDocument.isEmpty ? nil : chunk.sourceDocument,
                sectionPath: chunk.chunk.metadata.sectionPath
            )
        }
    }

    /// This answer with each claim's Fact Check verdict taken from `claimResults`, matched by claim text the way `from`
    /// matches them (5.8, 2026-11-07). The answer, its claims and their order, evidence and confidence stay as they are;
    /// a claim with no match keeps no verdict. Deep Think and Maximum use it after their displayed text is fixed.
    nonisolated func withClaimVerdicts(_ claimResults: [RAGVerificationResult.ClaimResult]) -> StructuredAnswer {
        guard !claimResults.isEmpty else { return self }
        let keyed = claimResults.map { (key: Self.normalizeForMatch(Self.cleanClaimText($0.claim)), result: $0) }
        let updated = claims.map { claim -> Claim in
            let key = Self.normalizeForMatch(Self.cleanClaimText(claim.claim))
            guard !key.isEmpty, let match = keyed.first(where: { $0.key == key })?.result else { return claim }
            return Claim(
                claim: claim.claim,
                evidenceIds: claim.evidenceIds,
                confidence: claim.confidence,
                isExtracted: claim.isExtracted,
                verificationVerdict: Self.mapVerificationVerdict(match.verdict),
                verificationDetails: match.details
            )
        }
        return StructuredAnswer(
            refuse: refuse, answerType: answerType, answer: answer, claims: updated, evidence: evidence,
            missing: missing, debug: debug)
    }

    nonisolated private static func claimVerification(
        for claim: String,
        in verificationResult: RAGVerificationResult?
    ) -> RAGVerificationResult.ClaimResult? {
        guard let verificationResult else { return nil }
        let normalizedClaim = normalizeForMatch(cleanClaimText(claim))
        guard !normalizedClaim.isEmpty else { return nil }

        return verificationResult.claimResults.first {
            normalizeForMatch(cleanClaimText($0.claim)) == normalizedClaim
        }
    }

    nonisolated private static func calibratedClaimConfidence(
        _ baseConfidence: Float,
        verification: RAGVerificationResult.ClaimResult?
    ) -> Float {
        guard let verification else { return baseConfidence }

        let blended = min(1.0, max(0.0, (baseConfidence * 0.65) + (verification.confidence * 0.35)))

        switch verification.verdict {
        case .supported:
            return max(0.55, blended)
        case .partial:
            return min(0.64, max(0.25, blended))
        case .unsupported:
            return min(0.35, max(0.1, blended * 0.6))
        }
    }

    nonisolated private static func mapVerificationVerdict(
        _ verdict: RAGVerificationResult.ClaimResult.Verdict
    ) -> Claim.VerificationVerdict {
        switch verdict {
        case .supported:
            return .supported
        case .partial:
            return .partial
        case .unsupported:
            return .unsupported
        }
    }

    nonisolated private static func applyVerification(_ verificationResult: RAGVerificationResult?, to builder: Builder) {
        guard let verificationResult else { return }

        var gateResults: [String: Bool] = [:]
        for gate in verificationResult.gateResults {
            gateResults[gate.gate.rawValue] = gate.passed
        }
        _ = builder.setGateResults(gateResults)

        if let evidenceGate = verificationResult.gateResults.first(where: { $0.gate == .evidenceCoverage }),
           !evidenceGate.passed
        {
            _ = builder.addMissing(evidenceGate.details)
        }

        for claim in verificationResult.claimResults where claim.verdict == .unsupported {
            _ = builder.addMissing(unsupportedClaimGap(claim.claim))
        }

        if verificationResult.shouldAbstain, let reason = verificationResult.abstainReason {
            _ = builder.addMissing(reason)
        }
    }

    nonisolated private static func sanitizeForVerification(
        _ structuredAnswer: StructuredAnswer,
        answerIntent: AnswerIntent,
        verificationResult: RAGVerificationResult?,
        includeInlineCitations: Bool,
        allowUngroundedFallback: Bool = false
    ) -> StructuredAnswer {
        guard let verificationResult else { return structuredAnswer }

        let acceptedClaims = structuredAnswer.claims.filter { $0.verificationVerdict != .unsupported }
        let hasClaimVerification = structuredAnswer.claims.contains { $0.verificationVerdict != nil }
            || !verificationResult.claimResults.isEmpty

        guard hasClaimVerification else { return structuredAnswer }

        // Claims in another script have been matched with their verdicts only since 2026-12-24. The check compares whole
        // words, which misses more of them in those languages, so Fact Check marks them and the answer still stands.
        let hasClaimInAnotherScript = structuredAnswer.claims.contains {
            cleanClaimText($0.claim).range(of: "[A-Za-z0-9]", options: .regularExpression) == nil
        }
        if acceptedClaims.isEmpty, hasClaimInAnotherScript { return structuredAnswer }

        if acceptedClaims.isEmpty && !allowUngroundedFallback {
            let refusalReason = verificationResult.abstainReason ?? "I couldn't verify a reliable answer from the retrieved evidence."
            return StructuredAnswer(
                refuse: true,
                answerType: .refused,
                answer: refusalReason,
                claims: [],
                evidence: structuredAnswer.evidence,
                missing: structuredAnswer.missing,
                debug: DebugInfo(
                    topScore: structuredAnswer.debug.topScore,
                    loops: structuredAnswer.debug.loops,
                    intent: AnswerType.refused.rawValue,
                    gateResults: structuredAnswer.debug.gateResults,
                    generationTimeMs: structuredAnswer.debug.generationTimeMs
                )
            )
        }

        let referencedEvidenceIds = Set(acceptedClaims.flatMap(\.evidenceIds))
        let filteredEvidence = referencedEvidenceIds.isEmpty
            ? structuredAnswer.evidence
            : structuredAnswer.evidence.filter { referencedEvidenceIds.contains($0.evidenceId) }

        let renderableClaims = acceptedClaims.map { claim in
            StructuredAnswerRenderableClaim(
                claim: cleanClaimText(claim.claim),
                citations: citationLabels(for: claim.evidenceIds, in: filteredEvidence),
                verdict: claim.verificationVerdict
            )
        }
        .filter { !isQuestionLikeClaim($0.claim) }

        let sanitizedAnswer = renderAnswer(
            from: renderableClaims,
            answerIntent: answerIntent,
            fallback: structuredAnswer.answer,
            includeInlineCitations: includeInlineCitations
        )
        let resolvedAnswer = shouldPreferFallbackRenderedAnswer(
            rendered: sanitizedAnswer,
            fallback: structuredAnswer.answer,
            answerIntent: answerIntent
        ) ? structuredAnswer.answer : sanitizedAnswer

        // Every claim is listed, with its verdict, as in Deep Think and Maximum (5.9.1). Through 5.9 the unsupported ones
        // were left out here, while the answer shown kept their sentences, so "3 Verified" could stand under four claims.
        return StructuredAnswer(
            refuse: false,
            answerType: structuredAnswer.answerType,
            answer: resolvedAnswer,
            claims: structuredAnswer.claims,
            evidence: filteredEvidence,
            missing: structuredAnswer.missing,
            debug: structuredAnswer.debug
        )
    }

    nonisolated private static func citationLabels(for evidenceIds: [String], in evidence: [Evidence]) -> [String] {
        let labels = evidenceIds.compactMap { evidenceId -> String? in
            guard let index = evidence.firstIndex(where: { $0.evidenceId == evidenceId }) else {
                return nil
            }
            return "[S\(index + 1)]"
        }

        return Array(NSOrderedSet(array: labels)) as? [String] ?? labels
    }

    nonisolated private static func renderAnswer(
        from claims: [StructuredAnswerRenderableClaim],
        answerIntent: AnswerIntent,
        fallback: String,
        includeInlineCitations: Bool
    ) -> String {
        let renderedClaims = claims
            .map { renderedClaimText($0, includeInlineCitations: includeInlineCitations) }
            .filter { !$0.isEmpty }

        guard !renderedClaims.isEmpty else {
            return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        switch answerIntent {
        case .lookup, .tableLookup, .compute:
            return renderCompactFactAnswer(
                from: claims,
                fallback: fallback,
                includeInlineCitations: includeInlineCitations
            )
        case .procedure:
            return renderedClaims.enumerated().map { index, claim in
                "\(index + 1). \(claim)"
            }.joined(separator: "\n")
        case .compare, .summarize, .investigate, .findings:
            return renderedClaims.joined(separator: "\n\n")
        }
    }

    nonisolated private static func renderedClaimText(
        _ claim: StructuredAnswerRenderableClaim,
        includeInlineCitations: Bool
    ) -> String {
        let baseText = renderedClaimBody(claim)

        guard includeInlineCitations, !claim.citations.isEmpty else {
            return baseText
        }

        return sentenceWithCitations(baseText, citations: claim.citations)
    }

    nonisolated private static func renderedClaimBody(_ claim: StructuredAnswerRenderableClaim) -> String {
        let baseText: String
        switch claim.verdict {
        case .partial:
            baseText = hedgedClaimText(claim.claim)
        case .supported, .unsupported, .none:
            baseText = punctuatedSentence(claim.claim)
        }

        return baseText
    }

    nonisolated private static func renderCompactFactAnswer(
        from claims: [StructuredAnswerRenderableClaim],
        fallback: String,
        includeInlineCitations: Bool
    ) -> String {
        let fallbackTrimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackWordCount = wordCount(in: fallbackTrimmed)
        let targetWordBudget = max(48, min(120, max(fallbackWordCount + 12, 64)))

        var selectedClaims: [StructuredAnswerRenderableClaim] = []
        var accumulatedWords = 0

        for claim in claims.prefix(4) {
            let body = renderedClaimBody(claim).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }

            let bodyWords = wordCount(in: body)
            if !selectedClaims.isEmpty,
               selectedClaims.count >= 2,
               accumulatedWords + bodyWords > targetWordBudget {
                break
            }

            selectedClaims.append(claim)
            accumulatedWords += bodyWords
        }

        let compactBodies = selectedClaims
            .map(renderedClaimBody)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !compactBodies.isEmpty else {
            return fallbackTrimmed
        }

        let compactAnswer = compactBodies.joined(separator: " ")
        let mergedCitations = mergedCitationLabels(from: selectedClaims)
        return paragraphWithCitations(
            compactAnswer,
            citations: mergedCitations,
            includeInlineCitations: includeInlineCitations
        )
    }

    nonisolated private static func shouldPreferFallbackRenderedAnswer(
        rendered: String,
        fallback: String,
        answerIntent: AnswerIntent
    ) -> Bool {
        let renderedTrimmed = rendered.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTrimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !renderedTrimmed.isEmpty else { return true }
        guard !fallbackTrimmed.isEmpty else { return false }

        let renderedHasQuestion = containsQuestionLikeRenderedLine(renderedTrimmed)
        let fallbackHasQuestion = containsQuestionLikeRenderedLine(fallbackTrimmed)
        let fallbackHasMimicry = isSystemMimicry(fallbackTrimmed)

        // If fallback contains question-like elements or system mimicry, NEVER prefer it.
        if fallbackHasQuestion || fallbackHasMimicry {
            return false
        }

        if renderedHasQuestion && !fallbackHasQuestion {
            return true
        }

        let renderedWords = wordCount(in: renderedTrimmed)
        let fallbackWords = wordCount(in: fallbackTrimmed)

        // Preserve the richer fallback when verification rendering collapses a
        // substantive answer into a tiny bullet-fragment summary.
        if fallbackWords >= 40,
            renderedWords <= 18,
            fallbackWords >= renderedWords + 18,
            fallbackTrimmed.count >= max(220, renderedTrimmed.count * 3)
        {
            return true
        }

        let renderedLower = renderedTrimmed.lowercased()
        let fallbackLower = fallbackTrimmed.lowercased()
        if renderedLower.hasPrefix("the documents suggest")
            && !fallbackLower.hasPrefix("the documents suggest")
        {
            if fallbackWords >= renderedWords + 12 || renderedHasQuestion {
                return true
            }
        }

        if answerIntent.isExtractiveFirst,
           renderedHasQuestion,
           wordCount(in: fallbackTrimmed) >= wordCount(in: renderedTrimmed)
        {
            return true
        }

        return false
    }

    nonisolated private static func containsQuestionLikeRenderedLine(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return lines.contains { isQuestionLikeClaim($0) }
    }

    nonisolated static func isQuestionLikeClaim(_ text: String) -> Bool {
        let stripped = text
            .replacingOccurrences(of: VerificationGateService.citationMarkerPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !stripped.isEmpty else { return false }

        let unwrapped = unwrappedQuotedText(stripped)
        let lower = unwrapped.lowercased()
        if lower.hasPrefix("question:") || lower.hasPrefix("q:") {
            return true
        }

        return unwrapped.hasSuffix("?")
    }

    nonisolated private static func isSystemMimicry(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        let mimicryPatterns = [
            "instruction:",
            "system prompt:",
            "system instruction:",
            "you are an ai",
            "as an ai",
            "please answer the following",
            "the user wants to know",
            "retrieve relevant chunks",
            "embed the query",
            "based on the provided context, answer",
            "fact bank",
            "evidence_id",
            "confidence:",
            "refuse:",
            "answer the question",
            "retrieve documents",
            "use the following context",
            "provide evidence"
        ]

        for pattern in mimicryPatterns {
            if lower.contains(pattern) {
                return true
            }
        }
        return false
    }

    nonisolated private static func unwrappedQuotedText(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotePairs: [(Character, Character)] = [
            ("\"", "\""),
            ("'", "'"),
            ("\u{201C}", "\u{201D}"),
            ("\u{2018}", "\u{2019}")
        ]

        for (open, close) in quotePairs {
            if trimmed.first == open, trimmed.last == close, trimmed.count >= 2 {
                trimmed.removeFirst()
                trimmed.removeLast()
                return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return trimmed
    }

    nonisolated private static func mergedCitationLabels(
        from claims: [StructuredAnswerRenderableClaim]
    ) -> [String] {
        let labels = claims.flatMap(\.citations)
        return Array(NSOrderedSet(array: labels)) as? [String] ?? labels
    }

    nonisolated private static func paragraphWithCitations(
        _ paragraph: String,
        citations: [String],
        includeInlineCitations: Bool
    ) -> String {
        let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return citations.joined(separator: " ")
        }

        guard includeInlineCitations, !citations.isEmpty else {
            return trimmed
        }

        if trimmed.contains("[S") || trimmed.contains("Sources:") {
            return trimmed
        }

        return sentenceWithCitations(trimmed, citations: citations)
    }

    nonisolated private static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    nonisolated private static func hedgedClaimText(_ claim: String) -> String {
        let trimmed = claim.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower.hasPrefix("the documents suggest")
            || lower.hasPrefix("the evidence suggests")
            || lower.hasPrefix("it appears")
            || lower.hasPrefix("it may")
            || lower.hasPrefix("possibly")
            || lower.hasPrefix("likely")
        {
            return punctuatedSentence(trimmed)
        }

        let prefix = lower.hasPrefix("the ") || lower.hasPrefix("this ") || lower.hasPrefix("these ")
            ? "The documents suggest "
            : "The documents suggest that "
        return punctuatedSentence(prefix + lowercasedLeadingCharacter(trimmed))
    }

    nonisolated private static func sentenceWithCitations(_ sentence: String, citations: [String]) -> String {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lastCharacter = trimmed.last else { return citations.joined(separator: " ") }

        // A sentence that ends on an abbreviation keeps that full stop, and the citation gets a full stop of its own,
        // the way the model writes it: "Check-out is at 11:00 a.m. [S1]." Taking the last mark off gave
        // "11:00 a.m [S1]." (review, 2026-10-18).
        if lastCharacter == ".", endsWithAbbreviation(trimmed) {
            return "\(trimmed) \(citations.joined(separator: " "))."
        }

        if [".", "!", "?"].contains(lastCharacter) {
            let body = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(body) \(citations.joined(separator: " "))\(lastCharacter)"
        }

        return "\(trimmed) \(citations.joined(separator: " "))."
    }

    /// Whether a sentence's last word is an abbreviation with its own full stop: "a.m.", "p.m.", "e.g.", "U.S.",
    /// "etc.", "Inc." (5.7).
    nonisolated static func endsWithAbbreviation(_ sentence: String) -> Bool {
        guard let last = sentence.split(separator: " ").last else { return false }
        let word = String(last).trimmingCharacters(in: CharacterSet(charactersIn: "\"'\u{201D}\u{2019})]*_"))
        if word.range(of: #"^(?:[A-Za-z]\.){2,}$"#, options: .regularExpression) != nil { return true }
        return ["etc.", "inc.", "ltd.", "co.", "corp.", "jr.", "sr.", "vs."].contains(word.lowercased())
    }

    nonisolated private static func punctuatedSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lastCharacter = trimmed.last else { return trimmed }
        if [".", "!", "?"].contains(lastCharacter) {
            return trimmed
        }
        return trimmed + "."
    }

    nonisolated private static func lowercasedLeadingCharacter(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

// MARK: - Structured Answer Parsing Rules

/// Pure, stateless parsing rules backing `StructuredAnswer`'s private helpers.
/// Internal (not private) so unit tests can exercise the rules directly without
/// widening the visibility of any `StructuredAnswer` member.
nonisolated enum StructuredAnswerParsing {
    /// Minimum character count for a sentence to qualify as a standalone claim.
    /// Extractive-first intents admit short literal spans (e.g. "SAE 0W-20").
    nonisolated static func minimumClaimLength(for answerIntent: AnswerIntent) -> Int {
        answerIntent.isExtractiveFirst ? 8 : 20
    }

    /// Resolves a citation token (e.g. "S3", "[s3]") to a zero-based chunk index.
    /// Only the first "S<digits>" match is considered; model citations are
    /// one-based, so "S0" and inputs without any match resolve to nil.
    nonisolated static func citationIndex(from citation: String) -> Int? {
        let pattern = #"S(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsRange = NSRange(citation.startIndex..<citation.endIndex, in: citation)
        guard let match = regex.firstMatch(in: citation, options: [], range: nsRange),
              let range = Range(match.range(at: 1), in: citation),
              let index = Int(citation[range]),
              index > 0
        else {
            return nil
        }

        return index - 1
    }
}
