# Architecture Atlas: corrections through 2026-12-24

This is a record. Each entry holds a passage taken out of the [Architecture Atlas](../OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md), word for word, with the date it was corrected and the reason. An entry dated 2026-12-24 was replaced when I checked the page against version 5.9's code. The passages describe older versions, or were wrong, so don't use them for how the app works today. Line numbers and evidence tags in them are the ones they had. Newest first.

### 2026-12-24

- **2026-12-24, §1.** Replaced because the counts were of July 2026 and the page no longer calls itself canonical. Was: The OpenIntelligence Architecture Atlas is the canonical representation of the repository's components, execution flows, and system boundaries. It was generated via a strict evidence-based static analysis protocol. The system is composed of 270 Swift components divided into 30 subsystems, with high-risk boundaries located in iCloud sync, StoreKit entitlements, and Private Cloud Compute (PCC) routing.
- **2026-12-24, §2.** Replaced by a count of 5.9's files: these were the July 2026 audit's numbers. Was: **App Intents/Siri/Shortcuts**: 9 components
  - **Apple Foundation Models**: 8 components
  - **OCR/extraction**: 13 components
  - **PCC routing/consent**: 3 components
  - **SQLite/FTS storage**: 1 component
  - **StoreKit**: 8 components
  - **app lifecycle**: 6 components
  - **background tasks**: 2 components
  - **billing/entitlements**: 4 components
  - **chat UI**: 19 components
  - **chat persistence**: 3 components
  - **citations/source rendering**: 20 components
  - **context packing**: 1 component
  - **diagnostics/telemetry**: 27 components
  - **document import**: 11 components
  - **embeddings**: 13 components
  - **export/reporting**: 1 component
  - **generation**: 7 components
  - **iCloud/workspace sync**: 13 components
  - **ingestion queue**: 10 components
  - **library/container management**: 15 components
  - **onboarding**: 5 components
  - **reranking/fusion**: 5 components
  - **retrieval**: 38 components
  - **semantic chunking**: 4 components
  - **settings**: 13 components
  - **tests**: 6 components
  - **vector storage**: 3 components
  - **verification gates**: 3 components
  - **docs/audits**: 0 components (Markdown/CSV files)
- **2026-12-24, §3.** The app has no view models between its screens and its services, except one on a developer screen. Was: **UI Views** depend on **ViewModels**.
  - **ViewModels** inject **Services** (e.g., `RAGService`, `WorkspaceSyncService`).
  - **Services** interface with **Storage** (`SQLiteFullTextService`, `BNNSVectorDatabase`).
  - **Storage** interfaces with **File System** (`Application Support`).
- **2026-12-24, §4, `RAGService`.** The counts were of 2026-11-05. Was: `RAGService`: Core retrieval-augmented generation orchestrator. (Since 2026-11-05 its code is split by job across `RAGService.swift` and fifteen new `RAGService+*.swift` files, beside the three that existed (`+KnowledgeRetrievalEngine`, `+Streaming`, `+TextStreaming`),, and `AgenticOrchestrator` across nine files; `Docs/ai/ARCHITECTURE.md` maps them.)
- **2026-12-24, §4, `EmbeddingProviderDefaults`.** True for 5.7: the Core AI copy was retired in 5.8. Was: `EmbeddingProviderDefaults` *(added 2026-10-10, 5.7)*: the one place that says which copy of the bundled sentence model a new library uses, Core ML on iPhone and iPad and Core AI on macOS 27, and that the two are copies of one model (`areCopiesOfOneModel`), so auto-tuning does not move a library between them. Asked by `SettingsStore`, `ContainerService.defaultContainer`, `AdaptiveEmbeddingOptimizer` and `RAGService.evaluateEmbeddingShift`. `[evidence_level: test_verified (LargeLibraryCostTests); code_verified for the callers, confidence: high, evidence_source: EmbeddingService.swift]`
- **2026-12-24, §4, `PassageGenerations` and the cluster names.** In 5.9 the merge calls it, and `placeClusterLabels` replaced the function named here. Was: ; not yet called by the sync merge (`WorkspaceSyncService+Merging.swift`, hard boundary). `hideClusterLabelsThatCollide` (`SceneConstruction.swift`) runs after `keepAxisLabelsInView` each frame.
- **2026-12-24, §4.** Taken out of the list of services because it is gone. Was: `EvidenceThreadDebugService` *(removed 2026-10-21, 5.7)*: a diagnostics-only service for `EvidenceThreadStore` that no other file referenced.
- **2026-12-24, §4, `WebPageFetchService`.** The adapter download is gone and a pasted address uses it too. Was: called by `IngestURLIntent` and `AddToLibraryIntent`. `[evidence_level: code_verified, confidence: exact, evidence_source: WebPageFetchService.swift]` A grep of `OpenIntelligence` for `URLSession` on 2026-10-09 finds it here and in three places outside the import path (the App Store rating snapshot, the adapter download and the local-server model client). `[evidence_level: code_verified, confidence: high, evidence_source: that grep; it does not rule out a download made another way]`
- **2026-12-24, §4, `RAGQueryScope`.** Scoped questions have been run since. Was:  No scoped question has been run; the action's own last check on the returned passages is what guarantees the limit until one has.
- **2026-12-24, §4, `LibraryWidget`.** 5.9's widget bundle lists it (`OpenIntelligenceLiveActivitiesBundle.swift:12`) and both entitlement files carry the app group. Was: *(added 2026-10-15, 5.7, the Live Activities extension and the app, iPhone and iPad; not in the widget bundle until the App ID carries the app group)*
- **2026-12-24, §4, `LibraryWidget`.** Was:  `OpenIntelligenceLiveActivitiesBundle` does not list the widget yet: without the app group a device build has no container, so it is added in the same commit as the entitlement.
- **2026-12-24, §5.** One debug view it lists is gone (removed 2026-10-20) and the rest is now one sentence. Was: SwiftUI Views use `@EnvironmentObject` and `@AppStorage` heavily for dependency injection and state sharing.
  - `EvidenceThreadDebugView`: Standalone SwiftUI view for Evidence Threads local store diagnostics (removed in 5.7 on 2026-10-20: nothing referenced it).
- **2026-12-24, §5, glossary.** `GlossaryTermID` has 31 cases in 5.9. Was: 24 terms, each defined in a
- **2026-12-24, §6.** Replaced with what is saved. Was: `ChatMessage`: JSON serialized and stored locally.
  - `EvidenceThread` (active): Isolated JSON files per thread.
