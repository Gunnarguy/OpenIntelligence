//  LibraryVisualizationEngine.swift
//  OpenIntelligence
//
//  Adaptive visualization intelligence that profiles each library and
//  generates contextually relevant insights and visualization recommendations.
//  Dynamically adjusts when content changes.

import Combine
import Foundation
import CryptoKit
import SwiftUI

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Library Profile

/// Comprehensive profile of a library's content and usage patterns
struct LibraryProfile: Equatable {
    let containerId: UUID
    let timestamp: Date

    // Content metrics
    let documentCount: Int
    /// The passages this profile was built from.
    let chunkCount: Int
    /// The passages the library holds. More than `chunkCount` when the library is larger than a
    /// map reads at once and the profile was built from an even sample of it.
    let libraryPassageCount: Int
    /// Counted when `chunkCount` is the whole library, and scaled up from the sample otherwise.
    let totalWords: Int
    let avgChunkSize: Int

    // Diversity & structure
    let topicDiversity: Float // 0-1: how evenly the passages are spread over the topics
    let clusterQuality: Float // Silhouette-like score
    let dominantTopics: [TopicCluster]
    let contentMix: [ContentCategory: Float]

    // Usage patterns
    let retrievalActivity: RetrievalActivity
    let hotChunks: [HotChunk] // Most retrieved
    let coldZones: Int // Chunks never retrieved
    /// How many passages the questions in the history found, a passage found twice counted twice.
    let retrievalCount: Int
    /// The document the most questions used.
    let topSource: TopSource?

    // Temporal
    let recentAdditions: [RecentAddition]
    let libraryAge: TimeInterval

    // Computed properties
    var sizeCategory: LibrarySizeCategory {
        switch documentCount {
        case 0: return .empty
        case 1 ... 3: return .tiny
        case 4 ... 10: return .small
        case 11 ... 50: return .medium
        case 51 ... 200: return .large
        default: return .massive
        }
    }

    var isSampled: Bool {
        libraryPassageCount > chunkCount
    }

    /// The passages questions have used, and those none has: counted when the analysis read the whole library, a share
    /// of it otherwise, as a count of the sample beside the library's own passages read as the library's (2026-12-24).
    var usedText: String { isSampled ? share(chunkCount - coldZones) : (chunkCount - coldZones).formatted() }
    var unusedText: String { isSampled ? unusedShare : coldZones.formatted() }
    var unusedShare: String { share(coldZones) }

    private func share(_ count: Int) -> String {
        // A sample can miss every passage that questions used, which doesn't make the used ones none.
        if isSampled, retrievalCount > 0 {
            if count == 0 { return "<1%" }
            if count == chunkCount { return ">99%" }
        }
        let percent = count * 100 / max(chunkCount, 1)
        return count > 0 && percent == 0 ? "<1%" : "\(percent)%"
    }

    /// How evenly the passages are spread over the topics. One topic has nothing to be even with, and its 0% read as
    /// the most uneven a library can be.
    var balanceText: String {
        dominantTopics.count < 2 ? "–" : String(format: "%.0f%%", topicDiversity * 100)
    }

    var isHighlyActive: Bool {
        retrievalActivity == .heavy || retrievalActivity == .moderate
    }

    var hasRecentChanges: Bool {
        !recentAdditions.isEmpty
    }

    var isDiverse: Bool {
        topicDiversity > 0.6
    }

    var isFocused: Bool {
        topicDiversity < 0.3 && dominantTopics.count <= 2
    }
}

enum LibrarySizeCategory: String, CaseIterable {
    case empty = "Empty"
    case tiny = "Tiny" // 1-3 docs
    case small = "Small" // 4-10 docs
    case medium = "Medium" // 11-50 docs
    case large = "Large" // 51-200 docs
    case massive = "Massive" // 200+ docs

    var icon: String {
        switch self {
        case .empty: return "folder"
        case .tiny: return "doc.on.doc"
        case .small: return "square.stack"
        case .medium: return "square.stack.3d.up"
        case .large: return "building.columns"
        case .massive: return "globe"
        }
    }
}

enum RetrievalActivity: String, CaseIterable {
    case none = "No queries yet"
    case light = "Light usage"
    case moderate = "Moderate usage"
    case heavy = "Heavy usage"

    var icon: String {
        switch self {
        case .none: return "zzz"
        case .light: return "flame"
        case .moderate: return "flame.fill"
        case .heavy: return "bolt.fill"
        }
    }

    var color: Color {
        switch self {
        case .none: return .secondary
        case .light: return .blue
        case .moderate: return .orange
        case .heavy: return .red
        }
    }
}

nonisolated enum ContentCategory: String, CaseIterable, Identifiable, Sendable {
    case technical = "Technical"
    case legal = "Legal"
    case academic = "Academic"
    case creative = "Creative"
    case business = "Business"
    case reference = "Reference"
    case mixed = "Mixed"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .technical: return "cpu"
        case .legal: return "scale.3d"
        case .academic: return "graduationcap"
        case .creative: return "paintbrush"
        case .business: return "briefcase"
        case .reference: return "books.vertical"
        case .mixed: return "square.stack.3d.down.right"
        }
    }

    var color: Color {
        switch self {
        case .technical: return .blue
        case .legal: return .purple
        case .academic: return .green
        case .creative: return .orange
        case .business: return .indigo
        case .reference: return .teal
        case .mixed: return .gray
        }
    }

    /// A passage's category from its words (`AtlasLabeling.terms(in:)`) and its keywords, tried in this order. Whole
    /// words: through 5.6 each word was searched for inside the passage's text, so "api" matched "capital", "code"
    /// matched "barcode" and "data" matched "metadata", and a passage that held none of the words was searched 29
    /// times, which took 3.5 s for 6,000 such passages on the main thread (a Mac, built -O, 2026-10-15). Because a
    /// whole word no longer matches inside a longer one, the lists carry the plurals and the longer words the old
    /// search caught on purpose ("database", "researchers", "marketing"). A word glued into an identifier, such as
    /// `apiClient`, no longer counts.
    static func of(terms: Set<String>, keywords: [String]) -> ContentCategory {
        let keywordSet = Set(keywords.map { $0.lowercased() })
        if technicalWords.contains(where: { terms.contains($0) || keywordSet.contains($0) }) { return .technical }
        if legalWords.contains(where: { terms.contains($0) }) { return .legal }
        if academicWords.contains(where: { terms.contains($0) }) { return .academic }
        if businessWords.contains(where: { terms.contains($0) }) { return .business }
        return .mixed
    }

    private static let technicalWords = [
        "api", "apis", "function", "functions", "functional", "code", "codes", "codebase", "coding", "algorithm",
        "algorithms", "algorithmic", "implementation", "implementations", "software", "system", "systems", "data",
        "database", "databases", "dataset", "datasets",
    ]
    private static let legalWords = [
        "agreement", "agreements", "contract", "contracts", "contractual", "liability", "liabilities", "terms",
        "hereby", "pursuant", "clause", "clauses",
    ]
    private static let academicWords = [
        "research", "researcher", "researchers", "researched", "study", "studies", "hypothesis", "hypotheses",
        "methodology", "methodologies", "findings", "abstract", "abstracts", "conclusion", "conclusions",
    ]
    private static let businessWords = [
        "revenue", "revenues", "market", "markets", "marketing", "strategy", "strategies", "strategic", "growth",
        "stakeholder", "stakeholders", "roi", "kpi", "kpis",
    ]
}

