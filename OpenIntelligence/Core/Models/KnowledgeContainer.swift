//  KnowledgeContainer.swift
//  OpenIntelligence
//
//  Defines a per-topic/library container for documents and vectors.
//  Each container can choose its own embedding provider/dimension and vector DB backend.
//  Containers provide per-library tuning for chunking, retrieval, and embedding strategies.
//

import CryptoKit
import Foundation

enum VectorDBKind: String, Codable, CaseIterable, Sendable {
    case persistentJSON // Built-in JSON persistence (baseline)
    case vecturaHNSW // Optional VecturaKit ANN index (if available)
    case inMemory // Volatile (for testing)
}

enum LibrarySyncMode: String, Codable, CaseIterable, Sendable {
    case localOnly
    case iCloudShared

    var displayName: String {
        switch self {
        case .localOnly:
            return "Local Only"
        case .iCloudShared:
            return "iCloud Sync"
        }
    }

    var shortDescription: String {
        switch self {
        case .localOnly:
            return "Stays on this device unless you export it."
        case .iCloudShared:
            return "Replicates across your devices through iCloud Sync."
        }
    }
}

struct KnowledgeContainer: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var icon: String
    var colorHex: String
    var createdAt: Date
    var description: String?

    // Retrieval/Embedding configuration
    var embeddingProviderId: String // e.g. "nl_embedding", "nl_contextual_embedding"
    var embeddingDim: Int // Native Apple dimension is 512
    /// Digest of the pipeline that produced this library's vectors. See `EmbeddingFingerprint`.
    ///
    /// Optional because containers written before this field existed have no value, and a nil
    /// fingerprint must mean "unknown, do not act" rather than "mismatched" — otherwise shipping
    /// this flags every existing library at once.
    ///
    /// Note the iCloud round trip: a sync pass (`WorkspaceSyncService.synchronizeConfiguredLibraries`) decodes
    /// `[KnowledgeContainer]` from both roots and writes the merged array back, so a device still
    /// on an older build will strip this key on its next sync. That makes a nil here ambiguous
    /// between "never had one" and "an old build dropped it", which is another reason nil is
    /// treated as unknown rather than stale.
    var embeddingFingerprint: String?
    var vectorDBKind: VectorDBKind
    var autoAdaptDimension: Bool // Auto-orchestrate chunking/embedding when enabled
    var chunkingDirective: ChunkingDirective?
    var lastSelfTuneAt: Date?

    // Retrieval tuning - controls how search results are ranked and filtered
    var retrievalConfig: RetrievalConfig

    // Stats for quick UI rendering
    var totalDocuments: Int
    var totalChunks: Int
    var dbSizeBytes: Int64
    var lastIndexedAt: Date?

    // Per-library AI feature overrides
    var autoTagOnIngestion: Bool?
    var preferredTranslationLanguage: String?
    var syncMode: LibrarySyncMode
    /// When a person last saved this library's settings (`ContainerSettingsSheet`). Sync keeps the settings of the copy
    /// saved last. Nil in a library saved by 5.9 or earlier, and in one such a version has written since.
    var settingsEditedAt: Date?

    // MARK: - Coding Keys for Migration

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, colorHex, createdAt, description
        case embeddingProviderId, embeddingDim, vectorDBKind
        case embeddingFingerprint
        case autoAdaptDimension, chunkingDirective, lastSelfTuneAt
        case retrievalConfig
        case totalDocuments, totalChunks, dbSizeBytes, lastIndexedAt
        case autoTagOnIngestion, preferredTranslationLanguage
        case syncMode, settingsEditedAt
        // Legacy key for migration
        case strictMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        // Names the app offered through 5.9 that are not symbols, so a library given one showed no icon (2026-12-24).
        // The replacements are what `LibraryIconSuggestionService` and `SFSymbolPicker` offer now. 5.9 takes the icon
        // iCloud's copy has, so a device still on it settles on the new name and does not write the old one back.
        let savedIcon = try container.decode(String.self, forKey: .icon)
        icon =
            ["microscope": "cross.vial", "anchor.circle.fill": "ferry.fill", "measuring.tape": "ruler.fill"][savedIcon]
            ?? savedIcon
        colorHex = try container.decode(String.self, forKey: .colorHex)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        embeddingProviderId = try container.decode(String.self, forKey: .embeddingProviderId)
        embeddingDim = try container.decode(Int.self, forKey: .embeddingDim)
        embeddingFingerprint = try container.decodeIfPresent(String.self, forKey: .embeddingFingerprint)
        vectorDBKind = try container.decode(VectorDBKind.self, forKey: .vectorDBKind)
        autoAdaptDimension = try container.decodeIfPresent(Bool.self, forKey: .autoAdaptDimension) ?? false
        chunkingDirective = try container.decodeIfPresent(ChunkingDirective.self, forKey: .chunkingDirective)
        lastSelfTuneAt = try container.decodeIfPresent(Date.self, forKey: .lastSelfTuneAt)
        totalDocuments = try container.decodeIfPresent(Int.self, forKey: .totalDocuments) ?? 0
        totalChunks = try container.decodeIfPresent(Int.self, forKey: .totalChunks) ?? 0
        dbSizeBytes = try container.decodeIfPresent(Int64.self, forKey: .dbSizeBytes) ?? 0
        lastIndexedAt = try container.decodeIfPresent(Date.self, forKey: .lastIndexedAt)
        settingsEditedAt = try container.decodeIfPresent(Date.self, forKey: .settingsEditedAt)

        autoTagOnIngestion = try container.decodeIfPresent(Bool.self, forKey: .autoTagOnIngestion)
        preferredTranslationLanguage = try container.decodeIfPresent(String.self, forKey: .preferredTranslationLanguage)
        syncMode = try container.decodeIfPresent(LibrarySyncMode.self, forKey: .syncMode)
            ?? ((UserDefaults.standard.object(forKey: WorkspaceSyncService.syncEnabledDefaultsKey) as? Bool ?? false)
                ? .iCloudShared
                : .localOnly)

        if let config = try container.decodeIfPresent(RetrievalConfig.self, forKey: .retrievalConfig) {
            retrievalConfig = config
        } else if let strictMode = try container.decodeIfPresent(Bool.self, forKey: .strictMode) {
            var config = RetrievalConfig.default
            config.minSimilarity = strictMode ? 0.52 : 0.35
            retrievalConfig = config
        } else {
            retrievalConfig = .default
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(icon, forKey: .icon)
        try container.encode(colorHex, forKey: .colorHex)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encode(embeddingProviderId, forKey: .embeddingProviderId)
        try container.encode(embeddingDim, forKey: .embeddingDim)
        try container.encodeIfPresent(embeddingFingerprint, forKey: .embeddingFingerprint)
        try container.encode(vectorDBKind, forKey: .vectorDBKind)
        try container.encode(autoAdaptDimension, forKey: .autoAdaptDimension)
        try container.encodeIfPresent(chunkingDirective, forKey: .chunkingDirective)
        try container.encodeIfPresent(lastSelfTuneAt, forKey: .lastSelfTuneAt)
        try container.encode(retrievalConfig, forKey: .retrievalConfig)
        try container.encode(totalDocuments, forKey: .totalDocuments)
        try container.encode(totalChunks, forKey: .totalChunks)
        try container.encode(dbSizeBytes, forKey: .dbSizeBytes)
        try container.encodeIfPresent(lastIndexedAt, forKey: .lastIndexedAt)
        try container.encodeIfPresent(autoTagOnIngestion, forKey: .autoTagOnIngestion)
        try container.encodeIfPresent(preferredTranslationLanguage, forKey: .preferredTranslationLanguage)
        try container.encode(syncMode, forKey: .syncMode)
        try container.encodeIfPresent(settingsEditedAt, forKey: .settingsEditedAt)
    }

    init(
        id: UUID = UUID(),
        name: String,
        icon: String = "folder.fill",
        colorHex: String = "#4F46E5",
        createdAt: Date = Date(),
        description: String? = nil,
        embeddingProviderId: String = "coreml_sentence_embedding", // Silver bullet: CoreML 384-dim
            embeddingDim: Int = 384, // Matches actual CoreMLSentenceEmbeddingProvider output
        embeddingFingerprint: String? = nil,
        vectorDBKind: VectorDBKind = .persistentJSON,
        autoAdaptDimension: Bool = true,
        chunkingDirective: ChunkingDirective? = nil,
        lastSelfTuneAt: Date? = nil,
        retrievalConfig: RetrievalConfig = .default,
        totalDocuments: Int = 0,
        totalChunks: Int = 0,
        dbSizeBytes: Int64 = 0,
        lastIndexedAt: Date? = nil,
        autoTagOnIngestion: Bool? = nil,
        preferredTranslationLanguage: String? = nil,
        syncMode: LibrarySyncMode = .localOnly,
        settingsEditedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.createdAt = createdAt
        self.description = description
        self.embeddingProviderId = embeddingProviderId
        self.embeddingDim = embeddingDim
        self.embeddingFingerprint = embeddingFingerprint
        self.vectorDBKind = vectorDBKind
        self.autoAdaptDimension = autoAdaptDimension
        self.chunkingDirective = chunkingDirective
        self.lastSelfTuneAt = lastSelfTuneAt
        self.retrievalConfig = retrievalConfig
        self.totalDocuments = totalDocuments
        self.totalChunks = totalChunks
        self.dbSizeBytes = dbSizeBytes
        self.lastIndexedAt = lastIndexedAt
        self.autoTagOnIngestion = autoTagOnIngestion
        self.preferredTranslationLanguage = preferredTranslationLanguage
        self.syncMode = syncMode
        self.settingsEditedAt = settingsEditedAt
    }

    // MARK: - Factory Methods

    /// Create a high-accuracy container using CoreML Sentence Embedding
    /// Uses semantic embeddings optimized for retrieval
    /// Best for: research, medical, legal, or any high-stakes documents
    static func highAccuracy(
        name: String,
        icon: String = "sparkles",
        colorHex: String = "#10B981",
        description: String? = nil
    ) -> KnowledgeContainer {
        KnowledgeContainer(
            name: name,
            icon: icon,
            colorHex: colorHex,
            description: description ?? "High-accuracy container with semantic embeddings",
            embeddingProviderId: "coreml_sentence_embedding",
            embeddingDim: 384, // CoreMLSentenceEmbedding outputs 384-dim
            vectorDBKind: .persistentJSON,
            autoAdaptDimension: true,  // Enabled by default for optimal chunking
            retrievalConfig: .highAccuracy
        )
    }
}

