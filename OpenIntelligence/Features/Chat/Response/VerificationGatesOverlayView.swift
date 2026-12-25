import SwiftUI

/// A HUD overlay that shows an answer's steps, four in Standard and seven or eight in the deeper modes. They light up in
/// turn as the question is processed, and a step that reports a failure turns red. The app may still give the answer.
struct VerificationGatesOverlayView: View {
    let events: [ThinkingEvent]
    var qualityMode: RAGQualityMode? = nil

    enum GateStatus: Equatable {
        case pending
        case processing
        case passed
        /// The step's only events say it was skipped or is disabled in this mode (5.8): it did not run, so no tick.
        case skipped
        case failed(reason: String)
    }

    struct VerificationGate: Identifiable {
        let id: Int
        let title: String
        let kind: ThinkingEvent.Kind
        let secondaryKind: ThinkingEvent.Kind?
        var status: GateStatus = .pending
    }

    @State private var gates: [VerificationGate] = []

    private func initialGates() -> [VerificationGate] {
        let mode = qualityMode?.canonical ?? .standard
        switch mode {
        case .standard:
            return [
                VerificationGate(id: 1, title: "Intent Formulation", kind: .intentRoute, secondaryKind: .planning),
                VerificationGate(id: 2, title: "Scope Validation", kind: .retrieval, secondaryKind: .context),
                VerificationGate(id: 3, title: "Data Confidence", kind: .rrf, secondaryKind: .confidence),
                VerificationGate(id: 4, title: "Semantic Grounding", kind: .grounding, secondaryKind: .verification)
            ]
        case .deepThink:
            return [
                VerificationGate(id: 1, title: "Intent Formulation", kind: .intentRoute, secondaryKind: .planning),
                // Named for what lights it (5.8): Deep Think's search emits `.queryRewrite` ("Synonym expansion") and
                // runs no HyDE (`performFullRetrievalPipeline`: "HyDE disabled in Deep Think"); `.hyde` fires only on
                // Standard's path. It read "HyDE Generation" with a green tick on his iPhone on 2026-11-05.
                VerificationGate(id: 2, title: "Query Expansion", kind: .queryRewrite, secondaryKind: nil),
                VerificationGate(id: 3, title: "Vector & BM25", kind: .vectorSearch, secondaryKind: .bm25),
                VerificationGate(id: 4, title: "RRF Fusion", kind: .rrf, secondaryKind: nil),
                VerificationGate(id: 5, title: "MMR Diversity", kind: .mmr, secondaryKind: nil),
                VerificationGate(id: 6, title: "Compression", kind: .compression, secondaryKind: nil),
                VerificationGate(id: 7, title: "Semantic Grounding", kind: .grounding, secondaryKind: .verification),
                VerificationGate(id: 8, title: "Agentic Loop", kind: .iterative, secondaryKind: .agentic)
            ]
        case .maximum:
            return [
                VerificationGate(id: 1, title: "Intent Formulation", kind: .intentRoute, secondaryKind: .planning),
                // Maximum runs Deep Think's search, which has no HyDE step (5.8).
                VerificationGate(id: 2, title: "Query Expansion", kind: .queryRewrite, secondaryKind: nil),
                VerificationGate(id: 3, title: "Broad Retrieval", kind: .vectorSearch, secondaryKind: .bm25),
                VerificationGate(id: 4, title: "RRF Fusion", kind: .rrf, secondaryKind: nil),
                VerificationGate(id: 5, title: "MMR & Re-rank", kind: .mmr, secondaryKind: .rerank),
                VerificationGate(id: 6, title: "Semantic Grounding", kind: .grounding, secondaryKind: .verification),
                // A "Maximum Confidence" row stood here through 5.9 for events only Standard sends, so it never ran.
                VerificationGate(id: 7, title: "Agentic Policy", kind: .agentic, secondaryKind: .iterative)
            ]
        default:
            return [
                VerificationGate(id: 1, title: "Intent Formulation", kind: .intentRoute, secondaryKind: .planning),
                VerificationGate(id: 2, title: "Scope Validation", kind: .retrieval, secondaryKind: nil),
                VerificationGate(id: 3, title: "RRF Confidence", kind: .rrf, secondaryKind: nil),
                VerificationGate(id: 4, title: "Semantic Grounding", kind: .grounding, secondaryKind: .verification)
            ]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack {
                Image(systemName: "shield.checkerboard")
                    .foregroundStyle(DSColors.accent)
                    .symbolEffect(.pulse, options: .repeating)
                Text("Verification Pipeline")
                    .scaledFont(size: 11, weight: .bold, design: .monospaced)
                    .foregroundStyle(DSColors.primaryText)
                
                Spacer()
                
                if gates.contains(where: { if case .failed = $0.status { return true }; return false }) {
                    // Not "ABSTAINED" (2026-12-24): the app often goes on to give the answer.
                    Text("CHECK FAILED")
                        .scaledFont(size: 9, weight: .black, design: .monospaced)
                        .foregroundStyle(.white)
                        .padding(.horizontal, DSSpacing.xs)
                        .padding(.vertical, DSSpacing.xxs)
                        .background(Color.red.gradient)
                        .clipShape(RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous))
                        .transition(.blurReplace)
                }
            }
            .padding(.bottom, DSSpacing.xs)

            ForEach(gates) { gate in
                GateRowView(gate: gate)
            }
        }
        .padding(DSSpacing.md)
        .background(DSColors.surface.opacity(0.6))
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .stroke(DSColors.accent.opacity(0.3), lineWidth: 1)
        )
        .onChange(of: events.count) { _, _ in
            updateGateStatuses()
        }
        .onChange(of: qualityMode) { _, _ in
            self.gates = initialGates()
            updateGateStatuses()
        }
        .onAppear {
            if gates.isEmpty {
                self.gates = initialGates()
            }
            updateGateStatuses()
        }
    }

    /// Whether an event's title says its step did not run.
    static func saysSkipped(_ title: String) -> Bool {
        title.localizedCaseInsensitiveContains("skipped") || title.localizedCaseInsensitiveContains("disabled")
    }

    /// Whether an event is one of a step's own. "Precision lookup" reports a quick look for an exact value before the
    /// search starts, under the checks' kind, and ticked "Semantic Grounding" before there was an answer (2026-12-24).
    static func belongs(_ event: ThinkingEvent, to gate: VerificationGate) -> Bool {
        guard event.kind == gate.kind || event.kind == gate.secondaryKind else { return false }
        return !(event.kind == .verification && event.title == "Precision lookup")
    }

    private func updateGateStatuses() {
        var newGates = gates
        var hasFailed = false
        
        for i in 0..<newGates.count {
            if hasFailed {
                newGates[i].status = .pending
                continue
            }
            
            let gate = newGates[i]
            
            if let index = events.firstIndex(where: { Self.belongs($0, to: gate) }) {
                // A step whose own event says it failed has failed (5.7): verification reports "Gates failed" and
                // names the gates, with no warning after it, and this read it as passed.
                if let failedOwn = events[index...].first(where: {
                    Self.belongs($0, to: gate)
                        && $0.title.localizedCaseInsensitiveContains("failed")
                }) {
                    newGates[i].status = .failed(reason: failedOwn.detail ?? failedOwn.title)
                    hasFailed = true
                    continue
                }
                // Determine if it failed: look ahead for warnings immediately following
                let subsequentEvents = events[index...]
                
                var nextGateIndex: Int? = nil
                for j in (i + 1)..<newGates.count {
                    if let idx = events.firstIndex(where: { Self.belongs($0, to: newGates[j]) }) {
                        nextGateIndex = idx
                        break
                    }
                }
                
                // If a subsequent gate was reached, this gate definitively passed
                if nextGateIndex != nil {
                    newGates[i].status = .passed
                } else {
                    // No subsequent gate reached yet. Check if a warning caused an abstention.
                    if let failureEvent = subsequentEvents.first(where: { $0.kind == .warning }) {
                        newGates[i].status = .failed(reason: failureEvent.title)
                        hasFailed = true
                    } else {
                        // Check if it's the very last event currently processing
                        if index == events.count - 1 {
                            newGates[i].status = .processing
                        } else {
                            newGates[i].status = .passed
                        }
                    }
                }
            } else {
                newGates[i].status = .pending
            }
        }
        
        // A passed step whose every event says it was skipped or is disabled did not run, so it gets no tick (5.8):
        // "Query expansion skipped" and "Compression skipped" showed green ticks. Decided after the pass above, so a
        // warning after a skipped step still fails the gate it fails (refuting review, 2026-11-10).
        for i in newGates.indices where newGates[i].status == .passed {
            let gate = newGates[i]
            let ownEvents = events.filter { Self.belongs($0, to: gate) }
            if !ownEvents.isEmpty, ownEvents.allSatisfy({ Self.saysSkipped($0.title) }) {
                newGates[i].status = .skipped
            }
        }

        withAnimation(DSAnimations.fastEase) {
            self.gates = newGates
        }
    }
}

