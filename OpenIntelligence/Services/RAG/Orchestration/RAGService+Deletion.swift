//
//  RAGService+Deletion.swift
//  OpenIntelligence
//
//  Part of RAGService, moved unchanged from RAGService.swift on 2026-11-05 (5.8 split).
//

import Combine
import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    // For `NSApplication.isActive`, the AppKit equivalent of the foreground check that gates
    // Private Cloud Compute. Without it the macOS branch had no foreground check at all.
    import AppKit
#endif

#if canImport(FoundationModels)
    import FoundationModels
#endif

extension RAGService {
    // MARK: - Deleting with undo (5.7)

    /// A document in the guide library, which holds the app's own guides (5.8). The person can't delete one or empty
    /// the library: only the app's guide refresh, a rebuild, or deleting the whole library removes them, and what the
    /// person adds while it is open goes to their own library (`enqueueDocuments`, `resolveImportLibrary`).
    func isProtectedGuideDocument(_ document: Document) -> Bool {
        containerService.isGuideLibrary(document.containerId)
    }

    /// Takes documents out of the list now and removes them for good after `window`, unless `undoRemoval` puts
    /// them back first (5.7, `PendingDocumentRemoval`). `beforeRemoving` runs for each document just before its
    /// removal, as deleting a shared document's file from iCloud does. With an `undoManager`, its Undo (Edit,
    /// Undo on the Mac, shaking the iPhone) puts them back too, until the removal runs. Returns the removal's
    /// id, or nil when none of the documents is in the list.
    @MainActor
    @discardableResult
    func scheduleRemoval(
        of documentsToRemove: [Document],
        window: Duration = PendingDocumentRemoval.undoWindow,
        undoManager: UndoManager? = nil,
        actionName: String = "Delete Document",
        beforeRemoving: (@MainActor (Document) async -> Void)? = nil
    ) -> UUID? {
        // The guide library's documents come with the app (5.8): a swipe, a menu, Siri or Shortcuts can't delete them.
        let wanted = Set(documentsToRemove.filter { !isProtectedGuideDocument($0) }.map(\.id))
        var taken: [Document] = []
        var positions: [Int] = []
        for (position, document) in documents.enumerated() where wanted.contains(document.id) {
            taken.append(document)
            positions.append(position)
        }
        guard !taken.isEmpty else { return nil }
        let removal = PendingDocumentRemoval(
            id: UUID(), documents: taken, positions: positions,
            deadline: Date().addingTimeInterval(window / .seconds(1)))
        let takenIds = Set(taken.map(\.id))
        documents.removeAll { takenIds.contains($0.id) }
        totalChunksStored -= taken.reduce(0) { $0 + $1.totalChunks }
        syncContainerStats(forLibrariesOf: taken)
        PendingDocumentRemovalLedger.add(takenIds)

        let work = PendingDocumentRemovalWork(beforeRemoving: beforeRemoving, undoManager: undoManager)
        if let undoManager {
            let removalId = removal.id
            let target = work.undoTarget
            // An undo manager does not keep its target alive, so the entry holds it (`[target]`): the work
            // record that also holds it goes when the removal runs or is undone.
            undoManager.registerUndo(withTarget: target) { [weak self, target] _ in
                withExtendedLifetime(target) { _ = self?.undoRemoval(removalId) }
            }
            undoManager.setActionName(actionName)
        }
        pendingRemovals.append(removal)
        pendingRemovalWork[removal.id] = work
        // The timer keeps the engine until it fires, so a Mac window closed in those seconds still has its
        // removal run, rather than at the next launch.
        work.timer = Task { @MainActor in
            try? await Task.sleep(for: window)
            guard !Task.isCancelled else { return }
            await self.commitRemoval(removal.id)
        }
        Log.info(
            "[RAGService] Took \(taken.count) document(s) out of the list; removed in \(window) unless undone",
            category: .ingestion)
        return removal.id
    }

    /// Puts back the documents of a removal that has not run, where they were in the list (5.7). Returns false
    /// when it has run already, or was undone.
    @MainActor
    @discardableResult
    func undoRemoval(_ id: UUID) -> Bool {
        guard let index = pendingRemovals.firstIndex(where: { $0.id == id }) else { return false }
        let removal = pendingRemovals.remove(at: index)
        if let work = pendingRemovalWork.removeValue(forKey: id) {
            work.timer?.cancel()
            // Not while the undo manager is running this undo itself.
            if let undoManager = work.undoManager, !undoManager.isUndoing {
                undoManager.removeAllActions(withTarget: work.undoTarget)
            }
        }
        // A document already back in the list, from a reload, is not added twice.
        var listed = Set(documents.map(\.id))
        for (document, position) in zip(removal.documents, removal.positions) where !listed.contains(document.id) {
            documents.insert(document, at: min(position, documents.count))
            totalChunksStored += document.totalChunks
            listed.insert(document.id)
        }
        syncContainerStats(forLibrariesOf: removal.documents)
        PendingDocumentRemovalLedger.remove(Set(removal.documents.map(\.id)))
        #if !OPENINTELLIGENCE_ENGINE_SDK
            // Spotlight's list left them out in those seconds, and a list written then has lost their entries (5.9.1).
            let backInSpotlight = Set(removal.documents.map(\.id))
            Task { await SpotlightIndexService.shared.reindexFromStoredRecords(documentIds: backInSpotlight) }
        #endif
        Log.info("[RAGService] Put back \(removal.documents.count) document(s): the deletion was undone", category: .ingestion)
        return true
    }


    /// Runs a pending removal now, and returns when it has finished (5.7). Returns false when there is none by
    /// that id to start: it was undone, it has run, or it is running, in which case this waits for it.
    @MainActor
    @discardableResult
    func commitRemoval(_ id: UUID) async -> Bool {
        if let running = removalsRunning[id] {
            await running.task.value
            return false
        }
        guard let index = pendingRemovals.firstIndex(where: { $0.id == id }) else { return false }
        let removal = pendingRemovals.remove(at: index)
        // The timer is not cancelled here: this can be the timer's own call.
        let work = pendingRemovalWork.removeValue(forKey: id)
        if let work, let undoManager = work.undoManager {
            undoManager.removeAllActions(withTarget: work.undoTarget)
        }
        // A task of its own: no caller's cancellation stops it halfway, and a caller that must wait for every
        // removal can (`commitPendingRemovals`).
        let task = Task { @MainActor in
            for document in removal.documents {
                await work?.beforeRemoving?(document)
                do {
                    try await self.removeDocument(document)
                } catch {
                    Log.error(
                        "[RAGService] Could not remove \(document.filename): \(error.localizedDescription)",
                        category: .ingestion)
                }
            }
            PendingDocumentRemovalLedger.remove(Set(removal.documents.map(\.id)))
            // Cleared by the removal itself, so whoever awaits it finds it gone; a caller clearing it after its
            // own wait could resume after another waiter (`PendingDocumentRemovalTests`, 2026-10-15).
            self.removalsRunning[id] = nil
        }
        // Set before the task can start: it waits for the main actor, which this holds until the await below.
        removalsRunning[id] = (task, Set(removal.documents.map(\.id)))
        await task.value
        return true
    }

    /// Whether a removal is waiting or running (5.7).
    @MainActor
    var hasUnfinishedRemovals: Bool { !pendingRemovals.isEmpty || !removalsRunning.isEmpty }

    /// Whether this document's removal is waiting or running (5.7).
    @MainActor
    func isRemovalPending(_ documentId: UUID) -> Bool {
        pendingRemovals.contains { $0.documents.contains { $0.id == documentId } }
            || removalsRunning.values.contains { $0.documentIds.contains(documentId) }
    }

    /// Runs every waiting removal now and waits for those already running (5.7): when the app goes to the
    /// background, before a library is deleted or emptied, and before Clear All.
    @MainActor
    func commitPendingRemovals() async {
        for removal in pendingRemovals {
            pendingRemovalWork[removal.id]?.timer?.cancel()
            await commitRemoval(removal.id)
        }
        for running in removalsRunning.values {
            await running.task.value
        }
    }

    /// Whether this launch has run the removals an earlier run of the app left pending.
    @MainActor private static var removalsLeftPendingChecked = false

    /// Runs, once a launch, the removals an earlier run of the app scheduled and did not live to run (5.7):
    /// the app was closed, or ended, in a deletion's undo seconds. Their deletion was asked for and never
    /// undone, and the documents are out of the list already (`applyLoadedDocuments`). `force` runs it again,
    /// for a test.
    @MainActor
    func removeDocumentsLeftPending(
        ledgerURL: URL = PendingDocumentRemovalLedger.defaultURL, force: Bool = false
    ) async {
        guard force || !Self.removalsLeftPendingChecked else { return }
        Self.removalsLeftPendingChecked = true
        let leftOver = PendingDocumentRemovalLedger.earlierRunIds(at: ledgerURL)
        guard !leftOver.isEmpty, let listed = loadDocumentsSnapshotFromDisk() else { return }
        let documentsToRemove = listed.filter { leftOver.contains($0.id) }
        for document in documentsToRemove {
            do {
                try await removeDocument(document)
            } catch {
                Log.error(
                    "[RAGService] Could not remove \(document.filename): \(error.localizedDescription)",
                    category: .ingestion)
            }
        }
        PendingDocumentRemovalLedger.remove(leftOver, at: ledgerURL)
        Log.info(
            "[RAGService] Removed \(documentsToRemove.count) document(s) deleted just before the app last closed",
            category: .ingestion)
    }