struct TopicCluster: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let keywords: [String]
    let chunkCount: Int
    let percentage: Float
    let color: Color
    let representativeSnippet: String
    let chunkIds: Set<UUID>

    init(
        name: String,
        keywords: [String],
        chunkCount: Int,
        percentage: Float,
        color: Color,
        representativeSnippet: String,
        chunkIds: Set<UUID> = []
    ) {
        self.name = name
        self.keywords = keywords
        self.chunkCount = chunkCount
        self.percentage = percentage
        self.color = color
        self.representativeSnippet = representativeSnippet
        self.chunkIds = chunkIds
    }
}

struct HotChunk: Identifiable, Equatable {
    let id: UUID
    let documentName: String
    let snippet: String
    let retrievalCount: Int
    let avgSimilarity: Float
    let lastAccessed: Date
}

/// The document most questions used, and in how many of them.
nonisolated struct TopSource: Equatable, Codable, Sendable {
    let documentName: String
    let questions: Int
    let ofQuestions: Int
}

struct RecentAddition: Identifiable, Equatable {
    let id: UUID
    let documentName: String
    let addedAt: Date
    let chunkCount: Int
    /// How well it fits with existing content. Nil when nothing was compared: a short document can have no passage in the
    /// sample a large library is analysed from, and was then given a made-up 50% (2026-12-24).
    let integrationScore: Float?
    let nearestTopics: [String]
}

// MARK: - Visualization Recommendations

/// A visualization insight card that the engine recommends showing
struct VisualizationInsight: Identifiable, Equatable {
    let id = UUID()
    let type: InsightType
    let priority: InsightPriority
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    let action: InsightAction
    let metrics: [InsightMetric]

    enum InsightType: String, CaseIterable {
        case topicMap // Show topic distribution
        case documentNetwork // Show doc relationships
        case retrievalHotspots // Show retrieval patterns
        case newContentFit // Show how new content integrates
        case clusterHealth // Show clustering quality
        case coverageGaps // Show under-utilized content
        case focusedLibrary // Highlight focused nature
        case diverseLibrary // Highlight diversity
        case anchorDocument // Show most-retrieved doc
        case growthTrend // Show library growth over time
    }

    enum InsightPriority: Int, Comparable {
        case critical = 0
        case high = 1
        case medium = 2
        case low = 3

        static func < (lhs: InsightPriority, rhs: InsightPriority) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    enum InsightAction {
        case showTopicMap
        case showRetrievalChart
        case showEmbedding3D
        case showTimeline
        case expandDetail
    }

    struct InsightMetric: Identifiable, Equatable {
        let id = UUID()
        let label: String
        let value: String
        let trend: Trend?

        enum Trend: Equatable {
            case up(String)
            case down(String)
            case stable
        }
    }
}

// MARK: - Phase 2.15 Interactive Visualization Types

/// Edge between two documents with similarity weight
struct DocumentEdge: Identifiable {
    let id = UUID()
    let sourceIndex: Int
    let targetIndex: Int
    let similarity: Float
}

/// Node for force-directed document graph
struct DocumentNode: Identifiable {
    let id: UUID
    let name: String
    let chunkCount: Int
    var position: CGPoint
    let color: Color
}

/// Result of a chunk similarity matrix computation
struct SimilarityMatrix {
    let labels: [String]
    let values: [[Float]]
    let chunkIDs: [UUID]
}

/// Inspectable chunk detail for tap-to-inspect
struct ChunkDetail: Identifiable {
    let id: UUID
    let documentName: String
    let snippet: String
    let chunkIndex: Int
    let totalChunks: Int
    let wordCount: Int
    let topKeywords: [String]
    let embedding: [Float]?
}

/// Time-series snapshot for animation
struct EmbeddingSnapshot: Identifiable {
    let id = UUID()
    let date: Date
    let pointIndex: Int
    let documentName: String
}

// MARK: - Library Visualization Engine

@MainActor
final class LibraryVisualizationEngine: ObservableObject {
    static let shared = LibraryVisualizationEngine()

    @Published private(set) var currentProfile: LibraryProfile?
    @Published private(set) var insights: [VisualizationInsight] = []
    @Published private(set) var recommendedViews: [RecommendedView] = []
    @Published private(set) var isAnalyzing = false
    @Published private(set) var lastAnalyzed: Date?

    private var analysisTask: Task<Void, Never>?
    private var profileCache: [UUID: LibraryProfile] = [:]

    /// What the profile on screen was built from (5.8). The Atlas view starts an analysis each time it appears, and the
    /// view's own record of what it loaded resets with the view, so every visit rebuilt the profile: on his iPhone on
    /// 2026-11-05 three visits in two minutes started three analyses of 6,000 passages, the first 61.5 s, during a Deep
    /// Think answer. The same inputs give the same profile, so a visit with the same inputs keeps it.
    private var analyzedInputs: AnyHashable?

    /// Whether the profile on screen was built from these inputs and no analysis is running.
    func hasProfile(builtFrom inputs: AnyHashable) -> Bool {
        analyzedInputs == inputs && currentProfile != nil && !isAnalyzing
    }

    /// Whether the profile on screen is this library's and was built from passages.
    func hasProfile(of containerId: UUID) -> Bool {
        guard let currentProfile, currentProfile.containerId == containerId else { return false }
        return currentProfile.chunkCount > 0
    }

    /// What the running analysis was started from, so a second visit with the same inputs waits for it instead of
    /// cancelling it and starting over (5.8): on the owner's iPhone on 2026-11-13 a visit 11 s into a 27 s analysis of
    /// 6,000 passages started it again from nothing, and leaving cancelled that one too.
    private var inFlightInputs: AnyHashable?

    /// The library the running analysis is of, and each library's last write of its profile to disk, so a library's
    /// removal can stop both (`invalidateCache(for:)`).
    private var inFlightContainer: UUID?
    private var profileWrites: [UUID: Task<Void, Never>] = [:]

    /// How many times each library's documents have changed (`documentsChanged(in:)`), so an analysis knows whether
    /// they did while it ran.
    private var documentChanges: [UUID: Int] = [:]

    /// Whether an analysis from these inputs is running now.
    func isAnalyzing(inputs: AnyHashable) -> Bool {
        isAnalyzing && inFlightInputs == inputs && analysisTask != nil
    }

    /// Waits for the running analysis to finish.
    func waitForRunningAnalysis() async {
        await analysisTask?.value
    }

    // MARK: - The profile kept on disk (5.8)

