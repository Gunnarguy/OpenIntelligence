//
//  Night591NoPassagesTests.swift
//  OpenIntelligenceTests
//
//  A question with nothing to answer from (5.9.1). Through 5.9 Standard answered one to an empty library, or one the
//  search found no passages for, from the model's own knowledge with a No Sources badge. Now only a greeting or a
//  question to the app is, and every mode says the same thing. The rules are checked on their own, and through the
//  engine with an empty library and a stand-in model that counts its calls. Not covered: a search that finds nothing in
//  a library that holds passages, which needs the search models.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591NoPassagesTests: XCTestCase {
    func testOnlyAGreetingOrAQuestionToTheAppIsAnsweredWithoutPassages() {
        for asked in ["hi", "Thanks!", "Who are you?", "What can you do?"] {
            XCTAssertTrue(RAGService.mayAnswerWithoutPassages(asked, allowUngroundedFallback: true), asked)
            XCTAssertFalse(RAGService.mayAnswerWithoutPassages(asked, allowUngroundedFallback: false), asked)
        }
        for asked in [
            "What is my rent?", "Who won the 1998 World Cup?", "Hi, what is my rent?", "Summarize my lease.",
            "Is it OK?",
        ] {
            XCTAssertFalse(RAGService.mayAnswerWithoutPassages(asked, allowUngroundedFallback: true), asked)
        }
    }

    func testSmallTalkIsAnsweredInTheLanguagesTheModelWrites() {
        for asked in [
            "Good evening, how are you?", "Can you help me?", "Great", "Great, can you help me?", "Hi there",
            "How are you today?", "Bonjour", "Comment vas-tu ?", "¡Hola! ¿Qué tal?", "Que tal", "Guten Tag",
            "Olá, tudo bem?", "Buongiorno, come stai?", "Goedemorgen", "Hej, hur mår du?", "Xin chào", "Günaydın",
            "Nasılsın", "你好", "你能帮我吗？", "こんにちは。お元気ですか？", "안녕하세요",
        ] {
            XCTAssertTrue(QueryExecutionPlannerService.isSmallTalk(asked), asked)
        }
    }

    func testAQuestionAboutTheWorldOrTheDocumentsIsNotSmallTalk() {
        for asked in [
            "Who won?", "What is love?", "What time is it?", "Late fee", "Paris", "Nice?", "Today?", "Can you sublet?",
            "Good weather today?", "Good evening, what is my rent?", "Can you help me with my lease?",
            "Can you help me find the capital of France?", "Is it all there?", "Goodbye clause", "",
            "Bonjour, quel est le loyer ?", "Merci de résumer le bail", "Darf man rauchen?", "可以抽烟吗?",
            "你好，租金是多少？",
        ] {
            XCTAssertFalse(QueryExecutionPlannerService.isSmallTalk(asked), asked)
        }
    }

    private final class CountingModel: LLMService {
        var toolHandler: RAGToolHandler?
        var isAvailable: Bool { true }
        var modelName: String { "Stand-in" }
        private(set) var prompts: [String] = []
        func generate(prompt: String, context: String?, config: InferenceConfig) async throws -> LLMResponse {
            prompts.append(prompt)
            return LLMResponse(
                text: "An answer the model made up.", tokensGenerated: 6, timeToFirstToken: 0.01, totalTime: 0.01,
                modelName: modelName, toolCallsMade: 0)
        }
    }

    private func makeEmptyLibrary() throws -> KnowledgeContainer {
        keepTheAppsSavedImportQueue()
        let tierKey = "entitlement.activeTier"
        let savedTier = UserDefaults.standard.object(forKey: tierKey)
        UserDefaults.standard.set(WorkspaceTier.pro.rawValue, forKey: tierKey)
        addTeardownBlock { UserDefaults.standard.set(savedTier, forKey: tierKey) }
        let libraries = IntentSupport.libraries()
        let empty = try libraries.createContainer(name: "Empty library \(UUID().uuidString.prefix(8))")
        addTeardownBlock { @MainActor in libraries.deleteContainer(id: empty.id) }
        return empty
    }

    func testAChatQuestionToAnEmptyLibrarySaysItIsEmpty() async throws {
        let empty = try makeEmptyLibrary()
        let model = CountingModel()
        let engine = RAGService(llmService: model)
        XCTAssertFalse(engine.asksThroughRelay, "this is the chat's kind of engine, not an action's")

        let refused = try await engine.query(
            "Who won the 1998 World Cup?", containerId: empty.id, qualityModeOverride: .standard)
        XCTAssertTrue(
            refused.generatedResponse.contains("This library has no documents yet."), refused.generatedResponse)
        XCTAssertTrue(model.prompts.isEmpty, "the model was asked")
        XCTAssertTrue(refused.retrievedChunks.isEmpty)

        let greeted = try await engine.query("hi", containerId: empty.id, qualityModeOverride: .standard)
        XCTAssertFalse(model.prompts.isEmpty, "a greeting is still answered")
        XCTAssertFalse(
            greeted.generatedResponse.contains("This library has no documents yet."), greeted.generatedResponse)
    }

    /// Through the first 5.9.1 builds these two said "The retrieved content didn't match your question".
    func testDeepThinkAndMaximumSayWhatStandardSaysOfAnEmptyLibrary() async throws {
        let empty = try makeEmptyLibrary()
        let question = "Who won the 1998 World Cup?"
        let model = CountingModel()
        let engine = RAGService(llmService: model)
        let standard = try await engine.query(question, containerId: empty.id, qualityModeOverride: .standard)
        XCTAssertFalse(standard.generatedResponse.contains("keywords"), standard.generatedResponse)
        XCTAssertEqual(standard.structuredAnswer?.gapsBesideFactCheck, [], "the reason is in the text already")
        for mode in [RAGQualityMode.deepThink, .maximum] {
            let refused = try await engine.query(question, containerId: empty.id, qualityModeOverride: mode)
            XCTAssertEqual(refused.generatedResponse, standard.generatedResponse, "\(mode)")
            XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(refused.metadata), "\(mode)")
        }
        XCTAssertTrue(model.prompts.isEmpty, "the model was asked")
    }

    // MARK: Why the library can't answer

    func testALibraryStillImportingOrWithoutItsIndexIsNotCalledEmpty() throws {
        let library = try makeEmptyLibrary()
        let engine = RAGService(llmService: CountingModel())
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .noDocuments)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Lease.txt")
        engine.ingestionItems = [IngestionItem(url: file, containerId: library.id, stage: .paused)]
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .addingDocuments)
        XCTAssertTrue(engine.isAddingDocuments, "an action says so when there are no documents at all")
        engine.ingestionItems = [IngestionItem(url: file, containerId: library.id, stage: .failed)]
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .noDocuments, "an import that ended adds nothing")
        engine.ingestionItems = [IngestionItem(url: file, containerId: UUID(), stage: .paused)]
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .noDocuments, "another library's import")

        engine.ingestionItems = []
        engine.documents = [
            Document(filename: "Lease.txt", fileURL: file, contentType: .text, containerId: library.id)
        ]
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .indexNeedsRebuild)
        engine.pendingSelfHealingContainerIds = [library.id]
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .rebuildingIndex)
        engine.pendingSelfHealingContainerIds = []
        engine.documents = []
    }

    func testEachStateSaysWhatToDo() {
        let guide = ContainerService.guideLibraryName
        for state in [RAGService.LibraryWithoutPassages.addingDocuments, .rebuildingIndex, .indexNeedsRebuild] {
            let reason = RAGService.reason(for: state, guideLibrary: guide)
            XCTAssertFalse(reason.contains("no documents"), reason)
            XCTAssertFalse(reason.contains(guide), reason)
        }
        XCTAssertTrue(RAGService.reason(for: .addingDocuments, guideLibrary: nil).contains("still being added"))
        XCTAssertTrue(RAGService.reason(for: .indexNeedsRebuild, guideLibrary: nil).contains("needs a rebuild"))
        XCTAssertTrue(RAGService.reason(for: .noDocuments, guideLibrary: guide).contains("choose the \(guide) library"))
        XCTAssertFalse(RAGService.reason(for: .noDocuments, guideLibrary: nil).contains(guide))
    }

    /// The guide library is named to someone asking another library, and not to someone asking it.
    func testTheGuideLibraryIsNotNamedToSomeoneAskingIt() throws {
        let guide = try makeEmptyLibrary()
        let key = ContainerService.guideLibraryIdKey
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(guide.id.uuidString, forKey: key)
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: key) }
        let engine = RAGService(llmService: CountingModel())
        XCTAssertNil(engine.guideLibraryToChoose(from: UUID()), "it holds no guides")
        engine.documents = [
            Document(
                filename: "Guide.md", fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("Guide.md"),
                contentType: .text, containerId: guide.id)
        ]
        XCTAssertEqual(engine.guideLibraryToChoose(from: UUID()), ContainerService.guideLibraryName)
        XCTAssertNil(engine.guideLibraryToChoose(from: guide.id))
        engine.librariesNeedingIndexRebuild.insert(guide.id)
        XCTAssertNil(engine.guideLibraryToChoose(from: UUID()), "its index can't answer")
        engine.documents = []
    }

    // MARK: After a search

    /// Standard's exit when the search returned nothing, called as the pipeline calls it.
    func testAStandardSearchThatFoundNothingIsNotAnsweredByTheModel() async throws {
        let empty = try makeEmptyLibrary()
        let model = CountingModel()
        let engine = RAGService(llmService: model)
        func exit(_ question: String) async throws -> RAGResponse? {
            try await engine.handleNoRetrievedPassages(
                retrievedChunks: [], question: question, retrievalTime: 0.1, allowUngroundedFallback: true,
                ragQueryValue: RAGQuery(query: question), inferenceConfig: InferenceConfig(),
                pipelineStartTime: Date(), selectedId: empty.id, selectedName: empty.name, retrievalConfig: .default,
                embeddingProviderId: "test")
        }
        let refusal = try await exit("Who won the 1998 World Cup?")
        let refused = try XCTUnwrap(refusal)
        XCTAssertTrue(refused.generatedResponse.contains(RAGService.nothingFoundReason), refused.generatedResponse)
        XCTAssertTrue(model.prompts.isEmpty, "the model was asked")
        let greeting = try await exit("hi")
        XCTAssertNotNil(greeting)
        XCTAssertFalse(model.prompts.isEmpty, "a greeting is still answered")
    }

    /// "Is it OK?" is short words only, which the relevance check scores 0.5, so through 5.9 it was written from nothing.
    func testADeepThinkRunThatFoundNothingSearchesWiderAndThenSaysWhatStandardSays() async throws {
        let empty = try makeEmptyLibrary()
        let engine = RAGService(llmService: CountingModel())
        engine.currentQueryContainerId = empty.id
        var steps: [String] = []
        let result = try await AgenticOrchestrator(ragService: engine, qualityMode: .deepThink).execute(
            query: "Is it OK?", onStep: { steps.append($0.output) })
        XCTAssertTrue(result.refused)
        XCTAssertTrue(result.foundNothing)
        XCTAssertEqual(
            result.finalAnswer,
            RAGService.refusalText(reason: RAGService.nothingFoundReason, gatingDecision: "no_sources"))
        XCTAssertTrue(steps.contains { $0.contains("Fallback search") }, "the wider search didn't run: \(steps)")
    }

    /// A finished Maximum run that found nothing has Standard's words and badge, and is counted.
    func testAMaximumRunThatFoundNothingReadsAsStandardsAndIsCounted() async throws {
        let empty = try makeEmptyLibrary()
        let engine = RAGService(llmService: CountingModel())
        let question = "Who won the 1998 World Cup?"
        let context = await QueryRuntimeCoordinator(settingsStore: nil).resolveContext(
            question: question, qualityModeOverride: .maximum, isAppleFMService: false, cloudConsent: .notDetermined,
            forceAgentic: false, inferenceConfig: InferenceConfig())
        let response = try await engine.executeAgenticQuery(
            question: question, containerId: empty.id, config: nil, qualityMode: .maximum, runtimeContext: context)
        XCTAssertTrue(response.generatedResponse.contains(RAGService.nothingFoundReason), response.generatedResponse)
        XCTAssertFalse(response.generatedResponse.contains("didn't match your question"))
        XCTAssertEqual(response.metadata.gatingDecision?.contains("no_sources"), true)
        XCTAssertTrue(QuotaPolicy.countsAsMaximumRun(response.metadata))
    }
}
