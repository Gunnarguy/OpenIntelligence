//
//  AnswerTranslationSheet.swift
//  OpenIntelligence
//
//  An answer in another language, translated on this device.
//

import NaturalLanguage
import SwiftUI
import Translation

/// The answer whose Translate button was tapped. A value of its own for each tap, so the sheet opens with that text.
struct AnswerToTranslate: Identifiable {
    let id = UUID()
    let text: String
}

/// An answer's Translate button opens this (5.9.1).
///
/// Through 5.9 it opened Apple's own sheet (`translationPresentation`). Apple's page on translation and privacy says text
/// translated there may be sent to Apple unless both languages are downloaded
/// (https://www.apple.com/legal/privacy/data/en/translation/, read 2026-12-24), and an answer quotes the documents.
///
/// "All translations using the `TranslationSession` class are processed on the user's device"
/// (https://developer.apple.com/documentation/translation/translationsession, read 2026-12-24). That covers both of the
/// strategies iOS and macOS 26.4 added, Apple Intelligence's models and the older downloaded ones, so none is named here
/// and the system picks. It asks before it downloads a language. Neither works in the Simulator.
struct AnswerTranslationSheet: View {
    let answer: String
    let onCopy: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    /// The language picked last, so the next answer goes straight into it.
    @AppStorage("answerTranslationLanguage") private var lastPicked = ""
    @State private var languages: [Locale.Language] = []
    /// The language the answer is in. Nil when that isn't clear, and Apple's translator then works it out or asks.
    @State private var source: Locale.Language?
    @State private var target: Locale.Language?
    @State private var configuration: TranslationSession.Configuration?
    @State private var translated: String?
    /// Shown in place of the translation: a failure, or that a language has to be picked.
    @State private var note: String?
    @State private var presence = Presence()

    /// Whether the sheet is up. Apple's documentation says using a session after its view is gone ends the app, and an
    /// answer can need a second request (`AnswerTranslation.translation`).
    private final class Presence {
        var isUp = true
    }

    private var isWorking: Bool { translated == nil && note == nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.lg) {
                    HStack(spacing: DSSpacing.sm) {
                        Image(systemName: "translate")
                            .scaledFont(size: 24, weight: .medium)
                            .foregroundStyle(DSColors.accent)
                            .frame(width: 40, height: 40)
                            .background(DSColors.accent.opacity(0.12))
                            .clipShape(Circle())
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                            Text("Translation")
                                .font(.headline)
                                .foregroundStyle(DSColors.primaryText)
                            if let caption = AnswerTranslation.caption(for: translated) {
                                Text(caption)
                                    .font(.caption)
                                    .foregroundStyle(DSColors.secondaryText)
                            }
                        }
                        Spacer(minLength: DSSpacing.sm)
                        languageMenu
                    }
                    .padding(.bottom, DSSpacing.xs)

                    Divider()

