# OpenIntelligence Full System Trace

This page is a record of one commit. I traced `4840078` (main) on 2026-09-01, the day before version 5.1 came out, and every file and line below was read from that tree. It isn't kept up to date. For how the app works now, read the [Architecture Atlas](../OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md), [`RETRIEVAL_PIPELINE.md`](../RETRIEVAL_PIPELINE.md) and [`INGESTION_PIPELINE.md`](../INGESTION_PIPELINE.md).

Two kinds of notes were added to the text of 2026-09-01. "Corrected 2026-09-29" marks a statement that was wrong when it was written. "Since then (note of 2026-10-20)" says where the code of 5.7, still in progress then, had moved on. Some line numbers were moved to newer trees, so they don't all match `4840078`. The symbol names hold better, and section 11 has the commands that find them. `[evidence_level: code_verified, confidence: exact_for_symbols_high_for_line_numbers]`

**What has changed by version 5.9, where I can show it:**

| Here | In 5.9 | Where |
|---|---|---|
| Core AI is the default embedder on iOS 27 and macOS 27 (§3.4, §9) | IBM's Granite embedding model on Core ML, on every platform. The Core AI copy was retired in 5.8 | `EmbeddingService.swift:615` |
| The reranker's architecture wasn't checked (§9.2); it was TinyBERT | IBM's Granite reranker, since 5.8 | `RAGEngine.swift:44` |
| `ContentView.init` builds the services (§1.1) | `AppServices` builds them once per launch, for every window (5.8) | `App/AppServices.swift` |
| iOS and macOS share one tab view (§2) | The Mac has its own split-view window (5.8) | `ContentView.swift:534` |
| Idle reloads every 1.68 s, trigger untouched (§1.2) | A sync pass that changed nothing writes nothing, so it no longer starts the next one (5.8) | `WorkspaceSyncService+FileCoordination.swift:492` |
| Audio goes through `SFSpeechRecognizer` in every build (§3.2) | `SpeechTranscriber` first, since 5.7 | `SpeechAnalyzerService.swift:197` |
| Seventeen App Intents (§2) | 28 | Atlas, section 12 |
| Deep Think's target and steps depend on the chip (§5.4) | The same on every supported device, and memory only raises the ceilings (5.8) | `DeviceCapabilityService.swift:1227` |

Nothing else below was read again for 5.9.

The trace says what runs, in what order, on which thread, on which piece
of silicon, with what data volume, and what each stage throws away. It covers process launch,
navigation, ingestion, a Standard query, the agentic modes, the hardware and concurrency map, the
platform split, and a check of the claims in the two documents that came before it.

Two earlier documents describe the app, and this one is meant to be read after them:

- **How OpenIntelligence Works** (Claude Opus 5, 2026-08-10, republished 2026-08-22). The
  explanation of why each part exists, written for a walkthrough. About 10,900 words. Its
  hardware placement is thin and one of its claims is wrong (§9).
- **OpenIntelligence Audio Study Guide, Version 2** (GPT-5.6 Terra, 2026-08-27). The controlled
  vocabulary: 612 concepts, each with a status label and code anchors. About 94,000 words. All
  153 source paths it cites exist. It is a glossary in pipeline order, not an execution trace.

Neither says which unit executes a stage and how the code decides that. This one does.

---

## 0. How to read hardware placement claims

Code on Apple platforms doesn't place work on a unit. It requests one, and four different
mechanisms exist in this app. They prove different amounts:

| Mechanism | What the code can actually control | Where it appears | Evidence weight |
|---|---|---|---|
| `MLModelConfiguration.computeUnits` | A permitted set: `.cpuOnly`, `.cpuAndGPU`, `.cpuAndNeuralEngine`, `.all`. Core ML then places each layer where it will run; the Neural Engine is never guaranteed. | Embedding model, reranker, classifiers, region detector, extractive QA stub | Strong. The line exists and can be read. |
| Metal compute pipeline | Explicit. If a command buffer is committed, the GPU ran it. | Vector similarity, batch normalization, MMR diversity matrix | Exact. |
| Accelerate (`vDSP_*`, `BNNS`) | CPU SIMD. Never leaves the CPU. | Cosine similarity below the GPU threshold, norms, pooling | Exact. |
| Framework-decided | None. Vision, Speech, NaturalLanguage and FoundationModels choose internally and expose no placement API. | OCR, structured document parsing, transcription, NER, every LLM call | Only "the framework decides". Any document that says "OCR runs on the Neural Engine" is repeating an Apple marketing claim or a code comment, not reading a placement. |

The app can't measure how busy the Neural Engine is either. The hardware HUD's "Neural Engine"
pulse is a synthetic activity signal, not a reading
(`Services/Infrastructure/Monitoring/HardwareTelemetryState.swift`).
`[evidence_level: code_verified, confidence: high]`

---

## 1. Launch: process start to first interactive screen

All paths below are under `OpenIntelligence/` unless stated.

### 1.1 Timeline

| # | What runs | Where | Thread | Sync on launch path? | What it loads or arms | Unit | Evidence |
|---|---|---|---|---|---|---|---|
| 1 | `OpenIntelligenceApp.init` | `App/OpenIntelligenceApp.swift:17-40` | Main | Yes | DEBUG validation harness; disables Catalyst window tabbing; wires `IngestionRuntimeBridge` and the query bridge to `BackgroundTaskService`; `AppTipConfiguration.configure()`; `registerBackgroundTasks()` under `#if os(iOS)` | CPU | code_verified / exact |
| 2 | `BGTaskScheduler.shared.register` ×5 | `App/OpenIntelligenceApp.swift:141-186` | Main | Yes (iOS only) | Identifiers: `com.openintelligence.document-ingestion`, `com.openintelligence.rag-query`, `com.openintelligence.index-maintenance`, `com.openintelligence.spotlight-reindex`, `com.openintelligence.app-refresh` (`Services/Infrastructure/Background/BackgroundTaskService.swift:133-137`) | CPU | code_verified / exact |
| 3 | `WindowGroup { ContentView() }` | `App/OpenIntelligenceApp.swift:41-45` | Main | Yes | Scene | CPU | code_verified / exact |
| 4 | `ContentView.init` | `App/ContentView.swift:27-60` | Main | Yes | Constructs, in order: `WorkspaceSyncService`, `ContainerService`, `StoreKitBillingService`, `EntitlementStore`, `RAGService`, `SettingsStore`, `ModelResolutionService`, `OnboardingStateStore`, `WhatsNewStore` | CPU | code_verified / exact |
| 5 | `StoreKitBillingService.init` | `Services/Billing/StoreKitBillingService.swift:24-29` | Main → Task | Deferred | Spawns the `Transaction.updates` listener (`:306`) that runs for the life of the process | CPU | code_verified / exact |
| 6 | `RAGService.init` | `Services/RAG/Orchestration/RAGService.swift:937-1154` | Main | Yes | `DocumentProcessor()`, `DocumentSummaryService()`, `EmbeddingService()`, `VectorStoreRouter()`, `ContextPackingService`, `ExtractiveSummarizationService` | CPU | code_verified / exact |
| 7 | `EmbeddingService.init` → `CoreMLSentenceEmbeddingProvider.setup` | `Services/Embedding/EmbeddingService.swift:57-58`, `Services/Embedding/Providers/CoreMLSentenceEmbeddingProvider.swift:174-181` | Main → Task | Deferred | Loads only the Rust-backed tokenizer (`AutoTokenizer.from(directory:)`, `:242`). **The embedding model is not loaded at launch.** It loads on first `embed()` (`:183-194`) | CPU | code_verified / exact |
| 8 | `RAGEngine.init` | `Services/RAG/Orchestration/RAGEngine.swift:69-71` | Task | Deferred | `setupReRanker()` loads `ReRankerModel.mlmodelc` with `computeUnits = .all` and `allowLowPrecisionAccumulationOnGPU = true` (`:84-88`), plus its tokenizer (`:112`) | Core ML, unit requested `.all` | code_verified / exact |
| 9 | `DeviceCapabilityService.shared` | `Services/Infrastructure/Monitoring/DeviceCapabilityService.swift:275, 293-320` | First access, Main | Yes, on first touch | `utsname` (`:1038`), `sysctlbyname("machdep.cpu.brand_string")` (`:1104, 1139`), `ProcessInfo.physicalMemory` (`:1122, 1578`), `MTLCreateSystemDefaultDevice()` for the Metal snapshot (`:1583`). Produces tier, chip, form factor, TOPS, memory, Metal limits | CPU + a Metal device handle | code_verified / exact |
| 10 | `SQLiteFullTextService.shared` | `Services/Storage/SQLiteFullTextService.swift:75` | Actor | Lazy | Nothing at launch. `ensureInitialized()` (`:162`) opens the database on first use: `sqlite3_open` (`:172`), `PRAGMA journal_mode=WAL` (`:183`), `PRAGMA busy_timeout=3000` (`:184`), then creates nine tables (§3.6) | CPU, disk | code_verified / exact |
| 11 | `BNNSVectorDatabase` per container | `Services/VectorStore/BNNSVectorDatabase.swift:116-223` | Actor | Deferred | On load: metadata JSON to heap, `_norms.bin`, and `_vectors.bin` memory-mapped with zero heap copy (`:223`). Legacy JSON stores migrate once (`:235-278`) | CPU, mmap | code_verified / exact |
| 12 | `ContentView.body` → `TabView` | `App/ContentView.swift:259-301` | Main | Yes | Five tabs: Chat (`:261`), Documents (`:269`), Atlas (`:281`), Database (`:291`), Settings (`:301`). Onboarding overlay at `:91` when `onboardingStore.isChecklistVisible` | CPU | code_verified / exact |
| 13 | `ContentView.task` | `App/ContentView.swift:214-227` | MainActor async | After first frame | `billingService.refreshProducts()`, `reconcileEntitlementsOnLaunch()`, `refreshSharedWorkspaceIfNeeded(forceReload: true)`, and sample import when screenshot mode asks for it | CPU, network (StoreKit), iCloud | code_verified / exact |
| 14 | `IngestionLiveActivityService.restoreExistingActivityIfNeeded` | `App/OpenIntelligenceApp.swift:79` | Main | Deferred | Reattaches to a Live Activity left over from a previous process | CPU | code_verified / exact |

Nothing on the launch path touches the GPU or requests the Neural Engine except the reranker
load in row 8, and that runs in a detached task. First-query latency is therefore paid at the
first query, not at launch: the embedding model compiles on first `embed()`, and the FTS database
opens on first access. `[evidence_level: code_verified, confidence: high]`

### 1.2 Timers and periodic work armed at launch

