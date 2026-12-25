//
//  ImportOverviewWait.swift
//  OpenIntelligenceTests
//

import XCTest

@testable import OpenIntelligence

extension RAGService {
    /// Waits for the overview passage an import writes after it has reported the document imported
    /// (`enrichImportedDocument`). A test that counts passages before it arrives sees one more later, whatever the code
    /// under test did. Three minutes, because the Simulator can have the Mac's own model, and each overview is then
    /// written for real, one document after another.
    @MainActor
    func waitForOverview(
        of document: UUID, in library: UUID, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let store = try await dbForContainer(library)
        for _ in 0..<1_800 {
            if try await store.chunks(forDocument: document).contains(where: { $0.metadata.abstractionLevel.isSummary }) {
                return
            }
            // The engine of the test before can hold the run while this one's queue empties; in the app the engine on
            // screen is started again then.
            runDeferredEnrichmentsIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("the import wrote no overview in 3 minutes", file: file, line: line)
    }
}
