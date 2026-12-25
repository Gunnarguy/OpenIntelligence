//
//  Night591ProjectFileTests.swift
//  OpenIntelligenceTests
//
//  What the Mac app may do with a file the person picks, and the version (5.9.1), read from the project's own files.
//  Skipped where the checkout isn't on the machine that runs the tests. What a signed Mac app holds is read with
//  `codesign -d --entitlements -`.
//

import XCTest

final class Night591ProjectFileTests: XCTestCase {
    private func text(_ path: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw XCTSkip("\(path) isn't on this machine.")
        }
        return try String(contentsOf: file, encoding: .utf8)
    }

    private struct FileAccess: Decodable {
        let readWrite: Bool?
        let readOnly: Bool?

        enum CodingKeys: String, CodingKey {
            case readWrite = "com.apple.security.files.user-selected.read-write"
            case readOnly = "com.apple.security.files.user-selected.read-only"
        }
    }

    /// The values a build setting has in the project file, one for each configuration that sets it.
    private func values(of setting: String) throws -> [String] {
        try text("OpenIntelligence.xcodeproj/project.pbxproj").components(separatedBy: .newlines).compactMap {
            let line = $0.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(setting + " = "), line.hasSuffix(";") else { return nil }
            return String(line.dropFirst(setting.count + 3).dropLast())
        }
    }

    /// Through 5.9 the Mac app could only read a file the person picked, so Export Conversation saved nothing. Xcode adds
    /// the setting's entitlement to the file's when it signs, so the two have to agree.
    func testTheMacAppMayWriteAFileThePersonPicks() throws {
        let entitlements = try PropertyListDecoder().decode(
            FileAccess.self, from: Data(try text("OpenIntelligence/OpenIntelligence.entitlements").utf8))
        XCTAssertEqual(entitlements.readWrite, true)
        XCTAssertNil(entitlements.readOnly)

        XCTAssertEqual(Set(try values(of: "ENABLE_USER_SELECTED_FILES")), ["readwrite"])
    }

    /// The app and its extensions are one version, in Debug and Release.
    func testEveryTargetHasTheSameVersion() throws {
        let versions = try values(of: "MARKETING_VERSION")
        XCTAssertFalse(versions.isEmpty)
        XCTAssertEqual(Set(versions).count, 1, "\(Set(versions).sorted())")
    }
}
