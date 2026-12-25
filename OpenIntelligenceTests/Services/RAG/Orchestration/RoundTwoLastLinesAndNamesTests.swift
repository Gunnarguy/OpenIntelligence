//
//  RoundTwoLastLinesAndNamesTests.swift
//  OpenIntelligenceTests
//
//  What the review of the second round's rules found (2026-12-24): a finished last line that ends on "on" was cut off,
//  the same value under one label of two parts went as a repeat, a light's meaning lost what follows its semicolon, a
//  name in capitals hid the same name written as usual, and a cancelled XML file was read to its end.
//  Not covered: that an action's file is hashed off the main actor.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoLastLinesAndNamesTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoundTwoLines-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - The last line

    func testAFinishedLastLineThatEndsOnASmallWordStays() {
        for text in [
            "To start the car:\n- Press the brake pedal (left foot)\n"
                + "- Hold the start button until the green light comes on",
            "**To start the car**\nHold the start button until the green light comes on",
            "Check these switches before towing.\n- Key: ACC\n- Hazard lights: on",
            "Check these switches before towing.\nHazard lights: on",
            "1. Find the breaker (left panel)\n2. Write down the circuit the heater is on",
        ] {
            XCTAssertEqual(RAGService.trimIncompleteResponseTail(text), text)
        }
    }

    func testACutLineThatEndsOnASmallWordIsStillTakenOff() {
        let whole = "Rent is due on the first of each month."
        for cut in [
            " The tenant also pays the deposit on", " The deposit is", "\nThe deposit is", "\nThe tenant pays $500 by",
            " The late fees that the landlord may charge are", "\nPaid to: the landlord from",
        ] {
            XCTAssertEqual(RAGService.trimIncompleteResponseTail(whole + cut), whole, cut)
        }
    }

    // MARK: - One label, two parts

    private let pressure = "- 35 psi when cold and lightly loaded"

    func testTheSameItemUnderTheSameLabelOfTwoPartsStays() {
        let load = "- 600 kg on level ground, with both wheels"
        for answer in [
            ["Front tires", "Rear tires"].map { "\($0)\nPressure:\n\(pressure)" }.joined(separator: "\n"),
            ["Front tires", "Rear tires"].map { "\($0)\n\nPressure:\n\n\(pressure)" }.joined(separator: "\n\n"),
            ["Front tires", "Rear tires"].map { "\($0)\nPressure:\n\(pressure)\nLoad:\n\(load)" }
                .joined(separator: "\n"),
            ["Front tires", "Rear tires"].map { "\($0)\nPressure:\nKeep it at 35 psi when they are cold." }
                .joined(separator: "\n"),
        ] {
            XCTAssertEqual(AppleFoundationLLMService.cleanedAnswer(answer), answer)
        }
    }

    func testAPartWrittenAgainIsStillCut() {
        let part = ["Front tires", "Pressure:", pressure]
        XCTAssertEqual(AnswerTextCleanup.droppingRepeatedLines(part + part).lines, part + part.prefix(2))
        // The label again, without the name.
        XCTAssertEqual(AnswerTextCleanup.droppingRepeatedLines(part + part.suffix(2)).lines, part + ["Pressure:"])
        // A sentence above the label names nothing.
        let list = ["The manual gives one value.", "Pressure:", pressure]
        XCTAssertEqual(AnswerTextCleanup.droppingRepeatedLines(list + list.suffix(2)).lines, list + ["Pressure:"])
    }

    // MARK: - A light's meaning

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

    func testAMeaningKeepsWhatFollowsItsSemicolon() async {
        let found = await meaning(
            "Row 1: Color of Light=Solid Red; PLAUD Status=Battery is empty "
                + "Row 2: Color of Light=Flashing Red; PLAUD Status=Battery is damaged; stop using it "
                + "Row 3: Color of Light=Solid Green; PLAUD Status=Battery is full")
        XCTAssertEqual(found, "Battery is damaged; stop using it")
    }

    func testAThirdColumnWithAColonInItsHeadingIsNotPartOfTheMeaning() async {
        let found = await meaning(
            """
            Row 1: Indicator Light=Solid Red; Status=Fault; What to do:=Call service
            Row 2: Indicator Light=Flashing Red; Status=Low battery; What to do:=Charge it
            Row 3: Indicator Light=Solid Green; Status=Charged; What to do:=Nothing
            | Flashing Red | Low battery | Charge it |
            """)
        XCTAssertEqual(found, "Low battery")
    }

    // MARK: - Names

    /// Capitals match only capitals, so where they stood first a question with "Smith" in it found no name.
    func testANameIsKeptOverItsCapitalsInWhateverDocumentEachIs() async {
        for (number, sources) in [["a", "b"], ["b", "a"], ["a", "a"]].enumerated() {
            let service = GazetteerService(fileURL: folder.appendingPathComponent("names-\(number).json"))
            await service.addTerms(["SMITH", "HNSW"], label: "Technical", source: sources[0])
            await service.addTerms(["Smith"], label: "Person", source: sources[1])
            for (question, names) in [
                ("Did Smith sign?", ["Smith"]), ("Did SMITH sign?", ["Smith"]), ("What is HNSW?", ["HNSW"]),
                ("What is hnsw?", []),
            ] {
                let found = await service.matchingTerms(for: question).map(\.term)
                XCTAssertEqual(found, names, question)
            }
        }
    }

    // MARK: - A cancelled import

    func testACancelledFileIsNotReadToItsEnd() async throws {
        let long = folder.appendingPathComponent("long.xml")
        try Data("<log>\(String(repeating: "<e/>", count: 100_000))<p>The last line.</p></log>".utf8).write(to: long)
        // Over the limit, so it would be read a second time.
        let note = String(repeating: "warehouse shelf bin pallet carton ", count: 8)
        let rows = (1...60).map { "<entry note=\"\(note)\">Entry \($0) was checked and found in order.</entry>" }
        let full = folder.appendingPathComponent("full.xml")
        try Data("<log>\(rows.joined())</log>".utf8).write(to: full)

        XCTAssertFalse(try StreamingXMLProcessor.chunks(ofXMLAt: full, maxOutputChunks: 10).isEmpty)
        for (url, limit) in [(long, 50_000), (full, 10)] {
            let reading = Task.detached {
                withUnsafeCurrentTask { $0?.cancel() }
                return try StreamingXMLProcessor.chunks(ofXMLAt: url, maxOutputChunks: limit).count
            }
            do {
                let count = try await reading.value
                XCTFail("\(url.lastPathComponent) was read whole: \(count)")
            } catch {
                XCTAssertTrue(error is CancellationError, "\(error)")
            }
        }
    }
}
