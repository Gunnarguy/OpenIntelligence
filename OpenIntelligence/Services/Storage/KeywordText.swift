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
//  the next, and a line of a PDF ends in the middle of a word. Measured on 2026-12-24 with 20 questions a language, the
//  right passage came first for 18 in Japanese, 17 in Chinese and 17 in Thai, against 0, 0 and 3 before. Looking up
//  single words, marks between whole words missed 6, 8 and 27 in 100 of the passages that hold them, and marks between
//  letters 1, 4 and 1.
//

import Foundation
import NaturalLanguage

nonisolated enum KeywordText {
    /// U+2063, which has no width and no shape. The index takes it for a space.
    static let mark: Unicode.Scalar = "\u{2063}"
    /// What marked text starts with, so that a stored row says for itself whether it is marked.
    private static let opening = [mark, mark, mark]

    // MARK: - Stored text

    /// `text` as the index holds it: the same text, unless it has letters of a language written without spaces.
    static func indexed(_ text: String) -> String {
        guard isUnspaced(text) || isMarked(text) else { return text }
        var marked = String.UnicodeScalarView(opening)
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
        return hasNewMarks || isMarked(text) ? String(marked) : text
    }

    /// The text a stored row was made from, character for character.
    static func original(_ stored: String) -> String {
        guard isMarked(stored) else { return stored }
        var text = String.UnicodeScalarView()
        var markBefore = false
        for scalar in stored.unicodeScalars.dropFirst(opening.count) {
            guard scalar == mark else {
                markBefore = false
                text.append(scalar)
                continue
            }
            if markBefore { text.append(mark) }
            markBefore.toggle()
        }
        return String(text)
    }

    /// A piece cut out of a stored row (a snippet, a sample), without the marks.
    static func piece(_ stored: String) -> String {
        guard stored.unicodeScalars.contains(mark) else { return stored }
        return String(String.UnicodeScalarView(stored.unicodeScalars.filter { $0 != mark }))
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
        word.count > 2 || (word.count == 2 && isUnspaced(word) && !isGrammar(word))
    }

    /// Whether a word only holds a sentence together, as "the" and "what" do in English.
    static func isGrammar(_ word: String) -> Bool { grammar.contains(word) }

    private static let grammar: Set<String> = [
        // Japanese
        "の", "は", "が", "を", "に", "で", "と", "も", "へ", "や", "か", "ね", "よ", "た", "て", "な", "し", "さ", "せ", "れ",
        "い", "です", "ます", "でした", "ました", "ません", "でし", "まし", "ませ", "する", "でき", "できる", "いる", "ある",
        "あり", "ない", "から", "まで", "より", "こと", "もの", "ため", "よう", "つい", "よっ", "ください", "教え", "何", "なに",
        "なん", "どの", "どこ", "どれ", "どう", "いつ", "いくつ", "誰", "だれ", "なぜ", "この", "その", "あの", "これ", "それ",
        // Chinese, simplified and traditional
        "的", "了", "是", "在", "吗", "嗎", "呢", "吧", "有", "和", "与", "與", "把", "被", "我", "你", "可以", "什么", "什麼",
        "多少", "几", "幾", "哪", "哪个", "哪個", "哪里", "哪裡", "谁", "誰", "怎么", "怎麼", "为什么", "為什麼", "时候", "時候",
        "什么时候", "什麼時候", "会", "會", "能", "要", "给", "給", "由", "中",
        // Thai
        "ได้", "ไหม", "กี่", "ที่", "ของ", "และ", "ใน", "เป็น", "มี", "คือ", "อะไร", "ใด", "เมื่อใด", "ไหน", "ที่ไหน", "ใคร",
        "นี้", "แก่", "ให้", "การ", "ต้อง",
    ]

    // MARK: - Small digits

    /// `text` with its subscript and superscript digits as plain ones: CO₂ as CO2, m³ as m3.
    static func plainDigits(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == 0xC2 || $0 == 0xE2 }) else { return text }
        var plain = String.UnicodeScalarView()
        var changed = false
        for scalar in text.unicodeScalars {
            if let digit = smallDigit(scalar) {
                plain.append(Unicode.Scalar(UInt8(48 + digit)))
                changed = true
            } else {
                plain.append(scalar)
            }
        }
        return changed ? String(plain) : text
    }

    /// Whether a word can be written with small digits, as a formula or a unit is: one to four digits, and a letter
    /// right beside one of them. CO2 and m3/h can, AB-1234 and 2024 cannot.
    static func canHaveSmallDigits(_ word: String) -> Bool {
        let scalars = Array(word.unicodeScalars)
        let isDigit = scalars.map { ("0"..."9").contains($0) || smallDigit($0) != nil }
        guard (1...4).contains(isDigit.count { $0 }) else { return false }
        return scalars.indices.dropFirst().contains { place in
            (isDigit[place] && scalars[place - 1].properties.isAlphabetic)
                || (isDigit[place - 1] && scalars[place].properties.isAlphabetic)
        }
    }

    /// The ways a word's digits can stand in a text: CO2, CO₂ and CO², and SO₄² with the last one raised. The index
    /// holds each as a word of its own, so all of them are asked for. A word that cannot have small digits is itself.
    static func digitForms(_ word: String) -> [String] {
        guard canHaveSmallDigits(word) else { return [word] }
        let plain = Array(plainDigits(word).unicodeScalars)
        let last = plain.lastIndex { ("0"..."9").contains($0) }
        func form(_ digit: (Int, Int) -> Unicode.Scalar) -> String {
            String(String.UnicodeScalarView(plain.enumerated().map { place, scalar in
                ("0"..."9").contains(scalar) ? digit(Int(scalar.value) - 48, place) : scalar
            }))
        }
        var forms = [word]
        for other in [
            String(String.UnicodeScalarView(plain)),
            form { digit, _ in subscripts[digit] },
            form { digit, _ in superscripts[digit] },
            form { digit, place in place == last ? superscripts[digit] : subscripts[digit] },
        ] where !forms.contains(other) {
            forms.append(other)
        }
        return forms
    }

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
