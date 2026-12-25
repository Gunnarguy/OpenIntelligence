# RAG Technical Specifications

This page holds the types, parameters and algorithms behind the app's question pipeline, as of 5.9 (on iPhone and iPad since 2026-12-16, on the Mac since 2026-12-17). It was first written for 4.4 on June 30, 2026, and checked against 5.9's source on 2026-12-24. Released versions are in `Docs/SHIPPED_VERSION.json`, and `## Corrections` at the end links to what this page used to say.

- **The whole path in plain words**: [HOW_IT_WORKS.md](../HOW_IT_WORKS.md)
- **Retrieval, rule by rule**: [RETRIEVAL_PIPELINE.md](../RETRIEVAL_PIPELINE.md)
- **The component map**: [ARCHITECTURE.md](../ai/ARCHITECTURE.md). `OpenIntelligence/Services` holds 279 Swift files at 5.9.
- **Research notes**: [RAG_AND_RETRIEVAL_2024_2026.md](../Research/RAG_AND_RETRIEVAL_2024_2026.md) and [CAG_AND_CONTEXT_ENGINEERING_2024_2026.md](../Research/CAG_AND_CONTEXT_ENGINEERING_2024_2026.md)

The app needs iOS 26 or macOS 26 and a device with Apple Intelligence.

---

## Pipeline Overview (31 Steps)

The 31 steps are a way to read the code. The app doesn't run every step for every question.

**How the 31 is counted.** Import has 6 steps. The question has 25, which are Steps 1 through 9 in the list below. Step 0 and Step 10 are listed but not counted, because Step 0 loads a library's vocabulary before there is a question and Step 10 draws an answer that is already final. The three steps with a letter (1.5b, 1.5c and 4.6b) are listed under the step they belong to and aren't counted either. So the block lists 30 steps for a question and 25 of them count. This counts them:

```bash
START=$(grep -n '^QUERY → RESPONSE' Docs/Engineering/RAG_TECHNICAL.md | cut -d: -f1)
END=$(awk -v s="$START" 'NR>s && /^```/{print NR; exit}' Docs/Engineering/RAG_TECHNICAL.md)
sed -n "${START},${END}p" Docs/Engineering/RAG_TECHNICAL.md \
  | grep -cE '^  Step [0-9]'                                         # -> 30 enumerated
sed -n "${START},${END}p" Docs/Engineering/RAG_TECHNICAL.md \
  | grep -oE '^  Step ([0-9.]+):' | grep -vE 'Step (0|10):' | wc -l  # -> 25 counted
