//
//  RoundTwoImportTextXMLTests.swift
//  OpenIntelligenceTests
//
//  The reader for XML files over 50 MB, on small files: markup is no text and names no section, a file that needs too many
//  passages is read once more without attributes, and an Apple Health export keeps its units (second round, 2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoImportTextXMLTests: XCTestCase {

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("round-two-xml-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ xml: String) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).xml")
        try Data(xml.utf8).write(to: url)
        return url
    }

    // MARK: - Sections and attributes

    /// Two sections of 60 paragraphs. A paragraph's own id took the section's name, and its class was stored as text.
    func testPassagesKeepTheirSectionsNameHoweverParagraphsAreMarked() throws {
        for (open, close) in [("<p>", "</p>"), ("<p id=\"p%d\" class=\"body\">", "</p>"), ("<item>", "</item>")] {
            func section(_ title: String, _ line: String) -> String {
                let lines = (1...60).map {
                    "\(open.replacingOccurrences(of: "%d", with: "\($0)"))\(line), step \($0) of the procedure.\(close)"
                }
                return "<section title=\"\(title)\">\(lines.joined())</section>"
            }
            let chunks = try StreamingXMLProcessor.chunks(
                ofXMLAt: file(
                    "<manual>\(section("Safety", "Keep both hands away from the blade"))"
                        + "\(section("Storage", "Put the machine on a dry shelf"))</manual>"))
            XCTAssertGreaterThan(chunks.filter { $0.text.contains("blade") }.count, 1, open)
            for chunk in chunks {
                XCTAssertEqual(chunk.section, chunk.text.contains("blade") ? "Safety" : "Storage", open)
                XCTAssertFalse(chunk.text.contains("body"), open)
            }
        }
    }

    func testValuesInAttributesAreStillKept() throws {
        let text = try StreamingXMLProcessor.chunks(
            ofXMLAt: file(#"<parts><part id="4471-B" torque="35 Nm" style="x1"/><part id="4472-A">Rear</part></parts>"#)
        ).map { $0.text }.joined(separator: "\n")
        for value in ["4471-B", "35 Nm", "4472-A", "Rear"] { XCTAssertTrue(text.contains(value), "\(value): \(text)") }
        XCTAssertFalse(text.contains("x1"), text)
    }

    /// 5.9 kept no attributes. A file it imported whole was refused once they counted toward the limit.
    func testAFileOverTheLimitIsReadAgainWithoutItsAttributes() throws {
        let note = String(repeating: "warehouse shelf bin pallet carton ", count: 8)
        let rows = (1...60).map { "<entry note=\"\(note)\">Entry \($0) was checked and found in order.</entry>" }
        let url = try file("<log>\(rows.joined())</log>")
        let whole = try StreamingXMLProcessor.chunks(ofXMLAt: url)
        XCTAssertGreaterThan(whole.count, 10)

        let textOnly = try StreamingXMLProcessor.chunks(ofXMLAt: url, maxOutputChunks: 10)
        XCTAssertLessThanOrEqual(textOnly.count, 10)
        let text = textOnly.map { $0.text }.joined(separator: " ")
        for number in 1...60 { XCTAssertTrue(text.contains("Entry \(number) was checked"), "\(number)") }
        XCTAssertFalse(text.contains("pallet"))

        XCTAssertThrowsError(try StreamingXMLProcessor.chunks(ofXMLAt: url, maxOutputChunks: 1)) { error in
            guard case DocumentProcessingError.tooManyPassages(let limit) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(limit, 1)
        }
    }

    // MARK: - Apple Health

    func testDistancesAreReadInTheUnitTheFileGives() {
        XCTAssertEqual(StreamingXMLProcessor.kilometres(5.2, unit: "km"), 5.2, accuracy: 0.001)
        XCTAssertEqual(StreamingXMLProcessor.kilometres(1, unit: "mi"), 1.609, accuracy: 0.001)
        XCTAssertEqual(StreamingXMLProcessor.kilometres(1000, unit: "m"), 1, accuracy: 0.001)
        XCTAssertEqual(StreamingXMLProcessor.kilometres(5000, unit: nil), 5, accuracy: 0.001)
    }

    /// A run of 5.2 km was stored as 0.0 km, a night's sleep as an average of 0, and two of the three rings not at all.
    func testAHealthExportKeepsItsDistancesItsSleepAndItsRings() throws {
        let text = try StreamingXMLProcessor.chunks(
            ofXMLAt: file(
                """
                <HealthData>
                <Record type="HKCategoryTypeIdentifierSleepAnalysis" sourceName="Watch" startDate="2026-05-01 23:00:00 +0000" \
                value="HKCategoryValueSleepAnalysisAsleepCore"/>
                <Record type="HKCategoryTypeIdentifierSleepAnalysis" sourceName="Watch" startDate="2026-05-02 03:00:00 +0000" \
                value="HKCategoryValueSleepAnalysisAwake"/>
                <Record type="HKQuantityTypeIdentifierHeartRate" sourceName="Watch" unit="count/min" \
                startDate="2026-05-01 10:00:00 +0000" value="64"/>
                <Workout workoutActivityType="HKWorkoutActivityTypeRunning" duration="30" totalDistance="5.2" \
                totalDistanceUnit="km" startDate="2026-05-01 08:00:00 +0000"/>
                <ActivitySummary dateComponents="2026-05-01" activeEnergyBurned="420" appleExerciseTime="37" appleStandHours="11"/>
                </HealthData>
                """)
        ).map { $0.text }.joined(separator: "\n")
        for value in ["5.2 km", "Sleep Analysis Asleep Core", "Sleep Analysis Awake", "64", "37", "11", "420"] {
            XCTAssertTrue(text.contains(value), "\(value) is missing from \(text)")
        }
    }
}
