//
//  Night591OverviewVectorTests.swift
//  OpenIntelligenceTests
//
//  The check for another model's vectors embeds one passage of each document again. A document's overview comes first
//  among its passages and can be written long after the import, by the live model. Through 5.9 that was the passage
//  tested, so a document whose own passages had an older model's vectors passed and was never repaired. Covers which
//  passages are picked; not covered: the comparison itself (`StoredVectorRepairTests`).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591OverviewVectorTests: XCTestCase {
    private let document = UUID()

    /// The overview (place -1), then four passages of the document.
    private func passages(places: [Int] = [-1, 0, 1, 2, 3]) -> [DocumentChunk] {
        places.map { place in
            DocumentChunk(
                documentId: document, content: String(repeating: "a", count: 200), embedding: [],
                metadata: ChunkMetadata(
                    chunkIndex: place, characterCount: 200, abstractionLevel: place < 0 ? .documentSummary : .detail))
        }
    }

    func testTheOverviewIsNeverThePassageTested() throws {
        let one = try XCTUnwrap(
            StoredVectorModelCheck.sample(
                of: passages(), documentIds: [document], perDocument: 1, skippingUntestable: true))
        XCTAssertEqual(one.map { $0.metadata.chunkIndex }, [0])
        let two = try XCTUnwrap(StoredVectorModelCheck.sample(of: passages(), documentIds: [document]))
        XCTAssertEqual(two.map { $0.metadata.chunkIndex }, [0, 2])
    }

    func testAnOverviewAloneSaysNothingAboutItsDocument() {
        XCTAssertNil(StoredVectorModelCheck.sample(of: passages(places: [-1]), documentIds: [document]))
    }

    func testTheOverviewIsNotAmongThePassagesRead() {
        let records = (-1..<9).map {
            PassageRecord(
                id: UUID(), documentId: document, chunkIndex: $0, pageNumber: nil,
                abstractionLevel: $0 < 0 ? .documentSummary : .detail)
        }
        let picked = Set(RAGService.modelCheckCandidateIds(from: records))
        XCTAssertEqual(records.filter { picked.contains($0.id) }.map { $0.chunkIndex }, [0, 3, 6])
    }
}
