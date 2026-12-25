import Foundation

/// Enumerates every UI surface that can trigger the subscription paywall.
enum PlanUpgradeEntryPoint: String, CaseIterable {
    case documents
    case documentLimit
    case filesWaitingForRoom // the same, for files the app keeps meanwhile
    case libraryCreation
    case iCloudSync
    case watchedFolder
    case quotaBanner
    case settings
    case maximumModeLimit
    case launchSale // the in-app sale banner, shown only while LaunchSale has a real offer
    case momentOfValue // once, after the review prompt, on a verified answer
    case onboarding // once, when the setup checklist is finished; dismissible, never repeated

    /// Human-friendly description surfaced inside the paywall hero.
    var headline: String {
        switch self {
        case .documents:
            return "More documents and libraries"
        case .documentLimit, .filesWaitingForRoom:
            return "You've reached your plan's document limit"
        case .libraryCreation:
            return "You've reached your plan's library limit"
        case .iCloudSync:
            return "iCloud Sync is part of Pro and Lifetime"
        case .watchedFolder:
            return "Keep a library up with a folder"
        case .quotaBanner:
            return "Your plan has a document limit"
        case .settings:
            return "Manage your workspace plan"
        case .maximumModeLimit:
            return "Maximum mode is capped on Free"
        case .launchSale:
            return "Lifetime is on sale"
        case .momentOfValue:
            return "That answer came from your files"
        case .onboarding:
            return "You're on the free plan"
        }
    }

    /// Supporting copy tailored to the entry point.
    var subheadline: String {
        switch self {
        case .documents:
            return "Pro and Lifetime raise the number of documents and libraries you can keep."
        case .documentLimit:
            return "Remove a document to add another, or choose a plan that holds more."
        case .filesWaitingForRoom:
            return "Remove a document or choose a plan that holds more. What you just added waits in the import panel, where Continue imports it."
        case .libraryCreation:
            return "Pro has \(QuotaPolicy.proLibraryLimit) libraries and Lifetime has \(QuotaPolicy.lifetimeLibraryLimit), so each subject can have its own."
        case .iCloudSync:
            return "iCloud Sync keeps a library the same on your devices, through your own iCloud. Libraries are Local Only unless you change them."
        case .watchedFolder:
            return "New files in a folder you choose import by themselves. Watched folders are part of Pro and Lifetime."
        case .quotaBanner:
            return "At the limit, new documents don't import until you remove one or choose a plan that holds more."
        case .settings:
            return "Your plan, what you've used of it, and the other plans."
        case .maximumModeLimit:
            return "Free has \(QuotaPolicy.freeMaximumModeDailyLimit) Maximum runs a day. Pro and Lifetime have no daily cap, and Standard and Deep Think have none on any plan."
        case .launchSale:
            return "One payment, no renewal, no daily cap on Maximum mode, unlimited documents. The sale ends on the date shown."
        case .momentOfValue:
            return "Every plan runs the same model. Pro and Lifetime lift the daily cap on Maximum mode and raise the document and library limits. You won't be asked again."
        case .onboarding:
            return "Free is 5 documents, one library and three Maximum runs a day, on the same model as every paid plan. This screen shows once. Plan & Usage in Settings has it any time."
        }
    }

    /// Lowercase string for telemetry attributes.
    var analyticsValue: String { rawValue }
}
