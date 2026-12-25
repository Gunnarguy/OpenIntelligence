import Foundation

/// What the plans screen says each paid plan adds.
///
/// The rule from `Docs/BILLING_AND_LIMITS.md`: a plan bullet may name only what that plan gates, and
/// Maximum mode comes first because it is the one model feature a paid plan gates. Everything here
/// is checked against `QuotaPolicy` by `PlanBenefitsTests`, so a changed limit can't leave a stale
/// bullet behind.
enum PlanBenefits {
    static let pro = [
        "Maximum mode with no daily cap",
        "Up to \(QuotaPolicy.proDocumentLimit.formatted()) documents",
        "\(QuotaPolicy.proLibraryLimit) libraries",
        "\(QuotaPolicy.proEvidenceThreadLimit) conversations in each library",
        "Watched folders that import new files",
        "Cancel anytime",
    ]

    static let lifetime = [
        "Maximum mode with no daily cap",
        "Unlimited documents",
        "\(QuotaPolicy.lifetimeLibraryLimit) libraries",
        "Unlimited conversations in each library",
        "Watched folders that import new files",
        "Never expires",
    ]

    // The "What you get" list that sat above the cards (`highlights`) was removed on 2026-11-15: the cards and the
    // table under them say all of it.

    /// One line of the "Free, Pro and Lifetime" table: a thing a paid plan gates and what each plan has of it.
    struct Comparison: Identifiable {
        let icon: String
        let name: String
        let free: String
        let pro: String
        let lifetime: String
        var id: String { name }
    }

    /// Everything a plan changes, side by side, so a buyer sees what the free plan lacks without opening each
    /// card. Every figure is `QuotaPolicy`'s. iCloud Sync is paid and is left out until its two-device check
    /// passes (`testICloudSyncWaitsForTheTwoDeviceCheck`).
    static let comparison = [
        Comparison(
            icon: "bolt.fill", name: "Maximum mode",
            free: "\(QuotaPolicy.freeMaximumModeDailyLimit) a day", pro: "No cap", lifetime: "No cap"),
        Comparison(
            icon: "doc.on.doc", name: "Documents",
            free: count(QuotaPolicy.freeDocumentLimit), pro: count(QuotaPolicy.proDocumentLimit),
            lifetime: count(QuotaPolicy.lifetimeDocumentLimit)),
        Comparison(
            icon: "books.vertical", name: "Libraries",
            free: count(QuotaPolicy.freeLibraryLimit), pro: count(QuotaPolicy.proLibraryLimit),
            lifetime: count(QuotaPolicy.lifetimeLibraryLimit)),
        Comparison(
            icon: "bubble.left.and.bubble.right", name: "Conversations in each library",
            free: count(QuotaPolicy.freeEvidenceThreadLimit), pro: count(QuotaPolicy.proEvidenceThreadLimit),
            lifetime: count(QuotaPolicy.lifetimeEvidenceThreadLimit)),
        Comparison(
            icon: "folder.badge.gearshape", name: "Watched folders", free: "Not included", pro: "Included",
            lifetime: "Included"),
    ]

    private static func count(_ limit: Int) -> String {
        limit == .max ? "Unlimited" : limit.formatted()
    }

    /// Under the table: what no plan gates.
    static let inEveryPlan =
        "Apple Intelligence, Deep Think and Private Cloud Compute are in every plan, on devices that can run them."
}

/// What this device can't do on any plan, said at the top of the plans screen before anyone pays (5.9.1, 2026-12-24).
/// Through 5.9 the screen sold Maximum with no daily cap on a device where neither Maximum nor a written answer can run.
enum PlanDeviceNotice {
    /// Nil while Apple's model can run.
    static func text(for reason: AppleIntelligenceUnavailability?, isAvailable: Bool) -> String? {
        guard !isAvailable else { return nil }
        let without = "questions come back as excerpts from your documents, and Deep Think and Maximum can't run"
        switch reason {
        case .deviceNotEligible:
            return
                "This device can't run Apple Intelligence, so no plan adds written answers here. On every plan \(without). Written answers need \(AppleIntelligenceCopy.supportedDevices). On this device a paid plan adds room for more documents, libraries and conversations, and watched folders."
        case .notEnabled:
            return
                "Apple Intelligence is turned off. Until it's on, \(without), on every plan. Turn it on in Settings > Apple Intelligence & Siri."
        case .modelNotReady:
            return "Apple Intelligence is still downloading its model. Until it finishes, \(without), on every plan."
        case .unknown, nil:
            return "Apple Intelligence isn't available right now. Until it is, \(without), on every plan."
        }
    }
}
