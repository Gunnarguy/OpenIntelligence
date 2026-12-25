//
//  OpenedFilesSheet.swift
//  OpenIntelligence
//

import QuickLook
import SwiftUI

/// Files another app handed over ("Open in OpenIntelligence" from Files, Mail or AirDrop, or a file
/// opened with the app on the Mac), shown before anything is added (5.7). Each file opens in Quick
/// Look, read-only, and nothing joins a library until Add to Library; Don't Add removes the app's
/// copies. Through the first 5.7 builds a file handed over was imported at
/// once. The system's document browser (`DocumentGroup`) was not used: it would make a document
/// window part of the app's launch, for a file the person may not keep. The library the files go to
/// is chosen here, with the same chips the Documents screen uses, and starts on the open library.
/// Files the app was closed on before either was tapped are shown here again at its next launch (5.9.1), and so are those
/// whose import failed, with the reason. A review that is cancelled comes back here, so each file is added or refused.
struct OpenedFilesSheet: View {
    let files: [URL]
    let libraries: [KnowledgeContainer]
    let documentCount: (UUID) -> Int
    let onAdd: (UUID?) -> Void
    let onDiscard: () -> Void

    @State private var previewing: URL?
    @State private var libraryId: UUID?

    init(
        files: [URL], libraries: [KnowledgeContainer], initialLibraryId: UUID?,
        documentCount: @escaping (UUID) -> Int, onAdd: @escaping (UUID?) -> Void, onDiscard: @escaping () -> Void
    ) {
        self.files = files
        self.libraries = libraries
        self.documentCount = documentCount
        self.onAdd = onAdd
        self.onDiscard = onDiscard
        _libraryId = State(initialValue: initialLibraryId)
    }

    /// The files a tapped button was about: those on screen at the tap. One that comes while the sheet is closing isn't
    /// among them, so Don't Add never removes a file the person wasn't shown (2026-12-24).
    private static var answered: Set<URL> = []

    static func answer(_ files: [URL]) { answered.formUnion(files) }

    /// Which of these files were answered, each given once.
    static func takeAnswered(from files: [URL]) -> [URL] {
        let taken = files.filter(answered.contains)
        answered.subtract(taken)
        return taken
    }

    /// Whether files an earlier run left have been on screen in this one.
    private(set) static var hasShownEarlierFiles = false

    private var libraryName: String {
        libraries.first { $0.id == libraryId }?.name ?? "Library"
    }

