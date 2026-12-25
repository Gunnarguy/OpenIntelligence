//
//  MessageBubbleV2.swift
//  OpenIntelligence
//
//  Modern message bubble with refined typography, actions, and metrics
//

import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

struct MessageBubbleV2: View {
    @Binding var message: ChatMessage
    let showMetadata: Bool
    let onRegenerate: (() -> Void)?

    /// Called when user wants deeper analysis (re-query with agentic mode)
    let onGoDeeper: (() -> Void)?

    // iOS 26+: Apple Intelligence feedback callbacks
    let onThumbsUp: (() -> Void)?
    let onThumbsDown: (() -> Void)?

    /// Called when user taps Translate on a response
    let onTranslate: ((String) -> Void)?
    /// Called when user taps Illustrate on a response
    let onIllustrate: ((String) -> Void)?
    /// Called after the message itself changed (hidden, shown again or reported), so the conversation is saved with it.
    let onMessageChanged: (() -> Void)?

    @State private var showActions = false
    @State private var showDetails = false
    @State private var showFullMetrics = false
    @State private var showReportSheet = false
    @State private var confirmsTraceExport = false
    @State private var sharePayload: SharePayload? = nil
    @State private var showReasoningTrace = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// The library's documents, for the response details' sources (5.7).
    @Environment(\.libraryDocumentLookup) private var libraryDocumentLookup
    #if os(macOS)
        /// The window's inspector requests (5.8 Mac redesign).
        @Environment(\.macShellCommands) private var macShellCommands
    #endif
    @Environment(\.showsTechnicalDetails) private var showsTechnicalDetails

    /// Supplies the library's index state for the shared trace. Optional on purpose.
    ///
    /// This was an `@EnvironmentObject` for RAGService and it crashed the app on 2026-08-19.
    /// `ChatScreen` takes its `ragService` through `init` as an `@ObservedObject`, so the object is
    /// not in this view tree's environment and never has been. `@EnvironmentObject` traps when the
    /// object is absent rather than returning nil, which turns a missing section into a crash.
    /// Passed explicitly and defaulted to nil so a host that does not supply it simply produces a
    /// trace without a LIBRARY STATE section.
    var libraryStateProvider: ((UUID) async -> String)?

    /// Responsive spacer: compact (iPhone) gets more content width, regular (iPad/Mac) keeps roomy margins
    private var bubbleSpacerMinLength: CGFloat {
        horizontalSizeClass == .compact ? 24 : 60
    }

    init(
        message: Binding<ChatMessage>,
        showMetadata: Bool = true,
        onRegenerate: (() -> Void)? = nil,
        onGoDeeper: (() -> Void)? = nil,
        onThumbsUp: (() -> Void)? = nil,
        onThumbsDown: (() -> Void)? = nil,
        onTranslate: ((String) -> Void)? = nil,
        onIllustrate: ((String) -> Void)? = nil,
        onMessageChanged: (() -> Void)? = nil,
        libraryStateProvider: ((UUID) async -> String)? = nil,
        isLatestAnswer: Bool = false
    ) {
        self.isLatestAnswer = isLatestAnswer
        _message = message
        self.showMetadata = showMetadata
        self.onRegenerate = onRegenerate
        self.onGoDeeper = onGoDeeper
        self.onThumbsUp = onThumbsUp
        self.onThumbsDown = onThumbsDown
        self.onTranslate = onTranslate
        self.onIllustrate = onIllustrate
        self.onMessageChanged = onMessageChanged
        self.libraryStateProvider = libraryStateProvider
    }

    /// The newest answer carries the tour's answer tips, so its arrows show on one bubble only (5.8).
    let isLatestAnswer: Bool

    private var isUser: Bool { message.role == .user }

    private var responseRouteBadge: ResponseRouteBadgeDescriptor? {
        guard !isUser, let metadata = message.metadata else { return nil }
        return ResponseRouteBadgeDescriptor(metadata: metadata)
    }

    private var displayedReasoningTrace: [String] {
        if let trace = message.metadata?.reasoningTrace, !trace.isEmpty {
            return trace
        }

        if let thinkingEvents = message.thinkingEvents, !thinkingEvents.isEmpty {
            return thinkingEvents.compactReasoningTrace()
        }

        return []
    }

