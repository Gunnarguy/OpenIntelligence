//
//  RoundTwoVisualsIconSuggestionTests.swift
//  OpenIntelligenceTests
//
//  The icons offered under "Suggested for your content" can all be drawn, and a library's subject is read from whole
//  words (2026-12-24): "Annual Report.pdf" was offered ships, for the "port" in "Report".
//

import XCTest

#if canImport(UIKit)
    import UIKit
#else
    import AppKit
#endif

@testable import OpenIntelligence

@MainActor
final class RoundTwoVisualsIconSuggestionTests: XCTestCase {

    private func isDrawn(_ name: String) -> Bool {
        #if canImport(UIKit)
            UIImage(systemName: name) != nil
        #else
            NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #endif
    }

    private func subject(_ names: String...) -> LibraryIconSuggestionService.ContentDomain {
        LibraryIconSuggestionService.detectDomain(documentNames: names)
    }

    func testEverySuggestedIconCanBeDrawn() {
        for domain in LibraryIconSuggestionService.ContentDomain.allCases {
            XCTAssertGreaterThanOrEqual(domain.suggestedIcons.count, 6, "\(domain): the picker shows six")
            XCTAssertEqual(Set(domain.suggestedIcons).count, domain.suggestedIcons.count, "\(domain): one tile each")
            XCTAssertEqual(domain.suggestedIcons.filter { !isDrawn($0) }, [], "\(domain)")
        }
    }

    func testAWordInsideAnotherIsNotASubject() {
        XCTAssertEqual(subject("Annual Report.pdf"), .general)
        XCTAssertEqual(subject("Birth Certificate.pdf"), .general)
        XCTAssertEqual(subject("Card statement.pdf"), .general)
    }

    func testAPluralIsNotMadeIntoAnotherWord() {
        XCTAssertEqual(subject("CARES Act summary.pdf"), .general, "not the plural of car")
        XCTAssertEqual(subject("Tortes.pdf"), .general, "not the plural of tort")
        XCTAssertEqual(subject("Cars.pdf"), .automotive)
        XCTAssertEqual(subject("Taxes 2024.pdf"), .financial)
        XCTAssertEqual(subject("Side dishes.pdf"), .cooking)
    }

    func testAWordItsPluralAndAPhraseAreASubject() {
        XCTAssertEqual(subject("Recipes.pdf"), .cooking)
        XCTAssertEqual(subject("My cats.pdf"), .pets)
        XCTAssertEqual(subject("companies_2024.pdf"), .business)
        XCTAssertEqual(subject("TaxReturn2024.pdf"), .financial)
        XCTAssertEqual(subject("Coast Guard manual.pdf"), .maritime)
        XCTAssertEqual(subject("Kitchen menu.pdf", "Annual Report.pdf"), .cooking)
    }
}