    var body: some View {
        NavigationStack {
            let earlier = Set(files.filter { ImportedFileStaging.isFromAnEarlierRun($0) })
            let unreadable = Set(DocumentImportReview(urls: files).unreadable)
            List {
                Section {
                    ForEach(files, id: \.self) { file in
                        Button {
                            previewing = file
                            VerificationJournal.record("openedFiles.preview", ["type": file.pathExtension.lowercased()])
                        } label: {
                            HStack(spacing: DSSpacing.md) {
                                Image(systemName: Self.symbol(for: file))
                                    .font(.title3)
                                    .foregroundStyle(DSColors.accent)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                                    Text(file.lastPathComponent)
                                        .font(.subheadline)
                                        .foregroundStyle(DSColors.primaryText)
                                        .lineLimit(2)
                                    Text(
                                        Self.detail(
                                            of: file,
                                            openedEarlier: earlier.count < files.count && earlier.contains(file),
                                            unreadable: unreadable.contains(file)))
                                        .font(.caption)
                                        .foregroundStyle(DSColors.secondaryText)
                                    if let failure = ImportedFileStaging.failure(of: file) {
                                        Text("Its import failed: \(failure)")
                                            .font(.caption)
                                            .foregroundStyle(DSColors.secondaryText)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "eye")
                                    .foregroundStyle(DSColors.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the file without adding it")
                    }
                } footer: {
                    Text(
                        Self.footer(
                            files: files.count, openedEarlier: earlier.count, unreadable: unreadable.count))
                }

                if libraries.count > 1 {
                    Section("Add to") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: DSSpacing.sm) {
                                ForEach(libraries) { library in
                                    let count = documentCount(library.id)
                                    ContainerPill(
                                        container: library,
                                        isSelected: library.id == libraryId,
                                        canDelete: false,
                                        badgeText: count > 0 ? "\(count)" : nil,
                                        badgeStyle: .count,
                                        onSelect: { libraryId = library.id }
                                    )
                                }
                            }
                            .padding(.vertical, DSSpacing.xs)
                        }
                    }
                }
            }
            .navigationTitle(files.count == 1 ? "Opened File" : "\(files.count) Opened Files")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Don't Add", role: .cancel) {
                        VerificationJournal.record(
                            "openedFiles.decided", ["decision": "discard", "files": "\(files.count)"])
                        Self.answer(files)
                        onDiscard()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to \(libraryName)") {
                        VerificationJournal.record("openedFiles.decided", ["decision": "add", "files": "\(files.count)"])
                        Self.answer(files)
                        onAdd(libraryId)
                    }
                        .fontWeight(.semibold)
                        .disabled(unreadable.count == files.count)
                }
            }
        }
        .quickLookPreview($previewing, in: files)
        .macSheetFrame(width: 520, height: 480)
        .onChange(of: files, initial: true) { _, shown in
            if shown.contains(where: { ImportedFileStaging.isFromAnEarlierRun($0) }) { Self.hasShownEarlierFiles = true }
        }
        #if DEBUG
            .onAppear { VerificationJournal.record("openedFiles.shown", ["files": "\(files.count)"]) }
        #endif
    }

    /// - Parameter openedEarlier: how many of the files an earlier run left.
    /// - Parameter unreadable: how many are of a kind the app can't import.
    nonisolated static func footer(files: Int, openedEarlier: Int, unreadable: Int = 0) -> String {
        var parts: [String] = []
        if openedEarlier > 0 {
            let which =
                openedEarlier < files ? "\(openedEarlier) of these files" : files == 1 ? "this file" : "these files"
            parts.append("You opened \(which) earlier and \(openedEarlier == 1 ? "it wasn't" : "they weren't") added.")
        }
        parts.append("Tap a file to look at it.")
        if unreadable == files {
            parts.append(
                files == 1
                    ? "This kind of file can't be imported. Convert it to another kind and open that instead."
                    : "These kinds of files can't be imported. Convert them to another kind and open those instead.")
        } else {
            parts.append("Nothing is added until you add it.")
            if unreadable > 0 {
                parts.append(
                    "\(unreadable) of these files can't be imported as \(unreadable == 1 ? "it is" : "they are").")
            }
        }
        return parts.joined(separator: " ")
    }

    /// The file's kind and size, read from the copy: "PDF, 2.4 MB". Among files opened just now, one an earlier run left
    /// says so, and so does one of a kind the app can't import.
    nonisolated static func detail(of file: URL, openedEarlier: Bool = false, unreadable: Bool = false) -> String {
        let values = try? file.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey])
        var parts = [values?.localizedTypeDescription ?? file.pathExtension.uppercased()]
        if let size = values?.fileSize {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        if openedEarlier { parts.append("opened earlier") }
        if unreadable { parts.append("can't be imported as it is") }
        return parts.joined(separator: ", ")
    }

    nonisolated static func symbol(for file: URL) -> String {
        switch file.pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "png", "jpg", "jpeg", "heic", "gif", "tiff": return "photo"
        case "mp3", "m4a", "wav", "caf", "aiff": return "waveform"
        case "mp4", "mov", "m4v": return "film"
        case "csv", "xlsx", "numbers": return "tablecells"
        case "json", "jsonl", "ndjson": return "curlybraces"
        default: return "doc.text"
        }
    }
}