    var body: some View {
        VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            // Main bubble with tap-to-reveal actions
            HStack(alignment: .bottom, spacing: 0) {
                if isUser { Spacer(minLength: bubbleSpacerMinLength) }

                VStack(alignment: .leading, spacing: 0) {
                    if !isUser, message.isHidden {
                        hiddenMessageView
                    } else if let structuredAnswer = message.structuredAnswer, !isUser {
                        GroundedAnswerView(
                            answer: structuredAnswer,
                            retrievedChunks: message.retrievedChunks ?? [],
                            modeName: message.metadata?.qualityModeName,
                            answeredAt: message.timestamp
                        )
                        .environment(\.tourIsLatestAnswer, isLatestAnswer)
                    } else {
                        // Message content
                        // 14 points at the default text size, scaled with Dynamic Type on iPhone and iPad (5.7).
                        let text = MarkdownText(
                            message.content,
                            scaledSize: 14,
                            foregroundColor: isUser ? .white : DSColors.primaryText
                        )
                        // An answer's bold label bullets draw as its `###` headings; a question stays as typed (5.8).
                        .labelBulletsAsHeadings(!isUser)
                        // An address in a question is a link, drawn in the tint: the bubble's own colour (2026-12-24).
                        if isUser { text.tint(.white) } else { text }

                        // Visual Evidence (if any)
                        if let visualEvidence = message.visualEvidence {
                            VisualEvidenceCard(
                                metadata: visualEvidence.metadata,
                                ocrText: visualEvidence.ocrText
                            )
                            .padding(.vertical, 8)
                        }
                    }

                    // Under every answer: a structured one, which Standard, Deep Think and Maximum all write, never showed
                    // it, though the Technical Details switch says it does (2026-12-24).
                    if !message.isHidden { reasoningSection }
                }
                .asksBeforeHiddenLinks(in: message.content)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(bubbleBackground)
                .clipShape(BubbleShape(isUser: isUser))
                .shadow(color: .black.opacity(0.04), radius: 2, x: 0, y: 1)
                .onTapGesture {
                    Tour.used(.answerBubble)
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        showActions.toggle()
                        DSHaptics.soft()
                    }
                }
                .tour(.answerBubble, in: Tour.chat, when: isLatestAnswer && !isUser) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { showActions = true }
                }
                // The tap that opens the bar isn't announced, so VoiceOver and Voice Control get it, and the bar's main
                // buttons, as named actions (2026-12-24).
                .accessibilityActions { bubbleAccessibilityActions }
                #if os(macOS)
                    // A Mac app's object answers a right-click (5.8 Mac redesign); the bar under the bubble stays.
                    .contextMenu { macBubbleMenu }
                #endif

