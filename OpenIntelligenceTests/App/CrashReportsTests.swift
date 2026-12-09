//
//  CrashReportsTests.swift
//  OpenIntelligenceTests
//
//  Crash reports the person can send (5.7): a report is saved as a file of its own, offered once
//  however many windows ask, a crash delivered twice is kept once, the newest ten are kept, and the
//  email goes to the given address with the report's summary in it. The attached email's text (5.9)
//  says the report is attached; the mailto fallback's says where to share it from.
//  Not covered: Mail's compose sheet and the Mac's email service themselves, which need a device.
//  Not covered: MetricKit handing the app a crash diagnostic, which happens only on a device at the
//  launch after a crash.
//

import XCTest

#if canImport(MetricKit)
    import MetricKit
#endif

@testable import OpenIntelligence

final class CrashReportsTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrashReportsTests-\(UUID().uuidString)", isDirectory: true)
        suiteName = "CrashReportsTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testASavedReportIsOfferedOnceWithItsSummary() throws {
        let report = try CrashReports.save(
            ["summary": "OpenIntelligence 5.7 (486) on iOS 27.0.", "app": "OpenIntelligence 5.7 (486)"],
            endedAt: Date(timeIntervalSince1970: 1_790_000_000), in: folder, defaults: defaults)

        XCTAssertEqual(CrashReports.pending(in: folder, defaults: defaults), report)
        XCTAssertEqual(CrashReports.summary(of: report), "OpenIntelligence 5.7 (486) on iOS 27.0.")
        CrashReports.markOffered(defaults: defaults)
        XCTAssertNil(CrashReports.pending(in: folder, defaults: defaults), "a report is offered once")
        XCTAssertEqual(CrashReports.all(in: folder), [report], "an offered report stays in Settings, About")
    }

    func testTheSameCrashDeliveredTwiceIsKeptAndOfferedOnce() throws {
        let fields: [String: Any] = ["summary": "It ended with: badAccess, signal 11.", "app": "OpenIntelligence 5.7 (486)"]
        let first = try CrashReports.save(
            fields, endedAt: Date(timeIntervalSince1970: 1_790_000_000), in: folder, defaults: defaults)
        XCTAssertEqual(CrashReports.takePending(in: folder, defaults: defaults), first)
        XCTAssertNil(CrashReports.takePending(in: folder, defaults: defaults), "a second window gets nothing")

        let again = try CrashReports.save(
            fields, endedAt: Date(timeIntervalSince1970: 1_790_000_000), in: folder, defaults: defaults)
        XCTAssertEqual(again, first)
        XCTAssertEqual(CrashReports.all(in: folder).count, 1)
        XCTAssertNil(CrashReports.pending(in: folder, defaults: defaults), "the same crash is not offered again")
    }

    func testOnlyTheNewestTenAreKept() throws {
        var saved: [URL] = []
        for minute in 0..<12 {
            saved.append(
                try CrashReports.save(
                    ["summary": "report \(minute)"], endedAt: Date(timeIntervalSince1970: 1_790_000_000 + Double(minute) * 60),
                    in: folder, defaults: defaults))
        }
        let kept = CrashReports.all(in: folder)
        XCTAssertEqual(kept.count, 10)
        XCTAssertEqual(kept.first, saved.last, "newest first")
        XCTAssertFalse(kept.contains(saved[0]))
        XCTAssertFalse(kept.contains(saved[1]))
        XCTAssertEqual(CrashReports.pending(in: folder, defaults: defaults), saved.last)
    }

    func testTheEmailGoesToTheGivenAddressWithTheSummary() throws {
        let report = try CrashReports.save(
            ["summary": "It ended with: badAccess, signal 11."], endedAt: Date(timeIntervalSince1970: 1_790_000_000),
            in: folder, defaults: defaults)
        let mail = CrashReports.mailURL(for: report, to: "support@example.com")
        let components = try XCTUnwrap(URLComponents(url: mail, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "mailto")
        XCTAssertEqual(components.path, "support@example.com")
        let body = try XCTUnwrap(components.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertTrue(body.hasPrefix("It ended with: badAccess, signal 11."), body)
        let subject = try XCTUnwrap(components.queryItems?.first { $0.name == "subject" }?.value)
        XCTAssertTrue(subject.contains(report.deletingPathExtension().lastPathComponent), subject)
    }

    func testTheAttachedEmailSaysTheReportIsAttachedAndTheLinkSaysWhereItIs() throws {
        let report = try CrashReports.save(
            ["summary": "It ended with: abnormal, signal 6."], endedAt: Date(timeIntervalSince1970: 1_790_000_000),
            in: folder, defaults: defaults)
        XCTAssertEqual(
            CrashReports.mailSubject(for: report),
            "[OpenIntelligence Crash Report] \(report.deletingPathExtension().lastPathComponent)")
        let attached = CrashReports.mailBody(for: report, attached: true)
        XCTAssertTrue(attached.hasPrefix("It ended with: abnormal, signal 6."))
        XCTAssertTrue(attached.contains("The whole report is attached."))
        XCTAssertFalse(attached.contains("Share the Last Crash Report"))
        let linked = CrashReports.mailBody(for: report, attached: false)
        XCTAssertTrue(linked.contains("Share the Last Crash Report"))
        XCTAssertFalse(linked.contains("is attached"))
    }

    /// A crash's call stack tree is per thread: the root frame is where the thread was running, its subframes are its
    /// callers. The summary lists from the root, the shape of a report saved on the owner's Mac on 2026-11-19 (5.9).
    func testACrashSummaryListsWhereTheThreadStoppedFirst() throws {
        guard #available(iOS 27.0, macOS 27.0, *) else { throw XCTSkip("MetricKit's CallStackTree is iOS 27 and macOS 27") }
        let json = """
            {"binaryInfo": [{"name": "Running", "uuid": "11111111-1111-1111-1111-111111111111"},
                            {"name": "Caller", "uuid": "22222222-2222-2222-2222-222222222222"},
                            {"name": "dyld", "uuid": "33333333-3333-3333-3333-333333333333"}],
             "callStackPerThread": true,
             "callStackThreads": [{"threadAttributed": true, "rootFrames": [
               {"binaryUUID": "11111111-1111-1111-1111-111111111111", "offsetIntoBinaryTextSegment": 100, "sampleCount": 1, "subFrames": [
                 {"binaryUUID": "22222222-2222-2222-2222-222222222222", "offsetIntoBinaryTextSegment": 200, "sampleCount": 1, "subFrames": [
                   {"binaryUUID": "33333333-3333-3333-3333-333333333333", "offsetIntoBinaryTextSegment": 300, "sampleCount": 1, "subFrames": []}]}]}]}]}
            """
        let tree = try JSONDecoder().decode(MetricKit.CallStackTree.self, from: Data(json.utf8))
        XCTAssertEqual(MetricDiagnostics.extractTopFrames(from: tree, limit: 2), ["Running + 100", "Caller + 200"])
    }
}
