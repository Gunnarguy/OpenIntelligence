//
//  DocumentLibraryView.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 10/9/25.
//

import AppIntents
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

struct DocumentLibraryView: View {
    @EnvironmentObject var onboardingStore: OnboardingStateStore
    @EnvironmentObject var entitlementStore: EntitlementStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var workspaceSyncService: WorkspaceSyncService
    @ObservedObject var ragService: RAGService
    @ObservedObject var containerService: ContainerService
    @State var showingFilePicker = false
    @Environment(\.undoManager) var undoManager
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    /// On a Mac, whether Documents is the window's area in front (5.8 Mac redesign); always true elsewhere.
    @Environment(\.macAreaIsActive) var macAreaIsActive
    /// The Mac table's selected documents and whether the inspector beside it shows the selected one (5.8).
    @State var macSelection: Set<Document.ID> = []
    @AppStorage("MacDocuments.inspector") var macShowsInspector = true
    #if os(macOS)
        /// The window's sidebar requests (5.8 Mac redesign).
        @Environment(\.macShellCommands) var macShellCommands
    #elseif os(iOS)
        /// Which of an iPad's windows a request is for (`WindowRequests`).
        @Environment(\.windowRequests) var windowRequests
    #endif
    /// A document in an iCloud library that a swipe asked to delete, waiting for the answer (5.7).
    @State var swipeDeleteCandidate: Document?
    /// The parts of the library area a Finder drag is over, driving the drop outline (`takingDroppedFiles(as:)`).
    @State var dropTargetedParts: Set<LibraryDropPart> = []
    var isDropTargeted: Bool { !dropTargetedParts.isEmpty }
    @State var showingContainerSettings = false
    /// The watched folder's own sheet, opened from its row on the page (5.8).
    @State var showingWatchedFolder = false
    @State var showingSemanticSearch = false
    /// The document a request from outside the screen opened: Spotlight, the Open Document action,
    /// Handoff (5.7). Through 5.6 those landed on the document's library.
    @State var openedDocumentID: UUID?
    /// The one wait for documents to load that a document request may start (5.7).
    @State var documentRequestWait: Task<Void, Never>?
    /// What a search from Siri asked for, run as the search screen opens (5.7).
    @State var handedOverSearch = ""
    @State var isImportingSamples = false
    /// Display names of samples just refreshed automatically, driving the explanatory
    /// banner. `nil` once dismissed.
    @State var refreshedSampleNames: [String]?
    @State var sampleImportError: String?
    @State var sampleImportStatusMessage: String?
    @State var showingPlanSheet = false
    @State var activePaywallEntryPoint: PlanUpgradeEntryPoint = .documents

    // New library naming
    @State var showingNewLibraryPrompt = false
    @State var showingNewLibraryStorageChoice = false
    @State var shouldShowStorageChoiceAfterDismissal = false
    @State var newLibraryName = ""
    @State var pendingNewLibraryName = ""

    // Delete library confirmation
    @State var showingDeleteConfirmation = false
    @State var libraryToDelete: KnowledgeContainer?
    @State var showingClearAllConfirmation = false
    /// The library waiting on confirmation to become Local Only, which takes its copy out of iCloud once every file of
    /// it is confirmed to be here (`WorkspaceSyncService.moveLibraryOffICloud`). A tap on a segmented control asked
    /// nothing once, and through 5.9 the copy was removed unchecked.
    @State var pendingLocalOnlyLibrary: KnowledgeContainer?

    // Cached Docs
    @State var showCachedDocs = false
    /// How many documents the documentation cache holds.
    ///
    /// Drives whether the Cached Documents entry appears at all. `DocumentationCacheService` is an
    /// `actor`, so this cannot be read synchronously from the menu body and is refreshed instead.
    @State var cachedDocumentCount = 0
    @State var pendingImportURLs: [URL] = []
    /// The library a reviewed import goes to: the one chosen in the Opened File sheet, or nil for the open one.
    @State var pendingImportLibraryId: UUID?
    @State var pendingImportReview: DocumentImportReview?
    @State var showingImportReview = false
    /// What this screen says in an alert of its own: files that weren't brought in, or the most libraries reached.
    @State var notice: DocumentsNotice?
    /// Reviews and notices that came while one was up, oldest first: only one alert can be up at a time, and a second
    /// review took the place of the first one's files (2026-12-24).
    @State var waitingAlerts: [DocumentsWaitingAlert] = []
    /// Files "Open in" handed over, shown before anything is added (`OpenedFilesSheet`).
    @State var openedFiles: [URL] = []
    @State var showingOpenedFiles = false
    @State var addOpenedFiles = false
    /// The library chosen in the Opened File sheet (5.7).
    @State var openedFilesLibraryId: UUID?
    @State var isRefreshingSharedWorkspace = false
    @State var sharedWorkspaceRefreshMessage: String?
    /// The library `sharedWorkspaceRefreshMessage` says is Local Only now, so it isn't said once it syncs again.
    @State var libraryMovedOffICloud: UUID?
    @State var showingSharedSyncReviewDialog = false