struct GateRowView: View {
    let gate: VerificationGatesOverlayView.VerificationGate
    
    var body: some View {
        HStack(spacing: DSSpacing.sm) {
            statusIcon
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            
            Text("Gate \(gate.id): \(gate.title)")
                .scaledFont(size: 10, weight: .medium, design: .monospaced)
                .monospacedDigit()
                .foregroundStyle(textColor)
            
            Spacer()
            
            if case .failed(let reason) = gate.status {
                Text(reason)
                    .scaledFont(size: 8, weight: .regular, design: .monospaced)
                    .foregroundStyle(.red.opacity(0.8))
                    .lineLimit(1)
                    .transition(.blurReplace)
            }
        }
        // The symbols read as "selected" and "Close" on their own, so VoiceOver gets the state in a word (2026-12-24).
        .accessibilityElement(children: .combine)
        .accessibilityValue(statusWord)
        // Each check is felt as it lands: a tick when it passes, an error when it fails (5.8).
        .onChange(of: gate.status) { oldValue, newValue in
            if newValue == .passed && oldValue != .passed {
                DSHaptics.tick()
            } else if isFailed(newValue) && !isFailed(oldValue) {
                DSHaptics.error()
            }
        }
    }
    
    private func isFailed(_ status: VerificationGatesOverlayView.GateStatus) -> Bool {
        if case .failed = status { return true }
        return false
    }
    
