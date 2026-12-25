//
//  UnreadableList.swift
//  OpenIntelligence
//

import CryptoKit
import Foundation

/// What happens to a saved list of libraries or documents that this version cannot read.
///
/// Through 5.9 such a list read as an empty one: the next save wrote only what was in memory over it, and the next launch
/// removed the stored text of every document the new list left out (found 2026-12-24, by reading the code). Now the
/// entries that can be read are used, the whole file is kept beside the lists first, and nothing is swept as left over
/// while a kept file is there (`RAGService.removeTextOfUnfinishedImports`, `rebuildLocalSearchIndexesFromCanonicalState`).
nonisolated enum UnreadableList {
    struct NewerFormat: LocalizedError {
        let list: String
        var errorDescription: String? {
            "Some entries of \(list) in iCloud can't be read by this version, so it was left as it is."
        }
    }

    /// One entry of a list, or nothing when that entry cannot be read.
    private struct Readable<Entry: Decodable>: Decodable {
        let entry: Entry?
        init(from decoder: any Decoder) throws { entry = try? Entry(from: decoder) }
    }

    /// Where the unreadable files are kept. On this device only: no sync pass reads it.
    static var folder: URL { AppSupportPaths.baseDir().appendingPathComponent("UnreadableLists", isDirectory: true) }

    /// The entries of one of this device's lists. When some cannot be read, the file is kept first, and a file that
    /// cannot be kept throws, so the caller's write over it does not happen.
    static func entries<Entry: Decodable>(
        _ type: Entry.Type, in data: Data, of url: URL, keepingIn folder: URL = folder
    ) throws -> [Entry] {
        if let all = try? JSONDecoder().decode([Entry].self, from: data) { return all }
        try keep(data, of: url, in: folder)
        return (try? JSONDecoder().decode([Readable<Entry>].self, from: data))?.compactMap(\.entry) ?? []
    }

    /// `entries` for a whole list type. `KnowledgeContainer` can be decoded on the main actor only, and a sync pass runs
    /// off it; its list has no such limit.
    static func entries<List: Decodable & RangeReplaceableCollection>(
        ofList type: List.Type, in data: Data, of url: URL, keepingIn folder: URL = folder
    ) throws -> List {
        if let all = try? JSONDecoder().decode(type, from: data) { return all }
        try keep(data, of: url, in: folder)
        var readable = List()
        for entry in (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? [] {
            guard let alone = try? JSONSerialization.data(withJSONObject: [entry]),
                let decoded = try? JSONDecoder().decode(type, from: alone)
            else { continue }
            readable.append(contentsOf: decoded)
        }
        return readable
    }

    /// The entries of a list other devices write too. One with entries this version cannot read throws, so a device on
    /// an older version never writes a newer one's entries away. A file that is no list at all is kept and counts as
    /// empty. For iCloud's libraries and documents a pass doesn't get this far: it reads both whole first, and one it
    /// can't read stops it before anything is written (`WorkspaceSyncError.listUnreadable`).
    static func sharedEntries<List: Decodable & RangeReplaceableCollection>(
        ofList type: List.Type, in data: Data, of url: URL, keepingIn folder: URL = folder
    ) throws -> List {
        if let all = try? JSONDecoder().decode(type, from: data) { return all }
        if (try? JSONSerialization.jsonObject(with: data)) is [Any] { throw NewerFormat(list: url.lastPathComponent) }
        try keep(data, of: url, in: folder)
        return List()
    }

    /// Whether a list of this name was kept because it could not be read.
    static func isKept(_ url: URL, in folder: URL = folder) -> Bool {
        let prefix = url.deletingPathExtension().lastPathComponent + "-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.hasPrefix(prefix) }
    }

    /// Named from the bytes, so reading the same file again keeps one copy.
    private static func keep(_ data: Data, of url: URL, in folder: URL) throws {
        let digest = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
        let name = url.deletingPathExtension().lastPathComponent
        let kept = folder.appendingPathComponent("\(name)-\(digest).\(url.pathExtension)")
        guard !FileManager.default.fileExists(atPath: kept.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: kept, options: .atomic)
        Log.error("[UnreadableList] \(url.lastPathComponent) could not be read in full; it is kept as \(kept.lastPathComponent)")
        VerificationJournal.record("list.unreadableKept", ["list": name, "bytes": "\(data.count)"])
    }
}
