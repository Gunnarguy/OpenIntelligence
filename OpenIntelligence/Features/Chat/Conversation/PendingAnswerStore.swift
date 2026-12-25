//
//  PendingAnswerStore.swift
//  OpenIntelligence
//
//  The question being answered, kept on this device so an answer the app lost can be asked again on its own (5.8).
//

import Foundation

/// The question whose answer is running, kept in this device's defaults, never synced: a synced record would have the
/// Mac answer the iPhone's question. On the owner's iPhone on 2026-11-05 a Deep Think answer existed only in memory;
/// iOS ended the app while it waited in the background, and the reopened chat showed the question and "This answer
/// didn't finish." (roadmap row `40f49a74d54f812dbdd8fd628b622299`). The chat now asks it again once, by itself, in the
/// mode it was asked in; a second loss shows Ask again as before.
@MainActor enum PendingAnswerStore {
    nonisolated struct Record: Codable, Equatable, Sendable {
        let messageId: UUID
        let question: String
        let mode: String
        let containerId: UUID?
        let askedAt: Date
        var resumed: Bool
        /// The answer's text once its last word was written, before its checks (5.8, 2026-11-19). On the owner's
        /// iPhone an answer finished in the background at 12:00:50 ("The safe internal temperature for fish is 145°F")
        /// and iOS ended the app during the checks that follow, before it was saved; the reopened chat asked the
        /// question again from the start. With the text kept here the chat shows that answer instead.
        var answer: String? = nil
        /// Whether Maximum's model wrote `answer`, which uses one of the free plan's runs when the chat shows it.
        var maximumWroteIt: Bool? = nil
        /// The answer's message, when the conversation couldn't be saved with it (5.9.1). `answer` is then what the chat
        /// showed, and its run is counted already.
        var unsavedMessage: UUID? = nil
        /// The conversation `unsavedMessage` belongs to.
        var threadId: UUID? = nil

        /// What the chat says under `answer` when it shows it after a relaunch.
        var restoredNote: String {
            unsavedMessage == nil
                ? "\n\n*(Saved before its sources were checked: iOS closed the app in the background. "
                    + "Ask again for the checked answer with its sources.)*"
                : "\n\n*(This device couldn't save the conversation when this was answered, so the sources are missing. "
                    + "Ask again for the answer with its sources.)*"
        }
    }

    /// How old a lost question may be and still be asked again by itself.
    nonisolated static let resumeWindow: TimeInterval = 24 * 60 * 60

    private static let key = "pendingAnswer.v1"

    /// Whether a question was asked in this process. A record found before any is from a process that ended with its
    /// answer unsaved; one found after is an answer still running here, which must not be asked twice.
    static private(set) var askedThisLaunch = false

    /// Set just before the chat asks a lost question again, so its record is marked as already asked again once.
    static var resumingNextSend = false

    static func record(messageId: UUID, question: String, mode: RAGQualityMode, containerId: UUID?, now: Date = Date()) {
        askedThisLaunch = true
        let resumed = resumingNextSend
        resumingNextSend = false
        save(
            Record(
                messageId: messageId, question: question, mode: mode.rawValue, containerId: containerId, askedAt: now,
                resumed: resumed))
    }

    static var current: Record? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    /// Keeps the written answer with its question's record, for the chat to show if the app ends before it is saved.
    /// `fromLongRun` is what the words themselves say (`LLMStreamEvent.isFromLongRun`): a Maximum question handed to
    /// Standard is no Maximum run.
    static func keepAnswer(_ text: String, forQuestion messageId: UUID, fromLongRun: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var record = current, record.messageId == messageId else { return }
        record.answer = trimmed
        record.maximumWroteIt = fromLongRun && RAGQualityMode(rawValue: record.mode)?.canonical == .maximum
        save(record)
    }

    /// The answer to a question is in the conversation. The question is forgotten once the conversation is saved with
    /// it. When that save failed, as on a full disk, the record stays and holds the answer for the next launch: through
    /// 5.9 it was cleared either way, and a relaunch lost the answer. Its run is counted now, so the record says none is
    /// left to count.
    static func finish(
        question messageId: UUID, answer: String, message: UUID, threadId: UUID?, isSaved: Bool
    ) {
        guard !isSaved else { return clear(question: messageId) }
        guard var record = current, record.messageId == messageId else { return }
        record.answer = answer
        record.maximumWroteIt = nil
        record.unsavedMessage = message
        record.threadId = threadId
        save(record)
        UserDefaults.standard.synchronize()
    }

    /// Forgets an answer whose conversation couldn't be saved, once a later save holds it.
    static func forgetOnceSaved(_ isSaved: (UUID) -> Bool) {
        if let message = current?.unsavedMessage, isSaved(message) { clear() }
    }

    /// Forgets the question, and returns once that's saved. The chat counts a Maximum run only after this, both for an
    /// answer that arrives and for one shown after a relaunch, and the second needs the record. So an app that ends in
    /// between counts an answer once or not at all, and never twice (5.9.1).
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        // Apple calls this unnecessary, and it's the documented way to wait for a removal to be written.
        UserDefaults.standard.synchronize()
    }

    /// Forgets this question once its answer, or the reason there is none, is saved in the conversation. The record of a
    /// question asked since stays.
    static func clear(question messageId: UUID) {
        clear { $0 == messageId }
    }

    /// Forgets the question only when it's one of a window's own. The windows share this record, and through the first
    /// 5.9.1 builds Stop or Clear Chat in one forgot the question another was answering.
    static func clear(where isOwn: (UUID) -> Bool) {
        if let question = current?.messageId, isOwn(question) { clear() }
    }

    static func save(_ record: Record) {
        if let data = try? JSONEncoder().encode(record) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// The question to put back in the open conversation, when the save that failed had left it out too. Only in its own
    /// conversation, or in an empty one, which is what opens when its own was never saved.
    nonisolated static func unsavedQuestion(
        _ record: Record?, among messageIds: [UUID], threadId: UUID?, containerId: UUID?, now: Date = Date()
    ) -> ChatMessage? {
        guard let record, record.unsavedMessage != nil, record.containerId == containerId,
            !messageIds.contains(record.messageId), messageIds.isEmpty || record.threadId == threadId,
            now.timeIntervalSince(record.askedAt) < resumeWindow
        else { return nil }
        return ChatMessage(
            id: record.messageId, role: .user, content: record.question, timestamp: record.askedAt,
            containerId: record.containerId)
    }

    /// The record when the chat's last message is its question, unanswered, in the same library and mode, asked within
    /// the window, and not already asked again once. Nil otherwise. An answer that couldn't be saved is only shown, so
    /// neither the mode nor a second try matters to it.
    nonisolated static func resumable(
        _ record: Record?, lastMessageId: UUID?, lastMessageIsQuestion: Bool, containerId: UUID?, mode: RAGQualityMode,
        now: Date = Date()
    ) -> Record? {
        guard let record, lastMessageIsQuestion, record.messageId == lastMessageId, record.containerId == containerId,
            record.unsavedMessage != nil || (!record.resumed && record.mode == mode.rawValue),
            now.timeIntervalSince(record.askedAt) < resumeWindow
        else { return nil }
        return record
    }
}
