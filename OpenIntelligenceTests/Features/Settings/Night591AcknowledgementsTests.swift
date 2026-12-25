//
//  Night591AcknowledgementsTests.swift
//  OpenIntelligenceTests
//
//  The bundled list behind About's Acknowledgements: every item has its license text, and the models and packages it
//  names are the ones in the repository (5.9.1).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591AcknowledgementsTests: XCTestCase {
    private func bundled() throws -> Acknowledgements {
        try XCTUnwrap(Acknowledgements.load(), "Acknowledgements.json isn't in the app or doesn't decode")
    }

    /// The repository's own copy of a file, or a skip where the tests run without the repository beside them.
    private func repositoryFile(_ path: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("\(path) isn't reachable") }
        return try String(contentsOf: file, encoding: .utf8)
    }

    func testEveryItemHasALicenseAndItsText() throws {
        let list = try bundled()
        let items = list.groups.flatMap(\.items)
        XCTAssertEqual(list.groups.map(\.title).count, 5)
        XCTAssertGreaterThan(items.count, 70)
        XCTAssertEqual(Set(items.map(\.name)).count, items.count, "a name twice")
        for item in items {
            XCTAssertFalse(item.license.isEmpty, item.name)
            XCTAssertEqual(URL(string: item.link)?.scheme, "https", "\(item.name): \(item.link)")
            XCTAssertTrue(URL(string: item.link)?.host()?.contains(".") == true, "\(item.name): \(item.link)")
            XCTAssertFalse(item.texts.isEmpty, item.name)
            for reference in item.texts {
                XCTAssertGreaterThan(list.texts[reference.text]?.count ?? 0, 100, "\(item.name): \(reference.text)")
            }
        }
        let used = Set(items.flatMap(\.texts).map(\.text))
        XCTAssertEqual(used, Set(list.texts.keys), "a text no item shows")
    }

    func testNoTextIsAWebPageOrAnError() throws {
        for (name, text) in try bundled().texts {
            XCTAssertFalse(text.contains("<div"), name)
            XCTAssertFalse(text.hasPrefix("404"), name)
        }
    }

    func testTheNoticesFileCountsTheSameRustPackages() throws {
        let rust = try bundled().groups.filter { $0.title.contains("Rust packages") }.flatMap(\.items)
        let notices = try repositoryFile("THIRD_PARTY_NOTICES.md")
        XCTAssertTrue(notices.contains("\n\(rust.count) packages, listed with their license texts in the app"), "\(rust.count)")
    }

    func testTheModelsAndPackagesAreTheRepositorys() throws {
        let list = try bundled()
        let notices = try repositoryFile("THIRD_PARTY_NOTICES.md")
        let models = try XCTUnwrap(list.groups.first { $0.title == "Models" })
        XCTAssertEqual(models.items.count, 2)
        for model in models.items {
            XCTAssertTrue(notices.contains(model.link), model.link)
            let revision = try XCTUnwrap(model.version?.components(separatedBy: " ").last)
            XCTAssertTrue(notices.contains(revision), "\(model.name) is at another revision")
        }
        let resolved = try repositoryFile(
            "OpenIntelligence.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        let packages = list.groups.flatMap(\.items)
        let identities = resolved.components(separatedBy: "\"identity\" : \"").dropFirst()
            .compactMap { $0.components(separatedBy: "\"").first }
        XCTAssertFalse(identities.isEmpty)
        for identity in identities {
            let item = try XCTUnwrap(packages.first { $0.name == identity }, "\(identity) isn't acknowledged")
            XCTAssertTrue(resolved.contains("\"version\" : \"\(item.version ?? "")\""), "\(identity) is at another version")
        }
    }
}