    @MainActor
    private func syncContainerStats(forLibrariesOf affected: [Document]) {
        let firstLibrary = containerService.containers.first?.id
        for containerId in Set(affected.compactMap { $0.containerId ?? firstLibrary }) {
            syncContainerStats(for: containerId)
        }
    }

    /// Puts an imported document in the list, in place of a record with its id, and returns that record's passage count
    /// (5.8). Only a rebuild finds one: it keeps the document's id, and a sync pass while it ran can have put the old
    /// record back.
    ///
    /// The replaced record's date added, place in the list, and its hash, tags and processing details where the
    /// re-import has none, are kept: a streamed import's record carries no tags or details, and a rebuild must not move
    /// a document to the end of the list or make it look newly added.
    /// `adjustingStoredCount` is the streamed imports': they don't add their passages to `totalChunksStored` themselves,
    /// so a replaced record's count is swapped for the new one here.
    @MainActor @discardableResult func listImportedDocument(_ document: Document, adjustingStoredCount: Bool = false) -> Int {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else {
            documents.append(document)
            return 0
        }
        let old = documents[index]
        let replacedChunks = documents.filter { $0.id == document.id }.reduce(0) { $0 + $1.totalChunks }
        documents.removeAll { $0.id == document.id }
        documents.insert(
            Document(
                id: document.id,
                filename: document.filename,
                fileURL: document.fileURL,
                storageRelativePath: document.storageRelativePath ?? old.storageRelativePath,
                fileHash: document.fileHash ?? old.fileHash,
                contentType: document.contentType,
                addedAt: old.addedAt,
                totalChunks: document.totalChunks,
                processingMetadata: document.processingMetadata ?? old.processingMetadata,
                containerId: document.containerId,
                contentTags: document.contentTags ?? old.contentTags
            ),
            at: min(index, documents.count))
        if adjustingStoredCount { totalChunksStored += document.totalChunks - replacedChunks }
        return replacedChunks
    }

    /// Remove a document from the knowledge base
    ///
    /// `forRebuild` is a rebuild's (5.8, `clearForItsReplacement`): the document's passages and index entries go, and its
    /// record, its file, its text and its id stay, because it comes straight back under the same id
    /// (`addDocument(documentId:)`), and its text and keyword rows are replaced where they are. Through 5.7 a
    /// rebuild removed the document like a deletion: its id was recorded as deleted and it came back under a new one, so
    /// another device wiped its passages, found the library empty, rebuilt it the same way and sent the deletions back
    /// (the owner's iPhone and Mac, 2026-11-03: 5,165, 1,888 and 403 passages in one pass). And with the record gone a
    /// sync pass took the kept file for an orphan and deleted it (`Deleted local orphaned document file`, 13:58:49 that
    /// day), so the document could not come back at all.
    func removeDocument(_ document: Document, keepPhysicalFile: Bool = false, forRebuild: Bool = false) async throws {
        if !forRebuild {
            keepDeletionsOnThisDevice([document])
            registerDeletedDocuments([document])
        }
        let targetContainerId = await MainActor.run {
            document.containerId ?? self.containerService.containers.first?.id
                ?? self.containerService.activeContainerId
        }
        let db = await dbFor(targetContainerId)
        do {
            try await db.deleteChunks(forDocument: document.id)
            // Files a Rebuild moved aside hold the document's text too.
            if !forRebuild, VectorStoreRouter.hasFilesSetAside(for: targetContainerId) {
                Self.passagesOwedRemoval[targetContainerId, default: []].insert(document.id)
            }
        } catch where !forRebuild {
            // A deletion asked for is carried out as far as it goes, and the passages follow when the store can be read.
            // Throwing here left the document's text and its file on the device while its row was gone (2026-12-24).
            Self.passagesOwedRemoval[targetContainerId, default: []].insert(document.id)
            Log.error(
                "[RAGService] The passages of \(document.filename) could not be taken out of the search index now, and will be later: \(error.localizedDescription)",
                category: .ingestion)
        }

        // Delete full text storage for ZERO data orphans (both FTS5 and legacy file storage)
        if !forRebuild {
            await SQLiteFullTextService.shared.delete(for: document.id)
            await SQLiteFullTextService.shared.deleteChunks(for: document.id)
        }
        await FullTextStorageService.shared.delete(for: document.id)

        // Remove from Spotlight index, with the document's passages (5.7)
        SpotlightIndexService.shared.deindexDocument(id: document.id, containerId: targetContainerId)

        // Remove entity index entries to prevent ghost entities from deleted documents
        await EntityIndexService.shared.removeDocument(document.id)
        // Its names, kept under its id. A rebuild adds the ones it reads to these, each once.
        if !forRebuild { await GazetteerService.shared.removeTerms(source: document.id.uuidString) }
        // And the words, names and addresses it taught the library's vocabulary
        await ContainerVocabularyService.shared.forget(
            document.id, containerId: targetContainerId,
            listed: Set(documentsForContainer(targetContainerId).map(\.id)).subtracting(forRebuild ? [] : [document.id]))

        // Delete physical file if it's in our internal storage
        if !keepPhysicalFile, !forRebuild {
            removeUnusedCopies(at: [document.fileURL], of: [document])
        }

        // Invalidate visualization cache for the document's library after removal
        ProjectionCache.shared.invalidate(forContainer: targetContainerId)

        // Remove from suggested questions bank
        await SuggestedQuestionsService.shared.removeQuestions(for: document.id, in: targetContainerId)

        if forRebuild {
            Log.info(" Cleared the earlier passages of \(document.filename) for its new ones", category: .ingestion)
            return
        }

        await MainActor.run {
            let listedBefore = documents.count
            documents.removeAll { $0.id == document.id }
            // A document a pending removal took out of the list had its passages subtracted then (5.7).
            if documents.count < listedBefore {
                totalChunksStored -= document.totalChunks
            }
            syncContainerStats(for: targetContainerId)
        }

        await saveDocumentsToDisk()
        await removeOwedPassages(in: targetContainerId)

        Log.info(" Removed document: \(document.filename)")

        refreshIntelligence(for: targetContainerId, force: true)
    }

    /// Removes the app's own copies at these places, each unless something else uses it: a document listed in any
    /// library, here or in the saved list, one whose deletion can still be undone, an import that waits, runs or failed
    /// (`isKeptFailure`), or a review of what is about to be imported. `removed` are the documents that go with them.
    ///
    /// Two documents can have one file. A synced library lists a document before its file is here, and the same file added
    /// to another library then gets that name (`AppSupportPaths.nextAvailableImportedDocumentURL`). Through 5.9 the first
    /// of the two to be deleted took the other's file (found 2026-12-24). While a saved list hasn't been read, or can't be
    /// read in full, nothing says who uses a file, so every file stays.
    @MainActor
    func removeUnusedCopies(at files: [URL], of removed: [Document] = []) {
        let copies = files.filter(AppSupportPaths.isImportedCopy)
        guard !copies.isEmpty else { return }
        let saved = AppSupportPaths.ImportedFileList.saved()
        guard hasAppliedLoadedDocuments, !saved.isUnreadable, !saved.leavesAFileOut,
            !UnreadableList.isKept(documentsStorageURL), let savedImports = savedImportsNotShown()
        else {
            Log.info(
                "[RAGService] Kept \(copies.count) stored file(s): a saved list has not been read, or not in full",
                category: .ingestion)
            return
        }
        // iCloud and a Mac's disk don't tell "lease.pdf" from "Lease.pdf".
        func name(_ file: URL) -> String { file.lastPathComponent.lowercased() }
        let names = Set(copies.map(name))
        let gone = Set(removed.map(\.id))
        let listed = (documents + pendingRemovals.flatMap(\.documents)).filter { document in
            guard !gone.contains(document.id) else { return false }
            // Said by the record itself where it can be, since a library can hold thousands.
            let own = document.storageRelativePath.map { ($0 as NSString).lastPathComponent.lowercased() }
            return names.contains(own ?? name(document.fileURL))
        }
        // A rebuild's document is listed, or is the one being deleted.
        let imports = (ingestionItems.filter { !$0.stage.isTerminal || isKeptFailure($0) } + savedImports)
            .filter { item in !item.metrics.isRebuild && !removed.contains { isImport(item, of: $0) } }
        let used = Dictionary(grouping: listed.map(\.fileURL) + imports.map(\.url), by: name)
        for copy in copies {
            let savedUses = saved.documents(ofFileNamed: copy.lastPathComponent)
                .filter { $0.id.map(gone.contains) != true }
                .map { AppSupportPaths.documentURL(forRelativePath: $0.path) }
            let isUsed = (savedUses + (used[name(copy)] ?? [])).contains { Self.isOneFile($0, copy) }
            guard !isUsed, !Self.isHeldForReview(copy) else {
                Log.info("[RAGService] Kept \(copy.lastPathComponent): something else uses it", category: .ingestion)
                continue
            }
            do {
                try FileManager.default.removeItem(at: copy)
            } catch CocoaError.fileNoSuchFile {
            } catch {
                Log.warning(
                    "[RAGService] Could not remove \(copy.lastPathComponent): \(error.localizedDescription)",
                    category: .ingestion)
            }
        }
    }