    /// The profile of a library kept on disk, so the Atlas opens with it at once after a relaunch rather than
    /// analysing 6,000 passages again (24 to 61 s on the owner's iPhone, 2026-11-04 to 11-13). `key` names what it was
    /// built from (`diskKey`); a library that changed builds a new one, and that replaces this.
    nonisolated private struct StoredProfile: Codable, Sendable {
        struct Cluster: Codable, Sendable {
            let name: String, keywords: [String], chunkCount: Int, percentage: Float
            let color: Color.Resolved, snippet: String, chunkIds: [UUID]
        }
        struct Hot: Codable, Sendable {
            let id: UUID, documentName: String, snippet: String, retrievalCount: Int, avgSimilarity: Float
            let lastAccessed: Date
        }
        struct Recent: Codable, Sendable {
            let id: UUID, documentName: String, addedAt: Date, chunkCount: Int, integrationScore: Float?
            let nearestTopics: [String]
        }
        let key: String
        let containerId: UUID, timestamp: Date
        let documentCount: Int, chunkCount: Int, libraryPassageCount: Int, totalWords: Int, avgChunkSize: Int
        let topicDiversity: Float, clusterQuality: Float
        let clusters: [Cluster]
        let contentMix: [String: Float]
        let retrievalActivity: String
        let hotChunks: [Hot], coldZones: Int
        let retrievalCount: Int, topSource: TopSource?
        let recentAdditions: [Recent], libraryAge: TimeInterval

        @MainActor init(_ profile: LibraryProfile, key: String) {
            let environment = EnvironmentValues()
            self.key = key
            containerId = profile.containerId
            timestamp = profile.timestamp
            documentCount = profile.documentCount
            chunkCount = profile.chunkCount
            libraryPassageCount = profile.libraryPassageCount
            totalWords = profile.totalWords
            avgChunkSize = profile.avgChunkSize
            topicDiversity = profile.topicDiversity
            clusterQuality = profile.clusterQuality
            clusters = profile.dominantTopics.map {
                Cluster(
                    name: $0.name, keywords: $0.keywords, chunkCount: $0.chunkCount, percentage: $0.percentage,
                    color: $0.color.resolve(in: environment), snippet: $0.representativeSnippet,
                    chunkIds: Array($0.chunkIds))
            }
            contentMix = Dictionary(uniqueKeysWithValues: profile.contentMix.map { ($0.key.rawValue, $0.value) })
            retrievalActivity = profile.retrievalActivity.rawValue
            hotChunks = profile.hotChunks.map {
                Hot(
                    id: $0.id, documentName: $0.documentName, snippet: $0.snippet, retrievalCount: $0.retrievalCount,
                    avgSimilarity: $0.avgSimilarity, lastAccessed: $0.lastAccessed)
            }
            coldZones = profile.coldZones
            retrievalCount = profile.retrievalCount
            topSource = profile.topSource
            recentAdditions = profile.recentAdditions.map {
                Recent(
                    id: $0.id, documentName: $0.documentName, addedAt: $0.addedAt, chunkCount: $0.chunkCount,
                    integrationScore: $0.integrationScore, nearestTopics: $0.nearestTopics)
            }
            libraryAge = profile.libraryAge
        }

        @MainActor var profile: LibraryProfile? {
            guard let activity = RetrievalActivity(rawValue: retrievalActivity) else { return nil }
            return LibraryProfile(
                containerId: containerId, timestamp: timestamp, documentCount: documentCount, chunkCount: chunkCount,
                libraryPassageCount: libraryPassageCount, totalWords: totalWords, avgChunkSize: avgChunkSize,
                topicDiversity: topicDiversity, clusterQuality: clusterQuality,
                dominantTopics: clusters.map {
                    TopicCluster(
                        name: $0.name, keywords: $0.keywords, chunkCount: $0.chunkCount, percentage: $0.percentage,
                        color: Color($0.color), representativeSnippet: $0.snippet, chunkIds: Set($0.chunkIds))
                },
                contentMix: Dictionary(
                    uniqueKeysWithValues: contentMix.compactMap { key, value in
                        ContentCategory(rawValue: key).map { ($0, value) }
                    }),
                retrievalActivity: activity,
                hotChunks: hotChunks.map {
                    HotChunk(
                        id: $0.id, documentName: $0.documentName, snippet: $0.snippet, retrievalCount: $0.retrievalCount,
                        avgSimilarity: $0.avgSimilarity, lastAccessed: $0.lastAccessed)
                },
                coldZones: coldZones,
                retrievalCount: retrievalCount,
                topSource: topSource,
                recentAdditions: recentAdditions.map {
                    RecentAddition(
                        id: $0.id, documentName: $0.documentName, addedAt: $0.addedAt, chunkCount: $0.chunkCount,
                        integrationScore: $0.integrationScore, nearestTopics: $0.nearestTopics)
                },
                libraryAge: libraryAge)
        }
    }

