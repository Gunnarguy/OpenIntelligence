# Module 16. Dormant, future, superseded, and commonly misnamed mechanisms

Twenty-five concepts, plus the ones this pass added. The blueprint shelf: things in the source that are not in the machine that runs today, and old names that mislead if taught as current.

## The ladder

**Like you're five.** Some drawings in the workshop are for machines that were never built, or were taken apart. If you learn them as if they were running, you'll describe a machine that doesn't exist.

**Like an idiot.** A codebase this size has scaffolds, reserved names, removed backends and withdrawn claims. This module lists them so you never describe one of them to somebody as if it were live.

**Like less of an idiot.** Dormant means the code exists but isn't on any path a shipped build takes. Future means a reserved name. Historical means superseded or withdrawn, and misleading if taught as current. Dormant in 5.9: the Apple Foundation Models embedding provider, embedding-based chunk boundary detection, HyDE and contextual compression in every mode, planner escalation, the entity index, the Vectura store and its HNSW, the local OpenAI-compatible backend, the deterministic target, and the pause after a failed cloud request (removed for 5.9.1). The historical list includes the MiniLM embedder and the TinyBERT reranker (replaced by IBM's Granite models in 5.8), the Core AI embedder (retired in 5.8), the removed local generative backends (GGUF, MLX, bundled Core ML), the neural extractive QA span model, the 3B-versus-20B selector, the 18-of-20 zero-hallucination figure, the unmeasured speed multipliers, "zero latency," "PCC simulation," "default HNSW," and the "single 29-step pipeline" and "single recursive thought loop" shorthands.

**Average Joe.** Why keep dead code at all? Some of it is a step that was built and then switched off because it could spoil an exact lookup, like HyDE. Some is compatibility (old preference values must still resolve). Some is just not yet removed. The important skill is telling them apart, and the important habit is that a withdrawn claim is corrected in place with a dated note rather than deleted, so the record shows what was claimed and when it was withdrawn.

**Dot-connector.** Two shorthands in particular collapse real structure. "Single 29-step pipeline" hides that execution branches by file type, intent, mode, evidence, device state and route; teach a shared spine with conditional sub-pipelines. "Single recursive thought loop" hides that planning, iterative retrieval, recursive multi-session RAG, critique-and-refine and deterministic verification are five different mechanisms; teach them separately, then reconnect them in sequence, which is what modules 07, 08, 11 and 12 do.

