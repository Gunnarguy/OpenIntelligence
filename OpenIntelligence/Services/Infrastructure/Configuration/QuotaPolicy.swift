import Foundation

/// Shared quota policy constants for gating ingestion before StoreKit launches.
enum QuotaPolicy {
    static let unlimitedDocumentLimit: Int = .max

    /// Base document allowance for each tier prior to add-on credits.
    static let freeDocumentLimit: Int = 5
    static let proDocumentLimit: Int = 1_000  // Hard cap per QuotaPolicy
    static let lifetimeDocumentLimit: Int = unlimitedDocumentLimit

    /// Base workspace (container) allowance.
    static let freeLibraryLimit: Int = 1
    static let proLibraryLimit: Int = 10
    static let lifetimeLibraryLimit: Int = 20

    /// Number of extra documents granted per consumable add-on.
    static let addOnDocumentIncrement: Int = 10

    /// Free-tier daily allowance for Maximum mode.
    static let freeMaximumModeDailyLimit: Int = 3

    /// Whether an answer used one of the free plan's Maximum runs: Maximum ran, and Apple's model wrote something in it.
    /// The one rule for the chat and the actions, read from the answer's own record once it's back, so a run that failed
    /// or was stopped has none to read and isn't counted (5.9.1). Nor is one that:
    /// - ended as a Standard answer (`executeAgenticQuery` hands a failed lookup to Standard);
    /// - was copied from a document with no model (the precision lookup, or a device where the model can't run), which
    ///   records 0 tokens;
    /// - was the documents' own words because the model couldn't run;
    /// - was asked of a library with no passages.
    /// A run that searched and found nothing is counted: the model planned its searches.
    static func countsAsMaximumRun(_ answer: ResponseMetadata) -> Bool {
        answer.qualityModeName == RAGQualityMode.maximum.displayName
            && answer.tokensGenerated > 0
            && answer.gatingDecision?.hasPrefix("excerpts_only") != true
            && answer.gatingDecision?.hasPrefix("no_documents") != true
    }

    /// Returns the allowed document count for a given workspace tier.
    static func documentLimit(for tier: WorkspaceTier = .free) -> Int {
        switch tier {
        case .free:
            return freeDocumentLimit
        case .pro:
            return proDocumentLimit
        case .lifetime:
            return lifetimeDocumentLimit
        }
    }

    static func isUnlimitedDocumentLimit(_ limit: Int) -> Bool {
        limit == unlimitedDocumentLimit
    }

    static func documentLimitDisplayText(_ limit: Int) -> String {
        isUnlimitedDocumentLimit(limit) ? "Unlimited" : "\(limit)"
    }

    /// Returns the allowed container/library count for a given workspace tier.
    static func libraryLimit(for tier: WorkspaceTier = .free) -> Int {
        switch tier {
        case .free:
            return freeLibraryLimit
        case .pro:
            return proLibraryLimit
        case .lifetime:
            return lifetimeLibraryLimit
        }
    }

    static let freeEvidenceThreadLimit: Int = 5
    static let proEvidenceThreadLimit: Int = 20
    static let lifetimeEvidenceThreadLimit: Int = .max

    static func evidenceThreadLimit(for tier: WorkspaceTier = .free) -> Int {
        switch tier {
        case .free:
            return freeEvidenceThreadLimit
        case .pro:
            return proEvidenceThreadLimit
        case .lifetime:
            return lifetimeEvidenceThreadLimit
        }
    }
}

struct EvidenceThreadQuotaError: LocalizedError {
    let limit: Int
    let tier: WorkspaceTier

    var errorDescription: String? {
        "You've reached the \(tier.displayName) plan's limit of \(limit) conversations in a library."
    }

    var recoverySuggestion: String? {
        "Delete a conversation, or upgrade to keep more."
    }
}

/// User-visible error surfaced when ingestion attempts exceed the free-tier quota.
struct DocumentQuotaError: LocalizedError {
    let limit: Int

    var errorDescription: String? {
        "You've reached the current workspace limit of \(limit) documents."
    }

    var recoverySuggestion: String? {
        "Remove a document or upgrade to keep adding content."
    }
}

struct LibraryQuotaError: LocalizedError {
    let limit: Int
    let attemptedCount: Int?
    let tier: WorkspaceTier?

    var errorDescription: String? {
        if let attemptedCount, let tier {
            return "This would bring your workspace to \(attemptedCount) libraries. Your \(tier.displayName) plan supports up to \(limit) libraries."
        }

        return "You've reached the current workspace limit of \(limit) libraries."
    }

    var recoverySuggestion: String? {
        // No plan holds more than Lifetime.
        tier == .lifetime
            ? "Delete a library to make room." : "Delete a library, or upgrade to a plan with more libraries."
    }
}
