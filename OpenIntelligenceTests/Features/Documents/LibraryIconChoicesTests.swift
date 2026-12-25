//
//  LibraryIconChoicesTests.swift
//  OpenIntelligenceTests
//
//  Every icon the library icon picker offers is one the system can draw. Through 5.9 it offered "microscope", which is
//  not an SF Symbol, so that choice was blank (2026-12-24).
//

import XCTest

#if canImport(UIKit)
    import UIKit
#else
    import AppKit
#endif

@testable import OpenIntelligence

@MainActor
final class LibraryIconChoicesTests: XCTestCase {

    private func isDrawn(_ name: String) -> Bool {
        #if canImport(UIKit)
            UIImage(systemName: name) != nil
        #else
            NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #endif
    }

    func testEveryOfferedIconCanBeDrawn() {
        let offered = SFSymbolPicker.SymbolCategory.allCases.flatMap { $0.symbols }
        XCTAssertFalse(offered.isEmpty)
        XCTAssertEqual(offered.filter { !isDrawn($0) }, [])
    }

    /// The check itself can fail.
    func testANameThatIsNoSymbolIsNotDrawn() {
        XCTAssertFalse(isDrawn("microscope"))
    }
}