    static let sharedWorkspaceRelativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    let onViewVisualizations: (() -> Void)?

    var documentLimit: Int { entitlementStore.documentLimit }
    /// How many files a dropped or chosen folder may bring in: the room left on the plan, and never
    /// more than 500 (5.7).
    var folderFileRoom: Int { max(0, min(500, documentLimit - ragService.countedDocumentCount)) }
    /// The plan's limit counts the person's own documents, not the app's guides (5.8, `countedDocumentCount`).
    var isAtDocumentLimit: Bool {
        ragService.countedDocumentCount >= documentLimit
    }

    /// Whether an import review or a notice is up, or still closing.
    var documentsAlertIsUp: Bool { showingImportReview || pendingImportReview != nil || notice != nil }

    /// The library that files chosen or dropped now go to, read before they're copied: a copy can take minutes, and
    /// another library can be open when it ends. Nil with the guide library open, which takes no files: the import then
    /// opens one of the person's own (`enqueueDocuments`).
    var libraryForNewFiles: UUID? { isGuideLibraryOpen ? nil : containerService.activeContainerId }

    var shouldShowQuotaBanner: Bool {
        !entitlementStore.hasUnlimitedDocuments
    }

    init(ragService: RAGService, containerService: ContainerService, onViewVisualizations: (() -> Void)? = nil) {
        _ragService = ObservedObject(wrappedValue: ragService)
        _containerService = ObservedObject(wrappedValue: containerService)
        self.onViewVisualizations = onViewVisualizations
    }

    var filteredDocuments: [Document] {
        let activeId = containerService.activeContainerId
        let defaultId = containerService.containers.first?.id
        return ragService.documents.filter { doc in
            if let cid = doc.containerId {
                return cid == activeId
            } else {
                // Legacy docs without containerId appear only in the default container
                return activeId == defaultId
            }
        }
    }

    var filteredTotalChunks: Int {
        filteredDocuments.reduce(0) { $0 + $1.totalChunks }
    }

    var iCloudLibraryCount: Int {
        containerService.containers.filter { $0.syncMode == .iCloudShared }.count
    }

    var hasConfiguredICloudLibraries: Bool {
        iCloudLibraryCount > 0
    }

    var localOnlyLibraryCount: Int {
        max(containerService.containers.count - iCloudLibraryCount, 0)
    }

    var activeLibrary: KnowledgeContainer? {
        containerService.activeContainer
    }

    var hasICloudSyncAccess: Bool {
        entitlementStore.effectiveTier.isAtLeast(.pro)
    }

    var pendingSharedSyncConflict: WorkspaceSyncService.PendingBootstrapConflict? {
        workspaceSyncService.pendingBootstrapConflict
    }

    var isDeletionOnlySharedConflict: Bool {
        guard let conflict = pendingSharedSyncConflict else { return false }
        return !conflict.localOnlyLibraryNames.isEmpty && conflict.sharedOnlyLibraryNames.isEmpty
    }

    var isAdditionOnlySharedConflict: Bool {
        guard let conflict = pendingSharedSyncConflict else { return false }
        return conflict.localOnlyLibraryNames.isEmpty && !conflict.sharedOnlyLibraryNames.isEmpty
    }

    var sharedSyncReviewTitle: String {
        if isDeletionOnlySharedConflict {
            return "Libraries were removed from iCloud"
        }

        if isAdditionOnlySharedConflict {
            return "New iCloud libraries are available"
        }

        return "Review iCloud library changes"
    }