// MARK: - Retrieval Configuration

/// Controls how search results are ranked, filtered, and fused.
struct RetrievalConfig: Codable, Equatable, Sendable {
    /// Minimum cosine similarity required for a chunk to be considered relevant (0.0-1.0)
    /// Higher values = stricter filtering, fewer but more relevant results
    var minSimilarity: Float

    /// Weight given to vector (semantic) similarity in hybrid search (0.0-1.0)
    /// Higher = rely more on embeddings, lower = rely more on keywords
    var vectorWeight: Float

    /// Weight given to BM25 (keyword) matching in hybrid search (0.0-1.0)
    /// Should typically sum with vectorWeight to ~1.0
    var lexicalWeight: Float

    /// MMR (Maximal Marginal Relevance) lambda parameter (0.0-1.0)
    /// Higher = favor relevance, lower = favor diversity in results
    var mmrLambda: Float

    /// Minimum number of confident chunks required before generating a response
    /// If fewer chunks pass minSimilarity, the system may decline to answer
    var minConfidentChunks: Int

    /// Whether to apply stricter citation requirements
    /// When true, responses must cite sources more explicitly
    var requireExplicitCitations: Bool

    // MARK: - Presets

    /// Default balanced configuration for general use.
    /// UNIVERSAL: Equal weight — let query intent classification do the fine-tuning,
    /// not a static bias. OCR'd text is noisy; BM25-heavy defaults kill retrieval
    /// for queries like "fuel tank capacity" where the OCR says "Fuel Capacity".
    static let `default` = RetrievalConfig(
        minSimilarity: 0.28,
        vectorWeight: 0.50,
        lexicalWeight: 0.50,
        mmrLambda: 0.6,
        minConfidentChunks: 1,
        requireExplicitCitations: false
    )

