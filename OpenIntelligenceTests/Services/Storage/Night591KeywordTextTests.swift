//
//  Night591KeywordTextTests.swift
//  OpenIntelligenceTests
//
//  The keyword index cuts text into words at spaces, so through 5.9 a clause of Chinese, Japanese or Thai was one word
//  and a question about it found nothing. A formula written CO₂ was a different word from CO2. Every sentence here was
//  written for these tests. Rows are stored under ids of their own and removed after.
//

import SQLite3
import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591KeywordTextTests: XCTestCase {
    private let index = SQLiteFullTextService.shared
    private let library = UUID()
    private var documents: [UUID] = []

    override func tearDown() async throws {
        for document in documents {
            await index.delete(for: document)
            await index.deleteChunks(for: document)
        }
    }

    private func store(_ passages: [String], title: String? = nil) async -> UUID {
        let document = UUID()
        documents.append(document)
        await index.store(text: passages.joined(separator: "\n\n"), for: document, containerId: library)
        await index.storePages(
            pages: passages.enumerated().map { (pageNumber: $0.offset + 1, content: $0.element) }, for: document,
            containerId: library)
        await index.storeChunks(
            documentId: document, containerId: library,
            chunks: passages.enumerated().map { number, text in
                (
                    chunkIndex: number, pageNumber: Int?.some(number + 1), sectionTitle: title, sectionPath: title,
                    structureType: String?.none, chunkType: String?.none, tableTitle: String?.none, content: text,
                    structuredMetadata: SQLiteFullTextService.StructuredChunkMetadata?.none
                )
            })
        return document
    }

    private func passagesFound(_ question: String) async -> [Int] {
        await index.searchChunks(query: question, containerId: library, limit: 20).map(\.chunkIndex)
    }

    // MARK: - Languages without spaces

    private let japanese = [
        "この掃除機の保証期間は、お買い上げの日から二年間です。",
        "型番AB-1234の交換用フィルターは、販売店で注文できます。",
        "吸い込み口は水で洗わず、乾いた布で拭いてください。",
    ]
    private let chinese = [
        "本产品自购买之日起享有两年保修期。",
        "型号AB-1234的滤芯可以在商店订购。",
        "請勿用水清洗吸口，應以乾布擦拭。",
    ]
    private let thai = [
        "สินค้านี้รับประกันสองปีนับจากวันที่ซื้อ",
        "สั่งซื้อไส้กรองรุ่น AB-1234 ได้ที่ร้านค้า",
        "ห้ามล้างหัวดูดด้วยน้ำ ให้เช็ดด้วยผ้าแห้ง",
    ]

    func testAQuestionInJapaneseFindsItsPassage() async {
        _ = await store(japanese)
        let warranty = await passagesFound("保証期間は何年ですか？")
        let filter = await passagesFound("フィルターはどこで注文できますか")
        let partNumber = await passagesFound("AB-1234の交換")
        let oneWord = await passagesFound("保証")
        XCTAssertEqual(warranty.first, 0)
        XCTAssertEqual(filter.first, 1)
        XCTAssertEqual(partNumber.first, 1, "a part number with no space around it")
        XCTAssertEqual(oneWord, [0])
    }

    func testAQuestionInChineseFindsItsPassage() async {
        _ = await store(chinese)
        let warranty = await passagesFound("保修期是多久？")
        let filter = await passagesFound("在哪里可以订购滤芯")
        let cleaning = await passagesFound("吸口可以清洗嗎")
        XCTAssertEqual(warranty.first, 0)
        XCTAssertEqual(filter.first, 1)
        XCTAssertEqual(cleaning.first, 2, "traditional characters")
    }

    func testAQuestionInThaiFindsItsPassage() async {
        _ = await store(thai)
        let warranty = await passagesFound("รับประกันกี่ปี")
        let filter = await passagesFound("ไส้กรอง")
        XCTAssertEqual(warranty.first, 0)
        XCTAssertEqual(filter.first, 1)
    }

    /// What is searched is marked. What is read, shown or measured is the text as it was stored.
    func testEveryReadGivesTheStoredText() async throws {
        let texts = japanese + ["A line of the text's own marks: a\u{2063}b 保\u{2063}証 が\u{3099}"]
        let whole = texts.joined(separator: "\n\n")
        let document = await store(texts, title: "保証と修理")

        let passages = await index.retrieveChunks(for: document)
        XCTAssertEqual(passages.map { Array($0.content.utf8) }, texts.map { Array($0.utf8) })
        XCTAssertEqual(passages.map(\.sectionTitle), texts.map { _ in "保証と修理" })
        XCTAssertEqual(passages.map(\.sectionPath), texts.map { _ in "保証と修理" })
        let pages = await index.retrieveAllPages(for: document)
        XCTAssertEqual(pages.map { Array($0.content.utf8) }, texts.map { Array($0.utf8) })
        let page = await index.retrievePage(documentId: document, pageNumber: 2)
        XCTAssertEqual(page, texts[1])
        let retrieved = await index.retrieve(for: document)
        XCTAssertEqual(retrieved.map { Array($0.utf8) }, Array(whole.utf8))
        XCTAssertEqual(SQLiteFullTextService.readContentDirectly(documentId: document), whole)

        let hits = await index.search(query: "保証期間", containerId: library)
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.content, whole)
        let pageHits = await index.searchPages(query: "保証期間", containerId: library)
        XCTAssertEqual(pageHits.first?.content, texts[0])
        for snippet in [hit.snippet, pageHits.first?.snippet] {
            let shown = try XCTUnwrap(snippet)
            XCTAssertFalse(shown.unicodeScalars.contains(KeywordText.mark), shown)
            XCTAssertTrue(shown.contains("<b>保証</b>"), shown)
        }
    }

    // MARK: - Languages with spaces

    /// The words the index makes of each text, in order, asked of the index's own word cutter.
    private func words(in texts: [String]) throws -> [String] {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        let made = sqlite3_exec(
            database,
            """
            CREATE VIRTUAL TABLE t USING fts5(content, tokenize = 'porter unicode61');
            CREATE VIRTUAL TABLE v USING fts5vocab(t, 'instance');
            """, nil, nil, nil)
        XCTAssertEqual(made, SQLITE_OK)
        for text in texts {
            var insert: OpaquePointer?
            sqlite3_prepare_v2(database, "INSERT INTO t (content) VALUES (?)", -1, &insert, nil)
            sqlite3_bind_text(insert, 1, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            XCTAssertEqual(sqlite3_step(insert), SQLITE_DONE)
            sqlite3_finalize(insert)
        }
        var read: OpaquePointer?
        sqlite3_prepare_v2(database, "SELECT term FROM v ORDER BY doc, offset", -1, &read, nil)
        defer { sqlite3_finalize(read) }
        var found: [String] = []
        while sqlite3_step(read) == SQLITE_ROW { found.append(String(cString: sqlite3_column_text(read, 0))) }
        return found
    }

    func testLanguagesWithSpacesAreIndexedAsTheyWere() throws {
        let texts = [
            "The warranty lasts two years — “filters” aren’t covered… see §4, part AB-1234.",
            "Die Garantie für das Gerät läuft zwei Jahre; Rücksendungen auf eigene Kosten.",
            "La garantie dure deux ans à compter de l’achat, sauf pièces d’usure.",
            "La garantía cubre dos años. ¿Y los filtros? No.",
            "Гарантия на устройство действует два года.",
            "Η εγγύηση ισχύει για δύο χρόνια.",
            "الضمان لمدة سنتين من تاريخ الشراء.",
            "האחריות תקפה לשנתיים מיום הקנייה.",
            "वारंटी खरीद की तारीख से दो साल तक है।",
            "제품 보증은 구입일로부터 2년입니다.",
            "Bảo hành hai năm kể từ ngày mua.",
            "Garanti iki yıldır, İstanbul’da onarılır.",
            "Emissions of CO₂ fell 10³ kg; 5 m² of filter, 20 °C ± 0.5 😀",
        ]
        for text in texts { XCTAssertEqual(Array(KeywordText.indexed(text).utf8), Array(text.utf8), text) }
        XCTAssertEqual(try words(in: texts.map(KeywordText.indexed)), try words(in: texts))
        XCTAssertTrue(try words(in: texts).contains("warranti"), "the index's own cutter, with its English endings")
    }

    /// A question in such a language is asked as it was, word for word.
    func testQuestionsWithSpacesAreAskedAsTheyWere() async {
        for (question, all, any) in [
            ("What is the warranty on filter AB-1234?", "\"warranty\" \"filter\" \"ab-1234\"", "\"warranty\" OR \"filter\" OR \"ab-1234\""),
            ("Wie lange läuft die Garantie?", "\"wie\" \"lange\" \"läuft\" \"die\" \"garantie\"", "\"wie\" OR \"lange\" OR \"läuft\" OR \"die\" OR \"garantie\""),
            ("보증 기간", "\"보증\" \"기간\"", "\"보증\" OR \"기간\""),
            ("sales in 2024 5\" pipe", "\"sales\" \"2024\" \"pipe\"", "\"sales\" OR \"2024\" OR \"pipe\""),
            ("the", "\"the\"", "\"the\""),
            ("pages 10-20 of AB-1234", "\"pages\" \"10-20\" \"ab-1234\"", "\"pages\" OR \"10-20\" OR \"ab-1234\""),
        ] {
            let narrow = await index.escapeFTS5Query(question)
            let broad = await index.escapeFTS5QueryBroad(question)
            XCTAssertEqual(narrow, all)
            XCTAssertEqual(broad, any)
        }
    }

    // MARK: - Small digits

    func testAFormulaIsFoundHoweverItsDigitsAreWritten() async {
        _ = await store([
            "The plant emits CO₂ all year.", "The CO2 sensor sits by the door.", "Sulfate is written SO₄²⁻ here.",
            "The filter covers 12 m² of floor.", "Carbon dioxide is a gas.",
        ])
        for (question, expected) in [
            ("CO2", [0, 1]), ("CO₂", [0, 1]), ("so42", [2]), ("m2", [3]), ("12 m²", [3]), ("CO2 sensor", [1]),
        ] {
            let found = await passagesFound(question)
            XCTAssertEqual(Set(found), Set(expected), question)
        }
        let counted = await index.countPatternInCorpus(pattern: "co2", containerId: library)
        XCTAssertEqual(counted.values.reduce(0, +), 2)
    }

    // MARK: - Libraries stored by 5.9

    /// Puts rows back in the form 5.9 stored them in, which is the text itself.
    private func storeAs59(_ passages: [String], of document: UUID, from first: Int = 0) async {
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }
        let id = document.uuidString
        for (number, text) in passages.enumerated() where number >= first {
            await index.execute(
                sql: "UPDATE chunks SET content = \(quoted(text)) WHERE document_id = '\(id)' AND chunk_index = \(number)")
            await index.execute(
                sql: "UPDATE document_pages SET content = \(quoted(text)) WHERE document_id = '\(id)' AND page_number = \(number + 1)")
        }
        await index.execute(
            sql: "UPDATE documents SET content = \(quoted(passages.joined(separator: "\n\n"))) WHERE document_id = '\(id)'")
        await index.execute(sql: "UPDATE document_meta SET text_form = 0 WHERE document_id = '\(id)'")
    }

    func testALibraryStoredBy59IsSplitOnceFromItsStoredText() async {
        _ = await index.splitStoredText()
        let passages = japanese + ["The English page stays as it is."]
        let document = await store(passages)
        let nothingToDo = await index.hasTextToSplit()
        XCTAssertFalse(nothingToDo, "what this version stores needs no second pass")
        await storeAs59(passages, of: document)
        let before = await passagesFound("保証期間")
        XCTAssertTrue(before.isEmpty)
        let needed = await index.hasTextToSplit()
        XCTAssertTrue(needed)

        let written = await index.splitStoredText()
        XCTAssertEqual(written, 7, "three passages, three pages and the document, and not the English ones")
        let after = await passagesFound("保証期間")
        XCTAssertEqual(after, [0])
        let read = await index.retrieveChunks(for: document)
        XCTAssertEqual(read.map(\.content), passages)
        let again = await index.splitStoredText()
        XCTAssertEqual(again, 0)
    }

    /// The app ended partway: some rows are in the new form, and the document still counts as 5.9's.
    func testASplitCutShortStaysSearchableAndIsFinishedLater() async {
        _ = await index.splitStoredText()
        let document = await store(japanese)
        await storeAs59(japanese, of: document, from: 1)
        let meanwhile = await passagesFound("保証期間")
        XCTAssertEqual(meanwhile, [0], "a row already split is found")
        let texts = await index.retrieveChunks(for: document).map(\.content)
        XCTAssertEqual(texts, japanese)

        let stopped = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await index.splitStoredText()
        }.value
        XCTAssertNil(stopped)
        let stillNeeded = await index.hasTextToSplit()
        XCTAssertTrue(stillNeeded, "a pass that stopped is not taken for one that finished")

        let written = await index.splitStoredText()
        XCTAssertEqual(written, 5, "two passages, two pages and the document")
        let filter = await passagesFound("フィルター")
        XCTAssertEqual(filter, [1])
    }
}
