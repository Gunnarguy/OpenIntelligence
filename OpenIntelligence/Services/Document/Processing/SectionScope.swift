//
//  SectionScope.swift
//  OpenIntelligence
//
//  Where a section's title stops applying (5.9, 2026-12-03, `Docs/ai/plans/multilingual-manual-import.md`).
//

import Foundation
import NaturalLanguage

/// The section title and path the passages of a structured import carry, and the rules that end them.
///
/// Before this, a title stayed on every later passage of the document until another readable title replaced it.
/// In a 246-page manual holding one booklet in about fifteen languages, the Korean "cleaning" heading on page 240
/// (read by Vision as `A F(Cleaning)`) labelled the sterilization page, an address page, the symbols glossary on page
/// 244 and the back page, and the glossary ranked first for "cleaning". Published parsers end a section at the next
/// heading and at a change of document zone (Docling's hierarchical chunker, GROBID's segmentation, Azure Document
/// Intelligence's section roles); none treats a many-language manual on its own, so the language rule is ours.
///
/// A section ends:
/// - at the next heading, readable or not: a heading whose text cannot be used closes the open section and leaves the
///   following passages without a title, never under the previous one;
/// - when a page with no passages lies between the section's last page and the next (an empty page, or a page whose
///   only lines were running headers and footers);
/// - when the next page is confidently in another language than the page the heading was on.
nonisolated struct SectionScope: Sendable {
    private(set) var title: String?
    private(set) var path: [String] = []
    /// The language of the page the open section's heading was on, when it could be told.
    private(set) var language: NLLanguage?
    private var lastPage: Int?

    enum EndReason: String, Sendable {
        case unreadableHeading = "a heading that could not be read"
        case emptyPage = "an empty page"
        case languageChange = "a change of language"
    }

    /// Called for every element in reading order before it is used. Returns why the open section ended on this page,
    /// or nil when it carries on (or none is open).
    mutating func enterPage(_ page: Int, language pageLanguage: NLLanguage?) -> EndReason? {
        defer { lastPage = page }
        guard let last = lastPage, page != last else { return nil }
        guard title != nil else { return nil }
        if page - last > 1 {
            close()
            return .emptyPage
        }
        if let sectionLanguage = language, let pageLanguage, pageLanguage != sectionLanguage {
            close()
            return .languageChange
        }
        return nil
    }

    /// A heading was read and accepted: it opens a new section.
    mutating func open(title newTitle: String, language pageLanguage: NLLanguage?) {
        title = newTitle
        // Structured parsing gives flat page titles, not heading levels; a fake hierarchy of earlier titles polluted
        // retrieval metadata, so the path holds the one title.
        path = [newTitle]
        language = pageLanguage
    }

    /// A heading was seen but its text could not be used: the open section ends here.
    @discardableResult
    mutating func closeForUnreadableHeading() -> EndReason? {
        guard title != nil else { return nil }
        close()
        return .unreadableHeading
    }

    private mutating func close() {
        title = nil
        path = []
        language = nil
    }

    /// The language of each page's body text (titles left out), only where it can be told with confidence: at least
    /// 120 characters and a first guess of 80% or more. A page of numbers, codes or a mix of many languages (a symbols
    /// glossary) gets none, and a page with none never ends a section by language.
    static func pageLanguages(of elements: [(page: Int, type: String, text: String)]) -> [Int: NLLanguage] {
        var textByPage: [Int: String] = [:]
        for element in elements where element.type != "title" {
            textByPage[element.page, default: ""] += element.text + "\n"
        }
        var result: [Int: NLLanguage] = [:]
        let recognizer = NLLanguageRecognizer()
        for (page, text) in textByPage where text.count >= 120 {
            recognizer.reset()
            recognizer.processString(String(text.prefix(4_000)))
            guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.8 else { continue }
            result[page] = best.key
        }
        return result
    }
}
