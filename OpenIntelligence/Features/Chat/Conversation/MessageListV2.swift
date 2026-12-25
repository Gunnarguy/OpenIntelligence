//
//  MessageListV2.swift
//  OpenIntelligence
//
//  Redesigned message list with modern styling and smooth animations
//

import SwiftUI

struct MessageListV2: View {
    @Binding var messages: [ChatMessage]
    @Binding var thinkingEvents: [ThinkingEvent]
    let streamingText: String
    let isStreaming: Bool
    /// The streamed text is complete and the answer is still being checked. See
    /// `ChatScreen.isCheckingFinishedAnswer`.
    let isCheckingAnswer: Bool
    let qualityMode: RAGQualityMode
    let generationStart: Date?
    var onRegenerate: ((ChatMessage) -> Void)?

    /// Called when user taps "Go Deeper" to re-query with agentic mode
    var onGoDeeper: ((ChatMessage) -> Void)?

    // iOS 26+: Apple Intelligence feedback callbacks
    var onThumbsUp: (() -> Void)?
    var onThumbsDown: (() -> Void)?

    /// Called when user taps Translate on a message
    var onTranslate: ((String) -> Void)?
    /// Called when user taps Illustrate on a message
    var onIllustrate: ((String) -> Void)?
    /// Called after a message was hidden, shown again or reported, so the conversation is saved.
    var onMessageChanged: (() -> Void)?
    /// Supplies the library index state for a shared pipeline trace. Defaulted to nil so a host
    /// that does not pass it yields a trace without a LIBRARY STATE section rather than crashing.
    var libraryStateProvider: ((UUID) async -> String)?

    @State private var scrollProxy: ScrollViewProxy?
    @Environment(\.showsTechnicalDetails) private var showsTechnicalDetails

    private var streamingBubbleIdentity: String {
        let phase = streamingText.isEmpty ? "typing" : "text"
        // The step console is made again at each step, as before. The plain bubble keeps one identity while it waits,
        // so its words change in place, its spinner keeps turning and VoiceOver keeps its focus (5.7, review).
        if streamingText.isEmpty, showsTechnicalDetails {
            let latestEventID = thinkingEvents.last?.id.uuidString ?? "empty"
            return "streaming-\(phase)-\(latestEventID)"
        }
        return "streaming-\(phase)"
    }

    init(
        messages: Binding<[ChatMessage]>,
        thinkingEvents: Binding<[ThinkingEvent]>,
        streamingText: String,
        isStreaming: Bool,
        isCheckingAnswer: Bool = false,
        qualityMode: RAGQualityMode,
        generationStart: Date? = nil,
        onRegenerate: ((ChatMessage) -> Void)? = nil,
        onGoDeeper: ((ChatMessage) -> Void)? = nil,
        onThumbsUp: (() -> Void)? = nil,
        onThumbsDown: (() -> Void)? = nil,
        onTranslate: ((String) -> Void)? = nil,
        onIllustrate: ((String) -> Void)? = nil,
        onMessageChanged: (() -> Void)? = nil,
        libraryStateProvider: ((UUID) async -> String)? = nil
    ) {
        _messages = messages
        _thinkingEvents = thinkingEvents
        self.streamingText = streamingText
        self.isStreaming = isStreaming
        self.isCheckingAnswer = isCheckingAnswer
        self.qualityMode = qualityMode
        self.generationStart = generationStart
        self.onRegenerate = onRegenerate
        self.onGoDeeper = onGoDeeper
        self.onThumbsUp = onThumbsUp
        self.onThumbsDown = onThumbsDown
        self.onTranslate = onTranslate
        self.onIllustrate = onIllustrate
        self.onMessageChanged = onMessageChanged
        self.libraryStateProvider = libraryStateProvider
    }