| Source | Interval or trigger | Where | Purpose | Evidence |
|---|---|---|---|---|
| `Transaction.updates` | Continuous stream | `Services/Billing/StoreKitBillingService.swift:306` | StoreKit transaction listener | code_verified / exact |
| Workspace change debounce | 2.0 s on main | `Services/Infrastructure/Storage/WorkspaceSyncService.swift:359` | Coalesces local workspace changes before a reconfigure pass | code_verified / exact |
| `BGProcessingTask` index maintenance | Earliest 4 h, requires external power | `Services/Infrastructure/Background/BackgroundTaskService.swift:186-188` | Vector compaction and index maintenance | code_verified / exact |
| `BGProcessingTask` Spotlight reindex | Earliest 2 h | `…/BackgroundTaskService.swift:201-203` | Spotlight reindex | code_verified / exact |
| `BGAppRefreshTask` | Earliest 30 min | `…/BackgroundTaskService.swift:216` | App refresh | code_verified / exact |
| Chat UI clock | `Timer.publish(every: 0.2)` | `Features/Chat/Conversation/ChatScreen.swift:110` | Streaming UI tick | code_verified / exact |
| Thermal, memory, battery, low-power observers | Notification | `Services/Infrastructure/Monitoring/SystemStateMonitor.swift:523, 599` | Feeds `AdaptivePipelineOptimizer` | code_verified / exact |
| **Idle churn** | **1.68 s, indefinitely, while idle** | Trigger in `WorkspaceSyncService`; damage bounded in `Services/VectorStore/VectorStoreRouter.swift:248-262` | `reloadWorkspaceData()` fires every 1.68 s when a container's orphaned state never resolves. On 2026-08-29 it produced 2,848 vector loads in 164 idle seconds. The router now compares an on-disk signature first, so idle reloads are free. **The trigger itself was untouched** at this commit | code_verified / exact |

---

## 2. Navigation: what each screen can start

Root is `TabView(selection:)` at `App/ContentView.swift:259`, each tab in its own
`NavigationStack`. iOS and macOS share this tree; platform differences are local (`#if os`,
`#if targetEnvironment(macCatalyst)`, `fullScreenCover` versus `sheet`).
`[evidence_level: code_verified, confidence: exact]`

| Tab | View | Heavy work it can start | Where the call leaves the UI |
|---|---|---|---|
| Chat | `ChatScreen` (`Features/Chat/Conversation/ChatScreen.swift:59`) | The full query pipeline (§4) via `sendMessage(_:)` (`ChatScreen+Sending.swift:190`) → `ragService.query(text, topK:, config:)` (`:414-489`); Writing Tools transforms; cloud-consent sheet (`ChatScreen+Body.swift:602`) | `Task` off the main actor, streaming back through `LLMStreamingContext` |
| Documents | `DocumentLibraryView` (`Features/Documents/Library/DocumentLibraryView.swift:50`) | Ingestion (§3) via `reviewAndEnqueueDocuments(urls)` (`DocumentLibraryView+Body.swift:448`) → `RAGService.enqueueDocuments` (`RAGService+ImportQueue.swift:33`); sample import; reindex and re-embed of a whole container (`ContainerSettingsSheet+Chunking.swift:93`); wipe | `MainActor` enqueue, then the serial ingestion loop (§3.1) |
| Atlas | `AdaptiveVisualizationsView` (`Features/Telemetry/Visualizations/AdaptiveVisualizationsView.swift:125`) | `LibraryVisualizationEngine.shared.analyze(containerId:)` on appear: dimensionality reduction over every vector in the container, then SceneKit for the 3D atlas (`Embedding3DView.swift`) | Background `Task`; SceneKit renders on the GPU |
| Database | `DatabaseDashboardView` (`Features/Database/DatabaseDashboardView.swift:13`) | FTS5 statistics, optimize, rebuild, vacuum, integrity check, search benchmark, K-means cluster labeling with LLM naming (`:155-167`) | Background `Task` with a watchdog |
| Settings | `SettingsView` (`Features/Settings/SettingsView.swift:21`) | GPU profile change (`DeviceCapabilityService.shared.setGPUProfile`, `:105`), iCloud sync toggle (`SettingsView+ModelAndCloud.swift:243`), model configuration sheet, developer diagnostics hub with benchmark and validation runs | `MainActor`, then whatever the service does |

Seven settings keys have a UI and no reader in the service layer:
`enableWritingTools`, `enableSpeechAnalysis`, `enableTranslation`, `useHighAccuracyEmbeddings`,
`enableScreenAwareness`, `enableADM3Visuals`, `enableRAGEvaluations`. The first three are
acknowledged in a comment at `Features/Settings/SettingsView+AppleIntelligence.swift:125`. Flipping them changes
nothing. `[evidence_level: grep_verified, confidence: high]`

Seventeen App Intents exist (`Services/Agentic/RAGAppIntents.swift`,
`VisualIntelligenceIntents.swift`, `ScreenAwarenessIntents.swift`). The query intents all resolve
to `RAGService.query`, so a Siri question runs the same §4 pipeline in the background with
`openAppWhenRun: false`. The ingestion Live Activity starts with `Activity.request` at
`Services/Infrastructure/Background/IngestionLiveActivityService.swift:80`, updates throttled to
0.5 s at `:59`, and ends with a ten-minute retention at `:139`.
`[evidence_level: code_verified, confidence: exact]`

---

## 3. Ingestion: file URL to queryable chunks

### 3.1 Control flow

| # | Stage | Entry | Concurrency | Evidence |
|---|---|---|---|---|
| 1 | Enqueue | `RAGService.enqueueDocuments` (`RAGService+ImportQueue.swift:33`), item state `.queued` (`:62`) | `MainActor` | code_verified / exact |
| 2 | Serial loop | `RAGService.runIngestionLoop` (`RAGService+ImportQueue.swift:435`): `while let next = nextQueuedIngestionItem()` → `addDocument` (`RAGService+Import.swift:33`) | **One document at a time.** Parallelism exists only inside a document (pages, embeddings) | code_verified / exact |
| 3 | iCloud materialisation guard | `WorkspaceSyncService.ensureItemAvailableLocally(at:timeout: 20)` (`Services/Infrastructure/Storage/WorkspaceSyncService+Bootstrap.swift:509`) | Blocks the document up to 20 s while iCloud downloads a placeholder | code_verified / exact |
| 4 | Stage `.loading` | `RAGService+Import.swift:216` | | code_verified / exact |
| 5 | Parse and chunk | Step 1 at `RAGService+Import.swift:227` → `DocumentProcessor.processDocument` (`Services/Document/Processing/DocumentProcessor+Import.swift:67`) | See §3.2 | code_verified / exact |
| 6 | Auto-adapt configuration | Step 1.5 at `RAGService+Import.swift:782-995`, stage `.analyzing` | | code_verified / exact |
| 7 | Embed | Step 2 at `RAGService+Import.swift:293`, stage `.embedding` (`:1040`) | See §3.4 | code_verified / exact |
| 8 | Build chunk records | Step 3 at `RAGService+Import.swift:1453` | | code_verified / exact |
| 9 | Store vectors | Step 4 at `RAGService+Import.swift:317`: `db.storeBatch(chunks:)` (`:339`), `db.persist()` (`:340`) | Actor-serialized | code_verified / exact |
| 10 | Spotlight chunks | Step 4.0.0 at `RAGService+Import.swift:1122` (if enabled) | | code_verified / exact |
| 11 | Store chunk rows in FTS5 | Step 4.0.1 at `RAGService+Import.swift:1160`, `SQLiteFullTextService.shared.storeChunks` (`:1205`), stage `.indexing` | Actor | code_verified / exact |
| 12 | Learn vocabulary and Vision entities | Steps 4.1 and 4.1b at `RAGService+Import.swift:1216, 1234` | | code_verified / exact |
| 13 | Document summary (RAPTOR-lite L1) | Step 4.5 at `RAGService+ImportEnrichment.swift:44` (if enabled) | One LLM call | code_verified / exact |
| 14 | Persist vector store again | Step 4.9 at `RAGService+Import.swift:353-356` | | code_verified / exact |
| 15 | Content tags | Step 5 at `RAGService+ImportEnrichment.swift:140` (iOS 26+ tagging model) | | code_verified / exact |
| 16 | State update, `.complete` | `RAGService+Import.swift:1263`, `:1339` | | code_verified / exact |

The full document text goes into the FTS `documents` table **before** chunking, from inside
`processDocument` (`DocumentProcessor+Import.swift:140, 359` → `SQLiteFullTextService.store(text:for:containerId:)`
at `SQLiteFullTextService+Documents.swift:22`). Chunk rows are written after embedding (row 11). So a
document that fails between rows 5 and 11 is lexically searchable at document level and absent
from both chunk indexes. `[evidence_level: code_verified, confidence: high]`

### 3.2 Extraction, by input type

Dispatch is on file extension and `UTType` at `DocumentProcessor.swift:726-838`: `pdf`, `csv`,
image, audio, audiovisual, with Office and text formats handled on other branches of the same
switch. Files over 500 MB that cannot be streamed are rejected before reading (`DocumentProcessor+Import.swift:179-181`).
`[evidence_level: code_verified, confidence: exact]`

