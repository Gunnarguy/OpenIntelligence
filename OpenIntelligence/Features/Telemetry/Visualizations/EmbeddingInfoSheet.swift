//
//  EmbeddingInfoSheet.swift
//  OpenIntelligence
//
//  Moved from VisualizationsView.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import Charts
import Foundation
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

// MARK: - Info Sheet

struct EmbeddingInfoSheet: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject private var settings: SettingsStore

    /// Human-readable name for the active embedding method
    private var embeddingMethodName: String {
        switch settings.defaultEmbeddingProvider {
        case "coreml_sentence_embedding":
            return "Granite Embeddings (Core ML)"
        case "coreai_sentence_embedding":
            return "Core AI Embeddings"
        case "nl_contextual_embedding":
            return "NLContextualEmbedding"
        case "nl_embedding":
            return "NLEmbedding (Legacy)"
        case "apple_fm_embed":
            return "Apple Foundation Model"
        default:
            return "Granite Embeddings (Core ML)"
        }
    }

    /// Description of the current embedding method
    private var embeddingMethodDescription: String {
        switch settings.defaultEmbeddingProvider {
        case "coreml_sentence_embedding":
            return "IBM granite-embedding-small-english-r2 via Core ML. 384D vectors from its CLS token, normalized. Core ML picks the Neural Engine, GPU or CPU on each device."
        case "coreai_sentence_embedding":
            return "Core AI copy of all-MiniLM-L6-v2, retired in 5.8; libraries built with it are rebuilt with Granite on Core ML."
        case "nl_contextual_embedding":
            return "NLContextualEmbedding (BERT-based) produces 512D context-aware vectors. 'Bank' near 'river' ≠ 'bank' near 'money'."
        case "nl_embedding":
            return "NLEmbedding word vectors (512D) averaged per chunk. Fast but loses word order and context nuance."
        case "apple_fm_embed":
            return "The app has no embeddings from Apple's Foundation Models. It uses Granite (384D) on this device."
        default:
            return "IBM granite-embedding-small-english-r2 via Core ML. 384D vectors from its CLS token, normalized. Core ML picks the Neural Engine, GPU or CPU on each device."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.lg) {
                    VisualizationInfoSection(title: "What are Embeddings?") {
                        HStack(spacing: DSSpacing.sm) {
                            Image(systemName: "brain.head.profile")
                                .foregroundStyle(DSColors.accent)
                            Text("Each chunk becomes a list of numbers. Chunks about the same thing get similar numbers, even when they use different words.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VisualizationInfoSection(title: "Current Method: \(embeddingMethodName)") {
                        HStack(spacing: DSSpacing.sm) {
                            Image(systemName: "cpu.fill")
                                .foregroundStyle(.orange)
                            Text(embeddingMethodDescription)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VisualizationInfoSection(title: "Projection Methods") {
                        HStack(spacing: DSSpacing.sm) {
                            Image(systemName: "chart.xyaxis.line")
                                .foregroundStyle(.green)
                            Text("PCA, t-SNE and UMAP reduce those numbers to a point in 3D, so similar chunks sit close together.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VisualizationInfoSection(title: "The Atlas") {
                        HStack(spacing: DSSpacing.sm) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(.orange)
                            Text("The Atlas opens this map full screen, where you can turn it. The scene also zooms with a pinch, and the chart doesn't.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(DSSpacing.lg)
            }
            .navigationTitle("Embedding Space")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

struct VisualizationInfoSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            Text(title)
                .font(.headline)
                .foregroundStyle(DSColors.accent)

            content()
        }
        .padding(DSSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(DSColors.accent.opacity(0.1))
        )
    }
}