    var sharedSyncReviewMessage: String {
        guard let conflict = pendingSharedSyncConflict else {
            return "Review the latest iCloud library changes for this device."
        }

        if isDeletionOnlySharedConflict {
            let names = conflict.localOnlyLibraryNames.joined(separator: ", ")
            return "These libraries still exist on this device but were removed from iCloud: \(names). Delete them here too, keep them local, or restore them to iCloud."
        }

        if isAdditionOnlySharedConflict {
            let names = conflict.sharedOnlyLibraryNames.joined(separator: ", ")
            return "These libraries are available in iCloud but not on this device yet: \(names)."
        }

        let localNames = conflict.localOnlyLibraryNames.joined(separator: ", ")
        let sharedNames = conflict.sharedOnlyLibraryNames.joined(separator: ", ")
        return "Only on this device: \(localNames). Only in iCloud: \(sharedNames)."
    }

}

    /// The capsule itself, with no button behaviour.
    ///
    /// Split out so the overflow `Menu` can use the same shape as the two real chips beside it.
    /// A `Menu` supplies its own tap handling, so wrapping `DocumentActionChip` inside one would
    /// nest a `Button` in a `Menu` and the chip would swallow the tap.
    struct DocumentActionChipLabel: View {
        let title: String
        let systemImage: String
        var tint: Color = .accentColor
        var isEnabled: Bool = true

        /// Icon-only collapses the chip to a circle. The title is not dropped: it moves to the
        /// accessibility label and the hover/long-press tooltip, so VoiceOver reads exactly what
        /// it read before. Only the visual text goes away.
        var iconOnly: Bool = false

        var body: some View {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: systemImage)
                    .scaledFont(size: iconOnly ? 15 : 11, weight: .bold)

                if !iconOnly {
                    Text(title)
                        .scaledFont(size: 11, weight: .bold)
                        .lineLimit(1)
                }
            }
            // 44pt minimum touch target in icon-only form. An unreliable tap reads as a slow
            // app, so the target stays full size even though the chip looks smaller.
            .frame(minWidth: iconOnly ? DSSpacing.tapTarget : 0, minHeight: iconOnly ? DSSpacing.tapTarget : 0)
            .padding(.horizontal, iconOnly ? 0 : DSSpacing.md)
            .padding(.vertical, iconOnly ? 0 : DSSpacing.sm)
            .foregroundStyle(isEnabled ? tint : .secondary)
            // The glass alone (5.8, 2026-11-16): `.ultraThinMaterial` and a tinted edge sat under it, a material under
            // glass.
            .glassEffectHelper(isSelected: false, interactive: isEnabled)
            .opacity(isEnabled ? 1 : 0.6)
        }
    }

    struct DocumentActionChip: View {
        let title: String
        let systemImage: String
        var tint: Color = .accentColor
        var isEnabled: Bool = true
        var iconOnly: Bool = false
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                DocumentActionChipLabel(
                    title: title,
                    systemImage: systemImage,
                    tint: tint,
                    isEnabled: isEnabled,
                    iconOnly: iconOnly
                )
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .accessibilityLabel(title)
            .help(title)
        }
    }

/// The words of the Documents screen's own alert (`DocumentLibraryView.notice`).
struct DocumentsNotice {
    let title: String
    let detail: String
}

/// An alert of the Documents screen that waits for the one on screen to be answered (`DocumentLibraryView.waitingAlerts`).
enum DocumentsWaitingAlert {
    case notice(DocumentsNotice)
    case review(files: [URL], library: UUID?, notAdded: [String])
}

struct DocumentImportReview {
    /// The files that can be imported, and those that always fail, which the review leaves out.
    let importable: [URL]
    let unreadable: [URL]
    private let transcriptOnlyFiles: [String]
    private let experimentalFiles: [String]
    private let convertFirstFiles: [String]
    private let untranscribableFiles: [String]
    /// What the same choice or drop couldn't bring in, said here because only one alert can be up at a time.
    private let notAdded: [String]

    init(urls: [URL], notAdded: [String] = []) {
        self.notAdded = notAdded
        let files = urls.map { (url: $0, readiness: DocumentImportReadiness.classify(url: $0)) }
        func names(_ readiness: DocumentImportReadiness) -> [String] {
            files.filter { $0.readiness == readiness }.map(\.url.lastPathComponent)
        }
        untranscribableFiles = names(.untranscribable)
        transcriptOnlyFiles = names(.transcriptOnly)
        experimentalFiles = names(.experimental)
        convertFirstFiles = names(.convertFirst)
        importable = files.filter { !$0.readiness.alwaysFails }.map(\.url)
        unreadable = files.filter { $0.readiness.alwaysFails }.map(\.url)
    }

    var needsReview: Bool {
        !transcriptOnlyFiles.isEmpty || !experimentalFiles.isEmpty || !convertFirstFiles.isEmpty
            || !untranscribableFiles.isEmpty
    }

