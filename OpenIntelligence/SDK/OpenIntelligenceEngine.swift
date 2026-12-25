import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

public enum OIAvailabilityState: Equatable, Sendable {
    case available
    case simulatorUnsupported
    case unsupportedDevice
    case appleIntelligenceDisabled
    case modelPreparing
    case unavailable(String)
}

public enum OIExecutionContext: String, Sendable {
    case automatic
    case onDeviceOnly
    case preferCloud
    case cloudOnly
}

public enum OIQueryQualityMode: String, CaseIterable, Identifiable, Sendable {
    case standard
    case deepThink
    case maximum

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard:
            return "Standard"
        case .deepThink:
            return "Deep Think"
        case .maximum:
            return "Maximum"
        }
    }

    public var description: String {
        switch self {
        case .standard:
            return "Fastest grounded pass with verification and citations."
        case .deepThink:
            return "Multi-step reasoning with deeper retrieval before answering."
        case .maximum:
            return "Highest-effort reasoning with the broadest search and strictest verification."
        }
    }

    public var systemImage: String {
        switch self {
        case .standard:
            return "sparkles"
        case .deepThink:
            return "brain.head.profile"
        case .maximum:
            return "flame.fill"
        }
    }
}

public struct OIEngineConfiguration: Sendable {
    /// The folder the engine keeps its libraries, documents and keyword index in; nil is the host's Application Support.
    /// A process uses one folder at a time: an engine made with another while the first one lives throws from its calls.
    /// Use the same one until the process ends: the keyword index, and the words and names learned from documents, stay
    /// in the first folder they were opened in, also for an engine made later with another.
    public var storageURL: URL?
    public var allowPrivateCloudCompute: Bool
    public var executionContext: OIExecutionContext

    nonisolated public init(
        storageURL: URL? = nil,
        allowPrivateCloudCompute: Bool = true,
        executionContext: OIExecutionContext = .automatic
    ) {
        self.storageURL = storageURL
        self.allowPrivateCloudCompute = allowPrivateCloudCompute
        self.executionContext = executionContext
    }
}

public struct OILibrary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let documentCount: Int
    public let chunkCount: Int

    nonisolated public init(
        id: UUID,
        name: String,
        documentCount: Int,
        chunkCount: Int
    ) {
        self.id = id
        self.name = name
        self.documentCount = documentCount
        self.chunkCount = chunkCount
    }
}

public struct OIDocument: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let filename: String
    public let addedAt: Date
    public let chunkCount: Int
    public let libraryID: UUID?
    public let contentType: String

    nonisolated public init(
        id: UUID,
        filename: String,
        addedAt: Date,
        chunkCount: Int,
        libraryID: UUID?,
        contentType: String
    ) {
        self.id = id
        self.filename = filename
        self.addedAt = addedAt
        self.chunkCount = chunkCount
        self.libraryID = libraryID
        self.contentType = contentType
    }
}

public struct OIIngestRequest: Sendable {
    public var urls: [URL]
    public var libraryName: String?

    nonisolated public init(urls: [URL], libraryName: String? = nil) {
        self.urls = urls
        self.libraryName = libraryName
    }
}

public struct OIIngestResult: Sendable {
    public let importedDocuments: Int
    public let failedDocuments: Int
    public let totalDocuments: Int
    public let totalLibraryDocuments: Int
    public let totalLibraryChunks: Int
    public let warnings: [String]

    nonisolated public init(
        importedDocuments: Int,
        failedDocuments: Int,
        totalDocuments: Int,
        totalLibraryDocuments: Int,
        totalLibraryChunks: Int,
        warnings: [String]
    ) {
        self.importedDocuments = importedDocuments
        self.failedDocuments = failedDocuments
        self.totalDocuments = totalDocuments
        self.totalLibraryDocuments = totalLibraryDocuments
        self.totalLibraryChunks = totalLibraryChunks
        self.warnings = warnings
    }
}

public struct OIQueryRequest: Sendable {
    public var question: String
    public var libraryName: String?
    /// The fewest passages a Standard search looks at. A lower number than the engine's own changes nothing, and Deep
    /// Think and Maximum ignore it.
    public var topK: Int
    public var qualityMode: OIQueryQualityMode