| Input | What runs | Unit | Concurrency | Evidence |
|---|---|---|---|---|
| PDF with a text layer | `PDFPage.string` per page. First, text-layer validation (`DocumentProcessor+PDFText.swift:428-470`): the longest page sample of at least 50 characters is rendered and given a quick OCR pass; if the native text is garbled, every page is routed to OCR instead | CPU | Page loop | code_verified / exact |
| PDF page raster | `renderPDFPageAsImage(page:scale: 5.0)` (`DocumentProcessor+TokenLimits.swift:535`), which is 360 DPI. iOS draws through `UIGraphicsImageRenderer` with an opaque format (`DocumentProcessor+TokenLimits.swift:575-607`); macOS draws into a `CGContext` with `noneSkipLast` (`DocumentProcessor+TokenLimits.swift:618-647`), written to replace the deprecated `NSImage.lockFocus` | CPU (Quartz). Not the GPU | Bounded by `pdfRenderingConcurrency` (§6.3) and sub-batched by `maxRenderConcurrency` (`DocumentProcessor+StructuredParsing.swift:181`) | code_verified / exact |
| Page complexity triage | `PageComplexityAnalyzer` renders at 144 DPI (`Services/Document/Chunking/PageComplexityAnalyzer.swift:1048`) to decide which pages need the structured parser | CPU | | code_verified / exact |
| Scanned or photographed page, OCR | `VNRecognizeTextRequest` (`DocumentProcessor+ImagesAndOCR.swift:419`), configured by `OCRConfiguration.configureRequest` (`Services/Document/Config/OCRConfiguration.swift:185-202`; corrected 2026-09-28 from `configure`, which is not declared): `.accurate`, `usesLanguageCorrection = true`, and either the languages detected for this document with `automaticallyDetectsLanguage = false`, or all thirteen configured languages with auto-detect on. Narrowing landed 2026-08-29 | **Framework-decided.** Vision does not expose placement | `VisionOCRThrottle` async semaphore sized by `DeviceCapabilityService.visionOperationConcurrency`, with a GPU cooldown between operations (`Services/Document/Config/VisionOCRThrottle.swift:100-110, 159`) | code_verified / exact |
| Layout, tables, structure | `RecognizeDocumentsRequest` in `StructuredDocumentParser.swift:680`, `IntelligentDocumentProcessor.swift:847`, `CoreMLRegionDetector.swift:429`. Structure pass at 180 DPI downscaled, or the full 360 DPI for high-risk pages (`StructuredDocumentParser.swift:598-641`) | **Framework-decided.** The code comment at `DocumentProcessor+StructuredParsing.swift:139` says Neural Engine; that is a comment, not a placement | `withTaskGroup` over pages (`DocumentProcessor+PDFText.swift:755`) bounded by `visionParsingConcurrency` (`DocumentProcessor+StructuredParsing.swift:143`) | code_verified for the calls / inferred for the unit |
| Office (docx, xlsx, pptx) | Unzip, then `extractTextFromOfficeXML` over the XML parts (corrected 2026-12-24; `StreamingXMLProcessor` reads only `.xml` files over 50 MB) | CPU | | code_verified / high |
| CSV | RFC 4180 parse, table rows also stored in `chunk_table_rows` | CPU | | code_verified / high |
| Images | Vision OCR as above, plus captioning and classification: `YOLODetectionService` (`computeUnits = .all`, `Services/Document/Classification/YOLODetectionService.swift:80`), `CoreMLRegionDetector` (`.all`, `:177`), `CoreMLDocumentClassifier` (`.cpuAndNeuralEngine`, `:223`) | Core ML, units as listed | | code_verified / exact |
| **Audio and video** | `DocumentProcessor+MediaAndOffice.swift:31` → `SpeechAnalyzerService`. **The `SpeechAnalyzer` branch never compiles**: it is guarded by `#if canImport(SpeechAnalyzer)` (`Services/Document/Analysis/SpeechAnalyzerService.swift:17, 94, 141, 160`) and no module of that name exists; the iOS 27 SDK ships `SpeechAnalyzer` inside `Speech.framework`. Even under `canImport(Speech)` the code would not compile, because it calls `analyzer.results(for: url)` and `bestTranscription`, which the SDK's `SpeechAnalyzer` actor does not declare (it uses `SpeechTranscriber` modules and `analyzeSequence`). Every build therefore takes `legacyTranscription` (`:237-243`) → `AudioTranscriptionService` (`Services/Document/Extraction/AudioTranscriptionService.swift`): `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true` (`:217`) in segments of at most 600 s (`:81`) | **Framework-decided** (Speech). On-device is enforced by the request flag | Sequential segments | code_verified / exact, SDK checked at `/Applications/Xcode-beta.app/…/iPhoneOS.sdk/…/Speech.framework/Modules/Speech.swiftmodule/arm64e-apple-ios.swiftinterface` |

### 3.3 Chunking and the token ceiling

| Constant | Value | Where | Evidence |
|---|---|---|---|
| Hard chunk ceiling | 310 words (`safeMaxSize`) | `Services/Document/Chunking/SemanticChunker+Chunking.swift:80` | code_verified / exact |
| Largest target | 260 words (`safeMaxSize - 50`) | `:83` | code_verified / exact |
| Overlap cap | 50 words | `:85` | code_verified / exact |
| Smallest target | 100 words | `:87` | code_verified / exact |
| Technical-reference profile | `maxSize: 310` | `:104-107` | code_verified / exact |
| Embedding model limit | 510 tokens (`maxEmbeddableTokens`) | `DocumentProcessor+TokenLimits.swift:30` | code_verified / exact |
| Reserved for the contextual prefix | 80 tokens | `:33` | code_verified / exact |
| Enforced per chunk | 430 tokens (`safeTokenLimit`) | `:36`, enforced by `enforceTokenLimitOnChunks` (`:79`) using the real tokenizer (`CoreMLSentenceEmbeddingProvider.countTokens`, `:283-288`) | code_verified / exact |

The ledger has the reason: a padding block once made the token counter a constant,
and 55% of library content never reached the embedder while every log line read healthy.
The counter now goes through the same tokenizer the model uses. Chunks that are still oversized
after splitting are logged at `DocumentProcessor+TokenLimits.swift:226` and will be truncated by the model.
`[evidence_level: code_verified, confidence: high]`

### 3.4 Embedding

| Aspect | Fact | Where | Evidence |
|---|---|---|---|
| Provider selection | Default `coreml_sentence_embedding`. On iOS 27 and macOS 27 with `CoreAI` importable, `SettingsStore` resolves the default to `coreai_sentence_embedding` and auto-migrates a saved Core ML default | `Services/Infrastructure/Configuration/SettingsStore.swift:531-544`; `EmbeddingService.swift:127-146` | code_verified / exact |
| Core AI provider | `@available(iOS 27, macOS 27)`, loads `EmbeddingModel.bundle/main.mlirb` through `AIModel(contentsOf:)`. `CoreAI.framework` is present in the installed iOS 27 SDK. Pooling reads the CLS row; the Core ML path mean-pools. The vector space is the same 384 dimensions | `Services/Embedding/Providers/CoreAISentenceEmbeddingProvider.swift:11-16, 104`; `CoreMLSentenceEmbeddingProvider.swift:70-73` | code_verified / exact |
| Core ML provider load | Lazy, on first `embed()`. `MLModel(contentsOf: EmbeddingModel.mlmodelc, configuration:)` with `computeUnits` from `DeviceCapabilityService.preferredComputeUnits`; during ingestion the model is reloaded with `embeddingComputeUnitsDuringIngestion` (`enableIngestionMode`, `:137-165`) | `CoreMLSentenceEmbeddingProvider.swift:183-232` | code_verified / exact |
| Compute units by profile | Query and reranker path: Efficiency and Balanced → `.cpuAndNeuralEngine`; Performance and Full Power (`maximum`) → `.all`. Ingestion embedding: Efficiency → `.cpuAndNeuralEngine`; everything else → `.all`. Maximum used to return `.cpuAndGPU`, which **excluded** the Neural Engine and was slower than Performance; fixed 2026-08-26 | `DeviceCapabilityService.swift:812-821, 844-851` | code_verified / exact |
| One inference | Tokenize (`Tokenizers`), fill pooled `MLMultiArray` triples (`input_ids`, `attention_mask`, `token_type_ids`, sequence length 512, pool at `:21-54`), `model.prediction(from:)` (`:350`), attention-masked mean pool over `last_hidden_state` (`:364-368`), L2 normalize with vDSP, clamped so a zero vector cannot divide by zero | `CoreMLSentenceEmbeddingProvider.swift:300-430` | code_verified / exact |
| Batch | `embedBatch`: sequential for four or fewer texts, else `withThrowingTaskGroup` with width `DeviceCapabilityService.embeddingConcurrency` (§6.3) | `:442-480` | code_verified / exact |
| Data shape | Chunk text plus contextual prefix in; 384 `Float` out per chunk | | code_verified / exact |

An embedding on the Core ML path runs on whatever Core
ML picks from the permitted set. On the lower two GPU profiles the GPU is excluded, so it is CPU
or Neural Engine. On the upper two it may be any of the three. For Core AI the code has no
placement control at all. `[evidence_level: code_verified, confidence: high]`

### 3.5 Persistence and IDs

`BNNSVectorDatabase.persist()` (`:467`) → `saveToDisk()` (`:307`) writes `_vectors.bin`,
`_norms.bin` and a metadata JSON with `.atomic`, then re-maps the vector file. Chunks link to
documents by `DocumentChunk.documentId`; the same UUIDs are the `chunk_id` and `document_id`
columns in FTS5. There is no cross-store transaction: a crash between the vector persist (row 9)
and the FTS chunk write (row 11) leaves vectors without chunk rows, and the ingestion restore path
is what reconciles it. `[evidence_level: code_verified, confidence: high]`

### 3.6 The nine SQLite tables

`documents`, `chunks`, `document_pages` (FTS5), `documents_vocab` (fts5vocab), and the plain
tables `chunk_structured`, `chunk_table_rows`, `document_content`, `document_meta`,
`semantic_query_cache` (`SQLiteFullTextService.swift:191-347, SQLiteFullTextService+Statistics.swift:336`). The `chunks` table indexes
`section_title`, `section_path` and `content`, tokenized `porter unicode61`, and leaves the IDs,
page number and structure type `UNINDEXED` (`:242-254`). `[evidence_level: code_verified, confidence: exact]`

### 3.7 What ingestion drops silently

| Point | Rule | Where |
|---|---|---|
| Whole file | Non-streamable and over 500 MB | `DocumentProcessor+Import.swift:179` |
| Whole file | Duplicate of an already-imported document | `RAGService+Import.swift:74` |
| Whole file | Tier quota reached | `RAGService+Import.swift:167` (`DocumentQuotaError`) |
| Pages | Text-layer garble check routes the page to OCR; OCR confidence and noise filters strip strings | `DocumentProcessor+PDFText.swift:428-470, DocumentProcessor+Import.swift:298` |
| Table cells | Uncertain numeric cells dropped from structure | `DocumentProcessor+TablesAndTextFiles.swift:121` |
| Chunk tail | Anything past 510 tokens after prefix, if a chunk is still oversized after the split pass | `DocumentProcessor+TokenLimits.swift:226` |
| Whole document | iCloud placeholder not materialised within 20 s | `WorkspaceSyncService+Bootstrap.swift:509` |

Each of these is logged, and none of them is shown to the user as a count. The ledger keeps
recording that kind of failure. The `IngestionStageLedger`
(`Services/Document/Processing/IngestionStageLedger.swift`) now names the stage that dropped text.
`[evidence_level: code_verified, confidence: high]`

---

## 4. A Standard query: send to rendered answer

### 4.1 Entry

`ChatScreen.sendMessage(_:)` (`Features/Chat/Conversation/ChatScreen+Sending.swift:190`) builds an
`InferenceConfig` from the settings sheet values (`:414-431`) and calls
`RAGService.query(_:topK:config:containerId:qualityModeOverride:externalEvidence:streamHandler:trace:)`
(`RAGService+QueryPipeline.swift:47`), which binds the stream handler into a task-local and calls
`queryInternal` (`:126`). `[evidence_level: code_verified, confidence: exact]`

`queryInternal` first resolves the run through `QueryRuntimeCoordinator.resolveContext`
(`RAGService+QueryPipeline.swift:181`), which decides the quality mode, PCC eligibility, adaptive configuration, the query
profile, and whether the run is agentic. If `runtimeContext.isAgentic` (`RAGService+QueryPreparation.swift:42`) the call leaves
for `executeAgenticQuery` (`RAGService+QueryPipeline.swift:224`) and §5 applies. Otherwise the steps below run in this order.
`[evidence_level: code_verified, confidence: exact]`

