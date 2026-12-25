import Foundation
import OSLog
import CoreML
import NaturalLanguage
import PDFKit

// MARK: - Large Document Streaming Ingestion
struct StreamingIngestionState: Codable {
    let documentId: UUID
    let lastCompletedPage: Int
    let totalChunks: Int
    let totalWords: Int
    let totalChars: Int
    /// The library the pages went into, and how many of the document's passages it held once they had. Both are nil in a
    /// position saved by 5.9 or earlier.
    var containerId: UUID?
    var storedPassages: Int?
    /// How many bytes of the document's text were stored by then. A batch cut short leaves its text after them, and a
    /// resume reads that batch again. nil in a position saved by 5.9 or earlier.
    var storedTextBytes: Int?

    static let fileName = "ingestion_state.json"

    static func read(at url: URL) -> StreamingIngestionState? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(StreamingIngestionState.self, from: $0) }
    }
}

/// An import that read its file and could not write the document's record.
struct DocumentRecordNotSaved: LocalizedError {
    let filename: String
    var errorDescription: String? {
        "\(filename) was read, but its record couldn't be saved on this device. Check the free space, then import it again."
    }
}

extension RAGService {

    /// Streams large PDFs in batches of pages to prevent OOM crashes during extraction and embedding.
    func importLargePDFStreamed(
        at url: URL,
        trackingId: UUID,
        filename: String,
        activeContainerId: UUID,
        chunkOverride: DocumentProcessor.ChunkingOverride?,
        providerId: String,
        embeddingDim: Int,
        containerEmbeddingService: EmbeddingService,
        documentId requestedDocumentId: UUID? = nil,
        replacesReadableText: Bool = false
    ) async throws {
        Log.info("[RAGService] Streaming large PDF ingestion for \(filename)", category: .ingestion)
        
        let extractionStartTime = Date()
        
        // Compute fingerprint and checkpoint path
        let fingerprint = documentProcessor.computeDocumentFingerprint(at: url)
        let checkpointDir = documentProcessor.checkpointDirectoryURL(for: fingerprint)
        let stateURL = checkpointDir.appendingPathComponent(StreamingIngestionState.fileName)
        
        // A rebuild's id (5.8, `addDocument(documentId:)`). A rebuild starts from the first page, and what it reads waits
        // here until the last one: the document keeps its passages, its text and its pages until all that replaces them
        // is ready. They were cleared before the first page was read, so a file that couldn't be read, or a rebuild cut
        // short, left the document with less than it had (2026-12-25). Memory is held for the text and the vectors only.
        var documentId = requestedDocumentId ?? UUID()
        let isRebuild = requestedDocumentId != nil
        var newPassages: [DocumentChunk] = []
        var newRows: [SQLiteFullTextService.ChunkRow] = []
        var newText: [String] = []
        var newPages: [(pageNumber: Int, content: String)] = []
        if isRebuild { try? FileManager.default.removeItem(at: stateURL) }
        var lastCompletedPage: Int? = nil
        var totalChunks = 0
        var totalWords = 0
        var totalChars = 0
        
        // Restore session state if it exists, and only while the pages it counts are still stored
        if let state = StreamingIngestionState.read(at: stateURL),
            try await isStillStored(state, in: activeContainerId, filename: filename)
        {
            documentId = state.documentId
            lastCompletedPage = state.lastCompletedPage
            totalChunks = state.totalChunks
            totalWords = state.totalWords
            totalChars = state.totalChars
            // What a batch cut short left in the index goes before that batch is read again: through 5.9 its text was
            // stored twice, so a count of a word came out too high (2026-12-24).
            if state.lastCompletedPage >= 0 {
                _ = await SQLiteFullTextService.shared.cutBack(
                    documentId, toTextBytes: state.storedTextBytes, firstChunk: totalChunks)
            } else {
                await SQLiteFullTextService.shared.deleteChunks(for: documentId)
                await SQLiteFullTextService.shared.delete(for: documentId)
            }
            Log.info("[RAGService] Restored streaming ingestion session for \(filename): documentId=\(documentId), lastCompletedPage=\(state.lastCompletedPage), chunks=\(totalChunks)", category: .ingestion)
        } else if !isRebuild {
            let initialState = StreamingIngestionState(
                documentId: documentId,
                lastCompletedPage: -1,
                totalChunks: 0,
                totalWords: 0,
                totalChars: 0,
                containerId: activeContainerId,
                storedPassages: 0
            )
            if let initialData = try? JSONEncoder().encode(initialState) {
                try? initialData.write(to: stateURL, options: .atomic)
            }
        }
        
        // Find total pages
        let pdfDoc = PDFDocument(url: url)
        let totalPages = pdfDoc?.pageCount ?? 100 // fallback if unknown
        
        let batchSize = 15 // 15 pages per batch to keep memory strictly under 300MB
        // Whether reading nothing at all is a failure: for a new import, and for a rebuild of a document that had words.
        let needsText =
            requestedDocumentId == nil || replacesReadableText
            || Self.hadReadableText(
                documents.first { $0.id == requestedDocumentId }, batches: (totalPages + batchSize - 1) / batchSize)
        // The container this import targets, not whichever one is on screen when the loop runs.
        // This function already takes `activeContainerId` and uses it for every other write; the
        // vector store was the one place it read the live value instead, and a streamed import is
        // the longest-running kind, so it had the widest window to diverge. See `dbForContainer`.
        let db = try await dbForContainer(activeContainerId)
        
        for startPage in stride(from: 0, to: totalPages, by: batchSize) {
            let endPage = min(startPage + batchSize - 1, totalPages - 1)
            let pageRange = startPage...endPage
            
            // Skip already fully processed batches
            if let lastPage = lastCompletedPage, endPage <= lastPage {
                Log.info("[RAGService] Skipping already ingested batch: Pages \(startPage+1)-\(endPage+1)", category: .ingestion)
                continue
            }
            
            await MainActor.run {
                updateIngestionItem(
                    id: trackingId,
                    filename: filename,
                    stage: .extracting,
                    detail: "Batch \((startPage / batchSize) + 1): Pages \(startPage+1)-\(endPage+1) of \(totalPages)...",
                    progress: Double(startPage) / Double(totalPages)
                )
            }
            
            try Task.checkCancellation()
            
            // 1. Process Batch
            let (doc, processedChunks) = try await documentProcessor.processDocument(
                at: url,
                chunkOverride: chunkOverride,
                containerId: activeContainerId,
                pageRange: pageRange,
                documentId: documentId,
                keepsText: isRebuild
                    ? { text, pages in
                        newText.append(text)
                        newPages += pages
                    } : nil
            )
            
            guard !processedChunks.isEmpty else { continue }
            // Pages with no text come back as one blank passage. A rebuild of a document that never had any words keeps it:
            // with none its library would ask for the rebuild again and again.
            if needsText,
                processedChunks.allSatisfy({ $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            {
                continue
            }

            // Each batch of pages comes back with its passages numbered from zero. The keyword
            // index names a passage's row by the document and that number
            // (`SQLiteFullTextService.storeChunks`), so through 5.6 a later batch's rows met rows
            // already stored under the same names and were not stored, and nothing was logged.
            // The document's numbers now go on from the batch before, as a text file's pieces do.
            let batchMetadata = Self.documentNumbered(
                processedChunks.map(\.metadata), chunkBase: totalChunks, positionBase: 0)

            // The batch's own text, counted when it was read, not its passages: passages overlap, so
            // their counts summed counted the overlap twice (5.7).
            let batchWordCount =
                doc.processingMetadata?.totalWords ?? processedChunks.reduce(0) { $0 + $1.metadata.wordCount }
            totalChunks += processedChunks.count
            totalWords += batchWordCount
            totalChars += processedChunks.reduce(0) { $0 + $1.metadata.characterCount }
            
            await MainActor.run {
                updateIngestionItem(
                    id: trackingId,
                    filename: filename,
                    stage: .embedding,
                    detail: "Vectorizing batch \((startPage / batchSize) + 1) (\(processedChunks.count) chunks)",
                    progress: (Double(startPage) / Double(totalPages)) + 0.05
                )
            }
            
            // 2. Embed Batch
            var textsToEmbed: [String] = []
            // Each passage carries its document and section, as on the normal import path (5.8, `passagePrefix`).
            let documentPrefix = buildContextualPrefix(filename: doc.filename)
            let prefixes = processedChunks.indices.map { place in
                Self.passagePrefix(
                    document: documentPrefix, sectionPath: batchMetadata[place].sectionPath,
                    sectionTitle: batchMetadata[place].sectionTitle)
            }
            let embeddingWindow = containerEmbeddingService.maxSafeTokens
            await containerEmbeddingService.waitForTokenizer()
            var passagesAtTheWindow = 0

            let passageTexts = try await passageTextsForEmbedding(processedChunks.map(\.text), in: activeContainerId)
            for place in processedChunks.indices {
                // See `embeddingText`: whole when it fits the model's window, never cut to a
                // fixed number of characters.
                let forEmbedding = Self.embeddingText(
                    prefix: prefixes[place], passage: passageTexts[place], window: embeddingWindow,
                    countTokens: { containerEmbeddingService.countTokens($0) })
                if forEmbedding.reachesWindow { passagesAtTheWindow += 1 }
                textsToEmbed.append(forEmbedding.text)
            }
            if passagesAtTheWindow > 0 {
                Log.warning(
                    "[RAGService] \(doc.filename): \(passagesAtTheWindow) of \(processedChunks.count) passages in this "
                        + "batch reach the embedding model's \(embeddingWindow)-token window; the vector of each "
                        + "covers its first \(embeddingWindow) tokens and the stored text is whole",
                    category: .ingestion)
            }
            
            let batchEmbeddings = try await containerEmbeddingService.generateEmbeddings(for: textsToEmbed)
            try EmbeddingVectorCheck.requireUsable(batchEmbeddings, of: doc.filename)
            
            // 3. Store in DB
            var dbChunks: [DocumentChunk] = []
            for (place, (chunk, embedding)) in zip(processedChunks, batchEmbeddings).enumerated() {
                let uniqueChunkId = UUID()
                dbChunks.append(DocumentChunk(
                    id: uniqueChunkId,
                    documentId: documentId,
                    content: chunk.text,
                    parentContent: chunk.parentText,
                    contextualPrefix: prefixes[place],
                    embedding: embedding,
                    metadata: batchMetadata[place]
                ))
            }
            
            if !isRebuild { try await db.storeBatch(chunks: dbChunks) }
            
            // 4. Store Chunks in FTS5 Index
            let fts5ChunkData = zip(processedChunks, batchMetadata).map { chunk, numbered -> (
                chunkIndex: Int, pageNumber: Int?, sectionTitle: String?,
                sectionPath: String?, structureType: String?, chunkType: String?,
                tableTitle: String?, content: String,
                structuredMetadata: SQLiteFullTextService.StructuredChunkMetadata?
            ) in
                let pathStr = chunk.metadata.sectionPath?.joined(separator: " > ")
                var structuredMetadata: SQLiteFullTextService.StructuredChunkMetadata? = nil
                if let rawTable = chunk.metadata.tableTitle, let payload = chunk.structuredTable {
                    structuredMetadata = SQLiteFullTextService.StructuredChunkMetadata(
                        chunkType: chunk.metadata.chunkType?.rawValue,
                        tableTitle: rawTable,
                        headers: payload.headers,
                        rows: payload.rows,
                        searchText: payload.title,
                        extractionQuality: payload.extractionQuality,
                        extractionSource: payload.extractionSource,
                        lowQualityRowIndices: payload.lowQualityRowIndices
                    )
                }
                return (
                    chunkIndex: numbered.chunkIndex,
                    pageNumber: chunk.metadata.pageNumber,
                    sectionTitle: chunk.metadata.sectionTitle,
                    sectionPath: pathStr,
                    structureType: chunk.metadata.structureType,
                    chunkType: chunk.metadata.chunkType?.rawValue,
                    tableTitle: chunk.metadata.tableTitle,
                    content: chunk.text,
                    structuredMetadata: structuredMetadata
                )
            }
            
            if isRebuild {
                newPassages += dbChunks
                newRows += fts5ChunkData
                continue
            }
            let rowsStored = await SQLiteFullTextService.shared.storeChunks(
                documentId: documentId,
                containerId: activeContainerId,
                chunks: fts5ChunkData,
                append: true
            )
            if !rowsStored { Self.oweKeywordRows(of: documentId) }
            
            // Flush to vector DB binary files immediately for crash and sleep resilience
            try await db.persist()
            
            // Save state progress after successful DB and FTS commits
            let state = StreamingIngestionState(
                documentId: documentId,
                lastCompletedPage: endPage,
                totalChunks: totalChunks,
                totalWords: totalWords,
                totalChars: totalChars,
                containerId: activeContainerId,
                storedPassages: try await db.chunkCount(forDocument: documentId),
                storedTextBytes: await SQLiteFullTextService.shared.storedTextBytes(for: documentId)
            )
            if let stateData = try? JSONEncoder().encode(state) {
                try? stateData.write(to: stateURL, options: .atomic)
            }
            
            Log.info("[RAGService] Streamed and persisted batch \((startPage / batchSize) + 1): \(processedChunks.count) chunks", category: .ingestion)
        }
        
        // Nothing could be read, as `processDocument` says of a file it reads whole. Through round one a PDF over 10 MB
        // was listed as Complete here with nothing in it, and through round two so was a rebuilt one that had had words
        // (2026-12-24).
        if needsText, totalChunks == 0 {
            if !isRebuild { await SQLiteFullTextService.shared.delete(for: documentId) }
            try? FileManager.default.removeItem(at: stateURL)
            throw totalPages == 0 ? DocumentProcessingError.emptyDocument : DocumentProcessingError.imageOnlyPDF
        }

        if isRebuild {
            try Task.checkCancellation()
            try await clearForItsReplacement(documentId)
            try await db.storeBatch(chunks: newPassages)
            try await db.persist()
            let rowsStored = await SQLiteFullTextService.shared.replaceDocument(
                documentId, containerId: activeContainerId, text: newText.filter { !$0.isEmpty }.joined(separator: "\n\n"),
                pages: newPages, chunks: newRows)
            if !rowsStored { Self.oweKeywordRows(of: documentId) }
        }

        let extractionTime = Date().timeIntervalSince(extractionStartTime)
        
        // Finalize metadata and cache refresh
        // The hash `addDocument` put on the queue item. Without it this document had none, so importing the same
        // file again made a second copy and a watched folder couldn't find it (5.8).
        let fileHash = await MainActor.run { self.ingestionItems.first { $0.id == trackingId }?.documentHash }
        let document = Document(
            id: documentId,
            filename: filename,
            fileURL: url,
            fileHash: fileHash,
            contentType: .pdf,
            totalChunks: totalChunks,
            containerId: activeContainerId
        )
        
        await MainActor.run {
            self.listImportedDocument(document, adjustingStoredCount: true)
            self.syncContainerStats(for: activeContainerId, lastIndexedAt: Date())
        }
        
        // Synchronously save document metadata to disk before yielding/generating suggested questions
        guard await saveDocumentsToDisk() else {
            Self.documentsNotRecorded.insert(documentId)
            throw DocumentRecordNotSaved(filename: filename)
        }

        // A library this import filled from empty was built by the current pipeline, so its embedding fingerprint is
        // recorded, as the whole-file path records it (5.7). Without it the library's first question read the missing
        // fingerprint as vectors of unknown age and asked for a rebuild (`resolveEmbeddingContext`): seen on 2026-10-19
        // in the iOS 27.0 Simulator for a library whose first document was a PDF over 10 MB.
        if let stored = try? await db.count(), stored == totalChunks {
            await MainActor.run { self.stampEmbeddingFingerprintIfAbsent(for: activeContainerId) }
        }
        
        // Its overview, tags, suggested questions and word lists, from a sample of its passages, with the waiting work.
        // Through 5.9 it got the questions alone, and every passage was loaded at once for them (2026-12-24).
        Self.deferEnrichment(of: documentId, in: activeContainerId, readInPieces: true)

        await MainActor.run {
            updateIngestionItem(id: trackingId, filename: filename, stage: .complete, detail: "Ingested \(totalPages) pages in batches") { metrics in
                metrics.totalWords = totalWords
                metrics.chunkCount = totalChunks
                metrics.extractionTimeMs = Int(extractionTime * 1000)
            }
            
        }
        
        // Clean up temporary page checkpoints and session state files on successful ingestion completion
        documentProcessor.cleanCheckpoints(for: url)
    }

    /// Whether any of a document's stored passages has words, which a rebuild asks before it clears them.
    static func anyHasWords(_ passages: [DocumentChunk]) -> Bool {
        passages.contains { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Whether a PDF read in batches had words before its rebuild, by its record, for one whose passages are gone
    /// already (`anyHasWords`). The record counts no words, and through 5.9 each batch of pages with no text was stored
    /// as one blank passage, so only more passages than batches say that it had.
    static func hadReadableText(_ listed: Document?, batches: Int) -> Bool {
        guard let listed else { return false }
        return (listed.processingMetadata?.totalWords ?? 0) > 0 || listed.totalChunks > batches
    }

    /// Whether the pages an earlier import of this file stored are still in this library, so the import can go on after
    /// them. When they are not, what is left of them is removed and the file starts from its first page: the pages before
    /// the saved position are skipped without a look, so through 5.9 a file stopped and chosen again, or resumed with
    /// another library open, could come in without its first pages and still say it was complete (found 2026-12-24).
    func isStillStored(
        _ state: StreamingIngestionState, in containerId: UUID, filename: String
    ) async throws -> Bool {
        // A document deleted after a rebuild of it stopped: its id is never listed again (`saveDocumentsToDisk`), so the
        // same file added anew under it was gone at the next launch (2026-12-24).
        if Self.isRecordedAsDeleted(state.documentId) { return false }
        let stored = try await dbForContainer(containerId).chunkCount(forDocument: state.documentId)
        let sameLibrary = state.containerId == nil || state.containerId == containerId
        // No pages are counted yet when the first ones were cut short, and passages of theirs would be stored twice.
        let expected = state.lastCompletedPage < 0 ? 0 : state.storedPassages
        // Its text can have lost its end where its passages have not, and the pages before the position are not read again.
        let textBytes = await SQLiteFullTextService.shared.storedTextBytes(for: state.documentId) ?? 0
        let textIsThere = textBytes >= state.storedTextBytes ?? 0
        if sameLibrary, textIsThere, expected.map({ $0 == stored }) ?? (stored > 0 || state.totalChunks == 0) { return true }

        Log.warning(
            "[RAGService] \(filename): \(state.totalChunks) passage(s) of its first \(state.lastCompletedPage + 1) pages were "
                + "stored and this library holds \(stored), with \(textBytes) of \(state.storedTextBytes ?? 0) bytes of their "
                + "text; starting from the first page",
            category: .ingestion)
        // A stopped rebuild's position names the listed document, whose passages stay (`purgeStreamedImport`).
        guard !documents.contains(where: { $0.id == state.documentId }) else { return false }
        for library in Set([containerId, state.containerId ?? containerId]) {
            if let earlier = try? await dbForContainer(library) {
                try? await removeStreamedTextChunks(documentId: state.documentId, from: earlier)
            }
        }
        return false
    }
}