    nonisolated public init(
        question: String,
        libraryName: String? = nil,
        topK: Int = 6,
        qualityMode: OIQueryQualityMode = .standard
    ) {
        self.question = question
        self.libraryName = libraryName
        self.topK = topK
        self.qualityMode = qualityMode
    }
}

public struct OIQueryStreamEvent: Sendable {
    public let text: String
    public let isFinal: Bool

    nonisolated public init(text: String, isFinal: Bool) {
        self.text = text
        self.isFinal = isFinal
    }
}

public typealias OIQueryStreamHandler = @Sendable (OIQueryStreamEvent) async -> Void

public struct OIQueryProgressEvent: Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let phase: String
    public let title: String
    public let detail: String?
    public let systemImage: String
    public let isGenerating: Bool
    public let liveTokenCount: Int
    public let liveStepCount: Int
    public let liveConfidence: Float

    nonisolated public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        phase: String,
        title: String,
        detail: String? = nil,
        systemImage: String,
        isGenerating: Bool = false,
        liveTokenCount: Int = 0,
        liveStepCount: Int = 0,
        liveConfidence: Float = 0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.phase = phase
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.isGenerating = isGenerating
        self.liveTokenCount = liveTokenCount
        self.liveStepCount = liveStepCount
        self.liveConfidence = liveConfidence
    }
}

public typealias OIQueryProgressHandler = @Sendable (OIQueryProgressEvent) async -> Void

public struct OIQueryDiagnostics: Sendable {
    public let retrievedChunkCount: Int
    public let candidateChunkCount: Int?
    public let rerankedChunkCount: Int?
    public let contextChunkCount: Int?
    public let retrievalTime: TimeInterval
    public let generationTime: TimeInterval
    public let timeToFirstToken: TimeInterval?
    public let tokensGenerated: Int
    /// How fast the answer's text was written: its tokens from its first text to its last (5.8). Nil when the answer
    /// arrived whole and has no writing time to measure.
    public let tokensPerSecond: Float?
    public let contextStrategy: String?
    public let featureFlags: [String]

    nonisolated public init(
        retrievedChunkCount: Int,
        candidateChunkCount: Int? = nil,
        rerankedChunkCount: Int? = nil,
        contextChunkCount: Int? = nil,
        retrievalTime: TimeInterval,
        generationTime: TimeInterval,
        timeToFirstToken: TimeInterval? = nil,
        tokensGenerated: Int,
        tokensPerSecond: Float? = nil,
        contextStrategy: String? = nil,
        featureFlags: [String] = []
    ) {
        self.retrievedChunkCount = retrievedChunkCount
        self.candidateChunkCount = candidateChunkCount
        self.rerankedChunkCount = rerankedChunkCount
        self.contextChunkCount = contextChunkCount
        self.retrievalTime = retrievalTime
        self.generationTime = generationTime
        self.timeToFirstToken = timeToFirstToken
        self.tokensGenerated = tokensGenerated
        self.tokensPerSecond = tokensPerSecond
        self.contextStrategy = contextStrategy
        self.featureFlags = featureFlags
    }

    nonisolated public static let empty = OIQueryDiagnostics(
        retrievedChunkCount: 0,
        retrievalTime: 0,
        generationTime: 0,
        tokensGenerated: 0
    )
}

public struct OICitation: Sendable {
    public let source: String
    public let page: Int?
    public let quote: String?

    nonisolated public init(source: String, page: Int?, quote: String?) {
        self.source = source
        self.page = page
        self.quote = quote
    }
}

public struct OIQueryResult: Sendable {
    public let answer: String
    public let citations: [OICitation]
    /// From 0 to 1; 0 for an answer written with no passage from the library behind it.
    public let confidence: Float
    /// Whether the engine declined to answer. Not true of an answer written with no passage behind it, which a question to
    /// an empty library can get: that one has no citations, a `confidence` of 0 and a warning that says so.
    public let abstained: Bool
    public let warnings: [String]
    public let modelName: String
    public let qualityMode: OIQueryQualityMode
    public let reasoningTrace: [String]
    public let diagnostics: OIQueryDiagnostics

