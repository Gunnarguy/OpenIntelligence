//
//  IntentSupport.swift
//  OpenIntelligence
//

import AppIntents
import CryptoKit
import Foundation

/// An error an action shows to the person and hands to the shortcut as a failure.
///
/// The older actions return a successful result that carries an apology, so the next step of a
/// shortcut receives the apology as if it were the value. An action that throws this stops the
/// shortcut with the message instead.
@available(iOS 16.0, macOS 13.0, *)
nonisolated struct OIIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// What kind of failure it is, which the system reads from iOS and macOS 27
    /// (`CustomAppIntentErrorConvertible`). The message is what the person sees either way.
    nonisolated enum Kind: Sendable {
        /// Something went wrong; the message says what.
        case general
        /// A document, library or conversation the action was given no longer exists.
        case itemNotFound
        /// Some of the work was done and some was not, and the message lists both.
        case partial
    }

    let message: String
    let kind: Kind

    init(_ message: String, kind: Kind = .general) {
        self.message = message
        self.kind = kind
    }

    var localizedStringResource: LocalizedStringResource {
        "\(message)"
    }
}

/// From iOS and macOS 27 an action's failure also tells the system what kind it is (5.7): an item
/// that is gone is Apple's "entity not found", work done in part is "partial failure", anything
/// else is the message alone. Measured on macOS 27 on 2026-10-14: the text the system shows for
/// each is the message unchanged. Before 27 the system gets the message only. Apple's "feature
/// currently restricted" is not used for the free plan's limits: its own text names Screen Time and
/// device management.
@available(iOS 27.0, macOS 27.0, *)
extension OIIntentError: CustomAppIntentErrorConvertible {
    nonisolated var appIntentError: AppIntentError {
        let shown: LocalizedStringResource = "\(message)"
        switch kind {
        case .general:
            return AppIntentError(description: shown)
        case .itemNotFound:
            return AppIntentError(predefinedError: .Unrecoverable.entityNotFound, description: shown)
        case .partial:
            return AppIntentError(predefinedError: .Unrecoverable.partialFailure, description: shown)
        }
    }
}

/// What the actions share: the engine to use and where an imported file is stored.
@available(iOS 16.0, macOS 13.0, *)
enum IntentSupport {
    /// The engine the app's screens are using when the app is open, otherwise a new one that takes its place: it reads
    /// the saved imports back and runs them. For the actions that add a file. The rest use `engineForOneAction`.
    @MainActor
    static func engine() -> RAGService {
        RAGService.activePresentedInstance ?? RAGService()
    }

    /// The engine the app's screens are using when the app is open, otherwise one made for this action alone. Through
    /// 5.9 List Documents, Find Passages and the other actions that add nothing made one that also took over the
    /// background import runner and read the saved imports back, so asking for a list could start a rebuild (found
    /// 2026-12-24). It is marked in the step that makes it, as `AskActionRunner.ask` marks its own, and it isn't its
    /// model service's tool handler: the two would hold each other in memory until the app closed.
    @MainActor
    static func engineForOneAction() -> RAGService {
        if let app = RAGService.activePresentedInstance { return app }
        let made = RAGService()
        made.asksThroughRelay = true
        made._llmService.toolHandler = nil
        return made
    }

    /// Every document, once the engine has read the saved list: at most three seconds for an engine made for the
    /// action. Through 5.9 an action run with the app closed read the list before it had loaded, and said there were
    /// no documents (found 2026-12-24).
    @MainActor
    static func loadedDocuments() async throws -> [Document] {
        let engine = engineForOneAction()
        try await waitForDocuments(of: engine)
        return engine.documents
    }