    /// What a stored profile must have been built from to stand for the library now: its documents (by id, passage
    /// count and when each was indexed), the model that made its vectors, its passage count, and its question history's
    /// length and newest entry. "v3" from 2026-12-24: a profile stored before holds no count of questions for each
    /// document, and says nothing of when its documents were indexed, so it is built again.
    nonisolated static func diskKey(
        containerId: UUID, documents: [Document], libraryPassageCount: Int, historyCount: Int, newestHistory: String?,
        embeddingFingerprint: String? = nil
    ) -> String {
        let documentParts = documents.map {
            "\($0.id.uuidString):\($0.totalChunks):\(Int($0.addedAt.timeIntervalSince1970))"
        }
        let builtFrom = documentParts.sorted().joined(separator: ",") + "|" + (embeddingFingerprint ?? "-")
        let digest = SHA256.hash(data: Data(builtFrom.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return "v3|\(containerId.uuidString)|\(documents.count)|\(digest)|\(libraryPassageCount)|\(historyCount)|\(newestHistory ?? "-")"
    }

    /// The folder the stored profiles are in. Tests point this elsewhere.
    nonisolated(unsafe) static var storedProfilesFolder: () -> URL = {
        OpenIntelligenceRuntimePaths.applicationSupportRoot().appendingPathComponent("LocalCache", isDirectory: true)
    }

    nonisolated private static func storedProfileURL(_ containerId: UUID) -> URL {
        let folder = storedProfilesFolder()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("atlas_profile_\(containerId.uuidString).json")
    }

    /// Removes a library's stored profile once its documents have changed. It names them and quotes them, and through
    /// 5.9 a deleted document stayed in it until the Atlas was opened on that library again (2026-12-24). An analysis
    /// still running can name one too, so its result goes to the page, which waits for it, and not to disk.
    func documentsChanged(in containerId: UUID) {
        documentChanges[containerId, default: 0] += 1
        removeStoredProfile(of: containerId)
    }

    private func removeStoredProfile(of containerId: UUID) {
        let url = Self.storedProfileURL(containerId)
        try? FileManager.default.removeItem(at: url)
        // A write already under way would put the file back, so it is removed again once that has ended.
        if let writing = profileWrites.removeValue(forKey: containerId) {
            writing.cancel()
            Task.detached(priority: .utility) {
                await writing.value
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Removes the stored profiles of libraries that are gone: those 5.8 and 5.9 left behind when a library was deleted,
    /// and those of a library deleted on another device (2026-12-24). The folder holds other files too, so only the
    /// names `storedProfileURL` makes are touched, and an empty list, which can be one not read yet, removes nothing.
    nonisolated static func sweepStoredProfiles(
        keeping libraries: Set<UUID>, in folder: URL = OpenIntelligenceRuntimePaths.localCacheDirectory()
    ) {
        guard !libraries.isEmpty else { return }
        let prefix = "atlas_profile_", suffix = ".json"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix(prefix) && name.hasSuffix(suffix) {
            guard let library = UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(suffix.count))),
                !libraries.contains(library)
            else { continue }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Puts the profile kept on disk on screen when it was built from `key`. True when it did.
    func showStoredProfile(containerId: UUID, key: String, inputs: AnyHashable) async -> Bool {
        let started = Date()
        let url = Self.storedProfileURL(containerId)
        let stored: StoredProfile? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(StoredProfile.self, from: data)
        }.value
        guard !Task.isCancelled, let stored, stored.key == key, let profile = stored.profile else { return false }
        // An analysis still running is of another library, or of this one before a change that was undone. When it
        // ended it took this profile off the screen, and nothing brought it back (2026-12-24).
        endRunningAnalysis()
        currentProfile = profile
        insights = generateInsights(from: profile)
        recommendedViews = recommendViews(for: profile)
        profileCache[containerId] = profile
        analyzedInputs = inputs
        lastAnalyzed = profile.timestamp
        VerificationJournal.record(
            "atlas.analyze", .ok, durationMs: Date().timeIntervalSince(started) * 1000,
            ["library": VerificationJournal.anon(containerId), "fromDisk": "true",
                "libraryPassages": "\(profile.libraryPassageCount)"])
        return true
    }

    private func storeProfile(_ profile: LibraryProfile, key: String) {
        let stored = StoredProfile(profile, key: key)
        let url = Self.storedProfileURL(profile.containerId)
        profileWrites[profile.containerId] = Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(stored), !Task.isCancelled else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    struct RecommendedView: Identifiable, Equatable {
        let id = UUID()
        let type: ViewType
        let title: String
        let reason: String
        let relevanceScore: Float

        enum ViewType: String, CaseIterable {
            case topicCloud = "Topics"
            case embedding3D = "3D Embedding Map"
            case retrievalFlow = "Retrieval Flow"
            case timelineView = "Growth Timeline"
            case contentBreakdown = "Kinds of writing"
        }
    }

    private init() {}

    // MARK: - Cache Management

    /// Invalidate cached profile to force rebuild with latest settings
    func invalidateCache() {
        currentProfile = nil
        analyzedInputs = nil
        profileCache.removeAll()
        insights = []
        recommendedViews = []
        lastAnalyzed = nil
        Log.info("LibraryVisualizationEngine cache invalidated", category: .initialization)
    }

    /// Forgets a library that was removed: its profile here and on disk, where it holds file names and short extracts,
    /// and an analysis still running for it. Through 5.9 the file stayed after the library was deleted (2026-12-24).
    func invalidateCache(for containerId: UUID) {
        if inFlightContainer == containerId { endRunningAnalysis() }
        analyzedInputs = nil
        profileCache.removeValue(forKey: containerId)
        if currentProfile?.containerId == containerId {
            currentProfile = nil
        }
        removeStoredProfile(of: containerId)
    }

    /// Stops the running analysis, whose result is then neither shown nor kept.
    private func endRunningAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        inFlightInputs = nil
        inFlightContainer = nil
        isAnalyzing = false
    }

    // MARK: - Analysis

    /// Analyze a library and generate profile + insights.
    /// `libraryPassageCount` is how many passages the library holds when `chunks` is a sample of
    /// it (`RAGService.allChunksForActiveContainer()` returns one for a very large library).
    func analyze(
        containerId: UUID,
        documents: [Document],
        chunks: [DocumentChunk],
        retrievalHistory: [RetrievalLogEntry],
        libraryPassageCount: Int? = nil,
        inputs: AnyHashable? = nil,
        diskKey: String? = nil
    ) async {
        analysisTask?.cancel()
        inFlightInputs = inputs
        inFlightContainer = containerId
        let changesAtStart = documentChanges[containerId, default: 0]

        analysisTask = Task {
            if Task.isCancelled { return }
            await MainActor.run { isAnalyzing = true }
            // An answer comes first (5.8), as for the other side jobs (`AnswerModelPriority`): this walks every passage
            // and competed with a Deep Think answer for 61.5 s on his iPhone on 2026-11-05. The Atlas keeps the last
            // profile on screen meanwhile.
            await AnswerModelPriority.waitWhileAnswering(job: "atlasProfile")
            if Task.isCancelled { return }
            // The Atlas's analysis, with the library's size and whether the app left the front while it ran (5.8
            // journal): a crash shows as a start with no end and a new pid.
            let journalFields: [String: String] =
                VerificationJournal.isEnabled
                ? [
                    "library": VerificationJournal.anon(containerId), "mapped": "\(chunks.count)",
                    "libraryPassages": "\(libraryPassageCount ?? chunks.count)",
                ] : [:]
            let analysisStarted = Date()
            var entriesAtStart = 0
            if VerificationJournal.isEnabled {
                entriesAtStart = await MainActor.run { VerificationJournal.backgroundEntries }
            }
            let backgroundEntriesAtStart = entriesAtStart
            VerificationJournal.record("atlas.analyze", .started, journalFields)

            // Build comprehensive profile
            let profile = await buildProfile(
                containerId: containerId,
                documents: documents,
                chunks: chunks,
                retrievalHistory: retrievalHistory,
                libraryPassageCount: libraryPassageCount
            )

            if Task.isCancelled {
                VerificationJournal.record("atlas.analyze", .cancelled, journalFields)
                return
            }

            // Generate insights based on profile
            let generatedInsights = generateInsights(from: profile)

            // Recommend visualizations
            let recommended = recommendViews(for: profile)

            await MainActor.run {
                self.currentProfile = profile
                self.insights = generatedInsights
                self.recommendedViews = recommended
                self.profileCache[containerId] = profile
                self.analyzedInputs = inputs
                self.lastAnalyzed = Date()
                self.isAnalyzing = false
                self.inFlightInputs = nil
                self.inFlightContainer = nil
                if let diskKey, self.documentChanges[containerId, default: 0] == changesAtStart {
                    self.storeProfile(profile, key: diskKey)
                }
                VerificationJournal.record(
                    "atlas.analyze", .ok, durationMs: Date().timeIntervalSince(analysisStarted) * 1000,
                    journalFields.merging(
                        ["leftFront": "\(VerificationJournal.backgroundEntries != backgroundEntriesAtStart)"]) { $1 })
            }
        }
    }

    // MARK: - Profile Building

    private func buildProfile(
        containerId: UUID,
        documents: [Document],
        chunks: [DocumentChunk],
        retrievalHistory: [RetrievalLogEntry],
        libraryPassageCount: Int? = nil
    ) async -> LibraryProfile {
        // Basic metrics
        let docCount = documents.count
        let chunkCount = chunks.count
        let libraryCount = max(libraryPassageCount ?? chunkCount, chunkCount)
        let countedWords = chunks.reduce(0) { $0 + $1.metadata.wordCount }
        let avgChunkSize = chunkCount > 0 ? countedWords / chunkCount : 0
        // The same number when every passage was read; an estimate when `chunks` is a sample. None can come back from a
        // library that holds some, when they can't be read or are being indexed again, and dividing by that zero
        // stopped the app (2026-12-24).
        let totalWords =
            chunkCount > 0 && libraryCount > chunkCount
            ? Int(Double(countedWords) * Double(libraryCount) / Double(chunkCount)) : countedWords

        // The work for each passage runs off the main actor: clustering the vectors, splitting each passage into
        // words, naming the clusters and sorting each passage into a content category. Only plain arrays cross.
        let embeddings = chunks.map { $0.embedding }
        let texts = chunks.map { $0.content }
        let keywords = chunks.map { $0.metadata.keywords }
        // Each passage's document and section heading, so the chips name a cluster as the map does (5.7).
        let documentNames = Dictionary(
            documents.map { ($0.id, AtlasLabeling.shortDocumentName($0.filename)) }, uniquingKeysWith: { first, _ in first })
        let sources = AtlasLabeling.PassageSources(
            groups: chunks.map { documentNames[$0.documentId] }, sections: chunks.map(\.metadata.sectionTitle))
        let passages = await Task.detached(priority: .userInitiated) {
            // The word classes of the passages' languages first (5.7), as the map's own names do.
            await AtlasLabeling.loadWordClasses(for: texts)
            return Self.analyzePassages(embeddings: embeddings, texts: texts, keywords: keywords, sources: sources)
        }.value

        // Topic analysis
        let (topics, diversity) = topicClusters(chunks: chunks, passages: passages)

        // Content categorization
        let contentMix = Self.contentMix(passages.categories)

        // Retrieval analysis
        let retrieval = Self.analyzeRetrieval(
            chunks: chunks,
            documents: documents,
            isSampled: libraryCount > chunkCount,
            history: retrievalHistory
        )

        // Recent additions
        let recentAdditions = findRecentAdditions(
            documents: documents,
            chunks: chunks,
            allChunks: chunks
        )

        // Library age
        let oldestDoc = documents.min { $0.addedAt < $1.addedAt }
        let libraryAge = oldestDoc.map { Date().timeIntervalSince($0.addedAt) } ?? 0

        // Cluster quality (simplified silhouette approximation)
        let clusterQuality = estimateClusterQuality(chunks: chunks, topics: topics)

        return LibraryProfile(
            containerId: containerId,
            timestamp: Date(),
            documentCount: docCount,
            chunkCount: chunkCount,
            libraryPassageCount: libraryCount,
            totalWords: totalWords,
            avgChunkSize: avgChunkSize,
            topicDiversity: diversity,
            clusterQuality: clusterQuality,
            dominantTopics: topics,
            contentMix: contentMix,
            retrievalActivity: retrieval.activity,
            hotChunks: retrieval.hotChunks,
            coldZones: retrieval.coldZones,
            retrievalCount: retrieval.retrievalCount,
            topSource: retrieval.topSource,
            recentAdditions: recentAdditions,
            libraryAge: libraryAge
        )
    }

    /// What the Atlas works out for each passage, computed off the main actor (`analyzePassages`).
    nonisolated struct PassageAnalysis: Sendable {
        /// The cluster of each passage, in the order of the passages.
        let clusterMembership: [Int]
        /// For each cluster, the words that set it apart from the others.
        let distinguishingTerms: [[String]]
        let clusterNames: [String]
        /// The content category of each passage, in the order of the passages.
        let categories: [ContentCategory]
    }

    /// Clusters the passages' vectors, splits each passage into words, names the clusters and sorts each passage into a
    /// content category. Pure, and run off the main actor.
    nonisolated private static func analyzePassages(
        embeddings: [[Float]], texts: [String], keywords: [[String]], sources: AtlasLabeling.PassageSources? = nil
    ) -> PassageAnalysis {
        let terms = texts.map { AtlasLabeling.terms(in: $0) }
        let membership = AtlasLabeling.kMeans(embeddings: embeddings)
        // The same words as the map's own names (5.7), so the chips under it and its legend agree.
        let distinguishing = AtlasLabeling.namingDistinguishingTerms(
            texts: texts, clusterMembership: membership, passageTerms: terms)
        let names = AtlasLabeling.clusterNames(
            distinguishingTerms: distinguishing, membership: membership, sources: sources)
        let categories = terms.indices.map { index in
            ContentCategory.of(terms: terms[index], keywords: index < keywords.count ? keywords[index] : [])
        }
        return PassageAnalysis(
            clusterMembership: membership, distinguishingTerms: distinguishing, clusterNames: names,
            categories: categories)
    }

    private func topicClusters(chunks: [DocumentChunk], passages: PassageAnalysis) -> ([TopicCluster], Float) {
        guard !chunks.isEmpty, passages.clusterMembership.count == chunks.count else { return ([], 0) }

        let k = passages.clusterNames.count
        var indicesByCluster = Array(repeating: [Int](), count: k)
        for (index, cluster) in passages.clusterMembership.enumerated() where cluster >= 0 && cluster < k {
            indicesByCluster[cluster].append(index)
        }

        let palette: [Color] = [.blue, .purple, .green, .orange, .pink, .teal]
        var topicClusters: [TopicCluster] = []

        for c in 0 ..< k {
            let chunkIndicesInCluster = indicesByCluster[c]
            guard let firstIdx = chunkIndicesInCluster.first else { continue }
            let clusterChunkIds = Set(chunkIndicesInCluster.map { chunks[$0].id })
            let kw = c < passages.distinguishingTerms.count ? Array(passages.distinguishingTerms[c].prefix(5)) : []
            let snippet = chunks[firstIdx].content.prefix(100).trimmingCharacters(in: .whitespacesAndNewlines)

            topicClusters.append(TopicCluster(
                name: passages.clusterNames[c],
                keywords: kw,
                chunkCount: clusterChunkIds.count,
                percentage: Float(clusterChunkIds.count) / Float(max(chunks.count, 1)),
                color: palette[c % palette.count],
                representativeSnippet: String(snippet),
                chunkIds: clusterChunkIds
            ))
        }

        // Calculate diversity (entropy-based)
        let percentages = topicClusters.map { $0.percentage }
        let diversity = calculateEntropy(percentages)

        return (topicClusters, diversity)
    }

    private func calculateEntropy(_ distribution: [Float]) -> Float {
        guard !distribution.isEmpty else { return 0 }
        let total = distribution.reduce(0, +)
        guard total > 0 else { return 0 }

        var entropy: Float = 0
        for p in distribution {
            let normalized = p / total
            if normalized > 0 {
                entropy -= normalized * log2(normalized)
            }
        }

        // Normalize to 0-1
        let maxEntropy = log2(Float(distribution.count))
        return maxEntropy > 0 ? entropy / maxEntropy : 0
    }

    private static func contentMix(_ categories: [ContentCategory]) -> [ContentCategory: Float] {
        guard !categories.isEmpty else { return [:] }

        var categoryCounts: [ContentCategory: Int] = [:]
        for category in categories {
            categoryCounts[category, default: 0] += 1
        }

        let total = Float(categories.count)
        var mix: [ContentCategory: Float] = [:]
        for (cat, count) in categoryCounts {
            mix[cat] = Float(count) / total
        }

        return mix
    }

    /// What the questions in the history used of a library.
    struct RetrievalUse: Equatable {
        var activity: RetrievalActivity = .none
        var hotChunks: [HotChunk] = []
        var coldZones = 0
        var retrievalCount = 0
        var topSource: TopSource?
    }

    /// Reads the question history against the library as it is now. A passage counts while it is still in the library: in
    /// a sampled one, while its document is, since most of what questions use lies outside the sample. Through 5.9 the
    /// five most used were chosen first and then looked up in the sample, so a large library listed almost none of them,
    /// and a document deleted since took a place in the list that nothing filled (2026-12-24).
    static func analyzeRetrieval(
        chunks: [DocumentChunk],
        documents: [Document],
        isSampled: Bool,
        history: [RetrievalLogEntry]
    ) -> RetrievalUse {
        var use = RetrievalUse()
        guard !chunks.isEmpty else { return use }

        let known = Dictionary(chunks.map { ($0.id, $0.content) }, uniquingKeysWith: { first, _ in first })
        let documentNames = Dictionary(documents.map { ($0.id, $0.filename) }, uniquingKeysWith: { first, _ in first })

        // Count retrievals per chunk, and the questions that used each document
        var chunkRetrievals: [UUID: (count: Int, similarities: [Float], lastAccessed: Date, docName: String, text: String)] = [:]
        var questionsByDocument: [UUID: Int] = [:]
        var allRetrievals = 0

        for entry in history {
            var documentsUsed: Set<UUID> = []
            for retrieved in entry.chunks {
                allRetrievals += 1
                let chunkId = retrieved.chunk.id
                let documentName = documentNames[retrieved.chunk.documentId]
                guard known[chunkId] != nil || (isSampled && documentName != nil) else { continue }
                use.retrievalCount += 1
                documentsUsed.insert(retrieved.chunk.documentId)
                let name = documentName ?? retrieved.sourceDocument
                let text = known[chunkId] ?? retrieved.chunk.content
                var data = chunkRetrievals[chunkId] ?? (0, [], Date.distantPast, name, text)
                data.count += 1
                data.similarities.append(retrieved.similarityScore)
                if entry.timestamp > data.lastAccessed {
                    data.lastAccessed = entry.timestamp
                }
                chunkRetrievals[chunkId] = data
            }
            for id in documentsUsed { questionsByDocument[id, default: 0] += 1 }
        }

        // Determine activity level
        switch allRetrievals {
        case 0: use.activity = .none
        case 1 ... 20: use.activity = .light
        case 21 ... 100: use.activity = .moderate
        default: use.activity = .heavy
        }

        // Find hot chunks
        let mostUsed = chunkRetrievals.sorted { first, second in
            if first.value.count != second.value.count { return first.value.count > second.value.count }
            return first.key.uuidString < second.key.uuidString
        }
        use.hotChunks = mostUsed
            .prefix(5)
            .map { chunkId, data in
                HotChunk(
                    id: chunkId,
                    documentName: data.docName,
                    snippet: String(data.text.prefix(80)),
                    retrievalCount: data.count,
                    avgSimilarity: data.similarities.reduce(0, +) / Float(max(data.similarities.count, 1)),
                    lastAccessed: data.lastAccessed
                )
            }

        // The document the most questions used
        let top = questionsByDocument.max { first, second in
            if first.value != second.value { return first.value < second.value }
            return first.key.uuidString > second.key.uuidString
        }
        if let top, let name = documentNames[top.key] {
            use.topSource = TopSource(documentName: name, questions: top.value, ofQuestions: history.count)
        }

        // Count cold zones
        use.coldZones = chunks.filter { chunkRetrievals[$0.id] == nil }.count

        return use
    }

    private func findRecentAdditions(
        documents: [Document],
        chunks: [DocumentChunk],
        allChunks: [DocumentChunk]
    ) -> [RecentAddition] {
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60) // Last 7 days

        let recentDocs = Self.recentAdditions(documents.map { ($0.id, $0.addedAt) }, since: cutoff)
            .compactMap { id in documents.first { $0.id == id } }

        return recentDocs.prefix(5).map { doc in
            let docChunks = chunks.filter { $0.documentId == doc.id }

            // Calculate integration score (how similar to existing content)
            let integrationScore = calculateIntegrationScore(
                newChunks: docChunks,
                existingChunks: allChunks.filter { $0.documentId != doc.id }
            )

            // Find nearest topics
            let nearestTopics = findNearestTopics(for: docChunks, in: allChunks)

            return RecentAddition(
                id: doc.id,
                documentName: doc.filename,
                addedAt: doc.addedAt,
                chunkCount: docChunks.count,
                integrationScore: integrationScore,
                nearestTopics: nearestTopics
            )
        }
    }

    /// The documents added since `cutoff` to a library that held something before them, newest first (5.8,
    /// 2026-11-18): a document counts only when another came at least an hour earlier, in an import of its own. A
    /// library whose documents all came in one import has nothing for them to fit with, and through 2026-11-17 the
    /// guide library's Insights said "OpenIntelligence-Product-Guide.md fits well with your library", scored against
    /// the two guides imported with it, and named the first in the list rather than the newest.
    nonisolated static func recentAdditions(_ documents: [(id: UUID, addedAt: Date)], since cutoff: Date) -> [UUID] {
        guard let earliest = documents.map(\.addedAt).min() else { return [] }
        return documents
            .filter { $0.addedAt > cutoff && $0.addedAt.timeIntervalSince(earliest) >= 3_600 }
            .sorted { $0.addedAt != $1.addedAt ? $0.addedAt > $1.addedAt : $0.id.uuidString < $1.id.uuidString }
            .map(\.id)
    }

    private func calculateIntegrationScore(
        newChunks: [DocumentChunk],
        existingChunks: [DocumentChunk]
    ) -> Float? {
        guard !newChunks.isEmpty, !existingChunks.isEmpty else { return nil }

        // Sample similarity between new and existing: 50 passages spread over the library. Through 5.9 they were its
        // first 50, which can all come from one document (2026-12-24).
        let comparedWith = RAGService.evenSampleIndices(count: existingChunks.count, limit: 50).map { existingChunks[$0] }
        var totalSim: Float = 0
        var count = 0

        for newChunk in newChunks.prefix(10) {
            for existingChunk in comparedWith {
                let sim = cosineSimilarity(newChunk.embedding, existingChunk.embedding)
                totalSim += sim
                count += 1
            }
        }

        return count > 0 ? totalSim / Float(count) : nil
    }

    private func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }

        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0

        for i in 0 ..< a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }

        let denom = sqrt(normA) * sqrt(normB)
        return denom > 0 ? dot / denom : 0
    }

