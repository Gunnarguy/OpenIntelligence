//
//  ChatAttachmentFiles.swift
//  OpenIntelligence
//
//  Where a file or photo attached in Chat waits until its import has a copy of its own.
//

import Foundation

/// Each attachment gets a folder of its own inside `Documents/ChatAttachments`, so it keeps its name. Through 5.9 the
/// name started with a random id, which became the document's name in the library, and nothing ever removed the copy,
/// so it outlived the document (2026-12-24).
nonisolated enum ChatAttachmentFiles {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChatAttachments", isDirectory: true)
    }

    /// Where a new attachment called `name` goes, with its folder made.
    static func newURL(named name: String, in folder: URL = ChatAttachmentFiles.folder) throws -> URL {
        let holder = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "-")
        return holder.appendingPathComponent(safe.isEmpty ? "Document" : safe)
    }

    /// Copies the files a person picked here. One that can't be added has a line with its name and the reason, as in
    /// Documents. Through 5.9 it was left out with no word (found 2026-12-25).
    static func copy(_ picked: [URL], in folder: URL = ChatAttachmentFiles.folder) -> ImportedFileStaging.Staged {
        var staged = ImportedFileStaging.Staged()
        for url in picked {
            // The Mac's panel hands back the original's place, which a sandboxed app may read only in between these.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let (file, name) = try AppSupportPaths.pickedFile(at: url)
                let copy = try newURL(named: name, in: folder)
                try FileManager.default.copyItem(at: file, to: copy)
                staged.files.append(copy)
            } catch {
                Log.error("[ChatAttachmentFiles] Copy failed: \(error)", category: .ingestion)
                staged.failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return staged
    }

    /// A photo's file name: the one it has in the photo library, or what it is and when, as a scan is named.
    static func photoName(suggested: String? = nil, now: Date = Date()) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let stem = (suggested ?? "").components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard stem.isEmpty else { return "\(stem).jpg" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "Photo \(formatter.string(from: now)).jpg"
    }

    /// Deletes copies this folder holds, once their import has its own or the person took them out of the question. A
    /// file anywhere else is the person's own (the Mac's photo panel hands those over) and is never touched.
    static func remove(_ urls: [URL], in folder: URL = ChatAttachmentFiles.folder) {
        let root = folder.standardizedFileURL.path
        for url in urls {
            let file = url.standardizedFileURL
            let holder = file.deletingLastPathComponent()
            if holder.deletingLastPathComponent().path == root {
                try? FileManager.default.removeItem(at: holder)
            } else if holder.path == root {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Deletes the copies whose exact contents a document in a library holds: what 5.9 and earlier left behind, and an
    /// import that ended after the app closed. A copy with no such document stays, because it can be the only one (a
    /// photo whose import failed). So do a file the import queue still names, and one attached since `launch`, which can
    /// be waiting under the text field.
    static func removeCopies(
        of documents: [URL], in folder: URL = ChatAttachmentFiles.folder, except queued: Set<String>,
        addedBefore launch: Date = .distantFuture
    ) {
        let copies = contents(of: folder).filter { entry in
            let added = (try? FileManager.default.attributesOfItem(atPath: entry.path))?[.creationDate] as? Date
            return added.map { $0 < launch } ?? false
        }.flatMap { entry -> [URL] in
            let inside = contents(of: entry)
            return inside.isEmpty ? [entry] : inside
        }
        removeCopies(copies.filter { !queued.contains($0.standardizedFileURL.path) }, heldBy: documents, in: folder)
    }

    /// The same for one batch's copies, when some of its files were not imported.
    static func removeCopies(
        _ copies: [URL], heldBy documents: [URL], in folder: URL = ChatAttachmentFiles.folder
    ) {
        guard !copies.isEmpty else { return }
        // A document's file takes a number when its name was taken ("Lease-2.pdf"), and its copy has the name without it.
        var held: [String: [URL]] = [:]
        for document in documents {
            let name = document.lastPathComponent
            let plain = name.replacingOccurrences(of: #"-\d+(?=\.[^.]*$|$)"#, with: "", options: .regularExpression)
            for each in Set([name, plain]) { held[each, default: []].append(document) }
        }
        // A record from an old version can name the attached file itself, which is then the document's only file.
        let own = Set(documents.map { $0.standardizedFileURL.path })
        remove(
            copies.filter { copy in
                !own.contains(copy.standardizedFileURL.path)
                    && (held[copy.lastPathComponent] ?? []).contains {
                        FileManager.default.contentsEqual(atPath: copy.path, andPath: $0.path)
                    }
            }, in: folder)
    }

    /// The files a saved import queue (`AppSupportPaths.ingestionQueueURL`) still names, or nil when it can't be read.
    /// The queue is put back into memory some time after the documents are, so a sweep at launch reads the file.
    static func paths(inSavedQueue data: Data) -> Set<String>? {
        guard let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let items = saved["items"] as? [[String: Any]]
        else { return nil }
        // An import that is complete has its own copy.
        let waiting = items.filter { $0["stage"] as? String != "complete" }.compactMap { $0["url"] as? String }
        return Set(waiting.compactMap { URL(string: $0)?.standardizedFileURL.path })
    }

    /// What a folder holds, under the folder's own path: listed by URL, "/var/…" can come back as "/private/var/…".
    private static func contents(of folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.map { folder.appendingPathComponent($0) }
    }
}

/// The photos of one pick, in the order they were chosen. They load at the same time and finish in any order, on
/// background threads.
nonisolated final class PickedPhotos: @unchecked Sendable {
    private let lock = NSLock()
    private var saved: [Int: URL] = [:]

    func add(_ url: URL, at index: Int) {
        lock.withLock { saved[index] = url }
    }

    var inOrder: [URL] {
        lock.withLock { saved.sorted { $0.key < $1.key }.map(\.value) }
    }
}
