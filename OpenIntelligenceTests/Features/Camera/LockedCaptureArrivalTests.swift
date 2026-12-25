//
//  LockedCaptureArrivalTests.swift
//  OpenIntelligenceTests
//
//  Which Lock Screen folders are news when the system first lists them (2026-12-24). A page handed over between the app's
//  own read of the list and that first update waited for the next time the app was opened. Not covered: the updates
//  themselves, which need the Lock Screen camera.
//

import XCTest

@testable import OpenIntelligence

final class LockedCaptureArrivalTests: XCTestCase {
    private let first = URL(fileURLWithPath: "/tmp/sessions/first", isDirectory: true)
    private let second = URL(fileURLWithPath: "/tmp/sessions/second", isDirectory: true)

    func testAFolderTheLastRunHadNotReadIsNew() {
        XCTAssertTrue(LockedCaptureImport.holdsANewFolder([first, second], since: [first.standardizedFileURL.path]))
    }

    /// Pages that wait for room in the plan are not news: taken again at once, more would leave the camera than fit.
    func testFoldersAlreadyReadAreNot() {
        let read: Set<String> = [first.standardizedFileURL.path, second.standardizedFileURL.path]
        XCTAssertFalse(LockedCaptureImport.holdsANewFolder([first, second], since: read))
        XCTAssertFalse(
            LockedCaptureImport.holdsANewFolder([URL(fileURLWithPath: "/tmp/sessions/first", isDirectory: false)], since: read))
        XCTAssertFalse(LockedCaptureImport.holdsANewFolder([], since: []))
    }

    /// Before the first run there is nothing to compare with, and that run reads every folder.
    func testNothingIsNewBeforeTheFirstRun() {
        XCTAssertFalse(LockedCaptureImport.holdsANewFolder([first], since: nil))
    }
}