    private func findNearestTopics(for chunks: [DocumentChunk], in allChunks: [DocumentChunk]) -> [String] {
        // Extract keywords from chunks and find overlapping topics
        let newKeywords = Set(chunks.flatMap { $0.metadata.keywords.map { $0.lowercased() } })

        var topicMatches: [String: Int] = [:]
        for chunk in allChunks {
            for keyword in chunk.metadata.keywords {
                let normalized = keyword.lowercased()
                if newKeywords.contains(normalized) {
                    topicMatches[keyword.capitalized, default: 0] += 1
                }
            }
        }

        return topicMatches
            .sorted { $0.value > $1.value }
            .prefix(3)
            .map { $0.key }
    }

    private func estimateClusterQuality(chunks: [DocumentChunk], topics: [TopicCluster]) -> Float {
        guard chunks.count > 10, topics.count > 1 else { return 0.5 }

        // Simplified: use topic distribution evenness as proxy
        let percentages = topics.map { $0.percentage }
        let variance = calculateVariance(percentages)

        // Lower variance = more even distribution = higher quality
        return max(0, 1 - variance * 4)
    }

    private func calculateVariance(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        let mean = values.reduce(0, +) / Float(values.count)
        let squaredDiffs = values.map { ($0 - mean) * ($0 - mean) }
        return squaredDiffs.reduce(0, +) / Float(values.count)
    }