    var body: some View {
        GeometryReader { outerGeo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: DSSpacing.lg) {
                        if messages.isEmpty {
                            EmptyStateV2()
                                .id("empty")
                                .padding(.top, 100)
                        } else {
                            let latestAnswerId = messages.last(where: { $0.role == .assistant })?.id
                            ForEach($messages) { $message in
                                let snapshot = $message.wrappedValue
                                MessageBubbleV2(
                                    message: $message,
                                    onRegenerate: snapshot.role == .assistant ? { onRegenerate?(snapshot) } : nil,
                                    // Only where it can: the Mac's right-click menu shows whatever it is given.
                                    onGoDeeper: snapshot.metadata?.canGoDeeper == true
                                        ? { onGoDeeper?(snapshot) } : nil,
                                    onThumbsUp: snapshot.role == .assistant ? onThumbsUp : nil,
                                    onThumbsDown: snapshot.role == .assistant ? onThumbsDown : nil,
                                    onTranslate: snapshot.role == .assistant ? onTranslate : nil,
                                    onIllustrate: snapshot.role == .assistant ? onIllustrate : nil,
                                    onMessageChanged: onMessageChanged,
                                    libraryStateProvider: libraryStateProvider,
                                    isLatestAnswer: snapshot.id == latestAnswerId
                                )
                                .id(snapshot.id)
                                .transition(
                                    .asymmetric(
                                        insertion: .opacity.combined(with: .move(edge: .bottom)),
                                        removal: .opacity
                                    ))
                            }

                            // Streaming message with live metrics (or placeholder while waiting on first token)
                            if isStreaming {
                                if streamingText.isEmpty {
                                    TypingBubbleV2(
                                        events: thinkingEvents,
                                        mode: qualityMode
                                    )
                                    .id(streamingBubbleIdentity)
                                    .transition(.opacity)
                                } else {
                                    StreamingBubbleV2(
                                        text: streamingText,
                                        isChecking: isCheckingAnswer,
                                        checkingLabel: qualityMode.canonical == .standard
                                            ? "Checking sources…" : "Refining…"
                                    )
                                    .id(streamingBubbleIdentity)
                                    .transition(.opacity)
                                }
                            }

                            // Bottom anchor
                            Color.clear
                                .frame(height: 1)
                                .id("bottom")
                                .background(BottomAnchorGeometry())
                        }
                    }
                    .padding(.horizontal, DSSpacing.lg)
                    .padding(.vertical, DSSpacing.lg)
                }
                .coordinateSpace(name: "MessageListV2Scroll")
                .scrollDismissesKeyboard(.interactively)
                .onAppear {
                    scrollProxy = proxy
                    // Jump to the newest message on first open only, and afterwards only if the
                    // reader was already at the bottom when they left.
                    //
                    // This was unconditional, and `.onAppear` fires on every return to the Chat
                    // tab, so scrolling up to re-read an older answer and glancing at another tab
                    // threw the position away — with a visible jump, because `animated: false`
                    // still routes through a 0.12s `withAnimation`. `isPinnedToBottom` is already
                    // maintained from the bottom-anchor preference for exactly this decision and
                    // was simply not consulted here.
                    //
                    // Streaming auto-follow is untouched: the `onChange` handlers below do
                    // that work and already gate on `isPinnedToBottom`.
                    shownConversationFirstId = messages.first?.id
                    if !hasPerformedInitialScroll || isPinnedToBottom {
                        scrollToBottom(proxy: proxy, animated: false)
                        hasPerformedInitialScroll = true
                    }
                }
                .onChange(of: messages.count) { oldCount, newCount in
                    // A question the reader just sent always brings the list down to it, and so does another
                    // conversation opening (a library switch), wherever the reader had scrolled (2026-11-18). On the
                    // owner's Mac a Deep Think question sent while an older answer was on screen ran and finished out
                    // of sight: the list followed only when it was already pinned to the bottom.
                    let sentByReader = newCount > oldCount && messages.last?.role == .user
                    let otherConversation = messages.first?.id != shownConversationFirstId
                    shownConversationFirstId = messages.first?.id
                    if sentByReader || otherConversation { isPinnedToBottom = true }
                    guard isPinnedToBottom else { return }
                    scrollToBottom(proxy: proxy, animated: !otherConversation)
                }
                .onChange(of: streamingText) { _, newText in
                    // Scroll smoothly during streaming - every ~80 chars for smooth following
                    if isStreaming, isPinnedToBottom {
                        // Use character count modulo to throttle without losing smoothness
                        let shouldScroll = newText.count % 80 < 20
                        if shouldScroll {
                            scrollToBottom(proxy: proxy, animated: false)
                        }
                    }
                }
                .onChange(of: thinkingEvents.count) { _, _ in
                    guard isPinnedToBottom, streamingText.isEmpty else { return }
                    scrollToBottom(proxy: proxy, animated: true)
                }
                .onChange(of: isCheckingAnswer) { _, _ in
                    // The bubble re-renders as formatted text and may grow a status line.
                    guard isPinnedToBottom else { return }
                    scrollToBottom(proxy: proxy, animated: true)
                }
                .onPreferenceChange(BottomAnchorYPreferenceKey.self) { bottomMinY in
                    // In the scroll view's coordinate space, the visible region is roughly 0...outerGeo.size.height.
                    // When the bottom anchor drifts below the visible region, the user has scrolled up.
                    let threshold: CGFloat = 80
                    isPinnedToBottom = bottomMinY <= outerGeo.size.height + threshold
                }
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(DSAnimations.snappySpring) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        } else {
            // Smooth micro-animation for streaming - keeps text visible without jarring
            withAnimation(DSAnimations.fastEase) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    @State private var hasPerformedInitialScroll = false
    /// The first message of the conversation on screen, to tell a library switch from a new message.
    @State private var shownConversationFirstId: ChatMessage.ID?
    @State private var isPinnedToBottom: Bool = true
}