    private var statusWord: String {
        switch gate.status {
        case .pending: return "Waiting"
        case .processing: return "Running"
        case .passed: return "Passed"
        case .skipped: return "Skipped"
        case .failed: return "Failed"
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch gate.status {
        case .pending:
            Image(systemName: "circle.dotted")
                .scaledFont(size: 12)
                .foregroundStyle(DSColors.secondaryText.opacity(0.3))
        case .processing:
            Image(systemName: "arrow.triangle.2.circlepath")
                .scaledFont(size: 12)
                .foregroundStyle(DSColors.accent)
                .symbolEffect(.rotate, options: .repeating)
        case .passed:
            Image(systemName: "checkmark.circle.fill")
                .scaledFont(size: 12)
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: gate.status == .passed)
        case .skipped:
            Image(systemName: "minus.circle")
                .scaledFont(size: 12)
                .foregroundStyle(DSColors.secondaryText)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .scaledFont(size: 12)
                .foregroundStyle(.red)
                .symbolEffect(.pulse, value: isFailed(gate.status))
        }
    }
    
    private var textColor: Color {
        switch gate.status {
        case .pending: return DSColors.secondaryText.opacity(0.5)
        case .processing: return DSColors.accent
        case .passed: return DSColors.primaryText
        case .skipped: return DSColors.secondaryText
        case .failed: return .red
        }
    }
}

#Preview {
    let events = [
        ThinkingEvent(kind: .intentRoute, title: "Intent Resolved"),
        ThinkingEvent(kind: .retrieval, title: "Scopes Loaded"),
        ThinkingEvent(kind: .vectorSearch, title: "Hits Identified"),
        ThinkingEvent(kind: .rrf, title: "RRF Fusion Started"),
        ThinkingEvent(kind: .warning, title: "Insufficient RRF Confidence")
    ]
    
    return VerificationGatesOverlayView(events: events, qualityMode: .deepThink)
        .padding()
        .background(Color.black)
}