    // MARK: - Insight Generation

    private func generateInsights(from profile: LibraryProfile) -> [VisualizationInsight] {
        var insights: [VisualizationInsight] = []

        // Empty library
        if profile.documentCount == 0 {
            insights.append(VisualizationInsight(
                type: .coverageGaps,
                priority: .critical,
                title: "Empty Library",
                subtitle: "Add documents to see their passages mapped by topic",
                icon: "doc.badge.plus",
                color: .secondary,
                action: .expandDetail,
                metrics: []
            ))
            return insights
        }

        // A library larger than a map reads at once is drawn from an even sample. Say so first.
        if profile.isSampled, profile.chunkCount > 0 {
            insights.append(VisualizationInsight(
                type: .coverageGaps,
                priority: .critical,
                title: "Mapped from a sample",
                subtitle:
                    "This library holds \(profile.libraryPassageCount.formatted()) passages. The map is drawn from \(profile.chunkCount.formatted()) of them, taken evenly across the library, and its word count is an estimate.",
                icon: "square.stack.3d.up",
                color: .secondary,
                action: .expandDetail,
                metrics: [
                    .init(label: "In the library", value: profile.libraryPassageCount.formatted(), trend: nil),
                    .init(label: "On the map", value: profile.chunkCount.formatted(), trend: nil),
                ]
            ))
        }

        // Recent additions - high priority if present: the newest that was compared with the rest
        if let addition = profile.recentAdditions.first(where: { $0.integrationScore != nil }),
            let fit = addition.integrationScore {
            let fitDescription = fit > 0.7 ? "fits well with your library" :
                fit > 0.4
                ? "is partly related to the rest of your library" : "covers something new for your library"

            insights.append(VisualizationInsight(
                type: .newContentFit,
                priority: .high,
                title: "Newest Document",
                subtitle: "\(addition.documentName) \(fitDescription)",
                icon: "sparkles",
                color: .yellow,
                action: .showTopicMap,
                metrics: [
                    .init(label: "Fit Score", value: String(format: "%.0f%%", fit * 100), trend: nil),
                    .init(label: "Passages", value: "\(addition.chunkCount)", trend: nil),
                    .init(label: "Near Topics", value: addition.nearestTopics.first ?? "General", trend: nil),
                ]
            ))
        }

        // Focused library
        if profile.isFocused, let topic = profile.dominantTopics.first {
            insights.append(VisualizationInsight(
                type: .focusedLibrary,
                priority: .medium,
                title: "Focused Library",
                subtitle: "Content centers around \(topic.name)",
                icon: "scope",
                color: .blue,
                action: .showEmbedding3D,
                metrics: [
                    .init(label: "Focus Area", value: topic.name, trend: nil),
                    .init(label: "Concentration", value: String(format: "%.0f%%", topic.percentage * 100), trend: nil),
                ]
            ))
        }

        // Retrieval hotspots - for active libraries
        if profile.isHighlyActive, let topSource = profile.topSource {
            insights.append(VisualizationInsight(
                type: .retrievalHotspots,
                priority: .high,
                title: "Most Used Document",
                subtitle: "\(topSource.documentName) is your most-referenced source",
                icon: "flame.fill",
                color: .orange,
                action: .showRetrievalChart,
                metrics: [
                    .init(
                        label: topSource.questions == 1 ? "Question that used it" : "Questions that used it",
                        value: "\(topSource.questions)", trend: nil),
                    .init(label: "Not used yet", value: profile.unusedText, trend: nil),
                ]
            ))
        }

        // Anchor document: one that more than half of the questions used. Through 5.9 one passage found six times was
        // enough, however many questions there were (2026-12-24).
        if let topSource = profile.topSource, topSource.questions > 5, topSource.questions * 2 > topSource.ofQuestions {
            insights.append(VisualizationInsight(
                type: .anchorDocument,
                priority: .medium,
                title: "In Most Answers",
                subtitle: "Most of your questions used \(topSource.documentName)",
                icon: "bookmark.fill",
                color: .green,
                action: .showRetrievalChart,
                metrics: [
                    .init(
                        label: "Hit Rate", value: "\(topSource.questions * 100 / max(topSource.ofQuestions, 1))%", trend: nil),
                ]
            ))
        }

        // Coverage gaps, once there have been questions (5.8): before the first, every passage is unused and the
        // header already says "No queries yet".
        if profile.retrievalActivity != .none, profile.coldZones > profile.chunkCount / 2 {
            insights.append(VisualizationInsight(
                type: .coverageGaps,
                priority: .low,
                title: "Not Used Yet",
                subtitle: "\(profile.unusedShare) of your library hasn't been retrieved yet",
                icon: "eye.slash",
                color: .secondary,
                action: .showRetrievalChart,
                // A share, not a count: the count was of the passages the analysis read, which in a large library is a
                // sample (6,000 of 8,179 on the owner's iPhone, 2026-11-03) and read as the library's own number.
                metrics: [
                    .init(label: "Not used yet", value: profile.unusedShare, trend: nil),
                ]
            ))
        }

        // Sort by priority
        insights.sort { $0.priority < $1.priority }

        return insights
    }

