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

    /// Store document text in FTS5 index, in one transaction. Through 5.9 the old text was deleted first and the new
    /// text written after, so a full disk or the app ending between the two lost the document's words (2026-12-24).
    /// - Parameters:
    ///   - text: Complete document text
    ///   - documentId: Document UUID
    ///   - containerId: Container UUID for isolation
    ///   - append: Whether `text` goes after what is stored for the document already.
    /// - Returns: false when it could not be written, and then the index holds what it held before. The next `storeChunks`
    ///   for the document returns false too, which has its rows written again later.
    @discardableResult
    func store(text: String, for documentId: UUID, containerId: UUID, append: Bool = false) async -> Bool {
        ensureInitialized()
        guard database != nil else {
            Log.error("[SQLiteFTS5] Database not initialized", category: .vectorDB)
            return false
        }

        var finalC = text
        var isAddedTo = false
        if append {
            guard let existingText = textToAddTo(documentId) else {
                Log.error("[SQLiteFTS5] The text of \(documentId) could not be read, so nothing was added to it", category: .vectorDB)
                textsNotStored.insert(documentId)
                return false
            }
            if !existingText.isEmpty {
                finalC = existingText + "\n\n" + text
                isAddedTo = true
            }
        }
        // A document 5.9 began stays one to look at, because its older passages can still be in 5.9's form. One that a
        // part is missing from stays so, whatever is added after it.
        let earlierForm = textMeta(of: documentId.uuidString)?.form ?? (isAddedTo ? 0 : 1)
        let missesAPart = append && (earlierForm == Self.partOfTheText || textsNotStored.contains(documentId))
        let form = missesAPart ? Self.partOfTheText : earlierForm == 0 ? 0 : 1
        let stored = inOneTransaction(
            { putText(finalC, of: documentId, containerId: containerId, form: form) }, of: "the text of \(documentId)")
        if !stored { textsNotStored.insert(documentId) } else if !append { textsNotStored.remove(documentId) }
        if stored { Log.debug("[SQLiteFTS5] Stored document \(documentId) (\(finalC.count) chars)", category: .vectorDB) }
        return stored
    }

    /// The text stored for a document, empty when there is none, and nil when that can't be read just now.
    private func textToAddTo(_ documentId: UUID) -> String? {
        guard let db = database else { return nil }
        // As in `retrieve`, which takes a failed read for no text.
        for table in ["document_content", "documents"] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT content FROM \(table) WHERE document_id = ?", -1, &statement, nil) == SQLITE_OK
            else { return nil }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let stored = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
                return table == "documents" ? KeywordText.original(stored) : stored
            case SQLITE_DONE: continue
            default: return nil
            }
        }
        return ""
    }

    /// The `text_form` of a document whose text misses a part that could not be written.
    static let partOfTheText = 3

    /// Whether a part of a document's text could not be written, so its passages say more than its text does.
    func missesPartOfTheText(of documentId: UUID) -> Bool {
        ensureInitialized()
        return textsNotStored.contains(documentId) || textMeta(of: documentId.uuidString)?.form == Self.partOfTheText
    }

    /// Notes that a part of a document's text could not be written, also when it was the first part and the document has
    /// no row yet: forgotten with the app closed, the parts after it were taken for the whole text. The caller holds the
    /// transaction.
    func notePartOfTheText(of documentId: UUID, containerId: UUID) -> Bool {
        run(
            """
            INSERT INTO document_meta (document_id, container_id, character_count, word_count, created_at, text_form)
            VALUES (?, ?, 0, 0, ?, \(Self.partOfTheText))
            ON CONFLICT(document_id) DO UPDATE SET text_form = excluded.text_form
            """
        ) {
            sqlite3_bind_text($0, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text($0, 2, containerId.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double($0, 3, Date().timeIntervalSince1970)
        }
    }

    /// Runs one statement, which gives no rows.
    private func run(_ sql: String, _ bind: (OpaquePointer?) -> Void) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        return sqlite3_step(statement) == SQLITE_DONE
    }

    /// Puts a document's text in place of its earlier text and pages. The caller holds the transaction.
    private func putText(_ text: String, of documentId: UUID, containerId: UUID, form: Int) -> Bool {
        let document = documentId.uuidString
        let container = containerId.uuidString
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
        return run(insertMeta(form: form)) {
            sqlite3_bind_text($0, 1, document, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text($0, 2, container, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64($0, 3, Int64(text.count))
            sqlite3_bind_int64($0, 4, Int64(words))
            sqlite3_bind_double($0, 5, Date().timeIntervalSince1970)
        }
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

        func write() -> Bool {
            guard putText(text, of: documentId, containerId: containerId, form: 1) else { return false }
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
        guard inOneTransaction(write, of: "document \(documentId)") else { return false }
        textsNotStored.remove(documentId)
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

        // In the same transaction as the pages that replace them (5.9.1).
        beginTransaction()

        // Where the text of a batch could not be written, the pages stored before it are still here, and `pages` has them.
        if !append || textsNotStored.contains(documentId) {
            // Delete existing pages for this document
            let deleteSQL = "DELETE FROM document_pages WHERE document_id = ?"
            var delStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, deleteSQL, -1, &delStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(delStmt, 1, documentId.uuidString, -1, SQLITE_TRANSIENT)
                sqlite3_step(delStmt)
                sqlite3_finalize(delStmt)
            }
        }

        // Insert each page as a separate row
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
            let snippet = sqlite3_column_text(statement, 5).map {
                KeywordText.snippet(String(cString: $0), of: content, for: query, open: "<b>", close: "</b>")
            } ?? ""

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

    /// What `document_meta` says about a document: how many characters its text has, and its `text_form`.
    private func textMeta(of document: String) -> (characters: Int, form: Int)? {
        guard let db = database else { return nil }
        var statement: OpaquePointer?
        let sql = "SELECT character_count, text_form FROM document_meta WHERE document_id = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, document, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return (Int(sqlite3_column_int64(statement, 0)), Int(sqlite3_column_int64(statement, 1)))
    }

    /// Writes a document's row of `document_meta`. Without the `text_form` column (`addTextForm` could not add it yet) the
    /// row goes in as 5.9 wrote it, and gets the column's 0 later.
    private func insertMeta(form: Int) -> String {
        let columns = "document_id, container_id, character_count, word_count, created_at"
        return hasTextForm
            ? "INSERT OR REPLACE INTO document_meta (\(columns), text_form) VALUES (?, ?, ?, ?, ?, \(form))"
            : "INSERT OR REPLACE INTO document_meta (\(columns)) VALUES (?, ?, ?, ?, ?)"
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
        // The passages of every document come first: they are what a question is answered from.
        for (table, columns) in [("chunks", ["section_title", "section_path", "content"]), ("document_pages", ["content"])] {
            var last: Int64? = 0
            while let after = last {
                guard !Task.isCancelled, let batch = splitRows(of: table, columns: columns, after: after) else { return nil }
                last = batch.last
                written += batch.written
                await Task.yield()
            }
        }
        // A search saved meanwhile was made with part of the words, in this pass or in one that was cut short.
        deleteAllCachedQueries()
        // Then the whole texts, which words are counted in and whole documents ranked by.
        var last: Int64? = 0
        while let after = last {
            guard !Task.isCancelled, let step = splitText(after: after) else { return nil }
            last = step.last
            written += step.written
            await Task.yield()
        }
        guard execute(sql: "UPDATE document_meta SET text_form = 1 WHERE text_form = 0") else { return nil }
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
        return inOneTransaction(write, of: "\(changed.count) row(s) of \(table)") ? (through, changed.count) : nil
    }

    /// From how many characters on a text counts as very long: about three megabytes of Japanese.
    private static let longText = 1_000_000

    /// The other step of `splitStoredText`: the whole text of one document, the next one after `last`.
    ///
    /// The text, its marked copy and SQLite's own copies are in memory together: 236 MB at most for 20 MB of Japanese,
    /// measured on a Mac on 2026-12-24 in a program of its own. That could end the app on a small device, and then it
    /// would at every launch. So the document is noted first, with 2, and one found with 2 is left as it is: its passages
    /// and pages were written before it, and only a count over whole documents misses its words, until it is imported or
    /// rebuilt.
    /// - Returns: nil when it could not be written, and `last` nil when there are no more.
    private func splitText(after last: Int64) -> (last: Int64?, written: Int)? {
        guard let db = database else { return nil }
        var statement: OpaquePointer?
        let next = "SELECT rowid, document_id FROM documents WHERE rowid > ? ORDER BY rowid LIMIT 1"
        guard sqlite3_prepare_v2(db, next, -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(statement, 1, last)
        let found = sqlite3_step(statement)
        let row = sqlite3_column_int64(statement, 0)
        let document = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
        sqlite3_finalize(statement)
        guard found == SQLITE_ROW else { return found == SQLITE_DONE ? (nil, 0) : nil }

        let meta = textMeta(of: document)
        guard meta == nil || meta?.form == 0 else {
            if meta?.form == 2 {
                Log.warning("[SQLiteFTS5] The app ended while it wrote the text of \(document) again, so that stays as it is", category: .vectorDB)
            }
            return (row, 0)
        }
        let isLong = (meta?.characters ?? 0) >= Self.longText
        if isLong, !setTextForm(2, of: document) { return nil }

        guard let marked = markedText(ofRow: row) else {
            if isLong { _ = setTextForm(0, of: document) }
            return nil
        }
        func write() -> Bool {
            guard setTextForm(1, of: document) else { return false }
            guard !marked.isEmpty else { return true }
            var update: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE documents SET content = ? WHERE rowid = ?", -1, &update, nil) == SQLITE_OK
            else { return false }
            defer { sqlite3_finalize(update) }
            sqlite3_bind_int64(update, 2, row)
            // The text outlives the statement here, so SQLite needs no copy of it (nil is SQLITE_STATIC).
            return marked.withCString { text in
                sqlite3_bind_text(update, 1, text, -1, nil)
                return sqlite3_step(update) == SQLITE_DONE
            }
        }
        guard inOneTransaction(write, of: "the text of \(document)") else {
            if isLong { _ = setTextForm(0, of: document) }
            return nil
        }
        return (row, marked.isEmpty ? 0 : 1)
    }

    func setTextForm(_ form: Int, of document: String) -> Bool {
        guard let db = database else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE document_meta SET text_form = ? WHERE document_id = ?", -1, &statement, nil) == SQLITE_OK
        else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(form))
        sqlite3_bind_text(statement, 2, document, -1, SQLITE_TRANSIENT)
        return sqlite3_step(statement) == SQLITE_DONE
    }

    /// The whole text in a row of `documents` with its marks, empty when it needs none or has them, nil when it can't be read.
    private func markedText(ofRow row: Int64) -> String? {
        guard let db = database else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT content FROM documents WHERE rowid = ?", -1, &statement, nil) == SQLITE_OK
        else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, row)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let stored = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
        guard !KeywordText.isMarked(stored) else { return "" }
        let marked = KeywordText.indexed(stored)
        return marked.utf8.count == stored.utf8.count ? "" : marked
    }

    /// Runs `write` in a transaction, and puts everything back when a part of it fails.
    private func inOneTransaction(_ write: () -> Bool, of what: String) -> Bool {
        beginTransaction()
        guard write(), execute(sql: "COMMIT") else {
            let reason = database.map { String(cString: sqlite3_errmsg($0)) } ?? ""
            Log.error("[SQLiteFTS5] Could not write \(what), so the index keeps what it had: \(reason)", category: .vectorDB)
            rollbackTransaction()
            return false
        }
        checkpoint()
        return true
    }

    /// Delete document from FTS5 index
    func delete(for documentId: UUID) async {
        ensureInitialized()
        guard let db = database else { return }
        textsNotStored.remove(documentId)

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