    /// Whether a row is the import that made a document, which isn't another use of its file: it still writes the
    /// overview after the document is listed. The same contents in the same library say so, and it began before the
    /// document was there. The time alone took another library's import of the file for the document's own.
    @MainActor
    private func isImport(_ item: IngestionItem, of document: Document) -> Bool {
        guard let hash = item.documentHash, hash == document.fileHash,
            let started = item.startedAt, started <= document.addedAt
        else { return false }
        let first = containerService.containers.first?.id
        return (item.containerId ?? first) == (document.containerId ?? first)
    }

    /// Whether a copy waits for the import review, which no list says: it's dated ahead until it's queued
    /// (`ImportedFileStaging.hold`).
    private nonisolated static func isHeldForReview(_ copy: URL) -> Bool {
        let date = (try? FileManager.default.attributesOfItem(atPath: copy.path))?[.modificationDate] as? Date
        return date.map { $0 > Date(timeIntervalSinceNow: 60) } ?? false
    }

    /// Whether a place names the same file as one of the app's copies, when their names differ in case at most. They are
    /// two only where the disk has both, as an iPhone's can.
    private nonisolated static func isOneFile(_ other: URL, _ copy: URL) -> Bool {
        guard AppSupportPaths.isImportedCopy(other) else { return false }
        guard other.lastPathComponent != copy.lastPathComponent else { return true }
        let files = [other, copy].compactMap {
            (try? $0.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
        }
        return files.count < 2 || files[0].isEqual(files[1])
    }

    /// Clear all documents from the knowledge base
    func clearAllDocuments() async throws {
        // A deletion still in its undo seconds runs first (5.7): its document is out of the list, so this would
        // empty its stores without recording it as deleted, and an Undo would bring back an empty document.
        await commitPendingRemovals()
        let activeId = await MainActor.run { self.containerService.activeContainerId }
        // Remove All Documents doesn't empty the guide library (5.8); deleting the library itself still can.
        if await MainActor.run(body: { self.containerService.isGuideLibrary(activeId) }) { return }
        // With the documents from before libraries, which name none and are shown in the first one: through 5.9 they
        // stayed listed after Remove All Documents, with their passages gone (found 2026-12-24).
        let docsToDelete = await MainActor.run { self.documentsForContainer(activeId) }
        // Recorded as deleted before anything is removed, as `removeDocument` does (5.7): the model work that follows
        // an import reads the record to know its document is going (`enrichmentTargetState`), and through 5.6 this
        // wrote it after the store was emptied (review, 2026-10-19). A store that cannot be emptied leaves the
        // documents as they were, record included.
        keepDeletionsOnThisDevice(docsToDelete)
        registerDeletedDocuments(docsToDelete)
        let db = await dbForActiveContainer()
        do {
            try await db.clear()
        } catch {
            clearDeletionTombstones(for: docsToDelete.map(\.id))
            throw error
        }

        // Invalidate visualization cache for the cleared container
        ProjectionCache.shared.invalidate(forContainer: activeId)

        // Delete full text storage for all documents being cleared (both FTS5 and legacy)
        // FTS5: Single bulk operation for entire container (most efficient)
        await SQLiteFullTextService.shared.deleteContainer(containerId: activeId)
        await SQLiteFullTextService.shared.deleteChunksForContainer(containerId: activeId)
        for doc in docsToDelete where doc.containerId == nil {
            await SQLiteFullTextService.shared.delete(for: doc.id)
            await SQLiteFullTextService.shared.deleteChunks(for: doc.id)
        }
        // The words learned from these documents, kept in a file of their own that nothing removed through 5.9.
        await ContainerVocabularyService.shared.clearVocabulary(for: activeId)

        // Legacy file storage: Delete individual documents
        for doc in docsToDelete {
            await FullTextStorageService.shared.delete(for: doc.id)
        }

        // Remove all documents in this container from Spotlight.
        //
        // `deindexContainer` deletes one identifier, `container-<uuid>`, which is the library's
        // own Spotlight entry. It does not touch the documents, which are indexed under the
        // domain `\(domainIdentifier).<containerId>` and removed by `deindexAllDocuments`. Only
        // the first was called, so wiping a library left every one of its documents searchable
        // in Spotlight while removing the library they pointed at. `ContainerService`
        // `deleteContainer` has always called both.
        SpotlightIndexService.shared.deindexContainer(id: activeId)
        SpotlightIndexService.shared.deindexAllDocuments(in: activeId)

        // Entity index entries, for the same reason `removeDocument` clears them per document:
        // without this, entities extracted from wiped documents keep resolving.
        for doc in docsToDelete {
            await EntityIndexService.shared.removeDocument(doc.id)
            await GazetteerService.shared.removeTerms(source: doc.id.uuidString)
        }

        // The imported copies on disk. `removeDocument` deletes these one at a time under the
        // same `ImportedDocuments` guard; this function never did, so a wiped library kept its
        // full disk footprint. The only sweep that would eventually collect them lives inside
        // `synchronizeConfiguredLibraries`, which never runs for a Local Only library, so on
        // that path the bytes stayed forever.
        removeUnusedCopies(at: docsToDelete.map(\.fileURL), of: docsToDelete)

        // Clear suggested questions bank
        await SuggestedQuestionsService.shared.clearQuestionBank(for: activeId)

        await MainActor.run {
            let deletedIds = Set(docsToDelete.map(\.id))
            documents.removeAll { deletedIds.contains($0.id) }
            totalChunksStored = documents.reduce(0) { $0 + $1.totalChunks }
            syncContainerStats(for: activeId)
        }

        await saveDocumentsToDisk()

        Log.info(" Cleared all documents from knowledge base")

        refreshIntelligence(for: activeId, force: true)
    }

    /// What a rebuild does with a document when its turn comes.
    private enum RebuildTurn {
        case rebuild, skip, stop
    }

    /// Reads the document's row in the queue panel: waits while it is paused, skips a cancelled one, and stops when the
    /// person closed the panel or discarded the rows.
    @MainActor
    private func rebuildTurn(for id: UUID, in rebuildItems: [IngestionItem]) async -> RebuildTurn {
        var isWaiting = false
        while !Task.isCancelled {
            guard let row = ingestionItems.first(where: { $0.id == id }) else {
                return rebuildRowsWereDismissed(id, in: rebuildItems) ? .stop : .rebuild
            }
            switch row.stage {
            case .paused:
                // Nothing runs while it waits. The document before it left `isProcessing` true, which kept an iPhone's
                // screen on and held up other libraries' rebuilds until Continue.
                if !isWaiting, ingestionTask == nil,
                    !ingestionItems.contains(where: { Self.rebuildsInHand[$0.id] != nil })
                {
                    isProcessing = false
                    processingStatus = ""
                }
                isWaiting = true
                try? await Task.sleep(for: .milliseconds(300))
            case .cancelled: return .skip
            default: return .rebuild
            }
        }
        return .stop
    }

    /// Whether the person took a rebuild's rows off the queue: this one is gone and its rebuild's rows are retired. Any
    /// of them, because a large rebuild has more rows than the retired list keeps. A row can also go with a queue file
    /// that is reloaded, and that stops nothing.
    @MainActor
    private func rebuildRowsWereDismissed(_ id: UUID, in rebuildItems: [IngestionItem]) -> Bool {
        guard !ingestionItems.contains(where: { $0.id == id }) else { return false }
        let ids = Set(rebuildItems.map(\.id))
        return ingestionQueueTombstones.contains { ids.contains($0.id) }
    }

    /// Takes the person's Cancel of the document in hand, when there was one, and ends its row.
    @MainActor
    private func takeCancel(of id: UUID, filename: String) -> Bool {
        guard requestedIngestionCancellationIds.remove(id) != nil else { return false }
        updateIngestionItem(id: id, filename: filename, stage: .cancelled, detail: "Cancelled")
        return true
    }

    /// The documents a rebuild for new settings did not reach, by library, because the person cancelled or stopped it
    /// or it failed. Saved, so the library's banner stays and its Rebuild cuts them to the new passage size. Through
    /// 5.9 the next health check took the banner down, and Rebuild kept their old passages (2026-12-24).
    @MainActor static var documentsOwedNewSettings: [UUID: Set<UUID>] {
        get { savedDocumentIds("documentsOwedNewSettings") }
        set { saveDocumentIds(newValue, as: "documentsOwedNewSettings") }
    }

    /// Documents that were deleted while the files of their library's search index could not be read or written, by
    /// library. Everything else of them is gone. Their passages go once the files can be read (`removeOwedPassages`).
    @MainActor static var passagesOwedRemoval: [UUID: Set<UUID>] {
        get { savedDocumentIds("passagesOwedRemoval") }
        set { saveDocumentIds(newValue, as: "passagesOwedRemoval") }
    }

    /// Has `removeOwedPassages` take away the files set aside for a library once all of its documents are whole. The
    /// library's own id stands for them, since no document has it.
    @MainActor static func oweRemovalOfFilesSetAside(in libraryId: UUID) {
        passagesOwedRemoval[libraryId, default: []].insert(libraryId)
    }

    @MainActor private static func savedDocumentIds(_ key: String) -> [UUID: Set<UUID>] {
        let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        return Dictionary(
            saved.compactMap { library, documents in
                UUID(uuidString: library).map { ($0, Set(documents.compactMap(UUID.init(uuidString:)))) }
            }, uniquingKeysWith: { $0.union($1) })
    }

    @MainActor private static func saveDocumentIds(_ ids: [UUID: Set<UUID>], as key: String) {
        let kept = ids.filter { !$0.value.isEmpty }
        UserDefaults.standard.set(
            Dictionary(uniqueKeysWithValues: kept.map { ($0.key.uuidString, $0.value.map(\.uuidString)) }), forKey: key)
    }

    /// Those of them the library still lists.
    @MainActor
    func documentsLeftOnOldSettings(in libraryId: UUID) -> Set<UUID> {
        guard let owed = Self.documentsOwedNewSettings[libraryId] else { return [] }
        return owed.intersection(documentsForContainer(libraryId).map(\.id))
    }

    /// Takes a library's rebuild banner down, unless some of its documents still wait for the settings chosen for it.
    @MainActor
    func settleRebuildBanner(for libraryId: UUID) {
        if documentsLeftOnOldSettings(in: libraryId).isEmpty {
            librariesNeedingIndexRebuild.remove(libraryId)
        } else {
            librariesNeedingIndexRebuild.insert(libraryId)
        }
    }

    /// Rebuild embeddings for every document in the specified container
    ///
    /// One that fails, or whose task is cancelled, ends the rows it leaves in the queue and shows the library's rebuild
    /// banner. Through 5.9 the rows stayed "Queued for rebuild" until the app was opened again, and with them waiting
    /// no list from iCloud was read and no keyword index written (2026-12-24).
    ///
    /// One library has one rebuild at a time, in any engine (`librariesBeingRebuilt`): a second waits here for the first.
    ///
    /// - Parameters:
    ///   - askedByPerson: their own Rebuild, as one with a `progressHandler` is (the library's settings). Only that moves
    ///     files the store can't read out of the way. One the app starts leaves them, since the next read may work.
    ///   - rebuild: what the caller already noted the library's rebuild as (`beginRebuild`).
    func reembedDocuments(
        in containerId: UUID? = nil,
        reason: String? = nil,
        onlyDocumentIds: Set<UUID>? = nil,
        askedByPerson: Bool = false,
        rebuild: UUID = UUID(),
        progressHandler: (@MainActor (ReembedProgress) -> Void)? = nil
    ) async throws {
        let libraryId = containerId ?? containerService.activeContainerId
        do {
            while !Self.beginRebuild(rebuild, of: libraryId) { try await Task.sleep(for: .milliseconds(250)) }
        } catch {
            // The settings screen saved its settings and was closed before its turn, so the banner offers the rebuild.
            if progressHandler != nil { oweNewSettings(in: libraryId) }
            throw error
        }
        defer { Self.endRebuild(rebuild, of: libraryId) }
        var rows: [(item: IngestionItem, document: UUID)] = []
        let everyDocumentDone: Bool
        do {
            everyDocumentDone = try await rebuildDocuments(
                in: libraryId, reason: reason, onlyDocumentIds: onlyDocumentIds,
                setsUnreadableFilesAside: (askedByPerson || progressHandler != nil) && onlyDocumentIds == nil,
                progressHandler: progressHandler, rowsAdded: { rows = $0 })
        } catch {
            endRebuildRows(rows, after: error, reason: reason)
            throw error
        }
        if Task.isCancelled { endRebuildRows(rows, after: CancellationError(), reason: reason) }
        // A check during the rebuild can have put the banner up. Through 5.9 it stayed after every rebuild but the app's
        // own repair (found 2026-12-25).
        if everyDocumentDone, onlyDocumentIds == nil {
            settleRebuildBanner(for: libraryId)
            // Every document has the live model's vectors now. After a relaunch the set that clears this note is empty.
            UserDefaults.standard.removeObject(forKey: Self.olderVectorsKey(libraryId))
        }
        await removeOwedPassages(in: libraryId)
    }

    /// Notes that a rebuild for new settings never began, as `endRebuildRows` does for one that stopped.
    @MainActor
    func oweNewSettings(in libraryId: UUID) {
        librariesNeedingIndexRebuild.insert(libraryId)
        guard !modelChangeRebuildContainerIds.contains(libraryId) else { return }
        Self.documentsOwedNewSettings[libraryId, default: []].formUnion(documentsForContainer(libraryId).map(\.id))
    }

    /// Takes a listed document's passages out of its library's index, for the ones that replace them. The caller has those
    /// ready and stores them next: a rebuild that can't get that far leaves the document as it was (5.9.1).
    func clearForItsReplacement(_ documentId: UUID) async throws {
        guard let document = documents.first(where: { $0.id == documentId }) else { return }
        try await removeDocument(document, keepPhysicalFile: true, forRebuild: true)
    }

    /// Gives a document's passages that have no row in the keyword index one, before a rebuild writes the store without them.
    /// The next pass writes the document's rows anew.
    private func keepInTheKeywordIndex(_ passages: [DocumentChunk], of documentId: UUID, in libraryId: UUID) async {
        let there = Set(await SQLiteFullTextService.shared.retrieveChunks(for: documentId).map(\.chunkIndex))
        let rows: [SearchIndexRow] = passages.filter {
            $0.metadata.chunkIndex >= 0 && !there.contains($0.metadata.chunkIndex)
        }.map { passage in
            let meta = passage.metadata
            return (
                chunkIndex: meta.chunkIndex, pageNumber: meta.pageNumber, sectionTitle: meta.sectionTitle,
                sectionPath: meta.sectionPath?.joined(separator: " > "), structureType: meta.structureType,
                chunkType: meta.chunkType?.rawValue, tableTitle: meta.tableTitle, content: passage.content,
                structuredMetadata: nil
            )
        }
        guard !rows.isEmpty else { return }
        _ = await SQLiteFullTextService.shared.storeChunks(
            documentId: documentId, containerId: libraryId, chunks: rows, append: true)
        Self.oweKeywordRows(of: documentId)
    }

    /// What a rebuild does with the passages it has of a document.
    nonisolated enum KeywordRowsUse: Equatable, Sendable {
        /// Its passages are all there.
        case whole
        /// Some are missing and its file is here: the file is read again.
        case readFileAgain
        /// Some are missing and so is its file: it gets the passages there are, and its row says so.
        case partOfTheDocument
    }

    /// - Parameters:
    ///   - rows: How many of the document's own passages there are, in the search index or the keyword index.
    ///   - listed: How many it was imported with. Its overview is not one of them.
    nonisolated static func useOfKeywordRows(_ rows: Int, listed: Int, fileExists: Bool) -> KeywordRowsUse {
        if rows >= listed { return .whole }
        return fileExists ? .readFileAgain : .partOfTheDocument
    }

    /// How many of these passages are the document's own. Counted one by one: through 5.6 each batch of a large PDF
    /// numbered its passages from zero.
    nonisolated static func ownPassageCount(_ passages: [DocumentChunk]) -> Int {
        passages.count { $0.metadata.chunkIndex >= 0 }
    }

    /// Whether an import stopped because the file itself couldn't be read, so the passages there are have to do.
    nonisolated static func saysTheFileCannotBeRead(_ error: Error) -> Bool {
        switch error {
        case TranscriptionError.cancelled, SpeechAnalysisError.cancelled: return false
        case is DocumentProcessingError, is StructuredParsingError, is TranscriptionError, is SpeechAnalysisError: return true
        default: break
        }
        let error = error as NSError
        switch error.domain {
        // Reading, and a file iCloud couldn't bring. The codes from 512 on are for writing.
        case NSCocoaErrorDomain: return error.code < 512 || (4352..<4608).contains(error.code)
        case NSPOSIXErrorDomain: return error.code != Int(ENOSPC)
        default: return false
        }
    }

    /// Ends the rows of a rebuild that stopped before their turn came.
    @MainActor
    private func endRebuildRows(_ rows: [(item: IngestionItem, document: UUID)], after error: Error, reason: String?) {
        requestedIngestionCancellationIds.subtract(rows.map(\.item.id))
        let wasCancelled = error is CancellationError
        for row in rows where ingestionItems.contains(where: { $0.id == row.item.id && !$0.stage.isTerminal }) {
            updateIngestionItem(
                id: row.item.id, filename: row.item.filename, stage: wasCancelled ? .cancelled : .failed,
                detail: wasCancelled ? "Cancelled" : "Couldn't be rebuilt", progress: 1.0,
                errorMessage: wasCancelled ? nil : error.localizedDescription)
            guard let library = row.item.containerId else { continue }
            librariesNeedingIndexRebuild.insert(library)
            if !Self.isAutomaticSelfHealingReason(reason ?? ""), !modelChangeRebuildContainerIds.contains(library) {
                Self.documentsOwedNewSettings[library, default: []].insert(row.document)
            }
        }
    }

    /// - Returns: whether every document it was asked for is rebuilt.
    private func rebuildDocuments(
        in containerId: UUID?,
        reason: String?,
        onlyDocumentIds: Set<UUID>?,
        setsUnreadableFilesAside: Bool,
        progressHandler: (@MainActor (ReembedProgress) -> Void)?,
        rowsAdded: ([(item: IngestionItem, document: UUID)]) -> Void
    ) async throws -> Bool {
        #if os(macOS)
            // Keep the Mac from idle-sleeping or App Nap slowing a rebuild (5.8). iPhone and iPad keep a rebuild going
            // with a continued-processing task; the Mac had nothing, and 5.8's new embedding model rebuilds every
            // library once, which the owner recommends running on the Mac.
            func beginKeepingAwake() -> NSObjectProtocol {
                ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleSystemSleepDisabled], reason: "Rebuilding a library's search index")
            }
            var keepAwake = beginKeepingAwake()
            defer { ProcessInfo.processInfo.endActivity(keepAwake) }
        #endif
        let targetContainerId: UUID
        if let containerId {
            targetContainerId = containerId
        } else {
            targetContainerId = await MainActor.run { self.containerService.activeContainerId }
        }
        let isAutomaticSelfHealing =
            reason?.localizedCaseInsensitiveContains("self-healing") == true
            || reason?.localizedCaseInsensitiveContains("empty vector store") == true
        let shouldProceed = await MainActor.run {
            if isAutomaticSelfHealing {
                return !isSelfHealingSuppressed(for: targetContainerId)
            }
            clearSelfHealingSuppression(for: targetContainerId)
            return true
        }
        guard shouldProceed else {
            Log.info(
                "[RAGService] Skipping user-suppressed self-healing rebuild for container \(targetContainerId)",
                category: .ingestion
            )
            return false
        }
        // Only *active* queue items may veto a rebuild.
        //
        // This set was built from every element of `ingestionItems` with no stage filter, so a
        // finished `.complete` item vetoed its own document forever. `pruneCompletedIngestionItems`
        // bails whenever any item is non-terminal, so one stuck `.paused` entry pinned every
        // completed entry in the array and each pinned entry blocked its document's repair.
        //
        // The comment below states the intent — items "already queued or paused" — and terminal
        // items are neither. There is also an everyday trigger with no stuck item involved:
        // `pruneCompletedIngestionItems()` defers four seconds while `kickPendingReembedIfNeeded()`
        // fires immediately after, so freshly imported documents vetoed their own re-embed.
        let documentsToRebuild = await MainActor.run {
            Self.documentsEligibleForRebuild(
                in: self.documents,
                targetContainerId: targetContainerId,
                blockingURLs: Self.blockingIngestionURLs(in: self.ingestionItems),
                fallbackContainerId: self.containerService.containers.first?.id
            )
            .filter { onlyDocumentIds?.contains($0.id) ?? true }
        }

