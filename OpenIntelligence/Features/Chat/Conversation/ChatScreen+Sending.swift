//
//  ChatScreen+Sending.swift
//  OpenIntelligence
//
//  Part of ChatScreen, moved from ChatScreen.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import AppIntents
import Combine
import Foundation
import StoreKit
import SwiftUI
import TipKit
import Translation

#if os(iOS)
    import PDFKit
    import UIKit
    import VisionKit
#endif

extension ChatScreen {
    // MARK: - Attachment Handling

    /// Combined send: process attachments FIRST, wait for completion, THEN send query
    /// This ensures documents are indexed before the RAG query runs
    func sendMessageWithAttachments(_ query: String, _ urls: [URL]) {
        guard !query.isEmpty else { return }

        // If no attachments, just send the message directly
        guard !urls.isEmpty else {
            sendFromComposer(query)
            return
        }

        // Prevent concurrent operations
        guard !isProcessing else { return }

        let count = urls.count
        let noun = count == 1 ? "file" : "files"

        // Show processing state
        isProcessing = true
        stage = .embedding

        // Show immediate feedback
        toastManager.show(
            ToastItem(
                title: "Processing \(count) \(noun) before query...",
                icon: "doc.badge.gearshape",
                tint: DSColors.accent
            ),
            duration: 3.0
        )

        // The library the files go to is the one the question is about. Files added while the guide library is open go
        // to the person's own, which `enqueueDocuments` opens.
        let libraries = ragService.containerService
        let library = libraries.libraryForOwnFiles(requested: libraries.activeContainerId) ?? libraries.activeContainerId
        let typed = query == ChatComposerV2.attachmentsOnlyQuestion ? nil : query

        // An import whose question was given up, because another library was opened, has nothing left to send.
        attachmentImportTask?.cancel()
        // The import goes on when Stop ends the wait for it, so its copies go when it ends, not when the wait does.
        let (results, importEnded) = AsyncStream<IngestionBatchResult>.makeStream()
        Task {
            let result = await ragService.ingestDocuments(urls)
            if result.successCount == urls.count {
                ChatAttachmentFiles.remove(urls)
            } else {
                let documents = ragService.documents.map(\.fileURL)
                Task.detached(priority: .utility) { ChatAttachmentFiles.removeCopies(urls, heldBy: documents) }
            }
            importEnded.yield(result)
            importEnded.finish()
        }
        attachmentImportTask = Task {
            var ended: IngestionBatchResult?
            for await each in results { ended = each }
            // Nothing when Stop ended the wait.
            let result = ended

            // Refresh counts
            await recalcActiveCounts()

            // Step 2: Now send the query (documents are indexed!)
            await MainActor.run {
                // Stopped, or the person went to another library or asked something else meanwhile. The question goes
                // back to the text field; through 5.9 it was sent anyway, and ended the answer being written.
                guard let result, !Task.isCancelled, currentQuerySessionId == nil, libraries.activeContainerId == library
                else {
                    if let typed { composerDraft = ComposerDraft(text: typed) }
                    pushToast("Question not sent", icon: "stop.circle", tint: .orange)
                    // Another library was opened while Chat was off screen, so nothing else ended this wait: the text
                    // field kept its Stop button and took no question (2026-12-24).
                    if !Task.isCancelled, currentQuerySessionId == nil {
                        attachmentImportTask = nil
                        isProcessing = false
                        stage = .idle
                    }
                    return
                }
                attachmentImportTask = nil
                let successCount = result.successCount

                if successCount > 0 {
                    // Show success before sending query
                    toastManager.show(
                        ToastItem(
                            title:
                                "Added \(successCount) \(successCount == 1 ? "document" : "documents") • Querying...",
                            icon: "checkmark.circle.fill",
                            tint: .green,
                            haptic: false
                        ),
                        duration: 2.0
                    )

                    // Reset processing state so sendMessage can start fresh
                    isProcessing = false

                    // Now send the actual query against the newly indexed content
                    sendFromComposer(query)
                } else {
                    // All attachments failed - still send a typed query but warn user, with the import's own reason
                    // (a full plan, an unreadable file) when it gave one.
                    isProcessing = false
                    let reason = ragService.ingestionItems.last {
                        result.completedIds.contains($0.id) && $0.stage == .failed
                    }?.errorMessage
                    toastManager.show(
                        ToastItem(
                            title: reason ?? "Failed to process attachments",
                            icon: "xmark.circle.fill",
                            tint: .red
                        ),
                        duration: reason == nil ? 3.0 : 4.0
                    )

                    // Still send what the person typed (might work with existing docs). The question written for them
                    // is about the files, and there are none.
                    if let typed { sendFromComposer(typed) } else { stage = .idle }
                }
            }
        }
    }

