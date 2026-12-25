//
//  Night591SyncStepsTests.swift
//  OpenIntelligenceTests
//
//  iCloud Sync as the app starts it (5.9.1): a plan that ends and comes back, moving a library off iCloud, adding the
//  libraries iCloud has, the question a first sync asks, and what a person reads of each. `Night591SyncTestCase` gives
//  the service two folders of its own, and everything after that is the app's own code. Not covered: StoreKit, iCloud's
//  timing, the look for libraries at launch, which needs an iCloud account, and an Add that fails after it added them.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591SyncStepsTests: Night591SyncTestCase {
    private func setTier(_ tier: WorkspaceTier, on device: Device) {
        device.defaults.set(tier.rawValue, forKey: "entitlement.activeTier")
    }

    private func modes(on device: Device) -> [String: LibrarySyncMode] {
        Dictionary(libraries(on: device.root).map { ($0.name, $0.syncMode) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Has the plan ended?

    func testOneEmptyAnswerIsNoEndAndASecondLaunchOrARefundIs() throws {
        let defaults = try device("phone").defaults
        func end() -> WorkspaceSyncService.PlanEnd { WorkspaceSyncService.planEnd(defaults: defaults) }

        XCTAssertFalse(WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "1", defaults: defaults))
        XCTAssertFalse(WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "1", defaults: defaults))
        XCTAssertEqual(end(), .unconfirmed)
        XCTAssertTrue(WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "2", defaults: defaults))
        XCTAssertEqual(end(), .notShownTwice)

        WorkspaceSyncService.notePlanAnswer(hasPlan: true, launch: "3", defaults: defaults)
        XCTAssertEqual(end(), .unconfirmed)
        WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "4", defaults: defaults)
        XCTAssertEqual(end(), .unconfirmed, "the plan was shown in between")
        XCTAssertTrue(WorkspaceSyncService.notePlanAnswer(hasPlan: false, endIsProven: true, launch: "4", defaults: defaults))
        XCTAssertEqual(end(), .ended)
    }

    /// The note of the old phone's launch comes with its backup.
    func testTheFirstLaunchOfAPhoneRestoredFromABackupIsNotTheSecond() throws {
        let defaults = try device("phone").defaults
        WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "1", device: "old", defaults: defaults)
        XCTAssertFalse(WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "2", device: "new", defaults: defaults))
        XCTAssertEqual(WorkspaceSyncService.planEnd(defaults: defaults), .unconfirmed)
        XCTAssertTrue(WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "3", device: "new", defaults: defaults))
        XCTAssertEqual(WorkspaceSyncService.planEnd(defaults: defaults), .notShownTwice)
    }

    /// Any purchase that had ever run out proved the end, also with another one good: Monthly before a switch to Annual.
    /// So did a date that passed while the device was offline.
    func testOnlyARefundWithNothingElseGoodProvesTheEnd() {
        let now = Date()
        func purchase(refunded: Bool = false, expires: TimeInterval?, daysAgo: Double = 30) -> EntitlementStore.PlanPurchase {
            EntitlementStore.PlanPurchase(
                isRefunded: refunded, expires: expires.map(now.addingTimeInterval),
                purchased: now.addingTimeInterval(-daysAgo * 86_400))
        }
        let ranOut = purchase(expires: -60)
        let good = purchase(expires: 60)
        let lifetime = purchase(expires: nil)
        let refunded = purchase(refunded: true, expires: 60, daysAgo: 10)
        let refundedLastYear = purchase(refunded: true, expires: -300 * 86_400, daysAgo: 330)
        func isProven(_ purchases: [EntitlementStore.PlanPurchase]) -> Bool? {
            EntitlementStore.planEndIsProven(by: purchases, now: now)
        }

        XCTAssertNil(isProven([ranOut, good]), "the empty answer counts")
        XCTAssertNil(isProven([refunded, good]))
        XCTAssertNil(isProven([refunded, lifetime]))
        XCTAssertEqual(isProven([ranOut]), false, "it takes a second launch")
        XCTAssertEqual(isProven([]), false)
        XCTAssertEqual(isProven([refunded]), true)
        XCTAssertEqual(isProven([refunded, ranOut]), true)
        // Monthly was refunded, Annual came after it, and its renewal is late.
        XCTAssertEqual(isProven([refundedLastYear, ranOut]), false, "an old refund ends the plan bought since")
    }

    /// A refund of one product took the plan until the next launch, whatever else was good.
    func testARefundLeavesThePlanAnotherPurchaseGives() {
        func tier(_ product: BillingProduct, _ active: WorkspaceTier, _ stillGood: [WorkspaceTier]) -> WorkspaceTier {
            EntitlementStore.tierAfterRefund(of: product, active: active, stillGood: stillGood)
        }
        XCTAssertEqual(tier(.proMonthly, .pro, [.pro]), .pro)
        XCTAssertEqual(tier(.proMonthly, .pro, []), .free)
        XCTAssertEqual(tier(.lifetimeCohort, .lifetime, [.pro]), .pro)
        XCTAssertEqual(tier(.proAnnual, .lifetime, []), .lifetime)
    }

    func testALapsePausesOnlyOnceItIsSureAndAReturnIsSaidAfterThePass() async throws {
        try await makeSyncedDevices()
        let inICloud = try contents(of: iCloud)
        let service = phone.service
        setTier(.free, on: phone)

        // One empty answer: sync waits, and the libraries keep their setting.
        WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "1", defaults: phone.defaults)
        await service.reconfigureIfNeeded()
        XCTAssertEqual(modes(on: phone), ["Papers": .iCloudShared, "Other": .iCloudShared])
        XCTAssertNil(service.syncNotice)
        XCTAssertEqual(
            service.statusMessage, "The App Store shows no plan on this device right now, so iCloud Sync is waiting.")

        // The same at the next launch.
        WorkspaceSyncService.notePlanAnswer(hasPlan: false, launch: "2", defaults: phone.defaults)
        await service.reconfigureIfNeeded()
        XCTAssertEqual(modes(on: phone), ["Papers": .localOnly, "Other": .localOnly])
        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.pausedNoPlanShownMessage(["Papers", "Other"]))
        XCTAssertTrue(service.hasCopyLeftInICloud(papers.id), "Library Settings says it's only on this device")
        XCTAssertEqual(try contents(of: iCloud), inICloud)
        try await assertComplete(on: phone.root, "the phone")

        // The plan is back, and the first pass can't finish: one of iCloud's lists isn't there.
        setTier(.pro, on: phone)
        WorkspaceSyncService.notePlanAnswer(hasPlan: true, defaults: phone.defaults)
        let list = try Data(contentsOf: iCloud.appendingPathComponent("documents_metadata.json"))
        try remove("documents_metadata.json", from: iCloud)
        await service.reconfigureIfNeeded()
        XCTAssertEqual(modes(on: phone), ["Papers": .iCloudShared, "Other": .iCloudShared])
        XCTAssertNil(service.syncNotice, "it says they sync, or that they don't, before either is so")
        XCTAssertEqual(
            service.lastErrorMessage,
            "iCloud hasn't finished downloading its list of documents, so sync waited. It will try again.")

        try list.write(to: iCloud.appendingPathComponent("documents_metadata.json"))
        await service.reconfigureIfNeeded()
        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.resumedMessage(["Papers", "Other"]))
        XCTAssertTrue(service.isUsingSharedWorkspace)
        XCTAssertNil(service.pendingBootstrapConflict, "it synced before, and is asked how to connect")
        XCTAssertFalse(service.hasCopyLeftInICloud(papers.id))
        try await assertComplete(on: iCloud, "iCloud")

        // Answered, and not said again by the passes after it.
        service.dismissSyncNotice()
        await service.reconfigureIfNeeded()
        XCTAssertNil(service.syncNotice)
    }

    func testARefundIsCalledTheEnd() async throws {
        try await makeSyncedDevices()
        let service = phone.service
        setTier(.free, on: phone)
        WorkspaceSyncService.notePlanAnswer(hasPlan: false, endIsProven: true, defaults: phone.defaults)

        await service.reconfigureIfNeeded()

        XCTAssertEqual(service.syncNotice, WorkspaceSyncService.pausedMessage(["Papers", "Other"]))
    }

    /// While an import runs, the list on screen isn't read again and the import saves all of it. The mode is put in it.
    func testTheAppsOwnListTakesTheModeAPassSet() throws {
        try skipOnAMac()
        let tierKey = "entitlement.activeTier"
        let savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        defer { UserDefaults.standard.set(savedTier, forKey: tierKey) }
        let app = ContainerService()
        let library = try app.createContainer(name: "Paused \(UUID().uuidString.prefix(8))")
        defer { app.deleteContainer(id: library.id) }
        let phone = try device("phone")
        let service = phone.service
        var synced = library
        synced.syncMode = .iCloudShared
        try write([synced], "containers.json", to: phone.root)
        service.noteModeSetBySync(.iCloudShared, for: [library.id])

        service.takeModesSetBySync(into: app)

        XCTAssertEqual(app.containers.first { $0.id == library.id }?.syncMode, .iCloudShared)
        XCTAssertEqual(service.modesSetBySync(), [:])
    }

    // MARK: - Moving a library off iCloud

    func testMovingOffRunsOnceAndSaysWhatHappened() async throws {
        try await makeSyncedDevices()
        let service = phone.service
        var movingMeanwhile: UUID?

        let said = await service.moveLibraryOffICloud(papers) { movingMeanwhile = service.libraryMovingOffICloud?.id }

        XCTAssertEqual(said, WorkspaceSyncService.movedOffMessage("Papers", problem: nil))
        XCTAssertEqual(service.syncNotice, said, "it's lost when the screen that asked is closed")
        XCTAssertEqual(service.savedIds(WorkspaceSyncService.unfinishedMovesDefaultsKey), [])
        XCTAssertEqual(movingMeanwhile, papers.id, "no screen could show it")
        XCTAssertNil(service.libraryMovingOffICloud)
        XCTAssertFalse(service.hasCopyLeftInICloud(papers.id))
        XCTAssertEqual(names(on: iCloud), ["Other"])
        XCTAssertEqual(originals(on: iCloud), ["other.txt"])
        XCTAssertEqual(modes(on: phone), ["Papers": .localOnly, "Other": .iCloudShared])
        try await assertComplete(on: phone.root, "the phone")

        // Started a second time, as from the other screen: it isn't told that the copy is still there.
        let after = try contents(of: iCloud)
        let again = await service.moveLibraryOffICloud(papers) {}
        XCTAssertEqual(again, "Papers is Local Only already and stays on this device.")
        XCTAssertEqual(service.syncNotice, said, "the second start's answer took the place of what happened")
        XCTAssertEqual(try contents(of: iCloud), after)
    }

    func testASecondStartWhileOneRunsDoesNothing() async throws {
        try await makeSyncedDevices()
        let service = phone.service
        service.libraryMovingOffICloud = ICloudLibrary(id: papers.id, name: "Papers")
        let before = try contents(of: iCloud)

        let said = await service.moveLibraryOffICloud(papers) { XCTFail("it went on") }

        XCTAssertEqual(said, "Papers is still being moved off iCloud. Try again when that's done.")
        XCTAssertEqual(try contents(of: iCloud), before)
        XCTAssertEqual(modes(on: phone)["Papers"], .iCloudShared)
    }

    /// What can't be confirmed stays in iCloud, and the library becomes Local Only all the same.
    func testMovingOffWithHalfAnIndexInICloudKeepsTheCopyAndSaysWhy() async throws {
        try await makeSyncedDevices()
        try cutVectorsShort(of: papers.id, on: iCloud)
        let service = phone.service

        let said = await service.moveLibraryOffICloud(papers) {}

        XCTAssertEqual(said, WorkspaceSyncService.movedOffMessage("Papers", problem: .stillDownloading))
        XCTAssertTrue(service.hasCopyLeftInICloud(papers.id))
        XCTAssertEqual(modes(on: phone)["Papers"], .localOnly)
        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"])
        XCTAssertEqual(originals(on: iCloud), ["other.txt", "paper.txt"])
    }

    func testAPassAskedForMeanwhileRunsAfterwards() async throws {
        try await makeSyncedDevices()
        let service = phone.service

        let ranInside = await service.withoutSyncPasses { () async -> Bool in
            await service.reconfigureIfNeeded()
            return service.isUsingSharedWorkspace
        }

        XCTAssertFalse(ranInside, "a pass ran beside the move")
        XCTAssertTrue(service.isUsingSharedWorkspace, "the pass was forgotten")
        XCTAssertFalse(service.isReconfigureInProgress)
    }

    // MARK: - Adding the libraries iCloud has

    /// A new device, with a library of its own that never syncs. One in iCloud is marked as moved off, which Add clears.
    func testAddBringsTheLibrariesAndLeavesOnesOwnAlone() async throws {
        try await makeSyncedDevices()
        try write([papers.id.uuidString], WorkspaceSyncService.movedOffLibrariesFileName, to: iCloud)
        let iPad = try device("ipad")
        try write([KnowledgeContainer(name: "Mine")], "containers.json", to: iPad.root)
        try await add("mine.txt", to: try XCTUnwrap(library("Mine", on: iPad.root)), on: iPad.root)
        let service = iPad.service

        let said = await service.connectExistingICloudLibraries()

        XCTAssertEqual(
            said, "\u{201C}Papers\u{201D} and \u{201C}Other\u{201D} were added here and stay in sync.")
        XCTAssertEqual(modes(on: iPad), ["Mine": .localOnly, "Papers": .iCloudShared, "Other": .iCloudShared])
        XCTAssertEqual(filenames(on: iPad.root), ["mine.txt", "other.txt", "paper.txt"])
        XCTAssertEqual(movedOff(), [])
        XCTAssertTrue(service.isUsingSharedWorkspace)
        XCTAssertFalse(service.isAddingLibraries)
        try await assertComplete(on: iPad.root, "the iPad")
        XCTAssertEqual(names(on: iCloud), ["Other", "Papers"], "its own library went to iCloud")
        XCTAssertEqual(originals(on: iCloud), ["other.txt", "paper.txt"])
    }

    /// One of them has half an index in iCloud, and another has a kind of index that doesn't sync.
    func testAddSaysWhatIsStillDownloadingAndWhatStays() async throws {
        try await makeSyncedDevices()
        try cutVectorsShort(of: papers.id, on: iCloud)
        let odd = KnowledgeContainer(name: "Odd", vectorDBKind: .vecturaHNSW, syncMode: .iCloudShared)
        try write(libraries(on: iCloud) + [odd], "containers.json", to: iCloud)
        let iPad = try device("ipad")
        try write([KnowledgeContainer(name: "Mine")], "containers.json", to: iPad.root)

        let said = await iPad.service.connectExistingICloudLibraries()

        XCTAssertEqual(
            said,
            "\u{201C}Papers\u{201D} and \u{201C}Other\u{201D} were added here and are still downloading. \u{201C}Odd\u{201D} stays in iCloud, because only libraries with the Standard Vector Store can sync.")
        XCTAssertEqual(names(on: iPad.root), ["Mine", "Other", "Papers"])
        XCTAssertEqual(names(on: iCloud), ["Odd", "Other", "Papers"])
        let count = try await passageCount(of: other.id, on: iPad.root)
        XCTAssertEqual(count, 1, "the library that is whole")
    }

    func testAddWithoutAPlanOrWithNothingThereChangesNothing() async throws {
        let phone = try device("phone", tier: .free)
        try write([KnowledgeContainer(name: "Mine")], "containers.json", to: phone.root)
        let service = phone.service
        let withoutPlan = await service.connectExistingICloudLibraries()
        XCTAssertEqual(withoutPlan, "iCloud Sync is part of Pro and Lifetime.")

        setTier(.pro, on: phone)
        let withNothing = await service.connectExistingICloudLibraries()
        XCTAssertEqual(withNothing, "No existing iCloud libraries were found for this Apple account.")
        XCTAssertEqual(modes(on: phone), ["Mine": .localOnly])
    }

    // MARK: - The question a first sync asks

    /// It names only libraries that Merge would add here. Deleted ones, ones moved off iCloud and ones with another kind
    /// of index were named too, and never came.
    func testTheFirstSyncsQuestionNamesOnlyWhatWouldCome() async throws {
        // The answer keeps copies of the lists in the app's own cache folder.
        try skipOnAMac()
        try await makeSyncedDevices()
        let deleted = KnowledgeContainer(name: "Deleted", syncMode: .iCloudShared)
        let withdrawn = KnowledgeContainer(name: "Moved off", syncMode: .iCloudShared)
        let odd = KnowledgeContainer(name: "Odd", vectorDBKind: .vecturaHNSW, syncMode: .iCloudShared)
        try write(libraries(on: iCloud) + [deleted, withdrawn, odd], "containers.json", to: iCloud)
        try write([deleted.id.uuidString], WorkspaceSyncService.deletedLibrariesFileName, to: iCloud)
        try write([withdrawn.id.uuidString], WorkspaceSyncService.movedOffLibrariesFileName, to: iCloud)
        let iPad = try device("ipad")
        try write([KnowledgeContainer(name: "Mine", syncMode: .iCloudShared)], "containers.json", to: iPad.root)
        let service = iPad.service

        await service.reconfigureIfNeeded()

        XCTAssertEqual(service.pendingBootstrapConflict?.sharedOnlyLibraryNames, ["Papers", "Other"])
        XCTAssertEqual(service.pendingBootstrapConflict?.localOnlyLibraryNames, ["Mine"])
        XCTAssertEqual(names(on: iPad.root), ["Mine"], "it asked and went on")

        await service.resolvePendingBootstrap(using: .mergeLibraries)

        XCTAssertNil(service.pendingBootstrapConflict)
        XCTAssertEqual(names(on: iPad.root), ["Mine", "Other", "Papers"])
        XCTAssertEqual(
            service.syncCompatibilityMessage,
            "Only libraries with the Standard Vector Store can sync with iCloud, so these don't: Odd.")
    }
}
