//
//  TextLayerRepair.swift
//  OpenIntelligence
//
//  Two text-layer defects every reader of a PDF's own text meets (5.9, 2026-12-03,
//  `Docs/ai/plans/multilingual-manual-import.md`).
//

import Foundation

/// Repairs a PDF text layer's characters before they are stored.
///
/// - **Unmapped glyphs.** A font with no usable Unicode map gives U+FFFD (or private-use code points) for every glyph:
///   in a 246-page medical-device manual every section heading, in every language, came out that way ("Cleaning" on
///   page 16 as eight U+FFFD). These carry no text. They are removed, the letters beside them kept, and a page holding
///   a run of them is read by Vision (`hasUnmappedRun`), as PyMuPDF does for "text containing illegible characters"
///   (1.27.2, 2026-03-10).
/// - **Text drawn twice.** Bold set by printing each glyph twice comes out of PDFKit with every character doubled:
///   "WWaarrnniinngg::", "FFiigguurree 1199..", "경경고고" (6,468 pairs in that manual, measured 2026-12-03). pdfplumber
///   removes such characters by position (`dedupe_chars`); PDFKit's character boxes for this case were measured too
///   uneven to tell a doubled pair from a real one, so the rule is on the text and strict. Collapsed: a whole token
///   doubled pair by pair, three pairs or more, with a letter (not a hexadecimal colour such as "aabbcc") or a number
///   with doubled punctuation ("224499.." to "249."); next to such a token on the same line, a fully doubled token that
///   doubles a non-digit ("1199..", never "1100"); and inside a token, the runs `collapsedRuns` describes (bold printed
///   against the next word, long runs in Chinese and Japanese, Hangul at a token's start). Real double letters come one
///   or two pairs at a time and are kept ("bookkeeper", "Luettelonumero", "käyttöoppaassa", "1100", "AA", 高高兴兴, the
///   AABB form of Chinese). Over the whole manual every one of its changes was a doubled word or an unmapped run.
nonisolated enum TextLayerRepair {
    /// U+FFFD and the private-use areas: what a font with no Unicode map gives for a glyph.
    static func isUnmapped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xFFFD, 0xE000...0xF8FF, 0xF0000...0xFFFFD, 0x100000...0x10FFFD: return true
        default: return false
        }
    }

    /// Whether the text holds a run of `minimum` or more unmapped characters (spaces between them allowed): a word or
    /// heading the text layer could not give. A stray single one is left to `removingUnmapped`.
    static func hasUnmappedRun(_ text: String?, minimum: Int = 3) -> Bool {
        guard let text else { return false }
        var run = 0
        for scalar in text.unicodeScalars {
            if isUnmapped(scalar) {
                run += 1
                if run >= minimum { return true }
            } else if scalar.properties.isWhitespace {
                continue
            } else {
                run = 0
            }
        }
        return false
    }

    /// Whether the text holds a run of unmapped characters about as long as `title` (its characters other than spaces,
    /// within 30%, at least three): the place a heading in a font with no Unicode map was printed.
    static func hasUnmappedRun(matchingLengthOf title: String, in text: String) -> Bool {
        let titleLength = title.unicodeScalars.filter { !$0.properties.isWhitespace }.count
        guard titleLength >= 3 else { return false }
        var run = 0
        var lengths: [Int] = []
        for scalar in text.unicodeScalars {
            if isUnmapped(scalar) {
                run += 1
            } else if scalar.properties.isWhitespace, scalar != "\n", run > 0 {
                continue
            } else {
                if run > 0 { lengths.append(run) }
                run = 0
            }
        }
        if run > 0 { lengths.append(run) }
        let low = Double(titleLength) * 0.7
        let high = Double(titleLength) * 1.3
        return lengths.contains { $0 >= 3 && Double($0) >= low && Double($0) <= high }
    }

    /// The text without unmapped characters; a line left with only spaces where they were is emptied.
    static func removingUnmapped(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isUnmapped) else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.lazy.filter { !isUnmapped($0) })
        return String(scalars)
            .components(separatedBy: "\n")
            .map { line in
                let collapsed = line.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                return collapsed.trimmingCharacters(in: .whitespaces).isEmpty ? "" : collapsed
            }
            .joined(separator: "\n")
    }

    /// Both repairs, line by line.
    static func repair(_ text: String) -> String {
        let mapped = removingUnmapped(text)
        guard mayHoldDoubledRun(mapped) else { return mapped }
        return mapped.components(separatedBy: "\n").map(collapsingDoubledGlyphs).joined(separator: "\n")
    }

    /// Cheap pre-check: two equal characters in a row somewhere.
    private static func mayHoldDoubledRun(_ text: String) -> Bool {
        var previous: Character?
        for character in text {
            if character == previous, !character.isWhitespace { return true }
            previous = character
        }
        return false
    }

    /// One line with its doubled tokens collapsed (see the type's note for the rule).
    static func collapsingDoubledGlyphs(_ line: String) -> String {
        // Tokens and the whitespace between them, kept so the line's spacing survives.
        var pieces: [(text: String, isSpace: Bool)] = []
        var current = ""
        var currentIsSpace = false
        for character in line {
            let isSpace = character.isWhitespace
            if !current.isEmpty, isSpace != currentIsSpace {
                pieces.append((current, currentIsSpace))
                current = ""
            }
            current.append(character)
            currentIsSpace = isSpace
        }
        if !current.isEmpty { pieces.append((current, currentIsSpace)) }

        let tokenIndices = pieces.indices.filter { !pieces[$0].isSpace }
        var anchors = Set<Int>()
        for index in tokenIndices where isDoubledAnchor(Array(pieces[index].text)) { anchors.insert(index) }
        guard !anchors.isEmpty || pieces.contains(where: { !$0.isSpace && collapsedRuns(Array($0.text)) != $0.text })
        else { return line }

        // A fully doubled token next to an anchor (or next to one collapsed that way) is collapsed too.
        var collapse = anchors
        var changed = true
        while changed {
            changed = false
            for (position, index) in tokenIndices.enumerated() where !collapse.contains(index) {
                let neighbours = [
                    position > 0 ? tokenIndices[position - 1] : nil,
                    position + 1 < tokenIndices.count ? tokenIndices[position + 1] : nil,
                ].compactMap { $0 }
                let characters = Array(pieces[index].text)
                // A number standing next to bold text is left alone unless a non-digit is doubled with it ("1199..",
                // not "1100"): changing a real number is the worst import defect.
                guard neighbours.contains(where: collapse.contains), isFullyDoubled(characters),
                    stride(from: 0, to: characters.count, by: 2).contains(where: { !characters[$0].isNumber })
                else { continue }
                collapse.insert(index)
                changed = true
            }
        }

        var result = ""
        for (index, piece) in pieces.enumerated() {
            if piece.isSpace {
                result += piece.text
            } else if collapse.contains(index) {
                result += halved(Array(piece.text))
            } else {
                result += collapsedRuns(Array(piece.text))
            }
        }
        return result
    }

    private static func isFullyDoubled(_ characters: [Character]) -> Bool {
        guard characters.count >= 2, characters.count % 2 == 0 else { return false }
        return stride(from: 0, to: characters.count, by: 2).allSatisfy { characters[$0] == characters[$0 + 1] }
    }

    /// A whole token doubled pair by pair, three pairs or more, that is not real text: with a letter among them and
    /// halves that are not a run of hexadecimal digits (a colour such as "aabbcc" is real text), or a number with a
    /// doubled punctuation mark ("224499.." is a bold figure number "249.").
    private static func isDoubledAnchor(_ characters: [Character]) -> Bool {
        guard characters.count >= 6, isFullyDoubled(characters) else { return false }
        let halves = Array(halved(characters))
        if halves.contains(where: \.isLetter) { return !halves.allSatisfy(\.isHexDigit) }
        return halves.contains(where: \.isNumber) && halves.contains(where: { !$0.isLetter && !$0.isNumber })
    }

    /// A token that is not doubled as a whole, with its doubled runs collapsed where they cannot be real text: a run of
    /// two or more doubled Hangul syllables at its start; a run at its start of four pairs or more with a letter and
    /// three different characters, which is bold text printed against the next word with no space ("WWaarrnnhhiinnwweeiissDen"
    /// to "Warnhinweis Den", "경경고고즉시" to "경고 즉시"; the space is put back unless the script is written without spaces); and a run anywhere of six pairs
    /// or more with a letter and four different characters (a long Japanese token: "連連続続フフロロ--型型"). Real double
    /// letters come one or two at a time ("bookkeeper", "käyttöoppaassa"), and a run of one character repeated
    /// ("........", "------") has too few different characters.
    static func collapsedRuns(_ characters: [Character]) -> String {
        var output = ""
        var index = 0
        while index < characters.count {
            var end = index
            while end + 1 < characters.count, characters[end] == characters[end + 1], !characters[end].isWhitespace {
                end += 2
            }
            let pairs = (end - index) / 2
            if pairs >= 2 {
                let run = Array(characters[index..<end])
                let halves = Array(halved(run))
                let distinct = Set(halves).count
                let hasLetter = halves.contains(where: \.isLetter) && !halves.allSatisfy(\.isHexDigit)
                let atStart = index == 0
                let collapse =
                    (atStart && halves.allSatisfy(isHangulSyllable))
                    || (atStart && pairs >= 4 && distinct >= 3 && hasLetter)
                    || (pairs >= 6 && distinct >= 4 && hasLetter)
                if collapse {
                    output += String(halves)
                    if atStart, end < characters.count, characters[end].isLetter, let last = halves.last, last.isLetter,
                        !isWrittenWithoutSpaces(last), !isWrittenWithoutSpaces(characters[end])
                    {
                        output += " "
                    }
                    index = end
                    continue
                }
            }
            output.append(characters[index])
            index += 1
        }
        return output
    }

    private static func halved(_ characters: [Character]) -> String {
        String(stride(from: 0, to: characters.count, by: 2).map { characters[$0] })
    }

    /// Chinese characters, kana and halfwidth katakana: scripts written without spaces between words.
    private static func isWrittenWithoutSpaces(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9F: return true
        default: return false
        }
    }

    private static func isHangulSyllable(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        return (0xAC00...0xD7A3).contains(scalar.value)
    }

}
