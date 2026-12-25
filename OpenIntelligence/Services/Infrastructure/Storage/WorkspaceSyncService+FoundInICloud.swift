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
    /// nothing in iCloud and downloads no document.
    func lookForICloudLibraries(now: Date = Date()) {
        guard iCloudLook == nil, lastICloudLookAt.map({ now.timeIntervalSince($0) >= 60 }) ?? true,
            !OpenIntelligenceRuntimePaths.areOverridesPinned, foldersForTesting == nil,
            fileManager.ubiquityIdentityToken != nil
        else { return }
        lastICloudLookAt = now
        iCloudLook = Task { [weak self] in
            let container = await Self.resolveUbiquityContainerURL()
            guard let self else { return }
            defer { iCloudLook = nil }
            guard let container else { return }
            let sharedRoot = sharedWorkspaceRootURL(for: container)
            var found = await librariesOnlyInICloud(localRoot: localWorkspaceRoot, sharedRoot: sharedRoot)
            // On a new device the first look can come before iCloud's list has. It's asked for again, five times in all.
            for delay in [20, 60, 180, 600] where found == nil {
                try? await Task.sleep(for: .seconds(delay))
                found = await librariesOnlyInICloud(localRoot: localWorkspaceRoot, sharedRoot: sharedRoot)
            }
            // Nil is no answer, and leaves what an earlier look found.
            if let found, found != librariesFoundInICloud { librariesFoundInICloud = found }
        }
    }

    /// The libraries iCloud lists that aren't on this device in any sync mode and weren't deleted on any, the oldest
    /// first. Nil when iCloud's lists can't be read yet, or its list of libraries isn't there: it can be on its way.
    ///
    /// One that was moved off iCloud and is still listed there is offered too: the move was cut short, or a device on 5.9
    /// put it back. Adding it takes it off the list of the ones moved off.
    @concurrent nonisolated func librariesOnlyInICloud(localRoot: URL, sharedRoot: URL) async -> [ICloudLibrary]? {
        let lists = ["containers.json", Self.deletedLibrariesFileName]
        guard await ensureItemsAvailableLocally(lists.map(sharedRoot.appendingPathComponent), timeout: 30).isEmpty,
            let there = try? Self.readJSONIfPresent([KnowledgeContainer].self, from: sharedRoot.appendingPathComponent(lists[0])),
            let here = try? Self.readJSONIfPresent([KnowledgeContainer].self, from: localRoot.appendingPathComponent(lists[0])) ?? [],
            let deletedThere = try? deletedLibraries(in: sharedRoot)
        else { return nil }
        // One that is Local Only here and still listed there has a copy in iCloud, which Library Settings then says.
        let listed = Set(there.map(\.id.uuidString)).subtracting(deletedThere)
        let stillThere = here.filter { $0.syncMode == .localOnly && listed.contains($0.id.uuidString) }
        if !stillThere.isEmpty {
            changeSavedIds(Self.copiesLeftInICloudDefaultsKey) { $0.formUnion(stillThere.map(\.id.uuidString)) }
        }
        let leftOut = Set(here.map(\.id))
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

    nonisolated static let addingMessage = "Adding libraries from iCloud..."

    nonisolated static func addedMessage(_ names: [String], stillDownloading: Bool, unsupported: [String]) -> String {
        var lines: [String] = []
        if !names.isEmpty {
            let isOne = names.count == 1
            lines.append(
                stillDownloading
                    ? "\(listed(names)) \(isOne ? "was added here and is" : "were added here and are") still downloading."
                    : "\(listed(names)) \(isOne ? "was added here and stays" : "were added here and stay") in sync.")
        }
        if !unsupported.isEmpty {
            lines.append(
                "\(listed(unsupported)) \(unsupported.count == 1 ? "stays" : "stay") in iCloud, because only libraries with the Standard Vector Store can sync.")
        }
        return lines.isEmpty ? "No library was added." : lines.joined(separator: " ")
    }

    nonisolated static func foundTitle(_ count: Int) -> String {
        count == 1 ? "1 library in iCloud" : "\(count) libraries in iCloud"
    }

    /// `room` is how many more libraries the plan allows on this device.
    nonisolated static func foundMessage(_ names: [String], room: Int) -> String {
        let what = names.count == 1 ? "\(listed(names)) isn't on this device." : "\(listed(names)) aren't on this device."
        if room >= names.count { return "\(what) Adding \(names.count == 1 ? "it" : "them") keeps \(names.count == 1 ? "it" : "them") in sync here." }
        if room <= 0 { return "\(what) Your plan has no room for another library here. To make room, delete one you don't need." }
        return "\(what) Your plan has room for \(room) of them here. The oldest \(room == 1 ? "is" : "are") added, and the rest stay in iCloud."
    }
}
