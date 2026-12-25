//
//  AppDefects59Tests.swift
//  OpenIntelligenceTests
//
//  Defects of 5.9 in the app's own layer, found by reading it on 2026-12-24: the rating request after an update, the
//  import's card on the Lock Screen, pages scanned from the Lock Screen, what a deleted library left in the defaults,
//  the switches in Settings, and the tour on a Mac.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class AppDefects59Tests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "AppDefects59Tests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: - The rating request

    /// The count went on across versions, so the first answer after an update could ask, a refusal included.
    func testFinishedAnswersAreCountedForEachVersion() {
        XCTAssertEqual(ReviewPromptService.finishedAnswers(stored: 0, countedIn: nil, currentVersion: "6.0"), 1)
        XCTAssertEqual(ReviewPromptService.finishedAnswers(stored: 40, countedIn: "5.9", currentVersion: "6.0"), 1)
        XCTAssertEqual(ReviewPromptService.finishedAnswers(stored: 40, countedIn: nil, currentVersion: "6.0"), 1)
        XCTAssertEqual(ReviewPromptService.finishedAnswers(stored: 2, countedIn: "6.0", currentVersion: "6.0"), 3)
    }

    func testTheFirstUnverifiedAnswerAfterAnUpdate_doesNotAsk_andTheThirdDoes() {
        var stored = 40
        var countedIn: String? = "5.9"
        var asked: [Bool] = []
        for _ in 1...3 {
            stored = ReviewPromptService.finishedAnswers(stored: stored, countedIn: countedIn, currentVersion: "6.0")
            countedIn = "6.0"
            asked.append(
                ReviewPromptService.shouldAsk(
                    thisAnswerIsVerified: false, verifiedAnswers: 12, finishedAnswers: stored, lastAskedVersion: "5.9",
                    currentVersion: "6.0", daysSinceLastAsk: 30, isTesting: false))
        }
        XCTAssertEqual(asked, [false, false, true])
    }

    // MARK: - The import's Live Activity

    func testACancelledImport_isNotCalledComplete() {
        let one = ImportLiveActivityRule.ending(completed: 0, failed: 0, cancelled: 1)
        XCTAssertEqual(one.stage, "Cancelled")
        XCTAssertEqual(one.headline, "Import cancelled")
        XCTAssertEqual(one.summary, "Nothing was added")
        XCTAssertEqual(ImportLiveActivityRule.ending(completed: 0, failed: 0, cancelled: 2).headline, "Import cancelled")
    }

    func testAnImportThatFinished_saysWhatItAdded() {
        XCTAssertEqual(ImportLiveActivityRule.ending(completed: 1, failed: 0, cancelled: 0).headline, "Import complete")
        XCTAssertEqual(ImportLiveActivityRule.ending(completed: 3, failed: 0, cancelled: 0).headline, "3 documents ready")
        XCTAssertEqual(ImportLiveActivityRule.ending(completed: 1, failed: 0, cancelled: 2).headline, "1 document ready")
        let mixed = ImportLiveActivityRule.ending(completed: 2, failed: 1, cancelled: 1)
        XCTAssertEqual(mixed.stage, "Finished with issues")
        XCTAssertEqual(mixed.headline, "2 imported, 1 failed")
    }

    /// The two limits only: progress too small to show may send the card again well before it counts as out of date.
    /// Nothing sends it while a step reports no progress.
    func testAnUnchangedCard_mayBeSentAgain_wellBeforeItGoesOutOfDate() {
        XCTAssertLessThan(ImportLiveActivityRule.resendAfter * 2, ImportLiveActivityRule.outOfDateAfter)
    }

    // MARK: - A clicked notification on a Mac

    /// A window opened for the click reads the click's destination first and the link that opened it second, so the link
    /// has to name the same screen: with Chat for every one, a finished import's window ended on Chat.
    func testAWindowOpenedForANotification_startsOnTheScreenTheClickGoesTo() {
        typealias Policy = CompletionNotificationPolicy
        func opened(for event: Policy.Event) -> AppDestination? {
            Policy.content(for: event, isEnabled: true, appIsActive: false).flatMap {
                AppLink.destination(for: AppLink.url(for: Policy.openingScreen(for: $0.destination)))
            }
        }
        XCTAssertEqual(opened(for: .importFinished(success: true)), .documents)
        XCTAssertEqual(opened(for: .importFinished(success: false)), .documents, "the import queue is on Documents")
        XCTAssertEqual(opened(for: .answerFinished(success: true, duration: 60)), .chat)
        XCTAssertEqual(opened(for: .answerFinished(success: false, duration: 60)), .chat)
    }

    #if os(macOS)
        // MARK: - Go > Atlas and Go > Database with no main window open

        func testAnAreaWithNoLinkOfItsOwn_isReadBackFromTheAddressThatOpensAWindowForIt() throws {
            for area in [ContentView.Tab.visualizations, .database] {
                let link = try XCTUnwrap(MacShellCommands.link(for: area))
                XCTAssertEqual(MacShellCommands.area(for: link), area)
                XCTAssertNil(AppLink.destination(for: link), "one of the app's own links would be routed instead")
            }
            for area in [ContentView.Tab.chat, .documents, .settings] {
                XCTAssertNil(MacShellCommands.link(for: area))
            }
            XCTAssertNil(MacShellCommands.area(for: AppLink.url(for: .documents)))
            let page = try XCTUnwrap(URL(string: "https://atlas"))
            XCTAssertNil(MacShellCommands.area(for: page))
        }
    #endif

    // MARK: - Pages scanned from the Lock Screen

    /// A page that couldn't be copied was put down to the plan, on a plan with no limit too.
    func testAPageThatCouldNotBeCopied_isNotBlamedOnThePlan() throws {
        let failed = ContentView.lockScreenPagesMessage(waiting: 1, stored: 0, room: 1_000)
        XCTAssertEqual(failed.title, "Lock Screen Pages Not Added")
        let text = try XCTUnwrap(failed.failures.first)
        XCTAssertFalse(text.contains("plan"), text)
        XCTAssertTrue(text.contains("storage"), text)
    }

    func testPagesOverThePlansLimit_stillSaySo() throws {
        for (stored, room) in [(0, 0), (2, 2)] {
            let message = ContentView.lockScreenPagesMessage(waiting: 3, stored: stored, room: room)
            XCTAssertEqual(message.title, "Waiting for Room in Your Plan")
            XCTAssertEqual(message.addedSome, stored > 0)
            XCTAssertTrue(try XCTUnwrap(message.failures.first).contains("3 pages"))
        }
    }

    // MARK: - What a deleted library leaves

    func testDeletingALibrary_forgetsItsSettings_andKeepsTheOthers() {
        let gone = UUID()
        let kept = UUID()
        for id in [gone, kept] {
            defaults.set(500, forKey: "viz.sampleLimit.\(id.uuidString)")
            _ = StoredVectorModelCheck.repairAction(
                failing: [], library: id, revision: "r1", repairsSuppressed: false, defaults: defaults)
            EmbeddingModelRecord.record("r1", for: id, defaults: defaults)
        }
        XCTAssertFalse(StoredVectorModelCheck.checkIsDue(library: gone, revision: "r1", defaults: defaults))

        ContainerService.forgetSettings(ofDeletedLibrary: gone, defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "viz.sampleLimit.\(gone.uuidString)"))
        XCTAssertTrue(StoredVectorModelCheck.checkIsDue(library: gone, revision: "r1", defaults: defaults))
        XCTAssertNil(EmbeddingModelRecord.recorded(for: gone, defaults: defaults))
        XCTAssertEqual(defaults.integer(forKey: "viz.sampleLimit.\(kept.uuidString)"), 500)
        XCTAssertFalse(StoredVectorModelCheck.checkIsDue(library: kept, revision: "r1", defaults: defaults))
        XCTAssertEqual(EmbeddingModelRecord.recorded(for: kept, defaults: defaults), "r1")
    }

    // MARK: - The switches in Settings

    func testEntriesLeftInSpotlight_areRemovedOnce_andOnlyWhileTheSwitchIsOff() {
        XCTAssertFalse(SpotlightIndexService.shouldRemoveEntriesLeftBehind(in: defaults), "on until it is turned off")
        defaults.set(true, forKey: "enableSpotlightIndexing")
        XCTAssertFalse(SpotlightIndexService.shouldRemoveEntriesLeftBehind(in: defaults))
        defaults.set(false, forKey: "enableSpotlightIndexing")
        XCTAssertTrue(SpotlightIndexService.shouldRemoveEntriesLeftBehind(in: defaults))
        defaults.set(true, forKey: SpotlightIndexService.leftBehindKey)
        XCTAssertFalse(SpotlightIndexService.shouldRemoveEntriesLeftBehind(in: defaults))
    }

    #if os(iOS)
        func testBackgroundMaintenance_followsItsSwitch() {
            XCTAssertTrue(BackgroundTaskService.maintenanceIsOn(in: defaults))
            defaults.set(false, forKey: "enableBackgroundMaintenance")
            XCTAssertFalse(BackgroundTaskService.maintenanceIsOn(in: defaults))
            defaults.set(true, forKey: "enableBackgroundMaintenance")
            XCTAssertTrue(BackgroundTaskService.maintenanceIsOn(in: defaults))
        }
    #endif

    // MARK: - An answer being written keeps the Mac app open

    func testAnAnswerCountsAsRunning_untilItEndsOrIsTooOld() {
        let now = Date()
        XCTAssertFalse(AppStateReporting.answerIsRunning(began: [], now: now))
        XCTAssertTrue(AppStateReporting.answerIsRunning(began: [now.addingTimeInterval(-60)], now: now))
        let lost = now.addingTimeInterval(-AppStateReporting.longestAnswer - 1)
        XCTAssertFalse(
            AppStateReporting.answerIsRunning(began: [lost], now: now), "an end that never came can't keep the app open")
        XCTAssertTrue(AppStateReporting.answerIsRunning(began: [lost, now], now: now))
    }

    // MARK: - The tour on a Mac

    /// A group shows its first eligible tip, so one whose control the Mac doesn't draw held back every tip after it.
    func testStepsWithNoControlOnTheMac_areMarked_andTheMacsOwnAreNot() {
        for step in [TourStep.aiHub, .libraryPills, .sidebar, .addDocument, .documentMenu, .siri, .xray] {
            XCTAssertTrue(step.isMissingOnMac, step.rawValue)
        }
        for step in [TourStep.keyboard, .menuBar, .attach, .dictation, .moreMenu, .technicalDetails, .composer, .citation] {
            XCTAssertFalse(step.isMissingOnMac, step.rawValue)
        }
    }
}
