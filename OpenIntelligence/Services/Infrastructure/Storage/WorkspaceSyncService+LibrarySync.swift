//
//  WorkspaceSyncService+LibrarySync.swift
//  OpenIntelligence
//
//  Part of WorkspaceSyncService, moved from WorkspaceSyncService.swift on 2026-11-05 (5.8 split); only access keywords changed.
//
import Combine
import CryptoKit
@preconcurrency import Foundation
import os

extension WorkspaceSyncService {
    /// Returns the names of the libraries that were set to iCloud Sync and stay Local Only, because another device had
    /// deleted them from iCloud before this one synced them.
    @discardableResult
    @concurrent nonisolated func synchronizeConfiguredLibraries(
        localRoot: URL,
        sharedRoot: URL,
        localInventory: WorkspaceInventory,
        sharedInventory: WorkspaceInventory,
        strategy: SyncResolutionStrategy
    ) async throws -> [String] {
        let deletedContainerIDs = joinDeletedLibraries(localRoot: localRoot, sharedRoot: sharedRoot)

        // Libraries a device of this person's moved off iCloud (5.9.1, `moveLibraryOffICloud`). One that syncs here
        // becomes Local Only and keeps everything it holds. One set to iCloud Sync here since goes back to iCloud.
        // Chosen, and not worked out from what synced before: a list saved from memory while a pass runs puts the old
        // sync mode back, which read as a person's choice.
        let movedOffBefore = try await librariesMovedOffICloud(in: sharedRoot)
        let chosenHere = savedIds(Self.chosenForICloudDefaultsKey)
        let backInICloud = Set(
            localInventory.containers.filter { $0.syncMode == .iCloudShared && chosenHere.contains($0.id.uuidString) }.map(\.id)
        ).intersection(movedOffBefore)
        if !backInICloud.isEmpty {
            try changeLibrariesMovedOffICloud(in: sharedRoot) { $0.subtract(backInICloud.map(\.uuidString)) }
        }
        let movedOff = movedOffBefore.subtracting(backInICloud)

        let localDeletedDocsURL = localRoot.appendingPathComponent("deleted_documents.json")
        let sharedDeletedDocsURL = sharedRoot.appendingPathComponent("deleted_documents.json")
        // A Local Only library's own deletions, which stay here, and iCloud's, which don't reach its documents.
        let localOnlyDeletionsURL = localRoot.appendingPathComponent(Self.localDeletionsFileName)
        let deletedWhileLocalOnly = Set((try? Self.readJSONIfPresent([String].self, from: localOnlyDeletionsURL)) ?? [])
        let localDeletedDocIDs = Set((try? Self.readJSONIfPresent([String].self, from: localDeletedDocsURL)) ?? [])
            .subtracting(deletedWhileLocalOnly)
        let sharedDeletedDocIDs = Set((try? Self.readJSONIfPresent([String].self, from: sharedDeletedDocsURL)) ?? [])
        let consolidatedDeletedDocIDs = localDeletedDocIDs.union(sharedDeletedDocIDs)

        // A library another device deleted from iCloud while this one held it as Local Only, now set to iCloud Sync here,
        // stays Local Only. Through 5.9 the pass removed it from this device with its search index (found 2026-12-24).
        // One this device was syncing when it was deleted still goes, as the deletion says.
        let syncedHereBefore = Set(defaults.stringArray(forKey: Self.syncedLibraryIdsDefaultsKey) ?? [])
        var keptLocal: [String] = []
        var movedOffElsewhere: [String] = []
        var setLocalOnlyHere: [String] = []
        let allLocalContainers = sortedContainers(localInventory.containers).map { container -> KnowledgeContainer in
            guard container.syncMode == .iCloudShared else { return container }
            // Moved off first: a library moved off iCloud and deleted there afterwards stays too.
            if movedOff.contains(container.id) {
                movedOffElsewhere.append(container.name)
            } else if deletedContainerIDs.contains(container.id), !syncedHereBefore.contains(container.id.uuidString) {
                keptLocal.append(container.name)
            } else {
                return container
            }
            var kept = container
            kept.syncMode = .localOnly
            setLocalOnlyHere.append(container.id.uuidString)
            return kept
        }
        let localContainerById = Dictionary(allLocalContainers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var localOnlyContainers = sortedContainers(allLocalContainers.filter { $0.syncMode == .localOnly })

        let heldLocally = Set(
            localInventory.documents.filter { document in
                guard let library = resolvedContainerID(for: document, defaultContainerId: allLocalContainers.first?.id)
                else { return false }
                return localContainerById[library]?.syncMode == .localOnly
            }.map(\.id.uuidString))

        let localSyncedContainers = sortedContainers(
            allLocalContainers
                .filter { $0.syncMode == .iCloudShared }
                .filter { !deletedContainerIDs.contains($0.id) }
        )
        let localOnlyContainerIDs = Set(localOnlyContainers.map(\.id))
        let sharedLibraries = sortedContainers(
            sharedInventory.containers
                .map(normalizeSharedContainer)
                .filter { !localOnlyContainerIDs.contains($0.id) }
                .filter { !deletedContainerIDs.contains($0.id) }
        )
        // The first library of iCloud's own list, one that is Local Only here included: a document there that names no
        // library is that one's, and showed here in the next.
        let sharedDefaultContainerId =
            sortedContainers(sharedInventory.containers.filter { !deletedContainerIDs.contains($0.id) }).first?.id
        // A library deleted here while it was Local Only can stay in iCloud for the other devices. It doesn't come back:
        // its files, passages and chats were copied here again, unseen (found 2026-12-24).
        // One moved off iCloud isn't taken from it either, whatever put it back there.
        let deletedHere = ContainerService.deletedContainerIds(defaults: defaults)
        let addable = sharedLibraries.filter { !deletedHere.contains($0.id) && !movedOff.contains($0.id) }
        // The libraries this device doesn't have yet come in oldest first, as many as the plan has room for. The rest stay
        // in iCloud as they are. Through 5.9 one too many stopped the sync of every library here (found 2026-12-24).
        let stayingHere = allLocalContainers.filter { $0.syncMode == .localOnly || !deletedContainerIDs.contains($0.id) }
        let room = max(0, EntitlementStore.currentLibraryLimit(defaults: defaults) - countedLibraryCount(of: stayingHere))
        let leftInICloud = addable.filter { localContainerById[$0.id] == nil }.dropFirst(room)
        let leftInICloudIDs = Set(leftInICloud.map(\.id))
        let sharedVisibleContainers = addable.filter { !leftInICloudIDs.contains($0.id) }

        // A document deleted here while its library was Local Only, which syncs again, comes back once if iCloud still
        // lists it, and is deleted like any other from then on. It came back on every pass, and sending the old deletion
        // would remove it from the other devices (2026-12-24).
        let returning = Set(
            sharedInventory.documents.filter { document in
                guard deletedWhileLocalOnly.contains(document.id.uuidString),
                    let library = resolvedContainerID(for: document, defaultContainerId: sharedDefaultContainerId)
                else { return false }
                return localContainerById[library]?.syncMode == .iCloudShared && !deletedContainerIDs.contains(library)
            }.map(\.id.uuidString))
        let keptOnThisDevice = deletedWhileLocalOnly.subtracting(returning)
        let localDeletionList = consolidatedDeletedDocIDs.subtracting(heldLocally).union(keptOnThisDevice)
        if !localDeletionList.isEmpty || !returning.isEmpty {
            let written = (try? Self.writeJSON(localDeletionList.sorted(), to: localDeletedDocsURL)) != nil
            // Second: an id still in that list without its note here would be sent to iCloud as a deletion.
            if written, !returning.isEmpty { try? Self.writeJSON(keptOnThisDevice.sorted(), to: localOnlyDeletionsURL) }
        }
        if !consolidatedDeletedDocIDs.isEmpty {
            try? Self.writeJSON(consolidatedDeletedDocIDs.sorted(), to: sharedDeletedDocsURL)
        }

        let mergeResult = mergeContainers(
            shared: sharedVisibleContainers,
            local: localSyncedContainers.map(normalizeSharedContainer)
        )
        let canonicalContainerById = Dictionary(mergeResult.containers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sharedCanonicalContainerIDs = Set(sharedVisibleContainers.map { mergeResult.sourceToCanonical[$0.id] ?? $0.id })

        let finalSyncedContainers: [KnowledgeContainer]
        switch strategy {
        case .mergeLibraries:
            finalSyncedContainers = mergeResult.containers

        case .useICloudWorkspace:
            let sharedIDs = sharedCanonicalContainerIDs
            let demotedLocalContainers = localSyncedContainers
                .filter {
                    let canonicalId = mergeResult.sourceToCanonical[$0.id] ?? $0.id
                    return !sharedIDs.contains(canonicalId)
                }
                .map { container -> KnowledgeContainer in
                    var demoted = container
                    demoted.syncMode = .localOnly
                    return demoted
                }
            localOnlyContainers = sortedContainers(localOnlyContainers + demotedLocalContainers)
            finalSyncedContainers = sortedContainers(sharedIDs.compactMap { canonicalContainerById[$0] })

        case .importExistingICloudLibraries:
            finalSyncedContainers = sortedContainers(sharedCanonicalContainerIDs.compactMap { canonicalContainerById[$0] })
        }

        let finalSyncedContainerIDs = Set(finalSyncedContainers.map(\.id))
        let localDefaultContainerId = allLocalContainers.first?.id
        // A record of a library another device deleted goes with the library, or its files stay here unseen (2026-12-24).
        // One that names no library is the first library's; left in, it showed in the next one with no passages.
        let removedLibraries = deletedContainerIDs.subtracting(localOnlyContainers.map(\.id))
        let isOfRemovedLibrary: (Document) -> Bool = {
            ($0.containerId ?? localDefaultContainerId).map(removedLibraries.contains) ?? false
        }

        let localSyncedDocuments = localInventory.documents.compactMap { document -> Document? in
            if consolidatedDeletedDocIDs.contains(document.id.uuidString) {
                return nil
            }
            guard let rawContainerId = resolvedContainerID(for: document, defaultContainerId: localDefaultContainerId) else {
                return nil
            }

            guard localContainerById[rawContainerId]?.syncMode == .iCloudShared else {
                return nil
            }

            let canonicalId = mergeResult.sourceToCanonical[rawContainerId] ?? rawContainerId
            guard finalSyncedContainerIDs.contains(canonicalId) else { return nil }
            return applyingContainerAliases(to: document, aliases: mergeResult.sourceToCanonical)
        }

        let localOnlyDocuments = localInventory.documents.compactMap { document -> Document? in
            let id = document.id.uuidString
            if heldLocally.contains(id) ? keptOnThisDevice.contains(id) : consolidatedDeletedDocIDs.contains(id) {
                return nil
            }
            guard !isOfRemovedLibrary(document) else { return nil }
            guard let rawContainerId = resolvedContainerID(for: document, defaultContainerId: localDefaultContainerId) else {
                return document
            }

            let canonicalId = mergeResult.sourceToCanonical[rawContainerId] ?? rawContainerId
            guard !finalSyncedContainerIDs.contains(canonicalId) else { return nil }
            return applyingContainerAliases(to: document, aliases: mergeResult.sourceToCanonical)
        }

        let effectiveSharedDocuments = sharedInventory.documents.compactMap { document -> Document? in
            if consolidatedDeletedDocIDs.contains(document.id.uuidString) {
                return nil
            }
            guard let rawContainerId = resolvedContainerID(for: document, defaultContainerId: sharedDefaultContainerId) else {
                return nil
            }

            let canonicalId = mergeResult.sourceToCanonical[rawContainerId] ?? rawContainerId
            guard finalSyncedContainerIDs.contains(canonicalId) else { return nil }
            return applyingContainerAliases(to: document, aliases: mergeResult.sourceToCanonical)
        }

        // A library on both sides is merged whatever the person chose: the choice is about the libraries on one side
        // only. Through 5.9, Use iCloud State Here kept this device's documents listed with no passages, and set their
        // files aside to be deleted (found 2026-12-24).
        let documentSources = effectiveSharedDocuments.map { SourcedDocument(document: $0, sourceRoot: sharedRoot) }
            + localSyncedDocuments.map { SourcedDocument(document: $0, sourceRoot: localRoot) }

        await ensureSourcedDocumentsAvailableLocally(
            documentSources.filter { $0.sourceRoot.standardizedFileURL == sharedRoot.standardizedFileURL }
        )

        let sharedDocumentMergeResult = try await mergeDocumentsWithAliases(documentSources, into: sharedRoot)
        let finalSharedDocuments = sharedDocumentMergeResult.documents
        let finalLocalSyncedDocuments = try await mergeDocuments(documentSources, into: localRoot)
        let finalLocalContainers = sortedContainers(localOnlyContainers + finalSyncedContainers)
        let finalLocalDocuments = deduplicatedDocuments(localOnlyDocuments + finalLocalSyncedDocuments)

        try enforceLibraryLimit(for: finalLocalContainers)

        // Everything above was computed from `localInventory`, a snapshot taken at
        // the start of this pass. Between that snapshot and this write we merged
        // containers, resolved aliases, and — in
        // `ensureSourcedDocumentsAvailableLocally` — awaited iCloud downloads. An
        // ingestion that finishes inside that window writes its own
        // documents_metadata.json, and this write then lands on top of it with a
        // set computed before that document existed. The document is left fully
        // present on disk (chunks, embeddings, FTS5, Spotlight) with no metadata
        // row pointing at it, so it simply disappears from the app, and because
        // the ingestion completed there is no queue item left to offer a resume.
        //
        // Commit under a single coordination claim that spans the re-read and the
        // write, and fold in anything that landed mid-pass instead of discarding
        // it. Aborting here would also work, but it throws away a completed merge
        // and — because the throw unwinds to `activateLocalWorkspace` — makes sync
        // report itself as off every time a user imports while a pass is running.
        // Merging converges on the first try instead.
        let localDocumentsURL = localRoot.appendingPathComponent("documents_metadata.json")
        let tombstoned = consolidatedDeletedDocIDs

        try Self.coordinatedMergeData(at: localDocumentsURL) { existing in
            var result = finalLocalDocuments

            if let existing {
                let computedIDs = Set(finalLocalDocuments.map(\.id))
                let onDisk = try UnreadableList.entries(Document.self, in: existing, of: localDocumentsURL)
                let arrivedDuringPass = onDisk.filter { document in
                    !computedIDs.contains(document.id) && !tombstoned.contains(document.id.uuidString)
                        && !keptOnThisDevice.contains(document.id.uuidString) && !isOfRemovedLibrary(document)
                }

                if !arrivedDuringPass.isEmpty {
                    Log.warning(
                        """
                        [WorkspaceSync] \(arrivedDuringPass.count) document(s) finished importing while \
                        this sync pass was running and were absent from the \(finalLocalDocuments.count) \
                        it computed. Folding them into the write instead of overwriting them. \
                        Kept: \(arrivedDuringPass.map { "\($0.id.uuidString) in \($0.containerId?.uuidString ?? "default")" }.joined(separator: ", ")).
                        """,
                        category: .vectorDB
                    )
                    result = deduplicatedDocuments(result + arrivedDuringPass)
                }
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(result)
        }

        // Libraries get the same treatment as documents, with one extra
        // constraint: `enforceLibraryLimit` throws rather than truncating, and it
        // used to run against the computed set only. Folding a library in after
        // that check could carry a workspace past its tier limit, which is why
        // this write was left alone in the first pass.
        //
        // Resolved by enforcing against the *merged* set inside the accessor. If
        // the fold would exceed the limit we throw without writing, which leaves
        // the newly created library intact on disk for the next pass to adopt
        // through the normal path. Nothing is deleted to satisfy a quota.
        //
        // Alias-aware: a container id absent from the computed set may still be a
        // pre-merge source for one that is present, so folding on id alone would
        // resurrect a duplicate the merge had just collapsed.
        let localContainersURL = localRoot.appendingPathComponent("containers.json")
        let localLimit = EntitlementStore.currentLibraryLimit(defaults: defaults)
        let containerAliases = mergeResult.sourceToCanonical

        try Self.coordinatedMergeData(at: localContainersURL) { existing in
            var result = finalLocalContainers

            if let existing {
                let computedIDs = Set(finalLocalContainers.map(\.id))
                let onDisk = try UnreadableList.entries(ofList: [KnowledgeContainer].self, in: existing, of: localContainersURL)

                // Settings or a sync mode a person saved while this pass ran stay as saved, and the next pass merges them.
                // Compared with the list the pass started from, so what the pass itself changed still counts (2026-12-24).
                let atPassStart = Dictionary(
                    localInventory.containers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let savedDuringPass = Dictionary(
                    onDisk.filter { library in
                        guard let before = atPassStart[library.id] else { return false }
                        return library.settingsEditedAt != before.settingsEditedAt || library.syncMode != before.syncMode
                    }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                result = result.map { savedDuringPass[$0.id] ?? $0 }

                let arrivedDuringPass = onDisk.filter { container in
                    let canonical = containerAliases[container.id] ?? container.id
                    return !computedIDs.contains(container.id)
                        && !computedIDs.contains(canonical)
                        && !deletedContainerIDs.contains(container.id)
                }

                if !arrivedDuringPass.isEmpty {
                    let counted = countedLibraryCount(of: result + arrivedDuringPass)
                    guard counted <= localLimit else {
                        Log.error(
                            "[WorkspaceSync] \(arrivedDuringPass.count) library(s) were created while this sync pass ran, and folding them in would exceed the \(localLimit)-library limit. Leaving containers.json untouched so nothing is lost; the next pass will reconcile them.",
                            category: .vectorDB
                        )
                        throw LibraryQuotaError(
                            limit: localLimit,
                            attemptedCount: counted,
                            tier: EntitlementStore.currentEffectiveTier(defaults: defaults)
                        )
                    }

                    Log.warning(
                        "[WorkspaceSync] Keeping \(arrivedDuringPass.count) library(s) created while this pass ran, rather than overwriting them: \(arrivedDuringPass.map(\.name).joined(separator: ", ")).",
                        category: .vectorDB
                    )
                    result = sortedContainers(result + arrivedDuringPass)
                }
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(result)
        }

        // Here and not at the end: the list just written holds them, whatever stops the rest of the pass. A library set to
        // Local Only by the pass isn't one a returning plan sets back to iCloud Sync.
        changeSavedIds(Self.pausedLibraryIdsDefaultsKey) { $0.subtract(setLocalOnlyHere) }
        let findings = SyncPassFindings(
            movedOffElsewhere: movedOffElsewhere,
            leftInICloud: leftInICloud.map { ICloudLibrary(id: $0.id, name: $0.name) })
        passFindings.withLock { $0 = findings }

        let sharedContainersURL = sharedRoot.appendingPathComponent("containers.json")
        let sharedDocumentsURL = sharedRoot.appendingPathComponent("documents_metadata.json")

        // An empty list here removes iCloud's only when everything in iCloud's was deleted. A library that is Local Only
        // here is another device's to keep there: through 5.9 it was taken out of iCloud at every pass, and its files with
        // it, so a device that only received it lost it too (found 2026-12-24). `moveLibraryOffICloud` is what removes it.
        let publishedLibraries = try? (Self.readJSONIfPresent([KnowledgeContainer].self, from: sharedContainersURL) ?? [])
        let onDeviceOnly = Set(localOnlyContainers.map(\.id))
        if finalSyncedContainers.isEmpty,
            publishedLibraries?.allSatisfy({ deletedContainerIDs.contains($0.id) }) ?? false
        {
            try? Self.coordinatedRemoveItem(at: sharedContainersURL)
        } else {
            // Cross-device equivalent: another device can publish a library into
            // the shared root while this pass computes. No tier check here — the
            // limit is a per-workspace rule enforced on the local write above, and
            // refusing to record a library that already exists in iCloud would
            // only hide it from this device.
            try Self.coordinatedMergeData(at: sharedContainersURL) { existing in
                var result = finalSyncedContainers

                if let existing {
                    let computedIDs = Set(finalSyncedContainers.map(\.id))
                    let onDisk = try UnreadableList.sharedEntries(ofList: [KnowledgeContainer].self, in: existing, of: sharedContainersURL)
                    let publishedByAnotherDevice = onDisk.filter { container in
                        let canonical = containerAliases[container.id] ?? container.id
                        return !computedIDs.contains(container.id)
                            && !computedIDs.contains(canonical)
                            && !deletedContainerIDs.contains(container.id)
                    }

                    if !publishedByAnotherDevice.isEmpty {
                        Log.info(
                            "[WorkspaceSync] Keeping \(publishedByAnotherDevice.count) library(s) in iCloud's list that this pass didn't sync.",
                            category: .vectorDB
                        )
                        result = sortedContainers(result + publishedByAnotherDevice)
                    }

                    // 5.9 writes this list without the date a library's settings were saved. Putting back a date and
                    // nothing else made it and this version rewrite the list in turn while both ran (2026-12-24).
                    let published = Dictionary(onDisk.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    result = result.map { library in
                        guard library.settingsEditedAt != nil, let there = published[library.id], there.settingsEditedAt == nil
                        else { return library }
                        var undated = library
                        undated.settingsEditedAt = nil
                        return jsonEncodedValuesMatch([undated], [there]) ? undated : library
                    }
                }

                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                return try encoder.encode(result)
            }
        }

        let publishedDocuments = try? (Self.readJSONIfPresent([Document].self, from: sharedDocumentsURL) ?? [])
        if finalSharedDocuments.isEmpty,
            publishedDocuments?.allSatisfy({ tombstoned.contains($0.id.uuidString) }) ?? false
        {
            try? Self.coordinatedRemoveItem(at: sharedDocumentsURL)
        } else {
            // Same race, across devices rather than across tasks. Another device
            // can publish a document into the shared root while this pass is
            // computing, and a plain write would erase it from iCloud for
            // everyone. Fold it in under one write claim instead.
            try Self.coordinatedMergeData(at: sharedDocumentsURL) { existing in
                var result = finalSharedDocuments

                if let existing {
                    let computedIDs = Set(finalSharedDocuments.map(\.id))
                    let onDisk = try UnreadableList.sharedEntries(ofList: [Document].self, in: existing, of: sharedDocumentsURL)
                    let publishedByAnotherDevice = onDisk.filter {
                        !computedIDs.contains($0.id) && !tombstoned.contains($0.id.uuidString)
                    }

                    if !publishedByAnotherDevice.isEmpty {
                        Log.info(
                            "[WorkspaceSync] Keeping \(publishedByAnotherDevice.count) document(s) in iCloud's list that this pass didn't sync.",
                            category: .vectorDB
                        )
                        result = deduplicatedDocuments(result + publishedByAnotherDevice)
                    }
                }

                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                return try encoder.encode(result)
            }
        }

        try synchronizeIngestionQueue(
            localRoot: localRoot,
            sharedRoot: sharedRoot,
            syncedContainerIDs: finalSyncedContainerIDs,
            containerAliases: mergeResult.sourceToCanonical,
            strategy: .mergeLibraries,
            leftToOtherDevices: Set(sharedInventory.containers.map(\.id)).union(onDeviceOnly)
                .subtracting(finalSyncedContainerIDs).subtracting(deletedContainerIDs)
        )

        try await synchronizeContainerArtifacts(
            localRoot: localRoot,
            sharedRoot: sharedRoot,
            syncedContainers: finalSyncedContainers,
            syncedDocuments: finalSharedDocuments,
            documentAliases: sharedDocumentMergeResult.sourceToCanonical,
            sourceContainerIDsByCanonicalID: mergeResult.canonicalToSources,
            librariesImportingAtPassStart: localInventory.librariesWithUnfinishedImports,
            localOnlyLibraries: onDeviceOnly,
            strategy: .mergeLibraries
        )

        // What iCloud's lists name now, not what this pass set out to write: another device can have published a
        // library or a document meanwhile, and its files were deleted here (found 2026-12-24). A list that can't be
        // read deletes nothing. What a library that is Local Only here has in iCloud stays, listed there or not.
        if let listedLibraries = try? (Self.readJSONIfPresent([KnowledgeContainer].self, from: sharedContainersURL) ?? []),
            let listedDocuments = try? (Self.readJSONIfPresent([Document].self, from: sharedDocumentsURL) ?? [])
        {
            try await cleanupSharedWorkspace(
                sharedRoot: sharedRoot,
                syncedContainerIDs: finalSyncedContainerIDs.union(listedLibraries.map(\.id))
                    .union(onDeviceOnly.subtracting(deletedContainerIDs)),
                deletedContainerIDs: deletedContainerIDs,
                referencedRelativePaths: Set(
                    (finalSharedDocuments + listedDocuments + localOnlyDocuments).compactMap(\.storageRelativePath)),
                recentFilesKept: .init(exceptLibraries: deletedContainerIDs)
            )
        }

        // Local physical file cleanup:
        // Any file in `localRoot/ImportedDocuments` that is not referenced in finalLocalDocuments (and not in finalLocalQueue) should be deleted.
        let localImportedDocsDir = localRoot.appendingPathComponent("ImportedDocuments", isDirectory: true)
        if fileManager.fileExists(atPath: localImportedDocsDir.path) {
            let localContents = (try? fileManager.contentsOfDirectory(
                at: localImportedDocsDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            
            var referencedLocalPaths = Set<String>()
            for doc in finalLocalDocuments {
                if let rel = doc.storageRelativePath {
                    referencedLocalPaths.insert(rel)
                }
            }
            
            let localQueueURL = localRoot.appendingPathComponent("ingestion_queue.json")
            if let localQueue = try? Self.readJSONIfPresent(PersistedIngestionQueueStateRecord.self, from: localQueueURL) {
                for item in localQueue.items {
                    if let rel = item.storageRelativePath {
                        referencedLocalPaths.insert(rel)
                    }
                }
            }
            
            // An unreferenced file is moved aside, never deleted on the spot, and none is touched while an import or a
            // rebuild is unfinished (5.8). On 2026-11-03 a 5.7-style rebuild removed a document's record, and this pass
            // ran 23 seconds later, found the file no record named, and deleted the only local copy of the PDF the
            // rebuild was reading. The record is kept through a rebuild since 77aeedfa; this is the second guard.
            if !Self.listsWereReadInFull(localRoot: localRoot) {
                Log.info("[WorkspaceSyncService] Unreferenced document files left in place: a list could not be read in full")
            } else if !localInventory.librariesWithUnfinishedImports.isEmpty {
                Log.info(
                    "[WorkspaceSyncService] Unreferenced document files left in place: an import or rebuild is unfinished in \(localInventory.librariesWithUnfinishedImports.count) library(ies)")
            } else {
                var moved = 0
                for fileURL in localContents {
                    if let relativePath = relativePath(from: localRoot, to: fileURL) {
                        if !referencedLocalPaths.contains(relativePath) {
                            // Protect recently created/modified files to prevent race conditions during ingestion
                            let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path)
                            if let modDate = attrs?[.modificationDate] as? Date,
                               Date().timeIntervalSince(modDate) < 900 { // 15 minutes
                                Log.info("[WorkspaceSyncService] Skipping deletion of recently modified potential ingest file: \(fileURL.lastPathComponent)")
                                continue
                            }
                            if let destination = Self.moveOrphanedDocumentFile(fileURL, localRoot: localRoot) {
                                moved += 1
                                Log.info(
                                    "[WorkspaceSyncService] Moved unreferenced document file aside: \(fileURL.lastPathComponent) -> \(destination.deletingLastPathComponent().lastPathComponent)/")
                            }
                        }
                    }
                }
                if moved > 0 {
                    VerificationJournal.record("sync.orphanFilesMoved", ["moved": "\(moved)"])
                }
            }
        }
        Self.purgeOrphanedDocumentFiles(localRoot: localRoot)

        let removedContainerIDs = Set(localInventory.containers.map(\.id)).subtracting(finalLocalContainers.map(\.id))
        for containerId in removedContainerIDs {
            removeVectorStoreArtifacts(for: containerId, in: localRoot, reason: "library was removed from the workspace")
            let prefixes = ["chat_history_", "transcript_", "conversation_memory_"]
            for prefix in prefixes {
                let localAuxURL = localRoot.appendingPathComponent("\(prefix)\(containerId.uuidString).json")
                try? Self.coordinatedRemoveItem(at: localAuxURL)
            }
            if deletedContainerIDs.contains(containerId) {
                let conversations = localRoot.appendingPathComponent("EvidenceThreads/\(containerId.uuidString)", isDirectory: true)
                if fileManager.fileExists(atPath: conversations.path) { try? Self.coordinatedRemoveItem(at: conversations) }
            }
        }

        // iCloud's numbered copies of files from libraries no list holds, which nothing reads (5.8). Last, so this
        // `await` sits after every read and write above; a library in any list keeps every copy of its files.
        await Self.removeOrphanedConflictCopies(
            in: sharedRoot,
            libraryIds: Set(localInventory.containers.map(\.id))
                .union(sharedInventory.containers.map(\.id))
                .union(finalLocalContainers.map(\.id)))

        let syncedNow = finalSyncedContainerIDs.map(\.uuidString)
        defaults.set(syncedNow.sorted(), forKey: Self.syncedLibraryIdsDefaultsKey)
        changeSavedIds(Self.chosenForICloudDefaultsKey) { $0.subtract(syncedNow) }
        changeSavedIds(Self.copiesLeftInICloudDefaultsKey) { $0.subtract(syncedNow) }
        return keptLocal
    }

    nonisolated static let deletedLibrariesFileName = "deleted_containers.json"

    /// iCloud's list of deleted libraries. Throws while the list isn't on this device or can't be read, so nothing is
    /// written over it as if it were empty.
    nonisolated func deletedLibraries(in sharedRoot: URL) throws -> Set<String> {
        let url = sharedRoot.appendingPathComponent(Self.deletedLibrariesFileName)
        guard !ubiquitousPlaceholderExists(for: url) else { throw CocoaError(.fileReadUnknown) }
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let data = try Self.coordinatedReadData(from: url)
        return Set(try UnreadableList.sharedEntries(ofList: [String].self, in: data, of: url))
    }

    /// The libraries recorded as deleted here and in iCloud, written back to a side that lacks some, as deleted
    /// conversations are (`mergeDeletedThreads`). Through 5.9 iCloud held the only copy, so an entry lost there let a
    /// device that still had the library put it back (found 2026-12-24).
    nonisolated func joinDeletedLibraries(localRoot: URL, sharedRoot: URL) -> Set<UUID> {
        let localURL = localRoot.appendingPathComponent(Self.deletedLibrariesFileName)
        let local = Set((try? Self.readJSONIfPresent([String].self, from: localURL)) ?? [])
        let shared = try? deletedLibraries(in: sharedRoot)
        let joined = local.union(shared ?? [])
        if joined != local { try? Self.writeJSON(joined.sorted(), to: localURL) }
        if let shared, joined != shared {
            try? Self.writeJSON(joined.sorted(), to: sharedRoot.appendingPathComponent(Self.deletedLibrariesFileName))
        }
        return Set(joined.compactMap(UUID.init(uuidString:)))
    }

    nonisolated func unsupportedSyncContainerNames(
        localInventory: WorkspaceInventory,
        sharedInventory: WorkspaceInventory
    ) -> [String] {
        Array(
            Set(
                (localInventory.containers + sharedInventory.containers)
                    .filter { $0.vectorDBKind != .persistentJSON }
                    .map(\.name)
            )
        )
        .sorted()
    }

    nonisolated func pendingBootstrapPlan(
        localRoot: URL,
        sharedRoot: URL,
        localInventory: WorkspaceInventory,
        sharedInventory: WorkspaceInventory
    ) -> PendingBootstrapPlan? {
        let localHasContent = !localInventory.containers.isEmpty || !localInventory.documents.isEmpty
        let sharedHasContent = !sharedInventory.containers.isEmpty || !sharedInventory.documents.isEmpty

        guard localHasContent || sharedHasContent else { return nil }

        let localSignature = inventorySignature(for: localInventory)
        let sharedSignature = inventorySignature(for: sharedInventory)

        let mergeResult = mergeContainers(shared: sharedInventory.containers, local: localInventory.containers)
        let localContainerIDs = Set(localInventory.containers.map { mergeResult.sourceToCanonical[$0.id] ?? $0.id })
        let sharedContainerIDs = Set(sharedInventory.containers.map { mergeResult.sourceToCanonical[$0.id] ?? $0.id })
        let localDocumentKeys = Set(
            applyingContainerAliases(to: localInventory.documents, aliases: mergeResult.sourceToCanonical)
                .map(syncDocumentIdentity)
        )
        let sharedDocumentKeys = Set(
            applyingContainerAliases(to: sharedInventory.documents, aliases: mergeResult.sourceToCanonical)
                .map(syncDocumentIdentity)
        )

        guard localContainerIDs != sharedContainerIDs || localDocumentKeys != sharedDocumentKeys else {
            return nil
        }

        if resolvedBootstrapLocalSignature() == localSignature,
           resolvedBootstrapSharedSignature() == sharedSignature {
            return nil
        }

        return PendingBootstrapPlan(
            localRoot: localRoot,
            sharedRoot: sharedRoot,
            localInventory: localInventory,
            sharedInventory: sharedInventory
        )
    }

    nonisolated func makePendingBootstrapConflict(from plan: PendingBootstrapPlan) -> PendingBootstrapConflict {
        let mergeResult = mergeContainers(
            shared: plan.sharedInventory.containers,
            local: plan.localInventory.containers
        )
        let localCanonicalIDs = Set(plan.localInventory.containers.map { mergeResult.sourceToCanonical[$0.id] ?? $0.id })
        let sharedCanonicalIDs = Set(plan.sharedInventory.containers.map { mergeResult.sourceToCanonical[$0.id] ?? $0.id })
        let mergedLibraryCount = mergeResult.containers.count
        let mergedDocumentCount = Set(
            deduplicatedDocuments(
                applyingContainerAliases(to: plan.localInventory.documents, aliases: mergeResult.sourceToCanonical)
                    + applyingContainerAliases(to: plan.sharedInventory.documents, aliases: mergeResult.sourceToCanonical)
            )
            .map(syncDocumentIdentity)
        ).count

        let localOnlyContainers = sortedContainers(plan.localInventory.containers)
            .filter {
                let canonicalID = mergeResult.sourceToCanonical[$0.id] ?? $0.id
                return !sharedCanonicalIDs.contains(canonicalID)
            }
        let localOnlyLibraryNames = localOnlyContainers.map(\.name)
        let localOnlyLibraryIDs = localOnlyContainers.map(\.id)

        let sharedOnlyLibraryNames = sortedContainers(plan.sharedInventory.containers)
            .filter {
                let canonicalID = mergeResult.sourceToCanonical[$0.id] ?? $0.id
                return !localCanonicalIDs.contains(canonicalID)
            }
            .map(\.name)

        return PendingBootstrapConflict(
            localLibraryCount: plan.localInventory.containers.count,
            localDocumentCount: plan.localInventory.documents.count,
            sharedLibraryCount: plan.sharedInventory.containers.count,
            sharedDocumentCount: plan.sharedInventory.documents.count,
            mergedLibraryCount: mergedLibraryCount,
            mergedDocumentCount: mergedDocumentCount,
            localOnlyLibraryIDs: localOnlyLibraryIDs,
            localOnlyLibraryNames: localOnlyLibraryNames,
            sharedOnlyLibraryNames: sharedOnlyLibraryNames
        )
    }

    nonisolated private func syncDocumentIdentity(for document: Document) -> String {
        documentDuplicateKey(for: document) ?? "id:\(document.id.uuidString)"
    }

    nonisolated func inventorySignature(for inventory: WorkspaceInventory) -> Int {
        var hasher = Hasher()
        hasher.combine(inventory.containers.count)
        hasher.combine(inventory.documents.count)

        for container in inventory.containers.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            hasher.combine(container.id)
            hasher.combine(container.name)
            hasher.combine(container.embeddingProviderId)
            hasher.combine(container.embeddingDim)
            hasher.combine(container.vectorDBKind.rawValue)
        }

        for identity in inventory.documents.map(syncDocumentIdentity).sorted() {
            hasher.combine(identity)
        }

        return hasher.finalize()
    }

    @concurrent nonisolated func createRecoverySnapshot(at root: URL, label: String) async throws {
        guard fileManager.fileExists(atPath: root.path) else { return }

        let snapshotRoot = Self.recoverySnapshotsFolder
        try fileManager.createDirectory(at: snapshotRoot, withIntermediateDirectories: true)

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let snapshotDirectory = snapshotRoot.appendingPathComponent(
            "\(formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-"))-\(label)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: snapshotDirectory, withIntermediateDirectories: true)

        let contents = try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        for item in contents {
            let name = item.lastPathComponent
            guard Self.criticalMetadataFileNames.contains(name) else {
                continue
            }

            let destination = snapshotDirectory.appendingPathComponent(name, isDirectory: item.hasDirectoryPath)
            try await copyItem(at: item, to: destination)
        }
    }

    nonisolated static var recoverySnapshotsFolder: URL {
        OpenIntelligenceRuntimePaths.localCacheDirectory().appendingPathComponent("SyncRecoverySnapshots", isDirectory: true)
    }

    /// Removes what nothing removed through 5.9 (found 2026-12-24): files set aside more than 30 days ago once sync was
    /// off, the copies of the lists kept at each answer to the first sync, and the conversations, passages and chats of
    /// deleted libraries, here or on another device, that this device no longer lists. Nothing of a library goes when
    /// `listed` is nil: the list couldn't be read in full, and a library it misses may be here still.
    @concurrent nonisolated static func removeLeftovers(
        localRoot: URL, snapshots: URL, deletedHere: Set<UUID>, listed: Set<UUID>?, now: Date = Date()
    ) async {
        purgeOrphanedDocumentFiles(localRoot: localRoot, now: now)

        let fileManager = FileManager.default
        let copies =
            (try? fileManager.contentsOfDirectory(
                at: snapshots, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        for copy in copies {
            let made = (try? copy.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(made) > orphanedDocumentRetention { try? fileManager.removeItem(at: copy) }
        }

        guard let listed else { return }
        let recorded =
            (try? readJSONIfPresent([String].self, from: localRoot.appendingPathComponent(deletedLibrariesFileName))) ?? []
        for id in deletedHere.union(recorded.compactMap(UUID.init(uuidString:))).subtracting(listed) {
            let conversations = localRoot.appendingPathComponent("EvidenceThreads/\(id.uuidString)", isDirectory: true)
            if fileManager.fileExists(atPath: conversations.path) { try? coordinatedRemoveItem(at: conversations) }
            // Each 5.9 pass copied these back from iCloud for a library deleted here.
            var files = BNNSVectorDatabase.binaryFileURLs(
                from: localRoot.appendingPathComponent("vector_database_\(id.uuidString).json"))
            for prefix in ["chat_history_", "transcript_", "conversation_memory_"] {
                files.append(localRoot.appendingPathComponent("\(prefix)\(id.uuidString).json"))
            }
            var removed = 0
            for file in files where fileManager.fileExists(atPath: file.path) {
                if (try? coordinatedRemoveItem(at: file)) != nil { removed += 1 }
            }
            if removed > 0 {
                Log.info(
                    "[WorkspaceSync] Removed \(removed) passage and chat file(s) of deleted library \(id) from this device",
                    category: .ingestion)
            }
        }
    }

    /// Where an unreferenced document file waits before it is deleted (5.8).
    nonisolated static let orphanedDocumentsFolderName = "OrphanedDocuments"
    /// How long a file waits there.
    nonisolated static let orphanedDocumentRetention: TimeInterval = 30 * 24 * 60 * 60

    /// Whether this device's document list and import queue were read whole. While a copy of one that wasn't is kept
    /// (`UnreadableList`), a file no record names may belong to an entry this version can't read, so none is moved aside
    /// or deleted (found 2026-12-24: a pass moved such originals aside, and they were deleted 30 days later).
    nonisolated static func listsWereReadInFull(localRoot: URL, keptIn folder: URL = UnreadableList.folder) -> Bool {
        !["documents_metadata.json", "ingestion_queue.json"].contains {
            UnreadableList.isKept(localRoot.appendingPathComponent($0), in: folder)
        }
    }

    /// Moves an unreferenced file from `ImportedDocuments` into the holding folder, under a name that never overwrites
    /// another, and stamps it with the time it was moved so the retention counts from then. Returns where it went, or nil
    /// when the move failed (the file then stays where it was).
    @discardableResult
    nonisolated static func moveOrphanedDocumentFile(_ fileURL: URL, localRoot: URL, now: Date = Date()) -> URL? {
        let fileManager = FileManager.default
        let holding = localRoot.appendingPathComponent(orphanedDocumentsFolderName, isDirectory: true)
        do {
            try fileManager.createDirectory(at: holding, withIntermediateDirectories: true)
            var destination = holding.appendingPathComponent(fileURL.lastPathComponent)
            if fileManager.fileExists(atPath: destination.path) {
                destination = holding.appendingPathComponent(
                    "\(Int(now.timeIntervalSince1970))-\(fileURL.lastPathComponent)")
            }
            try fileManager.moveItem(at: fileURL, to: destination)
            try? fileManager.setAttributes([.modificationDate: now], ofItemAtPath: destination.path)
            return destination
        } catch {
            Log.warning(
                "[WorkspaceSyncService] Could not move unreferenced file \(fileURL.lastPathComponent) aside: \(error.localizedDescription); left in place")
            return nil
        }
    }

    /// Deletes held files older than the retention. Returns how many were deleted.
    @discardableResult
    nonisolated static func purgeOrphanedDocumentFiles(
        localRoot: URL, now: Date = Date(), unreadableLists: URL = UnreadableList.folder
    ) -> Int {
        guard listsWereReadInFull(localRoot: localRoot, keptIn: unreadableLists) else { return 0 }
        let fileManager = FileManager.default
        let holding = localRoot.appendingPathComponent(orphanedDocumentsFolderName, isDirectory: true)
        guard
            let contents = try? fileManager.contentsOfDirectory(
                at: holding, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        else { return 0 }
        var deleted = 0
        for url in contents {
            let moved = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            guard now.timeIntervalSince(moved) > orphanedDocumentRetention else { continue }
            if (try? coordinatedRemoveItem(at: url)) != nil { deleted += 1 }
        }
        if deleted > 0 {
            Log.info("[WorkspaceSyncService] Deleted \(deleted) held document file(s) older than 30 days")
        }
        return deleted
    }
}
