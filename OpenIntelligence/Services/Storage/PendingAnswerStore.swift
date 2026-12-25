//
//  PendingAnswerStore.swift
//  OpenIntelligence
//
//  The questions being answered, kept on this device so an answer the app lost can be shown, or asked again on its own
//  (5.8).
//

import Foundation

/// The questions whose answers are running, kept in this device's defaults, never synced: a synced record would have the
/// Mac answer the iPhone's question. On the owner's iPhone on 2026-11-05 a Deep Think answer existed only in memory;
/// iOS ended the app while it waited in the background, and the reopened chat showed the question and "This answer
/// didn't finish." (roadmap row `40f49a74d54f812dbdd8fd628b622299`). The chat now asks it again once, by itself, in the
/// mode it was asked in; a second loss shows Ask again as before.
///
/// Each question has its own record (5.9.1). Through 5.9 there was one for the whole device, so a question asked in a
/// second window dropped the first one's. A record goes with its conversation and its library, however they are deleted
/// (`EvidenceThreadStore`).
@MainActor enum PendingAnswerStore {
    nonisolated struct Record: Codable, Equatable, Sendable {
        /// The question's message, or a Go Deeper run's own id.
        let messageId: UUID
        let question: String
        let mode: String
        /// The conversation's library.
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
        /// The conversation the question was asked in. nil in a record 5.9 left.
        var threadId: UUID? = nil
        /// The answer Go Deeper was asked for, when this is its run. That adds no question to the conversation.
        var deepens: UUID? = nil

        static let closedNote =
            "\n\n*(Saved before its sources were checked, because the app closed first. "
            + "Ask again for the checked answer with its sources.)*"
        static let unsavedNote =
            "\n\n*(This device couldn't save the conversation when this was answered, so the sources are missing. "
            + "Ask again for the answer with its sources.)*"

        /// What the chat says under `answer` when it shows it after a relaunch.
        var restoredNote: String { unsavedMessage == nil ? Self.closedNote : Self.unsavedNote }
    }

    /// How old a lost question may be and still be asked again by itself.
    nonisolated static let resumeWindow: TimeInterval = 24 * 60 * 60

    /// How many records are kept. More questions than this never run at once.
    nonisolated static let limit = 8

    private static let key = "pendingAnswer.v1"

    /// What was asked in this process. A record of anything else is from a process that ended before its answer was
    /// saved; one of these can be an answer still running here, which must not be asked twice or shown as lost.
    private static var askedHere: Set<UUID> = []

    static var askedThisLaunch: Bool { !askedHere.isEmpty }

    static var fromEarlierRuns: [Record] { records.filter { !askedHere.contains($0.messageId) } }

    /// Set just before the chat asks a lost question again, so its record is marked as already asked again once.
    static var resumingNextSend = false

    static func record(
        messageId: UUID, question: String, mode: RAGQualityMode, containerId: UUID?, threadId: UUID?,
        deepens: UUID? = nil, now: Date = Date()
    ) {
        askedHere.insert(messageId)
        let resumed = resumingNextSend
        resumingNextSend = false
        // Asked again: the run before it is not a lost one.
        if let deepens { forget { $0.deepens == deepens } }
        save(
            Record(
                messageId: messageId, question: question, mode: mode.rawValue, containerId: containerId, askedAt: now,
                resumed: resumed, threadId: threadId, deepens: deepens))
    }

    /// Oldest first. 5.9 saved one record by itself.
    static var records: [Record] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        let decoder = JSONDecoder()
        if let records = try? decoder.decode([Record].self, from: data) { return records }
        return (try? decoder.decode(Record.self, from: data)).map { [$0] } ?? []
    }

    /// The newest one.
    static var current: Record? { records.last }

    /// Keeps the written answer with its question's record, for the chat to show if the app ends before it is saved.
    /// `fromLongRun` is what the words themselves say (`LLMStreamEvent.isFromLongRun`): a Maximum question handed to
    /// Standard is no Maximum run.
    static func keepAnswer(_ text: String, forQuestion messageId: UUID, fromLongRun: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var record = records.first(where: { $0.messageId == messageId }) else { return }
        record.answer = trimmed
        record.maximumWroteIt = fromLongRun && RAGQualityMode(rawValue: record.mode)?.canonical == .maximum
        save(record)
    }

    /// The answer to a question is in the conversation. The question is forgotten once the conversation is saved with
    /// it. When that save failed, as on a full disk, the record stays and holds the answer for the next launch: through
    /// 5.9 it was cleared either way, and a relaunch lost the answer. Its run is counted now, so the record says none is
    /// left to count.
    static func finish(question messageId: UUID, answer: String, message: UUID, isSaved: Bool) {
        guard !isSaved else { return clear(question: messageId) }
        guard var record = records.first(where: { $0.messageId == messageId }) else { return }
        record.answer = answer
        record.maximumWroteIt = nil
        record.unsavedMessage = message
        save(record)
        UserDefaults.standard.synchronize()
    }

    /// Forgets an answer whose conversation couldn't be saved, once a later save holds it.
    static func forgetOnceSaved(_ isSaved: (UUID) -> Bool) {
        forget { $0.unsavedMessage.map(isSaved) ?? false }
    }

    /// Forgets the records `isGone` picks, and returns once that's saved. The chat counts a Maximum run only after this,
    /// both for an answer that arrives and for one shown after a relaunch, and the second needs the record. So an app
    /// that ends in between counts an answer once or not at all, and never twice (5.9.1).
    static func forget(where isGone: (Record) -> Bool) {
        let all = records
        let kept = all.filter { !isGone($0) }
        guard kept.count != all.count else { return }
        write(kept)
        // Apple calls this unnecessary, and it's the documented way to wait for a removal to be written.
        UserDefaults.standard.synchronize()
    }

    static func clear() {
        forget { _ in true }
    }

    /// Forgets this question once its answer, or the reason there is none, is saved in the conversation. The records of
    /// the other questions stay.
    static func clear(question messageId: UUID) {
        forget { $0.messageId == messageId }
    }

    /// Forgets a window's own questions. The windows share the records, and through the first 5.9.1 builds Stop or Clear
    /// Chat in one forgot the question another was answering.
    static func clear(where isOwn: (UUID) -> Bool) {
        forget { isOwn($0.messageId) }
    }

    /// Adds a record, or replaces its question's. Past the limit the oldest one with no written answer goes first.
    static func save(_ record: Record) {
        var kept = records
        if let index = kept.firstIndex(where: { $0.messageId == record.messageId }) {
            kept[index] = record
        } else {
            kept.append(record)
        }
        if kept.count > limit { kept.remove(at: kept.dropLast().firstIndex { $0.answer == nil } ?? 0) }
        write(kept)
    }

    private static func write(_ records: [Record]) {
        if records.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// The record when nothing was written for it and it is what the chat ends with: its question, unanswered, or the
    /// answer its Go Deeper was asked for. In the same library and mode, asked within the window, and not already asked
    /// again once. nil otherwise.
    nonisolated static func resumable(
        _ record: Record?, lastMessageId: UUID?, lastMessageIsQuestion: Bool, containerId: UUID?, mode: RAGQualityMode,
        now: Date = Date()
    ) -> Record? {
        guard let record, record.answer == nil, lastMessageIsQuestion == (record.deepens == nil),
            lastMessageId == record.deepens ?? record.messageId, record.containerId == containerId, !record.resumed,
            record.mode == mode.rawValue, now.timeIntervalSince(record.askedAt) < resumeWindow
        else { return nil }
        return record
    }
}
