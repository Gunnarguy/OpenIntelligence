//
//  NumericValueExtractor.swift
//  OpenIntelligence
//

import Foundation

/// Reads the numbers in a sentence as values, so the number check compares "2.5 billion" with what
/// the passages state and not with any "2.5" printed on the page.
///
/// Through 5.6 the numeric gate counted a number as present when its digits appeared anywhere in the
/// evidence. An answer giving a model "2.5 billion" parameters passed against a benchmark table row
/// that names another model "Qwen-2.5-3B", and the sentence was marked Supported.
///
/// Three things are read here that the old patterns did not read:
/// - a scale word after the number ("3 billion", "3-billion-parameter", "between 2 and 3 billion");
/// - whether the number is part of a name or code ("Qwen-2.5-3B", "GPT-4", "0W-30"), which is
///   matched as that name and never as a quantity;
/// - thousands separators, so "1,250" and "1250" are one value.
///
/// Units are not compared: "5 mg" and "5 kg" are both the value 5, as before. A scale stated once
/// for a table ("in millions") is accepted for a bare number in the same passage, so a wrong scale
/// can still pass there.
nonisolated enum NumericValueExtractor {
    enum Scale: String, Sendable, CaseIterable {
        case thousand, million, billion, trillion

        var multiplier: Double {
            switch self {
            case .thousand: return 1_000
            case .million: return 1_000_000
            case .billion: return 1_000_000_000
            case .trillion: return 1_000_000_000_000
            }
        }
    }

    /// One number, or one name that contains numbers.
    struct Mention: Equatable, Sendable {
        /// The digits as written: "2.5", "1,250". For a name, the whole name.
        var digits: String
        /// The number before any scale is applied. Zero for a name.
        var base: Double
        var scale: Scale?
        /// True when the scale was a suffix ("3B", "5k"), which also has other readings ("4K").
        var scaleIsSuffix: Bool
        /// The name or code the number is part of, or nil for a plain value.
        var identifier: String?
        /// The word just before the number, lowercased letters only ("ios" in "iOS 26").
        var precedingWord: String?
        /// Letters written against the digits that are not a scale: "psi" in "35psi", "th" in "5th".
        var attachedSuffix: String?
        /// One letter written against the front of the digits: "Q" in "Q3", "v" in "v2.1".
        var attachedPrefix: String?
        /// True for an amount written in words (`spelledAmounts`), which only a claim's own check counts.
        var isSpelled = false

        var value: Double { base * (scale?.multiplier ?? 1) }

        /// How the mention reads in a message: "2.5 billion", "Qwen-2.5-3B".
        var written: String {
            if let identifier { return identifier }
            if NumericValueExtractor.isOrdinal(self) { return digits + (attachedSuffix ?? "") }
            let digits = (attachedPrefix ?? "") + digits
            guard let scale else { return digits }
            return scaleIsSuffix ? "\(digits) (\(scale.rawValue))" : "\(digits) \(scale.rawValue)"
        }
    }

    /// The numbers of one passage, with what is needed to match an answer against it.
    struct Evidence: Sendable {
        /// Plain values only. A number inside a name is not listed here.
        let values: [Mention]
        /// Names and codes that contain numbers, letters and digits only, lowercased.
        let compactIdentifiers: [String]
        /// The passage with everything but letters and digits removed, lowercased.
        let compactText: String
        /// Scale words in the passage that do not follow a number: "(in millions)".
        let freeScales: Set<Scale>
        /// Whole numbers from 1 to 99 the passage writes as words, "sixth" or "twenty-one", which an
        /// ordinal in an answer ("the 6th") may stand for.
        var spelledNumbers: Set<Int> = []
    }

    // MARK: - Reading

    /// The numbers an answer states. Citation labels ("[S2]", "[3]") and list numbers at the start
    /// of a line are not numbers the answer states, and are left out.
    static func mentions(inAnswer text: String) -> [Mention] {
        let stripped = strippingAnswerMarkup(text)
        return scan(stripped, forEvidence: false).mentions + spelledAmounts(in: stripped)
    }

    static func evidence(from passages: [String]) -> [Evidence] {
        passages.map { passage in
            let result = scan(passage, forEvidence: true)
            return Evidence(
                values: result.mentions.filter { $0.identifier == nil } + spelledAmounts(in: passage),
                compactIdentifiers: result.mentions.compactMap { $0.identifier.map(compact) },
                compactText: compact(passage),
                freeScales: result.freeScales,
                spelledNumbers: spelledNumbers(in: passage)
            )
        }
    }

    // MARK: - Which numbers the gate counts

    /// Units the numeric gate has always read against the digits ("35psi").
    private static let gateUnits: Set<String> = ["mg", "kg", "ml", "L", "mm", "cm", "m", "psi", "kPa"]
    private static let oldCodePattern = try! NSRegularExpression(pattern: #"[A-Z0-9]+-[A-Z0-9]+"#)

    /// Whether the numeric gate counted this kind of number before 5.7. The gate's patterns skipped
    /// digits with a letter against either side ("5th", "10pm", "Q3", "4K", "iPhone17") and counted a
    /// name only when it had the shape of a code ("GPT-4", "0W-30"). 5.7 changes how a counted
    /// number is matched and stops counting citation labels and list numbers; it counts nothing
    /// the gate skipped, so a right answer that says "Q3" where the passage says "third quarter" is
    /// no worse off than it was.
    static func isCountedByGate(_ mention: Mention) -> Bool {
        // An amount in words (5.7) is checked in a claim, like an ordinal, and not by the gate over a whole answer,
        // where "a hundred percent" or "one in a million" in a right answer would count as an unstated figure.
        if mention.isSpelled { return false }
        if let identifier = mention.identifier {
            let range = NSRange(identifier.startIndex..., in: identifier)
            return oldCodePattern.firstMatch(in: identifier, range: range) != nil
        }
        if mention.attachedPrefix != nil || mention.scaleIsSuffix { return false }
        guard let suffix = mention.attachedSuffix else { return true }
        return gateUnits.contains(suffix)
    }

    /// Whether this is a whole number written as an ordinal: "6th", "21st". The gate has never
    /// counted these (`isCountedByGate`). A claim's check counts them from 5.7, against the same
    /// number in digits or in words, so "the 16th day" is not Supported by a passage that says "the
    /// 6th day" (`ClaimCheckEvaluationTests`, a known gap from 2026-10-09).
    static func isOrdinal(_ mention: Mention) -> Bool {
        guard mention.identifier == nil, mention.scale == nil, mention.attachedPrefix == nil,
            let suffix = mention.attachedSuffix?.lowercased(), ["st", "nd", "rd", "th"].contains(suffix),
            mention.base >= 1, mention.base == mention.base.rounded()
        else { return false }
        return true
    }

    // MARK: - Matching

    /// Whether any passage states this number.
    ///
    /// A name is supported when a passage contains the name. A value is supported when a passage
    /// states the same value outside a name, or when the answer writes a name's number after the
    /// name's word ("iOS 26" against "iOS26").
    static func isSupported(_ mention: Mention, by evidence: [Evidence]) -> Bool {
        if let identifier = mention.identifier {
            let wanted = compact(identifier)
            guard !wanted.isEmpty else { return true }
            return evidence.contains { $0.compactText.contains(wanted) }
        }

        for passage in evidence {
            if passage.values.contains(where: { sameValue(mention, $0) }) { return true }
            // "2.5 million" against a table cell "2.5" under a heading "(in millions)".
            if let scale = mention.scale, !mention.scaleIsSuffix, passage.freeScales.contains(scale),
                passage.values.contains(where: {
                    $0.scale == nil && equal($0.base, mention.base) && sameLabel(mention, $0)
                })
            {
                return true
            }
        }

        if mention.scale == nil, let word = mention.precedingWord, word.count >= 2 {
            let named = word + compact(mention.digits)
            if evidence.contains(where: { $0.compactIdentifiers.contains { $0.contains(named) } }) { return true }
        }
        // "the 6th" against "the sixth day".
        if isOrdinal(mention), evidence.contains(where: { $0.spelledNumbers.contains(Int(mention.base)) }) {
            return true
        }
        return false
    }

    private static let unitWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9,
    ]
    private static let teenWords: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "tenth": 10, "eleventh": 11, "twelfth": 12,
        "thirteenth": 13, "fourteenth": 14, "fifteenth": 15, "sixteenth": 16, "seventeenth": 17,
        "eighteenth": 18, "nineteenth": 19,
    ]
    private static let tensWords: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80,
        "ninety": 90, "twentieth": 20, "thirtieth": 30, "fortieth": 40, "fiftieth": 50, "sixtieth": 60,
        "seventieth": 70, "eightieth": 80, "ninetieth": 90,
    ]

    /// The whole numbers from 1 to 99 a text writes as words, cardinal or ordinal: "twenty-first" is 21.
    static func spelledNumbers(in text: String) -> Set<Int> {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        var found: Set<Int> = []
        var index = 0
        while index < words.count {
            let word = words[index]
            if let tens = tensWords[word] {
                // "twenty-one", "thirty first": a tens word runs into the unit after it.
                if !word.hasSuffix("tieth"), index + 1 < words.count, let unit = unitWords[words[index + 1]] {
                    found.insert(tens + unit)
                    index += 2
                    continue
                }
                found.insert(tens)
            } else if let value = unitWords[word] ?? teenWords[word] {
                found.insert(value)
            }
            index += 1
        }
        return found
    }

    /// The amounts a text writes in words, as values (5.7): a number with "hundred", "thousand", "million", "billion"
    /// or "trillion" in it ("four hundred", "a thousand", "two thousand five hundred"), or one followed by "dollars",
    /// "dollar", "euros" or "euro" ("twenty-five dollars"; "five dollars and fifty cents" is 5.50). A claim's check
    /// counts them like digits (`isSpelled`; the gate over a whole answer does not), and in a passage they are values an
    /// answer's digits can match. Through 5.6 only digits were read, so "Pets are allowed with a refundable deposit of
    /// four hundred dollars" read Supported against a lease asking $300.00 (household sample set, Check a Claim in the
    /// iOS 27.0 Simulator, 2026-10-20).
    ///
    /// Not read: a small number with no amount word after it ("two cats", "one dog"), which prose says without stating
    /// a figure; words that run on without a number's grammar ("five twenty", "nineteen ninety", "two thousand and three
    /// thousand"); a share or a decimal ("half a million", "a quarter of a million", "two point five million"); and
    /// "one in a million", "a hundred percent" and "a thousand times", which say no figure. Punctuation, a line break
    /// or digits end an amount, so a list or range in words ("two hundred, three hundred dollars") is read as its parts.
    static func spelledAmounts(in text: String) -> [Mention] {
        let lowered = text.lowercased()
        guard amountTriggers.contains(where: { lowered.contains($0) }) else { return [] }
        let words = amountWords(in: lowered)
        enum Last { case none, unit, teen, tens, hundred, scale, joiner }
        var found: [Mention] = []
        var index = 0
        while index < words.count {
            let first = words[index].word
            let before = index > 0 ? words[index - 1].word : ""
            // A decimal's whole part follows "point"; "a" after a share or "in" is not one ("half a million", "a
            // quarter of a million", "one in a million").
            if words[index].joined,
                before == "point" || ((first == "a" || first == "an") && shareWords.contains(before))
            {
                index += 1
                continue
            }
            var cursor = index
            var total = 0.0, value = 0.0
            var last = Last.none
            var lastScale = Double.infinity
            var multiplied = false
            var used: [String] = []
            // The amount as it stood after its last "hundred" or scale word. Number words after it that a "hundred" or
            // scale word cannot take are the start of the next amount: "two hundred three hundred" is 200 then 300, and
            // "two thousand and three thousand" is 2,000 then 3,000, not 2,003.
            var saved: (cursor: Int, total: Double, value: Double, used: [String])?
            func restore() {
                guard let saved, last == .unit || last == .teen || last == .tens else { return }
                cursor = saved.cursor
                total = saved.total
                value = saved.value
                used = saved.used
                last = .hundred
            }
            while cursor < words.count {
                if cursor > index, !words[cursor].joined { break }
                let word = words[cursor].word
                let following = cursor + 1 < words.count && words[cursor + 1].joined ? words[cursor + 1].word : ""
                let leadingA = used == ["a"] || used == ["an"]
                if let number = cardinalWords[word] {
                    let kind: Last = number < 10 ? .unit : number < 20 ? .teen : .tens
                    // A number word starts an amount or follows a multiplier or "and"; after a tens word only a unit
                    // goes on ("twenty-five").
                    if last == .unit || last == .teen || (last == .tens && kind != .unit) { break }
                    value += Double(number)
                    last = kind
                } else if word == "hundred" {
                    // Only a value of 1 to 99 takes hundreds: "four hundred", not "two hundred three hundred".
                    guard leadingA || ((last == .unit || last == .teen || last == .tens) && value >= 1 && value < 100)
                    else {
                        restore()
                        break
                    }
                    value = max(value, 1) * 100
                    last = .hundred
                    multiplied = true
                    used.append(word)
                    cursor += 1
                    saved = (cursor, total, value, used)
                    continue
                } else if let scale = amountScales[word] {
                    // A scale smaller than the one before it: "two million five hundred thousand", not "two thousand
                    // three thousand".
                    guard scale < lastScale, leadingA || (value > 0 && last != .joiner) else {
                        restore()
                        break
                    }
                    total += max(value, 1) * scale
                    value = 0
                    lastScale = scale
                    last = .scale
                    multiplied = true
                    used.append(word)
                    cursor += 1
                    saved = (cursor, total, value, used)
                    continue
                } else if word == "a" || word == "an", used.isEmpty, following == "hundred" || amountScales[following] != nil {
                    last = .none
                } else if word == "and", last == .hundred || last == .scale, let next = cardinalWords[following],
                    next < 100
                {
                    // "four hundred and fifty": only a tail under a hundred.
                    last = .joiner
                } else {
                    break
                }
                used.append(word)
                cursor += 1
            }
            var amount = total + value
            let next = cursor < words.count && words[cursor].joined ? words[cursor].word : ""
            let currency = currencyWords.contains(next)
            let idiom = next == "times" || (next == "percent" && amount == 100)
            if amount > 0, last != .joiner, next != "point", !idiom, multiplied || currency {
                var end = cursor
                if currency {
                    end += 1
                    let (cents, length) = centsAfter(end, in: words)
                    amount += cents
                    end += length
                }
                found.append(
                    Mention(
                        digits: used.joined(separator: " "), base: amount, scale: nil, scaleIsSuffix: false,
                        identifier: nil, precedingWord: before.isEmpty ? nil : before, attachedSuffix: nil,
                        attachedPrefix: nil, isSpelled: true))
                index = max(end, index + 1)
            } else {
                index = max(cursor, index + 1)
            }
        }
        return found
    }

    /// The words of a lowercased text, each with whether only spaces, or spaces and one hyphen ("twenty-five"), part it
    /// from the word before. Anything else between two words (punctuation, a line break, digits) parts an amount.
    private static func amountWords(in lowered: String) -> [(word: String, joined: Bool)] {
        var words: [(word: String, joined: Bool)] = []
        var current = ""
        var separator = ""
        func close() {
            guard !current.isEmpty else { return }
            let trimmed = separator.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            words.append((current, trimmed.isEmpty || trimmed == "-" || trimmed == "‑"))
            current = ""
            separator = ""
        }
        for character in lowered {
            if character.isLetter {
                current.append(character)
            } else {
                close()
                separator.append(character)
            }
        }
        close()
        return words
    }

    /// "and fifty cents" or "and twenty-five cents" at `start`, as a share of one, with how many words it took.
    private static func centsAfter(_ start: Int, in words: [(word: String, joined: Bool)]) -> (Double, Int) {
        guard start + 2 < words.count, words[start].word == "and", words[start].joined, words[start + 1].joined,
            let first = cardinalWords[words[start + 1].word]
        else { return (0, 0) }
        if words[start + 2].joined, words[start + 2].word.hasPrefix("cent") { return (Double(first) / 100, 3) }
        if first >= 20, start + 3 < words.count, let unit = cardinalWords[words[start + 2].word], unit < 10,
            words[start + 2].joined, words[start + 3].joined, words[start + 3].word.hasPrefix("cent")
        {
            return (Double(first + unit) / 100, 4)
        }
        return (0, 0)
    }

    /// Words before "a" that make it not a number: a share ("half a million", "a quarter of a million") or "one in a
    /// million".
    private static let shareWords: Set<String> = ["half", "quarter", "quarters", "third", "thirds", "of", "in"]

    /// Words without which a text holds no amount in words, checked before it is split into words.
    private static let amountTriggers = ["hundred", "thousand", "million", "billion", "trillion", "dollar", "euro"]

    private static let cardinalWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
        "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let amountScales: [String: Double] = [
        "thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000, "trillion": 1_000_000_000_000,
    ]
    private static let currencyWords: Set<String> = ["dollars", "dollar", "euros", "euro"]

    /// The first number in `sentence` that no passage states, or nil. `exempt` lets the caller pass
    /// numbers it does not check, such as years.
    static func firstUnsupportedMention(
        in sentence: String,
        evidence: [Evidence],
        exempt: (Mention) -> Bool = { _ in false }
    ) -> Mention? {
        mentions(inAnswer: sentence).first { !exempt($0) && !isSupported($0, by: evidence) }
    }

    private static func sameValue(_ a: Mention, _ b: Mention) -> Bool {
        guard sameLabel(a, b) else { return false }
        if equal(a.value, b.value) { return true }
        guard equal(a.base, b.base) else { return false }
        // "4K" and "4": a suffix has readings other than a scale, so the bare digits also match.
        return (a.scale == nil && b.scaleIsSuffix) || (b.scale == nil && a.scaleIsSuffix)
    }

    /// "M3" is not the number 3. A number with a letter against its front matches a number with the
    /// same letter, or one that follows a word starting with it ("version 2.1" and "v2.1").
    private static func sameLabel(_ a: Mention, _ b: Mention) -> Bool {
        switch (a.attachedPrefix?.lowercased(), b.attachedPrefix?.lowercased()) {
        case (nil, nil): return true
        case (let x?, let y?): return x == y
        case (let letter?, nil): return b.precedingWord?.hasPrefix(letter) ?? false
        case (nil, let letter?): return a.precedingWord?.hasPrefix(letter) ?? false
        }
    }

    private static func equal(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= max(abs(a), abs(b)) * 1e-9
    }

    // MARK: - Scanner

    private struct ScanResult {
        var mentions: [Mention] = []
        var freeScales: Set<Scale> = []
    }

    /// A number with thousands separators, or plain digits with an optional decimal part. The
    /// lookahead keeps "30,1200" from being read as "30,120" and "0".
    private static let numberPattern = try! NSRegularExpression(
        pattern: #"\d{1,3}(?:,\d{3})+(?!\d)(?:\.\d+)?|\d+(?:\.\d+)?"#)
    /// A number with a decimal comma: "2,5", "0,75", "1.234,56". Not part of a row of fields ("Widget,2,5").
    private static let decimalCommaPattern = try! NSRegularExpression(
        pattern: #"(?<![\d.,\p{L}])(?:\d{1,3}(?:\.\d{3})+|\d+),\d{1,2}(?![\d.,])"#)
    /// A decimal comma that can be nothing else: "1.234,56", "0,75", or a number with a currency or a unit beside it.
    /// "sections 3,4" and "refs 12,13" are lists.
    private static let clearDecimalCommaPattern: NSRegularExpression = {
        let currency = #"(?:[€$£]|EUR|USD|GBP|CHF|SEK|NOK|DKK|PLN|CZK)"#
        let unit =
            #"(?:[%‰°€$£]|(?i:EUR|euros?|USD|GBP|CHF|kr|zł|Kč|mio|mrd|mil[lj]\p{L}*|[mµcdk]?g|[mµcd]?l|[mµnck]?m|m[²³]|mmHg|[mµ]?mol|kW|kWh|bar|h|min|prozent|procent|liter|litres?|litros?|litri|gramm|grad|stunden|minuten|tage|wochen|monate|jahre|heures?|horas?|años|anni|meter|metros?|mètres?)(?![\p{L}\d]))"#
        let start = #"(?<![\d.,\p{L}])"#
        let end = #"(?![.,]?\d)"#
        let number = start + #"(?:\d{1,3}(?:\.\d{3})+|\d+),\d{1,2}"# + end
        let clear = start + #"(?:\d{1,3}(?:\.\d{3})+,\d{1,2}|0,\d{2})"# + end
        return try! NSRegularExpression(
            pattern: clear + "|" + number + #"\s?"# + unit + #"|(?<!\p{L})"# + currency + #"\s?"# + number)
    }()
    private static let citationPattern = try! NSRegularExpression(
        pattern: #"\[\^?[A-Za-z]{0,3}\d+(?:\s*[,;]\s*\^?[A-Za-z]{0,3}\d+)*\]"#)
    private static let listMarkerPattern = try! NSRegularExpression(
        pattern: #"^[ \t]*\d{1,3}[.)][ \t]+"#, options: [.anchorsMatchLines])
    /// A grade code: letters against the first number or leading the run, a hyphen, a bare number.
    /// "0W-30", "5W-40", "A2-70", "M8-1.25". Not "8am-5pm" or "5mg-10mg", which are ranges.
    private static let gradeCodePattern = try! NSRegularExpression(
        pattern: #"^[A-Za-z]{0,2}\d+(?:\.\d+)?[A-Za-z]{0,2}[-‑–]\d+(?:\.\d+)?$"#)

    private static let leadingTrim = CharacterSet(charactersIn: "([{<\"'“”‘’*_`~≈")
    private static let trailingTrim = CharacterSet(charactersIn: ")]}>\"'“”‘’*_`.,;:!?…")
    private static let joiners: Set<Character> = ["-", "_", "/", "‑", "–"]
    /// Words between the two ends of a range that share one scale: "2 to 3 billion".
    private static let rangeWords: Set<String> = ["to", "and", "or", "through", "-", "–", "—"]

    private static let scaleWords: [String: Scale] = [
        "thousand": .thousand, "thousands": .thousand,
        "million": .million, "millions": .million,
        "billion": .billion, "billions": .billion,
        "trillion": .trillion, "trillions": .trillion,
    ]
    /// Suffixes written against the digits. "MB", "kg" and "km" are longer and do not match.
    private static let scaleSuffixes: [String: Scale] = [
        "K": .thousand, "k": .thousand, "M": .million, "B": .billion, "bn": .billion, "Bn": .billion,
    ]
    /// Letter runs that sit against an amount without making it a name.
    private static let currencyPrefixes: Set<String> = [
        "usd", "us", "cad", "ca", "aud", "au", "nzd", "nz", "eur", "gbp", "jpy", "cny", "rmb", "inr", "rs",
        "rm", "chf", "sgd", "hkd", "hk", "mxn", "brl", "krw", "sek", "nok", "dkk", "zar", "aed", "sar",
    ]

    private static func strippingAnswerMarkup(_ text: String) -> String {
        var result = text
        for pattern in [citationPattern, listMarkerPattern] {
            result = pattern.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result), withTemplate: " ")
        }
        return result
    }

    /// Whether a text writes its decimals with a comma: one of its numbers can be read no other way.
    static func writesDecimalComma(_ text: String) -> Bool {
        text.contains(",")
            && clearDecimalCommaPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func compact(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func scan(_ text: String, forEvidence: Bool) -> ScanResult {
        var result = ScanResult()
        // A table row can reach here without spaces around its bars.
        let runs = text.split(whereSeparator: { $0.isWhitespace || $0 == "|" }).map(String.init)
        var consumedAsScale = Set<Int>()
        // For each mention, the run it came from, and whether it is the second reading of a comma
        // list, which never takes part in a range.
        var origin: [(run: Int, alternate: Bool)] = []
        let readsDecimalCommas = forEvidence && writesDecimalComma(text)

        for (index, rawRun) in runs.enumerated() {
            let run = trimmed(rawRun)
            guard run.contains(where: \.isNumber) else { continue }
            let nsRun = run as NSString
            let matches = numberPattern.matches(in: run, range: NSRange(location: 0, length: nsRun.length))
            guard !matches.isEmpty else { continue }

            if isIdentifier(run, numbers: matches) {
                result.mentions.append(
                    Mention(
                        digits: run, base: 0, scale: nil, scaleIsSuffix: false, identifier: run,
                        precedingWord: nil, attachedSuffix: nil, attachedPrefix: nil))
                origin.append((index, false))
                continue
            }

            let preceding = index > 0 ? letters(of: runs[index - 1]) : nil
            // A scale word in the next run belongs to this number only when nothing closes the run
            // after it: "2.5 billion", not "in 2024. Millions were affected".
            let endsOpen = endsWithNumber(rawRun)

            for (position, match) in matches.enumerated() {
                let digits = nsRun.substring(with: match.range)
                guard let base = Double(digits.replacingOccurrences(of: ",", with: "")) else { continue }
                let before = nsRun.substring(to: match.range.location)
                let after = nsRun.substring(from: match.range.location + match.range.length)
                let isLast = position == matches.count - 1

                var scale: Scale?
                var scaleIsSuffix = false
                if let attached = attachedScale(after) {
                    scale = attached.scale
                    scaleIsSuffix = attached.isSuffix
                } else if isLast, endsOpen, after.isEmpty || after == "%", index + 1 < runs.count,
                    let next = leadingScaleWord(runs[index + 1])
                {
                    scale = next
                    consumedAsScale.insert(index + 1)
                }

                // ".5" is one half: the dot belongs to the number when nothing numeric precedes it.
                let leadingDot =
                    before.hasSuffix(".") && !(before.dropLast().last?.isLetter ?? false)
                    && !(before.dropLast().last?.isNumber ?? false) && !digits.contains(".")
                let value = leadingDot ? (Double("0." + digits) ?? base) : base

                result.mentions.append(
                    Mention(
                        digits: leadingDot ? "0." + digits : digits,
                        base: value,
                        scale: scale,
                        scaleIsSuffix: scaleIsSuffix,
                        identifier: nil,
                        precedingWord: position == 0 && before.isEmpty ? preceding : nil,
                        attachedSuffix: scale == nil ? attachedLetters(after) : nil,
                        attachedPrefix: attachedLetter(before)))
                origin.append((index, false))

                // "Widget,12,500,100" is a row of fields, and "12,500,100" inside it is also one
                // number. When a passage's run has commas outside the number, it is read both ways.
                // "100,000" standing alone is one number, so "100" does not match it.
                if forEvidence, digits.contains(","), before.contains(",") || after.contains(",") {
                    let whole = digits.split(separator: ".", maxSplits: 1)[0]
                    for part in whole.split(separator: ",") {
                        guard let partValue = Double(part) else { continue }
                        result.mentions.append(
                            Mention(
                                digits: String(part), base: partValue, scale: nil, scaleIsSuffix: false,
                                identifier: nil, precedingWord: nil, attachedSuffix: nil, attachedPrefix: nil))
                        origin.append((index, true))
                    }
                }
            }

            // A passage that writes a decimal comma ("2,5 mg", "1.234,56 EUR") is read that way too, so an answer that
            // says 2.5 finds its value (2026-12-24).
            if readsDecimalCommas {
                for match in decimalCommaPattern.matches(in: run, range: NSRange(location: 0, length: nsRun.length)) {
                    let written = nsRun.substring(with: match.range)
                    let digits = written.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                    guard let value = Double(digits) else { continue }
                    result.mentions.append(
                        Mention(
                            digits: digits, base: value, scale: nil, scaleIsSuffix: false, identifier: nil,
                            precedingWord: nil, attachedSuffix: nil, attachedPrefix: nil))
                    origin.append((index, true))
                }
            }
        }

        shareRangeScales(in: &result.mentions, origin: origin, runs: runs)

        for (index, rawRun) in runs.enumerated() where !consumedAsScale.contains(index) {
            let word = letters(of: rawRun) ?? ""
            if let scale = scaleWords[word], !trimmed(rawRun).contains(where: \.isNumber) {
                result.freeScales.insert(scale)
            }
        }
        return result
    }

    /// "between 2 and 3 billion", "5 to 10 million", "2-3 billion": the scale after the last number
    /// of a range is the scale of the numbers before it.
    private static func shareRangeScales(
        in mentions: inout [Mention], origin: [(run: Int, alternate: Bool)], runs: [String]
    ) {
        let primary = mentions.indices.filter { !origin[$0].alternate }
        for (slot, index) in primary.enumerated().reversed() {
            // A scale word only. A suffix is written on each number that has one ("$2M and $3M").
            guard let scale = mentions[index].scale, !mentions[index].scaleIsSuffix,
                mentions[index].identifier == nil, slot > 0
            else { continue }
            var later = index
            for earlier in primary[..<slot].reversed() {
                let candidate = mentions[earlier]
                guard candidate.identifier == nil, candidate.scale == nil,
                    candidate.attachedPrefix == nil, candidate.attachedSuffix == nil,
                    inOneRange(origin[earlier].run, origin[later].run, runs: runs)
                else { break }
                mentions[earlier].scale = scale
                later = earlier
            }
        }
    }

    /// Two numbers are ends of one range when they sit in the same run with no letters ("2-3"), or
    /// one range word apart with nothing closing the first ("2 to 3", "2 and 3").
    private static func inOneRange(_ first: Int, _ second: Int, runs: [String]) -> Bool {
        if first == second { return !trimmed(runs[first]).contains(where: \.isLetter) }
        guard second - first == 2 else { return false }
        return rangeWords.contains(trimmed(runs[first + 1]).lowercased()) && endsWithNumber(runs[first])
    }

    private static func endsWithNumber(_ rawRun: String) -> Bool {
        rawRun.unicodeScalars.last.map { CharacterSet.decimalDigits.contains($0) || $0 == "%" } ?? false
    }

    /// A run is a name or code when letters lead into its digits ("Qwen-2.5-3B", "GPT-4",
    /// "iPhone17", "gpt-4o"), or when it is a grade code ("0W-30", "A2-70").
    ///
    /// These stay values: letters that only follow the digits ("35psi", "60-day",
    /// "3-billion-parameter", "8am-5pm"), a lowercase word hyphenated to one number that ends the
    /// run ("top-5", "under-21"), one letter before the digits ("v2.1", "Q3"), a currency code
    /// ("USD100"), and a year with a word in front ("mid-2025", "FY2024").
    private static func isIdentifier(_ run: String, numbers: [NSTextCheckingResult]) -> Bool {
        let nsRun = run as NSString
        guard let first = numbers.first, let last = numbers.last else { return false }

        if numbers.count == 1, let year = Int(nsRun.substring(with: first.range)), (1900...2100).contains(year) {
            return false
        }

        // Letters before the first number, joined to it directly or by one joiner.
        var prefix = Substring(nsRun.substring(to: first.range.location))
        let hyphenated = prefix.last.map { joiners.contains($0) } ?? false
        if hyphenated { prefix = prefix.dropLast() }
        let leadingLetters = String(prefix.reversed().prefix(while: { $0.isLetter }).reversed())
        if leadingLetters.count >= 2, !currencyPrefixes.contains(leadingLetters.lowercased()) {
            let tail = nsRun.substring(from: last.range.location + last.range.length)
            let plainCompound =
                hyphenated && numbers.count == 1 && tail.isEmpty
                && leadingLetters == leadingLetters.lowercased()
            if !plainCompound { return true }
        }

        guard run.contains(where: \.isLetter) else { return false }
        return gradeCodePattern.firstMatch(in: run, range: NSRange(location: 0, length: nsRun.length)) != nil
    }

    /// Letters written against the digits ("psi" in "35psi"), or nil.
    private static func attachedLetters(_ after: String) -> String? {
        let suffix = String(after.prefix(while: \.isLetter))
        return suffix.isEmpty ? nil : suffix
    }

    /// One letter written against the front of the digits ("Q" in "Q3"), or nil. Two or more make
    /// the run a name, which `isIdentifier` has already taken, or a currency code.
    private static func attachedLetter(_ before: String) -> String? {
        guard let last = before.last, last.isLetter else { return nil }
        guard !(before.dropLast().last?.isLetter ?? false) else { return nil }
        return String(last)
    }

    /// A scale written against the digits: "-billion", "-billion-parameter", "B", "k", "bn".
    private static func attachedScale(_ after: String) -> (scale: Scale, isSuffix: Bool)? {
        guard !after.isEmpty else { return nil }
        if let first = after.first, joiners.contains(first) {
            let word = String(after.dropFirst().prefix(while: \.isLetter)).lowercased()
            if let scale = scaleWords[word] { return (scale, false) }
            return nil
        }
        let suffix = String(after.prefix(while: \.isLetter))
        guard suffix.count == after.count || !(after.dropFirst(suffix.count).first?.isLetter ?? false) else {
            return nil
        }
        if let scale = scaleWords[suffix.lowercased()] { return (scale, false) }
        if let scale = scaleSuffixes[suffix] { return (scale, true) }
        return nil
    }

    /// The scale a following word names: "billion", "million.", "billion-parameter".
    private static func leadingScaleWord(_ rawRun: String) -> Scale? {
        let run = trimmed(rawRun)
        let word = String(run.prefix(while: \.isLetter)).lowercased()
        guard let scale = scaleWords[word] else { return nil }
        let rest = run.dropFirst(word.count)
        guard rest.isEmpty || joiners.contains(rest.first!) else { return nil }
        return scale
    }

    private static func trimmed(_ run: String) -> String {
        var scalars = Substring(run).unicodeScalars
        while let first = scalars.first, leadingTrim.contains(first) { scalars.removeFirst() }
        while let last = scalars.last, trailingTrim.contains(last) { scalars.removeLast() }
        var result = String(scalars)
        for possessive in ["'s", "’s"] where result.hasSuffix(possessive) {
            result.removeLast(possessive.count)
        }
        return result
    }

    /// The run as lowercased letters, or nil when it has none or carries digits of its own.
    private static func letters(of rawRun: String) -> String? {
        let run = trimmed(rawRun)
        guard !run.isEmpty, !run.contains(where: \.isNumber) else { return nil }
        let word = String(run.filter(\.isLetter)).lowercased()
        return word.isEmpty ? nil : word
    }
}
