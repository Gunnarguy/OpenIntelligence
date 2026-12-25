//
//  ThreadSidebarView.swift
//  OpenIntelligence
//

import SwiftUI

@MainActor
struct ThreadSidebarView: View {
    @ObservedObject var ragService: RAGService
    @Binding var isPresented: Bool
    /// The conversation this window shows. The engine's `activeThreadId` is the one any window opened last.
    let openThreadId: UUID?
    /// Asked before a new conversation is made: false while an answer is being written into the open one.
    var mayLeaveConversation: () -> Bool
    var onThreadSelected: (UUID) -> Void
    
    @State private var threads: [EvidenceThread] = []
    @State private var errorMessage: String? = nil
    @State private var showQuotaAlert = false
    
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Evidence Threads")
                        .font(DSTypography.title)
                    Spacer()
                    Button {
                        guard mayLeaveConversation() else { return }
                        let containerId = ragService.containerService.activeContainerId
                        do {
                            try ragService.createNewThread(for: containerId)
                            onThreadSelected(ragService.activeThreadId ?? UUID())
                            loadThreads()
                        } catch let quotaError as EvidenceThreadQuotaError {
                            DSHaptics.error()
                            errorMessage = quotaError.localizedDescription
                            showQuotaAlert = true
                        } catch {
                            Log.error("[ThreadSidebarView] Failed to create thread: \(error.localizedDescription)", category: .initialization)
                        }
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .imageScale(.large)
                            .foregroundStyle(DSColors.accent)
                            .accessibilityLabel("New Conversation")
                    }
                }
                .padding(DSSpacing.lg)
                .background(DSColors.surface)
                
                List {
                    ForEach(threads) { thread in
                        Button {
                            onThreadSelected(thread.id)
                        } label: {
                            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                                Text(thread.title)
                                    .font(.headline)
                                    .foregroundStyle(DSColors.primaryText)
                                    .lineLimit(1)
                                Text(thread.updatedAt, style: .date)
                                    .font(DSTypography.caption)
                                    .foregroundStyle(DSColors.secondaryText)
                            }
                            .padding(.vertical, DSSpacing.xs)
                        }
                        .accessibilityAddTraits(openThreadId == thread.id ? .isSelected : [])
                        .listRowBackground(openThreadId == thread.id ? DSColors.accent.opacity(0.1) : Color.clear)
                        .listRowSeparator(.hidden)
                        .tour(.threadSwipe, in: Tour.threads, when: thread.id == threads.first?.id)
                    }
                    .onDelete { indexSet in
                        Tour.used(.threadSwipe)
                        let containerId = ragService.containerService.activeContainerId
                        for index in indexSet {
                            let thread = threads[index]
                            // Its unanswered question goes with it, not kept to be asked again.
                            if let pending = PendingAnswerStore.current?.messageId,
                                thread.messages.contains(where: { $0.id == pending })
                            {
                                PendingAnswerStore.clear()
                            }
                            try? ragService.threadStore.deleteThread(id: thread.id, containerId: containerId)
                            // Either window's: a deleted one must leave this screen and the engine, which saves by it.
                            if openThreadId == thread.id || ragService.activeThreadId == thread.id {
                                try? ragService.createNewThread(for: containerId)
                                if let openThreadId, openThreadId != thread.id,
                                    (try? ragService.threadStore.getThread(id: openThreadId, containerId: containerId)) != nil
                                {
                                    // Another window's was deleted, and this one's stays open.
                                    _ = ragService.loadThread(openThreadId, for: containerId)
                                } else {
                                    // This window's, or this window shows a New Chat with nothing asked in it, which has
                                    // no file to load: it takes the new one, or the next launch opens that one, empty.
                                    onThreadSelected(ragService.activeThreadId ?? UUID())
                                }
                            }
                        }
                        // The "Your Library" widget drops a deleted conversation's last answer (5.7), and keeps one from
                        // a conversation that is still here (2026-12-24).
                        WidgetSnapshot.forgetAnswer(unlessConversationExists: { threadId, libraryId in
                            (try? ragService.threadStore.getThread(id: threadId, containerId: libraryId)) != nil
                        })
                        loadThreads()
                    }
                }
                .listStyle(.plain)
                .background(DSColors.surface)
                // An empty list said nothing at all (5.8 premium pass).
                .overlay(alignment: .top) {
                    if threads.isEmpty {
                        Text("This library's conversations are listed here. Start one with the button above.")
                            .font(DSTypography.caption)
                            .foregroundStyle(DSColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(DSSpacing.lg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(width: 300)
            .background(DSColors.surface.ignoresSafeArea())
            .shadow(color: Color.black.opacity(0.15), radius: 10, x: 5, y: 0)
            
            // Tap outside to dismiss
            Color.black.opacity(0.001)
                .onTapGesture {
                    withAnimation(DSAnimations.snappySpring) {
                        isPresented = false
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // VoiceOver stays in the panel while it is open, and its escape gesture closes it, as a tap beside it does.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) {
            withAnimation(DSAnimations.snappySpring) { isPresented = false }
        }
        .onAppear {
            loadThreads()
        }
        .onChange(of: ragService.containerService.activeContainerId) { _, _ in
            loadThreads()
        }
        .alert("Conversation Limit Reached", isPresented: $showQuotaAlert, presenting: errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { detail in
            Text(detail)
        }
    }
    
    private func loadThreads() {
        let containerId = ragService.containerService.activeContainerId
        threads = ragService.listThreads(for: containerId)
    }
}