### 4.2 Stage table

Line numbers are in `RAGService.swift` unless a path is given.

| Step | Stage | What runs | Unit | Candidates in → out | Evidence |
|---|---|---|---|---|---|
| Cache | Semantic query cache | Exact hit reuses the cached vector and skips Step 2 (`RAGService+QueryPreparation.swift:181, 689`); stored in `semantic_query_cache` | CPU | | code_verified / exact |
| 0 | Corpus vocabulary | Build or fetch the container's vocabulary (`RAGService+QueryPreparation.swift:228`) | CPU | | code_verified / exact |
| 1 | Query understanding | Optional LLM rewrite when `enableQueryRewriting` (`RAGService+QueryPreparation.swift:302`, reader at `:308`), then corpus-aware expansion (`:431-495`) and answer-intent classification (`:559`) | FoundationModels, framework-decided | | code_verified / exact |
| 2 | Query embedding | Same provider as ingestion, one text (`RAGService+QueryPreparation.swift:604-634`) | Core ML or Core AI, as §3.4 | 1 vector | code_verified / exact |
| 3 | Hybrid search | `HybridSearchService.searchWithFTS5` (`Services/RAG/Retrieval/HybridSearchService.swift:1007-1060`): `async let` vector search and FTS5 search **in parallel**. Vector side asks for `topK × 3` (`× 2` when `topK > 50`, `:250`); FTS5 side `min(topK × 3, 60)` (`:1030`); structured rows `min(topK × 3, 36)` (`:1036`). Fusion is Reciprocal Rank Fusion with `k = 60` (`:293-299`) and the weights the caller passes; on the first pass, vector 0.50 and keyword 0.50 in a default library, moved by the query's intent to 0.45 and 0.55 for keyword questions or 0.60 and 0.40 for conceptual ones, each clamped to 0.35 to 0.65 (corrected 2026-09-29: this said "weights vector 0.7, keyword 0.3", which is only the initializer's default at `:208`; every `RAGService` construction passes explicit weights, e.g. `RAGService.swift@8be003a:10490, 10562`, from `QueryProfileService.swift:39-52` over `RetrievalConfig.default` at `KnowledgeContainer.swift:266-273`, with the intent deltas at `QueryEnhancementService.swift:37-50`, all read at `8be003a`). Two later Standard searches re-fuse leaning keyword: the retrieval cascade (`RAGService.swift@8be003a:11051-11067`, weights from `RetrievalPolicyService.swift:119-130`: lexical = min(0.65, lexicalWeight + 0.20 or 0.12), vector = max(0.35, 1 - lexical), so 0.35 and 0.65 or 0.38 and 0.62 in a default library) when retrieval looks weak, and a keyword retry at vector 0.3, keyword 0.7 (`RAGService.swift@8be003a:11145-11166`) when the top reranked score is below 0.45 and the cleaned keyword query differs from the question. No path fuses at vector 0.7, keyword 0.3; only `HybridSearchServiceTests.swift:70` uses the initializer's default. The FTS5 path fuses at `:1186-1192` with the same caller weights. Keyword hits that would fall below the cut are re-attached up to `max(4, topK / 6)` survivors (`:377`). Section-title and path boosts are applied afterwards (`:10453`) | See 4.3 | `initialTopK` is 30 in Standard (`Core/Models/RAGQualityMode.swift:74-80`), so 90 vector + up to 60 lexical candidates in, a fused ranked list out | code_verified / exact |
| 4 | Rerank | `RAGEngine.rerank` (`Services/RAG/Orchestration/RAGEngine.swift:294`) → `rerankWithCrossEncoder` (`:1404`): query and passage tokenized together to 512 tokens (`:1412`), `MLModel.prediction` per pair, concurrent via `withTaskGroup` (`:1516`). Called with `topK: effectiveTopK × 3` and trimmed to that (`:10502, 10535`) | Core ML, `computeUnits = .all`, low-precision GPU accumulation allowed (`RAGEngine.swift:86-87`) | Up to 90 pairs scored | code_verified / exact |
| 4.3 | Confidence filter | Drop below the mode's `minSimilarity`: 0.28 Standard, 0.25 Deep Think, 0.20 Maximum (`RAGQualityMode.swift:85-92`); procedural queries raise the bar (`:10822`); lenient mode lowers it (`:10784`) | CPU | | code_verified / exact |
| 4.4 | Document spread | Ensure more than one document is represented before diversifying (`RAGService+QueryRetrieval.swift:1365`) | CPU | | code_verified / exact |
| 4.5 | MMR | `RAGEngine.applyMMR` with `mmrLambda` 0.60 / 0.55 / 0.50 by mode (`RAGQualityMode.swift:210-217`). The pairwise similarity matrix goes to Metal when there are more than 50 candidates **and** `useMetalForVectorOps` **and** a GPU device exists (`RAGEngine.swift:155-160`), else CPU | GPU or CPU, decided at `RAGEngine.swift:158` | Diversified set | code_verified / exact |
| 4.6 | Expansion | Parent document retrieval when enabled (`RAGService+QueryRetrieval.swift:990`, reader `:996`), cross-reference resolution (`:1058`), targeted spec retrieval (`RAGService+QueryContext.swift:1032`) | CPU + SQLite | | code_verified / exact |
| 4.7 | Contextual compression | Optional extractive sentence filtering (`RAGService+QueryContext.swift:1070`, reader `:1085`), followed by a one-second cooldown to protect the Foundation Models rate budget (`:189`) | FoundationModels when enabled | | code_verified / exact |
| 4.9 | Graph-based packing | `ContextPackingService` (`RAGService+QueryContext.swift:198`; `Services/RAG/Retrieval/ContextPackingService.swift`) | CPU | | code_verified / exact |
| 5 | Context assembly | Off-main string build (`:12066`); extractive summarization (`:12650`); step 5.10's extractive QA block is commented out (`:12731`) (corrected 2026-09-29: this said "extractive QA is disabled, generation always runs"; the same extractor answers value questions without generation through `highPrecisionLookupOverrideAnswer`, live at `RAGService.swift@8be003a:8705, 8734, 9199, 14383, 15192` at `8be003a`) | CPU | Chunks that do not fit the token budget are trimmed and their IDs recorded (`ContextPackingService.swift:208-218`) | code_verified / exact |
| Plan | Post-retrieval model plan | `makePostRetrievalModelPlan` (`RAGService+QueryRetrieval.swift:122`, defined `RAGService+Generation.swift:1138`) → `ModelExecutionPlanner.makePlan` (§4.4) | CPU | | code_verified / exact |
| 6 | Generation | `switch plan.synthesisTarget` (`RAGService+QueryRetrieval.swift:134`): `.privateCloudCompute` (`:135`), `.onDevice` and `.deterministic` (`:206`), `.abstain` (`:233`). Local generation goes through `LLMService` (§4.5) | FoundationModels, framework-decided; or PCC | | code_verified / exact |
| Gates | Verification | `VerificationGateService` (§4.6) | CPU, plus one embedding call for Gate E | Claims in, supported and unsupported claims out | code_verified / exact |
| Render | Structured answer | `StructuredAnswer` and citations mapped back to chunk IDs, each with page, a quote of at most 240 characters, document name and section path (corrected 2026-09-29: this said "chunk offsets"; no citation type carries an offset, `StructuredAnswer.swift:65-117, 436-440` at `8be003a`); route badge in `ResponseDetailsView` reads the completed route label (`Features/Chat/Response/ResponseDetailsView.swift:314-322`) | CPU | | code_verified / exact |

**Since then (note of 2026-10-20, read in the working tree, `b868fc0` plus the 5.7 work in progress).**
The table above is the tree of 2026-09-01, and four rows read differently in today's code. Cache: an
exact hit reuses the cached passages as well as the vector, so rewriting, expansion, embedding and the
hybrid search are skipped, and reranking onward still runs (`RAGService+QueryPreparation.swift:200-214`, `:308`,
`:436`, `RAGService+QueryExits.swift:50`, `:190-395`). Step 1: a lookup is kept literal, and the model rewrite runs only
for a question the ambiguity check flags (`RAGService+QueryPreparation.swift:291-292`,
`QueryRewriterService.swift:83-100`), and expansion is off in Standard (`RAGQualityMode.swift:235-242`).
Step 4.5: `RAGQualityMode.mmrLambda` has no reader, and both pipelines use the library's λ, 0.6 by
default, at least 0.85 for a procedure (`RAGService+QueryRetrieval.swift:931-947`, `RAGService+ToolHandler.swift:338`), and from 5.7 the
call passes the passages' stored vectors, which 5.6 did not. Step 4.7: the compression call sits behind
a mode flag that is false for Standard, so in Standard it never runs, and Deep Think, whose flag is on,
never reaches it (`RAGService+QueryContext.swift:1080-1086`, `RAGService+QueryPipeline.swift:212-224`, `RAGQualityMode.swift:277-284`).
`[evidence_level: code_verified, confidence: exact]`

### 4.3 The vector search, exactly

`BNNSVectorDatabase.search(embedding:topK:)` (`Services/VectorStore/BNNSVectorDatabase.swift:486`):

