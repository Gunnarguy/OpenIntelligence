//
//  DocumentPicker.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 10/9/25.
//

import SwiftUI
import UniformTypeIdentifiers

/// Copies user-selected files into the app-managed workspace.
///
/// Every import path funnels through here: the iOS document picker, the macOS
/// open panel, and Finder drag-and-drop. Importing by reference instead would
/// leave the library pointing at files outside the workspace, which neither
/// syncs across devices nor survives the original being moved.
nonisolated enum ImportedFileStaging {
    /// The same copy, off the main actor (5.7). A file in iCloud Drive that is not downloaded is
    /// downloaded while it is copied, which on the main actor freezes the app for as long as that
    /// takes; the Mac's Services menu and "Open in" use this.
    @concurrent static func copyIntoWorkspaceOffMainActor(_ urls: [URL]) async -> [URL] {
        copyIntoWorkspace(urls).files
    }

    /// The same, with what couldn't be copied.
    @concurrent static func stageOffMainActor(_ urls: [URL]) async -> Staged {
        copyIntoWorkspace(urls)
    }

    /// `copyIntoWorkspaceExpandingFolders`, off the main actor for the same reason: a folder can hold hundreds of
    /// files, some of them still in iCloud. Through 5.9 a drop and the Mac's open panel copied on the main actor.
    @concurrent static func stageExpandingFoldersOffMainActor(
        _ urls: [URL], limit: Int = 500, via: String = "panel"
    ) async -> Staged {
        copyIntoWorkspaceExpandingFolders(urls, limit: limit, via: via)
    }

    /// What a copy into the workspace brought in, and what it left out. Through 5.9 a file that couldn't be copied, and
    /// a folder's files past the limit, were only logged, so they were missing with no word said (2026-12-24).
    nonisolated struct Staged: Sendable {
        var files: [URL] = []
        /// One line for each file that couldn't be brought in: its name and the reason.
        var failures: [String] = []
        /// The folders held more files the app imports than the limit let in.
        var folderHadMore = false

        /// What to tell the person, one paragraph each; empty when everything came in. `folderLimit` is the limit the
        /// folders were read with: the room left on the plan, or 500.
        func shortfall(folderLimit: Int) -> [String] {
            var lines: [String] = []
            if !failures.isEmpty {
                var shown = failures.prefix(3).joined(separator: "\n")
                if failures.count > 3 { shown += "\nAnd \(failures.count - 3) more." }
                lines.append(shown)
            }
            if folderHadMore {
                if folderLimit >= 500 {
                    lines.append("At most 500 files come from folders at a time. The others weren't added.")
                } else {
                    let room = "\(folderLimit) more document\(folderLimit == 1 ? "" : "s")"
                    lines.append("Your plan has room for \(room). The folder's other files weren't added.")
                }
            }
            if lines.isEmpty, files.isEmpty {
                lines.append("OpenIntelligence found no files there that it can import.")
            }
            return lines
        }
    }

    /// The local cache's `OpenedFiles` folder, where a file "Open in" handed over waits while the person
    /// looks at it (`OpenedFilesSheet`, 5.7). iCloud sync never sweeps it. `ImportedDocuments`, where
    /// `copyIntoWorkspace` puts files, is swept of files no document uses once they are 15 minutes old
    /// (`WorkspaceSyncService`), so a file looked at for longer could be gone when Add was tapped. What an app closed
    /// meanwhile left here stays, since it can be the only copy on the device, as with a file sent by AirDrop, and is
    /// shown again at the next launch (`leftFromAnEarlierRun`).
    static func viewingFolder() -> URL {
        AppSupportPaths.localCacheDir().appendingPathComponent("OpenedFiles", isDirectory: true)
    }

    /// Starts the name of each folder this run of the app makes there, so that what an earlier one left is known.
    private static let thisRun = UUID().uuidString + "_"

    /// Whether a viewing copy was made before the app was last opened.
    static func isFromAnEarlierRun(_ file: URL) -> Bool {
        !file.deletingLastPathComponent().lastPathComponent.hasPrefix(thisRun)
    }

    /// Whether a file opened in this run is still being copied, or shown with neither button tapped. What an earlier run
    /// left is offered after it, so that the two aren't answered as one.
    @concurrent static func holdsFilesOfThisRun(in folder: URL = viewingFolder()) async -> Bool {
        let manager = FileManager.default
        let holders = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return holders.contains {
            $0.lastPathComponent.hasPrefix(thisRun)
                && !manager.fileExists(atPath: $0.appendingPathComponent(addedAsName).path)
        }
    }

    /// A viewing copy's name until it is whole. A copy the app's end cut short keeps it, so half a file is never offered.
    static let unfinishedCopyName = ".unfinished-copy"

    /// The files opened in an earlier run whose copies are still here, the oldest first: neither added nor refused before
    /// the app closed, or added and not imported (`undecided` leaves out those the queue still has).
    /// Through 5.9 they stayed in the app's storage with nothing listing them (2026-12-24). A copy that run didn't finish
    /// is removed: the file it was made from is still where the system put it.
    @concurrent static func leftFromAnEarlierRun(in folder: URL = viewingFolder()) async -> [URL] {
        let manager = FileManager.default
        let holders = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let dated: [(folder: URL, made: Date)] = holders.map { holder in
            (holder, (try? holder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast)
        }
        var files: [URL] = []
        for holder in dated.sorted(by: { $0.made < $1.made }) where !holder.folder.lastPathComponent.hasPrefix(thisRun) {
            let held = (try? manager.contentsOfDirectory(
                at: holder.folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let unfinished = holder.folder.appendingPathComponent(unfinishedCopyName)
            if held.isEmpty, manager.fileExists(atPath: unfinished.path) { try? manager.removeItem(at: holder.folder) }
            files += held
        }
        return files
    }

    /// Copies files into the viewing folder, each in a folder of its own so it keeps its name. Off the
    /// main actor, for the same reason as `copyIntoWorkspaceOffMainActor`.
    @concurrent static func copyForViewingOffMainActor(_ urls: [URL]) async -> [URL] {
        var copied: [URL] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let holder = viewingFolder().appendingPathComponent(thisRun + UUID().uuidString, isDirectory: true)
            let name = url.lastPathComponent.replacingOccurrences(of: "/", with: "-")
            let destination = holder.appendingPathComponent(name.isEmpty ? "Document" : name)
            do {
                try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
                let unfinished = holder.appendingPathComponent(unfinishedCopyName)
                try AppSupportPaths.copyPickedFile(at: url, to: unfinished)
                try FileManager.default.moveItem(at: unfinished, to: destination)
                copied.append(destination)
            } catch {
                Log.error("❌ Error copying opened file \(url.lastPathComponent): \(error)", category: .ingestion)
                try? FileManager.default.removeItem(at: holder)
            }
        }
        return copied
    }

    /// Removes copies made by `copyForViewingOffMainActor`, each with its folder.
    static func discardViewingCopies(_ urls: [URL]) {
        let folder = viewingFolder().standardizedFileURL.path
        for url in urls {
            let holder = url.deletingLastPathComponent()
            if holder.deletingLastPathComponent().standardizedFileURL.path == folder {
                try? FileManager.default.removeItem(at: holder)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: Opened files that are being added

    /// Beside a viewing copy once Add is tapped: which workspace file was made from it, as the number its disk gave that
    /// file and its path in the workspace. On disk, because the import can end in a later run of the app.
    static let addedAsName = ".added-as"

    /// Beside a viewing copy whose import failed: the reason.
    static let failureName = ".not-imported"

    /// Copies viewed files into the workspace, as `stageOffMainActor`, and notes beside each which file was made from it.
    /// The viewing copies stay until their own files are in a library (`importEnded`): one can be the only copy on the
    /// device, and before then the app can close, the review can be cancelled, the plan can fill up or the import fail.
    @concurrent static func stageOpened(_ copies: [URL]) async -> Staged {
        var staged = Staged()
        for copy in copies {
            let one = copyIntoWorkspace([copy])
            staged.files += one.files
            staged.failures += one.failures
            let holder = copy.deletingLastPathComponent()
            try? FileManager.default.removeItem(at: holder.appendingPathComponent(failureName))
            if let file = one.files.first, let number = fileNumber(of: file) {
                try? Data("\(number)\n\(place(of: file))".utf8).write(
                    to: holder.appendingPathComponent(addedAsName), options: .atomic)
            }
        }
        return staged
    }

    /// The workspace file made from a viewing copy, if it's still there. A cancelled import's name can be given to another
    /// file, so the name alone doesn't say.
    static func workspaceFile(madeFrom copy: URL) -> URL? {
        let note = copy.deletingLastPathComponent().appendingPathComponent(addedAsName)
        guard let text = try? String(contentsOf: note, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "\n", maxSplits: 1)
        guard parts.count == 2, let number = Int(parts[0]) else { return nil }
        let file = AppSupportPaths.documentURL(forRelativePath: String(parts[1]))
        return fileNumber(of: file) == number ? file : nil
    }

    /// The viewing copies these workspace files were made from.
    static func viewingCopies(behind files: [URL]) -> [URL] {
        let places = Set(files.map(place))
        let holders =
            (try? FileManager.default.contentsOfDirectory(at: viewingFolder(), includingPropertiesForKeys: nil)) ?? []
        return holders.compactMap { holder in
            let held = try? FileManager.default.contentsOfDirectory(
                at: holder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            guard let copy = held?.first, let file = workspaceFile(madeFrom: copy), places.contains(place(of: file)) else {
                return nil
            }
            return copy
        }
    }

    /// The same, for files that aren't imported after all: their viewing copies wait for an answer again.
    @discardableResult
    static func takeBack(_ files: [URL]) -> [URL] {
        let copies = viewingCopies(behind: files)
        for copy in copies {
            try? FileManager.default.removeItem(
                at: copy.deletingLastPathComponent().appendingPathComponent(addedAsName))
        }
        return copies
    }

    /// When an import ends (`RAGService.importEnded`). One in the library no longer needs its viewing copy. One that
    /// failed keeps it, with the reason, and it's shown again at the next launch. A full plan is no fault of the file's.
    static func importEnded(of file: URL, error: (any Error)?) {
        let copies = viewingCopies(behind: [file])
        guard let error else { return discardViewingCopies(copies) }
        guard !(error is DocumentQuotaError) else { return }
        for copy in copies {
            try? Data(error.localizedDescription.utf8).write(
                to: copy.deletingLastPathComponent().appendingPathComponent(failureName), options: .atomic)
        }
    }

    /// Why a viewing copy's import failed, if one did.
    static func failure(of copy: URL) -> String? {
        try? String(contentsOf: copy.deletingLastPathComponent().appendingPathComponent(failureName), encoding: .utf8)
    }

    /// Of the files an earlier run left, those to ask about. One whose import is still waiting in the queue isn't: the
    /// import decides. One whose file is a document's is in the library, and its copy goes: the app closed between the
    /// two.
    static func undecided(_ left: [URL], documents: [URL], importing: [URL]) -> [URL] {
        let imported = Set(documents.map(place))
        let queued = Set(importing.map(place))
        return left.filter { copy in
            guard let file = workspaceFile(madeFrom: copy) else { return true }
            if queued.contains(place(of: file)) { return false }
            guard imported.contains(place(of: file)) else { return true }
            discardViewingCopies([copy])
            return false
        }
    }

    /// A file's path in the workspace, which stays the same when the app's folder gets another one.
    private static func place(of file: URL) -> String {
        AppSupportPaths.relativePath(for: file) ?? file.standardizedFileURL.path
    }

    private static func fileNumber(of file: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.systemFileNumber] as? Int
    }

    /// The file types the app imports: the iOS picker and the Mac's open panel take these, and a
    /// folder's files are picked by them (5.7).
    ///
    /// Audio and video are the kinds the transcriber takes (`SpeechAnalyzerService.supportedExtensions`), one by one.
    /// Through 5.9 the general `.audio` and `.movie` were here, so FLAC, AVI and others could be chosen and then
    /// always failed to import (2026-12-24).
    static let importableTypes: [UTType] = {
        var types: [UTType] = [
            .pdf, .plainText, .text, .rtf, .commaSeparatedText,
            .image, .sourceCode, .json, .html,
            .mp3, .wav,
            .mpeg4Movie, .quickTimeMovie,
        ]
        let byExtension = [
            "md", "markdown",
            "doc", "docx", "xls", "xlsx", "ppt", "pptx",
            "pages", "numbers", "key",
            "xml", "yaml", "yml", "css", "scss", "sass", "sql", "sh", "zsh",
            "swift", "py", "js", "ts",
            "jsonl", "ndjson",
            "m4a", "aac", "aiff", "caf",
        ]
        types.append(contentsOf: byExtension.compactMap { UTType(filenameExtension: $0) })
        return types
    }()

    /// Copies files into the workspace, and for each folder among `urls`, the files inside it,
    /// through its subfolders, whose type the app imports (5.7). Through 5.6 a dropped folder was
    /// refused and the Mac's open panel couldn't choose one. Hidden files and packages are skipped,
    /// and at most `limit` files come from folders, so a large folder dropped by mistake doesn't
    /// queue thousands of files.
    static func copyIntoWorkspaceExpandingFolders(_ urls: [URL], limit: Int = 500, via: String = "panel") -> Staged {
        var files: [URL] = []
        var folders: [URL] = []
        var packages: [URL] = []
        for url in urls where url.isFileURL {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isDirectory != true {
                files.append(url)
            } else if values?.isPackage == true {
                packages.append(url)
            } else {
                folders.append(url)
            }
        }
        let listed = AppSupportPaths.ImportedFileList.saved()
        var staged = copyIntoWorkspace(files, listed: listed)
        staged.failures += packages.map {
            "\($0.lastPathComponent): This kind of file can't be imported. Export it as a PDF and add that instead."
        }
        var taken = 0
        var nested = 0
        for folder in folders where !staged.folderHadMore {
            let scoped = folder.startAccessingSecurityScopedResource()
            // One past the limit, to know whether anything is left out.
            let found = importableFiles(in: folder, limit: limit - taken + 1)
            let inside = Array(found.prefix(limit - taken))
            staged.folderHadMore = found.count > inside.count
            taken += inside.count
            if VerificationJournal.isEnabled {
                let top = folder.standardizedFileURL.path
                nested += inside.filter { $0.deletingLastPathComponent().standardizedFileURL.path != top }.count
            }
            let copied = copyIntoWorkspace(inside, listed: listed)
            staged.files += copied.files
            staged.failures += copied.failures
            if scoped { folder.stopAccessingSecurityScopedResource() }
        }
        // What a drop or the open panel brought in (5.8 journal): counts only.
        VerificationJournal.record(
            "import.drop",
            ["via": via, "files": "\(files.count)", "folders": "\(folders.count)", "fromFolders": "\(taken)",
                "nested": "\(nested)", "staged": "\(staged.files.count)"])
        if staged.folderHadMore {
            Log.warning(
                "[Import] Folders held more than \(limit) importable files; \(limit) were taken",
                category: .ingestion)
        }
        return staged
    }

    /// The files under `folder`, through its subfolders, whose type the app imports, in name order,
    /// at most `limit` of them. Hidden files and the insides of packages are skipped.
    static func importableFiles(in folder: URL, limit: Int) -> [URL] {
        guard limit > 0,
            let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey, .contentTypeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var found: [URL] = []
        for case let file as URL in walker {
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey])
            guard values?.isRegularFile == true,
                let type = values?.contentType ?? UTType(filenameExtension: file.pathExtension),
                importableTypes.contains(where: { type.conforms(to: $0) })
            else { continue }
            found.append(file)
            if found.count >= limit { break }
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Dates copies 30 days ahead while they wait for the import review or for the rest of a slow copy. iCloud sync moves
    /// files no document or queued import names once they are 15 minutes old, so an import confirmed after that failed
    /// (2026-12-24). A review can stay open for days on a Mac. `release` dates them now again, as they are queued.
    static func hold(_ files: [URL], now: Date = Date()) {
        for file in files {
            try? FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(30 * 86_400)], ofItemAtPath: file.path)
        }
    }

    static func release(_ files: [URL], now: Date = Date()) {
        for file in files {
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        }
    }

    /// Returns the workspace URLs of everything that copied successfully, and a line for each file that didn't.
    ///
    /// A failure is logged per file and skipped rather than aborting the batch,
    /// because dropping nine readable files because the tenth was unreadable is
    /// the worse outcome.
    ///
    /// The saved list is read once for all of them, and a file only when a listed document has its name: a drop on an
    /// iPhone or iPad is copied on the main thread.
    static func copyIntoWorkspace(_ urls: [URL], listed: AppSupportPaths.ImportedFileList? = nil) -> Staged {
        guard !urls.isEmpty else { return Staged() }

        let listed = listed ?? .saved()
        var staged = Staged()

        for url in urls {
            // Finder drops and open-panel selections both hand back the original
            // location, unlike the iOS picker's `asCopy: true`, so a sandboxed
            // build needs security-scoped access before reading. The call is
            // harmless when the URL carries no scope.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            do {
                let destinationURL = try AppSupportPaths.storeImportedFile(
                    named: url.lastPathComponent, digest: { AppSupportPaths.sha256(of: url) }, listed: listed,
                    put: { try AppSupportPaths.copyPickedFile(at: url, to: $0) })
                // Refresh the modification date so the workspace sync sweep does
                // not treat a just-imported file as stale.
                hold([destinationURL])
                staged.files.append(destinationURL)
                Log.debug("✓ Queued: \(url.lastPathComponent)", category: .ingestion)
            } catch {
                Log.error(
                    "❌ Error copying document \(url.lastPathComponent): \(error)",
                    category: .ingestion
                )
                staged.failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        return staged
    }
}


#if canImport(UIKit)
struct DocumentPicker: UIViewControllerRepresentable {
    let onDocumentsPicked: (ImportedFileStaging.Staged) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        VerificationJournal.record("picker.shown")
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: ImportedFileStaging.importableTypes, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = true  // Enable multiple file selection
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker

        init(_ parent: DocumentPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            // Process ALL selected files
            Log.debug("📚 Processing \(urls.count) selected file(s)...", category: .ingestion)

            guard !urls.isEmpty else { return }
            // Off the main thread, which stood still while large files were copied. The picker's own copies stay until
            // the app ends.
            let onDocumentsPicked = parent.onDocumentsPicked
            Task { @MainActor in onDocumentsPicked(await ImportedFileStaging.stageOffMainActor(urls)) }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
    }
}

#endif

#if !canImport(UIKit) && canImport(AppKit)
import AppKit

/// Native macOS document import.
///
/// This previously rendered "Document picker is unavailable on this platform."
/// Native macOS has no UIKit, so the whole `UIDocumentPickerViewController`
/// path compiled out and Mac users had no way to import anything through this
/// component. AppKit's `NSOpenPanel` is the direct equivalent.
///
/// The panel opens with `beginSheetModal(for:)`, never `runModal()`.
/// `runModal()` starts a nested modal loop, and AppKit refuses to start one
/// from inside a CATransaction commit, which is exactly where SwiftUI runs
/// `onAppear`. A macOS capture on 2026-08-27 recorded the result: three
/// `Suppressing invocation of -[NSApplication runModalForWindow:]` warnings,
/// an `_NSDetectedLayoutRecursion`, 2064 lines of window-chrome relayout, and
/// no panel on screen. `beginSheetModal(for:)` is asynchronous and carries no
/// such restriction.
enum MacDocumentImportPanel {
    /// Presents the open panel and hands back copies inside the workspace.
    ///
    /// `completion` receives nil when the user cancels.
    /// `folderFileLimit` caps the files a chosen folder brings in (5.7).
    static func present(
        contentTypes: [UTType] = acceptedContentTypes,
        folderFileLimit: Int = 500,
        completion: @escaping @MainActor (ImportedFileStaging.Staged?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        // A folder brings in the files inside it that the app imports (5.7).
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = contentTypes
        panel.message = "Select documents or folders to add to this library"
        panel.prompt = "Import"

        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, !panel.urls.isEmpty else {
                completion(nil)
                return
            }
            let chosen = panel.urls
            Log.debug(
                "📚 Processing \(chosen.count) selected file(s)...",
                category: .ingestion
            )
            Task { @MainActor in
                completion(
                    await ImportedFileStaging.stageExpandingFoldersOffMainActor(chosen, limit: folderFileLimit))
            }
        }

        // Attaching to the key window makes this a document-modal sheet, which
        // is the native idiom for an import triggered from that window. With no
        // window to attach to there is nothing to sheet onto, so fall back to a
        // free-floating panel rather than dropping the request.
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { handle(response) }
            }
        } else {
            panel.begin { response in
                MainActor.assumeIsolated { handle(response) }
            }
        }
    }

    /// The iOS picker's too.
    static let acceptedContentTypes: [UTType] = ImportedFileStaging.importableTypes
}

/// SwiftUI wrapper kept so shared call sites and `#Preview` still compile on
/// macOS. The library's Add Documents button calls `MacDocumentImportPanel`
/// directly rather than presenting this inside a sheet, because hosting an open
/// panel in a SwiftUI sheet stacks two windows for a single action.
struct DocumentPicker: View {
    let onDocumentsPicked: (ImportedFileStaging.Staged) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: DSSpacing.md) {
            Image(systemName: "doc.badge.plus")
                .font(.largeTitle)
                .foregroundStyle(Color.accentColor)
            Text("Choose documents to import")
                .font(.headline)
            Text("PDFs, Office files, text, code, images, audio, or video. Export Pages, Numbers "
                     + "and Keynote to PDF first.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Choose Files…") { present() }
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity)
        .padding(DSSpacing.lg)
        .onAppear { present() }
    }

    private func present() {
        MacDocumentImportPanel.present { staged in
            if let staged {
                onDocumentsPicked(staged)
            }
            dismiss()
        }
    }
}
#endif

#if !canImport(UIKit) && !canImport(AppKit)
struct DocumentPicker: View {
    let onDocumentsPicked: (ImportedFileStaging.Staged) -> Void
    var body: some View {
        VStack(spacing: DSSpacing.sm) {
            Image(systemName: "doc.badge.gearshape")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("Document picker is unavailable on this platform.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(DSSpacing.lg)
    }
}
#endif

#Preview {
    DocumentPicker(onDocumentsPicked: { _ in })
}
