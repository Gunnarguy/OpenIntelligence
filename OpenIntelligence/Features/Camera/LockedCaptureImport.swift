//
//  LockedCaptureImport.swift
//  OpenIntelligence
//
//  Pages scanned from the Lock Screen (5.7).
//

import Foundation

#if os(iOS) && canImport(LockedCameraCapture)
    import LockedCameraCapture
#endif

/// Takes the pages OpenIntelligence's Lock Screen camera kept (`OpenIntelligenceCapture`, 5.7) and stores them in the
/// imported-documents folder, so the Documents screen runs its plan check and import review on them and adds them to
/// the library that is open (`AppNavigationRequest`, `.importFiles`). The camera keeps each photo in its session's
/// folder, which is in the app's own data container; the app lists those folders with
/// `LockedCameraCaptureManager.sessionContentURLs` (developer.apple.com, read 2026-10-17). A photo is removed from its
/// session folder once it has been copied, so it is added once, and a folder whose photos were all stored is handed
/// back to the system with `invalidateSessionContent(at:)` (the iOS 27 SDK's interface, read 2026-10-17).
///
/// Only as many photos are taken as the plan has room for: the Documents screen removes a handed-over file it can't
/// add, and the camera's copy is the only one (review of 2026-10-17). The rest wait in the camera's folder.
nonisolated enum LockedCaptureImport {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "png"]

    /// One run at a time across windows, as for the share inbox: two windows that become active together would each
    /// copy a page before either had removed it.
    @MainActor private static var isTaking = false
    /// A folder arrived while a run was on, after that run had read the list, so the run reads it once more.
    @MainActor private static var cameWhileTaking = false
    /// The folders the last finished run had read, nil before the first, and the photos that still waited after it.
    @MainActor private static var lastRead: Set<String>?
    @MainActor private static var lastWaiting = 0

    /// Copies the photos in the folders into the imported-documents folder, oldest name first and at most `limit` of
    /// them, and removes each one from its folder once it is copied. Returns the copies, and the folders whose photos
    /// were all stored, for the system to remove. `store` stands in for the copy in tests.
    static func takeAll(
        from folders: [URL],
        atMost limit: Int = .max,
        store: (URL) throws -> URL = { try IntentSupport.copyIntoImports($0) }
    ) -> (staged: [URL], finished: [URL]) {
        let fileManager = FileManager.default
        var staged: [URL] = []
        var finished: [URL] = []
        for folder in folders {
            let photos = photos(in: folder)
            var storedAll = true
            for photo in photos {
                guard staged.count < limit, let copy = try? store(photo) else {
                    storedAll = false
                    continue
                }
                staged.append(copy)
                try? fileManager.removeItem(at: photo)
            }
            if storedAll { finished.append(folder) }
        }
        return (staged, finished)
    }

    /// The photos waiting in the folders.
    static func waitingCount(in folders: [URL]) -> Int {
        folders.reduce(0) { $0 + photos(in: $1).count }
    }

    private static func photos(in folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
    }

    /// The photos the Lock Screen camera kept and the plan has room for, copied and taken from it, and how many still
    /// wait; nothing on the Mac, which has no such camera. While another window is taking them it takes nothing and gives
    /// the last run's count, which has been said already: a 0 made the app say the same pages wait a second time.
    @MainActor
    static func takeFromTheLockScreen(atMost limit: Int) async -> (staged: [URL], waiting: Int) {
        guard !isTaking else {
            cameWhileTaking = true
            return ([], lastWaiting)
        }
        isTaking = true
        defer { isTaking = false }
        cameWhileTaking = false
        var taken = await takeAndRelease(atMost: limit)
        while cameWhileTaking {
            cameWhileTaking = false
            let more = await takeAndRelease(atMost: max(0, limit - taken.staged.count))
            taken = (taken.staged + more.staged, more.waiting, more.read)
        }
        lastRead = Set(taken.read.map(\.standardizedFileURL.path))
        lastWaiting = taken.waiting
        return (taken.staged, taken.waiting)
    }

    /// Whether `folders` holds one the last run hadn't read. No before the first run, which reads them all.
    static func holdsANewFolder(_ folders: [URL], since read: Set<String>?) -> Bool {
        guard let read else { return false }
        return folders.contains { !read.contains($0.standardizedFileURL.path) }
    }

    /// Calls `arrived` for each session folder the system hands over from now on, until the task is cancelled. Apple's
    /// guide says the newest folder "may become available shortly after your app launches" (Creating a camera experience
    /// for the Lock Screen, read 2026-12-24), so the list read as the app comes forward can miss the page just taken.
    @MainActor
    static func whenAFolderArrives(_ arrived: @MainActor () -> Void) async {
        #if os(iOS) && canImport(LockedCameraCapture)
            for await update in LockedCameraCaptureManager.shared.sessionContentUpdates {
                if case .removed = update { continue }
                // The first update lists what's there already. A folder that came between the app's own read and now is
                // only in it; one that waits for room in the plan is no news.
                if case .initial(let folders) = update, !isTaking, !holdsANewFolder(folders, since: lastRead) { continue }
                // A run that is on reads the list again, within the room it was given.
                if isTaking { cameWhileTaking = true } else { arrived() }
            }
        #endif
    }

    /// Off the main actor: the copies are photos of several megabytes.
    @concurrent
    private static func takeAndRelease(atMost limit: Int) async -> (staged: [URL], waiting: Int, read: [URL]) {
        #if os(iOS) && canImport(LockedCameraCapture)
            let manager = LockedCameraCaptureManager.shared
            let folders = manager.sessionContentURLs
            let taken = takeAll(from: folders, atMost: limit)
            for folder in taken.finished {
                // A failure leaves the folder, which the next run hands back again.
                try? await manager.invalidateSessionContent(at: folder)
            }
            return (taken.staged, waitingCount(in: folders), folders)
        #else
            return ([], 0, [])
        #endif
    }
}
