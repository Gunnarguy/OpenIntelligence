//
//  VisualizationCards.swift
//  OpenIntelligence
//
//  Moved from AdaptiveVisualizationsView.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import Charts
import SceneKit
import SwiftUI
import TipKit

// MARK: - Supporting Views

struct QuickMetric: View {
    let icon: String
    let label: String
    let value: String
    var color: Color = .accentColor

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)

            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(value)
                    .font(.caption)
                    .fontWeight(.semibold)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DSSpacing.md)
        .padding(.vertical, DSSpacing.sm)
        .background(
            Capsule()
                .fill(color.opacity(0.1))
        )
    }
}

struct InsightCard: View {
    let insight: VisualizationInsight
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: DSSpacing.md) {
                ZStack {
                    Circle()
                        .fill(insight.color.opacity(0.15))
                        .frame(width: DSSpacing.tapTarget, height: DSSpacing.tapTarget)

                    Image(systemName: insight.icon)
                        .scaledFont(size: 18)
                        .foregroundStyle(insight.color)
                }

                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Text(insight.title)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)

                    Text(insight.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if !insight.metrics.isEmpty {
                    VStack(alignment: .trailing, spacing: DSSpacing.xxs) {
                        if let first = insight.metrics.first {
                            Text(first.value)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(DSColors.readable(insight.color))
                            Text(first.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(DSSpacing.lg)
            .background(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .fill(DSColors.surface)
            )
        }
        .buttonStyle(.plain)
    }
}

struct RecommendedViewCard: View {
    let view: LibraryVisualizationEngine.RecommendedView
    let isExpanded: Bool
    let onTap: () -> Void

    private var viewIcon: String {
        switch view.type {
        case .topicCloud: return "cloud.fill"
        case .embedding3D: return "cube.fill"
        case .retrievalFlow: return "arrow.triangle.branch"
        case .timelineView: return "calendar"
        case .contentBreakdown: return "chart.pie.fill"
        }
    }

    private var viewColor: Color {
        switch view.type {
        case .topicCloud: return DSColors.accent
        case .embedding3D: return DSColors.accent
        case .retrievalFlow: return .orange
        case .timelineView: return .green
        case .contentBreakdown: return .secondary
        }
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                HStack {
                    Image(systemName: viewIcon)
                        .font(.title3)
                        .foregroundStyle(viewColor)

                    Spacer()

                    if isExpanded {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }

                Text(view.title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)

                // Whole, never cut off with "..." (5.8 premium pass).
                Text(view.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Relevance bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(viewColor.opacity(0.2))
                            .frame(height: 4)

                        Capsule()
                            .fill(viewColor)
                            .frame(width: geo.size.width * CGFloat(view.relevanceScore), height: 4)
                    }
                }
                .frame(height: 4)
            }
            .padding(DSSpacing.lg)
            .background(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .fill(isExpanded ? viewColor.opacity(0.1) : DSColors.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                            .stroke(isExpanded ? viewColor.opacity(0.5) : Color.clear, lineWidth: 2)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

struct StatTile: View {
    let icon: String
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: DSSpacing.sm) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)

            // An inline figure (`DSTypography.figure`, 5.8 premium pass).
            Text(value)
                .font(DSTypography.figure)

            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(DSSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(DSColors.surface)
                .shadow(color: .black.opacity(0.04), radius: DSSpacing.sm, x: 0, y: DSSpacing.xs)
        )
    }
}
// MARK: - Atlas Components

struct AtlasStatPill: View {
    let icon: String
    let value: String
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            // Apple's minimum text size, where these were 8 to 10 points (5.8 premium pass).
            Image(systemName: icon)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                .foregroundStyle(color)

            Text(value)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize, weight: .bold, design: .rounded)
                .foregroundStyle(.white)

            Text(label)
                .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, DSSpacing.sm)
        .padding(.vertical, DSSpacing.xs)
        .background(
            Capsule()
                .fill(color.opacity(0.3))
        )
        .fixedSize() // Prevent wrapping
    }
}

struct AtlasToggleChip: View {
    let icon: String
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(DSAnimations.snappySpring) {
                isOn.toggle()
            }
        } label: {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: icon)
                    .scaledFont(size: SettingsStatusPanel.minimumTextSize)
                Text(label)
                    .font(.caption2)
            }
            .padding(.horizontal, DSSpacing.sm)
            .padding(.vertical, DSSpacing.xs)
            .background(
                Capsule().fill(isOn ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.1))
            )
            .foregroundStyle(isOn ? .white : .white.opacity(0.6))
        }
        // On or off showed only in the fill (2026-12-24).
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct CompactInsightCard: View {
    let insight: VisualizationInsight
    /// What a tap opens; nil for a card that opens nothing, which is then not a button.
    let onTap: (() -> Void)?

    var body: some View {
        if let onTap {
            Button(action: onTap) { card }
                .buttonStyle(.plain)
        } else {
            card
                .accessibilityElement(children: .combine)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.sm) {
                Image(systemName: insight.icon)
                    .scaledFont(size: 16)
                    .foregroundStyle(insight.color)

                Text(insight.title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(insight.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)

            if let metric = insight.metrics.first {
                HStack(spacing: DSSpacing.xs) {
                    Text(metric.value)
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .foregroundStyle(DSColors.readable(insight.color))
                    Text(metric.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 160)
        .padding(DSSpacing.md)
        // The app's card, without the colored edge only this card had (5.8 premium pass).
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(DSColors.surface)
                .shadow(color: .black.opacity(0.04), radius: DSSpacing.sm, x: 0, y: DSSpacing.xs)
        )
    }
}
