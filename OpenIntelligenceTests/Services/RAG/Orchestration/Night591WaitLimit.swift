//
//  Night591WaitLimit.swift
//  OpenIntelligenceTests
//
//  A test that waited for a consent sheet nobody answered held a whole run for 23 minutes (2026-12-25). The waits on a
//  consent, an answer or a queue go through `within`, which fails the test when nothing came back in time.
//

import XCTest

@testable import OpenIntelligence

struct NothingCameBack: Error, CustomStringConvertible {
    let seconds: TimeInterval
    var description: String { "nothing came back in \(Int(seconds)) s" }
}

@MainActor
private final class Outcome<T> {
    var result: Result<T, Error>?
}

extension XCTestCase {
    /// How long a whole question to the engine may take, with a stand-in model on a busy Mac.
    static var answerLimit: TimeInterval { 120 }

    /// The consent sheet for `record` is open in a window, as when the chat shows it, until the test ends. Without it the
    /// engine gives the request up after `RAGService.consentSheetLimit`.
    @MainActor
    func openConsentSheet(for record: CloudTransmissionRecord) {
        let window = CloudConsentTurn()
        window.request(record)
        window.opened(record.id)
        addTeardownBlock { @MainActor in window.closed() }
    }

    /// What `work` returns, or `NothingCameBack` after `seconds`. The work is then told to stop and left behind.
    @MainActor
    func within<T>(_ seconds: TimeInterval = 30, _ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let outcome = Outcome<T>()
        let done = XCTestExpectation(description: "the work came back")
        let task = Task { @MainActor in
            do { outcome.result = .success(try await work()) } catch { outcome.result = .failure(error) }
            done.fulfill()
        }
        _ = await XCTWaiter().fulfillment(of: [done], timeout: seconds)
        guard let result = outcome.result else {
            task.cancel()
            throw NothingCameBack(seconds: seconds)
        }
        return try result.get()
    }
}

@MainActor
final class Night591WaitLimitTests: XCTestCase {
    func testWorkThatNeverComesBackIsGivenUp() async {
        var waiting: CheckedContinuation<Void, Never>?
        do {
            try await within(0.2) { await withCheckedContinuation { waiting = $0 } }
            XCTFail("it came back")
        } catch {
            XCTAssertTrue(error is NothingCameBack, "\(error)")
        }
        waiting?.resume()
    }

    func testWorkThatComesBackIsReturned() async throws {
        let answer = try await within { () async -> Int in
            await Task.yield()
            return 7
        }
        XCTAssertEqual(answer, 7)
    }
}