    /// Once a launch, when the documents have been read: removes the copies of attached files that a document has held
    /// since an earlier launch. They stayed until another file was attached and sent (2026-12-24).
    func removeLeftoverAttachmentCopies(of documents: [Document]) {
        // A benchmark's documents and queue are not the person's, and this folder is.
        guard !Self.sweptAttachmentCopies, ragService.hasLoadedDocumentsFromDisk, !documents.isEmpty,
            !OpenIntelligenceRuntimePaths.areOverridesPinned
        else { return }
        Self.sweptAttachmentCopies = true
        let held = documents.map(\.fileURL)
        let queued = Set(ragService.ingestionItems.map { $0.url.standardizedFileURL.path })
        let launch = VerificationJournal.launchedAt
        Task.detached(priority: .utility) {
            let queue = AppSupportPaths.ingestionQueueURL()
            var saved: Set<String> = []
            if FileManager.default.fileExists(atPath: queue.path) {
                // A queue that can't be read may name any of them.
                guard let data = try? Data(contentsOf: queue), let paths = ChatAttachmentFiles.paths(inSavedQueue: data)
                else { return }
                saved = paths
            }
            ChatAttachmentFiles.removeCopies(of: held, except: queued.union(saved), addedBefore: launch)
        }
    }

    /// Legacy: Ingest attachments (documents, photos, camera captures) into the active container
    /// Note: Prefer sendMessageWithAttachments() for combined send operations
    private func handleAttachments(_ urls: [URL]) {
        guard !urls.isEmpty else { return }

        let count = urls.count
        let noun = count == 1 ? "file" : "files"

        // Show immediate feedback
        toastManager.show(
            ToastItem(
                title: "Processing \(count) \(noun)...",
                icon: "doc.badge.gearshape",
                tint: DSColors.accent
            ),
            duration: 2.0
        )

        Task {
            var successCount = 0
            var failCount = 0

            for (index, url) in urls.enumerated() {
                // Update toast to show progress
                await MainActor.run {
                    toastManager.show(
                        ToastItem(
                            title: "Processing \(index + 1)/\(count): \(url.lastPathComponent)",
                            icon: "doc.badge.gearshape",
                            tint: DSColors.accent
                        ),
                        duration: 2.0
                    )
                }

                do {
                    try await ragService.addDocument(at: url)
                    successCount += 1
                    Log.info("[ChatScreen] Ingested attachment: \(url.lastPathComponent)", category: .ingestion)
                } catch {
                    failCount += 1
                    Log.error("[ChatScreen] Failed to ingest \(url.lastPathComponent): \(error)", category: .ingestion)
                }
            }

            // Refresh counts
            await recalcActiveCounts()

            // Show completion feedback
            await MainActor.run {
                if failCount == 0 {
                    toastManager.show(
                        ToastItem(
                            title: "Added \(successCount) \(successCount == 1 ? "document" : "documents")",
                            icon: "checkmark.circle.fill",
                            tint: .green,
                            haptic: false
                        ),
                        duration: 2.0
                    )
                } else if successCount > 0 {
                    toastManager.show(
                        ToastItem(
                            title: "Added \(successCount), failed \(failCount)",
                            icon: "exclamationmark.triangle.fill",
                            tint: .orange
                        ),
                        duration: 3.0
                    )
                } else {
                    toastManager.show(
                        ToastItem(
                            title: "Failed to process attachments",
                            icon: "xmark.circle.fill",
                            tint: .red
                        ),
                        duration: 3.0
                    )
                }
            }
        }
    }

    /// Sends what the person typed. The field empties as it sends, so a question the free plan's Maximum limit refuses
    /// is put back in it; through 5.9 its words were gone.
    func sendFromComposer(_ text: String) {
        if !sendMessage(text) { composerDraft = ComposerDraft(text: text) }
    }

    /// The Deep Think or Maximum answer being written, and the window it was asked in. The engine, which every window
    /// shares, runs one of these at a time: a second one, asked in another window, ended the first. That window said
    /// only "Generation canceled." (2026-12-24).
    struct LongAnswer {
        let window: UUID
        let session: UUID
        /// Stop, a new chat and a change of library cancel it.
        let task: Task<Void, Never>
        /// Nobody can finish the answer of a window that was closed since.
        let windowIsOpen: @MainActor () -> Bool

        func isBeingWritten(outside other: UUID) -> Bool { window != other && !task.isCancelled && windowIsOpen() }
    }

    static var longAnswer: LongAnswer?

    /// Asks later, from another window, whether this one is still open.
    var isThisWindowOpen: @MainActor () -> Bool {
        #if os(macOS)
            return { [weak window = macShellCommands] in window?.isOpen ?? false }
        #else
            // A closed window's scene leaves this list, and the window that asks is in it.
            return { UIApplication.shared.connectedScenes.filter { $0.session.role == .windowApplication }.count > 1 }
        #endif
    }

