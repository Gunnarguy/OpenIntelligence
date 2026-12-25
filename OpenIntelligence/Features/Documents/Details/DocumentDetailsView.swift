//
//  DocumentDetailsView.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 10/9/25.
//

import QuickLook
import SwiftUI

struct DocumentDetailsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let document: Document
    let embeddingProviderId: String?
    let highlightedChunk: RetrievedChunk?
    /// The file shown in Quick Look while it is open (5.7).
    @State private var quickLookURL: URL?
    /// Settings, Appearance, Technical Details. Read from the stored setting, not `SettingsStore`, because this view
    /// is also pushed from citation sheets that may not carry the store in their environment. `SettingsStore` writes
    /// every setting at launch, so the stored value is the one Settings shows.
    @AppStorage("showTechnicalDetails") private var showTechnicalDetails = false
    
    init(document: Document, embeddingProviderId: String?, highlightedChunk: RetrievedChunk? = nil) {
        self.document = document
        self.embeddingProviderId = embeddingProviderId
        self.highlightedChunk = highlightedChunk
    }

    /// Human-readable name for the embedding provider
    private var embeddingProviderDisplayName: String {
        switch embeddingProviderId {
        case "nl_contextual_embedding":
            return "Contextual Embedding"
        case "nl_embedding", nil:
            return "NLEmbedding"
        case "coreml_sentence_embedding":
            // The name Library Settings gives it (5.8 premium pass).
            return "Neural Engine (Granite)"
        case "coreai_sentence_embedding":
            return "CoreAI Sentence"
        case "apple_fm_embed":
            return "Apple FM"
        default:
            return embeddingProviderId ?? "NLEmbedding"
        }
    }

    /// Description for the embedding provider
    private var embeddingProviderDescription: String {
        switch embeddingProviderId {
        case "nl_contextual_embedding":
            return "BERT-based, 512-dim contextual embeddings"
        case "nl_embedding", nil:
            return "Word2Vec word-level averaging, 512-dim"
        case "coreml_sentence_embedding":
            return "granite-embedding-small-english-r2, 384-dim sentence vectors"
        case "coreai_sentence_embedding":
            return "Core AI MiniLM-L6-v2 (retired), 384-dim sentence vectors"
        case "apple_fm_embed":
            return "Foundation Model embeddings (1024-dim)"
        default:
            return "384-dim sentence embeddings"
        }
    }

    /// Whether this is a high-accuracy provider
    private var isHighAccuracyProvider: Bool {
        embeddingProviderId == "nl_contextual_embedding"
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: DSSpacing.lg, pinnedViews: []) {
                documentHeaderCard

                if let chunk = highlightedChunk {
                    highlightedChunkCard(chunk)
                }

                // Content tags card (iOS 26+ feature)
                if let tags = document.contentTags, !tags.isEmpty {
                    contentTagsCard(tags: tags)
                }

                // What the document holds and how it was read, then, with Technical Details on, its vectors, timings
                // and identifiers (5.8 premium pass): they were shown to everyone, and three lines were wrong.
                if let metadata = document.processingMetadata {
                    contentAnalysisCard(metadata)
                    chunkingStrategyCard(metadata)

                    if metadata.ocrPagesCount ?? 0 > 0 {
                        ocrDetailsCard(metadata)
                    }
                }

                if showTechnicalDetails {
                    vectorStorageCard

                    if let metadata = document.processingMetadata {
                        performanceMetricsCard(metadata)
                    }

                    technicalDetailsCard
                }
            }
            .padding(.vertical, DSSpacing.lg)
            .padding(.horizontal, DSSpacing.lg)
        }
        .background(DSColors.background.ignoresSafeArea())
        .navigationTitle("Document Intelligence")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            // The document itself, in Quick Look, when its file is on this device. Quick Look
            // opens a PDF at its first page; it has no way to be told which page a passage is on.
            if CitationSourceDocument.hasFile(document) {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        quickLookURL = document.fileURL
                    } label: {
                        Label("Preview Document", systemImage: "eye")
                    }
                    .help("Open the document in Quick Look")
                }
            }
        }
        .quickLookPreview($quickLookURL)
        // Siri and Apple Intelligence take "this document" to mean this one, and another of the
        // person's devices can continue it (5.7).
        .annotateActiveDocument(OIDocumentEntityQuery.entity(for: document, libraryNames: [:]))
    }

    // MARK: - Document Header Card

    @ViewBuilder
    private var documentHeaderCard: some View {
        DocumentDetailCardView(icon: iconName(for: document.contentType), title: document.filename, caption: "Document Overview") {
            VStack(alignment: .leading, spacing: DSSpacing.md) {
                // Type badge, and the time at the trailing edge, or under it when the two do not fit across: at the
                // largest sizes the badge broke into "MARK-" and "DOWN" (5.7).
                WrappingRowLayout(spacing: DSSpacing.sm, lineSpacing: DSSpacing.sm, lastAtTrailingEdge: true) {
                    Text(document.contentType.rawValue.uppercased())
                        .font(.caption)
                        .padding(.horizontal, DSSpacing.md)
                        .padding(.vertical, DSSpacing.xs)
                        .background(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.2), Color.accentColor.opacity(0.1)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous)
                        )
                        // The word in the label color on the accent tint (5.7): accent on it measured 4.49 to 1.
                        .foregroundStyle(DSColors.primaryText)

                    Text(document.addedAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(DSColors.secondaryText)
                }

                Divider()

                // Quick stats: across, and one under the other at accessibility sizes, where a third of the row
                // broke "7.1K" into "7.1" and "K" (5.7).
                let statLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.md)) : AnyLayout(HStackLayout(spacing: DSSpacing.lg))
                statLayout {
                    QuickStatView(
                        icon: "cube.box.fill",
                        value: "\(document.totalChunks)",
                        label: "Chunks",
                        color: .accentColor
                    )

                    if let metadata = document.processingMetadata {
                        QuickStatView(
                            icon: "doc.text",
                            value: formatNumber(metadata.totalCharacters),
                            label: "Characters",
                            color: .accentColor
                        )

                        QuickStatView(
                            icon: "text.word.spacing",
                            value: formatNumber(metadata.totalWords),
                            label: "Words",
                            color: .accentColor
                        )
                    }
                }
            }
        }
    }

    // MARK: - Highlighted Chunk Card

    @ViewBuilder
    private func highlightedChunkCard(_ chunk: RetrievedChunk) -> some View {
        DocumentDetailCardView(icon: "text.quote", title: "Cited Excerpt", caption: "Source of the generated answer") {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                Text(chunk.chunk.content)
                    .scaledFont(size: 14)
                    .foregroundStyle(DSColors.primaryText)
                    .padding(DSSpacing.md)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.3), lineWidth: 1)
                    )
                
                HStack {
                    Spacer()
                    if let page = chunk.pageNumber {
                        Text("Page \(page)")
                            .scaledFont(size: 11)
                            .foregroundStyle(DSColors.secondaryText)
                    }
                    Text("Relevance Score: \(Int(chunk.similarityScore * 100))%")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(DSColors.secondaryText)
                }
            }
        }
    }

    // MARK: - Content Tags Card (iOS 26+)

    @ViewBuilder
    private func contentTagsCard(tags: [String]) -> some View {
        DocumentDetailCardView(icon: "tag.fill", title: "Content Tags", caption: "Generated automatically, on device") {
            VStack(alignment: .leading, spacing: DSSpacing.md) {
                // Info text
                HStack(spacing: DSSpacing.xs) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.accentColor)
                        .font(.caption)
                    Text("Topics, actions, and themes identified in this document")
                        .font(.caption)
                        .foregroundStyle(DSColors.secondaryText)
                }

                Divider()

                // Tags flow layout
                FlowLayout(spacing: DSSpacing.sm) {
                    ForEach(Array(tags.enumerated()), id: \.offset) { index, tag in
                        ContentTagPill(tag: tag, colorIndex: index)
                    }
                }
            }
        }
    }

    // MARK: - Vector Storage Card

    @ViewBuilder
    private var vectorStorageCard: some View {
        DocumentDetailCardView(icon: "cylinder.fill", title: "Vector Storage", caption: "Embedding metrics") {
            VStack(spacing: DSSpacing.sm) {
                VectorMetricRow(
                    icon: isHighAccuracyProvider ? "sparkles" : "brain.head.profile",
                    label: "Embedding Model",
                    value: embeddingProviderDisplayName,
                    detail: embeddingProviderDescription,
                    valueColor: isHighAccuracyProvider ? DSColors.readable(.accentColor) : .primary
                )

                VectorMetricRow(
                    icon: "square.stack.3d.up.fill",
                    label: "Vector Dimensions",
                    value: currentDimensionLabel,
                    detail: "Cosine similarity + dot-product search"
                )

                VectorMetricRow(
                    icon: "memorychip",
                    label: "Memory Footprint",
                    value: estimatedMemoryUsage,
                    detail: "Vectors + metadata"
                )

                VectorMetricRow(
                    icon: "externaldrive.fill",
                    label: "Storage Status",
                    value: "Persisted",
                    detail: "Auto-saved to disk"
                )
            }
        }
    }

    // MARK: - Content Analysis Card

    @ViewBuilder
    private func contentAnalysisCard(_ metadata: ProcessingMetadata) -> some View {
        DocumentDetailCardView(icon: "text.magnifyingglass", title: "Content Analysis", caption: "Document structure breakdown") {
            VStack(spacing: DSSpacing.sm) {
                ContentMetricRow(
                    icon: "doc.on.doc",
                    iconColor: .accentColor,
                    label: "File Size",
                    value: String(format: "%.2f MB", metadata.fileSizeMB),
                    detail: formatBytes(Int(metadata.fileSizeMB * 1024 * 1024))
                )

                if let pages = metadata.pagesProcessed {
                    ContentMetricRow(
                        icon: "doc.plaintext",
                        iconColor: .accentColor,
                        label: "Pages Processed",
                        value: "\(pages)",
                        detail: pages > 1 ? "Multi-page document" : "Single page"
                    )
                }

                ContentMetricRow(
                    icon: "character.book.closed",
                    iconColor: .accentColor,
                    label: "Total Characters",
                    value: formatNumber(metadata.totalCharacters),
                    detail: "\(formatNumber(metadata.totalWords)) words"
                )

                ContentMetricRow(
                    icon: "chart.line.uptrend.xyaxis",
                    iconColor: .accentColor,
                    label: "Content Density",
                    value: String(format: "%.1f", contentDensity(metadata)),
                    detail: "Words per 100 characters"
                )
            }
        }
    }

    // MARK: - Chunking Strategy Card

    @ViewBuilder
    private func chunkingStrategyCard(_ metadata: ProcessingMetadata) -> some View {
        DocumentDetailCardView(icon: "scissors", title: "Passages", caption: "How the document was split") {
            VStack(spacing: DSSpacing.sm) {
                ChunkMetricRow(
                    icon: "cube.box",
                    label: "Total Chunks",
                    value: "\(document.totalChunks)",
                    badge: nil
                )

                ChunkMetricRow(
                    icon: "ruler",
                    label: "Average Size",
                    value: "\(metadata.chunkStats.averageChars) chars",
                    badge: "\(averageWords(metadata)) words"
                )

                ChunkMetricRow(
                    icon: "arrow.up.arrow.down",
                    label: "Size Range",
                    value: "\(metadata.chunkStats.minChars) - \(metadata.chunkStats.maxChars)",
                    badge: "Chars"
                )

                Divider()

                // Silicon-Native info
                HStack(spacing: DSSpacing.sm) {
                    Image(systemName: "bolt.horizontal.fill")
                        .foregroundStyle(Color.accentColor)
                        .font(.caption)
                    // Was "Semantic boundaries detected via embedding similarity • vDSP accelerated": import splits with
                    // `SemanticChunker.chunkText`, whose embedding-boundary path has no caller outside tests (the
                    // 2026-11-08 claim audit of Library Settings found the same).
                    Text("Split at section headings, tables and sentence ends")
                        .font(.caption)
                        .foregroundStyle(DSColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: DSSpacing.sm) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .font(.caption)
                    // Was "280-400 word target with ~17% overlap": `ChunkingConfig.maxTargetSize` caps the target at 260
                    // words, `safeMaxSize` a passage at 310, and `maxOverlap` the overlap at 50.
                    Text("Passages aim for 260 words or fewer, with up to 50 words of overlap")
                        .font(.caption)
                        .foregroundStyle(DSColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Performance Metrics Card

    @ViewBuilder
    private func performanceMetricsCard(_ metadata: ProcessingMetadata) -> some View {
        DocumentDetailCardView(icon: "speedometer", title: "Performance Metrics", caption: "Time for each import step") {
            VStack(spacing: DSSpacing.sm) {
                PerformanceRow(
                    icon: "doc.text.magnifyingglass",
                    iconColor: .accentColor,
                    label: "Text Extraction",
                    time: metadata.extractionTimeSeconds,
                    detail: extractionMethod(metadata)
                )

                PerformanceRow(
                    icon: "scissors",
                    iconColor: .accentColor,
                    label: "Chunking",
                    time: metadata.chunkingTimeSeconds,
                    detail: "\(document.totalChunks) chunks"
                )

                PerformanceRow(
                    icon: "brain.head.profile",
                    iconColor: .accentColor,
                    label: "Vector Embedding",
                    time: metadata.embeddingTimeSeconds,
                    detail: String(format: "%.0f ms/chunk", (metadata.embeddingTimeSeconds / Double(document.totalChunks)) * 1000)
                )

                Divider()

                PerformanceRow(
                    icon: "clock.fill",
                    iconColor: .accentColor,
                    label: "Total Pipeline Time",
                    time: metadata.totalProcessingTimeSeconds,
                    detail: throughputRate(metadata),
                    highlight: true
                )

                HStack(spacing: DSSpacing.sm) {
                    Image(systemName: "bolt.horizontal.fill")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    Text("Measured while this file was imported")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - OCR Details Card

    @ViewBuilder
    private func ocrDetailsCard(_ metadata: ProcessingMetadata) -> some View {
        if let ocrPages = metadata.ocrPagesCount, ocrPages > 0 {
            DocumentDetailCardView(icon: "text.viewfinder", title: "OCR Processing", caption: "Vision framework text recognition") {
                VStack(spacing: DSSpacing.sm) {
                    HStack(spacing: DSSpacing.md) {
                        Image(systemName: "eye.fill")
                            .font(.title2)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 32)

                        VStack(alignment: .leading, spacing: DSSpacing.xs) {
                            Text("Optical Character Recognition")
                                .font(.subheadline)

                            Text("\(ocrPages) page\(ocrPages == 1 ? "" : "s") processed with Vision framework")
                                .font(.caption)
                                .foregroundStyle(DSColors.secondaryText)
                        }

                        Spacer()
                    }

                    Divider()

                    HStack(spacing: DSSpacing.sm) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Color.accentColor)
                            .font(.caption)
                        Text("OCR was used for scanned pages or images without embedded text")
                            .font(.caption)
                            .foregroundStyle(DSColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - Technical Details Card

    @ViewBuilder
    private var technicalDetailsCard: some View {
        DocumentDetailCardView(icon: "info.circle", title: "Technical Details", caption: "Pipeline configuration") {
            VStack(spacing: DSSpacing.sm) {
                TechnicalRow(label: "Document ID", value: document.id.uuidString.prefix(8) + "...")
                TechnicalRow(label: "Added", value: document.addedAt.formatted(date: .abbreviated, time: .standard))
                TechnicalRow(label: "File Type", value: document.contentType.rawValue)
                // Was "Persistent JSON": vectors are stored on disk and memory-mapped for search (`BNNSVectorDatabase`;
                // About's card was corrected the same way on 2026-11-15).
                TechnicalRow(label: "Vector Storage", value: "On disk, memory-mapped")
                TechnicalRow(label: "Search", value: "Hybrid (Cosine + BM25 → RRF)")
                TechnicalRow(label: "Embedding", value: embeddingProviderDisplayName)
            }
        }
    }

    // MARK: - Helper Functions

    /// Embedding dimension - always 384 (MiniLM-L6-v2 is the only supported provider)
    private let embeddingDimension: Int = 384

    /// Dimension label
    private var currentDimensionLabel: String {
        "384-dim"
    }

    private var estimatedMemoryUsage: String {
        // Float32 per dimension (384) + ~500 bytes metadata per chunk
        let bytesPerChunk = (384 * 4) + 500
        let totalBytes = bytesPerChunk * document.totalChunks
        return formatBytes(totalBytes)
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        } else {
            return String(format: "%.2f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }

    private func formatNumber(_ number: Int) -> String {
        if number < 1000 {
            return "\(number)"
        } else if number < 1_000_000 {
            return String(format: "%.1fK", Double(number) / 1000.0)
        } else {
            return String(format: "%.2fM", Double(number) / 1_000_000.0)
        }
    }

    private func contentDensity(_ metadata: ProcessingMetadata) -> Double {
        guard metadata.totalCharacters > 0 else { return 0 }
        return Double(metadata.totalWords) / Double(metadata.totalCharacters) * 100
    }

    private func averageWords(_ metadata: ProcessingMetadata) -> Int {
        return metadata.chunkStats.averageChars / 5 // Rough estimate: 5 chars per word
    }

    private func extractionMethod(_ metadata: ProcessingMetadata) -> String {
        let usedOCR = (metadata.ocrPagesCount ?? 0) > 0
        switch document.contentType {
        case .pdf:
            return usedOCR ? "PDFKit + Vision OCR" : "PDFKit native"
        case .image, .png, .jpeg, .heic, .tiff, .gif:
            return "Vision OCR"
        case .audio, .video, .m4a, .mp3, .wav, .mp4, .mov:
            return "Speech transcription"
        default:
            return usedOCR ? "File text + Vision OCR" : "File text"
        }
    }

    private func throughputRate(_ metadata: ProcessingMetadata) -> String {
        let chunksPerSecond = Double(document.totalChunks) / metadata.totalProcessingTimeSeconds
        return String(format: "%.1f chunks/sec", chunksPerSecond)
    }

    private func iconName(for type: DocumentType) -> String {
        switch type {
        case .pdf: return "doc.fill"
        case .text: return "doc.text.fill"
        case .markdown: return "doc.richtext.fill"
        case .rtf: return "doc.richtext.fill"
        case .png, .jpeg, .heic, .tiff, .gif, .image: return "photo.fill"
        case .swift: return "swift"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .javascript, .typescript: return "curlybraces"
        case .java, .cpp, .c, .objc, .go, .rust, .ruby, .php: return "chevron.left.forwardslash.chevron.right"
        case .html, .css, .xml: return "chevron.left.forwardslash.chevron.right"
        case .json, .yaml: return "curlybraces.square.fill"
        case .sql: return "cylinder.fill"
        case .shell, .code: return "terminal.fill"
        case .word: return "doc.text.fill"
        case .excel: return "tablecells.fill"
        case .powerpoint: return "rectangle.3.group.fill"
        case .pages: return "doc.text.fill"
        case .numbers: return "tablecells.fill"
        case .keynote: return "rectangle.3.group.fill"
        case .csv: return "tablecells.fill"
        case .audio, .m4a, .mp3, .wav: return "waveform"
        case .video, .mp4, .mov: return "video.fill"
        case .unknown: return "doc.questionmark"
        }
    }
}

struct DetailRow: View {
    let icon: String
    let label: String
    let value: String
    var highlight: Bool = false

    var body: some View {
        HStack {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(Color.accentColor)

            Text(label)
                .foregroundStyle(DSColors.secondaryText)

            Spacer()

            Text(value)
                .fontWeight(highlight ? .semibold : .regular)
                .foregroundStyle(highlight ? Color.accentColor : .primary)
        }
        .font(.subheadline)
    }
}

// MARK: - Document Detail Card Components

private struct DocumentDetailCardView<Content: View>: View {
    let icon: String?
    let title: String
    let caption: String?
    let content: Content

    init(icon: String? = nil, title: String, caption: String? = nil, @ViewBuilder content: () -> Content) {
        self.icon = icon
        self.title = title
        self.caption = caption
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            if icon != nil || !title.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: DSSpacing.sm) {
                    if let icon {
                        Image(systemName: icon)
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(Color.accentColor)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .frame(minWidth: 20)
                    }
                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        Text(title)
                            .font(.footnote)
                            // Read as written: the capitals are only drawn, and VoiceOver was given
                            // "OPENINTELLIGENCE-PRODUCT-GUIDE.MD" for a file's name (5.7).
                            .accessibilityLabel(title)
                        if let caption, !caption.isEmpty {
                            Text(caption)
                                .font(.caption)
                                .foregroundStyle(DSColors.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            content
        }
        .padding(DSSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(DSColors.surface)
                .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 4)
        )
    }
}

private struct QuickStatView: View {
    let icon: String
    let value: String
    let label: String
    let color: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The icon over the figure and its name, and at accessibility sizes the icon beside them (5.7).
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize
        let outer = isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .center, spacing: DSSpacing.md)) : AnyLayout(VStackLayout(spacing: DSSpacing.xs))
        let inner = isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs)) : AnyLayout(VStackLayout(spacing: DSSpacing.xs))
        return outer {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            inner {
                Text(value)
                    .font(.title3)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(DSColors.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: isAccessibilitySize ? .leading : .center)
        .accessibilityElement(children: .combine)
    }
}

private struct VectorMetricRow: View {
    let icon: String
    let label: String
    let value: String
    let detail: String
    var valueColor: Color = .primary

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
                .font(.title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(label)
                    .font(.subheadline)
                Text(value)
                    .font(.headline)
                    .foregroundStyle(valueColor)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(DSColors.secondaryText)
            }
            Spacer()
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

private struct ContentMetricRow: View {
    let icon: String
    let iconColor: Color
    let label: String
    let value: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
                .font(.title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(label)
                    .font(.subheadline)
                Text(value)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(DSColors.secondaryText)
            }
            Spacer()
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

private struct ChunkMetricRow: View {
    let icon: String
    let label: String
    let value: String
    let badge: String?

    var body: some View {
        HStack(spacing: DSSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
                .font(.title3)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(label)
                    .font(.subheadline)
                Text(value)
                    .font(.headline)
            }

            Spacer()

            if let badge {
                Text(badge)
                    .font(.caption)
                    .padding(.horizontal, DSSpacing.sm)
                    .padding(.vertical, DSSpacing.xxs)
                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

private struct PerformanceRow: View {
    let icon: String
    let iconColor: Color
    let label: String
    let time: TimeInterval
    let detail: String
    var highlight: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
                .font(.title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(label)
                    .font(.subheadline)
                    .fontWeight(highlight ? .semibold : .regular)
                Text(String(format: "%.3f s", time))
                    .font(highlight ? .title3 : .headline)
                    .fontWeight(highlight ? .bold : .regular)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(DSColors.secondaryText)
            }
            Spacer()
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

private struct TechnicalRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(DSColors.secondaryText)
            Spacer()
            Text(value)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

// MARK: - Content Tag Pill

private struct ContentTagPill: View {
    let tag: String
    let colorIndex: Int

    /// Gradient colors for tag backgrounds based on index
    private var tagBackgroundColor: Color {
        Color.accentColor.opacity(0.15)
    }

    private var tagTextColor: Color {
        Color.accentColor
    }

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            Image(systemName: "tag.fill")
                .scaledFont(size: 12)
                .foregroundStyle(DSColors.readable(tagTextColor))
            Text(tag)
                .scaledFont(size: 12, weight: .medium)
                // The word in the label color, the tag's color in the icon and the tint (5.7).
                .foregroundStyle(DSColors.primaryText)
        }
        .padding(.horizontal, DSSpacing.sm)
        .padding(.vertical, DSSpacing.xs)
        .background(
            Capsule()
                .fill(tagBackgroundColor)
        )
    }
}

// MARK: - Flow Layout (wrapping horizontal layout)

/// A layout that arranges views horizontally, wrapping to next line when needed
/// Shared across the app for keyword tags, badges, etc.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = flowLayout(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = flowLayout(proposal: proposal, subviews: subviews)
        for (index, placement) in result.placements.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + placement.x, y: bounds.minY + placement.y),
                proposal: ProposedViewSize(placement.size)
            )
        }
    }

    private struct Placement {
        let x: CGFloat
        let y: CGFloat
        let size: CGSize
    }

    private struct FlowResult {
        let size: CGSize
        let placements: [Placement]
    }

    private func flowLayout(proposal: ProposedViewSize, subviews: Subviews) -> FlowResult {
        let maxWidth = proposal.width ?? .infinity
        var placements: [Placement] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            // A subview wider than the row on its own is offered the row's width, so its text wraps instead of running
            // past the edge, which a tag did at the larger text sizes (5.7).
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width <= maxWidth ? ideal : subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))

            // Check if we need to wrap to next line
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }

            placements.append(Placement(x: currentX, y: currentY, size: size))

            rowHeight = max(rowHeight, size.height)
            totalWidth = max(totalWidth, currentX + size.width)
            currentX += size.width + spacing
        }

        totalHeight = currentY + rowHeight

        return FlowResult(
            size: CGSize(width: totalWidth, height: totalHeight),
            placements: placements
        )
    }
}

#Preview {
    NavigationStack {
        DocumentDetailsView(
            document: Document(
                filename: "Sample Document.pdf",
                fileURL: URL(fileURLWithPath: "/tmp/sample.pdf"),
                contentType: .pdf,
                totalChunks: 42
            ),
            embeddingProviderId: "coreml_sentence_embedding"
        )
    }
}