        guard !documentsToRebuild.isEmpty else {
            await MainActor.run {
                progressHandler?(ReembedProgress(completed: 0, total: 0, currentFilename: ""))
            }

            // An empty rebuild has two very different causes and they were reported identically.
            // A library with no documents is a genuine no-op. A library that HAS documents and
            // still produced nothing was vetoed by the queue filter above, and returning normally
            // told the caller the repair had succeeded — so it logged success and took the rebuild
            // banner down having rebuilt nothing, and the next health check re-flagged it. That
            // cycle does not terminate, and deleting the library was the only way out of it.
            let libraryDocumentCount = await MainActor.run {
                self.documentsForContainer(targetContainerId).count
            }

            // The classification is made by `classifyRebuild` rather than inline, so the branch
            // that ships is the branch the unit tests cover. A test over a parallel copy of this
            // decision would prove nothing about what actually runs.
            switch Self.classifyRebuild(eligible: documentsToRebuild, documentsInLibrary: libraryDocumentCount) {
            case .blockedByQueue(let blocked):
                Log.warning(
                    "[RAGService] Rebuild for container \(targetContainerId) was blocked: all "
                        + "\(blocked) document(s) are excluded by active ingestion queue items. "
                        + "Nothing was rebuilt.",
                    category: .ingestion
                )
                throw RAGServiceError.rebuildBlockedByQueue(blocked: blocked)
            case .libraryEmpty, .rebuild:
                return true
            }
        }