    /// Waits for an engine's list of documents, at most three seconds, and throws when it couldn't be read. An action that
    /// reads the list before that says there are no documents, or that the one it was given is gone.
    @MainActor
    static func waitForDocuments(of engine: RAGService) async throws {
        for _ in 0..<30 where !engine.hasLoadedDocumentsFromDisk {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard engine.hasLoadedDocumentsFromDisk || !engine.documents.isEmpty else {
            throw OIIntentError("Your documents couldn't be read just now. Try again in a moment.")
        }
    }

    /// Throws the plan's document limit when it is already reached, before anything is stored or queued. The import
    /// checks it too, but with the app closed its refusal showed nowhere, and the action had said the file was added
    /// (2026-12-24). A file the library already holds passes, as it does in the import.
    @MainActor
    static func refuseIfPlanIsFull(adding file: IntentFile? = nil, to library: UUID? = nil) async throws {
        let engine = engine()
        for _ in 0..<30 where !engine.hasLoadedDocumentsFromDisk {
            try await Task.sleep(for: .milliseconds(100))
        }
        let count = engine.countedDocumentCount
        let limit: Int
        if let store = engine.entitlementStore {
            guard !store.canAddDocument(currentCount: count) else { return }
            limit = store.documentLimit
        } else {
            let saved = EntitlementStore.savedDocumentAllowance()
            guard !saved.isUnlimited, count >= saved.limit else { return }
            limit = saved.limit
        }
        // Off the main actor: a recording can be gigabytes, and the screen stood still while it was read.
        if let file, let hash = await Task.detached(operation: { contentHash(of: file) }).value,
            engine.existingImportedDocument(
                in: library ?? engine.containerService.activeContainerId, storageRelativePath: nil, fileHash: hash) != nil
        {
            return
        }
        let error = DocumentQuotaError(limit: limit)
        throw OIIntentError(
            ["Nothing was added.", error.errorDescription, error.recoverySuggestion].compactMap { $0 }
                .joined(separator: " "))
    }

    /// The file's SHA-256 as a document's record keeps it (`RAGService.computeDocumentHash`).
    nonisolated static func contentHash(of file: IntentFile) -> String? {
        let data: Data
        if let url = file.fileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let mapped = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            data = mapped
        } else {
            data = file.data
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The library list the app's screens are using when the app is open, otherwise one read from disk.
    @MainActor
    static func libraries() -> ContainerService {
        RAGService.activePresentedInstance?.containerService ?? ContainerService()
    }

    /// Stores bytes as a new file in the imported-documents folder and returns where it went. The
    /// import queue reads from there, the same place the document picker copies into.
    nonisolated static func store(_ data: Data, preferredFileName: String) throws -> URL {
        // Written elsewhere and copied in whole. A copy is refused when a file took the name meanwhile. An atomic write
        // replaces that file, and so did `moveItem` in 991 of 1,500 tries at once (macOS 27.2, 2026-12-25).
        let written = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: written) }
        try data.write(to: written)
        return try AppSupportPaths.storeImportedFile(
            named: preferredFileName, digest: { AppSupportPaths.sha256(of: data) },
            put: { try FileManager.default.copyItem(at: written, to: $0) })
    }

    /// Copies a file an action was handed into the imported-documents folder. The file an action
    /// receives can be removed when the action ends, so the queue must not be given its address.
    nonisolated static func copyIntoImports(_ source: URL, preferredFileName: String? = nil) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let destination = try AppSupportPaths.storeImportedFile(
            named: preferredFileName ?? source.lastPathComponent, digest: { AppSupportPaths.sha256(of: source) },
            put: { try AppSupportPaths.copyPickedFile(at: source, to: $0) })
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
        return destination
    }

    /// A file name for pasted text: its first words, or "Note" with the date.
    nonisolated static func noteFileName(for text: String, name: String?, now: Date = Date()) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        func cleaned(_ value: String) -> String {
            value.components(separatedBy: forbidden).joined(separator: " ")
                .split(separator: " ").joined(separator: " ")
        }
        if let name, !cleaned(name).isEmpty {
            // Saved text is text. A name like "Report.pdf" would send it down the PDF lane.
            let stem = cleaned(name)
            let textExtensions: Set<String> = ["txt", "md", "markdown", "csv", "json", "jsonl", "ndjson"]
            return textExtensions.contains((stem as NSString).pathExtension.lowercased()) ? stem : "\(stem).txt"
        }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = cleaned(firstLine).split(separator: " ").prefix(8).joined(separator: " ")
        if words.count >= 3 {
            return "\(String(words.prefix(60))).txt"
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return "Note \(day.string(from: now)).txt"
    }
}
