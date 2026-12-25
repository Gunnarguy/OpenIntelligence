# Corrections to Docs/ai/ARCHITECTURE.md, through 2026-12-24

This page has the older wording of `Docs/ai/ARCHITECTURE.md` and the notes that corrected it, word for word, newest first.
The page itself has what is true of version 5.9. It is kept here because `ARCHITECTURE.md` is read at the start of every
task and has a size limit. Line numbers in the old text were those of their own date.

### 2026-12-24

- **2026-12-24, the opening.** Was: A routing map, not a description. `Docs/OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md` is the deep
  reference and this file exists to get you to the right part of it, and to the right source file,
  without reading the whole set.

  `[evidence_level: code_verified, confidence: high, evidence_source: directory listing of
  OpenIntelligence/Services, file existence checks 2026-08-07; claim-by-claim re-verification against
  source 2026-09-01 — reranker model, trace stages, referenced documents and target membership;
  re-verified 2026-09-24 at d5cc916 — routing decision, fusion and rerank ownership, reranker
  fallback, Evidence Threads row, and the owner-vocabulary section]`

  Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress), where it
  disagreed with the code: the ingestion and vector storage rows, the routing row (the defaults, the rule,
  and what the consent sheet shows), the tools row, the modes row (the branch, the precision shortcut, the
  configs, and a pointer to `Docs/HOW_IT_WORKS.md` section 07 for the loop), the consent sheet row's lines,
  both lines of "Data flow", the vector store under "Persistence", and the consent invariant under "Security
  and privacy boundaries".
  Line numbers in these notes are that tree's and will move: `RAGService.swift` grew 50 lines during the pass,
  and its lines were re-pinned to the file as it stood at 22:27 PDT. Each note carries its own evidence.