// Empty state
private struct EmptyStateV2: View {
    var body: some View {
        VStack(spacing: DSSpacing.lg) {
            Text("Local-First")
                .font(.caption.weight(.semibold))
                .foregroundStyle(DSColors.accent)
                .padding(.horizontal, DSSpacing.md)
                .padding(.vertical, DSSpacing.xs)
                .background(
                    Capsule(style: .continuous)
                        .fill(DSColors.accent.opacity(0.12))
                )

            ZStack {
                Circle()
                    .fill(DSColors.accent.opacity(0.1))
                    .frame(width: 80, height: 80)

                Image(systemName: "bubble.left.and.bubble.right")
                    .scaledFont(size: 32, weight: .light)
                    .foregroundStyle(DSColors.accent.opacity(0.6))
            }

            VStack(spacing: DSSpacing.sm) {
                Text("Ask about your documents")
                    .scaledFont(size: 20, weight: .semibold)
                    .foregroundStyle(DSColors.primaryText)

                Text(
                    "Answers come from your own files: PDFs, modern Office files, text, scans, images, code, and the speech in audio and video."
                )
                .scaledFont(size: 15)
                .foregroundStyle(DSColors.secondaryText)
                .multilineTextAlignment(.center)
            }

            // The phrase Siri has for asking a question, until the person closes the tip.
            SiriPhraseTip()
                .padding(.top, DSSpacing.xs)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Streaming Bubble V2 with Live Metrics

private struct StreamingBubbleV2: View {
    let text: String
    /// The text is complete and the answer is being checked against its sources.
    var isChecking: Bool = false
    /// What the status line says while checking. Standard's text is final once it stops; in Deep
    /// Think and Maximum a later stage (refinement, verification, the source-only check) can still
    /// replace it, so those say they are refining rather than checking.
    var checkingLabel: String = "Checking sources…"

    @State private var cursorVisible = true
    /// Shown only once a check has lasted long enough to notice. A Standard answer the
    /// verification gates pass finishes about 0.1 s after its last word (measured 2026-09-23),
    /// and a label that flashes for that long reads as a glitch.
    @State private var showsCheckingLabel = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// The finished bubble's margin (`MessageBubbleV2.bubbleSpacerMinLength`), so the bubble keeps its width when
    /// the answer finishes.
    private var spacerMinLength: CGFloat {
        horizontalSizeClass == .compact ? 24 : 60
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                if isChecking {
                    // The text has stopped, so it is parsed as markdown once here rather than per
                    // pump tick (see the note below), and the cursor goes: nothing more is being
                    // written, and a cursor blinking over a finished answer is what made a check
                    // that ran for minutes look like a stalled answer.
                    MarkdownText(
                        text,
                        font: .body,
                        foregroundColor: DSColors.primaryText
                    )
                    // Bold label bullets draw as headings here too, as in the finished answer (5.8).
                    .labelBulletsAsHeadings()
                    .asksBeforeHiddenLinks(in: text)

                    if showsCheckingLabel {
                        HStack(spacing: DSSpacing.xs) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(checkingLabel)
                                .font(.caption)
                                .foregroundStyle(DSColors.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                        .transition(.opacity)
                    }
                } else {
                    streamingText
                }
            }
            // The finished answer's grey bubble (`MessageBubbleV2`: 16 by 12 padding, `DSColors.surface`, an 18-point
            // continuous corner set 3 points in for its tail, the same faint shadow), drawn from the first word
            // (2026-11-17). The text streamed with no box and jumped into the bubble when it finished; the owner
            // liked the bubble and not the jump.
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(DSColors.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 2, x: 0, y: 1)
            .padding(.leading, 3)
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: spacerMinLength)
        }
        .onAppear {
            withAnimation(DSAnimations.stagePulse) {
                cursorVisible.toggle()
            }
        }
        .task(id: isChecking) {
            guard isChecking else {
                showsCheckingLabel = false
                return
            }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            withAnimation(DSAnimations.fastEase) {
                showsCheckingLabel = true
            }
        }
    }

    /// The text as it arrives, with the cursor.
    private var streamingText: some View {
        // Message content with cursor
        HStack(alignment: .bottom, spacing: DSSpacing.xxs) {
            Text(StreamingMarkdown.withoutMarkers(text))
                .scaledFont(size: 15)
                .foregroundStyle(DSColors.primaryText)
                .textSelection(.enabled)

            // Blinking cursor
            Rectangle()
                .fill(DSColors.accent)
                .frame(width: 2, height: 16)
                .opacity(cursorVisible ? 1 : 0)
        }
    }
}

// MARK: - Typing Placeholder

private struct TypingBubbleV2: View {
    let events: [ThinkingEvent]
    let mode: RAGQualityMode

