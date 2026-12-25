//
//  UnifiedMetricsBar+DetailsPanel.swift
//  OpenIntelligence
//
//  Part of UnifiedMetricsBar, moved from UnifiedMetricsBar.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

extension UnifiedMetricsBar {
    // MARK: - Micro Metric

    private func microMetric(icon: String, value: String, label: String) -> some View {
        HStack(spacing: DSSpacing.xxs) {
            Image(systemName: icon)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                .foregroundStyle(DSColors.secondaryText)
            Text(value)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium, design: .monospaced)
                .monospacedDigit()
                .foregroundStyle(DSColors.primaryText)
            if !label.isEmpty {
                Text(label)
                    .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                    .foregroundStyle(DSColors.secondaryText.opacity(0.7))
            }
        }
    }

// MARK: - Expanded Panel (Streamlined for This Query)

    var expandedDetailsPanel: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    // Section 1: Library Context (what knowledge base)
                    if !containerName.isEmpty {
                        libraryContextSection
                    }

                    // Section 2: Query Understanding (how we interpreted the question)
                    if !originalQuery.isEmpty || stage == .embedding || stage == .searching {
                        queryUnderstandingSection
                    }

                    // Section 3: Mode-Specific Reasoning (what THIS mode did)
                    modeSpecificReasoningSection

                    // Section 4: Pipeline Journey (the actual funnel for THIS query)
                    if candidatesCount > 0 || totalStoredChunks > 0 {
                        pipelineJourneySection
                    }

                    // Section 5: Quality Signals (how good was the retrieval)
                    if topSimilarity > 0 || averageSourceScore != nil {
                        qualitySignalsSection
                    }

                    // Section 6: Token Budget (how context was allocated)
                    if baseWindowTokens > 0 {
                        tokenBudgetSection
                    }

                    // Section 7: Where It Ran (only post-generation)
                    if !isProcessing {
                        whereRunningSection
                    }

                    // Section 8: Agentic Tools (only if tools were used - this IS dynamic per query)
                    if !isProcessing, toolCallCount > 0 || !toolEvents.isEmpty {
                        agenticToolsSection
                    }
                }
                #if os(iOS)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelContentHeight = $0 }
                #endif
            }
            
            // Native Resizable Drawer Handle
            HStack {
                Spacer()
                Capsule()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: 40, height: 5)
                Spacer()
            }
            .frame(height: 21)
            .contentShape(Rectangle())
            // High priority, so the chat's scroll view does not take the same drag and move the screen with it.
            .highPriorityGesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { val in
                        if !isDragging {
                            isDragging = true
                            // Start from the height on screen.
                            if baseHeight == 0 {
                                baseHeight = panelHeight
                            }
                        }
                        dragOffset = val.translation.height
                    }
                    .onEnded { val in
                        baseHeight = clampedPanelHeight(baseHeight + val.translation.height)
                        dragOffset = 0
                        isDragging = false
                    }
            )
        }
        // On a Mac the panel does not measure itself (5.8, 2026-11-19): the window re-laid out each time its height followed
        // its sections' measured height, until AppKit threw ("_NSViewLayout", crash reports 12:48:37 on the owner's Mac,
        // the stats bar tapped under a Standard answer, and likely 10:46:58). It opens at a set height and scrolls.
        #if os(iOS)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { panelTop = $0 }
        #endif
        // One explicit height, with the card around it (5.8, the owner's iPhone, 2026-11-10). Until then the card sat
        // in a frame that grew to all the space Chat offered: an undragged panel showed empty space under its
        // sections, dragging up left a blank band above them, and a drag could take the handle under the tab bar,
        // where it could not be dragged back. Now an undragged panel fits its sections, and every height stops where
        // the handle stays on screen.
        .frame(height: panelHeight, alignment: .top)
        // The bar's springs do not run while the finger moves the panel, so it tracks the finger with no lag.
        .transaction { transaction in
            if isDragging { transaction.animation = nil }
        }
        // Auto-reset manual height when system finishes processing so it can auto-size the new tools section
        .onChange(of: isProcessing) {
            baseHeight = 0
            isDragging = false
        }
        .padding(DSSpacing.md)
        .background(DSColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous))
        .padding(.top, DSSpacing.xs)
    }

    /// The handle's own height under the sections.
    static let panelHandleHeight: CGFloat = 21
    /// Room kept under the panel for the composer and the tab bar, plus the card's padding.
    static let panelBottomReserve: CGFloat = 190

    /// The tallest the panel can be with its handle still on screen above the composer and tab bar.
    var panelMaxHeight: CGFloat {
        #if os(iOS)
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            let window = panelWindow.window ?? windows.first { $0.isKeyWindow } ?? windows.first
            let screenHeight = window?.bounds.height ?? 800
            return max(150, screenHeight - max(0, panelTop) - Self.panelBottomReserve)
        #else
            return 650
        #endif
    }

    /// The height on screen: a dragged height, or the sections' own height with the handle; never past the limit.
    var panelHeight: CGFloat {
        if baseHeight > 0 { return clampedPanelHeight(baseHeight + dragOffset) }
        #if os(macOS)
            return Self.macPanelHeight
        #else
            return min(panelMaxHeight, max(60, panelContentHeight + Self.panelHandleHeight))
        #endif
    }

    /// The Mac panel's height before a drag: set, not measured (see the note at the panel's `onGeometryChange`).
    static let macPanelHeight: CGFloat = 440

    /// A dragged height kept between 150 points and the limit.
    func clampedPanelHeight(_ height: CGFloat) -> CGFloat {
        guard height.isFinite else { return 150 }
        return min(panelMaxHeight, max(150, height))
    }

    // MARK: - Section: Library Context (NEW)

    private var libraryContextSection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: "books.vertical.fill")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.teal)
                Text("Knowledge Base")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(DSColors.secondaryText)
            }

            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                // Library name
                HStack(spacing: DSSpacing.sm) {
                    Text(containerName)
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(DSColors.primaryText)

                    Spacer()

                    // Chunk stats
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .foregroundStyle(.teal)
                        Text("\(totalStoredChunks) chunks")
                            .scaledFont(size: 11, weight: .medium)
                            .monospacedDigit()
                            .foregroundStyle(DSColors.secondaryText)
                    }
                }

                // Technical specs row
                HStack(spacing: DSSpacing.md) {
                    if embeddingDim > 0 {
                        HStack(spacing: DSSpacing.xxs) {
                            Image(systemName: "cube.fill")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            Text("\(embeddingDim)-dim")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium, design: .monospaced)
                                .monospacedDigit()
                        }
                        .foregroundStyle(DSColors.secondaryText)
                    }

                    if !vectorDBKind.isEmpty {
                        HStack(spacing: DSSpacing.xxs) {
                            Image(systemName: "cylinder.fill")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            // The raw value read "persistentJSON"; vectors are kept on disk and memory-mapped
                            // (`BNNSVectorDatabase`), so the store is named for what it is (5.8 premium pass).
                            Text(vectorDBKind == VectorDBKind.persistentJSON.rawValue ? "on disk" : vectorDBKind)
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                        }
                        .foregroundStyle(DSColors.secondaryText)
                    }

                    if chunkingTargetWords > 0 {
                        HStack(spacing: DSSpacing.xxs) {
                            Image(systemName: "text.justify.left")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            // Import caps the target at `maxTargetSize` (260 words, `DocumentProcessor+Import`), so a
                            // stored 300 or 350 read as a target no import uses (5.8 premium pass).
                            Text("~\(min(chunkingTargetWords, SemanticChunker.ChunkingConfig.maxTargetSize))w/chunk")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                                .monospacedDigit()
                        }
                        .foregroundStyle(DSColors.secondaryText)
                    }
                }
            }
            .padding(DSSpacing.sm)
            .background(Color.teal.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
        }
    }

    // MARK: - Section: Pipeline Journey (NEW - Chunk Funnel)

    private var pipelineJourneySection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: "arrow.down.right.circle.fill")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.cyan)
                Text("Pipeline Journey")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(DSColors.secondaryText)

                Spacer()

                Text("chunk selection funnel")
                    .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                    .foregroundStyle(.tertiary)
            }

            // Visual funnel
            VStack(spacing: DSSpacing.xs) {
                pipelineFunnelRow(
                    label: "Vector Store",
                    count: totalStoredChunks,
                    icon: "cylinder.fill",
                    color: .gray,
                    widthRatio: 1.0
                )

                if candidatesCount > 0 {
                    pipelineFunnelRow(
                        label: "Retrieved",
                        count: candidatesCount,
                        icon: "magnifyingglass",
                        color: .blue,
                        widthRatio: min(1.0, Double(candidatesCount) / max(1, Double(totalStoredChunks)) * 20)
                    )
                }

                if rerankedCount > 0 && rerankedCount != candidatesCount {
                    pipelineFunnelRow(
                        label: "Reranked",
                        count: rerankedCount,
                        icon: "arrow.up.arrow.down",
                        color: .purple,
                        widthRatio: candidatesCount > 0 ? Double(rerankedCount) / Double(candidatesCount) : 0.8
                    )
                }

                if filteredCount > 0 {
                    pipelineFunnelRow(
                        label: "Quality Filtered",
                        count: filteredCount,
                        icon: "line.3.horizontal.decrease",
                        color: .orange,
                        widthRatio: candidatesCount > 0 ? Double(filteredCount) / Double(candidatesCount) : 0.6
                    )
                }

                if mmrSelectedCount > 0 {
                    pipelineFunnelRow(
                        label: "MMR Diversified",
                        count: mmrSelectedCount,
                        icon: "shuffle",
                        color: .green,
                        widthRatio: candidatesCount > 0 ? Double(mmrSelectedCount) / Double(candidatesCount) : 0.4
                    )
                }

                // Final usage
                pipelineFunnelRow(
                    label: "Used in Prompt",
                    count: sourceCount,
                    icon: "checkmark.circle.fill",
                    color: .green,
                    widthRatio: candidatesCount > 0 ? Double(sourceCount) / Double(candidatesCount) : 0.3,
                    isHighlighted: true
                )

                if droppedCount > 0 {
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: "xmark.circle")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .foregroundStyle(.red.opacity(0.6))
                        Text("\(droppedCount) dropped (low similarity)")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .monospacedDigit()
                            .foregroundStyle(.red.opacity(0.6))
                    }
                    .padding(.top, DSSpacing.xs)
                }

                if uniqueDocCount > 0 {
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: "doc.on.doc.fill")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .foregroundStyle(DSColors.secondaryText)
                        Text("from \(uniqueDocCount) unique documents")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .monospacedDigit()
                            .foregroundStyle(DSColors.secondaryText)
                    }
                    .padding(.top, DSSpacing.xxs)
                }
            }
            .padding(DSSpacing.sm)
            .background(Color.cyan.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
        }
    }

    private func pipelineFunnelRow(
        label: String,
        count: Int,
        icon: String,
        color: Color,
        widthRatio: Double,
        isHighlighted: Bool = false
    ) -> some View {
        HStack(spacing: DSSpacing.sm) {
            Image(systemName: icon)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                .foregroundStyle(color)
                .frame(width: 14)

            Text(label)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: isHighlighted ? .semibold : .regular)
                .foregroundStyle(isHighlighted ? DSColors.primaryText : DSColors.secondaryText)
                .frame(width: 90, alignment: .leading)

            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color.opacity(isHighlighted ? 1.0 : 0.6))
                    .frame(width: max(4, geo.size.width * min(1.0, max(0.1, widthRatio))))
            }
            .frame(height: 6)

            Text("\(count)")
                .scaledFont(size: 11, weight: .bold, design: .monospaced)
                .monospacedDigit()
                .foregroundStyle(color)
                .frame(width: 40, alignment: .trailing)
        }
    }

    // MARK: - Section: Token Budget (NEW)

    private var tokenBudgetSection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: "chart.pie.fill")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.mint)
                Text("Token Budget")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(DSColors.secondaryText)

                Spacer()

                Text("\(baseWindowTokens) window")
                    .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium, design: .monospaced)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            VStack(spacing: DSSpacing.xs) {
                tokenBudgetRow(label: "Base Window", value: baseWindowTokens, color: .gray, isTotal: true)
                tokenBudgetRow(label: "− Safety Margin", value: -safetyTokens, color: .red)
                tokenBudgetRow(label: "− Prompt Overhead", value: -promptOverheadTokens, color: .orange)
                tokenBudgetRow(label: "− Question Tokens", value: -questionTokens, color: .purple)
                tokenBudgetRow(label: "− Reserved Output", value: -reservedOutputTokens, color: .blue)

                Divider()

                tokenBudgetRow(label: "= Available for Context", value: availableContextTokens, color: .green, isResult: true)
                tokenBudgetRow(label: "  Actually Used", value: contextTokens, color: .teal, isHighlighted: true)
            }
            .padding(DSSpacing.sm)
            .background(Color.mint.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
        }
    }

    private func tokenBudgetRow(
        label: String,
        value: Int,
        color: Color,
        isTotal: Bool = false,
        isResult: Bool = false,
        isHighlighted: Bool = false
    ) -> some View {
        HStack {
            Text(label)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: isResult || isHighlighted ? .semibold : .regular)
                .foregroundStyle(isResult || isHighlighted ? DSColors.primaryText : DSColors.secondaryText)

            Spacer()

            Text(value >= 0 ? "\(value)" : "\(abs(value))")
                .scaledFont(size: 11, weight: .bold, design: .monospaced)
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }

    // MARK: - Section: Confidence Metrics (NEW)

    private var confidenceMetricsSection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.yellow)
                Text("Confidence & Quality")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(DSColors.secondaryText)

                Spacer()

                if lenientRetrieval {
                    HStack(spacing: DSSpacing.xxs) {
                        Image(systemName: "hand.thumbsup.fill")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                        Text("Lenient")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, DSSpacing.xs)
                    .padding(.vertical, DSSpacing.xxs)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(Capsule())
                }
            }

            VStack(spacing: DSSpacing.sm) {
                // Similarity scores
                HStack(spacing: DSSpacing.lg) {
                    VStack(alignment: .center, spacing: DSSpacing.xxs) {
                        Text(String(format: "%.1f%%", topSimilarity * 100))
                            .scaledFont(size: 18, weight: .bold, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(similarityColor(topSimilarity))
                        Text("Top Match")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .foregroundStyle(DSColors.secondaryText)
                    }
                    .frame(maxWidth: .infinity)

                    if secondSimilarity > 0 {
                        VStack(alignment: .center, spacing: DSSpacing.xxs) {
                            Text(String(format: "%.1f%%", secondSimilarity * 100))
                                .scaledFont(size: 14, weight: .semibold, design: .rounded)
                                .monospacedDigit()
                                .foregroundStyle(similarityColor(secondSimilarity))
                            Text("2nd Best")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                                .foregroundStyle(DSColors.secondaryText)
                        }
                        .frame(maxWidth: .infinity)
                    }

                    if avgTop5Similarity > 0 {
                        VStack(alignment: .center, spacing: DSSpacing.xxs) {
                            Text(String(format: "%.1f%%", avgTop5Similarity * 100))
                                .scaledFont(size: 14, weight: .semibold, design: .rounded)
                                .monospacedDigit()
                                .foregroundStyle(similarityColor(avgTop5Similarity))
                            Text("Avg Top 5")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                                .foregroundStyle(DSColors.secondaryText)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                // Threshold info
                if dynamicMinThreshold > 0 {
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: "line.horizontal.3.decrease")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .foregroundStyle(DSColors.secondaryText)
                        Text("Dynamic threshold: \(String(format: "%.1f%%", dynamicMinThreshold * 100))")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .monospacedDigit()
                            .foregroundStyle(DSColors.secondaryText)

                        if acceptanceOverride {
                            Text("• Override active")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .padding(DSSpacing.sm)
            .background(Color.yellow.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
        }
    }

    private func similarityColor(_ similarity: Float) -> Color {
        if similarity >= 0.8 { return .green }
        if similarity >= 0.6 { return .blue }
        if similarity >= 0.4 { return .orange }
        return .red
    }

    // MARK: - Section: Timing Breakdown (NEW)

    private var timingBreakdownSection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: "clock.fill")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.pink)
                Text("Timing Breakdown")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(DSColors.secondaryText)

                Spacer()

                let totalTime = embeddingElapsed + searchElapsed + max(generationElapsed, elapsedTime)
                if totalTime > 0 {
                    Text(String(format: "%.1fs total", totalTime))
                        .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium, design: .monospaced)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }

            VStack(spacing: DSSpacing.xs) {
                // Visual timeline
                let total = embeddingElapsed + searchElapsed + max(generationElapsed, elapsedTime)
                if total > 0 {
                    GeometryReader { geo in
                        HStack(spacing: 1) {
                            if embeddingElapsed > 0 {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(Color.blue)
                                    .frame(width: geo.size.width * CGFloat(embeddingElapsed / total))
                            }
                            if searchElapsed > 0 {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(Color.purple)
                                    .frame(width: geo.size.width * CGFloat(searchElapsed / total))
                            }
                            let genTime = max(generationElapsed, elapsedTime)
                            if genTime > 0 {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(Color.green)
                                    .frame(width: geo.size.width * CGFloat(genTime / total))
                            }
                        }
                    }
                    .frame(height: 8)
                    .background(Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                }

                // Legend
                HStack(spacing: DSSpacing.lg) {
                    if embeddingElapsed > 0 {
                        HStack(spacing: DSSpacing.xs) {
                            Circle().fill(Color.blue).frame(width: 8, height: 8)
                            Text("Embed: \(formatDuration(embeddingElapsed))")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(DSColors.secondaryText)
                        }
                    }

                    if searchElapsed > 0 {
                        HStack(spacing: DSSpacing.xs) {
                            Circle().fill(Color.purple).frame(width: 8, height: 8)
                            Text("Search: \(formatDuration(searchElapsed))")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(DSColors.secondaryText)
                        }
                    }

                    let genTime = max(generationElapsed, elapsedTime)
                    if genTime > 0 {
                        HStack(spacing: DSSpacing.xs) {
                            Circle().fill(Color.green).frame(width: 8, height: 8)
                            Text("Generate: \(formatDuration(genTime))")
                                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(DSColors.secondaryText)
                        }
                    }
                }

                // TTFT if available
                if let ttft = ttft, ttft > 0 {
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: "bolt.fill")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .foregroundStyle(.yellow)
                        Text("Time to first token: \(formatDuration(ttft))")
                            .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                            .monospacedDigit()
                            .foregroundStyle(DSColors.secondaryText)
                    }
                }
            }
            .padding(DSSpacing.sm)
            .background(Color.pink.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
        }
    }

}

#if os(iOS)
    /// Which window a stats bar is in (`PanelWindowReader`).
    final class PanelWindow {
        weak var window: UIWindow?
    }

    /// Tells a stats bar's `PanelWindow` which window it is in, as `MacWindowReader` does for a Mac window.
    struct PanelWindowReader: UIViewRepresentable {
        let holder: PanelWindow

        func makeUIView(context: Context) -> ReaderView {
            let view = ReaderView()
            view.holder = holder
            return view
        }

        func updateUIView(_ view: ReaderView, context: Context) {}

        final class ReaderView: UIView {
            weak var holder: PanelWindow?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                holder?.window = window
            }
        }
    }
#endif
