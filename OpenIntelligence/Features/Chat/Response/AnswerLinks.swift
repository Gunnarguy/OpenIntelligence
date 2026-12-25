//
//  AnswerLinks.swift
//  OpenIntelligence
//

import Foundation
import SwiftUI

/// A web or mail link in an answer. The model writes answers from documents, and a document can carry text that has it
/// write a link whose words say one thing and whose address is another, with the person's own words in it. Through 5.9
/// a tap opened it (2026-12-24).
nonisolated enum AnswerLinks {
    private static let ordinarySchemes: Set<String> = ["http", "https", "mailto", "tel"]

    /// Whether a tap opens the link at once: the words that carry it are its address, wherever `text` has it. Any other
    /// link asks first. The parser that draws the answer says which words those are: a pattern took an address written
    /// in a link's title, which isn't drawn, for one that can be read (2026-12-24).
    static func opensAtOnce(_ url: URL, in text: String) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ordinarySchemes.contains(scheme) else { return false }
        // As it stands, and with "%C3%A9" read as "é", which is how it may be written.
        let address = url.absoluteString
        let forms = Set([address, address.removingPercentEncoding ?? address].map(bare)).subtracting([""])
        // Each line by itself too: an answer is drawn block by block, and read whole, a stray mark in one block can hide
        // a link in another.
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true, interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let carriers = ([text] + text.components(separatedBy: .newlines)).flatMap { part -> [String] in
            guard let drawn = try? AttributedString(markdown: part, options: options) else { return [] }
            return drawn.runs[\.link].compactMap { link, range in
                link?.absoluteString == address ? String(drawn[range].characters) : nil
            }
        }
        return !carriers.isEmpty && carriers.allSatisfy { forms.contains(bare($0)) }
    }

    /// An address without its scheme, and without the punctuation around it in a sentence.
    private static func bare(_ word: String) -> String {
        var rest = word.trimmingCharacters(in: CharacterSet(charactersIn: "<>()[]{}\"'“”‘’*_`.,;:!?"))
        for scheme in ["https://", "http://", "mailto:", "tel:"] where rest.lowercased().hasPrefix(scheme) {
            rest.removeFirst(scheme.count)
            break
        }
        return rest.hasSuffix("/") ? String(rest.dropLast()) : rest
    }
}

/// Shows where a link goes before it opens, when the text doesn't (`AnswerLinks`).
private struct AsksBeforeHiddenLinks: ViewModifier {
    let text: String

    @State private var asked: URL?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .environment(
                \.openURL,
                OpenURLAction { url in
                    if AnswerLinks.opensAtOnce(url, in: text) { return .systemAction }
                    asked = url
                    return .handled
                }
            )
            .confirmationDialog(
                "Open this link?", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }),
                titleVisibility: .visible, presenting: asked
            ) { url in
                Button("Open Link") { openURL(url) }
                Button("Cancel", role: .cancel) {}
            } message: { url in
                Text(verbatim: url.absoluteString)
            }
    }
}

extension View {
    /// For text a model wrote: a link opens at once only when its words in `text` are its address.
    func asksBeforeHiddenLinks(in text: String) -> some View { modifier(AsksBeforeHiddenLinks(text: text)) }
}