    /// High-accuracy preset for research, medical, legal content
    static let highAccuracy = RetrievalConfig(
        minSimilarity: 0.50,
        vectorWeight: 0.75,
        lexicalWeight: 0.25,
        mmrLambda: 0.8,
        minConfidentChunks: 2,
        requireExplicitCitations: true
    )

    /// Permissive preset for creative/exploratory queries
    static let exploratory = RetrievalConfig(
        minSimilarity: 0.25,
        vectorWeight: 0.6,
        lexicalWeight: 0.4,
        mmrLambda: 0.5,
        minConfidentChunks: 1,
        requireExplicitCitations: false
    )

    /// For technical/structured documents (PDFs, manuals, specs).
    /// UNIVERSAL: Slightly favor keywords for exact term matching, but keep
    /// vector search strong. OCR noise means BM25 alone is unreliable.
    static let technicalManual = RetrievalConfig(
        minSimilarity: 0.22,
        vectorWeight: 0.45,
        lexicalWeight: 0.55,
        mmrLambda: 0.5,
        minConfidentChunks: 1,
        requireExplicitCitations: false
    )

    // MARK: - Comparison Helpers

    /// Checks if this config is approximately equal to another preset (within tolerance).
    /// Useful for detecting which preset the user is currently using.
    func isCloseTo(_ other: RetrievalConfig, tolerance: Float = 0.08) -> Bool {
        abs(minSimilarity - other.minSimilarity) <= tolerance &&
            abs(vectorWeight - other.vectorWeight) <= tolerance &&
            abs(mmrLambda - other.mmrLambda) <= tolerance
    }

