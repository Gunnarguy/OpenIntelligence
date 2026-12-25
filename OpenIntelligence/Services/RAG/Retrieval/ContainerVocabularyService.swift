//
//  ContainerVocabularyService.swift
//  OpenIntelligence
//
//  Per-container vocabulary learning from ingested documents.
//  This is Phase 1 of domain adaptation - no model training required.
//
//  How it works:
//  1. During ingestion, extract domain-specific terms (specs, codes, entities)
//  2. Store vocabulary per document, put together per container (persisted to disk)
//  3. Boost these terms in BM25 search (IDF weighting)
//  4. Use for query expansion (add synonyms/related terms)
//
//  Future (Phase 2-3): Use this vocabulary to train adapter layers
//  when we have user feedback signals (thumbs up/down on answers).
//

import Foundation
import NaturalLanguage

/// Represents learned vocabulary for a container
/// Marked nonisolated to allow Codable operations from actor context
nonisolated struct ContainerVocabulary: Codable, Sendable {
    let containerId: UUID
    var lastUpdated: Date

    /// Domain-specific terms with frequency counts
    /// Key: normalized term, Value: occurrence count across all chunks
    var termFrequencies: [String: Int]

    /// Specification codes detected (ISO 9001, API SN, ASTM D-975, etc.)
    var specificationCodes: Set<String>

    /// Named entities (organizations, products, people)
    var namedEntities: Set<String>

    /// Technical phrases (multi-word domain terms)
    var technicalPhrases: Set<String>

    /// Document count for IDF calculation
    var documentCount: Int

    /// Chunk count for statistics
    var chunkCount: Int

    // MARK: - Computed Properties

    /// Top N most frequent terms (for query expansion)
    func topTerms(_ n: Int = 50) -> [String] {
        termFrequencies
            // Equal counts by name: a dictionary's own order changes with every launch.
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(n)
            .map { $0.key }
    }

    /// Calculate IDF weight for a term (higher = more specific to this container)
    func idfWeight(for term: String) -> Float {
        guard documentCount > 0 else { return 1.0 }
        let tf = Float(termFrequencies[term.lowercased()] ?? 0)
        guard tf > 0 else { return 0.0 }

        // Smoothed IDF: log((N + 1) / (df + 1)) + 1
        // For per-container, we use term frequency as proxy for document frequency
        let smoothedIdf = log(Float(chunkCount + 1) / (tf + 1)) + 1
        return smoothedIdf
    }

    /// Check if term is a known specification code
    func isSpecificationCode(_ term: String) -> Bool {
        specificationCodes.contains(term.uppercased())
    }

    /// Adds another vocabulary's words and counts to this one's.
    mutating func add(_ other: ContainerVocabulary) {
        termFrequencies.merge(other.termFrequencies, uniquingKeysWith: +)
        specificationCodes.formUnion(other.specificationCodes)
        namedEntities.formUnion(other.namedEntities)
        technicalPhrases.formUnion(other.technicalPhrases)
        documentCount += other.documentCount
        chunkCount += other.chunkCount
        lastUpdated = max(lastUpdated, other.lastUpdated)
    }
}