    @State private var pulse = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.showsTechnicalDetails) private var showsTechnicalDetails

    private var latestEvent: ThinkingEvent? {
        events.last
    }

    private var modeColor: Color {
        switch mode.canonical {
        case .standard: return DSColors.accent
        case .deepThink: return .purple
        case .maximum: return .orange
        default: return DSColors.accent
        }
    }

    private var progress: Double {
        guard let latest = latestEvent else { return 0.05 }
        switch latest.kind {
        case .planning: return 0.1
        case .embedding: return 0.2
        case .queryRewrite: return 0.3
        case .retrieval, .vectorSearch, .bm25: return 0.5
        case .rerank, .rrf, .mmr: return 0.7
        case .gating, .grounding, .verification: return 0.85
        case .context: return 0.9
        case .generation: return 0.95
        default: return 0.5
        }
    }

    /// The finished bubble's margin (`MessageBubbleV2.bubbleSpacerMinLength`), so the bubble keeps its width when
    /// the answer finishes.
    private var spacerMinLength: CGFloat {
        horizontalSizeClass == .compact ? 24 : 60
    }

    var body: some View {
        if showsTechnicalDetails {
            technicalBody
        } else {
            plainBody
        }
    }

    /// The plain chat's bubble (5.7): what it is doing, in words, with a spinner, and nothing of the machinery.
    private var plainBody: some View {
        HStack(alignment: .bottom, spacing: 0) {
            HStack(spacing: DSSpacing.sm) {
                ProgressView()
                    .controlSize(.small)
                Text(ChatProgress.phrase(for: latestEvent?.kind, thinksInSteps: mode.canonical != .standard))
                    .scaledFont(size: 15)
                    .foregroundStyle(DSColors.secondaryText)
                    .contentTransition(.opacity)
                    .animation(DSAnimations.fastEase, value: latestEvent?.kind)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, DSSpacing.lg)
            .padding(.vertical, DSSpacing.md)
            .background(DSColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.sheet, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)

            Spacer(minLength: spacerMinLength)
        }
    }

