//
//  Night591SpotlightTapUITests.swift
//  OpenIntelligenceUITests
//
//  What a tap on a document in the Home Screen's search does. On 2026-10-20, in the iOS 27.0 Simulator, the Top Hit and
//  the document's own row showed a "Question" prompt, or nothing, and the app didn't open, while a passage opened its
//  document. From 5.9.1 the document's entry carries no app item, as a passage's doesn't, and these check that the tap
//  opens the document and starts nothing.
//
//  They take a few minutes and drive the Home Screen, so they are skipped unless OI_SPOTLIGHT_TAP is set
//  (TEST_RUNNER_OI_SPOTLIGHT_TAP=1 for xcodebuild).
//
//  They say what the Simulator does with a new entry. Not covered: an iPhone, whose Spotlight can differ, the Siri
//  suggestions there, and an entry an earlier version made.
//

import AppIntentsTesting
import XCTest

final class Night591SpotlightTapUITests: XCTestCase {
    private static let bundleIdentifier = "Gunndamental.OpenIntelligence"
    private static let notePrefix = "UITest spotlight tap"

    private var definitions: IntentDefinitions!

    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["OI_SPOTLIGHT_TAP"] != nil, "set OI_SPOTLIGHT_TAP to try the tap")
        await MainActor.run { Self.launchTheApp() }
        definitions = IntentDefinitions(bundleIdentifier: Self.bundleIdentifier)
        try await removeNotes()
    }

    override func tearDown() async throws {
        guard definitions != nil else { return }
        await MainActor.run { Self.launchTheApp() }
        try await removeNotes()
    }

    func testATapOpensTheDocumentWithTheAppClosed() async throws {
        try await assertEachRowOpensTheDocument(appIsClosed: true)
    }

    func testATapOpensTheDocumentWithTheAppInTheBackground() async throws {
        try await assertEachRowOpensTheDocument(appIsClosed: false)
    }

    // MARK: - Steps

    @MainActor
    private static func launchTheApp() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "YES", "--uitest-stand-in-model"]
        app.launchEnvironment["UITEST_STAND_IN_ANSWER"] = "A stand-in answer."
        app.launch()
    }

    private func removeNotes() async throws {
        try await definitions.intents["UITestRemoveDocumentsIntent"].makeIntent(namePrefix: Self.notePrefix).run()
    }

    /// Adds a note and waits, at most two minutes, until its import has ended, so nothing of the test's own is running
    /// when the row is tapped.
    private func addNote() async throws -> String {
        let name = "\(Self.notePrefix) \(UUID().uuidString.prefix(8))"
        _ = try await definitions.intents["AddToLibraryIntent"]
            .makeIntent(text: "The spare key for the harbor shed hangs behind the door.", name: name)
            .run()
        let documents = definitions.entities["OIDocumentEntity"]
        for _ in 0..<120 {
            if let note = try? await documents.entities(matching: name).first,
                let passages: Int = try? note.totalChunks, passages > 0
            {
                return name
            }
            try await Task.sleep(for: .seconds(1))
        }
        XCTFail("the note was not imported within two minutes")
        throw CancellationError()
    }

    /// Taps the rows listed under the note's name, one search each, until the document's own has been tapped. Its passage
    /// has the same title, so the app's journal says which one a tap was.
    private func assertEachRowOpensTheDocument(appIsClosed: Bool) async throws {
        let name = try await addNote()
        var tapped: [String] = []
        for index in 0..<4 where !tapped.contains("document") {
            await MainActor.run {
                if appIsClosed { XCUIApplication().terminate() } else { Self.launchTheApp() }
            }
            let rows = try await HomeScreenSearch.rowsListed(for: name)
            if index == 0 {
                await keepTheSearch()
                XCTAssertGreaterThan(rows, 0, "the Home Screen's search didn't list the note within three minutes")
            }
            guard index < rows else { break }

            let before = Date()
            let outcome = try await tapRow(index, named: name)
            let events = Self.journal(since: before)
            let kind = events?.first { $0.name == "spotlight.open" }?.fields["kind"] as? String ?? "unknown"
            let started = (events ?? []).map { $0.name }.filter { Self.isWorkOfItsOwn($0) }
            print(
                "SPOTLIGHT-TAP app \(appIsClosed ? "closed" : "in the background"), row \(index + 1) of \(rows) (\(kind)): "
                    + "app in front \(outcome.opened), document shown \(outcome.shown), started \(started)")
            XCTAssertTrue(outcome.opened, "row \(index + 1) didn't open the app")
            XCTAssertTrue(outcome.shown, "row \(index + 1) opened the app, which didn't show the document")
            XCTAssertNil(outcome.importWords, "the app shows an import after the tap")
            XCTAssertNotNil(events, "the app's journal wasn't found, so what the tap started isn't known")
            XCTAssertEqual(started, [], "the tap started something")
            tapped.append(kind)
        }
        XCTAssertTrue(tapped.contains("document"), "the document's own row wasn't among those tapped: \(tapped)")
    }

    /// Taps a row of the search on screen and gives the app 8 seconds: it checks its library 3 seconds after a launch.
    @MainActor
    private func tapRow(
        _ index: Int, named name: String
    ) async throws -> (opened: Bool, shown: Bool, importWords: String?) {
        let app = XCUIApplication()
        HomeScreenSearch.rows(named: name).element(boundBy: index).tap()
        let opened = app.wait(for: .runningForeground, timeout: 20)
        // The document's page. The list of documents shows the name too.
        let shown =
            opened && app.navigationBars["Document Intelligence"].waitForExistence(timeout: 20)
            && Self.element(of: app, labelled: "label CONTAINS %@", name).exists
        try await Task.sleep(for: .seconds(8))
        let importWords = [
            "Processing files", "Rebuilding a library", "Resume interrupted import?", "Importing documents",
            "Try the import again?",
        ].first { Self.element(of: app, labelled: "label == %@", $0).exists }
        keep(opened ? app : HomeScreenSearch.spotlight, "after the tap on row \(index + 1)")
        return (opened, shown, importWords)
    }

    @MainActor
    private static func element(of app: XCUIApplication, labelled format: String, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format, text)).firstMatch
    }

    /// An import, a rebuild, its card, or an action other than the one that opens a document.
    private static func isWorkOfItsOwn(_ event: String) -> Bool {
        ["import.enqueue", "rebuild.start", "liveactivity.import.start"].contains(event)
            || event.hasPrefix("intent.") && event != "intent.OpenDocumentIntent"
    }

    /// What the app recorded since `date` in the journal a development build keeps. Every app of a Simulator has its
    /// folder beside this one's. Nil when there is none to read, as on an iPhone.
    private static func journal(since date: Date) -> [(name: String, fields: [String: Any])]? {
        let apps =
            ProcessInfo.processInfo.environment["OI_SIM_APPS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).deletingLastPathComponent()
        let folders = (try? FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? []
        let journals = folders.compactMap { folder -> (url: URL, changed: Date)? in
            let url = folder.appendingPathComponent("Documents/verification_events.jsonl")
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return (attributes?[.modificationDate] as? Date).map { (url, $0) }
        }
        guard let newest = journals.max(by: { $0.changed < $1.changed }),
            let text = try? String(contentsOf: newest.url, encoding: .utf8)
        else { return nil }
        // The journal's own format, in which two times compare as text.
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let since = format.string(from: date)
        return text.split(separator: "\n").compactMap { line in
            guard let event = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                let time = event["t"] as? String, time >= since, let name = event["e"] as? String
            else { return nil }
            return (name, event["f"] as? [String: Any] ?? [:])
        }
    }

    @MainActor
    private func keepTheSearch() {
        keep(HomeScreenSearch.spotlight, "search")
    }

    /// Keeps a picture and the list of what is on screen, which names the search's rows if a later iOS renames them.
    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        let elements = XCTAttachment(string: app.debugDescription)
        for (attachment, title) in [(screenshot, name), (elements, "\(name), elements")] {
            attachment.name = title
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

/// The search a swipe down on the Home Screen opens.
@MainActor
enum HomeScreenSearch {
    static var spotlight: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.Spotlight") }
    private static var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    /// The results whose label holds `name`, without the app's shortcuts for it ("Summarize ...", "Ask about ..."), which
    /// are there to start something.
    static func rows(named name: String) -> XCUIElementQuery {
        spotlight.cells.matching(
            NSPredicate(
                format: "identifier CONTAINS 'ResultCell' AND label CONTAINS %@ "
                    + "AND NOT (label CONTAINS[c] 'summarize' OR label CONTAINS[c] 'ask ')", name))
    }

    /// Searches for `name` until a result is listed, for at most three minutes, and returns how many are. The search is
    /// left open. The last two characters aren't typed, so a row that only repeats what was typed doesn't count.
    static func rowsListed(for name: String) async throws -> Int {
        let end = Date().addingTimeInterval(180)
        repeat {
            try await type(String(name.dropLast(2)))
            if rows(named: name).firstMatch.waitForExistence(timeout: 15) {
                // The list goes on moving while results come in.
                try await Task.sleep(for: .seconds(3))
                return rows(named: name).count
            }
        } while Date() < end
        return 0
    }

    private static func type(_ text: String) async throws {
        // The first press leaves an app or closes an open search, and the second goes to the first page.
        for _ in 0..<2 {
            XCUIDevice.shared.press(.home)
            try await Task.sleep(for: .seconds(2))
        }
        springboard.swipeDown(velocity: .slow)
        try await Task.sleep(for: .seconds(2))
        let fields = [spotlight, springboard].flatMap { [$0.searchFields.firstMatch, $0.textFields.firstMatch] }
        guard let field = fields.first(where: { $0.exists }) else {
            throw XCTSkip("the Home Screen showed no search field")
        }
        // The last search can still be in it.
        for clear in [spotlight, springboard].map({ $0.buttons["Clear text"].firstMatch }) where clear.exists {
            clear.tap()
            break
        }
        field.typeText(text)
    }
}
