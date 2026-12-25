# OpenIntelligence Hard Limits and Claim Constraints

The sizes and limits OpenIntelligence 5.9 works within, where each figure comes from, and what they mean for anything written about the app. [Limitations](../LIMITATIONS.md) is the plain list for people who use it.

## Current Status

The tables were checked against 5.9's code on 2026-12-24, and the code is the evidence for them. Text in the app, log lines and old comments aren't evidence of a larger context window, of Apple embeddings or of a finished SDK. The throughput figures are one iPhone's, from July 2026, and haven't been measured again here.

## Absolute Limits

### LLM Constraints (Public Apple Foundation Models Path)

| Constraint                     | Value                                    | Why it matters                                                                     |
| ------------------------------ | ---------------------------------------- | ---------------------------------------------------------------------------------- |
| On-Device Context window       | **what the SDK reports**, or 4,096         | `FoundationModelTokenBudget.contextSize` returns `SystemLanguageModel.default.contextSize`. When the model reads 0, as it does while the app is in the background, the last size read since launch is used, or 4,096 if there wasn't one |
| PCC Context window             | **32,768 tokens (unverified)**           | a fixed fallback in `FoundationModelTokenBudget`. The real value is read asynchronously on 27, by `LiveFoundationModelCapabilityProvider` |
| Model size                     | **not claimed**                          | the SDK has no way to pick a model size or read its parameter count. On iOS and macOS 27 it gives the on-device model's name, and Settings has shown it since 5.8 (`FoundationModelTokenBudget.reportedOnDeviceModelName`) |
| Public PCC/server-model access | **Native iOS/macOS 27+ API**             | the app calls `PrivateCloudComputeLanguageModel` directly |
| Recommended tool count         | **3-5 tools**                            | tool descriptions take up space in the window                                      |

How the code uses these:

- **The routing decision uses the size the SDK reports.** `RAGService` sizes a plan from the on-device and PCC windows in `LiveFoundationModelCapabilityProvider`'s snapshot, and the route comes from that plan. A request without a plan runs on the device, with no size check. The window varies by device: Apple's sample code in WWDC26 session 319 gives `SystemLanguageModel().contextSize` as 8192 on newer devices. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelRoutePolicy.swift determineRoute; FoundationModelTokenBudget.swift contextSize; RAGService+Generation.swift makePostRetrievalModelPlan]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/videos/play/wwdc2026/319/ (code at 5:58), fetched 2026-09-29]`
- **PCC needs version 27.** The SDK declares `PrivateCloudComputeLanguageModel` `@available(iOS 27.0, macOS 27.0, visionOS 27.0, watchOS 27.0, *)`. The app makes one in two places, the session factory and the capability provider, both behind `if #available(iOS 27.0, macOS 27.0, *)` inside `#if compiler(>=6.4)`. On 26 the session factory throws `LLMError.modelUnavailable`. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModels.swiftinterface:43-45 in the iPhoneOS SDK of Xcode 27.0 (27A266a); FoundationModelSessionFactory.swift; FoundationModelCapabilityProvider.swift]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel (introducedAt 27.0), fetched 2026-09-29]`
- **The 32,768 figure isn't measured.** It's a fixed fallback in the code, and the comment on it sends routing code to the live capability provider. Apple documents the same size: its PCC article gives a 32K-token context, and the sample code in WWDC26 session 319 gives `PrivateCloudComputeLanguageModel().contextSize` as 32768. What hasn't been measured is the value the app receives when it runs. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelTokenBudget.swift contextSize; FoundationModelCapabilityProvider.swift]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute and https://developer.apple.com/videos/play/wwdc2026/319/, both fetched 2026-09-29]`
- **Deep Think or Maximum alone doesn't send an answer to PCC.** Under Hybrid the plan picks PCC when the evidence doesn't fit the device's budget, or when a Deep Think or Maximum answer draws on more than one document. The PCC budget also has to fit, and the network, consent and capability checks have to pass. `[evidence_level: code_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift makePlan; FoundationModelRoutePolicy.swift determineRoute]`

### Measured generation throughput (physical device, 2026-07-30)

These are from one iPhone with an A18 Pro. The sample document inside the app gives the same on-device figures.

| Path | Throughput | TTFT | Sample |
| :--- | ---: | ---: | :--- |
| On-device (`SystemLanguageModel.default`) | **27 tok/s** | 2.2–3.2 s | 340 tokens in 15.44 s |
| Private Cloud Compute | **86 tok/s** | 2.2–2.5 s | 453 tokens in 7.45 s |

PCC wrote about 3.2 times as many tokens a second as the device in these runs, and no answer started in under 2 seconds.

