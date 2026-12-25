// OCRConfiguration.swift
// OpenIntelligence
//
// ═══════════════════════════════════════════════════════════════════════════════
// ADAPTIVE DOCUMENT INTELLIGENCE ENGINE
// ═══════════════════════════════════════════════════════════════════════════════
//
// This is NOT a config file. It is the brain of the ingestion pipeline.
//
// MISSION: Ingest ANY document — scanned receipts, medical research, ancient
// legal contracts, hand-drawn schematics, blurry phone photos, 600-page PDFs
// with mixed tables/figures/text in 13 languages — and extract EVERY piece of
// data with ZERO loss.
//
// DESIGN PRINCIPLES:
//   1. ZERO domain assumptions. No hardcoded automotive/medical/legal terms.
//   2. The DOCUMENT teaches US what to look for, not the other way around.
//   3. Multiple candidates, confidence-weighted. Never trust a single OCR pass.
//   4. Adaptive preprocessing — different filters for different page conditions.
//   5. Escalating DPI — start reasonable, re-scan at higher DPI if confidence low.
//   6. Every decision is logged and measurable.
//
// ARCHITECTURE:
//   OCRConfiguration       — Central config: vocabulary, languages, factory methods
//   AdaptivePreprocessor   — Multi-strategy image enhancement with quality scoring
//   ConfidenceVerifier     — Character-level confidence analysis for numeric data
//
// ═══════════════════════════════════════════════════════════════════════════════

import Foundation
import CoreImage
import Vision
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

// MARK: - OCR Configuration (Central Authority)

/// Single source of truth for ALL Vision OCR configuration.
/// Every VNRecognizeTextRequest and RecognizeDocumentsRequest in the codebase
/// MUST use these factory methods instead of configuring requests manually.
enum OCRConfiguration {

    enum TextNormalizationProfile {
        case extractedDocument
        case authoredText
        /// One cell of a table, or one side of a key and value pair, from an extracted document.
        /// Every repair `extractedDocument` makes, without its last step, which removes a line
        /// that is only a page number or a page-reference cluster. That step is
        /// for a page's lines. A cell that holds only "34", "2024" or "SKU10293" is the cell's
        /// content, and through 5.6 it was emptied (measured 2026-10-10).
        case tableCell
    }

    // MARK: - Genuinely Universal Custom Words

    /// Words that appear across 3+ unrelated domains. These are mathematical,
    /// scientific, and structural — NOT domain-specific.
    /// Domain vocabulary is extracted dynamically from each document.
    nonisolated static let universalCustomWords: [String] = [
        // SI units & prefixes (ISO 80000)
        "kg", "g", "mg", "µg", "ng",
        "km", "m", "cm", "mm", "µm", "nm",
        "kL", "L", "mL", "µL", "dL",
        "kW", "W", "mW", "MW", "GW",
        "kWh", "MWh",
        "kHz", "Hz", "MHz", "GHz", "THz",
        "kPa", "MPa", "GPa", "Pa", "hPa",
        "kJ", "J", "MJ",
        "mol", "mmol", "µmol",
        "°C", "°F", "K",
        "dB", "dBm",
        "Ω", "kΩ", "MΩ",
        "V", "mV", "kV",
        "A", "mA", "µA",
        // Imperial (US/UK standard)
        "lb", "lbs", "oz", "fl",
        "gal", "qt", "pt",
        "ft", "in", "yd", "mi",
        "psi", "PSI",
        "hp", "HP",
        "mph", "fps",
        "BTU", "Btu",
        // Compound units
        "km/h", "m/s", "ft/s",
        "mg/dL", "mmol/L", "mEq/L",
        "kg/m³", "g/cm³",
        "N·m", "Nm", "ft-lb", "lb-ft",
        "rpm", "RPM",
        "ppm", "ppb",
        // Math & science symbols
        "±", "≤", "≥", "×", "÷", "≈", "≠", "∞",
        "²", "³", "⁻¹",
        "π", "Σ", "Δ", "α", "β", "γ", "λ", "µ", "σ", "θ", "φ",
        "pH",
        // Document structure (universal across all formatted docs)
        "N/A", "n/a", "TBD", "TBA",
        "No.", "Nos.", "Vol.", "Fig.", "Sec.", "Pg.",
        "vs.", "etc.", "i.e.", "e.g.", "approx.",
        "max", "min", "avg", "typ", "nom",
        "Qty", "Ref", "Rev", "Ver",
        // Safety / legal callouts (international standard labels)
        "CAUTION", "WARNING", "DANGER", "NOTE", "NOTICE", "IMPORTANT",
        // Data sizes
        "KB", "MB", "GB", "TB", "PB",
        "Kbps", "Mbps", "Gbps",
    ]

    // MARK: - Recognition Languages

    /// All languages Vision supports for text recognition, in priority order.
    /// Applied uniformly to every OCR request — no more fragmented lists.
    nonisolated static let recognitionLanguages: [String] = [
        "en-US", "en-GB",           // English (primary)
        "es-ES", "fr-FR", "de-DE",  // Romance / Germanic
        "it-IT", "pt-BR", "nl-NL",  // More European
        "pl-PL",                     // Slavic
        "ja-JP", "ko-KR",           // East Asian
        "zh-Hans", "zh-Hant",       // Chinese
    ]

    // MARK: - Factory Methods (Single Source of Truth)

    /// Narrow the recognition language list to the languages a document actually contains.
    ///
    /// The default list carries thirteen languages including four CJK variants, and every request
    /// received all of them alongside `automaticallyDetectsLanguage = true`.
    ///
    /// **The documented reason to narrow is accuracy, not speed.** Apple's header on
    /// `automaticallyDetectsLanguage` says the flag makes Vision "identify the script/langauge …
    /// and use the appropiate model for recognition and language correction", so it was already
    /// choosing a model — but then: "as the language correction cannot always guarantee the correct
    /// detection, it is advisable to set the languages, if you have domain knowledge of what
    /// language to expect." A wrong auto-detection applies language correction against the wrong
    /// lexicon, which damages text rather than merely slowing it down. During ingestion we do have
    /// the domain knowledge: the PDFKit text layer is already mined for custom words before Vision
    /// runs, and the same text identifies the language.
    ///
    /// There is very likely a speed benefit too — fewer candidates, and the per-request script
    /// detection no longer runs — but Apple does not quantify it and neither do we.
    ///
    /// **Returns `nil` whenever narrowing is not clearly safe**, and the caller then keeps the full
    /// list. The asymmetry is deliberate: narrowing wrongly costs recognition accuracy on text that
    /// can never be recovered, while keeping the full list only costs time. `nil` is returned when
    /// the primary detection is not confident, when the language is undetermined, and when the
    /// detected language is not one this list covers at all.
    ///
    /// - Parameter profile: from `LanguageDetectionService.analyzeDocument(_:)`.
    /// - Returns: a subset of `recognitionLanguages` in the same order, or `nil` to keep them all.
    nonisolated static func narrowedRecognitionLanguages(matching profile: DocumentLanguageProfile) -> [String]? {
        // A low-confidence primary means we do not actually have the domain knowledge Apple's
        // guidance is predicated on, so do not act as though we do.
        guard profile.primaryLanguage.isConfident else { return nil }

        // Include secondary languages generously. A document with any real amount of a second
        // language should keep that language's model; the saving comes from dropping the ten
        // that are not present at all, not from being strict about the eleventh.
        let candidates = profile.languages(above: 0.15)

        let prefixes = Set(candidates.compactMap { language -> String? in
            guard language.code != .undetermined else { return nil }
            return languagePrefix(language.code.rawValue)
        })
        guard !prefixes.isEmpty else { return nil }

        // Filter the curated list rather than synthesising codes, so the ordering, the regional
        // variants and the "what Vision actually accepts" question all stay answered in one place.
        // A prefix match keeps both scripts for Chinese, which is correct: the coarse detection
        // cannot tell Hans from Hant, and guessing wrong there is exactly the unrecoverable kind
        // of error this function refuses to make.
        let narrowed = recognitionLanguages.filter { prefixes.contains(languagePrefix($0)) }
        guard !narrowed.isEmpty else { return nil }
        // A detected language outside the curated list keeps Vision's own detection (5.8): narrowing turned automatic
        // detection off and dropped it, so an English and Japanese PDF read its Japanese at a character error rate of
        // 0.95 instead of 0.19, and an English and Arabic one its Arabic at 0.93 instead of 0.82 (measured 2026-11-08).
        let covered = Set(narrowed.map(languagePrefix))
        guard prefixes.isSubset(of: covered) else { return nil }

        return narrowed
    }

    /// The part of a language identifier before any region or script subtag: `en-GB` -> `en`,
    /// `zh-Hans` -> `zh`, `en` -> `en`.
    nonisolated private static func languagePrefix(_ identifier: String) -> String {
        String(identifier.prefix { $0 != "-" })
    }

