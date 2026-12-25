//
//  CloudConsentSheet.swift
//  OpenIntelligence
//

import SwiftUI

/// The consent sheet in one window, for the requests that are this window's to show (`CloudConsentTurn`).
private struct CloudConsentSheet: ViewModifier {
    let request: CloudTransmissionRecord?
    let window: ConsentWindow
    @ObservedObject var turn: CloudConsentTurn
    var cornerRadius = DSCorners.sheet
    let decide: @MainActor (UUID, CloudConsentDecision) async -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id, initial: true) {
                turn.window = window
                turn.request(request)
            }
            // The window that was to show it can close, or this one can come forward, while the request waits.
            .task(id: request?.id) {
                guard let request else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    turn.request(request)
                }
            }
            .sheet(item: $turn.shown, onDismiss: { turn.closed() }) { record in
                CloudConsentPromptView(record: record) { decision in
                    Task { await decide(record.id, decision) }
                }
                .interactiveDismissDisabled(true)
                // From here the request waits for the person. Until here it has a limit (`giveUpConsentUnlessShown`).
                .onAppear { turn.opened(record.id) }
                #if os(iOS)
                    .presentationDetents([.height(580), .large])
                    .presentationDragIndicator(.hidden)
                    .presentationCornerRadius(cornerRadius)
                    .presentationBackground(.ultraThinMaterial)
                #endif
            }
    }
}

/// The chat's own engine's requests.
private struct ChatConsentSheet: ViewModifier {
    let request: CloudTransmissionRecord?
    let engine: RAGService
    let window: ConsentWindow
    @StateObject private var turn = CloudConsentTurn()

    func body(content: Content) -> some View {
        content.modifier(
            CloudConsentSheet(request: request, window: window, turn: turn) { id, decision in
                await engine.resolveCloudConsent(id, decision: decision)
            })
    }
}

extension View {
    /// Shows the consent sheet for `request`, one at a time and in one window (`CloudConsentTurn`).
    func cloudConsentSheet(
        for request: CloudTransmissionRecord?, engine: RAGService, in window: ConsentWindow
    ) -> some View {
        modifier(ChatConsentSheet(request: request, engine: engine, window: window))
    }

    /// Shows an action's request the same way (`CloudConsentRelay`).
    func relayedConsentSheet(
        for request: CloudTransmissionRecord?, turn: CloudConsentTurn, in window: ConsentWindow
    ) -> some View {
        modifier(
            CloudConsentSheet(request: request, window: window, turn: turn, cornerRadius: 24) { id, decision in
                await CloudConsentRelay.shared.decide(id, decision)
            })
    }
}

#if os(macOS)
    extension ConsentWindow {
        /// - Parameter commands: the window's own, nil outside a main window.
        init(id: UUID, of commands: MacShellCommands?) {
            self.init(id: id)
            guard commands != nil else { return }
            // A closed window's commands can be gone.
            isOpen = { [weak commands] in commands?.isOpen ?? false }
            isOnScreen = { [weak commands] in commands?.isOnScreen ?? false }
            isInFront = { [weak commands] in commands?.takesRequests ?? false }
        }
    }
#elseif os(iOS)
    extension ConsentWindow {
        /// - Parameter requests: the window's own, nil outside a main window.
        init(id: UUID, of requests: WindowRequests?) {
            self.init(id: id)
            guard requests != nil else { return }
            // A closed window's requests can be gone.
            isOpen = { [weak requests] in requests?.isOpen ?? false }
            isOnScreen = { [weak requests] in requests?.isOnScreen ?? false }
            isInFront = { [weak requests] in requests?.isInFrontOnScreen ?? false }
        }
    }
#endif