        VerificationJournal.record(
            "rebuild.start", .started,
            ["library": VerificationJournal.anon(targetContainerId), "documents": "\(documentsToRebuild.count)",
                "selfHealing": "\(Self.isAutomaticSelfHealingReason(reason ?? ""))", "engines": "\(Self.liveEngineCount)"])
        // VISIBLE LOGGING: Make rebuild starts obvious in console
        Log.warning(
            "🔄 [Reembed] STARTING FULL REBUILD of \(documentsToRebuild.count) documents in container \(targetContainerId)\n"
                + "   Documents: \(documentsToRebuild.map { $0.filename }.joined(separator: ", "))",
            category: .ingestion
        )

        // The library on screen stays as it is (5.8). A rebuild used to open the library it rebuilt and go back at the end,
        // from before an import could name its library: on the owner's iPhone on 2026-11-03 a self-healing rebuild moved
        // the Chat tab to another library while he was tapping through them, and the screen went blank until the app was
        // closed. Each document now goes back to `targetContainerId` by name (`addDocument(containerId:)`).

        let rebuildReason: String
        if let reason {
            rebuildReason = reason
        } else {
            rebuildReason = await MainActor.run {
                containerService.containers.first { $0.id == targetContainerId }?.chunkingDirective.map {
                    "\($0.strategy.capitalized) strategy, \($0.targetWordWindow)w window"
                } ?? "Configuration changed"
            }
        }

        TelemetryCenter.emit(
            .ingestion,
            title: "Library rebuild started",
            metadata: [
                "container": targetContainerId.uuidString,
                "documents": "\(documentsToRebuild.count)",
                "reason": rebuildReason,
            ]
        )

        // Create ingestion items for all documents in the rebuild batch
        let rebuildItems = documentsToRebuild.map { doc in
            var metrics = PipelineMetrics()
            metrics.isRebuild = true
            metrics.rebuildReason = rebuildReason
            metrics.isAutoAdaptive = true
            return IngestionItem(
                id: UUID(),
                url: doc.fileURL,
                containerId: doc.containerId ?? targetContainerId,
                stage: .queued,
                detail: "Queued for rebuild",
                metrics: metrics
            )
        }

        await MainActor.run {
            // A rebuild with nothing importing is a new import; rows that failed before it aren't part of it (2026-12-24).
            if !ingestionItems.contains(where: { !$0.stage.isTerminal && !Self.isAnotherDevicesItem($0) }) {
                Self.failedInEarlierImports.formUnion(ingestionItems.filter { $0.stage == .failed }.map(\.id))
            }
            // Add all rebuild items to the queue so they're visible
            ingestionItems.append(contentsOf: rebuildItems)
            for item in rebuildItems {
                ingestionContexts[item.id] = .autoRebuild
            }
            savePersistedIngestionQueueState()
            // On the Lock Screen and with the system's background time, as an import is (5.8). Through the first 5.8
            // builds a rebuild had neither: leaving the app stopped it within about 30 seconds and nothing showed it
            // (the owner's iPhone, 2026-11-03 16:03, a 21-document rebuild).
            if !rebuildItems.isEmpty {
                liveActivityTrackedIngestionIds.formUnion(rebuildItems.map(\.id))
                IngestionRuntimeBridge.shared.beginUserInitiatedIngestion(
                    title: "Rebuilding a library",
                    subtitle: rebuildItems.count == 1 ? rebuildItems[0].filename : "\(rebuildItems.count) documents")
                syncIngestionLiveActivity()
            }
        }
        rowsAdded(zip(rebuildItems, documentsToRebuild).map { (item: $0, document: $1.id) })