    var message: String {
        var parts: [String] = [
            "These import best: PDF, DOCX/XLSX/PPTX, TXT/MD, CSV, images, and scans."
        ]

        if !transcriptOnlyFiles.isEmpty {
            parts.append("Transcript only: \(shortList(transcriptOnlyFiles)). Only what is said in audio and video is searched, not what is shown.")
        }

        if !experimentalFiles.isEmpty {
            parts.append("Read with less structure: \(shortList(experimentalFiles)). These files often lose structure and usually need cleanup first.")
        }

        if !convertFirstFiles.isEmpty {
            // They always fail, and through 5.9 this said converting them only gave "cleaner" results (2026-12-24).
            parts.append("Can't be read as they are: \(shortList(convertFirstFiles)). Export old Office, Pages, Numbers and Keynote files to PDF or modern Office, then add those.")
        }

        if !untranscribableFiles.isEmpty {
            parts.append("Can't be transcribed: \(shortList(untranscribableFiles)). Convert audio to M4A, MP3, WAV, AIFF or CAF, and video to MP4 or MOV, then add those.")
        }

        if !notAdded.isEmpty {
            parts.append("Not added:\n" + notAdded.joined(separator: "\n\n"))
        }

        if importable.isEmpty {
            parts.append("Nothing was added.")
        } else {
            parts.append(unreadable.isEmpty ? "Import anyway?" : "Import the others?")
        }
        return parts.joined(separator: "\n\n")
    }

    private func shortList(_ files: [String]) -> String {
        let preview = files.prefix(3).joined(separator: ", ")
        if files.count > 3 {
            return "\(preview), +\(files.count - 3) more"
        }
        return preview
    }
}

private enum DocumentImportReadiness {
    case strong
    case transcriptOnly
    case experimental
    case convertFirst
    /// Audio or video of a kind the transcriber doesn't take.
    case untranscribable

    var alwaysFails: Bool { self == .convertFirst || self == .untranscribable }

    static func classify(url: URL) -> Self {
        // Asked of the transcriber itself: through 5.9 this list named AAC, AIF and WAVE while it refused them.
        if SpeechAnalyzerService.shared.canAnalyze(url: url) { return .transcriptOnly }
        switch url.pathExtension.lowercased() {
        case "pdf", "txt", "md", "markdown", "mdown", "rtf", "csv",
             "json", "jsonl", "ndjson",
             "docx", "xlsx", "pptx",
             "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp":
            return .strong
        case "aifc", "flac", "m4b", "m4r", "ogg", "oga", "opus", "amr",
             "avi", "mkv", "webm", "mpg", "mpeg", "3gp":
            return .untranscribable
        case "doc", "xls", "ppt":
            // Read as the modern kind is, so one that is a modern file under an old name does import.
            return ZIPArchive(url: url) == nil ? .convertFirst : .strong
        case "pages", "numbers", "key":
            // One saved as a folder can hold text the app reads (`extractTextFromIWorkDocument`).
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return isFolder ? .experimental : .convertFirst
        case "xml", "jsonc", "html", "htm", "yaml", "yml", "css", "scss", "sass", "less",
             "sql", "sh", "bash", "zsh", "fish",
             "swift", "py", "pyw", "pyx", "js", "mjs", "cjs", "ts", "tsx", "java", "class",
             "cpp", "cc", "cxx", "c++", "c", "h", "m", "mm", "go", "rs", "rb", "php",
             "kt", "kts", "scala", "clj", "ex", "exs", "elm", "hs", "lua", "pl", "r", "dart", "vim":
            return .experimental
        default:
            return .experimental
        }
    }
}

#if DEBUG
    #Preview {
        let containerService = ContainerService()
        let billingService = PreviewBillingService()
        let entitlementStore = EntitlementStore(billingService: billingService)
        let ragService = RAGService(containerService: containerService, entitlementStore: entitlementStore)
        let settingsStore = SettingsStore(ragService: ragService)
        DocumentLibraryView(ragService: ragService, containerService: containerService)
            .environmentObject(OnboardingStateStore())
            .environmentObject(entitlementStore)
            .environmentObject(settingsStore)
    }

    @MainActor
    private final class PreviewBillingService: BillingService {
        let events: AsyncStream<BillingEvent>

        init() {
            events = AsyncStream { continuation in
                continuation.finish()
            }
        }

        func refreshProducts() async {}

        func purchase(_: BillingProduct) async throws -> StoreKit.Transaction? { nil }

        func restorePurchases() async {}
    }
#endif

/// Swipe a document to delete it, where a scroll view's rows can carry swipe actions: iOS and macOS 27, with
/// `SwipeActionsContainerOn27` on the list (5.7).
struct DocumentSwipeToDelete: ViewModifier {
    /// Off for the guide library's documents, which come with the app (5.8).
    var enabled = true
    let delete: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 27.0, macOS 27.0, *), enabled {
            content.swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive, action: delete) {
                    Label("Delete", systemImage: "trash")
                }
            }
        } else {
            content
        }
    }
}

/// Lets a scroll view's rows carry swipe actions, one row open at a time, the way a List's rows do
/// (`swipeActionsContainer()`, iOS and macOS 27; developer.apple.com, read 2026-10-15).
struct SwipeActionsContainerOn27: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.0, macOS 27.0, *) {
            content.swipeActionsContainer()
        } else {
            content
        }
    }
}