- **2026-12-24, §8.** Says which tasks. Was: `BGTaskScheduler` used for indexing sweeps. An import
- **2026-12-24, §8, 2026-11-04.** Superseded in 5.8 itself on 2026-11-19: every answer submits the task. Was:  With the model setting on the device the app submits no `BGContinuedProcessingTask` for an answer (`OpenIntelligenceApp` `beginUserInitiatedQueryHandler`), so iOS shows no card of its own beside the app's Live Activity; the 30-second background time's expiry marks the answer paused.
- **2026-12-24, §9, the wait before a pass.** Superseded on 2026-11-16, when the pass moved off the main thread. Was: The pass still reads and writes its lists on the main actor. Before it does, `waitUntilSyncFilesAreFree`
- **2026-12-24, §9, the Atlas as a chart.** The heading read as if the chart were how the Atlas draws; the entry above it had changed that a day later. Was: **How the Atlas draws its 3D map, changed 2026-10-19 for 5.7**: the card
- **2026-12-24, §9, what a cut-off save leaves.** The entry of 2026-10-12 above it changed both: nothing is trimmed or cleared at load (`BNNSVectorDatabase.swift:351-397`). Was: `saveToDisk` writes new vectors before the metadata that lists them, and `loadFromDisk` trims a vectors file that holds more whole vectors than the metadata lists. A save ended between the two writes used to leave metadata for more chunks than there were vectors, which the loader answered by deleting the library's whole store; it now loads as it was before that save. Fewer vectors than the metadata lists still clears the store.
- **2026-12-24, §10, entitlement and quota.** 5.2 shipped with it on 2026-09-10. Was: Source enablement and generic arm64 iPhoneOS compilation are complete; signed installation/distribution verification is pending. `[evidence_level: build_verified+sdk_verified+user_confirmed, confidence: high_for_source_unverified_for_distribution,
- **2026-12-24, §10, Library Settings.** The code is in another file since the split, and the wording claimed more than the card shows. Was: **PCC Fallback UI & Subsystem Diagnostics**: A dedicated iCloud execution consent fallback panel is integrated in `ContainerSettingsSheet+Sections.swift` using `self.settings` scope visibility. An AI Subsystem Diagnostics card in the library settings displays real-time readiness status of the sentence embedding model, acceleration targets, Rust-backed tokenizer parser, vocabulary metrics, and exact citation byte offsets. `[evidence: code_verified, exact, ContainerSettingsSheet+Sections.swift]`
- **2026-12-24, §10, `supportsPrivateCloudCompute`.** A history aside about a card that is gone. Was: the About capability list, `ModelInfoCard` (removed in 5.7 on 2026-10-20: nothing referenced it), and the
- **2026-12-24, §11, Keychain.** `KeychainStorage` has no callers in 5.9, and the app holds no API keys. Was: **Keychain**: Strictly used for API keys, not entitlements. `[evidence: code_verified, exact]`
- **2026-12-24, §12, the actions.** Twenty-two was 2026-10-12, during 5.7. Was: **5.7, written 2026-10-09 (`RAGAppIntents.swift` was named by the owner that day).** Twenty-two actions in the built metadata.
- **2026-12-24, §12, what the actions return.** Counted again in 5.9. Was: Seventeen of the twenty-two return a value (`ReturnsValue` on 17 of the 22 `perform()` functions under `Services/Agentic`, counted 2026-10-12; fifteen before the two image actions did). "Add a Document",
- **2026-12-24, §12, the journal.** The patch it waits for is not in 5.9 (`RAGAppIntents.swift:480`), so the sentence now says that. Was: `RAGAppIntents.swift` is unchanged: an `intent.longRunning` span in `AskActionRunner.runLong`, a `mode` field on `intent.QueryDocumentsIntent` and `import.statusAsked` in `DocumentImportStatusIntent` are written as a patch that waits for the owner to name the file, and the three rules that need them say so.
- **2026-12-24, §13.** Only one of the three was named. Was: All documentation cross-references have been moved to `DOCUMENTATION_CONSISTENCY_AUDIT.md`.
- **2026-12-24, §16, module graph.** The app has no view models between its views and its services. Was: ```mermaid
  graph TD
    UI[UI Views] --> VM[ViewModels]
    VM --> RAG[RAGService]
    VM --> Sync[WorkspaceSyncService]
    RAG --> SQLite[SQLiteFullTextService]
    RAG --> Vector[BNNSVectorDatabase]
    RAG --> LLM[LLMService]
  ```
- **2026-12-24, §16, query flow.** The diagram named a view model and two functions that don't exist, and the three dated notes above it are now the list below it. Was: **5.6, 2026-10-07: three changes after generation.** (1) The answer cleanup in `LLMService` (`deduplicateProseBlock`, `collapseFuzzySimilarSentences`, `collapseRepetitiveTemplates`) splits with `AnswerSentenceSplitter` and returns the text untouched unless it removes a repeat; sentences whose numbers or codes differ are never repeats. (2) `VerificationGateService.runGateE` passes on Gate B's claims when its similarity ratio is the only condition that failed and every claim is supported. (3) The bubble and the response details read the gating string through one classifier, `VerificationOutcome`, with a Not Checked state; inline citations are linked by chunk id through `CitationLinker`. Entries and evidence: `CHANGELOG.md`, 5.6. `[evidence_level: code_verified, confidence: high for what the code does, unverified on device]`

  **5.7, 2026-10-15: the badge reads Fact Check's claims.** `VerificationOutcome.from(gatingDecision:claims:)` reads a passing gate outcome against the claims Gate B checked: with none supported it is `partial` when any claim is partial and `notSupported` otherwise. The bubble, the response details and the rating and plan prompts (`ReviewPromptService.isVerified`) all read it. Entries and evidence: `CHANGELOG.md`, 5.7. `[evidence_level: test_verified (VerificationOutcomeTests, ReviewPromptServiceTests), confidence: high for what the code does, unverified on device]`

  **5.7, 2026-10-20: labels number the passages an answer keeps, in the order the context reads them.** For the Standard path and its needle rescue the sentence extractor (`RAGService.extractRelevantSentencesOffMain`, `numberByUse`) fills each label's number in after packing, by the order the sources are written in the context (`numberedLabels`; first by their place among the sources used, then later that night by the order the context reads them), while Deep Think's windows keep the routed passage's place, and `RAGEngine.assembleContext` numbers the passages it keeps in the order it places them (it now chooses what fits in rank order and only then places those, best first and second best last, and the trace logs which candidates it kept in label order through `RAGService.candidatePlaces`); both had numbered by candidate, so a label could open the wrong passage or none. A cloud envelope numbers its evidence by rank, and the Standard answer and Deep Think's steps now keep its passages in that order (`RAGService.passages(_:inTheOrderOf:)`). `finalizeResponse` logs a label past the answer's passages and leaves the text. `CitationLinker`, the source-list half of `AnswerShareFormatter` and `AnswerPreview` live in `Services/RAG/Citations`, so the engine target has them: an answer item handed to Shortcuts lists what its labels point at, as Share and Copy do. Entries and evidence: `CHANGELOG.md`, 5.7; `Docs/ai/DECISIONS.md`, 2026-10-20. `[evidence_level: test_verified (CitationLabelNumberingTests, AnswerShareFormatterTests, OIEntityMappingTests), confidence: high for what the code does, unverified on device]`
  ```mermaid
  sequenceDiagram
    participant User
    participant VM as ViewModel
    participant RAG as RAGService
    participant LLM as LLMService
    User->>VM: Enters Query
    VM->>RAG: generateResponse()
    RAG->>LLM: execute()
    LLM-->>RAG: stream
    RAG-->>VM: update
    VM-->>User: Output
  ```
- **2026-12-24, §16, ingestion flow.** The limit is a PDF of more than 10 MB (`RAGService+Import.swift:234`), and other types have their own. Was: "< 10MB"
- **2026-12-24, §16, chat persistence.** A message doesn't write itself: `RAGService` saves the conversation as an Evidence Thread. Was: ```mermaid
  sequenceDiagram
    participant Chat as ChatMessage
    participant Disk as Local Storage
    Chat->>Disk: Serialize to JSON array
  ```
- **2026-12-24, §16, routing diagram.** The color is `.orange` (`MessageBubbleV2.swift:637`). Was: "Amber On-device fallback badge"
- **2026-12-24, §17, the embedding model.** These dated notes stood on top of each other; the section now says in one place what 5.9 does. Was: **5.8 (2026-11-18): a rebuild in place now survives sync, and a Granite library whose vectors are still another model's is repaired.** Through `f5759e4d` `WorkspaceSyncService.mergeVectorChunks` kept the first copy of a passage it met and met the iCloud copy first, and a rebuild in place keeps every passage's id, text and `createdAt`. So the next sync pass wrote the iCloud copy's old vectors back over each rebuild, and the iCloud copy never changed (owner's iPhone, 2026-11-14 16:43:06 re-embedded 126 passages, 16:43:10 local store rewritten and "Shared vector store already current") [measured]. That the 2026-11-14 note's five libraries "his Mac had finished minutes earlier" were the Mac's rebuilds undone the same way is [inferred] from the code; no Mac trace was read. The rebuild now dates each passage one millisecond after its own time (`DocumentChunk.reembedded`), the merge keeps the newer copy of a passage by id or by document, place and text (ties keep the iCloud copy), and a passage stored without a time decodes as the oldest. `RAGService.storedVectorsAreAnotherModels`, called from the index-health check (`checkVectorsAndDocuments`) once a launch per Granite library until a check under the live model revision finds its vectors live, embeds one stored passage of each document again (at most 64 documents) and re-embeds in place, through the self-healing queue, the documents whose passage scores under 0.5 (`StoredVectorModelCheck.anotherModelCeiling`); once per model revision, after which a library still failing, or one whose repairs were stopped, shows the rebuild banner (`StoredVectorModelCheck.repairAction`). A library it flagged is the only place Gate E may decline to judge (`RAGService.librariesWithAnotherModelsVectors`, `passageVectorsMayBeAnotherModels`). Libraries that translate before embedding are skipped (the translation is not stored). `[evidence_level: test_verified (VectorMergeKeepsReembeddedVectorsTests, StoredVectorRepairTests, GraniteGroundingFloorMeasurementTests), measured (device trace), confidence: high for the mechanism; the repair not yet seen on a device]`

  **5.8 (2026-11-14): a device does not rebuild a library whose vectors are already the live model's.** `EmbeddingModelRecord` is kept per device, so a device with no record rebuilt a library even after another device had rebuilt it and iCloud had brought those vectors: the owner's iPhone re-embedded five libraries his Mac had finished minutes earlier (phone trace 16:11 to 16:14, each "a model before 5.8"). Before queueing the rebuild, `RAGService.storedVectorsAlreadyMatchLiveModel` embeds two passages of every document again (`StoredVectorModelCheck`: stored prefix plus content, passages of 80 to 1,500 characters that fit the model uncut) and compares them with the stored vectors. Every one at cosine 0.95 or more records the model and skips the rebuild; any miss, a document with no testable passage, or a library that translates before embedding rebuilds as before. Journal `index.modelCheck` carries the lowest similarity. Measured in the iOS 27 Simulator with the Core ML model: a fresh import's vectors 1.000, the same passages under other vectors 0.082. Not measured: vectors written on a Mac and read on an iPhone. `[evidence_level: test_verified (StoredVectorModelCheckTests, FiveChecksSimulatorTests.testStoredVectorsFromTheLiveModelAreRecognised_andOtherVectorsAreNot), confidence: high for the rule, the cross-device figure open]`

  **5.8 (2026-11-12): the bundled embedder is IBM's granite-embedding-small-english-r2 on Core ML, and the Core AI copy is retired.** MiniLM-L6-v2, in both its Core ML and Core AI copies, was trained on MS MARCO, whose terms allow non-commercial research only (the owner's rule 1). `EmbeddingModel.mlpackage` is now Granite (two fixed-shape functions, `len256` and `len512`; CLS vector and L2 normalisation in the graph; 8-bit linear weights, 48.7 MB; cosine 0.99990 against Hugging Face; built by `scripts/build_embedding_model.py`), loaded from a fixed path (`RerankerModelLocation`). `CoreAISentenceEmbeddingProvider.isAvailable` is false, `EmbeddingModel.bundle` is an empty placeholder (`Package.swift` lists it), and `EmbeddingService.forProvider` resolves the Core AI id to Core ML, so a Core AI library takes the provider-change branch of `resolveEmbeddingContext` (vectors cleared, rebuilt). A Core ML library whose vectors came from another model is told apart by `EmbeddingModelRecord` (per device) and is rebuilt at once, not flagged: the new model's query vectors cannot search the old model's. The check runs in `evaluateSemanticIndexHealth`, at launch and on a library switch, so the rebuild starts when the library is opened, and it re-embeds the stored passages in place rather than re-importing each file (`RAGService.modelChangeRebuildContainerIds`); the store is not cleared first, because it holds the only complete copy of the passages' text. The library open at launch is checked 3 s after launch (`observeContainerChanges`). Everything below describes the Core AI path as it was through 5.7. `[evidence_level: code_verified, confidence: high]`

  **5.8, 2026-11-08, background compute units.** A background import without a GPU grant (`IngestionExecutionProfile.continuedProcessingCPUOnly`) runs Core ML on the CPU and the Neural Engine (`DeviceCapabilityService.backgroundComputeUnits`, used by `preferredComputeUnits` and `embeddingComputeUnitsDuringIngestion`); it was the CPU alone. iOS 27 needs `com.apple.developer.background-tasks.continued-processing.inference` for any Neural Engine use in the background, and the app has it since 2026-11-05. Measured on an M3 Pro, the embedding model at 512 tokens: 12.6 ms CPU only, 7.7 ms CPU and Neural Engine. The GPU stays off in that profile. `[evidence_level: code_verified, measured (Mac); confidence: medium: the iPhone background speed is not yet measured]`

  **5.8, 2026-11-18, the units follow the app.** The background units were chosen only when an import began, so an import started in front kept a model loaded for all units after the app was left, and with no GPU grant its predictions waited until the task expired (owner's iPhone, 2 min 20 s). `CoreMLSentenceEmbeddingProvider.loadedModels()` now reads `isBackgroundCPUSafeIngestionProfileActive` on each embed during an import and reloads for `backgroundComputeUnits` or for the import's own units (`ingestionForegroundUnits`) when it changes. The ingestion-mode state (`isIngestionMode`, `wantedComputeUnits`, `ingestionForegroundUnits`, `hasLoadedModel`) is guarded by `modeLock`, not `modelLock`, so a mode switch on the main actor never waits for a load (a 10 s watchdog kill on the iPhone the same day); lock order `modelLock` then `modeLock`. `[evidence_level: measured (iPhone journal, trace and crash report), code_verified; confidence: medium; the iPhone background run after the change not yet seen]`

  **5.8, 2026-11-19, outside an import too.** The 2026-11-18 rule applied only during an import. A question being answered when the app left kept the model loaded in front for all units, and the source check's embedding waited 2 min 10 s with no answer (owner's iPhone, 08:17:44 to 08:19:54, and again 08:12:40 to 08:14:51) until the background time ended. `CoreMLSentenceEmbeddingProvider.loadedModels()` now loads `DeviceCapabilityService.embeddingComputeUnitsInBackground` for any embed in the background and the device's own units again for the next embed in front, unless a failed prediction moved the model to the CPU. "In the background" is `DeviceCapabilityService.isAppInBackground`, set by `ContentView` on every scene-phase change on iPhone and iPad (the import profile flag is true only during a background import), and the retry after a failed prediction loads the background units first when the app is there. The first load, a pending switch and an import running in the background without a continued-processing task follow the same flag (09:25, a first embed after an install loaded all units in the background). `prediction(from:length:model:)` also checks at the start of every prediction: a model on the GPU while the app is in the background reloads with the background units before predicting. `[evidence_level: measured (phone trace), build_verified; confidence: medium until an answer left mid-check is seen finishing on device]`

  **5.8, 2026-11-19, the background form is compiled in front.** That switch compiled the background form from nothing the first time after an install: 41.3 s on the owner's iPhone (10:36:36 to 10:37:17), longer than the 27 s of background time iOS gave, so a question asked while leaving paused until he came back. `EmbeddingModelWarmup` now calls `CoreMLSentenceEmbeddingProvider.prepareBackgroundForm()` after preparing the front form, which loads the model once with the background units (iOS devices only, and only where they differ from the front units) and lets it go; Core ML keeps the compiled form, so the switch on leaving loads it in a fraction of a second. `[evidence_level: measured (phone trace) and build_verified; confidence: medium until a question asked while leaving, after a fresh install, is seen finishing]`

  **5.8, 2026-11-19, warm-up on coming forward.** `EmbeddingModelWarmup` and `RerankerWarmup` also start a second after the app comes to the front, once per launch (`scheduleOnForeground`, `ContentView` on `.active`), so a launch into the background no longer leaves the first question to pay the first loads. `[evidence_level: build_verified; confidence: medium]`

  **5.8, 2026-11-19, a rate limit and Siri.** The rate-limit ladder in `RAGService+Generation.swift` waits for the app to come forward only for an answer asked in Chat (`RAGService.answerAskedInChat`); a question from Siri or Shortcuts asks once to come forward (`bringAppForwardForConsent`) and otherwise runs its retries and fails, so `AskControl`'s heartbeat no longer keeps an action alive with no work behind it. `[evidence_level: measured (phone trace 09:15:13), build_verified; confidence: medium]`

  **5.8, 2026-11-08, embedding input.** Every import path embeds a passage as `RAGService.passagePrefix` writes it: the document's `[name]`, then its trusted section path (`[A > B]`) or section title, then the passage. The normal import (`buildEmbeddingInputs`), the rebuild (`RAGService+Deletion`) and both streamed paths (`importLargePDFStreamed`, `importLargeTextStreamed`) call it; the streamed paths wrote `"<file name>: "` with no section. Stored vectors are not changed: a passage gets the new prefix when its file is imported again. `[evidence_level: code_verified; confidence: high; retrieval effect not measured]`

  **5.8, 2026-11-04.** `EmbeddingService.forProvider` hands every Core ML service one provider, `EmbeddingService.sharedCoreMLProvider`, as the Core AI path already used `CoreAISentenceEmbeddingProvider.shared`. It built a new `CoreMLSentenceEmbeddingProvider` on every call, and each new one loaded the tokenizer and the 43 MiB model again before its first vector; a search calls `forProvider`, so a Deep Think answer paid about 0.6 s per sub-query for it on the owner's iPhone (trace 2026-11-04 14:18:32 to 14:18:45, four sub-queries). Same weights and the same vectors outside an import. An import's ingestion mode now switches the shared provider's compute units for the import's length, so a question asked during an import, or a file attached in Chat while the queue imports, embeds on those units, within the cosine of at least 0.99 that `IngestionModeSwitchTests` pins between them rather than bit for bit. Imports from the queue run one at a time, and `RAGService.addDocument` counts the imports using each provider (`ingestionModeHolders`), so ingestion mode is switched back only when the last one ends. `[evidence_level: code_verified + measured (the reloads, iPhone trace), confidence: high for the cause; the saving on the device is not yet measured]`

  **5.8, 2026-11-05.** `CoreMLSentenceEmbeddingProvider` is `nonisolated` and `@unchecked Sendable`, with `@concurrent` `embed` and `embedBatch`. Before, the module default put it on the main actor, so tokenizing, pooling and normalizing ran on the main thread one passage at a time. Its shared state is locked: `model`, `loadedComputeUnits`, `wantedComputeUnits` and `isIngestionMode` under `modelLock`, the tokenizer reference under `tokenizerLock`; the buffer pool was already an actor. `isAvailable` checks the bundle only. Measured in the Simulator, where Core ML runs on the CPU: +49% passages a second, vectors bit-identical (`EmbeddingConcurrencyIdentityTests`); not yet measured on the Neural Engine or GPU of a device. `embedBatch` loads the model once before fanning out, so a reload (up to about 2.4 s) does not block every task of the batch on `modelLock`. The app also carries `com.apple.developer.background-tasks.continued-processing.inference` (2026-11-05), which iOS 27 requires for any Neural Engine use in the background. The App ID needed the Background Inference capability first (`BACKGROUND_PROCESSING_INFERENCE`), switched on at developer.apple.com, because the App Store Connect API's `capabilityType` cannot set it and Xcode's automatic signing reported the entitlement as "not found" until it was on. `[evidence_level: code_verified + measured (Simulator), confidence: high]`

  **5.8, 2026-11-05, retrieval.** Deep Think's merge of its five searches (`AgenticOrchestrator.executeMultiQuerySearch`) breaks a tie in the blended score by first appearance across the searches, so the same question keeps the same twenty passages; parent expansion looks up neighbours in the result's own document. `DeepThinkRetrievalGoldenTests` holds both: 703 of 703 single searches identical before and after, 57 of 57 merged searches identical across passes and launches after. The Atlas keeps its library profile for unchanged inputs (`LibraryVisualizationEngine.analyzedInputs`) and starts a new one only after a running answer ends. `[evidence_level: measured, confidence: exact]`

  **5.7, 2026-10-21.** `EmbeddingService.generateEmbeddings(for:cacheDirectory:progressHandler:)` can keep each batch of 16 vectors in a folder, keyed by a SHA-256 of the provider, the dimension and the batch's texts; `addDocument` passes the import's checkpoint folder so a resumed import reads back the batches it already embedded. `[evidence_level: code_verified, confidence: medium]`

  **5.7, 2026-10-21.** `CoreMLSentenceEmbeddingProvider`'s ingestion mode no longer reloads the model where it is switched (`RAGService.addDocument`, on the main actor, 2.36 s on the owner's iPhone): `enableIngestionMode` and `disableIngestionMode` record the wanted compute units and `loadedModel()` reloads on the next embed, under the same lock, off the main thread. `[evidence_level: measured (the hang), test_verified (IngestionModeSwitchTests), confidence: high]`

  **Which copy of the model a new library uses, changed 2026-10-10 for 5.7.** iPhone and iPad: the Core ML provider. Mac (macOS 27): the Core AI provider. The choice is `EmbeddingProviderDefaults.preferredSentenceProviderId` in `EmbeddingService.swift`. Reason: on an iPhone 16 Pro Max the Core AI copy ran at 88 passages a second on the GPU (it fails the Neural Engine's validation at its attention-mask step) and 5 on the CPU, and the Core ML copy at 116 to 121 on the Neural Engine and 84 to 104 on the CPU alone. A library keeps the copy it was built with; auto-tuning no longer moves a library between the two (`EmbeddingProviderDefaults.areCopiesOfOneModel`). The statements below about Core AI being the iOS 27 default describe 5.0 to 5.6. `[evidence: measured, device benchmark 2026-10-10; test_verified, LargeLibraryCostTests; not yet seen in a real import]`
- **2026-12-24, §17, the tokenizer and MiniLM.** Written when MiniLM was the model. It described the Core AI copy as the one iOS 27 uses, which ended in 5.8. Was: **The tokenizer is part of this boundary, and it disagreed with the model for the life of the
  feature.** Both compiled models declare input shape `[1, 512]` (`scripts/compile_core_ai_model.py`
  exports `torch.ones((1, 512))`), and both Swift providers pad to `maxSequenceLength` 512 themselves.
  Until 2026-08-17 the bundled `tokenizer.json` files capped `truncation.max_length` at 128 and also
  carried `"padding": {"strategy": {"Fixed": 128}}`.

  Three consequences, all from the padding block:

  - **55% of library content never reached the embedder.** Median chunk measures 273 tokens against a
    128 cap; 125 of 139 live chunks were truncated.
  - **`DocumentProcessor.countTokens` returned a constant**, since it reads `encode().count` and a
    padded encode is always the pad width. Logged `maxTokens=128/430` on 3,910 of 3,910 ingestions.
  - **Mean pooling averaged `[PAD]` into every vector**, because the provider builds its attention mask
    over already-padded ids.

  **The boundary rule this establishes:** three artifacts must agree, and only one of them is Swift.
  The model's declared input shape, the provider's `maxSequenceLength`, and the tokenizer's
  `truncation`/`padding` are a single contract. Changing any one without the others is silent. Read the
  artifact rather than the code that consumes it: the shape lives in the `.mlpackage` protobuf, the
  tokenizer limits in `tokenizer.json`, and neither is visible from Swift.

  `DocumentProcessor.verifyTokenizerCounts` now guards the counting half at load. Nothing yet guards
  the shape half; a startup comparison of `MLModel.modelDescription` input shape against the
  tokenizer's limit would close it.

  **Dimensionality is unaffected by any of the above.** Vectors remain 384-wide and
  `BNNSVectorDatabase`'s fixed-stride format is untouched. Sequence length and embedding dimension are
  independent, and conflating them would turn a re-embed into a format migration.

  - **Core AI Integration**: Silicon-native zero-copy sentence embeddings are generated via `CoreAISentenceEmbeddingProvider.swift` using dynamic `NDArray` and `InferenceFunction.run(inputs:)` graph execution on iOS 27 / macOS 27+ Apple Intelligence SDK. Access and selector selection availability are stabilized via shared instance caching and an awaitable readiness gate in `ContainerSettingsSheet`. The exported PyTorch graph output is explicitly bound to "embeddings" in `compile_core_ai_model.py` and correctly parsed from the MLFeatureProvider dictionary in Swift. `[evidence: code_verified, exact, CoreAISentenceEmbeddingProvider.swift, compile_core_ai_model.py]`
  - **The two providers now compute the same thing, and did not until 2026-08-18.** Core AI runs
    `main.mlirb` and Core ML runs the `.mlpackage`, both over the same `all-MiniLM-L6-v2` weights.
    Until the mean-pooling re-export, Core AI took `input_ids` only and returned
    `last_hidden_state[:, 0, :]` — the CLS position — while Core ML took `attention_mask` and
    mean-pooled in Swift. `all-MiniLM-L6-v2` is trained for mean pooling, so the two paths produced
    genuinely different vectors from identical weights, and **every retrieval figure measured before
    2026-08-17 came from the CLS path** without anyone knowing which had run. The export now averages
    over a real attention mask and the provider passes one; `strings` on the new `main.mlirb` lists
    `input_ids`, `attention_mask` and `embeddings`, where the previous artifact listed only the first
    and last. `EmbeddingProviderAgreementTests` pins the two providers to cosine > 0.99 on identical
    text, but **skips in the simulator** — Core AI resolves no model resource there and sets
    `isModelLoadingFailed` before attempting a load, so this invariant is device-only and the vectors
    themselves remain unverified. A benchmark-only override in
    `EmbeddingService.forProvider`, keyed on the `benchmarkEmbeddingProvider` user default and set
    only by `DebugRAGValidationHarness` from a launch argument, makes the two comparable in one run;
    it is absent in a shipping app. Paired over 21 comparable cases the swap moved `vector r@1` from
    0.000 to 0.571, 12 better and 0 worse, exact two-sided sign test p = 0.0005.
    `[evidence: measured+code_verified, exact, BenchmarkRuns/coreml-provider vs tokfix via
    scripts/compare_benchmark_runs.py; EmbeddingService.swift forProvider]`
  - **Resource Packaging**: The compiled model is bundled as `EmbeddingModel.bundle` (a raw folder structure bypassing Xcode's build-time `mlassetc` version-gate checks that otherwise block minimum deployment targets below 27.0) and dynamically loaded at runtime. `[evidence: code_verified, exact, Package.swift, CoreAISentenceEmbeddingProvider.swift]`
  - **Provider routing is no longer a quality decision.** Through 5.6 `EmbeddingService` routed iOS/macOS 27+ to
    Core AI and older systems to Core ML. **From 5.7 the default follows the platform:**
    `EmbeddingProviderDefaults.preferredSentenceProviderId` answers Core AI on macOS 27 and Core ML on
    iPhone, iPad and older systems, and an existing library keeps the provider it was built with
    (`Docs/ai/DECISIONS.md`, 2026-10-10). Until 2026-08-18 that meant the newer OS got the worse path
    while the correct one was labelled a fallback, so upgrading degraded retrieval. With both
    providers mean-pooling, the routing chooses a framework rather than a quality tier.
    `[evidence: code_verified, exact, EmbeddingService.swift provider selection; compile_core_ai_model.py]`
  - **Adaptive Auto-Tuning**: Through 5.6 `SettingsStore` and `RAGService` recommended and switched to the Core AI provider on supported hardware, falling back to `CoreMLSentenceEmbeddingProvider` on older targets. From 5.7 they ask `EmbeddingProviderDefaults`, and auto-tuning never moves an existing library between the Core ML and Core AI copies of the model (`EmbeddingProviderDefaults.areCopiesOfOneModel`, asked by `RAGService.evaluateEmbeddingShift`), because a provider change clears a library and embeds it again. Ingestion mode scoping is strictly enforced per-document in `RAGService.addDocument()` to bypass global configuration conflicts. `[evidence: code_verified, exact, SettingsStore.swift, RAGService.swift]`
- **2026-12-24, §17, streaming.** It described 4.5 and 4.5.1 with names that aren't in the source (`importDocument`, `NSRecursiveLock`), and a note of 2026-09-24 said so. Was: In v4.5, `RAGService.importDocument` was refactored to support batched extraction via `importLargePDFStreamed`. `DocumentProcessor` accepts a `pageRange` and processes chunks dynamically, bypassing memory limits for large PDF extraction and Vector DB Upserting. Fixed FTS5 index truncation and page offset mapping errors during streaming batch ingestion, ensuring fully searchable large documents. <!-- verify-doc-claims: ignore: historical v4.5 record; current state in the note below -->
  In v4.5.1, resolved concurrency race conditions and deadlocks on Apple Silicon by introducing thread-safe `NSRecursiveLock` serialization around CGImage rendering in `LayoutAwareExtractor`, `StructuredDocumentParser`, and `PageComplexityAnalyzer`.
  Current state, checked 2026-09-24 at `d5cc916`: no `importDocument` function exists in Swift source; the import entry point is `RAGService.addDocument(at:context:trackingId:manageProcessingState:)`, which hands a PDF over 10 MB to `importLargePDFStreamed` in `RAGService+Streaming.swift`. No `NSRecursiveLock` exists in Swift source either; each of the three types above serialises CIImage-to-CGImage rendering with an `OSAllocatedUnfairLock` named `renderLock`. Whether the names recorded above were accurate for v4.5 and v4.5.1 is not checked here. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService.swift@d5cc916:5607, :5939-5941; RAGService+Streaming.swift:19; LayoutAwareExtractor.swift:89, :218; StructuredDocumentParser.swift:43, :663; PageComplexityAnalyzer.swift:183, :885; repo-wide grep for importDocument and NSRecursiveLock]`
