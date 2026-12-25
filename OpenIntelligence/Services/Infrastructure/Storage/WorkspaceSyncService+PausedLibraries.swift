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
        changeSavedIds(Self.copiesLeftInICloudDefaultsKey) { $0.formUnion(ids.map(\.uuidString)) }
        noteModeSetBySync(.localOnly, for: ids)
        try setSyncMode(.localOnly, of: ids, localRoot: localRoot)
        // A conversation deleted meanwhile isn't deleted from the other devices when sync is back, as a document isn't.
        // Every library is Local Only now, and one left out here would lose what was noted of it.
        _ = conversationsDeletedWhileLocalOnly(localRoot: localRoot, localOnly: Set(libraries.map(\.id)))
        return syncing
    }

    /// Sets the libraries a lapse paused back to iCloud Sync in this device's saved list, and returns the ones it set.
    ///
    /// An id is kept until a whole pass has synced its library, the app's own list says iCloud Sync too, and a later pass
    /// starts with it still in sync. That list, saved from memory while an import runs, puts Local Only back until then.
    nonisolated func resumePausedLibraries(
        _ libraries: [KnowledgeContainer], localRoot: URL
    ) throws -> [KnowledgeContainer] {
        let paused = savedIds(Self.pausedLibraryIdsDefaultsKey)
        guard !paused.isEmpty else { return [] }
        let synced = savedIds(Self.syncedLibraryIdsDefaultsKey)
        let guide = defaults.string(forKey: ContainerService.guideLibraryIdKey)
        let notTakenYet = modesSetBySync()
        let done = libraries.filter {
            let id = $0.id.uuidString
            return id == guide || ($0.syncMode == .iCloudShared && synced.contains(id) && notTakenYet[id] == nil)
        }
        changeSavedIds(Self.pausedLibraryIdsDefaultsKey) { $0.subtract(done.map(\.id.uuidString)) }

        let returning = libraries.filter {
            $0.syncMode == .localOnly && paused.contains($0.id.uuidString) && $0.id.uuidString != guide
        }
        guard !returning.isEmpty else { return [] }
        noteModeSetBySync(.iCloudShared, for: Set(returning.map(\.id)))
        try setSyncMode(.iCloudShared, of: Set(returning.map(\.id)), localRoot: localRoot)
        return returning
    }

    // MARK: - A sync mode a pass set, and the app's own list

    nonisolated func modesSetBySync() -> [String: String] {
        defaults.dictionary(forKey: Self.modesSetBySyncDefaultsKey) as? [String: String] ?? [:]
    }

    nonisolated func noteModeSetBySync(_ mode: LibrarySyncMode, for libraries: Set<UUID>) {
        guard !libraries.isEmpty else { return }
        var modes = modesSetBySync()
        for library in libraries { modes[library.uuidString] = mode.rawValue }
        defaults.set(modes, forKey: Self.modesSetBySyncDefaultsKey)
    }

    /// Puts the sync modes a pass set in the app's own list of libraries. The list isn't read again while an import runs,
    /// and the import saves all of it, so the mode a pass had changed on disk was changed back (found 2026-12-24).
    func takeModesSetBySync(into service: ContainerService) {
        let modes = modesSetBySync()
        guard !modes.isEmpty else { return }
        let list = localWorkspaceRoot.appendingPathComponent("containers.json")
        let saved = (try? Self.readJSONIfPresent([KnowledgeContainer].self, from: list)) ?? []
        for library in service.containers {
            guard let mode = modes[library.id.uuidString].flatMap(LibrarySyncMode.init(rawValue:)) else { continue }
            let savedMode = saved.first { $0.id == library.id }?.syncMode ?? mode
            guard library.syncMode != mode || savedMode != mode else { continue }
            var now = library
            now.syncMode = mode
            service.updateContainer(now)
        }
        defaults.removeObject(forKey: Self.modesSetBySyncDefaultsKey)
    }

    // MARK: - Has the plan ended?

    /// What the App Store's answers so far say of a plan it doesn't show.
    nonisolated enum PlanEnd: String, Sendable {
        /// The purchase was refunded, and this account has no other that is good.
        case ended
        /// It showed none in two launches.
        case notShownTwice
        /// It showed none once. That happens to people whose plan goes on, so nothing is paused for it.
        case unconfirmed
    }

    nonisolated private static let planEndDefaultsKey = "openIntelligence.workspaceSync.planEnd"
    nonisolated private static let planNotShownInLaunchDefaultsKey = "openIntelligence.workspaceSync.planNotShownInLaunch"
    nonisolated private static let thisLaunch = UUID().uuidString
    /// Made once on each device, in a folder that backups leave out. A phone restored from a backup has the note of the
    /// other phone's launch, and its own first launch counted as the second.
    nonisolated private static let thisDevice: String = {
        let file = URL.cachesDirectory.appendingPathComponent("plan-answers-device")
        if let mark = try? String(contentsOf: file, encoding: .utf8), !mark.isEmpty { return mark }
        let mark = UUID().uuidString
        try? mark.write(to: file, atomically: true, encoding: .utf8)
        return mark
    }()

    nonisolated static func planEnd(defaults: UserDefaults) -> PlanEnd {
        defaults.string(forKey: planEndDefaultsKey).flatMap(PlanEnd.init(rawValue:)) ?? .unconfirmed
    }

    /// Notes an answer of the App Store's (`EntitlementStore`). Only iCloud Sync goes by it: the plan, its limits and its
    /// features are what they were. Returns whether the paused libraries have to be looked at again.
    @discardableResult
    nonisolated static func notePlanAnswer(
        hasPlan: Bool, endIsProven: Bool = false, launch: String? = nil, device: String? = nil, defaults: UserDefaults
    ) -> Bool {
        let onThisDevice = (device ?? thisDevice) + "/"
        let launch = onThisDevice + (launch ?? thisLaunch)
        guard !hasPlan else {
            defaults.removeObject(forKey: planEndDefaultsKey)
            defaults.removeObject(forKey: planNotShownInLaunchDefaultsKey)
            return false
        }
        let before = planEnd(defaults: defaults)
        if endIsProven {
            defaults.set(PlanEnd.ended.rawValue, forKey: planEndDefaultsKey)
        } else if let first = defaults.string(forKey: planNotShownInLaunchDefaultsKey), first.hasPrefix(onThisDevice) {
            if first != launch, before == .unconfirmed {
                defaults.set(PlanEnd.notShownTwice.rawValue, forKey: planEndDefaultsKey)
            }
        } else {
            defaults.set(launch, forKey: planNotShownInLaunchDefaultsKey)
        }
        return planEnd(defaults: defaults) != before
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
            ? "Your plan ended, so \(listed(names)) stopped syncing. This device keeps what it has of it, and so does iCloud. It syncs again when the plan is back."
            : "Your plan ended, so \(listed(names)) stopped syncing. This device keeps what it has of them, and so does iCloud. They sync again when the plan is back."
    }

    nonisolated static func pausedNoPlanShownMessage(_ names: [String]) -> String {
        names.count == 1
            ? "The App Store shows no plan on this device right now, so \(listed(names)) stopped syncing. This device keeps what it has of it, and so does iCloud. It syncs again when the plan is back."
            : "The App Store shows no plan on this device right now, so \(listed(names)) stopped syncing. This device keeps what it has of them, and so does iCloud. They sync again when the plan is back."
    }

    /// Why these libraries are paused, for the settings screens.
    func pausedExplanation(_ libraries: [KnowledgeContainer]) -> String {
        let names = libraries.map(\.name)
        return Self.planEnd(defaults: defaults) == .ended ? Self.pausedMessage(names) : Self.pausedNoPlanShownMessage(names)
    }

    nonisolated static func resumedMessage(_ names: [String]) -> String {
        "The App Store shows your plan again, so \(listed(names)) \(names.count == 1 ? "syncs" : "sync") with iCloud again."
    }

    nonisolated static func waitingIndexMessage(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return "The search \(names.count == 1 ? "index" : "indexes") of \(listed(names)) couldn't be synced yet. It will try again."
    }

    nonisolated static func movedOffElsewhereMessage(_ names: [String]) -> String {
        names.count == 1
            ? "\(listed(names)) was moved off iCloud on another device, so it stays on this device as Local Only."
            : "\(listed(names)) were moved off iCloud on another device, so they stay on this device as Local Only."
    }

    nonisolated static func leftInICloudMessage(_ names: [String]) -> String {
        "Your plan has no room on this device for \(listed(names)), which \(names.count == 1 ? "is" : "are") still in iCloud. To make room here, delete a library you don't need."
    }

    /// The lines not answered yet, as one text.
    var syncNotice: String? {
        let lines = SyncNotice.Kind.allCases.flatMap { kind in syncNotices.filter { $0.kind == kind } }.map { (notice: SyncNotice) -> String in
            let names = notice.libraries.map(\.name)
            return switch notice.kind {
            case .moved: notice.text ?? ""
            case .movedOffElsewhere: Self.movedOffElsewhereMessage(names)
            case .pausedNoPlanShown: Self.pausedNoPlanShownMessage(names)
            case .paused: Self.pausedMessage(names)
            case .resumed: Self.resumedMessage(names)
            case .leftInICloud: Self.leftInICloudMessage(names)
            case .keptLibraries: Self.keptLocalMessage(names) ?? ""
            case .keptDocuments: Self.keptDocumentsMessage(names)
            case .keptConversations: Self.keptConversationsMessage(names)
            case .continuedConversations: Self.continuedConversationsMessage(names)
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    nonisolated static func named(_ libraries: [KnowledgeContainer]) -> [ICloudLibrary] {
        libraries.map { ICloudLibrary(id: $0.id, name: $0.name) }
    }

    /// Says something of these libraries, in place of what was said of them before. The same thing isn't said twice in a
    /// row, but for the outcome of a move: a pass can find it again while an import holds the app's own list back.
    func noteSync(_ kind: SyncNotice.Kind, _ libraries: [ICloudLibrary], text: String? = nil) {
        var last = defaults.dictionary(forKey: Self.lastNoticeDefaultsKey) as? [String: String] ?? [:]
        let new = libraries.filter { kind == .moved || last[$0.id.uuidString] != kind.rawValue }
        guard !new.isEmpty else { return }
        for library in new { last[library.id.uuidString] = kind.rawValue }
        defaults.set(last, forKey: Self.lastNoticeDefaultsKey)

        var notices = Self.notices(syncNotices, without: Set(new.map(\.id)))
        if text == nil, let index = notices.firstIndex(where: { $0.kind == kind }) {
            notices[index].libraries += new
        } else {
            notices.append(SyncNotice(kind: kind, libraries: new, text: text))
        }
        setSyncNotices(notices)
    }

    nonisolated private static func notices(_ notices: [SyncNotice], without libraries: Set<UUID>) -> [SyncNotice] {
        notices.compactMap { notice in
            var rest = notice
            rest.libraries.removeAll { libraries.contains($0.id) }
            return rest.libraries.isEmpty ? nil : rest
        }
    }

    /// A person chose a sync mode for this library, so nothing said of it before counts.
    func forgetNotices(of library: UUID) {
        setSyncNotices(Self.notices(syncNotices, without: [library]))
        forgetLastNotice(of: [library])
    }

    private func forgetLastNotice(of libraries: Set<UUID>) {
        var last = defaults.dictionary(forKey: Self.lastNoticeDefaultsKey) as? [String: String] ?? [:]
        let count = last.count
        for library in libraries { last[library.uuidString] = nil }
        if last.count != count { defaults.set(last, forKey: Self.lastNoticeDefaultsKey) }
    }

    /// Their plan is back, so the card no longer says they're paused. One whose line wasn't read yet is said again if the
    /// plan ends again before the return was said.
    func withdrawPausedNotices(of libraries: Set<UUID>) {
        let unread = Set(
            syncNotices.filter { $0.kind == .paused || $0.kind == .pausedNoPlanShown }.flatMap(\.libraries).map(\.id)
        ).intersection(libraries)
        guard !unread.isEmpty else { return }
        setSyncNotices(Self.notices(syncNotices, without: unread))
        forgetLastNotice(of: unread)
    }

    /// Brings the lines in step with the libraries as they are now: a new name, or no line for one that is gone.
    func refreshNotices(with libraries: [KnowledgeContainer]) {
        let names = Dictionary(libraries.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        setSyncNotices(
            syncNotices.compactMap { notice in
                var now = notice
                switch notice.kind {
                case .leftInICloud: now.libraries.removeAll { names[$0.id] != nil }
                // Its text has the name in it.
                case .moved: now.libraries.removeAll { names[$0.id] != $0.name }
                // Not libraries: they stay until they're answered.
                case .keptDocuments, .keptConversations, .continuedConversations: break
                default:
                    now.libraries = notice.libraries.compactMap { library in
                        names[library.id].map { ICloudLibrary(id: library.id, name: $0) }
                    }
                }
                return now.libraries.isEmpty ? nil : now
            })
    }

    /// Said after a pass that synced them, and only of libraries still set to iCloud Sync.
    func noteReturnedLibraries() {
        let paused = savedIds(Self.pausedLibraryIdsDefaultsKey)
        guard !paused.isEmpty else { return }
        let synced = savedIds(Self.syncedLibraryIdsDefaultsKey)
        let list = localWorkspaceRoot.appendingPathComponent("containers.json")
        let saved = (try? Self.readJSONIfPresent([KnowledgeContainer].self, from: list)) ?? []
        noteSync(
            .resumed,
            Self.named(
                saved.filter {
                    let id = $0.id.uuidString
                    return $0.syncMode == .iCloudShared && paused.contains(id) && synced.contains(id)
                }))
    }

    /// Says what the last pass found. A library left in iCloud is named once, and again after it was gone from there.
    func notePassFindings() {
        let findings = passFindings.withLock { findings in
            defer { findings = SyncPassFindings() }
            return findings
        }
        if !findings.movedOffElsewhere.isEmpty {
            noteSync(.movedOffElsewhere, findings.movedOffElsewhere)
            // The list on screen is read again, or its next save puts iCloud Sync back.
            observedWorkspaceChangeCount += 1
        }
        let kept: [(SyncNotice.Kind, [ICloudLibrary])] = [
            (.keptLibraries, findings.keptLibraries), (.keptDocuments, findings.keptDocuments),
            (.keptConversations, findings.keptConversations), (.continuedConversations, findings.continuedConversations),
        ]
        for (kind, items) in kept where !items.isEmpty {
            noteSync(kind, items)
            observedWorkspaceChangeCount += 1
        }
        guard let left = findings.leftInICloud else { return }
        let ids = Set(left.map(\.id))
        let last = defaults.dictionary(forKey: Self.lastNoticeDefaultsKey) as? [String: String] ?? [:]
        let gone = Set(
            last.filter { $0.value == SyncNotice.Kind.leftInICloud.rawValue }.keys.compactMap(UUID.init(uuidString:))
        ).subtracting(ids)
        if !gone.isEmpty {
            setSyncNotices(Self.notices(syncNotices, without: gone))
            forgetLastNotice(of: gone)
        }
        noteSync(.leftInICloud, left)
    }
}
