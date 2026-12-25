//
//  CheckClaimIntent.swift
//  OpenIntelligence
//

import AppIntents
import Foundation
import NaturalLanguage

/// Checks a sentence against the active library without writing an answer (5.7). The six passages
/// that match it best are found as "Find Passages" finds them, by the sentence's embedding and its
/// keywords, and the claim check a Standard answer goes through judges whether they hold it up
/// (`ClaimCheck.check`). That check compares the sentence's key words, which Apple's noun tagger
/// picks, its figures and the passages' retrieval scores. No language model judges the sentence.
@available(iOS 26.0, macOS 26.0, *)
struct CheckClaimIntent: AppIntent {
    static var title: LocalizedStringResource = "Check a Claim"
    static var description: IntentDescription = .init(
        "Checks whether the words and figures in your active library hold up a sentence, and names the passage it was checked against.",
        categoryName: "Documents",
        searchKeywords: ["check", "verify", "fact", "claim", "support", "source"]
    )

    static var openAppWhenRun: Bool = false

    // What it returns comes from the person's documents, so a locked device asks to be unlocked first (5.9.1).
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Claim", description: "The sentence to check")
    var claim: String

    static var parameterSummary: some ParameterSummary {
        Summary("Check \(\.$claim) against my documents")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let journal = VerificationJournal.Span("intent.CheckClaimIntent")
        defer { journal.end() }
        do {
            let wanted = claim.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !wanted.isEmpty else {
                throw $claim.needsValueError("What should I check?")
            }
            Log.info("[Shortcuts] Check a Claim invoked (claimChars=\(wanted.count))", category: .pipeline)

            let engine = await MainActor.run { IntentSupport.engineForOneAction() }
            try await IntentSupport.waitForDocuments(of: engine)
            // A shortcut can branch on "Not found", so a library that can't be searched yet stops the action instead.
            if let reason = await engine.reasonNotToSearch(again: "check") { throw OIIntentError(reason) }
            let chunks: [RetrievedChunk]
            do {
                chunks = Array(try await engine.searchDocumentsRaw(query: wanted, topK: 6).prefix(6))
            } catch {
                throw OIIntentError("The search didn't finish: \(error.localizedDescription)")
            }
            let outcome = await ClaimCheck.check(wanted, against: chunks)
            Log.info(
                "[Shortcuts] Check a Claim: \(outcome.verdict.label) from \(chunks.count) passage(s)\(outcome.numberMismatch ? ", a number did not match" : "")\(outcome.negationDiffers ? ", a negation differs" : "")",
                category: .pipeline)
            return .result(
                value: outcome.verdict.label,
                dialog: IntentDialog(stringLiteral: ClaimCheck.sentence(outcome)))

        } catch {
            journal.fail(error)
            throw error
        }
    }
}

