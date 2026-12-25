//
//  AnswerTextCleanup.swift
//  OpenIntelligence
//
//  The parts of an answer's clean-up that must not change what it says. Through 5.9 the pass that takes out repeated
//  lines also took a second table's separator row, a code block's closing fence and its repeated braces, and the pass
//  for inline bullets turned "0.5 * weight * days" into "0.5. weight. days" (found 2026-12-24).
//

import Foundation

nonisolated enum AnswerTextCleanup {
    /// Marks where a block was taken out. A private-use character, so no pass reads it as a word.
    private static let mark = "\u{E000}"

    /// The answer with each code block and table replaced by one line, and the blocks. The line is written as a
    /// Markdown quote, which the sentence passes leave as it is. Identical blocks share a line, so a table written over
    /// and over is still caught as a repeat.
    static func takingOutBlocks(_ text: String) -> (text: String, blocks: [String]) {
        guard !text.contains(mark), text.contains("|") || text.contains("```") || text.contains("~~~") else {
            return (text, [])
        }
        var output: [String] = []
        var blocks: [String] = []
        var block: [String] = []
        var fence: String?

        func endBlock() {
            guard !block.isEmpty else { return }
            let body = block.joined(separator: "\n")
            let index = blocks.firstIndex(of: body) ?? blocks.count
            if index == blocks.count { blocks.append(body) }
            output.append(placeholder(index))
            block = []
        }

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let opened = fence {
                block.append(line)
                if trimmed.hasPrefix(opened) {
                    fence = nil
                    endBlock()
                }
            } else if let marker = ["```", "~~~"].first(where: trimmed.hasPrefix),
                !trimmed.dropFirst(3).contains(marker)
            {
                endBlock()
                fence = marker
                block.append(line)
            } else if trimmed.hasPrefix("|") {
                // The same row a third time in a row is a loop, not a table.
                if block.suffix(2).filter({ $0 == line }).count < 2 { block.append(line) }
            } else {
                endBlock()
                output.append(line)
            }
        }
        endBlock()
        return (output.joined(separator: "\n"), blocks)
    }

    /// The cleaned answer with its blocks back, each on its own lines, or nil when a place can't be found.
    static func puttingBack(_ blocks: [String], into text: String) -> String? {
        guard !blocks.isEmpty else { return text }
        var output = text
        for (index, block) in blocks.enumerated() {
            let pieces = output.components(separatedBy: placeholder(index))
            guard pieces.count > 1 else { return nil }
            var rebuilt = pieces[0]
            for piece in pieces.dropFirst() {
                if !rebuilt.isEmpty, !rebuilt.hasSuffix("\n") { rebuilt += "\n\n" }
                rebuilt += block
                if !piece.isEmpty, !piece.hasPrefix("\n") { rebuilt += "\n\n" }
                rebuilt += piece
            }
            output = rebuilt
        }
        return output.contains(mark) ? nil : output
    }

    private static func placeholder(_ index: Int) -> String { "> \(mark)\(index)\(mark)" }

    /// One to six for a Markdown heading, and seven for a line that is bold from end to end, with or without a list
    /// marker, which is how the model often writes one. A bold line that ends a sentence is text. Eight for a label, a
    /// short line that ends in a colon ("Lease A:"), and nine for a label that is a list item.
    static func headingLevel(_ trimmed: String) -> Int? {
        if let marks = trimmed.range(of: #"^#{1,6}\s"#, options: .regularExpression) {
            return trimmed.distance(from: marks.lowerBound, to: marks.upperBound) - 1
        }
        let bold = #"^(?:(?:\d+[.)]|[-*•+])\s+)?\*\*[^*]*[^*.!。]\*\*:?$"#
        if trimmed.range(of: bold, options: .regularExpression) != nil { return 7 }
        guard trimmed.count <= 80, trimmed.hasSuffix(":") || trimmed.hasSuffix("\u{FF1A}") else { return nil }
        return isListItem(trimmed) ? 9 : 8
    }

    private static func isListItem(_ trimmed: String) -> Bool {
        trimmed.range(of: #"^([-*•+]|\d+[.)])\s"#, options: .regularExpression) != nil
    }

    /// Where a line stands: the headings, labels and list items above it that it belongs to. The same words in two
    /// places are two facts, not a repeat (2026-12-24: the second of two leases lost its only sentence).
    nonisolated struct Place {
        private var above: [(kind: Int, indent: Int, title: String)] = []
        /// The same without the labels, and without the items the line isn't indented under.
        private(set) var outside = ""
        /// The line of plain text right above a label, which names what the label is of: "Rear tires" over "Pressure:".
        private var group = ""
        /// The last line, when it can be such a name.
        private var lastName = ""

        /// Takes in the next line that isn't blank and returns what it stands under.
        mutating func read(_ line: String) -> String {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let spaces = line.prefix(while: { $0.isWhitespace })
            let indent: Int = spaces.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let item: Int? = AnswerTextCleanup.isListItem(trimmed) ? 10 : nil
            let heading: Int? = AnswerTextCleanup.headingLevel(trimmed) ?? item

            // A line ends what is of its own kind or a lower one and as far in, and an item ends all that is further
            // in. Text ends nothing, so a sentence stands under the item above it, indented or not.
            if let kind = heading {
                above.removeAll { entry in
                    if kind < 7 { return entry.kind >= kind }
                    let isLower = entry.kind >= kind && entry.indent >= indent
                    return isLower || (entry.kind > 8 && entry.indent > indent)
                }
            }
            let place = above.map { $0.title }.joined(separator: "\n")
            let enclosing = above.filter { $0.kind < 8 || ($0.kind > 8 && $0.indent < indent) }
            outside = enclosing.map { $0.title }.joined(separator: "\n")
            if let kind = heading {
                let marker = #"^([-*•+]|\d+[.)]|#{1,6})\s+"#
                var title = trimmed.lowercased().replacingOccurrences(of: marker, with: "", options: .regularExpression)
                if kind < 8 { group = "" }
                if kind == 8 {
                    if !lastName.isEmpty { group = lastName }
                    if !group.isEmpty { title = "\(group)\n\(title)" }
                }
                above.append((kind: kind, indent: indent, title: title))
            }
            let isName =
                heading == nil && trimmed.count <= 80 && !trimmed.contains(AnswerTextCleanup.mark)
                && trimmed.range(of: #"[.!?\u3002\uFF01\uFF1F]$"#, options: .regularExpression) == nil
            lastName = isName ? trimmed.lowercased() : ""
            return place
        }
    }

    /// What each line stands under. A blank line stands under nothing.
    static func places(of lines: [String]) -> [String] {
        var place = Place()
        return lines.map { line -> String in
            line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : place.read(line)
        }
    }

    /// The pieces of 20 characters or more between full stops, each with what its line stands under.
    static func longPieces(in text: String) -> [(text: String, above: String)] {
        var pieces: [(text: String, above: String)] = []
        var place = Place()
        for line in text.components(separatedBy: "\n") {
            guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let above = place.read(line)
            for piece in line.components(separatedBy: CharacterSet(charactersIn: ".!?")) {
                let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 20 { pieces.append((text: trimmed, above: above)) }
            }
        }
        return pieces
    }

    /// The text with one copy of a sentence, the first, in each of these places. Copies in other places stay.
    static func keepingOneCopy(of sentence: String, under places: Set<String>, in text: String) -> String {
        let words = sentence.replacingOccurrences(of: #"^[-*•+]\s+"#, with: "", options: .regularExpression)
        let copy = #"(?<!\w)"# + NSRegularExpression.escapedPattern(for: words) + #"\s*(?:[.!?]+\s*|$)"#
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let lines = text.components(separatedBy: "\n")
        let above = AnswerTextCleanup.places(of: lines)
        var seen = Set<String>()
        var output: [String] = []
        for (index, line) in lines.enumerated() {
            guard places.contains(above[index]), let first = line.range(of: copy, options: options) else {
                output.append(line)
                continue
            }
            let isFirst = seen.insert(above[index]).inserted
            let kept = isFirst ? String(line[..<first.upperBound]) : ""
            let rest = isFirst ? String(line[first.upperBound...]) : line
            let trimmed = kept + rest.replacingOccurrences(of: copy, with: "", options: options)
            // Nothing is left of a line that was only the copy and its list marker.
            let isEmpty = trimmed.range(of: #"^\s*(?:[-*•+]|\d+[.)])?\s*$"#, options: .regularExpression) != nil
            if !isEmpty { output.append(trimmed) }
        }
        return output.joined(separator: "\n")
    }

    /// Takes out lines the model wrote again. A line counts as a repeat only under the same headings, and a list item
    /// only inside its own list, since two of either can say the same. A short line goes only the third time in a row.
    static func droppingRepeatedLines(_ lines: [String]) -> (lines: [String], dropped: Int) {
        var seen = Set<String>()
        var place = Place()
        // The line of text above the list an item is in.
        var list = ""
        var result: [String] = []
        var dropped = 0
        var previous = ""
        var run = 0
        var followsLabel = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                result.append(line)
                continue
            }
            let key = trimmed.lowercased().split(separator: " ").joined(separator: " ")
            run = key == previous ? run + 1 : 1
            previous = key

            let above = place.read(line)
            let isItem = isListItem(trimmed)
            let level = headingLevel(trimmed) ?? 0
            if (1...7).contains(level) {
                list = ""
            } else if !isItem {
                list = key
            }
            // A sentence from before a list or a label, written again after it, is a loop coming round. One right under
            // a label is what the label is for.
            let isText = level == 0 && !isItem && !followsLabel
            let isBack = isText && seen.contains([place.outside, "", key].joined(separator: "\n\n"))
            followsLabel = level >= 8
            let isNew = !isBack && seen.insert([above, isItem ? list : "", key].joined(separator: "\n\n")).inserted
            let isShort = trimmed.count < 20 && !trimmed.contains(mark)
            if isShort ? run >= 3 : !isNew {
                dropped += 1
                continue
            }
            result.append(line)
        }
        let kept = droppingRepeatedGroups(result)
        return (kept, dropped + result.count - kept.count)
    }

    /// A group of two to twelve short lines written five or more times in a row is a loop, kept once. Fewer copies can
    /// be the document's own values, as "Yes" and "No" down a column, and a group without a word is left alone.
    private static func droppingRepeatedGroups(_ lines: [String]) -> [String] {
        let keys = lines.map { $0.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let filled = keys.indices.filter { !keys[$0].isEmpty }
        var removed = Set<Int>()
        var start = 0
        while start < filled.count {
            var next = start + 1
            for size in 2...12 where start + size * 5 <= filled.count {
                let group = filled[start..<start + size].map { keys[$0] }
                guard group.allSatisfy({ $0.count < 20 && !$0.contains(mark) }),
                    group.contains(where: { $0.contains(where: \.isLetter) })
                else { continue }
                var end = start + size
                while end < filled.count, keys[filled[end]] == group[(end - start) % size] { end += 1 }
                guard end - start >= size * 5 else { continue }
                // Copies that stop partway go with the loop only at the end of the answer.
                if end < filled.count { end -= (end - start) % size }
                removed.formUnion(filled[start + size]...filled[end - 1])
                next = end
                break
            }
            start = next
        }
        return removed.isEmpty ? lines : lines.indices.filter { !removed.contains($0) }.map { lines[$0] }
    }

    /// Turns a bullet list the model wrote on one line ("Modes: * Eco * Sport * Tow") into sentences. Only a line where
    /// an asterisk follows a colon or a full stop is such a list; any other asterisk is a multiplication sign.
    static func convertingInlineBullets(_ text: String) -> (text: String, converted: Int) {
        let lead = #"([:.])\s\*\s(?=\w)"#
        let middle = #"(?<=\S) \* (?=\w)"#
        func count(_ pattern: String, in line: String) -> Int {
            (try? NSRegularExpression(pattern: pattern))?
                .numberOfMatches(in: line, range: NSRange(line.startIndex..., in: line)) ?? 0
        }
        var converted = 0
        let lines = text.components(separatedBy: "\n").map { line -> String in
            let leads = count(lead, in: line)
            guard leads > 0, !line.contains("`") else { return line }
            var output = line.replacingOccurrences(of: lead, with: "$1 ", options: .regularExpression)
            let middles = count(middle, in: output)
            // A single one between two items is a list when the second starts with a capital, else it can be a
            // multiplication sign, and the line stays as it was written.
            let isTwoItems = middles == 1 && count(#"(?<=\S) \* (?=\p{Lu})"#, in: output) == 1
            if middles == 1, !isTwoItems { return line }
            converted += leads
            if middles >= 2 || isTwoItems {
                output = output.replacingOccurrences(of: middle, with: ". ", options: .regularExpression)
                output = output.replacingOccurrences(of: ".. ", with: ". ")
                converted += middles
            }
            return output
        }
        return (lines.joined(separator: "\n"), converted)
    }
}