- **2026-12-24, §17, the Core AI warm-up.** `EmbeddingModelWarmup` prepares the Core ML model since 5.8, and the wait between batches moved to "Batches". Was: **5.7 (written 2026-10-09).** `EmbeddingService.generateEmbeddings` waits 120 ms between its batches of 16 while iOS 27 reports `systemPrefersReducedResourceUsage` (`SystemResourceAdvice`). No provider changed, and the wait is zero when the flag is clear, on iOS 26 and on the Mac. `[evidence_level: build_verified, confidence: high, evidence_source: EmbeddingService.swift generateEmbeddings; SystemResourceAdviceTests for the wait itself]`

  **5.7: the Core AI model is prepared after launch when the system's cache has no entry for it (written 2026-10-09).** `EmbeddingModelWarmup.scheduleAfterLaunch`, called from `OpenIntelligenceApp`, waits four seconds, then on iOS 27 and macOS 27 asks `AIModelCache.default` whether it holds the bundled model and, only when it does not, calls `AIModel.specialize(contentsOf:)` at utility priority and logs how long that took. It skips the work while `SystemResourceAdvice` says the system wants less. The provider, a behaviour-critical file, is not edited: it still loads on first use, and finds the entry made here. `[evidence_level: build_verified for the Mac and device SDKs, confidence: medium, evidence_source: EmbeddingModelWarmup.swift; the CoreAIDelegates interface in the Xcode 27.0 SDK]`

  Measured on a Mac (macOS 27.0) on 2026-10-09 with a command-line probe on the same 86 MB bundle: the first `AIModel(contentsOf:)` took 0.49 s and left an entry in the cache, a second process loaded in under 0.01 s, and so did a third that reached the model through a link with another name, so the cache follows the model and not the link's address. `[evidence_level: measured, confidence: medium, evidence_source: BenchmarkRuns/2026-10-09-session-cache-probe/results.txt and caiprobe.swift (local)]` Not measured: an iPhone, where the first preparation is the cost this is meant to move, and the load after a system update. The new log line is how a device shows it.
