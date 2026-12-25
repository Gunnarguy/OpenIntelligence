//
//  RoundTwoStorageSavedQueue.swift
//  OpenIntelligenceTests
//
//  Every engine writes its import queue to one place, the app's own, so a test that queues, pauses or stops an import
//  wrote over the queue of the app the suite runs in, and only one test put it back (found 2026-12-24).
//

import XCTest

@testable import OpenIntelligence

extension XCTestCase {
    /// Puts the app's saved import queue back as it was, after the test's own teardown blocks. Call it first in `setUp`.
    @MainActor
    func keepTheAppsSavedImportQueue() {
        let url = AppSupportPaths.ingestionQueueURL()
        let saved = try? Data(contentsOf: url)
        addTeardownBlock { @MainActor in
            if let saved {
                try? saved.write(to: url, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
            // What an engine read from the test's queue.
            RAGService.librariesImportedElsewhere = []
            RAGService.healthChecksPutOff = []
            RAGService.rowsOfUnlistedLibraries = []
        }
    }
}
