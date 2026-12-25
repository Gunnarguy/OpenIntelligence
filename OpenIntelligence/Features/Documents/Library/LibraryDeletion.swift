//
//  LibraryDeletion.swift
//  OpenIntelligence
//
//  One implementation of "delete this library", shared by every screen that offers it.
//
//  There were two near-identical copies, in `DocumentLibraryView.confirmDeleteLibrary` and
//  `ContainerSettingsSheet.confirmDeleteLibrary`, and they had already diverged in the way that
//  matters most: on an iCloud library whose shared copy fails to delete, the first aborted and
//  told the user, and the second logged the error and deleted locally anyway. That second
//  behaviour is the dangerous one. The shared copy still exists, so the next sync pass brings the
//  library back, and the user is left believing they deleted something they did not.
//
//  Deleting locally while the shared copy survives is not a partial success, it is a wrong
//  outcome. So this aborts and reports, which is what the Documents screen already did.
//
//  Two things had to move for that to be safe. `ContainerSettingsSheet` called `dismiss()` before
//  the work began, so an aborted delete would have had no surface left to report on; it now
//  dismisses only on success. And `resolvedLocalDeletionContainerIDs` is gone rather than being
//  carried over: its fallback compared `id.uuidString.lowercased()` to itself, so it could only
//  ever match the id its own early return had already handled.
//
//  `DocumentLibraryView.deleteConflictedLocalLibraries` comes here too (2026-12-24), with
//  `iCloudCopyIsGone`: iCloud has already dropped its libraries, so there is no shared copy to delete.
//
//  Not folded in here:
//
//  - `OpenIntelligenceEngine.deleteLibrary` calls `containerService.deleteContainer` alone,
//    leaving every document, chunk, vector and Spotlight entry behind. That is a real leak, but
//    it is `public` and synchronous, and routing it through this async path would break the SDK's
//    signature. Left deliberately, recorded rather than quietly changed.
//

//  Lives under `Features/` rather than `Services/`, and that placement is load-bearing.
//
//  `OpenIntelligenceEngine`, the SDK framework target, synchronises eighteen specific folders,
//  among them `Services/Infrastructure/Integration`, and does not synchronise
//  `Services/Infrastructure/Presentation` or `Features`. The app target synchronises all of
//  `OpenIntelligence`. So a file dropped into `Integration/` is silently compiled into the SDK
//  framework as well, and this one references `LibraryVisualizationEngine`, which lives in
//  `Presentation/` and is therefore absent from that target. The app built cleanly and the test
//  build failed with "cannot find 'LibraryVisualizationEngine' in scope", which looks like a
//  stale-DerivedData error and is not one.
//
//  Excluding it in `project.pbxproj` would fix it too, but that file is a hard boundary. Moving
//  the file is the change that needs no approval and no exception list to maintain.

import Foundation
import SwiftUI

/// Deletes a library and everything belonging to it.
@MainActor
enum LibraryDeletion {
    enum Outcome: Equatable {
        /// The library and its contents are gone, locally and from iCloud where applicable.
        case deleted
        /// iCloud refused, so nothing was deleted locally either. Carries a message to show.
        case iCloudDeleteFailed(String)
        /// The last remaining library cannot be deleted, so nothing happened.
        case refusedLastLibrary
    }

    /// Removes `container`, its documents, chunks, vectors, Spotlight entries and entity index
    /// rows, and its iCloud copy when it has one.
    ///
    /// Aborts before touching anything local if the iCloud delete fails, so the two never
    /// disagree about whether the library exists. `iCloudCopyIsGone` skips that delete.
    static func delete(
        _ container: KnowledgeContainer,
        ragService: RAGService,
        containerService: ContainerService,
        workspaceSyncService: WorkspaceSyncService,
        iCloudCopyIsGone: Bool = false
    ) async -> Outcome {
        // Enforced here rather than only at each call site, because it is an invariant of the
        // app and not of any one screen. `DocumentLibraryView` guarded it in the handler that
        // opens the alert and `ContainerSettingsSheet` guarded it in the confirm handler, which
        // is two chances to forget it.
        //
        // The same rule `deleteContainer` applies (5.8), so a library is never emptied and then kept: through the first
        // 5.8 builds this counted every library and that counted the person's own, so with the guide library beside
        // one own library the own one lost its documents and stayed. A library already gone from the list may always
        // go: what it left behind is cleaned up below.
        let listed = containerService.containers.contains(where: { $0.id == container.id })
        guard containerService.mayDelete(id: container.id) else { return .refusedLastLibrary }

        if container.syncMode == .iCloudShared, !iCloudCopyIsGone {
            do {
                try await workspaceSyncService.deleteSharedLibrary(container)
            } catch {
                return .iCloudDeleteFailed(error.localizedDescription)
            }
        }

        // A library already gone from the list is still cleaned up here (5.8). Through the first 5.8 builds this
        // returned early, so its documents, its queued imports and its id stayed: its records outlived it, and a
        // record's library then decided where the guides went (deleted BDB0BCA5 on the owner's Mac sent them to General
        // on 2026-11-14 and to Library 4 on 2026-11-18). `deleteContainer` remembers the id either way.
        let containerId = container.id
        VerificationJournal.record(
            "library.deleteLocal", ["library": VerificationJournal.anon(containerId), "listed": "\(listed)"])

        // A deletion still in its undo seconds runs first (5.7, `RAGService.scheduleRemoval`): its
        // documents are out of the list, so the loop below would not remove them, and their removal
        // would otherwise come after the library is gone.
        await ragService.commitPendingRemovals()

        // Stop any in-flight ingestion first, so a document cannot finish importing into a
        // library that is being torn down underneath it.
        await ragService.cancelAndPurgeIngestion(for: containerId)

        // Per document rather than in bulk, because `removeDocument` is what clears the chunks,
        // the full-text rows, the Spotlight entry, the entity index and the imported file.
        // Every document the library shows (5.8, `documentsForContainer`): those of the first library recorded with no
        // library are its own too, and a filter on the id alone left them behind.
        let docsToRemove = ragService.documentsForContainer(containerId)
        // The store is emptied in one write first, or each document below rewrites all that is left of it (2026-12-24).
        // Recorded as deleted before that, as `clearAllDocuments` does, and not repaired as a library that lost its
        // passages. `dbForContainer` refuses a library no longer listed, where `dbFor` would hand over the open one's.
        if listed, docsToRemove.count > 1, let store = try? await ragService.dbForContainer(containerId) {
            ragService.suppressSelfHealing(for: [containerId])
            ragService.keepDeletionsOnThisDevice(docsToRemove)
            ragService.registerDeletedDocuments(docsToRemove)
            try? await store.clear()
        }
        for doc in docsToRemove {
            try? await ragService.removeDocument(doc)
        }

        containerService.deleteContainer(id: containerId)
        LibraryVisualizationEngine.shared.invalidateCache(for: containerId)
        containerService.reloadFromDisk()
        ragService.reloadWorkspaceData()

        await EntityIndexService.shared.removeContainer(containerId)
        // The words learned from its documents, names and phone numbers among them, stayed on the device through 5.9.
        await ContainerVocabularyService.shared.clearVocabulary(for: containerId)

        return .deleted
    }
}