1. `gpuThreshold = 1000` (`:501`). If the container holds at least 1,000 vectors,
   `DeviceCapabilityService.useMetalForVectorOps` is true (`:503`; true only on the Performance and
   Full Power profiles and never during background CPU-only ingestion,
   `DeviceCapabilityService.swift:923-934`), **and**
   `GPUComputeService.isGPUAvailable` (`:505-507`; `isGPUAvailable` is "a Metal device and a
   command queue exist", `GPUComputeService.swift:196`), the whole memory-mapped buffer is handed
   to `batchCosineSimilarityFlatBuffer` (`:515`) with no heap copy. Inside, the threadgroup kernel
   `batchCosineSimilarityThreadgroup` is used at 1,000 or more documents when it is safe, else the
   SIMD kernel (`GPUComputeService.swift:764`). Kernels are compiled from Metal source at init
   (`:258-280`). Buffers come from a size-bucketed pool (`:94-143`) and, on Metal 4, a residency
   set (`:345-374`).
2. Otherwise the CPU path: if the count is at least
   `DeviceCapabilityService.batchMatrixMultiplyThreshold` (16 on M-series, `Int.max` on
   unsupported devices, `DeviceCapabilityService.swift:619`), one `vDSP_mmul` over the mapped
   buffer (`:536`), else one `vDSP_dotpr` per vector against the mapped pointer (`:365`).
3. Scores are normalized by the stored norms and the top `min(topK, count)` are selected.

So "GPU above a thousand chunks" leaves out three conditions (the Performance or
Full Power GPU profile, a Metal device, and a successful kernel compile) and the CPU path has its own
two-tier switch. The user's GPU execution profile gates this path through `useMetalForVectorOps`,
the same flag that gates MMR (`RAGEngine.swift:155-160`), and it also sets Core ML compute units;
on the default Balanced profile (`DeviceCapabilityService.swift:950`) vector search stays on the
CPU (corrected 2026-09-29: this said the profile does **not** gate this path and left
`useMetalForVectorOps` out of step 1; the check was added in `fcb61d2` on 2026-07-15 and was
already at `:503-507` in `4840078`). `[evidence_level: code_verified, confidence: exact]`

### 4.4 Where the answer is allowed to run

`ModelExecutionPlanner.makePlan` (`Services/RAG/Orchestration/ModelExecutionPlanner.swift:24-132`):

- `.abstain` when the evidence is judged insufficient (`:38`).
- `.deterministic` when a rule-based extractor can answer (`:70`).
- `.privateCloudCompute` only if the capability snapshot allows PCC, the network is available,
  the app is foreground-interactive or consent is already granted, **and** either the local
  budget does not fit or the query's complexity requests cloud synthesis (`:78-89`). Reason is
  recorded as `.localContextExceeded` or `.complexSynthesis`.
- `.onDevice` otherwise, with the reason (`.networkUnavailable`, `.consentUnavailable`, and so on).
- Every PCC plan carries an on-device fallback (`:107-108`). The plan has three stages: retrieve
  (deterministic), synthesise (the target), verify (deterministic) (`:118-120`).

The cloud payload is built by `CloudEvidenceMinimizer.makeEnvelope` (`:139-168`): chunks in rank
order, each cut to `min(remaining, max(240, maximumCharacters / min(count, 8)))` characters. That
truncation is silent in the payload; the plan records the budget it used.
`[evidence_level: code_verified, confidence: exact]`

Consent is asked only after retrieval, once the planner has selected PCC and built the minimized
payload (`RAGService+QueryPipeline.swift:469-470`). A denied consent forces `executionContext = .onDeviceOnly`
(`RAGService+QueryRetrieval.swift:168-200`). `[evidence_level: code_verified, confidence: exact]`

**Since then (note of 2026-10-20, working tree).** The PCC rung above leaves out two conditions that
the code has: the prompt and evidence as assembled, before anything is minimized, must fit the window
PCC reports, and "the query's complexity" is exactly a multi-document synthesis outside Standard. Earlier rungs come first, in this order: insufficient
evidence, On-Device chosen, PCC chosen, an exact extracted value, a privacy setting that forbids cloud
(`ModelExecutionPlanner.swift:24-130`). No plan is `.deterministic` today, because the only code that
builds the planner's evidence passes `requiresExactExtraction: false` (`RAGService+Generation.swift:1185-1186`),
and one would not skip the model: `RAGService` runs it on the same branch as `.onDevice`
(`RAGService+QueryRetrieval.swift:206`), and the extracted-value override may then replace the answer (`RAGService+QueryPipeline.swift:930`, `RAGService+QueryAnswer.swift:207-236`). A new install is on Hybrid (`fmPreference = .automatic`) with
PCC permission "Ask when needed", which the chat sends as `executionContext = .preferCloud` with
`allowPrivateCloudCompute = true` (`SettingsStore.swift:50`, `:454-461`, `ChatScreen+Sending.swift:321-325`).
When that route is eligible, Standard sizes its first evidence pass for 32,768 tokens at 2.5
characters a token, capped at 45,000 characters, and re-packs to the device's budget if the plan then
keeps the answer local (`RAGService+QueryPipeline.swift:482-495` and `:511-529`, `RAGService+QueryContext.swift:1157-1185`, `RAGService+QueryRetrieval.swift:158-215`).
`[evidence_level: code_verified, confidence: exact]`

### 4.5 Route policy, session, generation

`FoundationModelRoutePolicy.determineRoute` (`Services/AIPlatform/AppleFoundationModels/FoundationModelRoutePolicy.swift:23-67`):

- With a plan attached, the plan wins: on-device for deterministic, on-device and abstain targets;
  PCC with reasoning `.none` (exact lookup, Standard), `.moderate` (Deep Think), `.deep` (Maximum)
  (`:28-47`).
- Without a plan (changed 2026-10-21, 5.7): on-device, every time (`:49-66`). The consent step runs only for a
  plan that requires it, so this branch used to reach PCC with no consent: a manual PCC preference forced PCC,
  and under Hybrid PCC was chosen when the estimate exceeded the on-device window and `isPCCAvailable()`
  passed. `isPCCAvailable()` was deleted with it; the entitlement, availability and quota checks remain in
  `FoundationModelSessionFactory` and `FoundationModelCapabilityProvider`.

`FoundationModelSessionFactory.createSession` (`FoundationModelSessionFactory.swift:24-110`):

- `.onDevice`: `SystemLanguageModel.default`, availability guard, then either
  `LanguageModelSession(model:tools:transcript:)` with `prewarm()` when a saved transcript is
  reused, or `LanguageModelSession(model:tools:instructions:)` (`:46-54`).
- `.onDeviceAdvanced` executes the **same default model**; the comment says no advanced on-device
  model exists in the SDK and telemetry is corrected to `.onDevice` (`:57-62`).
- `.privateCloudCompute`: `PrivateCloudComputeLanguageModel()` under iOS 27 or macOS 27 with the
  same entitlement and quota guards (`:87-101`; corrected 2026-09-29 from "under iOS 27": the check
  is `#available(iOS 27.0, macOS 27.0, *)` at `:88`, the same in `4840078` and `8be003a`).

`LLMService` calls `determineRoute` at `AppleFoundationLLMService.swift:496` and `:1040`, creates the session at `:408`, builds
`GenerationOptions(temperature:maximumResponseTokens:)` (`:658-667`), and streams with
`session.streamResponse(to:options:)` (`:680-689`); a continuation prompt streams at `:1299`.
Placement of the on-device model is framework-decided; nothing in the app can move it.
`[evidence_level: code_verified, confidence: exact]`

Token budget: `baseContextLength = 4096`, `defaultTokenBudget = 3200`, `safetyReserve = 256`,
1.4 characters per token on device and 2.5 for the cloud fallback estimate
(`FoundationModelTokenBudget.swift:22-53, 94`). `ContextPackingService` uses the same 3,200
default (`ContextPackingService.swift:60`). Temperature by mode: 0.4 / 0.4 / 0.3
(`RAGQualityMode.swift:95-101`). `[evidence_level: code_verified, confidence: exact]`

**Since then (note of 2026-10-20, working tree).** `ContextPackingService`'s 3,200 default is never
used: its one caller, graph packing for investigate, compare and findings questions, passes 24,000
when PCC is eligible and otherwise min(6,000, max(1,500, window × 3 ÷ 4)) (`RAGService+QueryContext.swift:223-234`,
`RAGService+SentenceExtraction.swift:93-96`). Standard's own budget is computed per question from the reported window, less 120
tokens, the system prompt, the question and a 150 to 300 output reserve, times 0.88, at 1.4
characters a token, capped at 10,000 characters (`RAGService+QueryPipeline.swift:511-529`, `RAGService+QueryContext.swift:1157-1185`), and measured 3,190
tokens on the owner's iPhone 16 Pro Max on 2026-10-16 (`RAGService+SentenceExtraction.swift:91-92`). The per-mode
temperature table is read only on Standard's path (`RAGService+QueryPipeline.swift:238`). Deep Think and Maximum's
calls use the step's temperature, else the adaptive profile's, else 0.5
(`RAGService+Agentic.swift:159`). `[evidence_level: code_verified, confidence: exact]`

### 4.6 The nine gates

`VerificationGateService` (`Services/RAG/Safety/VerificationGateService.swift`) is an actor with
gates A through I (`:63-72`), run in order A, B, C, D, E, F, G, H (`:179-226`); Gate I, domain
isolation, is applied before synthesis. Default thresholds: `tauNormal 0.40`, `tauTouchy 0.55`
(medical, legal, financial, safety, dosage, drug, medication), `muMargin 0.03`,
`semanticGroundingThreshold 0.50` (`:95-99`); a strict profile is 0.65 / 0.75 / 0.10 / 0.60
(`:104-108`). Gate E embeds the response and compares it with the best source chunk, so it is the
one gate that costs an inference. The mode's `verificationConfidenceThreshold` is 0.50 / 0.60 /
0.80; the comment on Maximum says 0.98 was unreachable (`RAGQualityMode.swift:226-233`).
`[evidence_level: code_verified, confidence: exact]`

**Since then (note of 2026-10-20, working tree).** Gate I runs inside `VerificationGateService` with
the others, after the answer is written: it compares the question's domain with the evidence's
(`VerificationGateService.swift:1036-1050`). The gates label the answer. In Standard a failure leads
to an abstention only when reliability mode is off (on by default) or the gates' overall confidence is
under the bar, halved for a lookup with a floor of 0.25, and otherwise the answer is shown marked
Unverified, with its text unchanged and nothing regenerated, though the claims Gate B could not
support leave the structured answer's claim list and are listed as gaps (`RAGService+QueryExits.swift:596-653`,
`RAGService+QueryPipeline.swift:332`, `RAGService+AnswerFinishing.swift:1043-1060`, `StructuredAnswer.swift:955-1048`, `ConfidencePolicyService.swift:48-54`). The
critical gates' abstain flag (`VerificationGateService.swift:250-260`) decides nothing and only adds
its reason to that list of gaps. Deep Think and Maximum answers get no gates in 5.6, and from 5.7 the
gates set their label only, Verified when all nine pass with Gate A's floor raised by the mode
(`RAGService+AgenticQuery.swift:801-825`, `RAGService+Generation.swift:979-1027`, `ConfidencePolicyService.swift:26-46`). `[evidence_level: code_verified,
confidence: exact]`

### 4.7 What a query drops silently

| Point | Rule | Where |
|---|---|---|
| Candidates | Below `minSimilarity` after rerank | `RAGService+QueryRetrieval.swift:818` |
| Candidates | MMR redundancy | `RAGService+QueryRetrieval.swift:900` |
| Chunks | Do not fit the token budget | `ContextPackingService.swift:208-218` |
| Siblings | Skipped for budget | `RAGService+ToolHandler.swift:438` |
| Cloud payload | Per-chunk character allowance | `ModelExecutionPlanner.swift:161` |
| Claims | Gate B uncited, Gate E ungrounded | `VerificationGateService.swift:183, 201` |

---

## 5. Deep Think, Maximum, and escalation

### 5.1 How a run becomes agentic