    /// Configure a VNRecognizeTextRequest with maximum accuracy settings.
    /// Every VNRecognizeTextRequest in the codebase MUST go through this.
    ///
    /// - Parameters:
    ///   - customWords: Document-specific vocabulary (from `customWords(forDocumentText:)`)
    ///   - languages: The languages this document is known to contain, from
    ///     `recognitionLanguages(matching:)`. Pass `nil` — the default, and what every call site
    ///     outside PDF ingestion does — to keep the full list and let Vision detect.
    nonisolated static func configureRequest(
        _ request: VNRecognizeTextRequest,
        customWords: [String]? = nil,
        languages: [String]? = nil
    ) {
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        if let languages, !languages.isEmpty {
            // We know what to expect, so stop asking Vision to guess. Setting both an explicit list
            // and `automaticallyDetectsLanguage` asserts two contradictory things: auto-detection
            // exists for when the language is unknown, the list for when it is known.
            request.automaticallyDetectsLanguage = false
            request.recognitionLanguages = languages
        } else {
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = recognitionLanguages
        }

        request.minimumTextHeight = 0.0  // Detect ALL text including tiny footnotes
        request.customWords = customWords ?? universalCustomWords
    }

    // MARK: - Scripts Vision can read

    /// The scripts Vision's text recognition has a model for, as ISO 15924 codes, from the languages it lists for a
    /// request set up by `configureRequest` (revision 3, accurate). On macOS 27 that is Arab, Cyrl, Deva, Hans, Hant,
    /// Jpan, Kore, Latn and Thai: no Greek and no Hebrew (measured 2026-10-19). Asked once; that set is the fallback.
    nonisolated static let scriptsVisionCanRead: Set<String> = {
        // Stays on `VNRecognizeTextRequest` (5.7). Scanned pages are read by `RecognizeDocumentsRequest`
        // (`StructuredDocumentParser`); this is one of the older request's remaining uses, which move to Vision's Swift
        // `RecognizeTextRequest` together, checked against the OCR fixtures in IngestionFormatCoverageTests, not one
        // at a time (roadmap row "Vision: DataDetection results are computed and thrown away, and VisionKit is never
        // imported").
        let request = VNRecognizeTextRequest()
        configureRequest(request)
        let languages = (try? request.supportedRecognitionLanguages()) ?? []
        let scripts = Set(
            languages.compactMap {
                Locale.Language(identifier: Locale.Language(identifier: $0).maximalIdentifier).script?.identifier
            })
        return scripts.isEmpty ? ["Arab", "Cyrl", "Deva", "Hans", "Hant", "Jpan", "Kore", "Latn", "Thai"] : scripts
    }()

    /// The scripts of the letters `scriptsVisionCanRead` covers: Chinese is written in Han characters, Japanese in
    /// kana and kanji, Korean in hangul and hanja.
    nonisolated private static let letterScriptsVisionCanRead: Set<String> = Set(
        scriptsVisionCanRead.flatMap { script -> [String] in
            switch script {
            case "Hans", "Hant", "Hani": return ["Hani"]
            case "Jpan": return ["Hira", "Kana", "Hani"]
            case "Kore": return ["Hang", "Hani"]
            default: return [script]
            }
        })

    /// The ISO 15924 script of a letter, for the scripts Vision reads and the ones most often met that it does not;
    /// nil for any other.
    nonisolated private static func scriptCode(of scalar: Unicode.Scalar) -> String? {
        switch scalar.value {
        case 0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F, 0x1E00...0x1EFF, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
            return "Latn"
        case 0x0370...0x03FF, 0x1F00...0x1FFF: return "Grek"
        case 0x0400...0x052F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F: return "Cyrl"
        case 0x0530...0x058F: return "Armn"
        case 0x0590...0x05FF, 0xFB1D...0xFB4F: return "Hebr"
        case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return "Arab"
        case 0x0700...0x074F: return "Syrc"
        case 0x0780...0x07BF: return "Thaa"
        case 0x07C0...0x07FF: return "Nkoo"
        case 0x0900...0x097F, 0xA8E0...0xA8FF: return "Deva"
        case 0x0980...0x09FF: return "Beng"
        case 0x0B80...0x0BFF: return "Taml"
        case 0x0E00...0x0E7F: return "Thai"
        case 0x10A0...0x10FF, 0x1C90...0x1CBF, 0x2D00...0x2D2F: return "Geor"
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7AF, 0xD7B0...0xD7FF: return "Hang"
        case 0x3040...0x309F: return "Hira"
        case 0x30A0...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: return "Kana"
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F: return "Hani"
        default: return nil
        }
    }

