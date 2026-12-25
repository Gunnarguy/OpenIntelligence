# File map of the split files

Which file holds what, for the large Swift files split by job on 2026-11-05 and 2026-11-07 (5.8). Read this before editing
one of these types, or when an older doc, commit or citation names a line that is no longer there. To find a line of an old
file: `python3 scripts/split_linemap.py File.swift:N`. It is a separate page so that the every-task read set stays small
(`test_every_task_loads_only_the_small_universal_set`).

## The two largest types, by file (split 2026-11-05)

`RAGService` and `AgenticOrchestrator` were one file each, 23,427 and 9,447 lines (391,593 and 161,551 tokens by
Anthropic's counter). On 2026-11-05 each was split into extension files by job, moving whole sections unchanged; the
only edits were access keywords (`private` removed from 236 declarations another file now uses).
Every caller is unchanged: an `extension RAGService` in another file is the same type. A line cited as
`RAGService.swift:N` or `AgenticOrchestrator.swift:N` before then is found with `python3 scripts/split_linemap.py
RAGService.swift:N` (map in `Docs/ai/split-2026-11-05-linemap.json`, lines as of `e68facb2`).

| File (`Services/RAG/Orchestration/`) | Lines | Holds |
|---|---|---|
| `RAGService.swift` | 1,403 | the class: stored and published state, dependencies, setup, model service, the extension files' stored properties |
| `RAGService+Types.swift` | 334 | audit snapshot, retrieval log entry, ingestion context and the other small types |
| `RAGService+ChatHistory.swift` | 1,198 | chat history, evidence threads, transcript persistence, the import queue's saved state |
| `RAGService+Consent.swift` | 449 | Private Cloud Compute consent, pipeline tracing |
| `RAGService+StandardRetrieval.swift` | 1,335 | Standard's retrieval helpers: cross-references, spec-table sniper, section boost, lexical relevance, contextual retrieval |
| `RAGService+SentenceExtraction.swift` | 788 | sentence-level extraction for lookups |
| `RAGService+Storage.swift` | 1,719 | document persistence, workspace reload, vector store access, removing a deleted library's records from this device (`removeRecordsOfDeletedLibraries`, 5.8) |
| `RAGService+Import.swift` | 1,667 | document management: `addDocument` (33-443, its steps as methods below it), the duplicate check, embedding, both stores. Split again 2026-11-07 into the three files below: |
| `RAGService+ImportQueue.swift` | 992 | the import queue: `enqueueDocuments`, `runIngestionLoop`, pause, cancel and purge (with `purgeQueueItemsOfDeletedLibraries` and the wait for a library not on this device yet, 5.8), the re-embed kicks, `syncIngestionLiveActivity` |
| `RAGService+ImportEnrichment.swift` | 380 | `enrichImportedDocument` and the deferred-enrichment bookkeeping (`shouldDeferEnrichment`, `deferredEnrichments`, `runDeferredEnrichmentsIfNeeded`); from 5.9.1 also the sample a file read in pieces is enriched from (`enrichmentSampleLimit`, `learnWords`) |
| `RAGService+IndexHealth.swift` | 887 | the embedding fingerprint, `evaluateSemanticIndexHealth`, the self-healing rebuilds, `rebuildLocalSearchIndexesFromCanonicalState` |
| `RAGService+Deletion.swift` | 1,027 | deleting with undo |
| `RAGService+SelfTuning.swift` | 271 | self-tuning |
| `RAGService+AgenticQuery.swift` | 1,046 | thinking timeline, `executeAgenticQuery` (Deep Think and Maximum entry) |
| `RAGService+QueryPipeline.swift` | 1,090 | Standard's question path: `query`, `queryWithAudit`, `reQueryWithAgenticMode` and `queryInternal` (141-1088), which calls the step methods in the five files below, in order (80 of them at the split). Split again 2026-11-07: |
| `RAGService+QueryPreparation.swift` | 985 | 14 steps before retrieval: `unpackRuntimeContext`, `resolveQueryContainer`, `sizeStandardTopK`, the semantic query cache, `rewriteQueryWithModel`, `expandQueryForRetrieval`, `gateAndGenerateHyDE`, `embedQuery`, `planSearchRouting`, `decideIterativeRetrieval` |
| `RAGService+QueryRetrieval.swift` | 1,503 | 20 retrieval steps: `runHybridSearch`, `runIterativeRetrieval`, `applyPostRetrievalModelPlan`, `rerankCandidates`, `runRetrievalCascade`, `retryWithCleanKeywordQuery`, `filterLowConfidenceChunks`, `diversifyWithMMR`, `expandParentDocuments`, `injectExternalEvidence`, `rescueDroppedSpecChunks`, `ensureMultiDocumentCoverage` |
| `RAGService+QueryContext.swift` | 1,520 | 16 context steps: `prepareContextCandidates`, `compressContextCandidates`, `packContextWithGraph`, `runCorrectiveRetrieval`, `assembleStandardContext`, `runSpecTableSniper`, `disableToolsForAssembledContext`, `computeContextCharBudget`, `orderContextCandidates`, `assessEvidenceBeforeGeneration` |
| `RAGService+QueryAnswer.swift` | 1,280 | 16 generation steps: `composeStandardGenerationConfig`, `buildGenerationPrompt`, `retryForMissingCitations`, `repairResponseIntegrity`, `applyPrecisionLookupOverride`, `verifyAnswerAgainstEvidence`, `applySourceOnlyCheck`, `calibrateConfidenceAndLogCompletion`, `buildStandardResponse` |
| `RAGService+QueryExits.swift` | 950 | 14 early exits and recoveries: `handleNoRetrievedPassages`, `handleNoConfidentPassages`, `enforcePassagesNeeded`, `applyHardRelevanceGate`, `answerWithExtractiveSummary`, `abstainForMissingCitations`, `abstainOnFailedVerification`, `answerWithoutDocuments`, `recoverFromQueryFailure` |
| `RAGService+Generation.swift` | 2,040 | direct chat fallback, context homogeneity, model routing after retrieval, `generateWithFallback` |
| `RAGService+AnswerFinishing.swift` | 2,045 | content classification, response finishing and cleanup, precision-lookup overrides, corrective retrieval |
| `RAGService+Device.swift` | 553 | device capability and chip detection, `RAGServiceError` |
| `RAGService+ToolHandler.swift` | 1,094 | `RAGToolHandler`, including `executeFullRetrievalPipeline` (Deep Think's and Maximum's search) |
| `RAGService+Streaming.swift` | 314 | a PDF over 10 MB imported in batches: `importLargePDFStreamed` |
| `RAGService+TextStreaming.swift` | 845 | large text and JSON Lines files imported in pieces, with the saved state a restart continues from |
| `RAGService+TablePassages.swift` | 101 | a table summary among the candidates is replaced with its table: `withTablesForSummaries` (5.8) |
| `RAGService+AnswerHeadline.swift` | 214 | rule-based repairs to an answer: a stray list number, a total no passage states, echoed prompt sections, copied reference numbers (5.8) |
| `RAGService+AnswerResponsiveness.swift` | 189 | `judgeResponsiveness` and `ensureAnswerResponds`, whether the answer answers the question (5.8) |
| `RAGService+QuotesOnly.swift` | 87 | `quotesOnlyResponse`, the answer made of the documents' own words with no model (5.8) |
| `RAGService+BackgroundModelCalls.swift` | 58 | `waitBeforeModelCallWhileInBackground`, for Deep Think and Maximum (5.8) |
| `RAGService+KnowledgeRetrievalEngine.swift` | 14 | the `KnowledgeRetrievalEngine` conformance |

| File (`Services/Agentic/`) | Lines | Holds |
|---|---|---|
| `AgenticOrchestrator.swift` | 989 | the class, its state, `executeHoldingAnswerStream` (Deep Think's run) |
| `AgenticOrchestrator+Types.swift` | 289 | `ThinkingStep`, `AgenticConfig`, `AgenticResult`, chain and cluster configs, `AgenticError` |
| `AgenticOrchestrator+Retrieval.swift` | 1,729 | retrieval quality, evidence budget, step executors, `executeMultiQuerySearch`, cross-references, graph expansion |
| `AgenticOrchestrator+Research.swift` | 520 | the recursive research loop |
| `AgenticOrchestrator+SelfRAG.swift` | 1,227 | Self-RAG, Self-RAG 2.0 verification and citations, speculative RAG |
| `AgenticOrchestrator+ReasoningChain.swift` | 1,535 | `executeReasoningChain` (Deep Think's sessions) |
| `AgenticOrchestrator+Maximum.swift` | 1,642 | `executeTrueUnlimitedReasoning` (Maximum) |
| `AgenticOrchestrator+MultiChain.swift` | 1,036 | the shared chain helpers: `gatherAllRelevantChunks` (Maximum's larger pool), chain and session prompts, insight extraction, answer cleanup. The multi-chain path itself (1,536 lines before) had no caller and was removed 2026-11-06. |
| `RAGService+Agentic.swift` | 402 | the `RAGService` extension the orchestrator uses |

`[evidence_level: measured, confidence: exact, evidence_source: wc -l at v5.9.0 (23c4815b), measured 2026-12-24; the move check that every original line is in the new files once, access keywords aside]`

## The other large files, by file (split 2026-11-05)

Fifteen more files, 60,585 lines in all, were split the same way that night. Whole sections or whole types moved into files named for their job, and the only code edits were `private` and `fileprivate` removed where another file now uses a declaration. Each move was checked line by line (`BenchmarkRuns/2026-11-05-file-split/prove_move.py`: every original line once, none added, blank lines counted, each file in the original order), for calls that could bind to a different declaration once a `private` one moved to another file (`overload_check.py`, `widen_overload_sets.py`, `widen_check.py`), and on iOS and macOS builds. `python3 scripts/split_linemap.py File.swift:N` gives where a line of the old file went; the commit before each split is under `_bases` in `Docs/ai/split-2026-11-05-linemap.json`. The file counts and line counts in this table are from the split. In 5.9 `DocumentLibraryView` also has `+Mac` (its Mac toolbar, 5.8) and `DocumentProcessor+DocumentIngestionEngine.swift` holds a protocol conformance.

| Old file | Lines before | Now | What went where |
|---|---|---|---|
| `ChatScreen.swift` (`Features/Chat/Conversation/`) | 4,922 | 9 files, largest 1,588 lines | `+Body`: `body`, its lifecycle and presentation layers, the metrics bar and live metrics, the screenshot demo seed. `+Actions`: starter prompts, suggestions, history, export, new/clear/stop/regenerate/go deeper, illustrate, transform actions. `+Content`: the main content views. `+Sending`: sending, attachments, the Maximum paywall, toasts. `+Streaming`: streaming cadence, partial answers, error text. |
| `DocumentProcessor.swift` (`Services/Document/Processing/`) | 10,669 | 14 files, largest 1,750 lines | `+Import`: `processDocument`. `+TextExtraction`: page text and structure inference. `+PDFText`: text quality, headers and footers, PDF loading. `+StructuredParsing`: Apple's structured parsing (1,397 lines), split again 2026-11-07 into `+StructureChunks` (707 lines: `createStructureAwareChunks` and the table, list, figure and paragraph chunk builders) and `+StructureText` (775 lines: `classifyDocumentCategory`, `makeChunkMetadata`, table and list text, label and metadata sanitising). `+TokenLimits`: token limits and coverage checks. `+ImagesAndOCR`, `+Layout`, `+TablesAndTextFiles` (tables, text files, JSON records), `+MediaAndOffice` (audio and video, Office and iWork), `+Checkpointing`, `ZIPArchive`. Stays: configuration, GPU, tracing, progress, chunking strategy. |
| `SettingsView.swift` (`Features/Settings/`) | 3,684 | 8 files, largest 809 lines | `+List` (the index and root list), `+Account` (hero, billing), `+ModelAndCloud` (model, Private Cloud Compute, shared-workspace sync), `+Device` (context window, silicon, GPU), `+Modes` (generation, retrieval, mode features), `+AppleIntelligence`, `+AppearanceAndSupport`. |
| `AdaptiveVisualizationsView.swift` (`Features/Telemetry/Visualizations/`) | 3,238 | 5 files, largest 1,072 lines | Nine views; the four other groups moved whole into files named for them. |
| `UnifiedMetricsBar.swift` (`Features/Chat/Response/`) | 4,800 | 8 files, largest 835 lines | `+CompactStrip` (the two-row strip and premium badges), `+Badges`, `+DetailsPanel`, `+ReasoningAndSearch`, `+RunSections`, `+CompactRows`, `+IntelligenceCard`. Stays: the audit data (the struct's stored properties, so its memberwise initializer) and the format helpers. |
| `Embedding3DView.swift` (`Features/Telemetry/Visualizations/`) | 5,134 | 9 files, largest 1,348 lines | `EmbeddingSpaceRenderer+Panels`, `+SearchAndHelp`, `+Stats`, `+Data`; `Embedding3DSceneView`, `AtlasChart3D`, `SceneViewContainer`, `SceneConstruction` (the scene-building functions) moved whole. Every new file repeats the file's `#if canImport(SceneKit)`. |
| `LLMService.swift` (`Services/LLM/`) | 2,326 | 2 files, largest 1,925 lines | `AppleFoundationLLMService.swift`: the Apple Foundation Models service, one class inside `#if canImport(FoundationModels)`, moved whole. Stays: the protocols, streaming and usage types, the mock and unavailable services, `LLMError`. |
| `SemanticChunker.swift` (`Services/Document/Chunking/`) | 2,325 | 5 files, largest 792 lines | `+Chunking`, `+Structure`, `+Boundaries`, `+Extraction`. The class is `nonisolated`, so each file is a `nonisolated extension` (a plain extension would make the moved methods main-actor isolated under this module's default isolation). |
| `SuggestedQuestionsService.swift` (`Services/Query/UX/`) | 4,463 | 6 files, largest 1,717 lines | One file per step: `+Bank` (bank and API), `+ChunkSelection`, `+LLMGeneration`, `+ContentFallback` (steps 3 and 4), `+Grounding`. |
| `SQLiteFullTextService.swift` (`Services/Storage/`) | 3,684 | 6 files, largest 1,068 lines | `+Documents`, `+Chunks`, `+Search`, `+Statistics`, `+ContentReader`. The schema (initialization, migrations, column helpers) stays in the main file, unchanged. Hard boundary: the owner names it before an edit. |
| `WorkspaceSyncService.swift` (`Services/Infrastructure/Storage/`) | 4,275 | 7 files, largest 769 lines | `+Bootstrap`, `+LibrarySync`, `+Merging`, `+Artifacts`, `+Reconciliation`, `+FileCoordination`, cut at member boundaries (no section markers). Written new for 5.9.1 (2026-12-25), 13 files in all: `+Deletions` (what may leave iCloud, waiting for a missing list), `+LastSynced` (what another device's deletion may take), `+Conversations` (joining two copies message by message), `+MovingOffICloud`, `+PausedLibraries` (a plan that ended), `+FoundInICloud`. Hard boundary across all of them. |
| `VisualizationsView.swift` (`Features/Telemetry/Visualizations/`) | 3,661 | 10 files, largest 612 lines; 7 since 2026-11-06 | 35 views; groups moved whole into files named for the view they serve, plus `VisualizationMath`. No screen presented `VisualizationsView`, so on 2026-11-06 it was removed with `PipelineTimelineView.swift` and `SemanticClusteringView.swift`; `SimilarityHeatmapView`, `CorpusStatsViews`, `QueryAnalyticsView` and `VisualizationMath` stay, parked for a rewire (roadmap, Future Backlog). |
| `DatabaseDashboardView.swift` (`Features/Database/`) | 2,806 | 8 files, largest 539 lines | `+Header`, `+Overview`, `+Index`, `+MaintenanceAndSearch`; `DatabaseSupportingViews`, `LibraryIntelligenceCard`, `DocumentPreviewSheet` moved whole. |
| `ContainerSettingsSheet+Sections.swift` (`Features/Documents/Settings/`) | 2,001 | 6 files, largest 648 lines | `ContainerSettingsSheet+Chunking`, `+Intelligence`, `+Search`, `+NerdStats`; `ChunkingPreview` moved whole. |
| `DocumentLibraryView.swift` (`Features/Documents/Library/`) | 2,597 | 5 files, largest 709 lines | `+DocumentList`, `+SharedWorkspace`, `+Body`, `+Actions`, cut at member boundaries (no section markers). Stays: the view's state and derived values. |

`[evidence_level: measured, confidence: exact, evidence_source: wc -l after each split; prove_move.py on each split's plan in BenchmarkRuns/2026-11-05-file-split/plans]`