    /// Human-readable summary of the current configuration
    var summary: String {
        if isCloseTo(.default) { return "Balanced" }
        if isCloseTo(.highAccuracy) { return "High Precision" }
        if isCloseTo(.technicalManual) { return "Technical Manual" }
        if isCloseTo(.exploratory) { return "Exploratory" }
        return "Custom"
    }

    // MARK: - Content-Aware Config Recommendation

    /// Recommends optimal RetrievalConfig based on document types in the container.
    /// Call this after ingestion to auto-tune retrieval settings.
    static func recommended(forDocumentTypes types: [DocumentType]) -> RetrievalConfig {
        guard !types.isEmpty else { return .default }

        // Count document categories
        var codeCount = 0
        var structuredDataCount = 0
        var narrativeCount = 0

        for type in types {
            switch type {
            case .swift, .python, .javascript, .typescript, .java,
                 .cpp, .c, .objc, .go, .rust, .ruby, .php, .html,
                 .css, .json, .xml, .yaml, .sql, .shell, .code:
                // Code files benefit from exact keyword matching
                codeCount += 1

            case .csv, .excel, .numbers:
                // True structured data corpora benefit from stronger lexical matching.
                structuredDataCount += 1

            case .pdf, .markdown, .text, .rtf,
                 .word, .powerpoint, .pages, .keynote,
                 .image, .png, .jpeg, .heic, .tiff, .gif:
                // Treat these as semantically mixed by default.
                // File format alone should not force technical-manual behavior.
                narrativeCount += 1

            case .audio, .video, .m4a, .mp3, .wav, .mp4, .mov:
                // Transcribed audio/video - treat as narrative
                narrativeCount += 1

            case .unknown:
                narrativeCount += 1
            }
        }

        let total = types.count

        // Determine dominant category
        if codeCount > total / 2 {
            // Majority code: use technical manual preset (heavy keyword matching)
            Log.debug(
                "[RetrievalConfig] Auto-recommended: technicalManual (code-heavy corpus: \(codeCount)/\(total))",
                category: .retrieval
            )
            return .technicalManual
        } else if structuredDataCount >= 2 && structuredDataCount * 3 >= total * 2 {
            // Strongly structured data corpus: use technical/manual preset.
            Log.debug(
                "[RetrievalConfig] Auto-recommended: technicalManual (structured data corpus: \(structuredDataCount)/\(total))",
                category: .retrieval
            )
            return .technicalManual
        } else if narrativeCount >= total / 2 {
            // Mostly narrative: use default balanced
            Log.debug(
                "[RetrievalConfig] Auto-recommended: default (narrative corpus: \(narrativeCount)/\(total))",
                category: .retrieval
            )
            return .default
        }

        // Mixed content: use default
        Log.debug(
            "[RetrievalConfig] Auto-recommended: default (mixed corpus)",
            category: .retrieval
        )
        return .default
    }
}