`[evidence_level: measured, confidence: high_for_this_device_unverified_across_hardware, evidence_source: four iPhone A18 Pro Deep Think runs 2026-07-30]`

### Embedding Constraints

| Constraint                   | Value                   | Why it matters                                      |
| ---------------------------- | ----------------------- | --------------------------------------------------- |
| Max Core ML embedding tokens | **510**                 | 512 minus CLS and SEP                               |
| Core embedding dimension     | **384**                 | every vector in a library must have the same size   |
| Tokenizer                    | byte-level BPE (Granite) since 5.8, BERT WordPiece through 5.7 | a count of words doesn't give the count of tokens   |
| Apple FM embeddings          | **not available today** | `AppleFMEmbeddingProvider.swift` is an unfinished stub |

### Chunking Constraints

| Constraint                 | Value               | Why it matters                                     |
| -------------------------- | ------------------- | -------------------------------------------------- |
| Target chunk size          | about **260** words | the highest target the import accepts              |
| Hard chunk ceiling         | **310** words       | leaves room for the prefix added before embedding  |
| Contextual prefix overhead | about **30** words  | counted when the ceiling was chosen                |

### Context Packing Constraints

Standard works out its evidence budget for each question. The numbers below are the code's, and the 3,190 is a measurement.

| Constraint | Value | How it's used |
| --- | --- | --- |
| Standard on the device | the window, less 120 tokens, the question and 150 to 300 tokens for the answer, times 0.88 | turned into characters at 1.4 a token |
| Most evidence, Standard on the device | **10,000** characters, or 2,500 for a question the app classes as trivial | 3,190 tokens (about 4,470 characters) on my iPhone 16 Pro Max on 2026-10-16, when its window was 4,096 |
| Most evidence when PCC may answer | **45,000** characters, or 6,000 for a trivial question | sized for 32,768 tokens at 2.5 characters a token. An answer then kept on the device is packed again to the device's budget |
| One Deep Think session | the window, less 700 tokens for the reply, 400 for the prompt, 256 for safety and the text carried over, up to **3,200** | the ceiling is on purpose. In one test on a Mac, the model missed more of what was there when it was given more |

`[evidence_level: code_verified, measured for the 3,190, confidence: high, evidence_source: RAGService+QueryContext.swift computeContextCharBudget; RAGService+QueryPipeline.swift:509-557; FoundationModelTokenBudget.swift; SessionEvidencePlan.swift; AgenticOrchestrator+ReasoningChain.swift:275-281]`

### Infrastructure Constraints

| Constraint           | Value                                    | Why it matters                                      |
| -------------------- | ---------------------------------------- | --------------------------------------------------- |
| OCR render scale     | **5x to 6x adaptive**                    | higher for small print, tables, columns or a garbled text layer. The Full Power compute profile always uses 6x |
| Simulator limitation | the app switches Apple's model off there | `scripts/sim_model_copy.py` makes a copy of the source that uses it in the iOS 27 Simulator. A run there still isn't a check on a device |
| Vector persistence   | memory-mapped binary files plus metadata | stored in the app's own folders                     |

- The app can't pick or see which of Apple's vision models reads a page.
- The app has its own rules for when a page needs a sharper image or a second reading.

## What These Limits Mean For Claims

### Safe current claims

- indexing and retrieval run on the device
- retrieval uses full-text search and vector search together
- answers cite their passages, and the app checks an answer against them
- answers are written by Apple's models, on the device or on PCC where it's available
- under Hybrid, an answer can go to Private Cloud Compute when its evidence is too big for the device, or when a Deep Think or Maximum answer draws on several documents. Don't name a context size, because the 32,768 above is a fallback nobody has measured in the app

### Claim only with caveats

- offline: importing, indexing, searching and on-device answers work with no network. Private Cloud Compute needs one, a file that isn't on the device has to be downloaded first, and so does Apple's speech model the first time you dictate a question
- Private Cloud Compute: the servers are Apple's, and the app decides when to ask for them (`ModelExecutionPlanner`, after retrieval)
- SDK or XCFramework: the code has an `OIEngine` type for evaluation. It isn't a finished SDK. From 5.9.1 it can be used as a Swift package from a checkout, with one library and five documents, and there's no binary
- benchmark results: they compare one build with another on small test sets. Nobody outside has audited them

A new install starts on Hybrid with the permission "Ask when needed". In Deep Think and Maximum only the syntheses can be planned to PCC, unless Private Cloud Compute is picked in the model picker. `[evidence_level: code_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift makePlan, SettingsStore.swift, RAGService+Agentic.swift:225-231]`

### Do not claim from current repo state