        defer {
            Task { @MainActor [weak self] in
                guard let self else { return }
                // An import can run beside the rebuild, and goes on.
                if self.ingestionTask == nil {
                    self.processingStatus = ""
                    self.isProcessing = false
                }
                // The overviews of files added just before it, which wait while the app is busy.
                self.runDeferredEnrichmentsIfNeeded()
                if self.libraryRebuildProgress?.libraryId == targetContainerId { self.libraryRebuildProgress = nil }
                // Paused on its last document, the rebuild left nothing for Continue.
                if !self.ingestionItems.contains(where: { $0.stage == .paused }) { self.ingestionPausedByPerson = false }
                // Prune completed items after a delay
                self.pruneCompletedIngestionItems(delay: 5.0)
            }
        }

        let container = await MainActor.run {
            self.containerService.containers.first { $0.id == targetContainerId }
        }
        let providerId = container?.embeddingProviderId ?? "coreml_sentence_embedding"
        let initialDimension = container?.embeddingDim ?? 384

        let containerEmbeddingService = EmbeddingService.forProvider(
            id: providerId,
            targetDimension: initialDimension
        )
        // Before any passage is cleared or any file is moved (5.9.1).
        guard containerEmbeddingService.isAvailable else { throw EmbeddingError.modelUnavailable }
        // Files that can't be read would fail every document here. Out of the way, each comes back from the keyword index
        // or its own file, as it did through 5.9, where such files counted as an empty store (2026-12-24).
        if setsUnreadableFilesAside, let container, let store = vectorRouter.db(for: container) as? BNNSVectorDatabase,
            try await store.setAsideUnreadableFiles()
        {
            Log.warning("[Reembed] The search index of \(targetContainerId) could not be read, so it is built anew", category: .ingestion)
        }

