//
//  CloudConsentSheet.swift
//  OpenIntelligence
//

import SwiftUI

private struct CloudConsentSheet: ViewModifier {
    let request: CloudTransmissionRecord?
    let engine: RAGService
    @StateObject private var turn = CloudConsentTurn()

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id, initial: true) { turn.request(request) }
            .sheet(item: $turn.shown, onDismiss: { turn.closed() }) { record in
                CloudConsentPromptView(record: record) { decision in
                    Task { await engine.resolveCloudConsent(record.id, decision: decision) }
                }
                .interactiveDismissDisabled(true)
                // From here the request waits for the person. Until here it has a limit (`giveUpConsentUnlessShown`).
                .onAppear { turn.opened(record.id) }
                #if os(iOS)
                    .presentationDetents([.height(580), .large])
                    .presentationDragIndicator(.hidden)
                    .presentationCornerRadius(DSCorners.sheet)
                    .presentationBackground(.ultraThinMaterial)
                #endif
            }
    }
}

extension View {
    /// Shows the consent sheet for `request`, one at a time (`CloudConsentTurn`).
    func cloudConsentSheet(for request: CloudTransmissionRecord?, engine: RAGService) -> some View {
        modifier(CloudConsentSheet(request: request, engine: engine))
    }
}
