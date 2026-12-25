# Architecture map

This page says where each part of the app lives and which document describes it, so you don't have to read the whole
set. `Docs/OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md` has the detail. This page describes version 5.9 (build 519),
except where a line gives another version. Line numbers were read in 5.9's code on 2026-12-24 and they move, so search for the symbol.
Older wording and its correction notes are in
`Docs/Archive/ARCHITECTURE_corrections_through_2026-12-24.md`.

`[evidence_level: code_verified, confidence: high, evidence_source: OpenIntelligence/ at v5.9.0 (23c4815b)]`

## Targets, and why it matters

The project has seven targets: the app, `OpenIntelligenceEngine`,
`OpenIntelligenceLiveActivities`, `OpenIntelligenceShare`, `OpenIntelligenceCapture`, `OpenIntelligenceTests` and
`OpenIntelligenceUITests`. Two of them share the main tree:

- **`OpenIntelligence`**, the app.
- **`OpenIntelligenceEngine`**, an Xcode framework target (`Package.swift` is a separate manifest) whose synchronized root groups include
  `Services/RAG` but not `Services/Evaluation`.

This decides where a new file goes. A type referenced by a file in the Engine target must live in a folder the
Engine target also builds. That's why `RetrievalTraceCollector` sits in
`Services/RAG/Retrieval/` and not beside the metrics that score it. Check target membership
before you add a file.

`OpenIntelligenceLiveActivities` is a separate widget extension.

`OpenIntelligenceCapture` (folder `OpenIntelligenceCapture/`, iOS only, since 5.7) is the Lock Screen
camera, a `LockedCameraCaptureExtension` opened by the "Scan into Library" control
(`OpenIntelligence/App/ScanIntoLibraryIntent.swift`). `CaptureExtension.swift` declares the
extension; `CaptureViewfinder.swift` holds its screen and a `UIImagePickerController` camera that
writes each page as a JPEG to the capture session's folder. The extension has no network and no app
group, so the app picks those pages up on its next launch (`Features/Camera/LockedCaptureImport.swift`).
`[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligenceCapture/CaptureExtension.swift:13-24, CaptureViewfinder.swift:50-54, project.pbxproj:24 platformFilter = ios]`

## Where each area lives