                if !isUser { Spacer(minLength: bubbleSpacerMinLength) }
            }

            // The tour's card under the newest answer when nothing found supports one (2026-11-13): it says why, and
            // its button asks again in Deep Think, as Go Deeper under the answer does.
            if !isUser, isLatestAnswer, message.structuredAnswer?.refuse == true,
                message.metadata?.canGoDeeper == true, let onGoDeeper
            {
                TourCard(step: .notFound, group: Tour.chat, perform: onGoDeeper)
                    .frame(maxWidth: 420, alignment: .leading)
            }

            // Action bar (appears on tap)
            if showActions {
                MessageActionsBar(
                    message: message,
                    onCopy: {
                        // Already handled in bar
                    },
                    onRegenerate: isUser ? nil : onRegenerate,
                    onShowDetails: message.metadata != nil ? { openDetails() } : nil,
                    onShare: { shareMessage() },
                    onToggleHidden: (!isUser ? { toggleHidden() } : nil),
                    onReport: (!isUser ? { showReportSheet = true } : nil),
                    onExportTrace: (!isUser ? { askToExportTrace() } : nil),
                    onGoDeeper: isUser ? nil : onGoDeeper,
                    onTranslate: (!isUser && onTranslate != nil) ? { onTranslate?(message.content) } : nil,
                    onIllustrate: (!isUser && onIllustrate != nil) ? { onIllustrate?(message.content) } : nil,
                    onShareImage: isUser ? nil : { shareMessageAsImage() },
                    onThumbsUp: onThumbsUp,
                    onThumbsDown: onThumbsDown,
                    showsTour: isLatestAnswer && !isUser
                )
                // User bubbles only show Copy + Share — shrink bar to fit content
                // and let the parent VStack's .trailing alignment push it right.
                // Without this, the ScrollView inside MessageActionsBar stretches
                // full-width, pinning the buttons to the left edge.
                .fixedSize(horizontal: isUser, vertical: false)
                .transition(.scale.combined(with: .opacity))
            }

            // Timestamp and mode indicator - detailed metrics shown in header area
            if showMetadata, !showActions {
                HStack(spacing: 6) {
                    if let descriptor = responseRouteBadge {
                        Button {
                            Tour.used(.routeBadge)
                            openDetails()
                        } label: {
                            // 44 points tall to tap, Apple's minimum, with the chip drawn as before (5.7).
                            ResponseRouteBadge(descriptor: descriptor)
                                .frame(minHeight: DSSpacing.tapTarget)
                                .contentShape(Rectangle())
                        }
                        .tour(.routeBadge, in: Tour.chat, when: isLatestAnswer)
                        .buttonStyle(.plain)
                    }

                    Text(relativeTime(message.timestamp))
                        .scaledFont(size: 10)
                        .foregroundStyle(DSColors.secondaryText)

                    // Mode indicator for assistant messages: the mode chips and the tool count go with the
                    // technical view (5.7); the route badge and Fact Check's verdict stay, since they say where the
                    // answer was written and whether it holds up.
                    if !isUser, let meta = message.metadata {
                        if !showsTechnicalDetails {
                            EmptyView()
                        } else if meta.usedAgenticMode {
                            let isMaximum = meta.qualityModeName == "Maximum"
                            HStack(spacing: 2) {
                                Image(systemName: isMaximum ? "flame.fill" : "brain")
                                    .scaledFont(size: 8, weight: .medium)
                                Text(isMaximum ? "Max" : "Deep")
                                    .scaledFont(size: 9, weight: .medium)
                            }
                            .foregroundStyle(isMaximum ? DSColors.readable(.orange) : DSColors.readable(.purple))
                        } else if meta.canGoDeeper {
                            HStack(spacing: 2) {
                                Image(systemName: "bolt")
                                    .scaledFont(size: 8, weight: .medium)
                                Text("Standard")
                                    .scaledFont(size: 9, weight: .medium)
                            }
                            .foregroundStyle(DSColors.readable(.blue))
                        }

                        // Verification gate inline badge
                        if let decision = ConversationContextRules.shownGatingDecision(meta.gatingDecision) {
                            VerificationBadge(gatingDecision: decision, claims: message.structuredAnswer?.claims ?? [])
                                .tour(.verdictBadge, in: Tour.chat, when: isLatestAnswer)
                        }

                        // Tool call count badge
                        if showsTechnicalDetails, let toolCalls = meta.toolCallsMade, toolCalls > 0 {
                            MicroToolCallBadge(count: toolCalls)
                        }
                    }
                }
.padding(.horizontal, isUser ? 0 : 4)
            }

            // Detailed metrics accessible via tap on message
            // (Model, speed, sources, quality all shown in header area)

            // Expandable metrics panel (assistant only), with the technical view (5.7)
            if !isUser && showFullMetrics && showsTechnicalDetails, let meta = message.metadata {
                MessageMetadataPanel(
                    metadata: meta,
                    chunks: message.retrievedChunks
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .sheet(isPresented: $showDetails) {
            if let meta = message.metadata {
                ChatResponseDetailsView(
                    metadata: meta,
                    retrievedChunks: message.retrievedChunks ?? [],
                    structuredAnswer: message.structuredAnswer
                )
                // The library's documents, so a source can open its page (5.7).
                .environment(\.libraryDocumentLookup, libraryDocumentLookup)
            }
        }
        .sheet(isPresented: $showReportSheet) {
            ReportMessageSheet(
                message: message,
                onSubmit: { reason, notes, shouldHide, includeDebugContext in
                    submitReport(reason: reason, notes: notes, shouldHide: shouldHide, includeDebugContext: includeDebugContext)
                }
            )
        }
        .confirmationDialog(
            "Share this answer's trace?", isPresented: $confirmsTraceExport, titleVisibility: .visible
        ) {
            Button("Share Trace") { exportPipelineTrace() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(PipelineTraceExporter.contentsNote)
        }
        .shareSheet(item: $sharePayload, items: \.items, preview: \.preview)
    }

    // Reasoning trace (expandable "show your work" section), with the technical view (5.7)
    @ViewBuilder
    private var reasoningSection: some View {
        if showsTechnicalDetails, !displayedReasoningTrace.isEmpty {
            Divider()
                .padding(.vertical, 8)

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    showReasoningTrace.toggle()
                    if showReasoningTrace {
                        DSHaptics.expand()
                    } else {
                        DSHaptics.collapse()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showReasoningTrace ? "chevron.down" : "chevron.right")
                        .scaledFont(size: 10, weight: .medium)

                    let modeIcon: String = {
                        let mode = message.metadata?.qualityModeName?.lowercased() ?? ""
                        if mode.contains("max") { return "flame.fill" }
                        if mode.contains("deep") { return "brain.head.profile" }
                        return "sparkles"
                    }()

                    Image(systemName: modeIcon)
                        .scaledFont(size: 10)

                    Text("Reasoning Process")
                        .scaledFont(size: 13, weight: .medium)
                    Text("(\(displayedReasoningTrace.count) steps)")
                        .scaledFont(size: 11)
                        .foregroundStyle(DSColors.secondaryText)
                    Spacer()
                }
                .foregroundStyle(DSColors.readable(DSColors.accent))
            }
            .buttonStyle(.plain)

            if showReasoningTrace {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(displayedReasoningTrace.enumerated()), id: \.offset) { idx, step in
                        ReasoningStepView(
                            step: step,
                            index: idx,
                            modeName: message.metadata?.qualityModeName
                        )
                    }
                }
                .padding(.top, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// The answer's details: in the window's inspector on a Mac, in a sheet elsewhere (5.8).
    private func openDetails() {
        #if os(macOS)
            if let meta = message.metadata {
                macShellCommands?.answerDetails = MacAnswerDetails(
                    metadata: meta,
                    retrievedChunks: message.retrievedChunks ?? [],
                    structuredAnswer: message.structuredAnswer,
                    lookup: libraryDocumentLookup)
            }
        #else
            showDetails = true
        #endif
    }

    @ViewBuilder
    private var bubbleAccessibilityActions: some View {
        Button(showActions ? "Hide Actions" : "Show Actions") {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { showActions.toggle() }
        }
        Button("Copy") { SystemClipboard.copy(AnswerShareFormatter.copyText(for: message)) }
        if !isUser {
            if message.metadata != nil {
                Button("Details") { openDetails() }
            }
            if let onRegenerate {
                Button("Retry") { onRegenerate() }
            }
            if let onGoDeeper {
                Button("Go Deeper") { onGoDeeper() }
            }
        }
    }

    #if os(macOS)
        /// The bar's actions, for a right-click on the bubble.
        @ViewBuilder
        private var macBubbleMenu: some View {
            Button("Copy") { SystemClipboard.copy(AnswerShareFormatter.copyText(for: message)) }
            Button("Share\u{2026}") { shareMessage() }
            if !isUser {
                if message.metadata != nil {
                    Button("Show Details") { openDetails() }
                }
                if let onRegenerate {
                    Button("Ask Again") { onRegenerate() }
                }
                if let onGoDeeper {
                    Button("Go Deeper") { onGoDeeper() }
                }
                Divider()
                Button("Export Trace with Passages\u{2026}") { exportPipelineTrace() }
                Button("Report\u{2026}") { showReportSheet = true }
            }
        }
    #endif

    @ViewBuilder
    private var hiddenMessageView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "eye.slash")
                    .scaledFont(size: 12, weight: .semibold)
                Text("Message hidden")
                    .scaledFont(size: 13, weight: .semibold)
            }
            Text("Tap to view actions")
                .scaledFont(size: 12)
                .foregroundStyle(DSColors.secondaryText)
        }
        .foregroundStyle(DSColors.primaryText)
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        if isUser {
            LinearGradient(
                colors: [DSColors.accent, DSColors.accent.opacity(0.85)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            DSColors.surface
        }
    }

    private func relativeTime(_ date: Date) -> String {
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return "just now" }
        if interval < 3600 { return "\(Int(interval / 60))m ago" }
        if interval < 86400 { return "\(Int(interval / 3600))h ago" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func shareMessage() {
        let text = AnswerShareFormatter.shareText(for: message)
        recordShare(format: "text", appLink: text.contains(OpenIntelligenceLinks.sharedAppStoreURL.absoluteString))
        sharePayload = SharePayload(
            items: [text],
            preview: message.role == .assistant ? .answer : nil)
    }

    /// What Share was given (5.8 journal): the format, how many sources it lists and whether the app's link is in it.
    private func recordShare(format: String, appLink: @autoclosure () -> Bool) {
        guard VerificationJournal.isEnabled, message.role == .assistant else { return }
        let sources = AnswerShareFormatter.sources(
            answer: message.content, evidence: message.structuredAnswer?.evidence ?? [],
            retrievedChunks: message.retrievedChunks ?? [])
        VerificationJournal.record(
            "answer.share", ["format": format, "sources": "\(sources.count)", "appLink": "\(appLink())"])
    }

    /// The answer as a picture with its sources (`AnswerCardRenderer`). Falls back to the text.
    private func shareMessageAsImage() {
        if let card = AnswerCardRenderer.renderFile(for: message) {
            // The card carries the App Store link as its QR code, when the code could be made.
            recordShare(
                format: "image", appLink: AnswerCardRenderer.qrCode(for: OpenIntelligenceLinks.sharedAppStoreURL) != nil)
            sharePayload = SharePayload(items: [card])
        } else {
            shareMessage()
        }
    }

    /// Says what the trace holds before it is shared: "Trace" alone never said it carries the documents' own text
    /// (2026-12-24). A Mac's menu item, "Export Trace with Passages…", says it itself.
    private func askToExportTrace() {
        confirmsTraceExport = true
    }

    private func exportPipelineTrace() {
        // Read the library state at share time rather than capturing it with the message. The
        // interesting state belongs to the vector store, not to the answer, and a store that was
        // healthy when the question was asked and empty afterwards is exactly the case worth
        // seeing. Async because the chunk count is a real read of the store.
        Task { @MainActor in
            var libraryState: String? = nil
            if let containerId = message.containerId, let libraryStateProvider {
                libraryState = await libraryStateProvider(containerId)
            }

            if let fileURL = PipelineTraceExporter.exportToFile(
                message: message,
                pipelineTrace: message.pipelineTrace ?? [],
                libraryState: libraryState
            ) {
                sharePayload = SharePayload(items: [fileURL])
            } else {
                // The file couldn't be written: share the text itself.
                let traceText = PipelineTraceExporter.buildTrace(
                    message: message,
                    pipelineTrace: message.pipelineTrace ?? [],
                    libraryState: libraryState
                )
                sharePayload = SharePayload(items: [traceText])
            }
        }
    }

    private func toggleHidden() {
        message.isHidden.toggle()
        // A hidden answer leaves the "Your Library" widget too (5.7, `WidgetSnapshot`).
        if message.isHidden { WidgetSnapshot.forgetAnswer(messageId: message.id) }
        onMessageChanged?()
        DSHaptics.selection()
        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
            showActions = false
        }
    }

    private func submitReport(
        reason: ReportReason,
        notes: String,
        shouldHide: Bool,
        includeDebugContext: Bool
    ) {
        // Persist minimal local state.
        message.userReportedAt = Date()
        message.userReportReason = reason.rawValue
        message.userReportNotes = notes.isEmpty ? nil : notes
        if shouldHide {
            message.isHidden = true
            WidgetSnapshot.forgetAnswer(messageId: message.id)
        }
        onMessageChanged?()

        // Emit local telemetry (no network transmission).
        TelemetryCenter.emit(
            .system,
            severity: .warning,
            title: "User reported assistant message",
            metadata: [
                "messageId": message.id.uuidString,
                "reason": reason.rawValue,
                "hasNotes": notes.isEmpty ? "false" : "true",
            ]
        )

        // Prepare a shareable payload so the user can send it to support.
        let reportText = ReportMessageSheet.buildReportText(
            message: message,
            reason: reason,
            notes: notes,
            includeDebugContext: includeDebugContext
        )

        SystemClipboard.copy(reportText)

        DSHaptics.success()
        sharePayload = SharePayload(items: [reportText])

        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
            showActions = false
        }
    }

    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
        var preview: ShareSheetPreview? = nil
    }
}

