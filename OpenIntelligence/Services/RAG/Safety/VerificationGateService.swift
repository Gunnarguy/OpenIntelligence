//
//  VerificationGateService.swift
//  OpenIntelligence
//
//  Verification gates for anti-hallucination (AppleRAG Spec Phase 2.06).
//  Implements Gates A-I to ensure answers are grounded in retrieved evidence.
//
//  Gate A: Retrieval Confidence - require max(score) >= τ AND margin >= μ
//  Gate B: Evidence Coverage - all claims must cite evidence_ids
//  Gate C: Numeric Sanity - numbers in response must match source
//  Gate D: Contradiction Sweep - detect conflicting evidence
//  Gate E: Semantic Grounding - the answer's embedding must be near the evidence's
//  Gate F: Quote Faithfulness - an abbreviation must be spelled out as the evidence spells it
//  Gate G: Generation Quality - malformed or degenerate output
//  Gate H: Answer Completeness - detect under-supported multi-hop or comparison answers (Standard's call passes no
//          answer intent, so on Standard this gate and Gate I pass as "intent unavailable"; 2026-11-08)
//  Gate I: Domain Isolation - reject mixed-domain evidence before synthesis
//

import Foundation
import os
import NaturalLanguage
import Accelerate

// MARK: - Verification Result

/// Result of running verification gates on a response
/// Named RAGVerificationResult to avoid collision with StoreKit's VerificationResult<T>
struct RAGVerificationResult: Sendable {
    let passed: Bool
    let gateResults: [GateResult]
    let claimResults: [ClaimResult]
    let overallConfidence: Float
    let shouldAbstain: Bool
    let abstainReason: String?

    /// Individual gate result
    struct GateResult: Sendable {
        let gate: VerificationGate
        let passed: Bool
        let confidence: Float
        let details: String
        /// The gate could not judge this answer (5.8): it passes, stays out of the overall confidence, and the status
        /// string names it (`RAGService.verificationSummary`, `not_checked:`), so the answer does not read Verified.
        var notChecked: Bool = false
    }

    struct ClaimResult: Sendable {
        enum Verdict: String, Sendable {
            case supported
            case partial
            case unsupported
        }

        let claim: String
        let verdict: Verdict
        let confidence: Float
        let details: String
        let citations: [String]
        let resolvedEvidenceIds: [String]
    }

    /// Which gates failed (for logging/debugging)
    nonisolated var failedGates: [VerificationGate] {
        gateResults.filter { !$0.passed }.map { $0.gate }
    }
}

/// Verification gates from AppleRAG spec plus completeness checking
enum VerificationGate: String, CaseIterable, Sendable {
    case retrievalConfidence = "Gate A: Retrieval Confidence"
    case evidenceCoverage = "Gate B: Evidence Coverage"
    case numericSanity = "Gate C: Numeric Sanity"
    case contradictionSweep = "Gate D: Contradiction Sweep"
    case semanticGrounding = "Gate E: Semantic Grounding"
    case quoteFaithfulness = "Gate F: Quote Faithfulness"
    case generationQuality = "Gate G: Generation Quality"
    case answerCompleteness = "Gate H: Answer Completeness"
    case domainIsolation = "Gate I: Domain Isolation"
}

// MARK: - Verification Configuration

/// Thresholds for verification gates (calibrate based on eval set)
struct VerificationConfig: Sendable {
    /// Minimum top rerank score to pass Gate A
    let tauNormal: Float
    /// Stricter threshold for "touchy" queries (medical, legal, financial)
    let tauTouchy: Float
    /// Minimum margin between top-1 and top-2 scores
    let muMargin: Float
    /// Minimum cosine similarity between response embedding and best-matching source chunk
    /// Below this threshold, the response is semantically ungrounded = likely hallucination
    let semanticGroundingThreshold: Float

    /// Categories that trigger stricter thresholds
    let touchyCategories: Set<String>

    /// Default thresholds - calibrated for real-world retrieval
    /// Note: tauNormal lowered from 0.55 to 0.40 because keyword-heavy queries
    /// often have lower semantic scores even when BM25 finds the right content
    nonisolated static let `default` = VerificationConfig(
        tauNormal: 0.40,
        tauTouchy: 0.55,
        muMargin: 0.03,
        semanticGroundingThreshold: 0.50,
        touchyCategories: ["medical", "legal", "financial", "safety", "dosage", "drug", "medication"]
    )
}

private struct GateBEvaluation {
    let gateResult: RAGVerificationResult.GateResult
    let claimResults: [RAGVerificationResult.ClaimResult]
}

private struct VerificationClaimInput {
    let claim: String
    let citations: [String]
}

// MARK: - Verification Gate Service

