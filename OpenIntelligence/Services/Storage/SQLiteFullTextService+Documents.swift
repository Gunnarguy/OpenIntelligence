//
//  SQLiteFullTextService+Documents.swift
//  OpenIntelligence
//
//  Part of SQLiteFullTextService, moved from SQLiteFullTextService.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import Foundation
import NaturalLanguage
import SQLite3
import Accelerate


extension SQLiteFullTextService {
    // MARK: - Core CRUD Operations

    /// Store document text in FTS5 index
    /// - Parameters:
    ///   - text: Complete document text
    ///   - documentId: Document UUID
    ///   - containerId: Container UUID for isolation
    func store(text: String, for documentId: UUID, containerId: UUID, append: Bool = false) async {
        ensureInitialized()
        guard let db = database else {
            Log.error("[SQLiteFTS5] Database not initialized", category: .vectorDB)
            return
        }

        var finalC = text
        if append {
            if let existingText = await retrieve(for: documentId) {
                if !existingText.isEmpty {
                    finalC = existingText + "\n\n" + text
                }
            }
        }
        await delete(for: documentId)

        // Insert into FTS5 table
        let insertSQL = "INSERT INTO documents (document_id, container_id, content) VALUES (?, ?, ?)"
        var statement: OpaquePointer?

        guard sqlite3_prepare_v2(db, insertSQL, -1, &statement, nil) == SQLITE_OK else {
            Log.error("[SQLiteFTS5] Failed to prepare insert statement", category: .vectorDB)
            return
        }

        defer { sqlite3_finalize(statement) }

        let docIdStr = documentId.uuidString
        let containerIdStr = containerId.uuidString

        sqlite3_bind_text(statement, 1, docIdStr, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(statement, 2, containerIdStr, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(statement, 3, KeywordText.indexed(finalC), -1, SQLITE_TRANSIENT)

        if sqlite3_step(statement) != SQLITE_DONE {
            let error = String(cString: sqlite3_errmsg(db))
            Log.error("[SQLiteFTS5] Insert failed: \(error)", category: .vectorDB)
            return
        }

        // Store in fast-lookup content table (regular B-tree indexed table)
        let contentSQL = "INSERT OR REPLACE INTO document_content (document_id, container_id, content) VALUES (?, ?, ?)"
        var contentStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, contentSQL, -1, &contentStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(contentStmt, 1, docIdStr, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(contentStmt, 2, containerIdStr, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(contentStmt, 3, finalC, -1, SQLITE_TRANSIENT)
            sqlite3_step(contentStmt)
            sqlite3_finalize(contentStmt)
        }

        // Store metadata
        let wordCount = countWords(in: finalC)
        let metaSQL = "INSERT OR REPLACE INTO document_meta (document_id, container_id, character_count, word_count, created_at, text_form) VALUES (?, ?, ?, ?, ?, 1)"
        var metaStmt: OpaquePointer?

        if sqlite3_prepare_v2(db, metaSQL, -1, &metaStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(metaStmt, 1, docIdStr, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(metaStmt, 2, containerIdStr, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(metaStmt, 3, Int64(finalC.count))
            sqlite3_bind_int64(metaStmt, 4, Int64(wordCount))
            sqlite3_bind_double(metaStmt, 5, Date().timeIntervalSince1970)
            sqlite3_step(metaStmt)
            sqlite3_finalize(metaStmt)
        }

        checkpoint()
        Log.debug("[SQLiteFTS5] Stored document \(documentId) (\(finalC.count) chars, \(wordCount) words)", category: .vectorDB)
    }

    /// Puts a document's text, pages, passages and tables in the index in place of what it held for it, in one
    /// transaction with no pause inside. Through 5.9 a keyword rebuild took the old rows out first and wrote the new
    /// ones after, so a full disk or the app ending between the two lost the document's words (2026-12-24).
    /// - Returns: false when anything could not be written, and then the index holds what it held before.
    func replaceDocument(
        _ documentId: UUID, containerId: UUID, text: String,
        pages: [(pageNumber: Int, content: String)], chunks: [ChunkRow]
    ) -> Bool {
        ensureInitialized()
        guard let db = database else { return false }
        let document = documentId.uuidString
        let container = containerId.uuidString

        func run(_ sql: String, _ bind: (OpaquePointer?) -> Void) -> Bool {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(statement) }
            bind(statement)
            return sqlite3_step(statement) == SQLITE_DONE
        }
        func write() -> Bool {
            for table in ["documents", "document_meta", "document_content", "document_pages"] {
                guard run("DELETE FROM \(table) WHERE document_id = ?", { sqlite3_bind_text($0, 1, document, -1, SQLITE_TRANSIENT) })
                else { return false }
            }
            // The search table holds the text as it is searched, and `document_content` the text itself.
            for (table, text) in [("documents", KeywordText.indexed(text)), ("document_content", text)] {
                let stored = run("INSERT INTO \(table) (document_id, container_id, content) VALUES (?, ?, ?)") {
                    sqlite3_bind_text($0, 1, document, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text($0, 2, container, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text($0, 3, text, -1, SQLITE_TRANSIENT)
                }
                guard stored else { return false }
            }
            let words = countWords(in: text)
            let metaStored = run(
                "INSERT INTO document_meta (document_id, container_id, character_count, word_count, created_at, text_form) VALUES (?, ?, ?, ?, ?, 1)"
            ) {
                sqlite3_bind_text($0, 1, document, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text($0, 2, container, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int64($0, 3, Int64(text.count))
                sqlite3_bind_int64($0, 4, Int64(words))
                sqlite3_bind_double($0, 5, Date().timeIntervalSince1970)
            }
            guard metaStored else { return false }
            for page in pages {
                let content = page.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { continue }
                let stored = run(
                    "INSERT INTO document_pages (page_id, document_id, container_id, page_number, content) VALUES (?, ?, ?, ?, ?)"
                ) {
                    sqlite3_bind_text($0, 1, "\(document)_p\(page.pageNumber)", -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text($0, 2, document, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text($0, 3, container, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_int64($0, 4, Int64(page.pageNumber))
                    sqlite3_bind_text($0, 5, KeywordText.indexed(content), -1, SQLITE_TRANSIENT)
                }
                guard stored else { return false }
            }
            return deleteChunkRows(for: documentId, using: db)
                && insertChunkRows(chunks, documentId: documentId, containerId: containerId, using: db)
        }

        beginTransaction()
        guard write(), execute(sql: "COMMIT") else {
            Log.error(
                "[SQLiteFTS5] Could not write document \(documentId) again, so it stays as it was: \(String(cString: sqlite3_errmsg(db)))",
                category: .vectorDB)
            rollbackTransaction()
            return false
        }
        checkpoint()
        return true
    }

    /// How long the text stored for a document is, in bytes, which a large PDF's saved position keeps.
    func storedTextBytes(for documentId: UUID) -> Int? {
        ensureInitialized()
        guard let db = database else { return nil }
        var statement: OpaquePointer?
        let sql = "SELECT length(CAST(content AS BLOB)) FROM document_content WHERE document_id = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int64(statement, 0)) : nil
    }

    /// Takes out what a batch of a large PDF left behind when it was cut short: the text after the first `textBytes`
    /// bytes, and the passages numbered from `firstChunk` on. Its pages are stored again under their own numbers.
    /// - Returns: false when it could not, and then nothing was taken out.
    func cutBack(_ documentId: UUID, toTextBytes textBytes: Int?, firstChunk: Int) async -> Bool {
        ensureInitialized()
        guard let db = database else { return false }
        var kept: String?
        if let textBytes, let stored = storedTextBytes(for: documentId), stored > textBytes {
            guard let text = await retrieve(for: documentId),
                let cut = String(bytes: text.utf8.prefix(textBytes), encoding: .utf8)
            else { return false }
            kept = cut
        }

        func putKeptText() -> Bool {
            guard let kept else { return true }
            for (table, kept) in [("documents", KeywordText.indexed(kept)), ("document_content", kept)] {
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, "UPDATE \(table) SET content = ? WHERE document_id = ?", -1, &statement, nil) == SQLITE_OK
                else { return false }
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_text(statement, 1, kept, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(statement, 2, documentId.uuidString, -1, SQLITE_TRANSIENT)
                guard sqlite3_step(statement) == SQLITE_DONE else { return false }
            }
            return true
        }

        beginTransaction()
        guard putKeptText(), deleteChunkRows(for: documentId, from: firstChunk, using: db),
            execute(sql: "COMMIT")
        else {
            rollbackTransaction()
            return false
        }
        checkpoint()
        return true
    }

    /// Store per-page text in FTS5 index for page-level search and context isolation
    /// - Parameters:
    ///   - pages: Array of (pageNumber, content) tuples — one per PDF page
    ///   - documentId: Document UUID
    ///   - containerId: Container UUID for isolation
    func storePages(pages: [(pageNumber: Int, content: String)], for documentId: UUID, containerId: UUID, append: Bool = false) async {
        ensureInitialized()
        guard let db = database else {
            Log.error("[SQLiteFTS5] Database not initialized for page storage", category: .vectorDB)
            return
        }

        guard !pages.isEmpty else { return }

        if !append {
            // Delete existing pages for this document
            let deleteSQL = "DELETE FROM document_pages WHERE document_id = ?"
            var delStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, deleteSQL, -1, &delStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(delStmt, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
                sqlite3_step(delStmt)
                sqlite3_finalize(delStmt)
            }
        }

        // Insert each page as a separate row in a transaction
        beginTransaction()

        let insertSQL = "INSERT INTO document_pages (page_id, document_id, container_id, page_number, content) VALUES (?, ?, ?, ?, ?)"
        var statement: OpaquePointer?

        guard sqlite3_prepare_v2(db, insertSQL, -1, &statement, nil) == SQLITE_OK else {
            Log.error("[SQLiteFTS5] Failed to prepare page insert statement", category: .vectorDB)
            rollbackTransaction()
            return
        }

        let docIdStr = documentId.uuidString
        let containerIdStr = containerId.uuidString
        var storedCount = 0

        for (pageNumber, content) in pages {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)

            let pageId = "\(docIdStr)_p\(pageNumber)"
            sqlite3_bind_text(statement, 1, pageId, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(statement, 2, docIdStr, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(statement, 3, containerIdStr, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(statement, 4, Int64(pageNumber))
            sqlite3_bind_text(statement, 5, KeywordText.indexed(trimmed), -1, SQLITE_TRANSIENT)

            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                Log.warning("[SQLiteFTS5] Failed to insert page \(pageNumber): \(error)", category: .vectorDB)
            } else {
                storedCount += 1
            }
        }

        sqlite3_finalize(statement)
        commitTransaction()
        checkpoint()

        Log.info("[SQLiteFTS5] Stored \(storedCount) pages for document \(documentId)", category: .vectorDB)
    }

    /// Search pages within a container, returning page-level results with page numbers
    struct PageSearchResult: Sendable {
        let documentId: UUID
        let pageNumber: Int
        let content: String
        let bm25Score: Double
        let snippet: String
    }

    func searchPages(query: String, containerId: UUID, limit: Int = 10) async -> [PageSearchResult] {
        ensureInitialized()
        guard let db = database else { return [] }

        let searchSQL = """
            SELECT page_id, document_id, page_number, content,
                   bm25(document_pages) as score,
                   snippet(document_pages, 4, '<b>', '</b>', '...', \(Self.snippetLength(32, for: query))) as snip
            FROM document_pages
            WHERE document_pages MATCH ? AND container_id = ?
            ORDER BY bm25(document_pages), page_id
            LIMIT ?
        """
        var statement: OpaquePointer?

        guard sqlite3_prepare_v2(db, searchSQL, -1, &statement, nil) == SQLITE_OK else {
            Log.error("[SQLiteFTS5] Failed to prepare page search", category: .vectorDB)
            return []
        }

        defer { sqlite3_finalize(statement) }

        // Escaped as the passage search does: a question mark, a hyphen or an apostrophe is a syntax error in a MATCH, and
        // a question typed with one found no page through 5.9 (found 2026-12-24).
        sqlite3_bind_text(statement, 1, escapeFTS5Query(query), -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(statement, 2, containerId.uuidString, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int64(statement, 3, Int64(limit))

        var results: [PageSearchResult] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            guard let docIdStr = sqlite3_column_text(statement, 1),
                  let documentId = UUID(uuidString: String(cString: docIdStr)) else { continue }
            let pageNumber = Int(sqlite3_column_int64(statement, 2))
            let content = sqlite3_column_text(statement, 3).map { KeywordText.original(String(cString: $0)) } ?? ""
            let score = sqlite3_column_double(statement, 4)
            let snippet = sqlite3_column_text(statement, 5).map { KeywordText.piece(String(cString: $0)) } ?? ""

            results.append(PageSearchResult(
                documentId: documentId,
                pageNumber: pageNumber,
                content: content,
                bm25Score: score,
                snippet: snippet
            ))
        }
        if step != SQLITE_DONE {
            Log.error("[SQLiteFTS5] Page search stopped: \(String(cString: sqlite3_errmsg(db)))", category: .vectorDB)
        }

        return results
    }

    /// Retrieve text for a specific page
    func retrievePage(documentId: UUID, pageNumber: Int) async -> String? {
        ensureInitialized()
        guard let db = database else { return nil }

        let sql = "SELECT content FROM document_pages WHERE document_id = ? AND page_number = ?"
        var statement: OpaquePointer?

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_text(statement, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int64(statement, 2, Int64(pageNumber))

        if sqlite3_step(statement) == SQLITE_ROW,
           let text = sqlite3_column_text(statement, 0) {
            return KeywordText.original(String(cString: text))
        }
        return nil
    }

    /// Retrieve all pages for a document, ordered by page number
    func retrieveAllPages(for documentId: UUID) async -> [(pageNumber: Int, content: String)] {
        ensureInitialized()
        guard let db = database else { return [] }

        let sql = "SELECT page_number, content FROM document_pages WHERE document_id = ? ORDER BY CAST(page_number AS INTEGER)"
        var statement: OpaquePointer?

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_text(statement, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)

        var pages: [(pageNumber: Int, content: String)] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let pageNumber = Int(sqlite3_column_int64(statement, 0))
            if let text = sqlite3_column_text(statement, 1) {
                pages.append((pageNumber: pageNumber, content: KeywordText.original(String(cString: text))))
            }
        }
        return pages
    }

    /// Retrieve full document text
    func retrieve(for documentId: UUID) async -> String? {
        ensureInitialized()
        guard let db = database else { return nil }

        // `document_content` has an index on the document; the search table is read from end to end for one.
        for table in ["document_content", "documents"] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT content FROM \(table) WHERE document_id = ?", -1, &statement, nil) == SQLITE_OK
            else { continue }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_text(statement, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)

            if sqlite3_step(statement) == SQLITE_ROW, let contentPtr = sqlite3_column_text(statement, 0) {
                let stored = String(cString: contentPtr)
                return table == "documents" ? KeywordText.original(stored) : stored
            }
        }

        return nil
    }

    // MARK: - Text stored before 5.9.1

    /// Whether 5.9 or an earlier version wrote a document here, which one look at the documents' own table says.
    func hasTextToSplit() -> Bool {
        ensureInitialized()
        guard let db = database else { return false }
        var statement: OpaquePointer?
        let sql = "SELECT 1 FROM document_meta WHERE text_form = 0 LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW
    }

    /// Puts the text 5.9 and earlier stored in the form the index holds now (`KeywordText`), from what is stored here and
    /// never from the files. Only rows with Chinese, Japanese, Thai or another language without spaces are written.
    ///
    /// A few rows at a time, each time in one transaction, with searches let in between. A row is found the old way
    /// until it is written and the new way after, so a library can be searched all through. Each row says for itself
    /// which form it has, so when the app ends halfway the next pass reads past the ones that are done.
    /// - Returns: how many rows it wrote, or nil when it stopped before the end.
    @discardableResult
    func splitStoredText() async -> Int? {
        guard hasTextToSplit() else { return 0 }
        let start = Date()
        var written = 0
        // The passages come first: they are what a question is answered from.
        for (table, columns) in [
            ("chunks", ["section_title", "section_path", "content"]), ("document_pages", ["content"]), ("documents", ["content"]),
        ] {
            var last: Int64? = 0
            while let after = last {
                guard !Task.isCancelled, let batch = splitRows(of: table, columns: columns, after: after) else { return nil }
                last = batch.last
                written += batch.written
                await Task.yield()
            }
        }
        guard execute(sql: "UPDATE document_meta SET text_form = 1 WHERE text_form = 0") else { return nil }
        // A search saved meanwhile was made with part of the words.
        if written > 0 { deleteAllCachedQueries() }
        Log.info(
            "[SQLiteFTS5] Text without spaces: \(written) row(s) written again in \(String(format: "%.1f", Date().timeIntervalSince(start))) s",
            category: .vectorDB)
        return written
    }

    /// One step of `splitStoredText`: the rows after `last`, up to 200 of them or about a megabyte of text.
    /// - Returns: nil when they could not be written, and `last` nil when there are no more.
    private func splitRows(of table: String, columns: [String], after last: Int64) -> (last: Int64?, written: Int)? {
        guard let db = database else { return nil }
        var through: Int64?
        var changed: [(row: Int64, texts: [String])] = []
        var read = 0
        var count = 0
        var statement: OpaquePointer?
        let sql = "SELECT rowid, \(columns.joined(separator: ", ")) FROM \(table) WHERE rowid > ? ORDER BY rowid LIMIT 200"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(statement, 1, last)
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            let stored = columns.indices.map { column in
                sqlite3_column_text(statement, Int32(column + 1)).map { String(cString: $0) } ?? ""
            }
            let row = sqlite3_column_int64(statement, 0)
            let texts = stored.map { KeywordText.isMarked($0) ? $0 : KeywordText.indexed($0) }
            if texts != stored { changed.append((row, texts)) }
            through = row
            count += 1
            read += stored.reduce(0) { $0 + $1.utf8.count }
            guard read < 1_000_000 else { break }
            step = sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
        guard step == SQLITE_ROW || step == SQLITE_DONE else { return nil }
        guard !changed.isEmpty else { return (through, 0) }

        func write() -> Bool {
            var update: OpaquePointer?
            let sql = "UPDATE \(table) SET \(columns.map { "\($0) = ?" }.joined(separator: ", ")) WHERE rowid = ?"
            guard sqlite3_prepare_v2(db, sql, -1, &update, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(update) }
            for (row, texts) in changed {
                sqlite3_reset(update)
                for (index, text) in texts.enumerated() {
                    sqlite3_bind_text(update, Int32(index + 1), text, -1, SQLITE_TRANSIENT)
                }
                sqlite3_bind_int64(update, Int32(texts.count + 1), row)
                guard sqlite3_step(update) == SQLITE_DONE else { return false }
            }
            return true
        }
        beginTransaction()
        guard write(), execute(sql: "COMMIT") else {
            Log.error(
                "[SQLiteFTS5] Could not write \(changed.count) row(s) of \(table) again, so they stay as they were: \(String(cString: sqlite3_errmsg(db)))",
                category: .vectorDB)
            rollbackTransaction()
            return nil
        }
        checkpoint()
        return (through, changed.count)
    }

    /// Delete document from FTS5 index
    func delete(for documentId: UUID) async {
        ensureInitialized()
        guard let db = database else { return }

        // Delete from FTS5
        let deleteSQL = "DELETE FROM documents WHERE document_id = ?"
        var statement: OpaquePointer?

        if sqlite3_prepare_v2(db, deleteSQL, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }

        // Delete from metadata
        let deleteMetaSQL = "DELETE FROM document_meta WHERE document_id = ?"
        var metaStmt: OpaquePointer?

        if sqlite3_prepare_v2(db, deleteMetaSQL, -1, &metaStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(metaStmt, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(metaStmt)
            sqlite3_finalize(metaStmt)
        }

        // Delete from page-level table
        let deletePageSQL = "DELETE FROM document_pages WHERE document_id = ?"
        var pageStmt: OpaquePointer?

        if sqlite3_prepare_v2(db, deletePageSQL, -1, &pageStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(pageStmt, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(pageStmt)
            sqlite3_finalize(pageStmt)
        }

        // Delete from content lookup table
        let deleteContentSQL = "DELETE FROM document_content WHERE document_id = ?"
        var contentStmt: OpaquePointer?

        if sqlite3_prepare_v2(db, deleteContentSQL, -1, &contentStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(contentStmt, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(contentStmt)
            sqlite3_finalize(contentStmt)
        }

        checkpoint()
        Log.debug("[SQLiteFTS5] Deleted document \(documentId)", category: .vectorDB)
    }

    /// Delete all documents for a container
    func deleteContainer(containerId: UUID) async {
        ensureInitialized()
        guard let db = database else { return }

        // Get all document IDs for this container first
        let selectSQL = "SELECT document_id FROM documents WHERE container_id = ?"
        var selectStmt: OpaquePointer?
        var documentIds: [String] = []

        if sqlite3_prepare_v2(db, selectSQL, -1, &selectStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(selectStmt, 1, containerId.uuidString, -1, SQLITE_TRANSIENT)
            while sqlite3_step(selectStmt) == SQLITE_ROW {
                if let idPtr = sqlite3_column_text(selectStmt, 0) {
                    documentIds.append(String(cString: idPtr))
                }
            }
            sqlite3_finalize(selectStmt)
        }

        // Delete from FTS5
        let deleteSQL = "DELETE FROM documents WHERE container_id = ?"
        var statement: OpaquePointer?

        if sqlite3_prepare_v2(db, deleteSQL, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, containerId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }

        // Delete from metadata
        let deleteMetaSQL = "DELETE FROM document_meta WHERE container_id = ?"
        var metaStmt: OpaquePointer?

        if sqlite3_prepare_v2(db, deleteMetaSQL, -1, &metaStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(metaStmt, 1, containerId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(metaStmt)
            sqlite3_finalize(metaStmt)
        }

        // Delete from page-level table
        let deletePageSQL = "DELETE FROM document_pages WHERE container_id = ?"
        var pageDelStmt: OpaquePointer?

        if sqlite3_prepare_v2(db, deletePageSQL, -1, &pageDelStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(pageDelStmt, 1, containerId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(pageDelStmt)
            sqlite3_finalize(pageDelStmt)
        }

        // Delete from content lookup table
        let deleteContentSQL = "DELETE FROM document_content WHERE container_id = ?"
        var contentDelStmt: OpaquePointer?

        if sqlite3_prepare_v2(db, deleteContentSQL, -1, &contentDelStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(contentDelStmt, 1, containerId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_step(contentDelStmt)
            sqlite3_finalize(contentDelStmt)
        }

        checkpoint()
        Log.info("[SQLiteFTS5] Deleted \(documentIds.count) documents for container \(containerId)", category: .vectorDB)
    }

}
