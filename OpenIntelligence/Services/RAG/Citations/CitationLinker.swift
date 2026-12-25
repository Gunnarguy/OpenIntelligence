//
//  CitationLinker.swift
//  OpenIntelligence
//

import Foundation

/// Turns the source labels in an answer (`[S2]`, `[S2, S5]`, `[3]`) into links the answer view opens.
///
/// An answer labels its sources by position in the retrieved chunks, the order the prompt listed them in. Some answers
/// saved by older versions were rendered from claims and labelled by position in `StructuredAnswer.evidence`
/// (`StructuredAnswer.citationLabels`). A label is resolved to a chunk here, when the link is built, and the chunk's
/// id goes into the link, so a tap never has to guess which numbering the text used.
///
/// In `Services/` since 5.7, so the engine target has it too: an answer handed to another app lists
/// what its labels point at (`AnswerShareFormatter`), by the resolution a tap uses.
nonisolated enum CitationLinker {
    static let scheme = "citation"
    private static let chunkHost = "chunk"

    /// Returns the answer as markdown with every resolvable source label turned into a link.
    /// Labels that resolve to no chunk are left as plain text, and so is a bracket that is not a citation: a time, an
    /// interval, an index in code, or a paper's own "[3]" inside an excerpt, whose labels name their file ("[S1: a.pdf]").
    static func linkedMarkdown(
        _ answer: String,
        evidence: [StructuredAnswer.Evidence],
        retrievedChunks: [RetrievedChunk]
    ) -> String {
        guard !retrievedChunks.isEmpty,
            let regex = try? NSRegularExpression(pattern: #"\[([^\[\]\n]{1,300})\](?!\()"#)
        else {
            return answer
        }

        let text = answer as NSString
        let matches = regex.matches(in: answer, range: NSRange(location: 0, length: text.length))
        guard !matches.isEmpty else { return answer }
        let code = RAGService.codeRanges(in: answer)
        let isExcerpt = answer.range(of: #"\[[Ss]\d{1,3}\s*:"#, options: .regularExpression) != nil

        var result = ""
        var cursor = 0
        for match in matches {
            let whole = match.range
            result += text.substring(with: NSRange(location: cursor, length: whole.location - cursor))
            cursor = whole.location + whole.length

            let inner = text.substring(with: match.range(at: 1))
            guard let parsed = labels(in: inner),
                !code.contains(where: { NSIntersectionRange($0, whole).length > 0 })
            else {
                result += text.substring(with: whole)
                continue
            }

            let context = sentence(endingAt: whole.location, in: text)
            let chunks = parsed.map { label in
                resolve(label, sentence: context, evidence: evidence, retrievedChunks: retrievedChunks)
            }
            // Bare numbers are sources only when each of them is one: "95% CI [12, 45]" is an interval. The test is the
            // one that left the bracket in the answer (`removingCopiedReferenceNumbers`), so what it kept is no link.
            let isBare = parsed.allSatisfy { !$0.isSourceLabel }
            let isInterval =
                isBare && parsed.count == 2
                && RAGService.isRangeOrInterval(
                    inner, before: text.substring(to: whole.location),
                    after: text.substring(from: whole.location + whole.length),
                    isOwnCitation: !isWritten(inner, in: retrievedChunks))
            guard chunks.contains(where: { $0 != nil }),
                !isBare || (!isExcerpt && !isInterval && chunks.allSatisfy { $0 != nil })
            else {
                result += text.substring(with: whole)
                continue
            }
            let rendered = zip(parsed, chunks).map { label, chunk -> String in
                guard let chunk else { return "[\(label.text)]" }
                return "[[\(label.text)]](\(scheme)://\(chunkHost)/\(chunk.chunk.id.uuidString))"
            }
            result += rendered.joined(separator: " ")
        }
        result += text.substring(from: cursor)
        return result
    }

    /// The chunk a citation link points at, or nil when the URL is not one of ours.
    static func chunk(for url: URL, in retrievedChunks: [RetrievedChunk]) -> RetrievedChunk? {
        guard url.scheme == scheme, url.host == chunkHost,
            let id = UUID(uuidString: url.lastPathComponent)
        else {
            return nil
        }
        return retrievedChunks.first { $0.chunk.id == id }
    }

    /// The answer sentences that cite the passage `url` opens, in `linkedMarkdown` (the text `linkedMarkdown(_:evidence:
    /// retrievedChunks:)` made), without their links (5.8). A tap gives the passage's link only, and two sentences can
    /// cite one passage, so each is returned; the page that opens says what the passage holds for their values.
    static func sentencesCiting(_ url: URL, inLinked linkedMarkdown: String) -> [String] {
        let target = "](\(url.absoluteString))"
        guard let link = try? NSRegularExpression(pattern: #"\[\[[^\]\n]*\]\]\(\#(scheme)://[^)\s]*\)"#) else { return [] }
        var sentences: [String] = []
        var rest = linkedMarkdown[...]
        while let hit = rest.range(of: target) {
            let before = String(linkedMarkdown[..<hit.lowerBound])
            // Back to the start of this link's "[[", then every other link taken out.
            let opening = before.range(of: "[[", options: .backwards)?.lowerBound ?? before.endIndex
            let head = String(before[..<opening])
            let plain = link.stringByReplacingMatches(
                in: head, range: NSRange(head.startIndex..., in: head), withTemplate: "")
            var text = plain as NSString
            var sentence = Self.sentence(endingAt: text.length, in: text).trimmingCharacters(in: .whitespaces)
            // A label after the full stop ("... is 0.20. [S2]") closes the sentence before it.
            if sentence.isEmpty {
                let trimmed = plain.trimmingCharacters(in: .whitespaces)
                text = String(trimmed.dropLast()) as NSString
                sentence = Self.sentence(endingAt: text.length, in: text).trimmingCharacters(in: .whitespaces)
            }
            if !sentence.isEmpty, !sentences.contains(sentence) { sentences.append(sentence) }
            rest = linkedMarkdown[hit.upperBound...]
        }
        return sentences
    }

    // MARK: - Labels

    struct Label: Equatable {
        /// The label as the answer wrote it, without brackets: "S2" or "3".
        let text: String
        /// One-based source number.
        let number: Int
        /// True for "S2", false for a bare "3".
        let isSourceLabel: Bool
    }

    /// Whether a passage writes the same bracket itself, spaces aside.
    private static func isWritten(_ inner: String, in chunks: [RetrievedChunk]) -> Bool {
        let bracket = "[" + inner.filter { !$0.isWhitespace } + "]"
        return chunks.contains { retrieved in
            let text: String = retrieved.chunk.contextText.filter { !$0.isWhitespace }
            return text.contains(bracket)
        }
    }

    /// Parses the inside of a bracket. Returns nil unless every comma-separated part is a source label or the rest of
    /// a file name ("S1: Smith, John Lease.pdf"), so ordinary bracketed text is left alone.
    static func labels(in inner: String) -> [Label]? {
        let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }

        var labels: [Label] = []
        var isInName = false
        for part in parts {
            // "S2: Lease.pdf" carries a name after the number; the label is the part before it. Only a label with an "S"
            // carries one: "10:30" is a time and "1:4" a ratio (2026-12-24).
            let isNamed = part.contains(":")
            let head = part.split(separator: ":", maxSplits: 1).first.map(String.init) ?? part
            let token = head.trimmingCharacters(in: .whitespaces)
            let isSourceLabel = token.first == "S" || token.first == "s"
            let digits = isSourceLabel ? String(token.dropFirst()) : token
            guard !digits.isEmpty, digits.count <= 3, digits.allSatisfy(\.isNumber),
                let number = Int(digits), number > 0, isSourceLabel || !(isNamed || isInName)
            else {
                if isInName { continue }
                return nil
            }
            isInName = isNamed
            labels.append(Label(text: token, number: number, isSourceLabel: isSourceLabel))
        }
        return labels
    }

    // MARK: - Resolution

    private static func resolve(
        _ label: Label,
        sentence: String,
        evidence: [StructuredAnswer.Evidence],
        retrievedChunks: [RetrievedChunk]
    ) -> RetrievedChunk? {
        let index = label.number - 1
        let byPrompt = retrievedChunks.indices.contains(index) ? retrievedChunks[index] : nil

        // A bare number is the model's own form and always counts retrieved chunks.
        guard label.isSourceLabel else { return byPrompt }

        var byEvidence: RetrievedChunk?
        if evidence.indices.contains(index) {
            let id = evidence[index].evidenceId
            byEvidence = retrievedChunks.first { $0.chunk.id.uuidString == id }
        }

        guard let byPrompt else { return byEvidence }
        guard let byEvidence else { return byPrompt }
        if byPrompt.chunk.id == byEvidence.chunk.id { return byPrompt }

        // The two numberings disagree. The label means the prompt's passage, unless the sentence shares no word with it
        // and does with the evidence one, as in an old claim-numbered answer. Through 5.9 the passage sharing more words
        // won, and the evidence one on a tie, so a tap could open another document (found 2026-12-24).
        if overlap(of: sentence, with: byPrompt) == 0, overlap(of: sentence, with: byEvidence) > 0 { return byEvidence }
        return byPrompt
    }

    /// The sentence a label closes: the text before it, back to the last sentence end or line break.
    private static func sentence(endingAt location: Int, in text: NSString) -> String {
        let before = text.substring(to: location) as NSString
        var start = 0
        for boundary in ["\n", ". ", "! ", "? "] {
            let found = before.range(of: boundary, options: .backwards)
            if found.location != NSNotFound {
                start = max(start, found.location + found.length)
            }
        }
        return before.substring(from: start)
    }

    /// Words found in almost any passage, so sharing one says nothing about where a sentence came from.
    private static let commonWords: Set<String> = [
        "about", "after", "also", "been", "before", "both", "could", "does", "each", "from", "have", "into", "more",
        "most", "must", "only", "other", "over", "same", "should", "some", "such", "than", "that", "their", "them",
        "then", "there", "these", "they", "this", "those", "very", "were", "what", "when", "where", "which", "while",
        "will", "with", "would", "your",
    ]

    private static func overlap(of sentence: String, with chunk: RetrievedChunk) -> Int {
        let words = sentence.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter {
                $0.count >= 4 && !commonWords.contains($0)
                    && !($0.first == "s" && $0.dropFirst().allSatisfy(\.isNumber))
            }
        guard !words.isEmpty else { return 0 }
        let content = chunk.chunk.contextText.lowercased()
        return Set(words).reduce(0) { $0 + (content.contains($1) ? 1 : 0) }
    }
}
