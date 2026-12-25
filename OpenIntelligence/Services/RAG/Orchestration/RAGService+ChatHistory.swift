//
//  RAGService+ChatHistory.swift
//  OpenIntelligence
//
//  Part of RAGService, moved unchanged from RAGService.swift on 2026-11-05 (5.8 split).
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
    // MARK: - Chat History

    /// Returns chat history scoped to a specific container, loading from disk if needed.
    @MainActor
    func chatHistory(for containerId: UUID?) -> [ChatMessage] {
        let resolvedId = containerId ?? containerService.activeContainerId
        if let cached = chatHistories[resolvedId] {
            openThreadChanged(in: resolvedId)
            return cached
        }

        do {
            bringInChatFromBefore44(for: resolvedId)
            let threads = try threadStore.listThreads(containerId: resolvedId)
            if let fresh = Self.unsavedNewThread(for: resolvedId, savedThreadIds: threads.map(\.id)) {
                activeThreadIds[resolvedId] = fresh
                openThreadChanged(in: resolvedId)
                chatHistories[resolvedId] = []
                return []
            }
            if let mostRecent = threads.first {
                activeThreadIds[resolvedId] = mostRecent.id
                conversationDates[mostRecent.id] = mostRecent.updatedAt
                rememberFile(of: mostRecent, modified: nil)
                openThreadChanged(in: resolvedId)
                let loaded = mostRecent.messages.map { $0.sanitizedForPersistence() }
                chatHistories[resolvedId] = loaded
                return loaded
            }
        } catch {
            Log.error("[RAGService] Failed to load threads: \(error.localizedDescription)", category: .initialization)
        }

        openThreadChanged(in: resolvedId)
        chatHistories[resolvedId] = []
        return []
    }

    /// Points `activeThreadId`, the open library's conversation, at `containerId`'s own one, or at none when it has
    /// none yet. Every open conversation is `activeThreadIds[library]`; this one value follows the library on screen.
    ///
    /// Through 5.9 a library with no conversation left the previous library's id here, and its first question was saved
    /// under it: two libraries then shared one conversation id, and deleting or clearing one hid the other's
    /// conversation too (found 2026-12-24). Reading another library's history, as a shortcut's question does, moved it
    /// as well, so only the open library's reading moves it now.
    @MainActor
    private func openThreadChanged(in containerId: UUID) {
        guard containerId == containerService.activeContainerId else { return }
        let own = activeThreadIds[containerId]
        if activeThreadId != own { activeThreadId = own }
    }

    /// Preloads chat history without blocking the main actor on disk IO or JSON decoding.
    func preloadChatHistory(for containerId: UUID?) async -> [ChatMessage] {
        let resolvedId = containerId ?? self.containerService.activeContainerId

        if let cached = self.chatHistories[resolvedId] {
            self.openThreadChanged(in: resolvedId)
            return cached
        }

        do {
            self.bringInChatFromBefore44(for: resolvedId)
            let threads = try self.threadStore.listThreads(containerId: resolvedId)
            if let fresh = Self.unsavedNewThread(for: resolvedId, savedThreadIds: threads.map(\.id)) {
                self.activeThreadIds[resolvedId] = fresh
                self.openThreadChanged(in: resolvedId)
                self.chatHistories[resolvedId] = []
                return []
            }
            if let mostRecent = threads.first {
                self.activeThreadIds[resolvedId] = mostRecent.id
                self.conversationDates[mostRecent.id] = mostRecent.updatedAt
                self.rememberFile(of: mostRecent, modified: nil)
                self.openThreadChanged(in: resolvedId)
                let loaded = mostRecent.messages.map { $0.sanitizedForPersistence() }
                self.chatHistories[resolvedId] = loaded
                return loaded
            }
        } catch {
            Log.error(
                "[RAGService] Failed to load threads for container \(resolvedId): \(error.localizedDescription)",
                category: .initialization)
        }
        self.openThreadChanged(in: resolvedId)
        return []
    }

    /// Persists chat history for a container and updates the in-memory cache.
    ///
    /// Every message is kept. Through 5.9 only the newest 200 were saved, a limit from when a library had one history,
    /// so a long conversation lost its first questions and answers and changed its title (found 2026-12-24).
    /// - Parameters:
    ///   - threadId: the conversation `messages` are, when the caller knows it. Every window shares this engine, so the
    ///     library's open conversation is whichever window opened one last: a question asked in the first of two windows
    ///     was saved over the conversation the second had opened (found 2026-12-24). nil is the library's open one.
    ///   - writer: the window that saves, so the other windows showing this conversation take the new messages
    ///     (`chatConversationSaved`) instead of saving over them with their older copy.
    ///   - removing: the messages the person took out of this conversation since its last save (Ask Again, or a Retry that
    ///     replaces an answer). Only these are recorded as removed. One this copy lacks and doesn't name was added
    ///     elsewhere, and is joined to it.
    /// - Returns: the conversation the messages were saved as.
    @MainActor
    @discardableResult
    func persistChatHistory(
        _ messages: [ChatMessage], for containerId: UUID?, threadId: UUID? = nil, writer: UUID? = nil,
        removing: Set<UUID> = []
    ) -> UUID {
        let resolvedId = containerId ?? containerService.activeContainerId
        var messages = messages

        // The library's own open conversation, or a new one: never another library's (`openThreadChanged`), and never one
        // deleted meanwhile in another window, whose file would stay hidden with everything asked from here on.
        var threadIdToSave = threadId ?? activeThreadIds[resolvedId] ?? UUID()
        if threadStore.isDeleted(threadIdToSave, in: resolvedId) {
            threadIdToSave = UUID()
            // What was said in it before this question was deleted with it (5.9.1).
            if let question = messages.lastIndex(where: { $0.role == .user }) { messages = Array(messages[question...]) }
        }
        chatHistories[resolvedId] = messages
        // Nor one that holds none of these messages: a window with an empty chat doesn't know the library has one open. A
        // follow-up from Siri's card for another library was saved over that library's latest conversation (2026-12-24).
        if threadId == nil, let open = Self.conversationFiles[conversationFileKey(threadIdToSave)]?.messages,
            !open.isEmpty, open.isDisjoint(with: messages.map(\.id))
        {
            threadIdToSave = UUID()
        }
        activeThreadIds[resolvedId] = threadIdToSave
        openThreadChanged(in: resolvedId)

        // What another device added since this copy was read is kept, whenever it was sent: a question asked there just
        // before the last save here was dropped, and its answer kept (2026-12-24). That includes what this engine has read
        // from the file for another window since. Such a message was taken for one removed here, and left the other device
        // too (5.9.1).
        var writer = writer
        let file = conversationFileKey(threadIdToSave)
        if conversationDates[threadIdToSave] == nil { Self.conversationFiles[file] = nil }
        let lastSeen = Self.conversationFiles[file] ?? ConversationFile()
        var removed = lastSeen.removed.union(removing)
        var restored = lastSeen.restored
        let isBehind = !lastSeen.messages.subtracting(removed).isSubset(of: messages.map(\.id))
        if let known = conversationDates[threadIdToSave],
            isBehind
                || threadStore.modificationDate(id: threadIdToSave, containerId: resolvedId) != lastSeen.modified,
            let onDisk = try? threadStore.getThread(id: threadIdToSave, containerId: resolvedId),
            isBehind || onDisk.updatedAt > known.addingTimeInterval(1) || Self.hasMore(onDisk, than: lastSeen)
        {
            let removedThere = Self.messageIds(ConversationJoin.removedMessagesKey, in: onDisk)
            restored.formUnion(Self.messageIds(ConversationJoin.restoredMessagesKey, in: onDisk))
            // Put back there, and not taken out again here since.
            removed.subtract(restored.intersection(lastSeen.removed).subtracting(removing))
            removed.formUnion(removedThere)
            let held = Set(messages.map(\.id))
            let added = onDisk.messages.filter { !held.contains($0.id) && !removed.contains($0.id) }
            if !added.isEmpty || !held.isDisjoint(with: removedThere) {
                messages = Self.inTurns(
                    messages.filter { !removedThere.contains($0.id) }, adding: added.map { $0.sanitizedForPersistence() },
                    from: onDisk.messages)
                chatHistories[resolvedId] = messages
                writer = nil
            }
        }
        // One put back, as when Ask Again couldn't start, is not removed. The file says so, or a device that took the
        // removal in would keep it out (5.9.1).
        restored.formUnion(removed.intersection(messages.map(\.id)))
        removed.subtract(messages.map(\.id))
        restored.subtract(removed)
        let savedAt = Date()
        conversationDates[threadIdToSave] = savedAt

        let thread = EvidenceThread(
            id: threadIdToSave,
            containerId: resolvedId,
            title: Self.title(of: messages),
            // When its first message was sent. Through 5.9 every save wrote its own time here (found 2026-12-24).
            createdAt: messages.first?.timestamp ?? Date(),
            updatedAt: savedAt,
            messages: messages.map { $0.sanitizedForPersistence() },
            metadata: [ConversationJoin.removedMessagesKey: removed, ConversationJoin.restoredMessagesKey: restored]
                .filter { !$0.value.isEmpty }
                .mapValues { $0.map(\.uuidString).sorted().joined(separator: " ") }
        )

        do {
            try threadStore.saveThread(thread)
            // The next launch opens this conversation, not a New Chat left empty in another window (2026-12-24).
            UserDefaults.standard.removeObject(forKey: Self.unsavedNewThreadKey(resolvedId))
            // Dated before this save, the file is another device's, put there meanwhile.
            let modified = threadStore.modificationDate(id: threadIdToSave, containerId: resolvedId)
            Self.conversationFiles[file, default: ConversationFile()].modified = modified.flatMap { $0 >= savedAt ? $0 : nil }
            Self.conversationFiles[file]?.messages = Set(messages.map(\.id))
        } catch {
            Log.error(
                "[RAGService] Failed to save thread for container \(resolvedId): \(error.localizedDescription)",
                category: .initialization)
        }
        // Also after a save that failed: the next one has to say what was taken out, and nobody names it twice.
        Self.conversationFiles[file, default: ConversationFile()].removed = removed
        Self.conversationFiles[file]?.restored = restored
        NotificationCenter.default.post(
            name: .chatConversationSaved,
            object: SavedConversation(threadId: threadIdToSave, messages: messages, writer: writer))
        return threadIdToSave
    }

    private static func title(of messages: [ChatMessage]) -> String {
        let firstUserMessage = messages.first { $0.role == .user }?.content ?? "New Thread"
        return String(firstUserMessage.prefix(50)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Adds an answer to its own conversation, which may not be the open one: an answer that arrives after its library
    /// was left, or one an earlier run of the app never saved. Through 5.9 it went into whichever conversation was open.
    /// - Parameters:
    ///   - message: what it answers, its question or the answer Go Deeper was asked for.
    ///   - question: that question, put back when it was never saved either. nil adds none.
    /// - Returns: false when it couldn't be saved. A conversation deleted since takes nothing, and neither does a question
    ///   that was removed or answered since.
    @MainActor
    @discardableResult
    func addAnswer(
        _ answer: ChatMessage, to message: UUID, question: ChatMessage? = nil, in threadId: UUID, library: UUID
    ) -> Bool {
        guard !threadStore.isDeleted(threadId, in: library) else { return true }
        let saved = try? threadStore.getThread(id: threadId, containerId: library)
        // A file that can't be read now is not written over.
        guard saved != nil || threadStore.modificationDate(id: threadId, containerId: library) == nil else { return false }
        let open = activeThreadIds[library] == threadId ? chatHistories[library] : nil
        let held = open ?? saved?.messages ?? []
        // Held only in memory, as after a save that failed on a full disk, it isn't kept yet, so it's saved again.
        func isKept(_ id: UUID) -> Bool {
            guard open != nil, !isSaved(id) else { return true }
            persistChatHistory(held, for: library, threadId: threadId)
            return isSaved(id)
        }
        if held.contains(where: { $0.id == answer.id }) { return isKept(answer.id) }
        if let saved, Self.messageIds(ConversationJoin.removedMessagesKey, in: saved).contains(message) { return true }

        var added = [answer]
        let place = held.firstIndex { $0.id == message }
        if let place {
            if question != nil, let next = held.dropFirst(place + 1).first, next.role == .assistant { return isKept(next.id) }
        } else if let question {
            added.insert(question, at: 0)
        }
        let joined = Self.inTurns(held, adding: added, from: Array(held.prefix(place.map { $0 + 1 } ?? held.count)) + added)
        if open != nil {
            persistChatHistory(joined, for: library, threadId: threadId)
            return isSaved(answer.id)
        }

        var thread =
            saved
            ?? EvidenceThread(
                id: threadId, containerId: library, title: Self.title(of: joined),
                createdAt: joined.first?.timestamp ?? Date())
        thread.messages = joined.map { $0.sanitizedForPersistence() }
        thread.updatedAt = Date()
        do {
            try threadStore.saveThread(thread)
        } catch {
            Log.error("[RAGService] Failed to save an answer: \(error.localizedDescription)", category: .initialization)
            return false
        }
        rememberFile(of: thread, modified: nil)
        conversationDates[threadId] = thread.updatedAt
        NotificationCenter.default.post(
            name: .chatConversationSaved,
            object: SavedConversation(threadId: threadId, messages: thread.messages, writer: nil))
        return true
    }

    /// Puts the answers an earlier run of the app wrote and never saved into their own conversations, whichever is open,
    /// and forgets the questions nothing can be done for. Through 5.9 such an answer was only shown when its conversation
    /// was the one that opened, with its question last.
    /// - Returns: the records whose answers were put back, already forgotten, for a Maximum run to be counted.
    @MainActor
    func putBackUnsavedAnswers() -> [PendingAnswerStore.Record] {
        var putBack: [PendingAnswerStore.Record] = []
        for record in PendingAnswerStore.fromEarlierRuns {
            guard let library = record.containerId, containerService.containers.contains(where: { $0.id == library })
            else { continue }
            // 5.9 didn't write down the conversation. Its question was always saved in it.
            let threadId =
                record.threadId
                ?? listThreads(for: library).first { $0.messages.contains { $0.id == record.messageId } }?.id
            guard let threadId, !threadStore.isDeleted(threadId, in: library) else {
                PendingAnswerStore.clear(question: record.messageId)
                continue
            }
            guard let written = record.answer else {
                if Date().timeIntervalSince(record.askedAt) >= PendingAnswerStore.resumeWindow {
                    PendingAnswerStore.clear(question: record.messageId)
                }
                continue
            }
            let isDeeper = record.deepens != nil
            let answer = ChatMessage(
                id: record.unsavedMessage ?? (isDeeper ? record.messageId : UUID()), role: .assistant,
                content: written + record.restoredNote, containerId: library)
            let question = ChatMessage(
                id: record.messageId, role: .user, content: record.question, timestamp: record.askedAt,
                containerId: library)
            guard
                addAnswer(
                    answer, to: record.deepens ?? record.messageId, question: isDeeper ? nil : question, in: threadId,
                    library: library)
            else { continue }
            PendingAnswerStore.clear(question: record.messageId)
            if isSaved(answer.id) { putBack.append(record) }
        }
        return putBack
    }

    /// Whether a conversation's file holds this message, as far as this engine has written or read it. A save that failed
    /// leaves it out (5.9.1).
    @MainActor
    func isSaved(_ messageId: UUID) -> Bool {
        let engine = ObjectIdentifier(self)
        return Self.conversationFiles.contains { $0.key.engine == engine && $0.value.messages.contains(messageId) }
    }

    /// Reads each open conversation again when its file is newer than the copy held here, which is what a sync pass
    /// leaves when the conversation was continued on another device. Through 5.9 the older copy stayed open and the next
    /// question saved it over the other device's turns, on both devices (found 2026-12-24). One whose last message is a
    /// question still being answered is left: saving its answer keeps what was added (`persistChatHistory`).
    ///
    /// Turns asked here that the other device never received are kept, and saved with its own. A turn either device took
    /// out (Ask Again) stays out. A conversation deleted on another device closes: left open, the next question saved
    /// all of it again as a new conversation (2026-12-24).
    @MainActor
    func takeConversationsChangedElsewhere() {
        let deleted = threadStore.deletedThreadIDs()
        PendingAnswerStore.forget { record in
            guard let threadId = record.threadId, let library = record.containerId else { return false }
            return EvidenceThreadStore.isDeleted(threadId.uuidString, in: [library], entries: deleted)
        }
        for (library, held) in chatHistories where held.last?.role != .user {
            guard let threadId = activeThreadIds[library] else { continue }
            if EvidenceThreadStore.isDeleted(threadId.uuidString, in: [library], entries: deleted) {
                letGoOfDeletedConversation(threadId, in: library)
                continue
            }
            let file = conversationFileKey(threadId)
            // Read before the file is, so a change made between the two is read next time.
            guard let known = conversationDates[threadId],
                let modified = threadStore.modificationDate(id: threadId, containerId: library),
                modified != Self.conversationFiles[file]?.modified,
                let onDisk = try? threadStore.getThread(id: threadId, containerId: library)
            else { continue }
            let lastSeen = Self.conversationFiles[file] ?? ConversationFile()
            Self.conversationFiles[file, default: ConversationFile()].modified = modified
            // A sync pass that joined the two copies leaves the later one's date, which can be this device's own.
            guard onDisk.updatedAt > known.addingTimeInterval(1) || Self.hasMore(onDisk, than: lastSeen) else { continue }
            let received = Set(onDisk.messages.map(\.id))
            let restoredThere = Self.messageIds(ConversationJoin.restoredMessagesKey, in: onDisk)
            let removedHere = lastSeen.removed.subtracting(restoredThere)
            let removedThere = Self.messageIds(ConversationJoin.removedMessagesKey, in: onDisk)
            let loaded = onDisk.messages.filter { !removedHere.contains($0.id) }.map { $0.sanitizedForPersistence() }
            let taken = Self.conversationFiles[file]?.taken ?? .distantPast
            let unsent = held.filter {
                !received.contains($0.id) && !removedThere.contains($0.id) && $0.timestamp > taken
            }
            Self.conversationFiles[file]?.messages = received
            Self.conversationFiles[file]?.removed = removedHere.union(removedThere)
            Self.conversationFiles[file]?.restored = lastSeen.restored.union(restoredThere).subtracting(removedThere)
            if !unsent.isEmpty {
                conversationDates[threadId] = onDisk.updatedAt
                persistChatHistory(Self.inTurns(loaded, adding: unsent, from: held), for: library, threadId: threadId)
                continue
            }
            Self.conversationFiles[file]?.taken = onDisk.updatedAt
            chatHistories[library] = loaded
            conversationDates[threadId] = onDisk.updatedAt
            NotificationCenter.default.post(
                name: .chatConversationSaved,
                object: SavedConversation(threadId: threadId, messages: loaded, writer: nil))
        }
    }

    /// Closes a conversation deleted here, in any window, or on another device: the library has none open, and every
    /// window that shows it is emptied. A window that kept it saved all of it again with its next question.
    @MainActor
    private func letGoOfDeletedConversation(_ threadId: UUID, in library: UUID) {
        if activeThreadIds[library] == threadId {
            chatHistories[library] = []
            activeThreadIds[library] = nil
            openThreadChanged(in: library)
            // What the model kept of it would be read into the next question.
            TranscriptPersistenceService.shared.deleteTranscript(for: library)
            if #available(iOS 26.0, *) { ConversationMemoryService.shared.clearMemory(for: library) }
        }
        conversationDates[threadId] = nil
        Self.conversationFiles[conversationFileKey(threadId)] = nil
        NotificationCenter.default.post(
            name: .chatConversationSaved,
            object: SavedConversation(threadId: threadId, messages: [], writer: nil, isDeleted: true))
    }

    /// Deletes a conversation picked in a list, whichever window shows it.
    @MainActor
    func deleteConversation(_ threadId: UUID, in library: UUID) {
        do {
            try threadStore.deleteThread(id: threadId, containerId: library)
        } catch {
            Log.error("[RAGService] Failed to delete thread: \(error.localizedDescription)", category: .initialization)
            return
        }
        letGoOfDeletedConversation(threadId, in: library)
    }

    /// `kept` and the messages only `other` has, in time order turn by turn: a question and what followed it stay
    /// together, because Ask Again takes the message before an answer for its question. The same order
    /// `ConversationJoin` writes to the file. By message, two devices asked at the same moment gave question,
    /// question, answer, answer (found 2026-12-25).
    static func inTurns(_ kept: [ChatMessage], adding added: [ChatMessage], from other: [ChatMessage]) -> [ChatMessage] {
        var turns: [[ChatMessage]] = []
        var turnOfMessage: [UUID: Int] = [:]
        func place(_ message: ChatMessage, inTurn turn: Int?) {
            if let turn { turns[turn].append(message) } else { turns.append([message]) }
            turnOfMessage[message.id] = turn ?? turns.count - 1
        }
        func isBefore(_ first: ChatMessage, _ second: ChatMessage) -> Bool {
            (first.timestamp, first.id.uuidString) < (second.timestamp, second.id.uuidString)
        }
        for message in kept { place(message, inTurn: message.role == .user || turns.isEmpty ? nil : turns.count - 1) }

        // The question each message of the other copy followed there.
        var questionBefore: [UUID: UUID] = [:]
        var question: UUID?
        for message in other {
            if message.role == .user { question = message.id } else { questionBefore[message.id] = question }
        }
        for message in added {
            let asked = message.role == .user ? nil : questionBefore[message.id]
            place(message, inTurn: asked.flatMap { turnOfMessage[$0] })
        }
        return turns.map { [$0[0]] + $0.dropFirst().sorted(by: isBefore) }
            .sorted { isBefore($0[0], $1[0]) }
            .flatMap { $0 }
    }

    /// What this engine knows of a conversation's file.
    struct ConversationFile {
        /// The file's modification date when it was last read or written here, so an unchanged one isn't decoded again
        /// at each refresh. nil reads it.
        var modified: Date?
        /// The file's own date when it was last opened or taken from: later messages were asked here.
        var taken: Date?
        /// The messages the file held then, and the ones it says were removed or put back
        /// (`ConversationJoin.removedMessagesKey`, `restoredMessagesKey`).
        var messages: Set<UUID> = []
        var removed: Set<UUID> = []
        var restored: Set<UUID> = []
    }

    private static func messageIds(_ key: String, in thread: EvidenceThread) -> Set<UUID> {
        Set(ConversationJoin.ids(thread.metadata[key]).compactMap { UUID(uuidString: $0) })
    }

    /// Whether a file holds a message, or says one was removed or put back, that it didn't when it was last read here.
    private static func hasMore(_ thread: EvidenceThread, than seen: ConversationFile) -> Bool {
        !Set(thread.messages.map(\.id)).subtracting(seen.messages).isSubset(of: seen.removed)
            || !messageIds(ConversationJoin.removedMessagesKey, in: thread).isSubset(of: seen.removed)
            || !messageIds(ConversationJoin.restoredMessagesKey, in: thread).isSubset(of: seen.restored)
    }

    /// Two engines can hold one conversation, and one has not seen what the other saved.
    struct ConversationFileKey: Hashable {
        let engine: ObjectIdentifier
        let thread: UUID
    }

    @MainActor static var conversationFiles: [ConversationFileKey: ConversationFile] = [:]

    private func conversationFileKey(_ threadId: UUID) -> ConversationFileKey {
        ConversationFileKey(engine: ObjectIdentifier(self), thread: threadId)
    }

    @MainActor
    private func rememberFile(of thread: EvidenceThread, modified: Date?) {
        Self.conversationFiles[conversationFileKey(thread.id)] = ConversationFile(
            modified: modified, taken: thread.updatedAt, messages: Set(thread.messages.map(\.id)),
            removed: Self.messageIds(ConversationJoin.removedMessagesKey, in: thread),
            restored: Self.messageIds(ConversationJoin.restoredMessagesKey, in: thread))
    }

    /// Clears chat history for a container both in memory and on disk. `threadId` is the conversation the window shows;
    /// nil is the library's open one.
    @MainActor
    func clearChatHistory(for containerId: UUID?, threadId: UUID? = nil) {
        let resolvedId = containerId ?? containerService.activeContainerId
        chatHistories[resolvedId] = []
        let libraryThread = activeThreadIds.removeValue(forKey: resolvedId)
        let openThread = threadId ?? libraryThread
        UserDefaults.standard.removeObject(forKey: Self.unsavedNewThreadKey(resolvedId))

        if let openThread { deleteConversation(openThread, in: resolvedId) }
        openThreadChanged(in: resolvedId)

        // Reset Deep Think / Maximum mode live metrics to avoid stale UI
        resetDeepThinkLiveMetrics()

        // Also clear the persisted transcript and conversation memory when clearing chat history
        if #available(iOS 26.0, *) {
            TranscriptPersistenceService.shared.deleteTranscript(for: resolvedId)
            ConversationMemoryService.shared.clearMemory(for: resolvedId)
            Log.debug(
                "[RAGService] Cleared chat history, transcript, memory, and live metrics for container \(resolvedId)",
                category: .initialization)
        }

        // Reset the LLM session to clear transcript from memory
        resetLLMSession()
    }

    /// Resets the LLM session to clear accumulated transcript and free up context budget.
    /// Call after onboarding, when starting fresh, or when context budget is exhausted.
    @MainActor
    func resetLLMSession() {
        if let appleFMService = _llmService as? AppleFoundationLLMService {
            appleFMService.resetSession(clearTools: false)
            Log.info("[RAGService] Reset LLM session - context budget restored", category: .llm)
        }
    }

    /// Cancels any active long-running generation work and clears shared agentic state.
    /// This prevents back-to-back Deep Think runs from contending for the same FM session.
    @MainActor
    func cancelActiveGeneration(resetSession: Bool = true) {
        if let activeAgenticTask {
            Log.info("[RAGService] Cancelling active agentic generation", category: .llm)
            activeAgenticTask.cancel()
            self.activeAgenticTask = nil
        }

        resetDeepThinkLiveMetrics()

        if resetSession {
            resetLLMSession()
        }
    }

    /// Runs a stage that can only improve an answer whose text already exists, so that
    /// the question's `finishAnswerNow()` can end it and the caller keeps what it has.
    ///
    /// Deep Think's recursive research and verification loop, and Maximum's refinement, run after
    /// the final synthesis has streamed, and each can take minutes. Answers nil when the person
    /// asked to finish before the stage started or while it ran; every caller already treats nil as
    /// "nothing better found" and keeps its answer. Cancelling the query itself still reaches the
    /// stage through the cancellation handler, as it would a direct call, and still throws.
    @MainActor
    func runFinishableStage<T: Sendable>(
        _ operation: @escaping @MainActor () async throws -> T
    ) async throws -> T? {
        let question = Self.questionInProgress
        guard question?.finishRequested != true else { return nil }
        // Nothing a stage generates may stream: the answer it can replace is already on screen, and
        // the chat appends what it is sent.
        let stage = Task { @MainActor in
            try await LLMStreamingContext.$finalAnswerHandler.withValue(nil) {
                try await LLMStreamingContext.$handler.withValue(nil) {
                    try await operation()
                }
            }
        }
        let enclosing = question?.cancelFinishableStage
        question?.cancelFinishableStage = {
            enclosing?()
            stage.cancel()
        }
        defer { question?.cancelFinishableStage = enclosing }
        do {
            let value = try await withTaskCancellationHandler {
                try await stage.value
            } onCancel: {
                stage.cancel()
            }
            return question?.finishRequested == true ? nil : value
        } catch {
            if question?.finishRequested == true { return nil }
            throw error
        }
    }

    // MARK: - Evidence Threads Additions

    @MainActor
    func loadThread(_ threadId: UUID, for containerId: UUID) -> [ChatMessage] {
        do {
            let modified = threadStore.modificationDate(id: threadId, containerId: containerId)
            let thread = try threadStore.getThread(id: threadId, containerId: containerId)
            // The conversation before this one ends here, as it does for a New Chat. Through 5.9 its turns stayed in the
            // library's memory, and the next question was read against them (found 2026-12-24).
            if activeThreadIds[containerId] != thread.id { forgetPreviousConversation(in: containerId) }
            activeThreadId = thread.id
            activeThreadIds[containerId] = thread.id
            conversationDates[thread.id] = thread.updatedAt
            rememberFile(of: thread, modified: modified)
            UserDefaults.standard.removeObject(forKey: Self.unsavedNewThreadKey(containerId))
            let loaded = thread.messages.map { $0.sanitizedForPersistence() }
            chatHistories[containerId] = loaded
            return loaded
        } catch {
            Log.error(
                "[RAGService] Failed to load thread \(threadId): \(error.localizedDescription)",
                category: .initialization)
            // A new conversation has no file yet, and `createNewThread` already made it the open one with nothing in it.
            // Any other failure leaves the open conversation open, so its messages are what the chat goes on showing:
            // an empty chat here was saved over that conversation by the next question.
            if threadStore.isDeleted(threadId, in: containerId) {
                // Deleted, and no new one could be made in its place (the plan's limit): nothing is open.
                activeThreadIds[containerId] = nil
                openThreadChanged(in: containerId)
                chatHistories[containerId] = []
            }
            return chatHistories[containerId] ?? []
        }
    }

    func listThreads(for containerId: UUID) -> [EvidenceThread] {
        bringInChatFromBefore44(for: containerId)
        return (try? threadStore.listThreads(containerId: containerId)) ?? []
    }

    /// A library's conversations as the plan's limit counts them, for the limit and for the plans screen. The chat from
    /// before 4.4 that an update brought back takes no place of the plan's: nobody started it here.
    func countedThreadCount(for containerId: UUID) -> Int {
        let broughtIn = Self.idOfChatFromBefore44(for: containerId)
        return listThreads(for: containerId).filter { $0.id != broughtIn }.count
    }

    @MainActor
    func createNewThread(for containerId: UUID) throws {
        // An engine built by an action while the app is closed has no entitlement store. The plan is
        // kept in UserDefaults, so read it from there instead of treating a paying person as free.
        let tier = entitlementStore?.effectiveTier ?? EntitlementStore.currentEffectiveTier()
        let limit = QuotaPolicy.evidenceThreadLimit(for: tier)

        if countedThreadCount(for: containerId) >= limit {
            throw EvidenceThreadQuotaError(limit: limit, tier: tier)
        }

        let newId = UUID()
        activeThreadId = newId
        activeThreadIds[containerId] = newId
        chatHistories[containerId] = []
        UserDefaults.standard.set(newId.uuidString, forKey: Self.unsavedNewThreadKey(containerId))
        forgetPreviousConversation(in: containerId)
    }

    /// Clears what the model keeps of a library's conversation when another one opens in it.
    @MainActor
    private func forgetPreviousConversation(in containerId: UUID) {
        // The model's saved transcript is kept per library, not per conversation: left on disk, the next launch would
        // restore the old conversation's context into the new chat (refuting review, 2026-11-10).
        TranscriptPersistenceService.shared.deleteTranscript(for: containerId)
        // The library's conversation memory and the model's live session went on into the new chat through 5.8's
        // first builds, so its first question was rewritten and answered against the old one's turns (2026-11-15).
        if #available(iOS 26.0, *) {
            ConversationMemoryService.shared.clearMemory(for: containerId)
        }
        resetLLMSession()
    }

    /// A New Chat with nothing asked in it yet is not a file, so through 5.8's first builds the next launch reopened the
    /// library's most recent conversation (the owner's iPhone, 2026-11-10: New Chat in every library, then closed and
    /// reopened, and every library showed its old conversation). The new conversation's id is kept in this device's
    /// defaults, never synced, until it has a message or another conversation is opened.
    nonisolated static func unsavedNewThreadKey(_ containerId: UUID) -> String {
        "unsavedNewThread.\(containerId.uuidString)"
    }

    /// The library's New Chat when it has not been saved yet; nil once it has (its id is among the saved ones, and
    /// the record is dropped) or when there is none.
    nonisolated static func unsavedNewThread(for containerId: UUID, savedThreadIds: [UUID]) -> UUID? {
        let key = unsavedNewThreadKey(containerId)
        guard let raw = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: raw) else { return nil }
        if savedThreadIds.contains(id) {
            UserDefaults.standard.removeObject(forKey: key)
            return nil
        }
        return id
    }

    /// Resets Deep Think / Maximum mode live metrics to prevent stale state in UI.
    /// Call this when:
    /// - Chat is cleared
    /// - Mode is switched between Standard / Deep Think / Maximum
    /// - Container is changed
    @MainActor
    func resetDeepThinkLiveMetrics() {
        deepThinkLiveTokens = 0
        deepThinkLiveSteps = 0
        deepThinkLiveConfidence = 0
        lastAuditSnapshot = nil
        thinkingEvents.removeAll()
        Log.debug("[RAGService] Reset Deep Think live metrics and audit snapshot", category: .llm)
    }

    // MARK: - Transcript Persistence (iOS 26+)

    /// Save the current LLM session transcript to disk for later restoration.
    ///
    /// Call this when:
    /// - App enters background
    /// - User switches containers
    /// - After completing a conversation turn
    ///
    /// - Parameter containerId: The container to save transcript for (defaults to active container)
    @MainActor
    func saveSessionTranscript(for containerId: UUID? = nil) {
        guard #available(iOS 26.0, *) else { return }

        let resolvedId = containerId ?? containerService.activeContainerId

        // Get the current LLM service - must be AppleFoundationLLMService
        guard let appleFMService = llmService as? AppleFoundationLLMService,
            let transcript = appleFMService.transcript
        else {
            Log.debug("[RAGService] No transcript to save (service unavailable or no session)", category: .llm)
            return
        }

        TranscriptPersistenceService.shared.saveTranscriptTrimmed(transcript, for: resolvedId)
    }

    /// The query cache's key (5.7): the normalized question, then a digest of every library's
    /// documents with their passage counts, of the embedding model and of the app's version, so an
    /// import, a deletion, a re-import, a new model or an update gives a question a fresh search.
    /// `weights` are the library's Exact Words and Meaning weights, which act inside the search a cached one replaces:
    /// through 5.9 moving that slider changed nothing for a question already asked (found 2026-12-24).
    /// Pure, for `QueryCacheKeyTests`.
    nonisolated static func queryCacheKey(
        _ normalizedQuestion: String, documents: [(id: UUID, passages: Int)], embeddingProviderId: String,
        dimension: Int, weights: (meaning: Float, words: Float)?,
        appVersion: String = RAGService.appVersionForQueryCache
    ) -> String {
        var digest = SHA256()
        for document in documents.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            digest.update(data: Data("\(document.id.uuidString):\(document.passages)\n".utf8))
        }
        digest.update(data: Data("\(embeddingProviderId):\(dimension)\n\(appVersion)".utf8))
        if let weights { digest.update(data: Data("\n\(weights.meaning):\(weights.words)".utf8)) }
        let hex = digest.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(normalizedQuestion) #libraries \(hex)"
    }

    /// The app's version and build, part of the query cache's key: a search cached by an earlier
    /// version of the app is not reused after an update that changed how searching works.
    nonisolated static let appVersionForQueryCache: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }()

    /// A cached search is used only when every passage in it is from a document still in the
    /// libraries: one that is not would bring a deleted document's text into the answer.
    nonisolated static func cachedResultsAreCurrent(_ results: [RetrievedChunk], documentIds: Set<UUID>) -> Bool {
        !results.isEmpty && results.allSatisfy { documentIds.contains($0.chunk.documentId) }
    }

    /// What every cached search's key holds besides the question and the embedding model: each library's
    /// documents with their passage counts, and the app's version (5.7). While it stays the same a cached
    /// search can be found again; once it changes, none can.
    nonisolated static func queryCacheDocumentsToken(
        _ documents: [(id: UUID, passages: Int)], appVersion: String = RAGService.appVersionForQueryCache
    ) -> String {
        var digest = SHA256()
        for document in documents.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            digest.update(data: Data("\(document.id.uuidString):\(document.passages)\n".utf8))
        }
        digest.update(data: Data(appVersion.utf8))
        return digest.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static let queryCacheTokenKey = "queryCacheDocumentsToken"

    /// Deletes the cached searches once the documents or the app's version have changed since they were
    /// last deleted, and returns how many went, or nil when nothing had changed (5.7). Runs after the
    /// documents are saved and at launch. Through 5.6 nothing deleted a cached search: they kept the
    /// questions and the passages found, a deleted library's text among them, until the app was removed,
    /// and from 5.7 every import, deletion or update left all of them unreachable.
    /// `deleteAll` stands in for the database in tests. It is not a default closure that calls the store:
    /// Swift takes such a closure as the store actor's own, an error in the Swift 6 language mode.
    @discardableResult
    static func deleteUnreachableCachedSearches(
        documents: [(id: UUID, passages: Int)], defaults: UserDefaults = .standard,
        deleteAll: (() async -> Int)? = nil
    ) async -> Int? {
        let token = queryCacheDocumentsToken(documents)
        guard defaults.string(forKey: queryCacheTokenKey) != token else { return nil }
        let deleted: Int
        if let deleteAll {
            deleted = await deleteAll()
        } else {
            deleted = await SQLiteFullTextService.shared.deleteAllCachedQueries()
        }
        defaults.set(token, forKey: queryCacheTokenKey)
        if deleted > 0 {
            Log.info(
                "[RAGService] Deleted \(deleted) cached search(es) that no question can reach any more",
                category: .pipeline)
        }
        return deleted
    }

    /// The passages of a library's store that belong to a listed document (5.7). What the later steps of a question
    /// draw on (the spec sniper, cross-references, parent expansion, lexical recall) is this list, and they add
    /// passages after `passagesFromKnownDocuments` has run: on 2026-10-19 the spec sniper put the overview of a
    /// deleted note into an answer, cited as "Unknown" (`ShortcutsActionTests.testAPassageOfNoDocumentIsNotUsedInAnAnswer`).
    func chunksOfListedDocuments(_ chunks: [DocumentChunk]) async -> [DocumentChunk] {
        let listed = await MainActor.run { Set(self.documents.map(\.id)) }
        // The usual case drops nothing and keeps the store's own array rather than copying every passage
        // (review, 2026-10-19: about 60 MB for a 144,247-passage library).
        guard !chunks.allSatisfy({ listed.contains($0.documentId) }) else { return chunks }
        let kept = chunks.filter { listed.contains($0.documentId) }
        if kept.count < chunks.count {
            Log.warning(
                "[RAGService] \(chunks.count - kept.count) stored passage(s) belong to no listed document and are not used",
                category: .retrieval)
        }
        return kept
    }

    /// Leaves out a passage from the stores whose document is in no library (5.7): its document was deleted,
    /// or an import stopped before recording it, and an answer cited it as "Unknown". A passage the pipeline
    /// made itself, such as a camera or barcode capture, carries its own name and is kept. On 2026-10-15 the
    /// owner's library BDB0BCA5 held 27 such passages and no document.
    nonisolated static func passagesFromKnownDocuments(
        _ passages: [RetrievedChunk], knownDocumentIds: Set<UUID>
    ) -> (kept: [RetrievedChunk], dropped: Int) {
        let kept = passages.filter { passage in
            knownDocumentIds.contains(passage.chunk.documentId)
                || !(passage.sourceDocument.isEmpty || passage.sourceDocument == "Unknown")
        }
        return (kept, passages.count - kept.count)
    }

    /// Restore a previously saved transcript to enable conversation continuity.
    ///
    /// Call this when:
    /// - App enters foreground
    /// - User switches to a container
    /// - At app launch for the active container
    ///
    /// - Parameter containerId: The container to restore transcript for (defaults to active container)
    /// - Returns: `true` if a transcript was restored successfully
    @MainActor
    @discardableResult
    func restoreSessionTranscript(for containerId: UUID? = nil) -> Bool {
        guard #available(iOS 26.0, *) else { return false }

        let resolvedId = containerId ?? containerService.activeContainerId

        // Get the current LLM service - must be AppleFoundationLLMService
        guard let appleFMService = llmService as? AppleFoundationLLMService else {
            Log.debug("[RAGService] Cannot restore transcript (AppleFMService unavailable)", category: .llm)
            return false
        }

        // Load saved transcript
        guard let savedTranscript = TranscriptPersistenceService.shared.loadTranscript(for: resolvedId) else {
            return false
        }

        // Queue the transcript for restoration on next session creation
        return appleFMService.restoreFromTranscript(savedTranscript)
    }

    private static func idOfChatFromBefore44(for containerId: UUID) -> UUID {
        UUID.deterministic(from: AppSupportPaths.chatHistoryURL(containerId: containerId).lastPathComponent)
    }

    /// Brings a library's chat from before 4.4, which was one file per library, in among its conversations, once. From
    /// 4.4 to 5.9 nothing read that file, so the chat was gone after the update (found 2026-12-24). The file stays, and
    /// the conversation's id comes from the library's, so two devices make one conversation of it.
    @MainActor
    private func bringInChatFromBefore44(for containerId: UUID) {
        let done = "chatFromBefore44.\(containerId.uuidString)"
        let url = AppSupportPaths.chatHistoryURL(containerId: containerId)
        guard !UserDefaults.standard.bool(forKey: done), FileManager.default.fileExists(atPath: url.path) else { return }
        let id = Self.idOfChatFromBefore44(for: containerId)
        if threadStore.isDeleted(id, in: containerId)
            || threadStore.modificationDate(id: id, containerId: containerId) != nil
        {
            UserDefaults.standard.set(true, forKey: done)
            return
        }
        guard (Self.chatHistoryFileSize(at: url) ?? 0) <= Self.maxPersistedChatHistoryBytes,
            let messages = Self.readChatFromBefore44(at: url, containerId: containerId)
        else { return }
        if let first = messages.first, let last = messages.last {
            let question = messages.first { $0.role == .user }?.content ?? "New Thread"
            let thread = EvidenceThread(
                id: id, containerId: containerId,
                title: String(question.prefix(50)).trimmingCharacters(in: .whitespacesAndNewlines),
                createdAt: first.timestamp, updatedAt: last.timestamp, messages: messages)
            do {
                try threadStore.saveThread(thread, modified: last.timestamp)
            } catch {
                Log.error(
                    "[RAGService] Failed to bring in the older chat of container \(containerId): \(error.localizedDescription)",
                    category: .initialization)
                return
            }
        }
        UserDefaults.standard.set(true, forKey: done)
    }

    /// The messages of a chat file from before 4.4, or nil when it can't be read. What an answer carried beside its text
    /// is left out when it is not as this version writes it.
    private static func readChatFromBefore44(at url: URL, containerId: UUID) -> [ChatMessage]? {
        struct TextOnly: Decodable {
            let id: UUID
            let role: ChatMessage.Role
            let content: String
            let timestamp: Date?
        }
        do {
            let data = try WorkspaceSyncService.coordinatedReadData(from: url)
            if let messages = try? JSONDecoder().decode([ChatMessage].self, from: data) {
                return messages.map { $0.sanitizedForPersistence() }
            }
            return try JSONDecoder().decode([TextOnly].self, from: data).map {
                ChatMessage(
                    id: $0.id, role: $0.role, content: $0.content, timestamp: $0.timestamp ?? Date(timeIntervalSince1970: 0),
                    containerId: containerId)
            }
        } catch {
            Log.error(
                "[RAGService] Failed to read the older chat of container \(containerId): \(error.localizedDescription)",
                category: .initialization)
            return nil
        }
    }

    private nonisolated static func chatHistoryFileSize(at url: URL) -> Int? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return attrs[.size] as? Int
    }

    @MainActor
    func syncContainerStats(for containerId: UUID, lastIndexedAt: Date? = nil) {
        let containerDocuments = documentsForContainer(containerId)
        let totalChunks = containerDocuments.reduce(0) { $0 + $1.totalChunks }
        containerService.updateStats(
            for: containerId,
            totalDocuments: containerDocuments.count,
            totalChunks: totalChunks,
            lastIndexedAt: lastIndexedAt
        )
    }

    @MainActor
    func syncAllContainerStats() {
        let containerIds = containerService.containers.map(\.id)
        for containerId in containerIds {
            syncContainerStats(for: containerId)
        }
    }

    @MainActor
    func persistIngestionQueueState() {
        savePersistedIngestionQueueState()
    }

    @MainActor
    func restoreIngestionQueueIfNeeded() async {
        await restorePersistedIngestionQueueIfNeeded()
    }

    @MainActor
    func recordIngestionQueueTombstones(for items: [IngestionItem]) {
        guard !items.isEmpty else { return }
        let discardedAt = Date()
        ingestionQueueTombstones = IngestionQueueTombstonePolicy.merged(
            ingestionQueueTombstones,
            items.map {
                IngestionQueueTombstone(
                    id: $0.id,
                    containerId: $0.containerId,
                    discardedAt: discardedAt
                )
            }
        )
    }

    @MainActor
    private var selfHealingSuppressedContainerIds: Set<UUID> {
        get {
            let values =
                UserDefaults.standard.stringArray(
                    forKey: Self.selfHealingSuppressedContainersDefaultsKey
                ) ?? []
            return Set(values.compactMap(UUID.init(uuidString:)))
        }
        set {
            UserDefaults.standard.set(
                newValue.map(\.uuidString).sorted(),
                forKey: Self.selfHealingSuppressedContainersDefaultsKey
            )
        }
    }

    @MainActor
    func suppressSelfHealing(for containerIds: Set<UUID>) {
        guard !containerIds.isEmpty else { return }
        selfHealingSuppressedContainerIds.formUnion(containerIds)
        pendingSelfHealingContainerIds.removeAll { containerIds.contains($0) }
    }

    @MainActor
    func clearSelfHealingSuppression(for containerId: UUID) {
        selfHealingSuppressedContainerIds.remove(containerId)
    }

    @MainActor
    func isSelfHealingSuppressed(for containerId: UUID) -> Bool {
        selfHealingSuppressedContainerIds.contains(containerId)
    }

    nonisolated static func isAutomaticSelfHealingItem(_ item: IngestionItem) -> Bool {
        guard item.metrics.isRebuild else { return false }
        return isAutomaticSelfHealingReason(item.metrics.rebuildReason)
    }

    /// Whether a rebuild's reason is the app's own repair rather than the person's Rebuild (also the journal's
    /// `rebuild.start` `selfHealing`, 5.8).
    nonisolated static func isAutomaticSelfHealingReason(_ reason: String) -> Bool {
        reason.localizedCaseInsensitiveContains("self-healing")
            || reason.localizedCaseInsensitiveContains("empty vector store")
    }

    /// The engines that have read the saved import queue, and those that saved over it without having read it. A file
    /// added from Shortcuts with the app closed did that, and the files of an interrupted import left the queue for
    /// good (2026-12-24). What they found there goes into each of their saves, for the next launch to offer.
    @MainActor private static let enginesThatReadTheQueue = NSHashTable<AnyObject>.weakObjects()
    @MainActor private static let enginesThatDidNot = NSHashTable<AnyObject>.weakObjects()
    @MainActor static var queueLeftUnread: [(item: IngestionItem, context: IngestionContext)] = []

    @MainActor
    private func noteTheQueueLeftUnread(at url: URL) {
        guard !Self.enginesThatReadTheQueue.contains(self), !Self.enginesThatDidNot.contains(self) else { return }
        Self.enginesThatDidNot.add(self)
        guard let data = try? WorkspaceSyncService.coordinatedReadData(from: url),
            let state = try? Self.savedIngestionQueue(in: data, of: url)
        else { return }
        ingestionQueueTombstones = IngestionQueueTombstonePolicy.merged(ingestionQueueTombstones, state.tombstones)
        let contexts = Dictionary(state.contexts.map { ($0.id, $0.context) }, uniquingKeysWith: { first, _ in first })
        let known = Set(Self.queueLeftUnread.map(\.item.id))
        for item in state.items where !item.stage.isTerminal || Self.isSavedFailure(item) {
            guard !known.contains(item.id) else { continue }
            Self.queueLeftUnread.append((item, contexts[item.id] ?? .userInitiated))
        }
    }

    /// The imports into a library this device doesn't list, from the saved queue last read. Each save holds them, for
    /// when the library is back. Through 5.9 the next save dropped them, and a library can be missing for one launch: its
    /// list couldn't be read, or iCloud hasn't brought it yet (found 2026-12-25). Not those of a library deleted here, not
    /// another device's, which its own queue has, and not a rebuild's, whose document is listed.
    @MainActor static var rowsOfUnlistedLibraries: [(item: IngestionItem, context: IngestionContext)] = []

    /// The imports in the saved queue that this engine doesn't show: those of a library it doesn't list, and all of them
    /// until it has read the queue. Nil when the queue can't be read in full: any file can be one of theirs.
    @MainActor
    func savedImportsNotShown() -> [IngestionItem]? {
        let url = AppSupportPaths.ingestionQueueURL()
        guard !UnreadableList.isKept(url) else { return nil }
        let state: PersistedIngestionQueueState
        do {
            state = try JSONDecoder().decode(PersistedIngestionQueueState.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            return nil
        }
        let left = Set(ingestionItems.map(\.id) + (ingestionQueueTombstones + state.tombstones).map(\.id))
        return state.items.filter { !left.contains($0.id) && (!$0.stage.isTerminal || Self.isSavedFailure($0)) }
    }

    @MainActor
    func savePersistedIngestionQueueState() {
        let url = AppSupportPaths.ingestionQueueURL()
        noteTheQueueLeftUnread(at: url)
        let tombstonedIds = Set(ingestionQueueTombstones.map(\.id))
        let keptFailures = ingestionItems.filter { !tombstonedIds.contains($0.id) && isKeptFailure($0) }
        let keptIds = Set(keptFailures.map(\.id))
        let activeItems = ingestionItems.filter {
            !$0.stage.isTerminal && !tombstonedIds.contains($0.id) && !keptIds.contains($0.id)
        }
        let recentTerminalItems = ingestionItems.filter { item in
            guard !tombstonedIds.contains(item.id), !keptIds.contains(item.id) else { return false }
            guard item.stage.isTerminal else { return false }
            if let finishedAt = item.finishedAt {
                return Date().timeIntervalSince(finishedAt) < 900  // 15 minutes
            }
            return false
        }

        let ownIds = Set(ingestionItems.map(\.id))
        var heldIds = ownIds.union(tombstonedIds)
        let leftUnread =
            ((Self.enginesThatReadTheQueue.contains(self) ? [] : Self.queueLeftUnread) + Self.rowsOfUnlistedLibraries
            + Self.failuresPutAway)
            .filter { heldIds.insert($0.item.id).inserted }
        let itemsToPersist = activeItems + recentTerminalItems + keptFailures.map(Self.savedFailure)
        let state = PersistedIngestionQueueState(
            items: leftUnread.map(\.item) + itemsToPersist,
            contexts: leftUnread.map { PersistedIngestionContext(id: $0.item.id, context: $0.context) }
                + itemsToPersist.map {
                    PersistedIngestionContext(id: $0.id, context: ingestionContexts[$0.id] ?? .userInitiated)
                },
            tombstones: ingestionQueueTombstones,
            updatedAt: Date()
        )

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(state)
            try WorkspaceSyncService.coordinatedWriteData(data, to: url)
        } catch {
            Log.error(
                "[RAGService] Failed to persist ingestion queue: \(error.localizedDescription)", category: .ingestion)
        }
    }

    @MainActor
    func restorePersistedIngestionQueueIfNeeded() async {
        // Don't let a workspace reload overwrite an in-flight runtime queue.
        // During shared-workspace sync churn, reloadWorkspaceData() can fire while the
        // current device is actively importing. Restoring the persisted snapshot in
        // that moment incorrectly demotes same-device leased items back to
        // "Queued for pickup", even though the live task is still running.
        // Another device's import shown here is not this device's work: counted, it froze its own row and stopped every
        // reload until the app was reopened (found 2026-12-24).
        let hasActiveRuntimeIngestion =
            ingestionTask != nil
            || ingestionItems.contains { !$0.stage.isTerminal && !Self.isAnotherDevicesItem($0) }
        guard !hasActiveRuntimeIngestion else { return }

        let url = AppSupportPaths.ingestionQueueURL()
        guard let data = try? WorkspaceSyncService.coordinatedReadData(from: url) else {
            if !FileManager.default.fileExists(atPath: url.path) {
                Self.enginesThatReadTheQueue.add(self)
                // No queue, so another device's import has ended too. Its rows stayed until a relaunch (2026-12-24).
                Self.librariesImportedElsewhere = []
                Self.rowsOfUnlistedLibraries = []
                if ingestionItems.contains(where: { Self.isAnotherDevicesItem($0) }) {
                    ingestionItems.removeAll { Self.isAnotherDevicesItem($0) }
                }
                checkAgainAfterAnotherDevicesImport()
            }
            IngestionRuntimeBridge.shared.endLiveActivity()
            return
        }

        do {
            let state = try Self.savedIngestionQueue(in: data, of: url)
            Self.enginesThatReadTheQueue.add(self)
            ingestionQueueTombstones = IngestionQueueTombstonePolicy.merged(
                ingestionQueueTombstones,
                state.tombstones
            )
            let tombstonedIds = Set(ingestionQueueTombstones.map(\.id))
            var restoredItems: [IngestionItem] = []
            var restoredContexts: [UUID: IngestionContext] = [:]
            let currentDeviceID = WorkspaceSyncService.currentDeviceID()
            let now = Date()
            let validContainerIds = Set(containerService.containers.map(\.id))
            let knownDeletedContainerIds = ContainerService.deletedContainerIds()
            let defaultContainerId = containerService.containers.first?.id
            // Libraries with a saved rebuild item (5.8): checked below rather than dropped or rebuilt outright.
            var rebuildsToResume: [UUID: Set<UUID>] = [:]
            // Items this restore leaves out for good, retired with a tombstone so the iCloud copy of the queue loses them
            // too (5.8). Left out without one, the next sync pass merged them back: on the owner's devices on 2026-11-13
            // the shared queue held 59 such items, some from 2026-10-20, and every one kept its library counted as
            // importing, so `WorkspaceSyncService` left that library's vector store unsynced on every pass. Only items
            // this device holds the lease on, or whose lease has run out: another device's live import is its own.
            var retired: [IngestionItem] = []
            // A file waiting behind another device's import is that device's too (`deviceAtWork(onWaiting:)`).
            let devicesAtWork = Self.otherDevicesAtWork(in: state.items, device: currentDeviceID, now: now)
            let sharedLibraryIds = Set(containerService.containers.filter { $0.syncMode == .iCloudShared }.map(\.id))
            func otherDevice(for item: IngestionItem) -> String? {
                let library = item.containerId ?? defaultContainerId
                return Self.deviceAtWork(
                    onWaiting: item, among: devicesAtWork,
                    libraryIsShared: library.map(sharedLibraryIds.contains) ?? false)
            }
            func retire(_ item: IngestionItem) {
                guard otherDevice(for: item) == nil else { return }
                if item.isLeased(to: currentDeviceID, at: now) || !item.hasActiveLease(at: now) { retired.append(item) }
            }
            var rebuildItemsByLibrary: [UUID: [IngestionItem]] = [:]
            var leftOutRowsPutAway = false
            // Read from the whole queue, before any row is left out below.
            Self.librariesImportedElsewhere = Set(
                state.items.compactMap { item -> UUID? in
                    guard !item.stage.isTerminal, !item.metrics.isRebuild, !tombstonedIds.contains(item.id),
                        otherDevice(for: item) != nil
                            || Self.isAnotherDevicesItem(item, device: currentDeviceID) && item.hasActiveLease(at: now)
                    else { return nil }
                    return item.containerId ?? defaultContainerId
                })
            // Before the first wait below, since any save in between has to hold them.
            let savedContexts = Dictionary(state.contexts.map { ($0.id, $0.context) }, uniquingKeysWith: { first, _ in first })
            Self.rowsOfUnlistedLibraries = state.items.filter { item in
                guard !tombstonedIds.contains(item.id), !item.stage.isTerminal || Self.isSavedFailure(item),
                    !item.metrics.isRebuild, !Self.isAnotherDevicesItem(item, device: currentDeviceID)
                else { return false }
                guard let library = item.containerId ?? defaultContainerId else { return true }
                return !validContainerIds.contains(library) && !knownDeletedContainerIds.contains(library)
            }.map { ($0, savedContexts[$0.id] ?? .userInitiated) }

            for item in state.items {
                guard !tombstonedIds.contains(item.id) else { continue }
                // One that failed on this device is offered again after a relaunch. While its row is still on screen, that
                // row stays as it is, and one put away with the panel waits for the next launch.
                let failedBefore =
                    Self.isSavedFailure(item) && Self.isThisDevicesItem(item, device: currentDeviceID)
                    && !ingestionItems.contains { $0.id == item.id }
                    && !Self.failuresPutAway.contains { $0.item.id == item.id }
                guard !item.stage.isTerminal || failedBefore else { continue }

                if let containerId = item.containerId, !validContainerIds.contains(containerId) {
                    // One that isn't deleted waits in the saved queue (`rowsOfUnlistedLibraries`).
                    Log.warning(
                        "[RAGService] Skipping persisted ingestion item of a library that is not listed: \(item.url.lastPathComponent)",
                        category: .ingestion)
                    // Retired for good when this device deleted the library and the item carries this device's lease
                    // (5.8): skipped without a tombstone, the next sync pass merged it back and it was skipped again on
                    // every reload. A tombstone reaches every device, so an item never leased or leased by another device
                    // is not retired (`isThisDevicesItem`), nor is one whose library is only not listed yet.
                    if knownDeletedContainerIds.contains(containerId), Self.isThisDevicesItem(item, device: currentDeviceID) {
                        retired.append(item)
                    }
                    continue
                }

                if item.containerId == nil, defaultContainerId == nil {
                    Log.warning(
                        "[RAGService] Skipping persisted ingestion item because no default library exists: \(item.url.lastPathComponent)",
                        category: .ingestion)
                    continue
                }

                if let resolvedContainerId = item.containerId ?? defaultContainerId,
                    let container = containerService.containers.first(where: { $0.id == resolvedContainerId }),
                    let existingDoc = existingImportedDocument(
                        in: resolvedContainerId,
                        storageRelativePath: item.storageRelativePath,
                        fileHash: item.documentHash
                    )
                {
                    // Ask the metadata, not the vector store.
                    //
                    // `Document.totalChunks` is written when ingestion completes and is
                    // loaded synchronously at launch — it is the same figure the startup
                    // log reports as "Loaded 2 documents (196 chunks)". The vector store
                    // is loaded lazily per container, so querying it during queue restore
                    // asks a store that may not be open yet, and an unopened store answers
                    // "empty" without raising an error.
                    //
                    // A device log shows exactly that sequence:
                    //
                    //     16:  [RAGService] Loaded 2 documents (196 chunks)
                    //     60:  [BNNS] Loaded 182 chunks          (one container only)
                    //    106:  Retaining ... chunks are missing  (the guard, too early)
                    //    400:  [BNNS] Persisted 13 chunks        (the document's own chunks)
                    //
                    // The ingestion had completed. The store simply had not been opened
                    // for that container when the guard ran, so every relaunch resurrected
                    // a finished import and asked the user to resume it.
                    // A rebuild keeps the document listed with its count while its passages are cleared (5.8), so a
                    // listed document says nothing about whether its rebuild finished. Through the first 5.8 builds
                    // the rebuild was dropped here as "already imported" and its documents stayed without passages
                    // (the owner's iPhone, 2026-11-03 16:11: a 21-document rebuild ended by a relaunch).
                    if item.metrics.isRebuild {
                        rebuildsToResume[resolvedContainerId, default: []].insert(existingDoc.id)
                        rebuildItemsByLibrary[resolvedContainerId, default: []].append(item)
                        continue
                    }
                    if existingDoc.totalChunks > 0 {
                        Log.info(
                            "[RAGService] Dropping persisted ingestion item for already imported document: "
                                + "\(item.url.lastPathComponent) (\(existingDoc.totalChunks) chunks recorded)",
                            category: .ingestion
                        )
                        retire(item)
                        continue
                    }

                    // Metadata itself reports zero chunks, which is the ambiguous case:
                    // either the ingestion truly did not finish, or the record predates
                    // chunk counting. Consult the store. One that can't be read says neither,
                    // so the import stays in the queue, paused, for the person to go on with.
                    // Through 5.9 it was left out here and gone with the queue's next save.
                    let database = self.vectorRouter.db(for: container)
                    // The check needs which document each passage belongs to and nothing of
                    // its text, so it reads the store's records (5.7).
                    let allChunks: [PassageRecord]?
                    do {
                        allChunks = try await database.passageRecords()
                    } catch {
                        Log.error(
                            "[RAGService] Vector store read failed while checking '\(item.url.lastPathComponent)' "
                                + "(container \(resolvedContainerId)): \(type(of: error)) — \(error.localizedDescription). "
                                + "Keeping the queued item, paused.",
                            category: .ingestion
                        )
                        allChunks = nil
                    }

                    if allChunks?.contains(where: { $0.documentId == existingDoc.id }) == true {
                        Log.info(
                            "[RAGService] Dropping persisted ingestion item for already imported document: \(item.url.lastPathComponent)",
                            category: .ingestion
                        )
                        retire(item)
                        continue
                    } else if let allChunks {
                        // Name what was actually inspected. Zero matches out of a store
                        // holding thousands of chunks means the lookup missed, not that
                        // the document is absent -- most likely the wrong container's
                        // database, or a document record whose id no longer matches the
                        // id its chunks carry.
                        let distinctDocs = Set(allChunks.map(\.documentId)).count
                        Log.warning(
                            "[RAGService] Retaining interrupted ingestion item for '\(item.url.lastPathComponent)': "
                                + "0 chunks matched document \(existingDoc.id) in container \(resolvedContainerId), "
                                + "which holds \(allChunks.count) chunks across \(distinctDocs) document(s). "
                                + (allChunks.isEmpty
                                    ? "The store is empty, so this ingestion genuinely did not complete."
                                    : "The store is NOT empty, so this is an id or container mismatch rather than a missing document."),
                            category: .ingestion
                        )
                    }
                }

                if item.url.isFileURL {
                    let reachable = (try? item.url.checkResourceIsReachable()) ?? false
                    if !reachable, Self.isAnotherDevicesItem(item) {
                        // Its file is on the device that queued it. Through 5.9 an import paused there was taken off
                        // that device's queue because the file was not here (2026-12-24).
                        leftOutRowsPutAway = true
                        continue
                    }
                    if !reachable {
                        Log.warning(
                            "[RAGService] Skipping persisted ingestion item because file is unreachable: \(item.url.lastPathComponent)",
                            category: .ingestion)
                        retire(item)
                        continue
                    }
                    if FileManager.default.isUbiquitousItem(at: item.url) {
                        try? FileManager.default.startDownloadingUbiquitousItem(at: item.url)
                    }
                }

                var resumedItem = item
                if resumedItem.events.count > 100 {
                    resumedItem.events.removeFirst(resumedItem.events.count - 100)
                }

                if let device = otherDevice(for: item) {
                    // It names the device, so nothing here waits for it, stops it or takes it.
                    resumedItem.detail = "Waiting on another device"
                    resumedItem.leaseOwnerDeviceId = device
                } else if item.isLeased(to: currentDeviceID, at: now) || !item.hasActiveLease(at: now) {
                    resumedItem.stage = .paused
                    // A restart does not lose streamed-PDF progress: `importLargePDFStreamed` skips
                    // any batch whose `endPage <= lastCompletedPage`. Report what is preserved, so a
                    // user does not cancel a resume that would have worked — discarding a queue item
                    // deletes the checkpoint directory, whereas a restart does not.
                    //
                    // The page total comes from the interrupted run's own persisted metrics rather
                    // than from reopening the document, because this function is `@MainActor` and
                    // runs during launch. When there is no checkpoint, `restored` is nil and both
                    // assignments below are exactly what they were before.
                    let restored = documentProcessor.restoredIngestionProgress(
                        for: item.url,
                        knownPageCount: item.metrics.pageCount
                    )
                    resumedItem.detail =
                        failedBefore ? Self.failedLastTimeDetail : restored?.detail ?? "Paused after app restart"
                    resumedItem.progress = restored?.fraction
                    resumedItem.startedAt = nil
                    resumedItem.finishedAt = nil
                    // Kept with the reason, which the row shows.
                    if !failedBefore { resumedItem.errorMessage = nil }
                    resumedItem.clearLease()
                    resumedItem.leaseOwnerDeviceId = currentDeviceID
                } else {
                    resumedItem.detail = "Processing on another device"
                }

                // The person closed its row here, and it still runs there.
                if Self.isAnotherDevicesItem(resumedItem), Self.otherDevicesImportsPutAway.contains(item.id) {
                    leftOutRowsPutAway = true
                    continue
                }
                restoredItems.append(resumedItem)
            }

            // A saved rebuild item doesn't say its document still needs one (5.8): the queue file is shared through iCloud,
            // so it can hold another device's, and the rebuild can have finished before the item was cleared. On the
            // owner's iPhone on 2026-11-03 at 17:53 a first version of this restarted 34 documents of Library 6 from the
            // Mac's unfinished rebuild, though the phone had rebuilt them at 16:35. So each library gets the check its
            // opening gets, which rebuilds only the documents with no passages in the store.
            for (libraryId, documentIds) in rebuildsToResume {
                Log.info(
                    "[RAGService] \(documentIds.count) saved rebuild item(s) for \(libraryId); checking which documents still have no passages",
                    category: .ingestion)
                VerificationJournal.record("rebuild.checkedAfterRelaunch", ["documents": "\(documentIds.count)"])
                await evaluateSemanticIndexHealth(for: libraryId)
                // The check has rebuilt what still had no passages, under items of its own, or found nothing to do;
                // either way the saved items are done with (the next launch checks the library again).
                for item in rebuildItemsByLibrary[libraryId] ?? [] { retire(item) }
            }
            if !retired.isEmpty {
                recordIngestionQueueTombstones(for: retired)
                Log.info(
                    "[RAGService] Retired \(retired.count) finished or unreachable import queue item(s), so no library stays counted as importing",
                    category: .ingestion)
                VerificationJournal.record("queue.retired", ["items": "\(retired.count)"])
            }

            // Rows of another device's import that has ended there go.
            let restoredIds = Set(restoredItems.map(\.id))
            if ingestionItems.contains(where: { Self.isAnotherDevicesItem($0) && !restoredIds.contains($0.id) }) {
                ingestionItems.removeAll { Self.isAnotherDevicesItem($0) && !restoredIds.contains($0.id) }
            }
            checkAgainAfterAnotherDevicesImport()

            guard !restoredItems.isEmpty else {
                // With another device's import in it, closed here, or rows that wait there, the saved queue stays as it is.
                let keepsRows = !Self.rowsOfUnlistedLibraries.isEmpty || ingestionItems.contains(where: isKeptFailure)
                if !leftOutRowsPutAway && !keepsRows || !retired.isEmpty {
                    if ingestionQueueTombstones.isEmpty, !keepsRows {
                        try? WorkspaceSyncService.coordinatedRemoveItem(at: url)
                    } else {
                        savePersistedIngestionQueueState()
                    }
                }
                IngestionRuntimeBridge.shared.endLiveActivity()
                return
            }

            let validIds = Set(restoredItems.map(\.id))
            for entry in state.contexts where validIds.contains(entry.id) {
                restoredContexts[entry.id] = entry.context
            }

            let otherDevicesIds = Set(restoredItems.filter { Self.isAnotherDevicesItem($0) }.map(\.id))
            liveActivityTrackedIngestionIds.formUnion(
                restoredContexts.compactMap { id, context in
                    context == .userInitiated && !otherDevicesIds.contains(id) ? id : nil
                }
            )

            // Failed files stay until they are dismissed (`pruneCompletedIngestionItems`), and an import or a rebuild
            // that began while this read the stores keeps its rows.
            ingestionItems =
                ingestionItems.filter {
                    (!$0.stage.isTerminal || $0.stage == .failed) && !restoredIds.contains($0.id)
                } + restoredItems
            ingestionContexts.merge(restoredContexts) { _, restored in restored }
            Log.info(
                "[RAGService] Restored \(restoredItems.count) queued ingestion item(s) after interruption; waiting for resume decision",
                category: .ingestion)
            // Another device's running import alone is read again on every reload; saved each time, it would send iCloud
            // a new copy of the queue each time.
            if !retired.isEmpty || restoredItems.contains(where: { !Self.isAnotherDevicesItem($0) }) {
                savePersistedIngestionQueueState()
            }
            if restoredItems.contains(where: { $0.stage == .paused }) {
                IngestionRuntimeBridge.shared.endLiveActivity()
                NotificationCenter.default.post(
                    name: NSNotification.Name("com.openintelligence.showIngestionQueue"), object: nil)

                // Retransmit after a delay to ensure view is mounted and listening
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    NotificationCenter.default.post(
                        name: NSNotification.Name("com.openintelligence.showIngestionQueue"), object: nil)
                }
            } else {
                syncIngestionLiveActivity()
            }
        } catch {
            Log.error(
                "[RAGService] Failed to restore persisted ingestion queue: \(error.localizedDescription)",
                category: .ingestion)
            // Kept beside the unreadable lists first; a file that can't be kept stays where it is.
            if (try? UnreadableList.entries(IngestionItem.self, in: data, of: url)) != nil {
                try? WorkspaceSyncService.coordinatedRemoveItem(at: url)
            }
        }
    }

    /// The saved queue, without the entries this version can't read: a newer version on another device can save an import
    /// stage this one doesn't know. The entries are kept whole beside the unreadable lists first (`UnreadableList`).
    /// Through 5.9 one such entry deleted every paused and waiting import (found 2026-12-24).
    static func savedIngestionQueue(
        in data: Data, of url: URL, keepingIn folder: URL = UnreadableList.folder
    ) throws -> PersistedIngestionQueueState {
        do {
            return try JSONDecoder().decode(PersistedIngestionQueueState.self, from: data)
        } catch {
            guard let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw error }
            func entries<Entry: Decodable>(_ type: Entry.Type, _ key: String) throws -> [Entry] {
                guard let list = saved[key] as? [Any] else { return [] }
                let listData = try JSONSerialization.data(withJSONObject: list, options: .sortedKeys)
                return try UnreadableList.entries(type, in: listData, of: url, keepingIn: folder)
            }
            return PersistedIngestionQueueState(
                items: try entries(IngestionItem.self, "items"),
                contexts: try entries(PersistedIngestionContext.self, "contexts"),
                tombstones: try entries(IngestionQueueTombstone.self, "tombstones"),
                updatedAt: Date())
        }
    }

    @MainActor
    func clearRuntimeIngestionQueueState() {
        guard !ingestionItems.isEmpty || !ingestionContexts.isEmpty || !liveActivityTrackedIngestionIds.isEmpty else {
            return
        }

        ingestionItems.removeAll()
        ingestionContexts.removeAll()
        liveActivityTrackedIngestionIds.removeAll()
        syncIngestionLiveActivity()
    }

    @MainActor
    func clearIngestionQueue() {
        let discardedItems = ingestionItems
        recordIngestionQueueTombstones(for: discardedItems)
        suppressSelfHealing(
            for: Set(
                discardedItems.compactMap { item in
                    Self.isAutomaticSelfHealingItem(item) ? item.containerId : nil
                }))
        if ingestionTask != nil {
            // The import that is running sees these and removes what it had stored.
            requestedIngestionCancellationIds.formUnion(
                discardedItems.filter { !$0.stage.isTerminal && $0.stage != .queued && $0.stage != .paused }.map(\.id))
        }
        cancelIngestionTaskAndSetItAside()
        isProcessing = false
        ingestionItems.removeAll()
        removeCommittedPieces(of: discardedItems.filter { $0.stage == .queued || $0.stage == .paused })
        ingestionContexts.removeAll()
        liveActivityTrackedIngestionIds.removeAll()
        syncIngestionLiveActivity()
        savePersistedIngestionQueueState()
    }

    /// Pauses the import queue at the person's word (5.7, roadmap row "Ingestion has no pause
    /// control"). A tester three hours into a five-hour import asked for it on 2026-08-29.
    ///
    /// The file being imported stops the way it does when iOS ends the app's background time: a
    /// file imported in pieces (a PDF over 10 MB; a text, Markdown or JSON Lines file over 8 MB)
    /// keeps its checkpoint and goes on from its last saved piece, and any other file starts over,
    /// which the paused item says. Every file still waiting is paused too. The queue then waits for
    /// Continue (`continuePausedIngestionQueue`) or Discard, as it does after the app was closed in
    /// the middle of an import.
    ///
    /// A rebuild's document in hand finishes first and its row says so: the rebuild is not this queue's
    /// task, and stopping one part-way would leave the document with some of its passages.
    @MainActor
    func pauseIngestionQueue() {
        let activeIndices = ingestionItems.indices.filter {
            !ingestionItems[$0].stage.isTerminal && ingestionItems[$0].stage != .paused
                && !Self.isAnotherDevicesItem(ingestionItems[$0]) && Self.rebuildsInHand[ingestionItems[$0].id] == nil
        }
        let finishingFirst = ingestionItems.filter { !$0.stage.isTerminal && Self.rebuildsInHand[$0.id] != nil }.map(\.id)
        guard !activeIndices.isEmpty || !finishingFirst.isEmpty else { return }
        ingestionPausedByPerson = true
        cancelIngestionTaskAndSetItAside()
        if finishingFirst.isEmpty {
            isProcessing = false
            processingStatus = ""
        }
        for id in finishingFirst { sayItFinishesFirst(id) }

        for index in activeIndices {
            let restored = documentProcessor.restoredIngestionProgress(
                for: ingestionItems[index].url, knownPageCount: ingestionItems[index].metrics.pageCount)
            // Only a file that has started can have pages read; one still waiting is not looked up.
            let keepsPages = restored == nil && ingestionItems[index].stage != .queued
                && hasReadPages(of: ingestionItems[index].url)
            ingestionItems[index].stage = .paused
            ingestionItems[index].detail =
                restored != nil
                ? Self.pausedKeepsPlaceDetail
                : keepsPages ? Self.pausedKeepsPagesDetail : Self.pausedStartsOverDetail
            ingestionItems[index].progress = restored?.fraction
            ingestionItems[index].startedAt = nil
            ingestionItems[index].finishedAt = nil
            ingestionItems[index].errorMessage = nil
            ingestionItems[index].clearLease()
            ingestionItems[index].leaseOwnerDeviceId = WorkspaceSyncService.currentDeviceID()
            ingestionItems[index].events.append(
                IngestionEvent(stage: .paused, title: "Paused", detail: ingestionItems[index].detail))
        }

        Log.info("[RAGService] The person paused \(activeIndices.count) import(s)", category: .ingestion)
        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
    }

    /// What a paused import says about continuing (5.7).
    static let pausedKeepsPlaceDetail = "Paused. Continues from where it stopped"
    static let pausedStartsOverDetail = "Paused. Starts over when you continue"
    static let pausedKeepsPagesDetail = "Paused. Pages already read are kept"

    /// Whether a PDF of 10 MB or less has pages read already. Each one is kept in the file's checkpoint folder as it is
    /// read, whatever the file's size, and the next run loads it; through 5.9 such a file said it starts over.
    @MainActor
    private func hasReadPages(of url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "pdf" else { return false }
        // The folder is looked for and not made, as `restoredIngestionProgress` does.
        let folder = AppSupportPaths.localCacheDir()
            .appendingPathComponent("IngestionCheckpoints", isDirectory: true)
            .appendingPathComponent(documentProcessor.computeDocumentFingerprint(at: url), isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.hasPrefix("page_") && $0.hasSuffix(".json") }
    }

    @MainActor
    func handleContinuedIngestionExpiration(backgroundTimeRanOut: Bool = false) {
        // A paused file stays paused: the import the person's pause stopped ends through here. A file added after the
        // pause is running, and is set aside like any other (through 5.9 a paused file kept it from that). A rebuild's
        // document that finishes after the pause goes on.
        let activeIndices = ingestionItems.indices.filter {
            !ingestionItems[$0].stage.isTerminal && ingestionItems[$0].stage != .paused
                && !Self.isAnotherDevicesItem(ingestionItems[$0])
                && !(ingestionPausedByPerson && Self.rebuildsInHand[ingestionItems[$0].id] != nil)
                && !waitsForItsLibrary(ingestionItems[$0])
        }
        guard !activeIndices.isEmpty else {
            savePersistedIngestionQueueState()
            syncIngestionLiveActivity()
            return
        }

        #if canImport(UIKit)
            // The system can take its background task back while the app is in front (it does
            // when the task shows no progress, and for reasons of its own). An import does not
            // need background time while the person is looking at it, so it goes on.
            if backgroundTimeRanOut, UIApplication.shared.applicationState == .active {
                Log.info(
                    "[RAGService] The system ended the import's background task with the app in front; the import goes on",
                    category: .ingestion)
                return
            }
        #endif

        // Only the call that finds a task running is the system stopping the queue. The loop's
        // own catch calls this again on its way out, and that call must not set the flag a
        // second time: the queue may already have been started again by then.
        if ingestionTask != nil {
            cancelIngestionTaskAndSetItAside()
            ingestionStoppedByBackgroundExpiry = true
        }
        isProcessing = false
        processingStatus = ""

        for index in activeIndices {
            ingestionItems[index].stage = .queued
            ingestionItems[index].detail = IngestionItem.queuedForResumeDetail
            // A file imported in pieces, or a streamed PDF, keeps what its checkpoint holds, so
            // the bar stays where the import stands instead of going back to nothing.
            ingestionItems[index].progress =
                documentProcessor.restoredIngestionProgress(
                    for: ingestionItems[index].url, knownPageCount: ingestionItems[index].metrics.pageCount
                )?.fraction
            ingestionItems[index].startedAt = nil
            ingestionItems[index].finishedAt = nil
            ingestionItems[index].errorMessage = nil
            ingestionItems[index].metrics = Self.metricsKeptForResume(ingestionItems[index].metrics)
            ingestionItems[index].clearLease()
            ingestionItems[index].leaseOwnerDeviceId = WorkspaceSyncService.currentDeviceID()
        }

        Log.warning(
            "[RAGService] Continued ingestion expired; queued \(activeIndices.count) item(s) for resume",
            category: .ingestion)
        savePersistedIngestionQueueState()
        syncIngestionLiveActivity()
    }

    /// What a file set aside for later still has to say about itself: that it is a rebuild and why, and its page count.
    /// Through 5.9 a rebuild's files lost their mark here and waited as new imports of documents already in the library.
    static func metricsKeptForResume(_ metrics: PipelineMetrics) -> PipelineMetrics {
        var kept = PipelineMetrics()
        kept.isRebuild = metrics.isRebuild
        kept.rebuildReason = metrics.rebuildReason
        kept.isAutoAdaptive = metrics.isAutoAdaptive
        kept.pageCount = metrics.pageCount
        return kept
    }

    /// Starts the queue again after a background window ran out. Called when the app comes back
    /// to the front. Through 5.6 an import stopped this way sat at "Queued for resume" until the
    /// person noticed and started it again. A file imported in pieces goes on from its last
    /// committed piece; any other import starts over, as it did when started by hand.
    @MainActor
    func resumeIngestionStoppedInBackgroundIfNeeded() {
        guard ingestionStoppedByBackgroundExpiry else { return }
        ingestionStoppedByBackgroundExpiry = false
        guard ingestionTask == nil else { return }
        let waiting = ingestionItems.filter { $0.stage == .queued }
        guard !waiting.isEmpty else { return }
        Log.info(
            "[RAGService] Back in front: continuing \(waiting.count) import(s) that a background limit stopped",
            category: .ingestion)
        resumeUserInitiatedIngestionBackgroundSupportIfNeeded(
            restoredItems: ingestionItems.filter { !$0.stage.isTerminal && $0.stage != .paused })
        syncIngestionLiveActivity()
        // The new task waits for the cancelled one to end (`startIngestionTaskIfNeeded`).
        startIngestionTaskIfNeeded()
    }

    /// Cancels the queue's task and sets it aside, so the next one can wait for it to end.
    @MainActor
    func cancelIngestionTaskAndSetItAside() {
        guard let task = ingestionTask else { return }
        task.cancel()
        ingestionTaskUnwinding = task
        ingestionTask = nil
        importInHand = nil
    }

    /// Whether the person asked for this queue item to be cancelled, as opposed to the system
    /// stopping the queue.
    @MainActor
    func isIngestionCancellationRequested(_ id: UUID) -> Bool {
        requestedIngestionCancellationIds.contains(id)
    }

    /// The bookkeeping a finished import in pieces shares with any other: the time is noted so
    /// that self-tuning does not answer a large new document by re-embedding the whole library.
    @MainActor
    func noteStreamedImportFinished(in containerId: UUID) {
        lastIngestionCompletionTime[containerId] = Date()
    }

    @MainActor
    func resumeUserInitiatedIngestionBackgroundSupportIfNeeded(restoredItems: [IngestionItem]) {
        #if canImport(UIKit)
            guard UIApplication.shared.applicationState == .active else { return }
        #endif

        let resumedUserInitiatedItems = restoredItems.filter { liveActivityTrackedIngestionIds.contains($0.id) }
        guard !resumedUserInitiatedItems.isEmpty else { return }

        let subtitle =
            resumedUserInitiatedItems.count == 1
            ? resumedUserInitiatedItems[0].filename
            : "\(resumedUserInitiatedItems.count) documents"
        IngestionRuntimeBridge.shared.beginUserInitiatedIngestion(
            title: ImportProgress.title(of: resumedUserInitiatedItems),
            subtitle: subtitle
        )
    }

}

/// A conversation as it was just saved, for the other windows that show it (`chatConversationSaved`).
struct SavedConversation {
    let threadId: UUID
    let messages: [ChatMessage]
    let writer: UUID?
    /// It was deleted, and `messages` is empty.
    var isDeleted = false
}

extension Notification.Name {
    /// `persistChatHistory` saved a conversation; the object is a `SavedConversation`.
    static let chatConversationSaved = Notification.Name("OpenIntelligence.chatConversationSaved")
}