- Apple Foundation Models embeddings
- full GraphRAG
- guaranteed correctness
- reliability for medical, legal or safety work

## Why Full GraphRAG Is Not A Current Claim

The code has some graph-style retrieval:

- cross-reference extraction
- parent and neighbor expansion
- RAPTOR-lite summaries
- names and terms stored with each passage. An index of them by entity exists (`EntityIndexService`), and nothing fills it in 5.9

It doesn't have these parts of GraphRAG:

- entity resolution
- graph community detection
- community summaries
- graph-centric retrieval evaluation

If you write "graph-style context packing" or "GraphRAG-lite", say what it leaves out in the same place.

## Repo-Specific Constraints That Matter In Public Claims

- `AppleFMEmbeddingProvider.swift` is a stub, so the app doesn't have Apple embeddings.
- `OIEngine` exists, and it still runs through the app's own services. It has the free plan's limits, with no way to raise them: one library and five documents.
- Libraries share the SQLite tables, and each row has the `container_id` of its library. They aren't separate databases.
- Each library has its own vector store, in the app's support folder.
- The benchmark harness runs only in Debug builds.
- StoreKit and the plans screen belong to the app. They say nothing about the engine as an SDK.

## Practical Checklist Before Making A Public Claim

- Is it still true on a device whose window is 4,096 tokens?
- Does it avoid saying the app controls PCC, or that its window is a size the app has measured?
- Does it avoid suggesting Apple embeddings?
- Does it avoid "full GraphRAG"?
- Does it avoid treating a citation or a check as a guarantee of accuracy?
- Does it avoid any suggestion that the app is approved for regulated work?

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, LLM Constraints, the on-device window.** **SDK-reported**, 4096 fallback          | `FoundationModelTokenBudget.contextSize` returns `SystemLanguageModel.default.contextSize` on iOS/macOS 26+; 4096 is used before 26, and on 26+ when the model reads 0 (it does while the app is in the background) and nothing was read earlier in that launch (corrected 2026-12-24) |
- **2026-12-24, LLM Constraints, the model's size.** the public SDK exposes no parameter-count or model-size selector; see the v4.7 "Public Model Truth" work. On iOS/macOS 27 it does give the on-device model's name, and since 5.8 Settings shows it (`FoundationModelTokenBudget.reportedOnDeviceModelName`; 2026-12-24) |
- **2026-12-24, Measured generation throughput, the first paragraph. The card in Settings lists the device's hardware in 5.9 and has no speed on it (`ActiveDeviceCard.swift`).** First real numbers, from an iPhone A18 Pro. These superseded the unbacked `< 0.8 s` TTFT and `≈65 tok/s` figures that the Settings capability card asserted until 2026-08-05. The card now reads `2-3 s` and `27-86 tok/s`, both labelled `A18 Pro`, so the shipped copy and this table no longer disagree.
- **2026-12-24, Measured generation throughput, the comparison with figures the app no longer shows.** **PCC is roughly 3.2× faster per token than on-device.** The claimed `≈65 tok/s` is about 2.4× optimistic for the local path and is only exceeded by PCC. No observed TTFT was under 2 seconds, so `< 0.8 s` is not supported on this hardware.
- **2026-12-24, Claim only with caveats, offline.** offline behavior: core local indexing and some answer paths can work locally, but execution mode and Apple-managed routing matter
- **2026-12-24, Why Full GraphRAG Is Not A Current Claim, entity indexing (`EntityIndexService.swift:31`: nothing outside the file calls `indexChunk` or `indexChunks`).** entity indexing
- **2026-11-07, LLM Constraints, the routing decision (also corrected 2026-09-29).** **The routing decision uses the SDK value.** Corrected 2026-09-29: this bullet said `FoundationModelRoutePolicy` hardcodes `let onDeviceLimit = 4096` and never consults `FoundationModelTokenBudget.contextSize` or `FoundationModelCapabilityProvider`. That was true when it was written; commit `176e32c` changed it on 2026-08-06. The planless branch now sets `let onDeviceLimit = FoundationModelTokenBudget.contextSize(isAppleFMOnDevice: true)`, which returns `SystemLanguageModel.default.contextSize` on iOS/macOS 26 and later and 4096 only as the fallback. (Corrected 2026-11-07: from 5.7, commit `537b9bc4` on 2026-10-21, the planless branch returns `.onDevice` with no size check, so a request that should reach Private Cloud Compute has to carry a plan; `FoundationModelRoutePolicy.swift:49-65`.) When a `ModelExecutionPlan` is attached the route comes from the plan, which `RAGService` sizes from the on-device and PCC context sizes in `LiveFoundationModelCapabilityProvider`'s snapshot. The route policy itself still never calls the capability provider. The difference matters on iOS 27, where the sample code in Apple's WWDC26 session 319 gives `SystemLanguageModel().contextSize` as 8192 on newer devices. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelRoutePolicy.swift:28-47,49-65; FoundationModelTokenBudget.swift:36-47; RAGService+Generation.swift:1236-1258]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/videos/play/wwdc2026/319/ (code at 5:58), fetched 2026-09-29]`
- **2026-11-07, LLM Constraints, the PCC version (also corrected 2026-09-29).** **PCC is an iOS/macOS 27 API, not 26.** Corrected 2026-09-29: the table said "Native iOS 26+ API". The SDK declares `PrivateCloudComputeLanguageModel` `@available(iOS 27.0, macOS 27.0, visionOS 27.0, watchOS 27.0, *)`, and both places the app constructs it, the session factory and the capability provider, sit behind `if #available(iOS 27.0, macOS 27.0, *)` inside `#if compiler(>=6.4)` (Corrected 2026-11-07: this said three; the route policy's own construction went with `537b9bc4`, 2026-10-21). On 26 the session factory throws `LLMError.modelUnavailable` instead. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModels.swiftinterface:43-45 in the iPhoneOS SDK of Xcode 27.0 (27A266a); FoundationModelSessionFactory.swift:87-110; FoundationModelCapabilityProvider.swift:36-54]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel (introducedAt 27.0), fetched 2026-09-29]`
- **2026-11-07, LLM Constraints, when a question goes to PCC (also corrected 2026-09-29).** ~~Local-first defaults are restricted to 4,096 tokens for routing purposes. Standard queries that overflow this ceiling, or queries executed under Deep Think / Maximum, are dynamically escalated to PCC via `PrivateCloudComputeLanguageModel`.~~ Corrected 2026-09-29: the local ceiling is the SDK-reported window (first bullet), and Deep Think or Maximum alone does not escalate. With no plan and the model preference on Automatic, a Standard, Deep Think or Maximum query goes to PCC only when its on-device estimate exceeds that window and PCC is allowed and available; exact lookups never do, and an explicit PCC preference skips the size check. (Corrected 2026-11-07: from 5.7, commit `537b9bc4` on 2026-10-21, a request with no plan runs on the device whatever the preference and estimate; only the plan path reaches Private Cloud Compute.) With a plan, the automatic path escalates when the local budget does not fit, or when the evidence needs multi-document synthesis in Deep Think or Maximum, and only when the PCC budget fits and the network, consent and capability gates pass. Either way the target is `PrivateCloudComputeLanguageModel`, on iOS/macOS 27 only. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelRoutePolicy.swift:28-65; ModelExecutionPlanner.swift:78-89]`
- **2026-10-20, the header, the note of that day.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** the Context Packing table and two claim lines carry dated notes where the code no longer matches them. Nothing else in this file was re-read that day.
- **2026-10-20, Context Packing Constraints, the table and its note.** | Constraint             | Value                           | Why it matters                                | | ---------------------- | ------------------------------- | --------------------------------------------- | | Max RAG context chars  | about **5500**                  | practical ceiling for current prompt assembly | | Default packing budget | about **3200** estimated tokens | tuned for the public Apple path               | **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** this April table no longer matches the code. Standard computes its budget for each question: the window the device reports, less 120 tokens, the system prompt, the question and an output reserve of 150 to 300 tokens, times 0.88, at 1.4 characters a token, capped at **10,000** characters (2,500 for a trivial question). On the owner's iPhone 16 Pro Max that was 3,190 tokens, about 4,470 characters, on 2026-10-16. When Hybrid can reach Private Cloud Compute, the first pass is sized for 32,768 tokens at 2.5 characters a token, capped at **45,000** characters, and an answer then kept on the device is re-packed to the device's budget. The 3,200 is `ContextPackingService`'s default, which its one caller overrides, and the most evidence one Deep Think session reads. A Deep Think session's budget is the window less 700 for the reply, 400 for the prompt, 256 for safety and the carried text. `[evidence_level: code_verified, measured for the 3,190, confidence: high, evidence_source: OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryPipeline.swift:482-495 and :511-529, RAGService+QueryContext.swift:1157-1185, RAGService+QueryRetrieval.swift:158-215, RAGService+SentenceExtraction.swift:91-92, RAGService+QueryContext.swift:223-234, OpenIntelligence/Services/RAG/Retrieval/ContextPackingService.swift:60, OpenIntelligence/Services/Agentic/SessionEvidencePlan.swift:30-62]`
- **2026-10-20, Safe current claims, routing. The note of that day is the next entry.** Dynamic secure routing to Private Cloud Compute for reasoning-heavy queries — **without naming a context size**, because the 32,768 figure above is an unverified hardcoded fallback and this list previously contradicted its own table by citing it
- **2026-10-20, the note under Claim only with caveats.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** two lines in these lists need the code's terms. The routing is the app's own: `ModelExecutionPlanner` decides after retrieval, and Apple runs the model once it is chosen. Under the default Hybrid route it picks PCC only when the prompt and evidence as assembled, before anything is minimized, fit the window PCC reports and either the evidence does not fit the device's budget or a Deep Think or Maximum answer draws on more than one document, so "for reasoning-heavy queries" is looser than the rule. A new install starts on Hybrid with permission "Ask when needed", and in Deep Think and Maximum only the syntheses can be planned to PCC unless Private Cloud Compute is picked in the model picker. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/ModelExecutionPlanner.swift:24-130, OpenIntelligence/Services/Infrastructure/Configuration/SettingsStore.swift:50 and :454-461, OpenIntelligence/Services/Agentic/RAGService+Agentic.swift:214-220]`
- **2026-09-29, the header, what each check covered.** **Purpose**: Single source of truth for current technical constraints and the claim boundaries they create. **Last Verified**: LLM-constraints table and its notes partially re-verified 2026-09-29 against the 5.5 tree (HEAD `8be003a`); everything else as dated below. **What 2026-09-29 covers.** The LLM-constraints table and the implementation notes under it were re-checked against source and against Apple's documentation. Three statements no longer held: the planless routing branch reads the SDK's on-device window instead of a literal 4096 (commit `176e32c`, 2026-08-06), PCC is an iOS/macOS 27 API rather than 26, and the bundled sample documents stopped asserting a 32K PCC window (commit `cd72250`, 2026-08-05). `32768` is still a hardcoded fallback at `FoundationModelTokenBudget.swift:50`. The measured-throughput section and the claim lists were not re-checked that day. `[evidence_level: code_verified, confidence: exact_for_the_re-checked_rows, evidence_source: FoundationModelRoutePolicy.swift:71,121-132; FoundationModelTokenBudget.swift:28-40; FoundationModelSessionFactory.swift:86-110; FoundationModels.swiftinterface:43-45 in the iPhoneOS SDK of Xcode 27.0 (27A266a)]` **What 2026-08-05 covered, kept as written.** The LLM-constraints table, the routing-literal note, the measured-throughput section, and the claim lists below were re-checked against source on 2026-08-05: `onDeviceLimit = 4096` still stands at `FoundationModelRoutePolicy.swift:60` (no longer true from 2026-08-06; see above), `32768` is still a hardcoded fallback at `FoundationModelTokenBudget.swift:39`, and `AppleFMEmbeddingProvider.swift` is still a scaffold. The embedding, chunking, context-packing, and infrastructure tables still carry their April 25, 2026 verification and were **not** re-measured. Treat those four tables as the older figure until someone re-runs them. `[evidence_level: code_verified_for_the_re-checked_rows, confidence: exact_for_those_rows_stale_for_the_rest]`
- **2026-09-29, LLM Constraints, the PCC version.** app integrates directly with `PrivateCloudComputeLanguageModel`; corrected 2026-09-29 from "iOS 26+" (see the notes below) |
- **2026-09-29, LLM Constraints, the 32,768 figure.** **The 32,768 figure is not measured.** It is a hardcoded fallback, and the code comment on it explicitly directs routing callers to the live capability provider instead. Treat it as an upper-bound assumption, not a verified limit. ~~It is also asserted as fact in the app's own bundled documentation, which the engine then cites back to users.~~ Corrected 2026-09-29, two points. Apple does document the figure: its PCC article gives a 32K-token context, and the sample code in WWDC26 session 319 gives `PrivateCloudComputeLanguageModel().contextSize` as 32768; what stays unmeasured is the value the app receives, which it reads at runtime. And the bundled documentation no longer asserts it: commit `cd72250` removed the figure from the sample documents on 2026-08-05 and deleted the QA case that graded it, and `SampleDocumentManager.swift` contains no 32K, 32,768 or 32768 today. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelTokenBudget.swift:48-50; FoundationModelCapabilityProvider.swift:74; QualityAssuranceService.swift:290; git show cd72250]` `[evidence_level: grep_verified, confidence: high, evidence_source: grep of SampleDocumentManager.swift for 32K, 32,768 and 32768, 2026-09-29]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute and https://developer.apple.com/videos/play/wwdc2026/319/, both fetched 2026-09-29]`
