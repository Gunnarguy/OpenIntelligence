import SwiftUI

struct SemanticSearchView: View {
    @ObservedObject var ragService: RAGService
    @ObservedObject var containerService: ContainerService

    /// Text to search for as the screen opens: a search Siri handed over (5.7).
    var initialQuery: String = ""

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: SettingsStore
    @State private var query: String = ""
    @State private var results: [RetrievedChunk] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var topK: Double = 6
    @State private var minSimilarity: Double = 0.35
    @State private var enforceThreshold = true
    @FocusState private var isQueryFocused: Bool

    var body: some View {
        NavigationStack {
            content
                .onAppear {
                    let handedOver = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !handedOver.isEmpty, query.isEmpty else { return }
                    query = handedOver
                    performSearch()
                }
                // Another search from Siri while this screen is open runs here.
                .onChange(of: initialQuery) { _, newQuery in
                    let handedOver = newQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !handedOver.isEmpty else { return }
                    query = handedOver
                    performSearch()
                }
                // The strip below changes the library: the passages on screen were the last one's.
                .onChange(of: containerService.activeContainerId) { _, _ in
                    let hadSearched = isSearching || !results.isEmpty || errorMessage != nil
                    results = []
                    errorMessage = nil
                    isSearching = false
                    if hadSearched { performSearch() }
                }
                .navigationTitle("Semantic Search")
                // Inline, as every other sheet and page (5.8 premium pass).
                .iOSNavigationBarInline()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .macSheetFrame(width: 600, height: 720)
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: DSSpacing.lg) {
                ContainerPickerStrip(containerService: containerService)

                querySection
                tuningSection
                statusSection
                resultsSection
            }
            .padding(DSSpacing.lg)
        }
        .background(DSColors.background.ignoresSafeArea())
    }

    private var querySection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            SectionHeader(icon: "magnifyingglass", title: "Search")
            TextField("Ask about your documents", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($isQueryFocused)
                .submitLabel(.search)
                .onSubmit { performSearch() }
            Button(action: performSearch) {
                HStack {
                    if isSearching {
                        ProgressView().progressViewStyle(.circular)
                    }
                    Text(isSearching ? "Searching" : "Run Search")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSearching)
        }
        .padding(DSSpacing.lg)
        .background(cardBackground)
    }

    private var tuningSection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            SectionHeader(icon: "slider.horizontal.3", title: "Tuning")
            Stepper(value: $topK, in: 1 ... 12, step: 1) {
                Text("Top results: \(Int(topK))")
                    .font(DSTypography.body)
                    .monospacedDigit()
            }
            Toggle(isOn: $enforceThreshold) {
                Text("Apply minimum similarity")
                    .font(DSTypography.body)
            }
            if enforceThreshold {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Slider(value: $minSimilarity, in: 0.2 ... 0.8, step: 0.05)
                        .accessibilityLabel("Minimum similarity")
                        .accessibilityValue(similarityLabel(minSimilarity))
                    Text("Threshold: \(similarityLabel(minSimilarity))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(DSSpacing.lg)
        .background(cardBackground)
    }

    private var statusSection: some View {
        Group {
            // The library's embedding model, with Technical Details on (5.8 premium pass): a person can't change it here.
            if settings.showTechnicalDetails, let container = containerService.activeContainer {
                // A Core AI library is MiniLM too (5.7). It fell to the last branch and read "NLEmbedding (512D)",
                // the label of a different model with a different vector size, on every Mac with macOS 27, where
                // Core AI is the default. The Core ML badge read "ANE": Core ML picks the chip, and runs on the CPU
                // in the Simulator and in a background import without the GPU.
                let isCoreML = container.embeddingProviderId == "coreml_sentence_embedding"
                let isCoreAI = container.embeddingProviderId == "coreai_sentence_embedding"
                let isMiniLM = isCoreML || isCoreAI
                let isContextual = container.embeddingProviderId == "nl_contextual_embedding"
                HStack(spacing: DSSpacing.sm) {
                    Image(systemName: isMiniLM ? "cpu.fill" : (isContextual ? "sparkles" : "brain.head.profile"))
                        .foregroundStyle(Color.accentColor)
                    Text(isMiniLM ? "Granite small r2 (384D)" : (isContextual ? "Contextual (512D)" : "NLEmbedding (512D)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isMiniLM {
                        Text(isCoreAI ? "Core AI" : "Core ML")
                            .font(DSTypography.chip)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, DSSpacing.xs)
                            .padding(.vertical, DSSpacing.xxs)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    } else if isContextual {
                        Text("Contextual")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, DSSpacing.xs)
                            .padding(.vertical, DSSpacing.xxs)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    }
                }
                .padding(.horizontal, DSSpacing.lg)
            }

            if isSearching {
                StatusBanner(
                    icon: "hourglass", color: Color.secondary,
                    // `semanticSearch` compares vectors only: no keyword search, fusion or reranker.
                    message: "Searching by meaning across \(scopedDocuments.count) document\(scopedDocuments.count == 1 ? "" : "s")…"
                )
            } else if let message = errorMessage {
                StatusBanner(
                    icon: "exclamationmark.triangle.fill", color: .orange,
                    message: message
                )
            } else if results.isEmpty {
                let hint = scopedDocuments.isEmpty
                    ? "Add documents to \(activeContainerName) before running semantic search."
                    : "Enter a question to find the passages closest to it in meaning."
                StatusBanner(icon: "lightbulb.fill", color: .accentColor, message: hint)
            }
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            if !results.isEmpty {
                Text("Results")
                    .font(DSTypography.title)
                LazyVStack(spacing: DSSpacing.md) {
                    ForEach(Array(results.enumerated()), id: \.element.chunk.id) { index, chunk in
                        SemanticResultCard(
                            chunk: chunk,
                            position: index + 1
                        )
                    }
                }
            }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
            .fill(DSColors.surface)
            .shadow(color: .black.opacity(0.04), radius: DSSpacing.sm, x: 0, y: DSSpacing.xs)
    }

    private var scopedDocuments: [Document] {
        let activeId = containerService.activeContainerId
        let defaultId = containerService.containers.first?.id
        return ragService.documents.filter { doc in
            if let cid = doc.containerId {
                return cid == activeId
            } else {
                return activeId == defaultId
            }
        }
    }

    private var activeContainerName: String {
        containerService.containers.first(where: { $0.id == containerService.activeContainerId })?.name ?? "Current Library"
    }

    private func similarityLabel(_ value: Double) -> String {
        let percent = Int((value * 100).rounded())
        return "\(percent)%"
    }

    private func performSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Enter a query before searching."
            return
        }
        guard !scopedDocuments.isEmpty else {
            errorMessage = "Add documents to the active library before searching."
            return
        }

        isSearching = true
        errorMessage = nil
        isQueryFocused = false

        let selectedTopK = max(1, Int(topK))
        let threshold = enforceThreshold ? Float(minSimilarity) : nil
        // A search still running when the library changes is dropped: its passages belong to the library it began in.
        let searchedLibrary = containerService.activeContainerId

        Task {
            do {
                let chunks = try await ragService.semanticSearch(
                    query: trimmed,
                    topK: selectedTopK,
                    minSimilarity: threshold
                )
                await MainActor.run {
                    guard containerService.activeContainerId == searchedLibrary else { return }
                    self.results = chunks
                    self.isSearching = false
                    if chunks.isEmpty {
                        self.errorMessage = enforceThreshold
                            ? "No passage is close enough in meaning. Ask it another way, or lower the minimum similarity."
                            : "No passages found. Ask it another way."
                    }
                }
            } catch {
                await MainActor.run {
                    guard containerService.activeContainerId == searchedLibrary else { return }
                    self.results = []
                    self.isSearching = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}

private struct SemanticResultCard: View {
    let chunk: RetrievedChunk
    let position: Int

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            header
            snippet
            metadata
        }
        .padding(DSSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(DSColors.surface)
                .shadow(color: .black.opacity(0.04), radius: DSSpacing.sm, x: 0, y: DSSpacing.xs)
        )
    }

    private var header: some View {
        HStack {
            Text("#\(position)")
                .font(.caption)
                .padding(.horizontal, DSSpacing.sm)
                .padding(.vertical, DSSpacing.xs)
                .background(Capsule().fill(DSColors.accent.opacity(0.15)))
                .foregroundStyle(DSColors.accent)
            Spacer()
            Text(similarityText)
                .font(.caption)
                .foregroundStyle(.primary)
        }
    }

    private var snippet: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(chunk.sourceDocument)
                .font(.subheadline)
                .fontWeight(.semibold)
            if let page = chunk.pageNumber {
                Text("Page \(page)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(chunk.chunk.content.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(DSTypography.body)
                .foregroundStyle(.primary)
                // The whole passage, up to 260 words, never cut off at six lines (5.8 premium pass).
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var metadata: some View {
        HStack(spacing: DSSpacing.md) {
            Label("Chunk \(chunk.chunk.metadata.chunkIndex + 1)", systemImage: "number")
                .font(.caption)
                .foregroundStyle(.secondary)
            Label(similarityText, systemImage: "circle.grid.cross")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var similarityText: String {
        let percent = Int((chunk.similarityScore * 100).rounded())
        return "\(percent)% match"
    }
}

private struct StatusBanner: View {
    let icon: String
    let color: Color
    let message: String

    var body: some View {
        HStack(alignment: .center, spacing: DSSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(message)
                .font(DSTypography.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DSSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(DSColors.surface)
        )
    }
}

#Preview {
    SemanticSearchView(
        ragService: RAGService(),
        containerService: ContainerService()
    )
}