`QueryRuntimeCoordinator` (`Services/RAG/Orchestration/QueryRuntimeCoordinator.swift`) produces
one of three agentic paths: `.agentic` (mode is Deep Think or Maximum), `.forcedAgentic` (the
user pressed Go Deeper), `.plannerEscalated` (the planner escalated a Standard query; logged at
`:218`). `isAgentic` is true for all three (`:78-80`). `RAGService.executeAgenticQuery` builds an
`AgenticOrchestrator(ragService:config:qualityMode:)` and calls `execute` (`RAGService+AgenticQuery.swift:477-484`).
`[evidence_level: code_verified, confidence: exact]`

### 5.2 Profiles

| Profile | `maxSteps` | `confidenceThreshold` | `escalationThreshold` | Where |
|---|---|---|---|---|
| fast | 2 | 0.70 | 0.25 | `Services/Agentic/AgenticOrchestrator+Types.swift:124-129` |
| default | 5 | 0.85 | 0.35 | `:117-122` |
| thorough | 8 | 0.95 | 0.45 | `:133-138` |
| unlimited | 50 | 0.98 | 0.50 | `:144-149` ("thermal will stop us first") |

Reasoning-chain session counts: light 3, standard 4, deep 5, unlimited 50, each session a fresh
4,096-token window (`:4286-4310`). Deep Think's effective session count comes from the reasoning
policy (`:4686`). `[evidence_level: code_verified, confidence: exact]`

### 5.3 The loop

1. Retrieval quality is scored by `evaluateRetrievalQuality` (`:1122`) and re-scored after each
   expansion (`:364, 466, 489, 918`). Lexical relevance under 0.10 with an invalid semantic intent
   is a hard exit (`:382`; `Services/RAG/Tuning/AgenticPolicyService.swift:146`).
2. Recursive research: `executeRecursiveResearch(…, maxIterations:)` (`:2759`, default 7) with a
   180-second wall-clock budget (`:2757, 2805`). Each iteration asks the model for a decision over
   the accumulated context; `.search` retrieves and appends, `.answer` synthesises and breaks
   (`:2828-2868`). **Two call sites**: `:683` passes 5, `:3625` passes 3. The log line's iteration
   denominator (`N/5` versus `N/3`) is the only way to tell which ran.
3. Deep Think adds `runVerificationLoop` after the chain (`:3560`).
4. Maximum runs `executeTrueUnlimitedReasoning` (`:6064`): target confidence 0.98, `maxSessions`
   50 scaled down to the evidence pool at three chunks per session (`:6100-6114`), a `FactBank`
   carried across sessions, a running synthesis every few sessions, termination on target,
   saturation, cancellation, or the cap (`:6137`). Tools are disabled in these sessions to
   prevent context overflow (`:6398`).
5. Every internal planning and analysis call is pinned local: `executionContext = .onDeviceOnly`,
   `allowPrivateCloudCompute = false` (`:8567-8569`). Only the final synthesis goes through
   `makePostRetrievalModelPlan` (`:8670, 8685`) and may reach PCC.

Backoff: `AdaptivePipelineOptimizer` moves to `.minimal` on critical thermal state (`:58`) and
`.efficient` on critical memory (`:64`); `isConstrained` is any non-nominal thermal or memory
state, plus low battery on iOS (`:79-83`). `DeviceCapabilityService.agenticStepCooldownMs` is
100 ms on baseline tiers and 0 on M-series (`:551`). `[evidence_level: code_verified, confidence: exact]`

Hazards the code itself records: context overflow at "4521+ tokens on a 4096 limit" (`:4945`),
citations resolved against the wrong array for the life of the chain (`:4425`, fixed), and
dangling citations from a shorter re-ordered list (`:758`).
`[evidence_level: code_verified, confidence: exact]`

### 5.4 Since then: the loop as the working tree runs it (note of 2026-10-20)

Read in the working tree (`b868fc0` plus the 5.7 work in progress) on 2026-10-20. Sections 5.1 to 5.3
stay as the record of 2026-09-01. Where they and today's code part, the code is below.
Line numbers are in `Services/Agentic/AgenticOrchestrator.swift` unless a path is given.

1. **Paths.** `.plannerEscalated` needs the answer writer not to be Apple's model, and no other model
   writes answers (without Apple Intelligence a stand-in that only throws takes its place), so in
   practice a run becomes agentic only by mode or by Go Deeper (`QueryRuntimeCoordinator.swift:202-229`,
   `RAGService+QueryPipeline.swift:162`, `RAGService.swift:1020-1044`). Go Deeper keeps the chat's mode (`RAGService+QueryPipeline.swift:33`).
2. **Before the orchestrator.** For a lookup or precise-value question, the spec sniper and the
   extractor run first, and a value locked at 0.82 is returned with no session, no model call of its own
   (the coordinator's planning call has already run) and no gates (`RAGService+AgenticQuery.swift:124-300`,
   `:461-475`).
3. **Profiles.** Deep Think does not use `thorough`: it takes `DeviceCapabilityService.optimizedAgenticConfig()`
   (A17 Pro 5 steps, 20,000 tokens, 0.85, 0.35. A18 8, 32,000, 0.90, 0.40. A19 10, 40,000, 0.92, 0.45.
   The ultra tier 12 steps and 56,000 tokens for each 16 GB of memory, at least 12 and 56,000 and at
   most 32 and 128,000, 0.95, 0.50: a Mac with an M1 Ultra or an M2 or later, an iPad Pro with an M2 or
   later, an iPhone with an A20 or later), and Maximum takes `unlimited` (`RAGService+AgenticQuery.swift:426-435`,
   `DeviceCapabilityService.swift:1044-1091`, `:1096-1488`). The steps only pick the chain's starting
   configuration (`:53-67`), and `maxTotalTokens` is read only by the decomposed pipeline
   and the research rounds (`AgenticOrchestrator+Retrieval.swift:620`, `AgenticOrchestrator+Research.swift:114`).
4. **Front half.** An on-device planning call, a guided generation with a heuristic plan as its
   fallback, decides whether documents are needed (`AgenticOrchestrator+SelfRAG.swift:200-218`,
   `Services/Query/Analysis/QueryExecutionPlannerService.swift:330-418`). Up to 5 search phrasings each
   run the full retrieval pipeline at topK 15, fused by
   RRF (k = 60) blended 0.6 with the best reranker score, into the top 20 (`AgenticOrchestrator+Retrieval.swift:785-929`,
   `:1055-1139`). A relevance gate can end the run (`AgenticOrchestrator.swift:237-293`), cross-reference resolution can add passages
   and grade the pool again (`:362-377`), and the grade picks the path: excellent or good to a chain,
   moderate to a single synthesis, and low to speculative candidates first, the best of which is the
   answer when it clears its threshold (`:385-984`, `:884-910`).
5. **The chain's sessions.** One title-routing call orders the pool (`AgenticOrchestrator+ReasoningChain.swift:125`, `:260`). Every window is
   built before session 1 from that one pool, disjoint, 4 passages on a 4,096-token window and up to 7
   on 8,000 or more, read whole within at most 3,200 evidence tokens where the OS can count tokens
   (iOS and macOS 26.4) and at least 4 fit, else extracted to 3,500 characters (3,000 when Maximum
   runs the chain), of which the prompt keeps 4,000 while no findings are carried and 2,200 after
   (`AgenticOrchestrator+ReasoningChain.swift:231-287`, `:303-436`, `AgenticOrchestrator+MultiChain.swift:248-253`,
   `SessionEvidencePlan.swift:30-76`, `:134-158`). So a session is not "a fresh 4,096-token window"
   but a window sized from the device's own, and Deep Think's session count is the number of
   distinct windows, at most min(8, sessions + 4), which is 8 on every device (`AgenticOrchestrator+ReasoningChain.swift:460`,
   `AgenticPolicyService.swift:304`). Each session is one call of up to 700 tokens with tools off,
   retried up to twice on an overflow or a transient failure (`AgenticOrchestrator+ReasoningChain.swift:610-628`, `:623-750`).
6. **Stops.** Before each session from the fifth, all three at once: confidence at the device's target,
   sub-question coverage of 0.55 (0.70 with 4 or more), and novelty exhausted (`AgenticOrchestrator+ReasoningChain.swift:475-500`,
   `AgenticPolicyService.swift:294-332`). From the second session, "ANSWER COMPLETE" or "NOT FOUND IN
   DOCUMENTS" in the reply (`AgenticOrchestrator+ReasoningChain.swift:839-849`). A session that still fails after its retries ends the chain,
   and its last finding is the answer (`AgenticOrchestrator+ReasoningChain.swift:755-830`). Otherwise the windows run out.
7. **Maximum.** `executeTrueUnlimitedReasoning` reads 3 unread passages a session, as sentences
   extracted to 2,500 characters, and stops when completed (0.98 and coverage on target) or converged
   (from the start of session 6, a low-novelty streak of 2, a saturation streak of 3 or every passage
   read), at the ceiling, or after 3 failures (`AgenticOrchestrator+Maximum.swift:590-593`, `:701-723`, `:828-855`,
   `:954-966`). Its expansion branch (`AgenticOrchestrator+Maximum.swift:724-825`) cannot run, because the saturation streak it
   needs first exists at the start of session 6, where "converged" already stops the loop (insights
   are appended at `AgenticOrchestrator+Maximum.swift:1042`, before confidence at `:1066`, and saturation needs 3 insights,
   `AgenticPolicyService.swift:397`). `executeMultiChainReasoning` (`AgenticOrchestrator+MultiChain.swift@b914298b:24`) had no caller, so the
   cluster task group of §6.4 never ran. (Removed 2026-11-06 with its cluster chains; Maximum runs `executeTrueUnlimitedReasoning`, `AgenticOrchestrator+Maximum.swift`.) `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rw executeMultiChainReasoning OpenIntelligence: no hits after removal]` The FactBank's claim text reaches a prompt only here, in
   the running answer and the final synthesis (`AgenticOrchestrator+Maximum.swift:1310`, `:1370`).
8. **Where calls run.** Sessions, research decisions and the running answer pass `forceOnDevice: true`,
   and helpers run in an on-device-only fresh session (`RAGService+Agentic.swift:87-132`). The planning calls run on the
   on-device model in sessions of their own (`AgenticOrchestrator+Retrieval.swift:793`, `:937`, `AgenticOrchestrator+SelfRAG.swift:210`). The pin is `forceOnDevice &&
   !explicitlyPrefersPCC` (`RAGService+Agentic.swift:214`), so with Private Cloud Compute picked in the model picker the
   sessions can go to PCC. Under Hybrid the syntheses can be planned to PCC (`AgenticOrchestrator+Retrieval.swift:404`, `AgenticOrchestrator+ReasoningChain.swift:1175`, `:1262`,
   `AgenticOrchestrator+Maximum.swift:1450`, `:1500`), and a PCC plan sends an envelope minimized from the passages a call passes, at
   most 12,000 characters, in place of its context (`RAGService+Agentic.swift:263-290`).