    nonisolated public init(
        answer: String,
        citations: [OICitation],
        confidence: Float,
        abstained: Bool,
        warnings: [String],
        modelName: String,
        qualityMode: OIQueryQualityMode = .standard,
        reasoningTrace: [String] = [],
        diagnostics: OIQueryDiagnostics = .empty
    ) {
        self.answer = answer
        self.citations = citations
        self.confidence = confidence
        self.abstained = abstained
        self.warnings = warnings
        self.modelName = modelName
        self.qualityMode = qualityMode
        self.reasoningTrace = reasoningTrace
        self.diagnostics = diagnostics
    }
}

public enum OpenIntelligenceEngineError: LocalizedError, Sendable {
    case unavailable(OIAvailabilityState)
    case invalidRequest(String)

    public var errorDescription: String? {
        switch self {
        case let .unavailable(state):
            switch state {
            case .available:
                return nil
            case .simulatorUnsupported:
                return "Apple Intelligence is not available in the iOS Simulator."
            case .unsupportedDevice:
                return "This device does not support Apple Intelligence."
            case .appleIntelligenceDisabled:
                return "Apple Intelligence is disabled on this device."
            case .modelPreparing:
                return "Apple Intelligence is still preparing on this device."
            case let .unavailable(message):
                return message
            }
        case let .invalidRequest(message):
            return message
        }
    }
}

/// The app's engine, for another app to import documents and ask about them.
///
/// It works from a checkout of the repository. The package sets its own compiler flags and depends on a package inside the
/// checkout, so another package can't depend on it by its address. A target that uses it turns on C++ interoperability
/// too: `.interoperabilityMode(.Cxx)` in a package, `SWIFT_OBJC_INTEROP_MODE = objcxx` in Xcode.
///
/// It has the free plan's limits, and there's no way to raise them: one library, "Library 1", which is there from the
/// start, and five documents. A sixth file fails, and `OIIngestResult.warnings` says why.
@MainActor
public final class OIEngine {
    private let configuration: OIEngineConfiguration
    private let containerService: ContainerService
    private var ragService: RAGService?
    /// The engines that hold the storage folder, which is one for the whole process.
    private static var folderHolders: [FolderHolder] = []
    private final class FolderHolder {
        weak var engine: OIEngine?

        init(_ engine: OIEngine) { self.engine = engine }
    }
    private let holdsItsFolder: Bool

