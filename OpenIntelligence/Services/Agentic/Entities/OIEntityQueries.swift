//
//  OIEntityQueries.swift
//  OpenIntelligence
//

import AppIntents
import Foundation
#if os(iOS)
    import UIKit
#endif

/// A document's file is handed to another app or action only while the iPhone or iPad is unlocked (5.9.1). The actions
/// here that return document text ask for the unlock themselves, and passages and answers come only from those. The Find
/// actions can't ask: the system makes them from the queries below, and a query has no policy in the 27.0 and 27.2 SDKs
/// (`AppEntity` gets one in 27.3, Apple's documentation, read 2026-12-25). So on a locked device they still return names,
/// which Siri needs to know which document is meant, and nothing of what a document says. A Mac's files aren't locked
/// this way.
@MainActor
enum DocumentHandover {
    /// Whether the device is unlocked. Tests set their own.
    static var isUnlocked: @MainActor () -> Bool = {
        #if os(iOS)
            return UIApplication.shared.isProtectedDataAvailable
        #else
            return true
        #endif
    }

    static func check() throws {
        guard isUnlocked() else {
            throw OIIntentError("Unlock this device first. Your documents stay here while it's locked.")
        }
    }
}

/// Reads documents and libraries from the files the app keeps them in, so a shortcut can list and
/// pick them without the app's engine being built.
@available(iOS 16.0, macOS 13.0, *)
struct OIDocumentEntityQuery: EntityQuery, EntityStringQuery, EnumerableEntityQuery {
    func entities(for identifiers: [OIDocumentEntity.ID]) async throws -> [OIDocumentEntity] {
        let docs = Self.loadAllDocuments()
        return Self.recorded("ids", docs.filter { identifiers.contains($0.id) }, asked: identifiers.count)
    }

    func suggestedEntities() async throws -> [OIDocumentEntity] {
        Self.recorded("suggested", Self.loadAllDocuments())
    }

    func entities(matching displayName: String) async throws -> [OIDocumentEntity] {
        Self.recorded("name", Self.loadAllDocuments().filter { $0.filename.localizedCaseInsensitiveContains(displayName) })
    }

    func allEntities() async throws -> [OIDocumentEntity] {
        Self.recorded("all", Self.loadAllDocuments())
    }

    /// Which query the system asked and what came back with which properties (5.8 journal): counts only.
    private static func recorded(_ query: String, _ documents: [OIDocumentEntity], asked: Int? = nil) -> [OIDocumentEntity] {
        guard VerificationJournal.isEnabled else { return documents }
        var fields = [
            "query": query, "count": "\(documents.count)",
            "withLibrary": "\(documents.filter { $0.libraryName != nil }.count)",
            "withPages": "\(documents.filter { $0.pageCount != nil }.count)",
        ]
        if let asked { fields["asked"] = "\(asked)" }
        VerificationJournal.record("entity.documents", fields)
        return documents
    }

    /// An enumerable query is what gives Shortcuts a "Find Documents" action: the system lists
    /// every document through `allEntities()` and filters and sorts on the item's properties.
    static var findIntentDescription: IntentDescription? {
        IntentDescription(
            "Finds documents in your libraries by name, type, library, date added, pages, words or passages.",
            categoryName: "Documents",
            searchKeywords: ["find", "filter", "documents"])
    }

    /// Every stored document, with its library's name joined in.
    static func loadAllDocuments() -> [OIDocumentEntity] {
        let libraryNames = Dictionary(
            OILibraryEntityQuery.loadContainers().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return loadDocumentRecords().map { entity(for: $0, libraryNames: libraryNames) }
    }

    static func entity(for document: Document, libraryNames: [UUID: String]) -> OIDocumentEntity {
        OIDocumentEntity(
            id: document.id,
            filename: document.filename,
            totalChunks: document.totalChunks,
            kind: document.contentType.rawValue,
            addedAt: document.addedAt,
            pageCount: document.processingMetadata?.pagesProcessed,
            wordCount: document.processingMetadata?.totalWords,
            libraryName: document.containerId.flatMap { libraryNames[$0] }
        )
    }

    /// Where a document's file is stored, for handing it over: it refuses while the device is locked. The entity carries
    /// no path, so this reads the record again.
    static func storedFileURL(for id: UUID) async throws -> URL {
        try await DocumentHandover.check()
        guard let document = loadDocumentRecords().first(where: { $0.id == id }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let url = document.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
    }

    /// Every stored document record, read from the documents file, but those whose deletion is waiting out its
    /// undo seconds (5.7, `PendingDocumentRemovalLedger`): they are out of the app's list, so not offered here. A record
    /// this version can't read is left out alone (`UnreadableList`). Through 5.9 one hid every document from Siri,
    /// Shortcuts and Spotlight.
    static func loadDocumentRecords() -> [Document] {
        let url = AppSupportPaths.documentsMetadataURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            let data = try Data(contentsOf: url)
            let pending = PendingDocumentRemovalLedger.allIds()
            return try UnreadableList.entries(Document.self, in: data, of: url).filter { !pending.contains($0.id) }
        } catch {
            return []
        }
    }
}

@available(iOS 16.0, macOS 13.0, *)
struct OILibraryEntityQuery: EntityQuery, EntityStringQuery, EnumerableEntityQuery {
    func entities(for identifiers: [OILibraryEntity.ID]) async throws -> [OILibraryEntity] {
        let found = Self.loadAllLibraries().filter { identifiers.contains($0.id) }
        VerificationJournal.record(
            "entity.libraries", ["query": "ids", "asked": "\(identifiers.count)", "count": "\(found.count)"])
        return found
    }

    func suggestedEntities() async throws -> [OILibraryEntity] {
        Self.loadAllLibraries()
    }

    func entities(matching displayName: String) async throws -> [OILibraryEntity] {
        Self.loadAllLibraries().filter { $0.name.localizedCaseInsensitiveContains(displayName) }
    }

    func allEntities() async throws -> [OILibraryEntity] {
        Self.loadAllLibraries()
    }

    static var findIntentDescription: IntentDescription? {
        IntentDescription(
            "Finds libraries by name, document count, passage count or date.",
            categoryName: "Libraries",
            searchKeywords: ["find", "filter", "libraries"])
    }

    static func loadAllLibraries() -> [OILibraryEntity] {
        let containers = loadContainers()
        // Counted from the document records, as the app shows it (5.8, `ContainerService.documentCount`): the
        // library's saved total can be higher than it holds after an iCloud merge.
        let counts = ContainerService.documentCounts(
            of: OIDocumentEntityQuery.loadDocumentRecords().map(\.containerId), defaultLibrary: containers.first?.id)
        return containers.map { entity(for: $0, documentCount: counts[$0.id, default: 0]) }
    }

    static func entity(for container: KnowledgeContainer) -> OILibraryEntity {
        entity(for: container, documentCount: nil)
    }

    static func entity(for container: KnowledgeContainer, documentCount: Int?) -> OILibraryEntity {
        OILibraryEntity(
            id: container.id,
            name: container.name,
            totalDocuments: documentCount ?? container.totalDocuments,
            totalChunks: container.totalChunks,
            createdAt: container.createdAt,
            lastIndexedAt: container.lastIndexedAt
        )
    }

    static func loadContainers() -> [KnowledgeContainer] {
        let url = AppSupportPaths.containersListURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            let data = try Data(contentsOf: url)
            return try UnreadableList.entries(ofList: [KnowledgeContainer].self, in: data, of: url)
        } catch {
            return []
        }
    }
}
