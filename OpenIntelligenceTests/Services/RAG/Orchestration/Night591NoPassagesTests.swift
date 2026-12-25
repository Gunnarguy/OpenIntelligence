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
            "Nasılsın", "你好", "你能帮我吗？", "こんにちは。お元気ですか？", "안녕하세요", "yo", "Thx!", "Olá", "Cảm ơn bạn",
            "Chào bạn, bạn khoẻ không?",
        ] {
            XCTAssertTrue(QueryExecutionPlannerService.isSmallTalk(asked), asked)
        }
    }

    func testWhoAreYouIsSmallTalkInTheSameLanguages() {
        for asked in [
            "Who are you?", "Hvem er du?", "Vem är du?", "Wer bist du?", "Wie ben je?", "Qui es-tu ?", "Qui êtes-vous ?",
            "¿Quién eres?", "Chi sei?", "Quem é você?", "Kimsin?", "Bạn là ai?", "あなたは誰ですか？", "누구세요?", "你是谁？",
        ] {
            XCTAssertTrue(QueryExecutionPlannerService.isSmallTalk(asked), asked)
        }
        // "Who are they?" reads the same once its capital is gone, and it can be about the documents.
        XCTAssertFalse(QueryExecutionPlannerService.isSmallTalk("Wer sind Sie?"))
    }

    /// A word that's an ordinary word too is searched when nothing beside it says it's a greeting or a reply.
    func testAWordWithAnotherMeaningCountsOnlyBesideAClearPhrase() {
        for asked in [
            "Toll", "Toll!", "Prima", "Tack", "Vale", "Super", "Super, prima!", "Nice", "Nice again", "Salut", "Ola", "Tak",
            "Parfait", "Perfekt", "Bene", "Vale?", "了解",
        ] {
            XCTAssertFalse(QueryExecutionPlannerService.isSmallTalk(asked), asked)
        }
        for asked in [
            "Toll, danke!", "Prima, vielen Dank", "Hej! Tack!", "Vale, gracias", "Super merci", "Nice, thanks", "Salut, ça va ?",
        ] {
            XCTAssertTrue(QueryExecutionPlannerService.isSmallTalk(asked), asked)
        }
    }

    /// Vietnamese words differ by their marks alone.
    func testVietnameseIsComparedWithItsMarks() {
        XCTAssertTrue(QueryExecutionPlannerService.isSmallTalk("chào bạn"))
        XCTAssertTrue(QueryExecutionPlannerService.isSmallTalk("chào bạn".decomposedStringWithCanonicalMapping))
        for asked in ["chào bán", "chao ban", "cam on"] {
            XCTAssertFalse(QueryExecutionPlannerService.isSmallTalk(asked), asked)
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
        func forgetPrompts() { prompts = [] }
        func generate(prompt: String, context: String?, config: InferenceConfig) async throws -> LLMResponse {
            prompts.append(prompt)
            return LLMResponse(
                text: "An answer the model made up.", tokensGenerated: 6, timeToFirstToken: 0.01, totalTime: 0.01,
                modelName: modelName, toolCallsMade: 0)
        }
    }

    private func makeEmptyLibrary() throws -> KnowledgeContainer {
        try skipWhereTheLibraryIsAPersons()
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

        let refused = try await within(Self.answerLimit) {
            try await engine.query("Who won the 1998 World Cup?", containerId: empty.id, qualityModeOverride: .standard)
        }
        XCTAssertTrue(
            refused.generatedResponse.contains("This library has no documents yet."), refused.generatedResponse)
        XCTAssertTrue(model.prompts.isEmpty, "the model was asked")
        XCTAssertTrue(refused.retrievedChunks.isEmpty)
        // The SDK reads these two, and warns about an answer with no passage only when it isn't a refusal.
        XCTAssertEqual(refused.metadata.gatingDecision?.hasPrefix("no_documents"), true)
        XCTAssertTrue(
            ConversationContextRules.isRefusal(
                structuredAnswer: refused.structuredAnswer, gatingDecision: refused.metadata.gatingDecision))

        let greeted = try await within(Self.answerLimit) {
            try await engine.query("hi", containerId: empty.id, qualityModeOverride: .standard)
        }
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
        let standard = try await within(Self.answerLimit) {
            try await engine.query(question, containerId: empty.id, qualityModeOverride: .standard)
        }
        XCTAssertFalse(standard.generatedResponse.contains("keywords"), standard.generatedResponse)
        XCTAssertEqual(standard.structuredAnswer?.gapsBesideFactCheck, [], "the reason is in the text already")
        for mode in [RAGQualityMode.deepThink, .maximum] {
            let refused = try await within(Self.answerLimit) {
                try await engine.query(question, containerId: empty.id, qualityModeOverride: mode)
            }
            XCTAssertEqual(refused.generatedResponse, standard.generatedResponse, "\(mode)")
            XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(refused.metadata), "\(mode)")
        }
        XCTAssertTrue(model.prompts.isEmpty, "the model was asked")
    }

    /// Every question whose plan the model was about to be asked for, until the test ends.
    @MainActor private final class PlannedByModel { var questions: [String] = [] }

    private func watchThePlanner() -> PlannedByModel {
        let planned = PlannedByModel()
        let planner = QueryExecutionPlannerService.shared
        let before = planner.willAskModel
        planner.willAskModel = { planned.questions.append($0) }
        addTeardownBlock { @MainActor in planner.willAskModel = before }
        return planned
    }

    /// The passages are counted before the question is planned. The plan is a call to Apple's model, 6 to 9 seconds on
    /// the owner's iPhone, and through the first 5.9.1 builds an empty library waited for it.
    func testAnEmptyLibraryIsAnsweredBeforeTheModelPlansAnything() async throws {
        let empty = try makeEmptyLibrary()
        let planned = watchThePlanner()
        let model = CountingModel()
        let engine = RAGService(llmService: model)
        for mode in [RAGQualityMode.standard, .deepThink, .maximum] {
            // A question no other test asks, so the planner has no plan kept for it.
            let question = "Who won the 1998 World Cup, asked in \(mode.rawValue)?"
            let refused = try await within(Self.answerLimit) {
                try await engine.query(question, containerId: empty.id, qualityModeOverride: mode)
            }
            XCTAssertTrue(
                refused.generatedResponse.contains("This library has no documents yet."), refused.generatedResponse)
            XCTAssertTrue(model.prompts.isEmpty, "\(mode)")
            let greeted = try await within(Self.answerLimit) {
                try await engine.query("hi", containerId: empty.id, qualityModeOverride: mode)
            }
            XCTAssertFalse(model.prompts.isEmpty, "a greeting is still answered, \(mode)")
            XCTAssertFalse(greeted.generatedResponse.contains("This library has no documents yet."), "\(mode)")
            // Only these two: the app the suite runs in can plan questions of its own.
            XCTAssertFalse(planned.questions.contains(question), "\(mode)")
            XCTAssertFalse(planned.questions.contains("hi"), "\(mode)")
            model.forgetPrompts()
        }
    }

    /// A plan made by the rules for an empty library isn't kept, so the same question is planned by the model once there
    /// is something to search.
    func testAQuestionIsPlannedByTheModelOnceThereIsSomethingToSearch() async throws {
        let planned = watchThePlanner()
        let wasOff = DirectModelCallsForTesting.disabled
        DirectModelCallsForTesting.disabled = true
        addTeardownBlock { DirectModelCallsForTesting.disabled = wasOff }
        let question = "Which clause covers subletting, \(UUID().uuidString)?"
        for hasNothing in [true, false] {
            _ = try await within(Self.answerLimit) {
                await QueryRuntimeCoordinator(settingsStore: nil).resolveContext(
                    question: question, qualityModeOverride: .deepThink, isAppleFMService: false,
                    cloudConsent: .notDetermined, forceAgentic: false, inferenceConfig: InferenceConfig(),
                    hasNothingToSearch: hasNothing)
            }
            XCTAssertEqual(planned.questions.contains(question), !hasNothing)
        }
    }

    // MARK: Why the library can't answer

    func testALibraryStillImportingOrWithoutItsIndexIsNotCalledEmpty() throws {
        let library = try makeEmptyLibrary()
        let engine = RAGService(llmService: CountingModel())
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .noDocuments)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Lease.txt")
        XCTAssertNil(engine.unfinishedImportReason(verb: "Ask"))
        engine.ingestionItems = [IngestionItem(url: file, containerId: library.id, stage: .embedding)]
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .addingDocuments)
        XCTAssertEqual(
            engine.unfinishedImportReason(verb: "Ask"),
            "Your documents are still being added. Ask again when that's done.",
            "an action says so when there are no documents at all")
        engine.ingestionItems = [IngestionItem(url: file, containerId: library.id, stage: .paused)]
        XCTAssertEqual(engine.stateWithoutPassages(of: library.id), .importWaits, "nothing goes on until Continue")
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
        let states: [RAGService.LibraryWithoutPassages] = [
            .addingDocuments, .importWaits, .rebuildingIndex, .rebuildWaits, .indexWaitsForTheApp, .indexNeedsRebuild,
        ]
        for state in states {
            for asksForAnAction in [false, true] {
                let reason = RAGService.reason(for: state, guideLibrary: guide, asksForAnAction: asksForAnAction)
                XCTAssertFalse(reason.contains("no documents"), reason)
                XCTAssertFalse(reason.contains(guide), reason)
            }
        }
        // Nothing runs in these two, so neither says it does. An action's answer can be read with the app closed.
        for state in [RAGService.LibraryWithoutPassages.importWaits, .rebuildWaits] {
            let reason = RAGService.reason(for: state, guideLibrary: nil, asksForAnAction: true)
            XCTAssertTrue(reason.contains("Open OpenIntelligence"), reason)
            XCTAssertFalse(reason.contains("still being") || reason.contains("is being"), reason)
        }
        // The app makes the index again when the library is opened, and shows a Rebuild button only for the other one.
        let waits = RAGService.reason(for: .indexWaitsForTheApp, guideLibrary: nil, asksForAnAction: true)
        XCTAssertTrue(waits.contains("Open the library in OpenIntelligence"), waits)
        XCTAssertFalse(waits.contains("Rebuild"), waits)
        for (verb, inWords) in [("search", "search again"), ("check", "check again")] {
            for state in states {
                let reason = RAGService.reason(for: state, guideLibrary: nil, asksForAnAction: true, again: verb)
                XCTAssertTrue(reason.lowercased().contains(inWords), reason)
                XCTAssertFalse(reason.lowercased().contains("ask again"), reason)
            }
        }
        let paused = RAGService.reason(for: .importWaits, guideLibrary: nil)
        XCTAssertTrue(paused.contains("Tap Continue"), paused)
        XCTAssertFalse(paused.contains("Open OpenIntelligence"), "the chat is in the app already")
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
            try await within(Self.answerLimit) {
                try await engine.handleNoRetrievedPassages(
                    retrievedChunks: [], question: question, retrievalTime: 0.1, allowUngroundedFallback: true,
                    ragQueryValue: RAGQuery(query: question), inferenceConfig: InferenceConfig(),
                    pipelineStartTime: Date(), selectedId: empty.id, selectedName: empty.name,
                    retrievalConfig: .default, embeddingProviderId: "test")
            }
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
        let result = try await within(Self.answerLimit) {
            try await AgenticOrchestrator(ragService: engine, qualityMode: .deepThink).execute(
                query: "Is it OK?", onStep: { steps.append($0.output) })
        }
        XCTAssertTrue(result.refused)
        XCTAssertTrue(result.foundNothing)
        XCTAssertEqual(
            result.finalAnswer,
            RAGService.refusalText(reason: RAGService.nothingFoundReason, gatingDecision: "no_sources"))
        XCTAssertTrue(steps.contains { $0.contains("Fallback search") }, "the wider search didn't run: \(steps)")
    }

    /// The wider search finds a passage where the searches before it, run for real on an empty library, found none. The
    /// run goes on to check that passage and doesn't end as a run that found nothing.
    func testAPassageOnlyTheWiderSearchFindsIsRead() async throws {
        let empty = try makeEmptyLibrary()
        let engine = RAGService(llmService: CountingModel())
        engine.currentQueryContainerId = empty.id
        let text = "Rent is due on the first of the month."
        let passage = RetrievedChunk(
            chunk: DocumentChunk(
                documentId: UUID(), content: text, embedding: [0],
                metadata: ChunkMetadata(
                    chunkIndex: 0, pageNumber: 1, sectionTitle: nil, keywords: [], hasNumericData: false,
                    hasListStructure: false, wordCount: 9, characterCount: text.count)),
            similarityScore: 0.2, rank: 1, sourceDocument: "Lease.pdf", pageNumber: 1)
        let orchestrator = AgenticOrchestrator(ragService: engine, qualityMode: .deepThink)
        var asked: [String] = []
        orchestrator.widerSearchStandIn = { query in
            asked.append(query)
            return [passage]
        }
        var steps: [ThinkingStep] = []
        let question = "Who won the 1998 World Cup?"
        let result = try await within(Self.answerLimit) {
            try await orchestrator.execute(query: question, onStep: { steps.append($0) })
        }
        XCTAssertEqual(asked, [question], "it searches the person's own wording, once")
        XCTAssertFalse(result.foundNothing)
        XCTAssertTrue(steps.contains { $0.type == .searching && $0.output.contains("Found 1 chunks") })
        // The passage reached the relevance check, which says it's about something else.
        XCTAssertTrue(result.finalAnswer.contains("didn't match your question"), result.finalAnswer)
        XCTAssertFalse(result.finalAnswer.contains(RAGService.nothingFoundReason))
    }

    /// Through the first 5.9.1 builds a greeting that matched nothing was refused here and answered in Standard.
    func testAGreetingThatFoundNothingIsAnsweredInEveryMode() async throws {
        let empty = try makeEmptyLibrary()
        XCTAssertFalse(QueryExecutionPlannerService.isConversational("Bonjour"), "it's searched before it's answered")
        for mode in [RAGQualityMode.deepThink, .maximum] {
            let model = CountingModel()
            let engine = RAGService(llmService: model)
            let reply = try await within(Self.answerLimit) {
                let context = await QueryRuntimeCoordinator(settingsStore: nil).resolveContext(
                    question: "Bonjour", qualityModeOverride: mode, isAppleFMService: false,
                    cloudConsent: .notDetermined, forceAgentic: false, inferenceConfig: InferenceConfig())
                return try await engine.executeAgenticQuery(
                    question: "Bonjour", containerId: empty.id, config: nil, qualityMode: mode, runtimeContext: context)
            }
            XCTAssertTrue(reply.generatedResponse.contains("An answer the model made up."), reply.generatedResponse)
            XCTAssertFalse(reply.generatedResponse.contains(RAGService.nothingFoundReason), "\(mode)")
            XCTAssertEqual(
                reply.metadata.gatingDecision?.hasPrefix("no_documents"), true, "the badge Standard gives a chat reply")
            XCTAssertFalse(QuotaPolicy.countsAsMaximumRun(reply.metadata), "\(mode)")
        }
    }

    /// A finished Maximum run that found nothing has Standard's words and badge, and is counted.
    func testAMaximumRunThatFoundNothingReadsAsStandardsAndIsCounted() async throws {
        let empty = try makeEmptyLibrary()
        let engine = RAGService(llmService: CountingModel())
        let question = "Who won the 1998 World Cup?"
        let response = try await within(Self.answerLimit) {
            let context = await QueryRuntimeCoordinator(settingsStore: nil).resolveContext(
                question: question, qualityModeOverride: .maximum, isAppleFMService: false,
                cloudConsent: .notDetermined, forceAgentic: false, inferenceConfig: InferenceConfig())
            return try await engine.executeAgenticQuery(
                question: question, containerId: empty.id, config: nil, qualityMode: .maximum, runtimeContext: context)
        }
        XCTAssertTrue(response.generatedResponse.contains(RAGService.nothingFoundReason), response.generatedResponse)
        XCTAssertFalse(response.generatedResponse.contains("didn't match your question"))
        XCTAssertEqual(response.metadata.gatingDecision?.contains("no_sources"), true)
        XCTAssertTrue(QuotaPolicy.countsAsMaximumRun(response.metadata))
    }
}