| Area | Source | Owning document |
|---|---|---|
| Process-wide stores and the engine | `OpenIntelligence/App/AppServices.swift`: `AppServices.shared` (5.8, 2026-11-03) builds once per launch the app's `RAGService`, `WorkspaceSyncService`, `ContainerService`, `EntitlementStore`, `SettingsStore` and `ModelResolutionService`, and every window's `ContentView` observes them; before, each window built its own set and each set started its own launch work. `[evidence_level: code_verified, confidence: exact, evidence_source: AppServices.swift:14-55]` | Atlas §9 |
| Mac window shell | `OpenIntelligence/App/ContentView.swift` `macWindowContent` (5.8, 2026-11-18): on macOS a `NavigationSplitView` replaces the iPhone and iPad `TabView`; its sidebar is `MacSidebar` in `App/MacShell.swift` (areas, libraries, the open library's conversations), sidebar and menu-bar requests reach screens through a per-window `MacShellCommands` (environment `macShellCommands`), and each area is kept once built with `macAreaIsActive` telling it whether it is in front. Settings is a `Settings` scene (`App/MacSettingsWindowRoot.swift`, `SettingsView.macSettingsWindow` in `SettingsView+List.swift`) and the Atlas map a `Window` scene (`MacAtlasWindowRoot`). Documents draws `DocumentTableMac` with an inspector (`DocumentLibraryView+Mac.swift`). `[evidence_level: code_verified, confidence: high]` | `CHANGELOG.md` 5.8, "The Mac app is laid out as a Mac app" |
| Ingestion, chunking, OCR | `OpenIntelligence/Services/Document/` reads, cleans and cuts the text. The queue and the import itself (copy, duplicate check, embedding, both stores) are `RAGService.enqueueDocuments` and `RAGService.addDocument` in `Services/RAG/Orchestration/RAGService+ImportQueue.swift` and `RAGService+Import.swift`, the overview passage is written after the save in `RAGService+ImportEnrichment.swift`, with `RAGService+Streaming.swift` and `RAGService+TextStreaming.swift` for very large files. `[evidence_level: code_verified, confidence: high, evidence_source: RAGService+ImportQueue.swift:33, RAGService+Import.swift:33-443]` | `Docs/INGESTION_PIPELINE.md`, §1 "The order the code runs" |
| Embedding and providers | `OpenIntelligence/Services/Embedding/` | Atlas §17 |
| Vector storage | `OpenIntelligence/Services/VectorStore/`: `BNNSVectorDatabase`, one flat Float32 file per library, searched by comparing the question with every vector (see Persistence). `[evidence_level: code_verified, confidence: high, evidence_source: BNNSVectorDatabase.swift:28-30, 1122-1130, VectorStoreRouter.swift:195]` | Atlas §9 |
| Keyword index (SQLite FTS5) | `OpenIntelligence/Services/Storage/` | Atlas §9 |
| Hybrid retrieval, fusion, rerank | `OpenIntelligence/Services/RAG/Retrieval/` (`HybridSearchService`: vector and lexical search, boosts, top-K). Fusion is `RAGEngine.reciprocalRankFusion` and reranking is `RAGEngine.rerank`, both in `OpenIntelligence/Services/RAG/Orchestration/RAGEngine.swift`; `RAGService` calls `rerank` after `HybridSearchService` returns. `[evidence_level: code_verified, confidence: exact, evidence_source: HybridSearchService.swift:312,1331; RAGEngine.swift:1249,510; RAGService+QueryRetrieval.swift:599]` | `Docs/RETRIEVAL_PIPELINE.md` |
| Query understanding, rewriting | `OpenIntelligence/Services/Query/` | `Docs/RETRIEVAL_PIPELINE.md` |
| Retrieval tuning knobs | `OpenIntelligence/Services/RAG/Tuning/` | `Docs/RETRIEVAL_PIPELINE.md` |
| RAG orchestration | `OpenIntelligence/Services/RAG/Orchestration/` | Atlas service map |
| Model routing, on-device vs PCC | Decision: `ModelExecutionPlanner.makePlan` in `OpenIntelligence/Services/RAG/Orchestration/ModelExecutionPlanner.swift`, with constraints built by `RAGService.makePostRetrievalModelPlan` and the consent gate in `RAGService.ensureCloudConsentIfNeeded`. `FoundationModelRoutePolicy.determineRoute` (`OpenIntelligence/Services/AIPlatform/AppleFoundationModels/`) follows the plan, and a call with no plan stays on the device (since 5.7). `FoundationModelSessionFactory` builds the session; `AppleFoundationLLMService` calls both. A new install's route is Hybrid with PCC permission "Ask when needed". On that route `makePlan` picks PCC only when PCC is usable (supported, entitled, available, quota left), the network is up, the app can ask (it is in front, or the action can bring it forward) or consent is in place, the context fits PCC, and the context does not fit the device's budget or, outside Standard, the synthesis spans more than one document. With PCC picked in the model picker the plan's `requiresPCC` is set, and there is no fit or budget test. With On-Device picked, a question asked in Chat keeps every call local. It can also pick no model: abstain when the evidence is not enough, or the deterministic answer for an exact extraction. Standard plans once, after retrieval. Deep Think and Maximum plan inside every `generateWithProperConsent` call. Their sessions, research decisions and running answers are pinned to the device unless PCC is picked in the model picker, so only their synthesis calls can go to PCC, and `generateWithFreshSession` always runs on the device. The consent gate runs only for a call whose plan needs consent. `[evidence_level: code_verified, confidence: high, evidence_source: ModelExecutionPlanner.swift:24-112, RAGService+Generation.swift:1193, RAGService+StandardRetrieval.swift:880-888, FoundationModelRoutePolicy.swift:23-68, AppleFoundationLLMService.swift:512 and 1103, SettingsStore.swift:44-50 and 485, RAGService+Agentic.swift:96-240, RAGService+QueryPipeline.swift:666]` | `Docs/PRIVACY_AND_ROUTING.md`, Atlas §10 |
| LLM execution | `OpenIntelligence/Services/LLM/` | `Docs/PRIVACY_AND_ROUTING.md` |
| Agentic tools, App Intents, Siri | `OpenIntelligence/Services/Agentic/`. The model's six tools are registered in `Services/AIPlatform/AppleFoundationModels/FoundationModelToolRegistry.swift` (`createTools`). No answer written from passages has them: every Deep Think and Maximum session and synthesis passes `disableTools: true`, and Standard turns them off once it has context. A question answered with no passages, in an empty library for one, can be given the tools. Recursive research asks the model to write `[SEARCH: ...]` as text. `[evidence_level: code_verified, confidence: high, evidence_source: FoundationModelToolRegistry.swift:329, FoundationModelSessionFactory.swift:32, LLMModel.swift:173, AgenticOrchestrator+ReasoningChain.swift:639, AgenticOrchestrator+Research.swift:306, RAGService+QueryContext.swift:1208]` | Atlas §12 |
| Evidence Threads | `OpenIntelligence/Core/Models/EvidenceThread.swift`, `OpenIntelligence/Services/Storage/EvidenceThreadStore.swift`; owned by `RAGService` (`threadStore`, `persistChatHistory`, `createNewThread`); UI in `OpenIntelligence/Features/Chat/Conversation/ThreadSidebarView.swift` and `ChatScreen.swift`; per-tier cap `QuotaPolicy.evidenceThreadLimit`; iCloud sync `WorkspaceSyncService.synchronizeEvidenceThreads`; tests `OpenIntelligenceTests/Services/Storage/EvidenceThreadStoreTests.swift`. The store writes `EvidenceThreads/<containerId>/` under `OpenIntelligenceRuntimePaths.baseDirectory()`, the folder sync reads. Whether a thread reaches a second device through iCloud has not been checked on devices. `[evidence_level: code_verified, confidence: high, evidence_source: RAGService.swift:52, RAGService+ChatHistory.swift:104 and 290, ThreadSidebarView.swift:28, ChatScreen+Actions.swift:358, QuotaPolicy.swift:59, WorkspaceSyncService+Artifacts.swift:104 and 531, EvidenceThreadStore.swift:10-21, OpenIntelligenceRuntimePaths.swift:113]` | Atlas §15, `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md` §11 |
| iCloud workspace sync | `OpenIntelligence/Services/Infrastructure/Storage/` | Atlas |
| Billing, entitlements, quotas | `OpenIntelligence/Services/Billing/`, `Services/Infrastructure/Configuration/` | `Docs/BILLING_AND_LIMITS.md` |
| Evaluation harness | `OpenIntelligence/Services/Evaluation/` | `Docs/EVALS.md` |
| UI | `OpenIntelligence/Features/`, `OpenIntelligence/UI/` | `WHATS_NEW.md`, `Docs/USER_CHANGELOG.md` |

For the symbols to read first in each feature, and the links between them with the line each one cites, see
`Docs/ai/codemap/INDEX.md` (`AGENTS.md` rule 19).

## Large files split by job (2026-11-05 and 2026-11-07)

`RAGService`, `AgenticOrchestrator` and fifteen more of the largest Swift files (ChatScreen, DocumentProcessor,
SettingsView, WorkspaceSyncService, SQLiteFullTextService and the rest) are a main file plus `Type+Job.swift`
extension files, a pure move; on 2026-11-07 `RAGService+QueryPipeline.swift`, `RAGService+Import.swift` and `DocumentProcessor+StructuredParsing.swift` were split again, into 6, 4 and 3 files. Which file holds what: `Docs/ai/FILE_MAP.md`. Where a line of an old file went:
`python3 scripts/split_linemap.py File.swift:N`.

## If the owner says...

The table of his words for each feature, with the entry files and symbols behind them, is in
`Docs/ai/ARCHITECTURE_DETAIL.md` (moved there on 2026-11-20, unchanged, to keep the every-task read set small).
`Docs/ai/codemap/INDEX.md` lists every feature with what it is also called, and the prompt hook prints the slice a
prompt names.

## Data flow

Import: a file is staged, extracted, chunked, embedded and indexed on device (`Docs/INGESTION_PIPELINE.md`). A question
is rewritten, searched by keyword and by meaning, reranked, packed into the model's window, answered and checked
(`Docs/RETRIEVAL_PIPELINE.md`; routing to Private Cloud Compute in `Docs/PRIVACY_AND_ROUTING.md`). The hop-by-hop version
is in `Docs/ai/ARCHITECTURE_DETAIL.md`.

## Persistence

Vectors are in `BNNSVectorDatabase`, text and metadata in SQLite with an FTS5 index, and threads in
`EvidenceThreadStore`. `WorkspaceSyncService` keeps library state in step across devices. All four are hard-boundary in
some respect, because a schema, format or model-dimension change makes existing users reindex their entire library.

The vector store is three files per library: `_vectors.bin` (raw Float32 in arrival order), `_norms.bin` and
`_meta.json`, all rewritten whole at each save, with no index, quantization or clustering. A search compares the question
with every vector, on the GPU with Metal from 1,000 vectors when the device allows it and on the CPU with vDSP
otherwise. VecturaKit isn't a dependency, so the `vecturaHNSW` kind falls back to this store. The FTS5 tables share one
`fulltext.sqlite` across libraries through a `container_id` column, with porter stemming, and weight section titles 10,
section paths 5 and body text 1. If a library's embedder can't be loaded at import and a stand-in is used, the library is
switched to the stand-in and its vectors are cleared before the import goes on. `[evidence_level: code_verified,
confidence: high, evidence_source: BNNSVectorDatabase.swift:28-30, 1122-1130, VectorStoreRouter.swift:195,
SQLiteFullTextService.swift:87 and 242, SQLiteFullTextService+Chunks.swift:714, RAGService+Import.swift:563-568]`

## Security and privacy boundaries

Check these on any change:

- Ingestion, indexing, retrieval, and ranking are local. Nothing is uploaded to make search work.
  One case looks like an exception and isn't. When `SystemLanguageModel.default` is unavailable, the document overview
  is requested through `RAGService.llmService` with no route plan. A call with no plan stays on the device, and the
  service reaches PCC only through `determineRoute`. `[evidence_level: code_verified, confidence: high, evidence_source:
  FoundationModelRoutePolicy.swift:49-68, AppleFoundationLLMService.swift:512 and 1103,
  DocumentSummaryService.swift:296-309]`
- Reading, indexing, searching and ranking stay on the device. Writing the answer, and with PCC picked the reasoning
  steps behind it, may go to Apple Private Cloud Compute, and only with consent.
  The consent sheet (Always Allow, Just Once, Deny) says what Private Cloud Compute is. Under Show Details it gives the
  provider, the model, the size of the prompt and the context in characters, the number of passages, the payload's size
  and why PCC was chosen. It doesn't show the excerpts themselves. After Always Allow, later sends are not asked about.
  In Standard, "final answer generation" is the answer, a citation retry (only when reliability mode and developer
  tuning are both off and the answer was not streamed), an integrity repair of a malformed answer, and one rewrite when
  the answer doesn't fully answer the question, all on the answer's route. In Deep Think and Maximum it is their synthesis
  calls, and their sessions too once PCC is picked in the model picker. `[evidence_level: code_verified, confidence:
  high, evidence_source: CloudConsentPromptView.swift:172-196, RAGService+QueryAnswer.swift:52-110,
  RAGService+AnswerResponsiveness.swift:109-185, RAGService+Agentic.swift:208-225]`
- From 5.7 the app makes other requests that carry nothing from the library (all of them are in
  `Docs/PRIVACY_AND_ROUTING.md`, such as the App Store rating on the plans screen). The main one: it downloads
  a web page when the person gives it the address ("Save a Web Page", the Link parameter of "Add to
  Library", and a web address pasted on the Documents screen), through `WebPageFetchService`.
  `Docs/PRIVACY_AND_ROUTING.md` has the detail.
- Every use of `PrivateCloudComputeLanguageModel` must be gated behind `EntitlementChecker`.
- The answer's execution badge is read from an execution receipt, not from what was requested.
- There is no account, no server operated by this project, and no third-party AI service in the path.

## External couplings

Apple's Foundation Models and Private Cloud Compute, iCloud Drive, StoreKit and the bundled Core ML models, each with
what happens when it is unavailable: the table is in `Docs/ai/ARCHITECTURE_DETAIL.md`.

## Non-obvious constraints

- **The repository lives in iCloud-synced `~/Documents`.** Synchronized file groups plus iCloud
  conflict copies produce duplicate-symbol errors that point at innocent code. `.git` is a file
  pointing at `.git.nosync` for the same reason.
- **`RAGAppIntents.swift` uses all 10 available Siri shortcut slots since 5.7** (9 through 5.6). Adding one
  now means removing one: an eleventh stops the whole set registering with no error.
- **Searches on one unchanged library repeat.** They didn't until an untied sort was fixed on
  2026-11-05 (`Docs/ai/DECISIONS.md`), and retrieval changes are compared with the golden recorders. Separate imports
  and the model's wording still vary from run to run.
- **Before that fix, two builds couldn't be compared.** Until 2026-11-05 two runs of one build could return different
  evidence for one question, so no comparison between components from before that date can be trusted, including ones
  about what had already shipped. The nDCG and MRR@10 figures are in `BenchmarkRuns/LEDGER.md`.