    public static func availability() -> OIAvailabilityState {
        #if targetEnvironment(simulator)
        return .simulatorUnsupported
        #else
        guard DeviceCapabilityService.shared.supportsAppleIntelligence else {
            return .unsupportedDevice
        }

        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case let .unavailable(reason):
                switch reason {
                case .deviceNotEligible:
                    return .unsupportedDevice
                case .appleIntelligenceNotEnabled:
                    return .appleIntelligenceDisabled
                case .modelNotReady:
                    return .modelPreparing
                @unknown default:
                    return .unavailable("Apple Intelligence is unavailable for an unknown reason.")
                }
            }
        }
        #endif

        return .available
        #endif
    }

    public init(configuration: OIEngineConfiguration = OIEngineConfiguration()) {
        self.configuration = configuration
        // Through 5.9 a second engine moved the first one's reads and writes to its own folder (2026-12-24).
        let folder = configuration.storageURL?.standardizedFileURL
        Self.folderHolders.removeAll { $0.engine == nil }
        let holdsItsFolder = Self.folderHolders.allSatisfy {
            $0.engine?.configuration.storageURL?.standardizedFileURL == folder
        }
        self.holdsItsFolder = holdsItsFolder
        if holdsItsFolder {
            AppSupportPaths.configureBaseDir(configuration.storageURL)
            // The keyword index and the import checkpoints hold the documents' text too.
            AppSupportPaths.configureLocalCacheDir(
                configuration.storageURL?.appendingPathComponent("LocalCache", isDirectory: true))
        }
        containerService = ContainerService()
        if holdsItsFolder { Self.folderHolders.append(FolderHolder(self)) }
    }

    private func requireItsFolder() throws {
        guard holdsItsFolder else {
            throw OpenIntelligenceEngineError.invalidRequest(
                "Another engine is using a different storage folder. A process can use one storage folder at a time.")
        }
    }

    public func listLibraries() -> [OILibrary] {
        guard holdsItsFolder else { return [] }
        return containerService.containers.map(Self.makeLibrary)
    }

    /// The library with this name. An engine holds one library, which is there from the start, so any other name throws.
    @discardableResult
    public func createLibrary(name: String) throws -> OILibrary {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw OpenIntelligenceEngineError.invalidRequest("Library name must not be empty.")
        }
        try requireItsFolder()

        if let existing = findContainer(named: trimmedName) {
            return Self.makeLibrary(from: existing)
        }

        do {
            let created = try containerService.createContainer(name: trimmedName)
            return Self.makeLibrary(from: created)
        } catch let error as LibraryQuotaError {
            throw OpenIntelligenceEngineError.invalidRequest(error.errorDescription ?? "Library limit reached.")
        }
    }

    public func deleteLibrary(id: UUID) throws {
        try requireItsFolder()
        guard findContainer(id: id) != nil else {
            throw OpenIntelligenceEngineError.invalidRequest("Library not found.")
        }

        guard containerService.containers.count > 1 else {
            throw OpenIntelligenceEngineError.invalidRequest("At least one library must remain.")
        }

        containerService.deleteContainer(id: id)
    }

    public func listDocuments(in libraryID: UUID) throws -> [OIDocument] {
        try requireItsFolder()
        guard let container = findContainer(id: libraryID) else {
            throw OpenIntelligenceEngineError.invalidRequest("Library not found.")
        }

        // The saved list reaches `documents` a moment after the engine is made, so the first call reads it from disk.
        let ragService = resolvedRAGService()
        let documents =
            ragService.hasAppliedLoadedDocuments
            ? ragService.documents : ragService.loadDocumentsSnapshotFromDisk() ?? []
        return documents
            .filter { $0.containerId == container.id }
            .sorted { lhs, rhs in
                if lhs.addedAt == rhs.addedAt {
                    return lhs.filename.localizedCaseInsensitiveCompare(rhs.filename) == .orderedAscending
                }
                return lhs.addedAt > rhs.addedAt
            }
            .map(Self.makeDocument)
    }

    public func removeDocument(id: UUID, from libraryID: UUID) async throws {
        try requireItsFolder()
        guard findContainer(id: libraryID) != nil else {
            throw OpenIntelligenceEngineError.invalidRequest("Library not found.")
        }

        let ragService = await ragServiceWithDocuments()
        guard let document = ragService.documents.first(where: { $0.id == id && $0.containerId == libraryID }) else {
            throw OpenIntelligenceEngineError.invalidRequest("Document not found in the specified library.")
        }

        containerService.setActive(libraryID)
        try await ragService.removeDocument(document)
    }

    public func clearLibrary(id: UUID) async throws {
        try requireItsFolder()
        guard let container = findContainer(id: id) else {
            throw OpenIntelligenceEngineError.invalidRequest("Library not found.")
        }

        let ragService = await ragServiceWithDocuments()
        containerService.setActive(container.id)
        try await ragService.clearAllDocuments()
    }

    /// Starts a new conversation in a library, whose documents stay. The next question is answered without the earlier ones.
    ///
    /// Call it between questions: one still being answered when it's called isn't remembered.
    public func startNewConversation(in libraryID: UUID) throws {
        try requireItsFolder()
        guard findContainer(id: libraryID) != nil else {
            throw OpenIntelligenceEngineError.invalidRequest("Library not found.")
        }
        ConversationMemoryService.shared.clearMemory(for: libraryID)
        ragService?.resetLLMSession()
    }

    public func cancelActiveQuery(resetSession: Bool = true) {
        ragService?.cancelActiveGeneration(resetSession: resetSession)
    }

    public func ingest(_ request: OIIngestRequest) async throws -> OIIngestResult {
        guard !request.urls.isEmpty else {
            throw OpenIntelligenceEngineError.invalidRequest("At least one document URL is required.")
        }

        try requireItsFolder()
        let container = try ensureContainer(named: request.libraryName)
        return try await ingest(request, into: container.id)
    }

    /// Imports files into a library and returns once each has been imported or has failed. The result's `warnings` hold a
    /// line for each file that failed, with the reason.
    ///
    /// Cancelling the task stops the wait and throws `CancellationError`. Files already queued go on importing.
    public func ingest(_ request: OIIngestRequest, into libraryID: UUID) async throws -> OIIngestResult {
        guard !request.urls.isEmpty else {
            throw OpenIntelligenceEngineError.invalidRequest("At least one document URL is required.")
        }

        try requireItsFolder()
        guard let container = findContainer(id: libraryID) else {
            throw OpenIntelligenceEngineError.invalidRequest("Library not found.")
        }

        containerService.setActive(container.id)

        let ragService = resolvedRAGService()
        let result = await ragService.ingestDocuments(request.urls, context: .userInitiated)
        // The wait ends early when cancelled, and what it returns counts the files still importing as failed.
        try Task.checkCancellation()

        return OIIngestResult(
            importedDocuments: result.successCount,
            failedDocuments: result.failureCount,
            totalDocuments: result.totalCount,
            totalLibraryDocuments: containerService.documentCount(for: container.id),
            totalLibraryChunks: containerService.chunkCount(for: container.id),
            warnings: Self.failureReasons(
                in: ragService.ingestionItems, finished: result.completedIds, files: request.urls)
        )
    }

    /// A line for each file of an import that failed: its name and the reason the app shows. The queue keeps files that
    /// failed in earlier imports, and those aren't this one's.
    ///
    /// `finished` is in the order of `files`. The queue's own name is the copy's, "Lease-2.pdf" for a second "Lease.pdf",
    /// so the name comes from the file given.
    static func failureReasons(in queue: [IngestionItem], finished: [UUID], files: [URL]) -> [String] {
        let given = finished.count == files.count ? Dictionary(uniqueKeysWithValues: zip(finished, files)) : [:]
        return queue.filter { finished.contains($0.id) && $0.stage == .failed }.map {
            "\(given[$0.id]?.lastPathComponent ?? $0.filename): \($0.errorMessage ?? "It couldn't be imported.")"
        }
    }

    public func query(
        _ request: OIQueryRequest,
        onStreamEvent streamHandler: OIQueryStreamHandler? = nil,
        onProgressEvent progressHandler: OIQueryProgressHandler? = nil
    ) async throws -> OIQueryResult {
        let availability = Self.availability()
        if availability != .available {
            throw OpenIntelligenceEngineError.unavailable(availability)
        }

        let trimmedQuestion = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuestion.isEmpty else {
            throw OpenIntelligenceEngineError.invalidRequest("Question must not be empty.")
        }

        try requireItsFolder()
        let container = try ensureContainer(named: request.libraryName)
        return try await query(
            request,
            in: container.id,
            onStreamEvent: streamHandler,
            onProgressEvent: progressHandler
        )
    }

    public func query(
        _ request: OIQueryRequest,
        in libraryID: UUID,
        onStreamEvent streamHandler: OIQueryStreamHandler? = nil,
        onProgressEvent progressHandler: OIQueryProgressHandler? = nil
    ) async throws -> OIQueryResult {
        let availability = Self.availability()
        if availability != .available {
            throw OpenIntelligenceEngineError.unavailable(availability)
        }

        let trimmedQuestion = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuestion.isEmpty else {
            throw OpenIntelligenceEngineError.invalidRequest("Question must not be empty.")
        }

        try requireItsFolder()
        guard let container = findContainer(id: libraryID) else {
            throw OpenIntelligenceEngineError.invalidRequest("Library not found.")
        }

        containerService.setActive(container.id)

    let qualityMode = Self.mapQualityMode(request.qualityMode)

        var config = InferenceConfig.ragOptimized
        config.executionContext = mapExecutionContext(configuration.executionContext)
        config.allowPrivateCloudCompute = configuration.allowPrivateCloudCompute

        let llmStreamHandler: LLMStreamHandler?
        if let streamHandler {
            llmStreamHandler = { event in
                await streamHandler(OIQueryStreamEvent(text: event.text, isFinal: event.isFinal))
            }
        } else {
            llmStreamHandler = nil
        }

        let ragService = resolvedRAGService()
        let deliveredSteps = DeliveredSteps(ragService.thinkingEvents)
        let progressTask = makeProgressMonitor(
            for: ragService,
            handler: progressHandler,
            libraryName: container.name,
            deliveredSteps: deliveredSteps
        )
        defer { progressTask?.cancel() }

        let (response, auditSnapshot) = try await ragService.queryWithAudit(
            trimmedQuestion,
            topK: request.topK,
            config: config,
            containerId: container.id,
            qualityModeOverride: qualityMode,
            streamHandler: llmStreamHandler
        )

        let citations = buildCitations(from: response)
        // A refusal in the model's own words is recorded only in the gating decision.
        let abstained = ConversationContextRules.isRefusal(
            structuredAnswer: response.structuredAnswer, gatingDecision: response.metadata.gatingDecision)
        let usedNoDocuments = Self.answeredWithoutDocuments(response.metadata.gatingDecision)
        let warnings =
            Self.noPassageWarnings(response.metadata.gatingDecision, abstained: abstained)
            + response.qualityWarnings + (response.structuredAnswer?.missing ?? [])
        let resolvedQualityMode = Self.mapQualityModeName(response.metadata.qualityModeName) ?? request.qualityMode
        let diagnostics = OIQueryDiagnostics(
            retrievedChunkCount: response.retrievedChunks.count,
            candidateChunkCount: auditSnapshot?.candidatesCount,
            rerankedChunkCount: auditSnapshot?.rerankedCount,
            contextChunkCount: auditSnapshot?.contextChunksUsed,
            retrievalTime: response.metadata.retrievalTime,
            generationTime: response.metadata.totalGenerationTime,
            timeToFirstToken: response.metadata.timeToFirstToken,
            tokensGenerated: response.metadata.tokensGenerated,
            tokensPerSecond: response.metadata.tokensPerSecond,
            contextStrategy: auditSnapshot?.contextStrategy,
            featureFlags: auditSnapshot?.featureFlags.enabledFeatures ?? []
        )

        if let progressHandler {
            // What was recorded since the monitor last looked, before the event that says the question is over.
            progressTask?.cancel()
            await progressTask?.value
            await deliverNewSteps(of: ragService, after: deliveredSteps, to: progressHandler)
            await progressHandler(
                OIQueryProgressEvent(
                    phase: "Query Complete",
                    title: "Retrieved \(diagnostics.retrievedChunkCount) chunks and generated \(diagnostics.tokensGenerated) tokens.",
                    detail: Self.makeCompletionDetail(from: diagnostics),
                    systemImage: "checkmark.seal.fill",
                    isGenerating: false,
                    liveTokenCount: ragService.deepThinkLiveTokens,
                    liveStepCount: ragService.deepThinkLiveSteps,
                    liveConfidence: ragService.deepThinkLiveConfidence
                )
            )
        }

        return OIQueryResult(
            answer: response.generatedResponse,
            citations: citations,
            confidence: usedNoDocuments ? 0 : response.confidenceScore,
            abstained: abstained,
            warnings: Array(warnings.prefix(6)),
            modelName: response.metadata.modelUsed,
            qualityMode: resolvedQualityMode,
            reasoningTrace: response.metadata.reasoningTrace ?? [],
            diagnostics: diagnostics
        )
    }

    /// Whether an answer was written with no passage behind it, whose confidence is the default 1.0.
    static func answeredWithoutDocuments(_ gatingDecision: String?) -> Bool {
        (gatingDecision ?? "").split(separator: ",").contains {
            $0.trimmingCharacters(in: .whitespaces) == "no_documents"
        }
    }

    /// The warning on an answer with no passage behind it. A refusal answered nothing, so it gets none.
    static func noPassageWarnings(_ gatingDecision: String?, abstained: Bool) -> [String] {
        answeredWithoutDocuments(gatingDecision) && !abstained
            ? ["Answered without any passage from your documents."] : []
    }

    private func findContainer(id: UUID) -> KnowledgeContainer? {
        containerService.containers.first(where: { $0.id == id })
    }

    private func findContainer(named libraryName: String) -> KnowledgeContainer? {
        containerService.containers.first(where: {
            $0.name.compare(libraryName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        })
    }

    private func ensureContainer(named libraryName: String?) throws -> KnowledgeContainer {
        let trimmed = libraryName?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else {
            if let activeContainer = containerService.activeContainer {
                return activeContainer
            }

            do {
                return try containerService.createContainer(name: ContainerService.firstLibraryName)
            } catch let error as LibraryQuotaError {
                throw OpenIntelligenceEngineError.invalidRequest(error.errorDescription ?? "Library limit reached.")
            }
        }

        if let existing = findContainer(named: trimmed) {
            return existing
        }

        do {
            return try containerService.createContainer(name: trimmed)
        } catch let error as LibraryQuotaError {
            throw OpenIntelligenceEngineError.invalidRequest(error.errorDescription ?? "Library limit reached.")
        }
    }

    private static func mapQualityMode(_ qualityMode: OIQueryQualityMode) -> RAGQualityMode {
        switch qualityMode {
        case .standard:
            return .standard
        case .deepThink:
            return .deepThink
        case .maximum:
            return .maximum
        }
    }

    private static func mapQualityModeName(_ qualityModeName: String?) -> OIQueryQualityMode? {
        switch qualityModeName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "standard":
            return .standard
        case "deep think", "deepthink":
            return .deepThink
        case "maximum":
            return .maximum
        default:
            return nil
        }
    }

    private static func makeLibrary(from container: KnowledgeContainer) -> OILibrary {
        OILibrary(
            id: container.id,
            name: container.name,
            documentCount: container.totalDocuments,
            chunkCount: container.totalChunks
        )
    }

    private static func makeDocument(from document: Document) -> OIDocument {
        OIDocument(
            id: document.id,
            filename: document.filename,
            addedAt: document.addedAt,
            chunkCount: document.totalChunks,
            libraryID: document.containerId,
            contentType: document.contentType.rawValue.uppercased()
        )
    }

    /// The steps a host has been given, by id. The engine empties their list on a fallback and trims it at its limit, so
    /// a count of them missed what came after (2026-12-24).
    @MainActor
    private final class DeliveredSteps {
        var ids: Set<UUID>

        /// - Parameter earlier: the last question's steps, still listed when this one starts.
        init(_ earlier: [ThinkingEvent]) {
            ids = Set(earlier.map(\.id))
        }
    }

    private func deliverNewSteps(
        of ragService: RAGService, after delivered: DeliveredSteps, to handler: OIQueryProgressHandler
    ) async {
        for event in ragService.thinkingEvents where delivered.ids.insert(event.id).inserted {
            await handler(
                OIQueryProgressEvent(
                    timestamp: event.timestamp,
                    phase: event.kind.displayName,
                    title: event.title,
                    detail: event.detail,
                    systemImage: event.kind.systemIconName,
                    isGenerating: ragService.isLLMResponding,
                    liveTokenCount: ragService.deepThinkLiveTokens,
                    liveStepCount: ragService.deepThinkLiveSteps,
                    liveConfidence: ragService.deepThinkLiveConfidence
                )
            )
        }
    }

    private func makeProgressMonitor(
        for ragService: RAGService,
        handler: OIQueryProgressHandler?,
        libraryName: String,
        deliveredSteps: DeliveredSteps
    ) -> Task<Void, Never>? {
        guard let handler else {
            return nil
        }

        return Task { @MainActor in
            var lastGeneratingState = false
            var lastTokenCount = -1
            var lastStepCount = -1
            var lastConfidence = Float.nan
            var hasDeliveredInitialEvent = false

            while !Task.isCancelled {
                if !hasDeliveredInitialEvent {
                    hasDeliveredInitialEvent = true
                    await handler(
                        OIQueryProgressEvent(
                            phase: "Planning",
                            title: "Query submitted",
                            detail: "The SDK handed the question to the retrieval pipeline for \(libraryName).",
                            systemImage: "paperplane.fill"
                        )
                    )
                }

                await self.deliverNewSteps(of: ragService, after: deliveredSteps, to: handler)

                let isGenerating = ragService.isLLMResponding
                let liveTokenCount = ragService.deepThinkLiveTokens
                let liveStepCount = ragService.deepThinkLiveSteps
                let liveConfidence = ragService.deepThinkLiveConfidence

                let confidenceChanged: Bool
                if lastConfidence.isNaN {
                    confidenceChanged = true
                } else {
                    confidenceChanged = abs(lastConfidence - liveConfidence) >= 0.01
                }

                if isGenerating != lastGeneratingState {
                    lastGeneratingState = isGenerating
                    await handler(
                        OIQueryProgressEvent(
                            phase: isGenerating ? "Generation" : "Pipeline",
                            title: isGenerating ? "Model started generating" : "Generation paused",
                            detail: isGenerating
                                ? "The model is now writing the answer text."
                                : "The pipeline is still working, but the model is not actively emitting tokens right now.",
                            systemImage: isGenerating ? "sparkles" : "pause.circle",
                            isGenerating: isGenerating,
                            liveTokenCount: liveTokenCount,
                            liveStepCount: liveStepCount,
                            liveConfidence: liveConfidence
                        )
                    )
                }

                if liveTokenCount != lastTokenCount || liveStepCount != lastStepCount || confidenceChanged {
                    lastTokenCount = liveTokenCount
                    lastStepCount = liveStepCount
                    lastConfidence = liveConfidence

                    guard liveTokenCount > 0 || liveStepCount > 0 || liveConfidence > 0 else {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        continue
                    }

                    await handler(
                        OIQueryProgressEvent(
                            phase: "Live Metrics",
                            title: "Steps \(liveStepCount) · Tokens \(liveTokenCount)",
                            detail: liveConfidence > 0
                                ? "Confidence \(Self.percentString(for: liveConfidence))."
                                : nil,
                            systemImage: "waveform.path.ecg",
                            isGenerating: isGenerating,
                            liveTokenCount: liveTokenCount,
                            liveStepCount: liveStepCount,
                            liveConfidence: liveConfidence
                        )
                    )
                }

                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private func resolvedRAGService() -> RAGService {
        if let ragService {
            return ragService
        }

        let ragService = RAGService(containerService: containerService)
        // No host has the sheet that asks, and through 5.9 a question that needed an answer to it waited for good
        // (2026-12-24). It is answered on this device; a saved Always Allow still counts.
        ragService.consentUnavailableForThisEngine = true
        self.ragService = ragService
        return ragService
    }

    /// The engine once its saved documents are listed, a moment after it is made. A list that cannot be read is never
    /// applied, so the wait ends after five seconds.
    private func ragServiceWithDocuments() async -> RAGService {
        let ragService = resolvedRAGService()
        for _ in 0..<100 where !ragService.hasAppliedLoadedDocuments {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return ragService
    }

    private func mapExecutionContext(_ value: OIExecutionContext) -> ExecutionContext {
        switch value {
        case .automatic:
            return .automatic
        case .onDeviceOnly:
            return .onDeviceOnly
        case .preferCloud:
            return .preferCloud
        case .cloudOnly:
            return .cloudOnly
        }
    }

    private func buildCitations(from response: RAGResponse) -> [OICitation] {
        if let structured = response.structuredAnswer, !structured.evidence.isEmpty {
            return structured.evidence.map {
                OICitation(
                    source: $0.documentName ?? "Unknown",
                    page: $0.page,
                    quote: $0.quote
                )
            }
        }

        return response.retrievedChunks.prefix(6).map {
            let quote = $0.chunk.contextText
            return OICitation(
                source: $0.sourceDocument,
                page: $0.pageNumber,
                quote: String(quote.prefix(240))
            )
        }
    }

    private static func makeCompletionDetail(from diagnostics: OIQueryDiagnostics) -> String {
        var parts: [String] = []

        if let candidateChunkCount = diagnostics.candidateChunkCount {
            parts.append("Candidates \(candidateChunkCount)")
        }

        if let rerankedChunkCount = diagnostics.rerankedChunkCount {
            parts.append("Reranked \(rerankedChunkCount)")
        }

        if let contextChunkCount = diagnostics.contextChunkCount {
            parts.append("Context \(contextChunkCount)")
        }

        parts.append("Retrieval \(formattedSeconds(diagnostics.retrievalTime))")
        parts.append("Generation \(formattedSeconds(diagnostics.generationTime))")

        if let timeToFirstToken = diagnostics.timeToFirstToken {
            parts.append("TTFT \(formattedSeconds(timeToFirstToken))")
        }

        if let contextStrategy = diagnostics.contextStrategy, !contextStrategy.isEmpty {
            parts.append(contextStrategy)
        }

        if !diagnostics.featureFlags.isEmpty {
            parts.append(diagnostics.featureFlags.joined(separator: ", "))
        }

        return parts.joined(separator: " · ")
    }

    private static func formattedSeconds(_ value: TimeInterval) -> String {
        String(format: "%.2fs", value)
    }

    private static func percentString(for value: Float) -> String {
        let percentage = Int((value * 100).rounded())
        return "\(percentage)%"
    }
}
