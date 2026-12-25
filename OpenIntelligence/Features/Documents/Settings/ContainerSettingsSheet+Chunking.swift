//
//  ContainerSettingsSheet+Chunking.swift
//  OpenIntelligence
//
//  Part of ContainerSettingsSheet, moved from ContainerSettingsSheet+Sections.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import NaturalLanguage
import SwiftUI

extension ContainerSettingsSheet {
    // MARK: - Chunking Section

    @ViewBuilder
    var chunkingSection: some View {
        Section(header: Text("Splitting into passages")) {
            // Corrected 2026-11-08 (claim audit): import splits with `SemanticChunker.chunkText`, at headings, tables,
            // sentence ends and ten English transition phrases. The embedding-boundary path (`chunkTextAsync`,
            // `detectEmbeddingBoundaries`) has no caller outside tests, so "embedding-based boundary detection" and
            // "cosine similarity drops" described code that never runs. Late chunking is not implemented either.
            Text("Documents are split at section headings, tables and sentence ends, close to a target size. Prose is also split before a short list of English transition phrases, such as \"However,\".")
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle(isOn: $autoAdaptDimension) {
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    Text("Auto Intelligence")
                    // Corrected 2026-12-24: the pre-scan (`prescanChunkingPlan`) picks the style, which sets the smallest
                    // chunk and the topic splitting. Every size and overlap it plans is over the limits import cuts to,
                    // so neither ever varied by file. A table is kept whole a little past `safeMaxSize`.
                    Text("Picks a splitting style from the start of each file you add. Chunks aim for at most \(SemanticChunker.ChunkingConfig.maxTargetSize) words, repeat up to \(SemanticChunker.ChunkingConfig.maxOverlap), and, tables aside, are never longer than \(SemanticChunker.ChunkingConfig.safeMaxSize).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if autoAdaptDimension {
                if let lastSelfTuneSummary {
                    // Saving a change here stamps this too, so it isn't always the app's own tuning.
                    Label("Settings last changed: \(lastSelfTuneSummary)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Label("Picks a style from each file you add. It never rebuilds the library on its own.", systemImage: "wand.and.stars")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            } else {
                Label("Manual mode: You control all chunking settings below", systemImage: "slider.horizontal.3")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // The library's analysis, the tuning notes and the acceleration card are for Technical Details (5.8 premium
            // pass): they name chunk counts, vDSP and a matrix batch size, and a person can change none of them here.
            if autoAdaptDimension, settings.showTechnicalDetails {
                // Live Corpus Intelligence Panel
                if let report = activeIntelligenceReport {
                    corpusIntelligenceCard(report: report)
                }

                SettingHelpCallout(
                    icon: "wand.and.stars",
                    title: "Auto-tuning active",
                    description: "Auto Intelligence picks the splitting style. Turn it off to pick the style, size and overlap yourself.",
                    bullets: activeIntelligenceReport?.chunking.rationales ?? [
                        "Current: \(chunkingStrategy.capitalized) strategy",
                        "Window: up to \(SemanticChunker.ChunkingConfig.maxTargetSize) words, Overlap: up to \(SemanticChunker.ChunkingConfig.maxOverlap) words",
                    ],
                    accent: .accentColor
                )

                // Silicon-Native optimization info
                siliconNativeChunkingInfo
            } else if !autoAdaptDimension {
                // Says plainly that this section is optional, because the failure mode here is a user
                // changing it, getting worse retrieval, and concluding the app is bad.
                //
                // Corrected 2026-12-24: it said that left alone the app uses smaller chunks for code. Auto Intelligence's
                // plan replaces the per-type presets of `ChunkingConfig.recommended(for:)`, and every plan ends at
                // `maxTargetSize`, so what it picks per file is the style. A style set here is used for every file.
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.caption)
                        Text("Advanced. You don't need to change this")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.orange)

                    Text("Auto Intelligence picks a splitting style from the text of each file you add. What you set here is used for every file in this library instead, which usually makes results worse rather than better. Changing it offers to re-chunk and re-index every document in the library.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(DSSpacing.sm)
                .background(Color.orange.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
                .padding(.bottom, DSSpacing.xs)
                .accessibilityElement(children: .combine)

                // Strategy picker
                VStack(alignment: .leading, spacing: DSSpacing.sm) {
                    Text("Strategy")
                        .font(.subheadline.weight(.semibold))

                    Picker("Strategy", selection: $chunkingStrategy) {
                        Text("Balanced").tag("balanced")
                        Text("Dense Precision").tag("densePrecision")
                        Text("Elastic").tag("elastic")
                    }
                    .pickerStyle(.segmented)

                    Text(chunkingStrategyDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, DSSpacing.xs)

                // Word window slider
                VStack(alignment: .leading, spacing: DSSpacing.sm) {
                    HStack {
                        Text("Target Words per Chunk")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(targetWordWindow)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                    }

                    // Bounded by the ceiling the pipeline enforces, read from the same constant
                    // `DocumentProcessor` clamps to. This ran to 600 while ingestion applied
                    // `min(value, 260)`, so more than half the track did nothing and the app
                    // reported a setting it was discarding.
                    Slider(value: Binding(
                        get: { Double(targetWordWindow) },
                        set: { targetWordWindow = Int($0) }
                    ),
                    in: Double(SemanticChunker.ChunkingConfig.minTargetSize)
                        ... Double(SemanticChunker.ChunkingConfig.maxTargetSize),
                    step: 20)
                    .accessibilityLabel("Target Words per Chunk")
                    .accessibilityValue("\(targetWordWindow) words")

                    // Corrected 2026-11-18: the target stops at `maxTargetSize` (260), and the chunker cuts every chunk
                    // at `safeMaxSize` (310) words (`SemanticChunker+Chunking.swift:412`), which with the ~30-word
                    // prefix is what the embedding model can take. The old line called 260 the model's limit.
                    Text("Smaller = more precise matches, larger = more context per chunk. The target goes up to \(SemanticChunker.ChunkingConfig.maxTargetSize) words, and, tables aside, no chunk is longer than \(SemanticChunker.ChunkingConfig.safeMaxSize), which leaves room for the short label the embedding model reads with each one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, DSSpacing.xs)

                // Overlap slider
                VStack(alignment: .leading, spacing: DSSpacing.sm) {
                    HStack {
                        Text("Overlap Words")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(overlapWords)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                    }

                    // Same reason as the target slider: this ran to 200 against an enforced
                    // `min(value, 50)`.
                    Slider(value: Binding(
                        get: { Double(overlapWords) },
                        set: { overlapWords = Int($0) }
                    ),
                    in: 0 ... Double(SemanticChunker.ChunkingConfig.maxOverlap),
                    step: 5)
                    .accessibilityLabel("Overlap Words")
                    .accessibilityValue("\(overlapWords) words")

                    Text("How many words to repeat between chunks. More overlap = better context continuity, but more storage.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, DSSpacing.xs)

                // Visual preview
                ChunkingPreview(targetWords: targetWordWindow, overlap: overlapWords)
            }
        }
    }

    /// What each strategy actually does.
    ///
    /// Two of these were wrong. "elastic" claimed "embedding similarity", and
    /// `SemanticChunker.embeddingService` is declared at line 67 and assigned nowhere in the
    /// repository, so `detectEmbeddingBoundaries` returns an empty array at its own guard on
    /// every path; the chunker logs "Embedding service unavailable - using linguistic boundaries
    /// only" and `detectTopicBoundaries` is ten hardcoded English phrases. The default promised a
    /// "280-400 word target" that `DocumentProcessor` clamps to `maxTargetSize`, making the whole
    /// range unreachable. The target is read from the constant now so it cannot drift again.
    ///
    /// 2026-11-18: each now says the sliders set its size and overlap. `DocumentProcessor+Import.swift:407-424` takes the
    /// target and overlap from the library's override (the sliders) whenever one exists, and the maximum is always
    /// `safeMaxSize`, so a strategy's own size and overlap never apply; it keeps the minimum chunk and the splitting
    /// rules. Elastic's text said it "sizes chunks", and the default named a fixed 260/50.
    private var chunkingStrategyDescription: String {
        switch chunkingStrategy {
        case "densePrecision":
            return "A smaller minimum chunk, with topic splitting on and structure kept, for code, formulas or dense technical content. The sliders below set its size and overlap."
        case "elastic":
            return "A larger minimum chunk, split at paragraph and section boundaries using Apple's sentence detection plus a fixed list of ten English transition phrases. It doesn't compare meaning between sentences, so the boundaries it finds are structural rather than semantic, and the phrase list is English only. The sliders below set its size and overlap."
        default:
            return "The minimum chunk and splitting rules picked for each file's type. The sliders below set its size and overlap, up to \(SemanticChunker.ChunkingConfig.maxTargetSize) and \(SemanticChunker.ChunkingConfig.maxOverlap) words."
        }
    }

}
