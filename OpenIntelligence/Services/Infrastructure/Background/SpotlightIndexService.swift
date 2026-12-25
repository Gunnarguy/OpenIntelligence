//
//  SpotlightIndexService.swift
//  OpenIntelligence
//
//  CoreSpotlight integration — indexes ingested documents and containers
//  for Spotlight, Siri, and system-wide search discoverability.
//

import AppIntents
@preconcurrency import CoreSpotlight
import Foundation
import SQLite3
import UniformTypeIdentifiers

// MARK: - Spotlight Index Service

/// Indexes documents and containers into CoreSpotlight for system-wide search.
/// Documents become searchable from Spotlight, Siri, and Shortcuts.
@MainActor
final class SpotlightIndexService {

    // MARK: - Singleton

    static let shared = SpotlightIndexService()

    private let searchableIndex = CSSearchableIndex.default()
    private let domainIdentifier = "com.openintelligence.documents"

    /// The app uses `shared`. A test makes its own and replaces the three below, so it writes nothing to the index.
    init() {}

    /// The records entries are made from, and how a run over many of them writes and removes entries.
    var records: @MainActor () -> (libraries: [KnowledgeContainer], documents: [Document]) = {
        (OILibraryEntityQuery.loadContainers(), OIDocumentEntityQuery.loadDocumentRecords())
    }
    var writeEntries: @MainActor ([CSSearchableItem]) async throws -> Void = {
        try await CSSearchableIndex.default().indexSearchableItems($0)
    }
    var removeEntries: @MainActor ([String]) async throws -> Void = {
        try await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: $0)
    }

    /// The Settings switch "Spotlight Indexing", on until the person turns it off.
    nonisolated static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "enableSpotlightIndexing") as? Bool ?? true
    }

    // MARK: - The Settings switch

    /// The last change of the switch, so an off and an on made quickly run in that order.
    private var switchChange: Task<Void, Never>?

    /// Turning "Spotlight Indexing" off removes every entry the app made, the document pages it
    /// offered to Spotlight and the libraries it suggested to Siri (5.7). Through 5.6 turning it
    /// off only stopped new entries: the ones made stayed searchable until they expired, and from
    /// 5.7 entries do not expire. Turning it on again lists every library and document, each
    /// document with its first lines, from what the app keeps; a document's passages are listed
    /// when it is imported again.
    func indexingSwitched(on isOn: Bool) {
        let previous = switchChange
        switchChange = Task {
            await previous?.value
            if isOn {
                await indexFromStoredRecords(documentIds: nil, libraryIds: nil, asUpdate: false)
                return
            }
            for writing in passageIndexing.values { writing.task.cancel() }
            do {
                try await searchableIndex.deleteAllSearchableItems()
                Log.info("[Spotlight] Indexing turned off: every entry removed", category: .initialization)
            } catch {
                Log.error(
                    "[Spotlight] Indexing turned off, and the entries could not be removed: \(error.localizedDescription)",
                    category: .initialization)
            }
            await NSUserActivity.deleteAllSavedUserActivities()
            _ = try? await IntentDonationManager.shared.deleteDonations(matching: .intentType(OpenLibraryIntent.self))
        }
    }

    /// Once, for someone whose switch is off: through 5.9, turning it off on a Mac with only the Settings window open
    /// removed nothing, and nothing removed the entries later (2026-12-24).
    func removeEntriesLeftBehindOnce(defaults: UserDefaults = .standard) {
        guard Self.shouldRemoveEntriesLeftBehind(in: defaults) else { return }
        defaults.set(true, forKey: Self.leftBehindKey)
        indexingSwitched(on: false)
    }

    nonisolated static let leftBehindKey = "spotlightEntriesLeftBehindRemoved"

    nonisolated static func shouldRemoveEntriesLeftBehind(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: "enableSpotlightIndexing") as? Bool == false && !defaults.bool(forKey: leftBehindKey)
    }

    // MARK: - Container Indexing

    /// Index a container (library) for Spotlight search
    func indexContainer(_ container: KnowledgeContainer) {
        let item = Self.libraryItem(container, domain: domainIdentifier)
        removedMeanwhile.remove(item.uniqueIdentifier)

        HardwareTelemetryState.shared.pulse(.dataDecoding, intensity: 0.5, duration: 0.2)
        searchableIndex.indexSearchableItems([item]) { error in
            if let error = error {
                Log.error("[Spotlight] Failed to index container '\(container.name)': \(error.localizedDescription)", category: .initialization)
            } else {
                Log.debug("[Spotlight] Indexed container '\(container.name)'", category: .initialization)
            }
        }
    }

    /// Remove a container from Spotlight index
    func deindexContainer(id: UUID) {
        noteRemoved("container-\(id.uuidString)")
        searchableIndex.deleteSearchableItems(withIdentifiers: ["container-\(id.uuidString)"]) { error in
            if let error = error {
                Log.error("[Spotlight] Failed to deindex container \(id): \(error.localizedDescription)", category: .initialization)
            }
        }
    }

    // MARK: - Document Indexing

    /// Index an ingested document for Spotlight search
    /// - Parameters:
    ///   - document: The ingested document metadata
    ///   - containerId: The container this document belongs to
    ///   - textPreview: First ~500 chars of document text for Spotlight preview
    func indexDocument(
        id: UUID,
        filename: String,
        containerId: UUID,
        containerName: String,
        textPreview: String,
        pageCount: Int? = nil,
        chunkCount: Int? = nil,
        fileSize: Int64? = nil,
        keywords: [String]? = nil
    ) {
        let item = Self.documentItem(
            OIDocumentEntity(
                id: id, filename: filename, totalChunks: chunkCount ?? 0, pageCount: pageCount,
                libraryName: containerName),
            domain: "\(domainIdentifier).\(containerId.uuidString)")
        let attributeSet = item.attributeSet
        attributeSet.contentDescription = String(textPreview.prefix(500))
        if let chunkCount = chunkCount {
            attributeSet.keywords = (keywords ?? []) + ["chunks: \(chunkCount)"]
        } else {
            attributeSet.keywords = keywords
        }

        // Document-specific attributes
        attributeSet.metadataModificationDate = Date()
        attributeSet.addedDate = Date()
        removedMeanwhile.remove(item.uniqueIdentifier)

        searchableIndex.indexSearchableItems([item]) { error in
            if let error = error {
                Log.error("[Spotlight] Failed to index document '\(filename)': \(error.localizedDescription)", category: .ingestion)
            } else {
                Log.debug("[Spotlight] Indexed document '\(filename)' in container '\(containerName)'", category: .ingestion)
            }
        }
        // Listed now, so an import that never finishes is removed at the next load, and kept
        // apart until its record is written, so a load during the import leaves it alone.
        importing.insert(id)
        updateKnownDocuments { $0[id] = containerId }
    }

    /// Remove a document from Spotlight index, with its passages when its library is known.
    ///
    /// Through 5.6 only the document's own entry was removed; its passages, in the domain
    /// `<root>.<library>.<document>`, stayed searchable until they expired. The domain delete is
    /// recursive (Apple's `deleteSearchableItems(withDomainIdentifiers:)`).
    func deindexDocument(id: UUID, containerId: UUID? = nil) {
        // Passages still being written are removed once they are (`indexDocumentChunks`).
        passageIndexing[id]?.task.cancel()
        noteRemoved("document-\(id.uuidString)")
        importing.remove(id)
        let library = containerId ?? (knownDocuments ?? Self.readKnownDocuments())?[id]
        updateKnownDocuments { $0[id] = nil }
        searchableIndex.deleteSearchableItems(withIdentifiers: ["document-\(id.uuidString)"]) { error in
            if let error = error {
                Log.error("[Spotlight] Failed to deindex document \(id): \(error.localizedDescription)", category: .ingestion)
            }
        }
        guard let library else { return }
        searchableIndex.deleteSearchableItems(
            withDomainIdentifiers: ["\(domainIdentifier).\(library.uuidString).\(id.uuidString)"]
        ) { error in
            if let error = error {
                Log.error("[Spotlight] Failed to deindex the passages of \(id): \(error.localizedDescription)", category: .ingestion)
            }
        }
    }

    /// Remove all documents in a container from Spotlight index
    func deindexAllDocuments(in containerId: UUID) {
        for writing in passageIndexing.values where writing.library == containerId { writing.task.cancel() }
        if writesUnderWay > 0 {
            let now = records()
            for document in now.documents where (document.containerId ?? now.libraries.first?.id) == containerId {
                noteRemoved("document-\(document.id.uuidString)")
            }
        }
        updateKnownDocuments { known in known = known.filter { $0.value != containerId } }
        searchableIndex.deleteSearchableItems(withDomainIdentifiers: ["\(domainIdentifier).\(containerId.uuidString)"]) { error in
            if let error = error {
                Log.error("[Spotlight] Failed to deindex documents in container \(containerId): \(error.localizedDescription)", category: .ingestion)
            }
        }
    }

    // MARK: - Batch Operations

    /// Indexes every library and document again from the records the app keeps on disk, so it
    /// needs no screen and no engine: the background re-index task and
    /// Spotlight itself on iOS and macOS 27 when it finds a problem with the app's index
    /// (`IndexedEntityQuery`).
    ///
    /// Through 5.6 `reindexAll` had no caller, and the background task only set a flag nothing
    /// read. Passages are not indexed again here: a document's are listed when it is imported.
    ///
    /// `asUpdate` marks each entry as an update (`CSSearchableItem.isUpdate`): the system changes
    /// an entry that exists, keeps the attributes this does not set, the text preview among them,
    /// and drops an entry that does not exist (CSSearchableItem.h, read 2026-10-14). The background
    /// task refreshes that way, for names that changed. Otherwise each entry is written whole, and
    /// a document's text preview, the first 500 characters its import listed, is read again from
    /// the full-text store.
    func reindexFromStoredRecords(
        documentIds: Set<UUID>? = nil, libraryIds: Set<UUID>? = nil, asUpdate: Bool = false
    ) async {
        guard Self.isEnabled else {
            Log.info("[Spotlight] Re-index skipped: Spotlight indexing is off", category: .initialization)
            return
        }
        await indexFromStoredRecords(documentIds: documentIds, libraryIds: libraryIds, asUpdate: asUpdate)
    }

    /// What the background task does. The rewrite comes first (`rewriteEntriesOnce`): after an update the app may not have
    /// been opened yet, and the refresh keeps the app item an entry from 5.9 carries. A run its time limit stops goes on
    /// at the next one, or when the app opens.
    func refreshInBackground(defaults: UserDefaults = .standard) async {
        await rewriteEntriesOnce(defaults: defaults)
        guard !Task.isCancelled else { return }
        await reindexFromStoredRecords(asUpdate: true)
    }

    /// How many documents the records list; nil when it stopped before the last entry, or when the libraries couldn't be
    /// read: there is always one, and the documents' entries name theirs. With `progress`, the last entry written is kept
    /// there, and the next run given the same goes on after it.
    ///
    /// A document can be deleted while this runs. Its entry is left out if it goes before its batch is written, and
    /// removed again if it goes while the batch is: an entry never expires, so one written back would stay for good.
    @discardableResult
    private func indexFromStoredRecords(
        documentIds: Set<UUID>?, libraryIds: Set<UUID>?, asUpdate: Bool, progress: UserDefaults? = nil
    ) async -> Int? {
        let read = records()
        guard !read.libraries.isEmpty else { return nil }
        let entries = Self.entries(
            from: read, domain: domainIdentifier, documentIds: documentIds, libraryIds: libraryIds
        ).sorted { $0.item.uniqueIdentifier < $1.item.uniqueIdentifier }
        let written = progress?.string(forKey: Self.rewrittenUpToKey) ?? ""
        let waiting = entries.filter { $0.item.uniqueIdentifier > written }
        writesUnderWay += 1
        defer {
            writesUnderWay -= 1
            if writesUnderWay == 0 { removedMeanwhile = [] }
        }
        for start in stride(from: 0, to: waiting.count, by: Self.entriesPerWrite) {
            // Turned off while this ran: the switch's own removal covers what was written. Or the background task's time
            // is up.
            guard Self.isEnabled, !Task.isCancelled else { return nil }
            let batch = waiting[start..<min(start + Self.entriesPerWrite, waiting.count)]
            if !asUpdate {
                for (item, document) in batch {
                    // Up to 200 texts are read here, which can outlast what is left of the task's time.
                    guard !Task.isCancelled else { return nil }
                    guard let document else { continue }
                    let preview =
                        document.totalChunks <= Self.largestDocumentForAPreview
                        ? await Self.textPreview(of: document.id) : await Self.beginningOfText(of: document.id)
                    if let preview { item.attributeSet.contentDescription = preview }
                }
            }
            guard let listed = identifiersListedNow(for: batch) else { return nil }
            let items = batch.map { $0.item }.filter { listed.contains($0.uniqueIdentifier) && !wasRemoved($0) }
            items.forEach { $0.isUpdate = asUpdate }
            do {
                if !items.isEmpty { try await writeEntries(items) }
                let listedAfter = identifiersListedNow(for: batch)
                let gone = items.filter {
                    !Self.isEnabled || wasRemoved($0) || listedAfter?.contains($0.uniqueIdentifier) == false
                }
                if !gone.isEmpty { try await removeEntries(gone.map(\.uniqueIdentifier)) }
            } catch {
                Log.error("[Spotlight] Re-index failed: \(error.localizedDescription)", category: .initialization)
                return nil
            }
            if let last = batch.last { progress?.set(last.item.uniqueIdentifier, forKey: Self.rewrittenUpToKey) }
        }
        Log.info(
            "[Spotlight] \(asUpdate ? "Refreshed" : "Re-indexed") \(waiting.count) entries from stored records",
            category: .initialization)
        return entries.filter { $0.document != nil }.count
    }

    /// How many entries go to the index at a time.
    nonisolated static let entriesPerWrite = 200

    /// Runs of `indexFromStoredRecords` that haven't ended, and the entries removed since the first of them began. A
    /// document's entry goes before its record does, so the records alone don't say it is being deleted.
    private var writesUnderWay = 0
    private var removedMeanwhile: Set<String> = []

    private func noteRemoved(_ identifier: String) {
        if writesUnderWay > 0 { removedMeanwhile.insert(identifier) }
    }

    private func wasRemoved(_ item: CSSearchableItem) -> Bool {
        removedMeanwhile.contains(item.uniqueIdentifier)
    }

    /// The identifiers the records list now. Nil when they list no library, or no document and the batch has one: a list
    /// that can't be read comes back empty too, and that isn't a deletion.
    private func identifiersListedNow(for batch: ArraySlice<Entry>) -> Set<String>? {
        let now = records()
        if now.documents.isEmpty, batch.contains(where: { $0.document != nil }) { return nil }
        if now.libraries.isEmpty { return nil }
        return Set(
            now.documents.map { "document-\($0.id.uuidString)" } + now.libraries.map { "container-\($0.id.uuidString)" })
    }

    /// A text preview reads the document's whole text from the full-text store and keeps 500
    /// characters, so a document of more passages than this (about two million characters at the
    /// importer's passage sizes) [inferred from the chunk sizes, not measured] has only its
    /// beginning read (`beginningOfText`). Through 5.9 it had no preview after a re-index.
    static let largestDocumentForAPreview = 2_000

    /// A long document's first 500 characters, without reading the rest: SQLite hands over a part of a stored text
    /// (`sqlite3_blob_read`, sqlite3.h). 16 KB hold 500 characters in any script. On a connection of its own, as in
    /// `SQLiteFullTextService.readContentDirectly`, so a question doesn't wait for it. Nil when the text isn't in the
    /// table that is looked up by document, which some documents from early versions aren't.
    @concurrent nonisolated static func beginningOfText(of documentId: UUID) async -> String? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard
            sqlite3_open_v2(SQLiteFullTextService.directDatabaseURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK
        else { return nil }

        var lookup: OpaquePointer?
        defer { sqlite3_finalize(lookup) }
        let sql = "SELECT rowid FROM document_content WHERE document_id = ?"
        guard sqlite3_prepare_v2(database, sql, -1, &lookup, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(lookup, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(lookup) == SQLITE_ROW else { return nil }
        let row = sqlite3_column_int64(lookup, 0)

        var text: OpaquePointer?
        defer { sqlite3_blob_close(text) }
        guard sqlite3_blob_open(database, "main", "document_content", "content", row, 0, &text) == SQLITE_OK
        else { return nil }
        var bytes = [UInt8](repeating: 0, count: min(Int(sqlite3_blob_bytes(text)), 16_384))
        guard !bytes.isEmpty, sqlite3_blob_read(text, &bytes, Int32(bytes.count), 0) == SQLITE_OK else { return nil }
        return previewText(fromStored: String(String(decoding: bytes, as: UTF8.self).prefix(500)))
    }

    /// A document's first 500 characters, as its import listed them. None when the full-text
    /// store has no text for it.
    private static func textPreview(of documentId: UUID) async -> String? {
        guard let stored = await SQLiteFullTextService.shared.getContentPreview(documentId: documentId, maxLength: 500)
        else { return nil }
        return previewText(fromStored: stored)
    }

    /// The store marks a cut preview with a line of its own for its own screens, which an entry
    /// does not carry.
    nonisolated static func previewText(fromStored stored: String) -> String? {
        let text = (stored.components(separatedBy: "\n\n--- Preview truncated").first ?? stored)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Once, on the first launch of 5.9.1: the document and library entries 5.7 to 5.9 made carry an app item, which can
    /// take the tap (`documentItem`, `libraryItem`), and those 5.6 made expire after 30 days. Each one is written again
    /// whole: "index insertions are treated as a full delete of any existing item, followed by an insert"
    /// (CSSearchableItem.h, read 2026-12-24), and an update would keep what the entry has. A run that is cut short goes
    /// on where it stopped. Each window asks for this when it opens, and the background task before its refresh
    /// (`refreshInBackground`). One run is under way at a time. A second one waits for it and goes on with what it left:
    /// the window can open while the background task's run is under way, and that one stops when its time is up.
    ///
    /// The pages the app gave Spotlight as activities go too: "Viewing Lease.pdf" carried the document as its app item.
    /// From 5.9.1 the app offers no page of its own to search, only these entries and the passages.
    func rewriteEntriesOnce(defaults: UserDefaults = .standard) async {
        while isRewriting {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
        }
        guard Self.shouldRewriteEntries(in: defaults) else { return }
        isRewriting = true
        defer { isRewriting = false }
        guard
            let listed = await indexFromStoredRecords(
                documentIds: nil, libraryIds: nil, asUpdate: false, progress: defaults)
        else { return }
        // Documents are known and none was read: the records couldn't be read this time.
        if listed == 0, let known = knownDocuments ?? Self.readKnownDocuments(), !known.isEmpty { return }
        await NSUserActivity.deleteAllSavedUserActivities()
        defaults.set(true, forKey: Self.rewrittenKey)
        defaults.removeObject(forKey: Self.rewrittenUpToKey)
    }

    private var isRewriting = false

    nonisolated static let rewrittenKey = "spotlightEntriesRewrittenFor591"
    /// The last entry the rewrite wrote, while it isn't finished.
    nonisolated static let rewrittenUpToKey = "spotlightEntriesRewrittenUpTo591"

    /// Not with the switch off: nothing is listed then, and turning it on writes every entry new.
    nonisolated static func shouldRewriteEntries(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: "enableSpotlightIndexing") as? Bool != false && !defaults.bool(forKey: rewrittenKey)
    }

    typealias Entry = (item: CSSearchableItem, document: OIDocumentEntity?)

    /// One entry per library and per document, each document's with its record. The records are
    /// two small files (one record per library and per document, no passages), so they are read
    /// on the main actor, where they are decoded.
    private static func entries(
        from records: (libraries: [KnowledgeContainer], documents: [Document]), domain: String,
        documentIds: Set<UUID>?, libraryIds: Set<UUID>?
    ) -> [Entry] {
        let containers = records.libraries
        var items: [Entry] = []
        for container in containers where libraryIds?.contains(container.id) ?? (documentIds == nil) {
            items.append((libraryItem(container, domain: domain), nil))
        }
        guard libraryIds == nil || documentIds != nil else { return items }
        let defaultLibrary = containers.first?.id
        let libraryNames = Dictionary(containers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for record in records.documents where documentIds?.contains(record.id) ?? true {
            // A document stored before libraries existed has no library id and lives in the first one.
            guard let libraryId = record.containerId ?? defaultLibrary else { continue }
            let document = OIDocumentEntityQuery.entity(for: record, libraryNames: libraryNames)
            items.append((documentItem(document, domain: "\(domain).\(libraryId.uuidString)"), document))
        }
        return items
    }

    /// A library's entry, which never expires.
    ///
    /// It doesn't carry the library as its app item (5.9.1), for the reason a document's doesn't (`documentItem`): "Ask a
    /// Library" takes a library the way "Ask About a Document" takes a document [inferred: a tap on a library's entry
    /// wasn't tried]. `item.associateAppEntity(OILibraryEntityQuery.entity(for: container))` here and another rewrite
    /// would bring it back.
    static func libraryItem(_ container: KnowledgeContainer, domain: String) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .folder)
        attributes.title = container.name
        attributes.contentDescription = container.description
            ?? "Knowledge library with \(container.totalDocuments) documents"
        attributes.keywords = ["library", "knowledge base", "documents", container.name.lowercased()]
        attributes.containerTitle = "OpenIntelligence"
        attributes.containerDisplayName = "Libraries"
        let item = CSSearchableItem(
            uniqueIdentifier: "container-\(container.id.uuidString)", domainIdentifier: domain,
            attributeSet: attributes)
        item.expirationDate = .distantFuture
        return item
    }

    /// A document's entry. Through 5.6 it expired after 30 days and nothing indexed it again; it stays until the
    /// document is deleted (5.7).
    ///
    /// It doesn't carry the document as its app item (5.9.1). With one, a tap in the Simulator asked for a question or
    /// did nothing to be seen, and never opened the document, while a passage, which carries none, opened it [measured
    /// 2026-10-20]. The owner saw a tap on his iPhone start something in the background (5.9, 2026-12-24). Without an app
    /// item the system hands the app this identifier (CSSearchableItem.h), as it does for a passage. Siri and Apple
    /// Intelligence can no longer take the entry as the app's document; `item.associateAppEntity(document)` here and
    /// another rewrite (`rewriteEntriesOnce`) would bring that back, and the wrong tap with it.
    nonisolated static func documentItem(_ document: OIDocumentEntity, domain: String) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .plainText)
        attributes.title = document.filename
        // In an update a nil attribute is deleted (`isUpdate`), so one the record lacks is
        // left unset rather than set to nil.
        if let libraryName = document.libraryName { attributes.containerTitle = libraryName }
        attributes.containerDisplayName = "OpenIntelligence"
        if let pages = document.pageCount { attributes.pageCount = pages as NSNumber }
        if let added = document.addedAt { attributes.addedDate = added }
        attributes.kind = "Ingested Document"
        let item = CSSearchableItem(
            uniqueIdentifier: "document-\(document.id.uuidString)", domainIdentifier: domain,
            attributeSet: attributes)
        item.expirationDate = .distantFuture
        return item
    }

    // MARK: - Chunk Indexing

    /// Passage entries being written, by document. A delete that comes before they are written
    /// cancels the write, and one that comes while they are removes them once they are.
    private var passageIndexing: [UUID: (library: UUID, token: UUID, task: Task<Void, Never>)] = [:]

    /// Indexes a document's passages. The entries are built off the main actor (5.7): a document of
    /// a few thousand passages built them on it, one attribute set each, during the import.
    func indexDocumentChunks(
        documentId: UUID,
        documentName: String,
        chunks: [DocumentChunk],
        containerId: UUID,
        containerName: String
    ) {
        let domain = domainIdentifier
        let index = searchableIndex
        let passageDomain = "\(domain).\(containerId.uuidString).\(documentId.uuidString)"
        let token = UUID()
        let task = Task {
            defer {
                if passageIndexing[documentId]?.token == token { passageIndexing[documentId] = nil }
            }
            let items = await Self.passageItems(
                documentId: documentId, documentName: documentName, chunks: chunks,
                containerId: containerId, containerName: containerName, domain: domain)
            guard !Task.isCancelled, Self.isEnabled else { return }
            do {
                try await index.indexSearchableItems(items)
                Log.debug("[Spotlight] Indexed \(items.count) chunks of document '\(documentName)'", category: .ingestion)
            } catch {
                Log.error("[Spotlight] Failed to index \(items.count) chunks: \(error.localizedDescription)", category: .ingestion)
            }
            // The document was deleted, or the switch turned off, while the entries were written.
            if Task.isCancelled || !Self.isEnabled {
                try? await index.deleteSearchableItems(withDomainIdentifiers: [passageDomain])
            }
        }
        passageIndexing[documentId] = (containerId, token, task)
    }

    /// A passage's title in Spotlight: its document, and its page where it has one (5.7). It read
    /// "Juniper Flats Lease - Unit 4B.pdf — Page 3 [Chunk 13]", the passage's internal number in front of
    /// people, and "Page 1" for a text file, which has no pages (iOS 27 Simulator, 2026-10-20).
    nonisolated static func passageTitle(documentName: String, pageNumber: Int?) -> String {
        guard let pageNumber, pageNumber > 0 else { return documentName }
        return "\(documentName), page \(pageNumber)"
    }

    /// A passage's entry is named `passage-<document>-<passage>`, so a tap opens its document
    /// (`AppLink.destination(forSpotlightIdentifier:)`); through 5.6 it was `chunk-<passage>`,
    /// which opened nothing. It lasts as long as its document: `deindexDocument` removes the
    /// document's passage domain.
    @concurrent nonisolated private static func passageItems(
        documentId: UUID, documentName: String, chunks: [DocumentChunk], containerId: UUID,
        containerName: String, domain: String
    ) async -> sending [CSSearchableItem] {
        chunks.map { chunk -> CSSearchableItem in
            let attributeSet = CSSearchableItemAttributeSet(contentType: .text)
            attributeSet.title = passageTitle(documentName: documentName, pageNumber: chunk.metadata.pageNumber)
            attributeSet.contentDescription = String(chunk.content.prefix(300))
            attributeSet.containerTitle = containerName
            attributeSet.containerDisplayName = "OpenIntelligence"

            var keys = ["chunk", "section", "excerpt", documentName.lowercased()]
            if let section = chunk.metadata.sectionTitle {
                keys.append(section.lowercased())
                attributeSet.headline = section
            }
            keys.append(contentsOf: chunk.metadata.keywords)
            attributeSet.keywords = keys

            if let page = chunk.metadata.pageNumber {
                attributeSet.pageCount = page as NSNumber
            }

            // No `relatedUniqueIdentifier`, which 5.6 set here: Apple documents it for activities
            // only (CSSearchableItemAttributeSet_General.h). The domain ties a passage to its
            // document for deletion, and the identifier for opening.
            let item = CSSearchableItem(
                uniqueIdentifier: "passage-\(documentId.uuidString)-\(chunk.id.uuidString)",
                domainIdentifier: "\(domain).\(containerId.uuidString).\(documentId.uuidString)",
                attributeSet: attributeSet
            )
            item.expirationDate = .distantFuture
            return item
        }
    }

    // MARK: - Entries of documents that are gone

    /// Every document this device knows, with its library: those read from disk at the last load
    /// and those an import here has listed since. Kept in the device's own folder, because each
    /// device has its own Spotlight index. Nil until it is first needed.
    private var knownDocuments: [UUID: UUID]?
    /// Documents an import on this device has listed whose record is not written yet.
    private var importing: Set<UUID> = []
    /// The last write of `knownDocuments`, so the writes land in order.
    private var knownDocumentsWrite: Task<Void, Never>?

    nonisolated private static var knownDocumentsURL: URL {
        AppSupportPaths.localCacheDir().appendingPathComponent("spotlight_documents.json")
    }

    /// The documents as read from disk (`RAGService.applyLoadedDocuments`), which is where a
    /// document deleted on another device arrives. From 5.7 entries do not expire, so the entries
    /// of a document that is gone, and of an import that stopped before its record was written,
    /// are removed here. A document this device has not listed, one imported on another device or
    /// while the switch was off, is listed from its record, without its passages.
    func documentsLoaded(_ documents: [Document], defaultLibraryId: UUID?) {
        var present: [UUID: UUID] = [:]
        for document in documents {
            guard let library = document.containerId ?? defaultLibraryId else { continue }
            present[document.id] = library
        }
        importing.subtract(present.keys)
        guard let known = knownDocuments ?? Self.readKnownDocuments() else {
            // The first load of 5.7 on this device: what is on disk is what it knows.
            knownDocuments = present
            writeKnownDocuments()
            return
        }
        let change = Self.change(known: known, present: present, importing: importing)
        knownDocuments = change.known
        guard change.known != known else { return }
        writeKnownDocuments()
        if !change.gone.isEmpty {
            searchableIndex.deleteSearchableItems(
                withIdentifiers: change.gone.keys.map { "document-\($0.uuidString)" }) { _ in }
            searchableIndex.deleteSearchableItems(
                withDomainIdentifiers: change.gone.map { "\(domainIdentifier).\($0.value.uuidString).\($0.key.uuidString)" }
            ) { _ in }
            Log.info(
                "[Spotlight] Removed the entries of \(change.gone.count) document(s) no longer in the libraries",
                category: .initialization)
            VerificationJournal.record(
                "spotlight.removedGone", ["count": "\(change.gone.count)", "arrived": "\(change.arrived.count)"])
        }
        if !change.arrived.isEmpty {
            Task { await reindexFromStoredRecords(documentIds: change.arrived) }
        }
    }

    /// What a load changes: the documents gone (not on disk and not being imported), the ones that
    /// arrived, and what is known afterwards.
    nonisolated static func change(
        known: [UUID: UUID], present: [UUID: UUID], importing: Set<UUID>
    ) -> (gone: [UUID: UUID], arrived: Set<UUID>, known: [UUID: UUID]) {
        let gone = known.filter { present[$0.key] == nil && !importing.contains($0.key) }
        let arrived = Set(present.keys.filter { known[$0] == nil })
        var next = present
        for id in importing { if let library = known[id] { next[id] = library } }
        return (gone, arrived, next)
    }

    private func updateKnownDocuments(_ change: (inout [UUID: UUID]) -> Void) {
        var known = knownDocuments ?? Self.readKnownDocuments() ?? [:]
        let before = known
        change(&known)
        knownDocuments = known
        if known != before { writeKnownDocuments() }
    }

    nonisolated private static func readKnownDocuments() -> [UUID: UUID]? {
        guard let data = try? Data(contentsOf: knownDocumentsURL),
            let stored = try? JSONDecoder().decode([String: String].self, from: data)
        else { return nil }
        var known: [UUID: UUID] = [:]
        for (document, library) in stored {
            if let document = UUID(uuidString: document), let library = UUID(uuidString: library) {
                known[document] = library
            }
        }
        return known
    }

    private func writeKnownDocuments() {
        guard let known = knownDocuments else { return }
        let stored = Dictionary(uniqueKeysWithValues: known.map { ($0.key.uuidString, $0.value.uuidString) })
        let previous = knownDocumentsWrite
        knownDocumentsWrite = Task.detached(priority: .utility) {
            await previous?.value
            do {
                try JSONEncoder().encode(stored).write(to: Self.knownDocumentsURL, options: .atomic)
            } catch {
                Log.warning("[Spotlight] The list of documents could not be saved: \(error.localizedDescription)", category: .initialization)
            }
        }
    }
}