    // MARK: - View Recommendations

    /// One view per question a person can ask of the library (5.8). Cluster Analysis and Topic Cloud showed the same
    /// topics with the same counts, and the header's Topics count and an insight repeated them; the similarity heatmap
    /// was drawn from random numbers and the document network was a "coming soon" placeholder. All four are gone.
    private func recommendViews(for profile: LibraryProfile) -> [RecommendedView] {
        var views: [RecommendedView] = []

        if profile.chunkCount > 0 {
            views.append(RecommendedView(
                type: .contentBreakdown,
                title: "Kinds of writing",
                reason: "How much reads as technical, legal, academic or business, going by English words",
                relevanceScore: 0.9
            ))
        }

        if profile.dominantTopics.count >= 2 {
            views.append(RecommendedView(
                type: .topicCloud,
                title: "Topics",
                reason: "\(profile.dominantTopics.count) topics, the words that mark each, and how much each holds",
                relevanceScore: 0.95
            ))
        }

        if profile.chunkCount >= 50 {
            views.append(RecommendedView(
                type: .embedding3D,
                title: "3D Semantic Map",
                reason: profile.isSampled
                    ? "\(profile.chunkCount.formatted()) of its \(profile.libraryPassageCount.formatted()) passages, placed by meaning"
                    : "Its \(profile.chunkCount.formatted()) passages, placed by meaning",
                relevanceScore: Float(min(profile.chunkCount, 500)) / 500.0
            ))
        }

        if profile.isHighlyActive {
            views.append(RecommendedView(
                type: .retrievalFlow,
                title: "Retrieval Flow",
                reason: "Which passages your questions use",
                relevanceScore: 0.9
            ))
        }

        // Sort by relevance
        views.sort { $0.relevanceScore > $1.relevanceScore }

        return views
    }

    // MARK: - Phase 2.15 Interactive Visualization

    /// Compute document-level similarity graph
    /// Returns nodes positioned in a circle and edges for pairs above threshold
    func computeDocumentGraph(
        documents: [Document],
        chunks: [DocumentChunk],
        threshold: Float = 0.3
    ) -> (nodes: [DocumentNode], edges: [DocumentEdge]) {
        guard documents.count >= 2 else { return ([], []) }

        let allChunks = chunks

        // Compute average embedding per document
        var docEmbeddings: [(id: UUID, name: String, count: Int, embedding: [Float])] = []

        for doc in documents {
            let chunks = allChunks.filter { $0.documentId == doc.id }
            let embeddings = chunks.compactMap { $0.embedding.isEmpty ? nil : $0.embedding }
            guard !embeddings.isEmpty else { continue }

            let dim = embeddings[0].count
            var avg = [Float](repeating: 0, count: dim)
            for emb in embeddings {
                for i in 0..<min(dim, emb.count) {
                    avg[i] += emb[i]
                }
            }
            let scale = 1.0 / Float(embeddings.count)
            for i in 0..<dim { avg[i] *= scale }

            docEmbeddings.append((id: doc.id, name: doc.filename, count: chunks.count, embedding: avg))
        }

        // Build nodes with circular initial positions
        let palette: [Color] = [.blue, .purple, .orange, .green, .red, .cyan, .pink, .yellow, .mint, .teal]
        var nodes: [DocumentNode] = []
        for (i, doc) in docEmbeddings.enumerated() {
            let angle = Double(i) / Double(docEmbeddings.count) * 2.0 * .pi
            let radius = 120.0
            let pos = CGPoint(x: 200 + radius * cos(angle), y: 200 + radius * sin(angle))
            nodes.append(DocumentNode(
                id: doc.id,
                name: doc.name,
                chunkCount: doc.count,
                position: pos,
                color: palette[i % palette.count]
            ))
        }

        // Compute pairwise cosine similarity → edges
        var edges: [DocumentEdge] = []
        for i in 0..<docEmbeddings.count {
            for j in (i + 1)..<docEmbeddings.count {
                let sim = Self.cosineSim(docEmbeddings[i].embedding, docEmbeddings[j].embedding)
                if sim >= threshold {
                    edges.append(DocumentEdge(sourceIndex: i, targetIndex: j, similarity: sim))
                }
            }
        }

        return (nodes, edges)
    }