struct ChunkingDirective: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case baseline
        case auto
        case manual
    }

    let source: Source
    let strategy: String
    let targetWordWindow: Int
    let overlapWords: Int
    let rationale: [String]
    let updatedAt: Date

    init(
        source: Source,
        strategy: String,
        targetWordWindow: Int,
        overlapWords: Int,
        rationale: [String] = [],
        updatedAt: Date = Date()
    ) {
        self.source = source
        self.strategy = strategy
        self.targetWordWindow = targetWordWindow
        self.overlapWords = overlapWords
        self.rationale = rationale
        self.updatedAt = updatedAt
    }

    nonisolated static func == (lhs: ChunkingDirective, rhs: ChunkingDirective) -> Bool {
        lhs.source == rhs.source &&
        lhs.strategy == rhs.strategy &&
        lhs.targetWordWindow == rhs.targetWordWindow &&
        lhs.overlapWords == rhs.overlapWords &&
        lhs.rationale == rhs.rationale &&
        lhs.updatedAt == rhs.updatedAt
    }
}

// MARK: - App Support Paths

enum AppSupportPaths {
    nonisolated static func configureBaseDir(_ url: URL?) {
        OpenIntelligenceRuntimePaths.setBaseDirectory(url)
    }

    /// Pin both runtime directories for the life of the process. Later `configureBaseDir` and
    /// `configureLocalCacheDir` calls are refused, which is what keeps a harness-supplied storage
    /// override alive across `WorkspaceSyncService`'s workspace activation.
    nonisolated static func pinRuntimeDirectories(base: URL, localCache: URL) {
        OpenIntelligenceRuntimePaths.pinOverrides(base: base, localCache: localCache)
    }

    nonisolated static func configureLocalCacheDir(_ url: URL?) {
        OpenIntelligenceRuntimePaths.setLocalCacheDirectory(url)
    }

    nonisolated static func resetRuntimeDirectories() {
        OpenIntelligenceRuntimePaths.resetOverrides()
    }

    nonisolated static func baseDir() -> URL {
        OpenIntelligenceRuntimePaths.baseDirectory()
    }

    nonisolated static func localCacheDir() -> URL {
        OpenIntelligenceRuntimePaths.localCacheDirectory()
    }

    nonisolated static func containersListURL() -> URL {
        baseDir().appendingPathComponent("containers.json")
    }

    nonisolated static func documentsMetadataURL() -> URL {
        baseDir().appendingPathComponent("documents_metadata.json")
    }

    nonisolated static func documentsListURL(containerId: UUID) -> URL {
        baseDir().appendingPathComponent("documents_\(containerId.uuidString).json")
    }

    nonisolated static func vectorsFileURL(containerId: UUID) -> URL {
        // Persistent JSON vector DB file per container
        baseDir().appendingPathComponent("vector_database_\(containerId.uuidString).json")
    }

    nonisolated static func chatHistoryURL(containerId: UUID) -> URL {
        baseDir().appendingPathComponent("chat_history_\(containerId.uuidString).json")
    }

    nonisolated static func suggestedQuestionsURL(containerId: UUID) -> URL {
        baseDir().appendingPathComponent("suggested_questions_\(containerId.uuidString).json")
    }

    nonisolated static func ingestionQueueURL() -> URL {
        baseDir().appendingPathComponent("ingestion_queue.json")
    }