```

```
INGESTION (6 steps):
  1. Parse (PDFKit/Vision OCR, adaptive 5x-6x render scale/Office ZIP)
  2. SemanticChunker (≤310w, section detection)
  3. Entity Extraction (NLTagger NER + PascalCase)
  4. Token Validation (a passage over 430 tokens is split; the model reads 510; Granite's byte-level BPE since 5.8)
  5. Embedding (384-dim; Granite since 5.8, MiniLM through 5.7)
  6. Store (per-library vector store + SQLite FTS5 + metadata)

QUERY → RESPONSE (25 counted; 28 with the lettered steps; 22 can run in Standard in 5.9):
  Step 0:   Corpus Analysis (vocabulary cache)
  Step 1:   Query Understanding (a follow-up is rewritten with the conversation)
  Step 1.5: Query Expansion (corpus + container vocab)            [NOT IN STANDARD]
  Step 1.5b:Per-Container Vocabulary Expansion                    [UNSPECIFIED, NOT IN STANDARD]
  Step 1.5c:Gazetteer Domain Vocabulary Enrichment                [UNSPECIFIED, NOT IN STANDARD]
  Step 1.6: Intent Classification (lookup/procedure/compare/summarize)
  Step 2:   Query Embedding (384-dim)
  Step 2.5: RAPTOR-lite Routing (overview → L1 summaries)
  Step 3:   Hybrid Search (Vector + BM25 + RRF) or Iterative Retrieval
  Step 3.5: Section Metadata Boost                                [UNSPECIFIED]
  Step 4:   Cross-Encoder Rerank (Granite since 5.8; TinyBERT through 5.7)
  Step 4.3: Low-Confidence Filtering
  Step 4.4: Multi-Document Representation (source diversity)
  Step 4.5: MMR Diversification (the library's λ, 0.6 by default)
  Step 4.6: Parent Document Retrieval (siblings, section 2)
  Step 4.6b:Cross-Reference Resolution                            [UNSPECIFIED]
  Step 4.8: Targeted Spec Retrieval ("Spec Table Sniper")         [UNSPECIFIED]
  Step 4.7: Contextual Compression (LLM filters)                  [NEVER RUNS]
  Step 4.9: Graph Context Packing (token budget)
  Step 5:   Context Assembly (Lost-in-Middle reorder)
  Step 5.9: Extractive Summarization (for summarize intent)       [NEVER RUNS]
  Step 5.10: Extractive QA (for lookup intent)                    [DISABLED]
  Step 6:   LLM Generation (Apple's on-device model or Private Cloud Compute)
  Step 6.5: Response Formatting (markdown preservation pipeline)
  Step 7:   Quality Assessment (confidence scoring)
  Step 7.5: Verification Gates A-I (anti-hallucination + completeness/domain isolation)
  Step 8:   Package Results
  Step 8.1: Calibrated Confidence (Platt scaling)
  Step 9:   Response Metadata (timing, sources, metrics)
  Step 10:  Markdown Rendering (block-level parser + inline normalization)
```

This is Standard's path. Deep Think and Maximum leave it after the question is classified and run their own searches and sessions (section 5).

### The marked steps

`[UNSPECIFIED]` means the step was in the code and in no document until 2026-08-10, when I listed the pipeline from the `// Step` markers in the source.

| Step | In 5.9 | Detail |
|---|---|---|
| `1.5` Query Expansion | not in Standard | Standard keeps the question's own words. Deep Think and Maximum add synonyms in their own search. |
| `1.5b` Per-Container Vocabulary Expansion | not in Standard | Adds terms learned from this library during import. Deep Think's and Maximum's own search doesn't call it. |
| `1.5c` Gazetteer Domain Vocabulary Enrichment | not in Standard | Adds names and terms collected from the documents at import. Deep Think's and Maximum's own search adds up to 5 of them. |
| `3.5` Section Metadata Boost | runs | Raises passages whose section metadata matches the question, on the fused list and before reranking. The benchmark's `boosted` stage is recorded earlier, inside `HybridSearchService`, so it doesn't include this step. |
| `4.6b` Cross-Reference Resolution | runs | Follows a reference inside the document, so a passage that points to another section brings that section in. The source also labels it 4.6. |
| `4.7` Contextual Compression | never runs | Section 3 says why. |
| `4.8` Targeted Spec Retrieval ("Spec Table Sniper") | runs | Looks through the passages for the question's keywords beside numbers or structured data, without the vector or reranker score. It was written because the reranker scored prose above tables, about 0.78 against 0.30. Those two figures come from TinyBERT, which 5.8 replaced, and I haven't measured them for Granite. |
| `5.9` Extractive Summarization | never runs | It asks for a summarize question that is answered by extraction first, and `AnswerIntent.isExtractiveFirst` is false for a summarize question. |
| `5.10` Extractive QA | disabled | The code is commented out, so this step never skips the model. The reason in the source is a false positive: it answered "three-quarters" to a question about a fuel tank's capacity. The same extractor still answers through `RAGService.highPrecisionLookupOverride`: before a Deep Think or Maximum run, at the end of one, after generation in Standard, and in the reliability fallback. Since 5.8 a judge reads the value first, and it's set aside when the judge says it doesn't answer the question. |

**Four totals.** Each one counts something different:

| Figure | Total | What it counts |
| :--- | ---: | :--- |
| `29` | 6 + 23 | this list as it stood before 2026-08-12. Out of date. |
| **`31`** | 6 + 25 | this list today, by the rule above |
| `28` | 6 + 22 | the steps that can run for a Standard question in 5.9, lettered steps included |
| `33` | 6 + 27 | every step with live code. This page said until 2026-12-24 that all of them run. |
| `34` | 6 + 28 | every step in the list, lettered steps and the disabled one included |

`[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: RAGService+QueryPreparation.swift expandQueryForRetrieval and rewriteQueryWithModel; RAGService+ToolHandler.swift performFullRetrievalPipeline; RAGService+QueryPipeline.swift queryInternal; QueryEnhancementService.swift isExtractiveFirst; RAGService+StandardRetrieval.swift specTableSniper; RAGQualityMode.swift]`

---

## Quick Reference Table

| Technique | File | Setting | Default | In 5.9 |
| --- | --- | --- | --- | --- |
| HyDE | `HyDEService.swift` | `enableHyDE` | ON | runs in no mode (section 1) |
| Parent Document Retrieval | `ParentDocumentService.swift` | `enableParentDocumentRetrieval` | ON | every mode |
| Contextual Compression | `ContextualCompressionService.swift` | `enableContextualCompression` | ON | runs in no mode (section 3) |
| Agentic Orchestration | `AgenticOrchestrator.swift` | `.deepThink` or `.maximum` mode | chosen by the person | several model sessions, not one larger context |
| Lost-in-Middle | `RAGEngine.swift` | none | always on | passages packed whole, four or more |
| Cross-Encoder Rerank | `RAGEngine.swift` | none | always on | every mode |
| Query Rewriting | `QueryRewriterService.swift` | `enableQueryRewriting` | ON | Standard, for a follow-up that needs the conversation |
| Iterative Retrieval | `IterativeRetrievalService.swift` | `enableIterativeRetrieval` | OFF | Standard, only with the setting on |
| Adaptive Pipeline | `AdaptivePipelineOptimizer.swift` | none | automatic | reacts to critical heat and critical memory pressure (section 10) |

## Current Implementation Notes

- **The window.** The app reads the model's context window from `SystemLanguageModel.default.contextSize` and uses 4,096 tokens when the device reports none. My Mac reads 8,192. My iPhone 16 Pro Max read 4,096 on 2026-10-20 and has read 8,192 since iOS 27.2.1. The question, the passages, the instructions and the answer all have to fit in it. When Hybrid can reach Private Cloud Compute, Standard sizes its first pass for 32,768 tokens.
- **Tools.** `RAGService` turns the model's tools off once the context is packed, because their descriptions take about 1,000 tokens.
- **Exact values.** An extracted value can stand as the answer without the model's text (`highPrecisionLookupOverride`). `Docs/RETRIEVAL_PIPELINE.md`, item 22, says where and with which checks. `ModelExecutionPlanner` also has a `.deterministic` target for a question that needs an exact extraction. Every caller treats it as `.onDevice`, so it chooses the device and doesn't skip the model.
- **Gates.** `VerificationGateService.swift` defines nine, A to I.
- **The vector store** is one flat file of Float32 vectors per library, read through a memory map. A search compares the question with every vector, on the GPU from 1,000 vectors when the device policy allows it. An HNSW store (`VecturaVectorDatabase`) is in the source behind `#if canImport(VecturaKit)`. That package isn't a dependency, so no build has it, and a library set to it uses the flat file.
- **GraphRAG isn't in the app.** It has graph-style context packing, entities found by rules, and RAPTOR-lite summaries. The entities are stored on the passages, but the entity index (`EntityIndexService`) is never filled, so nothing expands through it.

`[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: FoundationModelTokenBudget.swift, FoundationModelRoutePolicy.swift, BNNSVectorDatabase.swift, VectorStoreRouter.swift, EntityIndexService.swift and its callers; the two window sizes read 2026-10-20]`

---

## 1. HyDE (Hypothetical Document Embeddings)

HyDE writes a made-up answer to the question, embeds that text and searches with it. A question and its answer often share few words ("What oil does my car take?" against "SAE 0W-20 synthetic oil, 5.3 quarts capacity"), and the made-up answer is meant to close that gap.

**It runs in no mode in 5.9.** `HyDEService` is made in one place, Standard's pipeline, behind a mode flag that is off for Standard. Deep Think and Maximum have the flag on, but they leave Standard's path before that step, and their own search embeds the question as it is. The comment there gives the reason: without the document to go by, the model makes things up and the search goes after them.

```swift
// OpenIntelligence/Services/Query/Rewriting/HyDEService.swift

let hydeService = HyDEService()
let result = try await hydeService.generateHyDEQuery(for: "What oil does my car take?")
// result.hypotheticalDocument, result.combinedForEmbedding

static func shouldUseHyDE(for query: String) -> Bool
// true for questions that hold "what ", "which ", "how much" and similar, or a word such as "capacity" or "spec"
```

I have no benchmark of this app behind a recall or latency figure for it. `[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: RAGService+QueryPreparation.swift gateAndGenerateHyDE, RAGService+ToolHandler.swift performFullRetrievalPipeline, RAGQualityMode.swift usesHyDE, HyDEService.swift]`

---

## 2. Parent Document Retrieval

When a passage is found, the app also adds its siblings, the passages around it from the same section or page. An answer often runs over more than one passage, and a found passage can begin in the middle of an explanation.

```
Retrieved passages → find siblings → add them while they fit
```

```swift
// OpenIntelligence/Services/RAG/Retrieval/ParentDocumentService.swift

let service = ParentDocumentService(config: .default)
let result = await service.expandWithSiblings(
    retrievedChunks: rerankedChunks,
    allChunks: allChunks,
    query: "What are the maintenance requirements?"
)
// result.expandedChunks includes siblings
// result.addedSiblings = count of new chunks added
```

### Configuration

Standard asks `RetrievalPolicyService.parentDocumentConfig` for its settings:

| Question | Siblings per side | Token limit | Across pages | Lowest score that expands |
| :--- | :---: | :---: | :---: | :---: |
| a lookup | 2 | 1,600 | no | 0.12 |
| step by step (`.procedural`) | 8 | 6,000 | yes | 0.10 |
| across topics (`.thorough`) | 5 | 4,000 | yes | 0.15 |
| any other | 2 | 2,000 | no | 0.15 |

`Config.default` is 3 siblings and 2,500 tokens. Deep Think asks for 3 siblings a side and Maximum for 5, in their own search, and a sibling is added there only while it fits the budget.

### Sibling Grouping

In Standard, two passages of one document are siblings by the first of these that applies. Deep Think and Maximum take the passages up to 3 or 5 places either side in the same document:

1. **`siblingGroupId`**, set at import: the ids have to match.
2. **Section title**: when either passage has one, the titles have to match, even on the same page.
3. **Page number**: the same page, and no more than 2 passages apart.
4. **Neither**: next to each other in the document.

`[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: ParentDocumentService.swift Config and isSibling, RetrievalPolicyService.swift parentDocumentConfig, RAGQualityMode.swift maxSiblingChunks]`

---

## 3. Contextual Compression

Compression asks the model to keep only the sentences of a passage that bear on the question, so that more passages fit the window.

**It runs in no mode in 5.9.** Its one call is in Standard's pipeline, behind a mode flag that is on only for Deep Think, and Deep Think leaves Standard's path before that step. What the app does instead for a lookup is choose sentences by rules, without a model call (`RAGService.extractRelevantSentences`, `Docs/RETRIEVAL_PIPELINE.md`, item 13).

```swift
// OpenIntelligence/Services/Query/Enhancement/ContextualCompressionService.swift

let service = ContextualCompressionService()
let results = try await service.compressChunks(chunks, forQuery: query)
// Each result has originalTokens, compressedTokens and compressionRatio

Config.default      // keeps about 60%
Config.conservative // keeps about 70%
```

`[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: RAGService+QueryContext.swift compressContextCandidates, RAGQualityMode.swift usesContextualCompression, ContextualCompressionService.swift Config]`

---

## 4. Answer Grounding Verification

After an answer is written, the nine gates of `VerificationGateService` check it once:

| Gate | Checks |
| :--- | :--- |
| A | Retrieval Confidence |
| B | Evidence Coverage |
| C | Numeric Sanity |
| D | Contradiction Sweep |
| E | Semantic Grounding |
| F | Quote Faithfulness |
| G | Generation Quality |
| H | Answer Completeness |
| I | Domain Isolation |

The gates label the answer. Standard declines to answer after a failed gate only when reliability mode is off or the gates' average confidence is under the mode's bar. In Deep Think and Maximum a failed gate only labels. No gate starts another search. `Docs/RETRIEVAL_PIPELINE.md`, section 2, has what each case shows.

`ContextualCompressionService.verifyAnswerGrounding` and its `GroundingStatus` levels are older, and nothing calls them. `[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: VerificationGateService.swift, RAGService+QueryExits.swift, ContextualCompressionService.swift]`

---

## 5. Multi-Session Agentic Orchestration

Deep Think and Maximum answer a question over several short model sessions. Each session reads the next window of the passages found, and its notes go to the sessions after it. The window never gets larger. What grows is the number of passages read.

```
1. SEARCH     → up to 5 phrasings of the question, each through the full search, fused into 20 passages
2. GRADE      → excellent, good, moderate or low
3. SESSIONS   → each reads the next window cut from those passages and writes notes
4. ANSWER     → written from the notes, normally beside the passages they came from
5. CHECK      → source-only check, gates, the judge, Fact Check
```

- **No tools.** Every session and every final step passes `disableTools: true`. The search runs before the sessions, and again only in the research rounds after Deep Think's chain.
- **Session length.** Deep Think's chain runs up to 8 sessions on every device and stops earlier when no new window is left, its findings stop changing, or the model says the answer is complete or isn't in the documents. Maximum's settings allow 50, and its own loop first searches again for up to 50 more passages.
- **What a session reads.** Deep Think's chain sizes its windows from the window the device reports, up to 3,200 tokens and 7 passages on a window of 8,000 tokens or more, and 4 passages under that. When the tokens can't be counted, it reads sentences up to 3,500 characters, or 3,000 when Maximum runs the chain. Maximum's own loop reads 2,500 characters a session.
- **Notes alone.** When Maximum's first search is graded good, its answer is written from the sessions' notes alone, and the passages aren't read again at that step. This is a known fault in 5.9. `Docs/RETRIEVAL_PIPELINE.md`, item 18, has a table of which step writes each answer.
- **Before any of this**, a precision lookup can return an extracted value.

### Settings

`AgenticConfig` has five fields: `maxSteps`, `maxTotalTokens`, `streamIntermediateResults`, `confidenceThreshold` and `escalationThreshold`.

| | Steps | Tokens | Confidence | Escalation |
| :--- | :---: | :---: | :---: | :---: |
| Deep Think (`DeviceCapabilityService.optimizedAgenticConfig()`) | 12 for each 16 GB of memory, 12 to 32 | 56,000 for each 16 GB, 56,000 to 128,000 | 0.95 | 0.50 |
| Maximum (`AgenticConfig.unlimited`) | 50 | 200,000 | 0.98 | 0.50 |

Since 5.8 Deep Think's settings are the same on every supported device, except that more memory raises the steps and tokens. Through 5.7 the chip set them.

The step count picks the chain's starting length and caps the decomposed pipeline at two fewer. The token figure is read by the decomposed pipeline and the research rounds, and not inside the chain or Maximum's own loop. A second pair of figures on the same service, `maxConcurrentAgenticSteps` and `maxAgenticTokenBudget`, is only printed in a diagnostic summary.

```swift
// OpenIntelligence/Services/Agentic/AgenticOrchestrator.swift
// entry point: execute(query:initialContext:onStep:)
```

`Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md`, section 19, has the loop with its file and line citations. `[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: AgenticOrchestrator+Types.swift AgenticConfig, DeviceCapabilityService.swift optimizedAgenticConfig, RAGService+AgenticQuery.swift, AgenticOrchestrator+ReasoningChain.swift, AgenticOrchestrator+Maximum.swift, SessionEvidencePlan.swift, AgenticPolicyService.swift]`

---

## 6. Query Task Management

A new question cancels the one still running, so two answers don't run at the same time and hold memory.

```swift
// OpenIntelligence/Features/Chat/Conversation/ChatScreen.swift
@State var currentQueryTask: Task<Void, Never>?

// ChatScreen+Sending.swift, when a question is sent while one is being answered
existingTask.cancel()
cancelInFlightQueryWork()   // ChatScreen+Streaming.swift: also stops the model's generation
```

Canceling a Swift task only asks it to stop, so the pipeline checks for it: in `RAGEngine`'s loops (reranking, MMR, packing), in sentence selection, in the embedding service, before a streamed answer and its retries, and before each Deep Think or Maximum session. `[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: ChatScreen+Sending.swift, ChatScreen+Streaming.swift cancelInFlightQueryWork, and the Task.isCancelled and checkCancellation calls under Services]`

---

## 7. Lost-in-Middle Mitigation

Language models use the start and the end of a long context better than its middle (Liu et al. 2023). So when four or more passages are packed, the app puts the best one first and the second best last.

```
Input:  [1st, 2nd, 3rd, 4th, 5th, 6th]  (by relevance)
Output: [1st, 3rd, 5th, 6th, 4th, 2nd]
```

```swift
// OpenIntelligence/Services/RAG/Orchestration/RAGEngine.swift

nonisolated static func applyLostInMiddleReordering<T>(_ chunks: [T]) -> [T]
```

The order has to come after the budget is filled, not before. Cutting an arranged list by position threw away the best passages until 5.8 (`Docs/RETRIEVAL_PIPELINE.md`, items 14 and 18). Step-by-step questions keep document order, and a lookup's best passage goes first with chosen sentences after it. `[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: RAGEngine.swift applyLostInMiddleReordering and assembleContext]`

---

## 8. Cross-Encoder Reranking

A small neural model reads the question and a passage together and scores how well the passage answers it. The app uses it to reorder what the hybrid search found.

```
Hybrid Search (Vector + BM25) → RRF Fusion → Cross-Encoder Rerank → penalties, floor, MMR
```

- **Model.** `ReRankerModel.mlpackage`, IBM's granite-embedding-reranker-english-r2 (ModernBERT, 22 layers), since 5.8. It holds two fixed-shape functions, `len256` and `len512`, and `scripts/build_reranker_model.py` builds it. Through 5.7 it was ms-marco-TinyBERT-L2-v2.
- **Where it runs.** Since 5.9 a CPU form loads first and serves search, and the Neural Engine form takes over once it has loaded.
- **Without the model** the app scores by rules (keywords, proximity, position and metadata).

```swift
// OpenIntelligence/Services/RAG/Orchestration/RAGEngine.swift

let reranked = await engine.rerank(chunks: candidates, query: query, topK: 10)
```

`Docs/RETRIEVAL_PIPELINE.md`, "The reranker, from 5.8", has the measurements. `[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: RAGEngine.swift rerank, setupReRanker, adoptNeuralEngineForm]`

---

## Apple API References

| API                      | Framework        | iOS Version | Purpose               |
| ------------------------ | ---------------- | ----------- | --------------------- |
| `LanguageModelSession`   | FoundationModels | 26+         | LLM generation        |
| `Tool` protocol          | FoundationModels | 26+         | Agentic tool calling  |
| `@Generable` macro       | FoundationModels | 26+         | Structured output     |
| `Transcript`             | FoundationModels | 26+         | Session persistence   |
| `prewarm(promptPrefix:)` | FoundationModels | 26+         | Latency optimization  |
| `NLEmbedding`            | NaturalLanguage  | 13+         | Word/sentence vectors |

### Key Documentation Links

- [TN3193: Context Window Management](https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)
- [LanguageModelSession](https://developer.apple.com/documentation/foundationmodels/languagemodelsession)
- [Tool Protocol](https://developer.apple.com/documentation/foundationmodels/tool)
- [Expanding Generation with Tool Calling](https://developer.apple.com/documentation/foundationmodels/expanding-generation-with-tool-calling)

---

## Settings Quick Reference

These are in `SettingsStore.swift`. The app has no switch for the first five, so they hold their defaults:

```swift
@Published var enableQueryRewriting: Bool          // Default: true
@Published var enableIterativeRetrieval: Bool      // Default: false
@Published var enableHyDE: Bool                    // Default: true, runs in no mode
@Published var enableContextualCompression: Bool   // Default: true, runs in no mode
@Published var enableParentDocumentRetrieval: Bool // Default: true

@Published var ragQualityMode: RAGQualityMode      // .standard, .deepThink, .maximum
```

`[evidence_level: code_verified, confidence: high, evidence_source: SettingsStore.swift, and a search of Features, App and UI for each name, at v5.9.0 on 2026-12-24]`

---

## Performance Impact Summary

| Technique | Time it adds | Measured or not |
| --- | --- | --- |
| Cross-Encoder Rerank | 10.4 ms a pair at 256 tokens and 31.6 ms at 512, on an M3 Pro's Neural Engine | measured 2026-11-09. The CPU form is about four times slower. |
| Deep Think | 99.4 s and 3,342 tokens for one question of eight sessions, on an iPhone with an A18 Pro | measured 2026-07-30 (`Docs/AUDIT/QUALITY_MODE_VERIFICATION_2026-07-30.md`), before the 5.8 reranker and planner changes |
| Query Rewriting | one model call, only for a follow-up the ambiguity check flags | not measured |
| Lost-in-Middle | a reorder of a short list | not measured |

---

## Troubleshooting

| Issue | Cause | What to do |
| --- | --- | --- |
| An answer takes long | Deep Think and Maximum make several model calls | Ask in Standard |
| Memory grows over several questions | a question that wasn't canceled | Check `currentQueryTask` (section 6) |
| The right passage isn't found | the search was too narrow, or the import lost text | Try Deep Think or Maximum, and look at the passages in the document's details |
| An answer says something the document doesn't | the model went past its sources | Read the badge and the failed gates, and use Fact Check on the claim |

---

## File Map

```
OpenIntelligence/Services/
├── Query/
│   ├── Rewriting/
│   │   ├── HyDEService.swift                  # Hypothetical Document Embeddings (runs in no mode)
│   │   └── QueryRewriterService.swift         # Rewrites a follow-up with the conversation
│   └── Enhancement/
│       ├── QueryEnhancementService.swift      # Intent, key terms, synonyms
│       └── ContextualCompressionService.swift # Compression (runs in no mode)
├── RAG/
│   ├── Orchestration/
│   │   ├── RAGEngine.swift                    # Reranking, MMR, packing
│   │   └── RAGService.swift                   # The pipeline, split into RAGService+*.swift files
│   ├── Retrieval/
│   │   ├── HybridSearchService.swift          # Vector and keyword search, fused
│   │   ├── ParentDocumentService.swift        # Sibling expansion
│   │   └── IterativeRetrievalService.swift    # Repeated retrieval
│   └── Safety/
│       ├── VerificationGateService.swift      # Gates A to I
│       └── AnswerResponsivenessJudge.swift    # Does the answer answer the question
├── Agentic/
│   ├── AgenticOrchestrator.swift              # Deep Think and Maximum, split into + files
│   └── SessionEvidencePlan.swift              # What each session reads
├── Storage/
│   └── SQLiteFullTextService.swift            # FTS5 keyword index and metadata
└── Infrastructure/
    ├── Configuration/SettingsStore.swift      # The person's settings
    ├── Monitoring/DeviceCapabilityService.swift # Chip, memory, compute profile
    └── Optimization/AdaptivePipelineOptimizer.swift # Heat and memory pressure

OpenIntelligence/Features/Chat/Conversation/
└── ChatScreen.swift                           # Chat, split into ChatScreen+*.swift files
```

---

## 10. Adaptive Pipeline Optimization

`AdaptivePipelineOptimizer` lowers what a Standard question does when the device is in trouble. Only two states do that:

| State | Level (name in the log) | Candidates searched | Siblings | Wait before generation |
| :--- | :--- | :---: | :---: | :--- |
| critical heat | `.minimal` (Emergency) | 10 | none | 300 ms |
| critical memory pressure | `.efficient` (Power Saver) | 125 | yes | the tier's wait plus 150 ms |
| anything else | `.full` (Full Quality) | 250 | yes | the tier's wait |

- **Candidates.** 250 on every supported device since 5.8. Through 5.7 the chip set it, from 75 on an A17 Pro to 250 on M-series. A trivial question is held to 10 and a complex one to 50.
- **The tier's wait** (`stepCooldownMs`) is 200 ms on an A17 Pro, 100 on an A18, 50 on an A19 and 0 on M-series. `applyCooldown()` runs before a Standard answer is generated, also on a cool device.
- **What changes nothing.** Serious heat, the battery level and Low Power Mode don't change the level. A `.balanced` level exists and nothing selects it.
- **Read only in Standard.** `RAGService` reads four things from it: the configuration it records for the question, the number of candidates, the sibling switch and the compression switch. The HyDE, rewriting and iterative switches, the step limit and the timeout have no reader.
- **Deep Think and Maximum** don't read the level, so heat or low memory doesn't make them do less. When iOS 27 asks apps to use less, they wait 1 second before each session after the first (`SystemResourceAdvice.easeOff`), and the number of sessions stays the same.
- **The compute profile** is a separate setting, and it does react to heat and Low Power Mode (`Docs/RETRIEVAL_PIPELINE.md`, "Full Power, the compute profile, turns the work up").

```swift
// OpenIntelligence/Services/Infrastructure/Optimization/AdaptivePipelineOptimizer.swift

struct DeviceRuntimeState: Sendable {
    let thermalState: ProcessInfo.ThermalState
    let batteryLevel: Float // 0.0 - 1.0
    let isCharging: Bool
    let memoryPressure: MemoryPressure
    let timestamp: Date
}

enum QueryComplexity: String, Sendable { case trivial, standard, complex, agentic }
```

`[evidence_level: code_verified, confidence: high, evidence_source: read at v5.9.0 on 2026-12-24: AdaptivePipelineOptimizer.swift recommendedOptimizationLevel, base(for:), adjusted(for:), configForQuery and applyCooldown; every reader of adaptiveConfig under Services; SystemResourceAdvice.swift; the battery, Low Power Mode and recorded-configuration readers as read on 2026-10-20]`

---

## Corrections

Statements this page used to make, with the notes that corrected them, word for word and newest first: [RAG_TECHNICAL_corrections_through_2026-12-24.md](../Archive/RAG_TECHNICAL_corrections_through_2026-12-24.md). They cover everything through 2026-12-24.

- **2026-12-25, step 1.5c.** The terms come from the documents a person imports, not from a list prepared in advance (`GazetteerService.extractAndAddTerms`). Was: "Adds prepared domain terms. Deep Think's and Maximum's own search adds up to 5 of them."