enum ResponseRouteBadgeKind: Equatable {
    case onDevice
    case privateCloudCompute
    case onDeviceFallback
}

struct ResponseRouteBadgeDescriptor: Equatable {
    let kind: ResponseRouteBadgeKind

    init?(metadata: ResponseMetadata) {
        if let receipt = metadata.executionReceipt {
            if receipt.completedTarget == .onDevice,
               (receipt.intendedTarget == .privateCloudCompute
                || receipt.attempts.contains(where: { $0.target == .privateCloudCompute })) {
                kind = .onDeviceFallback
                return
            }

            switch receipt.completedTarget {
            case .privateCloudCompute:
                kind = .privateCloudCompute
            case .onDevice, .deterministic:
                kind = .onDevice
            case .abstain:
                return nil
            }
            return
        }

        if let route = metadata.executionRoute {
            let path = route.path.lowercased()
            let reason = route.reason.lowercased()
            if path.contains("on-device"), reason.contains("intended"), reason.contains("privatecloudcompute") {
                kind = .onDeviceFallback
            } else if path.contains("private cloud") || path.contains("pcc") {
                kind = .privateCloudCompute
            } else if path.contains("on-device") || path.contains("local") {
                kind = .onDevice
            } else {
                return nil
            }
            return
        }

        let modelName = metadata.modelUsed.lowercased()
        if modelName.contains("private cloud") || modelName.contains("pcc") {
            kind = .privateCloudCompute
        } else if modelName.contains("on-device")
                    || modelName.contains("apple intelligence")
                    || modelName.contains("foundation model") {
            kind = .onDevice
        } else {
            return nil
        }
    }