/// What "Check a Claim" decides, says and returns.
nonisolated enum ClaimCheck {
    enum Verdict: Equatable {
        case supported, partial, unsupported, notFound

        /// The value the action returns, which a shortcut can test.
        var label: String {
            switch self {
            case .supported: return "Supported"
            case .partial: return "Partly supported"
            case .unsupported: return "Not supported"
            case .notFound: return "Not found"
            }
        }
    }

    struct Outcome {
        let verdict: Verdict
        /// "Lease.pdf, page 3": the passage the verdict rests on, or the closest one.
        let source: String?
        let numberMismatch: Bool
        let negationDiffers: Bool
    }

    /// The claim check on these passages, with the sentence as its one claim. The query is left
    /// empty: the check counts a word found in the question as covered, and here the question would
    /// be the sentence itself, which would cover every word of it. Word overlap cannot tell "pets are
    /// allowed" from "pets are not allowed", so a supported sentence whose matching sentence in the
    /// passage disagrees with it about a negation is only partly supported. Only that one sentence
    /// is compared: a "not" in the sentence after it says nothing about this one.
    static func check(_ claim: String, against chunks: [RetrievedChunk]) async -> Outcome {
        guard !chunks.isEmpty else {
            return Outcome(verdict: .notFound, source: nil, numberMismatch: false, negationDiffers: false)
        }
        let result = await VerificationGateService.shared.verify(
            response: claim,
            query: "",
            retrievedChunks: chunks,
            topScores: chunks.map(\.similarityScore),
            structuredClaims: [StructuredRAGClaim(claim: claim, citations: [], isExtracted: false)]
        )
        let claimResult = result.claimResults.first
        var verdict = Self.verdict(claimResult?.verdict)
        // The gate takes a sentence's key words from Apple's noun tagger and counts a sentence it
        // finds no nouns in as covered, which is every sentence where the tagger has no model (the
        // iOS Simulator, and a language it does not tag). So a partial verdict also needs half the
        // sentence's content words in the passages.
        if verdict == .partial, Self.contentWordCoverage(claim, in: chunks) < 0.5 { verdict = .unsupported }
        // The passage the gate's evidence starts with, which its confidence was taken from.
        let resolved = (claimResult?.resolvedEvidenceIds ?? []).lazy
            .compactMap { id in chunks.first { $0.chunk.id.uuidString == id } }.first
        let passage = resolved ?? chunks.first
        var negationDiffers = false
        if let passage, verdict != .unsupported,
            let sentence = Self.matchingSentence(for: claim, in: passage.chunk.contextText)
        {
            negationDiffers = Self.negationDiffers(claim, sentence)
            if negationDiffers, verdict == .supported { verdict = .partial }
        }
        let numberMismatch = result.gateResults.contains { $0.gate == .numericSanity && !$0.passed }
        let source = passage.map { chunk -> String in
            let name = chunk.sourceDocument.isEmpty ? "a document" : chunk.sourceDocument
            guard let page = chunk.pageNumber ?? chunk.chunk.metadata.pageNumber else { return name }
            return "\(name), page \(page)"
        }
        return Outcome(
            verdict: verdict, source: source, numberMismatch: numberMismatch, negationDiffers: negationDiffers)
    }

    /// The share of the claim's content words that the passages hold, as whole words.
    static func contentWordCoverage(_ claim: String, in chunks: [RetrievedChunk]) -> Double {
        let wanted = contentWords(claim)
        guard !wanted.isEmpty else { return 1 }
        let held = chunks.reduce(into: Set<String>()) { held, chunk in
            held.formUnion(contentWords(chunk.chunk.contextText))
        }
        return Double(wanted.intersection(held).count) / Double(wanted.count)
    }

    /// Words of three letters or more and numbers, without the commonest English words: the rule an
    /// answer's quote is picked by (`StructuredAnswer.quote`).
    static func contentWords(_ text: String) -> Set<String> {
        let common: Set<String> = [
            "the", "and", "for", "with", "that", "this", "from", "are", "was", "were", "has", "have",
            "not", "but", "you", "your", "its", "their", "they", "will", "can", "may", "which", "what",
            "when", "there", "been", "also", "into", "than", "then", "each", "any", "all", "per",
        ]
        let tokens = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(tokens.filter { !common.contains($0) && ($0.count >= 3 || $0.allSatisfy(\.isNumber)) })
    }

    /// The sentence of a passage that shares the most content words with the claim, the first of
    /// them on a tie, or nil when none shares one. A table row counts as one sentence.
    static func matchingSentence(for claim: String, in text: String) -> String? {
        let wanted = contentWords(claim)
        guard !wanted.isEmpty else { return nil }
        var best: String?
        var bestShared = 0
        for sentence in EvidenceLineSplitter.lines(in: text).flatMap(EvidenceLineSplitter.units(in:)) {
            let shared = contentWords(sentence).intersection(wanted).count
            if shared > bestShared {
                best = sentence
                bestShared = shared
            }
        }
        return best
    }

    static func verdict(_ gateVerdict: RAGVerificationResult.ClaimResult.Verdict?) -> Verdict {
        switch gateVerdict {
        case .supported?: return .supported
        case .partial?: return .partial
        case .unsupported?, nil: return .unsupported
        }
    }

    /// Whether one of the two is negative (`hasNegation(_:against:)`) and the other isn't. When both say
    /// "without" something the other names, in a clause that says something before it, that "without" is
    /// common ground and the other negations of that clause decide: "Pets are allowed without written
    /// permission from the landlord" against "Pets are not allowed without written permission from the
    /// landlord" read as agreeing until 5.7, because both counted as negative (`ClaimCheckEvaluationTests`'
    /// flipped "not", a known gap from 2026-10-09). Only that clause: a "not" in another one ("..., but
    /// smoking is not allowed") says nothing about it, and a clause that is only the "without" ("Without a
    /// receipt, returns are refused") leaves the rule nothing to compare (review, 2026-10-20).
    static func negationDiffers(_ claim: String, _ sentence: String) -> Bool {
        let claimSide = resolvingWithout(claim, against: sentence)
        let sentenceSide = resolvingWithout(sentence, against: claim)
        let claimText = resolvingNo(claimSide.text, against: sentence)
        let sentenceText = resolvingNo(sentenceSide.text, against: claim)
        let claimNegative = hasNegation(claimText, in: ownNegationLanguage(of: claim, beside: sentence))
        if claimNegative != hasNegation(sentenceText, in: ownNegationLanguage(of: sentence, beside: claim)) { return true }
        guard claimNegative, claimSide.keepsNamedWithout, sentenceSide.keepsNamedWithout,
            let claimClause = clauseHoldingWithout(claimText),
            let sentenceClause = clauseHoldingWithout(sentenceText)
        else { return false }
        return hasNegation(withoutAsWith(claimClause)) != hasNegation(withoutAsWith(sentenceClause))
    }

    /// The first clause of `text` that says "without" after at least two words of its own, or nil. A clause ends at
    /// a mark of punctuation or at "but", "however", "although", "though", "whereas" or "while".
    static func clauseHoldingWithout(_ text: String) -> String? {
        let clauses = text.lowercased()
            .replacingOccurrences(
                of: #"\b(?:but|however|although|though|whereas|while)\b"#, with: ".", options: .regularExpression
            )
            .split(whereSeparator: { ".,;:!?()\n".contains($0) })
        for clause in clauses {
            let words = clause.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
            if let at = words.firstIndex(of: "without"), at >= 2 { return String(clause) }
        }
        return nil
    }

    /// `hasNegation`, counting "without" only when what it is without is named in `other` (5.7). The handbook's
    /// "your child may return after being fever-free for 24 hours without fever-reducing medicine" denies nothing in
    /// the claim "The child must also be kept home with fever ≥100.4°F, vomiting/diarrhea, or pink eye until
    /// cleared.", and Fact Check marked that claim "The passage it rests on says the opposite" (demo copy of 1c913bf
    /// in the iOS 27 Simulator, 2026-10-20). "The landlord may enter without notice" against a passage that requires
    /// notice still reads as the opposite, because notice is named in both. What follows "without" is read up to the
    /// end of its clause or a joining word, leaving out a leading article, and its last word is the one looked for.
    static func hasNegation(_ text: String, against other: String) -> Bool {
        hasNegation(resolvingNo(resolvingWithout(text, against: other).text, against: other))
    }

    /// `text`, lowercased, with each "no" taken out (written as two spaces) when nothing it denies is named in
    /// `other` (5.8), the rule "without" has had since 5.7. The guide's list item "30 candidate passages, a
    /// similarity floor of 0.28, no query expansion, ..." denies query expansion and nothing else, and Fact Check
    /// marked the right answer "The similarity floor in Standard mode is 0.28." as "The passage it rests on says the
    /// opposite" (owner's iPhone, 2026-11-18 20:45, "0 of 1 Verified"; 4 of the entity set's 23 right claims, before
    /// and after the entity-binding change). What "no" denies is read up to the end of its clause, a joining word or
    /// a verb, at most four words; a word counts as named when the other text holds it, singular or plural. A "no"
    /// with nothing after it ("The answer is no."), or one that denies the whole clause ("no longer", "under no
    /// circumstances", "no one"), stays.
    static func resolvingNo(_ text: String, against other: String) -> String {
        let lowered = text.lowercased()
        guard !RetrievalAblation.isOff(.noNamedOnly),
            lowered.range(of: #"\bno\b"#, options: .regularExpression) != nil,
            let no = try? NSRegularExpression(pattern: #"\bno\b([^.,;:!?()\n]*)"#)
        else { return lowered }
        func stem(_ word: String) -> String {
            if word.count > 4, word.hasSuffix("es") { return String(word.dropLast(2)) }
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
            return word
        }
        let named = Set(contentWords(other).map(stem))
        let wholeClause: Set<String> = [
            "longer", "one", "circumstance", "circumstances", "case", "means", "time", "account", "way", "event",
            "point", "matter", "doubt",
        ]
        let ending: Set<String> = [
            "for", "and", "or", "but", "in", "on", "at", "to", "until", "unless", "if", "before", "after", "while",
            "when", "from", "by", "of", "with", "without", "is", "are", "was", "were", "be", "been", "will", "shall",
            "may", "can", "must", "should", "would", "could", "do", "does", "applies", "apply",
        ]
        let source = lowered as NSString
        var kept = lowered as NSString
        for match in no.matches(in: lowered, range: NSRange(location: 0, length: source.length)) {
            var object: [String] = []
            for word in source.substring(with: match.range(at: 1)).split(whereSeparator: {
                !$0.isLetter && !$0.isNumber
            }).map(String.init) {
                if ending.contains(word) { break }
                object.append(word)
                if object.count == 4 { break }
            }
            guard let first = object.first, !wholeClause.contains(first) else { continue }
            let denied = contentWords(object.joined(separator: " ")).map(stem)
            guard !denied.isEmpty, named.isDisjoint(with: denied) else { continue }
            kept =
                kept.replacingCharacters(in: NSRange(location: match.range.location, length: 2), with: "  ")
                as NSString
        }
        return kept as String
    }

    /// `text`, lowercased, with each "without" whose object `other` does not name written as "with", and
    /// whether a "without" whose object `other` names is left in it.
    static func resolvingWithout(_ text: String, against other: String) -> (text: String, keepsNamedWithout: Bool) {
        let lowered = text.lowercased()
        guard lowered.contains("without"),
            let without = try? NSRegularExpression(pattern: #"\bwithout\b([^.,;:!?()\n]*)"#)
        else { return (lowered, false) }
        let named = Set(other.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let leading: Set<String> = ["a", "an", "the", "any", "your", "their", "his", "her", "its", "our", "my"]
        let joining: Set<String> = [
            "for", "and", "or", "but", "in", "on", "at", "to", "until", "unless", "if", "before", "after", "while",
            "when", "from", "by", "of", "with",
        ]
        let source = lowered as NSString
        var kept = lowered as NSString
        var keepsNamed = false
        for match in without.matches(in: lowered, range: NSRange(location: 0, length: source.length)) {
            var object: [String] = []
            let words = source.substring(with: match.range(at: 1)).split { !$0.isLetter && !$0.isNumber }
            for word in words.map(String.init) {
                if joining.contains(word) { break }
                if object.isEmpty, leading.contains(word) { continue }
                object.append(word)
                if object.count == 4 { break }
            }
            let isNamed =
                object.last.map { head in
                    named.contains(head) || named.contains(head + "s")
                        || (head.hasSuffix("s") && named.contains(String(head.dropLast())))
                } ?? false
            // The same length, so the ranges of the matches after this one still hold.
            if isNamed {
                keepsNamed = true
            } else {
                kept =
                    kept.replacingCharacters(in: NSRange(location: match.range.location, length: 7), with: "with   ")
                    as NSString
            }
        }
        return (kept as String, keepsNamed)
    }

    /// Every "without" in `text` written as "with", at the same length.
    private static func withoutAsWith(_ text: String) -> String {
        text.replacingOccurrences(of: #"\bwithout\b"#, with: "with   ", options: .regularExpression)
    }

    /// Whether the claim's own words, three or more of them, are spread across `texts` with no one sentence
    /// holding two. A word the question holds is not the claim's own. "The landlord may enter with notice."
    /// against a lease whose landlord is in its pets sentence and whose notice is in its moving-out sentence read
    /// Supported until 5.7: the word check found both nouns and nothing said where (`ClaimCheckEvaluationTests`,
    /// a known gap from 2026-10-09). A table row counts as one sentence (`EvidenceLineSplitter.units`).
    static func wordsAreScattered(_ claim: String, across texts: [String], question: String) -> Bool {
        let own = contentWords(claim).subtracting(contentWords(question))
        guard own.count >= 3 else { return false }
        for text in texts {
            for statement in statements(in: text) where contentWords(statement).intersection(own).count >= 2 {
                return false
            }
        }
        return true
    }

    /// The statements of a passage for `wordsAreScattered`: its sentences, a table row as one, and a list as one
    /// together with the line before it, since a list item alone is rarely a sentence ("Kit contents:", then "- Pump",
    /// "- Hose", "- Gauge"; review, 2026-10-20).
    static func statements(in text: String) -> [String] {
        let lines = EvidenceLineSplitter.lines(in: text)
        var result: [String] = []
        var index = 0
        while index < lines.count {
            guard isListItem(lines[index]) else {
                result += EvidenceLineSplitter.units(in: lines[index])
                index += 1
                continue
            }
            var block = index > 0 ? [lines[index - 1]] : []
            while index < lines.count, isListItem(lines[index]) {
                block.append(lines[index])
                index += 1
            }
            result.append(block.joined(separator: " "))
        }
        return result
    }

    /// A line that starts a list item: a dash, an asterisk, a bullet or a number followed by "." or ")".
    static func isListItem(_ line: String) -> Bool {
        line.range(of: #"^\s*(?:[-*•–]|\d{1,3}[.)])\s+"#, options: .regularExpression) != nil
    }

    /// Whether the text says "not", "no", "never", "none", "nobody", "nothing", "neither", "nor",
    /// "cannot" or "without", a word ending in "n't", a word starting with "non" ("non-refundable",
    /// "nonpayment"), or a form of "prohibit" or "forbid". The phrases in `denyingNothing` are taken
    /// out first.
    static func hasNegation(_ text: String) -> Bool {
        var text = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        for phrase in denyingNothing {
            text = text.replacingOccurrences(of: phrase, with: " ", options: .regularExpression)
        }
        let negations: Set<String> = [
            "not", "no", "never", "none", "nobody", "nothing", "neither", "nor", "cannot", "without",
        ]
        let notNegations: Set<String> = ["nonetheless", "nonsense", "nonce"]
        return text.split { !$0.isLetter && $0 != "'" }.contains { word in
            negations.contains(String(word)) || word.hasSuffix("n't")
                || (word.hasPrefix("non") && !notNegations.contains(String(word)))
                || word.hasPrefix("prohibit") || word.hasPrefix("forbid") || word == "forbade"
        }
    }

    /// How German, French and Portuguese deny and forbid, and their phrases that deny nothing ("nicht nur", "ne doit
    /// pas dépasser"). Through 5.9 only the English words counted: a claim reversing a German rule read as agreeing with
    /// it, and Portuguese "no contrato" ("in the contract") read as a denial.
    private static let otherNegations: [NLLanguage: (words: Set<String>, forbidding: [String], denyingNothing: [String])] = [
        .german: (
            ["nicht", "nie", "niemals", "nichts", "niemand", "weder", "kein", "keine", "keinen", "keinem", "keiner",
                "keines", "keinesfalls", "keineswegs"],
            ["verboten", "untersagt", "unzulässig"],
            [
                #"\bnicht\s+(nur|zuletzt|(später|früher|mehr|weniger|länger|kürzer|höher)\s+als)\b"#,
                #"\bnicht\s+(überschreiten|übersteigen|überschritten)\b"#,
            ]
        ),
        .french: (
            ["pas", "jamais", "aucun", "aucune", "ni", "non"], ["interdi", "proscri"],
            [
                #"\bpas\s+(seulement|(plus|moins|davantage)\s+(de|que|tard))\b"#, #"\bnon\s+seulement\b"#,
                #"\bpas\s+(dépasser|excéder)\b"#, #"\b(dépasse|excède)(nt)?\s+pas\b"#,
            ]
        ),
        .portuguese: (
            ["não", "nunca", "jamais", "nenhum", "nenhuma", "nem", "ninguém"], ["proibi", "proíb", "vedad"],
            [
                #"\bnão\s+(só|apenas|somente|(mais|menos)\s+(de|do|que))\b"#,
                #"\bnão\s+((pode|podem|deve|devem|poderá|deverá)\s+)?(exceder|ultrapassar|excede|ultrapassa)"#,
            ]
        ),
    ]

    /// The language whose own list `text` is read by, or nil for the English one. Only when Apple's recogniser is sure
    /// of it, or, for a text too short to tell, of the two texts together: Portuguese and Spanish are easily confused.
    static func ownNegationLanguage(of text: String, beside other: String) -> NLLanguage? {
        for sample in [text, text + "\n" + other] {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(sample)
            if let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.9 {
                return otherNegations[best.key] == nil ? nil : best.key
            }
        }
        return nil
    }

    /// `hasNegation`, by the language's own words when it has a list here.
    static func hasNegation(_ text: String, in language: NLLanguage?) -> Bool {
        guard let language, let own = otherNegations[language] else { return hasNegation(text) }
        let kept = own.denyingNothing.reduce(text.lowercased()) {
            $0.replacingOccurrences(of: $1, with: " ", options: .regularExpression)
        }
        return kept.split { !$0.isLetter }.contains { word in
            own.words.contains(String(word)) || own.forbidding.contains { word.hasPrefix($0) }
        }
    }

    /// Phrases with "no", "not" or "without" in them that deny nothing: a bound ("no later than the
    /// 5th", "not less than 30 days", "not to exceed $500"), "not only", "whether or not", the
    /// abbreviation in "Unit No. 4" and "No. of guests", and the legal "without limitation" and
    /// "without prejudice".
    private static let denyingNothing = [
        #"\bno(t)?\s+(later|earlier|sooner|more|less|fewer|greater)\s+than\b"#,
        #"\bnot\s+to\s+exceed\b"#,
        #"\bnot\s+only\b"#,
        #"\bwhether\s+or\s+not\b"#,
        #"\bno\.\s*(\d|of\b)"#,
        #"\bwithout\s+(limitation|prejudice)\b"#,
    ]

    /// The spoken line: the verdict, the passage, and a figure or a negation that differs.
    static func sentence(_ outcome: Outcome) -> String {
        var text: String
        switch outcome.verdict {
        case .supported: text = "Your documents hold it up"
        case .partial: text = "Your documents partly hold it up"
        case .unsupported: text = "Your documents don't hold it up"
        case .notFound: return "Nothing in the active library matches it."
        }
        if let source = outcome.source {
            text += outcome.verdict == .unsupported ? ". The closest passage is in \(source)" : ", in \(source)"
        }
        text += "."
        if outcome.negationDiffers { text += " One of them says no where the other says yes, so read the passage." }
        if outcome.numberMismatch { text += " A number in it doesn't match what the documents say." }
        return text
    }
}