- **2026-12-24, §17, the X-Ray.** Nothing runs on Core AI since 5.8. Was: lights the chip its provider runs on through `HardwareActivityType.embeddingActivity(providerId:)`: the Neural Engine for Core ML, the GPU for Core AI, the CPU for Core ML in the Simulator or a background import without the GPU and for NaturalLanguage; until then every embedding lit the Neural Engine.
- **2026-12-24, §17, provider names.** It described MiniLM's names and measurements of 2026-10-18. Was: **Where the provider names reach a person (2026-10-18).** Library Settings named a Core AI library "Apple Natural Language" (`ContainerSettingsSheet.friendlyProviderName` had no Core AI case), About showed its raw id, the 384D option said "ANE accelerated" for both copies, and `AdaptiveEmbeddingOptimizer`'s rationale gave NLContextualEmbedding a "15-25% accuracy boost" no run in the repository measured. Each now names the provider and where it runs: Core ML plans MiniLM onto the Neural Engine (150 of 161 operations) and Core AI runs it on the GPU (`BenchmarkRuns/2026-10-18-compute-plan`, M3 Pro). The Atlas's embedding view reads the library's `embeddingDim` where it passed a fixed 512. `[evidence_level: code_verified, plus measured for the plan on one M3 Pro, confidence: high, evidence_source: ContainerSettingsSheet.swift, AboutView.swift, AdaptiveEmbeddingOptimizer.swift, AdaptiveVisualizationsView.swift]`
- **2026-12-24, §20, the modes.** The notes corrected on 2026-10-20 are folded in, and the table is new. Was: Recorded 2026-08-14. The three quality modes are a deliberate compute ladder and the boundary
  between them is by design; what this section records is what happens *inside* the two modes that are
  supposed to be agentic.

  - **Standard is single-shot on purpose, and that is correct.** One retrieval pass, chunks packed into a
    character budget, one answer generation, `Agentic: NO`. No model decides to search again and no
    tool is attached once context is assembled. Code rules can still search again inside that pass: a
    wider search when the first looks weak, a keyword retry when the top score is under 0.45, a BM25
    pass for "list all" questions and a corrective lexical or page search, each triggered by its own
    rule. Besides the answer it can make a citation retry, one repair call, continuation passes when an
    answer stops early, and, for a lookup whose gates failed, the source-only check's two on-device
    calls. It is the fast, cheap tier and it is not supposed to reach for tools or let a model decide to
    retrieve again. (Corrected 2026-10-20: this said "one retrieval" and "one generation".) Since 5.8 the
    source-only check's two calls are skipped, in every mode, where the check could only keep the answer: below
    the 85% coverage floor that `SourceOnlyAnswerService.candidateCoverageBeforeModel` works out with no model call,
    for a question that is not a precise-value or state question (`RAGService.sourceOnlyVerdict`).
    `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService.swift@1e379aa:13135-13328, :14098-14182, :14636-14755, :14769-14775, :16289-16374, :16868-16876 at 1e379aa, LLMService.swift@1e379aa:1149-1162, SourceOnlyAnswerService.swift:364-442]`
    Do not read the items below as an argument for making it
    agentic. `[evidence: code_verified, exact, device trace 2026-08-14 message D74F98E4; RAGService useAgentic gate]`
  - **Deep Think and Maximum are where the agentic loop is supposed to fire.** The rest of this section
    is about those two modes only.