    /// Compute chunk similarity matrix (sampled for performance)
    func computeSimilarityMatrix(
        chunks: [DocumentChunk],
        sampleSize: Int = 20
    ) -> SimilarityMatrix? {
        let allChunks = chunks
        guard allChunks.count >= 2 else { return nil }

        // Stratified sample: take chunks from different documents
        let sampled: [DocumentChunk]
        if allChunks.count <= sampleSize {
            sampled = allChunks
        } else {
            // Group by document, take proportionally
            var byDoc: [UUID: [DocumentChunk]] = [:]
            for chunk in allChunks {
                byDoc[chunk.documentId, default: []].append(chunk)
            }
            var result: [DocumentChunk] = []
            let perDoc = max(1, sampleSize / max(1, byDoc.count))
            for (_, chunks) in byDoc {
                let take = min(perDoc, chunks.count)
                let step = max(1, chunks.count / take)
                for i in Swift.stride(from: 0, to: chunks.count, by: step) {
                    if result.count < sampleSize {
                        result.append(chunks[i])
                    }
                }
            }
            sampled = Array(result.prefix(sampleSize))
        }

        let n = sampled.count
        let embeddings = sampled.map { $0.embedding }.filter { !$0.isEmpty }
        guard embeddings.count == n else { return nil }

        // Build labels (truncated chunk text)
        let labels = sampled.map { chunk -> String in
            let text = String(chunk.content.prefix(30))
            return text.count < chunk.content.count ? text + "…" : text
        }

        // Compute pairwise similarity matrix
        var matrix = [[Float]](repeating: [Float](repeating: 0, count: n), count: n)
        for i in 0..<n {
            matrix[i][i] = 1.0
            for j in (i + 1)..<n {
                let sim = Self.cosineSim(embeddings[i], embeddings[j])
                matrix[i][j] = sim
                matrix[j][i] = sim
            }
        }

        let ids = sampled.map { $0.id }
        return SimilarityMatrix(labels: labels, values: matrix, chunkIDs: ids)
    }

    /// Get detail for a specific chunk by index in the projected points array
    func chunkDetail(
        at index: Int,
        chunks: [DocumentChunk],
        documents: [Document]
    ) -> ChunkDetail? {
        let allChunks = chunks
        guard index >= 0, index < allChunks.count else { return nil }

        let chunk = allChunks[index]
        let docChunks = allChunks.filter { $0.documentId == chunk.documentId }
        let docName = documents.first(where: { $0.id == chunk.documentId })?.filename ?? "Unknown"

        // Extract top keywords via simple frequency
        let words = chunk.content.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 3 }
        let stopWords: Set<String> = [
            "this", "that", "with", "from", "have", "been", "were", "they",
            "their", "will", "would", "could", "should", "about", "which",
            "there", "these", "those", "other", "into", "than", "then",
            "when", "what", "some", "more", "also", "just", "over", "such", "only"
        ]
        var freq: [String: Int] = [:]
        for w in words where !stopWords.contains(w) {
            freq[w, default: 0] += 1
        }
        let sorted = freq.sorted { $0.value > $1.value }
        let topKeywords = Array(sorted.prefix(5).map { $0.key })

        let chunkIndex = docChunks.firstIndex(where: { $0.id == chunk.id }).map { $0 + 1 } ?? 0

        return ChunkDetail(
            id: chunk.id,
            documentName: docName,
            snippet: String(chunk.content.prefix(300)),
            chunkIndex: chunkIndex,
            totalChunks: docChunks.count,
            wordCount: chunk.metadata.wordCount,
            topKeywords: topKeywords,
            embedding: chunk.embedding.isEmpty ? nil : chunk.embedding
        )
    }

    /// Build time-series data for animation (chunks sorted by creation date)
    func buildTimeSeries(
        chunks: [DocumentChunk],
        documents: [Document]
    ) -> [EmbeddingSnapshot] {
        let allChunks = chunks

        var snapshots: [EmbeddingSnapshot] = []
        for (index, chunk) in allChunks.enumerated() {
            let docName = documents.first(where: { $0.id == chunk.documentId })?.filename ?? "Unknown"
            snapshots.append(EmbeddingSnapshot(
                date: chunk.metadata.createdAt,
                pointIndex: index,
                documentName: docName
            ))
        }

        return snapshots.sorted { $0.date < $1.date }
    }

    /// Generate cluster labels using Apple Intelligence
    func generateClusterLabelsWithLLM(clusters: [TopicCluster]) async -> [String: String] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            var labels: [String: String] = [:]
            for cluster in clusters.prefix(10) {
                do {
                    // Built with an explicit model and instructions, not the bare `LanguageModelSession()`.
                    // Every service that used the bare initialiser failed deterministically with
                    // ParsingError / "Session ended without producing a response", while every path built
                    // through `FoundationModelSessionFactory` (which supplies `model:` and `instructions:`)
                    // succeeded. Confirmed on an empty library with the one-word query "Test" and zero
                    // retrieved chunks, which rules out content, guardrails, context size and token caps.
                    // An Instruments capture of the Foundation Models template shows `assets: ""` on exactly
                    // these responses, consistent with a session that never received its model assets.
                    let session = LanguageModelSession(
                        model: SystemLanguageModel.default,
                        instructions: Instructions("You label groups of documents. Be concise.")
                    )
                    let prompt = """
                    Name this document cluster in 2-4 words. Keywords: \(cluster.keywords.prefix(8).joined(separator: ", ")). \
                    Snippet: \(cluster.representativeSnippet.prefix(100)). Reply with ONLY the name.
                    """
                    await AnswerModelPriority.waitWhileAnswering(job: "atlasAnalysis")
                    let response = try await session.respond(to: prompt)
                    let name = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty && name.count < 40 {
                        labels[cluster.name] = name
                    }
                } catch {
                    Log.warning("[LibVizEngine] LLM cluster label failed for \(cluster.name): \(error)", category: .pipeline)
                }
            }
            return labels
        }
        #endif
        return [:]
    }

    // MARK: - Math Utilities

    /// Cosine similarity between two vectors
    static func cosineSim(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denom = sqrt(normA) * sqrt(normB)
        return denom > 0 ? dot / denom : 0
    }

    /// Apply force-directed layout iterations to document nodes
    static func applyForceLayout(nodes: inout [DocumentNode], edges: [DocumentEdge], iterations: Int = 50) {
        let area: CGFloat = 400 * 400
        let k = sqrt(area / CGFloat(max(1, nodes.count)))

        for iteration in 0..<iterations {
            // Repulsive forces
            var displacements = [CGPoint](repeating: .zero, count: nodes.count)
            for i in 0..<nodes.count {
                for j in (i + 1)..<nodes.count {
                    let dx = nodes[i].position.x - nodes[j].position.x
                    let dy = nodes[i].position.y - nodes[j].position.y
                    let dist = max(sqrt(dx * dx + dy * dy), 0.01)
                    let force = (k * k) / dist
                    let fx = (dx / dist) * force
                    let fy = (dy / dist) * force
                    displacements[i].x += fx
                    displacements[i].y += fy
                    displacements[j].x -= fx
                    displacements[j].y -= fy
                }
            }

            // Attractive forces
            for edge in edges {
                let i = edge.sourceIndex
                let j = edge.targetIndex
                guard i < nodes.count, j < nodes.count else { continue }
                let dx = nodes[j].position.x - nodes[i].position.x
                let dy = nodes[j].position.y - nodes[i].position.y
                let dist = max(sqrt(dx * dx + dy * dy), 0.01)
                let force = (dist * dist) / k * CGFloat(edge.similarity)
                let fx = (dx / dist) * force
                let fy = (dy / dist) * force
                displacements[i].x += fx
                displacements[i].y += fy
                displacements[j].x -= fx
                displacements[j].y -= fy
            }

            // Apply with damping
            let temp = max(1.0, 10.0 - Double(iteration) * 0.2)
            for i in 0..<nodes.count {
                let dx = displacements[i].x
                let dy = displacements[i].y
                let dist = max(sqrt(dx * dx + dy * dy), 0.01)
                let cappedDist = min(dist, CGFloat(temp))
                nodes[i].position.x += (dx / dist) * cappedDist
                nodes[i].position.y += (dy / dist) * cappedDist
                // Keep in bounds
                nodes[i].position.x = max(20, min(380, nodes[i].position.x))
                nodes[i].position.y = max(20, min(380, nodes[i].position.y))
            }
        }
    }
}
