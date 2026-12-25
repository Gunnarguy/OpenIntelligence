//
//  KeywordText.swift
//  OpenIntelligence
//
//  How text goes into the keyword index, and how a question's words are looked up in it (5.9.1).
//
//  The index cuts text into words at spaces and punctuation. Chinese, Japanese, Thai, Lao, Khmer and Burmese are written
//  without spaces, so through 5.9 a whole clause was one word there, and "保証期間" found nothing in a manual that says
//  it on every page. Their text goes in with an invisible mark between the letters, and a word of a question is looked
//  up as its letters in a row. Text without such letters goes in as it always did, byte for byte.
//
//  Letters and not whole words, because a word can be cut in two ways: 保修期 is one word in one sentence and two in
//  the next, and a line of a PDF ends in the middle of a word.
//
//  An import writes CO₂ as CO_2, m² as m^2 and 10³ as 10^3 (`OCRConfiguration.markingScriptsAndFractions`, since 5.8).
//  The index cuts there too, so a question with CO2 or CO₂ missed it. Such words are added after the end of the text,
//  in small digits, as the words a question's CO2 is looked up by. The text before them keeps every word it had.
//
//  Measured on 2026-12-24 in a small program on a Mac, not in the app: these files with stand-ins for the log and the
//  folders, one license text a language, 20 questions each, the keyword index alone. The right passage came first for 18
//  in Japanese, 17 in Chinese and 17 in Thai, against 0, 0 and 3 with 5.9's files. Looking up single words, marks
//  between whole words missed 6, 8 and 27 in 100 of the passages that hold them, and marks between letters 1, 4 and 1.
//

import Foundation
import NaturalLanguage