    var title: String {
        switch kind {
        case .onDevice: return "On-device"
        case .privateCloudCompute: return "PCC"
        case .onDeviceFallback: return "On-device fallback"
        }
    }

    /// The route in full, for the plain chat and for VoiceOver (5.7): "PCC" is the technical view's shorthand.
    var spokenTitle: String {
        kind == .privateCloudCompute ? "Private Cloud Compute" : title
    }

    var systemImage: String {
        switch kind {
        case .onDevice: return "iphone.gen3"
        case .privateCloudCompute: return "cloud.fill"
        case .onDeviceFallback: return "arrow.uturn.backward.circle.fill"
        }
    }
}

private struct ResponseRouteBadge: View {
    let descriptor: ResponseRouteBadgeDescriptor
    @Environment(\.showsTechnicalDetails) private var showsTechnicalDetails

    private var color: Color {
        switch descriptor.kind {
        case .onDevice: return .green
        case .privateCloudCompute: return .blue
        case .onDeviceFallback: return .orange
        }
    }

    var body: some View {
        // The words in the label color and the route's color in the icon and the tint, as on the other tinted
        // chips (5.7).
        Label {
            Text(showsTechnicalDetails ? descriptor.title : descriptor.spokenTitle)
        } icon: {
            Image(systemName: descriptor.systemImage)
                .foregroundStyle(DSColors.readable(color))
        }
            .scaledFont(size: 9, weight: .semibold)
            .foregroundStyle(DSColors.primaryText)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.13), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.25), lineWidth: 0.5))
            .accessibilityLabel("Answer generated by \(descriptor.spokenTitle)")
            .accessibilityHint("Opens routing details")
    }
}