    nonisolated static func importedDocumentsDirectoryURL() -> URL {
        let directory = baseDir().appendingPathComponent("ImportedDocuments", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Whether a file is the app's own copy, and so the app's to delete: directly in its ImportedDocuments folder, with
    /// symbolic links followed. Through 5.9 any path with that word in it counted. The Mac's photo panel in Chat queues
    /// the person's own file, and since 5.9.1 the Mac app may write what the person picks (found 2026-12-25).
    nonisolated static func isImportedCopy(_ file: URL) -> Bool {
        let folder = file.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath()
        return folder.path == importedDocumentsDirectoryURL().resolvingSymlinksInPath().path
    }

    nonisolated static func documentURL(forRelativePath relativePath: String) -> URL {
        baseDir().appendingPathComponent(relativePath)
    }

    nonisolated static func relativePath(for url: URL) -> String? {
        let rootPath = baseDir().standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        guard filePath.hasPrefix(rootPrefix) else { return nil }
        return String(filePath.dropFirst(rootPrefix.count))
    }

    /// A free name in ImportedDocuments for a file about to be copied there.
    ///
    /// A name is taken by a file, and also by a listed document whose own file isn't here, when this one holds something
    /// else: a synced library lists its documents before their files arrive. Through 5.9 another file of that name took
    /// it, read as "Already imported", and was then shown as that document's (found 2026-12-25). The same file added
    /// again still gets the name, which puts the missing one back.
    /// - Parameters:
    ///   - digest: the SHA-256 of what is about to be stored. Nil, when it can't be read, is another file's.
    ///   - refused: places where a file turned up between the choice and the copy (`storeImportedFile`).
    nonisolated static func nextAvailableImportedDocumentURL(
        preferredFileName: String, digest: () -> String?, listed: ImportedFileList, refused: Set<URL> = []
    ) -> URL {
        let directory = importedDocumentsDirectoryURL()
        let sanitizedFileName = preferredFileName.replacingOccurrences(of: "/", with: "-")
        let nsName = sanitizedFileName as NSString
        let ext = nsName.pathExtension
        let stem = nsName.deletingPathExtension.isEmpty ? "Document" : nsName.deletingPathExtension

        var candidateName = sanitizedFileName.isEmpty ? "Document" : sanitizedFileName
        var counter = 2
        var candidateURL = directory.appendingPathComponent(candidateName)

        func isTaken(_ url: URL) -> Bool {
            if refused.contains(url) || FileManager.default.fileExists(atPath: url.path) { return true }
            // Any name may be a document's when the list can't be read, and a numbered one least likely.
            if listed.isUnreadable { return counter == 2 || listed.mayName(url.lastPathComponent) }
            let owners = listed.hashes(ofFileNamed: url.lastPathComponent)
            guard !owners.isEmpty else { return false }
            guard let contents = digest() else { return true }
            return !owners.contains(contents)
        }

        while isTaken(candidateURL) {
            candidateName = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            candidateURL = directory.appendingPathComponent(candidateName)
            counter += 1
        }

        return candidateURL
    }

    /// Puts a file in ImportedDocuments with `put`, under the first name that is free for it, and returns where it is.
    ///
    /// Nothing holds a name between the choice and the copy, so of two files added at once the second found the first
    /// there and failed. It gets the next name now, as long as `put` refuses to replace a file.
    /// - Parameters:
    ///   - digest: asked for once at most, and only when a listed document has the name.
    ///   - listed: the saved list, read once for several files.
    nonisolated static func storeImportedFile(
        named preferredFileName: String, digest: () -> String?, listed: ImportedFileList = .saved(),
        put: (URL) throws -> Void
    ) throws -> URL {
        var known: String??
        func contents() -> String? {
            if let known { return known }
            let read = digest()
            known = .some(read)
            return read
        }
        var refused: Set<URL> = []
        while true {
            let place = nextAvailableImportedDocumentURL(
                preferredFileName: preferredFileName, digest: contents, listed: listed, refused: refused)
            do {
                try put(place)
                return place
            } catch let error as CocoaError where error.code == .fileWriteFileExists && refused.count < 1_000 {
                refused.insert(place)
            }
        }
    }

    /// The file to copy for one a person picked, and its name. A symbolic link or a Finder alias stands for the file it
    /// leads to: `copyItem` copies the link alone, so through 5.9 the document was lost when the original moved or was
    /// deleted, and an alias was stored as itself (found 2026-12-25). One that can't be followed throws, with the reason.
    /// The name is the picked one, unless that has lost the file's type, as Finder's "Lease.pdf alias" has.
    /// The caller starts access on `picked`.
    nonisolated static func pickedFile(at picked: URL) throws -> (file: URL, name: String) {
        // True for a symbolic link too.
        let link = try? picked.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
        guard link?.isAliasFile == true || link?.isSymbolicLink == true else { return (picked, picked.lastPathComponent) }
        func refused(_ code: CocoaError.Code, _ reason: String) -> CocoaError {
            CocoaError(code, userInfo: [NSLocalizedDescriptionKey: reason])
        }
        let what = link?.isSymbolicLink == true ? "a link to" : "an alias of"
        let original = try? URL(resolvingAliasFileAt: picked, options: [.withoutUI, .withoutMounting])
        let values = try? original?.resourceValues(forKeys: [.isAliasFileKey, .isDirectoryKey, .isPackageKey])
        guard let original, let values, values.isAliasFile != true else {
            throw refused(
                .fileReadNoSuchFile, "This is \(what) a file that can't be opened from here. Add the original file instead.")
        }
        if values.isPackage == true {
            throw refused(
                .fileReadUnknown,
                "This is \(what) a kind of file that can't be imported. Export it as a PDF and add that instead.")
        }
        if values.isDirectory == true {
            throw refused(.fileReadUnknown, "This is \(what) a folder. Add the folder itself instead.")
        }
        let keepsItsType = picked.pathExtension.lowercased() == original.pathExtension.lowercased()
        return (original, keepsItsType ? picked.lastPathComponent : original.lastPathComponent)
    }

    /// `storeImportedFile` for a file a person picked, or one an action was handed. The caller starts access on it.
    nonisolated static func storePickedFile(
        at picked: URL, named preferredFileName: String? = nil, listed: ImportedFileList = .saved()
    ) throws -> URL {
        let (file, name) = try pickedFile(at: picked)
        return try storeImportedFile(
            named: preferredFileName ?? name, digest: { sha256(of: file) }, listed: listed,
            put: { try FileManager.default.copyItem(at: file, to: $0) })
    }

    /// Which names in ImportedDocuments the saved documents of any library have, and what their files hold.
    nonisolated struct ImportedFileList: Sendable {
        /// There is a list, and it can't be read, so nothing says which names its documents have.
        private(set) var isUnreadable = false
        /// What an unreadable list holds, as text, where a name can still be looked for.
        private var unreadText = ""
        /// Some entry doesn't say which file is its own.
        private(set) var leavesAFileOut = false
        private var documentsByPath: [String: [(id: UUID?, path: String, hash: String?)]] = [:]

        /// One saved document, as far as it can be read. A list can hold an entry this version doesn't know, and through
        /// 2026-12-25 one like that turned the check off for all the others.
        private struct Entry: Decodable {
            var id: UUID?
            var path: String?
            /// Missing from documents imported before the app kept one. Those can't be told from another file.
            var fileHash: String?

            private enum CodingKeys: String, CodingKey { case id, storageRelativePath, fileURL, fileHash }

            init(from decoder: any Decoder) throws {
                guard let fields = try? decoder.container(keyedBy: CodingKeys.self) else { return }
                id = try? fields.decode(UUID.self, forKey: .id)
                fileHash = try? fields.decode(String.self, forKey: .fileHash)
                path = try? fields.decode(String.self, forKey: .storageRelativePath)
                // A document from before the app kept that, or one whose file is elsewhere.
                if path == nil, let file = try? fields.decode(URL.self, forKey: .fileURL) {
                    path = AppSupportPaths.relativePath(for: file) ?? file.path
                }
            }
        }

        /// The list at `url`. None yet is an empty one.
        static func saved(at url: URL = documentsMetadataURL()) -> ImportedFileList {
            var list = ImportedFileList()
            do {
                for entry in try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url)) {
                    guard let path = entry.path else {
                        list.leavesAFileOut = true
                        continue
                    }
                    list.documentsByPath[path.lowercased(), default: []].append((entry.id, path, entry.fileHash))
                }
            } catch CocoaError.fileReadNoSuchFile {
            } catch {
                list.isUnreadable = true
                list.unreadText = (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self).lowercased() } ?? ""
            }
            return list
        }