/// Service that runs verification gates to ensure response quality
/// Implements the "nuclear option" anti-hallucination checks from AppleRAG spec
actor VerificationGateService {

    static let shared = VerificationGateService()

    /// Gate E's absolute floor: the lowest cosine between an answer and its best passage that counts as grounded, with
    /// a question embedded by the same model. Below it for the question as well, the passages' vectors came from
    /// another model and the gate does not judge (5.8, `runGateE`).
    nonisolated static let semanticGroundingFloor: Float = 0.25

    private let config: VerificationConfig

    init(config: VerificationConfig = .default) {
        self.config = config
    }

    // MARK: - Public API

    /// Run all verification gates on a response
    /// - Parameters:
    ///   - response: The generated response text
    ///   - query: The original user query
    ///   - retrievedChunks: Chunks used to generate the response (context-budget subset)
    ///   - topScores: Relevance scores from reranking (sorted descending)
    ///   - allCandidateChunks: ALL retrieved chunks before context-budget truncation.
    ///     Gate C uses this wider set for numeric verification since the LLM may reference
    ///     numbers from chunks that were truncated from context but visible in spec scans.
    ///   - responseEmbedding: 384-dim embedding of the LLM response (computed by caller
    ///     since EmbeddingService isn't available inside this actor). When provided, enables
    ///     Gate E (Semantic Grounding) — the strongest hallucination detector.
    ///   - queryEmbedding: 384-dim embedding of the original query. Used for relative
    ///     grounding — comparing how close the response is to chunks vs how close the
    ///     query is to chunks. If the response drifts far from what the query matched,
    ///     it's fabricating content.
    ///   - chunkEmbeddings: Raw 384-dim embeddings for each chunk in retrievedChunks,
    ///     loaded from the VectorDatabase mmap file. Needed because RetrievedChunk.chunk.embedding
    ///     is always [] to save memory during search.
    /// - Returns: Verification result with pass/fail for each gate
    func verify(
        response: String,
        query: String,
        retrievedChunks: [RetrievedChunk],
        topScores: [Float],
        allCandidateChunks: [RetrievedChunk]? = nil,
        responseEmbedding: [Float]? = nil,
        queryEmbedding: [Float]? = nil,
        chunkEmbeddings: [[Float]]? = nil,
        structuredClaims: [StructuredRAGClaim]? = nil,
        answerIntent: AnswerIntent? = nil,
        passageVectorsMayBeAnotherModels: Bool = false
    ) async -> RAGVerificationResult {
        let __spVerificationGates = PipelineSignposts.synthesis.beginInterval("VerificationGates")
        defer { PipelineSignposts.synthesis.endInterval("VerificationGates", __spVerificationGates) }

        let isTouchy = detectTouchyQuery(query)
        let tau = isTouchy ? config.tauTouchy : config.tauNormal

        var gateResults: [RAGVerificationResult.GateResult] = []

        // Gate A: Retrieval Confidence
        let gateA = await runGateA(topScores: topScores, tau: tau)
        gateResults.append(gateA)

        // Gate B: Evidence Coverage
        let gateB = await runGateB(
            response: response,
            chunks: retrievedChunks,
            query: query,
            structuredClaims: structuredClaims
        )
        gateResults.append(gateB.gateResult)

        // Gate C: Numeric Sanity — uses ALL candidate chunks for wider verification scope
        let gateCChunks = allCandidateChunks ?? retrievedChunks
        let gateC = await runGateC(response: response, query: query, chunks: gateCChunks)
        gateResults.append(gateC)

        // Gate D: Contradiction Sweep
        let gateD = await runGateD(response: response, chunks: retrievedChunks)
        gateResults.append(gateD)

        // Gate E: Semantic Grounding — the real hallucination killer
        if let responseVec = responseEmbedding,
           let chunkVecs = chunkEmbeddings,
           !responseVec.isEmpty,
           !chunkVecs.isEmpty {
            // Gate B checked each claim against the sources. When it supports every one of them,
            // Gate E's similarity ratio is the weaker signal of the two (see runGateE).
            let claimResults = gateB.claimResults
            let fullySupportedClaimCount: Int? =
                !claimResults.isEmpty && claimResults.allSatisfy { $0.verdict == .supported }
                ? claimResults.count : nil
            let gateE = runGateE(
                responseEmbedding: responseVec,
                queryEmbedding: queryEmbedding,
                chunkEmbeddings: chunkVecs,
                response: response,
                query: query,
                chunks: retrievedChunks,
                answerIntent: answerIntent,
                fullySupportedClaimCount: fullySupportedClaimCount,
                passageVectorsMayBeAnotherModels: passageVectorsMayBeAnotherModels
            )
            gateResults.append(gateE)
        }

        // Gate F: Quote Faithfulness
        let gateF = runGateF(response: response, chunks: retrievedChunks)
        gateResults.append(gateF)

        // Gate G: Generation Quality
        let gateG = runGateG(response: response)
        gateResults.append(gateG)

        // Gate H: Answer Completeness
        let gateH = runGateH(
            response: response,
            query: query,
            chunks: retrievedChunks,
            answerIntent: answerIntent
        )
        gateResults.append(gateH)

        let gateI = runGateI(
            query: query,
            chunks: retrievedChunks,
            answerIntent: answerIntent
        )
        gateResults.append(gateI)

        let allPassed = gateResults.allSatisfy { $0.passed }
        // A gate that could not judge is left out of the average (5.8): it measured nothing.
        let judged = gateResults.filter { !$0.notChecked }
        let overallConfidence = judged.reduce(0.0) { $0 + $1.confidence } / Float(max(judged.count, 1))

        let criticalGates: Set<VerificationGate> = [.retrievalConfidence, .numericSanity, .semanticGrounding]
        let criticalFailures = gateResults.filter { !$0.passed && criticalGates.contains($0.gate) }
        let shouldAbstain = !criticalFailures.isEmpty

        let abstainReason: String? = {
            if shouldAbstain {
                let failedGateNames = criticalFailures.map { $0.gate.rawValue }.joined(separator: ", ")
                return "Verification failed: \(failedGateNames)"
            }
            return nil
        }()

        let result = RAGVerificationResult(
            passed: allPassed,
            gateResults: gateResults,
            claimResults: gateB.claimResults,
            overallConfidence: overallConfidence,
            shouldAbstain: shouldAbstain,
            abstainReason: abstainReason
        )

        Log.debug("[VerificationGates] Result: \(allPassed ? "PASS" : "FAIL") (confidence: \(String(format: "%.2f", overallConfidence)), touchy: \(isTouchy))", category: .retrieval)

        return result
    }

    // MARK: - Gate Implementations

    /// Gate A: Retrieval Confidence
    /// Require max(chunk_scores) >= τ
    /// NOTE: Margin requirement removed - multiple high-scoring chunks is GOOD, not bad
    private func runGateA(topScores: [Float], tau: Float) async -> RAGVerificationResult.GateResult {
        guard let maxScore = topScores.first else {
            return RAGVerificationResult.GateResult(
                gate: .retrievalConfidence,
                passed: false,
                confidence: 0,
                details: "No retrieval scores available"
            )
        }

        // Simply check if top score meets threshold
        // Having multiple good matches (low margin) is actually BETTER for retrieval
        let passed = maxScore >= tau

        // Calculate margin for informational purposes only
        let margin: Float = topScores.count >= 2 ? topScores[0] - topScores[1] : 1.0
        let details = "maxScore=\(String(format: "%.3f", maxScore)) (τ=\(String(format: "%.2f", tau))), margin=\(String(format: "%.3f", margin)) (info only)"

        return RAGVerificationResult.GateResult(
            gate: .retrievalConfidence,
            passed: passed,
            confidence: min(maxScore, 1.0),
            details: details
        )
    }

    /// Gate B: Evidence Coverage
    /// Each claim checked on its own against the passages, for a Fact Check list (5.8, 2026-11-07). This is Gate B's
    /// per-claim check with the claims as given, so a claim gets the verdict Standard would give it; it decides no gate
    /// and changes no answer. Deep Think and Maximum build their structured answer before their gates run and never
    /// rebuilt it from the result, so every claim in their Fact Check list read "Not Checked" (owner's iPhone,
    /// 2026-11-07, six claims under a Verified badge).
    func claimVerdicts(
        for claims: [String],
        response: String,
        chunks: [RetrievedChunk],
        query: String
    ) async -> [RAGVerificationResult.ClaimResult] {
        guard !claims.isEmpty, !chunks.isEmpty else { return [] }
        let structuredClaims = claims.map { StructuredRAGClaim(claim: $0, citations: [], isExtracted: false) }
        return await runGateB(response: response, chunks: chunks, query: query, structuredClaims: structuredClaims)
            .claimResults
    }

    /// Check that key claims in response can be traced to retrieved chunks
    /// CONSERVATIVE: Only fail for egregious cases, not normal extractive lookups
    private func runGateB(
        response: String,
        chunks: [RetrievedChunk],
        query: String,
        structuredClaims: [StructuredRAGClaim]? = nil
    ) async -> GateBEvaluation {
        // The answer's own headings are not claims (5.7): the model sometimes lists its title among its claims, and
        // Fact Check scored "Hotel Address in Lisbon" Partial, so a right answer read "1 of 2 Verified" (demo copy of
        // e9de06d, 2026-10-15).
        let headings = Self.headingLines(in: response)
        // A question the model listed as a claim is not one either, as in `StructuredAnswer` (second review,
        // 2026-10-18). When every structured claim is a heading, the answer's own sentences are checked below, as in
        // `b70eea1`, and `StructuredAnswer` lists those sentences then.
        let claimsToCheck = structuredClaims?.filter {
            !$0.claim.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !StructuredAnswer.isQuestionLikeClaim($0.claim)
                && !headings.contains(Self.headingKey($0.claim))
        }

        let claimInputs: [VerificationClaimInput]
        let usesStructuredClaims = claimsToCheck?.isEmpty == false

        if let claimsToCheck, !claimsToCheck.isEmpty {
            claimInputs = claimsToCheck.map {
                VerificationClaimInput(claim: $0.claim, citations: $0.citations)
            }
        } else {
            // Headings stay out here too (5.7): with no structured claims, a heading sentence was checked and counted
            // while the answer's claim list left it out (review, 2026-10-18). Unless every sentence left is one, as in
            // `StructuredAnswer.droppingHeadings` (second review, 2026-10-18). This only sees sentences that
            // `containsFactualContent` keeps, so "**Notice to Enter**" on its own still has no claim to check, as in 5.6.
            let sentences = extractClaims(from: response)
            let nonHeadings = sentences.filter { !headings.contains(Self.headingKey($0)) }
            claimInputs = (nonHeadings.isEmpty ? sentences : nonHeadings)
                .map { VerificationClaimInput(claim: $0, citations: []) }
        }

        guard !claimInputs.isEmpty else {
            return GateBEvaluation(
                gateResult: RAGVerificationResult.GateResult(
                    gate: .evidenceCoverage,
                    passed: true,
                    confidence: 1.0,
                    details: "No extractable claims in response"
                ),
                claimResults: []
            )
        }

        let corpus = buildCorpus(from: chunks)
        let numericEvidence = Self.numericEvidence(from: chunks)
        // Amounts of money and dates the passages contradict, read with Apple's detector (5.7, `DetectedValueCheck`).
        let detectedEvidence = await DetectedValueCheck.evidence(from: chunks.map { $0.chunk.contextText })
        var claimResults: [RAGVerificationResult.ClaimResult] = []
        let passageTexts = chunks.map { $0.chunk.contextText }
        // The passages' list items, labelled lines and sections, read once for every claim (`EntityBinding`).
        let binding = EntityBinding.Reading(passages: passageTexts)
        for claimInput in claimInputs {
            let contradiction = await DetectedValueCheck.contradictions(
                in: cleanClaimText(claimInput.claim), evidence: detectedEvidence
            ).first
            let result = evaluateClaim(
                claimInput, in: chunks, corpus: corpus, numericEvidence: numericEvidence,
                detectedContradiction: contradiction, query: query)
            claimResults.append(
                Self.markingValuesFromOtherRows(result, query: query, passages: passageTexts, binding: binding))
        }

        let supportedCount = claimResults.filter { $0.verdict == .supported }.count
        let partialCount = claimResults.filter { $0.verdict == .partial }.count
        let unsupportedCount = claimResults.count - supportedCount - partialCount
        let weightedCoverage = (Float(supportedCount) + (Float(partialCount) * 0.5)) / Float(claimResults.count)

        if usesStructuredClaims {
            let citedCount = claimResults.filter { !$0.citations.isEmpty }.count
            let citedCoverage = Float(citedCount) / Float(claimResults.count)
            let combinedConfidence = min(1.0, (weightedCoverage * 0.75) + (citedCoverage * 0.25))
            let passed = weightedCoverage >= 0.55 && citedCoverage >= 0.80

            return GateBEvaluation(
                gateResult: RAGVerificationResult.GateResult(
                    gate: .evidenceCoverage,
                    passed: passed,
                    confidence: combinedConfidence,
                    details: "supported \(supportedCount), partial \(partialCount), unsupported \(unsupportedCount), cited \(citedCount)/\(claimResults.count)"
                ),
                claimResults: claimResults
            )
        }

        let passed = weightedCoverage >= 0.40

        return GateBEvaluation(
            gateResult: RAGVerificationResult.GateResult(
                gate: .evidenceCoverage,
                passed: passed,
                confidence: weightedCoverage,
                details: "supported \(supportedCount), partial \(partialCount), unsupported \(unsupportedCount)"
            ),
            claimResults: claimResults
        )
    }

    /// A claim whose values the passages state only in another table row is not supported, however closely its text
    /// matches (5.8): Fact Check marked "100-200 mg/15-30 g" Supported for "How much DHA is recommended?" because the
    /// string is in the table, on the PhyCB/Spirulina row.
    nonisolated static func markingValuesFromOtherRows(
        _ result: RAGVerificationResult.ClaimResult, query: String, passages: [String],
        binding: EntityBinding.Reading? = nil
    ) -> RAGVerificationResult.ClaimResult {
        guard result.verdict != .unsupported else { return result }
        let values = NumericValueExtractor.mentions(inAnswer: result.claim).filter(NumericValueExtractor.isCountedByGate)
        guard !values.isEmpty else { return result }
        let misplaced = valuesFromOtherRows(question: query, answerValues: values, passages: passages)
        guard !misplaced.isEmpty else {
            guard !RetrievalAblation.isOff(.entityBindingGate) else { return result }
            // Nor when the passages give its value for another list item, labelled line or section than the one it
            // names (5.8, `EntityBinding`): "The similarity floor in Standard mode is 0.20" was Supported at 90% by
            // the guide's list of modes, whose Maximum item says 0.20 and whose Standard item says 0.28.
            let elsewhere = EntityBinding.misplacedValues(
                claim: result.claim, question: query, values: values,
                in: binding ?? EntityBinding.Reading(passages: passages))
            guard let first = elsewhere.first else { return result }
            let written = elsewhere.prefix(3).map(\.value).joined(separator: ", ")
            return RAGVerificationResult.ClaimResult(
                claim: result.claim, verdict: .unsupported, confidence: min(result.confidence, 0.2),
                details: "The passages give \(written) for \(first.owner), not for what this claim names",
                citations: result.citations, resolvedEvidenceIds: result.resolvedEvidenceIds)
        }
        return RAGVerificationResult.ClaimResult(
            claim: result.claim, verdict: .unsupported, confidence: min(result.confidence, 0.2),
            details: "The passages give \(misplaced.prefix(3).joined(separator: ", ")) for another table row, not for what was asked",
            citations: result.citations, resolvedEvidenceIds: result.resolvedEvidenceIds)
    }

    /// The answer's values that the passages state only in table rows about something other than what the question
    /// asks, while another row is about it (5.8). A value counted as grounded wherever its digits appear: on 2026-11-07
    /// "How much DHA is recommended?" was answered "100-200 mg/15-30 g", which is in the table, on the
    /// PhyCB/Spirulina row; the DHA row reads 1-2 g. A row is about the question when its label (its first cell)
    /// shares a word with the question's subject (`RAGService.lookupWords` without `genericValueWords`). Values also
    /// stated outside a table row, and questions no row is about, are left alone.
    nonisolated static func valuesFromOtherRows(
        question: String, answerValues: [NumericValueExtractor.Mention], passages: [String]
    ) -> [String] {
        let subject = RAGService.lookupWords(in: question).subtracting(RAGService.genericValueWords)
        guard !subject.isEmpty, !answerValues.isEmpty else { return [] }

        var rows: [(label: Set<String>, evidence: NumericValueExtractor.Evidence)] = []
        var otherLines: [String] = []
        for passage in passages {
            // A long table's parts are split again by words, which can run rows together on one line
            // ("ROW 1: ... ROW 2: ..."); each row is read on its own.
            let rowLines = passage.components(separatedBy: .newlines).flatMap { line in
                line.replacingOccurrences(of: #"\s+(?=ROW \d+:)"#, with: "\n", options: .regularExpression)
                    .components(separatedBy: "\n")
            }
            var passageRows: [(label: Set<String>, cells: [String])] = []
            for rawLine in rowLines {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty else { continue }
                var body = line
                if let prefix = body.range(of: #"^ROW \d+:\s*"#, options: .regularExpression) {
                    body.removeSubrange(prefix)
                } else if !body.contains(" | ") || body.hasPrefix("HEADERS:") {
                    otherLines.append(line)
                    continue
                }
                let cells = body.components(separatedBy: " | ")
                passageRows.append((RAGService.lookupWords(in: cells.first ?? body), cells))
            }
            // A table whose rows are named for the subject is read by its rows, as through 5.8's first version. One
            // whose rows are not (rows are groups, columns are what is measured: "ROW 2: Adults | DHA: 1-2 g") is read
            // by each cell's column name too (refuting review, 2026-11-08). Deciding per table keeps a column such as
            // "Daily Dose" from making every row about a question that says "daily dose".
            let byRows = passageRows.contains { !$0.label.isDisjoint(with: subject) }
            for row in passageRows {
                // The row's own cells only: "ROW 3:" would make every row number a value of the row.
                if byRows {
                    rows.append((row.label, NumericValueExtractor.evidence(from: [row.cells.joined(separator: " | ")])[0]))
                    continue
                }
                for cell in row.cells {
                    var about = row.label
                    if let colon = cell.range(of: #"^[^:]{1,40}:\s"#, options: .regularExpression) {
                        about.formUnion(RAGService.lookupWords(in: String(cell[colon])))
                    }
                    rows.append((about, NumericValueExtractor.evidence(from: [cell])[0]))
                }
            }
        }
        guard rows.contains(where: { !$0.label.isDisjoint(with: subject) }) else { return [] }
        let otherEvidence = NumericValueExtractor.evidence(from: otherLines)

        var misplaced: [String] = []
        for value in answerValues where value.identifier == nil {
            if NumericValueExtractor.isSupported(value, by: otherEvidence) { continue }
            let holding = rows.filter { NumericValueExtractor.isSupported(value, by: [$0.evidence]) }
            guard !holding.isEmpty else { continue }
            if holding.allSatisfy({ $0.label.isDisjoint(with: subject) }) {
                misplaced.append(value.written)
            }
        }
        return misplaced
    }

    /// Gate C: Numeric Sanity
    /// If response contains numbers, verify they appear in source documents
    /// This gate catches HALLUCINATED numbers - keep it strict!
    private func runGateC(response: String, query: String = "", chunks: [RetrievedChunk]) async -> RAGVerificationResult.GateResult {
        // The numbers the answer states, read as values (NumericValueExtractor): "2.5 billion" is
        // compared as 2,500,000,000, and a number inside a name ("Qwen-2.5-3B") is matched as that
        // name. Through 5.6 a number passed when its digits appeared anywhere in the evidence.
        let responseNumbers = NumericValueExtractor.mentions(inAnswer: response).filter(NumericValueExtractor.isCountedByGate)
        guard !responseNumbers.isEmpty else {
            return RAGVerificationResult.GateResult(
                gate: .numericSanity,
                passed: true,
                confidence: 1.0,
                details: "No numeric values in response"
            )
        }

        // Source passages, parent content included.
        let evidence = Self.numericEvidence(from: chunks)

        // Check if response numbers appear in source
        var verifiedCount = 0
        var unverifiedNumbers: [String] = []

        let fromOtherRows = Set(
            Self.valuesFromOtherRows(
                question: query, answerValues: responseNumbers, passages: chunks.map { $0.chunk.contextText }))
        for number in responseNumbers {
            if fromOtherRows.contains(number.written) {
                unverifiedNumbers.append("\(number.written) (another table row's value)")
                continue
            }
            // Years (2024, 2025) are not penalized: they are commonly taken from document metadata.
            if NumericValueExtractor.isSupported(number, by: evidence) || Self.isYear(number) {
                verifiedCount += 1
            } else {
                unverifiedNumbers.append(number.written)
            }
        }

        // An amount the passages state only in another currency, or a day of a month they give other days of,
        // fails the gate however many numbers matched (5.7, `DetectedValueCheck`): the values above match
        // "€1,200" against "$1,200", and "March 15" against any 15 in the passages.
        let detected = await DetectedValueCheck.contradictions(
            in: response,
            evidence: await DetectedValueCheck.evidence(from: chunks.map { $0.chunk.contextText }))

        let verification = Float(verifiedCount) / Float(responseNumbers.count)
        let passed = verification >= 0.70 && detected.isEmpty

        var details: String
        if unverifiedNumbers.isEmpty {
            details = "All \(responseNumbers.count) numbers verified in source"
        } else {
            details = "\(verifiedCount)/\(responseNumbers.count) verified. Unverified: \(unverifiedNumbers.prefix(3).joined(separator: ", "))"
        }
        if let first = detected.first {
            details += ". The passages state \(first.stated), not \(first.written)"
        }

        return RAGVerificationResult.GateResult(
            gate: .numericSanity,
            passed: passed,
            confidence: detected.isEmpty ? verification : min(verification, 0.5),
            details: details
        )
    }

    /// Check if a number looks like a year, page reference, or section number.
    /// These are commonly inferred from document metadata, not hallucinated.
    ///
    /// IMPORTANT: We deliberately do NOT auto-verify small integers (1-50) because
    /// real document data like temperatures (32°F), pressures (35 psi), volumes
    /// (18 gallons), or doses (25 mg) fall in this range. Auto-verifying them
    /// would let hallucinated measurement values pass Gate C unchecked.
    /// Only years and explicit "Section X.Y" / "Figure N" patterns get a pass.
    private static func isYearOrReference(_ number: String) -> Bool {
        // Year pattern: 1900-2100 (covers historical through future documents)
        if let year = Int(number), year >= 1900, year <= 2100 {
            return true
        }
        // Section/figure references are typically formatted as "X.Y" — handled elsewhere.
        // Single integers 1-50 are NOT auto-verified because they could be real data.
        return false
    }

    /// A plain year, with no scale word after it.
    private static func isYear(_ mention: NumericValueExtractor.Mention) -> Bool {
        mention.identifier == nil && mention.scale == nil && isYearOrReference(mention.digits)
    }

    private static func numericEvidence(from chunks: [RetrievedChunk]) -> [NumericValueExtractor.Evidence] {
        NumericValueExtractor.evidence(from: chunks.map { $0.chunk.contextText })
    }

    /// Gate D: Contradiction Sweep
    /// Check for contradicting evidence in retrieved chunks
    private func runGateD(response: String, chunks: [RetrievedChunk]) async -> RAGVerificationResult.GateResult {
        // Look for contradiction indicators in chunks
        let contradictions = detectContradictions(in: chunks)

        if contradictions.isEmpty {
            return RAGVerificationResult.GateResult(
                gate: .contradictionSweep,
                passed: true,
                confidence: 1.0,
                details: "No contradictions detected in evidence"
            )
        }

        // We found potential contradictions - this doesn't fail the gate,
        // but lowers confidence and flags for user attention
        let confidence: Float = max(0.3, 1.0 - Float(contradictions.count) * 0.2)

        return RAGVerificationResult.GateResult(
            gate: .contradictionSweep,
            passed: confidence >= 0.5,  // Fail if too many contradictions
            confidence: confidence,
            details: "Found \(contradictions.count) potential contradiction(s): \(contradictions.first ?? "")"
        )
    }

    // MARK: - Gate E: Semantic Grounding

    /// Gate E: Semantic Grounding — the real hallucination killer.
    ///
    /// Instead of string-matching numbers or keywords, this gate checks whether the
    /// MEANING of the LLM's response is grounded in the source chunks. It does this by
    /// computing cosine similarity between the response embedding and each source chunk's
    /// embedding vector. If the response is semantically distant from ALL source chunks,
    /// it's fabricated — regardless of whether individual words or numbers happen to appear
    /// in the source text.
    ///
    /// Example: "The car can hold 12567 miles of gasoline" has ~0.15 cosine similarity
    /// to any chunk about fuel specifications → FAIL. A real answer like "The fuel tank
    /// capacity is 18.5 gallons" would have ~0.65 similarity to the fuel specs chunk → PASS.
    ///
    /// - Parameters:
    ///   - responseEmbedding: 384-dim embedding of the LLM response
    ///   - responseEmbedding: 384-dim L2-normalized embedding of the LLM response
    ///   - queryEmbedding: 384-dim L2-normalized embedding of the original query (nil = absolute mode)
    ///   - chunkEmbeddings: Raw 384-dim embeddings loaded from VectorDatabase mmap file.
    ///     These are the ACTUAL chunk vectors — not from RetrievedChunk.chunk.embedding which
    ///     is always [] in production (BNNSVectorDatabase strips them to save memory).
    ///   - response: Raw response text (for logging)
    /// - Returns: Gate result with grounding confidence
    ///
    /// ## Relative Grounding (when queryEmbedding is provided)
    ///
    /// Instead of comparing response-chunk similarity against a fixed threshold,
    /// we compare it against query-chunk similarity. The query IS grounded because
    /// the search system selected these chunks as relevant to it. If the response
    /// drifts FURTHER from the chunks than the query was, it's fabricating content.
    ///
    /// The key insight: an embedding measures TOPIC similarity, not factual accuracy (figures from MiniLM, before 5.8).
    /// A hallucinated "12567 miles of gasoline" scores 0.38-0.52 against fuel spec chunks
    /// because it's the same TOPIC (fuel). But the query "how much gasoline" scores
    /// 0.55-0.70 against those same chunks. The response DROPPED — that's the signal.
    ///
    /// Ratio = maxSim(response, chunks) / maxSim(query, chunks)
    /// - Ratio ≥ 0.80, and the response above the absolute floor: grounded about as well as the query → PASS
    /// - Ratio < 0.80: Response drifted from source material → FAIL
    ///
    /// ## Absolute Mode (when queryEmbedding is nil)
    /// Falls back to fixed threshold comparison.
    private func runGateE(
        responseEmbedding: [Float],
        queryEmbedding: [Float]?,
        chunkEmbeddings: [[Float]],
        response: String,
        query: String,
        chunks: [RetrievedChunk],
        answerIntent: AnswerIntent?,
        fullySupportedClaimCount: Int? = nil,
        passageVectorsMayBeAnotherModels: Bool = false
    ) -> RAGVerificationResult.GateResult {

        guard !chunkEmbeddings.isEmpty else {
            return RAGVerificationResult.GateResult(
                gate: .semanticGrounding,
                passed: true,
                confidence: 1.0,
                details: "No chunk embeddings to ground against"
            )
        }
        // Vectors that are all zeros give a cosine of 0 against anything, so every answer from a
        // library built from them failed this gate whatever it said (seen in the iOS 27 Simulator on
        // 2026-10-08). With nothing to compare, the gate says so, as it does for no vectors (5.7).
        guard chunkEmbeddings.contains(where: EmbeddingVectorCheck.isUsable) else {
            return RAGVerificationResult.GateResult(
                gate: .semanticGrounding,
                passed: true,
                confidence: 1.0,
                details: "The passages' vectors are empty, so there is nothing to ground against"
            )
        }

        // ── Step 1: Compute response ↔ chunk similarities ──────────────────
        var responseMaxSim: Float = 0.0
        var responseAvgSim: Float = 0.0
        var bestChunkIndex = 0

        for (i, chunkVec) in chunkEmbeddings.enumerated() {
            guard chunkVec.count == responseEmbedding.count else { continue }
            let sim = vectorCosineSimilarity(responseEmbedding, chunkVec)
            responseAvgSim += sim
            if sim > responseMaxSim {
                responseMaxSim = sim
                bestChunkIndex = i
            }
        }
        responseAvgSim /= Float(max(chunkEmbeddings.count, 1))

        let topicalAlignment = evaluateTopicalAlignment(
            query: query,
            chunks: chunks,
            answerIntent: answerIntent
        )

        // ── Step 2: Relative grounding (preferred) or absolute threshold ───
        if let queryVec = queryEmbedding, !queryVec.isEmpty {
            // Compute query ↔ chunk similarities for comparison baseline
            var queryMaxSim: Float = 0.0
            for chunkVec in chunkEmbeddings {
                guard chunkVec.count == queryVec.count else { continue }
                let sim = vectorCosineSimilarity(queryVec, chunkVec)
                if sim > queryMaxSim {
                    queryMaxSim = sim
                }
            }

            // Relative grounding ratio
            // If query matched chunks at 0.65 and response matches at 0.60, ratio = 0.92 → PASS
            // If query matched at 0.65 and response matches at 0.40, ratio = 0.62 → FAIL (drifted)
            let ratio: Float = queryMaxSim > 0.01 ? (responseMaxSim / queryMaxSim) : 0.0

            // Also apply a floor — even with good ratio, if the absolute similarity
            // is extremely low, the embeddings might be unreliable
            let absoluteFloor: Float = Self.semanticGroundingFloor

            // The question these passages were retrieved for sits below the floor too, in a library the model check
            // found holding another model's vectors (`RAGService.passageVectorsMayBeAnotherModels`, 5.8, 2026-11-18):
            // no distance here says anything about the answer. Measured on the owner's iPhone: a question about the
            // gut-brain axis against the passage that names it in its first line, qryMax 0.045, and its answer at
            // 0.031, because sync had written the old model's vectors back over the library's rebuild
            // (`WorkspaceSyncService.mergeVectorChunks`). With one model the app's embedder puts any two English texts
            // measured far above the floor (`GraniteGroundingFloorMeasurementTests`). Only there: in any other library,
            // NLEmbedding's included, a question far from its passages is a real signal and the floor decides.
            if passageVectorsMayBeAnotherModels, queryMaxSim < absoluteFloor {
                Log.warning(
                    "[VerificationGates] Gate E: not checked: the question is as far from its own passages as the answer "
                        + "(qryMax=\(formatFloat3(queryMaxSim)), respMax=\(formatFloat3(responseMaxSim)), floor=\(formatFloat2(absoluteFloor))), "
                        + "and this library's vectors are another model's",
                    category: .pipeline)
                return RAGVerificationResult.GateResult(
                    gate: .semanticGrounding,
                    passed: true,
                    confidence: 0,
                    details:
                        "NOT_CHECKED (qryMax=\(formatFloat3(queryMaxSim)) < floor \(formatFloat2(absoluteFloor)), respMax=\(formatFloat3(responseMaxSim))). "
                        + "This library's stored vectors are another model's, being rebuilt, so there is nothing to ground the answer against.",
                    notChecked: true
                )
            }
            let relativeThreshold: Float = 0.80  // Response should be ≥80% as similar as query
            let sameTopicMismatch = topicalAlignment.isMismatch && responseMaxSim >= absoluteFloor

            let ratioPassed = ratio >= relativeThreshold && responseMaxSim >= absoluteFloor && !sameTopicMismatch

            // The ratio asks whether the whole answer sits as close to one chunk as the question
            // did. A correct answer of several sentences, with citations and formatting, can sit
            // further from any single chunk than a short question does. On 2026-10-02 this gate
            // failed nine of nine right, cited answers to two sample questions while the claim
            // check supported every sentence in seven of them. So when the ratio is the only thing
            // that failed, and Gate B supported every claim, the claims decide. The absolute floor
            // and the topical check still fail the gate on their own.
            let ratioIsTheOnlyFailure =
                ratio < relativeThreshold && responseMaxSim >= absoluteFloor && !sameTopicMismatch
            if !ratioPassed, ratioIsTheOnlyFailure, let supported = fullySupportedClaimCount {
                Log.info(
                    "[VerificationGates] Gate E: ratio \(formatFloat3(ratio)) below \(formatFloat2(relativeThreshold)), "
                        + "passed on claims (\(supported) of \(supported) supported)",
                    category: .pipeline)
                return RAGVerificationResult.GateResult(
                    gate: .semanticGrounding,
                    passed: true,
                    confidence: responseMaxSim,
                    details:
                        "Grounded by claims (\(supported) of \(supported) supported; ratio=\(formatFloat3(ratio)), respMax=\(formatFloat3(responseMaxSim)), qryMax=\(formatFloat3(queryMaxSim)))"
                )
            }

            let passed = ratioPassed

            let details: String
            if passed {
                details = "Grounded (ratio=\(formatFloat3(ratio)), respMax=\(formatFloat3(responseMaxSim)), qryMax=\(formatFloat3(queryMaxSim)), avgSim=\(formatFloat3(responseAvgSim)), bestChunk=\(bestChunkIndex))"
            } else if sameTopicMismatch {
                details = "TOPICAL_MISMATCH (ratio=\(formatFloat3(ratio)), respMax=\(formatFloat3(responseMaxSim)), qryMax=\(formatFloat3(queryMaxSim))). " +
                    (topicalAlignment.details ?? "Retrieved evidence does not cover the query's distinguishing terms.")
                Log.warning("[VerificationGates] Gate E: Topical alignment FAIL — \(topicalAlignment.details ?? "same-topic mismatch")", category: .pipeline)
            } else if responseMaxSim < absoluteFloor {
                // The floor failed, not the ratio: this read "UNGROUNDED (ratio=2.115 < 0.80" for an answer whose ratio
                // passed and whose best similarity was 0.245 (demo copy of 3a9fcb8, 2026-10-20).
                details = "UNGROUNDED (respMax=\(formatFloat3(responseMaxSim)) < floor \(formatFloat2(absoluteFloor)), ratio=\(formatFloat3(ratio)), qryMax=\(formatFloat3(queryMaxSim))). The answer is far from every source chunk."
                Log.warning("[VerificationGates] Gate E: Absolute grounding FAIL: " +
                    "the answer is far from every source (respMax=\(formatFloat3(responseMaxSim)), floor=\(formatFloat2(absoluteFloor)), ratio=\(formatFloat3(ratio)))", category: .pipeline)
            } else {
                details = "UNGROUNDED (ratio=\(formatFloat3(ratio)) < \(formatFloat2(relativeThreshold)), respMax=\(formatFloat3(responseMaxSim)), qryMax=\(formatFloat3(queryMaxSim))). Response meaning drifted from source chunks."
                Log.warning("[VerificationGates] Gate E: Relative grounding FAIL — " +
                    "response drifted from sources (ratio=\(formatFloat3(ratio)), respMax=\(formatFloat3(responseMaxSim)), qryMax=\(formatFloat3(queryMaxSim)))", category: .pipeline)
            }

            return RAGVerificationResult.GateResult(
                gate: .semanticGrounding,
                passed: passed,
                confidence: responseMaxSim,
                details: details
            )
        }

        // ── Step 3: Absolute fallback (no query embedding available) ───────
        let sameTopicMismatch = topicalAlignment.isMismatch && responseMaxSim >= config.semanticGroundingThreshold
        let passed = responseMaxSim >= config.semanticGroundingThreshold && !sameTopicMismatch

        let details: String
        if passed {
            details = "Grounded-absolute (max=\(formatFloat3(responseMaxSim)), avg=\(formatFloat3(responseAvgSim)), bestChunk=\(bestChunkIndex))"
        } else if sameTopicMismatch {
            details = "TOPICAL_MISMATCH (max=\(formatFloat3(responseMaxSim)), avg=\(formatFloat3(responseAvgSim))). " +
                (topicalAlignment.details ?? "Retrieved evidence does not cover the query's distinguishing terms.")
            Log.warning("[VerificationGates] Gate E: Topical alignment FAIL — \(topicalAlignment.details ?? "same-topic mismatch")", category: .pipeline)
        } else {
            details = "UNGROUNDED (max=\(formatFloat3(responseMaxSim)) < \(formatFloat2(config.semanticGroundingThreshold)), avg=\(formatFloat3(responseAvgSim))). Response meaning does not match any source chunk."
            Log.warning("[VerificationGates] Gate E: Absolute grounding FAIL (max cosine=\(formatFloat3(responseMaxSim)))", category: .pipeline)
        }

        return RAGVerificationResult.GateResult(
            gate: .semanticGrounding,
            passed: passed,
            confidence: responseMaxSim,
            details: details
        )
    }

    // MARK: - Gate F: Quote Faithfulness (Abbreviation Cross-Contamination Detection)

    /// Pre-compiled regex matching "Full Term (ABBR)" patterns in LLM responses.
    /// Detects when the LLM expands an abbreviation inline, e.g., "emotional dysregulation (ED)".
    /// We then verify the expansion matches what the source documents define.
    private static let responseAbbreviationRegex: NSRegularExpression? = {
        // Matches: "some words (XX)" where XX is 2-8 uppercase letters
        try? NSRegularExpression(
            pattern: #"((?:\b[a-zA-Z]+\s+){1,5})\(([A-Z]{2,8})\)"#,
            options: []
        )
    }()

    /// Gate F: Quote Faithfulness — catch abbreviation cross-contamination hallucinations.
    ///
    /// When the LLM writes "oppositional defiant disorder (ED)", this gate checks if the
    /// source documents define "ED" as "Oppositional Defiant Disorder". If documents define
    /// "ED" as "Emotional Dysregulation", the expansion is a hallucination — the LLM
    /// cross-contaminated two different abbreviations from the same paper.
    ///
    /// This is ADVISORY (not critical) because:
    /// - Missing abbreviation data (old chunks) shouldn't cause abstention
    /// - It's better to warn and slightly lower confidence than to block the response
    ///
    /// - Parameters:
    ///   - response: The LLM-generated response text
    ///   - chunks: Retrieved source chunks with abbreviation metadata
    /// - Returns: Gate result with confidence reflecting abbreviation faithfulness
    /// The words at the end of an expansion whose first letters spell the abbreviation, or the whole expansion when
    /// they do not: "Incidence Curves Showing Mild Cognitive Impairment" for MCI is "Mild Cognitive Impairment".
    nonisolated static func acronymTail(of expansion: String, abbreviation: String) -> String {
        let letters = Array(abbreviation.lowercased().filter(\.isLetter))
        let words = expansion.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).map(String.init)
        guard !letters.isEmpty, words.count >= letters.count else { return expansion }
        let tail = Array(words.suffix(letters.count))
        let initials = tail.compactMap { $0.lowercased().first(where: \.isLetter) }
        return initials == letters ? tail.joined(separator: " ") : expansion
    }

    private func runGateF(response: String, chunks: [RetrievedChunk]) -> RAGVerificationResult.GateResult {

        // Step 1: Collect all abbreviation definitions from source chunks
        var sourceAbbreviations: [String: String] = [:]
        for chunk in chunks {
            for (abbr, expansion) in chunk.chunk.metadata.abbreviations {
                if sourceAbbreviations[abbr] == nil {
                    sourceAbbreviations[abbr] = expansion
                }
            }
        }

        // If no abbreviation data available, pass with full confidence
        // (old chunks won't have this metadata — don't penalize)
        guard !sourceAbbreviations.isEmpty else {
            return RAGVerificationResult.GateResult(
                gate: .quoteFaithfulness,
                passed: true,
                confidence: 1.0,
                details: "No abbreviation definitions in source chunks"
            )
        }

        // Step 2: Find abbreviation expansions in the LLM response
        guard let regex = Self.responseAbbreviationRegex else {
            return RAGVerificationResult.GateResult(
                gate: .quoteFaithfulness,
                passed: true,
                confidence: 1.0,
                details: "Regex unavailable"
            )
        }

        let nsResponse = response as NSString
        let fullRange = NSRange(location: 0, length: nsResponse.length)
        let matches = regex.matches(in: response, options: [], range: fullRange)

        var checkedCount = 0
        var faithfulCount = 0
        var violations: [String] = []

        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }

            let expansionRange = match.range(at: 1)
            let abbrRange = match.range(at: 2)
            guard expansionRange.location != NSNotFound, abbrRange.location != NSNotFound else { continue }

            let responseExpansion = nsResponse.substring(with: expansionRange)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let abbr = nsResponse.substring(with: abbrRange)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()

            // Check if this abbreviation has a definition in source
            guard let sourceExpansion = sourceAbbreviations[abbr] else { continue }

            checkedCount += 1

            // Compare: do the response's expansion words match the source's expansion words? Each side is cut to the
            // words whose initials spell the abbreviation (`acronymTail`, 5.7): a figure caption "Incidence Curves
            // Showing Mild Cognitive Impairment (MCI)" and an answer's "with incident mild cognitive impairment (MCI)"
            // both expand MCI as "mild cognitive impairment", and the words before it failed a correct answer on the
            // owner's iPhone (Deep Think, 2026-10-21).
            let responseWords = Set(Self.acronymTail(of: responseExpansion, abbreviation: abbr)
                .split(separator: " ").map { String($0).lowercased() }
                .filter { $0.count > 2 })
            let sourceWords = Set(Self.acronymTail(of: sourceExpansion, abbreviation: abbr).lowercased()
                .split(separator: " ").map { String($0) }
                .filter { $0.count > 2 })

            // Calculate Jaccard similarity between expansion word sets
            let intersection = responseWords.intersection(sourceWords)
            let union = responseWords.union(sourceWords)
            let jaccard = union.isEmpty ? 0.0 : Float(intersection.count) / Float(union.count)

            if jaccard >= 0.5 {
                // Good: response expansion matches source definition
                faithfulCount += 1
            } else {
                // BAD: LLM expanded this abbreviation differently than the source defines it
                violations.append("\(abbr): response=\"\(responseExpansion)\" vs source=\"\(sourceExpansion.lowercased())\"")
                Log.warning("[VerificationGates] Gate F: Abbreviation cross-contamination — \(abbr) expanded as \"\(responseExpansion)\" but source defines it as \"\(sourceExpansion)\"", category: .pipeline)
            }
        }

        // No abbreviation expansions found in response — pass
        guard checkedCount > 0 else {
            return RAGVerificationResult.GateResult(
                gate: .quoteFaithfulness,
                passed: true,
                confidence: 1.0,
                details: "No abbreviation expansions in response to verify (\(sourceAbbreviations.count) definitions available)"
            )
        }

        let faithfulness = Float(faithfulCount) / Float(checkedCount)
        // Advisory: only fail if MOST abbreviations are wrong (>50% unfaithful)
        let passed = faithfulness >= 0.50

        let details: String
        if violations.isEmpty {
            details = "All \(checkedCount) abbreviation expansions match source definitions"
        } else {
            details = "\(faithfulCount)/\(checkedCount) faithful. Violations: \(violations.prefix(3).joined(separator: "; "))"
        }

        return RAGVerificationResult.GateResult(
            gate: .quoteFaithfulness,
            passed: passed,
            confidence: faithfulness,
            details: details
        )
    }
    // MARK: - Gate G: Generation Quality

    /// Gate G: Generation Quality — information-theoretic degeneration detector.
    ///
    /// Three sub-checks:
    ///   1. **Bigram Entropy**: Shannon entropy of word bigrams. English prose ~4-6 bits;
    ///      degenerate repetition drops <2.0 bits. Catches ALL repetition universally.
    ///   2. **Unique Word Ratio**: Fraction of distinct words. Quality prose ~40-70%;
    ///      repetitive output drops <25%. Compression-ratio proxy without gzip overhead.
    ///   3. **Trigram Dominance**: Most-frequent 3-word sequence share. If any trigram
    ///      exceeds 15% of all positions AND appears ≥5 times, the text is looping.
    ///
    /// Advisory gate: lowers confidence by up to 0.35 but never triggers abstention.
    /// The LLM may intentionally repeat key terms (e.g. product codes in comparisons),
    /// so we use conservative thresholds.
    private func runGateG(response: String) -> RAGVerificationResult.GateResult {
        let words = response.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }

        // Short responses pass trivially — not enough signal
        guard words.count >= 25 else {
            return RAGVerificationResult.GateResult(
                gate: .generationQuality,
                passed: true,
                confidence: 1.0,
                details: "Response too short for quality analysis (\(words.count) words)"
            )
        }

        var penalties: [String] = []
        var confidencePenalty: Float = 0.0

        // ── Sub-check 1: Bigram Entropy ──────────────────────────────
        var bigramCounts: [String: Int] = [:]
        var totalBigrams = 0
        for i in 0..<(words.count - 1) {
            let bigram = "\(words[i]) \(words[i + 1])"
            bigramCounts[bigram, default: 0] += 1
            totalBigrams += 1
        }

        if totalBigrams > 0 {
            var entropy: Double = 0.0
            let total = Double(totalBigrams)
            for (_, count) in bigramCounts {
                let p = Double(count) / total
                if p > 0 { entropy -= p * log2(p) }
            }
            // Scale threshold for short responses
            let threshold: Double = words.count < 60 ? 1.5 : 2.0
            if entropy < threshold {
                penalties.append("low_entropy(\(String(format: "%.2f", entropy))bits)")
                confidencePenalty += 0.15
            }
        }

        // ── Sub-check 2: Unique Word Ratio ───────────────────────────
        let uniqueRatio = Float(Set(words).count) / Float(words.count)
        if uniqueRatio < 0.25 {
            penalties.append("low_diversity(\(String(format: "%.0f", uniqueRatio * 100))%)")
            confidencePenalty += 0.10
        }

        // ── Sub-check 3: Trigram Dominance ───────────────────────────
        if words.count >= 20 {
            var trigramCounts: [String: Int] = [:]
            for i in 0..<(words.count - 2) {
                let trigram = "\(words[i]) \(words[i + 1]) \(words[i + 2])"
                trigramCounts[trigram, default: 0] += 1
            }
            let totalTrigrams = words.count - 2
            if let topCount = trigramCounts.values.max(),
               topCount >= 5,
               Float(topCount) / Float(totalTrigrams) > 0.15 {
                penalties.append("trigram_dominance(\(topCount)/\(totalTrigrams))")
                confidencePenalty += 0.10
            }
        }

        let confidence = max(0.0, 1.0 - confidencePenalty)
        // Pass if total penalty < 0.20 (single mild issue is OK)
        let passed = confidencePenalty < 0.20

        let details: String
        if penalties.isEmpty {
            details = "Generation quality OK: entropy=\(String(format: "%.1f", { () -> Double in var e: Double = 0; let t = Double(totalBigrams); for (_, c) in bigramCounts { let p = Double(c)/t; if p > 0 { e -= p*log2(p) } }; return e }()))bits, unique=\(String(format: "%.0f", uniqueRatio * 100))%"
        } else {
            details = "Quality issues: \(penalties.joined(separator: ", "))"
        }

        if !passed {
            Log.warning("[VerificationGates] Gate G FAILED: \(details)", category: .pipeline)
        }

        return RAGVerificationResult.GateResult(
            gate: .generationQuality,
            passed: passed,
            confidence: confidence,
            details: details
        )
    }

    /// Gate H: Answer Completeness
    ///
    /// Detects under-supported answers that are plausible but likely incomplete.
    /// This is especially important for multi-hop, compare, and enumeration-style queries.
    private func runGateH(
        response: String,
        query: String,
        chunks: [RetrievedChunk],
        answerIntent: AnswerIntent?
    ) -> RAGVerificationResult.GateResult {
        guard let answerIntent else {
            return RAGVerificationResult.GateResult(
                gate: .answerCompleteness,
                passed: true,
                confidence: 1.0,
                details: "Answer intent unavailable"
            )
        }

        var confidence: Float = 1.0
        var findings: [String] = []

        let uniqueEvidenceScopes = countDistinctEvidenceScopes(in: chunks)

        if answerIntent.benefitsFromMultiHop && uniqueEvidenceScopes < 2 {
            confidence -= 0.55
            findings.append("multi-hop intent supported by only \(uniqueEvidenceScopes) evidence section")
        }

        let comparisonTargets = extractComparisonTargets(from: query)
        if answerIntent == .compare && comparisonTargets.count == 2 {
            let coveredTargets = comparisonTargets.filter { comparisonTargetCovered($0, in: response) }.count
            if coveredTargets < 2 {
                confidence -= 0.35
                findings.append("comparison response covers \(coveredTargets)/2 targets")
            }
        }

        if queryLooksEnumerative(query) {
            let responseWordCount = max(1, response.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count)
            let looksListLike = response.contains("\n") || response.contains("•") || response.contains("- ")
            if responseWordCount < 35 && !looksListLike {
                confidence -= 0.20
                findings.append("enumeration requested but response is terse")
            }
        }

        confidence = max(0.0, confidence)
        let passed = confidence >= 0.55
        let details = findings.isEmpty
            ? "Completeness signals look healthy across \(max(uniqueEvidenceScopes, 1)) evidence section(s)"
            : findings.joined(separator: "; ")

        return RAGVerificationResult.GateResult(
            gate: .answerCompleteness,
            passed: passed,
            confidence: confidence,
            details: details
        )
    }

    private func runGateI(
        query: String,
        chunks: [RetrievedChunk],
        answerIntent: AnswerIntent?
    ) -> RAGVerificationResult.GateResult {
        let assessment = DomainIsolationService.assess(query: query, chunks: chunks, answerIntent: answerIntent)
        let confidence = assessment.allowedCoverage

        if assessment.shouldAbstain {
            Log.warning("[VerificationGates] Gate I FAILED: \(assessment.reason ?? assessment.details)", category: .pipeline)
        }

        return RAGVerificationResult.GateResult(
            gate: .domainIsolation,
            passed: !assessment.shouldAbstain,
            confidence: confidence,
            details: assessment.reason ?? assessment.details
        )
    }

    /// Hardware-accelerated via vDSP — ~10x faster than scalar loop for 384-dim vectors.
    /// Matches the Accelerate-based implementation used in RAGEngine and HybridSearchService.
    private func vectorCosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0.0 }

        var dot: Float = 0
        var magA: Float = 0
        var magB: Float = 0

        vDSP_dotpr(a, 1, b, 1, &dot, vDSP_Length(a.count))
        vDSP_svesq(a, 1, &magA, vDSP_Length(a.count))
        vDSP_svesq(b, 1, &magB, vDSP_Length(b.count))

        let magnitude = sqrt(magA) * sqrt(magB)
        guard magnitude > 1e-9 else { return 0.0 }
        return dot / magnitude
    }

    // MARK: - Helper Methods

    /// Detect if query is about a "touchy" topic requiring stricter thresholds
    private func detectTouchyQuery(_ query: String) -> Bool {
        let queryLower = query.lowercased()
        return config.touchyCategories.contains { queryLower.contains($0) }
    }

    private func formatFloat0(_ value: Float) -> String {
        String(format: "%.0f", value)
    }

    private func formatFloat2(_ value: Float) -> String {
        String(format: "%.2f", value)
    }

    private func formatFloat3(_ value: Float) -> String {
        String(format: "%.3f", value)
    }

    private func evaluateTopicalAlignment(
        query: String,
        chunks: [RetrievedChunk],
        answerIntent: AnswerIntent?
    ) -> (isMismatch: Bool, details: String?) {
        let requestedSectionTerms = extractRequestedSectionTerms(from: query)
        let shouldCheckAlignment = (answerIntent?.isExtractiveFirst == true) || !requestedSectionTerms.isEmpty

        guard shouldCheckAlignment, !chunks.isEmpty else {
            return (false, nil)
        }

        let queryTerms = extractQueryAnchorTerms(from: query)
        guard queryTerms.count >= 2 else {
            return (false, nil)
        }

        let evidenceTexts = chunks.map { evidenceText(for: $0) }
        let combinedEvidence = evidenceTexts.joined(separator: " ")

        // Coverage is measured against the evidence set as a whole, not the best
        // single chunk.
        //
        // This previously took `.max()` over per-chunk coverage, which asks "does
        // any one chunk contain 55% of the query's terms?" — a requirement that
        // rejects exactly the answers retrieval exists to produce. Synthesising
        // across chunks is the point; demanding one chunk carry the whole query
        // penalises correct multi-chunk answers.
        //
        // Device log 2026-08-03: "What cleaning technique addresses stubborn
        // deposits?" scored 3/5 anchor terms across the evidence (60%) but only
        // 40% in the best single chunk, because "cleaning" and "deposits" sat in
        // different chunks. Gate E failed, the correct answer was discarded, and
        // the user was shown raw chunk text.
        //
        // The per-chunk maximum is kept and the better of the two wins, so a
        // single chunk that does carry the query still passes as before. The
        // anchor and section-term checks below already used `combinedEvidence`;
        // this only makes coverage consistent with them.
        let bestSingleChunkCoverage = evidenceTexts.map { termCoverage(queryTerms, in: $0) }.max() ?? 0.0
        let combinedCoverage = termCoverage(queryTerms, in: combinedEvidence)
        let maxCoverage = max(bestSingleChunkCoverage, combinedCoverage)

        let strongAnchors = extractStrongQueryAnchors(from: query)
        let missingStrongAnchors = strongAnchors.filter { !combinedEvidence.contains($0) }
        let missingSectionTerms = requestedSectionTerms.filter { !combinedEvidence.contains($0) }

        let isMismatch = maxCoverage < 0.55 || !missingStrongAnchors.isEmpty || !missingSectionTerms.isEmpty
        guard isMismatch else {
            return (false, nil)
        }

        var detailParts: [String] = [
            "query coverage \(formatFloat0(maxCoverage * 100))% < 55% "
                + "(combined \(formatFloat0(combinedCoverage * 100))%, best chunk \(formatFloat0(bestSingleChunkCoverage * 100))%)"
        ]
        if !missingStrongAnchors.isEmpty {
            detailParts.append("missing strong anchors: \(missingStrongAnchors.joined(separator: ", "))")
        }
        if !missingSectionTerms.isEmpty {
            detailParts.append("missing requested sections: \(missingSectionTerms.joined(separator: ", "))")
        }

        return (true, detailParts.joined(separator: "; "))
    }

    private func evidenceText(for chunk: RetrievedChunk) -> String {
        var parts: [String] = [chunk.chunk.contextText]
        if let sectionTitle = chunk.chunk.metadata.sectionTitle {
            parts.append(sectionTitle)
        }
        if let sectionPath = chunk.chunk.metadata.sectionPath, !sectionPath.isEmpty {
            parts.append(sectionPath.joined(separator: " "))
        }
        return parts.joined(separator: " ").lowercased()
    }

    private func extractQueryAnchorTerms(from query: String) -> [String] {
        let trimmableCharacters = CharacterSet(charactersIn: " \t\n\r.,!?;:()[]{}\"'“”‘’")
        let stopWords: Set<String> = [
            "what", "which", "when", "where", "who", "why", "how", "the", "a", "an",
            "is", "are", "was", "were", "be", "does", "do", "did", "can", "should",
            "could", "would", "for", "from", "with", "into", "onto", "about", "that",
            "this", "these", "those", "your", "their", "there", "have", "has", "had",
            "than", "then", "show", "tell", "list", "give", "need", "used", "using"
        ]

        let terms = query
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map { String($0).trimmingCharacters(in: trimmableCharacters).lowercased() }
            .filter {
                !$0.isEmpty && !stopWords.contains($0) &&
                    ($0.count >= 3 || $0.rangeOfCharacter(from: .decimalDigits) != nil)
            }

        return Array(Set(terms))
    }

    private func extractStrongQueryAnchors(from query: String) -> [String] {
        let trimmableCharacters = CharacterSet(charactersIn: " \t\n\r.,!?;:()[]{}\"'“”‘’")
        let anchors = query
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map { String($0).trimmingCharacters(in: trimmableCharacters).lowercased() }
            .filter {
                !$0.isEmpty && (
                    $0.contains("-") ||
                    $0.contains("/") ||
                    $0.rangeOfCharacter(from: .decimalDigits) != nil
                )
            }
        return Array(Set(anchors))
    }

    private func extractRequestedSectionTerms(from query: String) -> [String] {
        let sectionTerms: Set<String> = [
            "abstract", "introduction", "methods", "results", "discussion", "conclusion",
            "warning", "warnings", "caution", "cautions", "precautions", "contraindications",
            "indications", "procedure", "procedures", "troubleshooting", "specification",
            "specifications", "sterilization", "cleaning", "maintenance", "appendix", "references"
        ]
        return extractQueryAnchorTerms(from: query).filter { sectionTerms.contains($0) }
    }

    private func termCoverage(_ terms: [String], in text: String) -> Float {
        guard !terms.isEmpty else { return 1.0 }
        let lowercasedText = text.lowercased()
        let matchedCount = terms.filter { lowercasedText.contains($0) }.count
        return Float(matchedCount) / Float(terms.count)
    }

    private func countDistinctEvidenceScopes(in chunks: [RetrievedChunk]) -> Int {
        let scopes = Set(chunks.map { chunk -> String in
            if let sectionPath = chunk.chunk.metadata.sectionPath, !sectionPath.isEmpty {
                return sectionPath.joined(separator: " > ").lowercased()
            }
            if let sectionTitle = chunk.chunk.metadata.sectionTitle, !sectionTitle.isEmpty {
                return sectionTitle.lowercased()
            }
            if let siblingGroupId = chunk.chunk.metadata.siblingGroupId, !siblingGroupId.isEmpty {
                return siblingGroupId
            }
            if let pageNumber = chunk.chunk.metadata.pageNumber {
                return "page:\(pageNumber)"
            }
            return chunk.chunk.documentId.uuidString
        })
        return scopes.count
    }

    private func queryLooksEnumerative(_ query: String) -> Bool {
        let lower = query.lowercased()
        let enumerationMarkers = [
            "what are", "which are", "list", "enumerate", "compare", "difference between",
            "differences between", "versus", " vs ", "steps", "requirements", "warnings",
            "contraindications", "indications"
        ]
        return enumerationMarkers.contains { lower.contains($0) }
    }

    private func extractComparisonTargets(from query: String) -> [String] {
        let lower = query.lowercased()

        if let range = lower.range(of: " vs ") {
            let left = normalizeComparisonTarget(String(lower[..<range.lowerBound]))
            let right = normalizeComparisonTarget(String(lower[range.upperBound...]))
            return [left, right].filter { !$0.isEmpty }
        }

        if let range = lower.range(of: " versus ") {
            let left = normalizeComparisonTarget(String(lower[..<range.lowerBound]))
            let right = normalizeComparisonTarget(String(lower[range.upperBound...]))
            return [left, right].filter { !$0.isEmpty }
        }

        if let betweenRange = lower.range(of: "between "),
           let andRange = lower.range(of: " and ", range: betweenRange.upperBound..<lower.endIndex) {
            let left = normalizeComparisonTarget(String(lower[betweenRange.upperBound..<andRange.lowerBound]))
            let right = normalizeComparisonTarget(String(lower[andRange.upperBound...]))
            return [left, right].filter { !$0.isEmpty }
        }

        return []
    }

    private func normalizeComparisonTarget(_ text: String) -> String {
        extractQueryAnchorTerms(from: text).prefix(3).joined(separator: " ")
    }

    private func comparisonTargetCovered(_ target: String, in response: String) -> Bool {
        guard !target.isEmpty else { return true }
        let terms = target.split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return true }
        let lowerResponse = response.lowercased()
        let matched = terms.filter { lowerResponse.contains($0) }.count
        return Float(matched) / Float(terms.count) >= 0.5
    }

    /// Extract factual claims from response text
    private func extractClaims(from text: String) -> [String] {
        // Split into sentences
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text

        var claims: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Filter to sentences that contain facts (numbers, proper nouns, specific terms)
            if containsFactualContent(sentence) {
                claims.append(sentence)
            }
            return true
        }

        return claims
    }

    /// A citation marker as answers write it: "[S1]", or "[S1, S2]" for several sources (5.7).
    nonisolated static let citationMarkerPattern = #"\[S\d+(?:\s*[,;]\s*S?\d+)*\]"#

    /// A range of citations, with the word before it that led to it, read as its first citation alone (5.7): "are
    /// present in [S1] through [S15]." is "are present [S1].". Fact Check showed the claim as "are present in
    /// through." (demo copy of 3a9fcb8, 2026-10-20). Every place that keys a claim or a heading reads a range this way
    /// (`cleanClaimText` here and in `StructuredAnswer`, `headingKey`), because a claim keyed one way on one side and
    /// another way on the other loses its verdict (review, 2026-10-20). The word must stand alone, after a space or
    /// an opening parenthesis: "move-in [S1] through [S3]" keeps "move-in".
    nonisolated static func collapsingCitationRanges(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?:(?:\s+|(?<=\())(?i:in|from|across|throughout|within))?\s*("# + citationMarkerPattern
                + #")\s*(?:through|thru|to|[-\u2013\u2014])\s*"# + citationMarkerPattern,
            with: " $1", options: .regularExpression)
    }

    /// The answer's heading lines, as `headingKey` keys (5.7): a line of eight words or fewer ending in a colon, and a
    /// Markdown heading ("## Hotel Address in Lisbon") or a bold line on its own (`isBoldTitle`) whose words read as a
    /// title and not as a statement (`readsAsTitle`). A Markdown heading or a lead-in is a heading with or without a
    /// citation marker ("## Notice to Enter [S1]"); a bold line with one is a claim the answer cites (review,
    /// 2026-10-18). "## Subletting is allowed with written consent" states something, so it is a claim: as a heading it
    /// was left out of the check, and the source-only check left it out of the answer it rebuilds (second review,
    /// 2026-10-18).
    ///
    /// A bold title with a figure in it is a heading only when the answer's other lines give each of its figures too:
    /// "**24 hours' notice**" over "Except in an emergency [S1]." is the answer's only statement of the figure, so it is
    /// checked. A number that names a part ("Step 1", "Section 13", "Unit 4B") is not a figure. Numbers are read as
    /// `NumericValueExtractor` reads them, so a citation label or a list number at the start of a line is not one, a
    /// number written as a word ("Two") is not read, and two figures are the same when their values are, whatever their
    /// units. A Markdown heading or a lead-in is a heading whatever its numbers, as in `b70eea1`: the figure rule made
    /// "## Step 1" over unrelated steps a claim, and one claim that is not Supported switches off Gate E's pass on
    /// claims. Gate C still compares every number in the answer, headings included, with the passages (two reviews,
    /// 2026-10-18).
    nonisolated static func headingLines(in response: String) -> Set<String> {
        var keys: Set<String> = []
        var boldTitles: [String] = []
        var otherLines: [String] = []
        for raw in response.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let uncited = collapsingCitationRanges(line)
                .replacingOccurrences(of: citationMarkerPattern, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if uncited.hasPrefix("#") {
                if readsAsTitle(String(uncited.drop { $0 == "#" }), maxWords: nil) {
                    keys.insert(headingKey(line))
                } else {
                    otherLines.append(line)
                }
            } else if uncited.hasSuffix(":"), uncited.split(separator: " ").count <= 8 {
                // A lead-in introduces what follows ("You must bring:"), so it is a heading whatever its words, as in
                // `b70eea1`: read for a statement, most lead-ins were claims (third review, 2026-10-18).
                keys.insert(headingKey(line))
            } else if isBoldTitle(line) {
                boldTitles.append(line)
            } else {
                otherLines.append(line)
            }
        }
        if !boldTitles.isEmpty {
            // The figures the rest of the answer gives, read only when there is a bold title to compare.
            let givenFigures = otherLines.reduce(into: Set<String>()) {
                $0.formUnion(numberKeys(in: $1, countingParts: true))
            }
            for line in boldTitles where numberKeys(in: line, countingParts: false).isSubset(of: givenFigures) {
                keys.insert(headingKey(line))
            }
        }
        keys.remove("")
        return keys
    }

    /// The numbers a line gives, as keys to compare across lines (5.7): a value, so "1,850" and "1850" are one, or a
    /// name with a number in it, such as "Qwen-2.5-3B". Without `countingParts`, a number right after a word that names
    /// a part ("Step 1", "Section 13", "Unit 4B") is left out (`headingLines`).
    nonisolated private static func numberKeys(in line: String, countingParts: Bool) -> Set<String> {
        Set(
            NumericValueExtractor.mentions(inAnswer: line).compactMap { mention -> String? in
                // Figures in digits, as before 5.7: an amount in words is a claim's to check, not a heading's key.
                if mention.isSpelled { return nil }
                if !countingParts, let word = mention.precedingWord, partWords.contains(word) { return nil }
                if let identifier = mention.identifier { return "name:" + identifier.lowercased() }
                return "value:\(mention.value)"
            })
    }

    /// Words that name a part before its number, so the number is a label and not a figure (`numberKeys`). Not "day" or
    /// "week": "by day 30" is a deadline (second review, 2026-10-18).
    nonisolated private static let partWords: Set<String> = [
        "step", "steps", "part", "parts", "section", "sections", "chapter", "chapters", "article", "articles", "clause",
        "clauses", "unit", "units", "apartment", "suite", "room", "rooms", "building", "floor", "level", "item", "items",
        "page", "pages", "option", "options", "phase", "phases", "stage", "stages", "table", "tables", "figure",
        "figures", "appendix", "exhibit", "exhibits", "schedule", "number",
    ]

    /// Whether a line is only bold text that reads as a title (5.7): no citation marker inside it, and its words read
    /// as a title (`readsAsTitle`, eight words or fewer). "**Notice to Enter**", "**Unit 4B Pet Policy**" and
    /// "**Required Documents**" are titles; one with a figure in it is a heading only where `headingLines` finds the
    /// figure elsewhere in the answer. "**Yes, cats are allowed with a $400 deposit.**", "**Subletting is allowed**
    /// [S2]", "**No, pets are not allowed**" and "**Pets allowed with written consent**" are claims the answer makes in
    /// bold, and taking them for headings left them out of the check and out of Fact Check (two reviews, 2026-10-18).
    nonisolated static func isBoldTitle(_ line: String) -> Bool {
        guard line.hasPrefix("**"), line.hasSuffix("**"), line.count > 4 else { return false }
        let inner = line.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces)
        guard inner.range(of: citationMarkerPattern, options: .regularExpression) == nil else { return false }
        return readsAsTitle(inner, maxWords: 8)
    }

    /// Whether a heading's words read as a title rather than a statement (5.7): no full stop, question mark or
    /// exclamation mark at the end (a full-width one included) and at most `maxWords` words. Then a title that starts
    /// with a question word ("What Is Included", "What's Included") or is in Title Case ("Things to Do Nearby", "Fees
    /// You May Owe") is a title, as the model writes its titles, unless an answer follows a colon ("What is included:
    /// water and trash", "Pet Policy: No Dogs Allowed"). Otherwise it is a title when it has none of the words a
    /// statement turns on (a form of "be", "have" or "do", a modal verb, "not", "no", "yes", "never") and none of the
    /// words such as "allowed" or "paid" after its first word, where they state something ("Pets allowed with written
    /// consent"), as they do not before a noun ("Required documents"). Curly apostrophes are read as straight ones
    /// (three reviews, 2026-10-18).
    nonisolated private static func readsAsTitle(_ text: String, maxWords: Int?) -> Bool {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let last = text.last, !".!?\u{3002}\u{FF01}\u{FF1F}".contains(last) else { return false }
        let words = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard let first = words.first else { return false }
        if let maxWords, words.count > maxWords { return false }
        let answerFollowsColon = text.range(of: #":\s*\S"#, options: .regularExpression) != nil
        if !answerFollowsColon, questionWords.contains(first) || isTitleCase(text) { return true }
        return !makesStatement(text)
    }

    /// Whether text has a word a statement turns on, or a word such as "allowed" or "paid" after its first word (5.7),
    /// whatever its case (`readsAsTitle`). The source-only check keeps a claim that does even when it matches one of the
    /// draft's headings: a heading in Title Case or a lead-in can state something, and leaving it out of the answer the
    /// check rebuilds removed what it said (fourth review, 2026-10-18).
    nonisolated static func makesStatement(_ text: String) -> Bool {
        let words = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        return words.contains { statementWords.contains($0) }
            || words.dropFirst().contains { statementPredicates.contains($0) }
    }

    /// Whether every word starts with a capital except the short ones a title leaves in lower case ("Notice to Enter",
    /// "Things to Do Nearby"); a word that starts with a digit ("1st", "24-Hour") is not looked at (`readsAsTitle`,
    /// third review, 2026-10-18).
    nonisolated private static func isTitleCase(_ text: String) -> Bool {
        var sawCapital = false
        for word in text.split(whereSeparator: \.isWhitespace) {
            guard let initial = word.first(where: { $0.isLetter || $0.isNumber }), initial.isLetter else { continue }
            if initial.isUppercase {
                sawCapital = true
            } else if !titleSmallWords.contains(String(word.filter(\.isLetter)).lowercased()) {
                return false
            }
        }
        return sawCapital
    }

    /// The short words a title in Title Case leaves in lower case (`isTitleCase`).
    nonisolated private static let titleSmallWords: Set<String> = [
        "a", "an", "the", "and", "but", "or", "nor", "for", "so", "yet", "as", "at", "by", "in", "of", "off", "on",
        "per", "to", "up", "via", "vs", "with", "from", "into", "onto", "over", "than", "out",
    ]

    /// The words a statement turns on, which a title leaves out (`readsAsTitle`).
    nonisolated private static let statementWords: Set<String> = [
        "is", "are", "was", "were", "be", "been", "being", "am", "has", "have", "had", "does", "do", "did", "must",
        "can", "cannot", "could", "will", "would", "shall", "should", "may", "might", "not", "no", "yes", "never",
        "isn't", "aren't", "wasn't", "weren't", "hasn't", "haven't", "hadn't", "doesn't", "don't", "didn't", "can't",
        "couldn't", "won't", "wouldn't", "shouldn't", "mustn't",
    ]

    /// Words that state something when they follow a noun ("Pets allowed", "Late fees waived") and name a kind of
    /// thing when they lead ("Required Documents") (`readsAsTitle`, two reviews, 2026-10-18).
    nonisolated private static let statementPredicates: Set<String> = [
        "allowed", "permitted", "prohibited", "forbidden", "banned", "required", "included", "excluded", "due",
        "refundable", "available", "paid", "waived", "accepted", "provided", "covered", "charged", "welcome",
    ]

    /// The words a question-form title starts with (`readsAsTitle`).
    nonisolated private static let questionWords: Set<String> = [
        "what", "how", "who", "when", "where", "why", "which", "whose", "what's", "how's", "who's", "when's", "where's",
    ]

    /// A line or a claim reduced to its words, lowercased and without citation markers, for matching a claim against
    /// the answer's headings: the claim "Notice to Enter [S1]" matches the heading "## Notice to Enter" (5.7).
    nonisolated static func headingKey(_ text: String) -> String {
        collapsingCitationRanges(text).replacingOccurrences(of: citationMarkerPattern, with: "", options: .regularExpression)
            .lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    /// Check if sentence contains factual content worth verifying
    private func containsFactualContent(_ sentence: String) -> Bool {
        // Contains numbers
        if sentence.rangeOfCharacter(from: .decimalDigits) != nil { return true }

        // Contains measurement units
        let units = ["mg", "kg", "ml", "L", "mm", "cm", "m", "%", "psi", "kPa", "°"]
        if units.contains(where: { sentence.contains($0) }) { return true }

        // Contains specific patterns (codes, versions, etc.)
        let specificPatterns = ["version", "model", "type", "grade", "class", "level"]
        if specificPatterns.contains(where: { sentence.lowercased().contains($0) }) { return true }

        return false
    }

    private func buildCorpus(from chunks: [RetrievedChunk]) -> String {
        chunks.map { chunk -> String in
            let content = chunk.chunk.contextText
            return content.lowercased()
        }.joined(separator: " ")
    }

    private func evaluateClaim(
        _ claimInput: VerificationClaimInput,
        in chunks: [RetrievedChunk],
        corpus: String,
        numericEvidence: [NumericValueExtractor.Evidence],
        detectedContradiction: DetectedValueCheck.Contradiction? = nil,
        query: String
    ) -> RAGVerificationResult.ClaimResult {
        let claimText = cleanClaimText(claimInput.claim)
        let citedChunks = citedEvidence(for: claimInput.citations, in: chunks)
        let heuristicChunks = supportingEvidence(for: claimText, in: chunks)
        let supportingChunks = citedChunks.isEmpty ? heuristicChunks : citedChunks

        let citedCorpus = buildCorpus(from: citedChunks)
        let supportingCorpus = buildCorpus(from: supportingChunks)
        let citedCoverage = !citedChunks.isEmpty && isClaimCovered(claim: claimText, inCorpus: citedCorpus, query: query)
        let supportingCoverage = !supportingChunks.isEmpty && isClaimCovered(claim: claimText, inCorpus: supportingCorpus, query: query)
        let corpusCoverage = isClaimCovered(claim: claimText, inCorpus: corpus, query: query)
        let supportConfidence = claimSupportConfidence(for: claimText, evidence: supportingChunks, query: query)
        let resolvedEvidenceIds = supportingChunks.map { $0.chunk.id.uuidString }

        var verdict: RAGVerificationResult.ClaimResult.Verdict
        var confidence: Float
        var details: String

        if !claimInput.citations.isEmpty {
            if !citedChunks.isEmpty && citedCoverage && supportConfidence >= 0.58 {
                verdict = .supported
                confidence = max(0.65, min(1.0, supportConfidence))
                details = "Resolved \(citedChunks.count)/\(claimInput.citations.count) cited source(s) with strong support"
            } else if (!resolvedEvidenceIds.isEmpty && supportingCoverage) || corpusCoverage {
                verdict = .partial
                confidence = min(0.64, max(0.25, supportConfidence))
                if citedChunks.isEmpty {
                    details = "Claim overlaps retrieved evidence, but cited source ids couldn't be resolved"
                } else {
                    details = "Citations resolved weakly. Supporting evidence is incomplete or indirect"
                }
            } else {
                verdict = .unsupported
                confidence = min(0.24, max(0.05, supportConfidence * 0.5))
                details = citedChunks.isEmpty
                    ? "No cited evidence could be resolved for this claim"
                    : "Resolved citations didn't reliably support this claim"
            }
        } else if !resolvedEvidenceIds.isEmpty && supportingCoverage && supportConfidence >= 0.60 {
            verdict = .supported
            confidence = max(0.60, min(0.9, supportConfidence))
            details = "Strong support found in retrieved evidence"
        } else if (!resolvedEvidenceIds.isEmpty && supportingCoverage) || corpusCoverage {
            verdict = .partial
            confidence = min(0.60, max(0.2, supportConfidence))
            details = "Some supporting evidence exists, but the claim isn't fully anchored"
        } else {
            verdict = .unsupported
            confidence = min(0.20, max(0.05, supportConfidence * 0.5))
            details = "No reliable supporting evidence found in retrieved chunks"
        }

        // A sentence is not Supported while a figure it states is missing from the passages as a
        // value. The term overlap above counts "2.5" as found when the passages only hold it inside
        // a name, which is how "2.5 billion parameters" was Supported by a table row for
        // "Qwen-2.5-3B". An ordinal counts here from 5.7 (`NumericValueExtractor.isOrdinal`), though
        // not in the numeric gate: "the 16th day" was Supported by a passage that says "the 6th day". So does an amount
        // in words (`isSpelled`): "four hundred dollars" was Supported by a lease asking $300.00.
        if verdict == .supported,
            let missing = NumericValueExtractor.firstUnsupportedMention(
                in: claimText,
                evidence: numericEvidence,
                exempt: {
                    !(NumericValueExtractor.isCountedByGate($0) || NumericValueExtractor.isOrdinal($0) || $0.isSpelled)
                        || Self.isYear($0)
                })
        {
            verdict = .partial
            confidence = min(confidence, 0.55)
            details = "The figure \(missing.written) isn't stated in the retrieved passages"
        }

        // Nor while the passages state its amount only in another currency, or give another day of its month and
        // never this one (5.7, `DetectedValueCheck`). The value check above matches "€1,200" against "$1,200".
        if verdict == .supported, let contradiction = detectedContradiction {
            verdict = .partial
            confidence = min(confidence, 0.55)
            details = "The passages state \(contradiction.stated), not \(contradiction.written)"
        }

        // Nor while it gives a year no passage gives and the sentence it rests on gives another one. A year alone is
        // exempt above, because an answer can take it from the document's own details; through 5.9 that also let
        // "founded in 1998" be Supported by "founded in 1989" (2026-12-24).
        if verdict == .supported,
            let year = Self.contradictedYear(
                in: claimText, passage: supportingChunks.first?.chunk.contextText, corpus: corpus,
                evidence: numericEvidence)
        {
            verdict = .partial
            confidence = min(confidence, 0.55)
            details = "\(year.written) isn't stated in the retrieved passages, which give \(year.stated)"
        }

        // Nor while the passage it rests on says the opposite: one of the two is negative and the
        // other isn't. The overlap above counted "Pets are allowed with a refundable deposit of four
        // hundred dollars" as Supported by a lease that says pets are not allowed, because three of
        // its nine words are in it (ClaimCheckEvaluationTests, 2026-10-09). The rule is the one
        // "Check a Claim" has used since 5.7 began (`ClaimCheck.negationDiffers`), applied to the
        // sentence of the passage that shares the most words with the claim (5.7).
        if verdict == .supported,
            let passage = supportingChunks.first,
            let sentence = ClaimCheck.matchingSentence(
                for: claimText, in: passage.chunk.contextText),
            ClaimCheck.negationDiffers(claimText, sentence)
        {
            verdict = .partial
            confidence = min(confidence, 0.5)
            details = "The passage it rests on says the opposite"
        }

        // Nor while its words are in the passages but no one sentence of them says it (5.7,
        // `ClaimCheck.wordsAreScattered`): "The landlord may enter with notice." against a lease that
        // names the landlord in one sentence and notice in another.
        if verdict == .supported,
            ClaimCheck.wordsAreScattered(
                claimText, across: supportingChunks.map(\.chunk.contextText), question: query)
        {
            verdict = .partial
            confidence = min(confidence, 0.5)
            details = "The passages hold its words, but no one sentence of them says it"
        }

        return RAGVerificationResult.ClaimResult(
            claim: claimText,
            verdict: verdict,
            confidence: confidence,
            details: details,
            citations: claimInput.citations,
            resolvedEvidenceIds: resolvedEvidenceIds
        )
    }

    /// A year the claim states and no passage does, with the year that the passage's closest sentence states instead.
    /// Nil when that sentence gives no other year, or lacks the words beside the claim's year: "The three-year lease
    /// starts in 2024" does not deny "The three-year lease ends in 2027".
    nonisolated static func contradictedYear(
        in claim: String, passage: String?, corpus: String, evidence: [NumericValueExtractor.Evidence]
    ) -> (written: String, stated: String)? {
        let years = NumericValueExtractor.mentions(inAnswer: claim).filter { isYear($0) }
        guard
            let missing = years.first(where: {
                !corpus.contains($0.digits) && !NumericValueExtractor.isSupported($0, by: evidence)
            }), let passage, let sentence = ClaimCheck.matchingSentence(for: claim, in: passage),
            let place = claim.range(of: missing.digits)
        else { return nil }
        // The two words before the year, or the ones after it when it opens the claim ("In 1998 the company was founded").
        func words(_ text: Substring) -> [String] {
            contentWordTerms(in: String(text)).filter { !$0.allSatisfy(\.isNumber) }
        }
        let before = words(claim[..<place.lowerBound]).suffix(2)
        let beside = before + words(claim[place.upperBound...]).prefix(2 - before.count)
        let inSentence = words(sentence[...])
        guard beside.allSatisfy({ word in inSentence.contains { $0.hasPrefix(word) || word.hasPrefix($0) } }) else {
            return nil
        }
        let written = Set(years.map(\.digits))
        let other = NumericValueExtractor.mentions(inAnswer: sentence).first { isYear($0) && !written.contains($0.digits) }
        return other.map { (missing.digits, $0.digits) }
    }

    /// The words of a sentence with three or more letters or digits, less a few English function words. The coverage
    /// check falls back to these when `NLTagger` finds no noun or number in the sentence; it works in every script
    /// that separates words with spaces or punctuation, including Greek, which the tagger has no word classes for.
    nonisolated static func contentWordTerms(in text: String) -> [String] {
        let fillers: Set<String> = [
            "the", "and", "for", "are", "was", "were", "but", "not", "with", "that", "this", "these", "those",
            "from", "has", "have", "had", "its", "their", "there", "than", "then", "into", "can", "may", "will",
            "all", "any", "one", "per", "you", "your", "they", "them", "which", "who", "what", "when", "where",
            "should", "would", "could", "must", "also", "been", "being", "our", "his", "her", "she", "him",
        ]
        var seen = Set<String>()
        return text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !fillers.contains($0) && seen.insert($0).inserted }
    }

    /// Whether a text is written in a script without spaces between words (Chinese, Japanese, Thai, Lao, Khmer,
    /// Myanmar), where splitting on spaces gives whole clauses rather than words.
    nonisolated static func usesUnspacedScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,  // kana, Han
                0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF:  // Thai, Lao, Myanmar, Khmer
                return true
            default:
                return false
            }
        }
    }

    /// Whether a sentence states a value the numeric gate counts, other than a plain year (5.9).
    nonisolated static func statesValue(_ text: String) -> Bool {
        NumericValueExtractor.mentions(inAnswer: text).contains {
            NumericValueExtractor.isCountedByGate($0) && !isYear($0)
        }
    }

    /// Check if claim text appears in corpus (fuzzy matching)
    func isClaimCovered(claim: String, inCorpus corpus: String, query: String) -> Bool {
        // Extract key terms from claim (nouns, numbers, codes)
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = claim

        var keyTerms: [String] = []
        tagger.enumerateTags(in: claim.startIndex..<claim.endIndex, unit: .word, scheme: .lexicalClass) { tag, range in
            if let tag = tag, tag == .noun || tag == .number {
                let word = String(claim[range]).lowercased()
                if word.count >= 3 {
                    keyTerms.append(word)
                }
            }
            return true
        }

        // A sentence the tagger finds no nouns in (a language it does not tag, or a tagger that tags nothing, as the
        // iOS 27 Simulator's did for "The security deposit is two months of rent.") is checked on its content words
        // instead of passing as covered with nothing compared (5.7). Since 5.9 also when the tagger found only
        // numbers: such a sentence was judged on its number alone, so "The warranty coverage for the battery pack is
        // 45 C." was covered by any passage holding 45.
        // Not for a script written without spaces: its "words" would be whole clauses, found only in a verbatim copy.
        if !keyTerms.contains(where: { $0.contains(where: \.isLetter) }) && !Self.usesUnspacedScript(claim) {
            keyTerms = Self.contentWordTerms(in: claim)
        }

        // Also extract numbers
        keyTerms.append(contentsOf: extractNumbers(from: claim))
        guard !keyTerms.isEmpty else { return true }  // No words at all to compare

        // The question's words count as found only in a claim that states no value (5.9, 2026-11-23). A claim that
        // states one must find in the passages the words that say what the value is: "The warranty coverage for the
        // battery pack is 45 C [S20]" was covered because "warranty" and "coverage" were in the question, while the
        // passage gave 45 C as a table's "Primary answer" (`Docs/ai/plans/consistent-answers.md`, item 3). A claim
        // without a value, such as a restated question in a refusal, keeps the question's words.
        let queryTerms = Self.statesValue(claim) ? Set<String>() : Set(extractQueryAnchorTerms(from: query))

        // Require majority of key terms to appear in corpus or query
        let foundCount = keyTerms.filter { term in
            if corpus.contains(term) || queryTerms.contains(term) {
                return true
            }
            // Plural/singular stemming checks
            if term.hasSuffix("s") {
                let singular = String(term.dropLast())
                if corpus.contains(singular) || queryTerms.contains(singular) {
                    return true
                }
            }
            if term.hasSuffix("ies") {
                let singular = String(term.dropLast(3)) + "y"
                if corpus.contains(singular) || queryTerms.contains(singular) {
                    return true
                }
            }
            if term.hasSuffix("y") {
                let plural = String(term.dropLast()) + "ies"
                if corpus.contains(plural) || queryTerms.contains(plural) {
                    return true
                }
            }
            // Reverse checks (corpus/query has singular, term is singular, check if plural matches)
            let pluralReg = term + "s"
            if corpus.contains(pluralReg) || queryTerms.contains(pluralReg) {
                return true
            }
            let pluralEs = term + "es"
            if corpus.contains(pluralEs) || queryTerms.contains(pluralEs) {
                return true
            }
            return false
        }.count

        return Float(foundCount) / Float(keyTerms.count) >= 0.5
    }

    private func supportingEvidence(for claim: String, in retrievedChunks: [RetrievedChunk]) -> [RetrievedChunk] {
        let claimTokens = keywordTokens(from: claim)

        let scored = retrievedChunks.map { chunk -> (RetrievedChunk, Float) in
            let content = chunk.chunk.contextText
            let contentTokens = keywordTokens(from: content)
            let overlapCount = claimTokens.intersection(contentTokens).count
            let overlapScore = claimTokens.isEmpty ? 0 : Float(overlapCount) / Float(max(claimTokens.count, 1))
            let directMatch = !normalizeForMatch(claim).isEmpty && normalizeForMatch(content).contains(normalizeForMatch(claim))
            let directBoost: Float = directMatch ? 1.0 : 0.0
            let score = max(directBoost, min(1.0, (chunk.similarityScore * 0.35) + (overlapScore * 0.65)))
            return (chunk, score)
        }

        return scored
            .filter { $0.1 >= 0.18 }
            .sorted { lhs, rhs in
                if lhs.1 == rhs.1 {
                    return lhs.0.similarityScore > rhs.0.similarityScore
                }
                return lhs.1 > rhs.1
            }
            .prefix(3)
            .map { $0.0 }
    }

    private func citedEvidence(for citations: [String], in retrievedChunks: [RetrievedChunk]) -> [RetrievedChunk] {
        let resolved = citations.compactMap { citation -> RetrievedChunk? in
            guard let index = citationIndex(from: citation), retrievedChunks.indices.contains(index) else {
                return nil
            }
            return retrievedChunks[index]
        }

        return resolved.reduce(into: [RetrievedChunk]()) { partial, chunk in
            if !partial.contains(where: { $0.chunk.id == chunk.chunk.id }) {
                partial.append(chunk)
            }
        }
    }

    private func claimSupportConfidence(for claim: String, evidence: [RetrievedChunk], query: String) -> Float {
        guard !evidence.isEmpty else { return 0.0 }
        let topEvidence = evidence[0]
        let content = topEvidence.chunk.contextText
        let contentTokens = keywordTokens(from: content)
        let claimTokens = Self.claimTokensToScore(
            keywordTokens(from: claim), contentTokens: contentTokens, queryTokens: keywordTokens(from: query))
        let overlap = claimTokens.isEmpty ? 0 : Float(claimTokens.intersection(contentTokens).count) / Float(max(claimTokens.count, 1))
        return min(1.0, max(0.2, (topEvidence.similarityScore * 0.5) + (overlap * 0.5)))
    }

    /// The claim's words that the overlap is scored on. A word the claim repeats from the question and
    /// the passage does not hold is left out: "Chicken should reach 165°F." asked as "What temperature
    /// should chicken reach?" scored half its words against "Internal temperatures: chicken 165°F", so a
    /// right, cited answer read Partial at 56% (the owner's iPhone, 2026-11-19). Only question words
    /// leave; a figure or a name the question did not ask about still has to be in the passage, so
    /// "Chicken should reach 145°F." keeps "145" and still scores half. If every word would leave, all
    /// of them are scored.
    nonisolated static func claimTokensToScore(
        _ claimTokens: Set<String>, contentTokens: Set<String>, queryTokens: Set<String>
    ) -> Set<String> {
        let echoed = claimTokens.intersection(queryTokens).subtracting(contentTokens)
        let scored = claimTokens.subtracting(echoed)
        return scored.isEmpty ? claimTokens : scored
    }

    private func keywordTokens(from text: String) -> Set<String> {
        Set(
            text.lowercased()
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
                .filter { $0.count > 2 }
        )
    }

    private func cleanClaimText(_ text: String) -> String {
        Self.collapsingCitationRanges(text)
            .replacingOccurrences(of: #"\s*"# + Self.citationMarkerPattern, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func citationIndex(from citation: String) -> Int? {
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

    private func normalizeForMatch(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
    }

    /// Extract numbers from text (including decimals, fractions, percentages, spec codes).
    /// Used for the claim check's term overlap only. The numeric gate reads values through
    /// `NumericValueExtractor`.
    private func extractNumbers(from text: String) -> [String] {
        // Pattern matches: grade codes (0W-30, A2-70), integers, decimals, fractions, percentages
        let patterns = [
            #"[A-Z0-9]+[-][A-Z0-9]+"#,  // Grade/spec codes: 0W-30, ISO-9001, A2-70
            #"\b\d+(?:\.\d+)?(?:/\d+)?(?:\s*%)?(?:\s*(?:mg|kg|ml|L|mm|cm|m|psi|kPa))?\b"#  // Numbers with units
        ]

        var allMatches: [String] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text))
            for match in matches {
                if let range = Range(match.range, in: text) {
                    allMatches.append(String(text[range]))
                }
            }
        }
        return allMatches
    }

    /// Detect contradictions in retrieved chunks
    /// ULTRA CONSERVATIVE: Only flag when SAME measurement type has conflicting values
    /// Documents have hundreds of different numbers (page refs, part numbers, specs) - NOT contradictions!
    private func detectContradictions(in chunks: [RetrievedChunk]) -> [String] {
        var contradictions: [String] = []

        // Look for negation patterns near similar content
        let negationIndicators = ["not", "never", "no longer", "unlike", "instead of", "rather than", "contrary to"]

        // ULTRA CONSERVATIVE: Only look for explicit "X is Y" vs "X is not Y" patterns
        // Do NOT flag different numbers as contradictions - car manuals have MANY different specs
        // Examples that are NOT contradictions:
        //   - MS-12991 (standard) vs 2.4L (engine size) vs 532 (page number)
        //   - 5W-40 (1.4L engine) vs 0W-20 (2.4L engine) - different engines!
        //   - Front tire 35 PSI vs Rear tire 32 PSI - different locations!

        // Only flag when negation DIRECTLY contradicts a previous positive claim
        for i in 0..<chunks.count {
            for j in (i+1)..<chunks.count {
                let content1 = chunks[i].chunk.content.lowercased()
                let content2 = chunks[j].chunk.content.lowercased()

                for indicator in negationIndicators {
                    // Check for pattern: "X is Y" in chunk1 vs "X is not Y" in chunk2
                    if content2.contains(indicator) {
                        // Extract the negated claim context (5 words around negation)
                        if let negRange = content2.range(of: indicator) {
                            let startIdx = content2.index(negRange.lowerBound, offsetBy: -30, limitedBy: content2.startIndex) ?? content2.startIndex
                            let endIdx = content2.index(negRange.upperBound, offsetBy: 30, limitedBy: content2.endIndex) ?? content2.endIndex
                            let negContext = String(content2[startIdx..<endIdx])

                            // Check if chunk1 has the opposite claim (same subject, no negation)
                            let negatedTerms = Set(negContext.split(separator: " ").map { String($0) }.filter { $0.count > 5 && $0 != indicator })
                            let terms1 = Set(content1.split(separator: " ").map { String($0) }.filter { $0.count > 5 })
                            let overlap = negatedTerms.intersection(terms1)

                            // Require VERY high overlap (7+ shared terms) AND no negation in chunk1
                            let hasNegationInChunk1 = negationIndicators.contains { content1.contains($0) }
                            if overlap.count >= 7 && !hasNegationInChunk1 {
                                contradictions.append("Possible contradiction near '\(indicator)'")
                                break
                            }
                        }
                    }
                }
            }
        }

        // REMOVED: The numeric comparison logic that caused false positives
        // Different numbers for different specs are NOT contradictions.
        // Only explicit negation patterns ("is" vs "is not") warrant contradiction flags.

        return Array(Set(contradictions))  // Deduplicate
    }
}