        var wasStoppedByUser = false
        // Whether every document's turn came and none failed, which is when a model-change rebuild is over.
        var everyDocumentDone = true
        // Whether the person cancelled some of the documents, which then keep what they had.
        var someWereCancelled = false
        // The documents not yet as the library's settings ask (`documentsOwedNewSettings`).
        var notReached = Set(documentsToRebuild.map(\.id))
        // Where the rebuild stopped because its library is gone (5.8): this document and the rest are left as they are.
        var libraryGoneAt: Int?
        for (index, document) in documentsToRebuild.enumerated() {
            if Task.isCancelled {
                everyDocumentDone = false
                break
            }
            if isAutomaticSelfHealing,
                await MainActor.run(body: { self.isSelfHealingSuppressed(for: targetContainerId) })
            {
                wasStoppedByUser = true
                break
            }

            // The library still exists, checked before anything of this document is cleared (5.8). Deleted while the
            // rebuild ran, the next document's passages were cleared and its re-add then fell through to the open
            // library (through the first 5.8 builds), and `dbFor` hands a library that isn't listed the open one's
            // store.
            if await MainActor.run(body: { !self.containerService.containers.contains { $0.id == targetContainerId } }) {
                libraryGoneAt = index
                break
            }

            let trackingId = rebuildItems[index].id

            // The queue panel shows these rows with Pause, Cancel and X, and through 5.9 the rebuild read none of them:
            // the rows said "Paused" while the device went on (found 2026-12-24).
            #if os(macOS)
                // A Mac may sleep while the rebuild waits on a pause.
                let waitsOnAPause = ingestionItems.contains { $0.id == trackingId && $0.stage == .paused }
                if waitsOnAPause { ProcessInfo.processInfo.endActivity(keepAwake) }
            #endif
            let turn = await rebuildTurn(for: trackingId, in: rebuildItems)
            #if os(macOS)
                if waitsOnAPause { keepAwake = beginKeepingAwake() }
            #endif
            if turn == .stop {
                wasStoppedByUser = true
                break
            }
            if turn == .skip {
                everyDocumentDone = false
                someWereCancelled = true
                continue
            }
            Self.rebuildsInHand[trackingId] = RebuildInHand()
            defer { Self.rebuildsInHand[trackingId] = nil }

            // A document deleted while the rebuild runs is waiting out its undo seconds with its file still
            // there, and rebuilding it would import it again under a new id (5.7, `scheduleRemoval`).
            if await MainActor.run(body: { self.isRemovalPending(document.id) }) {
                await MainActor.run {
                    updateIngestionItem(
                        id: trackingId,
                        filename: document.filename,
                        stage: .complete,
                        detail: "Skipped (deleted)",
                        progress: 1.0
                    )
                }
                continue
            }

            let targetWindow = container?.chunkingDirective?.targetWordWindow ?? ChunkingDefaults.targetWindow
            let targetOverlap = container?.chunkingDirective?.overlapWords ?? ChunkingDefaults.overlap
            let targetStrategy = container?.chunkingDirective?.strategy ?? "balanced"

            var chunkingConfigHasNotChanged = false
            if rebuildReason.contains("Self-healing") || rebuildReason.contains("empty vector store") {
                // A self-healing rebuild restores vectors the store lost; the document's passages are what they were
                // (`chunksToReembed` falls back to the full-text store's copy). Until 5.8 this was checked only for a
                // document with no chunking metadata, so a document imported with its own tuned chunking, which
                // never equals the library default, was read and split again from the file: on the owner's iPhone
                // on 2026-11-12, a resumed rebuild re-extracted every PDF.
                chunkingConfigHasNotChanged = true
            } else if let docMetadata = document.processingMetadata,
                let docWindow = docMetadata.targetWordWindow,
                let docOverlap = docMetadata.overlapWords
            {
                chunkingConfigHasNotChanged =
                    (docWindow == targetWindow && docOverlap == targetOverlap
                        && docMetadata.chunkingStrategy == targetStrategy)
            }
            // A new embedding model (5.8) changes the vectors, not the passages: re-embed the stored passages rather
            // than read and split every file again. Measured on the owner's iPhone on 2026-11-12: the full re-import
            // took 3 of 37 documents in 4.5 minutes, because each document's own tuned chunking differs from the
            // library default and so always counted as changed.
            let settingsAreTheDocuments = chunkingConfigHasNotChanged && !isAutomaticSelfHealing
            if await MainActor.run(body: { self.modelChangeRebuildContainerIds.contains(targetContainerId) }) {
                chunkingConfigHasNotChanged = true
            }

            // Try to get existing chunks from vector database first. The library's own store, by its record (5.8):
            // `dbFor` hands a library that isn't listed the open library's store, which this would then write.
            guard
                let db = await MainActor.run(body: { () -> VectorDatabase? in
                    self.containerService.containers.first { $0.id == targetContainerId }.map { self.vectorRouter.db(for: $0) }
                })
            else {
                libraryGoneAt = index
                break
            }
            var chunksToReembed = try await db.chunks(forDocument: document.id)

            // If empty in vector DB, or short of the passages it was imported with, try to retrieve from FTS5. Short, it
            // was taken for the whole document: one rebuilt with 2 of its 9 while its file was away stayed at 2 when the
            // file was back (2026-12-25).
            let inTheStore = Self.ownPassageCount(chunksToReembed)
            var inHand = inTheStore
            var isPartOfTheDocument = false
            var fileIsGone = false
            var fileCouldNotBeRead = false
            if chunksToReembed.isEmpty || inTheStore < document.totalChunks {
                let ftsChunks = await SQLiteFullTextService.shared.retrieveChunks(for: document.id)
                let inTheKeywordIndex = Set(ftsChunks.map(\.chunkIndex).filter { $0 >= 0 }).count
                if chunksToReembed.isEmpty || inTheKeywordIndex > inTheStore {
                    inHand = inTheKeywordIndex
                    chunksToReembed = ftsChunks.map { ftsChunk in
                        let pathComponents = ftsChunk.sectionPath?.components(separatedBy: " > ")
                        let metadata = ChunkMetadata(
                            chunkIndex: ftsChunk.chunkIndex,
                            startPosition: 0,
                            endPosition: ftsChunk.content.count,
                            pageNumber: ftsChunk.pageNumber,
                            sectionTitle: ftsChunk.sectionTitle,
                            keywords: [],
                            semanticDensity: 0.5,
                            hasNumericData: ftsChunk.content.rangeOfCharacter(from: .decimalDigits) != nil,
                            hasListStructure: ftsChunk.content.contains("\n•") || ftsChunk.content.contains("\n-"),
                            wordCount: ftsChunk.content.split(separator: " ").count,
                            characterCount: ftsChunk.content.count,
                            structureType: ftsChunk.structureType,
                            sectionPath: pathComponents
                        )
                        return DocumentChunk(
                            id: UUID.deterministic(from: "\(document.id.uuidString)_\(ftsChunk.chunkIndex)"),
                            documentId: document.id,
                            content: ftsChunk.content,
                            parentContent: nil,
                            contextualPrefix: nil,
                            embedding: [],
                            metadata: metadata
                        )
                    }
                }
                if !chunksToReembed.isEmpty {
                    // Through 5.9 these rows were taken for the whole document, also when the app knew that some had
                    // never been written, and the row said "Vectors rebuilt" (2026-12-24).
                    fileIsGone = !FileManager.default.fileExists(atPath: document.fileURL.path)
                    // With no file to read with other settings, the passages there are go in as they are.
                    if fileIsGone { chunkingConfigHasNotChanged = true }
                    switch Self.useOfKeywordRows(inHand, listed: document.totalChunks, fileExists: !fileIsGone) {
                    case .whole: break
                    case .readFileAgain: chunkingConfigHasNotChanged = false
                    case .partOfTheDocument:
                        isPartOfTheDocument = true
                        Log.warning(
                            "[Reembed] \(document.filename): the index has \(inHand) of its \(document.totalChunks) passages, and its file is gone",
                            category: .ingestion)
                    }
                }
            }

            var canOptimize = chunkingConfigHasNotChanged && !chunksToReembed.isEmpty

            // Reading the file goes first: when it can't be read, the passages there are get their vectors after all.
            if !canOptimize {
                // Guard: Skip documents whose source files no longer exist (e.g. temp sample files)
                guard FileManager.default.fileExists(atPath: document.fileURL.path) else {
                    Log.warning(
                        "[RAGService] Skipping rebuild for '\(document.filename)' - source file no longer exists at \(document.fileURL.path)"
                    )
                    await MainActor.run {
                        updateIngestionItem(
                            id: trackingId,
                            filename: document.filename,
                            stage: .complete,
                            detail: "Skipped (source file missing)",
                            progress: 1.0
                        )
                        Self.documentsOwedNewSettings[targetContainerId]?.remove(document.id)
                    }
                    notReached.remove(document.id)
                    continue
                }

                await MainActor.run {
                    self.processingStatus = "Rebuilding \(document.filename) (\(index + 1)/\(documentsToRebuild.count))"
                    self.libraryRebuildProgress = LibraryRebuildProgress(
                        libraryId: targetContainerId, done: index, total: documentsToRebuild.count,
                        filename: document.filename)
                    self.isProcessing = true
                    progressHandler?(
                        ReembedProgress(
                            completed: index,
                            total: documentsToRebuild.count,
                            currentFilename: document.filename
                        ))

                    // Mark as reindexing in the queue
                    updateIngestionItem(
                        id: trackingId,
                        filename: document.filename,
                        stage: .reindexing,
                        detail: "Reading the file again..."
                    ) { metrics in
                        metrics.isRebuild = true
                        metrics.rebuildReason = rebuildReason
                    }
                }

                if isAutomaticSelfHealing,
                    await MainActor.run(body: { self.isSelfHealingSuppressed(for: targetContainerId) })
                {
                    wasStoppedByUser = true
                    break
                }

                // Checked again (5.8): the library can go while this document's turn starts, and a re-add into a library
                // that is gone is refused.
                if await MainActor.run(body: { !self.containerService.containers.contains { $0.id == targetContainerId } }) {
                    libraryGoneAt = index
                    break
                }

                // Cancelled or stopped by now, it keeps the passages it had. From here on it finishes.
                if await MainActor.run(body: { self.rebuildRowsWereDismissed(trackingId, in: rebuildItems) }) {
                    wasStoppedByUser = true
                    break
                }
                if await MainActor.run(body: { self.takeCancel(of: trackingId, filename: document.filename) }) {
                    everyDocumentDone = false
                    someWereCancelled = true
                    continue
                }
                Self.rebuildsInHand[trackingId]?.passagesCleared = true

                // Re-add with autoRebuild context (prevents recursive self-tuning), under the document's own id and into
                // its own library (5.8): see `removeDocument(_:keepPhysicalFile:forRebuild:)`. The passages it has go
                // when the ones that replace them are ready (`clearForItsReplacement`): one that can't be read, a rebuild
                // that is stopped and the app closing leave it as it was. Through 5.9 they went first.
                do {
                    try await addDocument(
                        at: document.fileURL, context: .autoRebuild, trackingId: trackingId,
                        containerId: targetContainerId, documentId: document.id,
                        replacesReadableText: Self.anyHasWords(chunksToReembed))
                } catch is CancellationError {
                    throw CancellationError()
                } catch RAGServiceError.importLibraryGone {
                    // The library was deleted between the check above and this re-add (5.8). The rebuild stops here, so
                    // no other document's passages are cleared; the open library gets none of them.
                    await MainActor.run {
                        updateIngestionItem(
                            id: trackingId, filename: document.filename, stage: .failed, detail: "Library deleted",
                            progress: 1.0, errorMessage: RAGServiceError.importLibraryGone.localizedDescription)
                    }
                    libraryGoneAt = index + 1
                    break
                } catch {
                    Log.error(
                        "[Reembed] Could not rebuild \(document.filename) (it keeps the passages it had, unless its file is read in pieces): \(error.localizedDescription)",
                        category: .ingestion)
                    if inHand < document.totalChunks || inTheStore == 0, !chunksToReembed.isEmpty,
                        Self.saysTheFileCannotBeRead(error)
                    {
                        // Its file is no help, so it gets vectors for the passages there are.
                        fileCouldNotBeRead = true
                        isPartOfTheDocument = inHand < document.totalChunks
                        canOptimize = true
                    }
                    if !canOptimize {
                        everyDocumentDone = false
                        await MainActor.run {
                            updateIngestionItem(
                                id: trackingId, filename: document.filename, stage: .failed,
                                detail: "Couldn't be rebuilt", progress: 1.0, errorMessage: error.localizedDescription)
                            self.librariesNeedingIndexRebuild.insert(targetContainerId)
                        }
                        continue
                    }
                }

                if !canOptimize {
                    await MainActor.run {
                        updateIngestionItem(
                            id: trackingId,
                            filename: document.filename,
                            stage: .complete,
                            detail: "Rebuilt",
                            progress: 1.0
                        )
                        // Keep overlay visible between documents
                        self.isProcessing = true
                        Self.documentsOwedNewSettings[targetContainerId]?.remove(document.id)
                        self.notePassagesReadInFull(of: document.id)
                    }
                    notReached.remove(document.id)
                }
            }
            if canOptimize {
                Log.info(
                    "[Reembed] Running optimized re-embedding path for '\(document.filename)' (\(chunksToReembed.count) chunks)...",
                    category: .ingestion)

                await MainActor.run {
                    self.processingStatus =
                        "Rebuilding the vectors of \(document.filename) (\(index + 1)/\(documentsToRebuild.count))"
                    self.libraryRebuildProgress = LibraryRebuildProgress(
                        libraryId: targetContainerId, done: index, total: documentsToRebuild.count,
                        filename: document.filename)
                    self.isProcessing = true
                    progressHandler?(
                        ReembedProgress(
                            completed: index,
                            total: documentsToRebuild.count,
                            currentFilename: document.filename
                        ))

                    updateIngestionItem(
                        id: trackingId,
                        filename: document.filename,
                        stage: .embedding,
                        detail: "Rebuilding the vectors of \(chunksToReembed.count) \(chunksToReembed.count == 1 ? "passage" : "passages")...",
                        progress: 0.0
                    ) { metrics in
                        metrics.isRebuild = true
                        metrics.rebuildReason = rebuildReason
                        metrics.embeddingDimension = initialDimension
                        metrics.embeddingProvider = Self.shortProviderName(for: providerId)
                    }
                }

                // 1. Build contextual prefixes and prep texts to embed
                let docContext = buildContextualPrefix(filename: document.filename)
                var textsToEmbed: [String] = []
                var updatedChunks: [DocumentChunk] = []
                let maxTokens = containerEmbeddingService.maxSafeTokens
                await containerEmbeddingService.waitForTokenizer()

                let translatedChunkTexts = await translatedTextsForEmbedding(
                    chunksToReembed.map { $0.content },
                    container: container
                )

                for (idx, chunk) in chunksToReembed.enumerated() {
                    let contextualPrefix = Self.passagePrefix(
                        document: docContext, sectionPath: chunk.metadata.sectionPath,
                        sectionTitle: chunk.metadata.sectionTitle)
                    var textForEmbedding = contextualPrefix + translatedChunkTexts[idx]

                    let tokenCount = containerEmbeddingService.countTokens(textForEmbedding)
                    if tokenCount > maxTokens {
                        var low = 0
                        var high = textForEmbedding.count
                        while low < high {
                            let mid = (low + high + 1) / 2
                            let truncated = String(textForEmbedding.prefix(mid))
                            if containerEmbeddingService.countTokens(truncated) <= maxTokens {
                                low = mid
                            } else {
                                high = mid - 1
                            }
                        }
                        textForEmbedding = String(textForEmbedding.prefix(low))
                    }

                    textsToEmbed.append(textForEmbedding)

                    let updatedChunk = DocumentChunk(
                        id: chunk.id,
                        documentId: chunk.documentId,
                        content: chunk.content,
                        parentContent: chunk.parentContent,
                        contextualPrefix: contextualPrefix,
                        embedding: [],
                        metadata: chunk.metadata
                    )
                    updatedChunks.append(updatedChunk)
                }

                // 2. Generate embeddings
                let trackingIdForProgress = trackingId
                let filenameForProgress = document.filename
                let embeddings = try await containerEmbeddingService.generateEmbeddings(
                    for: textsToEmbed,
                    progressHandler: { [weak self] (completed: Int, total: Int) in
                        Task { @MainActor in
                            let progress = Double(completed) / Double(max(1, total))
                            self?.updateIngestionItem(
                                id: trackingIdForProgress,
                                filename: filenameForProgress,
                                stage: .embedding,
                                detail: "Embedding \(completed)/\(total) passages...",
                                progress: progress
                            ) { metrics in
                                metrics.embeddingsGenerated = completed
                                metrics.embeddingBatchProgress = progress
                            }
                        }
                    }
                )
                try EmbeddingVectorCheck.requireUsable(embeddings, of: document.filename)

                if isAutomaticSelfHealing,
                    await MainActor.run(body: { self.isSelfHealingSuppressed(for: targetContainerId) })
                {
                    wasStoppedByUser = true
                    break
                }
                // Cancelled or stopped while it was embedded: nothing of it is written, and it keeps the passages it had.
                if await MainActor.run(body: { self.rebuildRowsWereDismissed(trackingId, in: rebuildItems) }) {
                    wasStoppedByUser = true
                    break
                }
                if await MainActor.run(body: { self.takeCancel(of: trackingId, filename: document.filename) }) {
                    everyDocumentDone = false
                    someWereCancelled = true
                    continue
                }

                // Dated one millisecond after each passage's own time (5.8, 2026-11-18): the sync merge keeps the newer
                // copy of a passage, and with the time unchanged the iCloud copy's old vectors won and were written back
                // over this rebuild on every device (`DocumentChunk.reembedded`).
                let finalChunks = zip(updatedChunks, embeddings).map { chunk, embedding in
                    chunk.reembedded(embedding, contextualPrefix: chunk.contextualPrefix)
                }

                // 3. Delete old chunks from vector DB, store new chunks, and persist. The library is checked again
                // first (5.8): deleted while this document was embedded, nothing of it is written.
                if await MainActor.run(body: { !self.containerService.containers.contains { $0.id == targetContainerId } }) {
                    libraryGoneAt = index
                    break
                }
                // With no file to read again, the store can be the only place that holds some of these passages, and the
                // delete writes it without them. An app closed right there lost them (5.9 too).
                if fileCouldNotBeRead || !FileManager.default.fileExists(atPath: document.fileURL.path) {
                    await keepInTheKeywordIndex(finalChunks, of: document.id, in: targetContainerId)
                }
                try await db.deleteChunks(forDocument: document.id)
                try await db.storeBatch(chunks: finalChunks)
                try await db.persist()

                await MainActor.run {
                    if fileCouldNotBeRead { Self.noteFileCouldNotBeRead(of: document) }
                    updateIngestionItem(
                        id: trackingId,
                        filename: document.filename,
                        stage: .complete,
                        detail: isPartOfTheDocument
                            ? "Rebuilt with \(inHand) of \(document.totalChunks) passages (source file \(fileCouldNotBeRead ? "couldn't be read" : "missing"))"
                            : fileCouldNotBeRead ? "Vectors rebuilt (source file couldn't be read)" : "Vectors rebuilt",
                        progress: 1.0
                    )
                    self.isProcessing = true
                    // Settings saved while this ran are another rebuild's (`oweNewSettings`).
                    let now = self.containerService.containers.first { $0.id == targetContainerId }
                    let settingsAreTheSame =
                        now?.chunkingDirective == container?.chunkingDirective
                        && now?.preferredTranslationLanguage == container?.preferredTranslationLanguage
                    if settingsAreTheDocuments && settingsAreTheSame || fileIsGone {
                        Self.documentsOwedNewSettings[targetContainerId]?.remove(document.id)
                    }
                }
                notReached.remove(document.id)
            }
        }
        let owedNewSettings = notReached
        // A rebuild for new settings the person cut short: Rebuild on the banner goes on with the rest.
        let isForNewSettings =
            await MainActor.run(body: { !self.modelChangeRebuildContainerIds.contains(targetContainerId) }) && !isAutomaticSelfHealing

