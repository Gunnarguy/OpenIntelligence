//
//  AcknowledgementsView.swift
//  OpenIntelligence
//

import SwiftUI

/// The models, packages and methods from other people in the app, each with its license text. Opened from About.
struct AcknowledgementsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.lg) {
                    if let acknowledgements = Acknowledgements.bundled {
                        ForEach(acknowledgements.groups) { group in
                            card(group, texts: acknowledgements.texts)
                        }
                    } else {
                        Text("The list couldn't be read. It's in the app's GitHub repository, in THIRD_PARTY_NOTICES.md.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(DSSpacing.lg)
            }
            .background(DSColors.background)
            .navigationTitle("Acknowledgements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityLabel("Close acknowledgements")
                }
            }
        }
        .macSheetFrame()
    }

    private func card(_ group: Acknowledgements.Group, texts: [String: String]) -> some View {
        SurfaceCard {
            SectionHeader(title: group.title)
            if let note = group.note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if group.items.count > 8 {
                FoldedDetails(title: "Show all \(group.items.count)") {
                    rows(group.items, texts: texts)
                }
            } else {
                rows(group.items, texts: texts)
            }
        }
    }

    private func rows(_ items: [Acknowledgements.Item], texts: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            ForEach(items) { item in
                NavigationLink {
                    AcknowledgementLicenseView(item: item, texts: texts)
                } label: {
                    HStack(spacing: DSSpacing.md) {
                        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                            Text(item.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(DSColors.primaryText)
                            Text(item.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let use = item.use {
                                Text(use)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: DSSpacing.tapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// One item's license, word for word, under the address of its source.
private struct AcknowledgementLicenseView: View {
    let item: Acknowledgements.Item
    let texts: [String: String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.md) {
                Text(item.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let url = URL(string: item.link) {
                    Link(item.link, destination: url)
                        .font(.caption)
                        .multilineTextAlignment(.leading)
                }
                ForEach(item.texts, id: \.text) { reference in
                    Text(reference.title)
                        .font(.headline)
                    Text(texts[reference.text] ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DSSpacing.lg)
        }
        .background(DSColors.background)
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    AcknowledgementsView()
}