- **2026-12-24, §20, the reranker's setup card.** The copies were cleared once per app version until 2026-11-13; since then only when a model changes (`ModelCompileCache.swift:44-57`). Was:   install 20.8 to 59.7 s (journal `reranker.load`, eight launches). The cache is per installed binary, so each
    development build compiles again and a release user sees the card once per update. (Corrected 2026-11-12: Core ML keys the compiled form by the model's location, not the binary; the phone compiled again on most launches with no install between, about 30 loads of 20 to 130 s, and kept 202 copies, 1.47 GB. The model now loads from one fixed path, `RerankerModelLocation`, so the form is found again; whether that ends the per-launch compile on the phone is checked by relaunching it.) The first launch of each app version clears Core ML's compiled copies (`ModelCompileCache`, from the app's initializer in `OpenIntelligenceApp.swift`, before any model loads), since a new version recompiles once regardless. `RerankerWarmup` holds iOS
- **2026-12-24, §20, per device.** 5.8 gave every device the same target and steps on 2026-11-16 (`DeviceCapabilityService.swift:1227-1238`), and the paragraph still described the tiers. Was:   **Per device (2026-10-18).** In Deep Think the chain runs one session per distinct window of its
    passages and stops at 8 sessions at most on every device
    (`AgenticPolicyService.maxSessionsForMode`, `min(8, sessionCount + 4)`), so a 20-passage pool at
    four passages a window gives about 5. In Maximum, when the first search grades good, the same chain
    runs with the unlimited preset, whose ceiling is 50, over windows of the same pool. (Corrected
    2026-10-20: this said the chain stops at 8 sessions on every device, in both modes.) What
    `DeviceCapabilityService.optimizedAgenticConfig` changes by device is the confidence the run aims
    for, by tier (85% on `.baseline`, the A17 Pro; 90% on `.enhanced`, A18 and M1-family Macs; 92% on
    `.advanced`; 95% on `.ultraAdvanced`), the step budget (`maxSteps` 5, 8, 10, and 12 to 32 by memory on the top tier), which picks the chain's starting length
    (`.standard`, 4 sessions, below 8 steps; `.deep`, 5, from 8) and caps sub-queries at `maxSteps - 2`,
    and the token budget (`maxTotalTokens`: 20,000, 32,000, 40,000, and 56,000 to 128,000 by memory),
    which only the decomposed pipeline and recursive research read, never the chain or Maximum's loop.
    Settings, the thinking stream's planning line ("up to N steps") and the
    Device & Performance pill ("N max sessions") showed `maxSteps` as a session count until 5.7: 5 on
    an iPhone 15 Pro and 13 on an 18 GB M3 Pro. The Self-RAG check after the chain keyed on that
    budget too (`maxSteps >= 8`), so Deep Think on an A17 Pro skipped it; from 2026-10-19 it keys on the mode
    (`AgenticOrchestrator.runsDeepThinkSelfRAG`, `DeepThinkSelfRAGTests`), so every device runs it.
- **2026-12-24, §20, research and the notes around it.** Seven dated notes sat inside one bullet, two of them in the middle of a sentence. Each is now its own entry, with the 2026-10-20 correction (two call sites, not one) in the text. Was: **The one genuine loop is a fallback, now gated on measurement rather than prose.**
    `executeRecursiveResearch` implements the real thing: it asks the model to decide, parses
    `.answer` or `.search(query)`, and re-retrieves on demand. It has two call sites,
    both reached only in Deep Think and only after the chain has finished: research after a chain from
    an excellent first search (up to 5 rounds), and the research call inside Deep Think's Self-RAG loop
    after an excellent or good one (up to 3 rounds a call, and from 5.8 one call an answer: a second retry
    verdict stops the loop, since research takes only the question; through 5.7 at most two calls, the third strike
    stopping it). Maximum reaches neither. (Corrected 2026-10-20: this said
    exactly one call site, which the 2026-10-18 note below already contradicts.)
    `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:387-473, AgenticOrchestrator.swift:527-576, AgenticOrchestrator.swift:640, AgenticOrchestrator.swift:746, AgenticOrchestrator+SelfRAG.swift:485-559]`
    `[evidence_level: grep_verified, confidence: exact, evidence_source: grep -rn "executeRecursiveResearch(" OpenIntelligence OpenIntelligenceTests finds only AgenticOrchestrator.swift:573 and AgenticOrchestrator+SelfRAG.swift:547]`
    **Changed 2026-08-14:** that call was gated solely on
    `answerIndicatesRetrievalMiss(chainResult.finalAnswer)`, a string heuristic scanning the answer
    for hedging. It fails in both directions: a confidently wrong answer contains no hedging so the
    loop never ran, and a grounded synthesis that correctly notes a gap does, which is how a 91%
    confidence answer came to be discarded in favour of a raw evidence dump. Meanwhile `FactBank` had
    already decomposed the query into sub-questions, tracked which the evidence answered, and compared
    that to the coverage target the chain uses for its own early stop. All of it was computed and
    discarded. `ReasoningChainResult` now carries `evidenceCoverage`, `evidenceCoverageTarget` and
    `unansweredQuestions`, and the gate fires when the chain finished below its own target. The prose
    heuristic is retained as an additional trigger, because it catches a case coverage cannot see:
    retrieval that confidently returned the wrong subject, where every sub-question reads as answered.
    Research is now aimed at the unanswered sub-questions rather than re-running the original query.
    `[evidence: code_verified, exact, AgenticOrchestrator.swift ReasoningChainResult and the recursive-research gate; FactBank.subQuestionConfidence]`
    **Changed 2026-10-14, for 5.7:** research's answer replaced the chain's synthesis whenever it kept
    a citation, and a synthesis without citation markers had none to keep, so on 2026-09-23 a
    3,372-character synthesis gave way to a wrong one-line answer. `researchMayReplaceSynthesis` now
    lets an answer under a quarter of a synthesis of 400 characters or more replace it only when what
    the answer adds beyond the question's own words is mostly (60 percent) in the synthesis too; a
    number written as a word counts as its digits. `[evidence: test_verified, AnswerReplacementGuardTests; not run on a Deep Think benchmark]`
    **Changed 2026-10-18, for 5.7:** the Self-RAG loop's research call, the second of
    `executeRecursiveResearch`'s two call sites and the one Deep Think reaches (`maxIterations: 3`),
    had kept only `shouldAcceptReplacement`. Both of its replacement points now go through

  **5.9, 2026-12-03, every evidence label carries the page, and the Self-RAG loop logs the answer it sets aside.** Deep Think and Maximum build their evidence in the compact form (`compact: true`), which named the file and dropped the page, so a "which page" question could only be answered with a page written into some passage's own text (in a multi-language manual, another booklet's table or figure label). `SessionEvidencePlan.block` and `sourceReference(for:)`, the reasoning chain's raw-passage fallback, `RAGEngine`'s compact blocks and sentence extraction's compact labels now write `(file, p.N)`, `(file)` when a passage has no page. The two "kept the answer over research's" lines in `AgenticOrchestrator+SelfRAG.swift` now include the first 200 characters of the research answer, so the choice can be judged from the trace. `[evidence_level: code_verified, test_verified (SessionEvidencePlanTests), measured (the manual's cleaning question: Deep Think names pages 16 and 17, before neither), confidence: high]`

  **5.8, 2026-11-19, "[S#]" is removed from every agentic answer.** `cleanupFinalAnswer` runs `removingPlaceholderCitations` first: the prompts' placeholder "[S#]", copied by the on-device model in place of real labels, is removed with any "as documented in" that only led into it. `[evidence_level: measured (owner's iPhone screenshots 13:46 and 13:47) and test_verified, confidence: high]`

  **5.8, 2026-11-19, research instructions never replace an answer.** `parseResearchDecision` reads a decision reply that carries both "[ANSWER]" and "[SEARCH: ...]" as the search, and `AgenticOrchestrator.shouldAcceptReplacement` turns away any replacement carrying either token, which covers both call sites of `executeRecursiveResearch` (the chain's and the Self-RAG loop's). On the owner's iPhone "[ANSWER] All three quality modes are: Maximum, Free, and Pro. [SEARCH: quality modes]" had replaced an uncited Deep Think synthesis that was right. `[evidence_level: measured (phone trace 13:09:29) and test_verified (AnswerReplacementGuardTests), confidence: high]`
    `loopResearchVerdict`, which applies the first site's checks (`researchMayReplaceSynthesis`,
    `shouldAcceptReplacement`, the evidence-dump and retrieval-miss checks), and the loop stops with its
    answer when research's answer doesn't agree with it rather than running research again. `[evidence: test_verified for loopResearchVerdict, AnswerReplacementGuardTests; code_verified for the two call sites; not run on a Deep Think question]`
    **Changed 2026-11-05, for 5.8:** a `.keep` still let the loop go round, check the unchanged answer again and run
    research a second time, and research takes only the question, so that run repeated the first. On the owner's
    iPhone on 2026-11-05 two of three loops did this and kept the same answer both times (9.3 s and 4.7 s for the
    second run; the second time the same 2,295-character decision prompt and the same 648 tokens in and 23 out).
    `loopMayRunResearch` now lets the loop run research once; the check after it still runs, with the passages research
    added. `[evidence: test_verified for loopMayRunResearch, AnswerReplacementGuardTests; code_verified, AgenticOrchestrator+SelfRAG.swift:525; artifact_derived for the two loops, his iPhone trace 2026-11-05 13:05 and 21:48 PT; the fixed loop not yet run on a device]`
    **2026-11-13:** the final step's prompt (both the source-passage prompt and the notes-only system prompt) opens with `AgenticOrchestrator.answerFirstInstruction`, one sentence that answers the question with its value and label before the full answer, and adds `noFalseAbsenceInstruction`; `RetrievalAblation.answerFirst` switches both off for the paired benchmark. `[evidence_level: code_verified, confidence: high]`
    **Maximum, 2026-11-13:** `synthesizeFinalUnlimitedAnswer` puts the top retrieved passages (labelled by their place in `sourceChunks`, fitted with `ChainSynthesisEvidence.choose`) before its claim bank (`maximumSourcePassagesPrompt`, `finishFinalUnlimitedAnswer`), and skips the claim-bank refinement on that path; `RetrievalAblation.maximumSourcePassages` switches it off. `[evidence_level: code_verified, confidence: high]`
- **2026-12-24, §20, Standard's packing.** The numbering defect it described is fixed in 5.9. Was: **A separate concern, not to be confused with the above.** Standard's context packing has its own
  defects, and they are packing defects rather than agency defects: the budget drops chunks past its
  limit, "Needle Rescue" scavenges sentences from the dropped ones into leftover space, and rescue
  labels its sources `[S1...]` over its own array while the packed chunks already use `[S1...]` over
  theirs. A device trace on 2026-08-14 shows an answer citing `[S5]` and `[S6]` against four attached
  chunks. Fixing that does not require making Standard agentic and should not be bundled with it.
  `Docs/RETRIEVAL_PIPELINE.md` item 13 records the related finding that sentence selection runs
  downstream of every stage the benchmark measures.
- **2026-12-24, §20.** "The highest-risk file in the repository" had no measurement behind it, and the helpers around the loops have tests now. Was: **Not a recommendation.** Promoting the loop out of its fallback position, or giving reasoning
  sessions tools, is an architecture change in the highest-risk file in the repository, on a path with
  no test coverage. This section exists so that decision is made against what the code does.
- **2026-12-24, § Model Parameters.** Six line references had moved, so I read them again in 5.9's source. Was: the files and lines named in the table, read 2026-11-18]`
- **2026-12-24, §22.** The work is finished. Was: being cut into methods in the same file, one step per commit, each a move that changes no behaviour: every commit
- **2026-12-24, § Maximum, the compute profile.** The label changed on 2026-11-11 (`DeviceCapabilityService.swift:38-42`). Was: With the Compute Profile set to Maximum, the app
- **2026-12-24, § Maximum, the compute profile.** Import was measured on 2026-11-11, and 5.8 shipped with the profile. Was: Until this change the profiles only chose which chips may run a job. None of it is measured: benchmark day
  (2026-11-11) compares Maximum with Balanced, and it ships only if it reads and finds at least as well.
  `[evidence_level: code_verified, confidence: low until measured]`

