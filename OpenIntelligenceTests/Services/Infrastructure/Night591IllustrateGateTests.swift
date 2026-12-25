//
//  Night591IllustrateGateTests.swift
//  OpenIntelligenceTests
//
//  Illustrate and Private Cloud Compute (5.9.1). On version 27 Apple's Image Playground makes pictures there, and through
//  5.9 Illustrate handed it an answer's text whatever the person had chosen. The rule, what the alert says, what the
//  consent sheet is told, how its answers are kept, the styles offered, and a tap that opens nothing are checked. Not
//  covered: Apple's sheet, the consent sheet closing before it opens, the phrases Apple's model picks, and where the
//  picture is made, which need a device.
//

import ImagePlayground
import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591IllustrateGateTests: XCTestCase {
    private func gate(cloud: Bool, picksOnDevice: Bool, staysOnDevice: Bool) -> IllustrateGate {
        IllustrateGate.decide(
            runsInPrivateCloudCompute: cloud, picksOnDevice: picksOnDevice, staysOnDevice: staysOnDevice)
    }

    func testOnDeviceAndNeverStopIllustrateWhereAppleMakesThePictureInTheCloud() {
        XCTAssertEqual(gate(cloud: true, picksOnDevice: true, staysOnDevice: true), .refused(.onDevicePicked))
        XCTAssertEqual(gate(cloud: true, picksOnDevice: false, staysOnDevice: true), .refused(.neverAllowed))
        XCTAssertEqual(gate(cloud: true, picksOnDevice: false, staysOnDevice: false), .needsConsent)
    }

    func testAPictureMadeOnTheDeviceNeedsNoPermission() {
        XCTAssertEqual(gate(cloud: false, picksOnDevice: true, staysOnDevice: true), .open)
        XCTAssertEqual(gate(cloud: false, picksOnDevice: false, staysOnDevice: false), .open)
    }

    func testTheAlertSaysWhereThePictureIsMadeAndWhichChoiceStoppedIt() {
        for refusal in [IllustrateGate.Refusal.onDevicePicked, .neverAllowed] {
            XCTAssertTrue(refusal.message.contains("Private Cloud Compute"), refusal.message)
            XCTAssertTrue(refusal.message.contains("nothing was sent"), refusal.message)
        }
        XCTAssertTrue(IllustrateGate.Refusal.onDevicePicked.message.contains("You picked On-Device"))
        XCTAssertTrue(IllustrateGate.Refusal.neverAllowed.message.contains("set to Never"))
        // The title names the setting, not the device.
        XCTAssertTrue(IllustrateGate.Refusal.onDevicePicked.notice.title.contains("On-Device picked"))
        XCTAssertTrue(IllustrateGate.Refusal.neverAllowed.notice.title.contains("on Never"))
    }

    /// The outside provider's styles send the text to another company, which the consent sheet doesn't say.
    func testOnlyApplesOwnStylesAreOffered() {
        // The sheet opens on animation, so it has to be in the list.
        XCTAssertEqual(ImagePlaygroundSheetModifier.appleStyles, [.animation, .illustration, .sketch])
    }

    /// Apple's sheet and the phrases both get the answer's first 1,000 characters.
    func testThePictureIsMadeFromTheTextTheConsentSheetCounts() {
        let answer = String(repeating: "a", count: 1_000) + " Jordan Avery"
        XCTAssertEqual(IllustrateGate.source(of: answer), String(repeating: "a", count: 1_000))
        XCTAssertEqual(
            IllustrateGate.source(of: answer).count, IllustrateGate.record(for: answer).promptCharacterCount)
    }

    /// The consent sheet counts what Apple's sheet is given, not the whole answer.
    func testTheConsentRecordCountsOnlyTheTextThatIsSent() {
        let long = IllustrateGate.record(for: String(repeating: "a", count: 4_000))
        XCTAssertEqual(long.provider, .applePCC)
        XCTAssertEqual(long.modelName, "Image Playground")
        XCTAssertEqual(long.promptCharacterCount, IllustrateGate.sourceLimit)
        XCTAssertEqual(long.estimatedBytes, IllustrateGate.sourceLimit)
        XCTAssertEqual(IllustrateGate.record(for: "A red barn.").promptCharacterCount, 11)
    }

    // MARK: The permission

    private func makeEngine(permission: CloudConsentState) -> RAGService {
        keepTheAppsSavedImportQueue()
        let engine = RAGService()
        engine.asksThroughRelay = false
        let before = engine.cloudConsent[.applePCC] ?? .notDetermined
        engine.setCloudConsentState(permission, for: .applePCC)
        addTeardownBlock { @MainActor in engine.setCloudConsentState(before, for: .applePCC) }
        return engine
    }

    func testASavedPermissionIsUsedWithoutAsking() async throws {
        let record = IllustrateGate.record(for: "A red barn.")
        let allowing = makeEngine(permission: .allowed)
        let allowed = try await within { await allowing.allowsPrivateCloudCompute(for: record) }
        XCTAssertTrue(allowed)
        XCTAssertNil(allowing.pendingCloudConsent)

        let refusing = makeEngine(permission: .denied)
        let refused = try await within { await refusing.allowsPrivateCloudCompute(for: record) }
        XCTAssertFalse(refused)
        XCTAssertNil(refusing.pendingCloudConsent)
    }

    /// Just Once is for the thing it was asked about: a question's doesn't cover a picture, and a picture's doesn't
    /// cover the next question.
    func testJustOnceIsAskedForEachPicture() async throws {
        let engine = makeEngine(permission: .notDetermined)
        for hadJustOnce in [true, false] {
            let question = QuestionInProgress()
            if hadJustOnce { question.allowOnce(.applePCC) }
            let record = IllustrateGate.record(for: "A red barn.")
            let asking = Task {
                await RAGService.$questionInProgress.withValue(question) {
                    await engine.allowsPrivateCloudCompute(for: record)
                }
            }
            for _ in 0..<100 where engine.pendingCloudConsent?.id != record.id {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(engine.pendingCloudConsent?.id, record.id, "the question's Just Once was used for the picture")
            openConsentSheet(for: record)
            await engine.resolveCloudConsent(record.id, decision: .allowOnce)
            let allowed = try await within { await asking.value }
            XCTAssertTrue(allowed)
            XCTAssertEqual(question.allows(.applePCC), hadJustOnce, "the picture's Just Once was kept for the question")
        }
        XCTAssertEqual(engine.cloudConsent[.applePCC] ?? .notDetermined, .notDetermined)
    }

    // MARK: What each answer to the sheet keeps

    private func answerRecord() -> CloudTransmissionRecord {
        CloudTransmissionRecord(
            provider: .applePCC, modelName: "Apple Private Cloud Compute", promptPreview: "How much is the deposit?",
            promptCharacterCount: 24, contextChunkCount: 2, contextHashes: [], estimatedBytes: 2_000)
    }

    private func waitForSheet(_ record: CloudTransmissionRecord, on engine: RAGService) async throws {
        for _ in 0..<150 where engine.pendingCloudConsent?.id != record.id {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(engine.pendingCloudConsent?.id, record.id)
        openConsentSheet(for: record)
    }

    /// Asks for one record, gives the sheet one answer, and says what was allowed and what is saved after it.
    private func outcome(
        of record: CloudTransmissionRecord, _ decision: CloudConsentDecision
    ) async throws -> (allowed: Bool, saved: CloudConsentState) {
        let engine = makeEngine(permission: .notDetermined)
        let asking = Task { await engine.allowsPrivateCloudCompute(for: record) }
        try await waitForSheet(record, on: engine)
        await engine.resolveCloudConsent(record.id, decision: decision)
        let allowed = try await within { await asking.value }
        return (allowed, engine.cloudConsent[.applePCC] ?? .notDetermined)
    }

    /// Not Now is about one picture, so nothing is saved for the answers after it. An answer's own Deny still is.
    func testNotNowForAPictureSavesNothing() async throws {
        let picture = try await outcome(of: IllustrateGate.record(for: "A red barn."), .deny)
        XCTAssertFalse(picture.allowed)
        XCTAssertEqual(picture.saved, .notDetermined)
        let answer = try await outcome(of: answerRecord(), .deny)
        XCTAssertFalse(answer.allowed)
        XCTAssertEqual(answer.saved, .denied)
    }

    func testAlwaysAllowForAPictureIsSaved() async throws {
        let picture = try await outcome(of: IllustrateGate.record(for: "A red barn."), .allowAndRemember)
        XCTAssertTrue(picture.allowed)
        XCTAssertEqual(picture.saved, .allowed)
    }

    /// Through the first 5.9.1 builds a tap on Illustrate answered Deny for a question whose sheet was up.
    func testAPictureWaitsForAQuestionsSheetAndAQuestionForAPictures() async throws {
        let picture = IllustrateGate.record(for: "A red barn.")
        for (first, second) in [(answerRecord(), picture), (picture, answerRecord())] {
            let engine = makeEngine(permission: .notDetermined)
            let askingFirst = Task { await engine.allowsPrivateCloudCompute(for: first) }
            try await waitForSheet(first, on: engine)
            let askingSecond = Task { await engine.allowsPrivateCloudCompute(for: second) }
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(engine.pendingCloudConsent?.id, first.id, "the second request took the sheet")

            await engine.resolveCloudConsent(first.id, decision: .allowOnce)
            let firstAllowed = try await within { await askingFirst.value }
            XCTAssertTrue(firstAllowed)
            try await waitForSheet(second, on: engine)
            // A second tap on the first sheet, which is still closing.
            await engine.resolveCloudConsent(first.id, decision: .allowAndRemember)
            XCTAssertEqual(engine.pendingCloudConsent?.id, second.id, "the second request was answered unseen")
            XCTAssertEqual(engine.cloudConsent[.applePCC] ?? .notDetermined, .notDetermined)
            await engine.resolveCloudConsent(second.id, decision: .allowOnce)
            let secondAllowed = try await within { await askingSecond.value }
            XCTAssertTrue(secondAllowed)
        }
    }

    // MARK: A sheet no window shows

    private func shortenTheLimit(to limit: Duration) {
        let saved = RAGService.consentSheetLimit
        RAGService.consentSheetLimit = limit
        addTeardownBlock { @MainActor in RAGService.consentSheetLimit = saved }
    }

    /// Through the first 5.9.1 builds a picture's request waited for good, and so did every answer behind it.
    func testAPicturesRequestNobodyShowsIsGivenUpAndTheAnswerBehindItAsks() async throws {
        shortenTheLimit(to: .milliseconds(1_000))
        let engine = makeEngine(permission: .notDetermined)
        let picture = IllustrateGate.record(for: "A red barn.")
        let answer = answerRecord()
        let drawing = Task { await engine.allowsPrivateCloudCompute(for: picture) }
        for _ in 0..<50 where engine.pendingCloudConsent?.id != picture.id {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(engine.pendingCloudConsent?.id, picture.id)
        let asking = Task { await engine.cloudConsentDecision(for: .applePCC, record: answer) }

        let drawn = try await within { await drawing.value }
        XCTAssertFalse(drawn)
        XCTAssertEqual(engine.cloudConsent[.applePCC] ?? .notDetermined, .notDetermined, "a choice was saved")
        XCTAssertFalse(
            RAGService.unseenConsentRequests.contains(picture.id), "nothing takes a picture's out, and it would pile up")
        try await waitForSheet(answer, on: engine)
        await engine.resolveCloudConsent(answer.id, decision: .allowOnce)
        let decision = try await within { await asking.value }
        XCTAssertEqual(decision, .allowOnce)
    }

    func testASheetThatIsOpenWaitsForThePerson() async throws {
        shortenTheLimit(to: .milliseconds(700))
        let engine = makeEngine(permission: .notDetermined)
        let picture = IllustrateGate.record(for: "A red barn.")
        let drawing = Task { await engine.allowsPrivateCloudCompute(for: picture) }
        for _ in 0..<30 where engine.pendingCloudConsent?.id != picture.id {
            try await Task.sleep(for: .milliseconds(5))
        }
        var window: CloudConsentTurn? = CloudConsentTurn()
        window?.request(picture)
        window?.opened(picture.id)
        try await Task.sleep(for: .milliseconds(2_000))
        XCTAssertEqual(engine.pendingCloudConsent?.id, picture.id, "it was given up while the person was reading")

        // The window is closed with its sheet up, so nothing says the sheet closed.
        window = nil
        let drawn = try await within { await drawing.value }
        XCTAssertFalse(drawn)
        XCTAssertNil(engine.pendingCloudConsent)
    }

    /// The next sheet opens when the one before it has closed. SwiftUI may not present an item set during the closing.
    func testAWindowShowsTheNextRequestOnceTheLastSheetHasClosed() {
        let window = CloudConsentTurn()
        let (first, second) = (IllustrateGate.record(for: "A red barn."), answerRecord())
        window.request(first)
        XCTAssertEqual(window.shown?.id, first.id)
        window.opened(first.id)
        XCTAssertTrue(CloudConsentTurn.isOpen(first.id))

        window.request(nil)
        XCTAssertNil(window.shown)
        window.request(second)
        XCTAssertNil(window.shown, "the first sheet is still closing")
        XCTAssertFalse(CloudConsentTurn.isOpen(second.id))
        window.closed()
        XCTAssertEqual(window.shown?.id, second.id)
        XCTAssertFalse(CloudConsentTurn.isOpen(first.id))

        // Settled while its sheet was closing: nothing opens after it.
        window.opened(second.id)
        window.request(first)
        window.request(nil)
        window.closed()
        XCTAssertNil(window.shown)
    }

    // MARK: A tap that opens nothing

    /// Makes `engine` the one the app's screens use, with `pick` as the saved model, until the test ends.
    private func present(_ engine: RAGService?, picking pick: FoundationModelPreference) {
        let key = "foundationModelPreference"
        let savedPick = UserDefaults.standard.object(forKey: key)
        let presented = RAGService.activePresentedInstance
        UserDefaults.standard.set(pick.rawValue, forKey: key)
        RAGService.activePresentedInstance = engine
        addTeardownBlock { @MainActor in
            RAGService.activePresentedInstance = presented
            UserDefaults.standard.set(savedPick, forKey: key)
            ImagePlaygroundService.shared.notice = nil
            ImagePlaygroundService.shared.showImagePlayground = false
        }
    }

    private func tapIllustrate() async throws {
        let service = ImagePlaygroundService.shared
        service.notice = nil
        service.showImagePlayground = false
        let tap = service.presentPlaygroundFromResponse("A red barn beside a lake.")
        try await within { await tap.value }
        XCTAssertFalse(service.showImagePlayground, "Apple's sheet was opened")
    }

    /// Fails when either way into Apple's sheet stops asking `mayMakePicture` first.
    func testIllustrateOpensNothingWithOnDevicePickedOrThePermissionOnNever() async throws {
        guard #available(iOS 27.0, macOS 27.0, *) else { throw XCTSkip("26 makes the picture on the device") }
        let service = ImagePlaygroundService.shared
        for (permission, pick, refusal) in [
            (CloudConsentState.notDetermined, FoundationModelPreference.core3B, IllustrateGate.Refusal.onDevicePicked),
            (.denied, .automatic, .neverAllowed),
        ] {
            let engine = makeEngine(permission: permission)
            present(engine, picking: pick)
            try await tapIllustrate()
            XCTAssertEqual(service.notice, refusal.notice)

            let request = ImageGenerationRequest(
                prompt: "A red barn beside a lake.", sourceText: nil, style: .illustration, containerId: nil)
            let result = try await within { await service.generateImage(from: request) }
            XCTAssertFalse(service.showImagePlayground, "Apple's sheet was opened")
            XCTAssertEqual(result.error, refusal.message)
        }
    }

    /// On-Device picked after Just Once and before the sheet opens. Fails when the choices are read only at the tap.
    func testAChoiceMadeWhileThePictureIsPreparedIsObeyed() async throws {
        guard #available(iOS 27.0, macOS 27.0, *) else { throw XCTSkip("26 makes the picture on the device") }
        let service = ImagePlaygroundService.shared
        let engine = makeEngine(permission: .notDetermined)
        present(engine, picking: .automatic)
        service.notice = nil
        service.showImagePlayground = false

        let tap = service.presentPlaygroundFromResponse("A red barn beside a lake.")
        for _ in 0..<150 where engine.pendingCloudConsent == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let request = try XCTUnwrap(engine.pendingCloudConsent)
        openConsentSheet(for: request)
        await engine.resolveCloudConsent(request.id, decision: .allowOnce)
        UserDefaults.standard.set(FoundationModelPreference.core3B.rawValue, forKey: "foundationModelPreference")
        try await within { await tap.value }
        XCTAssertFalse(service.showImagePlayground, "Apple's sheet was opened")
        XCTAssertEqual(service.notice, IllustrateGate.Refusal.onDevicePicked.notice)
    }

    func testIllustrateSaysSoWhenTheAppHasNoEngineYet() async throws {
        guard #available(iOS 27.0, macOS 27.0, *) else { throw XCTSkip("26 makes the picture on the device") }
        // The permission alone, since an engine made here takes the empty place a moment later. Through 2026-12-25 it did,
        // and the tap waited for an answer to a sheet nobody showed.
        for key in ["cloudConsent.applePCC", "pcc.setting"] {
            let saved = UserDefaults.standard.object(forKey: key)
            addTeardownBlock { UserDefaults.standard.set(saved, forKey: key) }
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set(CloudConsentState.notDetermined.rawValue, forKey: "cloudConsent.applePCC")
        present(nil, picking: .automatic)
        // An engine an earlier test made may still be about to take it.
        try await Task.sleep(for: .milliseconds(200))
        RAGService.activePresentedInstance = nil
        XCTAssertNil(RAGService.activePresentedInstance)
        try await tapIllustrate()
        XCTAssertEqual(ImagePlaygroundService.shared.notice, .notReady)
    }
}