9. **Backoff.** `agenticStepCooldownMs` has no caller, and `AdaptivePipelineOptimizer`'s
   `maxAgenticSteps` (0 in minimal mode) has no reader, so a critical thermal state does not stop the
   loop (`DeviceCapabilityService.swift:631-639`, `AdaptivePipelineOptimizer.swift:104`, `:254`). Neither
   loop reads the optimizer's level, the thermal state, the memory pressure, the battery or Low Power
   Mode. `isConstrained`, which counts a low battery on iOS, is read only by the interface, the battery
   lowers no work anywhere, and Low Power Mode only keeps background work off the GPU
   (`AdaptivePipelineOptimizer.swift:56-71`, `BackgroundTaskService.swift:1084-1087`). The optimizer's
   `stepCooldownMs` delays only Standard's generation (`RAGService+QueryAnswer.swift:44`). The loops wait only
   1.5 s after a failed session (`AgenticOrchestrator+ReasoningChain.swift:748`, `AgenticOrchestrator+Maximum.swift:970`) and, from 5.7, 1 s before each session from the
   second while iOS 27 asks apps to use less (`AgenticOrchestrator+ReasoningChain.swift:484`, `AgenticOrchestrator+Maximum.swift:661`, `SystemResourceAdvice.swift:28-32`).
10. **After the run.** The extractor's locked value replaces the answer, the source-only check runs for
    a lookup that is not source-locked, and otherwise, from 5.7, the nine gates set the label, Verified
    when all nine pass (`RAGService+AgenticQuery.swift:754-825`).

`[evidence_level: code_verified, confidence: exact, evidence_source: the file:line at each item, read
2026-10-20]`

---

## 6. The hardware and concurrency map

### 6.1 Every unit request in the app

| Where | Symbol | Work | Unit requested | Fallback |
|---|---|---|---|---|
| `Services/Embedding/Providers/CoreMLSentenceEmbeddingProvider.swift:191, 145, 165` | `MLModelConfiguration.computeUnits` | Sentence embeddings | From profile: `.cpuAndNeuralEngine` or `.all` (§3.4) | Load error → provider unavailable, `EmbeddingService` warns (`:65`) |
| `Services/RAG/Orchestration/RAGEngine.swift:86, 97` | `computeUnits = .all`, `allowLowPrecisionAccumulationOnGPU` | Cross-encoder rerank | Any | Rerank skipped when model missing (`:330`) |
| `Services/Document/Classification/YOLODetectionService.swift:80` | `.all` | Object detection on images | Any | |
| `Services/Document/Classification/CoreMLRegionDetector.swift:177` | `.all` | Region detection | Any | |
| `Services/Document/Classification/CoreMLDocumentClassifier.swift:223` | `.cpuAndNeuralEngine` | Document classification | CPU or ANE | |
| `Services/RAG/Extraction/ExtractiveQAService.swift:139` (removed in 5.7 on 2026-10-20: nothing referenced it) | `.cpuAndNeuralEngine` | Span model, **dormant**: the placeholder returns nil, and step 5.10's extractive block is commented out (`RAGService+QueryPipeline.swift:556`) (corrected 2026-09-29: this said "generation always runs"; the heuristic extractor still answers value questions without generation, §4.2 step 5) | | |
| `Services/Infrastructure/Compute/GPUComputeService.swift:258-280, 701, 764` | Metal kernels `batchCosineSimilarity`, `…SIMD`, `…Threadgroup`, `batchNormalize`, `mmrDiversityMatrix` | Vector similarity, normalization, MMR matrix | GPU | CPU `vDSP` (`:26` in `batchCosineSimilarity`) |
| `Services/VectorStore/BNNSVectorDatabase.swift:365, 536` | `vDSP_dotpr`, `vDSP_mmul` | Similarity below 1,000 vectors | CPU SIMD | |
| `Services/Infrastructure/Compute/BNNSGraphService.swift` (removed in 5.7 on 2026-10-20: nothing referenced it) | Accelerate BNNS and vDSP | Batch normalization, cosine matrices, softmax, fusion arithmetic | CPU SIMD | |
| `Services/Document/Processing/DocumentProcessor+ImagesAndOCR.swift:419` | `VNRecognizeTextRequest` | OCR | Framework-decided | PDFKit text layer |
| `StructuredDocumentParser.swift:680`, `IntelligentDocumentProcessor.swift:847`, `CoreMLRegionDetector.swift:429` | `RecognizeDocumentsRequest` | Layout and tables | Framework-decided | Plain OCR |
| `Services/Document/Extraction/AudioTranscriptionService.swift:215-217` | `SFSpeechURLRecognitionRequest`, on-device required | Transcription | Framework-decided, on device | None; the `SpeechAnalyzer` path is compiled out (§3.2) |
| `Services/Query/Routing/QueryRouterService.swift:294` and the chunker | `NLTagger`, `NLTokenizer`, `NLLanguageRecognizer` | NER, tokens, language | Framework-decided | |
| `Services/LLM/AppleFoundationLLMService.swift:408, 680-689` | `LanguageModelSession` | Every generation | Framework-decided on device; PCC when routed | On-device fallback stage in every PCC plan |
| `Features/Telemetry/Visualizations/Embedding3DView.swift` | SceneKit | 3D atlas | GPU | |

`[evidence_level: code_verified, confidence: exact for the lines; the "unit requested" column is what the code asks for, never what ran]`

### 6.2 What the GPU execution profile actually changes

