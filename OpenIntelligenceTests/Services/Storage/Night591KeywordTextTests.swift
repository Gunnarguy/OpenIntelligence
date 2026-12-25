//
//  Night591KeywordTextTests.swift
//  OpenIntelligenceTests
//
//  The keyword index cuts text into words at spaces, so through 5.9 a clause of Chinese, Japanese or Thai was one word
//  and a question about it found nothing. A formula written CO₂ was a different word from CO2. Every sentence here was
//  written for these tests. Each test has a database in a temporary folder, because on a Mac the app's own index is the
//  owner's library.
//

import SQLite3
import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591KeywordTextTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Night591KeywordText-\(UUID().uuidString)", isDirectory: true)
    private lazy var index = SQLiteFullTextService(folder: folder, columnPause: .zero)
    private let library = UUID()

    override func tearDown() async throws {
        await index.shutdown()
        try? FileManager.default.removeItem(at: folder)
    }

    private func store(_ passages: [String], title: String? = nil) async -> UUID {
        let document = UUID()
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
        let file = await index.databasePath
        XCTAssertTrue(file.path.hasPrefix(folder.path), "never the app's own index")
        XCTAssertEqual(SQLiteFullTextService.readContentDirectly(documentId: document, from: file), whole)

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

    /// 5.9 counted both of these. The question's digits were made plain and the text's were not.
    func testSmallDigitsCountTheSameInTheQuestionAndTheText() async {
        _ = await store([
            "It weighs 10³ kg when full.", "Room 103 is on the left.", "CO₂ levels in 2024 fell by 5 m³.",
            "Lime is Ca(OH)₂ and nothing else.",
        ])
        for (pattern, expected) in [
            ("10³", 1), ("103", 1), ("CO₂ levels in 2024", 1), ("co2 levels in 2024", 1), ("5m3", 0), ("5 m3", 1), ("Ca(OH)2", 1),
        ] {
            let counted = await index.countPatternInCorpus(pattern: pattern, containerId: library).values.reduce(0, +)
            XCTAssertEqual(counted, expected, pattern)
            let searched = await index.searchCorpus(pattern: pattern, containerId: library).map(\.count).reduce(0, +)
            XCTAssertEqual(searched, expected, pattern)
        }
        let power = await passagesFound("10³")
        XCTAssertEqual(power, [0])
        let room = await passagesFound("103")
        XCTAssertEqual(room, [1])
    }

    func testOnlyTheSmallDigitsOfAWordArePlain() {
        for (text, plain) in [
            ("CO₂", "CO2"), ("SO₄²⁻", "SO42⁻"), ("m³/h", "m3/h"), ("¹⁴C", "14C"), ("Ca(OH)₂", "Ca(OH)2"), ("10³", "10³"),
            ("10³ m³", "10³ m3"), ("x10³", "x10³"), ("5 ³", "5 ³"), ("“quoted”", "“quoted”"),
        ] { XCTAssertEqual(KeywordText.plainDigits(text), plain) }
        XCTAssertEqual(KeywordText.digitForms("10³"), ["10³"])
        XCTAssertTrue(KeywordText.digitForms("5m3").contains("5m³"))
    }

    private let withSmallDigits = [
        "The plant emits CO₂ all year.", "Peroxide is H₂O₂ in water.", "Sulfate is written SO₄²⁻ here.",
        "The filter covers 12 m² of floor.", "It weighs 10³ kg when full.", "Room 103 is on the left.",
        "Most patients² agreed.", "See Table 2 in report_2 and IMG_2034.", "The HCO₃⁻ and HbA₁c values.", "Carbon dioxide is a gas.",
    ]

    /// An import writes CO₂ as CO_2 before anything is stored, and the index cuts that in two words. Each way to type one
    /// finds it in each way it can be stored.
    func testAFormulaIsFoundInTheFormAnImportStoresItIn() async {
        let stored = withSmallDigits.map(OCRConfiguration.markingScriptsAndFractions)
        XCTAssertEqual(stored[0], "The plant emits CO_2 all year.")
        XCTAssertEqual(stored[2], "Sulfate is written SO_4^2- here.")
        for passages in [stored, withSmallDigits] {
            let document = await store(passages)
            for (typed, expected) in [
                (["CO2", "co2", "CO₂", "CO_2"], [0]), (["H2O2", "H₂O₂", "H_2O_2", "h2o2"], [1]),
                (["SO42-", "SO₄²⁻", "SO_4^2-", "SO4^2-", "so42"], [2]), (["m2", "m²", "m^2", "12 m2"], [3]),
                (["10³", "10^3"], [4]), (["103"], [5]), (["patients"], [6]), (["HCO3", "HCO₃⁻", "HCO_3^-"], [8]),
                (["HbA1c", "HbA₁c", "HbA_1c"], [8]), (["report_2", "Table 2", "IMG_2034"], [7]),
                (["Table2", "report2", "IMG2034", "CO"], []),
            ] {
                for question in typed {
                    let found = await passagesFound(question)
                    // Stored with small digits, CO₂ is one word, and so was "CO" never found in it. Stored by an import it is.
                    let also = question == "CO" && passages == stored ? [0] : question == "patients" && passages != stored ? [] : expected
                    XCTAssertEqual(found, also, "\(question) in \(passages[expected.first ?? 0])")
                }
            }
            let read = await index.retrieveChunks(for: document)
            XCTAssertEqual(read.map(\.content), passages)
            let whole = await index.retrieve(for: document)
            XCTAssertEqual(whole, passages.joined(separator: "\n\n"))
            let pages = await index.retrieveAllPages(for: document)
            XCTAssertEqual(pages.map(\.content), passages)
            await index.delete(for: document)
            await index.deleteChunks(for: document)
        }
    }

    /// The words added after a text are never shown, and a count or a snippet is of the text.
    func testWhatIsFoundInTheStoredFormIsShownWhereItStands() async throws {
        let passages = withSmallDigits.map(OCRConfiguration.markingScriptsAndFractions)
        _ = await store(passages)
        for (question, shown, count) in [("CO2", "<b>CO_2</b> all year.", 1), ("H₂O₂", "is <b>H_2O_2</b> in", 1), ("m^2", "12 <b>m^2</b> of", 1), ("10³", "weighs <b>10^3</b> kg", 1)] {
            let hits = await index.search(query: question, containerId: library)
            let snippet = try XCTUnwrap(hits.first?.snippet)
            XCTAssertTrue(snippet.contains(shown), snippet)
            XCTAssertEqual(hits.first?.content, passages.joined(separator: "\n\n"))
            let pageHits = await index.searchPages(query: question, containerId: library)
            XCTAssertTrue(try XCTUnwrap(pageHits.first?.snippet).contains(shown), pageHits.first?.snippet ?? "")
            let counted = await index.countPatternInCorpus(pattern: question, containerId: library)
            XCTAssertEqual(counted.values.reduce(0, +), count, question)
        }
        let plain = await index.search(query: "dioxide", containerId: library)
        let snippet = try XCTUnwrap(plain.first?.snippet)
        XCTAssertTrue(snippet.contains("<b>dioxide</b> is a gas."), snippet)
        XCTAssertFalse(snippet.unicodeScalars.contains("\u{2064}"), snippet)
        let counted = await index.countPatternInCorpus(pattern: "2", containerId: library)
        XCTAssertEqual(counted.values.reduce(0, +), 4, "12, IMG_2034, report_2 and Table 2, and no small digit")
    }

    /// 5.8 and 5.9 stored CO_2 too, and the one pass over their text adds what a question looks for.
    func testAFormulaIn59sTextIsFoundAfterTheOnePass() async {
        _ = await index.splitStoredText()
        let passages = ["The plant emits CO_2 all year.", "この工場はCO_2を排出します。", "The English page stays as it is."]
        let document = await store(passages)
        await storeAs59(passages, of: document)
        let before = await passagesFound("CO2")
        XCTAssertEqual(before, [])
        await index.splitStoredText()
        let after = await passagesFound("CO2")
        XCTAssertEqual(Set(after), [0, 1])
        let whole = await index.search(query: "CO₂", containerId: library)
        XCTAssertEqual(whole.map(\.documentId), [document])
        let page = await index.searchPages(query: "co2", containerId: library)
        XCTAssertEqual(Set(page.map(\.pageNumber)), [1, 2])
        let read = await index.retrieveChunks(for: document)
        XCTAssertEqual(read.map(\.content), passages)
        let japanese = await passagesFound("排出")
        XCTAssertEqual(japanese, [1])
    }

    /// Words the import wrote with a "^" and a sign, or that 5.9 stored and no pass has reached yet, stand in the index as
    /// they were typed and in no other form.
    func testWhatIsTypedAsItIsStoredIsFound() async {
        _ = await index.splitStoredText()
        let passages = [
            "The plant emits CO_2 all year.", "The filter covers 12 m^2 of floor.", "The rate is 10^-3 a second.",
            "Its unit is mol L^-1 here.", "The English page stays as it is.",
        ]
        let document = await store(passages)
        for asStoredBy59 in [false, true] {
            if asStoredBy59 { await storeAs59(passages, of: document) }
            for (typed, expected) in [("CO_2", 0), ("m^2", 1), ("10^-3", 2), ("L^-1", 3)] {
                let found = await passagesFound(typed)
                XCTAssertEqual(found, [expected], "\(typed), by 5.9: \(asStoredBy59)")
                let documents = await index.bm25Scores(query: typed, containerId: library)
                XCTAssertEqual(Array(documents.keys), [document], "\(typed), by 5.9: \(asStoredBy59)")
                let known = await index.checkVocabularyPresence(words: [typed], containerId: library)
                XCTAssertEqual(known[typed], true, "\(typed), by 5.9: \(asStoredBy59)")
            }
        }
    }

    /// The mark of a footnote is no unit, and a word that is longer still counts when it was typed that way.
    func testACountOfAUnitLeavesFootnotesOut() async {
        _ = await store(["The system^2 covers 5 m^2 and 12 m².", "The item² is form2 of 3.", "It measures 40m^2."])
        for pattern in ["m2", "m²", "m^2"] {
            // The three units, and "form2" as in 5.9.
            let counted = await index.countPatternInCorpus(pattern: pattern, containerId: library).values.reduce(0, +)
            XCTAssertEqual(counted, 4, pattern)
            let searched = await index.searchCorpus(pattern: pattern, containerId: library).map(\.count).reduce(0, +)
            XCTAssertEqual(searched, 4, pattern)
        }
    }

    /// The scores are those of the search, without its texts.
    func testTheScoresOfDocumentsAreThoseOfTheSearch() async {
        for text in ["Rent is due on the first.", "Rent and rent again, and the deposit.", "Pets need permission."] {
            _ = await store([text])
        }
        for (question, isBroad) in [("rent", false), ("rent permission", true), ("zeppelin", false)] {
            let hits =
                isBroad
                ? await index.searchBroad(query: question, containerId: library, limit: 1_000)
                : await index.search(query: question, containerId: library, limit: 1_000)
            let scores = await index.bm25Scores(query: question, containerId: library)
            XCTAssertEqual(scores, Dictionary(uniqueKeysWithValues: hits.map { ($0.documentId, -$0.bm25Score) }), question)
        }
    }

    /// The index holds nothing for ">=", so a question that insists on every word can't insist on that one.
    func testASignBesideAFormulaDoesNotHideEveryResult() async {
        _ = await store(["Keep CO₂ >= 400 ppm in the room.", "Open the window."])
        let asked = "CO2 >="
        let passages = await passagesFound(asked)
        XCTAssertEqual(passages, [0])
        let documents = await index.search(query: asked, containerId: library)
        XCTAssertEqual(documents.count, 1)
        let pages = await index.searchPages(query: asked, containerId: library)
        XCTAssertEqual(pages.map(\.pageNumber), [1])
        let counted = await index.countPatternInCorpus(pattern: asked, containerId: library)
        XCTAssertEqual(counted.values.reduce(0, +), 1)
        let corpus = await index.searchCorpus(pattern: asked, containerId: library)
        XCTAssertEqual(corpus.map(\.count), [1])
    }

    // MARK: - Common words

    /// 会 only helps a verb in Chinese. In Japanese it is a meeting, and the question is about it.
    func testAJapaneseQuestionKeepsTheWordsThatAreOnlyCommonInChinese() async {
        _ = await store(["会の目的は、地域の人が集まることです。", "目的地までの地図は、窓口にあります。"])
        let found = await passagesFound("会の目的は何ですか")
        XCTAssertEqual(found, [0])
        for word in ["会", "中", "能", "要"] {
            XCTAssertFalse(KeywordText.isGrammar(word, inJapanese: true), word)
            XCTAssertTrue(KeywordText.isGrammar(word, inJapanese: false), word)
        }
        XCTAssertTrue(KeywordText.isJapanese("会の目的"))
        XCTAssertFalse(KeywordText.isJapanese("保修期是多久"))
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

    /// The disk is full, at each place in the pass where it can turn out to be: the index may grow by no page, then by
    /// one, and so on until the pass ends. What is stored stays readable all the way, and the last pass finishes the rest.
    func testAPassThatRunsOutOfRoomLosesNothing() async {
        _ = await index.splitStoredText()
        var stored: [(document: UUID, texts: [String])] = []
        for texts in [japanese, thai] {
            let long = (0..<12).flatMap { copy in texts.map { "\($0) \(copy)" } }
            let document = await store(long)
            await storeAs59(long, of: document)
            stored.append((document, long))
        }
        let size = await index.pageCount()
        XCTAssertGreaterThan(size, 0)

        var failures = 0
        while failures < 2_000 {
            await index.execute(sql: "PRAGMA max_page_count = \(size + failures)")
            guard await index.splitStoredText() == nil else { break }
            failures += 1
            let stillNeeded = await index.hasTextToSplit()
            XCTAssertTrue(stillNeeded, "a pass that failed is taken for one that finished")
            // Looked at closely where it matters most, at the start and then now and again.
            guard failures < 6 || failures % 10 == 0 else { continue }
            for (document, texts) in stored {
                let passages = await index.retrieveChunks(for: document)
                XCTAssertEqual(passages.map(\.content), texts)
                let pages = await index.retrieveAllPages(for: document)
                XCTAssertEqual(pages.map(\.content), texts)
                let whole = await index.retrieve(for: document)
                XCTAssertEqual(whole, texts.joined(separator: "\n\n"))
            }
        }
        XCTAssertGreaterThan(failures, 3, "there was room for everything, so this tests nothing")

        let needed = await index.hasTextToSplit()
        XCTAssertFalse(needed)
        for (word, place) in [("保証期間", 0), ("ไส้กรอง", 1)] {
            let whole = await index.search(query: word, containerId: library)
            XCTAssertEqual(whole.map(\.documentId), [stored[place].document], word)
            let passages = await index.searchChunks(query: word, containerId: library, limit: 50)
            XCTAssertEqual(Set(passages.map(\.documentId)), [stored[place].document], word)
        }
    }

    // MARK: - A text that can't be written

    private func failWrites(_ fail: Bool) async {
        await index.execute(
            sql: fail
                ? "CREATE TRIGGER full_disk BEFORE INSERT ON document_content BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END"
                : "DROP TRIGGER full_disk")
    }

    /// Through 5.9 the stored text was deleted before the new one was written.
    func testATextThatCannotBeWrittenLeavesTheOneBefore() async {
        let document = await store(["The lease ends in May.", "Pets need permission."])
        await failWrites(true)
        let stored = await index.store(text: "The lease ends in June.", for: document, containerId: library)
        XCTAssertFalse(stored)
        let text = await index.retrieve(for: document)
        XCTAssertEqual(text, "The lease ends in May.\n\nPets need permission.")
        let found = await index.search(query: "May", containerId: library)
        XCTAssertEqual(found.map(\.documentId), [document])
        let pages = await index.retrieveAllPages(for: document)
        XCTAssertEqual(pages.count, 2)

        await failWrites(false)
        let storedLater = await index.store(text: "The lease ends in June.", for: document, containerId: library)
        XCTAssertTrue(storedLater)
        let later = await index.retrieve(for: document)
        XCTAssertEqual(later, "The lease ends in June.")
    }

    /// One batch of a large PDF is not written. The caller learns of it when it stores that batch's passages, and a batch
    /// after it does not make the text look whole.
    func testAPartThatCannotBeWrittenIsReportedAndRemembered() async {
        func storeRows(_ number: Int, _ text: String) async -> Bool {
            await index.storeChunks(
                documentId: document, containerId: library,
                chunks: [(
                    chunkIndex: number, pageNumber: number + 1, sectionTitle: nil, sectionPath: nil, structureType: nil,
                    chunkType: nil, tableTitle: nil, content: text, structuredMetadata: nil
                )], append: true)
        }
        let document = UUID()
        let parts = ["The lease ends in May.", "Pets need permission.", "Rent is due on the first."]
        await index.store(text: parts[0], for: document, containerId: library, append: true)
        let first = await storeRows(0, parts[0])
        XCTAssertTrue(first)

        await failWrites(true)
        let stored = await index.store(text: parts[1], for: document, containerId: library, append: true)
        XCTAssertFalse(stored)
        let second = await storeRows(1, parts[1])
        XCTAssertFalse(second, "nothing says that a part of the text is missing")
        let kept = await index.retrieve(for: document)
        XCTAssertEqual(kept, parts[0])

        await failWrites(false)
        await index.store(text: parts[2], for: document, containerId: library, append: true)
        _ = await storeRows(2, parts[2])
        let passages = await index.retrieveChunks(for: document).map(\.content)
        XCTAssertEqual(passages, parts, "the passages are all there")
        // As after a new launch, which starts with nothing in memory.
        await index.forgetTextsNotStored()
        let misses = await index.missesPartOfTheText(of: document)
        XCTAssertTrue(misses)

        let replaced = await index.replaceDocument(
            document, containerId: library, text: parts.joined(separator: "\n\n"), pages: [], chunks: [])
        XCTAssertTrue(replaced)
        let missesNow = await index.missesPartOfTheText(of: document)
        XCTAssertFalse(missesNow)
    }

    /// The first part is the one that has no row yet to note it on.
    func testAMissingFirstPartIsRememberedAfterTheAppCloses() async {
        let document = UUID()
        func storeRow(_ number: Int, _ text: String) async -> Bool {
            await index.storeChunks(
                documentId: document, containerId: library,
                chunks: [(
                    chunkIndex: number, pageNumber: number + 1, sectionTitle: nil, sectionPath: nil, structureType: nil,
                    chunkType: nil, tableTitle: nil, content: text, structuredMetadata: nil
                )], append: true)
        }
        // The tables are there from the first use on.
        _ = await index.missesPartOfTheText(of: document)
        await failWrites(true)
        let first = await index.store(text: "The lease ends in May.", for: document, containerId: library, append: true)
        XCTAssertFalse(first)
        let row = await storeRow(0, "The lease ends in May.")
        XCTAssertFalse(row, "nothing says that a part of the text is missing")
        await failWrites(false)

        await index.forgetTextsNotStored()
        let second = await index.store(text: "Pets need permission.", for: document, containerId: library, append: true)
        XCTAssertTrue(second)
        _ = await storeRow(1, "Pets need permission.")
        await index.forgetTextsNotStored()
        let misses = await index.missesPartOfTheText(of: document)
        XCTAssertTrue(misses, "the second part passes for the whole text")
        let text = await index.retrieve(for: document)
        XCTAssertEqual(text, "Pets need permission.")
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

    /// An import that goes on after the update adds new text to a document whose first passages 5.9 stored.
    func testADocumentAddedToStaysOneToSplit() async {
        for append in [true, false] {
            let document = await store(japanese)
            await storeAs59(japanese, of: document)
            await index.store(text: "続きの文です。", for: document, containerId: library, append: append)
            let needed = await index.hasTextToSplit()
            XCTAssertTrue(needed, "its older passages are still in 5.9's form")
            await index.splitStoredText()
            let found = await index.searchChunks(query: "保証期間", containerId: library, limit: 20)
            XCTAssertTrue(found.contains { $0.documentId == document })
        }
    }

    /// The first pass wrote every passage and the app ended before it cleared the saved searches.
    func testSavedSearchesAreClearedWhenThePassHasNothingLeftToWrite() async {
        let document = await store(japanese)
        await index.execute(sql: "UPDATE document_meta SET text_form = 0 WHERE document_id = '\(document.uuidString)'")
        await index.cacheQuery(normalizedQuery: "保証期間", containerId: library, embedding: [1], results: [])
        let written = await index.splitStoredText()
        XCTAssertEqual(written, 0)
        let saved = await index.getCachedQuery(normalizedQuery: "保証期間", containerId: library)
        XCTAssertNil(saved)
    }

    private func values(_ sql: String) async -> [Int] {
        let file = await index.databasePath.path
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        var read: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &read, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(read) }
        var found: [Int] = []
        while sqlite3_step(read) == SQLITE_ROW { found.append(Int(sqlite3_column_int64(read, 0))) }
        return found
    }

    /// Writing a very long text again can end the app. It is noted before and tried once, after its passages.
    func testAVeryLongTextIsTriedOnceAndItsPassagesComeFirst() async {
        let long = Array(repeating: japanese[0], count: 1_000_000 / japanese[0].count + 1).joined()
        let first = await store([japanese[1]])
        await index.store(text: long, for: first, containerId: library)
        await storeAs59([japanese[1]], of: first)
        await index.execute(sql: "UPDATE documents SET content = (SELECT content FROM document_content WHERE document_id = '\(first.uuidString)')")
        await index.execute(sql: "CREATE TABLE seen (form INTEGER, marked INTEGER)")
        await index.execute(
            sql: """
                CREATE TRIGGER notes AFTER UPDATE ON document_meta BEGIN
                INSERT INTO seen SELECT new.text_form, count(*) FROM chunks WHERE content LIKE char(0x2063) || '%'; END
                """)
        let written = await index.splitStoredText()
        XCTAssertEqual(written, 2, "the passage and the text")
        let forms = await values("SELECT form FROM seen")
        XCTAssertEqual(forms, [2, 1], "noted, then written")
        let passagesDone = await values("SELECT marked FROM seen")
        XCTAssertEqual(passagesDone, [1, 1])

        // The app ended in the middle of it: the note is there, and the text is as 5.9 wrote it.
        await storeAs59([japanese[1]], of: first)
        await index.execute(sql: "UPDATE document_meta SET text_form = 2")
        let second = await store([japanese[0]])
        await storeAs59([japanese[0]], of: second)
        let rest = await index.splitStoredText()
        XCTAssertEqual(rest, 4, "both passages, and the other document's page and text")
        let left = await values("SELECT text_form FROM document_meta ORDER BY text_form")
        XCTAssertEqual(left, [1, 2])
        let found = await passagesFound("フィルター")
        XCTAssertEqual(found, [0])
    }

    /// Something else holds the database when the column 5.9 didn't have is added.
    func testADatabaseWithoutTheColumnIsUsableAndTriedAgain() async throws {
        _ = await store(["The warranty lasts two years."])
        let file = await index.databasePath.path
        await index.shutdown()
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file, &other), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "ALTER TABLE document_meta DROP COLUMN text_form", nil, nil, nil), SQLITE_OK)

        // A minute's pause keeps the second try out of this part.
        let locked = SQLiteFullTextService(folder: folder, columnPause: .seconds(60))
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let found = await locked.searchChunks(query: "warranty", containerId: library, limit: 5)
        XCTAssertEqual(found.count, 1, "a library can be searched meanwhile")
        XCTAssertEqual(sqlite3_exec(other, "COMMIT", nil, nil, nil), SQLITE_OK)
        let start = ContinuousClock.now
        await locked.store(text: "この保証は二年間です。", for: UUID(), containerId: library)
        let count = await locked.documentCount(for: library)
        XCTAssertEqual(count, 2, "a document stored meanwhile is counted")
        XCTAssertLessThan(start.duration(to: .now), .seconds(2), "one wait for the lock, and not one a call")
        await locked.shutdown()

        let needed = await index.hasTextToSplit()
        XCTAssertTrue(needed, "the next call adds the column")
        await index.splitStoredText()
        let stillNeeded = await index.hasTextToSplit()
        XCTAssertFalse(stillNeeded)
    }
}

extension SQLiteFullTextService {
    fileprivate func forgetTextsNotStored() { textsNotStored = [] }

    fileprivate func pageCount() -> Int {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, "PRAGMA page_count", -1, &statement, nil) == SQLITE_OK,
            sqlite3_step(statement) == SQLITE_ROW
        else { return 0 }
        return Int(sqlite3_column_int64(statement, 0))
    }
}