    /// This window, for the consent sheet of a question asked in it (`CloudConsentTurn`).
    var consentWindow: ConsentWindow {
        #if os(macOS)
            return ConsentWindow(id: windowId, of: macShellCommands)
        #else
            return ConsentWindow(id: windowId, of: windowRequests)
        #endif
    }

    /// - Returns: false when nothing was sent, because the free plan's Maximum runs for today are used, and its dialog is
    ///   up, or because another window's long answer would end (`LongAnswer`). The caller then puts back whatever it took
    ///   out of the conversation or the text field for this question.
    @discardableResult
    func sendMessage(_ text: String) -> Bool {
        // The composer takes a question while the previous answer is only being checked. That
        // answer is finished first, so it keeps its sources and lands above the new question;
        // cancelling it, which is what this path used to do mid-answer, would discard both.
        if isAnswerTextComplete, let finishing = currentQueryTask {
            // One question waits at a time. A second send used to queue a second question, which
            // then cancelled the first on arrival, and the first never got an answer.
            guard questionAfterCheck == nil else { return true }
            questionAfterCheck = text
            askedQuestion?.finishAnswerNow()
            pushToast("Sends once this answer is saved", icon: "arrow.up.circle.fill", tint: DSColors.accent)
            Task { @MainActor in
                await finishing.value
                // Cleared by a new chat, a cleared chat or a library switch, which end the wait.
                guard let waiting = questionAfterCheck else { return }
                questionAfterCheck = nil
                if !sendMessageNow(waiting) { composerDraft = ComposerDraft(text: waiting) }
            }
            return true
        }
        return sendMessageNow(text)
    }

    private func sendMessageNow(_ text: String) -> Bool {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }

        let isLongAnswer = effectiveQualityMode.canonical != .standard
        if isLongAnswer, Self.longAnswer?.isBeingWritten(outside: windowId) == true {
            // A question that waited for its attached files left the stage at its first step.
            if !isProcessing { stage = .idle }
            pushToast("Finish this answer first", icon: "hourglass", tint: .orange)
            return false
        }

        guard canAskInSelectedMode() else { return false }

        // Haptic feedback for sending a message
        DSHaptics.messageSent()

        // Cancel any background follow-up generation from the prior answer.
        followUpSuggestionsTask?.cancel()
        followUpSuggestionsTask = nil
        followUpSuggestions = []

