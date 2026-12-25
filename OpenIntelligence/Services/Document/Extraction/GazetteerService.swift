//
//  GazetteerService.swift
//  OpenIntelligence
//
//  NLGazetteer-based custom entity recognition for domain-specific terminology.
//  Builds custom gazetteers from ingested document vocabulary to improve NER
//  accuracy on technical terms, product names, and domain jargon.
//

import Foundation
import NaturalLanguage

/// A domain-specific term recognized by the gazetteer
struct GazetteerEntity: Sendable, Hashable {
    let term: String
    let label: String     // e.g., "Product", "Technical", "Organization"
    let source: String    // Document or container that introduced this term
}

/// Service for managing NLGazetteer custom entity dictionaries
/// Enhances NER accuracy by learning domain vocabulary from ingested documents
actor GazetteerService {
    static let shared = GazetteerService()

    // MARK: - State

    /// The terms by the document they came from (source → label → terms), so a deleted document's names go with it.
    /// Through 5.9 one list held every library's terms with no source, and nothing removed them (2026-12-24).
    private var termsBySource: [String: [String: Set<String>]] = [:]

    /// Every document's terms together, each once whatever its case; built when first needed after a change.
    private var mergedVocabulary: [String: Set<String>]?   // label → set of terms

    private var isLoaded = false

    /// Compiled gazetteer (rebuilt when vocabulary changes)
    private var compiledGazetteer: NLGazetteer?

    /// Gazetteer data file for persistence
    private let gazetteersURL: URL

    nonisolated private static func defaultFileURL() -> URL {
        OpenIntelligenceRuntimePaths.serviceFolder("OpenIntelligence/Gazetteers")
            .appendingPathComponent("custom_gazetteer.json")
    }

    private var compiledGazetteerURL: URL {
        gazetteersURL.deletingLastPathComponent().appendingPathComponent("compiled_gazetteer.mlgazetteer")
    }

    /// The app uses `shared`; a test gives a file of its own.
    init(fileURL: URL? = nil) {
        gazetteersURL = fileURL ?? Self.defaultFileURL()
    }

    // MARK: - Vocabulary Management

    /// Add terms extracted from a document to the gazetteer vocabulary
    func addTerms(_ terms: [String], label: String, source: String = "document") {
        loadIfNeeded()
        var existing = termsBySource[source]?[label] ?? []
        var addedCount = 0

        for term in terms {
            let normalized = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalized.count >= 2, normalized.count <= 100 else { continue }
            guard existing.insert(normalized).inserted else { continue }
            addedCount += 1
        }

        if addedCount > 0 {
            termsBySource[source, default: [:]][label] = existing
            mergedVocabulary = nil
            Log.debug("[Gazetteer] Added \(addedCount) terms with label '\(label)' from \(source)", category: .ingestion)
            HardwareTelemetryReporter.pulse(.textChunking, intensity: 0.5, duration: 0.2)
            HardwareTelemetryReporter.reportCPUOperation()
            // Invalidate compiled gazetteer
            compiledGazetteer = nil
            saveToDisk()
        }
    }

    /// Extract domain terms from document text and add to gazetteer
    /// Uses NLTagger NER + heuristics for PascalCase, ACRONYMS, etc.
    func extractAndAddTerms(from text: String, source: String = "document") {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        HardwareTelemetryReporter.pulse(.queryProcessing, intensity: 0.6, duration: 0.3)

        var personNames: [String] = []
        var organizationNames: [String] = []
        var placeNames: [String] = []
        var technicalTerms: [String] = []

        // NER extraction
        tagger.enumerateTags(
            in: text.startIndex ..< text.endIndex,
            unit: .word,
            scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            let term = String(text[range])
            guard term.count >= 2 else { return true }

            switch tag {
            case .personalName:
                personNames.append(term)
            case .organizationName:
                organizationNames.append(term)
            case .placeName:
                placeNames.append(term)
            default:
                break
            }
            return true
        }

        // Heuristic extraction: PascalCase and ACRONYMS
        let words = text.components(separatedBy: .whitespacesAndNewlines)
        for word in words {
            let cleaned = word.trimmingCharacters(in: .punctuationCharacters)
            guard cleaned.count >= 2 else { continue }

            // PascalCase compound words (e.g., CoreML, UIViewController)
            if cleaned.first?.isUppercase == true,
               cleaned.contains(where: { $0.isLowercase }),
               cleaned.dropFirst().contains(where: { $0.isUppercase })
            {
                technicalTerms.append(cleaned)
            }

            // ALL-CAPS acronyms (e.g., HNSW, BM25, RRF)
            if cleaned.count >= 2, cleaned.count <= 10,
               cleaned.allSatisfy({ $0.isUppercase || $0.isNumber })
            {
                technicalTerms.append(cleaned)
            }
        }

        addTerms(personNames, label: "Person", source: source)
        addTerms(organizationNames, label: "Organization", source: source)
        addTerms(placeNames, label: "Place", source: source)
        addTerms(technicalTerms, label: "Technical", source: source)
    }

    // MARK: - Gazetteer Compilation

    /// Compile the current vocabulary into an NLGazetteer for fast lookup
    func compileGazetteer() throws -> NLGazetteer? {
        let vocabulary = mergedTerms()
        guard !vocabulary.isEmpty else { return nil }

        // Build the gazetteer data dictionary: [label: [term]]
        var data: [String: [String]] = [:]
        for (label, terms) in vocabulary {
            data[label] = Array(terms)
        }

        // Write training data to temporary JSON for NLGazetteer
        let trainingData = try JSONSerialization.data(withJSONObject: data)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("gazetteer_training.json")
        try trainingData.write(to: tempURL)

        // Compile the gazetteer
        let gazetteer = try NLGazetteer(contentsOf: tempURL)
        compiledGazetteer = gazetteer
        HardwareTelemetryReporter.reportCPUOperation()

        Log.info("[Gazetteer] Compiled gazetteer with \(termCount) terms across \(vocabulary.count) labels", category: .ingestion)

        // Clean up temp file
        try? FileManager.default.removeItem(at: tempURL)

        return gazetteer
    }

    /// Get the compiled gazetteer, compiling if necessary
    func getGazetteer() throws -> NLGazetteer? {
        if let existing = compiledGazetteer {
            return existing
        }
        return try compileGazetteer()
    }

    // MARK: - Entity Recognition with Gazetteer

    /// Recognize entities in text using the custom gazetteer
    /// Returns entities matching domain vocabulary
    func recognizeEntities(in text: String) -> [GazetteerEntity] {
        guard let gazetteer = try? getGazetteer() else { return [] }

        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.setGazetteers([gazetteer], for: .nameType)

        var entities: [GazetteerEntity] = []

        tagger.enumerateTags(
            in: text.startIndex ..< text.endIndex,
            unit: .word,
            scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            if let tag = tag {
                let term = String(text[range])
                entities.append(GazetteerEntity(
                    term: term,
                    label: tag.rawValue,
                    source: "gazetteer"
                ))
            }
            return true
        }

        return entities
    }

    // MARK: - Query Enhancement

    /// Check if a query term matches any gazetteer entries
    /// Used to boost entity-based retrieval
    func matchingTerms(for query: String) -> [GazetteerEntity] {
        let queryWords = Self.words(in: query)
        var matches: [GazetteerEntity] = []

        // By name: a set's own order changes with every launch.
        for (label, terms) in mergedTerms().sorted(by: { $0.key < $1.key }) {
            for term in terms.filter({ Self.term($0, matches: queryWords) }).sorted() {
                matches.append(GazetteerEntity(term: term, label: label, source: "gazetteer"))
            }
        }

        return matches
    }

    /// A query's words, split on anything that is not a letter or a digit, in their own case.
    nonisolated static func words(in text: String) -> [String] {
        text.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    /// Whether a term is in a query as whole words (5.7). It used to match as a substring of the lowercased query, so
    /// the all-caps fragments a document's headings put in the gazetteer ("PA", "RE", "DO", "TW", "MP") matched inside
    /// "compare", "documents", "two" and "library", and were appended to Deep Think's keyword search on the owner's
    /// iPhone (2026-10-21: "Compare the two documents in this library RE PA DO ARE TWO"). A term written all in capitals
    /// is an abbreviation and matches only the same capitals, so "THIS" or "ARE" does not match the words "this" or
    /// "are"; any other term matches its words in order, ignoring case.
    nonisolated static func term(_ term: String, matches queryWords: [String]) -> Bool {
        let termWords = words(in: term)
        guard !termWords.isEmpty, termWords.count <= queryWords.count else { return false }
        let isAbbreviation = term.contains(where: \.isLetter) && term == term.uppercased()
        let fold: (String) -> String = isAbbreviation ? { $0 } : { $0.lowercased() }
        let target = termWords.map(fold)
        let haystack = queryWords.map(fold)
        for start in 0...(haystack.count - target.count) where Array(haystack[start..<(start + target.count)]) == target {
            return true
        }
        return false
    }

    // MARK: - Statistics

    var termCount: Int { mergedTerms().values.reduce(0) { $0 + $1.count } }
    var labelCount: Int { mergedTerms().count }

    func termCounts() -> [String: Int] {
        mergedTerms().mapValues { $0.count }
    }

    private func mergedTerms() -> [String: Set<String>] {
        loadIfNeeded()
        if let mergedVocabulary { return mergedVocabulary }
        var merged: [String: Set<String>] = [:]
        var seen: Set<String> = []
        // "Smith" before "SMITH", whichever document or label holds each, since a question matches the second only in
        // capitals. In order, so it is the same one at every launch.
        for inCapitals in [false, true] {
            for (_, labels) in termsBySource.sorted(by: { $0.key < $1.key }) {
                for (label, terms) in labels.sorted(by: { $0.key < $1.key }) {
                    for term in terms.sorted(by: >)
                    where (term == term.uppercased()) == inCapitals && seen.insert(term.lowercased()).inserted {
                        merged[label, default: []].insert(term)
                    }
                }
            }
        }
        mergedVocabulary = merged
        return merged
    }

    // MARK: - Container Scoping

    /// Remove all terms that came from one source. A term another document also holds stays, under that document.
    func removeTerms(source: String) {
        loadIfNeeded()
        guard termsBySource.removeValue(forKey: source) != nil else { return }
        mergedVocabulary = nil
        compiledGazetteer = nil
        saveToDisk()
    }

    // MARK: - Persistence

    private func saveToDisk() {
        do {
            let data = try JSONEncoder().encode(termsBySource)
            try data.write(to: gazetteersURL, options: .atomic)
            Log.debug("[Gazetteer] Saved the terms of \(termsBySource.count) sources to disk", category: .ingestion)
        } catch {
            Log.error("[Gazetteer] Failed to save: \(error.localizedDescription)", category: .ingestion)
        }
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard FileManager.default.fileExists(atPath: gazetteersURL.path) else { return }
        do {
            let data = try Data(contentsOf: gazetteersURL)
            // The list from 5.9 and before names no source, so nothing says which of its names belong to documents that
            // were deleted. It is removed; a term only ever matched words a question already had.
            if (try? JSONDecoder().decode([String: [String]].self, from: data)) != nil {
                try FileManager.default.removeItem(at: gazetteersURL)
                return
            }
            termsBySource = try JSONDecoder().decode([String: [String: Set<String>]].self, from: data)
            Log.info("[Gazetteer] Loaded the terms of \(termsBySource.count) sources from disk", category: .ingestion)
        } catch {
            Log.error("[Gazetteer] Failed to load: \(error.localizedDescription)", category: .ingestion)
        }
    }
}