/// Service for learning and managing per-container vocabularies
actor ContainerVocabularyService {

    static let shared = ContainerVocabularyService()

    /// The libraries asked for since launch, each put together from its documents' files.
    private var vocabularies: [UUID: ContainerVocabulary] = [:]
    /// What each document being imported has taught so far. Every document has a file of its own,
    /// `<library>/<document>.json`, so deleting one takes its words, names and addresses with it. Through 5.9 a library
    /// had one file, and they stayed in it until the library was emptied (2026-12-24).
    private var learning: [UUID: ContainerVocabulary] = [:]
    private let storageURL: URL
    /// One tagger per scheme and one compiled pattern for the whole service (5.8). Each passage built two `NLTagger`s
    /// and compiled the phrase pattern again: learning a 595-passage PDF took 8.9 s on the owner's iPhone. Setting
    /// `string` on a tagger resets it, so what it finds is the same.
    private let lexicalTagger = NLTagger(tagSchemes: [.lexicalClass])
    private let nameTagger = NLTagger(tagSchemes: [.nameType])
    private static let technicalPhrasePattern = try? NSRegularExpression(
        pattern: #"\b([A-Z][a-z]+(?:\s+[A-Z][a-z]+)+)\b"#, options: [])

    /// - Parameter folder: where the files are, for a test. The app has its own place for them.
    init(folder: URL? = nil) {
        storageURL = folder ?? OpenIntelligenceRuntimePaths.serviceFolder("ContainerVocabularies")

        // Ensure directory exists
        try? FileManager.default.createDirectory(at: storageURL, withIntermediateDirectories: true)
    }

    // MARK: - Public API

    /// Get vocabulary for a container (creates empty if not exists)
    func vocabulary(for containerId: UUID) -> ContainerVocabulary {
        if let existing = vocabularies[containerId] {
            return existing
        }
        var vocabulary = Self.empty(containerId)
        let documents =
            (try? FileManager.default.contentsOfDirectory(
                at: documentsFolder(of: containerId), includingPropertiesForKeys: nil)) ?? []
        for file in [earlierFile(of: containerId)] + documents.filter({ $0.pathExtension == "json" }) {
            guard let data = try? Data(contentsOf: file), let saved = decodeVocabulary(from: data) else { continue }
            vocabulary.add(saved)
        }
        vocabularies[containerId] = vocabulary
        return vocabulary
    }

    private static func empty(_ containerId: UUID) -> ContainerVocabulary {
        ContainerVocabulary(
            containerId: containerId, lastUpdated: .distantPast, termFrequencies: [:], specificationCodes: [],
            namedEntities: [], technicalPhrases: [], documentCount: 0, chunkCount: 0)
    }

    /// Learn vocabulary from a newly ingested chunk
    /// Called during document ingestion
    func learnFromChunk(_ text: String, documentId: UUID, containerId: UUID) async {
        // Changed in place: taken out into a variable, the whole table was copied for every passage.
        // 1. Extract and count terms
        for term in extractTerms(from: text) {
            learning[documentId, default: Self.empty(containerId)].termFrequencies[term, default: 0] += 1
        }

        // 2. Detect specification codes
        for spec in SpecificationDetector.detectSpecifications(in: text) {
            learning[documentId, default: Self.empty(containerId)].specificationCodes.insert(spec.value.uppercased())
        }

        // 3. Extract named entities
        learning[documentId, default: Self.empty(containerId)].namedEntities.formUnion(extractNamedEntities(from: text))

        // 4. Extract technical phrases
        learning[documentId, default: Self.empty(containerId)].technicalPhrases.formUnion(extractTechnicalPhrases(from: text))

        learning[documentId, default: Self.empty(containerId)].chunkCount += 1
    }

    /// Learn from Vision-detected entities (emails, phones, dates, URLs, etc.)
    /// Called when structured document parsing extracts entities from tables
    func learnFromDetectedEntities(
        _ entities: [(type: String, value: String)], documentId: UUID, containerId: UUID
    ) async {
        guard !entities.isEmpty else { return }

        for entity in entities {
            // Add entity values to named entities
            learning[documentId, default: Self.empty(containerId)].namedEntities.insert(entity.value)

            // Also add to term frequencies for IDF boosting
            let normalizedValue = entity.value.lowercased()
            // Double weight for detected entities
            learning[documentId, default: Self.empty(containerId)].termFrequencies[normalizedValue, default: 0] += 2
        }

        Log.debug("[ContainerVocabularyService] Learned \(entities.count) Vision-detected entities", category: .ingestion)
        // Counts by kind only (5.8 journal); the values never enter the journal.
        if VerificationJournal.isEnabled {
            let counted = ["address", "phoneNumber", "email", "date"]
            var fields = ["library": VerificationJournal.anon(containerId), "count": "\(entities.count)"]
            for kind in counted { fields[kind] = "\(entities.filter { $0.type == kind }.count)" }
            fields["other"] = "\(entities.filter { !counted.contains($0.type) }.count)"
            VerificationJournal.record("vocabulary.learnedEntities", fields)
        }
    }

    /// Mark document ingestion complete (for IDF calculation), and keep what the document taught in its own file.
    /// - Parameter listed: the library's documents, this one included.
    func documentIngested(_ documentId: UUID, containerId: UUID, listed: Set<UUID>) async {
        guard var learned = learning.removeValue(forKey: documentId) else { return }
        learned.documentCount = 1
        learned.lastUpdated = Date()
        // Written first: a library not asked for yet is read whole, this file with it.
        await saveVocabulary(learned, of: documentId)
        vocabularies[containerId]?.add(learned)
        forgetEarlierWords(in: containerId, listed: listed)
    }

    /// Takes out what a document taught, which is deleted or about to be read again.
    /// - Parameter listed: the documents the library still has.
    func forget(_ documentId: UUID, containerId: UUID, listed: Set<UUID>) {
        learning[documentId] = nil
        let file = documentFile(documentId, in: containerId)
        if FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.removeItem(at: file)
            // Put together again from the other documents' files when it is next asked for.
            vocabularies[containerId] = nil
        }
        forgetEarlierWords(in: containerId, listed: listed)
    }

    /// Drops the file 5.9 and earlier kept, which doesn't say what came from which document, once every document the
    /// library lists has a file of its own, or it lists none.
    private func forgetEarlierWords(in containerId: UUID, listed: Set<UUID>) {
        let file = earlierFile(of: containerId)
        guard FileManager.default.fileExists(atPath: file.path),
            listed.allSatisfy({ FileManager.default.fileExists(atPath: documentFile($0, in: containerId).path) })
        else { return }
        try? FileManager.default.removeItem(at: file)
        vocabularies[containerId] = nil
    }

    /// Expand a query with container-specific terms
    /// Returns additional terms to OR with the original query
    func expandQuery(_ query: String, containerId: UUID) -> [String] {
        let vocab = vocabulary(for: containerId)
        var expansions: [String] = []

        let queryTerms = Set(query.lowercased().split(separator: " ").map(String.init))
        let queryLower = query.lowercased()

        // Add matching specification codes
        // In the order of the words, here and below: a set's own order changes with every launch, and the first 15 are kept.
        for code in vocab.specificationCodes.sorted() {
            if queryTerms.contains(where: { code.lowercased().contains($0) }) {
                expansions.append(code)
            }
        }

        // Add matching technical phrases
        for phrase in vocab.technicalPhrases.sorted() {
            let phraseWords = Set(phrase.lowercased().split(separator: " ").map(String.init))
            if !queryTerms.isDisjoint(with: phraseWords) {
                expansions.append(phrase)
            }
        }

        // Add matching named entities (Vision-detected emails, phones, addresses, etc.)
        // This helps queries like "john's email" or "contact info" find detected entities
        for entity in vocab.namedEntities.sorted() {
            let entityLower = entity.lowercased()
            // Match if query contains part of entity or entity contains query term
            if queryTerms.contains(where: { entityLower.contains($0) }) ||
               entityLower.contains(queryLower) {
                expansions.append(entity)
            }
        }

        // Add high-frequency related terms
        for term in vocab.topTerms(20) {
            if queryTerms.contains(where: { term.contains($0) || $0.contains(term) }) {
                expansions.append(term)
            }
        }

        // Deduplicate in order of first appearance and keep the first 15 (5.8). `Array(Set(...)).prefix(15)` kept a
        // different 15 expansions on every launch, because a Set's order is seeded per process, so one question could
        // search different words from one launch to the next.
        var seen = Set<String>()
        return Array(expansions.filter { seen.insert($0).inserted }.prefix(15))
    }

    /// Get boost factor for a term in this container
    /// Higher = more important to this specific container
    func boostFactor(for term: String, containerId: UUID) -> Float {
        let vocab = vocabulary(for: containerId)

        // Specification codes get highest boost
        if vocab.isSpecificationCode(term) {
            return 3.0
        }

        // Named entities get moderate boost
        if vocab.namedEntities.contains(term) {
            return 2.0
        }

        // Technical phrases
        if vocab.technicalPhrases.contains(term.lowercased()) {
            return 2.0
        }

        // IDF-based boost for other terms
        let idf = vocab.idfWeight(for: term)
        return max(1.0, idf)
    }

    /// Clear vocabulary for a container (e.g., when container is deleted)
    func clearVocabulary(for containerId: UUID) async {
        vocabularies.removeValue(forKey: containerId)
        learning = learning.filter { $0.value.containerId != containerId }
        try? FileManager.default.removeItem(at: earlierFile(of: containerId))
        try? FileManager.default.removeItem(at: documentsFolder(of: containerId))
    }

    /// Removes the words of libraries that were deleted, which 5.9 and earlier left behind (2026-12-24). A deleted
    /// library's id is never used again.
    func sweep(deletedLibraries: Set<UUID>) async {
        guard !deletedLibraries.isEmpty else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: storageURL, includingPropertiesForKeys: nil)) ?? []
        let kept = Set(files.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
        for library in kept.intersection(deletedLibraries) { await clearVocabulary(for: library) }
    }

    // MARK: - Term Extraction

    private func extractTerms(from text: String) -> [String] {
        var terms: [String] = []

        let tagger = lexicalTagger
        tagger.string = text

        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex,
            unit: .word,
            scheme: .lexicalClass,
            options: [.omitPunctuation, .omitWhitespace]
        ) { tag, range in
            guard let tag = tag else { return true }

            // Keep nouns, verbs, adjectives (content words)
            switch tag {
            case .noun, .verb, .adjective:
                let word = String(text[range]).lowercased()
                if word.count >= 3 {
                    terms.append(word)
                }
            default:
                break
            }
            return true
        }

        return terms
    }

    private func extractNamedEntities(from text: String) -> [String] {
        var entities: [String] = []

        let tagger = nameTagger
        tagger.string = text

        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex,
            unit: .word,
            scheme: .nameType,
            options: [.omitPunctuation, .joinNames]
        ) { tag, range in
            guard let tag = tag else { return true }

            switch tag {
            case .personalName, .organizationName, .placeName:
                let entity = String(text[range]).trimmingCharacters(in: .whitespaces)
                if entity.count >= 2 && entity.count <= 50 {
                    entities.append(entity)
                }
            default:
                break
            }
            return true
        }

        return entities
    }

    private func extractTechnicalPhrases(from text: String) -> [String] {
        var phrases: [String] = []

        // Capitalized multi-word phrases (e.g., "Engine Oil", "Brake Fluid")
        if let regex = Self.technicalPhrasePattern {
            let range = NSRange(text.startIndex..., in: text)
            let matches = regex.matches(in: text, options: [], range: range)

            for match in matches.prefix(20) {
                if let swiftRange = Range(match.range, in: text) {
                    let phrase = String(text[swiftRange]).lowercased()
                    if phrase.count >= 5 && phrase.count <= 40 {
                        phrases.append(phrase)
                    }
                }
            }
        }

        return phrases
    }

    /// A saved vocabulary with what was learned before it loaded added in.
    static func merged(saved: ContainerVocabulary, learnedMeanwhile: ContainerVocabulary) -> ContainerVocabulary {
        var result = saved
        result.add(learnedMeanwhile)
        return result
    }

    // MARK: - Persistence

    /// The one file a library had through 5.9.
    private func earlierFile(of containerId: UUID) -> URL {
        storageURL.appendingPathComponent("\(containerId.uuidString).json")
    }

    private func documentsFolder(of containerId: UUID) -> URL {
        storageURL.appendingPathComponent(containerId.uuidString, isDirectory: true)
    }

    private func documentFile(_ documentId: UUID, in containerId: UUID) -> URL {
        documentsFolder(of: containerId).appendingPathComponent("\(documentId.uuidString).json")
    }

    private func saveVocabulary(_ vocab: ContainerVocabulary, of documentId: UUID) async {
        let fileURL = documentFile(documentId, in: vocab.containerId)

        do {
            try FileManager.default.createDirectory(
                at: documentsFolder(of: vocab.containerId), withIntermediateDirectories: true)
            let data = try encodeVocabulary(vocab)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Log.error("[ContainerVocabularyService] Failed to save vocabulary: \(error)", category: .initialization)
        }
    }

    // MARK: - Codable Helpers
    // Actor-isolated methods that use Codable on the actor's context

    private func decodeVocabulary(from data: Data) -> ContainerVocabulary? {
        try? JSONDecoder().decode(ContainerVocabulary.self, from: data)
    }

    private func encodeVocabulary(_ vocab: ContainerVocabulary) throws -> Data {
        try JSONEncoder().encode(vocab)
    }
}

