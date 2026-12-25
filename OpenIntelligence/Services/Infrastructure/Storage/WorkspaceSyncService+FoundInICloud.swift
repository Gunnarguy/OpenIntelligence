//
//  WorkspaceSyncService+FoundInICloud.swift
//  OpenIntelligence
//
//  Looks in iCloud for a person's libraries on a device where nothing syncs yet (5.9.1). Through 5.9 such a device never
//  looked, so a new iPhone or Mac said its libraries were all Local Only while iCloud held the ones made elsewhere.
//

import Combine
@preconcurrency import Foundation

extension WorkspaceSyncService {
    /// Looks once, beside the launch and not in its way, and at most once a minute. It reads three small lists, changes
    /// nothing and downloads no document.
    func lookForICloudLibraries(now: Date = Date()) {
        guard iCloudLook == nil, lastICloudLookAt.map({ now.timeIntervalSince($0) >= 60 }) ?? true,
            !OpenIntelligenceRuntimePaths.areOverridesPinned, fileManager.ubiquityIdentityToken != nil
        else { return }
        lastICloudLookAt = now
        iCloudLook = Task { [weak self] in
            let container = await Self.resolveUbiquityContainerURL()
            guard let self else { return }
            defer { iCloudLook = nil }
            guard let container else { return }
            let found = await librariesOnlyInICloud(
                localRoot: OpenIntelligenceRuntimePaths.applicationSupportRoot(),
                sharedRoot: sharedWorkspaceRootURL(for: container))
            // Nil is no answer, as while the lists are still downloading, and leaves what an earlier look found.
            if let found, found != librariesFoundInICloud { librariesFoundInICloud = found }
        }
    }

    /// The libraries iCloud lists that aren't on this device in any sync mode, weren't deleted on any, and weren't moved
    /// off iCloud, the oldest first. Nil when iCloud's lists can't be read yet.
    @concurrent nonisolated func librariesOnlyInICloud(localRoot: URL, sharedRoot: URL) async -> [ICloudLibrary]? {
        let lists = ["containers.json", Self.deletedLibrariesFileName, Self.movedOffLibrariesFileName]
        guard await ensureItemsAvailableLocally(lists.map(sharedRoot.appendingPathComponent), timeout: 30).isEmpty,
            let there = try? Self.readJSONIfPresent([KnowledgeContainer].self, from: sharedRoot.appendingPathComponent(lists[0])) ?? [],
            let here = try? Self.readJSONIfPresent([KnowledgeContainer].self, from: localRoot.appendingPathComponent(lists[0])) ?? [],
            let deletedThere = try? deletedLibraries(in: sharedRoot),
            let movedOff = try? await librariesMovedOffICloud(in: sharedRoot)
        else { return nil }
        let leftOut = Set(here.map(\.id)).union(movedOff)
            .union(deletedThere.compactMap(UUID.init(uuidString:)))
            .union(ContainerService.deletedContainerIds(defaults: defaults))
        return sortedContainers(there.filter { !leftOut.contains($0.id) && $0.vectorDBKind == .persistentJSON })
            .map { ICloudLibrary(id: $0.id, name: $0.name) }
    }

    /// Not Now: these aren't offered in Documents again. Settings still lists them.
    func declineFoundLibraries() {
        let ids = librariesFoundInICloud.map(\.id.uuidString)
        objectWillChange.send()
        changeSavedIds(Self.declinedICloudLibraryIdsDefaultsKey) { $0.formUnion(ids) }
    }

    /// The found libraries to offer in Documents: all of them while at least one hasn't been answered Not Now.
    var librariesToOffer: [ICloudLibrary] {
        let declined = savedIds(Self.declinedICloudLibraryIdsDefaultsKey)
        return librariesFoundInICloud.allSatisfy { declined.contains($0.id.uuidString) } ? [] : librariesFoundInICloud
    }

    nonisolated static func foundTitle(_ count: Int) -> String {
        count == 1 ? "1 library in iCloud" : "\(count) libraries in iCloud"
    }

    /// `room` is how many more libraries the plan allows on this device.
    nonisolated static func foundMessage(_ names: [String], room: Int) -> String {
        let what = names.count == 1 ? "\(listed(names)) isn't on this device." : "\(listed(names)) aren't on this device."
        if room >= names.count { return "\(what) Adding \(names.count == 1 ? "it" : "them") keeps \(names.count == 1 ? "it" : "them") in sync here." }
        if room <= 0 { return "\(what) Your plan has no room for another library here." }
        return "\(what) Your plan has room for \(room) of them here. The oldest \(room == 1 ? "is" : "are") added, and the rest stay in iCloud."
    }
}