// MARK: - Bubble Shape

// Custom bubble shape with tail
private struct BubbleShape: Shape {
    let isUser: Bool

    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 18
        let tailSize: CGFloat = 6

        var path = Path()

        if isUser {
            path.addRoundedRect(
                in: CGRect(x: 0, y: 0, width: rect.width - tailSize / 2, height: rect.height),
                cornerSize: CGSize(width: radius, height: radius),
                style: .continuous
            )
        } else {
            path.addRoundedRect(
                in: CGRect(x: tailSize / 2, y: 0, width: rect.width - tailSize / 2, height: rect.height),
                cornerSize: CGSize(width: radius, height: radius),
                style: .continuous
            )
        }

        return path
    }
}

// MARK: - Reasoning Step View

/// Displays a single step from the AI's reasoning process
private struct ReasoningStepView: View {
    let step: String
    let index: Int
    let modeName: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                // The step's color in its dot; its name in the label color, because green words measured under 4.5
                // to 1 even in Apple's high-contrast green (5.7).
                Circle()
                    .fill(DSColors.readable(stepColor))
                    .frame(width: 8, height: 8)
                
                Rectangle()
                    .fill(stepColor.opacity(0.1))
                    .frame(width: 2)
            }
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 4) {
                let parts = step.components(separatedBy: ": ")
                let label = parts.first ?? "Step \(index + 1)"
                let content = parts.count > 1 ? parts.dropFirst().joined(separator: ": ") : step

                Text(label)
                    .scaledFont(size: 11, weight: .bold)
                    .foregroundStyle(DSColors.primaryText)
                    .textCase(.uppercase)

                Text(content)
                    .scaledFont(size: 13)
                    .foregroundStyle(DSColors.primaryText.opacity(0.8))
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 8)
        }
    }

    private var stepColor: Color {
        if let mode = modeName?.lowercased() {
            if mode.contains("max") { return .orange }
            if mode.contains("deep") { return .purple }
        }
        
        switch index {
        case 0: return .blue      // Analyzing
        case 1: return .purple    // Patterns
        default: return .green    // Synthesis/Other
        }
    }
}