// MARK: - Documents and libraries as Spotlight's app items (5.7)

/// Both kinds of entry carried their app item from 5.7 to 5.9 (`associateAppEntity`), and carry none since 5.9.1
/// (`documentItem`, `libraryItem`). The conformances stay: Spotlight asks for its entries again through them
/// (`IndexedEntityQuery`). They live here, beside the index, because the engine package leaves this folder out.
extension OIDocumentEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        var parts: [String] = []
        if let libraryName { parts.append("In \(libraryName)") }
        if let pageCount, pageCount > 0 { parts.append("\(pageCount) page\(pageCount == 1 ? "" : "s")") }
        parts.append("\(totalChunks) passage\(totalChunks == 1 ? "" : "s")")
        attributes.contentDescription = parts.joined(separator: ", ")
        attributes.addedDate = addedAt
        return attributes
    }
}

extension OILibraryEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.contentDescription =
            "\(totalDocuments) document\(totalDocuments == 1 ? "" : "s"), \(totalChunks) passage\(totalChunks == 1 ? "" : "s")"
        return attributes
    }
}

/// On iOS and macOS 27 Spotlight asks the app to index its items again when it finds a problem
/// with the index.
@available(iOS 27.0, macOS 27.0, *)
extension OIDocumentEntityQuery: IndexedEntityQuery {
    func reindexEntities(for identifiers: [UUID], indexDescription _: CSSearchableIndexDescription) async throws {
        await SpotlightIndexService.shared.reindexFromStoredRecords(documentIds: Set(identifiers))
    }

    func reindexAllEntities(indexDescription _: CSSearchableIndexDescription) async throws {
        await SpotlightIndexService.shared.reindexFromStoredRecords()
    }
}

@available(iOS 27.0, macOS 27.0, *)
extension OILibraryEntityQuery: IndexedEntityQuery {
    func reindexEntities(for identifiers: [UUID], indexDescription _: CSSearchableIndexDescription) async throws {
        await SpotlightIndexService.shared.reindexFromStoredRecords(libraryIds: Set(identifiers))
    }

    func reindexAllEntities(indexDescription _: CSSearchableIndexDescription) async throws {
        await SpotlightIndexService.shared.reindexFromStoredRecords(libraryIds: Set(OILibraryEntityQuery.loadContainers().map(\.id)))
    }
}