    /// Whether Vision can read most of this text's letters, so that OCR of the page can check a PDF's text layer.
    /// False when most letters are in a script Vision has no model for, such as Greek or Hebrew: OCR of such a page
    /// gives other letters, and a correct text layer compared with it looks like a cipher. Text with fewer than 20
    /// letters counts as readable, so the check runs as before.
    nonisolated static func visionCanReadMostOf(_ text: String) -> Bool {
        var letters = 0
        var readable = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            letters += 1
            if let script = scriptCode(of: scalar), letterScriptsVisionCanRead.contains(script) { readable += 1 }
        }
        guard letters >= 20 else { return true }
        return readable * 2 >= letters
    }

    /// Whether at least half of a text's letters are in a script written right to left (Hebrew, Arabic, Syriac,
    /// Thaana, N'Ko). The spatial reading of a PDF page orders a line's words left to right, so such a page's text
    /// layer is taken as PDFKit gives it, which on macOS 27 is in reading order (measured 2026-10-19, a Hebrew page
    /// drawn with Core Text). Text with fewer than 20 letters counts as left to right.
    nonisolated static func isMostlyRightToLeft(_ text: String) -> Bool {
        var letters = 0
        var rightToLeft = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            letters += 1
            if let script = scriptCode(of: scalar), ["Hebr", "Arab", "Syrc", "Thaa", "Nkoo"].contains(script) {
                rightToLeft += 1
            }
        }
        guard letters >= 20 else { return false }
        return rightToLeft * 2 >= letters
    }

    // MARK: - Dynamic Vocabulary Extraction

    /// Extract domain-specific vocabulary from a document's raw text layer.
    /// The document teaches Vision what to look for — not the other way around.
    ///
    /// Called ONCE during ingestion, BEFORE Vision OCR runs.
    /// PDFKit gives us rough (possibly garbled) text. We extract:
    ///   - Acronyms (all-caps 2-8 chars)
    ///   - Alphanumeric codes (mixed letters+digits+hyphens)
    ///   - CamelCase/PascalCase words
    ///   - Technical compound terms (slashes, dots)
    ///   - Repeated capitalized bigrams (proper nouns, product names)
    ///
    /// - Parameter rawText: Text from PDFKit's native text layer (may be imperfect)
    /// - Returns: Up to 500 document-specific custom words
    static func extractDynamicVocabulary(from rawText: String) -> [String] {
        guard !rawText.isEmpty else { return [] }

        var vocabulary = Set<String>()

        let sampleText = String(rawText.prefix(50_000))
        let words = sampleText.components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }

        for word in words {
            guard word.count >= 2, word.count <= 40 else { continue }

            // Acronyms: 2-8 all-uppercase letters (TPMS, HVAC, CBC, DOHC)
            if word.count <= 8, word == word.uppercased(), word.allSatisfy({ $0.isLetter }) {
                vocabulary.insert(word)
                continue
            }

            // Alphanumeric codes: letters+digits mix (0W-20, A1C, R-134a)
            let hasDigit = word.contains(where: { $0.isNumber })
            let hasLetter = word.contains(where: { $0.isLetter })
            let hasHyphen = word.contains("-")
            if hasDigit && hasLetter {
                vocabulary.insert(word)
                continue
            }
            if hasHyphen && (hasDigit || hasLetter) && word.count >= 3 {
                vocabulary.insert(word)
                continue
            }

            // CamelCase / internal capitals (kWh, iPhone, mEq)
            if word.count >= 3 {
                let midChars = word.dropFirst().dropLast()
                if midChars.contains(where: { $0.isUppercase }) {
                    vocabulary.insert(word)
                    continue
                }
            }

            // Slash/dot compound terms (mg/dL, 3.5L, ft-lb)
            if word.contains("/") || (word.contains(".") && hasLetter) {
                vocabulary.insert(word)
                continue
            }

            // Low-vowel-ratio words: likely abbreviations (ctrl, mgmt, cfg)
            if word.count >= 4, word.allSatisfy({ $0.isLetter }) {
                let vowels = Set("aeiouAEIOU")
                let vowelRatio = Double(word.filter { vowels.contains($0) }.count) / Double(word.count)
                if vowelRatio < 0.2 {
                    vocabulary.insert(word)
                }
            }
        }

        // Repeated capitalized bigrams → proper nouns, product names
        let lines = sampleText.components(separatedBy: .newlines)
        var bigramCounts: [String: Int] = [:]
        for line in lines {
            let lineWords = line.components(separatedBy: .whitespaces)
                .map { $0.trimmingCharacters(in: .punctuationCharacters) }
                .filter { !$0.isEmpty }
            for i in 0..<max(0, lineWords.count - 1) {
                if let c1 = lineWords[i].first, let c2 = lineWords[i + 1].first,
                   c1.isUppercase, c2.isUppercase {
                    bigramCounts["\(lineWords[i]) \(lineWords[i + 1])", default: 0] += 1
                }
            }
        }
        for (bigram, count) in bigramCounts where count >= 2 {
            vocabulary.insert(bigram)
        }

        return Array(vocabulary.prefix(500))
    }

    /// Build final custom words: universal + document-specific dynamic vocabulary.
    static func customWords(forDocumentText documentText: String?) -> [String] {
        var words = universalCustomWords
        if let text = documentText, !text.isEmpty {
            let dynamic = extractDynamicVocabulary(from: text)
            let existing = Set(words)
            words.append(contentsOf: dynamic.filter { !existing.contains($0) })
        }
        return words
    }

    // MARK: - Post-OCR Garbage Text Detection

    /// Unicode scalar ranges for Cyrillic characters
    private static let cyrillicRange: ClosedRange<UInt32> = 0x0400...0x04FF
    private static let cyrillicSupplementRange: ClosedRange<UInt32> = 0x0500...0x052F

    nonisolated(unsafe) private static let languageRecognizer = NLLanguageRecognizer()
    nonisolated private static let languageRecognizerLock = NSLock()

    /// Detect document language using NLLanguageRecognizer.
    /// Returns whether the document is primarily a Latin-script language.
    /// This prevents garbage filters from destroying legitimate non-Latin documents.
    private static func detectDocumentLanguage(_ text: String) -> (isLatinScript: Bool, dominantLanguage: NLLanguage?) {
        // Use a sample to avoid processing huge texts
        let sample = String(text.prefix(2000))
        // One recognizer, reset for each text. A recognizer builds its language model the first
        // time it is given a string, which a sample of an import on 2026-10-09 put at about
        // 2.4 ms, and this is called for every label of every chunk: a new recognizer each time
        // was 14 s on the main actor for one 2 MB piece of a JSON Lines file. The lock is because
        // this is called from the main actor and from the concurrent pool.
        languageRecognizerLock.lock()
        languageRecognizer.reset()
        languageRecognizer.processString(sample)
        let detected = languageRecognizer.dominantLanguage
        languageRecognizerLock.unlock()

        guard let dominant = detected else {
            // Can't detect → assume Latin to enable garbage filtering (conservative)
            return (true, nil)
        }

        let isLatin = latinScriptLanguages.contains(dominant)
        return (isLatin, dominant)
    }

    /// Latin-script languages where Cyrillic/non-ASCII detection is valid
    private static let latinScriptLanguages: Set<NLLanguage> = [
        .english, .french, .german, .spanish, .portuguese,
        .italian, .dutch, .swedish, .danish, .norwegian,
        .finnish, .polish, .czech, .romanian, .hungarian,
        .turkish, .indonesian, .malay, .vietnamese,
        .catalan, .croatian, .slovak,
    ]

    /// Whether a line reads as a real language written in a non-Latin script: NLLanguageRecognizer's top guess for the
    /// line alone has at least 0.5 confidence and is not a Latin-script language (5.8). Lines of Greek, Hebrew, Arabic,
    /// Russian, Chinese, Japanese and Hindi inside an English document were deleted as misreads (measured 2026-11-08:
    /// nine of nine quotations, titles and names), because the rules below judged them by the document's script.
    private static func isCoherentNonLatinLine(_ line: String) -> Bool {
        languageRecognizerLock.lock()
        languageRecognizer.reset()
        languageRecognizer.processString(line)
        let top = languageRecognizer.languageHypotheses(withMaximum: 1).max { $0.value < $1.value }
        languageRecognizerLock.unlock()
        guard let top, top.value >= 0.5 else { return false }
        return !latinScriptLanguages.contains(top.key)
    }

    /// Check if a single line of OCR output is garbage.
    ///
    /// Garbage patterns from rotated/angled text in parts diagrams:
    ///   1. Cyrillic characters mixed with Latin (Vision misreads rotated Latin as Cyrillic)
    ///   2. Extremely low vowel ratio (consonant noise)
    ///   3. High non-ASCII ratio when document language is Latin
    ///   4. Very short "words" that are just character salad
    ///
    /// - Parameters:
    ///   - line: A single line of OCR text
    ///   - isLatinDocument: Whether the document is in a Latin-script language.
    ///     Rules 1, 2, 4 only fire for Latin-script documents to avoid destroying
    ///     Russian, Arabic, Chinese, etc.
    /// - Returns: true if the line appears to be garbage OCR output
    static func isGarbageText(_ line: String, isLatinDocument: Bool = true) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return false } // Too short to judge

        let scalars = trimmed.unicodeScalars

        // Count character categories
        var latinCount = 0
        var cyrillicCount = 0
        var digitCount = 0
        var asciiCount = 0
        var totalLetters = 0
        // Letters and numbers of every script, for rule 5. `totalLetters` counts ASCII and
        // Cyrillic letters only, which the script-mixing and vowel rules need. Rule 5 used it as
        // "alphanumeric", so a line of Greek, Chinese or Arabic counted as all symbols and was
        // deleted (measured 2026-10-10: four of four lines of a Greek page).
        var anyScriptAlphanumericCount = 0

        for scalar in scalars {
            let value = scalar.value
            if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                anyScriptAlphanumericCount += 1
            }
            if (0x0041...0x005A).contains(value) || (0x0061...0x007A).contains(value) {
                latinCount += 1
                asciiCount += 1
                totalLetters += 1
            } else if cyrillicRange.contains(value) || cyrillicSupplementRange.contains(value) {
                cyrillicCount += 1
                totalLetters += 1
            } else if (0x0030...0x0039).contains(value) {
                digitCount += 1
                asciiCount += 1
            } else if value < 0x0080 {
                asciiCount += 1
            }
        }

        let totalChars = scalars.count

        // === LATIN-SCRIPT-ONLY RULES ===
        // These rules detect Vision misreads where Latin is confused with Cyrillic.
        // They MUST NOT fire for legitimate Russian, Ukrainian, etc. documents.
        if isLatinDocument {
            // Rule 1: Cyrillic and Latin letters inside one word = Vision misread rotated text ("Сатеgоrу"). A line
            // with Russian words beside English ones ("Война и мир (War and Peace)") is not a misread (5.8).
            if cyrillicCount > 0 && latinCount > 0 {
                let cyrillicRatio = Double(cyrillicCount) / Double(totalChars)
                let mixesInsideAWord = trimmed.split(whereSeparator: { !$0.isLetter }).contains { word in
                    let scalars = word.unicodeScalars
                    let hasLatin = scalars.contains { (0x0041...0x005A).contains($0.value) || (0x0061...0x007A).contains($0.value) }
                    let hasCyrillic = scalars.contains { cyrillicRange.contains($0.value) || cyrillicSupplementRange.contains($0.value) }
                    return hasLatin && hasCyrillic
                }
                if cyrillicRatio > 0.10 && mixesInsideAWord {
                    return true
                }
            }

            // Rules 2 and 4 spare a line that reads as a real non-Latin language (5.8, `isCoherentNonLatinLine`).
            let nonAsciiRatio = 1.0 - (Double(asciiCount) / Double(totalChars))
            let suspicious = (cyrillicCount > 3 && latinCount == 0 && digitCount == 0) || (nonAsciiRatio > 0.40 && totalChars > 8)
            if suspicious && !isCoherentNonLatinLine(trimmed) {
                // Rule 2: Purely Cyrillic block in a Latin document = misread
                // Rule 4: High non-ASCII ratio in a Latin document
                return true
            }
        }

        // === UNIVERSAL RULES (apply to ALL languages) ===

        // Rule 3: Very low vowel ratio for text with enough letters
        // This detects consonant noise from truly garbled OCR regardless of script
        if totalLetters >= 8 {
            // Expanded vowel set covering multiple scripts
            let vowels = Set<Character>([
                "a", "e", "i", "o", "u", "A", "E", "I", "O", "U",           // Latin
                "а", "е", "и", "о", "у", "э", "ю", "я", "ё",               // Cyrillic lower
                "А", "Е", "И", "О", "У", "Э", "Ю", "Я", "Ё",               // Cyrillic upper
                "ä", "ö", "ü", "à", "è", "ì", "ò", "ù", "é", "ê", "î",     // Extended Latin
                "â", "ô", "á", "í", "ó", "ú", "å", "ø", "æ"                // Nordic/Portuguese
            ])
            let vowelCount = trimmed.filter { vowels.contains($0) }.count
            let vowelRatio = Double(vowelCount) / Double(totalLetters)
            // A line of short all-capital words is a list of abbreviations ("HBV HCV HPV CMV"), not noise (2026-12-24).
            let words = trimmed.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            let isAbbreviationList = words.count >= 2 && words.allSatisfy { word in
                word.count <= 5 && word.allSatisfy { $0.isNumber || $0.isUppercase }
            }
            if vowelRatio < 0.03 && !isAbbreviationList {
                return true // Almost no vowels = consonant noise
            }
        }

        // Rule 5: Excessive punctuation/symbols (>60% non-alphanumeric in a long string)
        let alphanumCount = max(totalLetters + digitCount, anyScriptAlphanumericCount)
        if totalChars > 10 && Double(alphanumCount) / Double(totalChars) < 0.35 {
            return true
        }

        // Rule 6: NLLanguageRecognizer nonsense detection
        // Text that passes all character-level checks but forms no recognizable language.
        // Catches reversed/scrambled text from font encoding errors that PHASE -1
        // Jaccard missed (e.g., only a few pages affected in an otherwise good document).
        // Only applies to lines with enough text to judge (>=15 letters) and only
        // for Latin documents (CJK/Arabic have different tokenization).
        if isLatinDocument && totalLetters >= 15 {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(trimmed)
            let hypotheses = recognizer.languageHypotheses(withMaximum: 1)
            let topConfidence = hypotheses.values.max() ?? 0
            // If NLLanguageRecognizer can't identify ANY language with >20% confidence,
            // this is likely garbled text. Real English text scores >0.8.
            // Threshold of 0.2 is very conservative — only catches true nonsense.
            if topConfidence < 0.2 {
                return true
            }
        }

        return false
    }

    /// Filter garbage lines from OCR output while preserving valid text.
    /// Uses NLLanguageRecognizer to detect document language before filtering,
    /// preventing destruction of legitimate non-Latin documents.
    ///
    /// - Parameters:
    ///   - text: Raw OCR text (may contain garbage)
    ///   - revertIfTooAggressive: When true, restore the original text if more than
    ///     80% of substantive lines are removed. Page-scoped PDF cleanup can disable
    ///     this so obviously corrupted native-text pages do not leak through unchanged.
    /// - Returns: Cleaned text with garbage lines removed, and count of removed lines
    static func filterGarbageText(
        _ text: String,
        revertIfTooAggressive: Bool = true
    ) -> (cleaned: String, removedCount: Int) {
        // LANGUAGE AWARENESS: Detect if this is a Latin-script document
        // If it's Russian, Arabic, Chinese, etc. — skip Latin-specific rules
        let (isLatinScript, detectedLang) = detectDocumentLanguage(text)
        if !isLatinScript, let lang = detectedLang {
            Log.info("[OCR] Non-Latin document detected (\(lang.rawValue)) — using language-safe garbage filter", category: .ingestion)
        }

        let lines = text.components(separatedBy: .newlines)
        var kept: [String] = []
        var removedCount = 0

        for rawLine in lines {
            // Unmapped glyphs are taken out before a line is judged, so the real letters beside a run of them are kept
            // (5.9: "멸균" followed by fifteen U+FFFD read as 2 of 17 letters and the whole line was deleted).
            let line = TextLayerRepair.repair(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

            // Keep empty lines (preserve paragraph structure)
            if trimmed.isEmpty {
                kept.append(line)
                continue
            }

            // Keep lines that are just numbers or short codes (model numbers, page numbers)
            if trimmed.count <= 3 {
                kept.append(line)
                continue
            }

            // Check for garbage using language-aware rules
            if isGarbageText(trimmed, isLatinDocument: isLatinScript) {
                removedCount += 1
                continue
            }

            kept.append(line)
        }

        // If we removed more than 80% of substantive lines, the filtering was too aggressive
        // — return original text rather than empty to avoid silent data loss
        let substantiveLines = lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if substantiveLines.count > 3 && removedCount > (substantiveLines.count * 4 / 5) {
            if revertIfTooAggressive {
                Log.warning("[OCR] Garbage filter removed \(removedCount)/\(substantiveLines.count) lines — too aggressive, keeping original", category: .ingestion)
                return (text, 0)
            } else {
                Log.warning("[OCR] Garbage filter removed \(removedCount)/\(substantiveLines.count) lines — keeping aggressive cleanup for page-scoped extraction", category: .ingestion)
            }
        }

        return (kept.joined(separator: "\n"), removedCount)
    }

    // MARK: - Universal Text Normalization

    /// Normalizes extracted text for clean chunking and embedding.
    /// Runs on ALL extracted text (both PDFKit and OCR) to fix:
    /// - Unicode compatibility forms (ligatures ﬁ→fi, ﬂ→fl, ﬀ→ff, etc.)
    /// - Broken hyphens at line breaks (speci-\nfication → specification)
    /// - Curly/smart quotes → straight quotes
    /// - Zero-width characters that break tokenization
    /// - Multi-space column alignment artifacts
    /// - Stray control characters
    ///
    /// This is the normalization gate between raw extraction and the
    /// chunking/embedding pipeline. OCR/PDF-derived content uses the full
    /// repair pipeline; authored text files use a conservative profile that
    /// avoids content-mutating OCR repairs.
    /// Superscript runs as "^" and subscript runs as "_" followed by their plain characters ("10³" → "10^3",
    /// "H₂O" → "H_2O"), so compatibility normalization cannot fuse them into the number before them (5.8). A fraction
    /// gets a space after its whole number, ™ and ℠ are written "(TM)" and "(SM)", and "25 ºC" gets a degree sign:
    /// "1½" was stored as "11/2", "Tylenol™" as "TylenolTM" and "25 ºC" as "25 oC" (2026-12-24).
    nonisolated static func markingScriptsAndFractions(_ text: String) -> String {
        let superscripts: [Character: Character] = [
            "\u{2070}": "0", "\u{00B9}": "1", "\u{00B2}": "2", "\u{00B3}": "3", "\u{2074}": "4", "\u{2075}": "5",
            "\u{2076}": "6", "\u{2077}": "7", "\u{2078}": "8", "\u{2079}": "9", "\u{207A}": "+", "\u{207B}": "-",
            "\u{207F}": "n",
        ]
        let subscripts: [Character: Character] = [
            "\u{2080}": "0", "\u{2081}": "1", "\u{2082}": "2", "\u{2083}": "3", "\u{2084}": "4", "\u{2085}": "5",
            "\u{2086}": "6", "\u{2087}": "7", "\u{2088}": "8", "\u{2089}": "9", "\u{208A}": "+", "\u{208B}": "-",
        ]
        func isFraction(_ value: UInt32) -> Bool {
            (0x00BC...0x00BE).contains(value) || (0x2150...0x215F).contains(value) || value == 0x2189
        }
        guard text.contains(where: { character in
            if superscripts[character] != nil || subscripts[character] != nil { return true }
            guard let value = character.unicodeScalars.first?.value else { return false }
            return isFraction(value) || value == 0x2122 || value == 0x2120 || value == 0x00BA
        }) else { return text }
        let source = text.replacingOccurrences(
            of: #"(\d[ \u00A0]?)\u00BA(?=[CF](?!\p{L}))"#, with: "$1\u{00B0}", options: .regularExpression)
        var out = ""
        var mode: Character? = nil
        var followsMark = false
        for character in source {
            if let plain = superscripts[character] {
                if mode != "^" { out.append("^"); mode = "^" }
                out.append(plain)
                followsMark = false
                continue
            }
            if let plain = subscripts[character] {
                if mode != "_" { out.append("_"); mode = "_" }
                out.append(plain)
                followsMark = false
                continue
            }
            mode = nil
            let value = character.unicodeScalars.first?.value ?? 0
            if value == 0x2122 || value == 0x2120 {
                if let last = out.last, !last.isWhitespace { out.append(" ") }
                out.append(value == 0x2122 ? "(TM)" : "(SM)")
                followsMark = true
                continue
            }
            if followsMark, character.isLetter || character.isNumber {
                out.append(" ")
            } else if isFraction(value), out.last?.isWholeNumber == true {
                out.append(" ")
            }
            followsMark = false
            out.append(character)
        }
        return out
    }

    nonisolated static func normalizeExtractedText(
        _ text: String,
        profile: TextNormalizationProfile = .extractedDocument,
        edgeLines: (head: Int, tail: Int) = (2, 2)
    ) -> String {
        guard !text.isEmpty else { return text }

        let repairsExtraction: Bool
        let stripsPageNoise: Bool
        switch profile {
        case .extractedDocument:
            repairsExtraction = true
            stripsPageNoise = true
        case .tableCell:
            repairsExtraction = true
            stripsPageNoise = false
        case .authoredText:
            repairsExtraction = false
            stripsPageNoise = false
        }

        // 0. A text layer's unmapped glyphs (U+FFFD, private use) are removed and text drawn twice for bold is collapsed
        //    (5.9, `TextLayerRepair`).
        let repairedText = repairsExtraction ? TextLayerRepair.repair(text) : text

        // 1. Unicode NFKC: decomposes compatibility forms + recomposes canonical.
        //    Fixes ligatures (ﬁ→fi), fullwidth chars (Ａ→A), etc. Superscripts and subscripts are written as "^" and "_"
        //    first (5.8): NFKC turns "10³" into "103", "x10⁹/L" into "x109/L" and a footnote marker "250¹" into "2501",
        //    each a different number. A soft hyphen at a line end joins the word before it is removed.
        var result = Self.markingScriptsAndFractions(repairedText).precomposedStringWithCompatibilityMapping  // NFKC
        result = result.replacingOccurrences(of: "\u{2044}", with: "/")
        result = result.replacingOccurrences(of: #"\u00AD[ \t]*\n[ \t]*"#, with: "", options: .regularExpression)

        // 2. Remove zero-width characters that break BertTokenizer
        let zeroWidthChars: [Character] = [
            "\u{200B}",  // Zero-width space
            "\u{200C}",  // Zero-width non-joiner
            "\u{200D}",  // Zero-width joiner
            "\u{FEFF}",  // BOM / zero-width no-break space
            "\u{00AD}",  // Soft hyphen
        ]
        result = String(result.filter { !zeroWidthChars.contains($0) })

        // 3. Repair broken hyphens at line breaks: "speci-\nfication" → "specification"
        //    Only joins when the hyphen is followed by a newline + lowercase letter,
        //    which is the universal pattern for word-wrap hyphenation.
        //    Preserves intentional hyphens like "self-contained" (no newline).
        result = result.replacingOccurrences(
            of: #"(\p{L})\-\s*\n\s*(\p{Ll})"#,
            with: "$1$2",
            options: .regularExpression
        )

        // 4. Smart/curly quotes → straight (prevents tokenizer confusion)
        let quoteMap: [Character: Character] = [
            "\u{2018}": "'",   // Left single
            "\u{2019}": "'",   // Right single / apostrophe
            "\u{201C}": "\"", // Left double
            "\u{201D}": "\"", // Right double
            "\u{2032}": "'",   // Prime
            "\u{2033}": "\"", // Double prime
            "\u{00AB}": "\"", // «
            "\u{00BB}": "\"", // »
        ]
        result = String(result.map { quoteMap[$0] ?? $0 })

        // 5. Normalize dashes: em-dash / en-dash → standard hyphen-minus
        //    when surrounded by alphanumeric (spec values like "0W-20")
        //    Keep em-dashes in prose (they'll have spaces around them)
        //    NOTE: Raw strings (#"..."#) require \x{HHHH} for ICU regex, NOT \u{HHHH}
        result = result.replacingOccurrences(
            of: #"([A-Za-z0-9])\x{2013}([A-Za-z0-9])"#,
            with: "$1-$2",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"([A-Za-z0-9])\x{2014}([A-Za-z0-9])"#,
            with: "$1-$2",
            options: .regularExpression
        )

        if repairsExtraction {
            // 6. Collapse multi-space runs (from column alignment, OCR spacing)
            //    but preserve single newlines (paragraph structure)
            result = result.replacingOccurrences(
                of: #"[^\S\n]{2,}"#,
                with: " ",
                options: .regularExpression
            )
        }

        // 7. Normalize line endings: \r\n → \n, standalone \r → \n
        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        result = result.replacingOccurrences(of: "\r", with: "\n")

        if repairsExtraction {
            // 8. Collapse 3+ consecutive blank lines into 2 (preserve paragraph gaps)
            result = result.replacingOccurrences(
                of: #"\n{3,}"#,
                with: "\n\n",
                options: .regularExpression
            )
        }

        // 9. Remove stray control characters (C0/C1) except tab and newline
        result = String(result.unicodeScalars.filter { scalar in
            let v = scalar.value
            if v == 0x09 || v == 0x0A { return true }  // Keep tab, newline
            if v < 0x20 { return false }                // Remove C0 controls
            if (0x7F...0x9F).contains(v) { return false } // Remove DEL + C1 controls
            return true
        }.map { Character($0) })

        if repairsExtraction {
            // 10. Replace CJK bullet artifacts in Latin-dominant text
            //     Many PDFs from Asian publishers (Kia, Hyundai, etc.) encode bullet
            //     point glyphs as CJK ideographs in the text layer. PDFKit faithfully
            //     extracts them (e.g. 僅 U+50C5 instead of •). Replace isolated CJK
            //     chars at line starts with standard bullets when the document is
            //     predominantly Latin script.
            result = replaceCJKBulletArtifacts(result)

            // 11. Repair systematic ll-ligature encoding errors
            //     Some PDF fonts map the "ll" ligature to a single "l" in their
            //     ToUnicode table. PDFKit extracts "wil" instead of "will", "al"
            //     instead of "all", etc. Detect the pattern and repair using a
            //     curated word list where single-l is NEVER valid English.
            result = repairLLLigature(result)

            // 12. Miscellaneous symbol normalization
            //     Japanese long vowel mark ー (U+30FC) misread as dash, only between Latin letters or digits: inside
            //     Japanese it is part of the word, and コンピューター was stored as コンピュ-タ- (2026-12-24)
            //     CJK numeral 一 (U+4E00) used as horizontal line
            result = result.replacingOccurrences(
                of: #"(?<=[A-Za-z0-9])\x{30FC}(?=[A-Za-z0-9])"#,
                with: "-",
                options: .regularExpression
            )
            // Only replace 一 when surrounded by digits (used as dash in "2一8" → "2-8")
            //     NOTE: Raw strings (#"..."#) require \x{HHHH} for ICU regex, NOT \u{HHHH}
            result = result.replacingOccurrences(
                of: #"(\d)\x{4E00}(\d)"#,
                with: "$1-$2",
                options: .regularExpression
            )

            // 13. Strip document noise artifacts
            //     Removes lines that are ONLY orphan page numbers
            //     or cross-reference page clusters. These are structural PDF artifacts
            //     that waste chunk token budget and pollute BM25/vector search.
            if stripsPageNoise {
                result = stripDocumentNoise(result, edgeLines: edgeLines)
            }
        }

        return result
    }

    // MARK: - CJK Bullet Artifact Replacement

    /// Replaces isolated CJK ideographs used as bullet markers in Latin-dominant text.
    /// Only triggers when >85% of the text is Latin/ASCII — safe for actual CJK documents.
    private nonisolated static func replaceCJKBulletArtifacts(_ text: String) -> String {
        // Quick exit: if text is short, skip analysis
        guard text.count > 200 else { return text }

        // Check if text is predominantly Latin
        let sampleSize = min(text.count, 3000)
        let sample = String(text.prefix(sampleSize))
        let sampleScalars = sample.unicodeScalars
        let totalScalars = sampleScalars.count
        guard totalScalars > 0 else { return text }

        let latinAndCommonCount = sampleScalars.filter { scalar in
            let v = scalar.value
            // Latin, Latin Extended, digits, ASCII punctuation, whitespace
            return v < 0x0250 || (0x2000...0x206F).contains(v) ||  // General Punctuation
                   CharacterSet.whitespaces.contains(scalar) ||
                   CharacterSet.decimalDigits.contains(scalar)
        }.count

        let latinRatio = Double(latinAndCommonCount) / Double(totalScalars)
        guard latinRatio > 0.85 else { return text }  // Not Latin-dominant, leave as-is

        // Replace CJK ideographs at line starts used as bullet points:
        // Pattern: start-of-line + optional whitespace + single CJK char + optional whitespace + Latin letter
        // CJK Unified Ideographs: U+4E00-U+9FFF, Extension A: U+3400-U+4DBF
        // NOTE: Raw strings (#"..."#) require \x{HHHH} for ICU regex, NOT \u{HHHH}
        //       Swift does NOT process \u{} escapes in raw strings — they pass as literal text.
        //       ICU regex only understands \x{HHHH} (with braces) or \uHHHH (no braces).
        var result = text
        // Case 1: CJK char + space(s) + Latin letter (most common: "僅 Tighten")
        result = result.replacingOccurrences(
            of: #"(?:^|\n)([ \t]*)[\x{4E00}-\x{9FFF}\x{3400}-\x{4DBF}]\s+(?=[A-Za-z])"#,
            with: "\n$1- ",
            options: .regularExpression
        )
        // Case 2: CJK char immediately followed by Latin letter, no space ("僅How")
        result = result.replacingOccurrences(
            of: #"(?:^|\n)([ \t]*)[\x{4E00}-\x{9FFF}\x{3400}-\x{4DBF}](?=[A-Za-z])"#,
            with: "\n$1- ",
            options: .regularExpression
        )

        // Also replace isolated CJK chars used inline as separators (rare but seen)
        // Only when surrounded by Latin text on both sides
        result = result.replacingOccurrences(
            of: #"([a-zA-Z.,;:!?)\]]) [\x{4E00}-\x{9FFF}] ([A-Za-z])"#,
            with: "$1 - $2",
            options: .regularExpression
        )

        return result
    }

    // MARK: - LL-Ligature Repair

    /// Detects and repairs systematic "ll" → "l" font encoding errors.
    ///
    /// Many PDF generators (especially Asian publishing tools) use fonts where
    /// the "ll" ligature glyph maps to a single "l" in the ToUnicode table.
    /// PDFKit faithfully extracts this, producing "wil" instead of "will",
    /// "colision" instead of "collision", etc.
    ///
    /// This method first DETECTS the pattern (requiring ≥3 unambiguous indicators),
    /// then applies a curated word list where single-l is NEVER a valid English word.
    nonisolated static func repairLLLigature(_ text: String) -> String {
        guard text.count > 100 else { return text }

        // Phase 1: Detect if document has the systematic ll→l issue
        // These words/stems are NEVER valid English with single-l
        let indicators: [(pattern: String, weight: Int)] = [
            (#"\bwil\b"#, 2),          // "wil" is never valid (will)
            (#"\balow"#, 2),           // "alow" is never valid (allow)
            (#"\bfolow"#, 2),          // "folow" is never valid (follow)
            (#"\binstal(?!l)"#, 1),    // "instal" without ll (install)
            (#"\bilustr"#, 2),         // "ilustr" is never valid (illustr)
            (#"\boveral\b"#, 1),       // "overal" is never valid (overall)
            (#"\bcolision"#, 2),       // "colision" is never valid (collision)
            (#"\bsmal\b"#, 1),         // "smal" is never valid (small)
            (#"\bfinaly\b"#, 1),       // adverb suffix
        ]

        var score = 0
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        for (pattern, weight) in indicators {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let matches = regex.numberOfMatches(in: text, range: fullRange)
            score += matches * weight
            if score >= 5 { break }  // Early exit once confident
        }

        // Need strong evidence (≥5 weighted score) to avoid false positives
        guard score >= 5 else { return text }
        // The word lists below are English. "wil", "wel", "overal" and "tal" are correct words in Dutch and Spanish,
        // which this rewrote as "will", "well", "overall" and "tall" (2026-12-24).
        languageRecognizerLock.lock()
        languageRecognizer.reset()
        languageRecognizer.processString(String(text.prefix(2000)))
        let dominant = languageRecognizer.dominantLanguage
        languageRecognizerLock.unlock()
        guard dominant == .english else { return text }

        var result = text

        // Phase 2a: Whole-word replacements (highest confidence)
        let wholeWordFixes: [(wrong: String, right: String)] = [
            ("wil", "will"),
            ("wel", "well"),
            // "tel" is not repaired: it is the usual abbreviation of telephone ("Tel: 555" read "Tell: 555").
            ("sel", "sell"),
            ("bel", "bell"),     // standalone "bel" (unit) extremely rare in general text
            ("cel", "cell"),
            ("fel", "fell"),
            ("shal", "shall"),
            ("stil", "still"),
            ("smal", "small"),
            ("spil", "spill"),
            ("skil", "skill"),
            ("pul", "pull"),     // "pul" is not a standard word
            ("ful", "full"),     // standalone "ful" is not valid
            ("tal", "tall"),
            ("wal", "wall"),
            ("rol", "roll"),
            ("fil", "fill"),     // standalone "fil" is not standard
            ("bul", "bull"),
            ("hil", "hill"),
            ("kil", "kill"),
            ("dril", "drill"),
            ("gril", "grill"),
            ("spel", "spell"),
            ("dwel", "dwell"),
            ("swel", "swell"),
            ("smel", "smell"),
            ("shel", "shell"),
            ("colar", "collar"),  // "colar" is never valid
            ("instal", "install"),
        ]

        for fix in wholeWordFixes {
            // Case-sensitive whole-word replacement
            result = result.replacingOccurrences(
                of: "\\b\(fix.wrong)\\b",
                with: fix.right,
                options: .regularExpression
            )
            // Capitalized variant (sentence start)
            let capWrong = fix.wrong.prefix(1).uppercased() + fix.wrong.dropFirst()
            let capRight = fix.right.prefix(1).uppercased() + fix.right.dropFirst()
            result = result.replacingOccurrences(
                of: "\\b\(capWrong)\\b",
                with: capRight,
                options: .regularExpression
            )
        }

        // Removed 2026-11-08 (extraction audit), because each wrong form is itself a word and so the repair changed
        // correct text in any document that tripped the detector: "mil" (a unit), "filing", "paroling", "poling",
        // "staling", and the stem "paral" ("paralysis" became "parallysis", "paralegal" "parallegal"; "paralel" stays).
        // Phase 2b: Stem replacements (prefix match, covers all inflections)
        // e.g., "alow" matches "alowed", "alowing", "alowance"
        let stemFixes: [(wrong: String, right: String)] = [
            ("alow", "allow"),
            ("folow", "follow"),
            ("ilustr", "illustr"),
            ("colision", "collision"),
            ("colect", "collect"),
            ("colaps", "collaps"),
            ("colabor", "collabor"),
            ("colater", "collater"),
            ("milion", "million"),
            ("bilion", "billion"),
            ("galery", "gallery"),
            ("galer", "galler"),
            ("paralel", "parallel"),
            ("inteligent", "intelligent"),
            ("inteligenc", "intelligenc"),
            ("celing", "ceiling"),
            ("excelent", "excellent"),
            ("cancelation", "cancellation"),
            ("fufilment", "fulfillment"),
            ("fulfilment", "fulfillment"),  // British variant
            ("enrolment", "enrollment"),
            ("metalic", "metallic"),
            ("crystaline", "crystalline"),
            ("sateite", "satellite"),
            ("apeling", "appealing"),
            ("balast", "ballast"),
            ("baloon", "balloon"),
            ("bulet", "bullet"),
            ("chaleng", "challeng"),
            ("compeling", "compelling"),
            ("controling", "controlling"),
            ("controled", "controlled"),
            ("controler", "controller"),
            ("counseling", "counselling"),
            ("counselor", "counsellor"),
            ("dweling", "dwelling"),
            ("exeling", "excelling"),
            ("fueling", "fuelling"),
            ("griling", "grilling"),
            ("halway", "hallway"),
            ("ilegal", "illegal"),
            ("ilicit", "illicit"),
            ("iluminate", "illuminate"),
            ("ilusion", "illusion"),
            ("ilustrate", "illustrate"),
            ("instaling", "installing"),
            ("instaled", "installed"),
            ("instalation", "installation"),
            ("kiling", "killing"),
            ("meling", "melling"),
            ("polut", "pollut"),
            ("puling", "pulling"),
            ("recaling", "recalling"),
            ("repeling", "repelling"),
            ("roling", "rolling"),
            ("seling", "selling"),
            ("sheling", "shelling"),
            ("skiling", "skilling"),
            ("smeling", "smelling"),
            ("speling", "spelling"),
            ("spiling", "spilling"),
            ("sweling", "swelling"),
            ("teling", "telling"),
            ("thril", "thrill"),
            ("yelow", "yellow"),
            ("vilage", "village"),
            ("rolover", "rollover"),
            ("spilage", "spillage"),
            ("colarbone", "collarbone"),
            ("reinstal", "reinstall"),
            ("uninstal", "uninstall"),
            ("preinstal", "preinstall"),
            ("basebal", "baseball"),
            ("basketbal", "basketball"),
            ("footbal", "football"),
            ("softbal", "softball"),
            ("voleybal", "volleyball"),
            ("firewal", "firewall"),
            ("downhil", "downhill"),
            ("uphil", "uphill"),
            ("alocat", "allocat"),
            ("aply", "apply"),      // stem covers "aplying", "aplied"
            ("apeal", "appeal"),
            ("balad", "ballad"),
            ("balet", "ballet"),
            ("beliger", "belliger"),
            ("bilard", "billiard"),
            ("bulit", "bullet"),     // alternate of "bulet"
            ("caling", "calling"),
            ("caterpil", "caterpill"),
            ("chily", "chilly"),
            ("colar", "collar"),
            ("galop", "gallop"),
            ("gorila", "gorilla"),
            ("guerilar", "guerillar"),
            ("halucin", "hallucin"),
            ("miscel", "miscell"),
            ("rebelio", "rebellio"),
            ("surveilance", "surveillance"),
            ("vanila", "vanilla"),
            ("vilain", "villain"),
            ("walboard", "wallboard"),
            ("walet", "wallet"),
            ("walpaper", "wallpaper"),
        ]

        for fix in stemFixes {
            // Case-insensitive stem replacement
            // Negative lookahead (?!l) prevents double-fixing "install" → "installl"
            result = result.replacingOccurrences(
                of: "(?i)\\b\(fix.wrong)(?!l)",
                with: fix.right,
                options: .regularExpression
            )
        }

        // Phase 2c: Adverb -aly → -ally (covers dozens of words at once)
        // "carefuly" → "carefully", "especialy" → "especially", etc.
        // Exclude "anomaly" (the only common English word ending in -aly)
        result = result.replacingOccurrences(
            of: #"(?i)(?<!anom)(\w{3,})aly\b"#,
            with: "$1ally",
            options: .regularExpression
        )

        // Phase 2d: "al" → "all" when lowercase before lowercase word
        // "al rights" → "all rights", "al passengers" → "all passengers"
        // Safe because lowercase "al" before a lowercase word is almost never a name
        result = result.replacingOccurrences(
            of: #"(?<![A-Za-z])(?<!et )al (?=[a-z])"#,  // not "et al" (5.8)
            with: "all ",
            options: .regularExpression
        )

        // Also fix "Al " at very start of sentence before common determiners/prepositions
        // that would make no sense as a name: "Al rights reserved" → "All rights reserved"
        result = result.replacingOccurrences(
            of: #"(?:^|\n)Al (?=rights|information|options|variants|types|passengers|occupants|vehicles|vehicle|seat|seats|of|the|that|those|these|other|children|under|data|ages|new|models|doors|windows|features|functions|controls|settings|items|components|parts|instructions)"#,
            with: "All ",
            options: .regularExpression
        )

        // Phase 2e: "overal" at word boundary → "overall"
        result = result.replacingOccurrences(
            of: #"(?i)\boveral\b"#,
            with: "overall",
            options: .regularExpression
        )

        return result
    }

    // MARK: - Document Noise Stripping

    /// Removes lines that consist solely of structural PDF artifacts:
    /// orphan page numbers and cross-reference page clusters. These waste
    /// chunk token budget and pollute BM25/vector search with non-content tokens.
    ///
    /// Only removes entire lines — never modifies partial lines. This ensures
    /// no real content is accidentally stripped.
    /// The indexes of lines at a page's edge: the first and last two non-empty lines of the text and of each page
    /// marked inside it ("--- Page N ---" or a form feed), where page numbers and running references are printed.
    /// A text that is one part of a page gives how many of its lines are at the page's edge (`pageEdgeLineCounts`).
    nonisolated static func pageEdgeLineIndexes(_ lines: [String], head: Int = 2, tail: Int = 2) -> Set<Int> {
        var edges = Set<Int>()
        var segment: [Int] = []
        func close() {
            edges.formUnion(segment.prefix(head))
            edges.formUnion(segment.suffix(tail))
            segment.removeAll()
        }
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("\u{000C}") || trimmed.range(of: #"^-{2,}\s*Page \d+\s*-{2,}$"#, options: .regularExpression) != nil {
                close()
                continue
            }
            if !trimmed.isEmpty { segment.append(index) }
        }
        close()
        return edges
    }

    /// For the parts of one page in order: how many of each part's first and last lines are among the page's own first
    /// and last two. Judged by itself a one-line part was all edge, so a "4821" printed alone in the middle of a page
    /// was removed as a page number (2026-12-24).
    nonisolated static func pageEdgeLineCounts(ofParts parts: [String]) -> [(head: Int, tail: Int)] {
        let counts = parts.map { part in
            part.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        }
        var after = counts.reduce(0, +)
        var before = 0
        return counts.map { count in
            after -= count
            defer { before += count }
            return (head: max(0, 2 - before), tail: max(0, 2 - after))
        }
    }

    private nonisolated static func stripDocumentNoise(_ text: String, edgeLines: (head: Int, tail: Int)) -> String {
        let lines = text.components(separatedBy: "\n")
        // Page numbers and running references are only removed at a page's edge (5.8): anywhere else a line that is
        // only "120", "120 80", "1-2" or "4-38" is usually a table cell PDFKit printed on its own line.
        let edges = pageEdgeLineIndexes(lines, head: edgeLines.head, tail: edgeLines.tail)
        let cleaned = lines.enumerated().compactMap { index, line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Preserve blank lines (paragraph structure matters for chunking)
            guard !trimmed.isEmpty else { return line }

            // 1. A code alone on its line stays. Figure codes ("ONQ5011001N") were removed here, and with them any
            //    serial, VIN, invoice or trial number printed on its own line: they look the same (2026-12-24).

            // 2. Remove orphan compound page number annotations at a page's edge
            //    "2 2", "3 - 5", "2-", "2 — 7", standalone "42"
            if edges.contains(index), isOrphanPageAnnotation(trimmed) { return nil }

            // 3. Remove standalone cross-reference page clusters at a page's edge
            //    "4-38", "4-93, 8-54", "8-29, 9-6"
            if edges.contains(index), isCrossReferenceCluster(trimmed) { return nil }

            // 4. Clean TOC leader dots (reformat, don't remove)
            //    "Fuel requirements .........  1-2" → "Fuel requirements 1-2"
            // Leaders are four or more dots, spaced or not; an ellipsis ("[...]", "and so on...") is text and stays
            // (5.8: every "..." was replaced by a space, olmOCR-Bench multi_column, 2026-11-08).
            if trimmed.range(of: #"(\.\s?){4,}"#, options: .regularExpression) != nil {
                let cleaned = trimmed.replacingOccurrences(
                    of: #"(\.\s?){4,}"#,
                    with: " ",
                    options: .regularExpression
                )
                .replacingOccurrences(
                    of: #" {2,}"#,
                    with: " ",
                    options: .regularExpression
                )
                .trimmingCharacters(in: .whitespaces)
                return cleaned
            }

            // 5. Remove lines that are ONLY an asterisk + boilerplate illustration note
            //    "* The actual shape may differ from the illustration."
            //    "* The actual engine compartment in the vehicle may differ from the illustration."
            //    These repeat on every diagram page and provide zero RAG value.
            if trimmed.hasPrefix("*") && trimmed.lowercased().contains("may differ from the illustration") {
                return nil
            }

            return line
        }
        return cleaned.joined(separator: "\n")
    }

    /// Detects orphan page number annotations — structural pagination artifacts from PDFs.
    /// These are standalone lines consisting only of page indicators.
    private nonisolated static func isOrphanPageAnnotation(_ trimmed: String) -> Bool {
        // Must be very short — page numbers are never long
        guard trimmed.count <= 12 else { return false }

        // Patterns:
        // "5", "42", "523"                     — standalone page number
        // "2 2", "3 5"                         — doubled page number (column headers)
        // "3 - 5", "2-8", "2 — 7", "2-"       — section-page or range notation
        let patterns: [String] = [
            #"^\d{1,4}$"#,                         // "5", "42"
            #"^\d{1,3}\s+\d{1,3}$"#,               // "2 2", "3 5"
            #"^\d{1,3}\s*[-—–]\s*\d{0,3}$"#,       // "3 - 5", "2-", "2 — 7"
        ]

        for pattern in patterns {
            if trimmed.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    /// Detects standalone cross-reference page clusters.
    /// Lines like "4-38", "4-93, 8-54" where every comma-separated
    /// element is a section-page reference.
    private nonisolated static func isCrossReferenceCluster(_ trimmed: String) -> Bool {
        // Length guard: cross-ref clusters are short-to-medium
        guard trimmed.count >= 3, trimmed.count <= 60 else { return false }

        // Must contain at least one hyphen-like character (section-page separator)
        guard trimmed.contains(where: { $0 == "-" || $0 == "–" || $0 == "—" }) else {
            return false
        }

        // Split by comma; each segment must be a section-page reference
        let segments = trimmed.components(separatedBy: ",")
        guard !segments.isEmpty else { return false }

        // Pattern: optional spaces + 1-3 digits + hyphen + 1-4 digits + optional spaces
        let refPattern = #"^\s*\d{1,3}\s*[-–—]\s*\d{1,4}\s*$"#
        return segments.allSatisfy { segment in
            segment.trimmingCharacters(in: .whitespaces).range(
                of: refPattern,
                options: .regularExpression
            ) != nil
        }
    }
}

// MARK: - Adaptive Image Preprocessor

/// Applies multiple preprocessing strategies to a single page image and lets
/// Vision pick the best one via confidence scoring.
///
/// Different document conditions need different filters:
/// - Clean digital PDFs: minimal processing (just slight sharpen)
/// - Old scans: heavy denoise + contrast boost + threshold
/// - Faded text: gamma correction + adaptive threshold
/// - Blurry photos: aggressive sharpen + edge enhancement
/// - Low contrast: histogram equalization + contrast stretch
///
/// The engine tries multiple strategies and picks the one where Vision's
/// average character confidence is HIGHEST.
enum AdaptivePreprocessor {

    /// A preprocessing strategy with its associated CIFilter parameters
    struct Strategy: Sendable {
        let name: String
        let sharpenRadius: Double
        let sharpenIntensity: Double
        let contrast: Double
        let brightness: Double
        let saturation: Double
        /// Additional filter: if true, applies exposure adjustment for faded docs
        let exposureAdjust: Double?
        /// Additional filter: if true, applies noise reduction
        let noiseReduction: Double?
    }

    /// The default strategy set — covers the most common document conditions.
    /// Ordered from lightest to heaviest processing.
    static let strategies: [Strategy] = [
        // Strategy 0: Minimal — clean digital PDFs, born-digital docs
        Strategy(
            name: "minimal",
            sharpenRadius: 0.3, sharpenIntensity: 0.5,
            contrast: 1.02, brightness: 0.0, saturation: 1.0,
            exposureAdjust: nil, noiseReduction: nil
        ),
        // Strategy 1: Standard — good quality scans, modern printers
        Strategy(
            name: "standard",
            sharpenRadius: 0.5, sharpenIntensity: 0.8,
            contrast: 1.05, brightness: 0.0, saturation: 1.0,
            exposureAdjust: nil, noiseReduction: nil
        ),
        // Strategy 2: Enhanced — older scans, slightly degraded quality
        Strategy(
            name: "enhanced",
            sharpenRadius: 0.8, sharpenIntensity: 1.2,
            contrast: 1.15, brightness: 0.01, saturation: 0.9,
            exposureAdjust: nil, noiseReduction: 0.02
        ),
        // Strategy 3: Aggressive — very poor quality, faded, blurry
        Strategy(
            name: "aggressive",
            sharpenRadius: 1.2, sharpenIntensity: 1.5,
            contrast: 1.25, brightness: 0.02, saturation: 0.8,
            exposureAdjust: 0.3, noiseReduction: 0.04
        ),
        // Strategy 4: Maximum — worst case: old microfiche, bad phone photos, ancient docs
        Strategy(
            name: "maximum",
            sharpenRadius: 1.5, sharpenIntensity: 2.0,
            contrast: 1.40, brightness: 0.03, saturation: 0.6,
            exposureAdjust: 0.5, noiseReduction: 0.06
        ),
    ]

    /// Apply a preprocessing strategy to a CIImage using Metal-backed CIFilters.
    ///
    /// - Parameters:
    ///   - image: Source CIImage
    ///   - strategy: The preprocessing strategy to apply
    ///   - gpuContext: CIContext for eager rendering (prevents Metal races)
    ///   - gpuQueue: Concurrent queue for GPU rendering (CIContext is thread-safe)
    /// - Returns: Processed CIImage, eagerly rendered to prevent Metal command buffer races
    static func apply(
        _ strategy: Strategy,
        to image: CIImage,
        gpuContext: CIContext,
        gpuQueue: DispatchQueue
    ) -> CIImage {
        var processedImage = image

        // 1. Noise reduction (if needed) — BEFORE sharpening to avoid amplifying noise
        if let noiseLevel = strategy.noiseReduction {
            if let noiseFilter = CIFilter(name: "CINoiseReduction") {
                noiseFilter.setValue(processedImage, forKey: kCIInputImageKey)
                noiseFilter.setValue(noiseLevel, forKey: "inputNoiseLevel")
                noiseFilter.setValue(0.4, forKey: "inputSharpness")
                if let output = noiseFilter.outputImage {
                    processedImage = output
                }
            }
        }

        // 2. Exposure adjustment (for faded documents)
        if let exposureValue = strategy.exposureAdjust {
            if let exposureFilter = CIFilter(name: "CIExposureAdjust") {
                exposureFilter.setValue(processedImage, forKey: kCIInputImageKey)
                exposureFilter.setValue(exposureValue, forKey: kCIInputEVKey)
                if let output = exposureFilter.outputImage {
                    processedImage = output
                }
            }
        }

        // 3. Unsharp mask — enhances text edges
        if let unsharpMask = CIFilter(name: "CIUnsharpMask") {
            unsharpMask.setValue(processedImage, forKey: kCIInputImageKey)
            unsharpMask.setValue(strategy.sharpenRadius, forKey: kCIInputRadiusKey)
            unsharpMask.setValue(strategy.sharpenIntensity, forKey: kCIInputIntensityKey)
            if let output = unsharpMask.outputImage {
                processedImage = output
            }
        }

        // 4. Color controls — contrast, brightness, saturation
        if let colorControls = CIFilter(name: "CIColorControls") {
            colorControls.setValue(processedImage, forKey: kCIInputImageKey)
            colorControls.setValue(strategy.contrast, forKey: kCIInputContrastKey)
            colorControls.setValue(strategy.brightness, forKey: kCIInputBrightnessKey)
            colorControls.setValue(strategy.saturation, forKey: kCIInputSaturationKey)
            if let output = colorControls.outputImage {
                processedImage = output
            }
        }

        let croppedImage = processedImage.cropped(to: image.extent)

        // Eagerly render to CGImage (CIContext is thread-safe)
        let renderedCGImage = gpuContext.createCGImage(croppedImage, from: croppedImage.extent)

        if let cgImage = renderedCGImage {
            return CIImage(cgImage: cgImage)
        }

        return croppedImage
    }

    /// Select the best preprocessing strategy based on page characteristics.
    ///
    /// Instead of trying all strategies (expensive), we use heuristics from the
    /// complexity analysis and PDFKit text quality to pick the right one.
    ///
    /// - Parameters:
    ///   - textQuality: 0.0-1.0 from PageComplexityAnalyzer
    ///   - hasNativeTextLayer: Whether PDFKit extracted text
    ///   - isScanned: Whether this appears to be a scanned document
    ///   - imagePresence: Visual complexity score 0.0-1.0
    /// - Returns: The strategy index to use (into `strategies` array)
    static func selectStrategy(
        textQuality: Double,
        hasNativeTextLayer: Bool,
        isScanned: Bool,
        imagePresence: Double
    ) -> Strategy {
        if isScanned {
            // Scanned docs need heavier processing
            if textQuality < 0.3 {
                return strategies[4]  // maximum — worst case scan
            } else if textQuality < 0.5 {
                return strategies[3]  // aggressive — poor scan
            } else {
                return strategies[2]  // enhanced — decent scan
            }
        }

        if !hasNativeTextLayer {
            // No text layer = probably a rasterized image, treat like a scan
            return strategies[3]  // aggressive
        }

        if textQuality > 0.8 {
            return strategies[0]  // minimal — clean digital doc
        } else if textQuality > 0.6 {
            return strategies[1]  // standard
        } else {
            return strategies[2]  // enhanced — degraded text
        }
    }
}

// MARK: - Confidence Verifier

/// Analyzes Vision OCR confidence at the character and word level to flag
/// uncertain recognitions — especially critical for numeric data in tables.
///
/// Key insight: Vision's top candidate might be "15.5" with 0.82 confidence,
/// but candidate #2 might be "14.3" with 0.78 confidence. For a RAG system,
/// that 4-point confidence gap is NOT enough to trust "15.5" blindly.
/// We flag these uncertain recognitions so upstream consumers can:
///   1. Log them for diagnostics
///   2. Request re-scan at higher DPI
///   3. Cross-reference with PDFKit text layer
///   4. Present both candidates to the LLM with confidence scores
enum ConfidenceVerifier {

    /// Result of analyzing a single text observation
    struct ObservationAnalysis: Sendable {
        /// The best candidate text
        let text: String
        /// Overall confidence (0.0-1.0)
        let confidence: Float
        /// Whether this observation contains numeric data
        let containsNumericData: Bool
        /// Whether confidence is below threshold (needs verification)
        let isUncertain: Bool
        /// Alternative candidate texts with their confidences (if uncertain)
        let alternatives: [(text: String, confidence: Float)]
        /// Specific uncertain numeric values found
        let uncertainNumbers: [UncertainNumber]
    }

    /// A numeric value where OCR confidence is too low to trust
    struct UncertainNumber: Sendable {
        let value: String            // The recognized number
        let confidence: Float        // Confidence of this recognition
        let alternatives: [String]   // What else it could be
    }

    /// Minimum confidence to trust a text observation without flagging
    static let textConfidenceThreshold: Float = 0.85

    /// Minimum confidence to trust NUMERIC values (higher bar than text)
    /// Numbers are more critical in RAG answers — "14.3 gallons" vs "15.5 gallons"
    /// is a factual error, while "recomended" vs "recommended" is just a typo.
    static let numericConfidenceThreshold: Float = 0.90

    /// Analyze a VNRecognizedTextObservation for confidence issues.
    ///
    /// - Parameter observation: A text observation from Vision OCR
    /// - Returns: Analysis including uncertainty flags and alternatives
    static func analyze(_ observation: VNRecognizedTextObservation) -> ObservationAnalysis {
        let candidates = observation.topCandidates(5) // Get top 5 alternatives
        guard let best = candidates.first else {
            return ObservationAnalysis(
                text: "", confidence: 0, containsNumericData: false,
                isUncertain: true, alternatives: [], uncertainNumbers: []
            )
        }

        let text = best.string
        let confidence = best.confidence

        // Does this text contain numeric data?
        let numberPattern = try? NSRegularExpression(pattern: #"\d+\.?\d*"#)
        let range = NSRange(text.startIndex..., in: text)
        let numberMatches = numberPattern?.numberOfMatches(in: text, range: range) ?? 0
        let containsNumericData = numberMatches > 0

        // Determine threshold based on content type
        let threshold = containsNumericData ? numericConfidenceThreshold : textConfidenceThreshold
        let isUncertain = confidence < threshold

        // Build alternatives list (only other candidates, not the best)
        let alternatives: [(text: String, confidence: Float)] = candidates.dropFirst().map {
            (text: $0.string, confidence: $0.confidence)
        }

        // Find specific uncertain numbers
        var uncertainNumbers: [UncertainNumber] = []
        if containsNumericData && isUncertain {
            // Extract numbers from best candidate
            if let regex = numberPattern {
                let matches = regex.matches(in: text, range: range)
                for match in matches {
                    if let matchRange = Range(match.range, in: text) {
                        let numberStr = String(text[matchRange])
                        // Check if alternatives have different numbers in the same position
                        var altNumbers: [String] = []
                        for alt in candidates.dropFirst() {
                            let altText = alt.string
                            let altRange = NSRange(altText.startIndex..., in: altText)
                            let altMatches = regex.matches(in: altText, range: altRange)
                            for altMatch in altMatches {
                                if let altMatchRange = Range(altMatch.range, in: altText) {
                                    let altNumber = String(altText[altMatchRange])
                                    if altNumber != numberStr && !altNumbers.contains(altNumber) {
                                        altNumbers.append(altNumber)
                                    }
                                }
                            }
                        }
                        if !altNumbers.isEmpty {
                            uncertainNumbers.append(UncertainNumber(
                                value: numberStr,
                                confidence: confidence,
                                alternatives: altNumbers
                            ))
                        }
                    }
                }
            }
        }

        return ObservationAnalysis(
            text: text,
            confidence: confidence,
            containsNumericData: containsNumericData,
            isUncertain: isUncertain,
            alternatives: alternatives,
            uncertainNumbers: uncertainNumbers
        )
    }

    /// Analyze an array of observations and return the best text with
    /// confidence annotations for uncertain sections.
    ///
    /// When a numeric value is uncertain, BOTH candidates are included in the
    /// output text so the LLM can reason about which is correct from context.
    ///
    /// - Parameters:
    ///   - observations: VNRecognizedTextObservation array from Vision OCR
    ///   - annotateUncertain: If true, adds [UNCERTAIN: X or Y] markers to text
    /// - Returns: Assembled text with optional uncertainty annotations
    static func assembleVerifiedText(
        from observations: [VNRecognizedTextObservation],
        annotateUncertain: Bool = false
    ) -> (text: String, uncertainCount: Int, avgConfidence: Float) {
        var lines: [String] = []
        var totalConfidence: Float = 0
        var uncertainCount = 0

        for observation in observations {
            let analysis = analyze(observation)
            totalConfidence += analysis.confidence

            if analysis.isUncertain {
                uncertainCount += 1
            }

            if annotateUncertain && !analysis.uncertainNumbers.isEmpty {
                // Annotate uncertain numbers inline
                var annotatedText = analysis.text
                for uncertain in analysis.uncertainNumbers.reversed() {
                    // Find and annotate the uncertain number
                    if let range = annotatedText.range(of: uncertain.value) {
                        let altText = uncertain.alternatives.joined(separator: "/")
                        annotatedText.replaceSubrange(range,
                            with: "\(uncertain.value) [or \(altText), conf:\(String(format: "%.0f", uncertain.confidence * 100))%]")
                    }
                }
                lines.append(annotatedText)
            } else {
                lines.append(analysis.text)
            }
        }

        let avgConfidence = observations.isEmpty ? 0 : totalConfidence / Float(observations.count)
        return (lines.joined(separator: "\n"), uncertainCount, avgConfidence)
    }
}