`GPUExecutionProfile` is `efficiency`, `balanced`, `performance`, `maximum`
(`DeviceCapabilityService.swift:26-30`), each with an `Engagement` of `usesCPU`, `usesNeuralEngine`,
`usesGPU` and a list of effects (`:49-110`). Concretely it drives: Core ML compute units for the
query-side models (`:812-821`), embedding units during ingestion (`:844-851`), `useMetalForVectorOps`
for the MMR matrix and for vector search, and the concurrency ceilings below. Only Performance and
Maximum let either use Metal (§4.3; corrected 2026-09-29 from "It does not gate the vector-search
GPU path", `BNNSVectorDatabase.swift:503-507` with `DeviceCapabilityService.swift:923-934`). The ladder bug fixed 2026-08-26 was that Maximum removed the Neural Engine while
claiming to add hardware. `[evidence_level: code_verified, confidence: exact]`

### 6.3 The device capability ladder

Tiers: `.baseline` (A17 Pro), `.enhanced` (A18), `.advanced` (A19), `.ultraAdvanced` (M-series
and later), `.unsupported` (`:133-138`), detected from `utsname`, the CPU brand string, and
physical memory; since 5.8 the chip name on a device is the one Metal reports and TOPS is Apple's figure where it published one (`AppleDeviceCatalog`). The scaling M5 and later chips need
was fixed 2026-08-26 after a new Mac was tiered as M3-era.

| Consumer | Range | Where |
|---|---|---|
| `maxConcurrentAgenticSteps` | 3 → 32 | `:527` |
| `agenticStepCooldownMs` | 100 → 0 | `:551` |
| `embeddingBatchSize` | concurrency, at least 16 (5.8; `vectorBatchSize` and the old tier table were read by nothing and are removed) | `DeviceCapabilityService` |
| `batchMatrixMultiplyThreshold` | `Int.max` → 16 | `:619` |
| `visionParsingConcurrency` | 2 → 64, RAM-scaled on Mac | `:675` |
| `pdfRenderingConcurrency` | 1 → 64, capped by a per-page memory estimate | `:739` |
| `embeddingConcurrency` | 2 → 128. 2 during background CPU-only ingestion and on an unsupported iPhone or iPad; `.baseline` 12, `.enhanced` 16, `.advanced` 20; an `.ultraAdvanced` (M-series) iPad 16 × (memory ÷ 8 GB, at least 1), capped at 64; a Mac 12, or 16 from M3 and 24 from M4, times the same memory factor, capped at 128, or 4 when unsupported (corrected 2026-09-29 from "2 → 64", which is the iPad cap; the Mac cap is `min(128, …)` at `:766`, the same in `4840078` and `8be003a`) | `:778` |

`[evidence_level: code_verified, confidence: high for ranges, exact for lines]`

**Since then (note of 2026-10-20, working tree).** Two rows of this ladder change nothing at run time.
`maxConcurrentAgenticSteps` is only printed in a diagnostic summary, and `agenticStepCooldownMs` has
no caller (`DeviceCapabilityService.swift:605-639`, `:1714-1715`). In §6.4 below, the "agentic cluster
insights" task group belonged to `executeMultiChainReasoning`, which nothing called
(`AgenticOrchestrator+MultiChain.swift@b914298b:24`, the task group at `@b914298b:80`). (Removed 2026-11-06 with the function; no cluster task group exists now.) `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rw executeMultiChainReasoning OpenIntelligence: no hits after removal]`

### 6.4 Concurrency topology

| Primitive | Where | Owner |
|---|---|---|
| `MainActor` | UI, `RAGService` published state, `DeviceCapabilityService.shared` | UI |
| Actors | `BNNSVectorDatabase`, `VecturaVectorDatabase`, `SQLiteFullTextService`, `VerificationGateService`, `AsyncVisionSemaphore` | Retrieval, storage, gates, OCR throttle |
| Serial ingestion loop | `RAGService.runIngestionLoop` (`:4969`) | Ingestion |
| `withTaskGroup` | Page extraction (`DocumentProcessor+PDFText.swift:755`), embeddings (`CoreMLSentenceEmbeddingProvider.swift:461`), rerank (`RAGEngine.swift:1516`), agentic cluster insights (removed 2026-11-06, `AgenticOrchestrator+MultiChain.swift@b914298b:80`), suggested questions (`SuggestedQuestionsService+Bank.swift:433`) | Ingestion, retrieval, agentic |
| `async let` | Vector and FTS5 searches in parallel (`HybridSearchService.swift:1032-1037`) | Retrieval |
| `Task.detached` | Workspace sync and artifact persistence (`WorkspaceSyncService+Bootstrap.swift:607, WorkspaceSyncService+FileCoordination.swift:209`) | Sync |
| `DispatchQueue` | `com.openintelligence.vectordb` concurrent (`VectorDatabase.swift:98`), camera analysis and capture queues (`CameraManager.swift:30-31`) | Legacy store, camera |
| `OperationQueue` | `syncVisionOperationQueue` (`VisionOCRThrottle.swift:166`) | OCR |
| `BGTaskScheduler` | Five registrations (§1.1) | Background |

`[evidence_level: code_verified, confidence: exact]`

---

## 7. iOS versus macOS

| Area | iOS | macOS | Where |
|---|---|---|---|
| Background tasks | `BGTaskScheduler` registered | Not registered (`#if os(iOS)`); Catalyst bypasses `UIBackgroundTask` | `OpenIntelligenceApp.swift:37-38`; `BackgroundTaskService.swift:143` |
| Live Activity | Yes | No | `IngestionLiveActivityService.swift` |
| PDF page raster | `UIGraphicsImageRenderer`, opaque | `CGContext`, `noneSkipLast`; the `NSImage.lockFocus` path was replaced because it exploded memory on Retina | `DocumentProcessor+TokenLimits.swift:575-607`, `:618-647` |
| GPU memory-warning observer | `UIApplication.didReceiveMemoryWarningNotification` clears the buffer pool | No equivalent observer | `GPUComputeService.swift:313` |
| Memory pressure source | `os_proc_available_memory` and the memory-warning notification | `os_proc_available_memory` only | `SystemStateMonitor.swift:429, 599` |
| Window tabbing | n/a | Disabled at launch | `OpenIntelligenceApp.swift:23-27` |
| Presentation | `fullScreenCover` for camera and the 3D atlas | `sheet` | `ChatComposerV2.swift:178, 187`; `AdaptiveVisualizationsView.swift:275-281` |

`RAGService.swift` has six `canImport(UIKit)` blocks and `DocumentProcessor.swift` three; none of
the platform branches in this document are `#if os(macOS)`. The ledger's note applies: the `#else`
half of a `canImport(UIKit)` pair is where macOS has often had the worse or missing
implementation, and it still builds and still logs healthy.
`[evidence_level: code_verified, confidence: high]`

---

## 8. The failure class, stage by stage

Several defects in this app had the same shape: a stage dropped data and every
log line still read healthy. This is where each stage could do that at this commit.

| Stage | Drop | Visible to the user? |
|---|---|---|
| Extraction | Oversized file, garbled text layer, low-confidence OCR strings, uncertain table cells | Only in logs and the stage ledger |
| Chunking | Chunk tails past 510 tokens | Logged |
| Embedding | None by design; zero vectors are prevented | |
| Persistence | Vectors without chunk rows after a mid-write crash | Repair path |
| Retrieval | Below-threshold candidates, MMR redundancy, budget-trimmed chunks, skipped siblings | Retrieval diagnostics sheet |
| Cloud | Per-chunk character allowance in the payload | Plan telemetry |
| Generation | Model refusal or guardrail filter | Mapped to an error |
| Verification | Uncited and ungrounded claims | Shown as unsupported |

`[evidence_level: code_verified, confidence: high]`

---

## 9. Claims audit of the two earlier documents

Following `oi-claim-audit`, nothing here is withdrawn from either document. These are the places where
the source disagrees or adds a condition.

### 9.1 How OpenIntelligence Works (Opus 5)

| Claim | Finding |
|---|---|
| "Audio and video go through SpeechAnalyzer" | **Wrong in every build.** The branch is behind `#if canImport(SpeechAnalyzer)`, a module that does not exist, and calls an API shape the SDK does not declare. Transcription runs on `SFSpeechRecognizer` with on-device recognition required (§3.2). |
| "384-dimensional sentence embeddings, generated on the Neural Engine through Apple's newer on-device inference path where available, falling back to Core ML" | The Core AI path exists and is the default on iOS 27 and macOS 27, so "where available" is right. "On the Neural Engine" is a request, and only on the Core ML path: the lower two GPU profiles request `.cpuAndNeuralEngine`, the upper two `.all`, and Core ML decides. Core AI exposes no placement at all. |
| "Below 1,000 chunks vDSP_dotpr; at or above 1,000 a Metal compute shader" | Right, with three conditions omitted: the GPU profile must be Performance or Full Power, a Metal device must exist, and the CPU path itself switches to `vDSP_mmul` above the device's batch threshold (§4.3; corrected 2026-09-29 from "two conditions", which left out the profile). |
| "Vision's RecognizeDocumentsRequest handles scans, photos and camera captures" | OCR is `VNRecognizeTextRequest`; `RecognizeDocumentsRequest` is the structure and table parser used on pages the complexity triage selects. Both exist; the roles are split. |
| "the nine SQLite tables" | Confirmed, nine (§3.6). |
| "Page rendering is zero-copy, converting CIImage straight to CGImage without a PNG round trip" | The render itself is a Quartz raster into a bitmap context at 360 DPI; there is no PNG step, but a full-page bitmap is allocated per page. "Zero-copy" describes the vector store's mmap, not page rendering. |
| Hardware placement generally | Thin: the document never says which unit runs OCR, transcription, reranking or generation. §0 and §6 are the answer. |

### 9.2 Audio Study Guide, Version 2 (GPT-5.6 Terra)

| Item | Finding |
|---|---|
| All 153 cited source paths | Exist (`git ls-files` check, 0 missing). |
| OI-0035, OI-0055 audio transcription anchored to `AudioTranscriptionService` | **Correct**, and more accurate than the Opus page: it names the path that actually runs. |
| OI-0126 Core AI provider, "Conditional", "selected conditionally before falling back to Core ML" | Correct, with one addition: on iOS 27 and macOS 27 `SettingsStore` makes it the default and migrates saved Core ML defaults (`:531-544`), so on those OS versions it is the primary path, not a conditional one. |
| OI-0155 1,000-chunk GPU threshold, caveat "the actual route also depends on device and user GPU policy" | Correct. Device, yes (`isGPUAvailable`), and the user GPU profile, yes (`useMetalForVectorOps`, true only for Performance and Maximum); the profile also gates MMR and Core ML units (§4.3, §6.2; corrected 2026-09-29 from "Half right" and "does **not** gate this path", `BNNSVectorDatabase.swift:503-507`). |
| OI-0551 Core ML compute units "derived from GPU execution profile and provider policy" | Correct (§3.4). |
| OI-0570 Neural Engine, status "Core" | The status is a category claim. No line in the app places work on the Neural Engine; five lines permit it (§6.1). "Core" is defensible only as "requested on the default path". |
| OI-0601 live Neural Engine utilization, "Future" | Correct; the HUD pulse is synthetic. |
| OI-0605 neural extractive QA, "Dormant" | Correct (`RAGService+QueryPipeline.swift:556`). |
| OI-0185 Metal residency set | Exists (`GPUComputeService.swift:345`). |
| Pipeline recitation, Standard Query step 10 "post-retrieval ModelExecutionPlan" | Matches the source order (`RAGService+QueryRetrieval.swift:122` after Step 5 at `RAGService+QueryContext.swift:1121`). |
| Step 6 "Cross-encode the shortlist with TinyBERT" | The model is `ReRankerModel.mlpackage`; the architecture name is not stated in code and was not verified here. |
| Equations: RRF `k ≈ 60` | Exactly 60 (`HybridSearchService.swift:297`). |

### 9.3 The delegated inventories

Six read-only inventories ran on Antigravity (five on Gemini 3.1 Pro, one on Gemini 3.7 Flash;
three earlier Sonnet attempts died mid-run). Each returned a verify command that was run under
`bash -c` and each artifact was spot-checked line by line. The launch inventory was **discarded**:
it described `OpenIntelligenceApp.init` as calling functions it does not call and cited line
numbers that do not exist (§1.1 was rewritten from source). The other five were used only for
claims that were re-read here; where a line number in this document differs from an inventory,
this document is the one that was checked.

---

## 10. What this trace does not cover

- Runtime measurements. Nothing here is a timing or a utilization figure; the ledger
  (`BenchmarkRuns/LEDGER.md`) is the only source for those, and its evidence is uneven.
- Which unit actually executed a framework-decided call on a given device. No public API
  reports it; Instruments' Core ML and Neural Engine templates on the connected device do.
- iCloud sync internals beyond the ingestion guard and the idle-churn trigger; `WorkspaceSyncService`
  is the hard-boundary file that owns them.
- Billing, quota and entitlement logic beyond the launch-path calls.

---

## 11. Verification

Run from the repository root under bash. One line per symbol is the pass condition.

```bash
bash -c 'for s in "static let shared = DeviceCapabilityService()" "BGTaskScheduler.shared.register" "gpuThreshold = 1000" "vDSP_mmul" "computeUnits = .all" "cpuAndNeuralEngine" "k: 60" "tauNormal: 0.40" "canImport(SpeechAnalyzer)" "requiresOnDeviceRecognition = true" "safeTokenLimit = maxEmbeddableTokens" "static let safeMaxSize = 310" "maxIterations: 5" "maxIterations: 3" "researchTimeBudget: TimeInterval { 180 }" "PrivateCloudComputeLanguageModel()" "batchCosineSimilarityFlatBuffer" "candidates.count > 50"; do printf "%-45s " "$s"; grep -rn --include="*.swift" -F "$s" OpenIntelligence/Services OpenIntelligence/App | grep -v "swift-transformers\|^\s*//" | head -1 | cut -c1-110; done'
```

```bash
ls /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/System/Library/Frameworks | grep -E "^(CoreAI|Speech|FoundationModels)\.framework$"
```

The second command shows that `CoreAI.framework` and `Speech.framework` exist and that no
`SpeechAnalyzer.framework` does, which is what §3.2 found.

## Corrections

### 2026-12-24

- **2026-12-24, the opening.** The two notes said what had changed by 5.7; the table replaces them. Was: **Documentation status:** Written 2026-09-01 against commit `4840078` (main, working tree clean
  apart from this file). Every file:line below was read from that tree on that date, either
  directly or through a delegated inventory that was then re-checked line by line. Line numbers
  drift; the symbol names do not, so re-verify with the commands in §11 before quoting a number.
  `[evidence_level: code_verified, confidence: exact_for_symbols_high_for_line_numbers]`

  **Since then (note of 2026-10-12).** The trace below is the tree of 2026-09-01. Two of its statements about the
  embedder no longer describe the open release. Where it says Core AI is the default on iOS 27 and macOS 27
  (the claims audit rows on the embedding sentence and on OI-0126): from 5.7 a new library on iPhone and iPad
  uses the Core ML copy and only macOS 27 defaults to Core AI (`EmbeddingProviderDefaults`). Where it says Core
  AI exposes no placement: that is still what the API offers, and the placement has since been measured. The
  Core AI copy fails Neural Engine validation when loaded and runs on the GPU (iPhone 16 Pro Max 2026-10-10,
  M3 Pro Mac 2026-10-12; figures in `Docs/ai/DECISIONS.md`, 2026-10-10). Nothing else below was re-read.
  `[evidence_level: measured for the placement, code_verified for the default, confidence: medium]`

  **Since then (note of 2026-10-20).** The query, verification and agentic sections were read against
  the working tree (`b868fc0` plus the 5.7 work in progress), and where today's code differs a dated
  note follows the section: after the stage table of §4.2, after §4.4, after the token budget in §4.5,
  after §4.6, a new §5.4 for the loop, and after the ladder in §6.3. A second review that evening
  corrected §4.4, §4.6 and §5.4 again and re-pinned `RAGService.swift` lines to the working tree read
  at 22:17. The text of 2026-09-01 is kept as it was.