- **2026-12-24, Where each area lives, ingestion.** A 2026-10-20 note, now in the row. Was: | Ingestion, chunking, OCR | `OpenIntelligence/Services/Document/` reads, cleans and cuts the text. Corrected 2026-10-20: the queue and the import itself (copy, duplicate check, embedding, both stores, the overview passage) are `RAGService.enqueueDocuments` and `RAGService.addDocument` in `Services/RAG/Orchestration/RAGService+ImportQueue.swift` and `RAGService+Import.swift`, with `RAGService+Streaming.swift` and `RAGService+TextStreaming.swift` for very large files. `[evidence_level: code_verified, confidence: high, evidence_source: RAGService+ImportQueue.swift:33, RAGService+Import.swift:33, RAGService+Import.swift:233-274]` | `Docs/INGESTION_PIPELINE.md`, §1 "The order the code runs" |
- **2026-12-24, Where each area lives, vector storage.** A 2026-10-20 note, now in the row. Was: | Vector storage | `OpenIntelligence/Services/VectorStore/`. Corrected 2026-10-20: `BNNSVectorDatabase`, one flat Float32 file per library searched by brute force, not an HNSW index (see Persistence). `[evidence_level: code_verified, confidence: high, evidence_source: BNNSVectorDatabase.swift:26-41, 1104-1201, VectorStoreRouter.swift:154-172, Package.resolved]` | Atlas §9 |
- **2026-12-24, Where each area lives, retrieval.** Line numbers read again. Was: | Hybrid retrieval, fusion, rerank | `OpenIntelligence/Services/RAG/Retrieval/` (`HybridSearchService`: vector + lexical search, boosts, top-K). Fusion is `RAGEngine.reciprocalRankFusion` and reranking is `RAGEngine.rerank`, both in `OpenIntelligence/Services/RAG/Orchestration/RAGEngine.swift`; `RAGService` calls `rerank` after `HybridSearchService` returns. `[evidence_level: code_verified, confidence: exact, evidence_source: HybridSearchService.swift:246,311,1209,1328-1334; RAGEngine.swift:1003,302; RAGService+QueryRetrieval.swift:556]` | `Docs/RETRIEVAL_PIPELINE.md` |
- **2026-12-24, Where each area lives, model routing.** The notes of 2026-10-20 and 2026-11-04, now in the row. Was: | Model routing, on-device vs PCC | Decision: `ModelExecutionPlanner.makePlan` in `OpenIntelligence/Services/RAG/Orchestration/ModelExecutionPlanner.swift`, with constraints built by `RAGService.makePostRetrievalModelPlan` and the consent gate in `RAGService.ensureCloudConsentIfNeeded`. `OpenIntelligence/Services/AIPlatform/AppleFoundationModels/` enforces an attached plan and decides the route itself when none is attached: `FoundationModelRoutePolicy.determineRoute` follows the plan at :28-46, otherwise returns `.onDevice` (its "planless branch"). (Corrected 2026-11-04: this said that without a plan it applied the manual preference and then context size against the on-device window and PCC availability, which was 5.6 and the 5.7 work before 2026-10-21; the branch is at :49-65 now and a call with no plan never reaches PCC. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelRoutePolicy.swift:23-65]`) `FoundationModelSessionFactory` builds the session; both are called from `LLMService`. `[evidence_level: code_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift:24; RAGService+StandardRetrieval.swift:873,RAGService+Generation.swift:1138,RAGService+Generation.swift:1259; FoundationModelRoutePolicy.swift:23-66; AppleFoundationLLMService.swift:408,496]` Corrected 2026-10-20 against the working tree, where those lines are now RAGService+StandardRetrieval.swift:873 (consent gate) and RAGService+Generation.swift:1138 (`makePostRetrievalModelPlan`) and AppleFoundationLLMService.swift:408, 496 and 1040. A new install's route is Hybrid with PCC permission "Ask when needed", which the chat sends as `preferCloud` with PCC allowed. On that route `makePlan` picks PCC only when PCC is usable (supported, entitled, available, quota left), the network is up, the app can ask (it is in front, or the action can bring it forward) or consent is in place (Always Allow, or Just Once for this question), the context fits PCC, and the context does not fit the device's budget or, outside Standard, the synthesis spans more than one document. With PCC picked in the model picker the chat sends `cloudOnly`, the plan's `requiresPCC` is set, and `makePlan` picks PCC whenever PCC is allowed and usable, the network is up, and the app can ask or consent is in place, with no fit or budget test. With On-Device picked it keeps every call local. It can also pick no model at all: abstain when the evidence is not enough, or the deterministic answer for an exact extraction. Standard plans once, after retrieval. Deep Think and Maximum plan inside every `generateWithProperConsent` call, and only their synthesis calls can be planned to PCC: each session, research decision and running answer is pinned to the device unless the person picked PCC in the model picker, and their other helpers (`generateWithFreshSession`) always run on the device. The consent gate runs only for a call with a plan attached (`guard modelExecutionPlan?.requiresCloudConsent == true`, RAGService+StandardRetrieval.swift:881), and Standard's answer and every `generateWithProperConsent` call attach one. `[evidence_level: code_verified, confidence: high, evidence_source: SettingsStore.swift:44-50, 450-462, LLMModel.swift:218, 264-268, ChatScreen+Sending.swift:316-334, ModelExecutionPlanner.swift:36-103, RAGService+StandardRetrieval.swift:873-927, RAGService+QueryRetrieval.swift:122-132, RAGService+Generation.swift:1194-1233, AgenticOrchestrator+Research.swift:296-309, AgenticOrchestrator+ReasoningChain.swift:643-661, AgenticOrchestrator+Maximum.swift:919-938, AgenticOrchestrator+Maximum.swift:1330, RAGService+Agentic.swift:87-130, RAGService+Agentic.swift:208-262]` | `Docs/PRIVACY_AND_ROUTING.md`, Atlas §10 |
- **2026-12-24, Where each area lives, agentic tools.** A 2026-10-20 note, now in the row. Was: | Agentic tools, App Intents, Siri | `OpenIntelligence/Services/Agentic/`. Corrected 2026-10-20: the model's tools are registered in `Services/AIPlatform/AppleFoundationModels/FoundationModelToolRegistry.swift` (`createTools`, six tools). No Deep Think or Maximum session gets them (`disableToolsForSession = true`), every synthesis passes `disableTools: true`, and Standard turns them off once it has assembled context, so no answer written from passages has them. A question answered with no passages, in an empty library for one, reaches the model with `disableTools` at its default, false, so that session can be given the tools. Recursive research asks the model to write `[SEARCH: ...]` as text. `[evidence_level: code_verified, confidence: high, evidence_source: FoundationModelToolRegistry.swift:327-360, FoundationModelSessionFactory.swift:32, LLMModel.swift:173, AgenticOrchestrator+ReasoningChain.swift:623, AgenticOrchestrator+Research.swift:263-315, RAGService+QueryContext.swift:1120-1141, RAGService+QueryPipeline.swift:501, RAGService+Generation.swift:413-418]` | Atlas §12 |
- **2026-12-24, Where each area lives, Evidence Threads.** The path mismatch it describes was fixed by 2026-11-07. Was: | Evidence Threads | `OpenIntelligence/Core/Models/EvidenceThread.swift`, `OpenIntelligence/Services/Storage/EvidenceThreadStore.swift`; owned by `RAGService` (`threadStore`, `persistChatHistory`, `createNewThread`); UI in `OpenIntelligence/Features/Chat/Conversation/ThreadSidebarView.swift` and `ChatScreen.swift`; per-tier cap `QuotaPolicy.evidenceThreadLimit`; iCloud sync `WorkspaceSyncService.synchronizeEvidenceThreads`; tests `OpenIntelligenceTests/Services/Storage/EvidenceThreadStoreTests.swift`. `[evidence_level: code_verified, confidence: high, evidence_source: RAGService.swift:52,RAGService+ChatHistory.swift:92,276-280; ThreadSidebarView.swift:28; ChatScreen+Body.swift:229, ChatScreen+Actions.swift:358; QuotaPolicy.swift:59; WorkspaceSyncService+Artifacts.swift:104,WorkspaceSyncService+Artifacts.swift:531]` Unknown: the store writes `<AppSupport>/EvidenceThreads/<container>/` (EvidenceThreadStore.swift:60) but sync reads `EvidenceThreads/` under `localRoot` = `<AppSupport>/OpenIntelligence` (WorkspaceSyncService+Artifacts.swift:538, OpenIntelligenceRuntimePaths.swift:105-111), so threads may not reach other devices. Verify: on device, create a thread in an iCloud library and check that it appears on a second device. (Corrected 2026-11-07: the store now writes `<base>/EvidenceThreads/<containerId>/` with `<base>` = `OpenIntelligenceRuntimePaths.baseDirectory()`, the folder sync reads, and moves threads out of the two older roots when it is made, so the path mismatch described here is gone in the code; the device check still stands. `[evidence_level: code_verified, confidence: high, evidence_source: EvidenceThreadStore.swift:10-21, 38-52; OpenIntelligenceRuntimePaths.swift:113]`) | Atlas §15, canonical §11 |
- **2026-12-24, Persistence.** A 2026-10-20 note, now in the text. Was: Vectors in `BNNSVectorDatabase`, text and metadata in SQLite with an FTS5 index, threads in
  `EvidenceThreadStore`, library state reconciled across devices by `WorkspaceSyncService`. All four
  are hard-boundary in some respect. A schema, format, or model-dimension change forces existing users
  to reindex their entire library, which is why they are gated.

  Corrected 2026-10-20 against the working tree: the vector store is one flat file per library,
  `_vectors.bin` of raw Float32 in arrival order beside `_norms.bin` and `_meta.json`, all three rewritten whole
  at each save, with no index, no quantisation and no clustering. A search compares the question with every vector, with Metal on the GPU
  from 1,000 vectors when the device allows it and with vDSP on the CPU otherwise. It is not HNSW: VecturaKit is
  not a dependency, so the `vecturaHNSW` kind falls back to this store. The FTS5 tables share one
  `fulltext.sqlite` across libraries through a `container_id` column, with porter stemming and section
  titles weighted 10, section paths 5 and body text 1. If a library's embedder can't be loaded at import and a
  stand-in is used, the library is switched to the stand-in and its vectors are cleared before the import goes
  on. `[evidence_level: code_verified,
  confidence: high, evidence_source: BNNSVectorDatabase.swift:26-41, 1036-1091, 1104-1201,
  VectorStoreRouter.swift:154-172, Package.resolved, SQLiteFullTextService.swift:87-94, 242-255, SQLiteFullTextService+Chunks.swift:714-735,
  RAGService+Import.swift:493-545 (`invalidateVectorStore(for:clearStorage: true)` at 527 and 532)]`
- **2026-12-24, Security and privacy boundaries, the document overview.** An open question of 2026-10-20, closed on 2026-11-04. Was:   Open question, 2026-10-20: one import step was not traced. When `SystemLanguageModel.default` is
    unavailable, the document overview is requested through `RAGService.llmService` with a config that carries
    no route plan and allows PCC, so `FoundationModelRoutePolicy`'s planless branch decides where it runs, and no
    consent check is on that path. Whether that can send a document's text to PCC is not known.
    `[evidence_level: inferred, confidence: medium, evidence_source: DocumentSummaryService.swift:270-314,
    LLMModel.swift:146-173, FoundationModelRoutePolicy.swift:49-95]`
    Closed 2026-11-04: a call with no plan returns `.onDevice` in `determineRoute` (5.7, 2026-10-21), and
    `LLMService` reaches PCC only through that function (its two callers, AppleFoundationLLMService.swift:496 and AppleFoundationLLMService.swift:1040), so
    the overview fallback stays on the device. `[evidence_level: code_verified, confidence: high,
    evidence_source: FoundationModelRoutePolicy.swift:49-65, AppleFoundationLLMService.swift:496, AppleFoundationLLMService.swift:1040; grep -rn "determineRoute(" OpenIntelligence]`
- **2026-12-24, Security and privacy boundaries, consent.** The first sentence ended "and only after the user has seen which excerpts would be sent", which the 2026-10-20 note corrected. Was: Only final answer generation may leave the device, only to Apple Private Cloud Compute, only with
    consent, and only after the user has seen which excerpts would be sent.
    Corrected 2026-10-20 against the working tree: the consent sheet (Always Allow, Just Once, Deny) does
    not show the excerpts. It shows what Private Cloud Compute is and, under Show Details, the provider, the
    model and how much would be sent: the prompt's and the context's size in characters, the number of
    passages, the payload's size and why PCC was chosen. After Always Allow, later sends are not asked about.
    A new install's route is Hybrid with permission "Ask when needed", so the sheet can come up on any question
    whose context does not fit the device or, outside Standard, whose synthesis spans more than one document,
    and on any question once PCC is picked in the model picker. "Final answer generation" is, in Standard, the
    answer, a citation retry (only when reliability mode and developer tuning are both off and the answer was not
    streamed) and an integrity repair of a malformed answer, all on the answer's route. In Deep Think and
    Maximum it is their synthesis calls, and once PCC is picked in the model picker their sessions can go too
    (the routing row above). `[evidence_level: code_verified, confidence: high, evidence_source:
    CloudConsentPromptView.swift:7, 45-71, 172-196, 204-263, RAGService+StandardRetrieval.swift:873-927, RAGService+QueryAnswer.swift:66-166,
    ModelExecutionPlanner.swift:36-103, RAGService+Agentic.swift:208-220]`
- **2026-12-24, Non-obvious constraints, retrieval measurement.** The cause was fixed on 2026-11-05. The two roadmap rows were To Do when this was written. Was: **Retrieval measurement exists but is not yet trustworthy.** The harness does measure it —
    `BenchmarkRuns/LEDGER.md` carries nDCG and MRR@10 figures — so the older claim that it never had
    is withdrawn as of 2026-09-01. The live problem is different and worse: retrieval is
    **nondeterministic**, two runs of one build returning different evidence for one question, so no
    A/B between components is trustworthy, including judgements about what already shipped. It is a
    Future Backlog item, not the current work: the roadmap rows "Retrieval is nondeterministic, which
    makes every quality change in the stack unfalsifiable"
    (https://app.notion.com/3cc49a74d54f81d7a88dffe679ce9bb1) and "Two runs of one build return
    different evidence for the same question" (https://app.notion.com/3bf49a74d54f81189046d2f007f68272)
    were both To Do in Future Backlog on 2026-09-29, when `Docs/ai/STATE.md` had 5.5 as the open release (5.7 is the open release on 2026-10-12).
    (Corrected 2026-09-29: this line used to call it the
    current work.) `[evidence_level: artifact_derived, confidence: high, evidence_source: Notion
    roadmap data source queried 2026-09-29; Docs/ai/STATE.md Objective]`