nonisolated enum KeywordText {
    /// U+2063, which has no width and no shape. The index takes it for a space.
    static let mark: Unicode.Scalar = "\u{2063}"
    /// What marked text starts with, so that a stored row says for itself whether it is marked.
    private static let opening = [mark, mark, mark]
    /// U+2064, as invisible and as much a space. After a mark it ends the text, and the words added to it follow.
    private static let closing: Unicode.Scalar = "\u{2064}"

    // MARK: - Stored text

    /// `text` as the index holds it: the same text, unless it has letters of a language written without spaces, or words
    /// an import wrote with "_" or "^" before their small digits.
    static func indexed(_ text: String) -> String {
        let added = scriptWords(in: text)
        guard !added.isEmpty || isUnspaced(text) || isMarked(text) else { return text }
        var marked = String.UnicodeScalarView(opening)
        // Three bytes a letter and three a mark. Growing step by step would hold a long text once more.
        marked.reserveCapacity(text.utf8.count * 2)
        var hasNewMarks = false
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            if scalar == mark {
                // The text's own marks are doubled, which tells them from the ones put in here.
                marked.append(mark)
                marked.append(mark)
                previous = nil
                continue
            }
            if let previous, isCut(between: previous, and: scalar) {
                marked.append(mark)
                hasNewMarks = true
            }
            marked.append(scalar)
            previous = scalar
        }
        // Each stands between two closings, so a snippet cut out of them says that it was. One letter at a time:
        // `append(contentsOf:)` copies the whole text on every call, minutes for a long one.
        for word in added {
            marked.append(mark)
            marked.append(closing)
            for scalar in word.unicodeScalars { marked.append(scalar) }
            marked.append(closing)
        }
        return hasNewMarks || !added.isEmpty || isMarked(text) ? String(marked) : text
    }

    /// The text a stored row was made from, character for character.
    static func original(_ stored: String) -> String {
        guard isMarked(stored) else { return stored }
        var text = String.UnicodeScalarView()
        var markBefore = false
        for scalar in stored.unicodeScalars.dropFirst(opening.count) {
            guard scalar == mark else {
                if markBefore, scalar == closing { break }
                markBefore = false
                text.append(scalar)
                continue
            }
            if markBefore { text.append(mark) }
            markBefore.toggle()
        }
        return String(text)
    }

    /// A piece cut out of a stored row (a snippet, a sample), without the marks and the words added after the text.
    static func piece(_ stored: String) -> String {
        guard stored.unicodeScalars.contains(mark) else { return stored }
        var text = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for scalar in stored.unicodeScalars {
            if scalar == closing, previous == mark { break }
            if scalar != mark { text.append(scalar) }
            previous = scalar
        }
        return String(text)
    }

    /// The index's own snippet for a question, or one made here when what it found is among the words added after the text.
    static func snippet(_ stored: String, of content: String, for question: String, open: String, close: String) -> String {
        let scalars = stored.unicodeScalars
        guard let end = scalars.firstIndex(of: closing) else { return piece(stored) }
        if end > scalars.startIndex, scalars[scalars.index(before: end)] == mark {
            let text = piece(stored)
            if text.contains(open) { return text }
        }
        for word in question.split(whereSeparator: \.isWhitespace) {
            let word = scripted(word.trimmingCharacters(in: .punctuationCharacters))
            guard hasDigit(word), let found = place(of: word, in: content) else { continue }
            let from = content.index(found.lowerBound, offsetBy: -100, limitedBy: content.startIndex) ?? content.startIndex
            let to = content.index(found.upperBound, offsetBy: 100, limitedBy: content.endIndex) ?? content.endIndex
            // From one space to another, so no word is cut.
            let start = from == content.startIndex ? from : content[from..<found.lowerBound].firstIndex(where: \.isWhitespace) ?? from
            let stop = to == content.endIndex ? to : content[found.upperBound..<to].lastIndex(where: \.isWhitespace) ?? to
            return (start == content.startIndex ? "" : "...") + content[start..<found.lowerBound] + open + content[found] + close
                + content[found.upperBound..<stop] + (stop == content.endIndex ? "" : "...")
        }
        return piece(stored)
    }

    static func isMarked(_ stored: String) -> Bool {
        stored.unicodeScalars.starts(with: opening)
    }

    // MARK: - Questions

    /// Whether a text has letters of a language written without spaces.
    static func isUnspaced(_ text: String) -> Bool {
        // Each of those letters takes three or four bytes, the first of them 0xE0 or higher.
        text.utf8.contains { $0 >= 0xE0 } && text.unicodeScalars.contains(where: isUnspaced)
    }

    /// The words in a stretch of a question that has no spaces: AB-1234の保証期間 gives AB-1234, の, 保証 and 期間.
    static func words(in stretch: String) -> [String] {
        var runs: [(text: String, unspaced: Bool)] = []
        for character in stretch {
            let unspaced = character.unicodeScalars.contains(where: isUnspaced)
            if runs.last?.unspaced == unspaced {
                runs[runs.count - 1].text.append(character)
            } else {
                runs.append((String(character), unspaced))
            }
        }
        var words: [String] = []
        // One digit or letter is looked up with the word after it, as 3条 and 5年, or before it at the end.
        var single = ""
        for run in runs {
            guard run.unspaced else {
                let word = run.text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
                if word.count == 1 { single = word } else if !word.isEmpty { words.append(word) }
                continue
            }
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = run.text
            for range in tokenizer.tokens(for: run.text.startIndex..<run.text.endIndex) {
                words.append(single + run.text[range])
                single = ""
            }
        }
        if !single.isEmpty { words.append((words.popLast() ?? "") + single) }
        return words
    }

    /// A word as the index is asked for it: its letters in a row, where it is one written without spaces.
    static func phrase(_ word: String) -> String {
        guard isUnspaced(word) else { return word }
        let spaced = indexed(word).unicodeScalars.map { $0 == mark ? " " : $0 }
        return String(String.UnicodeScalarView(spaced)).trimmingCharacters(in: .whitespaces)
    }

    /// Whether a word of a question is long enough to look for inside a passage: three characters, or two in a language
    /// where two make a word (保証).
    static func isLongEnough(_ word: String) -> Bool {
        word.count > 2
            || (word.count == 2 && isUnspaced(word) && !japaneseGrammar.contains(word) && !otherGrammar.contains(word))
    }

    /// Whether a word only holds a sentence together, as "the" and "what" do in English. A few characters do that in
    /// Chinese and are words of their own in Japanese (会 is a meeting, 要 the point), so a Japanese question is asked for them.
    static func isGrammar(_ word: String, inJapanese: Bool) -> Bool {
        japaneseGrammar.contains(word) || (!inJapanese && otherGrammar.contains(word))
    }

    /// Whether a question is Japanese, which its kana says. One in Chinese characters alone can be either language, and
    /// is read as Chinese.
    static func isJapanese(_ question: String) -> Bool {
        question.unicodeScalars.contains {
            switch $0.value {
            case 0x3041...0x3096, 0x30A1...0x30FA, 0xFF66...0xFF6F, 0xFF71...0xFF9D: return true
            default: return false
            }
        }
    }

    private static let japaneseGrammar: Set<String> = [
        "の", "は", "が", "を", "に", "で", "と", "も", "へ", "や", "か", "ね", "よ", "た", "て", "な", "し", "さ", "せ", "れ",
        "い", "です", "ます", "でした", "ました", "ません", "でし", "まし", "ませ", "する", "でき", "できる", "いる", "ある",
        "あり", "ない", "から", "まで", "より", "こと", "もの", "ため", "よう", "つい", "よっ", "ください", "教え", "何", "なに",
        "なん", "どの", "どこ", "どれ", "どう", "いつ", "いくつ", "誰", "だれ", "なぜ", "この", "その", "あの", "これ", "それ",
    ]

    private static let otherGrammar: Set<String> = [
        // Chinese, simplified and traditional
        "的", "了", "是", "在", "吗", "嗎", "呢", "吧", "有", "和", "与", "與", "把", "被", "我", "你", "可以", "什么", "什麼",
        "多少", "几", "幾", "哪", "哪个", "哪個", "哪里", "哪裡", "谁", "誰", "怎么", "怎麼", "为什么", "為什麼", "时候", "時候",
        "什么时候", "什麼時候", "会", "會", "能", "要", "给", "給", "由", "中",
        // Thai
        "ได้", "ไหม", "กี่", "ที่", "ของ", "และ", "ใน", "เป็น", "มี", "คือ", "อะไร", "ใด", "เมื่อใด", "ไหน", "ที่ไหน", "ใคร",
        "นี้", "แก่", "ให้", "การ", "ต้อง",
    ]

    // MARK: - Small digits

    /// `text` with the small digits an import wrote after a "_" or a "^" as small ones again: CO_2 as CO₂, m^2 as m²,
    /// 10^3 as 10³ and the footnote of patients^2 as patients². A "_" is also in names, and report_2, IMG_2034 and
    /// step_1 stay as they are: it counts only after what can be a formula (`takesLoweredDigits`). Without `footnotes`,
    /// patients^2 stays too, for code that cuts a text into words and has to find patients in it.
    static func scripted(_ text: String, footnotes: Bool = true) -> String {
        guard hasScriptMark(text) else { return text }
        let scalars = Array(text.unicodeScalars)
        var small = String.UnicodeScalarView()
        small.reserveCapacity(scalars.count)
        var place = 0
        while place < scalars.count {
            let isRaised = scalars[place] == "^"
            guard isRaised || scalars[place] == "_" else {
                small.append(scalars[place])
                place += 1
                continue
            }
            var first = place + 1
            var sign: Unicode.Scalar?
            if isRaised, first < scalars.count {
                if scalars[first] == "+" { sign = "⁺" } else if scalars[first] == "-" { sign = "⁻" }
            }
            if sign != nil { first += 1 }
            var end = first
            while end < scalars.count, isPlainDigit(scalars[end]) { end += 1 }
            guard (1...3).contains(end - first),
                isRaised ? footnotes || !isAfterAWord(scalars[..<place]) : takesLoweredDigits(scalars[..<place])
            else {
                small.append(scalars[place])
                place += 1
                continue
            }
            if let sign { small.append(sign) }
            for digit in scalars[first..<end] { small.append((isRaised ? superscripts : subscripts)[Int(digit.value) - 48]) }
            place = end
        }
        return String(small)
    }

    /// Whether a text has a "_" or a "^" before a digit or a sign, by its bytes: nearly every text has none.
    private static func hasScriptMark(_ text: some StringProtocol) -> Bool {
        var afterMark = false
        for byte in text.utf8 {
            if afterMark, (0x30...0x39).contains(byte) || byte == 0x2B || byte == 0x2D { return true }
            afterMark = byte == 0x5E || byte == 0x5F
        }
        return false
    }

    /// Whether the digits after a "_" are lowered ones, by what is before it: "Ca(OH)", one or two letters, or a formula
    /// of more. HCO, NaHCO, SpO and HbA are, and report, IMG and CPU are not.
    private static func takesLoweredDigits(_ before: ArraySlice<Unicode.Scalar>) -> Bool {
        guard let last = before.last else { return false }
        if last == ")" || last == "]" { return true }
        // After digits only where they are raised ones, as in SO^2_4.
        guard isSpacedLetter(last) else { return smallDigit(last) != nil }
        let letters = lastLetters(of: before)
        if letters.startIndex > before.startIndex, before[letters.startIndex - 1] == "_" { return false }
        guard letters.count > 2 else { return true }
        let word = String(String.UnicodeScalarView(letters))
        if ["HbA", "FEV", "FVC", "log"].contains(word) { return true }
        let isAllCapitals = !letters.contains { $0.properties.isLowercase }
        guard !isAllCapitals || word.hasSuffix("O") else { return false }
        return word.wholeMatch(of: symbols) != nil
    }

    /// The letters a text ends with, without those of a language written without spaces: a formula can follow them.
    private static func lastLetters(of text: ArraySlice<Unicode.Scalar>) -> ArraySlice<Unicode.Scalar> {
        text[(text.lastIndex { !isSpacedLetter($0) }.map { $0 + 1 } ?? text.startIndex)...]
    }

    private static func isSpacedLetter(_ scalar: Unicode.Scalar) -> Bool { isLetter(scalar) && !isUnspaced(scalar) }

    /// Whether a raised digit there marks a footnote and no unit: after more than three letters.
    private static func isAfterAWord(_ before: ArraySlice<Unicode.Scalar>) -> Bool { lastLetters(of: before).count > 3 }

    /// The symbols of the elements in a row, after what is put before a gas in medicine: SpO, FiO, EtCO.
    nonisolated(unsafe) private static let symbols =
        #/(?:Sp|Sa|Sv|Fi|Et|Pa|Pv|DL|p)?(?:A[cglmrstu]|B[aehikr]?|C[adeflmorsu]?|D[bsy]|E[rsu]|F[elmr]?|G[ade]|H[efgos]?|I[nr]?|Kr?|L[airuv]|M[dgnot]|N[abdeiop]?|O[gs]?|P[abdmortu]?|R[abefghnu]|S[bcegimnr]?|T[abcehilms]|U|V|W|Xe|Yb?|Z[nr])+/#

    /// The words of a text that an import wrote with "_" or "^" before their small digits, as `digitForms` asks for them.
    /// A footnote's mark after a word of more than three letters makes none, because nobody looks for patients².
    private static func scriptWords(in text: String) -> [String] {
        guard hasScriptMark(text) else { return [] }
        var words: [String] = []
        for stretch in text.split(whereSeparator: \.isWhitespace) where hasScriptMark(stretch) {
            let small = scripted(String(stretch), footnotes: false)
            guard small != stretch else { continue }
            let was = Set(split(String(stretch)))
            for word in split(small) where word.contains(where: { smallDigit($0) != nil }) && !was.contains(word) {
                guard let first = word.first, smallDigit(first) == nil else { continue }
                words.append(String(String.UnicodeScalarView(word)))
            }
        }
        return words
    }

    /// A text's words as the index cuts them, at what is not a letter or a number, and where Japanese begins or ends.
    private static func split(_ text: String) -> [[Unicode.Scalar]] {
        text.unicodeScalars.split { !isWordCharacter($0) || isUnspaced($0) }.map(Array.init)
    }

    /// Where a question's word stands in a text, however its digits are written there.
    static func place(of word: String, in text: String) -> Range<String.Index>? {
        if let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) { return found }
        guard canHaveSmallDigits(word) || word.unicodeScalars.contains(where: { smallDigit($0) != nil }) else { return nil }
        return text.range(of: writtenForms(of: word), options: [.regularExpression, .caseInsensitive])
    }

    /// A pattern for a word as it can stand in a text, with its digits plain, small, or after a "_" or a "^".
    private static func writtenForms(of word: String) -> String {
        plainDigits(word).unicodeScalars.map { scalar -> String in
            if isPlainDigit(scalar) {
                let digit = Int(scalar.value) - 48
                return "[_^]?[\(digit)\(subscripts[digit])\(superscripts[digit])]"
            }
            if let digit = smallDigit(scalar) { return "\\^?[\(digit)\(superscripts[digit])]" }
            return NSRegularExpression.escapedPattern(for: String(scalar))
        }.joined()
    }

    /// `text` with the small digits of its formulas and units as plain ones: CO₂ and CO_2 as CO2, m³ as m3. A question
    /// and the text it is compared with both go through this. A small digit counts as one of those beside a letter, and a
    /// power of a number stays one, because 10³ is not 103. `footnotes` is as in `scripted`.
    static func plainDigits(_ written: String, footnotes: Bool = true) -> String {
        let text = scripted(written, footnotes: footnotes)
        guard hasSmallDigit(text) else { return text }
        var plain = Array(text.unicodeScalars)
        var changed = false
        var place = 0
        while place < plain.count {
            guard smallDigit(plain[place]) != nil else {
                place += 1
                continue
            }
            let first = place
            while place < plain.count, smallDigit(plain[place]) != nil { place += 1 }
            let before = first > 0 ? plain[first - 1] : nil
            if let before, isPlainDigit(before) {
                // SO4² is typed for SO₄²: one digit after a letter. 10³ stays.
                guard place - first == 1, first > 1, isLetter(plain[first - 2]) else { continue }
                plain[first] = Unicode.Scalar(UInt8(48 + (smallDigit(plain[first]) ?? 0)))
                changed = true
                continue
            }
            let isInWord =
                before.map { isLetter($0) || $0 == ")" || $0 == "]" } == true || (place < plain.count && isLetter(plain[place]))
            guard isInWord else { continue }
            for digit in first..<place {
                plain[digit] = Unicode.Scalar(UInt8(48 + (smallDigit(plain[digit]) ?? 0)))
            }
            changed = true
        }
        return changed ? String(String.UnicodeScalarView(plain)) : text
    }

    /// Whether a text has a small digit, by its bytes. Nearly every text has none, and a passage is asked for each question.
    private static func hasSmallDigit(_ text: String) -> Bool {
        var before: UInt16 = 0
        for byte in text.utf8 {
            if before & 0xFF == 0xC2, byte == 0xB2 || byte == 0xB3 || byte == 0xB9 { return true }
            if before == 0xE281, byte == 0xB0 || (0xB4...0xB9).contains(byte) { return true }
            if before == 0xE282, (0x80...0x89).contains(byte) { return true }
            before = before << 8 | UInt16(byte)
        }
        return false
    }

    /// How often what a person asks to count stands in a text. A formula or a unit counts however its digits are written
    /// there, by itself or after a number, and inside a longer word only where it is written as it was typed: "m2" is in
    /// "5 m²" and "5m^2", and the mark of a footnote in "system^2" or "system²" is none. "10³" is not in 103, and "2"
    /// counts no footnote's mark.
    static func count(of written: String, in text: String) -> Int {
        let pattern = plainDigits(written).lowercased()
        guard hasDigit(pattern), !isNumber(pattern) else { return count(pattern, in: scripted(text).lowercased()) }
        let typed = text.lowercased()
        return count(pattern, in: plainDigits(text).lowercased(), standingAlone: true) + count(pattern, in: typed)
            - count(pattern, in: typed, standingAlone: true)
    }

    private static func count(_ pattern: String, in text: String, standingAlone: Bool = false) -> Int {
        var count = 0
        var from = text.startIndex
        while let found = text.range(of: pattern, range: from..<text.endIndex) {
            if !standingAlone || standsAlone(found, in: text) { count += 1 }
            from = found.upperBound
        }
        return count
    }

    /// Whether a formula there is a word by itself: no letter is before it, and no digit after it.
    private static func standsAlone(_ found: Range<String.Index>, in text: String) -> Bool {
        let before = text[..<found.lowerBound].unicodeScalars.last
        let after = text[found.upperBound...].unicodeScalars.first
        return before.map({ !isLetter($0) || isUnspaced($0) }) ?? true && !(after.map(isPlainDigit) ?? false)
    }

    /// Whether a word can be written with small digits, as a formula or a unit is: one to four digits, and a letter
    /// right beside one of them. CO2, Ca(OH)2 and m3/h can, AB-1234, 2024 and 10³ cannot.
    static func canHaveSmallDigits(_ word: String) -> Bool {
        let scalars = Array(plainDigits(word).unicodeScalars)
        guard (1...4).contains(scalars.count(where: isPlainDigit)), !scalars.contains(where: { smallDigit($0) != nil }),
            scalars.contains(where: isLetter)
        else { return false }
        return scalars.indices.dropFirst().contains { place in
            (isPlainDigit(scalars[place]) && (isLetter(scalars[place - 1]) || scalars[place - 1] == ")"))
                || (isPlainDigit(scalars[place - 1]) && isLetter(scalars[place]))
        }
    }

    /// The ways a word's digits can stand in a text: CO2, CO₂ and CO², SO₄² with the last one raised, and 5m³ with the
    /// amount in front as it is. The index holds each as a word of its own, so all of them are asked for. A word that
    /// cannot have small digits is itself.
    static func digitForms(_ written: String) -> [String] {
        let word = scripted(written)
        guard canHaveSmallDigits(word) else { return [word] }
        let plain = Array(plainDigits(word).unicodeScalars)
        let last = plain.lastIndex(where: isPlainDigit)
        var forms = [word]
        for amount in Set([0, plain.firstIndex { !isPlainDigit($0) } ?? 0]).sorted() {
            func form(_ digit: (Int, Int) -> Unicode.Scalar) -> String {
                String(String.UnicodeScalarView(plain.enumerated().map { place, scalar in
                    isPlainDigit(scalar) && place >= amount ? digit(Int(scalar.value) - 48, place) : scalar
                }))
            }
            for other in [
                String(String.UnicodeScalarView(plain)),
                form { digit, _ in subscripts[digit] },
                form { digit, _ in superscripts[digit] },
                form { digit, place in place == last ? superscripts[digit] : subscripts[digit] },
            ] where !forms.contains(other) {
                forms.append(other)
            }
        }
        return forms
    }

    /// Whether a text has a digit, plain or small. Without one it reads the same after `plainDigits`, and so does what is
    /// looked for in it.
    static func hasDigit(_ text: String) -> Bool {
        text.unicodeScalars.contains { isPlainDigit($0) || smallDigit($0) != nil }
    }

    /// A text that words are looked for in, both in lowercase. A word with letters is looked for with the text's small
    /// digits as plain ones, as the question's are, so CO2 is found in "CO₂". A number is looked for in the text as it
    /// is, because the 2 of "the limits²" marks a footnote, which an import writes as "the limits^2".
    struct SearchedText {
        private let asWritten: String
        private let plain: String

        init(_ content: String, readsSmallDigits: Bool = true) {
            // Before the letters are lowered, because the capitals tell a formula from a name.
            let small = readsSmallDigits ? scripted(content) : content
            asWritten = small.lowercased()
            plain = readsSmallDigits ? plainDigits(small).lowercased() : asWritten
        }

        func text(for word: String) -> String { isNumber(word) ? asWritten : plain }

        func contains(_ word: String) -> Bool { text(for: word).contains(word) }

        /// Whether a formula or a unit stands in the text and not at the end of a longer word: the m2 of "m²" and "5m²",
        /// and not that of "item²", which is a footnote's mark.
        func containsFormula(_ word: String) -> Bool {
            var from = plain.startIndex
            while let found = plain.range(of: word, range: from..<plain.endIndex) {
                if standsAlone(found, in: plain) { return true }
                from = plain.index(after: found.lowerBound)
            }
            return false
        }
    }

    /// Whether a word is a number by itself: 2, 103 and 10³, and not CO2.
    static func isNumber(_ word: String) -> Bool { hasDigit(word) && !word.unicodeScalars.contains(where: isLetter) }

    /// Whether the index holds anything for a word. It has nothing for ">=" or "%".
    static func hasWordCharacter(_ word: String) -> Bool {
        word.unicodeScalars.contains(where: isWordCharacter)
    }

    private static func isPlainDigit(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isAlphabetic }

    private static let subscripts = Array("₀₁₂₃₄₅₆₇₈₉".unicodeScalars)
    private static let superscripts = Array("⁰¹²³⁴⁵⁶⁷⁸⁹".unicodeScalars)

    private static func smallDigit(_ scalar: Unicode.Scalar) -> Int? {
        switch scalar.value {
        case 0x2080...0x2089: return Int(scalar.value - 0x2080)
        case 0x2070, 0x2074...0x2079: return Int(scalar.value - 0x2070)
        case 0xB9: return 1
        case 0xB2, 0xB3: return Int(scalar.value - 0xB0)
        default: return nil
        }
    }

    // MARK: - Letters

    /// Whether a mark goes between two characters: both belong to words, and one is written without spaces.
    private static func isCut(between first: Unicode.Scalar, and second: Unicode.Scalar) -> Bool {
        let one = isUnspaced(first)
        let other = isUnspaced(second)
        guard one || other else { return false }
        return (one || isWordCharacter(first)) && (other || isWordCharacter(second))
    }

    /// A letter, a number, or an accent on one: what the index keeps in a word.
    private static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
            .letterNumber, .otherNumber, .privateUse:
            return true
        default:
            return (0x300...0x36F).contains(scalar.value)
        }
    }

    /// A letter of a language written without spaces. The vowel and tone signs that sit on a Thai, Lao, Khmer or Burmese
    /// letter are not counted: the index cuts at them already.
    static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case ..<0x0E01:
            return false
        // Chinese characters, kana and bopomofo.
        case 0x4E00...0x9FFF, 0x3041...0x3096, 0x309D...0x309F, 0x30A1...0x30FA, 0x30FC...0x30FF, 0x3400...0x4DBF,
            0x3005...0x3007, 0x3021...0x3029, 0x3031...0x3035, 0x303B...0x303C, 0x3105...0x312F, 0x31A0...0x31BF,
            0x31F0...0x31FF, 0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x323AF:
            return true
        // Thai, Lao, Burmese and Khmer.
        case 0x0E01...0x0E4E, 0x0E81...0x0ECE, 0x0EDC...0x0EDF, 0x1000...0x103F, 0x1050...0x108F, 0x1780...0x17DD,
            0xA9E0...0xA9EF, 0xA9FA...0xA9FE, 0xAA60...0xAA7F:
            let category = scalar.properties.generalCategory
            return category == .otherLetter || category == .modifierLetter
        default:
            return false
        }
    }
}