### 2026-11-16

- **2026-11-16, §9, the pass runs off the main thread.** Was:  The 11-03 entry below says the pass read and wrote its lists on the main actor: true then, superseded by this.

### 2026-11-04

- **2026-11-04, §17, a Mac gap.** Fixed for 5.7. Was: **Known remaining macOS gap.** (Corrected 2026-11-04: fixed for 5.7. The `#else` branch draws the page into a Core Graphics bitmap context at 2x, so the Vision refinement runs on the Mac. `[evidence_level: code_verified, confidence: exact, evidence_source: PageComplexityAnalyzer.swift:1056-1099]` What follows describes 5.6.) `PageComplexityAnalyzer.renderPageForAnalysis` returned `nil` on macOS (`#else return nil`), and both production call sites reach it via `analyzeBatch`, which passes no `pageImage`. The Vision refinement pass in the complexity analyzer therefore never runs on macOS and `isMixedModeScanned` is permanently false there. Vision merges with `max(...)`, so macOS scores pages as less visual than iOS would, never more. Tracked in the roadmap as a classification-accuracy defect, not scheduled into v5.1. `[evidence: code_verified, exact, PageComplexityAnalyzer.swift:1045-1072 and :294-307]`

### 2026-10-20

- **2026-10-20, page header.** The header, its status, its file count of 2026-08-05 and its list of corrections. Was: **Read this file by section, never whole** (it is large): `grep -n '^## ' Docs/OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md`, then the section a task touches. Routes in `Docs/AuditArtifacts/RepoOS/change_impact_matrix.csv` name the section.

  **Documentation status:** Generated from the July 2026 audit, whose artifacts are in `Docs/AuditArtifacts/ArchitectureAtlas/` (this file is registered there as the Phase 8 map in `ARTIFACT_REGISTRY.csv`); **not regenerated as a whole since**, but corrected and extended in place through 2026-11-07 (every code citation and named symbol checked against the code that day; 432 corrected), each change dated where it is made, and the code wins where a section here disagrees with it. This file does not track the shipped version: read `Docs/SHIPPED_VERSION.json` (`app_store` for what is live, `in_review` for what is submitted). `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md` outranks this file where the two disagree (canonical §1).
  **Component count is drifting.** The 270 figure below came from the audit's component definition at generation time. As of 2026-08-05 the tree holds **278 first-party Swift files** (301 including vendored `swift-transformers`). Those are not necessarily the same metric, so treat 270 as the audit's number rather than a current count, and re-run the audit before quoting either figure publicly. `[evidence_level: code_verified_for_the_file_count, confidence: exact_for_files_unverified_for_component_parity]`
  **Corrected 2026-10-20 against the code at `1e379aa`:** in section 20, Standard's single-shot bullet (it searches again by rule and can make more than one model call), the chain's session count and the token budget no loop reads, the title-routing menu, `executeRecursiveResearch`'s two call sites, and "The gap" paragraph (the coverage gate, the quality branch, about five sessions on an iPhone). Also the config Deep Think's orchestrator gets ("Adaptive generation profiles", item 3), section 10's PCC sentence, section 16's ingestion diagram (two keyword-index writes, a flat vector file), the gates' callers in section 4, and the entity index in section 5. Each correction is marked where it is made.
