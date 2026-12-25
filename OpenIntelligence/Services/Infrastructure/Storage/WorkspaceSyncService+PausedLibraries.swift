//
//  WorkspaceSyncService+PausedLibraries.swift
//  OpenIntelligence
//
//  Which libraries synced when the plan ended, so they sync again when it is back (5.9.1). Through 5.9 a lapse set them
//  to Local Only and kept no record, so a plan that came back left every one of them to be switched by hand, and one
//  empty answer from the App Store at launch did the same.
//

@preconcurrency import Foundation
import os

extension WorkspaceSyncService {
    /// The libraries here that stopped syncing with the plan.
    func pausedLibraries(in libraries: [KnowledgeContainer]) -> [KnowledgeContainer] {
        let paused = savedIds(Self.pausedLibraryIdsDefaultsKey)
        return libraries.filter { $0.syncMode == .localOnly && paused.contains($0.id.uuidString) }
    }

    /// The plan ended: the libraries that sync become Local Only in this device's saved list, and are returned. Their ids
    /// are noted first, so one is never Local Only here with no record of why. iCloud keeps its copy.
    nonisolated func pauseSyncedLibraries(
        _ libraries: [KnowledgeContainer], localRoot: URL
    ) throws -> [KnowledgeContainer] {
        let syncing = libraries.filter { $0.syncMode == .iCloudShared }
        guard !syncing.isEmpty else { return [] }
        let ids = Set(syncing.map(\.id))
        changeSavedIds(Self.pausedLibraryIdsDefaultsKey) { $0.formUnion(ids.map(\.uuidString)) }
        try setSyncMode(.localOnly, of: ids, localRoot: localRoot)
        // A conversation deleted meanwhile isn't deleted from the other devices when sync is back, as a document isn't.
        // Every library is Local Only now, and one left out here would lose what was noted of it.
        _ = conversationsDeletedWhileLocalOnly(localRoot: localRoot, localOnly: Set(libraries.map(\.id)))
        return syncing
    }

    /// Sets the libraries a lapse paused back to iCloud Sync in this device's saved list, and returns the ones it set.
    ///
    /// An id is kept until a whole pass has synced its library and a later one starts with it still in sync. The app's
    /// own copy of the list, saved from memory while a pass runs, can put Local Only back until it is reloaded.
    nonisolated func resumePausedLibraries(
        _ libraries: [KnowledgeContainer], localRoot: URL
    ) throws -> [KnowledgeContainer] {
        let paused = savedIds(Self.pausedLibraryIdsDefaultsKey)
        guard !paused.isEmpty else { return [] }
        let synced = savedIds(Self.syncedLibraryIdsDefaultsKey)
        let guide = defaults.string(forKey: ContainerService.guideLibraryIdKey)
        let done = libraries.filter {
            let id = $0.id.uuidString
            return id == guide || ($0.syncMode == .iCloudShared && synced.contains(id))
        }
        changeSavedIds(Self.pausedLibraryIdsDefaultsKey) { $0.subtract(done.map(\.id.uuidString)) }

        let returning = libraries.filter {
            $0.syncMode == .localOnly && paused.contains($0.id.uuidString) && $0.id.uuidString != guide
        }
        guard !returning.isEmpty else { return [] }
        try setSyncMode(.iCloudShared, of: Set(returning.map(\.id)), localRoot: localRoot)
        return returning
    }

    // MARK: - What a person reads

    /// "A", or "A" and "B", or "A", "B" and "C", or "A", "B" and 4 more.
    nonisolated static func listed(_ names: [String]) -> String {
        let quoted = names.map { "\u{201C}\($0)\u{201D}" }
        guard quoted.count > 1 else { return quoted.first ?? "" }
        guard quoted.count > 3 else { return "\(quoted.dropLast().joined(separator: ", ")) and \(quoted.last ?? "")" }
        return "\(quoted.prefix(2).joined(separator: ", ")) and \(quoted.count - 2) more"
    }

    nonisolated static func pausedMessage(_ names: [String]) -> String {
        names.count == 1
            ? "Your plan ended, so \(listed(names)) stopped syncing. It's still on this device, and syncs again when the plan is back."
            : "Your plan ended, so \(listed(names)) stopped syncing. They're still on this device, and sync again when the plan is back."
    }

    nonisolated static func resumedMessage(_ names: [String]) -> String {
        "Your plan is back, so \(listed(names)) \(names.count == 1 ? "syncs" : "sync") with iCloud again."
    }

    nonisolated static func movedOffElsewhereMessage(_ names: [String]) -> String {
        names.count == 1
            ? "\(listed(names)) was moved off iCloud on another device, so it stays on this device as Local Only."
            : "\(listed(names)) were moved off iCloud on another device, so they stay on this device as Local Only."
    }

    nonisolated static func leftInICloudMessage(_ names: [String]) -> String {
        "Your plan has no room on this device for \(listed(names)), which \(names.count == 1 ? "is" : "are") still in iCloud."
    }

    /// Says what the last pass found. The libraries left in iCloud are named once, and again when others join them.
    func notePassFindings() {
        let findings = passFindings.withLock { findings in
            defer { findings = SyncPassFindings() }
            return findings
        }
        if !findings.movedOffElsewhere.isEmpty {
            noteSync(Self.movedOffElsewhereMessage(findings.movedOffElsewhere))
            // The list on screen is read again, or its next save puts iCloud Sync back.
            observedWorkspaceChangeCount += 1
        }
        guard let left = findings.leftInICloud else { return }
        let ids = Set(left.map(\.id.uuidString))
        if !ids.isSubset(of: savedIds(Self.namedAsLeftInICloudDefaultsKey)) {
            noteSync(Self.leftInICloudMessage(left.map(\.name)))
        }
        changeSavedIds(Self.namedAsLeftInICloudDefaultsKey) { $0 = ids }
    }
}