        if let goneAt = libraryGoneAt {
            await MainActor.run {
                for (offset, item) in rebuildItems.enumerated() where offset >= goneAt {
                    guard self.ingestionItems.contains(where: { $0.id == item.id && !$0.stage.isTerminal }) else { continue }
                    updateIngestionItem(
                        id: item.id, filename: documentsToRebuild[offset].filename, stage: .failed,
                        detail: "Library deleted", progress: 1.0,
                        errorMessage: RAGServiceError.importLibraryGone.localizedDescription)
                }
                // Gone from the list but not deleted here (an iCloud pass rewrote the list, say): the banner offers the
                // rebuild again once it is back.
                let knownDeleted = ContainerService.deletedContainerIds().contains(targetContainerId)
                if !knownDeleted { self.librariesNeedingIndexRebuild.insert(targetContainerId) }
                VerificationJournal.record(
                    "rebuild.libraryGone", .failed,
                    ["library": VerificationJournal.anon(targetContainerId), "at": "\(goneAt)",
                        "documents": "\(documentsToRebuild.count)", "knownDeleted": "\(knownDeleted)"])
            }
            Log.warning(
                "[Reembed] Stopped the rebuild of \(targetContainerId): the library is gone; \(documentsToRebuild.count - goneAt) document(s) left as they were",
                category: .ingestion)
            return false
        }

        if wasStoppedByUser {
            await MainActor.run {
                let ownIds = Set(rebuildItems.map(\.id))
                let remainingItems = self.ingestionItems.filter { item in
                    ownIds.contains(item.id)
                        || item.containerId == targetContainerId && Self.isAutomaticSelfHealingItem(item)
                }
                self.requestedIngestionCancellationIds.subtract(ownIds)
                self.recordIngestionQueueTombstones(for: remainingItems)
                let remainingIds = Set(remainingItems.map(\.id))
                self.ingestionItems.removeAll { remainingIds.contains($0.id) }
                self.ingestionContexts = self.ingestionContexts.filter { id, _ in !remainingIds.contains(id) }
                self.savePersistedIngestionQueueState()
                // A rebuild the person asked for and stopped: the documents it did not reach keep their old passages,
                // and the library's rebuild banner offers to finish.
                if !isAutomaticSelfHealing { self.librariesNeedingIndexRebuild.insert(targetContainerId) }
                if isForNewSettings {
                    Self.documentsOwedNewSettings[targetContainerId, default: []].formUnion(owedNewSettings)
                }
            }
            TelemetryCenter.emit(
                .ingestion,
                title: "Library rebuild stopped",
                metadata: [
                    "container": targetContainerId.uuidString,
                    "reason": "userDismissedAutomaticSelfHealing",
                ]
            )
            return false
        }

        let modelChangeIsDone = everyDocumentDone
        let personLeftSomeOut = someWereCancelled && !isAutomaticSelfHealing
        await MainActor.run {
            self.requestedIngestionCancellationIds.subtract(rebuildItems.map(\.id))
            // Once its vectors are the new model's, the library's next rebuild may cut the documents again: left set, a
            // new passage size was ignored until the app was reopened (found 2026-12-24). Kept after a stop or a failure,
            // so a retry re-embeds the stored passages and does not read every file again.
            if modelChangeIsDone,
                onlyDocumentIds == nil
                    || !self.pendingReembedContainerIds.contains(targetContainerId)
                        && !self.librariesNeedingIndexRebuild.contains(targetContainerId)
            {
                self.modelChangeRebuildContainerIds.remove(targetContainerId)
            }
            // The cancelled documents still have the passages and vectors of the old settings, or none, so the library
            // offers to finish.
            if personLeftSomeOut {
                self.librariesNeedingIndexRebuild.insert(targetContainerId)
                if isForNewSettings {
                    Self.documentsOwedNewSettings[targetContainerId, default: []].formUnion(owedNewSettings)
                }
            }
            self.clearIntelligence(for: targetContainerId)
        }
        self.refreshIntelligence(for: targetContainerId, force: false)

        await MainActor.run {
            progressHandler?(
                ReembedProgress(
                    completed: documentsToRebuild.count,
                    total: documentsToRebuild.count,
                    currentFilename: ""
                ))
        }

        TelemetryCenter.emit(
            .ingestion,
            title: "Library rebuild complete",
            metadata: [
                "container": targetContainerId.uuidString,
                "documents": "\(documentsToRebuild.count)",
            ]
        )
        return everyDocumentDone
    }

}