- **2026-10-20, §4, `NumericValueExtractor`.** Was: Called by `VerificationGateService.runGateC` and `evaluateClaim`, which Standard runs and, from 5.7, Deep Think and Maximum run as a label unless the source-only check replaced or refined the answer, and by `SourceOnlyAnswerService` (the check Deep Think and Maximum run afterwards for a lookup that is not source-locked). (Corrected 2026-10-20: this said the gates were Standard's alone.) `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService.swift@1e379aa:11214-11262, :18205-18252, :19521-19524 at 1e379aa, v5.6.0 RAGService.swift has no verifyAgenticAnswer]`
- **2026-10-20, §5, deleting a library.** Was: chunks, vectors, Spotlight entries and entity-index rows (corrected 2026-10-20: nothing in this build writes the entity index, because `EntityIndexService.indexChunk` and `indexChunks` have no callers outside that file, so the rows are only ones an earlier build saved), and its iCloud copy where it has one, and
- **2026-10-20, §10, post-retrieval plan.** Was:  (Corrected 2026-10-20: this said only the synthesis stage may target PCC.)
- **2026-10-20, §16, ingestion flow.** Was: **Corrected 2026-10-20:** the diagram showed one indexing step after chunking. The document's whole text (and, for a multi-page PDF, each page) reaches the keyword index before the text is cut, and each passage's row comes after its vectors are stored. The vectors are kept in arrival order in one flat file per library, rewritten whole at each save, with no index: a search compares the question with every vector. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor.swift@1e379aa:987, :1008-1009, :1046, RAGService.swift@1e379aa:7894, :7981 at 1e379aa, BNNSVectorDatabase.swift:32-36, :1040-1042, :1108-1120]`
- **2026-10-20, §20, the routing turn.** The menu holds up to 1,800 characters and the model picks up to 8; the line numbers had moved too. Was:   `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:53-57, AgenticOrchestrator+ReasoningChain.swift:290-294, AgenticOrchestrator+ReasoningChain.swift:429-440, AgenticOrchestrator+ReasoningChain.swift:465, AgenticOrchestrator+Retrieval.swift:620, AgenticOrchestrator+Research.swift:114, AgenticPolicyService.swift:299-305]`
    **Partially corrected 2026-08-14:** the chain now opens with a routing turn
    (`routeChunksByTitle`) that shows the model the section titles of what retrieval found, as many as
    fit an 1,800-character menu and only when at least four are listed, and lets it pick up to 8 to
    read first (corrected 2026-10-20: this said every title, with a free choice). A title costs ~50 characters against several hundred for body text,
    so twenty titles fit in one window where three chunks do not. The model therefore chooses the
    reading order, which cosine similarity previously chose on its behalf before anything was read.
    It reorders and never drops, so a wrong choice costs ordering rather than evidence. It is still
    one retrieval and still no tools mid-session, so this is narrower than agency: the model picks
    from what it was given rather than asking for more. `disableToolsForSession = true` is hardcoded, so the model has no tools in any
    session and cannot request anything. The registered exact-match tools (`count_pattern`,
    `search_exact_pattern`) are therefore unreachable from a reasoning session.
    `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+ReasoningChain.swift:60-178 (routeChunksByTitle), AgenticOrchestrator+ReasoningChain.swift:623 (disableToolsForSession), AgenticOrchestrator+ReasoningChain.swift:231-440 (the sessionContexts loop)]`
- **2026-10-20, §20, the gap.** Was: **The gap, stated precisely.** In Deep Think and Maximum, the modes that exist specifically to buy
  more compute, the extra compute is spent re-reading one retrieval rather than acting on it. In Deep
  Think that retrieval is up to five searches, each through the full pipeline and fused into 20
  passages, and the chain runs only when they grade excellent or good: a moderate search gets one
  synthesis and a low one Speculative RAG. The chain is then one session per distinct window of those
  passages, at most 8 and about 5 on an iPhone. Maximum's own loop, after an excellent search, gathers
  one larger pool (a 50-passage search and up to three variations of 20) and reads three unread
  passages a session, up to 50. Neither gives a session a tool. That is more inference, not more
  agency. The loop that would make it agency is reachable only after the sessions finish, and only in
  Deep Think: research when the chain ends below its own sub-question coverage target or its answer
  reads like a miss (excellent searches only), and the research call in the Self-RAG loop. (Corrected
  2026-10-20: this said eight sessions, and that research runs only if a regex over the final answer
  decides the sessions failed, which the 2026-08-14 coverage gate above had already changed.)
  `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:180, AgenticOrchestrator.swift:386-985, AgenticOrchestrator.swift:527-533, AgenticOrchestrator+Retrieval.swift:1055-1137, AgenticOrchestrator+SelfRAG.swift:547, AgenticOrchestrator+ReasoningChain.swift:429-440, AgenticOrchestrator+ReasoningChain.swift:623, AgenticOrchestrator+Maximum.swift:590-593, AgenticOrchestrator+Maximum.swift:919-937, AgenticOrchestrator+MultiChain.swift:17-57, AgenticPolicyService.swift:99-126]`
- **2026-10-20, § Adaptive generation profiles.** Was: 3. **It reaches every mode, by two different routes.** *Corrected 2026-09-11; it reached Standard
     only when first written.* On the Standard path the gate sits **below** the `if useAgentic`
     return and mutates `inferenceConfig` directly. Deep Think and Maximum leave before that point
     through `executeAgenticQuery`, which reads neither `inferenceConfig` nor the `config` parameter
     for generation: it builds `optimizedConfig` from the device's tier for Deep Think
     (`DeviceCapabilityService.optimizedAgenticConfig()`) and from `qualityMode.agenticConfig`, the
     `.unlimited` preset, for Maximum, and takes only the routing choice from `config`
     (`UserRoutingPreference(config:)`). `RAGQualityMode.agenticConfig`'s `.thorough` for Deep Think is
     never used. (Corrected 2026-10-20: this said `optimizedConfig` comes from `qualityMode.agenticConfig`
     in both modes.) `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService.swift@1e379aa:10790, :10864-10872 at 1e379aa, RAGQualityMode.swift:178-183]`
     Placing the gate
     above the branch, which is where it was first written, mutated a local the agentic path never
     reads **while logging the change as though it had landed**, which is this repository's recurring
     failure shape.

### 2026-10-19

- **2026-10-19, §4, `passagesFromKnownDocuments`.** Was:  *(Updated 2026-10-19: Deep Think and Maximum search through `executeFullRetrievalPipeline`, not `searchDocumentsRaw`, and it now checks its result; the retrieval cascade, the keyword retry and `semanticSearch` apply it too; the passage list the later steps of a question read leaves such passages out (`chunksOfListedDocuments`); and `enrichImportedDocument` no longer stores an overview or suggested questions for a document deleted while they were written (`enrichmentTargetState`). Detail in the same section of `Docs/RETRIEVAL_PIPELINE.md`.)*

### 2026-10-14

- **2026-10-14, §15, Design B.** Was: since 5.7. **Corrected 2026-10-14:** through 5.6 the store saved
- **2026-10-14, §15, constraint.** Said the same thing as the Design B line. Was: **Resolved in 5.7 (2026-10-14):** the store saved in `<Application Support>/EvidenceThreads/` while sync reads `localRoot/EvidenceThreads/` under `<Application Support>/OpenIntelligence`, so threads never reached iCloud, and a thread save never started a sync pass. The store now saves in the folder sync reads and moves earlier threads there (`EvidenceThreadStore`), and `coordinatedWriteData` posts `.localWorkspaceDidChange` for its saves. **Verify on devices:** create a conversation in an iCloud library on one device and confirm it appears on a second.
- **2026-10-14, §16, Evidence Threads placement.** Was: Resolved 2026-10-14 (5.7): through 5.6 the store wrote one level above the folder `WorkspaceSyncService.synchronizeEvidenceThreads` reads, so the sync edge above moved nothing; the store now writes `<Application Support>/OpenIntelligence/EvidenceThreads/<containerId>/`, the folder that edge reads. A conversation reaching a second device is still to be observed. `[evidence_level: code_verified+test_verified, confidence: medium, evidence_source: EvidenceThreadStore.swift; WorkspaceSyncService.swift]`

  Historical note: earlier planning artifacts proposed `LocalCache/EvidenceThreads/` with no sync (Phase 1A local-only design). Phase 1B relocated threads to `Application Support/EvidenceThreads/<containerId>/` with bidirectional iCloud Drive sync. `[evidence: code_verified, exact, Docs/AuditArtifacts/Implementation/phase_1b_1c_1d_post_implementation_verification.md, WorkspaceSyncService.swift]`
