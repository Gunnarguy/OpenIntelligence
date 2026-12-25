//
//  QuestionsBeingAnswered.swift
//  OpenIntelligence
//

import Combine
import Foundation

/// The questions being answered now, and the window each was asked in. A window that shows another window's
/// conversation takes its question as soon as it is saved, before there is an answer, and said "This answer didn't
/// finish." with Ask again for as long as the first window was writing it (2026-12-24).
@MainActor
final class QuestionsBeingAnswered: ObservableObject {
    static let shared = QuestionsBeingAnswered()

    @Published private var windows: [UUID: UUID] = [:]

    func begin(_ question: UUID, in window: UUID) { windows[question] = window }

    func end(_ question: UUID) {
        if windows[question] != nil { windows[question] = nil }
    }

    /// Whether `window` asked it and is still answering it.
    func isAnswered(_ question: UUID, in window: UUID) -> Bool { windows[question] == window }

    /// Whether another window than `window` is answering it. The window that asked knows by itself, and offers Ask
    /// again at once when its answer is stopped.
    func isAnswered(_ question: UUID, outside window: UUID) -> Bool {
        windows[question].map { $0 != window } ?? false
    }
}
