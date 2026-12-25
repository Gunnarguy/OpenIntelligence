//
//  RAGService+ImportEnrichment.swift
//  OpenIntelligence
//
//  Part of RAGService, moved from RAGService+Import.swift on 2026-11-07 (5.8 split); only access keywords changed.
//

import Combine
import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    // For `NSApplication.isActive`, the AppKit equivalent of the foreground check that gates
    // Private Cloud Compute. Without it the macOS branch had no foreground check at all.
    import AppKit
#endif

#if canImport(FoundationModels)
    import FoundationModels
#endif

extension RAGService {
    /// The model work an import does after its document is saved (5.7): the RAPTOR-lite overview, the
    /// content tags and the suggested questions. None of it is needed to search or answer from the
    /// document. Through 5.6 the overview and the tags ran before the save, so iOS ending a background
    /// import during them stopped it before its document was recorded.
    /// - Parameter hasOverview: whether the document's overview is stored already, from a run the app's end cut short.
    ///   Another one would be a second passage saying the same (2026-12-24).
    /// - Returns: false when leaving the app interrupted it. The document is on the waiting list then.
    @discardableResult
    func enrichImportedDocument(
        _ document: Document,
        chunks documentChunks: [DocumentChunk],
        container: KnowledgeContainer?,
        embeddingService containerEmbeddingService: EmbeddingService,
        db: VectorDatabase,
        context: IngestionContext,
        trackingId: UUID?,
        containerId activeContainerId: UUID,
        hasOverview: Bool = false
    ) async -> Bool {
        let filename = document.filename
        // iOS refuses the model to an app that isn't in front, and what stands in for its overview is the document's
        // first words. Through 5.9 leaving the app during it left the document with those for good (2026-12-24).
        _ = Self.backgroundVisitCounting
        let visits = Self.backgroundVisits
        func wasInterrupted() -> Bool { Self.appIsInBackground || Self.backgroundVisits != visits }
        let chunkTexts = documentChunks.map(\.content)

        // Step 4.5: Generate document summary (RAPTOR-lite)
        // Creates a level-1 summary chunk for efficient overview queries
        // Controlled by settings.enableDocumentSummaries
        // Skipped for onboarding samples. This is a language-model call with a 12s
        // timeout (`DocumentSummaryService.summaryGenerationTimeoutSeconds`) and it
        // runs once per document. Together with content tagging below, it was the
        // reason importing three small curated markdown files took **1.3 minutes** on
        // an A18 Pro: 3,168 words and 38 chunks, of which the embedding work is a
        // fraction of a second and the enrichment is up to 20s per document.
        //
        // The samples exist to demonstrate the pipeline, and the theater the user is
        // watching shows Extract, Chunk, Embed and Index. An auto-generated overview
        // of a document the app itself wrote adds nothing to that, and a first
        // impression that takes over a minute costs more than the summary is worth.
        // Anything the user imports themselves is unaffected.
        let summariesEnabled =
            await MainActor.run { self.settingsStore?.enableDocumentSummaries ?? true }
            && context != .onboarding

        if hasOverview {
            Log.debug("[RAGService] '\(filename)' has its overview already", category: .ingestion)
        } else if summariesEnabled {
            await MainActor.run {
                updateIngestionItem(
                    id: trackingId,
                    filename: filename,
                    stage: .storing,
                    detail: "Writing the overview...",
                    progress: 0.98
                )
            }

            do {
                let summaryChunk = try await documentSummaryService.generateDocumentSummary(
                    documentId: document.id,
                    documentName: filename,
                    chunks: documentChunks,
                    embeddingService: containerEmbeddingService,
                    embeddingTranslationTarget: translationTargetLanguage(for: container)
                )

                if wasInterrupted() {
                    Self.deferEnrichment(of: document.id, in: activeContainerId)
                    return false
                }

                // The overview takes up to 12 s to write, and the document can be deleted meanwhile
                // (`enrichmentTargetState`, 5.7).
                if await enrichmentTargetState(document.id) != .listed {
                    Log.info(
                        "[RAGService] Not storing the overview of '\(filename)': the document was deleted while it was written",
                        category: .ingestion)
                } else {
                    // Store the summary chunk alongside detail chunks
                    try await db.storeBatch(chunks: [summaryChunk])
                    try await db.persist()

                    if await enrichmentTargetState(document.id) == .removalStarted {
                        // The deletion began while the overview was stored and may have taken the document's
                        // passages out before it, so the overview is taken out here.
                        do {
                            try await db.deleteChunks(forDocument: document.id)
                            Log.info(
                                "[RAGService] Took out the overview of '\(filename)': the document was deleted while it was stored",
                                category: .ingestion)
                        } catch {
                            Log.error(
                                "[RAGService] Could not take out the overview of '\(filename)', whose document was deleted while it was stored: \(error.localizedDescription)",
                                category: .ingestion)
                        }
                    } else {
                        TelemetryCenter.emit(
                            .ingestion,
                            title: "Document summary generated",
                            metadata: [
                                "file": filename,
                                "summaryWords": "\(summaryChunk.metadata.wordCount)",
                                "abstractionLevel": "L1",
                            ]
                        )

                        Log.info("[RAGService] RAPTOR-lite: Generated L1 summary for '\(filename)'", category: .ingestion)
                    }
                }
            } catch {
                // Summary generation is optional - log but don't fail ingestion
                Log.warning(
                    "[RAGService] Summary generation failed for '\(filename)': \(error)", category: .ingestion)
                TelemetryCenter.emit(
                    .ingestion,
                    severity: .warning,
                    title: "Summary generation skipped",
                    metadata: [
                        "file": filename,
                        "error": error.localizedDescription,
                    ]
                )
            }
        } else {
            Log.debug("[RAGService] Document summaries disabled in settings, skipping", category: .ingestion)
        }


        // Step 5: Generate content tags using Apple's on-device model (iOS 26+)
        await MainActor.run {
            updateIngestionItem(
                id: trackingId,
                filename: filename,
                stage: .storing,
                detail: "Generating tags...",
                progress: 0.99
            )
        }

        var generatedContentTags: [String]?
        // Skipped for onboarding samples, same reasoning as the summary above: this is
        // a language-model call with an 8s timeout, once per document.
        let contentTaggingEnabled =
            await contentTaggingEnabled(for: container)
            && context != .onboarding
        if #available(iOS 26.0, *), contentTaggingEnabled {
            let taggingService = ContentTaggingService.shared
            if taggingService.isAvailable {
                do {
                    let tags = try await taggingService.generateTagsForDocument(
                        chunks: chunkTexts,
                        documentName: filename
                    )
                    if !tags.displayTags.isEmpty {
                        generatedContentTags = tags.displayTags
                        TelemetryCenter.emit(
                            .generation,
                            title: "Content tags generated",
                            metadata: [
                                "file": filename,
                                "tags": tags.displayTags.joined(separator: ", "),
                                "count": "\(tags.displayTags.count)",
                            ]
                        )
                    }
                } catch {
                    Log.warning("[RAGService] Content tagging failed for \(filename): \(error)", category: .llm)
                    if wasInterrupted() {
                        Self.deferEnrichment(of: document.id, in: activeContainerId)
                        return false
                    }
                }
            }
        }