        /// Whether an unreadable list has this name anywhere in it.
        func mayName(_ name: String) -> Bool { unreadText.contains(name.lowercased()) }

        /// The documents with a file of this name, in any spelling: a Mac's disk doesn't tell "lease.pdf" from "Lease.pdf".
        func documents(ofFileNamed name: String) -> [(id: UUID?, path: String, hash: String?)] {
            documentsByPath["ImportedDocuments/\(name)".lowercased()] ?? []
        }

        func hashes(ofFileNamed name: String) -> [String] { documents(ofFileNamed: name).compactMap(\.hash) }
    }

    /// SHA-256 in the form `Document.fileHash` has.
    nonisolated static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// A file's SHA-256 in the same form, or nil when it can't be read whole.
    nonisolated static func sha256(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while try autoreleasepool(invoking: {
                guard let next = try handle.read(upToCount: 1_048_576), !next.isEmpty else { return false }
                hasher.update(data: next)
                return true
            }) {}
        } catch { return nil }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func continuedIngestionStatusURL() -> URL {
        localCacheDir().appendingPathComponent("continued_ingestion_status.json")
    }

    nonisolated static func continuedQueryStateURL() -> URL {
        localCacheDir().appendingPathComponent("continued_query_state.json")
    }

    nonisolated static func continuedQueryStatusURL() -> URL {
        localCacheDir().appendingPathComponent("continued_query_status.json")
    }
}
