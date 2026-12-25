//
//  RoundTwoModelQueryTests.swift
//  OpenIntelligenceTests
//
//  Values read straight from a passage, and questions in languages other than English (found 2026-12-24). A meaning
//  that began with a number lost it ("minutes of battery left"), a value after a code was taken for half a number,
//  and a whole question in Japanese counted as one word.
//  Not covered: the calls that write suggestions and answers, which need the model.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoModelQueryTests: XCTestCase {
    private func chunk(_ content: String) -> RetrievedChunk {
        let metadata = ChunkMetadata(
            chunkIndex: 0,
            pageNumber: 1,
            sectionTitle: nil,
            keywords: [],
            hasNumericData: true,
            hasListStructure: false,
            wordCount: content.split(separator: " ").count,
            characterCount: content.count
        )
        return RetrievedChunk(
            chunk: DocumentChunk(documentId: UUID(), content: content, embedding: [0], metadata: metadata),
            similarityScore: 0.70,
            rank: 0,
            sourceDocument: "Manual.pdf",
            pageNumber: 1
        )
    }

    private func meaning(_ question: String, _ content: String) async -> String? {
        let result = await SpecificationExtractor().extract(
            query: question, chunks: [chunk(content)], answerIntent: .lookup)
        guard case .success(let found) = result, found.specificationType == "StateMapping" else { return nil }
        return found.answerSpan
    }

    // MARK: - What a light means

    func testAMeaningKeepsTheNumberItBeginsWith() async {
        let red = "What does the flashing red light mean?"
        for content in [
            "Flashing red | 30 minutes of battery left\nSolid green | Fully charged",
            "Flashing red: 30 minutes of battery left",
        ] {
            let found = await meaning(red, content)
            XCTAssertEqual(found, "30 minutes of battery left", content)
        }
        let table = await meaning(red, "| 1 | Flashing red | 20 % battery left |\n| 2 | Solid green | 100 % battery |")
        XCTAssertEqual(table, "20 % battery left")
        let amber = await meaning(
            "What does the blinking amber light mean?", "Blinking amber: 2 filters need cleaning")
        XCTAssertEqual(amber, "2 filters need cleaning")
    }

    func testARowNumberInAColumnIsNotPartOfTheMeaning() async {
        let lights = "Light\n1 Flashing red\n2 Solid green\n3 Blinking amber\nMeaning\n"
        let numbered = await meaning(
            "What does the flashing red light mean?",
            lights + "1 Battery is nearly empty\n2 Battery is fully charged\n3 Charger has a fault")
        XCTAssertEqual(numbered, "Battery is nearly empty")
        // A table that goes on from the page before.
        let later = await meaning(
            "What does the flashing red light mean?",
            "Light\n4 Flashing red\n5 Solid green\n6 Blinking amber\nMeaning\n"
                + "4 Battery is nearly empty\n5 Battery is fully charged\n6 Charger has a fault")
        XCTAssertEqual(later, "Battery is nearly empty")
        // Amounts that happen to count up, beside lights without a row number.
        let hours = await meaning(
            "What does the flashing red light mean?",
            "Light\nFlashing red\nSolid green\nBlinking amber\nMeaning\n"
                + "2 hours of battery left\n3 hours of battery left\n4 hours of battery left")
        XCTAssertEqual(hours, "2 hours of battery left")
        let amounts = await meaning(
            "What does the flashing red light mean?",
            lights + "30 minutes of battery left\n90 minutes of battery left\n2 filters need cleaning now")
        XCTAssertEqual(amounts, "30 minutes of battery left")
    }

    // MARK: - Half of a number

    func testAValueInsideANumberOrARangeIsNotWhole() {
        for (before, value) in [
            ("Range: 30 to\n", "35 psi"), ("30-\n", "35 psi"), ("Range:12 ", "500 kPa"), ("2,5 - ", "3 bar"),
            ("30 - ", "35 psi"), ("Model 2019 - ", "2500 kPa"), ("3000 - ", "2500 psi"),
            ("Working pressure: 3000 - ", "2500 psi"), ("Working pressure: 2000 - ", "1500 psi"),
        ] {
            XCTAssertTrue(SpecificationExtractor.startsInsideNumber(before, value: value), before + value)
        }
    }

    func testAValueAfterACodeOrANewLineIsWhole() {
        for (before, value) in [
            ("Wheel nuts M12 ", "110 Nm"), ("Engine oil 5W-30 ", "5.8 qt"), ("P225/65R17 ", "35 psi"),
            ("5W-30\n", "5.8 qt"), ("Total 5\n- ", "35 psi"), ("M12 - ", "110 Nm"), ("Model 2019 - ", "35 psi"),
            ("Camry 2019 - ", "35 psi"), ("Model 4500 - ", "900 psi"), ("Type No. 4500 - ", "35 psi"),
        ] {
            XCTAssertFalse(SpecificationExtractor.startsInsideNumber(before, value: value), before + value)
        }
    }

    // MARK: - Questions without spaces

    func testAQuestionWithoutSpacesIsCountedInWords() {
        let question = "保証期間と返品の条件を詳しく説明してください。"
        XCTAssertGreaterThan(QueryProfileService.wordCount(of: question), 5)
        XCTAssertFalse(QueryProfileService.isTrivialQuery(question))
        for trivial in ["保証", "hello", "test"] {
            XCTAssertTrue(QueryProfileService.isTrivialQuery(trivial), trivial)
        }
        XCTAssertEqual(QueryProfileService.wordCount(of: "What oil does it take?"), 5)
    }

    // MARK: - Suggestions in other languages

    func testQuestionsInOtherScriptsAreNotOneAndTheSame() async {
        let service = SuggestedQuestionsService.shared
        var keys = Set<String>()
        for question in ["保証期間はいつ終わりますか？", "返品の期限は何日ですか？", "Когда заканчивается гарантия?", "Как вернуть товар?"] {
            let key = await service.normalizedQuestionKey(question)
            XCTAssertFalse(key.isEmpty, question)
            keys.insert(key)
        }
        XCTAssertEqual(keys.count, 4)
    }

    func testAJapaneseQuestionIsKeptWhenThePassageHoldsItsWords() async {
        let service = SuggestedQuestionsService.shared
        let content = "本製品の保証期間は購入日から2年間です。"
        let tokens = await service.meaningfulTokens(from: content)
        let passage = SuggestedQuestionsService.GroundedPassage(
            chunk: chunk(content).chunk, documentName: "Manual.pdf", sectionName: nil, content: content,
            searchableText: content, documentTokens: [], sectionTokens: [], bodyTokens: tokens)
        let grounded = await service.isUsableLLMGeneratedQuestion("保証期間はいつ終わりますか？", passage: passage)
        XCTAssertTrue(grounded)
        let unrelated = await service.isUsableLLMGeneratedQuestion("天気予報はどうですか？", passage: passage)
        XCTAssertFalse(unrelated)
    }

    func testAQuestionMarkOfAnotherScriptIsNotDoubled() async {
        let asked = await SuggestedQuestionsService.shared.sanitizeGeneratedQuestion("1. 保証期間はいつ終わりますか？")
        XCTAssertEqual(asked, "保証期間はいつ終わりますか？")
        let bare = await SuggestedQuestionsService.shared.sanitizeGeneratedQuestion("When does the warranty end")
        XCTAssertEqual(bare, "When does the warranty end?")
    }

    func testANumberInsideAJapaneseClauseIsNotJunk() async {
        let japanese = await SuggestedQuestionsService.shared.isJunkString("保証期間は2年ですか？")
        XCTAssertFalse(japanese)
        let layout = await SuggestedQuestionsService.shared.isJunkString("What is __ | 12 ..")
        XCTAssertTrue(layout)
    }

    func testFollowUpsInOtherScriptsAreKept() async {
        let service = SmartReplyService.shared
        let unique = await service.uniqueByText([
            SmartReply(text: "Когда заканчивается гарантия?", category: .related, confidence: 0.8),
            SmartReply(text: "Как вернуть товар?", category: .related, confidence: 0.8),
            SmartReply(text: "как вернуть товар", category: .related, confidence: 0.8),
        ])
        XCTAssertEqual(unique.map(\.text), ["Когда заканчивается гарантия?", "Как вернуть товар?"])

        let passage = [chunk("返品の期限は購入から30日です。")]
        let kept = await service.sanitizeLLMFollowUp("返品の期限は何日ですか？", query: "保証はありますか？", chunks: passage)
        XCTAssertEqual(kept, "返品の期限は何日ですか？")
        let drifted = await service.sanitizeLLMFollowUp("天気予報はどうですか？", query: "保証はありますか？", chunks: passage)
        XCTAssertNil(drifted)
    }

    func testOnlyAnAnswerThatIsClearlyNotEnglishCountsAsOne() {
        XCTAssertTrue(SmartReplyService.isClearlyNotEnglish("Die Garantie für dieses Produkt gilt zwei Jahre ab dem Kauf."))
        XCTAssertTrue(SmartReplyService.isClearlyNotEnglish("本製品の保証期間は購入日から2年間です。"))
        XCTAssertFalse(SmartReplyService.isClearlyNotEnglish("The warranty lasts for two years from the day you bought it."))
        XCTAssertFalse(SmartReplyService.isClearlyNotEnglish(""))
    }

    // MARK: - A language the model lacks

    #if canImport(FoundationModels)
        func testARefusalNamesALanguageOnlyWhenItIsCertain() {
            let supported = Set(["en", "es", "fr", "nb"].map { Locale.Language(identifier: $0) })
            let greek = "Ποια είναι η διάρκεια της εγγύησης αυτού του προϊόντος και πότε λήγει;"
            let name = Locale.current.localizedString(forLanguageCode: "el") ?? ""

            let named = AppleFoundationLLMService.languageRefusalMessage(for: [greek], supported: supported)
            XCTAssertTrue(named.contains("doesn't support \(name)."), named)
            XCTAssertEqual(
                ModelErrorClassifier.languageReason(in: named), "Apple's model on this device doesn't support \(name).")

            let english = AppleFoundationLLMService.languageRefusalMessage(
                for: ["When does the warranty on this product end, and how do I return it?"], supported: supported)
            let unknown = AppleFoundationLLMService.languageRefusalMessage(for: [greek], supported: [])
            for message in [english, unknown] {
                XCTAssertTrue(message.contains("Try rephrasing"), message)
                XCTAssertNil(ModelErrorClassifier.languageReason(in: message))
            }
            // The query pipeline finds a language refusal by these words.
            for message in [named, english, unknown] {
                XCTAssertTrue(message.contains("Apple Intelligence couldn't process this query"), message)
            }
        }
    #endif
}