                    if let translated {
                        MarkdownText(translated)
                            .asksBeforeHiddenLinks(in: translated)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(\.layoutDirection, AnswerTranslation.layoutDirection(of: target))
                    } else if let note {
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(DSColors.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if AnswerTranslation.offersRetry(target: target, languages: languages) {
                            Button {
                                DSHaptics.selection()
                                if let target {
                                    startTranslation(into: target)
                                } else {
                                    Task { await openInFirstLanguage() }
                                }
                            } label: {
                                chip("Try Again", icon: "arrow.clockwise")
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        HStack(spacing: DSSpacing.sm) {
                            ProgressView()
                            Text("Translating…")
                                .font(.subheadline)
                                .foregroundStyle(DSColors.secondaryText)
                        }
                    }

                    Divider()

                    HStack(spacing: DSSpacing.sm) {
                        Button {
                            if let translated { onCopy(translated) }
                        } label: {
                            actionLabel("Copy", icon: "doc.on.doc")
                        }
                        .buttonStyle(.plain)

                        ShareLink(item: translated ?? "") {
                            actionLabel("Share", icon: "square.and.arrow.up")
                        }
                        .buttonStyle(.plain)
                    }
                    .disabled(translated == nil)
                }
                .padding(DSSpacing.lg)
            }
            .background(DSColors.background)
            .navigationTitle("Translate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                #if os(iOS)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                    }
                #else
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                #endif
            }
        }
        .macSheetFrame(width: 480, height: 520)
        .onAppear { presence.isUp = true }
        .onDisappear { presence.isUp = false }
        .task { await openInFirstLanguage() }
        .translationTask(configuration) { session in
            await translate(with: session)
        }
    }

    /// Off while a translation runs: changing the language replaces the session it's using, and Apple's documentation
    /// says using a replaced session ends the app.
    private var languageMenu: some View {
        Menu {
            Picker(
                "Translate into",
                selection: Binding(
                    get: { target },
                    set: { picked in
                        guard let picked else { return }
                        lastPicked = picked.minimalIdentifier
                        startTranslation(into: picked)
                    })
            ) {
                ForEach(languages, id: \.self) { language in
                    Text(AnswerTranslation.name(of: language)).tag(Optional(language))
                }
            }
            .pickerStyle(.inline)
        } label: {
            chip(target.map(AnswerTranslation.name(of:)) ?? "Pick a Language", icon: "chevron.up.chevron.down")
        }
        .buttonStyle(.plain)
        .disabled(isWorking || languages.isEmpty)
        .accessibilityLabel("Translate into")
        .accessibilityValue(target.map(AnswerTranslation.name(of:)) ?? "No language picked")
    }

    /// The look of the chat's own chips (`ChatScreen.followUpSuggestionsBar`).
    private func chip(_ title: String, icon: String) -> some View {
        HStack(spacing: DSSpacing.xxs) {
            Image(systemName: icon)
                .font(.caption2)
            Text(title)
                .font(.caption)
                .lineLimit(1)
        }
        .padding(.horizontal, DSSpacing.md)
        .padding(.vertical, DSSpacing.sm)
        .background(DSColors.surface)
        .foregroundStyle(DSColors.accent)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.accentColor.opacity(0.3), lineWidth: 1))
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .scaledFont(size: 13, weight: .medium)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DSSpacing.sm)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
    }

    private func openInFirstLanguage() async {
        guard languages.isEmpty else { return }
        note = nil
        languages = await LanguageAvailability().supportedLanguages
            .sorted { AnswerTranslation.name(of: $0) < AnswerTranslation.name(of: $1) }
        guard !languages.isEmpty else {
            note = "Apple's translation isn't available on this device right now."
            return
        }
        source = AnswerTranslation.language(of: answer).flatMap { AnswerTranslation.match($0, in: languages) }
        guard
            let first = AnswerTranslation.firstTarget(
                answerLanguage: source, lastPicked: lastPicked, preferred: Locale.preferredLanguages,
                supported: languages)
        else {
            note = "Pick the language to translate this answer into."
            return
        }
        startTranslation(into: first)
    }

    private func startTranslation(into language: Locale.Language) {
        target = language
        translated = nil
        note = nil
        if configuration?.target == language {
            configuration?.invalidate()
        } else {
            configuration = TranslationSession.Configuration(source: source, target: language)
        }
    }

    private func translate(with session: TranslationSession) async {
        do {
            translated = try await AnswerTranslation.translation(of: answer) { texts in
                // A session outlives neither its sheet nor a change of language, and may not be used after either.
                try Task.checkCancellation()
                guard presence.isUp else { throw CancellationError() }
                return try await session.translations(
                    from: texts.map { TranslationSession.Request(sourceText: $0) }
                ).map(\.targetText)
            }
            if translated == nil { note = AnswerTranslation.failureNote(for: nil) }
        } catch {
            guard !Task.isCancelled, presence.isUp else { return }
            Log.warning("[Translation] Answer not translated: \(error.localizedDescription)", category: .ui)
            note = AnswerTranslation.failureNote(for: error)
        }
    }
}

