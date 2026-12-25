//
//  RerankerModelLocation.swift
//  OpenIntelligence
//
//  Where the reranker is loaded from, so Core ML's compiled Neural Engine form is found again (5.8).
//

import CoreML
import CryptoKit
import Foundation

/// Where the reranker is loaded from (5.8).
///
/// Core ML keeps the Neural Engine form it compiles for a model under a key that includes the model's location. On an
/// M3 Pro (2026-11-12) the bundled `ReRankerModel.mlmodelc` loaded in 17 to 20 s in the first process and in 0.2 s in
/// every later one; the same files copied to another folder compiled again (21 s), and touching them did not. On the
/// owner's iPhone the load compiled again on most launches (journal `reranker.load`, about 30 loads of 20 to 130 s from
/// 2026-11-09 to 12, most with no install between) and left 202 compiled copies, 1.47 GB, in the app's
/// `Library/Caches`. Loading a copy kept at one path in Application Support, named by the model's own fingerprint,
/// keeps that location the same across launches, and across installs and updates that ship the same model. A new
/// model gets a new name, and the copy of the old one is removed. If the copy cannot be made, the bundled model loads,
/// as before.
nonisolated enum RerankerModelLocation {
    static let folderName = "Models"
    static let appGroup = "group.Gunndamental.OpenIntelligence"
    private static let completeSuffix = ".complete"
    private static let stagingPrefix = ".staging-"
    /// Held while a finished copy is put in place. Two loads of one model can run at once (5.9.1).
    private static let placing = NSLock()
    /// Files up to this size are hashed whole; larger ones (the weights) by name and size, which change with them.
    private static let hashWholeUnderBytes = 1_048_576

    /// The model to load: the fixed-path copy of a compiled `.mlmodelc`, or of what an `.mlpackage` compiles to. `bundled`
    /// itself when it is anything else, Application Support cannot be found, or the copy cannot be made. The Swift package
    /// ships the `.mlpackage`, which Core ML doesn't load, so through 5.9 every import in it failed (2026-12-24).
    static func loadURL(for bundled: URL, fileManager: FileManager = .default) -> (url: URL, fixedPath: Bool) {
        // The app group's folder first (2026-11-13): the app's own data folder gets a new address at each install (five
        // in one day's trace on the owner's iPhone), so a copy in Application Support was at a new path after every
        // install and Core ML compiled again, 36 to 90 s each time, with nothing clearing its cache. Whether the group
        // folder's address survives an install is being measured on his iPhone (`reranker.load` after two installs).
        #if OPENINTELLIGENCE_ENGINE_SDK
            // The engine's own storage folder. The group is the app's, and a `Models` folder in Application Support can
            // be the other app's.
            let root: URL? = OpenIntelligenceRuntimePaths.serviceFolder("OpenIntelligence")
        #else
            let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
                .appendingPathComponent("Library/Application Support", isDirectory: true)
            let root = group ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        #endif
        guard ["mlmodelc", "mlpackage"].contains(bundled.pathExtension), let root,
            let copy = stableCopy(of: bundled, under: root, fileManager: fileManager)
        else { return (bundled, false) }
        return (copy, true)
    }

    /// The copy of `bundled` under `root/Models`, made when missing; nil when it cannot be made.
    static func stableCopy(of bundled: URL, under root: URL, fileManager: FileManager = .default) -> URL? {
        guard let fingerprint = fingerprint(of: bundled, fileManager: fileManager) else { return nil }
        let base = bundled.deletingPathExtension().lastPathComponent
        let folder = root.appendingPathComponent(folderName, isDirectory: true)
        let name = "\(base)-\(fingerprint).mlmodelc"
        let target = folder.appendingPathComponent(name, isDirectory: true)
        // A marker beside the copy, written last, so a copy cut short by the app ending is never loaded.
        let marker = folder.appendingPathComponent(name + completeSuffix)
        func isMade() -> Bool {
            fileManager.fileExists(atPath: marker.path) && fileManager.fileExists(atPath: target.path)
        }
        if isMade() { return target }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            var excluded = URLResourceValues()
            excluded.isExcludedFromBackup = true
            var folderURL = folder
            try? folderURL.setResourceValues(excluded)
            let staging = folder.appendingPathComponent(
                "\(stagingPrefix)\(base)-\(UUID().uuidString)", isDirectory: true)
            defer { try? fileManager.removeItem(at: staging) }
            if bundled.pathExtension == "mlpackage" {
                let compiled = try MLModel.compileModel(at: bundled)
                // It's in the temporary folder, and stayed there when the move failed, as on a full disk.
                defer { try? fileManager.removeItem(at: compiled) }
                try fileManager.moveItem(at: compiled, to: staging)
            } else {
                try fileManager.copyItem(at: bundled, to: staging)
            }
            placing.lock()
            defer { placing.unlock() }
            // Another load can have finished meanwhile, and its copy may be loading now.
            if isMade() { return target }
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            try fileManager.moveItem(at: staging, to: target)
            guard fileManager.createFile(atPath: marker.path, contents: Data()) else { return nil }
            removeOtherCopies(of: base, keeping: name, in: folder, fileManager: fileManager)
            return target
        } catch {
            return isMade() ? target : nil
        }
    }

    /// A short hash of the model's files: every relative path and size, and the bytes of every file under 1 MB (the
    /// program, metadata and model description). Nil when the folder cannot be read.
    static func fingerprint(of model: URL, fileManager: FileManager = .default) -> String? {
        guard
            let enumerator = fileManager.enumerator(
                at: model, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [])
        else { return nil }
        var entries: [(path: String, size: Int, url: URL)] = []
        let rootPath = model.standardizedFileURL.path
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                values.isRegularFile == true
            else { continue }
            let relative = String(file.standardizedFileURL.path.dropFirst(rootPath.count))
            entries.append((relative, values.fileSize ?? 0, file))
        }
        guard !entries.isEmpty else { return nil }
        var hasher = SHA256()
        for entry in entries.sorted(by: { $0.path < $1.path }) {
            hasher.update(data: Data("\(entry.path)|\(entry.size)\n".utf8))
            if entry.size < hashWholeUnderBytes {
                guard let bytes = try? Data(contentsOf: entry.url) else { return nil }
                hasher.update(data: bytes)
            }
        }
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Removes earlier copies of the same model, their markers, and its staging folders left by a load cut short, with
    /// those of 5.8 and 5.9, whose names don't say the model.
    private static func removeOtherCopies(
        of base: String, keeping name: String, in folder: URL, fileManager: FileManager
    ) {
        guard let items = try? fileManager.contentsOfDirectory(atPath: folder.path) else { return }
        for item in items where item != name && item != name + completeSuffix {
            if item.hasPrefix(base + "-") || item.hasPrefix(stagingPrefix + base + "-")
                || (item.hasPrefix(stagingPrefix) && UUID(uuidString: String(item.dropFirst(stagingPrefix.count))) != nil)
            {
                try? fileManager.removeItem(at: folder.appendingPathComponent(item))
            }
        }
    }
}