// MARK: - Verification Gate Badge

/// Compact inline badge showing verification gate status parsed from gatingDecision string
private struct VerificationBadge: View {
    let gatingDecision: String
    /// Fact Check's claims, so the badge cannot say Verified over "0 of 2 Verified" (5.7).
    var claims: [StructuredAnswer.Claim] = []

    private var status: VerificationStatus {
        VerificationStatus.from(gatingDecision: gatingDecision, claims: claims)
    }

    var body: some View {
        // The words in the label color and the status color in the icon and the tint, as on the other tinted
        // chips (5.7).
        HStack(spacing: 3) {
            Image(systemName: status.icon)
                .scaledFont(size: 8, weight: .bold)
                .foregroundStyle(DSColors.readable(status.color))
            Text(status.label)
                .scaledFont(size: 10, weight: .medium)
        }
        .foregroundStyle(DSColors.primaryText)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(status.color.opacity(0.12))
        )
        .contentShape(Capsule())
    }

    enum VerificationStatus {
        case verified
        case partiallyVerified
        case lowConfidence
        case unverified
        case noSources
        case notChecked

        var icon: String {
            switch self {
            case .verified: return "checkmark.shield.fill"
            case .partiallyVerified: return "shield.lefthalf.filled"
            case .lowConfidence: return "exclamationmark.triangle.fill"
            case .unverified: return "xmark.shield.fill"
            case .noSources: return "questionmark.circle"
            case .notChecked: return "shield.slash"
            }
        }

        var label: String {
            switch self {
            case .verified: return "Verified"
            case .partiallyVerified: return "Partially Verified"
            case .lowConfidence: return "Low Confidence"
            case .unverified: return "Unverified"
            case .noSources: return "No Sources"
            case .notChecked: return "Not Checked"
            }
        }

        var color: Color {
            switch self {
            case .verified: return .green
            case .partiallyVerified: return .yellow
            case .lowConfidence: return .orange
            case .unverified: return .red
            case .noSources: return .secondary
            case .notChecked: return .secondary
            }
        }

        /// Verified only when the gating string says a check ran and passed. Before 5.6 anything
        /// outside a short list of failure words read Verified, including `unverified:<gates>` and
        /// `verification_skipped`.
        static func from(gatingDecision: String, claims: [StructuredAnswer.Claim] = []) -> VerificationStatus {
            switch VerificationOutcome.from(gatingDecision: gatingDecision, claims: claims) {
            case .supported: return .verified
            case .notSupported: return .unverified
            case .lowConfidence: return .lowConfidence
            case .partial: return .partiallyVerified
            case .noSources: return .noSources
            case .notChecked: return .notChecked
            }
        }
    }
}

#Preview {
    VStack(spacing: 16) {
        MessageBubbleV2(message: .constant(ChatMessage(role: .user, content: "What's in my documents about machine learning?")))
        MessageBubbleV2(message: .constant(ChatMessage(role: .assistant, content: "Based on your documents, I found several references to machine learning concepts including neural networks, gradient descent, and backpropagation.")))
    }
    .padding()
    .background(DSColors.background)
}
