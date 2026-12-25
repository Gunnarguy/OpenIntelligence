//
//  RoundTwoConnectAnswersTests.swift
//  OpenIntelligenceTests
//
//  The same rule in every place that applies it (2026-12-24). The check for an answer that repeats itself and Maximum's
//  last clean-up still took the same words under two headings for a repeat, Deep Think's clean-up still cut web
//  addresses, and a light table stored in the older "heading=cell" form was looked up by one product's headings.
//  Not covered, since both need a model: the "[S1]" labels in a search step's text, and the closing line of a quoted
//  answer that names a language the model lacks.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoConnectAnswersTests: XCTestCase {
    private let rent = "The tenant pays rent on the first of the month."

    // MARK: - Repeats

    func testASentenceTrueOfThreeLeasesIsNotRepetition() {
        let engine = RAGService()
        let closing = "All three leases run for one year from the day they are signed."
        for headings in [
            ["## Lease A", "## Lease B", "## Lease C"], ["Lease A:", "Lease B:", "Lease C:"],
            ["1. Lease A", "2. Lease B", "3. Lease C"],
        ] {
            let answer = headings.map { "\($0)\n\(rent)" }.joined(separator: "\n\n") + "\n\n" + closing
            XCTAssertEqual(engine.responseIntegrityIssues(answer), [], answer)
        }
    }

    func testALoopInOnePlaceIsStillRepetition() {
        let engine = RAGService()
        let check = "The pump must be checked every week."
        let other = "The filter is cleaned once a year."
        for answer in [
            "## Pump\n\(check) \(check) \(check) \(other)",
            "1. \(check)\n2. \(check)\n3. \(check)\n4. \(other)",
            "## Pump\n\(check)\n\n## Pump\n\(check)\n\n## Pump\n\(check)\n\n\(other)",
        ] {
            XCTAssertTrue(engine.responseIntegrityIssues(answer).contains("dominant_repetition"), answer)
        }
    }

    func testMaximumKeepsTheSameParagraphUnderTwoHeadings() {
        let engine = RAGService()
        let orchestrator = AgenticOrchestrator(ragService: engine)
        for answer in [
            "Lease A:\n\n\(rent)\n\nLease B:\n\n\(rent)",
            "## Lease A\n\n### Rent\n\n\(rent)\n\n## Lease B\n\n### Rent\n\n\(rent)",
            // A long heading doesn't make two short paragraphs under it alike.
            "## Whether the tenant may keep a pet in the flat during the lease\n\nYes, with a deposit.\n\n"
                + "Yes, with a deposit of $300.",
        ] {
            XCTAssertEqual(orchestrator.deduplicateSynthesizedAnswer(answer), answer)
        }
    }

    func testMaximumStillDropsAParagraphWrittenAgainInOnePlace() {
        let engine = RAGService()
        let orchestrator = AgenticOrchestrator(ragService: engine)
        let bold = rent.replacingOccurrences(of: "The tenant", with: "**The tenant**")
        XCTAssertEqual(
            orchestrator.deduplicateSynthesizedAnswer("## Lease A\n\n\(rent)\n\n\(bold)\n\n## Lease B\n\n\(rent)"),
            "## Lease A\n\n\(rent)\n\n## Lease B\n\n\(rent)")
        let deposit = "The deposit is two months of rent."
        XCTAssertEqual(
            orchestrator.deduplicateSynthesizedAnswer(
                "## Lease A\n\n\(rent)\n\n## Lease B\n\n\(deposit)\n\n## Lease A\n\n\(rent)"),
            "## Lease A\n\n\(rent)\n\n## Lease B\n\n\(deposit)")
    }

    // MARK: - Web addresses

    func testDeepThinksCleanUpLeavesAnAddressWhole() {
        let engine = RAGService()
        let orchestrator = AgenticOrchestrator(ragService: engine)
        for answer in [
            "The form is online at https://example.com/form.",
            "The form is online (see https://example.com/form), and on paper.",
            "The planet is described at https://en.wikipedia.org/wiki/Mercury_(planet).",
            "Read about [torque](https://en.wikipedia.org/wiki/Torque_(physics)) first.",
        ] {
            XCTAssertEqual(orchestrator.cleanupFinalAnswer(answer), answer)
        }
        XCTAssertEqual(
            orchestrator.cleanupFinalAnswer("Fill in [the form](https://example.com/the form) first."),
            "Fill in [the form](https://example.com/theform) first.")
    }

    // MARK: - Questions about a light

    private func meaning(_ content: String) async -> String? {
        let passage = RetrievedChunk(
            chunk: DocumentChunk(
                documentId: UUID(), content: content, embedding: [0], metadata: ChunkMetadata(chunkIndex: 0)),
            similarityScore: 0.7, rank: 0, sourceDocument: "Manual.pdf", pageNumber: 1)
        let result = await SpecificationExtractor().extract(
            query: "What does the flashing red light mean?", chunks: [passage], answerIntent: .lookup)
        guard case .success(let found) = result, found.specificationType == "StateMapping" else { return nil }
        return found.answerSpan
    }

    /// The form a library from an older version can hold ("heading=cell").
    func testALightTableIsReadUnderItsOldAndItsOwnHeadings() async {
        for (light, status) in [
            ("Color of Light", "PLAUD Status"), ("Indicator Light", "Charger Status"), ("Color of Light", "Status"),
        ] {
            let found = await meaning(
                "Row 1: \(light)=Solid Red; \(status)=Battery is empty "
                    + "Row 2: \(light)=Flashing Red; \(status)=Battery is damaged "
                    + "Row 3: \(light)=Solid Green; \(status)=Battery is full")
            XCTAssertEqual(found, "Battery is damaged", status)
        }
    }

    /// The form an import stores: "ROW 2: Flashing Red | Charger Status: Battery is damaged". 5.9 answered it too.
    func testALightTableIsReadAsAnImportStoresIt() async throws {
        let page = """
            Indicator Light
            Solid Red
            Flashing Red
            Solid Green
            Flashing Green
            Solid Blue
            Charger Status
            Battery is empty
            Battery is damaged
            Battery is full
            Battery is charging
            Charger is updating
            """
        let processor = DocumentProcessor()
        let passages = processor.createStructureAwareChunks(
            elements: processor.preferredElementsWithRecoveredParallelKeyValueTable(
                existingElements: [], pageText: page, pageNumber: 1
            ).elements,
            fullText: "", config: SemanticChunker.ChunkingConfig(), documentId: UUID(),
            pageInfo: DocumentProcessor.PageInfo(totalPages: 1, ocrPagesUsed: 0, pageNumbers: []),
            filename: "Manual.pdf", documentCategory: .general)
        XCTAssertTrue(
            passages.contains { $0.text.contains("ROW 2: Flashing Red | Charger Status: Battery is damaged") },
            "\(passages.map(\.text))")
        for passage in passages {
            let answer = await meaning(passage.text)
            let found = try XCTUnwrap(answer, passage.text)
            XCTAssertTrue(found.contains("Battery is damaged"), found)
            XCTAssertFalse(found.contains("Battery is full"), found)
        }
    }

    func testALightTablesThirdColumnIsNotPartOfTheMeaning() async {
        let found = await meaning(
            """
            Row 1: Indicator Light=Solid Red; Status=Fault; Action=Call service
            Row 2: Indicator Light=Flashing Red; Status=Low battery; Action=Charge it
            | Solid Red | Fault | Call service |
            | Flashing Red | Low battery | Charge it |
            """)
        XCTAssertEqual(found, "Low battery")
    }

    func testAQuestionAboutALightIsALookupInEveryTense() {
        for question in [
            "What does it mean when the LED flashed three times?", "What does it mean if the indicator blinked twice?",
            "What does a red flashlight mean?", "What does a flashing spotlight mean?",
        ] {
            XCTAssertEqual(QueryEnhancementService().classifyAnswerIntent(question), .lookup, question)
        }
        XCTAssertEqual(
            QueryEnhancementService().classifyAnswerIntent(
                "What is the difference between pulsed and continuous light?"), .compare)
    }
}