// MARK: - Future: MLUpdateTask Integration

/*
 Phase 3: On-Device Adapter Training

 When we have user feedback (thumbs up/down on answers), we can train small adapter layers:

 1. Create training pairs from user feedback:
    - Positive: (query, chunk that got thumbs up)
    - Negative: (query, chunk that got thumbs down)

 2. Use contrastive loss to train adapters:
    - Adapter output should increase similarity for positive pairs
    - Decrease similarity for negative pairs

 3. Store trained adapter weights per-container

 Example (pseudocode):

 func trainAdapter(for containerId: UUID, feedback: [(query: String, chunk: String, isPositive: Bool)]) async {
     // 1. Prepare MLBatchProvider with training data
     let batchProvider = ContrastiveBatchProvider(feedback)

     // 2. Load updatable adapter model
     guard let modelURL = OpenIntelligenceResourceBundle.url(forResource: "EmbeddingAdapter", withExtension: "mlmodelc") else { return }

     // 3. Create update task
     let updateTask = try MLUpdateTask(
         forModelAt: modelURL,
         trainingData: batchProvider,
         configuration: nil,
         completionHandler: { context in
             // Save updated model for this container
             let containerModelURL = self.adapterURL(for: containerId)
             try? context.model.write(to: containerModelURL)
         }
     )

     // 4. Run training
     updateTask.resume()
 }

 This requires:
 - Designing an updatable adapter model (small MLP or LoRA layers)
 - Collecting enough feedback (~100+ examples per container)
 - Background training when device is charging
 */