/// What the sheet above works out without the system's translator.
nonisolated enum AnswerTranslation {
    enum Piece: Equatable {
        case words(String)
        /// Heading and list marks, table bars, line breaks, code, and figures or citations on their own: kept as they are.
        case markup(String)
    }

    // MARK: The answer, taken apart and put back

    /// An answer's words apart from the marks its layout is drawn from, so a translated table is still a table. A code
    /// block is kept whole, by the fence rule `MarkdownText` draws one with.
    static func pieces(of answer: String) -> [Piece] {
        var pieces: [Piece] = []
        var fence: String?
        for (index, line) in answer.components(separatedBy: "\n").enumerated() {
            if index > 0 { pieces.append(.markup("\n")) }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                pieces.append(.markup(line))
                if trimmed.hasPrefix(open) { fence = nil }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
                pieces.append(.markup(line))
                continue
            }
            for (cell, text) in (trimmed.hasPrefix("|") ? line.components(separatedBy: "|") : [line]).enumerated() {
                if cell > 0 { pieces.append(.markup("|")) }
                pieces.append(contentsOf: trimmingToWords(text, leading: #"^\s*(?:(?:#{1,6}|[-*+•>]|\d+[.)])\s+)*"#))
            }
        }
        return pieces.filter { $0 != .markup("") }
    }

    /// One line cut at its citations, its bold and italic marks, its code and its links, so each comes back exactly as it
    /// was and where it was.
    static func parts(of line: String) -> [Piece] {
        var parts: [Piece] = []
        var rest = line[...]
        while let mark = rest.range(of: inlineMark, options: .regularExpression) {
            parts += trimmingToWords(String(rest[..<mark.lowerBound]), leading: afterAMark)
            parts.append(.markup(String(rest[mark])))
            rest = rest[mark.upperBound...]
        }
        return (parts + trimmingToWords(String(rest), leading: afterAMark)).filter { $0 != .markup("") }
    }

    /// Space, and the punctuation that belongs to what came before.
    private static let afterAMark = #"^[\s,.;:!?)、。，；：]*"#

    /// A source label as answers write it, `[S1]`, `[S2, S4]`, `[S1: lease.pdf]` or `[3]`, and as a translator may write
    /// it back: Apple's returned `[S2、S4]` in Japanese for `[S2, S4]` (macOS 27.2, 2026-12-24).
    private static let label = #"[\[［【]\s*[SsＳ]?\s*\d[^\[\]［］【】\n]*[\]］】]"#

    private static let inlineMark =
        #"(?<!`)(`+)(?!`).*?(?<!`)\1(?!`)|"# + label
        + #"|\[(?=[^\[\]\n]*\]\()|\]\([^)\n]*\)|https?://\S+|\*+|~~|(?<![\p{L}\p{N}])_+(?=\S)|(?<=\S)_+(?![\p{L}\p{N}])"#

    /// The words in `text`, with what `leading` matches and the space after them kept apart. All of it is kept as it is
    /// when it has no letter outside its citations and code.
    private static func trimmingToWords(_ text: String, leading: String) -> [Piece] {
        let start = text.range(of: leading, options: .regularExpression)?.upperBound ?? text.startIndex
        let end = text.lastIndex { !$0.isWhitespace }.map { text.index(after: $0) } ?? text.startIndex
        guard start < end,
            text[start..<end].replacingOccurrences(of: inlineMark, with: "", options: .regularExpression)
                .contains(where: \.isLetter)
        else { return [.markup(text)] }
        return [.markup(String(text[..<start])), .words(String(text[start..<end])), .markup(String(text[end...]))]
    }

    static func words(in pieces: [Piece]) -> [String] {
        pieces.compactMap { if case .words(let words) = $0 { words } else { nil } }
    }

    /// The pieces put back together with their words translated, in the order they were in. Nil when the translator
    /// returned another number of them.
    static func joined(_ pieces: [Piece], words translated: [String]) -> String? {
        var remaining = translated[...]
        var answer = ""
        for piece in pieces {
            switch piece {
            case .markup(let text): answer += text
            case .words:
                guard let next = remaining.popFirst() else { return nil }
                answer += next
            }
        }
        return remaining.isEmpty ? answer : nil
    }

    // MARK: Translating

    /// The answer translated by `translate`, which is Apple's translator in the app and a stand-in in tests, with its
    /// layout, citations, bold, code and links as they were. Nil when the translator returned the wrong number of texts.
    ///
    /// Each line goes with its marks in it, because a sentence cut at every mark translates worse. A line that comes back
    /// with a mark lost or changed is translated again in parts, between its marks. The formatted-text form of Apple's
    /// API (iOS and macOS 26.4) isn't used: its page promises "a best effort", and of the 12 formatted lines tried on
    /// macOS 27.2 on 2026-12-24 it moved the bold in 2 and dropped the comma after a citation in 3.
    static func translation(
        of answer: String, by translate: @MainActor ([String]) async throws -> [String]
    ) async throws -> String? {
        let pieces = pieces(of: answer)
        let lines = words(in: pieces)
        guard !lines.isEmpty else { throw TranslationError.nothingToTranslate }
        let received = try await translate(lines)
        guard received.count == lines.count else { return nil }
        var finished = zip(lines, received).map { keepingMarks(of: $0, in: $1) }

        let damaged = finished.indices.filter { finished[$0] == nil }
        let cut = damaged.map { parts(of: lines[$0]) }
        let again = cut.flatMap(words(in:))
        if !again.isEmpty {
            var rest = try await translate(again)[...]
            guard rest.count == again.count else { return nil }
            for (index, parts) in zip(damaged, cut) {
                let count = words(in: parts).count
                finished[index] = joined(parts, words: Array(rest.prefix(count)))
                rest = rest.dropFirst(count)
            }
        }
        return joined(pieces, words: finished.compactMap { $0 })
    }

    /// `translated` with the citations of `line` exactly as they were. Nil when a citation, a bold or italic run, a piece
    /// of code or a link is missing, added or changed.
    static func keepingMarks(of line: String, in translated: String) -> String? {
        var unused = labels(in: line).map { String(line[$0]) }
        var result = ""
        var copied = translated.startIndex
        for range in labels(in: translated) {
            let numbers = numbers(in: translated[range])
            guard let match = unused.firstIndex(where: { self.numbers(in: $0[...]) == numbers }) else { return nil }
            result += translated[copied..<range.lowerBound] + unused.remove(at: match)
            copied = range.upperBound
        }
        result += translated[copied...]
        return unused.isEmpty && formatting(of: result) == formatting(of: line) ? result : nil
    }

    private static func labels(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var from = text.startIndex
        while let next = text.range(of: label, options: .regularExpression, range: from..<text.endIndex) {
            found.append(next)
            from = next.upperBound
        }
        return found
    }

    private static func numbers(in label: Substring) -> [Int] {
        label.split { $0.wholeNumberValue == nil }.map { $0.reduce(0) { $0 &* 10 &+ ($1.wholeNumberValue ?? 0) } }
    }

    /// What `MarkdownText` would draw apart from plain words, in no order, since a translation moves words: each
    /// formatted run with its code or its address, and the marks left standing as text.
    private static func formatting(of text: String) -> [String] {
        guard
            let drawn = try? AttributedString(
                markdown: InlineMarkdownSigns.escapingBetweenDigits(text),
                options: .init(allowsExtendedAttributes: true, interpretedSyntax: .inlineOnlyPreservingWhitespace))
        else { return [text] }
        let runs = drawn.runs[\.inlinePresentationIntent, \.link].compactMap { intent, link, range -> String? in
            guard intent != nil || link != nil else { return nil }
            let code = intent?.contains(.code) == true ? String(drawn[range].characters) : ""
            return "\(intent?.rawValue ?? 0) \(link?.absoluteString ?? "") \(code)"
        }
        let standing = drawn.characters.filter { "*`|\n".contains($0) }.map(String.init)
        return (runs + standing).sorted()
    }

    // MARK: Languages

    /// The language an answer's words are in. Nil when the recognizer is less than half sure: it took "No." for Portuguese
    /// and "Rent" for Swedish, each at about 0.3 (2026-12-24).
    static func language(of answer: String) -> Locale.Language? {
        let text = words(in: words(in: pieces(of: answer)).flatMap(parts(of:))).joined(separator: "\n")
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.5 else { return nil }
        return Locale.Language(identifier: best.key.rawValue)
    }

    /// The offered language that is `wanted`, else the first in the same language and script: a person in the US who reads
    /// Traditional Chinese has "zh-Hant-US", which none of Apple's is.
    static func match(_ wanted: Locale.Language, in supported: [Locale.Language]) -> Locale.Language? {
        supported.first { $0.isEquivalent(to: wanted) }
            ?? supported.first { $0.languageCode == wanted.languageCode && $0.script == wanted.script }
            ?? supported.first { $0.languageCode == wanted.languageCode }
    }

    /// The language the sheet opens in: the one picked last, else the first of the person's own that the answer isn't
    /// written in. Nil when there is none, and the person picks. Another form of the answer's language is passed over,
    /// Traditional Chinese for a Simplified answer included: `LanguageAvailability` calls each such pair unsupported
    /// (macOS 27.2, both strategies, 2026-12-24).
    static func firstTarget(
        answerLanguage: Locale.Language?, lastPicked: String, preferred: [String], supported: [Locale.Language]
    ) -> Locale.Language? {
        for identifier in [lastPicked] + preferred where !identifier.isEmpty {
            let wanted = Locale.Language(identifier: identifier)
            if let answerLanguage, wanted.languageCode == answerLanguage.languageCode { continue }
            if let match = match(wanted, in: supported) { return match }
        }
        return nil
    }

    /// The side a translation is read from.
    static func layoutDirection(of language: Locale.Language?) -> LayoutDirection {
        language?.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }

    // MARK: What the sheet says

    /// Said only of a translation that is there: not while one is made, and not above "This answer wasn't translated".
    /// It names numbers because Apple's translator wrote seventy for an answer's "sixty days" in Hindi (2026-12-25).
    static func caption(for translated: String?) -> String? {
        translated == nil ? nil : "Translated on this device. Check numbers against the original answer."
    }

    /// Whether Try Again has something to try: a language that was picked, or the list of them that didn't come.
    static func offersRetry(target: Locale.Language?, languages: [Locale.Language]) -> Bool {
        target != nil || languages.isEmpty
    }

    static func name(of language: Locale.Language) -> String {
        Locale.current.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier
    }

    static func failureNote(for error: (any Error)?) -> String {
        switch error {
        case .some(TranslationError.unsupportedLanguagePairing), .some(TranslationError.unsupportedSourceLanguage),
            .some(TranslationError.unsupportedTargetLanguage):
            return "Apple's translation doesn't cover this pair of languages. Pick another one."
        case .some(TranslationError.unableToIdentifyLanguage):
            return "Apple's translation couldn't tell which language this answer is in."
        case .some(TranslationError.nothingToTranslate):
            return "There are no words to translate in this answer."
        default:
            return "This answer wasn't translated. A language that isn't on this device yet has to download first."
        }
    }
}

#Preview {
    AnswerTranslationSheet(answer: "## Rent\n\nThe rent is **$2,150** a month [S1].", onCopy: { _ in })
}
