//
//  GlossaryView.swift
//  OpenIntelligence
//
//  The index of every word the app uses, in both registers.
//
//  This screen is not the primary way anyone reads a definition. Each term is tappable
//  where it already appears, which is where the question actually occurs. This exists for
//  the other case: someone who read a word an hour ago, cannot remember which screen it
//  was on, and wants to look it up by name.
//
//  It shares `Glossary` with every popover in the app, so there is one definition of each
//  word rather than one per surface. `HowItWorksView` is the narrative companion to this
//  screen and deliberately is not a copy of it: that one explains the pipeline in order,
//  this one explains individual words out of order.
//

import SwiftUI

struct GlossaryView: View {
    @State private var query = ""
    /// Technical Details, read only: the switch is on the General page (2026-11-16).
    @AppStorage(GlossaryPreference.technicalDetailKey) private var showsTechnical = false

    /// Which term's sheet is open, if any. `.sheet(item:)` rather than `NavigationLink(value:)`.
    ///
    /// This screen was pushing `GlossaryTermDetail` via `NavigationLink(value: term.id)` plus
    /// `.navigationDestination(for: GlossaryTermID.self)`, on the same `List` that also carries
    /// `.searchable(text:)`. That combination is a known SwiftUI collision — both modifiers
    /// install machinery on the surrounding navigation controller — and moving the destination
    /// registration to a parent `Group` (tried first, 2026-08-22) did not fix it: reported on
    /// device as a push that animates but shows no new content, where the *first* subsequent back
    /// tap is what actually reveals the term detail, and the second back tap is what a single
    /// correct pop should have done. That is a transition one step behind the real navigation
    /// stack, not a destination-registration problem, so no amount of moving where
    /// `.navigationDestination` is declared was going to fix it.
    ///
    /// Every other place in the app that opens a definition — `GlossaryInfoButton`, used from
    /// `HowItWorksView` and every Settings hardware row — already does this via
    /// `.sheet(item:)` presenting `GlossaryTermSheet`, and none of those are reported broken.
    /// Switching this screen to the same mechanism removes the collision rather than trying to
    /// out-maneuver it, and costs nothing: `GlossaryTermSheet` has its own isolated
    /// `NavigationStack`, so "Related" term taps inside it still push correctly, independent of
    /// this screen's `.searchable`.
    @State private var presentedTerm: GlossaryTermID?

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var results: [GlossaryTerm] {
        Glossary.search(trimmed)
    }

    // `.navigationDestination(for:)` sits on this wrapper rather than directly on the `List`
    // below, and the reason is `.searchable`. Both modifiers attach machinery to the surrounding
    // navigation controller — `.searchable` installs a `UISearchController` on it, and
    // `.navigationDestination` installs a destination provider on it — and putting both on the
    // exact same view is a known collision point: a push fired by `NavigationLink(value:)` from
    // inside a searchable list can fail to resolve cleanly against a destination registered on
    // that same list, so the transition animates but does not land on new content, and the stack
    // is left in a state a subsequent pop does not recover from correctly. Declaring
    // `.navigationDestination` one level up, on a plain `Group` the search controller has no
    // reason to touch, removes the collision regardless of the exact mechanism.
    var body: some View {
        List {
            if trimmed.isEmpty {
                Section {
                    intro
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                ForEach(GlossarySection.allCases) { section in
                    Section {
                        ForEach(Glossary.terms(in: section)) { term in
                            row(term)
                        }
                    } header: {
                        Label(section.title, systemImage: section.icon)
                    }
                }
            } else {
                Section {
                    ForEach(results) { term in
                        row(term)
                    }
                } header: {
                    Text("\(results.count) \(results.count == 1 ? "term" : "terms")")
                        .monospacedDigit()
                }
            }
        }
        .searchable(text: $query, prompt: "Search these words")
        .navigationTitle("Plain English")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if !trimmed.isEmpty, results.isEmpty {
                ContentUnavailableView.search(text: trimmed)
            }
        }
        .sheet(item: $presentedTerm) { id in
            GlossaryTermSheet(startingTerm: id)
        }
    }

    /// Says what the screen is, and whether the technical version shows.
    ///
    /// This held a switch of its own, "Always show the technical version", stored apart from Technical Details: two
    /// technical switches in Settings (2026-11-16 review). The one switch is Technical Details on the General page;
    /// this line says which way it is set and where it is.
    private var intro: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            Text("The words this app puts on screen, each explained twice. The plain version comes first, with the technical one underneath.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Label(
                showsTechnical
                    ? "Technical Details is on, so every definition opens with its technical version."
                    : "Turn on Technical Details in General to open every definition's technical version.",
                systemImage: "chevron.left.forwardslash.chevron.right"
            )
            .font(.caption)
            .foregroundStyle(DSColors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DSSpacing.lg)
    }

    private func row(_ term: GlossaryTerm) -> some View {
        Button {
            DSHaptics.light()
            presentedTerm = term.id
        } label: {
            HStack(alignment: .top, spacing: DSSpacing.md) {
                Image(systemName: term.icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(DSColors.accent)
                    .frame(width: 22)
                    .padding(.top, DSSpacing.xxs)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    Text(term.term)
                        .font(.body.weight(.medium))
                    // One line of the plain register, so the list is scannable without
                    // opening anything. The full definition and the technical register
                    // are both one tap away.
                    Text(term.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.vertical, DSSpacing.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(term.term)
        .accessibilityHint(term.plain)
    }
}

#Preview {
    NavigationStack {
        GlossaryView()
    }
}
