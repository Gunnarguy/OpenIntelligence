//
//  EventToasts.swift
//  OpenIntelligence
//
//  Lightweight ephemeral ribbon toasts for stage milestones.
//  Appears from the top with haptics, auto-dismisses, supports stacking.
//  Created by Cline on 10/29/25.
//

import Combine
import SwiftUI

// MARK: - Toast Item Model

struct ToastItem: Identifiable, Equatable {
    let id: UUID
    let title: String
    let icon: String
    let tint: Color
    let haptic: Bool
    let timestamp: Date
    
    init(id: UUID = UUID(), title: String, icon: String, tint: Color, haptic: Bool = true) {
        self.id = id
        self.title = title
        self.icon = icon
        self.tint = tint
        self.haptic = haptic
        self.timestamp = Date()
    }
    
    /// Factory methods for common stage toasts
    static func embedding() -> ToastItem {
        ToastItem(title: "Embedding query", icon: "brain.head.profile", tint: DSColors.accent)
    }
    
    static func searching(topK: Int) -> ToastItem {
        ToastItem(title: "Searching top \(topK)", icon: "magnifyingglass", tint: .green)
    }
    
    static func generating(modelName: String? = nil) -> ToastItem {
        let title = modelName.map { "Generating via \($0)" } ?? "Generating…"
        return ToastItem(title: title, icon: "sparkles", tint: DSColors.accent)
    }
    
    static func complete(tokenCount: Int? = nil) -> ToastItem {
        let title = tokenCount.map { "Done • \($0) tokens" } ?? "Complete"
        return ToastItem(title: title, icon: "checkmark.circle.fill", tint: .green, haptic: false)
    }
    
    static func error(_ message: String) -> ToastItem {
        ToastItem(title: message, icon: "exclamationmark.triangle.fill", tint: .red)
    }
}

// MARK: - Single Toast View

struct EventToastView: View {
    let toast: ToastItem
    
    @State private var isVisible: Bool = false
    
    var body: some View {
        // One line in the capsule it has always had. A notice too long for one line, a file's name with the reason it wasn't
        // added, was cut after its first words through 5.9, so it wraps, and a capsule that tall would cut its corners.
        ViewThatFits(in: .horizontal) {
            // Floats over the conversation, so Liquid Glass (5.8, 2026-11-16; was `.ultraThinMaterial` with a tinted edge
            // and a drawn shadow, which the glass brings itself).
            label(lines: 1).glassEffect(.regular, in: Capsule())
            label(lines: 5).glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .scaleEffect(isVisible ? 1.0 : 0.9)
        .opacity(isVisible ? 1.0 : 0.0)
        .onAppear {
            if toast.haptic {
                DSHaptics.light()
            }
            withAnimation(DSAnimations.snappySpring) {
                isVisible = true
            }
        }
    }

    private func label(lines: Int) -> some View {
        HStack(spacing: DSSpacing.xs) {
            // Animated icon
            Image(systemName: toast.icon)
                .scaledFont(size: 11, weight: .semibold)
                .foregroundStyle(toast.tint)
                .symbolEffect(.bounce, options: .nonRepeating, value: isVisible)
            
            Text(toast.title)
                .scaledFont(size: 11, weight: .medium)
                .foregroundStyle(DSColors.primaryText)
                .lineLimit(lines)
        }
        .padding(.horizontal, DSSpacing.sm)
        .padding(.vertical, DSSpacing.sm)
    }
}

// MARK: - Toast Stack Container

struct ToastStackView: View {
    let items: [ToastItem]
    let maxVisible: Int
    
    init(items: [ToastItem], maxVisible: Int = 3) {
        self.items = items
        self.maxVisible = maxVisible
    }
    
    /// Show only the most recent toasts
    private var visibleItems: [ToastItem] {
        Array(items.suffix(maxVisible))
    }
    
    var body: some View {
        VStack(spacing: DSSpacing.xs) {
            ForEach(visibleItems) { toast in
                EventToastView(toast: toast)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.9)),
                            removal: .opacity.combined(with: .scale(scale: 0.95))
                        )
                    )
            }
        }
        .padding(.horizontal, DSSpacing.md)
        .padding(.top, DSSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .center)
        .allowsHitTesting(false)
        .animation(DSAnimations.snappySpring, value: items.map(\.id))
    }
}

// MARK: - Toast Manager (Observable)

@MainActor
final class ToastManager: ObservableObject {
    @Published private(set) var toasts: [ToastItem] = []
    
    private var dismissTasks: [UUID: Task<Void, Never>] = [:]
    
    /// Show a toast with auto-dismiss after duration
    func show(_ toast: ToastItem, duration: TimeInterval = 2.5) {
        // Cancel any existing dismiss task for this ID
        dismissTasks[toast.id]?.cancel()
        
        // Add toast
        toasts.append(toast)
        
        // Schedule dismiss
        let taskId = toast.id
        dismissTasks[taskId] = Task {
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled {
                dismiss(id: taskId)
            }
        }
    }
    
    /// Dismiss a specific toast
    func dismiss(id: UUID) {
        dismissTasks[id]?.cancel()
        dismissTasks.removeValue(forKey: id)
        toasts.removeAll { $0.id == id }
    }
    
    /// Clear all toasts
    func clearAll() {
        for task in dismissTasks.values {
            task.cancel()
        }
        dismissTasks.removeAll()
        toasts.removeAll()
    }
}

// MARK: - View Modifier for Easy Toast Integration

struct ToastOverlayModifier: ViewModifier {
    @ObservedObject var manager: ToastManager
    
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            ToastStackView(items: manager.toasts)
        }
    }
}

extension View {
    func toastOverlay(_ manager: ToastManager) -> some View {
        modifier(ToastOverlayModifier(manager: manager))
    }
}

// MARK: - Preview

#Preview("Event Toasts") {
    struct PreviewWrapper: View {
        @StateObject private var manager = ToastManager()
        
        var body: some View {
            ZStack {
                DSColors.background.ignoresSafeArea()
                
                VStack(spacing: DSSpacing.lg) {
                    Spacer()
                    
                    Button("Show Embedding") {
                        manager.show(.embedding())
                    }
                    
                    Button("Show Searching") {
                        manager.show(.searching(topK: 3))
                    }
                    
                    Button("Show Generating") {
                        manager.show(.generating(modelName: "Apple Intelligence"))
                    }
                    
                    Button("Show Complete") {
                        manager.show(.complete(tokenCount: 256))
                    }
                    
                    Button("Show Error") {
                        manager.show(.error("Rate limit exceeded"))
                    }
                    
                    Spacer()
                }
                .padding()
            }
            .toastOverlay(manager)
        }
    }
    
    return PreviewWrapper()
}
