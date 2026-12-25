//
//  CloudConsentTurn.swift
//  OpenIntelligence
//

import Combine
import Foundation

/// What decides which window shows a consent sheet (5.9.1). The app's root view and the chat fill it from the Mac's or
/// the iPad's own window objects.
struct ConsentWindow {
    var id = UUID()
    /// Still there: on screen, in the Dock, or behind another tab.
    var isOpen: @MainActor () -> Bool = { true }
    /// Where the person can see it.
    var isOnScreen: @MainActor () -> Bool = { true }
    /// Nearest the front of those on screen.
    var isInFront: @MainActor () -> Bool = { true }
}

/// Which consent sheet one window shows, one at a time (5.9.1).
///
/// Two requests in a row take the sheet's item from the first to nil to the second while the first sheet is still
/// closing. Apple documents an item that changes, where the system closes one sheet and opens the next, and says nothing
/// about this (`sheet(item:onDismiss:content:)`, read 2026-12-25). So the second waits here until the first has closed.
///
/// Every window hears of every request, and one shows it: the window its question was asked in, or the one in front when
/// that window is closed, minimized or in the background. A picture's and an action's request has no window, so it goes to
/// the one in front. Through the first 5.9.1 builds the chat's sheet opened in every window at once, and a minimized
/// window could take an action's request, which then waited for good.
///
/// The engine asks `isOpen` before it gives a request up, and only windows that still exist count. A window that goes
/// away with its sheet up never says that the sheet closed.
@MainActor
final class CloudConsentTurn: ObservableObject {
    /// The sheet's item.
    @Published var shown: CloudTransmissionRecord?
    /// The window this is for, set before it's asked for anything.
    var window = ConsentWindow()
    private var requested: CloudTransmissionRecord?
    /// The request whose sheet is open, until that sheet has closed.
    private var openSheet: UUID?

    private static let turns = NSHashTable<CloudConsentTurn>.weakObjects()

    init() { Self.turns.add(self) }

    /// Whether a window has the sheet for this request open.
    static func isOpen(_ id: UUID) -> Bool {
        turns.allObjects.contains { $0.openSheet == id && $0.window.isOpen() }
    }

    /// The engine's request, or nil once it's settled. Asked again while it waits, because a window can close or come
    /// forward meanwhile (`CloudConsentSheet`).
    func request(_ record: CloudTransmissionRecord?) {
        let mine = record.flatMap { isMine($0) ? $0 : nil }
        requested = mine
        if openSheet == nil {
            if shown != mine { shown = mine }
        } else if openSheet != mine?.id {
            shown = nil
        }
    }

    private func isMine(_ record: CloudTransmissionRecord) -> Bool {
        if has(record.id) { return true }
        let others = Self.turns.allObjects.filter { $0 !== self && $0.window.isOpen() }
        guard !others.contains(where: { $0.has(record.id) }), window.isOnScreen() else { return false }
        if record.window == window.id { return true }
        if let asked = record.window, others.contains(where: { $0.window.id == asked && $0.window.isOnScreen() }) {
            return false
        }
        return window.isInFront()
    }

    /// This window shows it, or is about to. One that left the screen before its sheet opened lets it go.
    private func has(_ id: UUID) -> Bool {
        openSheet == id || (requested?.id == id && window.isOnScreen())
    }

    func opened(_ id: UUID) {
        openSheet = id
    }

    func closed() {
        openSheet = nil
        shown = requested
    }
}
