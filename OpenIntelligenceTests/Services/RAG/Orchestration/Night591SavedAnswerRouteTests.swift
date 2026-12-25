//
//  Night591SavedAnswerRouteTests.swift
//  OpenIntelligenceTests
//
//  The saved route applies to a question whose caller names none (5.9.1). Through 5.9 a Siri or Shortcuts question, the
//  image actions and Go Deeper ran as Hybrid with On-Device picked. The rules are checked on their own, with settings in
//  a suite of the tests' own, and once through `RAGService.query` with a stand-in model that keeps the settings it was
//  given. Not covered: Private Cloud Compute itself, which needs a device.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591SavedAnswerRouteTests: XCTestCase {
    private let suite = "Night591SavedAnswerRouteTests"
    private let pick = "foundationModelPreference"
    private let permission = "cloudConsent.applePCC"

    private func defaults(_ values: [String: String] = [:]) throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        for (key, value) in values { defaults.set(value, forKey: key) }
        addTeardownBlock { [suite] in UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    private func staysOnDevice(_ values: [String: String]) throws -> Bool {
        SavedAnswerRoute.staysOnDevice(store: nil, defaults: try defaults(values))
    }

    func testOnlyOnDeviceAndNeverStayOnTheDevice() throws {
        XCTAssertTrue(try staysOnDevice([pick: FoundationModelPreference.core3B.rawValue]))
        XCTAssertTrue(
            try staysOnDevice([
                pick: FoundationModelPreference.core3B.rawValue, permission: CloudConsentState.allowed.rawValue,
            ]), "the permission doesn't undo the pick")
        XCTAssertTrue(try staysOnDevice([pick: FoundationModelPreference.advanced20B.rawValue]), "an older saved pick")
        XCTAssertTrue(try staysOnDevice([permission: CloudConsentState.denied.rawValue]))
        XCTAssertTrue(
            try staysOnDevice([
                pick: FoundationModelPreference.privateCloudCompute.rawValue,
                permission: CloudConsentState.denied.rawValue,
            ]), "Never wins over the pick")

        XCTAssertFalse(try staysOnDevice([:]))
        XCTAssertFalse(try staysOnDevice([pick: FoundationModelPreference.automatic.rawValue]))
        XCTAssertFalse(
            try staysOnDevice([
                pick: FoundationModelPreference.privateCloudCompute.rawValue,
                permission: CloudConsentState.allowed.rawValue,
            ]))
    }

    func testAQuestionWithNoRouteIsPinnedToTheDevice() throws {
        let pinned = try XCTUnwrap(SavedAnswerRoute.applied(to: nil, staysOnDevice: true))
        XCTAssertEqual(pinned.fmPreference, .core3B)
        XCTAssertEqual(pinned.executionContext, .onDeviceOnly)
        XCTAssertFalse(pinned.allowPrivateCloudCompute)

        // What the image actions pass: a length and a temperature, and nothing about where to run.
        let image = InferenceConfig(maxTokens: 300, temperature: 0.4)
        let pinnedImage = try XCTUnwrap(SavedAnswerRoute.applied(to: image, staysOnDevice: true))
        XCTAssertEqual(pinnedImage.executionContext, .onDeviceOnly)
        XCTAssertFalse(pinnedImage.allowPrivateCloudCompute)
        XCTAssertEqual(pinnedImage.maxTokens, 300)
        XCTAssertEqual(pinnedImage.temperature, 0.4)
    }

    /// Any saved route that may use Private Cloud Compute changes nothing, so no caller sends more than it did.
    func testNothingIsEverSentToTheCloudOnTheCallersBehalf() {
        XCTAssertNil(SavedAnswerRoute.applied(to: nil, staysOnDevice: false))
        let image = SavedAnswerRoute.applied(to: InferenceConfig(maxTokens: 300), staysOnDevice: false)
        XCTAssertEqual(image?.fmPreference, .automatic)
        XCTAssertEqual(image?.executionContext, .automatic)
        XCTAssertEqual(image?.allowPrivateCloudCompute, true)
    }

    /// The chat builds its own route for each question, and the benchmarks and the SDK name theirs.
    func testACallersOwnRouteIsLeftAlone() throws {
        var cloud = InferenceConfig()
        cloud.fmPreference = .privateCloudCompute
        cloud.executionContext = .cloudOnly
        let kept = try XCTUnwrap(SavedAnswerRoute.applied(to: cloud, staysOnDevice: true))
        XCTAssertEqual(kept.fmPreference, .privateCloudCompute)
        XCTAssertEqual(kept.executionContext, .cloudOnly)
        XCTAssertTrue(kept.allowPrivateCloudCompute)

        var hybrid = InferenceConfig()
        hybrid.executionContext = .preferCloud
        XCTAssertEqual(SavedAnswerRoute.applied(to: hybrid, staysOnDevice: true)?.executionContext, .preferCloud)
    }

    /// Picked after the question was asked, On-Device also narrows the route the chat read when it was asked.
    func testAPickMadeWhileTheQuestionWaitsAppliesToItsOwnRouteToo() {
        var hybrid = InferenceConfig()
        hybrid.executionContext = .preferCloud
        let narrowed = SavedAnswerRoute.applied(to: hybrid, staysOnDevice: true, sinceAsked: true)
        XCTAssertEqual(narrowed?.executionContext, .onDeviceOnly)
        XCTAssertEqual(narrowed?.allowPrivateCloudCompute, false)
        let kept = SavedAnswerRoute.applied(to: hybrid, staysOnDevice: false, sinceAsked: true)
        XCTAssertEqual(kept?.executionContext, .preferCloud)
    }

    // MARK: Through the engine

    private final class RouteKeepingModel: LLMService {
        var toolHandler: RAGToolHandler?
        var isAvailable: Bool { true }
        var modelName: String { "Stand-in" }
        private(set) var configs: [InferenceConfig] = []
        func generate(prompt: String, context: String?, config: InferenceConfig) async throws -> LLMResponse {
            configs.append(config)
            return LLMResponse(
                text: "Hello.", tokensGenerated: 2, timeToFirstToken: 0.01, totalTime: 0.01, modelName: modelName,
                toolCallsMade: 0)
        }
    }

    /// A pro plan, permission to ask, and an empty library, all put back or removed after the test.
    private func makeEmptyLibrary() throws -> KnowledgeContainer {
        keepTheAppsSavedImportQueue()
        for key in [pick, permission, "pcc.setting", "entitlement.activeTier"] {
            let saved = UserDefaults.standard.object(forKey: key)
            addTeardownBlock { UserDefaults.standard.set(saved, forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: "pcc.setting")
        UserDefaults.standard.set(CloudConsentState.notDetermined.rawValue, forKey: permission)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: "entitlement.activeTier")
        let libraries = IntentSupport.libraries()
        let empty = try libraries.createContainer(name: "Empty library \(UUID().uuidString.prefix(8))")
        addTeardownBlock { @MainActor in libraries.deleteContainer(id: empty.id) }
        return empty
    }

    /// A greeting to an empty library is one model call and no search. The model pick is what's compared, because being
    /// offline also pins the other two settings to the device.
    func testAnActionsQuestionReachesTheModelWithTheSavedRoute() async throws {
        let empty = try makeEmptyLibrary()

        for (picked, expected) in [
            (FoundationModelPreference.core3B, FoundationModelPreference.core3B), (.automatic, .automatic),
        ] {
            UserDefaults.standard.set(picked.rawValue, forKey: pick)
            let model = RouteKeepingModel()
            let engine = RAGService(llmService: model)
            _ = try await within(Self.answerLimit) {
                try await engine.query("hi", containerId: empty.id, qualityModeOverride: .standard)
            }
            XCTAssertFalse(model.configs.isEmpty, "the model was not asked, so this shows nothing")
            XCTAssertEqual(Set(model.configs.map { $0.fmPreference }), [expected], "\(picked) was picked")
        }
    }

    /// A question asked while search is being set up waits first. On-Device picked during the wait is what it runs with,
    /// for a question that names no route and for the chat's, which names one. The wait is a stand-in that makes the
    /// pick, so the real reranker isn't loaded. Only a library with a passage in it waits, and the stand-in takes that
    /// passage out again, so the greeting is still one model call and no search.
    func testOnDevicePickedWhileTheQuestionWaitsIsApplied() async throws {
        let empty = try makeEmptyLibrary()
        let setup = RerankerSetupStatus.shared
        let wasPreparing = setup.isPreparing
        let liveEvents = setup.onLiveEvent
        let realWait = setup.waitUntilReady
        setup.onLiveEvent = nil
        addTeardownBlock { @MainActor in
            setup.setPreparing(wasPreparing)
            setup.onLiveEvent = liveEvents
            setup.waitUntilReady = realWait
        }

        var chat = InferenceConfig()
        chat.executionContext = .preferCloud
        for config in [nil, chat] {
            UserDefaults.standard.set(FoundationModelPreference.automatic.rawValue, forKey: pick)
            let model = RouteKeepingModel()
            let engine = RAGService(llmService: model)
            var waited = false
            let pickKey = pick
            let store = try await engine.dbForContainer(empty.id)
            let passage = DocumentChunk(
                documentId: UUID(), content: "A note", embedding: [Float](repeating: 0.05, count: empty.embeddingDim),
                metadata: ChunkMetadata(chunkIndex: 0))
            try await store.storeBatch(chunks: [passage])
            setup.waitUntilReady = {
                waited = true
                UserDefaults.standard.set(FoundationModelPreference.core3B.rawValue, forKey: pickKey)
                try? await store.deleteChunks(forDocument: passage.documentId)
            }
            setup.setPreparing(true)
            _ = try await within(Self.answerLimit) {
                try await engine.query("hi", config: config, containerId: empty.id, qualityModeOverride: .standard)
            }
            XCTAssertTrue(waited, "the question didn't wait, so this shows nothing")
            XCTAssertEqual(Set(model.configs.map { $0.fmPreference }), [.core3B])
        }
    }
}
