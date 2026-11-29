//
//  TableCellLookup.swift
//  OpenIntelligence
//
//  The table cell a question names, read from the passages' own table lines (5.9).
//

import Foundation

/// The one table cell whose row and column labels a question names, read from the table lines the import writes.
///
/// Of the 10 table questions 5.9 lost against 5.8, about 5 had a clean labelled line in the passages the answer lists
/// (read by hand): asked for "Chronic pulmonary disease, No. (%) under ADHD (n = 3026)", Deep Think answered
/// "1702 (4.5)" with "Chronic pulmonary disease, No. (%) ADHD (n = 3026): 489 (16.2)" listed. A listed passage is not
/// always in the final prompt. Two rewordings of that prompt moved the score a few questions either way
/// (`BenchmarkRuns/2026-11-27-deepthink-58-wording/findings.md`).
///
/// The import writes a table two ways, and both name each value: a row line, "ROW 3: AcPy | Samples detected: 6 |
/// Average (mg/kg): 0.27" (`DocumentProcessor.namedRowCells`: the first cell is the row's label, the others carry their
/// column's header), and a summary line, "Depression, No. (%) ADHD (n = 3026): 993 (32.8)". A cell counts when every
/// word of its labels is in the question and it is the most specific such cell; when the best cells disagree on the
/// value, or the labels cover too little of the question, there is no cell. Measured on the recorded answers of
/// 2026-11-24 to 11-28 (158 table questions, three runs), a cell was found for 110 or 111 questions and was the right
/// one for all but 1 or 2. The rule was shaped on those same questions and their wording ("What value is given for ... under
/// ..."), so that count says nothing about how often it fires on a question people type.
///
/// Function words are English only; in another language the question keeps its function words, the labels cover less
/// of it and the lookup finds nothing, which leaves the answer as it was.
nonisolated enum TableCellLookup {
    struct Cell: Equatable, Sendable {
        /// The row's label as the passage writes it; empty for a summary line, whose `column` holds both labels.
        let row: String
        let column: String
        let value: String
        /// The one-based `[S#]` label of the passage that holds it.
        let label: Int
    }

    /// The share of the question's words the cell's labels must name.
    static let minimumQuestionCoverage = 0.6
    /// A summary line longer than this is prose, not a table line.
    static let maximumLineLength = 240

    private static let functionWords: Set<String> = [
        "what", "value", "is", "given", "for", "under", "the", "of", "a", "an", "in", "on", "to", "and", "or", "by",
        "with", "as", "at", "from", "which", "does", "do", "how", "much", "many", "was", "were", "are", "be", "this",
        "that",
    ]

    /// Letters and digits, lowercased and compatibility-folded ("（" reads as "("), less function words.
    static func words(_ text: String) -> [String] {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        var result: [String] = []
        var current = ""
        for scalar in folded.unicodeScalars {
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.filter { !functionWords.contains($0) }
    }

    /// Every labelled cell in one passage.
    static func cells(in passage: String, label: Int) -> [Cell] {
        var found: [Cell] = []
        for rawLine in passage.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let prefix = line.range(of: #"^ROW \d+:\s*"#, options: .regularExpression) {
                let segments = line[prefix.upperBound...].components(separatedBy: " | ")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                // A row whose first cell carries a header has no row label to name.
                guard let rowLabel = segments.first, !rowLabel.isEmpty, !rowLabel.contains(":") else { continue }
                for segment in segments.dropFirst() {
                    guard let colon = segment.range(of: ":", options: .backwards) else { continue }
                    let column = segment[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
                    let value = segment[colon.upperBound...].trimmingCharacters(in: .whitespaces)
                    guard !column.isEmpty, !value.isEmpty else { continue }
                    found.append(Cell(row: rowLabel, column: column, value: value, label: label))
                }
            } else {
                guard line.count < maximumLineLength,
                    !line.hasPrefix("TABLE"), !line.hasPrefix("HEADERS"), !line.hasPrefix("SOURCE"),
                    !line.hasPrefix("Section"), !line.hasPrefix("["),
                    let colon = line.range(of: ":", options: .backwards)
                else { continue }
                let key = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
                let value = line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty, !value.isEmpty, value.rangeOfCharacter(from: .decimalDigits) != nil else {
                    continue
                }
                found.append(Cell(row: "", column: key, value: value, label: label))
            }
        }
        return found
    }

    /// The cell `question` names in `passages` (label, text), or nil when none does or the best ones disagree.
    static func cell(for question: String, in passages: [(label: Int, text: String)]) -> Cell? {
        let questionWords = Set(words(question))
        guard !questionWords.isEmpty else { return nil }
        var best: [Cell] = []
        var bestScore = 0
        for passage in passages {
            for cell in cells(in: passage.text, label: passage.label) {
                let rowWords = Set(words(cell.row))
                let columnWords = Set(words(cell.column))
                let labelWords = rowWords.union(columnWords)
                guard !labelWords.isEmpty, labelWords.isSubset(of: questionWords) else { continue }
                if cell.row.isEmpty {
                    // A summary line names its row and its column in one key: one word names only one of them.
                    guard columnWords.count >= 2 else { continue }
                } else {
                    guard !rowWords.isEmpty, !columnWords.isEmpty else { continue }
                }
                let score = labelWords.count
                if score > bestScore {
                    bestScore = score
                    best = [cell]
                } else if score == bestScore {
                    best.append(cell)
                }
            }
        }
        guard let first = best.first, Set(best.map(\.value)).count == 1 else { return nil }
        guard Double(bestScore) >= minimumQuestionCoverage * Double(questionWords.count) else { return nil }
        return first
    }

    /// The cell as the final prompt gives it.
    static func promptLine(_ cell: Cell) -> String {
        let where_ = cell.row.isEmpty ? "\"\(cell.column)\"" : "row \"\(cell.row)\", column \"\(cell.column)\""
        return
            "TABLE CELL THE QUESTION NAMES (from [S\(cell.label)], written as the table writes it): \(where_): \(cell.value)"
    }

    /// The instruction that goes with it.
    static let promptInstruction =
        "A TABLE CELL line is given above: it is the table's own value for the row and column the question names. Answer with that value, written exactly as it is there, all of it (a count with its percentage stays a count with its percentage), and cite its [S#] label."

    /// Whether `answer` states the cell's value as written, spacing aside.
    static func answer(_ answer: String, states cell: Cell) -> Bool {
        func squeezed(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping.replacingOccurrences(
                of: #"\s+"#, with: "", options: .regularExpression)
        }
        return squeezed(answer).contains(squeezed(cell.value))
    }
}