        if let tags = generatedContentTags {
            await MainActor.run {
                if let index = documents.firstIndex(where: { $0.id == document.id }) {
                    let saved = documents[index]
                    documents[index] = Document(
                        id: saved.id,
                        filename: saved.filename,
                        fileURL: saved.fileURL,
                        storageRelativePath: saved.storageRelativePath,
                        fileHash: saved.fileHash,
                        contentType: saved.contentType,
                        addedAt: saved.addedAt,
                        totalChunks: saved.totalChunks,
                        processingMetadata: saved.processingMetadata,
                        containerId: saved.containerId,
                        contentTags: tags
                    )
                }
            }
            await saveDocumentsToDisk()
        }

        // Generate suggested questions for the document
        await MainActor.run {
            updateIngestionItem(
                id: trackingId,
                filename: filename,
                stage: .storing,
                detail: "Generating suggested questions...",
                progress: 0.99
            )
        }
        guard await enrichmentTargetState(document.id) == .listed else {
            Log.info(
                "[RAGService] No suggested questions for '\(filename)': the document was deleted after its import",
                category: .ingestion)
            return true
        }
        // A file 5.9 read in pieces has its questions already, and so has one whose run the app's end cut short.
        let questions = await SuggestedQuestionsService.shared.loadQuestionBank(for: activeContainerId)
        if !questions.contains(where: { $0.relevantDocumentIds?.contains(document.id) == true }) {
            await SuggestedQuestionsService.shared.generateQuestionsForIngestedDocument(
                document,
                chunks: documentChunks,
                in: activeContainerId
            )
        }
        if await enrichmentTargetState(document.id) == .removalStarted {
            await SuggestedQuestionsService.shared.removeQuestions(for: document.id, in: activeContainerId)
        }
        return true
    }

    /// Where a document stands for the model work that follows its import (5.7), which takes seconds per step:
    /// listed (in the list, or out of it for its undo seconds), recorded as deleted, which `removeDocument` and
    /// `clearAllDocuments` do before they take anything out, or neither. Since that work moved after the document
    /// is saved (2026-10-15, during 5.7), a document deleted while its overview was written kept that overview as
    /// a passage of no document, and later answers cited it as "Unknown Document Summary" (seen in the iOS 27
    /// Simulator on 2026-10-19, `ShortcutsActionTests`); no release had it. What a step makes is stored only for a
    /// listed document, and taken out again when the deletion began while it was stored. A document in its undo
    /// seconds gets its overview and questions: an Undo brings it back with them, and a removal that runs takes them
    /// out with the rest (review, 2026-10-19).
    enum EnrichmentTargetState: Equatable { case listed, unlisted, removalStarted }

    private func enrichmentTargetState(_ id: UUID) async -> EnrichmentTargetState {
        if Self.isRecordedAsDeleted(id) { return .removalStarted }
        let listed = await MainActor.run { self.documents.contains { $0.id == id } || self.isRemovalPending(id) }
        return listed ? .listed : .unlisted
    }

    /// Whether a saved document's overview, tags and suggested questions wait instead of running before the next
    /// file (5.7 in the background; 5.8 also while other files are queued). An onboarding sample never waits: its
    /// overview is skipped altogether.
    ///
    /// A file the import queue manages always waits too (5.8, 2026-11-08): the queue runs the waiting work as soon as it
    /// empties (`runDeferredEnrichmentsIfNeeded`), so the file reads Complete when it can be searched rather than after
    /// the model work. On the owner's iPhone a 27-page PDF was searchable 46.5 s before its card said Complete; the
    /// overview, tags and questions are the same either way.
    nonisolated static func shouldDeferEnrichment(
        appIsInBackground: Bool, otherFilesQueued: Bool, isOnboarding: Bool, managedByQueue: Bool = false
    ) -> Bool {
        !isOnboarding && (appIsInBackground || otherFilesQueued || managedByQueue)
    }

    /// Waits while the app is in the background, and returns how long it waited (5.8). A model call that
    /// iOS refuses there goes on when the app is opened; a suspended app's wait simply pauses. Waiters are
    /// counted, so the answer reads as paused until the last of them goes on.
    @MainActor static func waitWhileAppIsInBackground() async -> TimeInterval {
        let started = Date()
        guard appIsInBackground else { return 0 }
        backgroundWaiters += 1
        if backgroundWaiters == 1 {
            // The answer's Live Activity and the system's task card say "Paused, tap to resume" while it waits.
            NotificationCenter.default.post(name: answerPausedNotification, object: nil, userInfo: ["paused": true])
        }
        while appIsInBackground, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
        }
        backgroundWaiters -= 1
        if backgroundWaiters == 0 {
            NotificationCenter.default.post(name: answerPausedNotification, object: nil, userInfo: ["paused": false])
        }
        return Date().timeIntervalSince(started)
    }

    @MainActor private static var backgroundWaiters = 0

    /// Posted with `["paused": Bool]` when an answer starts and stops waiting for the app to come back (5.8).
    nonisolated static let answerPausedNotification = Notification.Name("OpenIntelligence.answerPausedForBackground")

    /// Whether the app is in the background, where iOS ends an import that stalls (5.7).
    @MainActor static var appIsInBackground: Bool {
        #if canImport(UIKit)
            UIApplication.shared.applicationState == .background
        #else
            false
        #endif
    }

    /// How often the app has gone to the background, so model work can tell that it was interrupted after it is back.
    @MainActor private static var backgroundVisits = 0
    @MainActor private static let backgroundVisitCounting: Void = {
        #if canImport(UIKit)
            _ = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { RAGService.backgroundVisits += 1 }
            }
        #endif
    }()

    /// Whether Apple's model is still downloading, so the work that needs it waits instead of being done without it.
    /// Never when Apple Intelligence is off or the device can't run it: that work would wait for good. Never in the
    /// Simulator, whose tests wait for the list to empty.
    @MainActor static var appleModelIsOnItsWay: Bool {
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
            if #available(iOS 26.0, *), case .unavailable(.modelNotReady) = SystemLanguageModel.default.availability {
                return true
            }
        #endif
        return false
    }

    /// How many waiting documents a run may do before it holds off: none on a hot device, three in Low Power Mode or
    /// when the system asks apps for less, nil for no limit. A large import leaves hundreds, up to 40 s of model work
    /// each, and through 5.9 nothing on the way looked (2026-12-24).
    nonisolated static func waitingWorkAllowed(
        thermalState: ProcessInfo.ThermalState, lowPowerMode: Bool, systemAsksForLess: Bool
    ) -> Int? {
        if thermalState == .serious || thermalState == .critical { return 0 }
        return lowPowerMode || systemAsksForLess ? 3 : nil
    }

    nonisolated private static var waitingWorkAllowedNow: Int? {
        waitingWorkAllowed(
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            systemAsksForLess: SystemResourceAdvice.prefersReducedUsage)
    }

    @MainActor private static var waitingWorkResumes: Task<Void, Never>?

    /// Goes on with the waiting work once nothing holds it off any more, or once Apple's model has downloaded. The app
    /// coming to the front and an import's end start it too.
    @MainActor
    private func resumeWaitingWorkWhenAllowed() {
        guard Self.waitingWorkResumes == nil else { return }
        Self.waitingWorkResumes = Task { @MainActor [weak self] in
            if Self.appleModelIsOnItsWay {
                while Self.appleModelIsOnItsWay { try? await Task.sleep(for: .seconds(60)) }
            } else {
                while Self.waitingWorkAllowedNow != nil { try? await Task.sleep(for: .seconds(60)) }
            }
            Self.waitingWorkResumes = nil
            // A Shortcut's engine can be gone by now; the app's goes on with it then.
            (self ?? Self.activePresentedInstance)?.runDeferredEnrichmentsIfNeeded()
        }
    }

    /// Documents whose overview, tags and suggested questions wait for the app to be in front (5.7),
    /// each as "<library id> <document id>", with "pieces" after them for a file read in pieces (5.9.1).
    nonisolated static let deferredEnrichmentKey = "deferredDocumentEnrichment"

    nonisolated static func deferredEnrichments(
        defaults: UserDefaults = .standard
    ) -> [(document: UUID, library: UUID, readInPieces: Bool)] {
        (defaults.stringArray(forKey: deferredEnrichmentKey) ?? []).compactMap { entry in
            let parts = entry.split(separator: " ")
            guard (2...3).contains(parts.count), let library = UUID(uuidString: String(parts[0])),
                let document = UUID(uuidString: String(parts[1]))
            else { return nil }
            return (document, library, parts.count == 3)
        }
    }

    /// - Parameter readInPieces: the file was too large to read at once, and so are its passages: the work reads a
    ///   sample of them, and learns the word lists a file read whole teaches as it is stored.
    nonisolated static func deferEnrichment(
        of document: UUID, in library: UUID, readInPieces: Bool = false, defaults: UserDefaults = .standard
    ) {
        let entry = "\(library.uuidString) \(document.uuidString)"
        let marked = readInPieces ? entry + " pieces" : entry
        var entries = defaults.stringArray(forKey: deferredEnrichmentKey) ?? []
        if let waiting = entries.firstIndex(where: { $0.hasPrefix(entry) }) {
            // Work that was interrupted waits again as what it was.
            guard readInPieces, entries[waiting] != marked else { return }
            entries[waiting] = marked
        } else {
            entries.append(marked)
        }
        defaults.set(entries, forKey: deferredEnrichmentKey)
    }

    /// Takes a document whose work is done off the waiting list.
    nonisolated static func finishDeferredEnrichment(of document: UUID, defaults: UserDefaults = .standard) {
        if deferredEnrichments(defaults: defaults).contains(where: { $0.document == document && $0.readInPieces }) {
            let done = defaults.stringArray(forKey: enrichedFromSampleKey) ?? []
            if !done.contains(document.uuidString) {
                defaults.set(done + [document.uuidString], forKey: enrichedFromSampleKey)
            }
        }
        dropDeferredEnrichment(of: document, defaults: defaults)
    }

    /// Takes a document off the waiting list with nothing done for it, so one that comes back is listed again.
    nonisolated static func dropDeferredEnrichment(of document: UUID, defaults: UserDefaults = .standard) {
        let entries = (defaults.stringArray(forKey: deferredEnrichmentKey) ?? []).filter {
            !$0.contains(document.uuidString)
        }
        defaults.set(entries, forKey: deferredEnrichmentKey)
    }

    /// Documents read in pieces whose waiting work is done on this device. Another device can have written an overview of
    /// the same iCloud document before either has the other's: every overview has the same place in its document, and a
    /// sync keeps the newest passage of a place (`PassageGenerations`).
    nonisolated static let enrichedFromSampleKey = "documentsEnrichedFromSample"

    /// Puts files read in pieces that never got an overview or tags on the waiting list. Through 5.9 none did, and
    /// importing one again gave it none either. They are the documents with no processing details: only a file read
    /// whole has those.
    @MainActor
    func deferEnrichmentMissedByFilesReadInPieces(defaults: UserDefaults = .standard) {
        let done = Set(defaults.stringArray(forKey: Self.enrichedFromSampleKey) ?? [])
        forgetDeletedDocuments(amongDone: done, defaults: defaults)
        for document in documents
        where document.processingMetadata == nil && document.contentTags == nil && document.totalChunks > 0
            && !done.contains(document.id.uuidString)
        {
            // One whose record isn't saved yet waits for that (`finishImports`).
            guard let library = document.containerId, containerService.containers.contains(where: { $0.id == library }),
                !Self.documentsNotRecorded.contains(document.id), !isAppGuide(document)
            else { continue }
            Self.deferEnrichment(of: document.id, in: library, readInPieces: true, defaults: defaults)
        }
    }

    /// Takes deleted documents off the list of those done. Only one recorded as deleted: another that isn't listed now
    /// can come back, as from another device.
    @MainActor
    private func forgetDeletedDocuments(amongDone done: Set<String>, defaults: UserDefaults) {
        let unlisted = done.subtracting(documents.map(\.id.uuidString))
        let deleted = unlisted.filter { entry in
            guard let id = UUID(uuidString: entry) else { return true }
            return !isRemovalPending(id) && Self.isRecordedAsDeleted(id)
        }
        guard !deleted.isEmpty else { return }
        let kept = (defaults.stringArray(forKey: Self.enrichedFromSampleKey) ?? []).filter { !deleted.contains($0) }
        defaults.set(kept, forKey: Self.enrichedFromSampleKey)
    }

    /// The most passages of a file read in pieces that its overview, tags, questions and word lists are made from. The
    /// overview reads 5,500 characters and the questions 12 passages, so more would only teach more words.
    nonisolated static let enrichmentSampleLimit = 400

    /// Which of `count` passages that sample is: spread evenly, the first and the last among them, since an overview is
    /// written from a document's opening, its end and the fullest passages between.
    nonisolated static func enrichmentSampleIndices(count: Int, limit: Int) -> [Int] {
        guard count > limit, limit > 1 else { return Array(0..<max(0, count)) }
        return evenSampleIndices(count: count - 1, limit: limit - 1) + [count - 1]
    }

    /// A document's own passages in order, `limit` of them at most, and whether its overview is stored. The sample is
    /// picked from the store's records, which hold no text, so only the passages in it are read.
    static func passagesToEnrich(
        of document: UUID, in store: VectorDatabase, limit: Int = .max
    ) async throws -> (passages: [DocumentChunk], hasOverview: Bool) {
        let records = try await store.passageRecords()
        let (picked, hasOverview) = await pickPassages(of: document, from: records, limit: limit)
        return (try await store.chunks(withIDs: picked), hasOverview)
    }

    /// On the concurrent pool: a library can hold 189,000 records, and the main actor draws the screen.
    @concurrent
    nonisolated private static func pickPassages(
        of document: UUID, from library: [PassageRecord], limit: Int
    ) async -> (ids: [UUID], hasOverview: Bool) {
        let records = library.filter { $0.documentId == document }
        let own = records.filter { !$0.abstractionLevel.isSummary }.sorted { $0.chunkIndex < $1.chunkIndex }
        let picked = enrichmentSampleIndices(count: own.count, limit: limit).map { own[$0].id }
        return (picked, own.count < records.count)
    }

    /// Teaches the library's vocabulary and the names list the words of a file read in pieces, from its sample.
    @MainActor
    private func learnWords(of document: Document, in library: UUID, from passages: [DocumentChunk]) async {
        // Deleted while its overview was written.
        guard documents.contains(where: { $0.id == document.id }) || isRemovalPending(document.id) else { return }
        let vocabulary = ContainerVocabularyService.shared
        func listed() -> Set<UUID> { Set(documentsForContainer(library).map(\.id)) }
        // From nothing: after a run the app's end cut short, every word would count twice.
        await vocabulary.forget(document.id, containerId: library, listed: listed().union([document.id]))
        for passage in passages {
            await vocabulary.learnFromChunk(passage.content, documentId: document.id, containerId: library)
        }
        await vocabulary.documentIngested(document.id, containerId: library, listed: listed().union([document.id]))
        if Self.isRecordedAsDeleted(document.id) {
            await vocabulary.forget(document.id, containerId: library, listed: listed().subtracting([document.id]))
        }
        await keepNames(in: passages.map(\.content).joined(separator: " "), of: document.id)
    }

    /// Whether the saved list, or a save still to come, names a document this engine doesn't list: another engine in the
    /// app imported it. A Shortcut has one of its own until the app's window opens, and its run dropped what the app
    /// imported meanwhile as deleted, so those documents never got an overview or tags (found 2026-12-24).
    @MainActor
    func isListedByAnotherEngine(_ document: UUID) -> Bool {
        if Self.documentsNotRecorded.contains(document) { return true }
        guard FileManager.default.fileExists(atPath: documentsStorageURL.path) else { return false }
        // A list that can't be read now may name it.
        guard let saved = try? Data(contentsOf: documentsStorageURL) else { return true }
        return saved.range(of: Data(document.uuidString.utf8)) != nil
    }

    /// Whether a rebuild has a document in hand. It writes the same files as this work, and an import that ends beside it
    /// clears `isProcessing`. The rebuild's end starts the waiting work.
    @MainActor
    private var rebuildIsInHand: Bool { ingestionItems.contains { Self.rebuildsInHand[$0.id] != nil } }

    /// Runs the model work background imports left for later, one document at a time, while the app
    /// is in front and no import is running (5.7). Called when the app comes to the front and when the
    /// import queue empties. A document deleted in the meantime is dropped from the list.
    @MainActor
    func runDeferredEnrichmentsIfNeeded() {
        guard !deferredEnrichmentIsRunning, !isProcessing, !rebuildIsInHand, !Self.appIsInBackground,
            // Until the documents are read none is listed, and every one waiting would be dropped as deleted.
            hasLoadedDocumentsFromDisk
        else { return }
        deferEnrichmentMissedByFilesReadInPieces()
        guard !Self.deferredEnrichments().isEmpty else { return }
        guard !Self.appleModelIsOnItsWay else {
            resumeWaitingWorkWhenAllowed()
            return
        }
        deferredEnrichmentIsRunning = true
        Task { @MainActor in
            defer {
                deferredEnrichmentIsRunning = false
                if !isProcessing { processingStatus = "" }
                // The app's own engine could not start its run while this one held the flag. Not while this one imports:
                // both would write the library's files, and the import's end comes back here.
                if !isProcessing, let presented = Self.activePresentedInstance, presented !== self {
                    presented.runDeferredEnrichmentsIfNeeded()
                }
            }
            // The list is read again each time: a file imported meanwhile is on it.
            var tried: Set<UUID> = []
            // Of those, the ones the model worked on. A phone in Low Power Mode does only so many.
            var workedOn = 0
            while let item = Self.deferredEnrichments().first(where: { !tried.contains($0.document) }) {
                // Its model calls wait for an answer by themselves. Reading its passages would still slow one down.
                await AnswerModelPriority.waitWhileAnswering(job: "waitingWork")
                guard !Self.appIsInBackground, !isProcessing, !rebuildIsInHand else { return }
                if let allowed = Self.waitingWorkAllowedNow, workedOn >= allowed {
                    resumeWaitingWorkWhenAllowed()
                    return
                }
                tried.insert(item.document)
                guard let document = documents.first(where: { $0.id == item.document }) else {
                    // In its undo seconds it is not deleted yet.
                    if isRemovalPending(item.document) || isListedByAnotherEngine(item.document) { continue }
                    Self.dropDeferredEnrichment(of: item.document)
                    continue
                }
                let container = containerService.containers.first { $0.id == item.library }
                guard let db = try? await dbForContainer(item.library),
                    let (chunks, hasOverview) = try? await Self.passagesToEnrich(
                        of: document.id, in: db, limit: item.readInPieces ? Self.enrichmentSampleLimit : .max)
                else { continue }
                guard Self.anyHasWords(chunks) else {
                    // A scan 5.9 stored as blank passages. An overview of it would be made from little but the file's
                    // name, and an answer could cite it. Passages that aren't here yet are waited for.
                    if !chunks.isEmpty || document.totalChunks == 0 { Self.finishDeferredEnrichment(of: document.id) }
                    continue
                }
                let service = EmbeddingService.forProvider(
                    id: container?.embeddingProviderId ?? "coreml_sentence_embedding",
                    targetDimension: container?.embeddingDim ?? 384,
                    allowFallback: true)
                Log.info(
                    "[RAGService] Adding the overview, tags and suggested questions that waited for '\(document.filename)'",
                    category: .ingestion)
                workedOn += 1
                let enrichmentStarted = Date()
                VerificationJournal.record(
                    "import.deferredEnrichment", .started, ["document": VerificationJournal.anon(document.id)])
                let finished = await enrichImportedDocument(
                    document, chunks: chunks, container: container, embeddingService: service, db: db,
                    context: .userInitiated, trackingId: nil, containerId: item.library,
                    hasOverview: hasOverview)
                guard finished else {
                    tried.remove(item.document)
                    continue
                }
                if item.readInPieces { await learnWords(of: document, in: item.library, from: chunks) }
                Self.finishDeferredEnrichment(of: document.id)
                VerificationJournal.record(
                    "import.deferredEnrichment", .ok, durationMs: Date().timeIntervalSince(enrichmentStarted) * 1000,
                    ["document": VerificationJournal.anon(document.id),
                        "tags": "\(documents.first { $0.id == document.id }?.contentTags?.count ?? 0)"])
            }
        }
    }

}