        // Cancel the in-flight foreground query if one is still actively processing.
        // If the UI is already idle, treat any stored task handle as stale completion work
        // rather than canceling it during a follow-up tap.
        if let existingTask = currentQueryTask {
            if isProcessing {
                existingTask.cancel()
                cancelInFlightQueryWork()
                // Brief yield to let cancellation propagate
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 50_000_000)  // 50ms
                }
            } else {
                cancelInFlightQueryWork(resetLLMSession: false)
            }
        }

        // Reset streaming state from any previous query
        if isProcessing {
            resetStreamingState()
            isProcessing = false
            stage = .idle
        }

        onboardingStore.markAskedFirstQuery()

        // Append user message with selected container (override or active)
        var userMessage = ChatMessage(role: .user, content: query)
        let usedContainerId =
            messageContainerOverride ?? ragService.containerService.activeContainerId
        userMessage.containerId = usedContainerId
        messages.append(userMessage)
        let questionId = userMessage.id
        // Before the save, which hands the question to the other windows showing this conversation.
        questionsBeingAnswered.begin(questionId, in: windowId)
        persistChatHistory(for: usedContainerId)
        // Kept on this device until the answer is saved, so a lost answer can be asked again (5.8).
        let askedAt = Date()
        let conversation = openThreadId
        PendingAnswerStore.record(
            messageId: questionId, question: query, mode: effectiveQualityMode, containerId: usedContainerId,
            threadId: conversation, now: askedAt)
        // Which library is asked in, and when, for Siri's suggestions (5.7): the one the question
        // goes to, which a one-question override can make other than the open one.
        SiriDonations.libraryUsed(ragService.containerService.containers.first { $0.id == usedContainerId })
        // Reset override after one use
        self.messageContainerOverride = nil

        // Reset and start processing
        isProcessing = true
        stage = .embedding
        let processingStart = Date()
        queryStart = processingStart
        nowTick = processingStart
        if VerificationJournal.isEnabled {
            let first = Self.answersThisLaunch == 0
            if first { MainThreadWatchdog.shared.phase = "firstQuestion" }
            VerificationJournal.record(
                "answer.start", .started,
                ["mode": "\(effectiveQualityMode)", "passages": "\(activeLibraryPassages)", "first": "\(first)",
                    "stallFree": "\(MainThreadWatchdog.shared.stallFree(since: Self.chatFirstShownAt ?? VerificationJournal.launchedAt))",
                    "watchdog": "\(MainThreadWatchdog.shared.isRunning)"])
        }
        // Initialize execution location based on selected model
        if settings.selectedModel == .appleIntelligence {
            execution = .onDevice
        } else if settings.selectedModel == .onDeviceAnalysis {
            execution = .onDevice
        } else {
            execution = .unknown
        }
        ttft = nil

        // Capture values for async task (query may be clarified asynchronously)
        let capturedTopK = retrievalTopK
        let capturedMaxTokens = maxTokens
        let capturedTemperature = temperature
        let capturedTopP = topP
        let capturedSamplingStrategy = SamplingStrategy(rawValue: samplingStrategyRaw) ?? .topK
        let capturedSamplingTopK = samplingTopK
        let capturedSeed: UInt64? = seedStorage >= 0 ? UInt64(seedStorage) : nil
        let capturedFrequencyPenalty = frequencyPenalty
        let capturedPresencePenalty = presencePenalty
        let capturedRepetitionPenalty = repetitionPenalty
        let capturedSystemPrompt = systemPrompt
        let capturedContextLength = contextLength
        let capturedFmPreference = settings.fmPreference.canonical
        // The model button inside the Private Cloud Compute permission, from the one place Model Parameters' Active
        // Model card also reads (`SettingsStore.chatAnswerRouting`, 5.8). The same switch was written out here, and the
        // card judged the route from the permission alone, so it said "Cloud" with On-Device picked.
        let routing = settings.chatAnswerRouting
        let capturedExecutionContext = routing.executionContext
        let capturedAllowPCC = routing.allowPrivateCloudCompute
        requestedExecutionContext = capturedExecutionContext
        let capturedUsedContainerId = usedContainerId
        currentQueryContainerId = usedContainerId
        let querySessionId = UUID()
        currentQuerySessionId = querySessionId
        let asked = QuestionInProgress(window: windowId)
        askedQuestion = asked
        resetStreamingState()
        continuedQueryCoordinator.begin(query: query, sessionId: querySessionId)

        // Track this task for potential cancellation
        currentQueryTask = Task(priority: .userInitiated) { [weak ragService] in
            guard let capturedService = ragService else { return }

            // Guarantee cleanup even on cancellation or error
            defer {
                Task { @MainActor in
                    // However it ended: Stop and a library change have already cleared the session's id.
                    self.questionsBeingAnswered.end(questionId)
                    if Self.longAnswer?.session == querySessionId { Self.longAnswer = nil }
                    guard self.currentQuerySessionId == querySessionId else { return }
                    self.currentQuerySessionId = nil
                    self.currentQueryTask = nil
                    self.isProcessing = false
                    if self.stage == .generating || self.stage == .searching || self.stage == .embedding {
                        self.stage = .idle
                    }
                }
            }

            do {
                // Check for cancellation before starting work
                try Task.checkCancellation()

                // Resolve low-signal follow-ups ("yes", "ok", etc.) to the last meaningful query.
                let isLowSignal = isLowSignalQuery(query)
                let capturedQuery = isLowSignal ? (lastSemanticQuery ?? query) : query
                if !isLowSignal {
                    await MainActor.run {
                        self.lastSemanticQuery = query
                    }
                }

                // Check for cancellation after query resolution
                try Task.checkCancellation()

                // Use the user's raw prompt for RAG.
                // QueryRewriterService inside RAGService already handles ambiguity and follow-ups.
                // A hidden Writing Tools proofread pass here can silently change short safety queries
                // before retrieval, which makes the system feel like it ignored the user's wording.

                // Check for cancellation before embedding
                try Task.checkCancellation()

                // Stage 1: Embedding
                await MainActor.run {
                    self.stage = .embedding
                    self.embeddingStart = Date()
                    self.embeddingElapsedFinal = nil
                    self.searchingStart = nil
                    self.searchingElapsedFinal = nil
                    self.generatingStartTS = nil
                    self.generatingElapsedFinal = nil
                    self.continuedQueryCoordinator.markEmbedding()
                    // UnifiedMetricsBar, or the answer's bubble with details off, shows the stage - no toast needed
                }
                try? await Task.sleep(nanoseconds: 250_000_000)

                // Check for cancellation before searching
                try Task.checkCancellation()

                // Stage 2: Searching
                await MainActor.run {
                    self.stage = .searching
                    self.searchingStart = Date()
                    if let embStart = self.embeddingStart {
                        self.embeddingElapsedFinal = Date().timeIntervalSince(embStart)
                    }
                    self.continuedQueryCoordinator.markSearching()
                    // UnifiedMetricsBar, or the answer's bubble with details off, shows the stage - no toast needed
                    DSHaptics.processingPulse()  // Feel the search start
                }

                let config = InferenceConfig(
                    maxTokens: capturedMaxTokens,
                    temperature: Float(capturedTemperature),
                    topP: Float(capturedTopP),
                    // Was hardcoded 40. The Top-K slider in Model Parameters wrote to no
                    // key at all, so moving it changed nothing, and this value could not
                    // be influenced from the UI even after sampling became selectable.
                    topK: capturedSamplingTopK,
                    samplingStrategy: capturedSamplingStrategy,
                    seed: capturedSeed,
                    fmPreference: capturedFmPreference,
                    useKVCache: true,
                    systemPrompt: capturedSystemPrompt,
                    contextLength: capturedContextLength,
                    frequencyPenalty: Float(capturedFrequencyPenalty),
                    presencePenalty: Float(capturedPresencePenalty),
                    repetitionPenalty: Float(capturedRepetitionPenalty),
                    executionContext: capturedExecutionContext,
                    allowPrivateCloudCompute: capturedAllowPCC
                )

                // Every mode streams. Deep Think and Maximum used to pass nil here because each of
                // their dozens of model calls would have streamed into the bubble; since 5.4
                // `AgenticOrchestrator.execute` holds this handler back for the calls that write
                // the final answer, so those modes show their answer as it is written instead of
                // all at once when every later stage has finished.
                let queryStreamHandler: LLMStreamHandler = { event in
                    await MainActor.run {
                        if event.isFinal {
                            // Freeze the timer immediately when the LLM finishes
                            if let genStart = self.generationStart {
                                self.generatingElapsedFinal = Date().timeIntervalSince(genStart)
                            }
                            self.isStreamFinished = true
                            // The written answer is kept now, before its checks run (5.8, 2026-11-19): iOS can end the
                            // app during them, and the answer would be lost (`PendingAnswerStore.keepAnswer`).
                            PendingAnswerStore.keepAnswer(
                                self.sanitizeFinalResponse(self.streamingText + self.streamingBuffer),
                                forQuestion: questionId, fromLongRun: event.isFromLongRun)
                            // DO NOT flush - let the pump finish naturally for a smooth end
                        } else {
                            // New words after a final event are a second write (Deep Think writes its synthesis again
                            // when the first is cut off), so the bubble goes back to plain streaming text (5.8,
                            // 2026-11-19). It stayed in its checking state, which draws the whole answer as markdown,
                            // and parsed it again on every word: on the owner's iPhone 90 s of main-thread regex work
                            // and a scene-update watchdog kill (0x8BADF00D, 14:59:13).
                            // The new words replace the cut-off ones: added after them, the bubble showed both and
                            // `keepAnswer` kept both (2026-12-24).
                            if self.isStreamFinished, !event.text.isEmpty {
                                self.isStreamFinished = false
                                self.streamingBuffer.removeAll(keepingCapacity: true)
                                self.streamingText = ""
                            }
                            self.continuedQueryCoordinator.markFirstToken()
                            self.enqueueStreamingText(event.text)
                        }
                    }
                }

                // Check for cancellation before generation
                try Task.checkCancellation()

                // Stage 3: Generating
                await MainActor.run {
                    self.stage = .generating
                    self.generationStart = Date()
                    self.generatingStartTS = self.generationStart
                    self.resetSpeedTracking()
                    if let searchStart = self.searchingStart, let genStart = self.generationStart {
                        self.searchingElapsedFinal = genStart.timeIntervalSince(searchStart)
                    }
                    self.continuedQueryCoordinator.markGenerating()
                    // UnifiedMetricsBar, or the answer's bubble with details off, shows the stage - no toast needed
                    DSHaptics.messageReceived()  // Feel the response starting
                }

                let response = try await RAGService.$answerAskedInChat.withValue(true) {
                    try await RAGService.$questionInProgress.withValue(asked) {
                        try await capturedService.query(
                            capturedQuery,
                            topK: capturedTopK,
                            config: config,
                            containerId: capturedUsedContainerId,
                            streamHandler: queryStreamHandler
                        )
                    }
                }

                await MainActor.run {
                    guard self.currentQuerySessionId == querySessionId,
                        self.ragService.containerService.activeContainerId == capturedUsedContainerId
                    else { return }
                    self.currentRetrievedChunks = response.retrievedChunks
                    self.currentMetadata = response.metadata
                    self.currentStructuredAnswer = response.structuredAnswer
                    // Sources tray will show this - no separate toast needed
                }

                if let first = response.metadata.timeToFirstToken {
                    await MainActor.run {
                        guard self.currentQuerySessionId == querySessionId,
                            self.ragService.containerService.activeContainerId == capturedUsedContainerId
                        else { return }
                        self.ttft = first
                    }
                }

                // Snapshot thinking events before they get cleared on next query
                let capturedThinkingEvents = await MainActor.run { self.thinkingEvents }

                var assistant = ChatMessage(
                    role: .assistant,
                    content: sanitizeFinalResponse(response.generatedResponse),
                    metadata: response.metadata,
                    retrievedChunks: response.retrievedChunks,
                    structuredAnswer: response.structuredAnswer
                )
                assistant.containerId = capturedUsedContainerId
                assistant.traceQuery = query
                assistant.thinkingEvents = capturedThinkingEvents

                // Build pipeline trace from thinking events for later export
                if !capturedThinkingEvents.isEmpty {
                    let sorted = capturedThinkingEvents.sorted { $0.timestamp < $1.timestamp }
                    let baseTime = sorted.first?.timestamp ?? Date()
                    assistant.pipelineTrace = sorted.map { event in
                        let elapsed = event.timestamp.timeIntervalSince(baseTime)
                        let time = String(format: "+%06.0fms", elapsed * 1000)
                        let detail = event.detail.map { " │ \($0)" } ?? ""
                        return "\(time) [\(event.kind.displayName)] \(event.title)\(detail)"
                    }
                }

                // Wait for streaming pump to finish so the transition is smooth and avoids bursty text jumps
                while true {
                    let done = await MainActor.run { self.streamingBuffer.isEmpty && self.streamingPumpTask == nil }
                    if done { break }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }

                await MainActor.run {
                    guard self.currentQuerySessionId == querySessionId else { return }
                    self.continuedQueryCoordinator.complete(sessionId: querySessionId, success: true)
                    // flushStreamingBufferToVisibleText already handled cleanup when isFinal arrived
                    // No need to reset again here - would race with final flush
                    self.appendAndPersistMessage(
                        assistant, for: capturedUsedContainerId, askedIn: conversation, under: questionId)
                    self.finishPendingQuestion(questionId, with: assistant)
                    self.countMaximumRun(response.metadata, askedAt: askedAt)
                    TourContext.answers += 1
                    // The tour's "Not in your documents" card shows while the newest answer found nothing to stand on
                    // and can be asked again in Deep Think (the card's button), as it is placed (`MessageBubbleV2`).
                    TourContext.lastAnswerNotFound =
                        assistant.structuredAnswer?.refuse == true && assistant.metadata?.canGoDeeper == true
                    // What the device checks close on (5.8): the mode, the badge, how many passages, how long.
                    VerificationJournal.record(
                        "answer.done", .ok,
                        durationMs: self.generationStart.map { Date().timeIntervalSince($0) * 1000 },
                        [
                            "mode": "\(self.effectiveQualityMode)",
                            "badge": "\(VerificationOutcome.from(gatingDecision: response.metadata.gatingDecision ?? "", claims: response.structuredAnswer?.claims ?? []))",
                            "gating": response.metadata.gatingDecision.map { String($0.prefix(40)) } ?? "none",
                            "sources": "\(response.retrievedChunks.count)",
                            "library": VerificationJournal.anon(capturedUsedContainerId),
                            "inFront": "\(self.isAppeared)",
                            // The app's state when the answer finished, which `inFront` isn't: leaving the app
                            // doesn't make the chat disappear. Read now, from the same source the import's
                            // `background` uses, not the view's scene phase captured when the question was asked.
                            "scene": RAGService.appIsInBackground ? "background" : "foreground",
                            "voiceOver": "\(VerificationJournal.voiceOverOn)",
                            "first": "\(Self.answersThisLaunch == 0)",
                            "libraryPassages": "\(self.activeLibraryPassages)",
                            "stallFree": "\(MainThreadWatchdog.shared.stallFree(since: self.queryStart ?? Date()))",
                            // Whether `stallFree` means anything: false when the watchdog never started.
                            "watchdog": "\(MainThreadWatchdog.shared.isRunning)",
                        ])
                    if VerificationJournal.isEnabled {
                        Self.answersThisLaunch += 1
                        MainThreadWatchdog.shared.phase = "other"
                    }
                    // A finished answer is the only moment the app asks for a rating (see
                    // ReviewPromptService for when).
                    ReviewPromptService.shared.noteAnswer(
                        gatingDecision: response.metadata.gatingDecision,
                        retrievedSourceCount: response.retrievedChunks.count,
                        claims: response.structuredAnswer?.claims ?? [])
                    // And the one unprompted look at the plans, after real use, free tier
                    // only, once per install. See PlanAskService. Never on the answer that just
                    // asked for a rating, so the two sheets don't land together; it waits for the next.
                    if !ReviewPromptService.shared.wantsPrompt {
                        PlanAskService.shared.noteAnswer(
                            gatingDecision: response.metadata.gatingDecision,
                            retrievedSourceCount: response.retrievedChunks.count,
                            isFreeTier: !self.entitlementStore.effectiveTier.isAtLeast(.pro),
                            claims: response.structuredAnswer?.claims ?? [])
                    }

                    if let genStart = self.generatingStartTS {
                        self.generatingElapsedFinal = Date().timeIntervalSince(genStart)
                    }

                    if self.ragService.containerService.activeContainerId == capturedUsedContainerId {
                        self.stage = .complete

                        // The only answer haptic used to fire as generation started, so an answer
                        // finishing on another tab, or during a check after its text had stopped,
                        // ended with no signal at all.
                        DSHaptics.success()
                        if !self.isAppeared {
                            ChatAnswerNotice.shared.answerFinishedOffScreen()
                        }

                        // The token count is a technical detail: the plain chat (5.7) ends on the answer itself
                        // and the haptic above, and Technical Details keeps the toast.
                        self.toastManager.clearAll()
                        if self.settings.showTechnicalDetails {
                            let tokenCount = response.metadata.tokensGenerated
                            self.pushToast(
                                tokenCount > 0 ? "Done • \(tokenCount) tokens" : "Complete",
                                icon: "checkmark.circle.fill",
                                tint: .green
                            )
                        }

                        // Mark the foreground answer as complete immediately.
                        // Any smart replies generated after this point are background work.
                        self.isProcessing = false
                        self.stage = .idle
                        self.resetStreamingState()
                        self.generationStart = nil

                        // Sever the foreground query handle now that the visible answer is done.
                        // This prevents a follow-up tap from racing stale cleanup from the
                        // previous turn and making the conversation behave like single-turn only.
                        self.currentQuerySessionId = nil
                        self.currentQueryTask = nil

                    }
                }

                // Generate follow-up suggestions in the background. These should never
                // keep the main chat in a "generating" state after the answer is visible.
                // Quotes only writes nothing, so no model-written follow-ups under its answers either (5.8).
                let enableSmartReplies = await MainActor.run {
                    self.settings.enableSmartReplies && self.settings.selectedModel != .onDeviceAnalysis
                }
                let smartReplyCount = await MainActor.run { self.settings.smartReplyCount }
                if enableSmartReplies {
                    await MainActor.run {
                        self.followUpSuggestionsTask?.cancel()
                        self.followUpSuggestionsTask = Task(priority: .utility) {
                            let suggestions = await SmartReplyService.shared.generateFollowUps(
                                query: capturedQuery,
                                response: response.generatedResponse,
                                retrievedChunks: response.retrievedChunks,
                                maxSuggestions: smartReplyCount
                            )

                            guard !Task.isCancelled else { return }

                            await MainActor.run {
                                guard !self.isProcessing,
                                    self.ragService.containerService.activeContainerId == capturedUsedContainerId
                                else { return }
                                self.followUpSuggestions = suggestions
                                self.followUpSuggestionsTask = nil
                            }
                        }
                    }
                }
            } catch {
                Log.error("Query failed: \(error.localizedDescription)", category: .llm)
                VerificationJournal.record(
                    "answer.done", error is CancellationError || Task.isCancelled ? .cancelled : .failed,
                    ["error": String(describing: type(of: error))])
                await MainActor.run {
                    guard self.currentQuerySessionId == querySessionId else { return }
                    self.continuedQueryCoordinator.complete(sessionId: querySessionId, success: false)

                    // If the user switched libraries, suppress stale cancellation/error UI in the new context
                    guard self.ragService.containerService.activeContainerId == capturedUsedContainerId else {
                        self.stage = .idle
                        self.resetStreamingState()
                        self.generationStart = nil
                        return
                    }

                    let friendlyMessage = userFacingErrorMessage(
                        error, reasoning: self.effectiveQualityMode.canonical != .standard)
                    self.toastManager.clearAll()
                    if !self.isAppeared {
                        ChatAnswerNotice.shared.answerFinishedOffScreen()
                    }

                    self.flushStreamingBufferToVisibleText()
                    let partial = self.streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let sanitizedPartial = self.sanitizeFinalResponse(partial)
                    let preservedAsAnswer = self.shouldKeepPartialResponseAsAnswer(sanitizedPartial)

                    if let partialContent = Self.partialAnswer(sanitizedPartial, because: friendlyMessage) {
                        if preservedAsAnswer {
                            self.pushToast("Saved partial answer", icon: "checkmark.circle.fill", tint: .orange)
                        } else {
                            let toastTitle = friendlyMessage.count > 42 ? "Couldn't complete" : friendlyMessage
                            self.pushToast(toastTitle, icon: "exclamationmark.triangle.fill", tint: .red)
                        }

                        var partialMessage = ChatMessage(
                            role: .assistant,
                            content: partialContent
                        )
                        partialMessage.containerId = capturedUsedContainerId
                        self.appendAndPersistMessage(
                            partialMessage, for: capturedUsedContainerId, askedIn: conversation, under: questionId)
                        self.finishPendingQuestion(questionId, with: partialMessage)
                    } else {
                        let toastTitle = friendlyMessage.count > 42 ? "Couldn't complete" : friendlyMessage
                        self.pushToast(toastTitle, icon: "exclamationmark.triangle.fill", tint: .red)

                        var errorMsg = ChatMessage(
                            role: .assistant,
                            // Not twice: most of the messages already end by asking ("Something went wrong. Please
                            // try again." got a second "Please try again." under it, 2026-11-13).
                            content: friendlyMessage.lowercased().contains("try again")
                                ? friendlyMessage : "\(friendlyMessage)\n\nPlease try again."
                        )
                        errorMsg.containerId = capturedUsedContainerId
                        self.appendAndPersistMessage(
                            errorMsg, for: capturedUsedContainerId, askedIn: conversation, under: questionId)
                        // No answer to keep, so a failed save leaves nothing to show again.
                        PendingAnswerStore.clear(question: questionId)
                    }

                    self.stage = .idle
                    self.resetStreamingState()
                    self.generationStart = nil
                }
            }
        }
        if isLongAnswer, let currentQueryTask {
            Self.longAnswer = LongAnswer(
                window: windowId, session: querySessionId, task: currentQueryTask, windowIsOpen: isThisWindowOpen)
        }
        return true
    }

    func sendSuggestedPrompt(_ prompt: String) {
        DSHaptics.selection()
        sendMessage(prompt)
    }

    /// Whether the plan allows a question in the selected mode, asked before a send and before Go Deeper. It's false only
    /// in Maximum with the free plan's runs for today used, and the dialog with the other modes and the plans is then up.
    ///
    /// The run itself is counted once its answer is back (`countMaximumRun`). Through 5.9 it was counted here, so a run
    /// that failed or was stopped cost one of the three, and Go Deeper with Maximum selected cost none.
    func canAskInSelectedMode() -> Bool {
        guard effectiveQualityMode.canonical == .maximum else { return true }
        // Midnight, or a shortcut that asked in Maximum, may have changed what's left since it was last read.
        entitlementStore.refreshTransientState()
        guard !entitlementStore.canUseMaximumModeNow else { return true }
        maximumModeLimitDialogMessage =
            "Free users get \(QuotaPolicy.freeMaximumModeDailyLimit) Maximum runs per day. Switch to Standard or Deep Think, or upgrade for unlimited Maximum mode."
        showMaximumModeLimitDialog = true
        return false
    }

    /// Forgets a question whose answer is in the conversation, or keeps both when the conversation couldn't be saved
    /// (`PendingAnswerStore.finish`). Called before a run is counted.
    func finishPendingQuestion(_ question: UUID, with answer: ChatMessage) {
        PendingAnswerStore.finish(
            question: question, answer: answer.content, message: answer.id, isSaved: ragService.isSaved(answer.id))
    }

    /// Counts a Maximum answer that has come back against the free plan's runs for the day it was asked. Paid plans have
    /// no count.
    func countMaximumRun(_ answer: ResponseMetadata, askedAt: Date) {
        Self.countMaximumRun(answer, askedAt: askedAt, in: entitlementStore)
    }

    static func countMaximumRun(_ answer: ResponseMetadata, askedAt: Date, in entitlementStore: EntitlementStore) {
        guard QuotaPolicy.countsAsMaximumRun(answer) else { return }
        useMaximumRun(askedAt: askedAt, in: entitlementStore)
    }

    /// Counts a Maximum answer the app ended before saving, shown after the relaunch. Its record is finished first
    /// (`finishPendingQuestion`).
    static func countRestoredMaximumRun(_ answer: PendingAnswerStore.Record, in entitlementStore: EntitlementStore) {
        guard answer.maximumWroteIt == true else { return }
        useMaximumRun(askedAt: answer.askedAt, in: entitlementStore)
    }

    private static func useMaximumRun(askedAt: Date, in entitlementStore: EntitlementStore) {
        _ = entitlementStore.consumeMaximumModeUseIfNeeded(askedAt: askedAt)
    }

    func presentMaximumModePaywall() {
        planEntryPoint = .maximumModeLimit
        showPlanSheet = true
    }

    private func isLowSignalQuery(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.lowercased()
        let words = normalized.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        if words.count <= 1 {
            return ["yes", "y", "yeah", "yep", "ok", "okay", "sure", "continue", "go", "more"]
                .contains(normalized)
        }
        if words.count <= 2 {
            return [
                "go on",
                "keep going",
                "continue on",
                "sounds good",
                "that works",
                "do it",
                "please do",
            ].contains(normalized)
        }
        return false
    }

    // MARK: - Toasts

    func pushToast(_ title: String, icon: String, tint: Color) {
        let toast = ToastItem(title: title, icon: icon, tint: tint)
        toastManager.show(toast, duration: 2.0)
    }

}
