//
//  Night591ConsentWindowTests.swift
//  OpenIntelligenceTests
//
//  Which window shows a consent sheet (5.9.1). Through the first 5.9.1 builds the chat's opened in every window at once,
//  and a minimized window could take an action's request, which then waited for good. Not covered: how the Mac and the
//  iPad say a window is on screen or in front (`MacShellCommands`, `WindowRequests`).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591ConsentWindowTests: XCTestCase {
    /// A window whose place on the screen a test can change.
    @MainActor private final class Window {
        let id = UUID()
        var isOpen = true
        var isOnScreen = true
        var isInFront = false
        let turn = CloudConsentTurn()

        init(isInFront: Bool = false) {
            self.isInFront = isInFront
            turn.window = ConsentWindow(
                id: id, isOpen: { [weak self] in self?.isOpen ?? false },
                isOnScreen: { [weak self] in self?.isOnScreen ?? false },
                isInFront: { [weak self] in self?.isInFront ?? false })
        }
    }

    private func record(askedIn window: Window? = nil) -> CloudTransmissionRecord {
        CloudTransmissionRecord(
            provider: .applePCC, modelName: "Apple Private Cloud Compute", promptPreview: "What is the total?",
            promptCharacterCount: 18, contextChunkCount: 1, contextHashes: [], estimatedBytes: 1_000, window: window?.id)
    }

    func testTheSheetOpensOnlyInTheWindowThatAsked() {
        let (asker, front) = (Window(), Window(isInFront: true))
        for order in [[asker, front], [front, asker]] {
            let request = record(askedIn: asker)
            for window in order { window.turn.request(request) }
            XCTAssertEqual(asker.turn.shown?.id, request.id)
            XCTAssertNil(front.turn.shown, "it opened in two windows")
            for window in order { window.turn.request(nil) }
            XCTAssertNil(asker.turn.shown)
        }
    }

    func testTheFrontWindowShowsItWhenTheOneThatAskedIsGone() {
        let (asker, front, behind) = (Window(), Window(isInFront: true), Window())
        for closes in [false, true] {
            (asker.isOpen, asker.isOnScreen) = (true, true)
            let request = record(askedIn: asker)
            for window in [front, behind] { window.turn.request(request) }
            XCTAssertNil(front.turn.shown, "the window that asked can still show it")
            (asker.isOpen, asker.isOnScreen) = (!closes, false)
            for window in [behind, asker, front] { window.turn.request(request) }
            XCTAssertEqual(front.turn.shown?.id, request.id)
            XCTAssertNil(asker.turn.shown)
            XCTAssertNil(behind.turn.shown)
            for window in [front, behind, asker] { window.turn.request(nil) }
        }
    }

    /// An action's request and a picture's have no window.
    func testAMinimizedWindowTakesNoRequestUntilItIsBackOnScreen() {
        let window = Window(isInFront: true)
        window.isOnScreen = false
        let request = record()
        window.turn.request(request)
        XCTAssertNil(window.turn.shown, "it would wait unseen")
        XCTAssertFalse(CloudConsentTurn.isOpen(request.id), "and its time would not run")
        window.isOnScreen = true
        window.turn.request(request)
        XCTAssertEqual(window.turn.shown?.id, request.id)
    }

    /// The sheet stays where it opened, also when another window comes forward while the person reads it.
    func testAnOpenSheetStaysInItsWindow() {
        let (first, second) = (Window(isInFront: true), Window())
        let request = record()
        for window in [first, second] { window.turn.request(request) }
        first.turn.opened(request.id)
        (first.isInFront, second.isInFront) = (false, true)
        for window in [second, first] { window.turn.request(request) }
        XCTAssertEqual(first.turn.shown?.id, request.id)
        XCTAssertNil(second.turn.shown)
        XCTAssertTrue(CloudConsentTurn.isOpen(request.id))
        first.turn.closed()
    }
}
