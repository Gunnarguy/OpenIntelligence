//
//  CloudConsentTurn.swift
//  OpenIntelligence
//

import Combine
import Foundation

/// Which consent sheet one chat window shows, one at a time (5.9.1).
///
/// Two requests in a row take the sheet's item from the first to nil to the second while the first sheet is still
/// closing. Apple documents an item that changes, where the system closes one sheet and opens the next, and says nothing
/// about this (`sheet(item:onDismiss:content:)`, read 2026-12-25). So the second waits here until the first has closed.
///
/// The engine asks `isOpen` before it gives a request up, and only windows that still exist count. A window that goes
/// away with its sheet up never says that the sheet closed.
@MainActor
final class CloudConsentTurn: ObservableObject {
    /// The sheet's item.
    @Published var shown: CloudTransmissionRecord?
    private var requested: CloudTransmissionRecord?
    /// The request whose sheet is open, until that sheet has closed.
    private var openSheet: UUID?

    private static let windows = NSHashTable<CloudConsentTurn>.weakObjects()

    /// Whether a window has the sheet for this request open.
    static func isOpen(_ id: UUID) -> Bool {
        windows.allObjects.contains { $0.openSheet == id }
    }

    /// The engine's request, or nil once it's settled.
    func request(_ record: CloudTransmissionRecord?) {
        requested = record
        if openSheet == nil {
            shown = record
        } else if openSheet != record?.id {
            shown = nil
        }
    }

    func opened(_ id: UUID) {
        openSheet = id
        Self.windows.add(self)
    }

    func closed() {
        openSheet = nil
        shown = requested
    }
}