    private var technicalBody: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: DSSpacing.md) {
                // Header: Stage + Progress
                HStack(spacing: DSSpacing.sm) {
                    ZStack {
                        Circle()
                            .stroke(modeColor.opacity(0.1), lineWidth: 1.5)

                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(modeColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))

                        if let latest = latestEvent {
                            Image(systemName: latest.kind.systemIconName)
                                .scaledFont(size: 8, weight: .bold)
                                .foregroundStyle(modeColor)
                                .transition(.scale.combined(with: .opacity))
                                .id("icon-\(latest.id)")
                        } else {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.5)
                        }
                    }
                    .frame(width: 18, height: 18)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(latestEvent?.title ?? "Initializing \(mode.displayName)...")
                            .scaledFont(size: 12, weight: .semibold)
                            .foregroundStyle(DSColors.primaryText)

                        Text(mode.displayName.uppercased())
                            .scaledFont(size: 7, weight: .bold)
                            .foregroundStyle(modeColor.opacity(0.8))
                            .tracking(0.5)
                    }
                }

                // Live Pipeline Activity (The "Streaming Console" energy)
                if !events.isEmpty {
                    LivePipelinePreview(events: events, tint: modeColor)
                }
            }
            .padding(.horizontal, DSSpacing.lg)
            .padding(.vertical, DSSpacing.md)
            .background(
                ZStack {
                    DSColors.surface

                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, modeColor.opacity(0.05), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .offset(x: pulse ? geo.size.width : -geo.size.width)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.sheet, style: .continuous))
            .animation(DSAnimations.snappySpring, value: events.count)

            Spacer(minLength: spacerMinLength)
        }
        .onAppear {
            withAnimation(DSAnimations.stagePulse) {
                pulse.toggle()
            }
        }
    }
}

private struct LivePipelinePreview: View {
    let events: [ThinkingEvent]
    let tint: Color
    /// The step names' column, wide enough for the longest single word at every text size, so a name breaks
    /// between words and never inside one. 58 split "VERIFICATIO/N GATES" on the owner's iPhone (2026-11-04):
    /// at 8 pt monospaced bold the twelve letters of VERIFICATION take about 58 pt.
    @ScaledMetric(relativeTo: .body) private var kindColumn: CGFloat = 66

    private var recentEvents: [ThinkingEvent] {
        Array(events.suffix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            ForEach(Array(recentEvents.enumerated()), id: \.element.id) { index, event in
                let isLatest = index == recentEvents.count - 1

                HStack(alignment: .top, spacing: DSSpacing.sm) {
                    // In the label color on the step list's tint, in a column that grows with its text (5.7).
                    Text(event.kind.displayName.uppercased())
                        .scaledFont(size: 8, weight: .bold, design: .monospaced)
                        .foregroundStyle(DSColors.primaryText)
                        .frame(width: kindColumn, alignment: .leading)

                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        Text(event.title)
                            .scaledFont(size: 11, weight: isLatest ? .semibold : .medium)
                            .foregroundStyle(DSColors.primaryText)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)

                        if let detail = event.detail, !detail.isEmpty {
                            Text(detail)
                                .scaledFont(size: 10, weight: .regular, design: .monospaced)
                                .foregroundStyle(DSColors.secondaryText)
                                .lineLimit(3)
                                .minimumScaleFactor(0.8)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, DSSpacing.sm)
        .padding(.vertical, DSSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .stroke(tint.opacity(0.18), lineWidth: 1)
        )
    }
}

// MARK: - Bottom Anchor Visibility

private struct BottomAnchorYPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct BottomAnchorGeometry: View {
    var body: some View {
        GeometryReader { geo in
            Color.clear
                .preference(
                    key: BottomAnchorYPreferenceKey.self,
                    value: geo.frame(in: .named("MessageListV2Scroll")).minY
                )
        }
    }
}

#Preview {
    let messages: [ChatMessage] = [
        ChatMessage(role: .user, content: "What's machine learning?"),
        ChatMessage(
            role: .assistant,
            content:
                "Machine learning is a branch of artificial intelligence that enables computers to learn from data and improve their performance over time without being explicitly programmed."
        ),
    ]
    return MessageListV2(
        messages: .constant(messages),
        thinkingEvents: .constant([]),
        streamingText: "This is a streaming response that shows live metrics while generating...",
        isStreaming: true,
        qualityMode: .standard,
        generationStart: Date().addingTimeInterval(-2)
    )
    .background(DSColors.background)
}