**Expert.** Verified this pass: `FoundationModelDynamicProfileRegistry` had no active call sites until `f26dc5b` (2026-09-11) made it opt-in, off by default; `SemanticChunker`'s embedding-based boundary method returns no boundaries because the chunker is never handed an `EmbeddingService`; `AppleFMEmbeddingProvider` declares 1,024 dimensions and is a placeholder; `Docs/SHIPPED_CAPABILITIES.json` recorded PCC as absent from shipped builds until 2026-09-10 and has recorded it as shipping since 5.2 (build 451); HyDE and contextual compression are called only from Standard's pipeline behind flags that are false for Standard; planner escalation requires a model other than Apple's; nothing fills `EntityIndexService`; `VecturaVectorDatabase` sits behind `#if canImport(VecturaKit)`; `LocalOpenAIServerLLMService` sits behind `#if false`; nothing calls `verifyAnswerGrounding` or `agenticStepCooldownMs` (nor, in 5.9, `suppressPCC` and `checkRetrievalConfidence`, both removed for 5.9.1); nothing reads the optimizer's `maxAgenticSteps` or `maxQueryTimeoutSeconds`; and Maximum's re-retrieval inside its own loop can't happen, because "converged" stops the loop first. Historical items are recorded in `CHANGELOG.md`, `RELEASE_NOTES.md`, `HOW_IT_WORKS.md` and `PROGRESSION.md` with dated withdrawals. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+AgenticQuery.swift:365-369, RAGService+QueryPreparation.swift:787-792, RAGService+Agentic.swift:163-164, ModelConfigurationSheet.swift:35, 85, 176-177; f26dc5b and 0da8528 are in v5.3.0 and v5.4.0; corrected 2026-09-29 from "has no active call sites"]` `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute (status shipping, flipped 2026-09-10 at build 451); ci_scripts/ci_post_xcodebuild.sh:93, 107-118; FoundationModelSessionFactory.swift:87-88; FoundationModelCapabilityProvider.swift:36-81; corrected 2026-09-29 from "records PCC as absent from shipped builds" and, in the rung above, "compiled out of shipped builds"]`

**Expert's expert.** Additions to the historical list from the trace: the `.cpuAndGPU` Maximum profile that excluded the Neural Engine (fixed 2026-08-26); the `NSImage.lockFocus` macOS render path that produced 4× oversize images (replaced by a bitmap context); the 0.98 Maximum verification bar (now 0.80); the 0.55 `tauNormal` (now 0.40); the transcript-carrying reasoning chain that overflowed at 4,521 tokens (replaced by the FactBank); the reorder stride of half the chunks-per-session (now equal); the hardcoded 0.70 audit similarity. And a correction to the bank itself: "fixed 384-dimensional architecture" is listed as a historical oversimplification, which is right, but in practice every library is 384 unless the bundled model couldn't load and the 512-number fallback built it, so say "384 by default, resolved per library." Two more names for the misnamed list. "The deterministic target skips the model": no plan picks that target. "The app has no model that judges an answer": since 5.8 the on-device model is asked whether an answer answers the question, beside the nine gates, which use none for that.

## Every concept

### 18-of-20 zero-hallucination result (Historical, documented)
- **Idiot:** a score that got thrown out.
- **Dot-connector:** the run was invalidly fast; generation likely never executed as assumed.
- **Expert:** withdrawn in `HOW_IT_WORKS.md` and `PROGRESSION.md`; never cite.

### 32K PCC window (Conditional, verified; the word bank lists it as historical)
- **Idiot:** a bigger desk, and it's real.
- **Dot-connector:** the word bank was written when Apple's documented session limit was 4,096 for the cloud too. The app now sizes Private Cloud Compute at 32,768 tokens.
- **Expert:** `FoundationModelTokenBudget.swift:55`; the route planner also reads the window the cloud reports.

### 3B versus 20B selector (Historical, verified) and AFM 3 Core Advanced label (Support, verified; the word bank lists it as historical)
- **Idiot:** a menu that pretended to pick a model size.
- **Dot-connector:** the system picks the model and the app can't; aliases resolve to on-device. The label came back in 5.8 as the name the system reports, AFM 3 Core or AFM 3 Core Advanced, for display only.
- **Expert:** `FoundationModelRoutePolicy`; `LLMModelType`; changelog.

### Approximate confidence probability (Historical, documented)
- **Idiot:** the 80% isn't an 80% chance.
- **Dot-connector:** a policy-calibrated trust signal, never validated against outcomes.
- **Expert:** `ConfidenceCalibrationService`; `EVALS.md`.

### Automatic online self-training (Historical, verified) and AutoTuneService (Historical, removed in 5.7: nothing referenced it)
- **Idiot:** the app does not learn from your documents by retraining.
- **Dot-connector:** the embedding and reranker models are never trained on user content. AutoTuneService would have adjusted thresholds from evaluation data, and nothing called it.
- **Expert:** `EmbeddingService` never fine-tunes.

### Bundled Core ML generative backend (Historical, verified), Local GGUF backend (Historical, verified), Local MLX generative backend (Historical, verified)
- **Idiot:** three writers that were fired.
- **Dot-connector:** the app consolidated on Apple's system model plus deterministic analysis; multiple runtimes fragmented routing.
- **Expert:** absent from `RAGService` model resolution.

### Default HNSW architecture (Historical, verified)
- **Idiot:** the app does not use the shortcut index.
- **Dot-connector:** every library uses the exact scan over the mapped file. HNSW belongs to the Vectura path, which never compiles.
- **Expert:** `VectorStoreRouter`.

### Dynamic Foundation Model profiles (Conditional, verified; Dormant until 2026-09-11)
- **Idiot:** a registry nobody called until 2026-09-11; now a switch that is off unless you turn it on.
- **Dot-connector:** anticipated a more observable model-tier API that never came.
- **Expert:** `FoundationModelDynamicProfileRegistry.swift`; opt-in since `f26dc5b`, off by default: "Adapt to the question" in Model Parameters sets temperature and length from the answer intent, temperature only in Deep Think and Maximum.

### Embedding-based chunk boundary detection (Dormant, verified)
- **Idiot:** a cleverer cutter that's switched off.
- **Dot-connector:** would split where adjacent sentence embeddings diverge; the chunker is never given an embedding service, so it returns no boundaries.
- **Expert:** method in `SemanticChunker`; `embeddingService` never assigned.

### Fixed 384-dimensional architecture (Historical, documented)
- **Idiot:** "always 384" is an oversimplification.
- **Dot-connector:** 384 by default (IBM's Granite embedder since 5.8), 512 for the fallback provider, 1,024 declared by the dormant scaffold; resolved per library via the fingerprint.
- **Expert:** `EmbeddingProvider`, `EmbeddingFingerprint`.

### Late chunking (Historical, documented)
- **Idiot:** a research trick the app doesn't do.
- **Dot-connector:** embedding a long document jointly and pooling per span; not what `SemanticChunker` does.
- **Expert:** discussed in `EMBEDDING_AND_INGESTION_UPGRADE_2026-08.md`.

### Live Neural Engine utilization (Future, verified absent)
- **Idiot:** a gauge that can't exist yet.
- **Dot-connector:** no public API; the HUD pulse is synthetic.
- **Expert:** `HardwareTelemetryState`, `DeviceCapabilityService`.

### Model judges (Conditional since 5.8; the word bank lists them as historical)
- **Idiot:** the same on-device model is asked one more question about its own answer: does this answer what was asked?
- **Dot-connector:** the nine gates check whether the answer is in the sources and use no such model. This check looks at something else, whether the answer is an answer, and it can lower the label and make Standard write the answer again once.
- **Expert:** `AnswerResponsivenessJudge`, full, partial or none. No model grades whether an answer is true.

### Neural extractive QA model (Historical, removed in 5.7)
- **Idiot:** the reader that stayed on the shelf until it was thrown out.
- **Dot-connector:** a protocol and a placeholder that returned nothing. `SpecificationExtractor` copies exact values out instead.
- **Expert:** it was in `ExtractiveQAService`.

### PCC simulation (Historical, documented) and Production PCC (Conditional, verified; Dormant until 5.2)
- **Idiot:** older phones don't pretend to use the cloud, and shipped builds have had the real cloud route since 5.2, for iOS and macOS 27; before 2026-09-10 they didn't.
- **Dot-connector:** no simulation stage exists; the real route compiles under Swift 6.4 and iOS 27, shipped binaries were built without it until 5.2 (build 451, 2026-09-10), and the release guard now fails a 5.2-or-later build that lacks it.
- **Expert:** `SHIPPED_CAPABILITIES.json`; `FoundationModelCapabilityProvider`'s `pccAvailable`; iOS 26 users always get on-device. `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute; ci_scripts/ci_post_xcodebuild.sh:93, 107-118; FoundationModelCapabilityProvider.swift:36-81; corrected 2026-09-29 from Dormant, "shipped builds don't have the cloud" and "shipped binaries were built without it"]`

### RAPTOR L2/L3 hierarchy (Future, verified)
- **Idiot:** two summary levels that are only names.
- **Dot-connector:** section- and corpus-level summaries above the per-document L1; reserved in the enum.
- **Expert:** `ChunkAbstractionLevel`.

### Single 29-step pipeline (Historical, documented) and Single recursive thought loop (Historical, documented)
- **Idiot:** two old shorthands that flatten the real shape.
- **Dot-connector:** execution branches by type, intent, mode, evidence, device and route; the "loop" is five mechanisms.
- **Expert:** `HOW_IT_WORKS.md`, `RETRIEVAL_PIPELINE.md`; modules 07, 08, 11, 12 here.

### Unmeasured speed multipliers (Historical, documented) and Zero latency (Historical, documented)
- **Idiot:** "1,000× faster" and "instant" were removed.
- **Dot-connector:** mechanisms are real; the factors were never benchmarked; device measurements show nonzero time to first token.
- **Expert:** withdrawn in `CHANGELOG.md` and `RELEASE_NOTES.md`; describe mechanisms or cite the ledger.

### Added later: SpeechAnalyzer transcription branch (Core since 5.7)
- **Idiot:** the newer speech reader. It didn't compile until 5.7, and now it goes first.
- **Dot-connector:** Apple's `SpeechAnalyzer` writes out a recording, and `SFSpeechRecognizer` is the fallback.
- **Expert:** `SpeechAnalyzerService.swift`, called at `DocumentProcessor+MediaAndOffice.swift:31`.

### Added 2026-12-24: MiniLM embedder, TinyBERT reranker and Core AI embedder (Historical, replaced or retired in 5.8)
- **Idiot:** the old map-maker, the old careful reader, and a second way of running the map-maker.
- **Dot-connector:** IBM's Granite embedder and reranker took the first two places. Both old models were trained on MS MARCO, whose terms allow non-commercial research only. The Core AI version of the embedder went with them, so Core ML runs the embedder on every platform.
- **Expert:** `CoreMLSentenceEmbeddingProvider.swift`, `RAGEngine.swift:44-50`; a library that asks for the Core AI provider gets Core ML and is rebuilt (`EmbeddingService.swift:150-160`).

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, third rung.** **Like less of an idiot.** Dormant means the code exists but isn't on any shipping path. Future means a reserved name. Historical means superseded or withdrawn, and misleading if taught as current. The dormant list as verified this week: the Apple Foundation Models embedding provider, the neural extractive QA span model, the dynamic Foundation Model profile registry (until 2026-09-11, when it became opt-in), embedding-based chunk boundary detection, production Private Cloud Compute (compiled out of shipped builds until 5.2 shipped it on 2026-09-10; Conditional since then, on iOS and macOS 27), and one the word bank missed: the `SpeechAnalyzer` transcription branch. The historical list includes the removed local generative backends (GGUF, MLX, bundled Core ML), the 3B-versus-20B selector, the 32K cloud window, the 18-of-20 zero-hallucination figure, the unmeasured speed multipliers, "zero latency," "model judges," "PCC simulation," "default HNSW," and the "single 29-step pipeline" and "single recursive thought loop" shorthands.
- **2026-12-24, the ladder, Average Joe.** Some of it is a real future (the QA span model has a protocol waiting for a trained model). Some is compatibility **Corrected 2026-12-24:** the QA span model was removed in 5.7.
- **2026-12-24, the ladder, Expert, the span model.** `ExtractiveQAService`'s span model returns nil (the file was removed in 5.7 on 2026-10-20: nothing referenced it);
- **2026-12-24, the ladder, Expert, SpeechAnalyzer.** `SpeechAnalyzerService` is guarded by `canImport(SpeechAnalyzer)`, a module that does not exist, and calls an API shape the SDK does not declare; **Corrected 2026-12-24:** it compiles and runs first since 5.7 (`SpeechAnalyzerService.swift`, `DocumentProcessor+MediaAndOffice.swift:31`).
- **2026-12-24, the ladder, Expert, the list.** ; `AutoTuneService` operates outside the live answer path and does not train models (removed in 5.7 on 2026-10-20: nothing referenced it).
- **2026-12-24, the ladder, Expert's expert.** so say "384 by default, resolved per library."
- **2026-12-24, the ladder, Expert's expert, 384.** every shipping library is 384 unless someone chose an NL provider
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** one item leaves the dormant list and several join it. The `SpeechAnalyzer` branch is dormant through 5.6 only. From 5.7 `SpeechAnalyzerService` compiles and runs first, transcribing with `SpeechAnalyzer` and `SpeechTranscriber` and falling back to `SFSpeechRecognizer`. Add to the dormant list, each in the source and on no path: multi-chain reasoning (`executeMultiChainReasoning` and its cluster chains, no caller; removed 2026-11-06, see below), `executeHonestSynthesis` (no caller), Maximum's re-retrieval inside its own loop (it needs a saturation streak of 3, which first exists at the start of session 6, where "converged" already stops the loop), HyDE in all three user-selectable modes, contextual compression in all three, planner escalation while Apple's model writes the answers, the `ChainLink`, `ReasonedInsight` and `ReasonedSynthesis` hand-off types (removed 2026-11-06, see below), the entity index (nothing fills it), `VecturaVectorDatabase` (VecturaKit is not a dependency, so it never compiles), the per-mode MMR λ in `RAGQualityMode.mmrLambda` (no reader), `verifyAnswerGrounding` (no caller), the local OpenAI-compatible backend (`#if false`), the agentic step cooldown (`agenticStepCooldownMs`, no caller), Gate A's margin check (`checkRetrievalConfidence`, no caller), and `AdaptivePipelineOptimizer`'s `maxAgenticSteps` and `maxQueryTimeoutSeconds` (no reader). The optimizer's `stepCooldownMs` stays: Standard waits it before generating. Add to the misnamed list: "the deterministic target skips the model". No plan is deterministic today, because no code asks for exact extraction, and one would run on the same branch as an on-device one. The answers with no model call are Deep Think and Maximum's precision shortcut and Standard's reliability fallback, an extracted value or excerpts alone. `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md`, section 19, cites the file and line for each. **Removed 2026-11-06:** the owner approved deleting code with no caller. `executeMultiChainReasoning` and its cluster chains (with `MultiChainConfig`, `MultiChainResult`, `DocumentCluster` and `DocumentSemanticProfile`) and the `ChainLink`, `ReasonedInsight` and `ReasonedSynthesis` types (with the other unused guided-generation schemas in `RAGStructuredResponse.swift`) are gone, so they leave the dormant list; Maximum runs `executeTrueUnlimitedReasoning` (`AgenticOrchestrator+Maximum.swift`). Citations to them above are pinned to `b914298b`, the last commit that had them. `RAGAnswer`, `RAGAnswerClaim` and `DirectRAGAnswer` stay and are live. `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rwE 'executeMultiChainReasoning|MultiChainConfig|ChainLink|ReasonedInsight|ReasonedSynthesis' OpenIntelligence: no hits after removal]` `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/Document/Analysis/SpeechAnalyzerService.swift:1-15, OpenIntelligence/Services/Agentic/AgenticOrchestrator+MultiChain.swift@b914298b:24, AgenticOrchestrator+MultiChain.swift@b914298b:382, AgenticOrchestrator+Retrieval.swift:527, AgenticOrchestrator+Maximum.swift:724-825, :1042 and :1066, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryPreparation.swift:609-656, RAGService+ToolHandler.swift:207-210, RAGService+QueryContext.swift:1080-1086, :80, RAGService+QueryRetrieval.swift:206, RAGService+Generation.swift:1185-1186, RAGService+AgenticQuery.swift:124-300, RAGService+Generation.swift:86-387, RAGService+QueryAnswer.swift:44, OpenIntelligence/Services/RAG/Orchestration/QueryRuntimeCoordinator.swift:211, OpenIntelligence/Core/Models/RAGStructuredResponse.swift@b914298b:238-278, OpenIntelligence/Services/Document/Analysis/EntityIndexService.swift:31 and :137, OpenIntelligence/Services/VectorStore/VectorStoreRouter.swift:167-172, OpenIntelligence/Core/Models/RAGQualityMode.swift:210-217, OpenIntelligence/Services/Query/Enhancement/ContextualCompressionService.swift:452, OpenIntelligence/Services/LLM/LocalOpenAIServerLLMService.swift:14, OpenIntelligence/Services/Infrastructure/Monitoring/DeviceCapabilityService.swift:650-657, OpenIntelligence/Services/RAG/Safety/VerificationGateService.swift:279-288, OpenIntelligence/Services/Infrastructure/Optimization/AdaptivePipelineOptimizer.swift:104-108 and :408-413]` **Corrected 2026-12-24:** the per-mode MMR λ it lists was deleted in 5.9. The rest is now in the text above.
- **2026-12-24, 32K PCC window.** ### 32K PCC window (Historical, documented) - **Idiot:** a bigger desk that isn't real. - **Dot-connector:** a compatibility fallback value; Apple's per-session limit is 4,096 on PCC too. - **Expert:** `HARD_LIMITS.md`; `LLMModel.contextLength` returns 4,096 for every route.
- **2026-12-24, the model selector, heading.** ### 3B versus 20B selector (Historical, verified) and AFM 3 Core Advanced label (Historical, verified)
- **2026-12-24, the model selector, Dot-connector.** - **Dot-connector:** the framework exposes availability and execution, not parameter tiers; aliases resolve to on-device. **Corrected 2026-12-24:** (`FoundationModelTokenBudget.swift:82-96`, `SettingsView+List.swift:528-535`)
- **2026-12-24, AutoTuneService, heading.** and AutoTuneService (Support, verified; removed in 5.7 on 2026-10-20: nothing referenced it)
- **2026-12-24, AutoTuneService, two rungs.** - **Dot-connector:** it adjusts policy and thresholds from evaluation data under constraints; the embedding and reranker models are never trained on user content. - **Expert:** `AutoTuneService` outside the live path (removed in 5.7 on 2026-10-20); `EmbeddingService` never fine-tunes.
- **2026-12-24, Default HNSW architecture, Dot-connector.** - **Dot-connector:** exact scan over mmap is the default; HNSW belongs to the optional Vectura path. **Corrected 2026-10-20:** and the Vectura path never compiles, because VecturaKit is not a dependency, so every library uses the exact scan (`VectorStoreRouter.swift:167-172`).
- **2026-12-24, Fixed 384-dimensional architecture, Dot-connector.** 384 by default (MiniLM), 512 for NL providers,
- **2026-12-24, Model judges.** ### Model judges (Historical, verified absent) - **Idiot:** no second AI grades the first one. - **Dot-connector:** deterministic gates and benchmark ground truth do different jobs; no model-as-judge service exists. - **Expert:** `VerificationGateService`; changelog.
- **2026-12-24, Neural extractive QA model.** ### Neural extractive QA model (Dormant, verified) - **Idiot:** the reader on the shelf. - **Dot-connector:** protocol and stub exist; heuristic extraction runs instead. - **Expert:** `ExtractiveQAService` returns nil. `ExtractiveQAService` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, PCC simulation, Expert.** `isPCCAvailable` guards (removed in 5.7, commit 537b9bc4; now `FoundationModelCapabilityProvider`'s `pccAvailable`);
- **2026-12-24, SpeechAnalyzer transcription branch.** ### Added by this pass: SpeechAnalyzer transcription branch (Dormant, verified) - **Idiot:** the newer speech reader that never compiles. - **Dot-connector:** guarded by a module that does not exist; calls an API shape the SDK doesn't declare; `SFSpeechRecognizer` runs instead; nothing is broken for the user. - **Expert:** `SpeechAnalyzerService.swift:17, 94, 141, 160`; Future Backlog row filed 2026-09-02. **Corrected 2026-10-20:** dormant through 5.6 only. From 5.7 the guard is gone and this path runs first, with `SFSpeechRecognizer` as the fallback (`SpeechAnalyzerService.swift:1-15`, `DocumentProcessor+MediaAndOffice.swift:31`).