// MARK: - Abstention Response

extension VerificationGateService {

    /// Generate an abstention response when verification fails. Only Chat shows the message with its Details button; an
    /// answer asked through Siri or Shortcuts is the text alone.
    nonisolated func generateAbstentionResponse(
        query: String,
        verificationResult: RAGVerificationResult,
        retrievedChunks: [RetrievedChunk],
        askedInChat: Bool
    ) -> String {
        let failedGates = verificationResult.failedGates

        if failedGates.contains(.retrievalConfidence) {
            return "I couldn't find sufficiently relevant information in the documents to answer this question confidently. The retrieved content may not directly address your query about: \"\(query.prefix(50))\(query.count > 50 ? "..." : "")\""
        }

        if failedGates.contains(.numericSanity) {
            return "I found some relevant information, but I'm not confident about the specific numbers or values. "
                + (askedInChat
                    ? "To check them, tap this message, then Details, and read the passages."
                    : "Please check them in the documents.")
        }

        if failedGates.contains(.semanticGrounding) {
            return "My response doesn't appear to be well-supported by the source documents. The answer to your question may not be present in the available materials. Please try rephrasing or check the documents directly."
        }

        if failedGates.contains(.domainIsolation) {
            return "The retrieved evidence crossed incompatible domains, so I refused to blend it into one answer. Please narrow the question or retrieve more domain-specific material."
        }

        if failedGates.contains(.quoteFaithfulness) {
            return "I found potential inaccuracies in how I expanded abbreviations or attributed information to source documents. The response may mix up similar terms. Please verify abbreviation definitions against the original documents."
        }

        if failedGates.contains(.generationQuality) {
            return "The generated response appears to contain repetitive or low-quality output. This may happen when source documents contain many similar entries. Please try rephrasing your question to get a more focused answer."
        }

        if failedGates.contains(.contradictionSweep) {
            return "I found potentially contradicting information in the documents. "
                + (askedInChat
                    ? "To see which applies to your situation, tap this message, then Details, and read the passages."
                    : "Please check the documents to see which applies to your situation.")
        }

        // Generic abstention
        return "I'm not confident enough in my answer to provide it. The verification checks suggest the response may not be fully grounded in the source documents."
    }
}
