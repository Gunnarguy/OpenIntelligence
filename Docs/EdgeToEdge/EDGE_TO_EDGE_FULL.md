# OpenIntelligence, edge to edge

> **Documentation status:** Written 2026-09-02 against commit `9c6fcbc`. Every concept name that
> looks like a code identifier was grepped against the Swift tree (115 of 116 found; the one miss is
> noted in module 07). Every number was taken from `Docs/Engineering/FULL_SYSTEM_TRACE.md`, which
> cites its line, or from a grep run while writing the module. Where the 612-term word bank or the
> Opus walkthrough disagrees with source, the module says so and source wins.
> `[evidence_level: code_verified_for_symbols_and_constants, confidence: high; status_labels: artifact_derived, confidence: medium]`
>
> **This text describes version 5.9, checked 2026-12-24.** That day the parts that changed between 5.4 and
> 5.9 were read again in 5.9's source and corrected in every module: the embedder and its tokenizer, the
> reranker, speech, large imports, the Compute Profile and the device numbers, the model's window, evidence
> packing, tools, the loops behind Deep Think and Maximum, the checks, and how a citation opens. The other
> concepts were last read against the code on 2026-09-02, 2026-09-29 or 2026-10-20. This was reading the code, so
> nothing was run on a device for it. Line numbers in an evidence tag are from that tag's own date, and many
> have moved since. Each page keeps what it said before under Corrections, at its end.
> `[evidence_level: code_verified, confidence: high, evidence_source: tag v5.9.0]`

This is every one of the 612 concepts in the word bank, in pipeline order, explained at more than one level, with what was verified and what was corrected. It's written to be read aloud, so identifiers are kept to the expert rungs and every module opens with plain language.

## How it is built

Seventeen modules, the same seventeen the word bank uses, in the order the app runs. Each module has two parts.

**The ladder.** Seven rungs, the whole module at each depth:

1. Like you're five.
2. Like an idiot.
3. Like less of an idiot.
4. Average Joe.
5. Dot-connector: the person who is good at connecting things and doesn't know this yet.
6. Expert.
7. Expert's expert: the numbers, the code, the hazards, the corrections.

**Every concept.** Each of the module's concepts, with its status label from the word bank and a verification note, at three rungs: idiot, dot-connector, expert. Seven rungs per concept would have been four thousand paragraphs of the same sentence reworded; three is where the information changes.

The status labels are the word bank's audit vocabulary, not a runtime type: **Core** runs on the default path; **Conditional** runs in some modes or for some inputs; **Support** is diagnostics and evaluation; **Dormant** is in the source and on no shipping path; **Future** is a reserved name; **Historical** is superseded and misleading if taught as current. "Verified" after a status means the symbol was found in the Swift tree or the constant was read from source when the module was written, on 2026-09-02.

## The whole thing in twelve sentences

1. A file is enqueued as a durable ticket and processed one document at a time.
2. Its text is extracted by type: text layer, 360 DPI OCR, structured table parsing, XML, CSV, or on-device speech.
3. The text is cut into chunks of at most 310 words, validated at 430 tokens by the real tokenizer, each with a contextual prefix.
4. Each chunk becomes a normalized 384-dimension vector from IBM's Granite embedding model, through Core ML, with the compute units requested by the Compute Profile.
5. Chunks are written to SQLite FTS5 and to a memory-mapped vector file, and the document can be searched. Its overview, tags and suggested questions are written after that.
6. A question is profiled and planned first: intent, complexity, mode, and whether it is agentic.
7. Vector search and BM25 run in parallel and are fused with reciprocal rank fusion at k = 60.
8. A cross-encoder reranks the shortlist; a similarity floor and maximal marginal relevance cut it; neighbors are added.
9. Evidence is packed under the token budget: a lookup gets its best passage first (whole up to three fifths of the budget), then the sentences that match the question, and any other question gets the strongest first and last.
10. A post-retrieval plan chooses abstain, deterministic, on-device, or Private Cloud Compute, and only then asks for consent, unless Always Allow has already given it.
11. The model streams an answer with citations, as typed claims when the request fits 3,600 tokens, and nine deterministic gates then label it. Standard abstains on a low score or with reliability mode off, and it can refuse a lookup its sources don't support. One more on-device call asks whether the answer gives what was asked.
12. What comes back is inspectable: claims, citations that open the document at the cited passage, the completed route, and a trace.

The gates run once, after the answer is written, and label it. When a gate fails, Standard holds the answer back if reliability mode is off (it's on by default) or if their overall score is under the bar, 0.50, or 0.25 for a lookup. Otherwise it shows the answer marked Unverified. These sentences are the Standard path. Deep Think and Maximum leave it after sentence 6 for their own front half and loop (module 11), and the gates label their answers too.

## The thread through all of it

Every mechanism in this app is one of two things. It keeps the promise, that your documents stay yours: container isolation, local-first, on-device everything, memory-mapped vectors so a phone can hold a library, one outside room used only after retrieval and only with your consent, given on a sheet that shows how much would be sent and why. Or it defends against the danger, that a language model invents: two indexes, a cross-encoder second opinion, a similarity floor, diversity, a recorded budget, a short list of generative stages with nine deterministic gates aimed at the answer, citations to a chunk, its page and a quote, and a badge that reports what completed rather than what was requested. If you cannot say which of the two a piece serves, you do not understand that piece yet. Standard's generative stages are an on-device planning call that proposes search phrasings and says whether documents are needed, sometimes a rewrite of an unclear question, the answer, and a check of the answer. Deep Think and Maximum make many more model calls.

## Corrections to the earlier documents, in one place

| Claim as taught | What the source says | Module |
|---|---|---|
| Audio goes through `SFSpeechRecognizer` | `SpeechAnalyzer` with `SpeechTranscriber` runs first, on the device. `SFSpeechRecognizer` is the fallback, in 600-second segments. Through 5.6 only the fallback ran. | 02, 16 |
| Embeddings run on the Neural Engine | Requested, not placed. For search, Efficiency and Balanced ask for CPU + Neural Engine, and Performance and Full Power ask for all units. During import only Efficiency leaves the GPU out. Core ML decides. | 05, 15 |
| The Compute Profile decides whether vector search uses Metal | It does, with two other conditions: 1,000 vectors and a Metal device. Efficiency and Balanced, the default, keep vector search on the CPU. The profile also decides the Core ML units, how much an answer reads again, and whether the MMR step may use Metal. | 06, 15 |
| `RecognizeDocumentsRequest` only finds tables | It reads a page's words too, and returns them as paragraphs, lists and tables. The plainer text request is its fallback, and reads pictures. | 02 |
| Page rendering is zero-copy | The PNG round trip is skipped; a full-page bitmap is still allocated. | 02 |
| Maximum's verification bar is 0.98 | 0.80, and it's read only on Standard's abstain path, so no Maximum answer meets it. The 0.98 is the loop's stopping target. A Maximum answer is labelled Verified only when all nine gates pass, with Gate A's floor raised to 0.50. | 00, 11, 12 |
| The advanced on-device model | The app can't choose a model. It runs the one Apple's `default` gives the device, and since 5.8 Settings shows the name the system reports for it, AFM 3 Core or AFM 3 Core Advanced. | 10 |
| Core AI runs the embedder | Core ML runs it on every platform. The Core AI copy was of the model used through 5.7, and it's retired. | 05 |
| About six registered tools | Six are defined and registered, and no answer written from passages gets them. Standard attaches them only when its search found nothing and it answers without passages. | 10 |
| `NO_RELEVANT_CONTENT` triggers rescue or passthrough | Inside the compressor, yes; the caller in `RAGService` removes the chunk entirely. | 09 |
| Weighted progress has no named constant | It does: `pipelineStageWeights`, extraction 0.52. | 01 |
| The reranker is TinyBERT | Through 5.7. Since 5.8 it's IBM's `granite-embedding-reranker-english-r2`, named in the notices file. | 08 |
| Fourteen ingestion stages | Fifteen; the enum also has `paused`. | 01 |
| Deep Think searches again every round | Its chain reads windows cut from one retrieval, at most 8 sessions on every device and fewer when the windows run out. Only research rounds after the chain search again, and Maximum's own loop never does. | 11 |
| Three ways into the loop | Planner escalation is off while Apple's model writes the answers, so only the mode and Go Deeper start it. | 07, 11 |
| HyDE and contextual compression run in Deep Think | Neither runs in any user-selectable mode. | 07, 09 |
| MMR λ 0.60, 0.55, 0.50 by mode | Every mode uses the library's λ, 0.6 by default, at least 0.85 for a procedure. The per-mode numbers were deleted in 5.9. | 08 |
| Only the final write-up can leave the device | Under the default Hybrid route, the syntheses. With Private Cloud Compute picked in the model picker, the sessions too. | 10, 11 |
| The deterministic target skips the model | No plan reaches it today, because no code asks for exact extraction, and one would run on the on-device branch. The answers with no model call come from Deep Think and Maximum's precision shortcut and from Standard's reliability fallback, an extracted value or excerpts alone. | 10 |
| The gates decide what survives | They label, in every mode. Standard abstains only with reliability mode off or a low score. | 12 |
| Minimal mode stops the loop, and a step cooldown paces it | Nothing reads the zero agentic steps, `agenticStepCooldownMs` has no caller, and the optimizer's step cooldown delays only Standard's generation. | 15 |
| The entity index powers GraphRAG-lite | Nothing fills it. | 03 |

## The modules

| Module | Concepts | File |
|---|---|---|
| 00 System architecture and boundaries | 14 | `00_System_architecture_and_boundaries.md` |
| 01 Ingestion control, identity, and lifecycle | 19 | `01_Ingestion_control_identity_and_lifecycle.md` |
| 02 File extraction and document understanding | 52 | `02_File_extraction_and_document_understanding.md` |
| 03 Document analysis, adaptation, and derived knowledge | 15 | `03_Document_analysis_adaptation_and_derived_knowledge.md` |
| 04 Chunking and tokenizer integrity | 21 | `04_Chunking_and_tokenizer_integrity.md` |
| 05 Embeddings and vector semantics | 33 | `05_Embeddings_and_vector_semantics.md` |
| 06 Lexical indexing, SQLite, and vector persistence | 49 | `06_Lexical_indexing_SQLite_and_vector_persistence.md` |
| 07 Query understanding, intent, and execution planning | 45 | `07_Query_understanding_intent_and_execution_planning.md` |
| 08 Retrieval, fusion, reranking, and evidence expansion | 60 | `08_Retrieval_fusion_reranking_and_evidence_expansion.md` |
| 09 Context selection, compression, and token packing | 27 | `09_Context_selection_compression_and_token_packing.md` |
| 10 Model execution, routing, tools, and generation | 62 | `10_Model_execution_routing_tools_and_generation.md` |
| 11 Agentic, recursive, and multi-session reasoning | 40 | `11_Agentic_recursive_and_multi_session_reasoning.md` |
| 12 Verification, grounding, confidence, and abstention | 40 | `12_Verification_grounding_confidence_and_abstention.md` |
| 13 Response structure, provenance, rendering, and observability | 35 | `13_Response_structure_provenance_rendering_and_observability.md` |
| 14 Evaluation, benchmarks, and quality measurement | 31 | `14_Evaluation_benchmarks_and_quality_measurement.md` |
| 15 Device adaptation, compute, background work, sync, and product limits | 44 | `15_Device_adaptation_compute_background_work_sync_and_product_limits.md` |
| 16 Dormant, future, superseded, and commonly misnamed mechanisms | 25 + 1 | `16_Dormant_future_superseded_and_commonly_misnamed_mechanisms.md` |

This file, `EDGE_TO_EDGE_FULL.md`, is the start page and all seventeen modules joined, for one paste.

`VERIFICATION-2026-09-05.md` beside it is a dated record: the re-check against commit `d28f1b1` three days after the first writing.

## Sources

- `Docs/Engineering/FULL_SYSTEM_TRACE.md`, the execution trace with file:line for every number here.
- `Docs/Research/AUDIO_STUDY_GUIDE_V2_TERRA_2026-08-27.md`, the 612-term word bank; all 153 source paths it cites exist.
- `Docs/Research/HOW_OPENINTELLIGENCE_WORKS_OPUS_2026-08-22.txt`, the reasons.
- `Docs/STUDY_GUIDE.md`, the course with checklists and quizzes; `Docs/Audio/`, the five-pass spoken version.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the corrections table, the Vision row.** | `RecognizeDocumentsRequest` does OCR | It parses structure and tables. `VNRecognizeTextRequest` does OCR. | 02 | **Corrected 2026-12-24:** the row was wrong: `StructuredDocumentParser.swift:718` takes the page's text from `RecognizeDocumentsRequest`.
- **2026-12-24, the notes under the title.** **Corrected 2026-12-24: the embedder.** Since 5.8 the bundled embedder is IBM's `granite-embedding-small-english-r2`: 384 numbers per passage, through Core ML on every platform, with a byte-level BPE tokenizer, and the sentence vector is the model's own CLS vector, taken inside the model. Where a module says MiniLM, a Core AI copy, a WordPiece tokenizer or averaging the token vectors without a date, it describes 5.7 and earlier. `[evidence_level: code_verified, confidence: exact, evidence_source: EmbeddingService.swift preferredSentenceProviderId, CoreMLSentenceEmbeddingProvider.swift poolingRecipe and modelRevision]`
- **2026-12-24, the notes under the title.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress)**, where the modules described the agentic loop, tools, routing, packing or checks differently from the code. Sentences 9 and 11 below and the corrections table are corrected in place, and modules 00, 03, 06, 07, 08, 09, 10, 11, 12, 15 and 16 carry a dated correction after their ladder or on the concept it concerns. `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md`, section 19, has the loop with its file and line citations. `[evidence_level: code_verified, confidence: high, evidence_source: the file:line tags at each correction]`
- **2026-12-24, the notes under the title.** **Corrected 2026-09-29** against the code at `8be003a`. Sentence 12 and the paragraph after the twelve sentences said citations carry byte offsets and character ranges, and that the cloud payload is shown before consent. Citations carry a chunk, its page and a quote of at most 240 characters, and the consent sheet shows how much would be sent and why. Sentence 10 now says that Always Allow stops the asking. The GPU-profile row in the corrections table is corrected in place. The same pass corrected modules 00, 02, 05, 06, 08, 10, 13, 15 and 16; each records what changed, with its code lines, in a dated evidence tag. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGStructuredResponse.swift:28-29, 49-50; StructuredAnswer.swift:65-117, 439-446, 847; CloudConsentPromptView.swift:57-59, 172-196, 206-213, 260-264; RAGService+Consent.swift:173-175, RAGService+StandardRetrieval.swift:1026-1030]`
- **2026-12-24, sentence 4.** 4. Each chunk becomes a normalised 384-dimension vector, on Core ML or Core AI, with the compute units requested by the GPU profile. **Corrected 2026-12-24:** the Core AI copy was of the model used through 5.7 and is retired, and the GPU profile is called the Compute Profile since 5.8.
- **2026-12-24, sentence 5.** 5. Chunks are written to SQLite FTS5 and to a memory-mapped vector file; summaries and entities are derived on top. **Corrected 2026-12-24:** since 5.8 an import reads Complete once the document can be searched, and nothing fills the entity index.
- **2026-12-24, sentence 9.** (from 5.7, whole up to three fifths of the budget) **Corrected 2026-12-24:** the wording only, since 5.7 is no longer the next version.
- **2026-12-24, sentence 11.** and nine deterministic gates then label it, abstaining only on a low score or with reliability mode off. **Corrected 2026-12-24:** 5.8 added the check of whether the answer gives what was asked.
- **2026-12-24, sentence 12.** 12. What comes back is inspectable: claims, chunk-level citations with page and quote, the completed route, and a trace. **Corrected 2026-12-24:** since 5.8 a tap opens the document itself, with the passage marked.
- **2026-12-24, the note after the twelve sentences.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** sentence 9 read "strongest first and last", which is the order for every question except a lookup, and sentence 11 read "nine deterministic gates decide what survives". The gates run once, after the answer is written, and label it. Standard abstains only when reliability mode is off (on by default) or their overall score is under the bar, 0.50 or 0.25 for a lookup, and otherwise shows the answer marked Unverified. These sentences are the Standard path. Deep Think and Maximum leave it after sentence 6 for their own front half and loop (module 11), and in the shipped 5.6 their answers get no gates. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryContext.swift:1280-1282, :454, RAGService+SentenceExtraction.swift:103-158 (the lead passage, 5.7), RAGService+Generation.swift:1504, RAGService+QueryExits.swift:596-653, RAGService+QueryPreparation.swift:78, RAGService+QueryPipeline.swift:211-230, OpenIntelligence/Services/RAG/Orchestration/RAGEngine.swift:495-504, OpenIntelligence/Services/RAG/Tuning/ConfidencePolicyService.swift:48-54]`
- **2026-12-24, the thread through all of it, its note.** (Corrected 2026-10-20 against the working tree, `b868fc0` plus the 5.7 work in progress: "exactly two generative stages" is Standard's list, the rewrite of an unclear question and the answer. Every question also gets an on-device planning call, a guided generation that proposes search phrasings and sub-questions and says whether documents are needed, and Deep Think and Maximum make many more model calls. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/QueryRuntimeCoordinator.swift:202-207, OpenIntelligence/Services/Query/Analysis/QueryExecutionPlannerService.swift:75-103 and :355-455, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryPreparation.swift:292-293]`)
- **2026-12-24, the corrections table, a row.** | Audio goes through `SpeechAnalyzer` | The branch never compiles. `SFSpeechRecognizer`, on device, 600-second segments. (Corrected 2026-10-20: true through 5.6. From 5.7 `SpeechAnalyzer` with `SpeechTranscriber` runs first and `SFSpeechRecognizer` is the fallback.) | 02, 16 |
- **2026-12-24, the corrections table, a row.** | Embeddings run on the Neural Engine | Requested, not placed. Efficiency and Balanced request CPU + Neural Engine; Performance and Maximum request all units; Core ML decides; Core AI exposes nothing. | 05, 15 |
- **2026-12-24, the corrections table, a row.** | The GPU profile decides whether vector search uses Metal | It does, with two other conditions: 1,000 vectors and a Metal device. Efficiency and Balanced, the default, keep vector search on the CPU. The profile also gates Core ML units and the MMR matrix. Until 2026-09-29 this row said it does not. | 06, 15 |
- **2026-12-24, the corrections table, a row.** | Maximum's verification bar is 0.98 | 0.80. The 0.98 is the agentic loop's stopping target. (Corrected 2026-10-20: the 0.80 is read only on Standard's abstain path, so no Maximum answer meets it. From 5.7 a Maximum answer is labelled Verified only when all nine gates pass, with Gate A's floor raised to 0.50.) | 00, 11, 12 |
- **2026-12-24, the corrections table, a row.** | The advanced on-device model | Executes the default model. No advanced model exists in the SDK. (Corrected 2026-10-20, as `Docs/LIMITATIONS.md` was on 2026-10-05: the app cannot select a model, but the release SDK names the one `default` runs through `SystemLanguageModel.variant`, `.core3` or `.coreAdvanced3`, and the app does not read it.) | 10 |
- **2026-12-24, the corrections table, a row.** | Core AI is a fallback | On iOS 27 and macOS 27 it is the default and saved Core ML defaults are migrated. (Corrected 2026-10-20: through 5.6. From 5.7 a new library on iPhone and iPad uses Core ML and only macOS 27 defaults to Core AI, and a saved default naming the other copy is moved to this platform's.) | 05 |
- **2026-12-24, the corrections table, a row.** | About six registered tools | Six registered, of twelve defined. This row said ten until 2026-09-29. (Corrected 2026-10-20: and none reaches the model in Deep Think or Maximum, whose every session and synthesis passes `disableTools: true`.) (Corrected 2026-11-07: the six never registered were deleted in 5.7, commit 67977e40, so the registry file now defines the six it registers.) | 10 |
- **2026-12-24, the corrections table, a row.** | TinyBERT reranker name is unverified | It is documented provenance: `cross-encoder/ms-marco-TinyBERT-L2-v2` in the notices file. | 08 |
- **2026-12-24, the corrections table, the MMR row.** 0.85 for a procedure. In 5.6 MMR got no vectors and removed nothing.
- **2026-12-24, the corrections table, the gates row.** They label. Standard abstains only with reliability mode off or a low score. In 5.6 Deep Think and Maximum answers get none.
- **2026-12-24, the line about the verification record.** `VERIFICATION-2026-09-05.md` beside it is the re-check against HEAD `d28f1b1` three days later: what still holds, two anchors that moved, and one count corrected (registered tools are six).

# Module 00. System architecture and boundaries

Fourteen concepts. This module is the walls, the rooms, and the house rules. Nothing here does work by itself; everything here is a rule that every other module obeys.

## The ladder

**Like you're five.** You have a box of your own papers. The box lives inside your phone and only you have the key. You can ask the box a question and it finds the page that answers it and points at the passage it used, with the page number and a short quote. If the answer isn't in the box, it says "not in here" instead of making something up. Nothing ever leaves the box unless it has asked you first, and the asking shows how much would be sent and why, behind Show Details; if you tap Always Allow, it stops asking.

**Like an idiot.** It's a private search engine plus a writer, for your own files, that runs on the phone instead of on someone's server. The search part finds the right pages. The writer part turns them into an answer. The search part can't lie because it's just math. The writer part can lie, so there's a checker that goes over the finished answer against the pages and puts a label on it. That's the whole app: find, write, check, and never phone home without asking, unless you said Always Allow.

**Like less of an idiot.** The category name is retrieval-augmented generation. Retrieve first, generate second. Retrieval is arithmetic: ranking the passages involves no imagination. Generation is a language model and can invent. So the design puts the model in a very small room: it only ever sees the evidence the retrieval found, it has to cite that evidence for every claim, and nine rule-based checks run on its output. Each of your libraries is a sealed container so one library's documents can never answer another's question. And under the default Hybrid route the only thing that can leave the phone is the write-up at the end, to Apple's Private Cloud Compute, after you said yes on a sheet that shows how much would be sent and why behind Show Details; choosing Always Allow there stops it asking again. `[evidence_level: code_verified, confidence: exact, evidence_source: StructuredAnswer.swift:65-117, 440-444, 847; CloudConsentPromptView.swift:7, 57-59, 172-196, 206-213, 260-264; RAGService+Consent.swift:144-154, 173-175, RAGService+StandardRetrieval.swift:1026-1030; corrected 2026-09-29 in this rung and the two above it from "points at the exact line", "shows you what it wants to take out", "never phone home without asking" and "after you've seen the payload"]`

**Average Joe.** Three modes turn the same machine up or down: Standard is one pass, Deep Think and Maximum loop. The whole pipeline is built as a library target so it can be tested without the app's screens, billing, or platform glue. The reason the deterministic-versus-generative split matters so much is that it tells you where an invented fact can enter. In Standard that's the rewrite of an unclear question, the search phrasings a planning call suggests, and the answer. Deep Think and Maximum call the model for more: a reading order, every session, the research decisions and the write-up. Everything else is a calculator.

**Dot-connector.** Here's the pattern to carry into every later module. Every mechanism in this app is one of two things: it keeps the promise (your data stays yours) or it defends against the danger (the model invents). Container isolation, local-first, on-device everything, consent-gated cloud: promise. Two indexes, reranker, floors, budget, gates, citations, route badge: danger. If you can't say which of the two a piece serves, you don't understand that piece yet. Also notice what the quality modes actually are: not a temperature knob but a coherent bundle of numbers (candidate breadth, similarity floors, iteration caps, confidence bars) resolved once at query start so no screen can quietly use contradictory values.

**Expert.** The engine is `RAGService` internally and `OIEngine` at the SDK boundary, built as the `OpenIntelligenceEngine` SwiftPM target with App, Features, UI, Billing and a handful of platform files excluded. Every store filters by container UUID before a candidate can enter ranking or generation: FTS rows, vector stores, entity lookups, documents, threads, queries. The runtime coordinator resolves quality mode, PCC eligibility, adaptive config, query profile and the agentic decision before any search runs. Standard uses initial top-K 30, similarity floor 0.28, confidence bar 0.50; Deep Think 35 / 0.25 / 0.60; Maximum 50 / 0.20 / 0.80. MMR's λ is the library's in every mode, 0.6 by default and at least 0.85 for a procedure. Standard's generation temperature is 0.4. Deep Think and Maximum's calls use the step's own value, the adaptive profile's, or 0.5. Under the default Hybrid route only the write-ups can leave the device, through a post-retrieval execution plan with an on-device fallback attached to every cloud plan. With Private Cloud Compute picked in the model picker, Deep Think and Maximum's sessions can leave too, each after consent.

**Expert's expert.** Three things people get wrong at this layer. First, "local-first" is a constraint applied before every pipeline choice, not a stage; it is why exact vector scan over an mmap replaced any hosted vector database and why the context budget is a hard number instead of a hope. Second, the mode confidence bar for Maximum was 0.98 until it turned out to be unreachable and every Maximum answer failed verification; it is 0.80 now, and only Standard's abstain path reads it, and the 0.98 you will see elsewhere is the agentic loop's stopping target, a different number for a different job. Third, the status vocabulary the word bank uses (Core, Conditional, Support, Dormant, Future, Historical) is an audit layer, not a runtime type; there is no enum in the app that says "Dormant". Treat it as a reading aid that was checked against source on 2026-09-01, with later corrections listed at the end of each module.

## Every concept

### Container isolation (Core, verified)
- **Idiot:** each library is its own locked room. A question in room A cannot see papers in room B.
- **Dot-connector:** every table and every vector store carries the container's UUID, and every read filters on it before ranking sees a candidate. That is also what makes deleting or rebuilding one library safe: the filter is the blast radius.
- **Expert:** enforced in `SQLiteFullTextService` (container column on shared tables), `VectorStoreRouter` (one store instance per container file) and `EntityIndexService`. It is a shared-schema-with-scoping design, not one SQLite file per library; the tradeoff is simpler migrations against a filter that must never be forgotten in a new query.

### Deep Think mode (Conditional, verified)
- **Idiot:** the "try harder" setting. It searches more than once and thinks in between.
- **Dot-connector:** it writes up to 5 search phrasings and searches with each, reads the passages in sessions, writes from its notes and the passages they cite, and raises the first gate's floor from 0.40 to 0.45. Its answers get the same nine gates as a label, Verified only when all nine pass. It doesn't run HyDE, the iterative-retrieval step or compression: their flags are on, but they sit in Standard's pipeline, which it leaves early. You pay in time and heat for a better shot at multi-part questions.
- **Expert:** resolved by `QueryRuntimeCoordinator` into an agentic decision of `.agentic`; the orchestrator's profile comes from `DeviceCapabilityService.optimizedAgenticConfig()`, which since 5.8 is the same on every supported device but for memory: 12 steps for each 16 GB, 12 at least and 32 at most, a 0.95 confidence target, escalation below 0.50. Retrieval floor 0.25, mode confidence 0.60, at most 8 sessions, PCC reasoning level moderate if the cloud is chosen. `[evidence_level: code_verified, confidence: exact, evidence_source: v5.9.0 DeviceCapabilityService.swift:1219-1237]`

### Deterministic stage (Core, verified)
- **Idiot:** a calculator step. Same input, same answer, can't make things up.
- **Dot-connector:** extraction, chunking, search, fusion, rerank, packing, route authorization, the gates, citation mapping. These are where the app's honesty lives, because they cannot hallucinate.
- **Expert:** `ModelExecutionPlan` types its three stages as retrieve (deterministic), synthesise (the chosen target), verify (deterministic). Keeping retrieval and verification deterministic is the design decision that lets the gates be trusted more than the writer.

### Engine status vocabulary (Support, not a runtime symbol)
- **Idiot:** the labels Core, Conditional, Support, Dormant, Future, Historical. They tell you whether a thing actually runs.
- **Dot-connector:** a repo this size has scaffolds, reserved enums and dead branches that look alive. The labels stop you from learning a blueprint as if it were a gear.
- **Expert:** an audit overlay, not code. Anchored loosely to `Docs/SHIPPED_CAPABILITIES.json` and the changelog. One of its labels is wrong: the Neural Engine is "requested", not "Core". The Core AI embedding provider belongs under Dormant now, and module 16 has the list.

### Generative stage (Core, verified)
- **Idiot:** the step where the AI writes words. The only kind of step that can make something up.
- **Dot-connector:** in Standard it's the planning call, the rewrite of an unclear question, and the answer. The first two come before the search and the answer comes after it, before the gates. Deep Think and Maximum add one for every session, research decision and write-up.
- **Expert:** `LLMService` and `FoundationModelStructuredGenerator`. Structured generation with `@Generable` makes the output typed claims with evidence IDs, which is what makes Gate B (every claim cites) mechanically checkable instead of a vibe.

### Ingestion pipeline (Core, verified)
- **Idiot:** what happens when you drop a file in. Read it, cut it up, file it, done, once.
- **Dot-connector:** every later answer is bounded by what ingestion preserved. A fact that got truncated, scrambled or filed under the wrong identity here is unrecoverable by any amount of clever retrieval. That is why ingestion has more checks than retrieval does.
- **Expert:** `DocumentProcessor` under `RAGService.runIngestionLoop`, serial per document, stages queued through complete, with the document-level full text written to FTS before chunking and the chunk rows written after embedding. Detailed in module 01 and `Docs/INGESTION_PIPELINE.md`.

### Knowledge container / library (Core, verified)
- **Idiot:** a library. A named bucket of documents with its own settings.
- **Dot-connector:** it is the isolation boundary and also the unit of embedding configuration, which matters because two libraries can legitimately use different embedding providers and their vectors must never be compared.
- **Expert:** `KnowledgeContainer` (model) and `ContainerService`. Its UUID scopes every downstream read and write, its fingerprint pins the vector space, and its sync mode decides whether iCloud reconciliation touches it.

### Local-first (Core, verified)
- **Idiot:** it all happens on your phone. Not on a server.
- **Dot-connector:** the phrase is a list, not a slogan: documents, full text, embeddings, indexes, retrieval, packing and verification all run on the device. The one exception is the model's writing, which may go to Private Cloud Compute after consent: the final answer under Hybrid, and Deep Think and Maximum's sessions as well when you pick Private Cloud Compute yourself.
- **Expert:** the constraint that forced the architecture: memory-mapped exact vector scan instead of a hosted ANN service, the on-device model's window as the packing budget (read when the app runs: 8,192 tokens on Macs and, since iOS 27.2.1, on iPhone, with 4,096 as the fallback), and a planner that only reaches for the cloud when the local budget does not fit or the complexity asks for it. `Docs/PRIVACY_AND_ROUTING.md` is the page that states it in full.

### Maximum mode (Conditional, verified)
- **Idiot:** the "spend everything" setting. Widest search, most thinking, strictest checking.
- **Dot-connector:** a lookup can be answered by the extractor first, with no loop. Otherwise retrieval is graded: an excellent grade runs Maximum's own loop, a good one runs Deep Think's chain, and moderate or low gets one synthesis. The loop keeps going until it's confident, stops learning anything new, or hits the cap. It has no clock: the 180 seconds bound only Deep Think's research rounds.
- **Expert:** initial top-K 50, floor 0.20, mode confidence 0.80. The unlimited reasoning path targets 0.98, caps at 50 sessions scaled to three chunks per session, and disables tools inside sessions. It stops when completed (0.98 and sub-question coverage on target together), when converged (checked from the start of session 6), at the ceiling, or after 3 failed sessions, and it never searches again. Its last step reads the top retrieved passages in their own words, up to 3,200 tokens, beside the FactBank. The 0.80 is read only on Standard's abstain path, so the nine gates label a Maximum answer, Verified when all pass with Gate A's floor at 0.50. When retrieval grades good instead of excellent, the last step reads the findings alone. `[evidence_level: code_verified, confidence: high, evidence_source: v5.9.0 AgenticOrchestrator+Maximum.swift:1420-1612, AgenticOrchestrator+ReasoningChain.swift:1122-1216]`

### OpenIntelligence engine (Core, verified)
- **Idiot:** the machine. Files in, cited answers out.
- **Dot-connector:** one owner for the whole contract, so ingestion, storage, retrieval, generation and verification cannot each be locally right and jointly wrong about IDs, dimensions, budgets or citation numbering.
- **Expert:** `RAGService` (28,780 lines across 33 files at 5.9) internally, `OIEngine` in `SDK/OpenIntelligenceEngine.swift` at the boundary. The SwiftPM target `OpenIntelligenceEngine` builds this without the app shell. It holds one library and five documents. From 5.9.1 the package can be used from a checkout of the repository, with C++ interoperability on. Through 5.9 every import in it failed.

### Quality mode (Core, verified)
- **Idiot:** Standard, Deep Think, Maximum. A dial.
- **Dot-connector:** not a temperature knob. One dial changes candidate breadth, floors, expansion, iteration, session count, confidence requirement and memory depth together, so the pipeline stays coherent.
- **Expert:** `RAGQualityMode` holds the bundle; `QueryRuntimeCoordinator.resolveContext` resolves it once at query start. The numbers are in the ladder above and verified in the trace.

### Query pipeline (Core, verified)
- **Idiot:** what happens when you ask a question. Understand, find, pick, write, check.
- **Dot-connector:** its job is to turn a whole library into a small evidence packet that fits the model and can be audited afterwards. Every stage cuts candidates; the diagnostics record what each cut dropped.
- **Expert:** `RAGService.queryInternal` after the coordinator: vocabulary, understanding, embedding (cache-aware), hybrid search, fusion, rerank, floor, MMR, expansion, compression, packing, plan, route, session, stream, gates, response. Module 07 to 13 walk it stage by stage.

### Retrieval-augmented generation (Core, verified)
- **Idiot:** look it up, then write it up.
- **Dot-connector:** the model cannot hold your library and does not know your documents; retrieval supplies the facts and the citations, generation supplies the readable sentence. Keeping the two apart is what makes "cite every claim" possible.
- **Expert:** begins after ingestion produced the two indexes; spans query understanding through verification. The app's specific flavour is post-retrieval routing: where to generate is decided after the evidence exists, from its real size and sensitivity.

### Standard mode (Core, verified)
- **Idiot:** the normal setting. One pass, fast.
- **Dot-connector:** it still does the non-negotiables: hybrid retrieval, rerank, MMR, citations, generation, gates. What it skips is the loop.
- **Expert:** top-K 30, floor 0.28, confidence 0.50, temperature 0.4, single `LanguageModelSession`, and the library's MMR λ, 0.6 by default. A Standard question becomes agentic only through Go Deeper. The code has a third path, planner escalation, and it's switched off whenever Apple's model writes the answers, which it always does in this build (`QueryRuntimeCoordinator.swift:211`).

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, second rung.** so there's a bouncer that checks every sentence against the pages before you see it.
- **2026-12-24, the ladder, third rung.** Retrieval is deterministic: same question, same evidence, every time, no imagination involved. **Corrected 2026-12-24:** Deep Think and Maximum search with phrasings the model writes, so "every time" said too much.
- **2026-12-24, the ladder, third rung.** And the only thing that can ever leave the phone is the final write-up,
- **2026-12-24, the ladder, Average Joe.** it tells you where bullshit can enter: exactly two places, when the app rewrites your question and when it writes the answer. Everything else is a calculator.
- **2026-12-24, the ladder, Expert.** MMR λ 0.60, confidence bar 0.50; Deep Think 35 / 0.25 / 0.55 / 0.60; Maximum 50 / 0.20 / 0.50 / 0.80. Generation temperature 0.4 / 0.4 / 0.3. Only the final synthesis can leave the device, through a post-retrieval execution plan with an on-device fallback attached to every cloud plan.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** four statements in the ladder above need limits. The "bouncer" does not check every sentence before you see it: nine deterministic gates run once, after the answer is written, and label it. Standard holds an answer back only when reliability mode is off or the gates' overall confidence is under the bar, and otherwise shows it marked Unverified. In the shipped 5.6 Deep Think and Maximum answers get no gates, and from 5.7 the gates only label them. "Exactly two places" is Standard's count, and even there the question is rewritten only when the ambiguity check flags it, never for a lookup. Deep Think and Maximum also call the model for search phrasings, a reading order, every session, research decisions and the synthesis. MMR's λ is the library's (0.6 by default, at least 0.85 for a procedure) in every mode, and the per-mode 0.60, 0.55 and 0.50 are read by nothing. The temperatures 0.4, 0.4 and 0.3 are read only on Standard's path, and Deep Think and Maximum's calls use the step's own value, the adaptive profile's or 0.5. "Only the final synthesis can leave the device" holds under the default Hybrid route, which a new install starts on with permission "Ask when needed". With Private Cloud Compute picked in the model picker, Deep Think and Maximum's sessions can leave too, each after consent. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryExits.swift:596-653, RAGService+AgenticQuery.swift:801-825, RAGService+QueryPreparation.swift:292-293, RAGService+QueryRetrieval.swift:931-947, RAGService+ToolHandler.swift:338, RAGService+QueryPipeline.swift:238, OpenIntelligence/Core/Models/RAGQualityMode.swift:210-217, OpenIntelligence/Services/Agentic/RAGService+Agentic.swift:159, :214-220, OpenIntelligence/Services/Infrastructure/Configuration/SettingsStore.swift:50 and :454-461]`
- **2026-12-24, the ladder, Expert's expert.** and every Maximum answer failed verification; it is 0.80 now,
- **2026-12-24, Deep Think mode, Dot-connector.** - **Dot-connector:** it flips on query rewriting, expansion, HyDE, iterative retrieval and the agentic orchestrator, and it raises the verification bar. You pay in time and heat for a better shot at multi-part questions. **Corrected 2026-10-20:** the flags are on, but Deep Think's path never reaches HyDE, the iterative-retrieval step or compression, which sit in Standard's pipeline. It writes up to 5 search phrasings instead. From 5.7 the nine gates label its answers, Verified when all nine pass with Gate A's floor raised to 0.45, and its 0.60 bar, read only on Standard's abstain path, decides nothing for them. In 5.6 no gates ran on it (`RAGService+QueryPipeline.swift:211-230`, `RAGService+ToolHandler.swift:207-210`, `RAGService+AgenticQuery.swift:801-825`, `RAGService+QueryExits.swift:614`, `ConfidencePolicyService.swift:26-46`).
- **2026-12-24, Deep Think mode, Expert.** - **Expert:** resolved by `QueryRuntimeCoordinator` into an agentic decision of `.agentic`; the orchestrator's profile comes from the device tier, not the mode: 5 steps, 0.85 confidence target, escalation below 0.35 on baseline (A17 Pro); 8, 0.90, 0.40 on enhanced; 10, 0.92, 0.45 on advanced; 12 to 32 steps by memory, 0.95, 0.50 on ultra-advanced. Retrieval floor 0.25, MMR λ 0.55, mode confidence 0.60, reasoning chain 4 sessions on baseline and 5 above it (the policy allows up to 8), PCC reasoning level moderate if the cloud is chosen. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+AgenticQuery.swift:429-435, DeviceCapabilityService.swift:1063-1111, AgenticOrchestrator.swift:53-67, AgenticOrchestrator+Types.swift:214-224, AgenticPolicyService.swift:300-304; corrected 2026-09-29 from the orchestrator's default profile, which Deep Think does not use]` **Corrected 2026-12-24:** 5.8 replaced the four per-chip settings with one.
- **2026-12-24, Engine status vocabulary, Expert.** Verified this week: one label is wrong (the Neural Engine is "requested", not "Core"), one item is missing from Dormant (the `SpeechAnalyzer` branch), and Core AI should read Conditional-becoming-default on the 27 systems. **Corrected 2026-12-24:** `SpeechAnalyzer` runs first since 5.7, and nothing chooses Core AI since 5.8.
- **2026-12-24, Generative stage, Idiot.** the step where the AI writes words. The only step that can bullshit you. **Corrected 2026-12-24:** the wording only.
- **2026-12-24, Generative stage, Dot-connector.** - **Dot-connector:** there are two: rewriting your question and writing the answer. Both happen after evidence is chosen and before the gates. Everything around them is armor. **Corrected 2026-12-24:** the rewrite happens before evidence is chosen, not after, and the planning call was missing.
- **2026-12-24, Local-first, Dot-connector.** The one exception is the final answer, which may go to Private Cloud Compute after consent. That exception is the entire cloud story.
- **2026-12-24, Local-first, Expert.** a 4,096-token on-device window as the packing budget, and a planner that only reaches for the cloud when the local budget does not fit or the complexity asks for it. `Docs/PRIVACY_AND_ROUTING.md` is the canonical statement.
- **2026-12-24, Maximum mode, Dot-connector.** - **Dot-connector:** it enters the agentic loop immediately and keeps going until it is confident, stalls, times out or hits the cap. Missing evidence costs more than waiting, so it prefers gathering. **Corrected 2026-10-20:** a lookup can be answered by the extractor first, with no loop. Maximum's own loop runs only when retrieval grades excellent: a good grade runs Deep Think's chain, moderate and low one synthesis. Its loop has no clock: the 180 seconds bound only Deep Think's research rounds (`RAGService+AgenticQuery.swift:461-475`, `AgenticOrchestrator.swift:386-473`).
- **2026-12-24, Maximum mode, Expert.** - **Expert:** initial top-K 50, floor 0.20, MMR λ 0.50, mode confidence 0.80. The unlimited reasoning path targets 0.98, caps at 50 sessions scaled to three chunks per session, disables tools inside sessions to stop overflow, and stops on target, saturation, cancellation or cap. Correction to the bank: the "highest verification threshold" is 0.80, not 0.98; 0.98 is the loop target. **Corrected 2026-10-20:** its loop stops when completed (0.98 and sub-question coverage on target together), when converged (checked from the start of session 6), at the ceiling, or after 3 failed sessions. It never searches again: the re-retrieval branch cannot be reached. MMR uses the library's λ, not 0.50. And the 0.80 is read only on Standard's abstain path, so from 5.7 a Maximum answer is labelled by the nine gates, Verified when all pass with Gate A's floor at 0.50 (`AgenticOrchestrator+Maximum.swift:590-825`, `RAGService+ToolHandler.swift:338`, `RAGService+QueryExits.swift:614`, `ConfidencePolicyService.swift:26-46`). **Corrected 2026-12-24:** since 5.8 the last step reads passages.
- **2026-12-24, OpenIntelligence engine, Expert.** `RAGService` (26,309 lines across 28 files after the 2026-11-05 split, the mega-orchestrator) **Corrected 2026-12-24:** counted again at 5.9.
- **2026-12-24, Standard mode, Expert.** - **Expert:** top-K 30, floor 0.28, λ 0.60, confidence 0.50, temperature 0.4, single `LanguageModelSession`. A Standard query can still become agentic through planner escalation, which is the third of the three agentic paths. **Corrected 2026-10-20:** planner escalation is switched off whenever Apple's model writes the answers, which it always does in this build, so a Standard question becomes agentic only through Go Deeper. The λ is the library's, 0.6 by default (`QueryRuntimeCoordinator.swift:203-205`, `RAGService+QueryRetrieval.swift:931-947`).
# Module 01. Ingestion control, identity, and lifecycle

Nineteen concepts. This is the loading dock: how a file becomes a job that survives your phone killing the app, and how the app knows which job is which.

## The ladder

**Like you're five.** When you give the phone a paper, it writes a ticket for it and puts the ticket in a line. It does one ticket at a time. If the phone falls asleep in the middle, the ticket remembers how far it got, and next time it starts from there instead of the beginning.

**Like an idiot.** Importing a document is not one function call. It's a work order with a status: waiting, reading, cutting, embedding, filing, done. The work order is saved to disk the whole time, so a crash or a force-quit just means "resume from the last finished step." One document at a time, always. If you delete a document, that wins over any half-finished import that might try to bring it back.

**Like less of an idiot.** iOS suspends and kills apps whenever it wants. A 400-page scanned manual takes a long time to OCR. So ingestion is a persistent state machine: each queue item carries its stage, its progress, a checkpoint at page batches, a lease saying "someone is working on this," and a heartbeat proving the worker is alive. Content hashes make sure the same file isn't indexed twice. A stable document ID follows the document through checkpoints, rebuilds and sync so chunks always belong to the right parent. A tombstone records deletions so sync can't resurrect them.

**Average Joe.** Why one at a time? Because the parallelism you actually want is inside a document: pages OCR'd in parallel, embeddings in batches. Two big documents at once would double memory and heat for no throughput gain on a phone. Why leases and heartbeats instead of a simple "processing" flag? Because a flag stays true after a crash and the item is stranded forever. A lease expires; a heartbeat says "still alive, just slow."

**Dot-connector.** The order of persistence matters and it's the thing to remember. Document-level full text goes into the search database early, during extraction. Chunk rows and vectors arrive much later, after embedding. Nothing wraps those two writes in one transaction. So there's a window where a document is searchable at document level and absent from both chunk indexes. The restore path is what reconciles a crash in that window. Also: iOS 26 lets a user-initiated import keep running after you switch apps, with a short UIKit background task bridging the gap until the system scheduler picks it up.

**Expert.** `RAGService.enqueueDocuments` on the main actor creates `IngestionItem`s; `runIngestionLoop` pulls the next queued item and awaits `addDocument` before taking another. The stage enum in `IngestionItem.swift` has fifteen cases: queued, loading, transcribing, extracting, chunking, analyzing, adapting, reindexing, embedding, indexing, storing, complete, canceled, failed, paused. Items carry `leaseExpiresAt`, a heartbeat timestamp, file identity, errors and events, and are Codable to disk. iCloud placeholders wait up to 20 seconds to materialise. A file over 500 MB is rejected before reading unless it is a PDF, an XML file, or text or JSON Lines, which are read a piece at a time. Progress is published to the Live Activity within 0.5 s. Five `BGTaskScheduler` identifiers are registered on iOS only.

**Expert's expert.** Two defects shaped this module. A paused import used to be restored showing zero pages, which made "remove" look safe when it was actually discarding real progress; fixed 2026-08-29 so restoration reports the preserved page count. And the sync layer once deleted an in-flight import's vector store because a library with zero documents in metadata was treated as proof its index was garbage; that is why deletion-wins, tombstones and the materialisation guard exist as separate mechanisms rather than one. The stage weights behind the progress bar are a real table, `pipelineStageWeights` in `IngestionItem.swift`: loading 0.05, transcribing 0.03, extracting 0.52, chunking 0.08, analyzing 0.08, adapting 0.04, reindexing 0.04, embedding 0.10, indexing 0.04, storing 0.02. Extraction is more than half the bar on purpose. The bank lists fourteen stages and leaves out `paused`.

## Every concept

### Atomic ingestion commit (Core, verified in `RAGService` and `WorkspaceSyncService`)
- **Idiot:** the document doesn't "count" until all its pieces are ready.
- **Dot-connector:** the goal is that SQLite never says "chunks exist" while the vector file says "no vectors." Publish the consistent set, then make it visible.
- **Expert:** the vector store's `persist` is an atomic file swap and the FTS chunk insert is transactional, but there is no cross-store transaction; the atomic guarantee is per store, and the reconciliation on restore covers the gap. Read the bank's "only after the new set is ready" as intent, not as a two-phase commit.

### Background continued processing (Conditional, verified)
- **Idiot:** switching apps doesn't cancel your import.
- **Dot-connector:** iOS 26's `BGContinuedProcessingTask` lets a user-started job keep going in the background with a resource policy and a persisted status. Long OCR and Maximum queries should not die because you checked a text.
- **Expert:** `BackgroundTaskService`; identifiers for continued ingestion and continued query are registered at launch on iOS. It hands the same queue runner the same item; it does not change pipeline semantics.

### Cancellation tombstone (Core, verified)
- **Idiot:** a note that says "this one was deleted on purpose, don't bring it back."
- **Dot-connector:** without it, a sync merge sees a device that still has the file and helpfully restores it. The tombstone makes deletion durable across devices.
- **Expert:** written in `WorkspaceSyncService` at cancellation or deletion and applied before merged queue or inventory items are accepted.

### Checkpoint (Core, verified)
- **Idiot:** a bookmark. "I got to page 140."
- **Dot-connector:** written at page or batch boundaries so an interrupted 400-page PDF resumes at page 140, not page 1. Saves time, heat, and duplicate risk.
- **Expert:** written by `DocumentProcessor` in the streaming lane before the next batch starts; the restore path reads it together with the stage and the true page count.

### Content hash (Core, verified)
- **Idiot:** a fingerprint of the file's bytes.
- **Dot-connector:** lets the app say "seen this already" without trusting filenames, detect stale checkpoints, and build sync signatures.
- **Expert:** computed near import in `RAGService`; compared before extraction and before destructive sync in `WorkspaceSyncService`.

### Deduplication (Core, verified)
- **Idiot:** don't file the same thing twice.
- **Dot-connector:** duplicates waste storage and context, distort rank metrics, and make one source look more supported than it is. It happens at several layers with different identity rules.
- **Expert:** import (hash), vector merge (chunk ID), parent expansion (Jaccard token overlap around 0.8 in `ParentDocumentService`), and final evidence assembly.

### Deletion-wins policy (Core, verified)
- **Idiot:** if you deleted it, it stays deleted, even if another device still has a copy.
- **Dot-connector:** distributed replicas naturally resurrect files because someone always has the last full copy. The rule breaks that tie in favor of the explicit human action.
- **Expert:** applied during workspace and queue reconciliation in `WorkspaceSyncService` before files or vectors are copied.

### Deterministic UUID (Support, symbol not found under that name)
- **Idiot:** an ID you can recompute from the same input.
- **Dot-connector:** lets derived artifacts reconnect after reload without a server handing out identities.
- **Expert:** the bank anchors this to `RAGService`; no identifier named `deterministicUUID` or similar was found. Treat as a described technique, unverified as a named helper.

### Document enqueue (Core, verified)
- **Idiot:** dropping the file into the line instead of working on it right there in the button handler.
- **Dot-connector:** queueing is what makes an import cancellable, resumable and observable. A UI callback that blocks for five minutes is how apps get killed.
- **Expert:** `RAGService.enqueueDocuments` on the main actor; `IngestionItem` created per URL. First engine action after the file importer, camera bridge, SDK request or sample import.

### Foreground background-time fallback (Conditional, verified)
- **Idiot:** a short grace period so the import doesn't get chopped the instant you leave.
- **Dot-connector:** there is a gap between the app backgrounding and the system scheduler picking up the continued task. A short `UIApplication` background task bridges it.
- **Expert:** in `BackgroundTaskService`, between foreground execution and `BGContinuedProcessingTask` acquisition.

### Heartbeat (Core, verified)
- **Idiot:** "still here, still working."
- **Dot-connector:** distinguishes slow OCR from a dead worker whose lease should be reclaimed.
- **Expert:** a timestamp on `IngestionItem`, updated during long stages, checked on queue restore.

### Ingestion lease (Core, verified as `leaseExpiresAt`)
- **Idiot:** a "reserved" sign with an expiry time.
- **Dot-connector:** a plain boolean "processing" flag survives a crash and strands the item forever. A lease expires, so another run can safely take over.
- **Expert:** acquired before work, refreshed by heartbeats, evaluated during recovery. `leaseExpiresAt: Date?` on the item.

### Ingestion stage state machine (Core, verified, fifteen cases)
- **Idiot:** the list of steps a document goes through, in order.
- **Dot-connector:** explicit stages make failure diagnosable. "Failed at storing" and "failed at extracting" are different problems; a percentage can't tell you which.
- **Expert:** queued, loading, transcribing, extracting, chunking, analyzing, adapting, reindexing, embedding, indexing, storing, complete, canceled, failed, paused. Since 5.8 an item reads complete once its document can be searched, and the overview, tags and suggested questions are written after that. Adapting and reindexing exist for the corpus-intelligence path that adjusts chunk settings and re-chunks.

### IngestionContext (Core, verified)
- **Idiot:** why this import is happening.
- **Dot-connector:** user-initiated, automatic rebuild, onboarding samples. Same machinery, different UI, retry and self-heal behavior.
- **Expert:** attached before processing and carried beside the queue item in `RAGService`.

### IngestionItem (Core, verified)
- **Idiot:** the ticket.
- **Dot-connector:** the durable record of one import: stage, progress, timestamps, lease, heartbeat, identity, errors, events. It's what lets the app tell paused from failed from canceled from active.
- **Expert:** `Core/Models/IngestionItem.swift`, Codable, created at enqueue, updated through every stage.

### Resumable ingestion (Core, verified)
- **Idiot:** pick up where you left off.
- **Dot-connector:** the sum of queue persistence, stable IDs, leases, heartbeats, checkpoints and stage-aware restart. Turns import from all-or-nothing into recoverable work without double-processing.
- **Expert:** spans the lifecycle; invoked after relaunch, background expiry or rebuild interruption. Since the 2026-08-29 fix, restored progress shows the real page count.

### Stable document ID (Core, verified)
- **Idiot:** the document's name tag that never changes.
- **Dot-connector:** filename or page identity would create duplicates and attach rebuilt chunks to the wrong parent. It is also what citations and deletion hang from.
- **Expert:** a UUID assigned before extraction and copied into every chunk, FTS row, entity mapping and document record (`DocumentChunk.documentId`).

### Streaming ingestion lane (Conditional, verified)
- **Idiot:** big files get handled a few pages at a time instead of all at once.
- **Dot-connector:** a hundreds-page PDF with every rendered page in memory at once gets the app killed. Batching pages and flushing keeps the working set bounded. Since 5.7 a very long text or JSON Lines file is read the same way, a few megabytes at a time.
- **Expert:** a PDF over 10 MB goes through `importLargePDFStreamed` in page ranges, and a text or JSON Lines file over 8 MB in pieces; both write checkpoints between batches. `[evidence_level: code_verified, confidence: high, evidence_source: v5.9.0 DocumentProcessor+Import.swift:181-192, RAGService+Streaming.swift:19, Docs/USER_CHANGELOG.md v5.7]`

### Weighted progress (Support, verified as `pipelineStageWeights`)
- **Idiot:** the progress bar moves at a realistic speed.
- **Dot-connector:** extraction is most of the work, storage is a blip. Even weighting would sit at 10% forever then jump to done.
- **Expert:** `IngestionItem.pipelineStageWeights`: loading 0.05, transcribing 0.03, extracting 0.52, chunking 0.08, analyzing 0.08, adapting 0.04, reindexing 0.04, embedding 0.10, indexing 0.04, storing 0.02; normalized by `pipelineTotalWeight`. Feeds the overlay, the Live Activity and diagnostics.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, Expert.** has fourteen cases: queued, loading, transcribing, extracting, chunking, analyzing, adapting, reindexing, embedding, indexing, storing, complete, cancelled, failed. Items carry
- **2026-12-24, the ladder, Expert.** Files over 500 MB that cannot be streamed are rejected before reading. **Corrected 2026-12-24:** since 5.7 a PDF of any size imports, and text and JSON Lines files over 8 MB are read in pieces.
- **2026-12-24, the ladder, Expert's expert.** The enum also carries a `paused` case beyond the fourteen the bank lists. **Corrected 2026-12-24:** the wording only.
- **2026-12-24, the state machine heading.** ### Ingestion stage state machine (Core, verified, fourteen cases)
- **2026-12-24, the state machine, Expert.** embedding, indexing, storing, complete, cancelled, failed. Adapting and reindexing exist
- **2026-12-24, Streaming ingestion lane.** - **Dot-connector:** a hundreds-page PDF with every rendered page in memory at once gets the app killed. Batching pages and flushing keeps the working set bounded. - **Expert:** chosen by size and characteristics before extraction in `DocumentProcessor`; writes checkpoints between batches. **Corrected 2026-12-24:** 5.7 added the text and JSON Lines lane.
# Module 02. File extraction and document understanding

Fifty-two concepts. This is the reading room: getting the words, tables and pictures out of a file, on the device, without trusting the file.

## The ladder

**Like you're five.** Some papers have real words the phone can copy. Some papers are just pictures of words, so the phone has to look at the picture and read it like you do. Some papers have tables, and the phone is careful to keep the rows and columns lined up. Some "papers" are recordings, so the phone listens and writes down what it hears.

**Like an idiot.** Extraction is the step where a PDF, Word file, spreadsheet, photo or audio recording becomes plain text the rest of the app can use. The app picks a different tool per file type. It does not trust a PDF's hidden text layer, because scanned PDFs often have a garbage one; it checks a page first. It reads pages at high resolution when it has to OCR them. It reads tables as tables. And it does all of it on the phone.

**Like less of an idiot.** Extraction is the ceiling on the whole app: a fact that never makes it out of the file cannot be retrieved later by any cleverness. So there is a page-complexity triage that decides per page whether the native text is enough, whether OCR is needed, and whether a structured pass for tables is worth it. OCR goes through Apple's Vision framework with the accurate recognizer, language correction, and a language list narrowed to what was detected. The request that does most of the reading, `RecognizeDocumentsRequest`, returns the words together with their paragraphs, lists and tables, and a plain text request is the fallback. Office files are unzipped and their XML is read. CSV is parsed properly. JSON is read record by record. Audio is transcribed on the device with Apple's `SpeechAnalyzer`. Garbage-text detection throws out character salad from rotated labels and diagrams.

**Average Joe.** The reason so much machinery exists here is that the cheap path lies. A PDF that "has text" might have text from a broken OCR someone ran years ago. A two-column paper read straight across produces sentences that never existed. A number without its column header is worthless. So each of those failure modes has a specific counter: text-layer validation, column detection and reading-order reconstruction, table row records with their headers attached.

**Dot-connector.** Two kinds of Vision request. `RecognizeDocumentsRequest` reads a PDF page's words and returns them as paragraphs, lists and tables with rows and columns. A text request (`RecognizeTextRequest`, or the older `VNRecognizeTextRequest`) is line-oriented: strings, confidence, bounding boxes. The app uses the text request when the first one finds no structure or misses too many words, for columns and reading order, and to check a PDF's own text. Rendering a page to a bitmap is cheap CPU work (12 to 16 ms a page at 360 DPI on a real trace); recognition is where the hours go, and the app throttles Vision with a semaphore sized to the device because unbounded Vision plus Metal races and exhausts command buffers. And the thing about "zero-copy": what is skipped is the PNG round trip; a full-page bitmap is still allocated.

**Expert.** PDF text-layer validation: pick the page with the most native text (at least 50 characters), render, quick OCR, compare; garbled means every page goes to OCR. Where the file's own text matches, 5.8 and later keep it: cells and paragraphs take their words from the text layer even on a page Vision read for its structure. Complexity triage renders at 144 DPI and looks for grid lines and figures; classes are trivial, simple, moderate, complex, visual, scanned. OCR render is `renderPDFPageAsImage(page:scale:)` at 360 DPI, or 432 DPI for a page with fine print, tables or columns, for every page of a scrambled text layer, and for every page under Full Power, `UIGraphicsImageRenderer` opaque on iOS and a `CGBitmapContext` on macOS. OCR request: `.accurate`, `usesLanguageCorrection = true`, `recognitionLanguages` narrowed by `LanguageDetectionService`, universal custom words. A page with no text layer is also read in four overlapping quarters, and a faded scan has its contrast raised first (5.8). Structure pass at 180 DPI downscaled, or 360 for high-risk pages. Vision requests run 4 to 8 at a time by chip on iPhone and iPad and up to 16 on a Mac, half that under Efficiency, with a 1 to 6 ms cooldown, fed by a page pipeline 8 to 64 wide. Audio: `SpeechAnalyzerService` with `SpeechTranscriber` first, then `AudioTranscriptionService` on `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true` and segments of at most 600 s. A file over 500 MB is refused unless it is a PDF, XML, or text or JSON Lines read in pieces. `[evidence_level: code_verified, confidence: exact, evidence_source: VisionOCRThrottle.swift:100-109, 159, 169; DeviceCapabilityService.swift:499-530, 759-846; DocumentProcessor+PDFText.swift:587, DocumentProcessor+StructuredParsing.swift:143; corrected 2026-09-29 from "Vision concurrency 2 to 64 by device tier", which is the page pipeline, not the Vision throttle]`

**Expert's expert.** The macOS render path used to go through `NSImage.lockFocus`, which produced images four times larger than requested, 370 MB per page; replaced by a bitmap context in late August. The OCR language narrowing landed 2026-08-29 because thirteen recognisers including four CJK models were loading on every request. Through 5.6 the `SpeechAnalyzer` branch never compiled: it was guarded by `#if canImport(SpeechAnalyzer)`, a module that does not exist in the SDK, since the API lives in `Speech.framework`. Every recording took the older `SFSpeechRecognizer` path. 5.7 removed the guard, so `SpeechAnalyzer` runs first now and the older recognizer is the fallback (`SpeechAnalyzerService.swift:371`, `DocumentProcessor+MediaAndOffice.swift:31`).

## Every concept

### Adaptive preprocessing (Conditional, verified in `OCRConfiguration`)
- **Idiot:** touching up the photo before reading it: contrast, sharpen, straighten.
- **Dot-connector:** one filter cannot fix both a faint receipt and a crisp diagram, so preprocessing is chosen per page and clean pages are left alone.
- **Expert:** after rasterisation, before the OCR pass, with quality scoring selecting or escalating candidates.

### Audio transcription (Conditional, verified)
- **Idiot:** the phone listens to the recording and types it out.
- **Dot-connector:** a recording has no words to index until it is transcribed; the transcript then goes through normal chunking with timestamps kept.
- **Expert:** `SpeechAnalyzerService` runs first, with `SpeechAnalyzer` and `SpeechTranscriber`. `AudioTranscriptionService` on `SFSpeechRecognizer`, on-device required and segmented at 600 s, is the fallback (`DocumentProcessor+MediaAndOffice.swift:31`). The language is the one the file's name states, and otherwise English. From 5.9.1, on a device that isn't set to English, samples of up to 20 seconds from two parts of the recording can settle it (`SpeechAnalyzerService.likeliestLanguage`).

### Barcode detection (Conditional, verified)
- **Idiot:** reads the barcode instead of squinting at the digits.
- **Dot-connector:** a barcode carries the most exact identifier on the page; OCR would only approximate it.
- **Expert:** `CaptureToRAGBridge` during live camera analysis; the payload can be written into the capture before ingestion.

### Camera-to-RAG bridge (Conditional, verified)
- **Idiot:** point the camera at a page and it becomes a document.
- **Dot-connector:** captures are turned into a temporary Markdown document and sent through the exact same ingestion pipeline, so they get the same identity, chunking, embedding and verification.
- **Expert:** an actor in `Features/Camera/CaptureToRAGBridge.swift`, runs after recognition and before enqueue.

### Column detection (Conditional, verified in `LayoutAwareExtractor`)
- **Idiot:** figures out that the page has two columns so it doesn't read across them.
- **Dot-connector:** histogram and gap clustering of text-block x-coordinates. Reading a two-column paper straight across produces nonsense passages and nonsense citations.
- **Expert:** after blocks are extracted, before per-column top-to-bottom ordering.

### Compact cell anchor (Conditional, verified in `StructuredDocumentParser`)
- **Idiot:** a tiny label on a cell saying which row and column it's from.
- **Dot-connector:** for small tables it improves exact lookup without repeating every cell and blowing the chunk budget.
- **Expert:** generated after row records, before the final Markdown table.

### CoreMLDocumentClassifier (Conditional, verified)
- **Idiot:** guesses what kind of document this is.
- **Dot-connector:** a local classifier that can steer extraction and chunking without sending content anywhere.
- **Expert:** loads with `computeUnits = .cpuAndNeuralEngine`; runs during analysis before the ingestion plan is resolved.

### CoreMLRegionDetector (Conditional, verified)
- **Idiot:** finds the boxes on the page: this is a table, that's a figure.
- **Dot-connector:** routing visually complex regions to the right extractor.
- **Expert:** `computeUnits = .all`; after rendering, before structured region processing, when enabled.

### Detected data entity (Conditional, verified)
- **Idiot:** the app notices "that's an email address," "that's a dollar amount."
- **Dot-connector:** typed data become searchable anchors and remove ambiguity during extraction.
- **Expert:** emails, phones, URLs, addresses, dates, money, measurements from visual analysis, attached to page or table structure before chunking.

### Dynamic document vocabulary (Dormant on supported systems, verified in `OCRConfiguration`)
- **Idiot:** the document teaches the OCR its own weird words first.
- **Dot-connector:** acronyms, codes, CamelCase, compounds and repeated name pairs pulled from the rough native text and handed to Vision as expected words, so OCR stops misreading them. No hardcoded medical or legal lists.
- **Expert:** merged with the universal custom words into `customWords`, but only in `extractTextFromPDFWithPages`, the path for systems before iOS 26 and macOS 26. The app needs 26 or later, so Vision gets the universal list only.

### Embedding translation (Conditional, verified in `TranslationService`)
- **Idiot:** translate a copy for the search map, keep the original for showing you.
- **Dot-connector:** a monolingual embedder retrieves cross-language content badly; translating only the embedding input fixes that without rewriting the source you'll be quoted.
- **Expert:** immediately before embedding for affected documents or summaries.

### Escalating DPI (Conditional, verified)
- **Idiot:** try a normal zoom, zoom in more if the text is tiny.
- **Dot-connector:** max DPI everywhere wastes memory and heat; never escalating loses footnotes and labels. Page analysis and OCR confidence decide.
- **Expert:** pages are drawn at 360 DPI, or 432 for fine print, tables, columns, a scrambled text layer or Full Power. The structure pass uses a half-size copy, except on high-risk pages.

### Garbage-text detection (Conditional, verified)
- **Idiot:** throws away "text" that's actually noise from a diagram.
- **Dot-connector:** rotated labels and diagrams produce fluent-looking salad; letting it in poisons chunks, vocabulary and embeddings.
- **Expert:** rules for mixed scripts, improbable consonant runs and suspicious non-ASCII, respecting detected language; after OCR, before text enters the corpus.

### ImageUnderstandingService (Conditional, verified)
- **Idiot:** looks at pictures in the document and says what's in them.
- **Dot-connector:** diagrams carry evidence OCR can't see.
- **Expert:** runs on selected visual regions after page analysis; descriptions attached to chunks.

### Language detection (Conditional, verified) and LanguageDetectionService (Conditional, verified)
- **Idiot:** figures out what language the document is in.
- **Dot-connector:** language drives OCR garbage rules, translation, tokenizer expectations, and, since 2026-08-29, which Vision recognisers load.
- **Expert:** NaturalLanguage-based; runs once enough text exists; feeds `recognitionLanguages` on the OCR request.

### Layout-aware extraction (Conditional, verified)
- **Idiot:** reads the page the way a human's eyes move, not the way the file happens to store it.
- **Dot-connector:** PDF text is stored by coordinates; multi-column pages interleave lines if you trust file order.
- **Expert:** `LayoutAwareExtractor`, after native or Vision block extraction, before page text assembly.

### Live camera analysis (Conditional, verified)
- **Idiot:** the camera preview already sees text, edges and barcodes before you snap.
- **Dot-connector:** guidance and structured observations before commit; it does not create a document by itself.
- **Expert:** `CameraManager` plus the bridge; text, boundaries, barcodes, scenes, animals, faces, humans.

### OCR (Conditional, verified)
- **Idiot:** turning a picture of words into words.
- **Dot-connector:** required before any indexing of a scan or photo; it follows render and preprocessing and precedes structure recovery and chunking.
- **Expert:** `VNRecognizeTextRequest` configured by `OCRConfiguration`; see the ladder for the exact settings.

### OCR confidence (Core, verified)
- **Idiot:** how sure the reader is about each line.
- **Dot-connector:** used to reject weak blocks, trigger rescans, and report quality instead of pretending every character is exact.
- **Expert:** per-observation confidence from Vision and per-segment from speech; consumed before normalization and indexing.

### OCRConfiguration (Core, verified)
- **Idiot:** the one place that sets up how reading works.
- **Dot-connector:** independently configured Vision requests drift; one authority keeps ingestion and camera recognition aligned.
- **Expert:** revision, accuracy, language correction, languages, minimum text height, custom words, normalization and garbage filtering, applied before execution and after results.

### On-device speech requirement (Core, verified)
- **Idiot:** the recording never leaves the phone to be transcribed.
- **Dot-connector:** the local-first promise applied to audio.
- **Expert:** `requiresOnDeviceRecognition = true` on every request.

### OOXML / Office parsing (Conditional, verified) and Structured Office parser (Core, verified) and StreamingXMLProcessor (Conditional, verified)
- **Idiot:** Word and PowerPoint files are zip files full of XML; the app opens them and reads the XML directly instead of taking screenshots.
- **Dot-connector:** native structure is preserved and no page is rasterised.
- **Expert:** Office files are read by `extractTextFromOfficeXML`, which loads each XML part. `StreamingXMLProcessor` is the bounded-memory parser, and it reads only plain `.xml` files over 50 MB.

### Page complexity class (Core, verified) and PageComplexityAnalyzer (Core, verified)
- **Idiot:** a label for how hard each page is to read.
- **Dot-connector:** trivial, simple, moderate, complex, visual, scanned. The label decides native text versus OCR versus full visual handling, so easy pages stay cheap and hard pages get the expensive path.
- **Expert:** `PageComplexityAnalyzer` combines native structure, text coverage, layout, numeric density, tables, figures, forms, columns, annotations and selective Vision signals; triage render at 144 DPI.

### Page rendering (Conditional, verified)
- **Idiot:** turning a page into a picture so it can be read as one.
- **Dot-connector:** only when analysis or OCR needs it; 360 or 432 DPI; cheap compared with recognition.
- **Expert:** `renderPDFPageAsImage(page:scale:)`; platform-specific renderer; macOS was 4× oversize until the bitmap-context fix.

### Page sentinel (Core, verified)
- **Idiot:** a marker between pages in the combined text.
- **Dot-connector:** without it, chunks and citations could cross pages without knowing where the evidence came from.
- **Expert:** inserted during extraction, interpreted when building page-aware chunks and offsets.

### PDF text layer (Core, verified) and PDFKit extraction (Core, verified)
- **Idiot:** copying the words a real PDF already contains.
- **Dot-connector:** faster and more accurate than OCR when it's trustworthy, and it preserves exact characters for offsets and citations. It also tells the OCR which languages to expect.
- **Expert:** `PDFPage` strings, selections, bounds and annotations via `LayoutAwareExtractor`; attempted first unless validation says the layer is absent or garbage.

### Reading-order reconstruction (Conditional, verified)
- **Idiot:** putting the pieces in the order a person would read them.
- **Dot-connector:** correct words in the wrong order are still a corrupted corpus.
- **Expert:** the final layout step in `LayoutAwareExtractor` before page text enters processing.

### Recognition-language set (Core, verified)
- **Idiot:** the list of languages the reader is allowed to expect.
- **Dot-connector:** English-only corrupts multilingual documents; unconstrained guessing degrades recognition; since 2026-08-29 the set is narrowed to what was detected.
- **Expert:** `recognitionLanguages` on the request, set by `OCRConfiguration`.

### RecognizeDocumentsRequest (Conditional, verified)
- **Idiot:** the reader that understands tables and lists as well as lines.
- **Dot-connector:** reads the words and returns them as paragraphs, lists and tables, so rows and columns survive.
- **Expert:** used in `StructuredDocumentParser` on pages the triage selects, on a half-size copy of the page or the full one for high-risk pages, with `RecognizeTextRequest` as the fallback.

### RFC 4180 CSV parsing (Core, verified)
- **Idiot:** reads spreadsheets-as-text correctly, quotes and commas and all.
- **Dot-connector:** splitting on commas corrupts cells that contain commas. The standard exists for a reason.
- **Expert:** in `DocumentProcessor` CSV extraction before rows are indexed.

### Segmented transcription (Conditional, verified) and Transcription segment (Conditional, verified)
- **Idiot:** long recordings are cut into slices, each transcribed, timestamps stitched back.
- **Dot-connector:** one recognition task has a practical duration limit; slices also isolate retries.
- **Expert:** 600 s maximum per segment; each segment yields spans with start, end and confidence, offset back into the full recording.

### SpatialDocumentAnalyzer (Conditional, verified) and Spatial document analysis (Conditional, verified)
- **Idiot:** notices where things sit on the page, because position is meaning in forms and diagrams.
- **Dot-connector:** connects captions, figures and table context with surrounding text before it's too late.
- **Expert:** consumes extracted blocks before metadata and chunk construction.

### StructuredElement (Conditional, verified), TableData (Conditional, verified), Table row record (Conditional, verified), Table schema view (Conditional, verified)
- **Idiot:** the app keeps tables as tables: headers, rows, and a one-line list of the column names.
- **Dot-connector:** a row record like "Row 2: Model=A100; Reference=A100-020-122" makes a row independently retrievable; the schema view gives BM25 the column names as high-signal anchors; typed elements let the chunker keep tables atomic and boost headings.
- **Expert:** `StructuredDocumentParser` emits them; rows go to `chunk_table_rows`, elements to `chunk_structured`.

### TextBlock (Conditional, verified)
- **Idiot:** a piece of recognized text plus where it was on the page.
- **Dot-connector:** position has to survive long enough to rebuild columns, lines and tables.
- **Expert:** normalized bounding box, confidence, page number; produced by PDFKit or Vision, consumed by layout clustering.

### TranslationService (Conditional, verified)
- **Idiot:** translates when a library asks for it, but never replaces the original.
- **Dot-connector:** cross-language embedding consistency without changing the quoted evidence.
- **Expert:** after language detection, before the optional translated-embedding path.

### Type-specific extractor (Core, verified)
- **Idiot:** the right tool for the file type.
- **Dot-connector:** forcing everything through OCR loses structure and wastes rasterisation; PDF, Office XML, CSV, audio and images each keep different structure.
- **Expert:** selected right after load in `DocumentProcessor`.

### Universal custom words (Support, verified)
- **Idiot:** a list of short technical tokens the reader should expect: mg/dL, N·m, ISO.
- **Dot-connector:** Vision keeps such tokens when told to expect them.
- **Expert:** the only custom words an OCR request gets on iOS 26 and macOS 26 or later.

### VisionOCRThrottle (Core, verified)
- **Idiot:** don't run too many readers at once.
- **Dot-connector:** Vision and Metal race, exhaust command buffers and destabilise memory when launched without bounds.
- **Expert:** an actor-based semaphore sized by `DeviceCapabilityService.visionOperationConcurrency` (4 to 8 by chip on iPhone and iPad, up to 16 on a Mac, 1 during CPU-only background ingestion) and read again at every operation, so heat or a changed profile lowers it. There is a 1 to 6 ms cooldown between operations. `[evidence_level: code_verified, confidence: exact, evidence_source: VisionOCRThrottle.swift:100-109, 159, 169; DeviceCapabilityService.swift:499-530; corrected 2026-09-29 from "2 to 64 by tier", the range of visionParsingConcurrency, the page pipeline ahead of the throttle]`

### Visual evidence source (Conditional, verified) and VisualCaptioningService (Historical, removed in 5.7)
- **Idiot:** a picture can be evidence too, and the app says which picture.
- **Dot-connector:** captions bridge images into text retrieval; the provenance object keeps the caption tied to the real region so it can't pass as prose.
- **Expert:** `VisualEvidenceSource` in the response model and `VisualEvidenceCard` in the UI. `ImageUnderstandingService` describes pictures in a PDF or an image file with the on-device model, and the description is stored as text beside the page.

### VNRecognizeTextRequest (Conditional, verified)
- **Idiot:** the line reader.
- **Dot-connector:** strings, confidence and boxes for the text-layer check, pictures and layout extraction. A PDF page's text comes mainly from `RecognizeDocumentsRequest`.
- **Expert:** `.accurate`, language correction on, narrowed languages, custom words, minimum text height from `OCRConfiguration`.

### YOLODetectionService (Historical, replaced by `LiveObjectDetectionService`)
- **Idiot:** spots things in the camera's view.
- **Dot-connector:** the old service looked for a YOLO model file the app never carried, so it could never run. Its replacement uses detectors built into the system.
- **Expert:** `LiveObjectDetectionService.swift:56` tells the story. It draws boxes in the live camera and adds nothing to a document's text.

### Zero-copy image path (Core, verified with a caveat)
- **Idiot:** don't save the page as a PNG and reload it just to read it.
- **Dot-connector:** the round trip is what's skipped; the page bitmap itself is still allocated. Peak memory is lower, not zero.
- **Expert:** `CIImage` to `CGImage` handoff inside the render-to-Vision path in `DocumentProcessor`.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, third rung.** A different Vision request reads document structure. Office files are unzipped and their XML streamed. CSV is parsed properly. Audio is transcribed with on-device speech recognition in ten-minute segments. **Corrected 2026-12-24:** `SpeechAnalyzer` runs first since 5.7, JSON is read as records since 5.7, and Office XML is loaded a part at a time instead of streamed.
- **2026-12-24, the ladder, Dot-connector.** Two Vision requests, two jobs. `VNRecognizeTextRequest` is line-oriented OCR: strings, confidence, bounding boxes. `RecognizeDocumentsRequest` is structure: paragraphs, lists, tables with rows and columns. The word bank blurs them in places; keep them separate. **Corrected 2026-12-24:** `RecognizeDocumentsRequest` recognizes the text too (`StructuredDocumentParser.swift:718`), so the page's words come from it.
- **2026-12-24, the ladder, Expert.** PDF text-layer validation: pick the page with the most native text (at least 50 characters), render, quick OCR, compare; garbled means every page goes to OCR. **Corrected 2026-12-24:** 5.8 reads the file's own text where it matches.
- **2026-12-24, the ladder, Expert, page size.** OCR render is `renderPDFPageAsImage(page:scale: 5.0)`, 360 DPI,
- **2026-12-24, the ladder, Expert, custom words.** custom words from the dynamic document vocabulary plus universal custom words. Structure pass **Corrected 2026-12-24:** the document's own vocabulary is mined only on the path for systems before 26, which no supported device takes (`Docs/INGESTION_PIPELINE.md`, step 8).
- **2026-12-24, the ladder, Expert, Vision and audio.** Vision requests run 2 to 8 at a time by chip, with a 1 to 6 ms cooldown, fed by a page pipeline 2 to 64 wide by device tier. Audio: `AudioTranscriptionService`, `SFSpeechRecognizer`, `requiresOnDeviceRecognition = true`, segments of at most 600 s. 500 MB cap for non-streamable files.
- **2026-12-24, the ladder, Expert's expert.** And the `SpeechAnalyzer` branch in `SpeechAnalyzerService` never compiles: it is guarded by `#if canImport(SpeechAnalyzer)`, a module that does not exist in the SDK (the API lives in `Speech.framework`), and it calls `results(for:)` on an actor that declares `analyzeSequence(from:)` instead. Every build takes the legacy `SFSpeechRecognizer` path. Filed to Future Backlog 2026-09-02. Anything that says audio goes through SpeechAnalyzer is wrong. (Corrected 2026-11-07: true through 5.6. From 5.7 the `canImport` guard is gone, `SpeechAnalyzerService` runs first with `SpeechAnalyzer` and `SpeechTranscriber`, and `SFSpeechRecognizer` is the fallback; `SpeechAnalyzerService.swift:1-15`, `:371`, `DocumentProcessor+MediaAndOffice.swift:31`.)
- **2026-12-24, Audio transcription, Expert.** - **Expert:** `AudioTranscriptionService` on `SFSpeechRecognizer`, on-device required, segmented at 600 s. Not `SpeechAnalyzer`; see the ladder. (Corrected 2026-11-07: from 5.7 `SpeechAnalyzerService` runs first and `SFSpeechRecognizer` is the fallback; `DocumentProcessor+MediaAndOffice.swift:31`.)
- **2026-12-24, Dynamic document vocabulary, heading.** ### Dynamic document vocabulary (Conditional, verified in `OCRConfiguration`)
- **2026-12-24, Dynamic document vocabulary, Expert.** - **Expert:** derived before OCR, merged with universal custom words into `customWords`.
- **2026-12-24, Escalating DPI, Expert.** - **Expert:** the structure pass is 180 DPI downscaled or 360 for high-risk pages; the OCR pass is 360 by default.
- **2026-12-24, Office parsing, Dot-connector.** - **Dot-connector:** native structure is preserved and no page is rasterised; the XML is streamed so a huge deck doesn't spike memory. **Corrected 2026-12-24:** Office files are not streamed.
- **2026-12-24, Office parsing, Expert.** - **Expert:** selected by file type in `DocumentProcessor`; `StreamingXMLProcessor` is the bounded-memory parser. **Corrected 2026-12-24:** Office files are read by `extractTextFromOfficeXML`, which loads each XML part; `StreamingXMLProcessor` reads only plain `.xml` files over 50 MB.
- **2026-12-24, Page rendering.** - **Dot-connector:** only when analysis or OCR needs it; 360 DPI; cheap compared with recognition. - **Expert:** `renderPDFPageAsImage(page:scale: 5.0)`;
- **2026-12-24, PDF text layer, Dot-connector.** It also seeds the OCR vocabulary.
- **2026-12-24, RecognizeDocumentsRequest.** - **Idiot:** the reader that understands tables and lists, not just lines. - **Dot-connector:** returns paragraphs, lists and tables as structure so rows and columns survive. This is not the OCR request. - **Expert:** used in `StructuredDocumentParser` on pages the triage selects; 180 DPI downscaled or 360 for high-risk pages.
- **2026-12-24, Universal custom words, Expert.** - **Expert:** merged with the dynamic vocabulary into the OCR request.
- **2026-12-24, VisionOCRThrottle, Expert.** sized once, at first use, by `DeviceCapabilityService.visionOperationConcurrency` (2 to 8 by chip, or 1 if first used during CPU-only background ingestion), with a 1 to 6 ms cooldown between operations. **Corrected 2026-12-24:** since 5.8 the limit follows the device while it runs.
- **2026-12-24, Visual evidence source, heading.** ### Visual evidence source (Conditional, verified) and VisualCaptioningService (Conditional, verified; removed in 5.7 on 2026-10-20: nothing referenced it)
- **2026-12-24, Visual evidence source, Expert.** in the UI; captioning after image understanding, before embedding. **Corrected 2026-12-24:** the captioning service was removed because nothing used it.
- **2026-12-24, VNRecognizeTextRequest, Dot-connector.** - **Dot-connector:** strings, confidence and boxes for OCR blocks, live camera frames and layout extraction. This is the OCR request.
- **2026-12-24, YOLODetectionService.** ### YOLODetectionService (Conditional, verified) - **Idiot:** spots objects in pictures. - **Dot-connector:** labels and bounds enrich text-poor pages and captures; it does not replace text retrieval. - **Expert:** Core ML with `computeUnits = .all`; contributes visual metadata during image understanding.
# Module 03. Document analysis, adaptation, and derived knowledge

Fifteen concepts. Reading between the lines: the extras the app derives from a document so later stages have more than raw text.

## The ladder

**Like you're five.** After the phone reads a paper, it writes a one-paragraph note about what the whole paper is about, and it makes a list of all the names in it. Later, if you ask "what's this paper about," it reads the note instead of the whole paper.

**Like an idiot.** Some questions are about a document, not about one line in it. So the app makes a summary chunk per document. It also notes the names, part numbers and places in each chunk, so a question about a specific thing can match them. It classifies the document, spots specification-looking text, and flags bibliographies so they don't hog the results.

**Like less of an idiot.** RAPTOR-lite: one summary chunk per document, called level one, generated by a single language-model call from a sample of the document's densest chunks. Overview questions get routed to summaries instead of forty near-identical body chunks. GraphRAG-lite: links from a chunk to its parent, its neighbors and the parts it refers to, so retrieval can expand from a good chunk to its relatives. An index from names to chunks exists in the code too, and nothing fills it. Plus content tagging, classification, specification detection, cross-references, and a pre-scan that picks chunking settings before the expensive work begins.

**Average Joe.** Why not summarize everything hierarchically like the RAPTOR paper? Cost. One model call per document is affordable on a phone; recursively clustering and summarizing a whole library is not. So levels two and three exist as reserved names and nothing more. Why a reference-list detector? Because a bibliography is the strongest keyword match on a page and the weakest evidence: dense names, dense numbers, answers nothing. It used to win.

**Dot-connector.** Where this happens in the ingestion loop: vocabulary is learned at Step 4.1, after embedding. The document is then saved and its import reads complete, because everything a search needs is there. The model's work comes after that: the document overview at Step 4.5 (only when summaries are on in Settings), the content tags, and the suggested questions. So a document can be fully searchable before its summary exists, and if iOS stops the app during that work the document is still there. A file read in pieces (a PDF over 10 MB, or text over 8 MB) gets all of this after the save from 5.9.1, its vocabulary too, from a sample of up to 400 passages. Through 5.9 it got the suggested questions and nothing else.

**Expert.** `ChunkAbstractionLevel` on `DocumentChunk` (`.detail` default, summary L1, L2/L3 reserved, marked RAPTOR-lite June 2025). `DocumentSummaryService` builds representative text (first chunk, high-density chunks, last chunk, under a character budget), one FM call, embeds and indexes the summary as a special chunk. `EntityIndexService` has forward and reverse maps, normalized by lowercasing and stripping periods, hyphens and whitespace, and no import fills them. `ReferenceListDetector` recognizes bibliography shape. `SpecificationDetector` recognizes codes, standards, measurements, grades, part numbers, percentages, ranges, ratios and flags spec-heavy passages. `ContentTaggingService` uses Foundation Models with an `NLTagger` fallback and a timeout so tagging never blocks ingestion. `RAPTORSummaryRouter` and `QueryRouterService` consume the summary level; `enableDocumentSummaries` gates generation and routing.

**Expert's expert.** The summary is generated by the on-device model, which means it is a generative stage inside ingestion. The content tags, the suggested questions and the descriptions of pictures come from the model too, so those four are where an import can make something up. It is never cited as source text; it is a routing aid whose retrieval leads to detail chunks. The predictive pre-scan is described in the bank and in `HOW_IT_WORKS.md` as sample-based analysis before bulk extraction; the behavior is in `DocumentProcessor`, but treat the exact sample sizes as undocumented. Content tagging is iOS 26 and later only, which is one of the places the platforms silently diverge.

## Every concept

### Chunk abstraction level (Core, verified as `abstractionLevel`)
- **Idiot:** a label saying whether a chunk is a detail or a summary.
- **Dot-connector:** without it a broad summary would compete invisibly with a precise detail chunk in the same ranking.
- **Expert:** `ChunkAbstractionLevel` on `DocumentChunk`: detail (L0), document summary (L1), reserved L2/L3. Used by routing and context selection.

### Content tagging (Conditional, verified)
- **Idiot:** the app writes a few tags on each document: topics, actions, objects.
- **Dot-connector:** tags help navigation and retrieval vocabulary, and the fallback plus timeout mean a missing model never stalls an import.
- **Expert:** `ContentTaggingService`, Foundation Models first, `NLTagger` fallback, Step 5 of the loop, iOS 26 and later.

### Derived metadata (Core, verified)
- **Idiot:** everything the app knows about a chunk besides its words.
- **Dot-connector:** section, page, offsets, keywords, entities, abbreviations, structure, numeric flags, siblings, bounds, table data, abstraction level. Ranking, expansion, citation and verification all need it; embeddings throw it away.
- **Expert:** fields on `DocumentChunk`, created at ingestion, carried through retrieval into the response.

### Document classification (Conditional, verified)
- **Idiot:** what kind of document is this.
- **Dot-connector:** guides chunking, suggestions and diagnostics without a domain-specific parser.
- **Expert:** `CoreMLDocumentClassifier` (`.cpuAndNeuralEngine`) during analysis before final metadata.

### Document summary chunk (Conditional, verified)
- **Idiot:** the one-paragraph note about the whole paper.
- **Dot-connector:** overview questions read the note instead of dozens of detail chunks.
- **Expert:** `DocumentSummaryService`, Step 4.5, gated by `enableDocumentSummaries`, embedded and indexed as an L1 chunk.

### Entity extraction (Core, verified)
- **Idiot:** finding the names.
- **Dot-connector:** names, organisations, places and salient terms attached to chunk metadata become high-signal lexical fields.
- **Expert:** `SemanticChunker` enrichment with NaturalLanguage tagging.

### Entity index (Dormant, verified)
- **Idiot:** a phone book from names to chunks.
- **Dot-connector:** meant as a direct lookup from an entity to every chunk that mentions it. Nothing fills it, so every library's is empty.
- **Expert:** forward and reverse maps, document- and container-scoped. `EntityIndexService.indexChunk` and `indexChunks` have no caller outside the service, so no expansion reads anything from it.

### Entity normalization (Dormant with the entity index, verified)
- **Idiot:** "U.S.A." and "USA" count as the same name.
- **Dot-connector:** exact string identity would fragment the graph into spelling variants.
- **Expert:** lowercase, strip periods, hyphens and whitespace, at index and lookup time.

### GraphRAG-lite (Conditional, verified)
- **Idiot:** hop from a good chunk to its relatives.
- **Dot-connector:** vector similarity misses a relevant passage that uses different words but shares a key name or a "see page 12." The graph catches those.
- **Expert:** in Standard, graph packing through `GraphIndexService` (parents, neighbors, references) for investigate, compare and findings questions. In Deep Think and Maximum, a "graph expansion" for a moderate or low pool asks the model to name up to 3 entities and searches for each one (`ContextPackingService.swift`, `RAGService+QueryContext.swift`, `AgenticOrchestrator+Retrieval.swift`).

### Predictive pre-scan (Core, described in docs, behaviour in `DocumentProcessor`)
- **Idiot:** look at the first few pages to decide how to handle the rest.
- **Dot-connector:** chunking and OCR settings are expensive to change after every page is embedded, so estimate code, math, lists, tables, columns and vocabulary up front.
- **Expert:** after the file is accessible, before bulk extraction; sample sizes not documented as constants.

### RAPTOR-lite (Conditional, verified)
- **Idiot:** a two-level library: details and one summary per document.
- **Dot-connector:** fast overview routing without recursively summarizing the whole corpus.
- **Expert:** L0 detail chunks and L1 summary chunks; `RAPTORSummaryRouter` selects summaries for overview queries.

### Reference-list detection (Core, verified)
- **Idiot:** notices the bibliography so it doesn't get treated as an answer.
- **Dot-connector:** dense names and numbers that answer nothing used to dominate retrieval and even the suggested questions.
- **Expert:** `ReferenceListDetector` recognizes bibliography shape; influences tagging, chunk metadata and ranking penalties.

### Representative-text sampling (Conditional, verified)
- **Idiot:** pick the beginning, the densest middle bits, and the end.
- **Dot-connector:** the whole document exceeds the model's context; the beginning alone misses conclusions.
- **Expert:** first chunk, high-semantic-density chunks, final chunk, under a strict character budget, before summary generation.

### Spatial document analysis (Conditional, verified)
- **Idiot:** where things are on the page matters.
- **Dot-connector:** captions and table context are lost if position is discarded early.
- **Expert:** `SpatialDocumentAnalyzer` after recognition, before structured chunks are emitted.

### Specification detection (Core, verified)
- **Idiot:** notices things that look like specs: codes, sizes, part numbers, percentages.
- **Dot-connector:** exact values are extracted more reliably by shape than inferred by a model, and spec-heavy passages earn a ranking boost.
- **Expert:** `SpecificationDetector` on extracted text; reappears in `SpecificationExtractor` at query time.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, second rung.** It also builds an index of names, part numbers and places so a question about a specific thing can jump straight to every chunk that mentions it. **Corrected 2026-12-24:** the entity index exists in the code and nothing fills it.
- **2026-12-24, the ladder, third rung.** GraphRAG-lite: an entity index mapping normalised names to chunk IDs, so retrieval can expand from an entity found in a good chunk to other chunks that share it, even across documents.
- **2026-12-24, the ladder, Dot-connector.** **Dot-connector.** Where this happens in the ingestion loop: after embedding, not before. Vocabulary learning and Vision-entity learning at Steps 4.1 and 4.1b, the document summary at Step 4.5 (only when summaries are enabled in settings), a second persist, then content tags at Step 5 on iOS 26 and later. That order means summaries and tags are derived from the final chunks, and it also means they are the last things to arrive, so a document can be fully searchable before its summary exists. **Corrected 2026-12-24:** through 5.6 the overview and the tags ran before the save, 5.7 moved them after it, and since 5.8 the import reads complete first (`RAGService+ImportEnrichment.swift`).
- **2026-12-24, the ladder, Expert.** `EntityIndexService` keeps forward and reverse maps, normalised by lowercasing and stripping periods, hyphens and whitespace, scoped by document and container.
- **2026-12-24, the ladder, Expert's expert.** which means it is a generative stage inside ingestion, and it is the one place ingestion can hallucinate.
- **2026-12-24, Entity extraction, Dot-connector.** become high-signal lexical fields and the raw material for the entity index.
- **2026-12-24, Entity extraction, Expert.** - **Expert:** `SemanticChunker` enrichment and `EntityIndexService` insertion; NaturalLanguage tagging.
- **2026-12-24, Entity index, heading.** ### Entity index (Conditional, verified)
- **2026-12-24, Entity index, Dot-connector.** - **Dot-connector:** O(1)-style lookup from an entity to every chunk that mentions it; the basis of GraphRAG-lite expansion.
- **2026-12-24, Entity index, Expert.** - **Expert:** forward and reverse maps, document- and container-scoped, populated after chunks receive entities, queried during agentic or graph expansion. **Corrected 2026-10-20:** nothing populates it: `EntityIndexService.indexChunk` and `indexChunks` have no caller outside the service, so the index is empty in every library and no expansion reads it (`EntityIndexService.swift:31`, `:137`). Read it as Dormant.
- **2026-12-24, Entity normalization, heading.** ### Entity normalization (Conditional, verified)
- **2026-12-24, GraphRAG-lite, Expert.** - **Expert:** `EntityIndexService` plus `GraphIndexService` edges (next, previous, sibling, reference, same section, shared entity), traversed after initial retrieval in deeper paths. **Corrected 2026-10-20:** the `EntityIndexService` half is empty, as above. What runs is Standard's graph packing through `GraphIndexService` (parents, neighbours, references) for investigate, compare and findings questions, and in Deep Think and Maximum a "graph expansion" for a moderate or low pool that asks the model to name up to 3 entities and searches each one (`ContextPackingService.swift:55-85`, `RAGService+QueryContext.swift:208-240`, `AgenticOrchestrator.swift:328-343`, `AgenticOrchestrator+Retrieval.swift:1403-1474`).
# Module 04. Chunking and tokenizer integrity

Twenty-one concepts. Cutting the document into index cards that fit the embedding model, without slicing a table in half, and without trusting a word count.

## The ladder

**Like you're five.** The phone cuts each paper into little cards, about a paragraph each. The cards overlap a tiny bit at the edges so no sentence gets cut in half. A small table is never cut, and a big one is cut between its rows. Then the phone measures each card to make sure it actually fits in the reader's mouth, because the reader just swallows the first bit and spits out the rest without telling anyone.

**Like an idiot.** A chunk is a passage-sized piece of a document. It's the unit that gets searched, ranked, cited and checked. Chunks are at most 310 words, overlap by up to 50, and keep a table or list whole when it fits: one over 380 words is split between rows. Each one gets a short prefix saying which document and section it's from. Then, and this is the important part, every chunk is run through the real tokenizer to make sure it's under the model's limit, because the model doesn't complain when a chunk is too long. It silently truncates.

**Like less of an idiot.** The embedding model reads at most 510 tokens. Tokens are not words: technical text runs about 1.5 tokens per word, so 510 tokens is roughly 340 words, and the contextual prefix eats about 30 of those, hence 310. But a word count is only an estimate, and the failure when you're wrong is the worst kind: the model embeds the first 510 tokens and files that vector under the identity of the whole chunk. Nothing downstream can detect it. So the app validates every chunk with the tokenizer paired to the model, at 430 tokens (510 minus 80 reserved for the prefix), and splits anything over. Chunk boundaries are chosen at sentence boundaries, section headings, structural blocks and a short list of discourse transitions ("However," "In conclusion,").

**Average Joe.** Why does chunking get its own module? Because it's where a real disaster happened. A padding block in the tokenizer wrapper once made the token counter return a constant. The 430-token guard could never fire. More than half of every document was silently truncated at embedding, every embedding was diluted, and every log line read healthy. A plausible-looking constant is the most expensive kind of wrong.

**Dot-connector.** Two independent knobs, two different consequences. Chunk size and overlap can change mid-library with no harm, because a vector for a bigger chunk and a vector for a smaller chunk still live in the same coordinate space; that's "mixed chunk strategy compatibility." Changing the embedding model, its dimension, its tokenizer or its pooling changes the coordinate space itself, which is why that requires a full re-embed and is blocked during ingestion. Also notice that offsets are computed here. A citation doesn't carry them: when you tap one, the app looks for the passage's words in the document and marks them there.

**Expert.** `SemanticChunker` walks sentence boundaries from `NLTokenizer`, forces breaks at detected headings, keeps `StructuredElement` tables and lists atomic up to 380 words, and breaks at transition phrases (the list at `SemanticChunker+Structure.swift:362` includes "Additionally," "Nevertheless," "Consequently," "In conclusion," "To summarize,"). `SemanticChunker.ChunkingConfig` carries `targetSize`, `maxSize`, `minSize` and `overlap`; hard ceiling 310, largest target 260, overlap capped at 50, smallest target 100. `DocumentProcessor.enforceTokenLimitOnChunks` validates at `safeTokenLimit = maxEmbeddableTokens - contextualPrefixTokens` (510 minus 80 = 430) with the Rust-backed tokenizer; sub-splits leave a 10-token margin for part markers; anything still oversized is logged as such and will be truncated by the model. Chunks record byte offsets, section path, page, sibling group, parent content, semantic type, semantic density and abstraction level.

**Expert's expert.** "Still oversized after splitting" is logged, not counted anywhere a user sees, so it belongs on the silent-drop list. The 80-token prefix reserve is a budget, not a measurement: the actual prefix is whatever the document title and section path tokenize to. The vocabulary is the Granite model's, byte-level BPE; `[CLS]` and `[SEP]` are inserted around it and are the difference between the model's 512 and the usable 510. And the same tokenizer is loaded at launch for counting, which is the one model-adjacent thing that happens before the first embed.

## Every concept

### 510-token embedding ceiling (Core, verified)
- **Idiot:** the reader's mouth fits 510 pieces. No more.
- **Dot-connector:** the Granite model's usable sequence here after special tokens; exceed it and the tail is dropped.
- **Expert:** `maxEmbeddableTokens` in `EmbeddingProvider`; rechecked at embedding time; the guard is at 430 because 80 are reserved for the prefix.

### Actual tokenizer validation (Core, verified)
- **Idiot:** measure with the real ruler, not by guessing.
- **Dot-connector:** word count is an estimate; the paired tokenizer gives the real count; this is the step the padding bug bypassed.
- **Expert:** `enforceTokenLimitOnChunks` with the tokenizer from the embedding tokenizer bundle; splits over 430, re-checks, logs stragglers.

### Atomic structural block (Core, verified)
- **Idiot:** don't cut a table through a row.
- **Dot-connector:** a cell without its header, a warning without its conditions, is misleading evidence.
- **Expert:** `StructuredDocumentParser` flags them; `SemanticChunker` hands them through whole when they fit. A table over 380 words is split between rows.

### Chunk (Core, verified)
- **Idiot:** an index card.
- **Dot-connector:** whole documents are too broad to rank and too big for the model; chunks make retrieval granular while keeping local meaning.
- **Expert:** `DocumentChunk`: content, source identity, metadata, usually an embedding; the unit indexed, ranked, packed, cited and verified.

### Chunk offset (Core, verified)
- **Idiot:** where exactly in the document this card came from.
- **Dot-connector:** offsets keep a chunk tied to its place in the document. A citation finds its passage by the words instead, because a page's text and the stored text can differ in spacing, dashes and quotes.
- **Expert:** start and end positions computed during chunking. `PassageFinder` does the matching when a citation opens.

### Chunk overlap (Core, verified as `overlap`)
- **Idiot:** the cards share a few words at the edges.
- **Dot-connector:** a fact on a boundary would otherwise be split out of both cards.
- **Expert:** trailing context repeated at the next chunk's start; capped at 50 words.

### Chunk semantic type (Core, verified)
- **Idiot:** a label: prose, table, list item, warning.
- **Dot-connector:** different structures get different ranking, packing and verification treatment.
- **Expert:** assigned at ingestion on `DocumentChunk`; consulted by boosts and intent-specific packing.

### Contextual prefix (Core, verified)
- **Idiot:** a sticky note on the card: "from the brake manual, section 4."
- **Dot-connector:** a chunk alone has lost what it's about; the prefix puts that back into the vector without changing the quoted text.
- **Expert:** document and section label prepended to the embedding text only; 80 tokens reserved for it.

### Cross-reference metadata (Conditional, verified)
- **Idiot:** "see page 12" is remembered as an arrow.
- **Dot-connector:** manuals answer indirectly; capturing the edge lets the graph fetch the target.
- **Expert:** on `DocumentChunk`, traversed by `GraphIndexService` after initial retrieval.

### Linguistic transition boundary (Core, verified)
- **Idiot:** words like "However" are good places to cut.
- **Dot-connector:** transitions signal a new argument or a summary; cutting there keeps passages coherent.
- **Expert:** a small English phrase list in `SemanticChunker`, considered after sentence and heading breaks.

### Maximum chunk size (Core, verified)
- **Idiot:** 310 words, tops.
- **Dot-connector:** the ceiling derived from the token limit and the prefix reserve; enforced while chunking, then double-checked by the tokenizer.
- **Expert:** `ChunkingConfig.safeMaxSize`, 310.

### Mixed chunk strategy compatibility (Core, documented)
- **Idiot:** you can change the card size later without redoing everything.
- **Dot-connector:** boundaries change what a vector represents, not the coordinate system; old and new chunks stay comparable.
- **Expert:** documented in `HOW_IT_WORKS.md`; contrasts with embedding changes, which force a rebuild.

### Parent content (Core, verified)
- **Idiot:** the bigger paragraph the card was cut from, kept nearby.
- **Dot-connector:** small chunks rank precisely; generation and citation sometimes need the surrounding context to interpret them.
- **Expert:** attached at ingestion; restored by `ParentDocumentService` after ranking.

### Section-heading boundary (Core, verified)
- **Idiot:** a new heading means a new card.
- **Dot-connector:** the heading defines the local topic and is itself high-value metadata; crossing it mixes sections.
- **Expert:** evaluated as `SemanticChunker` walks sentences and structure.

### Semantic density (Support, verified)
- **Idiot:** how much information is packed into the card.
- **Dot-connector:** used to pick representative chunks for summaries and for diagnostics.
- **Expert:** heuristic score stored in chunk metadata; consumed by `DocumentSummaryService`.

### SemanticChunker (Core, verified)
- **Idiot:** the cutter.
- **Dot-connector:** sentence boundaries, headings, structural blocks and transitions instead of fixed character slicing; also supplies the metadata later stages need.
- **Expert:** 2,392 lines across 5 files at 5.9; runs after normalized text and structured elements exist.

### Sentence boundary (Core, verified)
- **Idiot:** don't cut in the middle of a sentence.
- **Dot-connector:** the smallest ordinary split point; breaking inside one hurts meaning, offsets and citations.
- **Expert:** `NLTokenizer` sentence segmentation before accumulation toward the target size.

### Sibling group (Core, verified)
- **Idiot:** cards from the same section know they're related.
- **Dot-connector:** one precise hit can pull its neighbors without a global search.
- **Expert:** assigned at ingestion; used by `ParentDocumentService` after rerank, with Jaccard dedup above 80% overlap.

### Target chunk size (Core, verified)
- **Idiot:** the size the cutter aims for.
- **Dot-connector:** balances completeness against precision and the token limit.
- **Expert:** resolved by document plan; largest target 260, smallest 100.

### Tokenizer-model pairing (Core, verified)
- **Idiot:** use the ruler that came with the reader.
- **Dot-connector:** a valid tensor from the wrong tokenizer represents the wrong text and quietly wrecks retrieval.
- **Expert:** recorded in `EmbeddingFingerprint`; validated when a provider is selected or rebuilt.

### Subword token (Core, verified; the word bank calls it a word-piece token)
- **Idiot:** the pieces the model actually reads; sometimes a word, sometimes half of one.
- **Dot-connector:** limits are in tokens, not words, and technical text burns them fast.
- **Expert:** produced immediately before inference for embedding and reranking, with the byte-level BPE vocabulary that came with IBM's Granite models.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the note under the title.** **Corrected 2026-12-24: the embedder.** Since 5.8 the bundled embedder is IBM's `granite-embedding-small-english-r2`: 384 numbers per passage, through Core ML on every platform, with a byte-level BPE tokenizer, and the sentence vector is the model's own CLS vector, taken inside the model. Where this module says MiniLM, a Core AI copy, a WordPiece tokenizer or averaging the token vectors without a date, it describes 5.7 and earlier. `[evidence_level: code_verified, confidence: exact, evidence_source: EmbeddingService.swift preferredSentenceProviderId, CoreMLSentenceEmbeddingProvider.swift poolingRecipe and modelRevision]`
- **2026-12-24, the ladder, first rung.** Tables are never cut. Then **Corrected 2026-12-24:** a table over 380 words is split by rows (`DocumentProcessor+StructureChunks.swift:199-227`).
- **2026-12-24, the ladder, second rung.** and never split a table or list.
- **2026-12-24, the ladder, Dot-connector.** Also notice that offsets are computed here, and offsets are what let a citation jump to a character range instead of a page. **Corrected 2026-12-24:** a citation holds its passage and page, and since 5.8 the document opens at the passage's words (`PassageFinder.swift`).
- **2026-12-24, the ladder, Expert.** keeps `StructuredElement` tables and lists atomic, and breaks
- **2026-12-24, the ladder, Expert, the settings.** Container-level `chunkingConfig` carries `maxChunkWords`, target and `overlapWords`; hard ceiling 310, largest target 260, overlap capped at 50, smallest target 100.
- **2026-12-24, the ladder, Expert's expert.** The word-piece vocabulary is MiniLM's; `[CLS]` and `[SEP]` are inserted by the tokenizer and count against the 510. **Corrected 2026-12-24:** 5.8 changed the embedder.
- **2026-12-24, 510-token embedding ceiling, Dot-connector.** - **Dot-connector:** MiniLM's usable sequence after special tokens; exceed it and the tail is silently dropped. **Corrected 2026-12-24:** the ceiling is the same with the new model (`DocumentProcessor+TokenLimits.swift:30-36`), and since 5.8 a cut is written to the log.
- **2026-12-24, Actual tokenizer validation, Dot-connector.** the paired tokenizer is the truth; this is the step **Corrected 2026-12-24:** the wording only.
- **2026-12-24, Atomic structural block, Idiot.** - **Idiot:** never cut a table in half.
- **2026-12-24, Atomic structural block, Expert.** `SemanticChunker` hands them through indivisibly when feasible.
- **2026-12-24, Chunk offset.** - **Dot-connector:** offsets are what make "jump to the sentence" and quote citations possible without fuzzy searching. - **Expert:** start and end positions computed during chunking; consumed by citation and contextual compression.
- **2026-12-24, Chunk overlap, heading.** ### Chunk overlap (Core, verified as `overlapWords`)
- **2026-12-24, Maximum chunk size, Expert.** - **Expert:** `maxChunkWords` on the container config; hard cap 310.
- **2026-12-24, SemanticChunker, Expert.** 2,377 lines across 5 files after the 2026-11-05 split;
- **2026-12-24, Word-piece token.** ### Word-piece token (Core, verified) - **Idiot:** the pieces the model actually reads; sometimes a word, sometimes half of one. - **Dot-connector:** limits are in tokens, not words, and technical text burns them fast. - **Expert:** produced immediately before inference for embedding and reranking; MiniLM vocabulary. **Corrected 2026-12-24:** WordPiece was the tokenizer of the models used through 5.7.
# Module 05. Embeddings and vector semantics

Thirty-three concepts. Turning meaning into coordinates: the one genuinely strange idea in the app, and the machinery that keeps it honest.

## The ladder

**Like you're five.** Imagine a big map where things that mean the same sit close together. Dog and puppy are neighbors. Dog and tax return are far apart. Every card gets a pin on the map. When you ask a question, your question gets a pin too, and the phone looks at which cards are pinned nearby.

**Like an idiot.** An embedding is a list of 384 numbers that a small model produces from a chunk of text. Those numbers are coordinates. Chunks about similar things get similar coordinates. To search, embed the question the same way and find the closest chunks. That's how "what oil does my car take" finds "SAE 0W-20 synthetic" with zero words in common.

**Like less of an idiot.** The model is IBM's granite-embedding-small-english-r2, run through Core ML on every platform. It reads the tokens and gives one vector for the whole chunk, taken from a special first token that the model was trained to use as its summary, and scales it to length one, all inside the model. Length one matters: comparing two unit vectors is a single multiplication, which makes searching a whole library cheap. A library records a fingerprint of the model, dimension, tokenizer and pooling, and refuses to mix vectors from different fingerprints, because two 384-number lists from two different models are not in the same space and comparing them is meaningless. That's why every library was rebuilt once when 5.8 changed the model.

**Average Joe.** Why 384? It's what this model makes, and it's small enough that a whole library's vectors stay in one file the phone can read without loading it. What is "pooling"? A model like this makes a vector for every token, and something has to turn those into one. This model does it itself, by taking its first token's vector. The one used through 5.7 left it to the app, which averaged the token vectors and had to skip the padding to get it right. Why is "on the Neural Engine" not a true sentence? Because the app can only tell Core ML which processors it's allowed to use, and Core ML decides.

**Dot-connector.** The provider is a protocol, and the fingerprint is the contract. One provider makes the vectors in every library: Core ML with the Granite model. The code has three more. The Core AI one ran a copy of the model used through 5.7 and is retired, so a library that names it is rebuilt with Granite. NLEmbedding (512 dimensions, a different space) is the last fallback if Core ML can't load. The Apple Foundation Models one is a 1,024-dimension placeholder and does nothing. Switching a library between spaces means re-embedding everything, which leaves out files still being imported. The model loads about four seconds after launch, or on the first embed if that comes sooner. The query is embedded with the same provider as the documents, and a semantic query cache can skip that step for a repeated question.

**Expert.** `CoreMLSentenceEmbeddingProvider`: tokenize with the model's byte-level BPE tokenizer, fill the `input_ids` and `attention_mask` arrays at a fixed length of 256 or 512, whichever holds the text, and predict. The graph takes the CLS vector and L2-normalizes it (`poolingRecipe` is `cls-in-graph/l2`), so there's no pooling in Swift. Then validate dimension, finite values, non-empty. Text past 511 tokens and the closing `[SEP]` is cut, and since 5.8 the cut is logged. `makeModels` takes the unit set from `DeviceCapabilityService`'s Compute Profile: for a question, Efficiency and Balanced request `.cpuAndNeuralEngine`, Performance and Full Power request `.all`; during import only Efficiency leaves the GPU out. A CPU-only load is the fallback. Batches over four texts run in a task group of width `embeddingConcurrency` (12 to 64 on iPhone and iPad, up to 128 on a Mac, 2 in the background). `EmbeddingService` is the actor that owns provider selection, loading, validation, batching, caching and errors. `EmbeddingFingerprint` pins provider, model, dimension, tokenizer, pooling. `[evidence_level: code_verified, confidence: exact, evidence_source: v5.9.0 CoreMLSentenceEmbeddingProvider.swift:18-30, 104, 324, 413, 536-537, 630-646; DeviceCapabilityService.swift:929, 986]`

**Expert's expert.** A correction to the word bank. "Neural Engine, status Core" overstates it: the app permits the Neural Engine and nothing places work there, so say "requested." The GPU gets the work when it's allowed to: on an M3 Pro the retired Core AI copy ran on the GPU, and Core ML decides for the current model. Also worth knowing: the code still has a zero-vector fallback for a failed embedding (`EmbeddingService.swift:440-449`), and nothing calls it. A failure is an error. A zero vector that was stored anyway never matches anything by meaning, so that chunk is found by keyword only.

## Every concept

### Apple Foundation Models embedding provider (Dormant, verified as a placeholder)
- **Idiot:** a plug for a future socket. Nothing behind it.
- **Dot-connector:** a 1,024-dimension scaffold that keeps the provider interface ready for an Apple embedding capability that isn't there.
- **Expert:** `AppleFMEmbeddingProvider.swift`; must not be described as a shipped embedder.

### Attention mask (Core, verified)
- **Idiot:** a list of which slots are real words and which are empty filler.
- **Dot-connector:** without it the model would read the filler as text, and the vector would depend on the length of the array instead of the words.
- **Expert:** built with the token IDs into the 256 or 512-length input.

### Attention-masked mean pooling (Historical, through 5.7)
- **Idiot:** average the word vectors, skipping the filler.
- **Dot-connector:** the model used through 5.7 gave a vector per token, so the app had to average them itself, and an average that included the padding gave bad search results.
- **Expert:** gone with that model. Granite takes its own CLS vector inside the graph. `EMBEDDING_MEAN_POOLING_REEXPORT.md` tells the older story.

### Bi-encoder (Core, verified)
- **Idiot:** question and passage are each turned into a pin separately, then compared.
- **Dot-connector:** independent passage vectors can be precomputed once at ingestion, which is what makes searching a corpus feasible on a phone; the cross-encoder in module 08 is the slow, careful opposite.
- **Expert:** the first semantic stage; `CoreMLSentenceEmbeddingProvider` plus `HybridSearchService`.

### Core AI sentence provider (Dormant, retired in 5.8)
- **Idiot:** the old model, run through Apple's newer engine.
- **Dot-connector:** it was the Mac's default in 5.7. Its copy was of the model 5.8 replaced, and there's no Core AI copy of Granite.
- **Expert:** `CoreAISentenceEmbeddingProvider` is still in the source. `EmbeddingService` answers its name with the Core ML provider, and a library built with it is rebuilt.

### Core ML sentence provider (Core, verified)
- **Idiot:** the default reader-into-numbers.
- **Dot-connector:** loads the bundled model, builds the input arrays and runs it; the vector comes out pooled and normalized. Core ML schedules the work across processors.
- **Expert:** `CoreMLSentenceEmbeddingProvider`; compute units from the Compute Profile; loads on first `embed()`.

### Cosine similarity (Core, verified)
- **Idiot:** how close two pins are, as an angle.
- **Dot-connector:** compares direction, not size, so a long chunk and a short chunk about the same thing score alike.
- **Expert:** dot product over the product of norms; with unit vectors it is the dot product alone. `BNNSVectorDatabase`.

### Default embedding model (Core, verified; the word bank calls it the default MiniLM provider)
- **Idiot:** the specific little model the app ships.
- **Dot-connector:** compact, local, fast exact similarity, manageable storage.
- **Expert:** IBM's granite-embedding-small-english-r2 since 5.8, 384 dimensions, through Core ML; provenance in `THIRD_PARTY_NOTICES.md`. MiniLM-L6-v2 through 5.7: it was trained on MS MARCO, whose terms allow non-commercial research only.

### Document-chunk embedding (Core, verified)
- **Idiot:** the pin for each card.
- **Dot-connector:** made once at ingestion from the prefixed text; searched by every later question.
- **Expert:** written after validation, before the document becomes queryable.

### Dot product (Core, verified)
- **Idiot:** multiply matching numbers and add them up.
- **Dot-connector:** with normalized vectors it is cosine similarity, and it maps directly onto Accelerate, BNNS and Metal.
- **Expert:** `vDSP_dotpr` per vector, `vDSP_mmul` for the batch path, Metal kernel at 1,000 or more under the Performance or Full Power Compute Profile. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:975, 1122-1130, 1145, 1158-1165; corrected 2026-09-29 from "Metal kernel above 1,000", which left out the profile]`

### Embedding (Core, verified)
- **Idiot:** the pin.
- **Dot-connector:** a fixed-length numeric representation whose geometry approximates meaning; lets the app find related text under different words.
- **Expert:** 384 floats, produced by `EmbeddingService` for chunks at ingestion and for the query at search time.

### Embedding batch (Core, verified)
- **Idiot:** do several cards at once.
- **Dot-connector:** amortises model setup and uses the matrix hardware properly.
- **Expert:** batches over four texts run in a task group; the batch is as large as the concurrency, 16 at least.

### Embedding concurrency (Support, verified)
- **Idiot:** how many batches run at the same time.
- **Dot-connector:** too few underuses hardware; too many fights Vision for memory.
- **Expert:** `embeddingConcurrency` from `DeviceCapabilityService`: 12 on an A17 Pro, 16 on an A18, 20 on an A19, up to 64 on an iPad with an M chip and up to 128 on a Mac by memory, half that under Efficiency, and 2 during CPU-only background ingestion. `[evidence_level: code_verified, confidence: exact, evidence_source: DeviceCapabilityService.swift:854-886; corrected 2026-09-29 from "2 to 64 by tier"]`

### Embedding dimension (Core, verified)
- **Idiot:** how many numbers are in a pin: 384.
- **Dot-connector:** a mismatch is not a quality difference, it's incompatibility.
- **Expert:** declared by the provider, recorded in metadata, validated on write, read and before search.

### Embedding fingerprint (Core, verified)
- **Idiot:** the map's serial number.
- **Dot-connector:** provider, model, dimension, tokenizer and pooling; vectors with different fingerprints are never compared.
- **Expert:** `EmbeddingFingerprint`, written with library metadata, checked before ingestion, loading, querying and migration. An unknown fingerprint means "do not act," not "mismatched."

### Embedding space (Core, verified)
- **Idiot:** the map itself.
- **Dot-connector:** equal vector length does not mean same map; different models make unrelated geometries at the same dimension.
- **Expert:** a library stays in one space until a full re-embed migrates it.

### Embedding translation target (Conditional, verified)
- **Idiot:** translate a copy before pinning it.
- **Dot-connector:** cross-language retrieval improves when all vectors share a language; the original stays for display.
- **Expert:** `TranslationService` before embedding, only when configured.

### Embedding validation (Core, verified)
- **Idiot:** check the pin isn't broken.
- **Dot-connector:** NaN values, wrong widths and silent truncation all serialize fine and poison every search.
- **Expert:** dimension, finiteness, non-empty; after provider output and at vector-store boundaries.

### EmbeddingProvider (Core, verified)
- **Idiot:** the plug shape every embedder has to fit.
- **Dot-connector:** the library must know exactly which map made its pins while the engine picks any available implementation.
- **Expert:** protocol: model identity, dimension, sequence limit, availability, batching, `embed`.

### EmbeddingService (Core, verified)
- **Idiot:** the manager of the pin-maker.
- **Dot-connector:** one owner for provider selection, loading, validation, batching, caching and errors, so documents and queries can't drift onto different providers.
- **Expert:** a class between chunk or query text and the vector store on both paths.

### L2 norm (Core, verified)
- **Idiot:** the length of the arrow.
- **Dot-connector:** you need it to normalize, and it's stored separately so the batch path can divide after the fact.
- **Expert:** sqrt of the sum of squares; persisted in `_norms.bin`.

### L2 normalization (Core, verified)
- **Idiot:** shrink or stretch every arrow to length one.
- **Dot-connector:** turns cosine into a dot product and keeps providers numerically consistent.
- **Expert:** the last transformation before validation and persistence.

### NLContextualEmbedding provider (Historical, not in 5.9's source)
- **Idiot:** Apple's built-in embedder, a different map.
- **Dot-connector:** the word bank lists it as a 512-dimension option. The app has no such provider now.
- **Expert:** the fallback that exists is the older `NLEmbeddingProvider`, below.

### NLEmbedding provider (Conditional, verified)
- **Idiot:** an older Apple embedder that averages word vectors.
- **Dot-connector:** a fallback where the sentence model is unavailable; also 512 dimensions, also a different map.
- **Expert:** `NLEmbeddingProvider`, 512 dimensions, the last resort when Core ML can't load (`EmbeddingService.swift:217-223`).

### Provider agreement test (Support, verified)
- **Idiot:** a test that two embedders make the same pins.
- **Dot-connector:** a new backend must preserve the space existing libraries expect, not merely compile.
- **Expert:** `EmbeddingProviderAgreementTests`. It compared the Core ML and Core AI copies of the model, and it has skipped itself since 5.8 retired Core AI.

### Query embedding (Core, verified)
- **Idiot:** the pin for your question.
- **Dot-connector:** same provider, same space, made after rewriting and expansion decisions.
- **Expert:** Step 2 of `queryInternal`; skipped on a semantic cache hit.

### Re-embedding (Core, verified)
- **Idiot:** redo every pin with a new map.
- **Dot-connector:** required when model, dimension, tokenizer or pooling changes; partial migration would mix maps.
- **Expert:** a rebuild in `RAGService`, started by you or by the app. Documents that are still importing are left out, and it's refused only when that leaves none.

### Semantic query cache (Support, verified as `semantic_query_cache`)
- **Idiot:** remember the pin for a question you've asked before.
- **Dot-connector:** an exact repeat reuses the vector and the passages it found, so it skips the embedding and the search. Changing the library's documents clears it.
- **Expert:** a SQLite table with a container index; checked before Step 2, updated after success.

### Sentence embedding (Core, verified)
- **Idiot:** one pin for the whole card.
- **Dot-connector:** the model's own summary of the chunk, taken from its first token.
- **Expert:** consumes prefixed, tokenized chunk text; produces the stored vector.

### Special tokens (Core, verified)
- **Idiot:** the "start" and "end" markers the model expects.
- **Dot-connector:** the model was trained with them, and they count against the limit.
- **Expert:** `[CLS]` and `[SEP]`, added by the tokenizer. The model's limit is 512 with them, so 510 for the text.

### Token IDs (Core, verified)
- **Idiot:** the numbers that stand for the words.
- **Dot-connector:** their meaning depends entirely on the tokenizer-model pairing.
- **Expert:** integers into the `input_ids` array, 256 or 512 long.

### Token-state tensor (Core, verified)
- **Idiot:** one vector per word, before they become one.
- **Dot-connector:** it stays inside the current model, which hands the app one finished vector.
- **Expert:** through 5.7 the app received this tensor and averaged it.

### Zero-vector fallback (Dormant, verified)
- **Idiot:** an old plan to put in a blank pin when the pin-maker fails. Nothing uses it.
- **Dot-connector:** a failed embedding is an error now, and an import stops when more than half of its vectors are unusable.
- **Expert:** `EmbeddingService.createFallbackEmbedding` has no caller. `NLEmbeddingProvider` has a method of the same name that does run: it makes a vector from the text's characters when Apple's word vectors know too few of the words.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the zero-vector fallback, rebuilds and the agreement test.** The page said a failed embedding is stored as a zero vector, that a rebuild is blocked during ingestion, that the agreement test validates migrations, that 510 is checked after `[CLS]` and `[SEP]` are added, and that `EmbeddingService` is an actor. Checked in 5.9's `EmbeddingService.swift`, `RAGService+Deletion.swift`, `CoreAISentenceEmbeddingProvider.swift` and `DocumentProcessor+TokenLimits.swift`.
- **2026-12-24, the note under the title.** **Corrected 2026-12-24: the embedder.** Since 5.8 the bundled embedder is IBM's `granite-embedding-small-english-r2`: 384 numbers per passage, through Core ML on every platform, with a byte-level BPE tokenizer, and the sentence vector is the model's own CLS vector, taken inside the model. Where this module says MiniLM, a Core AI copy, a WordPiece tokenizer or averaging the token vectors without a date, it describes 5.7 and earlier. `[evidence_level: code_verified, confidence: exact, evidence_source: EmbeddingService.swift preferredSentenceProviderId, CoreMLSentenceEmbeddingProvider.swift poolingRecipe and modelRevision]`
- **2026-12-24, the ladder, third rung.** **Like less of an idiot.** The model is MiniLM-L6-v2, run through Core ML, or through Apple's newer Core AI path on the 27 operating systems. It reads the tokens, produces one vector per token, and the app averages those (ignoring padding) into one vector for the chunk, then scales it to length one. Length one matters: comparing two unit vectors is a single multiplication, which makes searching a whole library cheap. A library records a fingerprint of the model, dimension, tokenizer and pooling, and refuses to mix vectors from different fingerprints, because two 384-number lists from two different models are not in the same space and comparing them is meaningless.
- **2026-12-24, the ladder, Average Joe.** Why does the phone need to "pool"? Because the model doesn't export a sentence vector, it exports token vectors, and averaging them correctly under the attention mask turned out to be load-bearing; there's a whole engineering doc about re-exporting the model so pooling was right.
- **2026-12-24, the ladder, Dot-connector.** Four providers exist: Core ML MiniLM (default), Core AI MiniLM (default on iOS 27 and macOS 27, same vector space, and saved Core ML defaults are migrated to it), NLContextualEmbedding and NLEmbedding (512-dimension compatibility options, different spaces), and an Apple Foundation Models provider that is a 1,024-dimension placeholder and does nothing. **Corrected 2026-12-24:** (`EmbeddingService.swift:150-226`)
- **2026-12-24, the ladder, Expert.** **Expert.** `CoreMLSentenceEmbeddingProvider`: tokenise, fill three pre-allocated `MLMultiArray` inputs of length 512 (ids, mask, type), predict, mean-pool under the attention mask (an inline vDSP loop, `CoreMLSentenceEmbeddingProvider.swift:386-400`; no `meanPool` function exists since dc3cea69), L2 normalise; validate dimension, finite values, non-empty. `makeModel(computeUnits:)` takes the unit set from `DeviceCapabilityService`'s GPU execution profile: Efficiency and Balanced request `.cpuAndNeuralEngine`; Performance and Maximum request `.all`. Batches over four texts run in a task group of width `embeddingConcurrency` (2 to 64 on iPhone and iPad, up to 128 on a Mac). `EmbeddingService` is the actor that owns provider selection, loading, validation, batching, caching and errors. `EmbeddingFingerprint` pins provider, model, dimension, tokenizer, pooling. `CoreAISentenceEmbeddingProvider` uses Apple's Core AI compilation path and exposes no compute-unit control. The 2026-08-26 fix corrected Maximum from `.cpuAndGPU` (which excluded the Neural Engine) to `.all`. `[evidence_level: code_verified, confidence: exact, evidence_source: CoreMLSentenceEmbeddingProvider.swift:448, 459; DeviceCapabilityService.swift:854-886; corrected 2026-09-29 from "2 to 64 by tier"]`
- **2026-12-24, the ladder, Expert's expert.** **Expert's expert.** Three corrections to the word bank. "Neural Engine, status Core" overstates: five lines in the app permit it, none place work there, and Core AI exposes nothing; say "requested." "Core AI, Conditional" understates: on the 27 systems `SettingsStore` makes it the default and migrates. And the Opus page's "generated on the Neural Engine through Apple's newer on-device inference path" collapses two different providers into one sentence. Also worth knowing: the zero-vector fallback exists so a provider failure doesn't corrupt array shape, which means a zero vector can be persisted and will simply never match anything; validation is what should catch it.
- **2026-12-24, the note after the ladder.** **Since 5.7 (note of 2026-10-12).** Two things in the paragraph above have moved. From 5.7 `SettingsStore` no longer makes Core AI the default everywhere on the 27 systems: `EmbeddingProviderDefaults` gives a new library the Core ML copy on iPhone and iPad and the Core AI copy on macOS 27, and an existing library keeps the copy it was built with. And where the Core AI copy runs is no longer unknown: loading it prints a Neural Engine validation failure, and its rate against CPU-only puts it on the GPU (iPhone 16 Pro Max, 2026-10-10: 88.5 passages a second against 5.4; M3 Pro Mac, 2026-10-12: 4.71 ms a passage against 112.26). The Core ML copy measured 115.8 passages a second on that iPhone with the CPU and Neural Engine. `[evidence_level: measured, confidence: medium, evidence_source: Docs/ai/DECISIONS.md 2026-10-10; CHANGELOG.md 5.7]`
- **2026-12-24, Attention mask.** - **Dot-connector:** without it, pooling would average in the padding and the vector would depend on batch shape instead of text. - **Expert:** built with the token IDs into the 512-length input; reused for masked pooling.
- **2026-12-24, Attention-masked mean pooling.** ### Attention-masked mean pooling (Core, verified) - **Idiot:** average the word vectors, skipping the filler. - **Dot-connector:** the model exports token states, not a sentence vector; correct pooling is load-bearing for retrieval quality. - **Expert:** the inline masked mean-pooling loop in the Core ML provider after inference, before L2 normalisation (`CoreMLSentenceEmbeddingProvider.swift:386-400`; the `meanPool` helper no longer exists); see `EMBEDDING_MEAN_POOLING_REEXPORT.md`.
- **2026-12-24, Core AI sentence provider.** ### Core AI sentence provider (Conditional, default on the 27 systems) - **Idiot:** the same model, run through Apple's newer engine on newer phones. - **Dot-connector:** same 384-dimension space, so no rebuild; the runtime changed, the coordinates didn't. - **Expert:** `CoreAISentenceEmbeddingProvider`; `SettingsStore` defaults to it on iOS 27 and macOS 27 and migrates saved Core ML defaults; exposes no placement control.
- **2026-12-24, Core ML sentence provider.** - **Dot-connector:** loads the bundled model, builds tensors, runs inference, pools, normalises; Core ML schedules the work across processors. - **Expert:** `CoreMLSentenceEmbeddingProvider`; compute units from the GPU profile; loads on first `embed()`.
- **2026-12-24, the default model, heading.** ### Default MiniLM provider (Core, verified)
- **2026-12-24, the default model, Expert.** - **Expert:** MiniLM-L6-v2 through 5.7, IBM's granite-embedding-small-english-r2 since 5.8; 384 dimensions, through Core ML; provenance in `THIRD_PARTY_NOTICES.md`.
- **2026-12-24, Dot product, Expert.** under the Performance or Maximum GPU profile. **Corrected 2026-12-24:** the names since 5.8.
- **2026-12-24, Embedding batch, Expert.** - **Expert:** batches over four texts run in a task group; batch size 8 to 512 by device tier. **Corrected 2026-12-24:** `embeddingBatchSize` is `max(16, embeddingConcurrency)` (`DeviceCapabilityService.swift:687`).
- **2026-12-24, Embedding concurrency, Expert.** 2 to 64 on iPhone and iPad, 4 to 128 on a Mac, by chip and memory, and 2 during CPU-only background ingestion.
- **2026-12-24, NLContextualEmbedding provider.** ### NLContextualEmbedding provider (Conditional, verified) - **Idiot:** Apple's built-in embedder, a different map. - **Dot-connector:** 512 dimensions, a compatibility option, incompatible with MiniLM libraries. - **Expert:** per-library selectable; requires matching fingerprint and a rebuild on change.
- **2026-12-24, NLEmbedding provider, Expert.** - **Expert:** isolated to libraries configured for it.
- **2026-12-24, Semantic query cache, Dot-connector.** - **Dot-connector:** skips the embedding call for repeated normalised questions.
- **2026-12-24, Sentence embedding, Dot-connector.** - **Dot-connector:** a token-level model output isn't searchable as one passage; pooling reduces it.
- **2026-12-24, Token IDs, Expert.** - **Expert:** integers into the 512-length `input_ids` array.
- **2026-12-24, Token-state tensor.** - **Idiot:** one vector per word, before averaging. - **Dot-connector:** what the model actually emits; pooling turns it into one vector. - **Expert:** model output reduced immediately by masked mean pooling.
- **2026-12-24, the dot-connector.** which is blocked while ingestion runs. The model is not loaded at launch; it loads on the first embed.
# Module 06. Lexical indexing, SQLite, and vector persistence

Forty-nine concepts. Two filing systems for the same cards, plus the machinery that searches the vectors, and what the GPU does and doesn't do.

## The ladder

**Like you're five.** Every card is filed twice. Once in an alphabetical index of the exact words on it, and once as a pin on the meaning map. The index is for when you know the exact word. The map is for when you don't.

**Like an idiot.** The word index is SQLite, the little database engine built into the phone, using its full-text search feature. It ranks by a formula called BM25, which is good at part numbers, names and rare words. The vector store is one flat file of numbers per library that the phone reads directly, plus a file of the vector lengths and a file of metadata saying which vector belongs to which chunk. Writes are atomic: the new files are written on the side and swapped in.

**Like less of an idiot.** Neither index is enough alone, which is why both exist. FTS5 keeps nine tables; the `chunks` table indexes section title, section path and content with weights 10, 5 and 1, so a match in a heading beats the same word in prose. The Porter stemmer makes "run" match "running." Write-ahead logging lets the UI read while ingestion writes, and a three-second busy timeout stops normal contention from becoming an error. Vectors are memory-mapped, so a library of tens of thousands of chunks costs almost no heap to search. Searching is an exact scan over every vector; there's no approximate index, because at phone-library scale exact is fast enough and never loses recall.

**Average Joe.** Where does the GPU come in? For search, in two jobs behind one switch: comparing your question's vector against a big library, here, and building the similarity matrix for the diversity step in module 08, above 50 candidates. If the library has a thousand or more vectors, the Compute Profile is Performance or Full Power, and a Metal device exists, the mapped buffer is handed to a small Metal program with no copy. Otherwise it's the CPU with Accelerate, which is what Efficiency and the default, Balanced, always get. That's all the GPU does for search. The profile decides other things too: which processors Core ML may use, how many passages the reranker reads, and how much of a page is read again.

**Dot-connector.** The two stores have different failure shapes. SQLite is transactional inside itself. The vector store is atomic inside itself. Nothing is transactional across the two, which is why the ingestion module talks about a window where a document is in one and not the other. Also, the `VectorStoreRouter` keeps one live store instance per container file on purpose: two instances mapping the same file could disagree about one library. And "persistentJSON" in a settings file is a historical name that now means the BNNS binary store, kept so old libraries keep working.

**Expert.** `SQLiteFullTextService` is the actor owning the connection. Nine tables: FTS5 virtual tables `documents`, `chunks`, `document_pages`, `documents_vocab`; ordinary tables `chunk_structured`, `chunk_table_rows`, `document_content`, `document_meta`, `semantic_query_cache`. `chunks` uses `tokenize='porter unicode61'`; unindexed columns get weight 0 in the `bm25()` call; `PRAGMA journal_mode=WAL` and `busy_timeout=3000`. Fallback BM25 in `HybridSearchService`: k1 1.5, b 0.5, lowered from 0.75 because chunks are near-uniform in length. `BNNSVectorDatabase`: `_vectors.bin` (contiguous Float32), `_norms.bin`, metadata JSON, mmap on load; `search` switches at `count >= 1000 && useMetalForVectorOps && isGPUAvailable` (the Performance or Full Power profile with no CPU-only background ingestion running; a Metal device and command queue) to `GPUComputeService.batchCosineSimilarityFlatBuffer`, which picks a threadgroup kernel at 1,000 or more documents when safe, else a SIMD kernel; below that, CPU: one `vDSP_mmul` over the mapped buffer when the count is at least the device's batch threshold (16 on M-series, `Int.max` on unsupported), else per-vector `vDSP_dotpr`. Partial top-k selection avoids sorting the whole corpus. Metal buffers come from a size-bucketed pool with a residency set on supporting OS versions; the pool clears under memory warnings on iOS. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:975, 1122-1130, 1145, 1158-1165, 508-511; DeviceCapabilityService.swift:985-990, 1007-1012; GPUComputeService.swift:196, 741-770; corrected 2026-09-29 from a switch on count and isGPUAvailable alone, and from batchCosineSimilarity, which search does not call]`

**Expert's expert.** The bank's caveat on the GPU threshold is right: the route depends on the user's GPU policy, through the same "use Metal for vector ops" switch that gates the MMR similarity matrix (above 50 candidates). It has been in `BNNSVectorDatabase.search` since `fcb61d2` (2026-07-15). The profile also gates Core ML compute units, ingestion embedding units and concurrency ceilings. The word bank's "nine-column chunks FTS schema" is real and the column order is part of the scoring contract: a missing weight shifts every later weight silently. The `Vectura` adapter and its HNSW are in the source and never compile, because the app doesn't include the package they need. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:1124-1130 and RAGEngine.swift:155-160, both reading DeviceCapabilityService.useMetalForVectorOps (:985-990, 1007-1012); git merge-base puts fcb61d2 in the history of 9c6fcbc, the commit this module was written against]`

## Every concept

### 1,000-chunk GPU threshold (Conditional, verified)
- **Idiot:** small library, CPU; big library, graphics chip, if your Compute Profile allows it.
- **Dot-connector:** GPU setup costs fixed time; below a thousand vectors the CPU wins.
- **Expert:** `count >= 1000` in `BNNSVectorDatabase.search`; the other two conditions are `useMetalForVectorOps` (the Performance or Full Power profile) and `isGPUAvailable`.

### _norms.bin (Core, verified)
- **Idiot:** the file of arrow lengths.
- **Dot-connector:** precomputed so the CPU batch path can normalize after one big multiply.
- **Expert:** written with persistence, mapped beside the vectors.

### _vectors.bin (Core, verified)
- **Idiot:** the file of all the pins.
- **Dot-connector:** flat Float32 layout is what makes mmap and matrix math possible with no object overhead.
- **Expert:** written at ingestion and rebuild, mapped for every dense search.

### Atomic vector-store persistence (Core, verified)
- **Idiot:** write the new files beside the old, then swap.
- **Dot-connector:** a crash between independent writes would pair new metadata with old vectors.
- **Expert:** temp files plus coordinated replacement; the final vector publication step.

### BM25 (Core, verified)
- **Idiot:** the formula that ranks exact-word matches.
- **Dot-connector:** rewards rare, informative terms, saturates on repetition, penalises length; the exact-language half of hybrid search.
- **Expert:** FTS5's native `bm25()` with column weights; the in-process fallback uses k1 1.5, b 0.5.

### BM25 b (Core, verified) and BM25 k1 (Core, verified)
- **Idiot:** two dials: how much length matters, how fast repeats stop counting.
- **Dot-connector:** b lowered to 0.5 because chunks are near-uniform in length; k1 1.5 balances one precise hit against many.
- **Expert:** `HybridSearchService.swift:48-49`; the same values in `RAGEngine`'s fallback.

### BNNSVectorDatabase (Core, verified)
- **Idiot:** the pin store.
- **Dot-connector:** compact metadata, contiguous vectors, precomputed norms, mmap, Accelerate, optional Metal; a serverless store for Apple unified memory.
- **Expert:** `Services/VectorStore/BNNSVectorDatabase.swift`; receives vectors after embedding, serves dense candidates before fusion.

### Busy timeout (Core, verified)
- **Idiot:** wait a few seconds if the database is busy, don't error.
- **Dot-connector:** ingestion and a query touch SQLite together routinely.
- **Expert:** `PRAGMA busy_timeout=3000`.

### chunk_structured table (Core, verified)
- **Idiot:** where tables, lists and warnings are kept as data, not prose.
- **Dot-connector:** the flattened search string loses structure; this keeps it recoverable.
- **Expert:** written with chunk records; read by extractive and response paths.

### chunk_table_rows table (Core, verified)
- **Idiot:** every table row, stored as its own row.
- **Dot-connector:** exact lookup needs the relationship among a row's cells.
- **Expert:** populated by `StructuredDocumentParser`; queried by `SpecificationExtractor` before regex fallback.

### chunks table (Core, verified)
- **Idiot:** the main word index of cards.
- **Dot-connector:** returns the same chunk IDs the vector search returns, so fusion can merge them.
- **Expert:** FTS5, nine columns, weights 10/5/1 on title, path, content.

### Container column scoping (Core, verified)
- **Idiot:** one database, a library column on every row.
- **Dot-connector:** simpler migrations than a file per library; isolation enforced by the filter.
- **Expert:** every document and chunk query includes the active container UUID.

### Content weight (Core, verified)
- **Idiot:** body text counts once.
- **Dot-connector:** searchable, but headings outrank it.
- **Expert:** weight 1.0 in the `bm25()` call.

### CPU vector path (Core, verified)
- **Idiot:** the normal-processor search.
- **Dot-connector:** below a thousand vectors, where SIMD is faster than GPU setup, and at any size under the Efficiency or Balanced profile or without a GPU.
- **Expert:** `vDSP_mmul` above the batch threshold, `vDSP_dotpr` per vector below it.

### Document-length normalization (Core, verified)
- **Idiot:** long cards don't win just for being long.
- **Dot-connector:** a short spec row can beat a long chapter that mentions the term in passing.
- **Expert:** the b term in BM25.

### document_content table (Core, verified)
- **Idiot:** the whole document's text.
- **Dot-connector:** for direct extraction and rebuilding citations, which chunks alone can't do.
- **Expert:** persisted after extraction; read by direct-answer, citation and maintenance paths.

### document_meta table (Core, verified)
- **Idiot:** counts, dates, size, which library.
- **Dot-connector:** typed metadata needs exact access, not full-text tokenization.
- **Expert:** written with the document commit.

### document_pages table (Core, verified)
- **Idiot:** the word index per page.
- **Dot-connector:** page search, citation navigation and cross-reference repair need page granularity.
- **Expert:** FTS5; populated during extraction.

### documents table (Core, verified)
- **Idiot:** the word index of whole documents.
- **Dot-connector:** written early in extraction, before chunking; the source of the "searchable at document level but not chunk level" window.
- **Expert:** FTS5.

### documents_vocab (Support, verified)
- **Idiot:** the list of words this library actually uses.
- **Dot-connector:** query expansion from the corpus's own language beats a generic thesaurus.
- **Expert:** FTS5 vocabulary view; read by `ContainerVocabularyService` at Step 0.

### Exact vector scan (Core, verified)
- **Idiot:** check every pin.
- **Dot-connector:** no recall loss, no index maintenance, fast enough with mmap and SIMD or Metal at phone scale.
- **Expert:** the default dense operation before partial top-k.

### FTS column weight (Core, verified)
- **Idiot:** a multiplier per column.
- **Dot-connector:** matches in intentional fields count more than matches in prose.
- **Expert:** applied inside SQLite's ranking before results leave.

### FTS5 (Core, verified)
- **Idiot:** SQLite's built-in search engine.
- **Dot-connector:** substring `LIKE` is too slow and has no ranking; FTS5 has an inverted index, tokenization, corpus statistics.
- **Expert:** four virtual tables in the schema.

### GPU vector path (Conditional, verified)
- **Idiot:** the graphics-chip search.
- **Dot-connector:** at a thousand or more vectors, under the Performance or Full Power profile with Metal present, the mapped buffer goes to a kernel with no copy.
- **Expert:** `GPUComputeService.batchCosineSimilarityFlatBuffer`; threadgroup kernel at 1,000+ when safe, else SIMD kernel; the bank's "enabled execution profile" condition is right, as `useMetalForVectorOps`.

### HNSW (Dormant, in the Vectura adapter, which never compiles)
- **Idiot:** a shortcut index the app doesn't use.
- **Dot-connector:** approximate graphs trade recall for speed at scales this app doesn't reach.
- **Expert:** associated with `VecturaVectorDatabase`; not part of the default pipeline.

### Inverse document frequency (Core, verified)
- **Idiot:** rare words count more.
- **Dot-connector:** identifiers and technical terms discriminate better than words that appear everywhere.
- **Expert:** log((N − df + 0.5) / (df + 0.5) + 1) in the fallback; FTS5 computes its own.

### Inverted index (Core, verified)
- **Idiot:** a list from each word to the cards it's on.
- **Dot-connector:** jump straight to matches instead of scanning every card.
- **Expert:** built by FTS5 at ingestion.

### Memory mapping (Core, verified)
- **Idiot:** read the file as if it were memory, without copying it.
- **Dot-connector:** a big library stays searchable with low resident memory and no copy per query.
- **Expert:** on store load; pointers handed to CPU or GPU search.

### Metal buffer pool (Support, verified)
- **Idiot:** reuse GPU memory instead of allocating fresh every time.
- **Dot-connector:** allocation dominates short GPU operations.
- **Expert:** size-bucketed `MTLBuffer`s with tier limits; cleared on memory warnings (iOS).

### Metal residency set (Conditional, verified)
- **Idiot:** keep the hot GPU buffers pinned.
- **Dot-connector:** fewer page faults for persistent vector workloads.
- **Expert:** `createResidencySet` on supporting OS versions; `makeResident` and `evictFromResidency`.

### Nine-column chunks FTS schema (Core, verified)
- **Idiot:** the chunk table has nine columns and the weights line up with them.
- **Dot-connector:** column order is part of the scoring contract.
- **Expert:** a missing weight shifts every later one silently; covered by `HybridSearchServiceTests`.

### Partial top-k selection (Core, verified)
- **Idiot:** keep the best few while scanning; don't sort everything.
- **Dot-connector:** you want tens of hits, not an ordering of thousands.
- **Expert:** during dense search before `RetrievedChunk` construction.

### persistentJSON vector-store label (Historical, verified)
- **Idiot:** an old name that still works.
- **Dot-connector:** it now routes to the BNNS binary store; kept so existing libraries load.
- **Expert:** interpreted by `VectorStoreRouter` from `KnowledgeContainer`.

### Porter tokenizer (Core, verified) and Stemming (Core, verified)
- **Idiot:** "run" finds "running."
- **Dot-connector:** grammatical variants become one search term.
- **Expert:** `porter unicode61` on the FTS tables.

### Section-path boost (Core, verified) and Section-title boost (Core, verified)
- **Idiot:** headings count five or ten times more than body text.
- **Dot-connector:** headings are concise labels and answer navigation questions directly.
- **Expert:** weights 5.0 and 10.0 in the `bm25()` call.

### SQLite (Core, verified) and SQLiteFullTextService (Core, verified)
- **Idiot:** the database and the one object allowed to touch it.
- **Dot-connector:** one serialized owner prevents connection races and keeps schema and ranking policy in one place.
- **Expert:** an actor; 3,759 lines across 6 files at 5.9; opens on first use, not at launch.

### SQLite transaction (Core, verified)
- **Idiot:** all the rows go in together or not at all.
- **Dot-connector:** metadata, chunks, pages and structured rows must never be partially visible.
- **Expert:** wraps multi-row ingestion, deletion and migration.

### Term frequency (Core, verified)
- **Idiot:** how often the word appears on the card.
- **Dot-connector:** more is better, with diminishing returns so stuffing doesn't win.
- **Expert:** the k1-saturated term in BM25.

### UNINDEXED FTS column (Core, verified)
- **Idiot:** stored on the row but not searchable.
- **Dot-connector:** IDs and control fields travel with hits without polluting the vocabulary.
- **Expert:** weight 0 in `bm25()`.

### Vector metadata JSON (Core, verified)
- **Idiot:** the list saying which pin is which card.
- **Dot-connector:** the float array has no identity, page, text or deletion semantics on its own.
- **Expert:** written atomically with vectors and norms; loaded before results are materialised.

### VectorDatabase protocol (Core, verified)
- **Idiot:** the plug shape for pin stores.
- **Dot-connector:** store, load, search, delete, audit; lets the physical store change under a stable contract.
- **Expert:** `VectorDatabase.swift`, beneath the router, above BNNS.

### VectorStoreRouter (Core, verified)
- **Idiot:** picks the right pin store for the library.
- **Dot-connector:** one library, one store implementation, one live instance; the controlled switch point for migrations.
- **Expert:** consulted before persistence and every dense retrieval; compares an on-disk signature before reloading, so a check that finds nothing new costs almost nothing.

### VecturaVectorDatabase (Dormant, verified)
- **Idiot:** the alternative pin store some old libraries use.
- **Dot-connector:** kept for compatibility, not the architecture.
- **Expert:** it sits behind `#if canImport(VecturaKit)`, and VecturaKit is not a dependency of the app, so it never compiles. A library whose kind requests it gets the BNNS store (`VectorStoreRouter.swift:196`, `:232`).

### Virtual table (Core, verified)
- **Idiot:** a table whose insides are run by a plugin.
- **Dot-connector:** FTS5 exposes search and ranking through SQL while keeping its own index.
- **Expert:** `documents`, `chunks`, `document_pages`, `documents_vocab`.

### Write-ahead logging (Core, verified)
- **Idiot:** write changes to a log first, merge later.
- **Dot-connector:** readers keep reading while ingestion writes; better crash recovery.
- **Expert:** `journal_mode=WAL` at open.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the threadgroup kernel, Expert.** as `useMetalForVectorOps`. Until 2026-09-29 this line called it wrong and named `batchCosineSimilarity`, which the search does not call.
- **2026-12-24, the ladder, Average Joe.** the GPU profile is Performance or Maximum, and a Metal device exists, the mapped buffer is handed to a small Metal program with no copy. Otherwise it's the CPU with Accelerate, which is what Efficiency and the default, Balanced, always get. That's the entire honest GPU story for search. The user's GPU profile setting does decide this, and other things too; until 2026-09-29 this paragraph said it did not, and that the GPU came in only here, for one job. **Corrected 2026-12-24:** the profile is called the Compute Profile since 5.8, and its top setting, which was Maximum, is Full Power.
- **2026-12-24, the ladder, Expert.** (the Performance or Maximum profile with no CPU-only background ingestion running; a Metal device and command queue) **Corrected 2026-12-24:** the profile is called the Compute Profile since 5.8, and its top setting, which was Maximum, is Full Power.
- **2026-12-24, the ladder, Expert's expert.** Until 2026-09-29 this paragraph called the caveat wrong, although the switch has been in `BNNSVectorDatabase.search` since `fcb61d2` (2026-07-15), before this module was written.
- **2026-12-24, the ladder, Expert's expert.** The `Vectura` adapter and its HNSW are kept only for libraries configured that way; they are not the default and not maintained as the architecture.
- **2026-12-24, the 1,000-vector switch, Expert.** are `useMetalForVectorOps` (the Performance or Maximum profile) and `isGPUAvailable`. Until 2026-09-29 this line said the profile is not consulted.
- **2026-12-24, HNSW, heading.** ### HNSW (Historical, verified only in the Vectura adapter)
- **2026-12-24, the mapped buffer, Dot-connector.** under the Performance or Maximum profile with Metal present
- **2026-12-24, SQLiteFullTextService, Expert.** 3,759 lines across 6 files after the 2026-11-05 split; **Corrected 2026-12-24:** the count is the same.
- **2026-12-24, VectorStoreRouter, Expert.** which is what made the idle churn cheap. **Corrected 2026-12-24:** the wording only.
- **2026-12-24, the storage protocol, Expert.** - **Expert:** `VectorDatabase.swift`, beneath the router, above BNNS or Vectura.
- **2026-12-24, VecturaVectorDatabase, heading.** ### VecturaVectorDatabase (Conditional, verified)
- **2026-12-24, VecturaVectorDatabase, Expert.** - **Expert:** selected only when the library's vector kind requests it. **Corrected 2026-10-20:** it never compiles: it sits behind `#if canImport(VecturaKit)`, VecturaKit is not a dependency of the app, and a library whose kind requests it falls back to the BNNS store. Read it as Dormant (`VectorStoreRouter.swift:167-172`).
# Module 07. Query understanding, intent, and execution planning

Forty-five concepts. Understanding the question before searching: what kind of answer is wanted, how hard it is, and what plan to run.

## The ladder

**Like you're five.** Before the librarian goes looking, she reads your question twice and asks herself: does this person want one fact, or the whole story? Is this easy or hard? Then she decides how much running around to do.

**Like an idiot.** The app profiles your question before it searches. Lookup, table lookup, procedure, comparison, summary, investigation, computation, findings: each wants different evidence and a different-shaped answer. It rates complexity, and may clean up an unclear question. An on-device planning call suggests search phrasings and says whether your documents are needed at all. Your mode decides whether this is a one-pass job or a loop. All of that gets resolved once, up front, into a plan.

**Like less of an idiot.** Two objects matter. `QueryProfile` describes the question: word count, entities, answer intent, search intent, routing class, complexity. `QueryExecutionPlan` says what the engine will do about it: direct or decomposed, tools or not, escalate to agentic or not, which response strategy. The runtime coordinator resolves both plus quality mode, PCC eligibility and adaptive configuration before any search runs. A run becomes agentic in two ways: the mode is Deep Think or Maximum, or you pressed Go Deeper, which keeps the chat's mode. The code has a third, planner escalation, and it needs an answer writer other than Apple's model, which this build doesn't have.

**Average Joe.** Why rewrite the question? Users type short, vague, conversational questions ("what about the other one?") and the index was built from long, specific text. A standalone rewrite resolves the pronouns from conversation memory. HyDE is a technique where the model writes a plausible answer passage and the app searches with that, because passages land near passages on the map and questions don't. It's in the code and runs in no mode, because an invented passage can spoil an exact lookup. Corpus vocabulary expansion uses words that actually exist in your library instead of a generic thesaurus that would drag in unrelated meanings.

**Dot-connector.** Two things people conflate. Query complexity (trivial, standard, complex, agentic) is about how much work is justified; answer intent is about the shape of the result. A trivial lookup and a trivial summary get different packing. Also: "touchy" is decided here in policy terms but consumed in module 12, where it raises the retrieval-confidence bar from 0.40 to 0.55. And the semantic query cache lives in module 05's territory but is checked here, before embedding, keyed on the normalized question. An exact hit reuses the passages as well as the vector, so it skips the rewrite, the embedding and the search.

**Expert.** `QueryRuntimeCoordinator.resolveContext` is the first call in `queryInternal`: reads `SettingsStore` (summaries, HyDE, rewriting, compression flags), resolves `RAGQualityMode`, computes `QueryExecutionPath` (`.agentic`, `.forcedAgentic`, `.plannerEscalated`, `.standard`), builds `AdaptivePipelineConfig` (through 5.9 it also checked a PCC cooldown that nothing ever set, removed for 5.9.1). `QueryProfileService` builds the profile; `QueryComplexityAnalyzer` scores length, conjunctions, comparisons, reasoning markers, entities and intent; `QueryEnhancementService` classifies intent and expands; `QueryRewriterService` rewrites standalone; `HyDEService` generates the hypothetical only in Standard's pipeline and only when `usesHyDE` is true, which it isn't in Standard, so it never runs; `ContainerVocabularyService` reads `documents_vocab`; `QueryRouterService` decides overview versus detail and hands overview to `RAPTORSummaryRouter`; `SpecificationExtractor` pulls the primary entity and descriptive keywords for spec-heavy questions. `[evidence_level: code_verified, confidence: exact, evidence_source: QueryRuntimeCoordinator.swift:25-34, 212-228; corrected 2026-09-29 from AgenticDecision, a name no commit on main declares]`

**Expert's expert.** In Standard two model steps can come before retrieval: the planning call every question gets, with a set of rules as its fallback, and the rewrite. The rewrite can mislead, because one that drops a qualifier retrieves the wrong thing confidently. So it keeps a lookup literal, it calls the model only for a question the ambiguity check flags (a follow-up with conversation behind it, or a pronoun), and the original message is never replaced in the conversation, only the search string. Deep Think and Maximum add more planning calls and the search phrasings. "Subquestion" is the one concept in the whole bank whose name does not appear as an identifier in code; the behavior exists inside the orchestrator's decomposition under other names.

## Every concept

### Agentic query (Conditional, verified)
- **Idiot:** a question that takes several rounds of looking and thinking.
- **Dot-connector:** discovery, gap assessment, reformulation and synthesis that can't be planned in one shot.
- **Expert:** routed into `AgenticOrchestrator` after the coordinator resolves the plan; module 11.

### Answer intent (Core, verified)
- **Idiot:** what shape of answer you want.
- **Dot-connector:** lookup, table lookup, procedure, comparison, summary, investigation, computation, findings; it steers boosts, expansion, extraction, packing, prompting and verification.
- **Expert:** inferred by `QueryEnhancementService`; represented in `StructuredAnswer`.

### Compare intent (Core, verified)
- **Idiot:** "which is better, A or B?"
- **Dot-connector:** needs balanced evidence for each side and explicit dimensions, not one top passage.
- **Expert:** drives decomposition, source diversity, packing, and the comparison structured type.

### Complex query (Conditional, verified)
- **Idiot:** a big question.
- **Dot-connector:** more candidates and context; may be decomposed or escalated.
- **Expert:** `QueryComplexityAnalyzer`.

### Compute intent (Conditional, verified)
- **Idiot:** "add these up for me."
- **Dot-connector:** retrieve exact operands, keep units, and mark the calculation as derived, not sourced.
- **Expert:** explicit in the structured answer contract.

### Constrained-synthesis prompt mode (Core, verified)
- **Idiot:** write it in your own words, but every sentence must point at a source.
- **Dot-connector:** procedures, comparisons and explanations need composition, still bounded by retrieved context.
- **Expert:** the prompt compiler, after packing and before structured generation.

### Container vocabulary expansion (Conditional, verified)
- **Idiot:** use the library's own words to widen the search.
- **Dot-connector:** corpus-native terms are safer than a generic thesaurus.
- **Expert:** `ContainerVocabularyService` over `documents_vocab`, Step 0 and enhancement.

### Cross-reference query (Conditional, verified)
- **Idiot:** the answer is on the page the first page points to.
- **Dot-connector:** manuals answer with "see page X"; the graph follows the arrow.
- **Expert:** graph or page repair after the first candidates expose the reference; `EvidenceScoringPolicyService`, `GraphIndexService`.

### Decomposed execution (Conditional, verified)
- **Idiot:** split the big question into small ones.
- **Dot-connector:** one embedding for a multi-clause question averages away parts and retrieves half an answer.
- **Expert:** `QueryExecutionPlannerService` plus the orchestrator; sub-answers accumulate before synthesis.

### Descriptive keyword (Core, verified)
- **Idiot:** the word that says which property you want: "capacity," "dosage."
- **Dot-connector:** the entity says which thing; the descriptive keyword says which attribute.
- **Expert:** `SpecificationExtractor` scoring of lexical hits, table keys and extraction candidates.

### Direct execution (Core, verified)
- **Idiot:** one question, one pass.
- **Dot-connector:** minimum latency when decomposition isn't needed.
- **Expert:** the default plan; stays Standard unless mode or policy says otherwise.

### Direct-extraction prompt mode (Conditional, verified)
- **Idiot:** copy the answer out, don't rephrase it.
- **Dot-connector:** for lookup-style questions where rules couldn't decide, minimize paraphrase.
- **Expert:** the prompt compiler, for extractive-first intents.

### Entity extraction from query (Core, verified)
- **Idiot:** notice the names and numbers in your question.
- **Dot-connector:** the primary entity decides which record you mean.
- **Expert:** `QueryEnhancementService` and `SpecificationExtractor` before search.

### Findings intent (Conditional, verified)
- **Idiot:** "what did the studies find?"
- **Dot-connector:** research aggregation with attribution, not a topical answer.
- **Expert:** influences planning, source-only verification and structured output.

### Forced agentic execution (Conditional, verified as `.forcedAgentic`)
- **Idiot:** you pressed Go Deeper.
- **Dot-connector:** user-requested extra search and reasoning even after the planner chose Standard.
- **Expert:** overrides at `QueryRuntimeCoordinator` resolution. It keeps the chat's mode, so from Standard the orchestrator runs with mode Standard, the device's configuration and no Deep Think Self-RAG check (`RAGService+QueryPipeline.swift`, `AgenticOrchestrator.swift:41-49`).

### GroundedAnswerPolicy (Historical, removed in 5.7: nothing referenced it)
- **Idiot:** the rule for how careful the answer has to be.
- **Dot-connector:** deterministic extraction, direct-extraction prompt, constrained synthesis, source-only verification; exact lookups don't get needlessly generated.
- **Expert:** resolved after intent classification, before extraction or generation.

### HyDE (Dormant, verified) and Hypothetical document (Dormant, verified)
- **Idiot:** write a fake answer, search with it, throw it away.
- **Dot-connector:** a passage lands near passages; a short question doesn't. The hypothetical is a probe, never evidence.
- **Expert:** `HyDEService`, called only from Standard's pipeline and behind `usesHyDE`, which is false for Standard. Deep Think and Maximum leave for their own path before that step (`RAGService+QueryPipeline.swift:264`).

### Investigate intent (Conditional, verified)
- **Idiot:** "dig into this."
- **Dot-connector:** multiple threads and relationships; raises complexity and may trigger the loop.
- **Expert:** enhancement plus the planner.

### Keyword search intent (Core, verified)
- **Idiot:** you typed a part number.
- **Dot-connector:** exact terms matter; lexical candidates and lower extraction thresholds get more weight.
- **Expert:** `QueryProfileService` and `RetrievalPolicyService`.

### Lookup intent (Core, verified)
- **Idiot:** "what's the torque spec?"
- **Dot-connector:** precision, exact identifiers, structured extraction, low tolerance for synthesis.
- **Expert:** routes preferentially through deterministic or extractive paths.

### Overview query (Conditional, verified)
- **Idiot:** "what's this document about?"
- **Dot-connector:** summary chunks represent whole-document themes better than incidental detail.
- **Expert:** `QueryRouterService` to `RAPTORSummaryRouter`.

### Planner escalation (Dormant, verified as `.plannerEscalated`)
- **Idiot:** the app decided your easy setting wasn't enough.
- **Dot-connector:** complexity, not the mode label, controls the work; the third agentic path.
- **Expert:** it requires `!isAppleFMService`, and no other model writes answers in this build (`QueryRuntimeCoordinator.swift:211`).

### Primary entity (Core, verified)
- **Idiot:** the main thing your question is about.
- **Dot-connector:** "A100" beats a similar spec for a similar product; used as an override in extraction.
- **Expert:** `SpecificationExtractor`.

### Procedure intent (Core, verified)
- **Idiot:** "how do I do this, step by step?"
- **Dot-connector:** needs neighbors in order; raises sibling and parent expansion; packs in sequence.
- **Expert:** enhancement plus `RetrievalPolicyService`.

### Query complexity (Core, verified)
- **Idiot:** easy, normal, hard, or "this needs the loop."
- **Dot-connector:** trivial, standard, complex, agentic, from length, conjunctions, comparisons, reasoning markers, entities and intent.
- **Expert:** `QueryComplexityAnalyzer` before adaptive configuration and path selection.

### Query decomposition (Conditional, verified)
- **Idiot:** break it into pieces.
- **Dot-connector:** separate probes reduce averaging and make missing coverage visible.
- **Expert:** in the orchestrator and the planner before iterative retrieval; feeds the FactBank.

### Query expansion (Conditional, verified)
- **Idiot:** add synonyms and related words.
- **Dot-connector:** the document may use a term you don't know or an acronym you spelled out.
- **Expert:** `QueryEnhancementService` after profile and rewrite; extra lexical or semantic searches before fusion.

### Query normalization (Core, verified)
- **Idiot:** tidy up spaces, punctuation and case.
- **Dot-connector:** stable comparison for the cache and the heuristics.
- **Expert:** immediately after submission in `QueryProfileService` and `RAGService`.

### Query rewriting (Conditional, verified)
- **Idiot:** rephrase the question so a search engine likes it.
- **Dot-connector:** conversational phrasing lowers both lexical and dense quality; the rewrite is a generative step and can drop a qualifier.
- **Expert:** `QueryRewriterService` after profiling and conversation context, before embedding. A lookup is kept literal, and the model is called only when `detectAmbiguity` flags the question (`RAGService+QueryPreparation.swift`).

### Query variation (Conditional, verified)
- **Idiot:** try asking it a different way.
- **Dot-connector:** issued after weak or repetitive retrieval in the loop.
- **Expert:** orchestrator plus `RetrievalPolicyService` after evidence assessment finds a gap.

### QueryExecutionPlan (Core, verified)
- **Idiot:** the decision about what to do.
- **Dot-connector:** direct or decomposed, tools, escalation, response strategy. The profile describes; the plan acts.
- **Expert:** `QueryExecutionPlannerService`, before Standard or agentic execution begins.

### QueryProfile (Core, verified)
- **Idiot:** everything the app figured out about your question.
- **Dot-connector:** one coherent interpretation consumed everywhere instead of independent reclassification.
- **Expert:** `QueryProfileService`; consumed by retrieval, packing, extraction and orchestration policy.

### Response strategy (Core, verified)
- **Idiot:** how the answer will be produced.
- **Dot-connector:** deterministic extraction, constrained synthesis, extractive summarization, agentic synthesis; falls back when a path lacks confidence.
- **Expert:** the planner.

### Routing classification (Core, verified)
- **Idiot:** direct, cross-topic, overview.
- **Dot-connector:** search architecture responds to the shape of the need, not just the words.
- **Expert:** `QueryRouterService` into `QueryProfile`; consumed by parent expansion and planning.

### Search intent (Core, verified) and Semantic search intent (Core, verified)
- **Idiot:** should the app match words or meaning?
- **Dot-connector:** a model number leans lexical; a paraphrased concept leans dense; hybrid always keeps both.
- **Expert:** `QueryProfileService`; changes weights, routes and thresholds.

### Specification-heavy query (Conditional, verified)
- **Idiot:** you want an exact number or code.
- **Dot-connector:** structured and numeric boosts, stricter unit verification, spec sniper, corrective retrieval.
- **Expert:** `SpecificationExtractor` and `EvidenceScoringPolicyService`.

### Standalone rewrite (Conditional, verified)
- **Idiot:** "it" becomes "the A100 camera head."
- **Dot-connector:** retrieval can't see the conversation unless it's folded into the query; the original message is kept.
- **Expert:** `QueryRewriterService` with `ConversationMemoryService`.

### State-lookup query (Conditional, verified)
- **Idiot:** "what does the flashing orange light mean?"
- **Dot-connector:** the answer is a pairing of state and meaning; generic similarity picks the wrong row.
- **Expert:** `EvidenceScoringPolicyService` color/state anchors.

### Subquestion (Conditional, behaviour verified, identifier not)
- **Idiot:** one small piece of a big question.
- **Dot-connector:** coverage and stopping measured per requirement, not by answer length.
- **Expert:** decomposition in `AgenticOrchestrator` and `AgenticPolicyService`; the only bank concept with no matching identifier name.

### Summarize intent (Core, verified)
- **Idiot:** "give me the gist."
- **Dot-connector:** coverage and low redundancy over one strong hit; can route to summary chunks or extractive sentences.
- **Expert:** `QueryRouterService` and `ExtractiveSummarizationService`.

### Table-lookup intent (Core, verified)
- **Idiot:** the answer is in a cell.
- **Dot-connector:** flattened prose finds the right table and the wrong cell; structured lookup keeps the relationship.
- **Expert:** `SpecificationExtractor` structured-row path before generative fallback.

### Touchy query (Core, verified)
- **Idiot:** medical, legal, money, safety, dosage.
- **Dot-connector:** a wrong critical number costs more than a missing adjective; thresholds go up.
- **Expert:** categories medical, legal, financial, safety, dosage, drug, medication; tau rises to 0.55; strict adds regulatory and compliance.

### Trivial query (Core, verified)
- **Idiot:** an easy one.
- **Dot-connector:** smaller candidate set, skip HyDE and iteration; expensive stages on easy lookups add latency for nothing.
- **Expert:** `QueryComplexityAnalyzer` plus `AdaptivePipelineOptimizer` minimum configuration.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, second rung.** decides whether this is a one-pass job or a loop, may clean up your question, may expand it with the library's own vocabulary, and may write an imaginary answer just to search with.
- **2026-12-24, the ladder, third rung.** There are exactly three ways a run becomes agentic: the mode is Deep Think or Maximum, the user pressed Go Deeper, or the planner escalated a Standard query. A `GroundedAnswerPolicy` then decides whether the answer should be extracted by rules, extracted by a tightly constrained prompt, or synthesised with citations. `GroundedAnswerPolicy` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, the ladder, Average Joe.** HyDE has the model write a plausible answer passage and searches with that, because passages land near passages on the map and questions don't; it's off in Standard on purpose, because a hypothetical can poison exact lookups. Corpus vocabulary expansion
- **2026-12-24, the ladder, Dot-connector.** is checked here, before embedding, keyed on the normalised question.
- **2026-12-24, the ladder, Expert, HyDE.** `HyDEService` generates the hypothetical only when `usesHyDE` is true (false in Standard);
- **2026-12-24, the ladder, Expert, GroundedAnswerPolicy.** ; `GroundedAnswerPolicy` picks deterministic extraction, direct-extraction prompting, constrained synthesis or source-only verification (removed in 5.7 on 2026-10-20: nothing referenced it).
- **2026-12-24, the ladder, Expert's expert.** **Expert's expert.** The rewrite and HyDE are the two generative steps before retrieval, and they can both mislead: a rewrite that drops a qualifier retrieves the wrong thing confidently. That is why the original user message is never replaced in the conversation, only the effective search string. The planner-escalation path is also the one most likely to surprise a user who chose Standard, because it changes the run from one pass to a loop without a mode change on screen; the diagnostics record it as `plannerEscalated`. And "Subquestion" is the one concept in the whole bank whose name does not appear as an identifier in code; the behaviour exists inside the orchestrator's decomposition under other names.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** three statements in the ladder above do not hold for the current code. Planner escalation needs the answer writer not to be Apple's model, and no other model writes answers in this build (without Apple Intelligence a stand-in that only throws takes its place), so in practice a run becomes agentic only by the mode or by Go Deeper, and the escalation that would "surprise a user who chose Standard" does not happen. Go Deeper keeps the chat's mode, so from Standard it runs the orchestrator with mode Standard. HyDE runs in no user-selectable mode: its only construction is in Standard's pipeline behind `usesHyDE`, which is false for Standard, and Deep Think and Maximum leave for the agentic path before that step and embed without it. So, besides the on-device planning call every question gets (a guided generation that proposes search phrasings and sub-questions and says whether documents are needed, with a heuristic plan as its fallback), the rewrite is the only generative step before retrieval in Standard, and Deep Think and Maximum's are more planning calls and the search phrasings. The rewrite itself is on by default but keeps a lookup literal, and it calls the model only for a question the ambiguity check flags, a follow-up with conversation behind it or a pronoun. And an exact cache hit reuses the cached passages as well as the vector, so it skips rewriting, expansion, embedding and the hybrid search, not only the embedding. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/QueryRuntimeCoordinator.swift:202-229, OpenIntelligence/Services/Query/Analysis/QueryExecutionPlannerService.swift:75-103 and :355-455, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryPipeline.swift:162, RAGService.swift:1020-1044, RAGService+QueryPipeline.swift:33, RAGService+QueryPreparation.swift:609-656, RAGService+ToolHandler.swift:207-210, RAGService+QueryPreparation.swift:292-293, :200-214, RAGService+QueryPreparation.swift:308, RAGService+QueryPreparation.swift:436, RAGService+QueryPreparation.swift:692, RAGService+QueryPipeline.swift:368-379, OpenIntelligence/Core/Models/RAGQualityMode.swift:189-195, OpenIntelligence/Services/Query/Rewriting/QueryRewriterService.swift:83-100, OpenIntelligence/Services/Agentic/AgenticOrchestrator+Retrieval.swift:785-929]`
- **2026-12-24, constrained synthesis, Expert.** - **Expert:** `GroundedAnswerPolicy` after packing, before structured generation. `GroundedAnswerPolicy` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, direct extraction, Expert.** - **Expert:** `GroundedAnswerPolicy` and the prompt compiler for extractive-first intents. `GroundedAnswerPolicy` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, Go Deeper, Expert.** - **Expert:** overrides at `QueryRuntimeCoordinator` resolution. **Corrected 2026-10-20:** it keeps the chat's mode, so from Standard the orchestrator runs with mode Standard, the device's configuration and no Deep Think Self-RAG check (`RAGService+QueryPipeline.swift:33`, `AgenticOrchestrator.swift:41-49`).
- **2026-12-24, GroundedAnswerPolicy, heading.** ### GroundedAnswerPolicy (Core, verified; removed in 5.7 on 2026-10-20: nothing referenced it)
- **2026-12-24, HyDE, heading.** ### HyDE (Conditional, verified) and Hypothetical document (Conditional, verified)
- **2026-12-24, HyDE, Expert.** - **Expert:** `HyDEService`; `usesHyDE` is false in Standard "to prevent hypothetical hallucinations from poisoning exact lookups." **Corrected 2026-10-20:** and Deep Think and Maximum embed without it, so no user-selectable mode runs HyDE. Read it as Dormant (`RAGService+QueryPreparation.swift:609-656`, `RAGService+ToolHandler.swift:207-210`).
- **2026-12-24, Planner escalation, heading.** ### Planner escalation (Conditional, verified as `.plannerEscalated`)
- **2026-12-24, Planner escalation, Expert.** - **Expert:** resolved by the coordinator before retrieval; recorded in diagnostics. **Corrected 2026-10-20:** it requires `!isAppleFMService`, and no other model writes answers (without Apple Intelligence a stand-in that only throws takes its place), so read it as Dormant (`QueryRuntimeCoordinator.swift:211`, `RAGService+QueryPipeline.swift:162`, `RAGService.swift:1020-1044`).
- **2026-12-24, Query rewriting, Expert.** - **Expert:** `QueryRewriterService` after profiling and conversation context, before embedding. **Corrected 2026-10-20:** a lookup is kept literal, and the model is called only when `detectAmbiguity` flags the question (`RAGService+QueryPreparation.swift:292-293`, `QueryRewriterService.swift:83-100`).
- **2026-12-24, response strategy, Expert.** - **Expert:** `GroundedAnswerPolicy` and the planner. `GroundedAnswerPolicy` was removed in 5.7 on 2026-10-20: nothing referenced it.
# Module 08. Retrieval, fusion, reranking, and evidence expansion

Sixty concepts. Finding the evidence: two searches in parallel, one merged ranking, a second opinion from a cross-encoder, then diversity and neighbors.

## The ladder

**Like you're five.** Two helpers run off at the same time. One looks for your exact words. The other looks at the meaning map. They come back with two piles, which get shuffled into one. Then a slow, careful reader goes through the top of the pile with your question in one hand and each card in the other, and reorders them. Then the librarian throws out the cards that don't fit, spreads out the ones that all say the same thing, and grabs the card before and after each good one.

**Like an idiot.** Vector search and keyword search fail differently, so both run and their results are merged by rank position. A cross-encoder then rescores the short list by reading question and passage together, which is much more accurate and much too slow for the whole library. Chunks under a similarity floor are dropped. A diversity step stops five copies of the same paragraph from crowding out a second document. Neighbors and parent sections get pulled in. If the result is weak, a corrective search looks specifically for the shape of evidence the question needs: a table row, a number, a referenced page.

**Like less of an idiot.** Reciprocal rank fusion gives each chunk points for its rank in each list (1 over k plus rank, k = 60), weighted 0.50 for the vector list and 0.50 for keywords in a default library (the question's intent moves each weight, within 0.35 to 0.65), and needs no score calibration because the two arms produce scores on different scales. Keyword-only hits that fell below the cut are re-attached, so an exact part number is never buried by paraphrase. The cross-encoder is a Core ML model of 149 million parameters, IBM's Granite reranker, reading question and passage together, up to 512 tokens a pair. Maximal marginal relevance trades a little relevance for coverage. Parent-document retrieval restores the paragraph around a precise hit and deduplicates by token overlap. For spec questions, a "sniper" path scores chunks that jointly match several concepts and contain numeric or key-value signals, then a deterministic extractor tries structured rows, then patterns, before any model is asked.

**Average Joe.** The numbers for a Standard query: 30 is the target, more in a library of 500 passages or more; the vector side gathers 180 and the keyword side up to 60; fusion merges; up to 90 are reranked; the floor at 0.28 and the diversity step cut from there. Deep Think starts at 35 with a 0.25 floor; Maximum at 50 with 0.20. A lower floor means "gather more, let later stages sort it out." The diversity setting, λ, is the library's in every mode: 0.6 by default, at least 0.85 for a procedure. Why does the cross-encoder only see the shortlist? Because it can't precompute anything; every pair is a fresh inference.

**Dot-connector.** Recall first, precision second, and never the other way around: a reranker can only reorder what it received, so the first stage must be broad enough to contain the answer. That single sentence explains why top-K is multiplied by three before rerank, why the floor is dynamic rather than fixed, why there's an acceptance override, why lexical survivors exist, and why a retrieval cascade re-runs wider with more lexical weight when the first pass is weak. Also note the hardware: the vector arm is module 06's CPU-or-Metal scan; the reranker is Core ML, planned almost entirely onto the Neural Engine; the MMR pairwise matrix goes to Metal above 50 candidates when the profile allows.

**Expert.** `HybridSearchService.searchWithFTS5` launches vector and FTS arms with `async let`; it's called with K×3 (90), and at that size vector top-K is twice it (180; three times it at 50 or under), FTS up to 60 and structured rows up to 36. RRF k 60; first-pass weights start from the library's `RetrievalConfig` (0.50/0.50 by default), move by the intent delta and are clamped to 0.35..0.65 (keyword questions 0.45/0.55, conceptual 0.60/0.40), the cascade and the low-similarity keyword retry lean lexical (the retry runs vector 0.3, keyword 0.7), and the initializer's 0.7/0.3 default is used only by tests; fusion runs off the main thread on a snapshot; deterministic tie-break by document name, place and document ID because `sort` is not stable and equal scores are routine. Lexical survivors up to max(4, a sixth of that 90), so 15. Keyword-match boost ≤ 0.20 at 0.05 per weighted match, shrinking as more candidates hold the word and reaching zero at 50% of them. Section title and path boosts. `RAGEngine.rerankWithCrossEncoder` on granite-embedding-reranker-english-r2 (provenance in `THIRD_PARTY_NOTICES.md`), pairs encoded to 256 or 512 tokens, whichever function holds the pair, 2 to 4 at a time, called with K×3 and trimmed to K×3. How many candidates it reads follows the Compute Profile: up to 250 in Efficiency and Balanced, 325 in Performance, 400 in Full Power. Its raw scores are scaled to 0.10 to 0.90, so they're good for order within one question and nothing else. A CPU form is ready seconds after launch and the Neural Engine form takes over behind it (5.9). `RetrievalPolicyService` computes the dynamic threshold (mode floor adjusted by count, top score, spread, intent, vocabulary mismatch) and the acceptance override; `RAGEngine.filterBySimilarity` applies the floor, `RAGService.ensureDocumentCoverage` a multi-document guarantee, and `RAGEngine.applyMMR` MMR with the library's lambda (matrix on Metal above 50 candidates with Metal vector ops enabled and a GPU present). `ParentDocumentService` expands parents and siblings with Jaccard dedup above 80%. `GraphIndexService` BFS over typed edges with hop and budget limits. `EvidenceScoringPolicyService` holds the spec sniper, state-anchor adjustment, specification boost and corrective retrieval. `SpecificationExtractor` tries explicit state structures, structured table rows, then pattern-based extraction, with extraction confidence and entity-aware disambiguation, before generation. `[evidence_level: code_verified, confidence: exact, evidence_source: HybridSearchService.swift:1209-1245; corrected 2026-09-28 from hybridSearch, a name no commit on main declares]` `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryRetrieval.swift:865-868, 1374, 942-948, RAGEngine.swift:131, 155-160, 428; corrected 2026-09-29 from filterAndDiversify, a name no commit on main declares]` `[evidence_level: code_verified, confidence: exact, evidence_source: HybridSearchService.swift:311-314, 1231-1244, 1328-1334; QueryProfileService.swift:39-52; QueryEnhancementService.swift:37-50; KnowledgeContainer.swift:266-273; RetrievalPolicyService.swift:119-130; RAGService+QueryPreparation.swift:871-873, RAGService+QueryRetrieval.swift:738-742; corrected 2026-09-29 from "weights 0.7/0.3"]`

**Expert's expert.** Repeatability took work. Through 5.6 two runs of one build could return different chunk IDs for one question. One tie at a top-N cutoff cascades: it changes which candidates survive, which changes rerank input, which changes the answer. 5.7 gave every score sort the same tie-break, and 5.8 made Deep Think and Maximum gather the same passages for the same question. The model's wording still varies, so run one build twice before you call a difference between two builds real. The fusion-stage regression in the ledger is the other lesson: on one fixture set, fusing a weak dense arm with a stronger lexical arm scored worse than BM25 alone, which is why the weights are measured, not assumed. Two bank corrections: the reranker the bank names, TinyBERT, was replaced by IBM's Granite reranker in 5.8, and the "neural start/end span model" and the heuristic scorer beside it were removed in 5.7, so "extractive QA" now means `SpecificationExtractor`.

## Every concept

### Acceptance override (Core, verified as an audit flag)
- **Idiot:** let the best card through even if its score is technically low.
- **Dot-connector:** relative rank, margin, breadth or extractive intent can justify evidence a rigid floor would discard.
- **Expert:** `RetrievalPolicyService` after the dynamic threshold, before the empty-retrieval fallback; surfaced as `acceptanceOverride` on the audit snapshot.

### Breadth-first search (Conditional, verified)
- **Idiot:** look at the neighbors first, then the neighbors' neighbors.
- **Dot-connector:** bounded, interpretable expansion around an anchor; no diving down one arbitrary link.
- **Expert:** `GraphIndexService` from top chunks, stopped by hop, score or budget.

### Candidate generation (Core, verified)
- **Idiot:** grab more cards than you'll keep.
- **Dot-connector:** rerank can't recover what was never retrieved.
- **Expert:** the hybrid entry; metrics in `RetrievalStageMetrics`.

### Corrective retrieval (Conditional, verified)
- **Idiot:** when the first search finds the topic but not the fact, search specifically for the fact's shape.
- **Dot-connector:** rescans for terms, structured data, numeric patterns or reference destinations before giving up or generating.
- **Expert:** `EvidenceScoringPolicyService` and `RAGService` after weak evidence assessment.

### Cross-encoder reranking (Core, verified)
- **Idiot:** the slow, careful reader.
- **Dot-connector:** joint encoding sees interactions bi-encoders can't; accurate on a shortlist, impossible on a corpus.
- **Expert:** `RAGEngine.rerankWithCrossEncoder`; Core ML, 2 to 4 pairs at a time. If the model can't load after three tries, a set of rules scores the passages instead.

### Cross-reference repair (Conditional, verified)
- **Idiot:** follow "see page 12" and fetch page 12.
- **Dot-connector:** the pointer chunk is not the answer and can be a false positive.
- **Expert:** `GraphIndexService` plus the scoring policy; after the first retrieval exposes the reference.

### Dense retrieval (Core, verified)
- **Idiot:** the meaning-map search.
- **Dot-connector:** paraphrase and synonyms with no word overlap.
- **Expert:** `BNNSVectorDatabase.search` inside `HybridSearchService`; module 06 for the CPU/GPU switch.

### Document-order restoration (Conditional, verified)
- **Idiot:** put the summary sentences back in the order they appeared.
- **Dot-connector:** rank order can reverse chronology.
- **Expert:** last step of `ExtractiveSummarizationService`.

### Dynamic similarity threshold (Core, verified)
- **Idiot:** the pass mark moves depending on the exam.
- **Dot-connector:** absolute cosine scores aren't calibrated across corpora; relative evidence can be useful even when every score is low.
- **Expert:** `RetrievalPolicyService` after initial candidates; inputs are count, top score, spread, intent, suspected vocabulary mismatch.

### Entity expansion (Conditional, through the model, not an index)
- **Idiot:** fetch every card that mentions the same name.
- **Dot-connector:** a concept discussed across sections without repeating the query phrase.
- **Expert:** in Deep Think and Maximum, a moderate or low pool asks the model to name up to 3 entities and searches for each. `EntityIndexService` is never filled (module 03).

### Entity-aware disambiguation (Core, verified)
- **Idiot:** prefer the card that actually names the thing you asked about.
- **Dot-connector:** stops a similar product's spec from winning over the named one.
- **Expert:** `SpecificationExtractor` after scoring, before ambiguity failure.

### Evidence assessment (Conditional, verified)
- **Idiot:** "do we have enough yet?"
- **Dot-connector:** coverage, relevance and gaps; the loop needs an evidence-based reason to continue.
- **Expert:** `IterativeRetrievalService` and the orchestrator after each pass.

### Explicit state-structure lookup (Conditional, verified)
- **Idiot:** the light-color table, read directly.
- **Dot-connector:** keeps the state and its meaning paired.
- **Expert:** an early branch in `SpecificationExtractor` for state queries.

### Extraction confidence (Core, verified)
- **Idiot:** how sure the copy-out is.
- **Dot-connector:** a deterministic extractor still has to abstain when several values are plausible.
- **Expert:** computed before returning a span; low or ambiguous escalates to the model.

### Extractive QA (Conditional, verified as the heuristic path)
- **Idiot:** copy the answer out instead of writing one.
- **Dot-connector:** the value must exist in the source, which kills a whole class of hallucination.
- **Expert:** `SpecificationExtractor`.

### Extractive summarization (Conditional, verified)
- **Idiot:** pick the best sentences rather than writing new ones.
- **Dot-connector:** traceable wording, less hallucination.
- **Expert:** segment, embed sentences, MMR, restore order.

### Fusion weight (Core, verified) and Fusion-stage regression (Support, documented)
- **Idiot:** how much each helper's pile counts, and the day it turned out one helper was dragging the other down.
- **Dot-connector:** 0.50 vector, 0.50 keyword in a default library, moved by the question's intent within 0.35 to 0.65; on one fixture set fusion scored below BM25 alone, which is why the mix is measured. The initializer's 0.7 and 0.3 are always overridden.
- **Expert:** `HybridSearchService`; sweep script `scripts/sweep_fusion_weight.py`; record in `Docs/EVALS.md` and the benchmark matrix.

### Graph edge (Conditional, verified), Graph hop (Conditional, verified), Graph index (Conditional, verified)
- **Idiot:** cards connected by string, and how many strings away.
- **Dot-connector:** typed edges (next, previous, sibling, reference, same section, shared entity) preserve why two things relate; hops bound the blast radius.
- **Expert:** `GraphIndexService`, built from chunk metadata, traversed after initial retrieval; hop counts considered by packing.

### Heuristic extractive QA (Historical, removed in 5.7)
- **Idiot:** a rule-based copy-out.
- **Dot-connector:** it scored keyword overlap, entity types, proximity, passage rank and question type.
- **Expert:** `ExtractiveQAService`, removed because nothing called it. `SpecificationExtractor` does the copying out now.

### Hybrid search (Core, verified)
- **Idiot:** both searches, then merge.
- **Dot-connector:** complementary failure modes; the main retrieval entry point.
- **Expert:** `HybridSearchService.searchWithFTS5`.

### Initial candidate breadth (Core, verified)
- **Idiot:** how many cards to grab first: 30, 35 or 50.
- **Dot-connector:** the reranker only improves what it sees.
- **Expert:** `RAGQualityMode.initialTopK`.

### Iterative retrieval (Conditional, verified)
- **Idiot:** search, look, search again.
- **Dot-connector:** the first search can reveal the terminology the second needs.
- **Expert:** `IterativeRetrievalService`; stops on quality, pass count or no improvement.

### Jaccard deduplication (Core, verified)
- **Idiot:** don't include a parent and child that are mostly the same text.
- **Dot-connector:** token-set overlap above 80% is redundant.
- **Expert:** `ParentDocumentService` during expansion merge.

### L0 chunk (Core, verified), L1 summary chunk (Conditional, verified), L2 and L3 abstraction levels (Future, reserved)
- **Idiot:** detail cards, one summary card per document, and two levels that don't exist yet.
- **Dot-connector:** L0 is evidence; L1 is routing; L2/L3 are enum names.
- **Expert:** `ChunkAbstractionLevel` on `DocumentChunk`.

### Lexical retrieval (Core, verified)
- **Idiot:** the exact-word search.
- **Dot-connector:** part numbers, standards, names, quotations, measurements.
- **Expert:** FTS5 through `SQLiteFullTextService`, in parallel with dense.

### Lexical survivor guarantee (Core, verified)
- **Idiot:** don't let paraphrase bury an exact match.
- **Dot-connector:** exact identifiers are often the answer.
- **Expert:** re-attach up to max(4, K/6) lexical-only hits below the top-K cut; `HybridSearchService.swift:379`.

### Maximal marginal relevance (Core, verified), MMR lambda (Core, verified), Redundancy penalty (Core, verified), Pairwise similarity matrix (Support, verified)
- **Idiot:** don't pick five cards that say the same thing; the dial says how much variety to insist on.
- **Dot-connector:** greedy selection: relevance minus the max similarity to anything already chosen; lower lambda means more variety; the matrix precomputes the similarities.
- **Expert:** `RAGEngine.applyMMR`; the library's λ, 0.6 by default, and at least 0.85 for a procedure in Standard; the passages' stored vectors are passed in, so no passage is embedded twice; the matrix is built on Metal above 50 candidates when the Compute Profile is Performance or Full Power and a GPU exists, else each similarity is computed on the CPU with vDSP as candidates are picked. `[evidence_level: code_verified, confidence: exact, evidence_source: v5.9.0 KnowledgeContainer.swift:250-302, RAGService+QueryRetrieval.swift:1018, RAGService+ToolHandler.swift:354]`

### Metadata boost (Core, verified)
- **Idiot:** extra credit for headings, names, tables, numbers.
- **Dot-connector:** a raw score can't see the evidence-quality signals ingestion attached.
- **Expert:** `HybridSearchService` and `EvidenceScoringPolicyService` after fusion.

### Minimum similarity (Core, verified)
- **Idiot:** the pass mark.
- **Dot-connector:** 0.28, 0.25, 0.20 by mode, then adjusted dynamically.
- **Expert:** `RAGQualityMode` plus `RetrievalPolicyService`.

### Multi-vector retrieval (Conditional, verified) and Supplementary vector search (Conditional, verified)
- **Idiot:** search with several pins, not one.
- **Dot-connector:** each phrasing of the question probes a different facet; the results merge and dedupe.
- **Expert:** Deep Think and Maximum search once per phrasing, up to 5: the first alone, then two at a time (5.8). Standard searches with the question itself and sends no expansions.

### Neural start/end span model (Historical, removed in 5.7)
- **Idiot:** a reader that stayed on the blueprint shelf.
- **Dot-connector:** it would have found exact answer spans. The placeholder returned nil.
- **Expert:** it was a template inside `ExtractiveQAService`, which is gone.

### Parallel retrieval arms (Core, verified)
- **Idiot:** both helpers run at once.
- **Dot-connector:** latency is the slower arm, not the sum.
- **Expert:** `async let` at the top of `searchWithFTS5` (`HybridSearchService.swift:1234-1240`).

### Parent-document retrieval (Core, verified) and Sibling expansion (Core, verified)
- **Idiot:** grab the paragraph around the hit, and the cards next door.
- **Dot-connector:** small chunks rank well but lose definitions, conditions and headings; procedures span boundaries.
- **Expert:** `ParentDocumentService` after rerank and MMR, capped by mode and budget, deduped by Jaccard.

### Pattern-based specification extraction (Core, verified)
- **Idiot:** regex for grades, sizes, codes, dates.
- **Dot-connector:** not every document has a clean table; exact-value answers need a deterministic fallback.
- **Expert:** `SpecificationExtractor` after structured lookups fail, before generation.

### RAPTOR-lite summary routing (Conditional, verified)
- **Idiot:** overview questions read the summaries.
- **Dot-connector:** whole-document questions are answered by representative summaries, not an incidental chunk.
- **Expert:** `RAPTORSummaryRouter` chosen by `QueryRouterService`.

### Reciprocal rank fusion (Core, verified) and RRF constant k (Core, verified)
- **Idiot:** points for being near the top of either pile.
- **Dot-connector:** ranks are comparable across arms; scores aren't. k smooths the top positions.
- **Expert:** sum over lists of 1/(k + rank), k exactly 60, each list weighted by the fusion weights (0.50/0.50 by default, 0.35 to 0.65 after the intent delta); `HybridSearchService` through `RAGEngine.reciprocalRankFusion`. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGEngine.swift:1003-1047; HybridSearchService.swift:311-314, 1328-1334; BNNSGraphService.swift@29ca8c8d:249-259; corrected 2026-09-29 from "weighted 0.7/0.3"]`

### Rerank batch size (Core, verified) and Rerank score (Core, verified) and Reranker tokenizer (Core, verified)
- **Idiot:** how many pairs the careful reader takes at once, the score it gives, and its own ruler.
- **Dot-connector:** 2 to 4 pairs at a time by device; the score reorders the fused list and means nothing across questions; the tokenizer has to be the reranker's own.
- **Expert:** `AdaptivePipelineOptimizer`/`DeviceCapabilityService`; score from `RAGEngine`; tokenizer bundle `reranker_tokenizer.bundle`.

### Retrieval cascade (Conditional, verified)
- **Idiot:** if the first search is thin, search wider with more weight on exact words.
- **Dot-connector:** weak retrieval may mean the mix was too semantic, not that evidence is absent.
- **Expert:** `RetrievalPolicyService` after first-stage metrics fail; `usedRetrievalCascade` on the audit.

### Sentence-level relevance (Conditional, verified)
- **Idiot:** score sentences, not just cards.
- **Dot-connector:** a relevant chunk still contains irrelevant sentences.
- **Expert:** query-versus-sentence cosine inside extractive summarization and context rescue.

### Spec sniper (Conditional, verified) and Specification boost (Conditional, verified) and Structured table lookup (Core, verified)
- **Idiot:** the sharpshooter for "what's the exact number."
- **Dot-connector:** chunks matching several query concepts with numeric, code or table signals are surfaced; then the table rows are read directly before any model is asked.
- **Expert:** `specTableSniper` in `RAGService`; boosts in `EvidenceScoringPolicyService`; row lookup in `SpecificationExtractor` against `chunk_table_rows`.

### Stable tie-break (Core, verified)
- **Idiot:** when scores tie, always break the tie the same way.
- **Dot-connector:** Swift's sort isn't stable; unstable order makes tests flaky and citations shift.
- **Expert:** by document name, the passage's place, then document ID, in every score sort since 5.7 (`HybridSearchService.byScoreThenId`, `stableTieBreakKey`); note the source comment that one tie at a cutoff cascades through rerank.

### State-anchor adjustment (Conditional, verified)
- **Idiot:** extra credit for "flashing" and "orange" when you asked about a flashing orange light.
- **Dot-connector:** matching "indicator" alone is not enough in a manual full of lights.
- **Expert:** `EvidenceScoringPolicyService` before extraction for state-lookup queries.

### Granite reranker (Core, verified provenance; the word bank calls it the TinyBERT reranker)
- **Idiot:** the specific careful reader the app ships.
- **Dot-connector:** small enough to score a shortlist on a phone, and IBM says its training data leaves MS MARCO out, which matters for commercial use.
- **Expert:** `ibm-granite/granite-embedding-reranker-english-r2` in `THIRD_PARTY_NOTICES.md`, 149 million parameters, Apache 2.0; `ReRankerModel.mlpackage`; loaded in the background at engine init, up to three tries a launch. TinyBERT (`cross-encoder/ms-marco-TinyBERT-L2-v2`) through 5.7.

### Top-k (Core, verified)
- **Idiot:** keep the best K.
- **Dot-connector:** different K at different stages trades recall against cost.
- **Expert:** applied at dense/lexical retrieval, after fusion, after rerank, and at packing.

### Vocabulary mismatch (Core, verified as policy)
- **Idiot:** lots of cards, all with low scores, bunched together.
- **Dot-connector:** specialized language makes absolute thresholds misleading; lower the floor selectively.
- **Expert:** inferred from top and average scores in `RetrievalPolicyService`.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, third rung.** The cross-encoder is a small Core ML model reading 512-token query-passage pairs. **Corrected 2026-12-24:** 5.8 replaced TinyBERT, which was much smaller.
- **2026-12-24, the ladder, Average Joe.** and diversity at λ 0.60 cut from there. Deep Think starts at 35 with a 0.25 floor and λ 0.55; Maximum at 50, 0.20, 0.50. Lower floor and lower lambda mean "gather more, spread wider, let later stages sort it out."
- **2026-12-24, the ladder, Average Joe, its note.** **Corrected 2026-10-20:** the per-mode λ 0.60, 0.55 and 0.50 are in `RAGQualityMode.mmrLambda`, which nothing reads. Both Standard and the agentic pipeline use the library's λ, 0.6 in a default library, raised to at least 0.85 for a procedure. The floors and the starting counts are the modes' own (`RAGService+QueryRetrieval.swift:931-947`, `RAGService+ToolHandler.swift:338`, `KnowledgeContainer.swift:266-273`). **Corrected 2026-12-24:** the per-mode numbers were deleted in 5.9.
- **2026-12-24, the ladder, Dot-connector.** the reranker is Core ML with all units permitted; **Corrected 2026-12-24:** 887 of 897 operations, measured on an M3 Pro on 2026-11-09 (`RAGEngine.swift:515-518`).
- **2026-12-24, the ladder, Expert, ties.** deterministic tie-break by chunk ID because **Corrected 2026-12-24:** (`HybridSearchService.byScoreThenId`)
- **2026-12-24, the ladder, Expert, the reranker.** `RAGEngine.rerankWithCrossEncoder` on granite-embedding-reranker-english-r2 since 5.8 (ms-marco-TinyBERT-L2-v2 through 5.7; provenance in `THIRD_PARTY_NOTICES.md`), pairs encoded to 256 or 512 tokens, whichever function holds the pair, concurrent prediction, `computeUnits = .all`, low-precision GPU accumulation allowed, called with K×3 and trimmed to K×3.
- **2026-12-24, the ladder, Expert, MMR.** and `RAGEngine.applyMMR` MMR with the mode lambda (matrix
- **2026-12-24, the ladder, Expert's expert.** **Expert's expert.** Retrieval is nondeterministic across runs of one build: two runs return different chunk IDs for one question, and the cause is upstream of tie-breaking (the trace and the benchmark ledger both record it). One tie at a top-N cutoff cascades: it changes which candidates survive, which changes rerank input, which changes the answer. Until that is found, no retrieval A/B on this app is trustworthy. **Corrected 2026-12-24:** (`Docs/USER_CHANGELOG.md`, 5.8; `Docs/RETRIEVAL_PIPELINE.md`, item 20)
- **2026-12-24, the ladder, Expert's expert, the bank corrections.** Two bank corrections: the reranker's architecture name, TinyBERT, is documented provenance, not a guess (the earlier trace called it unverified; it is in the notices file); and "neural start/end span model" is dormant, so "extractive QA" in shipping builds means the heuristic scorer.
- **2026-12-24, Cross-encoder reranking, Idiot.** - **Idiot:** the slow smart reader. **Corrected 2026-12-24:** the wording only.
- **2026-12-24, Cross-encoder reranking, Expert.** - **Expert:** `RAGEngine.rerankWithCrossEncoder`; Core ML, all units, concurrent pairs.
- **2026-12-24, Entity expansion, heading.** ### Entity expansion (Conditional, verified)
- **2026-12-24, Entity expansion, Expert.** - **Expert:** `EntityIndexService` during graph or agentic expansion.
- **2026-12-24, Extractive QA, Expert.** - **Expert:** `ExtractiveQAService` heuristic scorer plus `SpecificationExtractor`; the neural span model is a stub. `ExtractiveQAService` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, Fusion weight, Dot-connector.** which is why the mix is measured. Until 2026-09-29 this line said 0.7 and 0.3, the initializer's default, which the app always overrides.
- **2026-12-24, Heuristic extractive QA.** ### Heuristic extractive QA (Conditional, verified) - **Idiot:** the rule-based copy-out that actually runs. - **Dot-connector:** keyword overlap, entity types, proximity, passage rank, question type. - **Expert:** `ExtractiveQAService` when the span model is unavailable, which is always. `ExtractiveQAService` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, Maximal marginal relevance, Expert.** - **Expert:** `RAGEngine`; λ 0.60/0.55/0.50; matrix on Metal above 50 candidates when the profile allows and a GPU exists, else each similarity is computed on the CPU with vDSP as candidates are picked, inside `RAGEngine.applyMMR`; `BNNSGraphService.pairwiseSimilarityMatrix` existed but nothing called it, and the file was removed in 5.7 on 2026-10-20. Until 2026-09-29 this line named `BNNSGraphService` as the CPU path. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGEngine.swift:155-160, 213-219, 247-258; BNNSGraphService.swift@29ca8c8d:275; git grep finds BNNSGraphService in no file but its own]` **Corrected 2026-10-20:** the λ is the library's, not 0.60, 0.55 or 0.50 by mode (see above). In the shipped 5.6 neither MMR call passed the passages' stored vectors, and the 5.7 notes record that every pair then measured 0 alike, so MMR removed no near-duplicate. From 5.7 both calls pass them (`RAGService+QueryRetrieval.swift:942-947`, `RAGService+ToolHandler.swift:341-346`, the v5.6.0 tag, `Docs/RETRIEVAL_PIPELINE.md` lines 262-263).
- **2026-12-24, Multi-vector retrieval.** - **Dot-connector:** rewrite, expansion, HyDE and subquestion vectors each probe a facet; results merge and dedupe before rerank. - **Expert:** `RAGService` supplementary searches; recorded in audit feature flags.
- **2026-12-24, Neural start/end span model.** ### Neural start/end span model (Dormant, verified as a stub) - **Idiot:** a reader that's on the blueprint shelf. - **Dot-connector:** would find exact answer spans; the placeholder returns nil. - **Expert:** `ExtractiveQAService` protocol and template; never active. `ExtractiveQAService` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, Reciprocal rank fusion, Expert.** ; `BNNSGraphService` held an unweighted version until the file was removed in 5.7 on 2026-10-20 (nothing referenced it).
- **2026-12-24, Rerank batch size, Idiot.** how many pairs the smart reader takes at once **Corrected 2026-12-24:** the wording only.
- **2026-12-24, Rerank batch size, Dot-connector.** - **Dot-connector:** batch size from mode and device; the score reorders the fused list; the tokenizer must match the reranker's contract.
- **2026-12-24, Stable tie-break, Expert.** - **Expert:** by chunk identifier in `HybridSearchService`; note the source comment that one tie at a cutoff cascades through rerank.
- **2026-12-24, Granite reranker, heading.** ### Granite reranker (Core, verified provenance; TinyBERT through 5.7)
- **2026-12-24, Granite reranker, two rungs.** - **Idiot:** the specific small smart reader. - **Dot-connector:** compact enough to run joint scoring on a phone for a shortlist.
- **2026-12-24, Granite reranker, Expert.** - **Expert:** `ibm-granite/granite-embedding-reranker-english-r2` in `THIRD_PARTY_NOTICES.md` since 5.8 (`cross-encoder/ms-marco-TinyBERT-L2-v2` through 5.7); `ReRankerModel.mlpackage`; loaded at engine init in a detached task.
- **2026-12-24, the Average Joe paragraph.** 30 is the target; the vector side gathers 90 and the keyword side up to 60;
- **2026-12-24, the expert paragraph, candidate counts.** vector top-K is K×3 (×2 above K 50), FTS min(K×3, 60), structured rows min(K×3, 36).
- **2026-12-24, the expert paragraph, the keyword boost.** with any keyword matching over 30% of candidates treated as zero-discriminative.
# Module 09. Context selection, compression, and token packing

Twenty-seven concepts. Deciding what the model actually reads: a hard token budget, an order that fights the model's blind spot, and a compression step that exists and doesn't run.

## The ladder

**Like you're five.** The writer's desk is small. Only so many cards fit. The librarian puts the best cards first and last, because the writer doesn't look at the middle of the pile very carefully. If you asked for one fact, she puts the best card first and then the sentences that match your question.

**Like an idiot.** The on-device model can see only so much at once: 8,192 tokens on a Mac and, since iOS 27.2.1, on an iPhone, and 4,096 before that. Instructions, your question, the conversation so far, and space for the answer all come out of that. What's left is the evidence budget. The app fills it with the best chunks, strongest first and last, and records which chunks didn't fit. A question that wants one fact is packed differently: the best passage first, whole, and then matching sentences from the others.

**Like less of an idiot.** The budget is an explicit equation: model context minus a fixed 120 tokens, any tool schemas, the question and the reserved output tokens. The window is read from the system model when the app runs, with 4,096 as the fallback; the packing service's default evidence budget is 3,200; the safety reserve is 256; the app estimates 1.4 characters per token on device. Standard works its budget out for each question. The packer allocates in priority order: core hits, then parents, then neighbors, then graph hops, with intent-specific rules (procedures keep sequence, comparisons keep both sides). Contextual compression, which no mode runs, uses a fresh Foundation Models session per chunk, rejects any "compression" that came back longer than the original, strips echoed question text, and passes chunks through untouched on any failure.

**Average Joe.** Why is the budget so paranoid? Because the model's limit is hard: overflow is a failure, not a warning. A budget that's right on average is wrong on the day the tokenizer estimate is low. Why put the best evidence at both ends? Because language models measurably underuse the middle of a long prompt, and there's a fixture in the benchmark suite that puts the answer in the middle to prove it. Why does compression exist and not run? It costs a model call for every chunk, and its only call sits in Standard's pipeline behind a setting that is off for Standard.

**Dot-connector.** Two things that surprise people. First, compression could remove a chunk entirely, if a mode ran it: if the model answers with the sentinel "NO_RELEVANT_CONTENT," the orchestration layer drops that chunk rather than keeping a stub, because with only a few chunks fitting, a 400-character stub competes with real evidence. The compression service itself has a rescue path, but the caller in `RAGService` chooses removal. Second, "trimmed" is recorded: the IDs of chunks that didn't fit go onto the audit snapshot, and the retrieval diagnostics can show them. That is the difference between a silent drop and a visible one.

**Expert.** `FoundationModelTokenBudget`: reads `SystemLanguageModel.default.contextSize`, keeps the last real reading while the model reports 0 in the background (5.8), and falls back to 4,096; Private Cloud Compute 32,768; default evidence budget 3,200, safety reserve 256, chars-per-token 1.4 on device and 2.5 for the cloud estimate. Standard's budget is the window less 120 tokens, the question and an output reserve of 150 to 300 tokens, times 0.88, at 1.4 characters a token, capped at 10,000 characters. When Hybrid can reach Private Cloud Compute the first pass is sized for its window instead, times 0.92, capped at 45,000 characters. `RAGEngine.assembleContext` packs most answers, sentence selection packs a lookup, and `ContextPackingService` packs investigate, compare and findings questions: it selects core, parent, neighbor and graph-hop allocations under `availableContextTokens`, applies intent-specific packing and the lost-in-the-middle reorder, and records trimmed chunk IDs and skipped sibling counts. `ContextualCompressionService`: target ratio configurable, passthrough on short chunk, unavailable model, failure, timeout or unsafe output; expansion guard rejects ratio > 1.0; query-echo stripping; `NO_RELEVANT_CONTENT` sentinel; `effectiveContent` with information-density rescue inside the service; a fresh session per chunk; a batch time budget. `RAGService` drops chunks the compressor marked irrelevant, then sleeps one second. The mode gate, `usesContextualCompression`, is false for Standard, and Deep Think never reaches this step, so none of it runs. `FoundationModelPromptCompiler` turns the packet into instructions and prompt with S1, S2 source labels.

**Expert's expert.** The word bank says the sentinel "triggers information-dense source rescue or passthrough." Inside the service that is true; at the call site in `RAGService` the chunk is removed, with a comment explaining why. Both are real; the caller wins for what the model sees. The tool-schema overhead is only counted when tools are attached, and no answer written from passages gets them. In Deep Think and Maximum that's on purpose: schema tokens plus tool output tokens were part of what overflowed. Private Cloud Compute has a bigger window as well as a bigger model: the app sizes it at 32,768 tokens, the figure Apple documents, and the route planner reads the window the cloud reports. The reorder that puts the strongest first and last runs after the budget cut since 5.7. Before that it ran on every candidate, so with room for about three passages the second-best one could be cut.

## Every concept

### On-device token limit (Core, verified; the word bank calls it the 4,096-token limit)
- **Idiot:** the desk holds 8,192 tokens on a Mac or a current iPhone, and 4,096 before iOS 27.2.1.
- **Dot-connector:** a naive top-20 chunk set plus prompt and schema overflows; everything upstream exists to choose what fits.
- **Expert:** `SystemLanguageModel.default.contextSize`, read when the app runs, with 4,096 as the fallback; 32,768 for Private Cloud Compute (`FoundationModelTokenBudget.swift`, `RAGService+Generation.swift`).

### Available context tokens (Core, verified)
- **Idiot:** what's left for evidence after everything else.
- **Dot-connector:** the actual capacity the packer may spend.
- **Expert:** the input constraint to `ContextPackingService`.

### Compression expansion guard (Core, verified)
- **Idiot:** if "compressing" made it longer, the model was making things up; throw it away.
- **Dot-connector:** expansion means paraphrase or hallucination instead of extraction.
- **Expert:** ratio > 1.0 rejected, original passed through; `ContextualCompressionService.swift:141`.

### Compression passthrough (Core, verified)
- **Idiot:** when in doubt, keep the original.
- **Dot-connector:** compression is an optimization and must never be a single point of evidence loss.
- **Expert:** on short chunk, unavailable model, failure, time expiry, unsafe output.

### Compression ratio (Conditional, verified)
- **Idiot:** how much smaller it got.
- **Dot-connector:** measures whether the call saved context.
- **Expert:** compressed tokens over original; target configurable (0.3 keeps 30%).

### Compression time budget (Core, verified)
- **Idiot:** a stopwatch for the whole compression batch.
- **Dot-connector:** many model calls dominate latency; when time is up, remaining chunks pass through.
- **Expert:** batch-level wall clock in the service.

### Context window (Core, verified)
- **Idiot:** everything the model can see at once.
- **Dot-connector:** instructions, tools, evidence, conversation and output framing all share it.
- **Expert:** enforced immediately before model execution.

### ContextPackingService (Core, verified)
- **Idiot:** the desk arranger.
- **Dot-connector:** chooses and orders core hits, parents, siblings, graph neighbors and compressed content under the ceiling; rank alone can't solve budget, diversity, sequence and support.
- **Expert:** after retrieval and expansion, before prompt compilation. Its one caller is graph packing for investigate, compare and findings questions, which passes its own budget. Other answers are packed by `RAGEngine.assembleContext` or, for a lookup, by sentence selection (`RAGService+QueryContext.swift`).

### Contextual compression (Dormant, verified)
- **Idiot:** cross out the useless sentences.
- **Dot-connector:** density matters in a small window. No mode reaches it.
- **Expert:** Foundation Models extraction of query-relevant sentences with exact wording preserved. Its only call is in Standard's pipeline behind `usesContextualCompression`, which is false for Standard (`RAGService+QueryPipeline.swift`). The compression entries below describe the same unused step.

### Core evidence chunk (Core, verified)
- **Idiot:** the must-keep cards.
- **Dot-connector:** strongest direct evidence survives before any context around it is bought.
- **Expert:** selected first; parents, neighbors, hops compete for the remainder.

### Evidence packet (Core, verified)
- **Idiot:** the final stack handed to the writer.
- **Dot-connector:** the boundary between retrieval and generation; defines what the model is allowed to know.
- **Expert:** produced by packing, consumed by the prompt compiler and verification.

### Fresh compression session (Core, verified)
- **Idiot:** a new conversation for each card.
- **Dot-connector:** carrying the transcript across chunks overflows after a few calls.
- **Expert:** session reset before each chunk in a batch.

### Graph-hop allocation (Conditional, verified)
- **Idiot:** a little space saved for related-but-not-direct cards.
- **Dot-connector:** graph evidence can complete an answer but ranks lower than the anchor.
- **Expert:** lowest priority after core, parent and neighbors.

### Information-density rescue (Core, verified)
- **Idiot:** if compression found nothing, grab the sentences with numbers and names.
- **Dot-connector:** taking the first characters blindly loses a spec buried mid-passage.
- **Expert:** `CompressionResult.effectiveContent` inside the service; note the caller may drop the chunk instead.

### Intent-specific packing (Core, verified)
- **Idiot:** pack a recipe differently from a comparison.
- **Dot-connector:** the same top chunks shouldn't be arranged identically for every answer shape.
- **Expert:** resolved inside `ContextPackingService` from answer intent.

### Lost-in-the-Middle mitigation (Core, verified)
- **Idiot:** best cards first and last.
- **Dot-connector:** models underuse the middle of long prompts; a synthetic fixture tests this.
- **Expert:** applied after the budget cut (since 5.7), before prompt assembly; note the reorder interleaves the ranked set, so downstream code must not assume rank order. A lookup skips it, and a procedure keeps document order.

### Neighbor allocation (Core, verified)
- **Idiot:** space for the cards next door.
- **Dot-connector:** procedures and definitions cross chunk boundaries.
- **Expert:** after parents, by intent and remaining capacity.

### NO_RELEVANT_CONTENT sentinel (Conditional, verified)
- **Idiot:** the model's way of saying "this card is useless for this question."
- **Dot-connector:** a fixed string is easier to detect than free-form language.
- **Expert:** the compressor marks `wasMarkedIrrelevant`; `RAGService` drops the chunk entirely.

### Parent allocation (Core, verified)
- **Idiot:** space for the paragraph around a hit.
- **Dot-connector:** a precise hit can be uninterpretable without its defining context.
- **Expert:** after core, before graph expansion.

### Query-echo stripping (Core, verified)
- **Idiot:** remove the question if the model parroted it back.
- **Dot-connector:** an echoed question fools later keyword scoring.
- **Expert:** applied to compression output before ratio and relevance checks.

### Question-token cost (Core, verified)
- **Idiot:** your question takes up desk space too.
- **Dot-connector:** a long multi-part question leaves less room and can trigger decomposition.
- **Expert:** measured before capacity is determined.

### Reserved output tokens (Core, verified) and Maximum generation tokens (see module 10)
- **Idiot:** save room for the answer.
- **Dot-connector:** packing to the ceiling leaves no room to write.
- **Expert:** Standard sets aside 150 to 300 tokens before it picks evidence. The default `maxTokens` is 512.

### Safety-token reserve (Core, verified)
- **Idiot:** a little extra margin.
- **Dot-connector:** tokenizer estimates and framework wrappers vary; a budget right on average is unsafe under a hard limit.
- **Expert:** 256 tokens.

### Source sentence selection (Core, verified)
- **Idiot:** pick the exact sentences that answer.
- **Dot-connector:** the right chunk still buries the answer among unrelated prose.
- **Expert:** in packing a lookup, source-only answering and rescue.

### System-prompt overhead (Core, verified)
- **Idiot:** the instructions take space.
- **Dot-connector:** grounding rules and output format are necessary, and they take room from the evidence.
- **Expert:** Standard sets aside a fixed 120 tokens, plus the tools' descriptions, and doesn't measure the prompt before packing. A prompt that still doesn't fit is caught by the overflow retry.

### Token budget (Core, verified)
- **Idiot:** the whole accounting.
- **Dot-connector:** character or chunk counts aren't enough; capacity is consumed by tokens across every component.
- **Expert:** `FoundationModelTokenBudget`; computed before packing, rechecked before the session call.

### Tool-schema overhead (Conditional, verified)
- **Idiot:** describing the tools to the model costs space.
- **Dot-connector:** capability competes with evidence.
- **Expert:** included only when tools are attached; subtracted before packing.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, reserved output, sentence selection and the system prompt.** The page said the reserve is the 512 of `maxTokens`, that sentences are picked in summarization and compression, and that the system prompt is counted. Checked in 5.9's `RAGService+QueryContext.swift` and `RAGService+QueryPipeline.swift`.
- **2026-12-24, the opening line.** and optional compression.
- **2026-12-24, the ladder, first rung.** If a card has a lot of useless words on it, she can cross out the useless bits so more cards fit. **Corrected 2026-12-24:** the compression step runs in no mode.
- **2026-12-24, the ladder, second rung.** **Like an idiot.** The on-device model can see about 4,000 tokens total. Instructions, your question, the conversation so far, and space for the answer all come out of that. What's left is the evidence budget. The packer fills it with the best chunks, strongest first and last, and records which chunks didn't fit. Optionally, a model call strips each chunk down to only the sentences that matter, which costs time and is used mainly in Deep Think.
- **2026-12-24, the ladder, third rung.** Base context is 4,096; the default evidence budget is 3,200; the safety reserve is 256; the app estimates 1.4 characters per token on device. Since iOS 26 the real window is read from the system model at runtime and can be larger.
- **2026-12-24, the ladder, third rung, compression.** Contextual compression uses a fresh Foundation Models session per chunk, rejects
- **2026-12-24, the ladder, Average Joe.** Why sleep one second after compressing? So the Foundation Models rate budget recovers before the real generation call.
- **2026-12-24, the ladder, Dot-connector.** First, compression can remove a chunk entirely: if
- **2026-12-24, the ladder, Expert.** `FoundationModelTokenBudget`: base 4,096, default evidence budget 3,200, safety reserve 256, chars-per-token 1.4 on device and 2.5 for the cloud estimate; reads `SystemLanguageModel.default.contextSize` when available. `ContextPackingService` selects **Corrected 2026-12-24:** (`RAGService+QueryContext.swift:1240-1275`, `FoundationModelTokenBudget.swift:55`)
- **2026-12-24, the ladder, Expert, compression.** then sleeps one second. Mode gating via `usesContextualCompression`, mainly Deep Think.
- **2026-12-24, the ladder, Expert's expert.** which is why Maximum's inner sessions disable tools: schema tokens plus tool output tokens were part of what overflowed. And the 4,096 figure is Apple's per-session limit for both on-device and PCC (Technote 3193, cited in `LLMModel.swift`), so the cloud route does not buy a bigger window; it buys a bigger model.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** five statements in the ladder above do not hold for the current code. The window is the one the device reports: 4,096 on the owner's iPhone 16 Pro Max and 8,192 on his Mac, and the app assumes 32,768 for Private Cloud Compute (a hard-coded fallback and the figure Apple documents, while the route planner reads the window PCC reports), so the cloud route does buy a bigger window. Standard's evidence budget is not a fixed 3,200. It is computed for each question as the window less 120 tokens, the system prompt, the question and an output reserve of 150 to 300, times 0.88, at 1.4 characters a token, capped at 10,000 characters, which came to 3,190 tokens, about 4,470 characters, on that iPhone on 2026-10-16. When Hybrid can reach Private Cloud Compute, the first pass is sized for 32,768 tokens at 2.5 characters a token instead, capped at 45,000 characters. The 3,200 is `ContextPackingService`'s default, which its one caller overrides, and that caller is graph packing for investigate, compare and findings questions only, so the packer described above is not what packs most answers. "Strongest first and last" is the order for every intent except a lookup, which gets retrieval's best passage first (from 5.7, whole up to three fifths of the budget), then the sentences that match the question from every candidate, and a procedure, which keeps document order. For other intents the reorder runs over all candidates before the budget cut, so with room for about 3, ranks 1, 3 and 5 are packed and rank 2 is neither packed nor rescued (read in the code, not run). And contextual compression runs in no user-selectable mode: its only call is in Standard's pipeline behind a mode flag that is false for Standard and true only for Deep Think, which never reaches that step, so neither the compression call nor the one-second sleep happens. Tools are off in every Deep Think and Maximum session, not only Maximum's. `[evidence_level: code_verified, measured for the 3,190, confidence: high, evidence_source: OpenIntelligence/Services/AIPlatform/AppleFoundationModels/FoundationModelTokenBudget.swift:25-40, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryPipeline.swift:511-515, :482-493, RAGService+QueryContext.swift:1172-1180, RAGService+SentenceExtraction.swift:91-92, RAGService+QueryContext.swift:208-240, :1280-1282, :454, :525, :1080-1086, :80, OpenIntelligence/Services/RAG/Orchestration/RAGEngine.swift:495-504, :569-600, :773-790, OpenIntelligence/Services/RAG/Retrieval/ContextPackingService.swift:60, OpenIntelligence/Core/Models/RAGQualityMode.swift:277-284, OpenIntelligence/Services/Agentic/AgenticOrchestrator+ReasoningChain.swift:623]`
- **2026-12-24, the on-device limit, heading and first rung.** ### 4,096-token on-device limit (Core, verified) - **Idiot:** the desk holds about four thousand tokens.
- **2026-12-24, the on-device limit, Expert.** - **Expert:** `contextLength` 4,096 per TN3193, on device and PCC alike; real window read at runtime. **Corrected 2026-10-20:** the window the code uses on device is `SystemLanguageModel.default.contextSize` (4,096 on the owner's iPhone, 8,192 on his Mac), and for PCC the app assumes 32,768 (hard-coded, while the route planner reads the window PCC reports), so the two are not alike (`FoundationModelTokenBudget.swift:25-40`, `RAGService+Generation.swift:1247-1259`).
- **2026-12-24, ContextPackingService, Expert.** - **Expert:** after retrieval and expansion, before prompt compilation. **Corrected 2026-10-20:** its one caller is graph packing for investigate, compare and findings questions, which passes its own budget. Other answers are packed by `RAGEngine.assembleContext` or, for a lookup, by sentence selection (`RAGService+QueryContext.swift:208-240`, `:448-540`).
- **2026-12-24, Contextual compression, heading.** ### Contextual compression (Conditional, verified)
- **2026-12-24, Contextual compression, Dot-connector.** - **Dot-connector:** density matters in a 4,096-token window; mainly Deep Think.
- **2026-12-24, Contextual compression, Expert.** - **Expert:** Foundation Models extraction of query-relevant sentences with exact wording preserved; `usesContextualCompression` by mode. **Corrected 2026-10-20:** in the working tree no user-selectable mode reaches it, so read it as Dormant (`RAGService+QueryContext.swift:1080-1086`, `RAGService+QueryPipeline.swift:212-224`).
- **2026-12-24, Lost-in-the-Middle, Expert.** - **Expert:** applied after selection, before prompt assembly; note the reorder interleaves the ranked set, so downstream code must not assume rank order. **Corrected 2026-10-20:** a lookup skips the reorder, and for other intents it runs over every candidate before the budget cut, so rank 2 lands last and is cut when only about 3 passages fit (`RAGEngine.swift:495-504`, `:773-790`).
- **2026-12-24, the budget equation.** The budget is an explicit equation: model context minus system prompt minus tool schemas minus question minus conversation minus a safety reserve minus reserved output tokens.
# Module 10. Model execution, routing, tools, and generation

Sixty-two concepts. Choosing which model answers, building the session, and generating: the plan, the route, the session, the stream, the receipt.

## The ladder

**Like you're five.** After the cards are on the desk, the librarian decides who writes. Usually the writer sitting right there. Sometimes nobody, because there isn't enough. And sometimes the pile is too big for the small desk, so she asks if she can carry it to Apple's special room, and tells you how many cards she'd carry and why; if you once told her to always go ahead, she stops asking.

**Like an idiot.** Only after retrieval does the app decide where to generate. Four outcomes: abstain (not enough evidence), deterministic (meant for a rule that extracts the answer, and nothing chooses it today), on-device (Apple's built-in model, the normal case), or Private Cloud Compute (Apple's cloud, built so Apple can't read it either). The cloud is picked if you chose it in the model picker, the evidence doesn't fit locally, or the answer is a Deep Think or Maximum one drawn from more than one document, and only if the evidence fits the cloud's window, the network is up and you've consented on a sheet that shows how much would be sent and why. Every cloud plan has an on-device fallback. The model streams a typed answer: a list of claims, each with the IDs of the chunks that support it.

**Like less of an idiot.** The plan is an immutable object with a target, a reason, token estimates, a fallback and a policy version. The route policy maps it to a Foundation Models session. The session factory builds the session with instructions, optional tools and an optional saved transcript. Generation uses constrained decoding into `@Generable` types, so the output is a `RAGAnswer` with reasoning, answer, confidence, citations, atomic claims and matched terms, not free text to be parsed. A receipt records what was intended, what was attempted and what completed, so the badge on screen reflects the route that actually ran, not the one you picked in settings.

**Average Joe.** Why route after retrieval? Because before retrieval the app doesn't know how big the evidence is or what exact text would leave the phone, so it can't ask for meaningful consent. Can you pick the advanced on-device model? No. Apple's system decides which model a device runs, and the app uses the one it's given. Since 5.8 Settings shows the name the system reports for it, AFM 3 Core or AFM 3 Core Advanced. The old setting's name still works and runs that same model. Does the cloud get a bigger context window? Yes: 32,768 tokens, against 8,192 on a Mac or a current iPhone.

**Dot-connector.** Two vocabularies to keep apart. Execution context (automatic, on-device only, prefer cloud, cloud only) is the user's privacy policy. Quality mode is effort. They're independent: Maximum with on-device-only never leaves the phone. Also: the whole cloud apparatus (consent, transmission record, minimized payload, quota state, reasoning level) is labeled Dormant in the word bank because, when the bank was written on 2026-08-27, shipped App Store builds had carried zero PCC symbols; 5.2 (build 451, 2026-09-10) shipped them, for use on iOS 27 and macOS 27, so the label is out of date. The code compiles under Swift 6.4 and iOS 27 but a given build is a build fact, not a source fact. On iOS 26 the route is always on-device. `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute (shipping since 2026-09-10, build 451); ci_scripts/ci_post_xcodebuild.sh:93, 107-118; FoundationModelCapabilityProvider.swift:36-81; corrected 2026-09-29 from "shipped App Store builds have carried zero PCC symbols"]`

**Expert.** `ModelExecutionPlanner.makePlan`: abstain when evidence is insufficient; deterministic when an extractor answers; PCC when it can be used, the network is up, the app is in front or consent is granted, the prompt and evidence fit the window the cloud reports, and either Private Cloud Compute was picked (that case skips the window test), the local budget does not fit or the answer is a Deep Think or Maximum one from more than one document, reason local context exceeded or complex synthesis; otherwise on-device with reason network unavailable, consent unavailable or local context fits. Fallback on-device for every cloud plan; stages retrieve (deterministic), synthesise (target), verify (deterministic). Cloud evidence minimiser: chunks in rank order, per-chunk allowance `min(remaining, max(240, maxChars / min(count, 8)))`, prefix-cut. `FoundationModelRoutePolicy`: with a plan, deterministic/on-device/abstain map to on-device and cloud maps to cloud with reasoning none/moderate/deep by mode; a request with no plan always routes on-device. The Swift 6.4, iOS/macOS 27, entitlement, availability and quota checks live in `FoundationModelCapabilityProvider.swift` and feed the planner's `capability.canUsePCC`. `FoundationModelSessionFactory`: on-device `SystemLanguageModel.default`, availability guard, session from saved transcript with prewarm when a transcript exists and tools are enabled, else compiled instructions; the advanced route executes the default model and corrects the reported route; cloud creates the PCC model with entitlement and quota guards. `GenerationOptions`: Standard's temperature is at most 0.4, and 0.2 or lower with weak evidence or a High Precision library. A Deep Think or Maximum call uses its step's own value, the adaptive profile's, or 0.5. `maximumResponseTokens` comes from settings when positive. `streamResponse` with a continuation-prompt path for partial completions and response-tail trimming after termination. `FoundationModelToolRegistry.createTools` registers six tools: RetrieveCorpusEvidence, InspectDocument, CompareTopicAcrossDocuments, GetLibraryOverview, CountPattern, SearchExactPattern. No answer in any mode is given them. A cloud request that fails pauses nothing: 5.9's code had a pause for it that nothing called, and it was removed for 5.9.1. `ModelExecutionReceipt` records intended, actual and completed targets, attempts, quota, fallback reason, policy version and timing. Consent choices: allow once, allow and remember, deny. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelToolRegistry.swift:329-391 (six appends; six Tool structs at :45-245, the six never registered deleted in 5.7, commit 67977e40), FoundationModelSessionFactory.swift:32 (its only caller); corrected 2026-09-29 from "registers ten tools"]`

**Expert's expert.** Corrections to the bank. The tool registry defines and registers six tools, so "approximately six" was right. `CloudTransmissionRecord` and the consent prompt are real, compiled code with a preview; "Dormant" described shipped reach, not compilation, and shipped reach arrived with 5.2 on 2026-09-10. The on-device model's placement across CPU, GPU and Neural Engine is Apple's decision and unobservable from the app, so any sentence that says where the language model runs is speculation. And no plan reaches the deterministic target, because the only code that builds the planner's evidence passes `requiresExactExtraction: false`, and one that did would still run the on-device model. Two paths do answer without writing: Deep Think and Maximum's precision shortcut, which returns a value the extractor locked before any session, and Standard's fallback after a failed or empty generation, which returns an extracted value or excerpts. In Standard a locked value can also replace the model's answer, only when that answer doesn't already state it.

## Every concept

### @Generable (Core, verified) and @Guide (Core, verified) and Constrained decoding (Core, verified) and Structured generation (Core, verified)
- **Idiot:** the model has to fill in a form, not write an essay.
- **Dot-connector:** typed fields with natural-language guides; decoding restricted to the schema; claims, citations, confidence and refusal become machine-readable without fragile JSON parsing.
- **Expert:** `RAGStructuredResponse` types; `FoundationModelStructuredGenerator`; converted into `StructuredAnswer` before verification.

### Abstain execution target (Core, verified)
- **Idiot:** the plan can be "don't answer."
- **Dot-connector:** no model should turn absent or contradictory evidence into fluent certainty.
- **Expert:** `ModelExecutionPlan` target selected when evidence or authorization fails before execution.

### Active model (Core, verified) and Selected model (Core, verified) and ModelResolutionService (Support, verified)
- **Idiot:** what you asked for versus what actually ran, and the thing that keeps them straight.
- **Dot-connector:** fallback, availability and route policy make them differ; a picker label is not proof.
- **Expert:** `LLMModelType` for selection; resolution state observes settings and `RAGService` and updates the UI.

### AdapterManager (Historical, removed in 5.7)
- **Idiot:** an adapter that would have picked a model backend.
- **Dot-connector:** nothing referenced it, so it was removed.
- **Expert:** `RAGService` holds its `LLMService` directly.

### advanced20B preference alias (Historical, verified) and core3B preference alias (Historical, verified)
- **Idiot:** old menu names that both mean "on device."
- **Dot-connector:** stored preferences keep resolving without claiming a choice Apple doesn't give.
- **Expert:** canonicalised in `FoundationModelRoutePolicy`; the advanced route executes the default model and reports on-device.

### Apple Foundation Models (Core, verified) and SystemLanguageModel.default (Core, verified) and LanguageModelSession (Core, verified)
- **Idiot:** Apple's built-in writer, and one conversation with it.
- **Dot-connector:** the OS owns availability, updates and hardware scheduling; the app queries capability rather than assuming a parameter count; a session carries instructions, tools, transcript and calls.
- **Expert:** created after route and budget resolution by the session factory; the app cannot place the model on a processor.

### Atomic claim (Core, verified)
- **Idiot:** one fact per sentence.
- **Dot-connector:** verifiable separately; the unit Gate B grades.
- **Expert:** in `RAGAnswer` and `StructuredAnswer`.

### Citation namespace (Core, verified) and Evidence source label (Core, verified)
- **Idiot:** S1 in the text is chip 1 below it, always.
- **Dot-connector:** a cited answer is unsafe if labels can drift between prompt, output, chips and source views.
- **Expert:** assigned by the prompt compiler; validated when the structured response is built; the agentic chain once resolved against the wrong array.

### Cloud consent (Conditional, verified in code; Dormant in reach until 5.2) and Cloud transmission record (Conditional, verified; Dormant in reach until 5.2) and Minimized cloud payload (Conditional, verified; Dormant in reach until 5.2) and PCC quota state (Conditional; Dormant until 5.2) and PCC reasoning level (Conditional; Dormant until 5.2) and Private Cloud Compute target (Conditional; Dormant until 5.2)
- **Idiot:** the whole "outside room" apparatus: ask, record what left, send the minimum, check the meter, pick how hard the cloud thinks.
- **Dot-connector:** consent after the exact payload is known; an audit record of provider, model, preview, counts, hashes, bytes, plan and reason; only selected evidence, never the library; quota available/limit reached/unsupported/unknown; reasoning none/moderate/deep by mode. All real, all compiled, none reachable in a build without PCC symbols; App Store builds have carried them since 5.2 (build 451, 2026-09-10), and the release guard fails a 5.2-or-later build that has none. `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute; ci_scripts/ci_post_xcodebuild.sh:93, 107-118; CloudConsentPromptView.swift:7, 57-59, 172-196, where the sheet's details, collapsed until Show Details, list provider, model, prompt and context character counts, chunk count, payload size and route reason, not the text; CloudConsentPromptView.swift:206-213 with RAGService+Consent.swift:173-175 and RAGService+StandardRetrieval.swift:1026-1030, where Always Allow stores the consent and the sheet stops appearing; corrected 2026-09-29 from Dormant labels, and in the ladder's first two rungs from a sheet that showed the exact payload and always asked]`
- **Expert:** `CloudTransmission.swift`, `CloudConsentPromptView`, the minimiser in the planner, `FoundationModelRoute`, `ModelExecutionReceipt`; gated by `pccAvailable` in `FoundationModelCapabilityProvider.swift`.

### Deterministic execution target (Dormant, verified)
- **Idiot:** meant for a rule that copies the answer out. Nothing chooses it today.
- **Dot-connector:** when structure already yields the answer, generation adds risk and latency.
- **Expert:** no plan is deterministic, because the only code that builds the planner's evidence passes `requiresExactExtraction: false` (`RAGService+Generation.swift:1241`), and `RAGService` would run one like `.onDevice`. The answers with no writing are Deep Think and Maximum's precision shortcut and Standard's fallback after a failed generation.

### DirectRAGAnswer (Conditional, verified) and RAGAnswer (Core, verified) and Reasoning-first field order (Conditional, verified)
- **Idiot:** the form the writer fills in, with a "show your reasoning" box first.
- **Dot-connector:** the smaller form skips reasoning for direct answers; the reasoning field first encourages finding facts before committing.
- **Expert:** `RAGStructuredResponse`.

### Execution attempt (Core, verified), Execution fallback (Core, verified), ModelExecutionReceipt (Core, verified), Route reason (Core, verified), Policy version (Support, verified)
- **Idiot:** the receipt: what was tried, in order, what worked, and why.
- **Dot-connector:** the badge and the debugging both come from the receipt, not from settings; fallback must be explicit.
- **Expert:** attempts appended as calls occur; `policyVersion` on plan and receipt.

### Execution context (Core, verified)
- **Idiot:** your privacy setting.
- **Dot-connector:** automatic, on-device only, prefer cloud, cloud only; independent of quality mode.
- **Expert:** `LLMModel.swift` enum; resolved before planning, enforced again at plan creation.

### Fail-closed routing (Core, verified)
- **Idiot:** if unsure, stay home.
- **Dot-connector:** denied, unknown, unsupported, unavailable or exhausted never becomes a cloud attempt.
- **Expert:** enforced in planning, consent, quota checks and receipt invariants; `RouteEvalMetrics`.

### Foundation Model preference (Core, verified) and InferenceConfig (Core, verified)
- **Idiot:** your model choice, and the bundle of settings every call uses.
- **Dot-connector:** one consistent expression of user and policy intent for all calls in a query, including agentic synthesis.
- **Expert:** preference in `InferenceConfig`; interpreted before session construction.

### Foundation Model tool (Conditional, verified), FoundationModelToolRegistry (Conditional, verified), Registered retrieval tools (Conditional, verified, six), Tool call (Conditional, verified), Tool-call counter (Support, verified)
- **Idiot:** things the writer is allowed to ask the librarian to do, and a counter so it can't ask forever.
- **Dot-connector:** typed, allowlisted operations keep the model inside local data; schema costs tokens; a query-scoped counter bounds loops.
- **Expert:** six `Tool` structs, registered by `createTools`; `ToolCallCounter`. No answer written from passages gets one: Standard turns them off once evidence is assembled, its answer in an empty library turns them off too, and every Deep Think and Maximum call passes `disableTools: true`. They stay attached in one case, Standard's direct chat after a search that found nothing (`RAGService+Generation.swift:415`, `RAGService+QueryExits.swift:52`).

### FoundationModelSessionFactory (Core, verified) and Session use case (Core, verified) and Session transcript (Core, verified) and Transcript persistence (Support, verified)
- **Idiot:** the one place sessions are built, labeled by job, with memory that can be saved.
- **Dot-connector:** central construction keeps instructions, tools and routing consistent; different jobs get different instructions; the transcript grows and is reset when the budget requires.
- **Expert:** `FoundationModelTranscriptStore`, `TranscriptPersistenceService`; resume with prewarm when a transcript exists and tools are enabled.

### LLMService (Core, verified) and Local OpenAI-compatible server backend (Dormant, verified)
- **Idiot:** the department that talks to the model; and a connection to a local server that isn't in the build.
- **Dot-connector:** retrieval shouldn't know session details; UI shouldn't own model state.
- **Expert:** `LLMService` (556 lines) and Apple's model behind it in `AppleFoundationLLMService.swift` (2,128 lines), both counted at 5.9. `LocalOpenAIServerLLMService` is wrapped in `#if false`, so it is not in the build.

### Matched terms (Support, verified)
- **Idiot:** the words the writer says it found.
- **Dot-connector:** a diagnostic. It says nothing about whether the answer is right.
- **Expert:** field on `RAGAnswer`.

### Maximum generation tokens (Core, verified), Temperature (Core, verified), Top-p (Support, verified)
- **Idiot:** how long, how random, how narrow.
- **Dot-connector:** output cap bounds latency; low temperature suits exact values; nucleus sampling applies where the backend supports it.
- **Expert:** `maxTokens` default 512 into `maximumResponseTokens`; temperature at most 0.4 in Standard, and the step's own, the profile's or 0.5 in Deep Think and Maximum; `samplingMode .topP`.

### Model availability state (Core, verified)
- **Idiot:** is the writer even here today?
- **Dot-connector:** available, simulator unsupported, unsupported device, Apple Intelligence off, model preparing; fail explicitly, early.
- **Expert:** checked at SDK and query entry in `OpenIntelligenceEngine`.

### ModelExecutionPlan (Core, verified) and Post-retrieval routing (Core, verified)
- **Idiot:** the decision, made after the cards are on the desk.
- **Dot-connector:** a checkable decision based on the exact minimized evidence, not a vague preference.
- **Expert:** immutable; target, reason, estimates, fallback, policy version; created after packing, before consent and execution.

### On-device execution target (Core, verified)
- **Idiot:** the normal case.
- **Dot-connector:** was the only generative target in shipping App Store builds until 5.2 added Private Cloud Compute on iOS and macOS 27. `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute; FoundationModelSessionFactory.swift:87-88; FoundationModelCapabilityProvider.swift:36-37; corrected 2026-09-29 from "the only generative target in shipping App Store builds"]`
- **Expert:** `SystemLanguageModel.default` through the session factory.

### Partial stream completion (Core, verified) and Response-tail trimming (Core, tests verified) and Streaming generation (Core, verified) and Time to first token (Support, verified) and Tokens per second (Support, verified)
- **Idiot:** the answer arrives word by word; if it cuts off, keep what's good and tidy the edge; and the stopwatch numbers.
- **Dot-connector:** partial text beats nothing when marked incomplete; since 5.8 an answer that stops early is continued up to three times; trimming removes broken trailing structure; TTFT separates setup from streaming; TPS measures throughput, not quality.
- **Expert:** `RAGService+Streaming`; `ResponseTailTrimmingTests`; recorded in diagnostics.

### PCC suppression cooldown (Historical, verified)
- **Idiot:** meant to stop the app knocking after the cloud fails.
- **Dot-connector:** it never happens. A cloud request that fails pauses nothing, and that answer falls back to the device.
- **Expert:** in 5.9 `suppressPCC(for:reason:)` set `pccSuppressedUntil`, the coordinator and the orchestrator checked it, and nothing called it. All of it was removed for 5.9.1. `[evidence_level: code_verified, confidence: exact, evidence_source: a search of the 5.9.1 source for both names finds none, 2026-12-25]`

### Prompt compiler (Core, verified)
- **Idiot:** writes the instructions the model reads.
- **Dot-connector:** intent, excerpts, labels, grounding rules, format and route constraints; must stay in sync with citation and verification expectations.
- **Expert:** `FoundationModelPromptCompiler` after packing, before the session request.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, first rung.** Sometimes a rule can just copy the answer out. And sometimes the pile is too big **Corrected 2026-12-24:** no plan picks the rule.
- **2026-12-24, the ladder, second rung.** deterministic (a rule extracts the answer directly), on-device
- **2026-12-24, the ladder, second rung, the cloud.** The cloud is picked only if the evidence doesn't fit locally or the question is genuinely hard, and only if
- **2026-12-24, the ladder, Average Joe.** Why does "advanced on-device model" exist as an option if there's no such model? Because older settings stored it; the alias now runs the default model and corrects its own telemetry rather than claiming a tier that never ran. Why does the cloud not get a bigger context window? Because Apple's per-session limit is 4,096 tokens for both; the cloud buys a bigger model, not a bigger desk. **Corrected 2026-12-24:** (`SettingsView+List.swift:528-535`, `FoundationModelTokenBudget.swift:55, 82-96`)
- **2026-12-24, the ladder, Expert, the cloud condition.** when `capability.canUsePCC && constraints.networkAvailable && (constraints.isForegroundInteractive || constraints.consentGranted) && (!localBudget.fits || complexity.requestsPCC)`, reason local context exceeded or complex synthesis;
- **2026-12-24, the ladder, Expert, no plan.** without a plan, `core3B` and `advanced20B` aliases force on-device, manual cloud forces cloud, automatic reads the on-device limit from the system model and routes cloud only when the estimate exceeds it and `isPCCAvailable` (Swift 6.4, iOS/macOS 27, entitlement, cloud model available, quota not reached). (Corrected 2026-11-07: from 5.7, commit 537b9bc4, a request with no plan always routes on-device and `isPCCAvailable` is gone; the Swift 6.4, iOS/macOS 27, entitlement, availability and quota checks live in `FoundationModelCapabilityProvider.swift:36-81` and feed the planner's `capability.canUsePCC`; `FoundationModelRoutePolicy.swift:48-66`.)
- **2026-12-24, the ladder, Expert, temperatures.** `GenerationOptions`: temperature 0.4/0.4/0.3, `maximumResponseTokens` from settings when positive (default 512). **Corrected 2026-12-24:** (`RAGService+Agentic.swift:396`)
- **2026-12-24, the ladder, Expert, tools.** ; six more are defined in the same file and never registered: SearchDocuments, ListDocuments, GetDocumentSummary, GetCorpusStats, FindRelatedDocuments, CompareDocuments. (Corrected 2026-11-07: those six were deleted in 5.7, commit 67977e40; the file now defines only the six it registers.) **Corrected 2026-12-24:** Standard's direct chat in an empty library kept them until its configuration turned tools off too (`RAGService+QueryExits.swift:794-799`).
- **2026-12-24, the ladder, Expert, suppression.** PCC suppression: `suppressPCC(for:reason:)` sets `pccSuppressedUntil` after a route failure and the coordinator checks it before planning.
- **2026-12-24, the ladder, Expert's expert, tools.** The tool registry registers six tools and defines twelve, so "approximately six" was right; this module said ten until 2026-09-29. (Corrected 2026-11-07: since 5.7, commit 67977e40, it defines six.)
- **2026-12-24, the ladder, Expert's expert, the deterministic target.** And the deterministic target is where a surprising share of lookup answers come from: when structured table lookup or pattern extraction succeeds with confidence, the language model is never called, which is both the fastest path and the one with zero hallucination risk.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** five statements in the ladder above need the code's terms. The cloud rung has two more conditions: the prompt and evidence as assembled, before anything is minimized, must fit the window PCC reports, and "the question is genuinely hard" means exactly one thing, a Deep Think or Maximum answer drawn from more than one document. Standard never goes on difficulty alone. A new install is on Hybrid with permission "Ask when needed", so this rule is live from the first question. The cloud does get a bigger window: the app sizes PCC at 32,768 tokens (the figure Apple documents, and the app's fallback), against the device's own, 4,096 on the owner's iPhone and 8,192 on his Mac. No plan reaches the deterministic target today, because the only code that builds the planner's evidence passes `requiresExactExtraction: false`, and one that did would not skip the model: `RAGService` runs `.deterministic` exactly like `.onDevice`, and the route policy maps it to on-device, so Standard would still generate. What replaces the model's answer is the extracted-value override after generation, and from 5.7 only when the model's answer does not already state the value. The paths that answer without the model are Deep Think and Maximum's precision shortcut, which returns a locked value before the orchestrator runs, and Standard's reliability fallback after a failed or empty generation, which returns an extracted value or, when its own on-device retry fails too, excerpts alone. The typed `@Generable` answer is used only when the estimated request fits 3,600 tokens, and otherwise the answer streams as plain text. The temperatures 0.4, 0.4 and 0.3 are read only on Standard's path. Tools: six are registered, Standard withdraws them once evidence is assembled, and no Deep Think or Maximum call is given them. Standard's direct chat in a library with no documents is the one call that keeps them. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/ModelExecutionPlanner.swift:24-130, OpenIntelligence/Services/Infrastructure/Configuration/SettingsStore.swift:50 and :454-461, OpenIntelligence/Services/AIPlatform/AppleFoundationModels/FoundationModelTokenBudget.swift:25-40, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryRetrieval.swift:206, RAGService+Generation.swift:1185-1186, RAGService+Generation.swift:1247-1259, RAGService+QueryPipeline.swift:930 and RAGService+QueryAnswer.swift:207-236, RAGService+AgenticQuery.swift:124-300, RAGService+Generation.swift:86-387 (the reliability fallback), :1504, RAGService+QueryPipeline.swift:238, RAGService+QueryContext.swift:1131-1136, RAGService+QueryExits.swift:796-801 (the direct chat), OpenIntelligence/Services/AIPlatform/AppleFoundationModels/FoundationModelRoutePolicy.swift:35-37, OpenIntelligence/Services/Agentic/AgenticOrchestrator+ReasoningChain.swift:623]`
- **2026-12-24, AdapterManager.** ### AdapterManager (Support, verified; removed in 5.7 on 2026-10-20: nothing referenced it) - **Idiot:** the adapter that picks a model backend. - **Dot-connector:** decouples the engine from one implementation; carries legacy transitions. - **Expert:** resolves an `LLMService` before execution.
- **2026-12-24, the preference aliases, Dot-connector.** without claiming a model Apple doesn't expose. **Corrected 2026-12-24:** the system names the advanced model since iOS 27, and an app still can't choose it.
- **2026-12-24, Cloud consent, Expert.** gated by `isPCCAvailable` (removed in 5.7, commit 537b9bc4; the guard is now `FoundationModelCapabilityProvider`'s `pccAvailable`, `FoundationModelCapabilityProvider.swift:36-81`).
- **2026-12-24, Deterministic execution target, heading and first rung.** ### Deterministic execution target (Core, verified) - **Idiot:** a rule copies the answer out; no writer needed.
- **2026-12-24, Deterministic execution target, Expert.** - **Expert:** selected after high-confidence extraction; skips the model call. **Corrected 2026-10-20:** no plan is deterministic today, because the only code that builds the planner's evidence passes `requiresExactExtraction: false`, and one would not skip the model: `RAGService` handles `.deterministic` with `.onDevice`, so Standard would generate on the device, and the extracted value can then replace the answer after generation. The answers with no model call are Deep Think and Maximum's precision shortcut and Standard's reliability fallback, an extracted value or excerpts alone (`RAGService+QueryRetrieval.swift:206`, `RAGService+Generation.swift:1185-1186`, `RAGService+QueryPipeline.swift:930` and `RAGService+QueryAnswer.swift:207-236`, `RAGService+AgenticQuery.swift:124-300`, `RAGService+Generation.swift:86-387`).
- **2026-12-24, Foundation Model tool, Expert.** - **Expert:** twelve `Tool` structs in the registry file, six registered by `createTools`; attached only when the plan allows; `ToolCallCounter`. **Corrected 2026-10-20:** Standard turns them off once evidence is assembled, and every Deep Think and Maximum session and synthesis passes `disableTools: true`, so no answer path in Deep Think or Maximum gets a tool (`RAGService+QueryContext.swift:1131-1136`, `AgenticOrchestrator+ReasoningChain.swift:623`, `:1267`, `AgenticOrchestrator+Maximum.swift:924`).
- **2026-12-24, LLMService, heading and two rungs.** ### LLMService (Core, verified) and Local OpenAI-compatible server backend (Conditional, verified) - **Idiot:** the department that talks to the model; and a developer switch to talk to a local server instead. - **Dot-connector:** retrieval shouldn't know session details; UI shouldn't own model state; the local server adapter gets the same packed prompt.
- **2026-12-24, LLMService, Expert.** - **Expert:** `LLMService` (423 lines since the 2026-11-05 split moved the Apple Foundation Models class to `AppleFoundationLLMService.swift`, 1,925 lines); `LocalOpenAIServerLLMService`. **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** the local server backend is wrapped in `#if false`, so it is not in the build. Read it as Dormant, not Conditional. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/LLM/LocalOpenAIServerLLMService.swift:14 and :326]`
- **2026-12-24, Matched terms, Dot-connector.** - **Dot-connector:** a diagnostic, not a truth signal. **Corrected 2026-12-24:** the wording only.
- **2026-12-24, Temperature, Expert.** 0.4/0.4/0.3; `samplingMode .topP`.
- **2026-12-24, Partial stream completion, Dot-connector.** trimming removes broken trailing structure; **Corrected 2026-12-24:** (`Docs/USER_CHANGELOG.md`, 5.8)
- **2026-12-24, PCC suppression, heading.** ### PCC suppression cooldown (Support, verified)
- **2026-12-24, PCC suppression, all rungs.** - **Corrected 2026-12-24:** this pause never happens. `suppressPCC` is written and checked for, and nothing calls it, so a cloud request that fails pauses nothing. `[evidence_level: code_verified, confidence: high]` - **Idiot:** after the cloud fails, don't keep knocking. - **Dot-connector:** repeated attempts at an unavailable route waste latency and can loop. - **Expert:** `suppressPCC(for:reason:)` sets `pccSuppressedUntil`; checked by the coordinator and the orchestrator before planning.
- **2026-12-24, when the cloud is picked.** The cloud is picked only if the evidence doesn't fit locally, or the answer is a Deep Think or Maximum one drawn from more than one document, and only if
# Module 11. Agentic, recursive, and multi-session reasoning

Forty concepts. Thinking in loops: when one pass is not enough, plan, search, read, take notes, search again, write, check.

## The ladder

**Like you're five.** For a hard question, the librarian pulls one big pile of cards, and goes back for more when the first ones are only fair. She reads a few cards, writes a short note, and starts the next few with a clean desk and her notes beside her. When the pile runs out, or she's sure she has every part of the question, she writes the answer from her notes and from the cards the notes point to. If her draft still leaves something open, she goes back to the shelves for a few short trips with a three-minute timer.

**Like an idiot.** Deep Think and Maximum search with several phrasings of your question first, up to five, and merge what they find into one pool. Then they read that pool a few passages at a time. Each round is a fresh conversation with the model: here are the next passages, here's what you found so far, here's what's still open. It stops when the pool runs out, when it's sure and nothing new is turning up, or at a hard cap on rounds. The last step writes the answer from the findings and from the passages themselves. The rounds happen on the phone under the default route, and the write-up can go to the cloud, with the same consent as always.

**Like less of an idiot.** The on-device model is small and so is its window: 8,192 tokens on a Mac or a current iPhone, 4,096 before iOS 27.2.1. It can't read a big pool in one go. So the orchestrator works in sessions, each a fresh window, and carries findings between them instead of the raw transcript. A FactBank beside them holds atomic facts with their sources, and decides what's covered, what's new and when to stop. The first search is graded. An excellent pool runs the full loop, a good one runs the chain of sessions, moderate gets one write-up, and a low one first tries more searches. The app shows what it's doing as named phases: planning, searching, expanding, analyzing, synthesizing, refining, reformulating, verifying.

**Average Joe.** Why the notebook instead of just remembering the conversation? Because remembering the conversation is exactly what overflowed: the transcript carried between sessions hit 4,521 tokens on a 4,096 limit and the final draft failed. Why no tools inside the sessions? Same reason: tool schemas cost tokens and tool outputs land in the transcript. Why does the last step read passages again? Because notes lose the exact words and numbers. Through 5.7 the write-up saw only the notes, and since 5.8 it reads the passages they cite as well. Why a wall clock? Only the research rounds after a draft have one, 180 seconds, because each of them searches again.

**Dot-connector.** Three things to hold together. First, the searches happen before the sessions, through module 08's pipeline, once per phrasing, with one more when the first results are only good or fair. The sessions don't search. Second, there are two call sites for recursive research, both after a draft exists, with different iteration caps (five and three), and the only way to know which ran is the denominator in the log's iteration counter; guarding one of them is not guarding both. Third, the loop's stopping target (0.98 for unlimited) is a different number from the mode's verification bar (0.80 for Maximum): one says when to stop reading. The other is read only on Standard's abstain path, so for a Deep Think or Maximum answer the nine gates decide the label.

**Expert.** The run starts because the mode is Deep Think or Maximum or the person pressed Go Deeper. A planning call decides whether documents are needed. A lookup can be answered by the extractor before any session. Up to 5 search phrasings go through module 08's pipeline, the first alone and then two at a time, and are fused into 20 passages, graded, widened by cross-references and graded again.

Deep Think takes `optimizedAgenticConfig()`: 12 to 32 steps by memory, a 0.95 target, the same on every supported device since 5.8. Its chain cuts every session's window from that one pool before session 1: 4 passages on a 4,096-token window and up to 7 on 8,000 or more, whole passages within 3,200 tokens, with 700 tokens out. It runs at most 8 sessions, and fewer when the pool runs out of distinct windows (5 for 20 passages). It can stop from the fifth session when confidence, sub-question coverage and novelty all say so, or earlier when the model writes ANSWER COMPLETE or NOT FOUND IN DOCUMENTS. Each session carries PRIOR FINDINGS, STILL UNANSWERED and a SESSION OBJECTIVE.

Its last step (5.8) reads the passages the findings cite, then other passages it read, beside the notes. The budget is the window less 1,500 tokens for the answer, 450 for the prompt and 256 for safety, which is 1,890 tokens on a 4,096 window and 5,986 on 8,192, and the notes get at most 35% of it. It writes from the notes alone when tokens can't be counted, when nothing fits, or when the picker sends sessions to Private Cloud Compute.

`executeRecursiveResearch` has a time budget of 180 s and a default of 7 iterations; its call sites pass 5 (a draft that reads like a miss or leaves parts open) and 3 (the check after it). The check, `runVerificationLoop`, compares words with no model call, and since 5.8 it retries once at most.

Maximum takes `unlimited`: a 0.98 target and up to 50 sessions scaled to the pool at three passages a session. On an excellent pool it runs its own loop, which never searches again. Its last step reads the top retrieved passages in their own words, up to 3,200 tokens, beside the FactBank, and since 5.8 there's no separate refinement pass after it. On a good pool it runs Deep Think's chain and writes from the findings alone. Helper calls run at temperature 0.7, and sessions at the adaptive profile's or 0.5. Under Hybrid the sessions are pinned to the device and the write-ups go through the post-retrieval planner. With Private Cloud Compute picked in the model picker the sessions can go too. The nine gates then label the answer. `[evidence_level: code_verified, confidence: high, evidence_source: v5.9.0 SessionEvidencePlan.swift:183, AgenticOrchestrator+ReasoningChain.swift:1122-1216, 1268-1283, 1413-1501, AgenticOrchestrator+Maximum.swift:1420-1612, AgenticOrchestrator+Research.swift:64-68, DeviceCapabilityService.swift:1219-1237, RAGService+Agentic.swift:396]`

**Expert's expert.** Recorded hazards in the source, all now fixed but worth knowing because they are the shape of what goes wrong here: citations resolved against the wrong array for the life of the chain; a shorter re-ordered list turning citations past its end into dangling references; a fabricated 0.70 match score hardcoded on the audit snapshot rather than measured, confirmed as exactly 0.7 on all 82 rows of one Deep Think run; the lost-in-middle reorder that interleaves the ranked set so the array reaching the chain is not in rank order. The bank's "Self-RAG" is real code: `runVerificationLoop` with `verifySelfRAG`, a check of words and citations with no model call. And "standard reasoning chain" is a developer setting, off by default, that runs Deep Think's chain inside a Standard answer; it is easy to mistake for the agentic loop in logs.

## Every concept

### Agentic configuration (Conditional, verified)
- **Idiot:** the rules of the loop: how many rounds, how confident, how long.
- **Dot-connector:** an open-ended model loop needs deterministic bounds for battery, heat and quota.
- **Expert:** `AgenticConfig` resolved from mode, device policy and user action before the first step.

### Agentic phase (Conditional, verified) and ThinkingEvent (Support, verified) and Reasoning trace (Support, verified)
- **Idiot:** the loop tells you what it's doing: planning, searching, reading, writing.
- **Dot-connector:** explicit phases make the loop observable and let policy control what's legal next; typed events keep the screen in step with the loop without parsing logs.
- **Expert:** `ThinkingEvent` with phase, title, detail, counters, confidence; emitted through the SDK.

### AgenticOrchestrator (Conditional, verified)
- **Idiot:** the loop's brain.
- **Dot-connector:** planning, retrieval, assessment, reformulation, fact accumulation, synthesis, refinement, verification.
- **Expert:** 8,967 lines across 8 files at 5.9; replaces the single-pass path in Deep Think, Maximum and Go Deeper runs.

### Analyzing phase (Conditional, verified)
- **Idiot:** read what you found.
- **Dot-connector:** extract facts, resolve sources, name what's missing; quantity is not completeness.
- **Expert:** after retrieval and expansion; decides synthesise, reformulate or search again.

### ChainLink (Historical, removed in 5.7)
- **Idiot:** a small note passed from one round to the next.
- **Dot-connector:** the type was written and nothing used it. What crosses sessions is the text of the earlier findings, the open sub-questions and an objective.
- **Expert:** it was in `RAGStructuredResponse` until 2026-11-06.

### Convergence (Conditional, verified) and Evidence-driven stopping (Core, verified)
- **Idiot:** stop when nothing new is turning up.
- **Dot-connector:** coverage, confidence, novelty, contradictions and improvement decide, not a fixed count.
- **Expert:** `AgenticPolicyService` after each pass; can end the loop before the cap.

### Conversation summary (Conditional, verified) and ConversationMemoryService (Conditional, verified) and Memory turn limit (Core, verified)
- **Idiot:** the app remembers the gist of the chat so far, up to a point.
- **Dot-connector:** follow-ups need prior entities and constraints; the whole history would eat the window; the rewrite reads three turns at most.
- **Expert:** consulted before rewriting, updated after answers; `RAGQualityMode` names 5, 10 and 20, and the rewrite caps them at 3.

### Coverage map (Conditional, verified)
- **Idiot:** a checklist of the question's parts.
- **Dot-connector:** the loop needs a concrete definition of "done."
- **Expert:** updated after each fact-analysis pass, checked before synthesis.

### Critique step (Conditional, verified) and Refining phase (Conditional, verified) and Self-RAG (Conditional, design label)
- **Idiot:** read your own draft, find the weak spots, fix them.
- **Dot-connector:** targeted repair beats restarting; this is what the bank calls Self-RAG.
- **Expert:** Self-RAG is `runVerificationLoop` with `verifySelfRAG`, words and citations compared with no model call, one retry through research at most since 5.8. The critique, another word check, runs only for a question that needs no documents (`AgenticOrchestrator+SelfRAG.swift`).

### Default, Fast, Thorough, Unlimited agentic profiles (Conditional, verified)
- **Idiot:** four gears, and only the last one drives a mode.
- **Dot-connector:** fast 2 steps, default 5, thorough 8, unlimited 50; confidence targets 0.70, 0.85, 0.95, 0.98; escalation floors 0.25, 0.35, 0.45, 0.50.
- **Expert:** `AgenticConfig`. Maximum takes unlimited. Deep Think takes `DeviceCapabilityService.optimizedAgenticConfig()`, 12 to 32 steps and 0.95. Default and thorough drive no mode, and fast runs only on a device without Apple Intelligence and in Standard's developer-forced chain.

### Evidence gap (Conditional, verified)
- **Idiot:** the specific thing still missing.
- **Dot-connector:** naming the gap makes the next search targeted.
- **Expert:** from evidence assessment; becomes the next reformulation or subquery.

### EvidenceThread (Core, verified)
- **Idiot:** a saved conversation, per library.
- **Dot-connector:** the user-visible thread persists separately from transient model sessions.
- **Expert:** `EvidenceThread` model, `EvidenceThreadStore`; loaded before memory processing.

### Expanding phase (Conditional, verified)
- **Idiot:** pull in the neighbors.
- **Dot-connector:** the first hit is usually an anchor, not the whole answer.
- **Expert:** cross-references for every pool. For a moderate or low pool only, a "graph expansion" asks the model to name up to 3 entities and searches each (`AgenticOrchestrator+Retrieval.swift`).

### Fact (Conditional, verified), Fact deduplication (Conditional, verified), Fact provenance (Conditional, verified), FactBank (Conditional, verified)
- **Idiot:** the notebook, one fact per line, each with where it came from, no repeats.
- **Dot-connector:** atomic facts can be deduplicated, checked for contradictions and mapped to sources; repeats raise confidence instead of consuming state.
- **Expert:** in Deep Think the bank never reaches a prompt: it decides coverage, novelty and stopping, and the write-up reads the findings and the passages they cite. Maximum reads the bank into its running answers and its final write-up, beside the top passages (`AgenticOrchestrator+Maximum.swift`).

### Hard session cap (Core, verified)
- **Idiot:** an absolute maximum number of rounds.
- **Dot-connector:** protects battery, heat, latency, quota and cancellation even if convergence never comes.
- **Expert:** checked before each session; 50 for unlimited, scaled to the pool, and 8 for Deep Think, where the distinct windows usually end it first.

### LLM call count (Support, verified) and Reasoning-chain token total (Support, verified)
- **Idiot:** how many times the model was asked, and how many tokens that cost in total.
- **Dot-connector:** the size of one session's window says nothing about the whole answer's cost.
- **Expert:** accumulated in `RAGService`, stored in audit metadata.

### Planning phase (Conditional, verified)
- **Idiot:** decide what to look for before looking.
- **Dot-connector:** searching before defining requirements finds relevant passages that still don't answer.
- **Expert:** first phase; identifies subquestions and an initial strategy.

### ReasonedInsight (Historical, removed in 5.7) and ReasonedSynthesis (Historical, removed in 5.7)
- **Idiot:** the note from a reading round, and the final write-up.
- **Dot-connector:** typed forms for both, which nothing used. The sessions and the write-ups are plain text.
- **Expert:** they were in `RAGStructuredResponse` until 2026-11-06.

### Reasoning session (Conditional, verified)
- **Idiot:** one fresh conversation with the model, for one job.
- **Dot-connector:** fresh sessions avoid overflow and separate assessment from answer writing.
- **Expert:** one `LanguageModelSession` per objective; sequential or conditional.

### Recursive RAG (Conditional, verified)
- **Idiot:** several small reads instead of one giant one.
- **Dot-connector:** many small sessions can collectively read more than one can, if only condensed state moves forward.
- **Expert:** `executeRecursiveResearch`, only after Deep Think's chain, on an excellent pool whose coverage fell short or whose draft reads like a miss, and in the Self-RAG retry. Maximum never runs it.

### Reformulating phase (Conditional, verified)
- **Idiot:** ask it differently.
- **Dot-connector:** repeating a failed search can't find a new neighbourhood.
- **Expert:** after gap analysis, before a new search pass.

### Searching phase (Conditional, verified)
- **Idiot:** go look.
- **Dot-connector:** hybrid retrieval for each phrasing of the question, before any session.
- **Expert:** module 08's pipeline, once per search phrasing before the sessions, up to 5, again when the first results grade below excellent, and in research rounds.

### Standard reasoning chain (Conditional, verified)
- **Idiot:** a developer setting that puts Deep Think's chain inside a normal answer.
- **Dot-connector:** bounded, no open-ended retrieval loop; easy to mistake for the agentic path in logs.
- **Expert:** `forceReasoningChain`, off by default; it runs the chain on the `fast` configuration (`RAGService+QueryAnswer.swift:787-790`).

### Synthesizing phase (Conditional, verified)
- **Idiot:** write the answer.
- **Dot-connector:** only after coverage or stopping policy says there's enough.
- **Expert:** Deep Think's reads the findings and the passages they cite. Maximum's reads the FactBank and the top passages. When a Private Cloud Compute plan writes it, the evidence is an envelope minimized from the passages, at most 12,000 characters.

### Verifying phase (Conditional, verified)
- **Idiot:** check it.
- **Dot-connector:** more model calls don't make an answer trustworthy; the gates still run.
- **Expert:** the nine gates run once after the loop and set the label only, Verified when all nine pass with Gate A's floor raised by the mode: no repair, no abstention (`ConfidencePolicyService.swift`).

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, first rung.** **Like you're five.** For a hard question, the librarian doesn't grab one pile and write. She makes a plan, looks, writes down what she found on a notepad, decides what's still missing, looks again, and only writes the answer when the notepad has enough. She has a timer, and she stops when it rings.
- **2026-12-24, the ladder, second rung.** **Like an idiot.** Deep Think and Maximum run the whole search-and-read pipeline in a loop. Each round: pick a sub-question, search, read the results, add facts to a notebook, ask "is that enough?" If not, rewrite the question or split it and go again. It stops when it's confident, when new rounds find nothing new, when 180 seconds are up, or when it hits a hard cap on rounds. All the thinking happens on the phone. Only the final write-up can go to the cloud, with the same consent as always.
- **2026-12-24, the ladder, third rung.** **Like less of an idiot.** The on-device model has a 4,096-token window and it's a small model. It cannot answer a multi-hop question in one shot. So the orchestrator works in sessions, each a fresh window, and carries a FactBank between them: atomic, source-backed facts with provenance, deduplicated, instead of the raw transcript. Escalation into the loop is decided by measured retrieval quality against a profile threshold, not by guessing complexity up front. There are four profiles with a step cap, a confidence target and an escalation threshold each. The loop has named phases (planning, searching, expanding, analyzing, synthesizing, refining, reformulating, verifying) that the UI shows as thinking events.
- **2026-12-24, the ladder, Average Joe.** Why disable tools inside Maximum's sessions? Same reason: tool schemas cost tokens and tool outputs land in the transcript. Why a wall clock? Because thermal will stop a phone before the maths does, and the source says so in a comment.
- **2026-12-24, the ladder, Dot-connector.** First, the loop reuses module 08 for every search; nothing new happens at retrieval, only more of it, driven by evidence gaps. Second, there are two call sites for recursive research
- **2026-12-24, the ladder, Dot-connector, the two numbers.** one says when to stop searching, the other says whether the answer may stand.
- **2026-12-24, the ladder, Expert.** **Expert.** `AgenticConfig` profiles: fast (2 steps, 0.70 confidence, escalate below 0.25), default (5, 0.85, 0.35), thorough (8, 0.95, 0.45), unlimited (50, 0.98, 0.50). Retrieval quality is scored after each expansion; lexical relevance under 0.10 with an invalid semantic intent is a hard exit; semantic mismatch downgrades to moderate through `AgenticPolicyService`. `executeRecursiveResearch`: default max iterations 7, time budget 180 s, per-iteration decision over accumulated context with actions search or answer; call sites pass 5 (fallback on a reasoning miss) and 3 (verification-loop retry). Reasoning chain sessions: light 3, standard 4, deep 5, unlimited 50, each a 4,096-token window; rotating contexts with stride equal to chunks per session. True unlimited reasoning: target 0.98, max 50 sessions scaled to the evidence pool at three chunks per session, FactBank decomposition into subquestions, running synthesis, termination on target, saturation, cancellation or cap, tools disabled inside sessions. Internal calls set `executionContext = .onDeviceOnly`, `allowPrivateCloudCompute = false`, temperature 0.7. Final synthesis goes through `generateWithProperConsent`, which calls the post-retrieval planner. Memory turn limit by mode: roughly 5, 10, 20. Conversation memory summarises older turns. **Corrected 2026-12-24:** 5.8 replaced the per-chip settings and changed both last steps.
- **2026-12-24, the ladder, Expert's expert.** The bank's "Self-RAG" is a design label, not a distinct service; the behaviour is the critique and refine phases plus the gates. And "standard reasoning chain" means a bounded multi-step path inside some Standard answers that does not invoke the full orchestrator; it is easy to mistake for the agentic loop in logs.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** the ladder above describes a loop that does not run that way, in plain words first.
- **2026-12-24, the note after the ladder, in plain words.** **In plain words, corrected.** The librarian pulls one pile of cards, once, at the start. She does not go back to the shelves between rounds. Each round she reads the next few cards from that same pile, writes a short note, and starts the next round with a clean desk and her notes. She stops when the pile runs out, or when she is sure, has covered every part of the question and is learning nothing new, all at once. Only after she has written a draft, and only if it leaves parts of the question open, does she go back to the shelves, for a few short trips with a 3-minute timer. For a question that asks for one exact value, she may copy the value straight from the source and never start the rounds at all.
- **2026-12-24, the note after the ladder, what the code does.** **What the code does.** The loop starts because the person chose Deep Think or Maximum or pressed Go Deeper. Planner escalation is off while Apple's model writes the answers. An on-device planning call, a guided generation with a heuristic plan as its fallback, decides whether documents are needed. A lookup can be answered by the extractor before any session, with no model call of its own and no gates. Retrieval runs once, before the sessions: up to 5 search phrasings each go through module 08's pipeline, fused into 20 passages, graded, widened by cross-reference resolution and graded again, and only an excellent or good grade enters a chain (moderate gets one synthesis, and low first tries speculative candidates, the best of which can be the answer). Deep Think's chain cuts every session's window from that one pool before session 1, 4 passages on a 4,096-token window and up to 7 on 8,000 or more, sized from the window the device reports where the OS can count tokens, with extracted sentences as the fallback. It runs at most 8 sessions on every device, and fewer when the pool runs out of distinct windows (5 for 20 passages). It stops then, or before a session from the fifth when confidence, sub-question coverage and novelty exhaustion all clear at once, or when the model writes ANSWER COMPLETE or NOT FOUND IN DOCUMENTS from the second session, or when a session still fails after its retries. The 180 seconds bound only the research rounds after the chain, and nothing in the loop reads the thermal state. Sessions carry PRIOR FINDINGS (up to 1,200 characters), STILL UNANSWERED (up to 3 open sub-questions) and a SESSION OBJECTIVE, and the FactBank's text reaches a prompt only in Maximum. Tools are off in every Deep Think and Maximum session and synthesis. Under the default Hybrid route the sessions are pinned to the device and the syntheses can be planned to Private Cloud Compute, and with Private Cloud Compute picked in the model picker the sessions can go too. Deep Think does not use the four profiles: it takes the device's configuration (A17 Pro 5 steps and 0.85, A18 8 and 0.90, A19 10 and 0.92, the ultra tier 12 to 32 by memory and 0.95, where the ultra tier is a Mac from the M2 or the M1 Ultra, an iPad Pro from the M2 or an iPhone from the A20), and Maximum takes unlimited. Maximum's own loop reads 3 unread passages a session and never searches again, because its re-retrieval branch cannot be reached. The helper calls run at temperature 0.7, and the sessions at the adaptive profile's temperature or 0.5. Self-RAG is real code (`runVerificationLoop`): a lexical relevance score and a citation score (a citation counts when its passage holds at least 30 percent of the words of 4 or more letters in the 50 characters before it), with no model call, and at most 2 retries through research, since the third retry verdict ends it. It does not run when research has replaced the synthesis. The nine gates do not run on these answers in the shipped 5.6, and from 5.7 they set the label only, Verified when all nine pass. The standard reasoning chain runs only with the developer setting `forceReasoningChain` on, and it then runs Deep Think's chain on the `fast` configuration. `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md`, section 19, has every number with its file and line. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/Agentic/AgenticOrchestrator.swift:138-146 and AgenticOrchestrator+SelfRAG.swift:200-218 (the planning call), AgenticOrchestrator.swift:362-377 (cross-references), :385-984, :884-910 (speculative candidates), AgenticOrchestrator+Retrieval.swift:785-1139, AgenticOrchestrator+Research.swift:64, AgenticOrchestrator+SelfRAG.swift:468-704, :855-924 (citations), AgenticOrchestrator.swift:621 and :640 (research returns before the check), AgenticOrchestrator+ReasoningChain.swift:303-628, :623-830 (retries and a failed session), :839-849, AgenticOrchestrator+Maximum.swift:724-825, AgenticOrchestrator+MultiChain.swift:177-217, RAGService+Agentic.swift:27-81, :87-228, OpenIntelligence/Services/Query/Analysis/QueryExecutionPlannerService.swift:75-103 and :355-455, OpenIntelligence/Services/RAG/Tuning/AgenticPolicyService.swift:294-332, OpenIntelligence/Services/RAG/Orchestration/RAGService+AgenticQuery.swift:124-300, RAGService+AgenticQuery.swift:426-435, RAGService+AgenticQuery.swift:801-825, RAGService+QueryAnswer.swift:649-694 and RAGService+QueryPipeline.swift:655, OpenIntelligence/Services/RAG/Orchestration/QueryRuntimeCoordinator.swift:202-229, OpenIntelligence/Services/Infrastructure/Monitoring/DeviceCapabilityService.swift:1063-1111 and :1115-1530 (the tier tables)]`
- **2026-12-24, ThinkingEvent, Dot-connector.** keep the UI honest without parsing logs **Corrected 2026-12-24:** the wording only.
- **2026-12-24, AgenticOrchestrator, Expert.** 8,587 lines across 8 files after the 2026-11-05 split; replaces the single-pass path in Deep Think, Maximum, forced and escalated runs.
- **2026-12-24, AgenticOrchestrator, Dot-connector.** - **Dot-connector:** planning, repeated retrieval, assessment, reformulation,
- **2026-12-24, ChainLink.** ### ChainLink (Conditional, verified) - **Idiot:** a small note passed from one round to the next. - **Dot-connector:** reasoning, condensed insight, next focus, cumulative confidence; a bounded state instead of a transcript. - **Expert:** structured output in `RAGStructuredResponse`; produced by one session, consumed by the next. **Corrected 2026-10-20:** the type was defined and referenced nowhere, so read it as Dormant. What crosses sessions is the prose of earlier insights (`Core/Models/RAGStructuredResponse.swift@b914298b:278`). (Removed 2026-11-06: it had no reader; the type no longer exists.) `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rwE 'ChainLink|ReasonedInsight|ReasonedSynthesis|ReasonedAnswer' OpenIntelligence: no hits after removal]`
- **2026-12-24, Self-RAG, Expert.** - **Expert:** after synthesis, before refinement or abstention; can precede another verification pass. **Corrected 2026-10-20:** the critique, a word check with no model call, runs only on the path for a question that needs no documents (`AgenticOrchestrator+SelfRAG.swift:136` and `:221-263`). Self-RAG is a real check, `runVerificationLoop` with `verifySelfRAG`, lexical and with no model call (`:468-692`).
- **2026-12-24, the four profiles, Idiot.** - **Idiot:** four gears.
- **2026-12-24, the four profiles, Expert.** - **Expert:** `AgenticConfig` in `AgenticOrchestrator`; unlimited carries the "thermal will stop us first" comment. **Corrected 2026-10-20:** only unlimited drives a mode (Maximum). Deep Think takes `DeviceCapabilityService.optimizedAgenticConfig()` instead, default and thorough drive no mode, and fast runs only on a device without Apple Intelligence and in Standard's developer-forced chain (`RAGService+AgenticQuery.swift:426-435`, `DeviceCapabilityService.swift:1063-1111`, `RAGService+Agentic.swift:32`).
- **2026-12-24, Expanding phase, Expert.** - **Expert:** parents, siblings, cross-references, entities, graph neighbours, broader candidates. **Corrected 2026-10-20:** the entity index is never filled. The agentic "graph expansion", for a moderate or low pool only, asks the model to name up to 3 entities and searches each (`AgenticOrchestrator.swift:328-343`, `AgenticOrchestrator+Retrieval.swift:1403-1474`).
- **2026-12-24, FactBank, Dot-connector.** repeats raise confidence instead of consuming state; the bank is what makes fresh sessions possible. **Corrected 2026-12-24:** in Deep Think the findings carry the state, not the bank.
- **2026-12-24, FactBank, Expert.** - **Expert:** initialised after planning, updated after analysis, consumed by final synthesis; provenance reused for citations. **Corrected 2026-10-20:** in Deep Think the bank is never put into a prompt. It holds at most 1,500 characters and decides coverage, novelty and stopping, and the final synthesis reads the findings instead. Only Maximum reads the bank into its running answers and final synthesis (`AgenticOrchestrator+Maximum.swift:99`, `:1310`, `:1370`, `AgenticOrchestrator+ReasoningChain.swift:1197-1274`).
- **2026-12-24, Hard session cap, Expert.** - **Expert:** checked before each session; 50 for unlimited, scaled to the pool. **Corrected 2026-10-20:** for Deep Think the cap is min(8, sessions + 4), which is 8 on every device, and the distinct windows usually end it first (`AgenticPolicyService.swift:304`, `AgenticOrchestrator+ReasoningChain.swift:460`).
- **2026-12-24, LLM call count, Dot-connector.** - **Dot-connector:** one 4,096 window per session says nothing about the whole answer's cost. **Corrected 2026-10-20:** the window is the one the device reports, 4,096 on the owner's iPhone and 8,192 on his Mac.
- **2026-12-24, ReasonedInsight and ReasonedSynthesis.** ### ReasonedInsight (Conditional, verified) and ReasonedSynthesis (Conditional, verified) - **Idiot:** the note from a reading round, and the final write-up. - **Dot-connector:** insight: analysis, one key point, discovered terms, confidence. Synthesis: key points, confidence, sources, reconciled rather than concatenated. - **Expert:** structured types in `RAGStructuredResponse`. **Corrected 2026-10-20:** both were defined and referenced nowhere, so read them as Dormant. The syntheses write plain text. (Removed 2026-11-06: neither had a reader; `Core/Models/RAGStructuredResponse.swift@b914298b:238-278` held them and neither type exists now.) `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rwE 'ChainLink|ReasonedInsight|ReasonedSynthesis|ReasonedAnswer' OpenIntelligence: no hits after removal]`
- **2026-12-24, Recursive RAG, two rungs.** - **Idiot:** several small searches and reads instead of one giant one. - **Dot-connector:** many 4,096-token sessions
- **2026-12-24, Recursive RAG, Expert.** - **Expert:** begins after planning, ends with synthesis over accumulated state; `executeRecursiveResearch` with its two call sites. **Corrected 2026-10-20:** the research rounds run only after Deep Think's chain, on an excellent pool whose coverage fell short or whose answer reads like a miss, and in the Self-RAG retries. Maximum never runs them (`AgenticOrchestrator.swift:527-633`, `AgenticOrchestrator+SelfRAG.swift:547`).
- **2026-12-24, Searching phase, Dot-connector.** - **Dot-connector:** hybrid retrieval for the current sub-question; grounded before claims.
- **2026-12-24, Searching phase, Expert.** - **Expert:** module 08's pipeline invoked per sub-question. **Corrected 2026-10-20:** it is invoked once per search phrasing before the sessions, up to 5, and again only in research rounds. Sessions do not search.
- **2026-12-24, Standard reasoning chain, Idiot.** - **Idiot:** a little bit of structured thinking inside a normal answer.
- **2026-12-24, Standard reasoning chain, Expert.** - **Expert:** in `RAGService` after context selection, before verification. **Corrected 2026-10-20:** it runs only when the developer setting `forceReasoningChain` is on, off by default, and it then runs Deep Think's chain on the `fast` configuration (`RAGService+QueryAnswer.swift:649-694` and `RAGService+QueryPipeline.swift:655`, `RAGService+Agentic.swift:27-81`).
- **2026-12-24, Synthesizing phase, Expert.** - **Expert:** consumes the FactBank; goes through the post-retrieval plan. **Corrected 2026-10-20:** Deep Think's synthesis reads the sessions' findings (at most 3,000 characters) and, on the device, no passages, and Maximum's reads the FactBank and recent insights. Both go through the post-retrieval plan, and a PCC plan adds an envelope minimized from the passages, at most 12,000 characters (`AgenticOrchestrator+ReasoningChain.swift:1262-1270`, `AgenticOrchestrator+Maximum.swift:1450`, `RAGService+Agentic.swift:263-290`).
- **2026-12-24, Verifying phase, Expert.** - **Expert:** `VerificationGateService` after synthesis or refinement; can trigger repair or abstention. **Corrected 2026-10-20:** on Deep Think and Maximum answers the gates do not run in the shipped 5.6. From 5.7 they run once after the loop and set the label only, Verified when all nine pass with Gate A's floor raised by the mode: no repair, no abstention (`RAGService+AgenticQuery.swift:801-825`, `RAGService+Generation.swift:979-1027`, `ConfidencePolicyService.swift:26-46`).
- **2026-12-24, the five-year-old's version.** the librarian pulls one big pile of cards, once. She reads
- **2026-12-24, the conversation memory entry.** roughly 5, 10 or 20 turns by mode, older ones summarized.
# Module 12. Verification, grounding, confidence, and abstention

Forty concepts. The nine checks: deterministic gates that read the finished answer and label it, one check by the model since 5.8, and what the app says when an answer doesn't hold up.

## The ladder

**Like you're five.** After the writer finishes, a very grumpy checker reads every sentence and asks: is this actually on one of the cards? Does this number match? Is this even about the same thing? She doesn't change a word. She puts a label on the answer, and she keeps a list underneath of what she could and couldn't find on a card. In the quick mode, if her score for the whole answer is too low, the phone says "I don't have enough to answer that" instead of showing it.

**Like an idiot.** The model can invent. So after it writes, nine rule-based checks run in a fixed order. A: was the search even confident? B: does every claim cite something? C: do the numbers exist in the sources? D: do the sources contradict each other? E: does the answer's meaning stay close to its evidence? F: are quotes real? G: is the output usable? H: does it answer the whole question? I: is the evidence from the right domain? No check changes the answer's words. Claims it can't support are marked as not found in the Fact Check list under the answer (through 5.9 Standard left them off the list), and the answer is labeled. Since 5.8 a tenth check asks the on-device model one thing: does this answer the question? Standard is the mode that can hold an answer back: it does that when a check fails and the overall score is under its bar.

**Like less of an idiot.** The gates work on a structured answer: atomic claims with evidence IDs, which is what makes B mechanically checkable. Three gates are called critical: retrieval confidence, numeric sanity and semantic grounding. That sets a flag which adds the reason to the answer's list of gaps and decides nothing else. Gate E is the interesting one: it embeds the answer and compares it with its best source chunk. The answer has to be at least 80% as close to that chunk as the question is, and no lower than 0.25, and when Gate B supports every claim that settles the 80% part. In Standard, confidence comes from the retrieval scores. In Standard the gates' own score is compared with a bar. Fidelity is a separate label: whether the sources support the visible text, shown as Source-Locked, Partially Supported or Not Enough Evidence. The percentage beside it is the passage match, how close the passages are to the question. Touchy queries (medical, legal, financial, safety, dosage) raise the bars.

**Average Joe.** Why is confidence different from fidelity? Because they answer different questions. Confidence is "how sure is the app overall." Fidelity is "does the text on screen match the sources it cites." A confident answer with low fidelity is exactly the failure the gates exist to catch. Why is "not found" checked too? Because saying something isn't in the documents is itself a claim, and it should not be issued after a shallow miss. And why calibrate at all? Because raw scores from different stages live on different scales and are overconfident; the displayed percentage is a heuristic policy, not a proven probability.

**Dot-connector.** Where the gates sit: once, after the answer is written. A failed gate starts no rewrite. A source-only fallback can construct an extractive answer from source sentences when generative grounding fails, which is why "abstain" isn't the only alternative to a bad answer. An answer-replacement guard stops a later stage from swapping a strong extractive answer for a weaker generated one. And domain isolation compares the question's field with the passages' fields, so shared words across medicine, law and engineering can't pass for evidence. The check on whether the answer answers the question is new in 5.8 and it's the model's: full, partial or none. None marks the answer as not supported. In Standard the check comes before the gates, and anything short of full makes the app write the answer again once and keep the better one.

**Expert.** `VerificationGateService`, an actor. Config: `tauNormal` 0.40 (lowered from 0.55 because keyword-heavy queries carry low semantic scores even when BM25 found the right content), `tauTouchy` 0.55, margin `mu` 0.03, semantic grounding 0.50; touchy categories medical, legal, financial, safety, dosage, drug, medication; strict profile 0.65, 0.75, 0.10, 0.60 with regulatory and compliance added. Gate A: top rerank score ≥ tau; the margin between the first two is recorded and decides nothing. Gate B: each claim cites at least one evidence ID; verdicts supported, partial, unsupported. Gate C: numbers must appear in the candidate set, using the full set rather than the packed context because the model may cite a trimmed chunk; numeric-unit checks compare units and qualifiers. Gate D: contradiction sweep including negation indicators. Gate E: response embedding versus best source, plus topical alignment and relative grounding. Gate F: quote spans exist at the attributed location. Gate G: empty, malformed, repetitive, truncated. Gate H: facets versus claims and missing fields, and it passes by default in Standard, which gives it no answer intent. Gate I: `DomainIsolationService`, with a scientific-domain claim check. `ConfidencePolicyService` resolves thresholds and calibration parameters (slope, intercept, penalties, conservative set) per intent, touchy status and mode; `ConfidenceCalibrationService` applies them; mode bars 0.50, 0.60, 0.80. `SourceOnlyAnswerService` builds extractive fallbacks and verifies absence assertions; for a lookup whose gates did not pass, its two on-device sessions can replace the answer.

What happens to a failure depends on the mode. Standard holds the answer back when reliability mode is off (it is on by default) or the gates' overall score is under the bar, 0.50, or 0.25 for a lookup; otherwise it shows the answer marked Unverified. Deep Think and Maximum have had the gates since 5.7, after the loop and for the label only, with Gate A's floor raised to 0.45 and 0.50. `AnswerResponsivenessJudge` (5.8) is one on-device call over at most 4,000 characters of the answer: `none` lowers the label, `partial` adds a warning. Verified needs all nine gates, at least one supported claim when Fact Check has any, and an answer that answers the question. It drops to partial when only some claims hold, when one gate could not judge, or when only Gate E failed and Fact Check supported at least one claim. `[evidence_level: code_verified, confidence: high, evidence_source: v5.9.0 RAGService+QueryExits.swift:605-634, VerificationOutcome.swift:25-120, AnswerResponsivenessJudge.swift:78-140, RAGService+AnswerResponsiveness.swift]`

**Expert's expert.** The bar for Maximum was 0.98, a number no answer reached; it is 0.80. Neither it nor Deep Think's 0.60 is read any more, because only Standard has the step that compares a score with a bar. The `tauNormal` history (0.55 to 0.40) is the same lesson from the other side: a bar tuned to one query shape starves another. Gate E is the one gate that runs a model, the embedder, and its 0.25 floor is a cosine on the same 384-dimension space the retrieval uses, so a library embedded with a different provider changes what "grounded" means. And the calibration caveat is not decoration: no held-out outcome frequencies have been collected, so an on-screen 80% is a policy output, and saying otherwise when you explain it to somebody would be the kind of claim this app was built to refuse.

## Every concept

### Absence assertion (Core, verified)
- **Idiot:** "it's not in here" has to be earned.
- **Dot-connector:** not-found is a factual claim; it needs broad retrieval and search checks behind it.
- **Expert:** verified before final abstention wording in `SourceOnlyAnswerService`; `AbsenceAssertionTests`.

### Abstention (Core, verified) and Abstention threshold (Core, verified)
- **Idiot:** the app says no rather than guessing, and in Standard there's a bar it has to clear.
- **Dot-connector:** a valid no-answer outcome is what stops every retrieval miss from becoming a hallucination.
- **Expert:** before generation, when the search finds nothing usable; and in Standard after the gates, when a gate failed and the overall score is under the bar, or reliability mode is off. Thresholds from `ConfidencePolicyService`, stricter for touchy queries.

### Answer replacement guard (Core, verified)
- **Idiot:** don't replace a good answer with a worse one.
- **Dot-connector:** multi-stage pipelines can regress after producing a correct extractive answer.
- **Expert:** evaluated when agentic, source-only or formatting paths propose a replacement; `AnswerReplacementGuardTests`.

### Bibliography penalty (Core, verified)
- **Idiot:** the reference list doesn't count as an answer.
- **Dot-connector:** it contains the query terms and the author names and states none of the findings.
- **Expert:** `ReferenceListDetector` output applied during retrieval or verification; `BibliographyPenaltyTests`.

### Calibration caveat (Core, documented) and Calibration parameters (Core, verified) and Confidence calibration (Core, verified) and Confidence policy (Core, verified)
- **Idiot:** the confidence number is adjusted to be more careful, and it's still not a real probability.
- **Dot-connector:** slope, intercept, penalties and a conservative set, chosen per intent, touchy status and mode; applied after verification; never validated against outcome frequencies.
- **Expert:** `ConfidencePolicyService` picks, `ConfidenceCalibrationService` applies; `Docs/EVALS.md` records the caveat.

### Claim verification verdict (Core, verified), Supported claim (Core, verified), Partially supported claim (Core, verified), Unsupported claim (Core, verified)
- **Idiot:** every sentence gets a grade: yes, partly, no.
- **Dot-connector:** one global confidence hides which assertions are reliable; partial keeps useful content while lowering trust; an unsupported claim is listed as not found in your documents from 5.9.1, where Standard took it off the list and named it as a gap through 5.9.
- **Expert:** produced by Gate B, stored per claim on `StructuredAnswer`, shown as Fact Check. The answer's text stays as written.

### Critical gate (Core, verified)
- **Idiot:** three checks are marked as the ones that matter most, and the mark adds a line to the gaps.
- **Dot-connector:** retrieval confidence, numeric sanity, semantic grounding.
- **Expert:** a failed critical gate sets an abstain flag that adds its reason to the gaps. What decides is a gate failing at all, and the overall score.

### DomainIsolationService (Core, verified) and Gate I: Domain Isolation (Core, verified) and Scientific-domain claim check (Conditional, verified)
- **Idiot:** don't let a car manual "support" a medical claim because both say "pressure."
- **Dot-connector:** classifies the question's domain and the passages', and fails when they don't fit; research text gets special handling for methods, results and bibliography language.
- **Expert:** `DomainIsolationService.assess(query:chunks:answerIntent:)`, run with the other gates; it reads the question and the passages, not the claims.

### Evidence-first mode (Core, verified) and Source-only verification (Core, verified) and SourceOnlyAnswerService (Core, verified)
- **Idiot:** the sources are the boss; the writer only rearranges them.
- **Dot-connector:** reverses generate-then-find-citations; the answer must be reconstructible from source sentences; when generation fails, an extractive answer beats a guess.
- **Expert:** `SourceOnlyAnswerService` builds or validates from source sentences, for a lookup whose gates did not pass and as the fallback after a failed generation. When it keeps an answer whose claims it could not support, the answer reads Unverified (5.9).

### Fidelity (Core, verified), Source-Locked (Core, verified), Partially Supported (Core, verified), Not Enough Evidence (Core, verified)
- **Idiot:** the badge: fully backed, partly backed, not enough.
- **Dot-connector:** fidelity is source support specifically, distinct from confidence; the three states expose mixed support instead of one green badge.
- **Expert:** `SourceFidelityStatus` derived after verification.

### Gate A: Retrieval Confidence (Core, verified)
- **Idiot:** was the search good enough to answer from at all?
- **Dot-connector:** no phrasing compensates for an evidence set that never found the answer.
- **Expert:** top rerank ≥ tau (0.40 or 0.55), 0.05 more in Deep Think and 0.10 in Maximum; the margin is information only; marked critical.

### Gate B: Evidence Coverage (Core, verified)
- **Idiot:** does every sentence point at a card?
- **Dot-connector:** an answer can cite globally while individual claims float.
- **Expert:** decomposes into claims; assigns verdicts.

### Gate C: Numeric Sanity (Core, verified) and Numeric-unit verification (Core, verified)
- **Idiot:** the numbers, with their units, must be in the sources.
- **Dot-connector:** 5 mg and 5 mL are not the same; "maximum" versus "typical" changes the claim; a digit change inverts meaning.
- **Expert:** checked against the full candidate set; critical.

### Gate D: Contradiction Sweep (Core, verified)
- **Idiot:** do the sources disagree with each other?
- **Dot-connector:** a high-similarity source can still contradict another.
- **Expert:** includes negation-indicator checks; counts toward the overall score.

### Gate E: Semantic Grounding (Core, verified)
- **Idiot:** does the answer mean what the sources mean?
- **Dot-connector:** token overlap misses paraphrased fabrication; embedding comparison catches drift.
- **Expert:** response embedding versus best source, floor 0.25 and at least 80% as close as the question, plus topical alignment; marked critical; one run of the embedder. When it's the only gate that fails and Fact Check supported at least one claim, the label is partial, not Unverified (5.8).

### Gate F: Quote Faithfulness (Core, verified) and Quote-span verification (Core, verified)
- **Idiot:** if the answer spells out an abbreviation, the documents had better agree.
- **Dot-connector:** a paper can define two abbreviations, and a model can swap them.
- **Expert:** finds "full term (ABBR)" in the answer and compares it with what the passages define. It doesn't check quotation marks.

### Gate G: Generation Quality (Core, verified)
- **Idiot:** is the output even usable?
- **Dot-connector:** grounded but truncated or malformed still fails as a response.
- **Expert:** repetition, in answers of 25 words or more.

### Gate H: Answer Completeness (Core, verified) and Missing-information list (Core, verified)
- **Idiot:** did it answer the whole question, and what's missing?
- **Dot-connector:** partial coverage presented as complete misleads; naming the gap makes a refusal useful.
- **Expert:** three signs (a multi-part question backed by one section, a comparison that covers one side, a short answer to a list question), and it always passes in Standard. Whether the answer answers the question is a separate check by the on-device model (`AnswerResponsivenessJudge`, 5.8); `missing` populated during extraction, completeness and `StructuredAnswer` construction.

### Precision lock (Conditional, verified)
- **Idiot:** when the exact value is nailed, don't let the writer touch it.
- **Dot-connector:** paraphrase degrades exact values.
- **Expert:** triggered by extractive scoring thresholds before synthesis; `EvidenceScoringPolicyService` and `SourceOnlyAnswerService`.

### Raw confidence (Core, verified)
- **Idiot:** the unadjusted score.
- **Dot-connector:** an internal signal from model output, retrieval scores, claim support or extraction strength; not a probability.
- **Expert:** passed to calibration and UI mapping.

### Reliability mode (Core, verified)
- **Idiot:** the "be careful" setting.
- **Dot-connector:** favors grounded fallback, verification and explicit uncertainty over permissive output.
- **Expert:** read by `QueryRuntimeCoordinator`.

### Verification configuration (Core, verified) and VerificationGateService (Core, verified)
- **Idiot:** the rulebook and the checker.
- **Dot-connector:** one centralised threshold bundle so no answer path uses a contradictory standard; the checker sets the label.
- **Expert:** 0.40 / 0.55 / 0.03 / 0.50 default; strict 0.65 / 0.75 / 0.10 / 0.60; an actor that runs once, after the answer is written.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the opening line.** deterministic gates that decide whether the generated answer is allowed to stand, and what the app says when it isn't.
- **2026-12-24, the ladder, first rung.** Anything that isn't on a card gets crossed out. If too much is crossed out, the phone says "I don't have enough to answer that" instead of guessing.
- **2026-12-24, the ladder, second rung.** Failed claims are removed or marked unsupported. If too little survives, the app abstains. **Corrected 2026-12-24:** (`RAGService+QueryExits.swift:605-634`)
- **2026-12-24, the ladder, third rung, critical gates.** Some gates are critical: retrieval confidence, numeric sanity and semantic grounding can each force abstention alone.
- **2026-12-24, the ladder, third rung, the bar.** Confidence is then calibrated from retrieval scores, gate results and session depth, and compared against a mode-dependent bar.
- **2026-12-24, the ladder, third rung, fidelity.** Fidelity is a separate number: how well the cited sources support the visible text, shown as Source-Locked, Partially Supported or Not Enough Evidence. **Corrected 2026-12-24:** (`SourceFidelityStatus.swift:20-22, :110`; the percentage was renamed in 5.9)
- **2026-12-24, the ladder, Average Joe.** Confidence is "how sure are we overall." **Corrected 2026-12-24:** the wording only.
- **2026-12-24, the ladder, Dot-connector, where the gates sit.** after a draft answer and before it is accepted, sanitised, or replaced.
- **2026-12-24, the ladder, Dot-connector, domain isolation.** And domain isolation runs on claim-evidence pairs so shared words across medicine, law and engineering can't create false support. **Corrected 2026-12-24:** 5.8 added the check (`AnswerResponsivenessJudge.swift`, `VerificationOutcome.swift`).
- **2026-12-24, the ladder, Expert, Gate A.** Gate A: top rerank score ≥ tau and top-one minus top-two ≥ mu. **Corrected 2026-12-24:** (`VerificationGateService.swift:311-338`)
- **2026-12-24, the ladder, Expert, Gate H.** Gate H: facets versus claims and missing fields.
- **2026-12-24, the ladder, Expert, what a failure does.** `SourceOnlyAnswerService` builds extractive fallbacks and verifies absence assertions.
- **2026-12-24, the ladder, Expert's expert.** The bar for Maximum was 0.98 until every Maximum answer failed verification; it is 0.80.
- **2026-12-24, the ladder, Expert's expert, Gate E.** Gate E is the one gate that costs an inference, **Corrected 2026-12-24:** the wording only.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** the ladder above gives the gates more power than the code does. **In plain words, corrected.** The checker reads the finished answer once and puts a label on it. She does not change the words you read and never sends the answer back to be rewritten. The claims she could not match to a passage drop off the fact-check list under the answer. In Standard she holds the answer back only when the strict setting is off or her overall score is low, and otherwise you see the answer marked Unverified. In the shipped 5.6 she never looks at Deep Think or Maximum answers, and from 5.7 she labels them too. **What the code does.** The nine gates run once, after generation, Gate I with the others. A failed gate changes no word of the answer shown and starts no retry, but the claims Gate B could not support leave the structured answer's claim list (under FACT CHECK) and are listed as gaps. Standard abstains only when reliability mode is off (on by default) or the gates' overall confidence is under the mode's bar, which is halved for a lookup with a floor of 0.25, and otherwise shows the answer marked Unverified. The critical gates (A, C, E) set an abstain flag that decides nothing and only adds its reason to the answer's list of gaps. Gate H passes by default in Standard, because Standard gives it no answer intent. Gate I compares the question's domain with the evidence's, not claim-evidence pairs. For a lookup whose gates did not pass, the source-only check (two on-device sessions) can replace the answer. Deep Think and Maximum answers get no gates in the shipped 5.6, and from 5.7 the gates set their label only, Verified when all nine pass, with Gate A's floor raised to 0.45 in Deep Think and 0.50 in Maximum. The 0.60 and 0.80 bars are read only on Standard's abstain path, so the Maximum bar's history above is about a gate step those answers do not reach. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Safety/VerificationGateService.swift:63-73, :250-260, :979-990, :1036-1050, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryAnswer.swift:330, RAGService+QueryExits.swift:596-653, RAGService+QueryAnswer.swift:851-859, :364-387, RAGService+AnswerFinishing.swift:1043-1060, RAGService+QueryPreparation.swift:78, RAGService+AgenticQuery.swift:801-825, RAGService+Generation.swift:979-1027, OpenIntelligence/Core/Models/StructuredAnswer.swift:955-1048, OpenIntelligence/Services/RAG/Tuning/ConfidencePolicyService.swift:26-54, OpenIntelligence/Services/Infrastructure/Configuration/SettingsStore.swift:534-535, the v5.6.0 tag (2bee971)]`
- **2026-12-24, Abstention, Expert.** - **Expert:** before generation, after a critical gate fails, after failed refinement, or at calibration; threshold from `ConfidencePolicyService`, stricter for touchy queries and higher modes.
- **2026-12-24, Abstention, Idiot.** and the bar for that gets higher in the harder modes.
- **2026-12-24, Claim verdicts, two rungs.** - **Dot-connector:** one global confidence hides which assertions are reliable; partial keeps useful content while lowering trust; unsupported must not survive on plausibility. - **Expert:** produced by Gate B, stored per claim on `StructuredAnswer`; unsupported triggers removal, refinement or abstention.
- **2026-12-24, Critical gate, Idiot.** - **Idiot:** some checks can fail the whole answer on their own.
- **2026-12-24, Critical gate, Expert.** - **Expert:** critical status interpreted when gate results are combined.
- **2026-12-24, DomainIsolationService, Dot-connector.** - **Dot-connector:** classifies claim and evidence domains and blocks incompatible support;
- **2026-12-24, DomainIsolationService, Expert.** - **Expert:** runs after evidence mapping, before final verdicts; can remove or abstain on contaminated claims.
- **2026-12-24, Evidence-first mode, Expert.** - **Expert:** resolved before generation by `GroundedAnswerPolicy`; `SourceOnlyAnswerService` builds or validates from source sentences and may replace a failed generative answer before abstention. `GroundedAnswerPolicy` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, Gate A, Expert.** - **Expert:** top rerank ≥ tau (0.40 or 0.55), margin ≥ 0.03; critical.
- **2026-12-24, Gate D, Expert.** - **Expert:** includes negation-indicator checks; contributes to confidence or abstention.
- **2026-12-24, Gate E, Expert.** plus topical alignment and relative grounding; critical; one inference.
- **2026-12-24, Gate H, Expert.** - **Expert:** facets versus claims; `missing` populated
- **2026-12-24, VerificationGateService, Expert.** an actor that runs after the draft and before acceptance, sanitisation or replacement.
- **2026-12-24, VerificationGateService, Dot-connector.** so no answer path uses a contradictory standard; the checker is the final enforcement boundary.
- **2026-12-24, Gate E and confidence.** it embeds the answer and compares it with its best source chunk; below 0.50 the answer is semantically ungrounded. Confidence is then calibrated from retrieval scores, gate results and session depth.
- **2026-12-24, Gate D.** do the sources disagree with each other or with the answer?
- **2026-12-24, Gate F.** if it's in quotes, it had better be there.
- **2026-12-24, Gate F, the dot-connector.** a fake quote with a real citation is worse than an uncited paraphrase.
- **2026-12-24, Gate F, the expert line.** spans checked at the attributed location or an accepted normalized match; abbreviation cross-contamination handled.
- **2026-12-24, Gate G.** empty, malformed, repetitive, truncated checks over the structure.
- **2026-12-24, Gate H.** facets versus claims, and it passes by default in Standard.
# Module 13. Response structure, provenance, rendering, and observability

Thirty-five concepts. What comes back and how you can inspect it: typed answers, citations that name a chunk with its page and a quote, the route badge, and the trace that records every stage.

## The ladder

**Like you're five.** The answer comes back with little sticky notes on every sentence that point to the card each fact came from, with its page and a short quote; tapping a note opens the document itself, on that page, with the words marked. There's a label saying where the writer sat. And there's a diary of everything the librarian did, in case something looks wrong.

**Like an idiot.** The response is not a string. It's a structured answer: claims with evidence IDs, evidence records with a page and a short quote, a refuse flag, a missing-information list, the answer type. A citation names a chunk by its ID; ingestion does record each chunk's character offsets, but no citation carries them. Tapping a citation opens the document at the passage and highlights it, in any kind of file (5.8). The app finds the words again when you tap, and a line says whether it found them word for word, in part, or not at all. The badge shows which model completed the answer, from the receipt. The diagnostics show how many chunks were found, kept, dropped and packed. A trace log on disk records every stage with timings. `[evidence_level: code_verified, confidence: exact, evidence_source: StructuredAnswer.swift:65-117, 440-444, 847; RAGStructuredResponse.swift:28-29, 49-50; SemanticChunker+Boundaries.swift:477-479 and DocumentChunk.swift:117-118, where the offsets are stored and never cited; GroundedAnswerView.swift:31-67; DocumentDetailsView.swift:163-191; corrected 2026-09-29 here, in the first rung and in the summary line from citations to "character ranges" and "the exact line"]`

**Like less of an idiot.** Two layers. Internally `RAGResponse` carries answer text, retrieved chunks, confidence, abstention, reasoning trace, metadata and diagnostics; `StructuredAnswer` is the durable claim-oriented contract between generation, verification, storage and rendering. Externally the SDK exposes `OIQueryResult`, `OICitation` and `OIQueryProgressEvent` so other clients get the same provenance without the app's SwiftUI types. Evidence quotes are capped around 240 characters. Everything is persisted into a per-library evidence thread. Observability comes from typed `ThinkingEvent`s for the live UI, `TelemetryCenter` events, os-signposts for Instruments, an audit snapshot per query, a retrieval trace collector for evaluation, and the pipeline trace file.

**Average Joe.** Why so much plumbing around the answer? Because an answer you can't audit is a guess with good typography. Every piece here exists so that a wrong answer can be traced to the stage that produced it: was it extraction, retrieval, packing or generation? The feature flags on the audit snapshot record what actually ran, because configured capability is not executed capability.

**Dot-connector.** The route badge reads from the execution receipt, not the model picker, because a PCC plan can fall back to on-device and the badge must show the fallback. The hardware HUD, which iPhone and iPad draw and a Mac doesn't, has a Neural Engine pulse, and it's synthetic: there is no public API for Neural Engine occupancy, so the display shows activity around compute-heavy stages, not a measurement. And the pipeline trace log rotates, which is why a long capture needs `tail -F` into an archive before you start.

**Expert.** `StructuredAnswer`: refusal state, answer type (lookup, table lookup, procedure, compare, summarize, investigate, compute, findings, refused), text, atomic claims with verdicts, evidence records (ID, page, quote ≤ ~240 chars, document, section path), missing information, debug data; built from deterministic extraction or structured generation; sanitised before display. `EvidenceThreadStore` persists threads. `GroundedAnswerView`, `SourceChipsView`, `UnifiedMetricsBar`, `ThinkingStreamView`, `ResponseDetailsView`, `EnhancedCodeBlock`, `MarkdownRenderer`; `RetrievedSourceScreen`, `SourcePageView` and `SourceTextView` show the document a citation opens. `RAGAuditSnapshot` with feature flags (rewrite, expansion, HyDE, iterative, routing, summaries, parent, corrective, compression, graph packing, cascade, multi-vector, unlimited reasoning), score distribution, candidate counts, context budget, route, recursive metrics, `acceptanceOverride`. `RetrievalTraceCollector` records vector, lexical, fusion, boosted, candidate, rerank and final stages for evaluation. `PipelineSignposts`; `TelemetryCenter`; `HardwareTelemetryState`; `PipelineTraceExporter` and `scripts/pull_trace.sh`; the trace file is `pipeline_trace.log` in the app container's Documents folder. `ResponseTransformService` and `WritingToolsService` for post-answer rewriting without re-entering retrieval.

**Expert's expert.** The audit snapshot once carried a fabricated `top_similarity` of exactly 0.7 on every row of a Deep Think run because it was hardcoded rather than measured; a made-up number in a log is worse than none, and it is why the feature flags and score distributions are checked against the retrieval trace in evaluation. The evidence quote cap is also a privacy choice: 240 characters is enough to inspect and small enough not to leak a document into a stored thread.

## Every concept

### Enhanced code block (Conditional, verified) and Markdown renderer (Core, verified)
- **Idiot:** code looks like code; lists look like lists.
- **Dot-connector:** technical answers lose meaning as one plain string.
- **Expert:** `MarkdownRenderer` block-aware; `EnhancedCodeBlock` with language labels and copy.

### Evidence ID (Core, verified), Evidence record (Core, verified), Evidence quote cap (Core, verified), Inline citation (Core, verified), Source chip (Core, verified)
- **Idiot:** the sticky notes and the tappable sources under the answer.
- **Dot-connector:** a stable ID under the human-readable number; a record with page, quote, document, section; quotes capped near 240 characters; citations sit next to the claim; chips open the actual passage.
- **Expert:** `StructuredAnswer` evidence model; `SourceChipsView`; `RetrievedSourceScreen` for the document behind a citation.

### Evidence-thread persistence (Core, verified)
- **Idiot:** the conversation is saved.
- **Dot-connector:** a verified answer stays reproducible after the query task ends.
- **Expert:** `EvidenceThreadStore` after finalization, before idle.

### Execution-route metadata (Core, verified)
- **Idiot:** the badge that says where the writer sat.
- **Dot-connector:** from execution evidence, not the picker.
- **Expert:** initialized at runtime resolution, finalized from `ModelExecutionReceipt`.

### Grounded answer view (Core, verified)
- **Idiot:** the answer screen.
- **Dot-connector:** grounding visible at the point you read the claim.
- **Expert:** `GroundedAnswerView` consuming the verified structured response.

### Hardware telemetry pulse (Support, verified as synthetic)
- **Idiot:** the little lights that blink when the phone is working hard.
- **Dot-connector:** makes invisible local computation legible; not a measurement.
- **Expert:** `HardwareTelemetryState` emitted around compute stages; consumed by the Motherboard HUD; Neural Engine utilization is not observable.

### OICitation (Core, verified), OIEngine (Core, verified), OIQueryProgressEvent (Support, verified), OIQueryResult (Core, verified)
- **Idiot:** the version of all this that other apps can use.
- **Dot-connector:** a stable boundary above the 28,780-line orchestrator (33 files at 5.9); the same provenance and route as the first-party UI.
- **Expert:** `SDK/OpenIntelligenceEngine.swift`. From 5.9.1 `OIIngestResult.warnings` has a line with the reason for each file that failed, and `startNewConversation(in:)` starts a new conversation in a library.

### Pipeline signpost (Support, verified), Pipeline trace (Support, verified), PipelineTraceExporter (Support, verified)
- **Idiot:** the diary, and the way to share it.
- **Dot-connector:** Instruments measures stage latency from signposts without parsing logs; the trace is the reproducible artifact for device-only failures.
- **Expert:** `PipelineSignposts`; `pipeline_trace.log` in the container Documents; exporter plus `scripts/pull_trace.sh`.

### RAG audit feature flags (Support, verified) and RAGAuditSnapshot (Support, verified)
- **Idiot:** a checklist of what actually ran, and the full conditions of the run.
- **Dot-connector:** configured is not executed.
- **Expert:** assembled as stages complete in `RAGService`.

### RAGResponse (Core, verified), Response metadata (Core, verified), StructuredAnswer (Core, verified), Structured answer type (Core, verified), Refuse flag (Core, verified)
- **Idiot:** the answer object and its labels.
- **Dot-connector:** richer than a string so verification, UI, SDK and evaluation agree on what happened; the refuse flag is machine-readable, not inferred from wording.
- **Expert:** `RAGQuery.swift`, `StructuredAnswer.swift`.

### Response transformation (Conditional, verified) and Writing Tools integration (Conditional, verified)
- **Idiot:** rewrite or summarize the answer afterwards.
- **Dot-connector:** presentation changes that never re-enter retrieval and never replace provenance silently.
- **Expert:** `ResponseTransformService`; `WritingToolsService` as an explicit user action.

### Retrieval diagnostics (Support, verified), RetrievalLogEntry (Support, verified), RetrievalTraceCollector (Support, verified)
- **Idiot:** the numbers behind the search, and the exact lists at each stage.
- **Dot-connector:** counts can't show whether the right chunk survived; stage traces preserve identity and order.
- **Expert:** diagnostics on `RAGStructuredResponse`; the collector records seven stages for evaluation and is discarded after scoring.

### TelemetryCenter (Support, verified), Thinking stream (Support, verified), Timing breakdown (Support, verified), Token-budget metadata (Core, verified), Unified metrics bar (Support, verified)
- **Idiot:** the dashboards.
- **Dot-connector:** typed events decoupled from UI; live progress without raw reasoning; retrieval versus generation time; why evidence was compressed or omitted; one place for the operating evidence.
- **Expert:** `TelemetryCenter`, `ThinkingStreamView`, `UnifiedMetricsBar` (4,935 lines across 8 files at 5.9), which also shows the timing and the token budget.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, first rung.** when a note is a plain number, tapping it opens the whole card and its page.
- **2026-12-24, the ladder, second rung.** ingestion does record each chunk's character offsets, but no citation carries them. Tapping a bare number such as [2] in the answer text opens a "Cited Excerpt" card with the whole chunk and its page. **Corrected 2026-12-24:** (`CitationSourceDocument.swift:69`, `PassageFinder.swift`, `SourceTextView.swift`)
- **2026-12-24, the ladder, Dot-connector.** The hardware HUD's Neural Engine pulse is synthetic:
- **2026-12-24, the ladder, Expert.** `GroundedAnswerView`, `SourceChipsView`, `RetrievalSourcesTray`, `UnifiedMetricsBar`, `TimingBreakdownView`, `ContextUsageIndicator`, `ThinkingStreamView`, `ResponseDetailsView`, `EnhancedCodeBlock`, `MarkdownRenderer`. `RetrievalSourcesTray`, `TimingBreakdownView` and `ContextUsageIndicator` were removed in 5.7 on 2026-10-20: nothing referenced them.
- **2026-12-24, the ladder, Expert's expert.** observability that lies is worse than none, and it is why **Corrected 2026-12-24:** the wording only.
- **2026-12-24, Evidence ID and the entries beside it, Expert.** - **Expert:** `StructuredAnswer` evidence model; `SourceChipsView`, `RetrievalSourcesTray`. `RetrievalSourcesTray` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, OIEngine, Dot-connector.** the 26,309-line orchestrator (28 files since the 2026-11-05 split); the same provenance and route truth as
- **2026-12-24, the dashboards, Expert.** `TelemetryCenter`, `ThinkingStreamView`, `TimingBreakdownView`, `ContextUsageIndicator`, `UnifiedMetricsBar` (4,884 lines across 8 files after the 2026-11-05 split). `TimingBreakdownView` and `ContextUsageIndicator` were removed in 5.7 on 2026-10-20: nothing referenced them.
# Module 14. Evaluation, benchmarks, and quality measurement

Thirty-one concepts. Measuring whether any of this works, and the two lessons that made most earlier figures unusable.

## The ladder

**Like you're five.** To know if the librarian is good, you give her a test with questions you already know the answers to, and count how often she finds the right card and gives the right answer. And sometimes you hide the answer in the middle of a pile to see if she finds it there.

**Like an idiot.** There's a harness that ingests test documents, runs questions through the real engine, records what every retrieval stage returned, and scores it: did the right chunk get found, how high did it rank, was the answer right, did the app abstain when it should have. Runs are recorded in a ledger. Baselines are frozen so changes can be compared. External question sets are used because questions you write yourself are too easy.

**Like less of an idiot.** Retrieval metrics: recall at k, precision at k, mean reciprocal rank, nDCG, and stage survival (did the correct chunk make it from vector or lexical through fusion, boosts, rerank and final). Answer metrics: exact match, token F1, hallucination rate, abstention accuracy, error rate. Route metrics: invariants on the execution receipt (completed route was attempted, fallback is attributed, denied or unknown cloud fails closed). Paired comparisons and an exact sign test say whether a change is consistent or driven by outliers.

**Average Joe.** Two lessons dominate everything here. Chunk-level retrieval was once scored against document-level ground truth, so multiple chunks from one relevant document each counted as a hit and nDCG reported 2.131, above its own ceiling. And two runs of one build could return different chunks for one question, so a difference between two builds could be nothing but noise. 5.7 and 5.8 fixed the causes that were found in the search. The model's wording still varies, so one build is run twice before a difference between two is called real. There's a third, human lesson: twice, one real document on real hardware found what the whole synthetic suite missed.

**Dot-connector.** Evaluation is the only place the app's numbers become claims you can defend. The ledger is the only citable source for a figure. Run directories are never deleted because they're gitignored and the raw results file is the only evidence behind whatever the ledger says; three were lost once. And the evidence-level vocabulary (code-verified, test-verified, simulator-verified, device-verified, measured, inferred) exists so that "it's in the source" is never confused with "it works on a phone."

**Expert.** `scripts/run_quality_matrix.py` drives `DebugRAGValidationHarness`, which imports the fixtures and runs the queries, and the evaluation tests score with `RAGEvalMetrics` and `RetrievalStageMetrics`. `RAGEvalRunner` and `RAGEvalReportWriter` were written for the same job, and nothing calls them. Datasets: `RAGEvalDataset` with schema validation; the tiny research suite (exact lookup, missing information, multi-hop, rank retrieval, lost-in-the-middle) for fast regression; QASPER external fixtures with distractor papers to counter synthetic-fixture bias. `RouteEvalMetrics` checks completed-route attestation, fallback attribution and the fail-closed invariant against receipts. Credited relevance maps chunks to ground truth with accepted equivalence so parent expansion isn't penalised. Scripts: `run_quality_matrix.py`, `compare_benchmark_runs.py`, `sweep_fusion_weight.py`. Ledger: `BenchmarkRuns/LEDGER.md` and `PROGRESSION.md`; baselines under `Benchmarks/baselines`. Device runs through `scripts/run_device_tests.sh`.

**Expert's expert.** The benchmark harness runs the macOS Debug build and writes into the real app library unless pointed elsewhere, which polluted the owner's documents once; aim it at the simulator. A hung app process on timeout used to poison every later case because the kill pattern matched the harness's own command line. The `VersionHistoryTests` make the user changelog a build input, so a doc edit mid-run breaks the run. None of these are pipeline facts; all of them are why benchmark numbers in this repo carry provenance.

## Every concept

### Abstention accuracy (Support, verified), Answer accuracy (Support, verified), Error rate (Support, verified), Exact match (Support, verified), Hallucination rate (Support, verified), Token F1 (Support, verified)
- **Idiot:** the scorecard: right answers, right refusals, crashes, exact hits, made-up stuff, partial credit.
- **Dot-connector:** always answering and always refusing are both bad; exact match suits short lookups; F1 gives credit for right-but-reworded; hallucination rate is reported beside accuracy because aggressive answering raises one and worsens the other; errors are counted separately so infrastructure failures don't hide in quality.
- **Expert:** `RAGEvalMetrics`.

### Benchmark baseline (Support, verified) and Benchmark ledger (Support, verified)
- **Idiot:** the frozen reference, and the logbook.
- **Dot-connector:** without a baseline, plausible-looking runs hide regressions; the ledger outlives the machine.
- **Expert:** `Benchmarks/baselines`; `BenchmarkRuns/LEDGER.md`, `PROGRESSION.md`. Never delete a run directory.

### Completed-route attestation (Support, verified), Fail-closed route invariant (Support, verified), Fallback attribution invariant (Support, verified), Route invariant (Support, verified)
- **Idiot:** the badge has to be backed by a receipt.
- **Dot-connector:** a completed target must appear in the attempt chain with success; a different completed target needs a fallback reason; denied or unknown cloud never completes on PCC.
- **Expert:** `RouteEvalMetrics` over receipts in route benchmarks and tests.

### Credited relevance (Support, verified) and Stage survival (Support, verified)
- **Idiot:** did the right card make it through every stage, counting near-misses fairly.
- **Dot-connector:** chunk boundaries and parent expansion produce relevant evidence without the exact ID; a stage can keep counts while dropping the only correct item.
- **Expert:** `RetrievalStageMetrics` over `RetrievalTraceCollector` outputs in pipeline order.

### Distractor document (Support, verified), QASPER fixture (Support, verified), Synthetic fixture bias (Support, documented), Tiny research suite (Support, verified)
- **Idiot:** hard tests, with decoys, written by someone else.
- **Dot-connector:** a corpus with only the answer document measures nothing; self-authored questions flatter the engine; the tiny suite is fast regression, not accuracy estimation.
- **Expert:** `Benchmarks/ResearchFixtures/qasper_external_v1`, `tiny_research_suite`, `rag_eval_qasper_v1.jsonl`.

### Evaluation case (Support, verified), Evaluation dataset (Support, verified), Evaluation report writer (Dormant, verified), RAGEvalRunner (Dormant, verified)
- **Idiot:** one question, the collection, and a report writer and a runner that nothing uses.
- **Dot-connector:** explicit ground truth over anecdotes; versioned datasets prevent cherry-picking; durable reports for later audit.
- **Expert:** `RAGEvalCase`, `RAGEvalDataset`, `RAGEvalReportWriter`, `RAGEvalRunner`. The first two are what the tests use.

### Evidence level (Support, documented)
- **Idiot:** how do we know this is true?
- **Dot-connector:** code-verified, test-verified, simulator-verified, device-verified, measured, inferred, unverified; source proves implementation, not runtime behavior.
- **Expert:** attached to documentation and audit conclusions; `CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md`.

### Exact sign test (Support, documented) and Paired comparison (Support, verified)
- **Idiot:** did A beat B case by case, not just on average?
- **Dot-connector:** wins, losses and ties show whether an improvement is consistent or a few outliers; the sign test needs no normality assumption.
- **Expert:** `scripts/compare_benchmark_runs.py`; `Docs/EVALS.md`.

### Mean reciprocal rank (Support, verified), Normalized discounted cumulative gain (Support, verified), Precision at k (Support, verified), Recall at k (Support, verified)
- **Idiot:** how soon the first good card shows up, how well the whole order is, how clean the top is, how much of the good stuff was found.
- **Dot-connector:** recall measures finding; precision measures not wasting context; MRR first hit; nDCG the whole ranking with graded relevance. Score chunks against chunk-level truth or you get 2.131.
- **Expert:** `RetrievalStageMetrics`, computed per stage from trace identities.

### Physical-device verification (Support, verified)
- **Idiot:** try it on a real phone.
- **Dot-connector:** Apple Intelligence, thermal, Neural Engine scheduling, PCC, background processing and memory pressure differ from the simulator; the final evidence tier.
- **Expert:** `scripts/run_device_tests.sh`; `Docs/AuditArtifacts/Implementation`.

### Quality matrix (Support, verified)
- **Idiot:** a grid of modes and settings, all scored.
- **Dot-connector:** regressions are interactions, not single settings.
- **Expert:** `scripts/run_quality_matrix.py`; results under `Docs/AuditArtifacts/Benchmarks`.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the Expert rung.** `RAGEvalRunner` ingests fixtures, runs queries with `RetrievalTraceCollector` attached, aggregates through `RAGEvalMetrics` and `RetrievalStageMetrics`, writes with `RAGEvalReportWriter`. **Corrected 2026-12-24:** Nothing calls `RAGEvalRunner` or `RAGEvalReportWriter` in 5.9 (only their own files name them).
- **2026-12-24, the status of the report writer and the runner.** Both were labelled Support, verified. **Corrected 2026-12-24:** Nothing calls `RAGEvalRunner` or `RAGEvalReportWriter` in 5.9 (only their own files name them).
- **2026-12-24, the runner, idiot rung.** - **Idiot:** one question, the collection, the report, the machine that runs them. **Corrected 2026-12-24:** Nothing calls `RAGEvalRunner` or `RAGEvalReportWriter` in 5.9 (only their own files name them).
- **2026-12-24, the ladder, Average Joe.** And retrieval is nondeterministic: two runs of one build return different chunks for one question, so no A/B is trustworthy until that's fixed. **Corrected 2026-12-24:** (`Docs/USER_CHANGELOG.md`, 5.8; `Docs/RETRIEVAL_PIPELINE.md`, item 20)
# Module 15. Device adaptation, compute, background work, sync, and product limits

Forty-four concepts. The power manager and the janitor: how hard the device may work, what runs in the background, how libraries sync, and what the tiers limit.

## The ladder

**Like you're five.** The phone checks what kind of phone it is and how hot it is, and decides how hard to work. When it's too hot, it slows down. Some chores wait until the phone is plugged in. If you have two devices, the library can be the same on both, carefully, so nothing gets deleted by accident.

**Like an idiot.** One configuration can't serve a fanless MacBook Air and an iPhone in a hot car. So the app detects the chip, memory and GPU limits once and hands every subsystem an envelope: batch sizes, concurrency, cooldowns. You get a lever on top, the Compute Profile: Efficiency, Balanced, Performance, Full Power. Since 5.8 the settings that decide how good an answer is are the same on every supported device, and the chip sets only the pace. Thermal and memory pressure dial the pipeline down. Background tasks let ingestion and index maintenance continue when iOS allows. iCloud sync exists so a library is the same on every device, with guards so a not-yet-downloaded file never looks like an empty library.

**Like less of an idiot.** Five device tiers from the chip: baseline (A17 Pro), enhanced (A18, and the first M1 chips), advanced (A19), ultra-advanced (A20 and A20 Pro, Macs and iPad Pros from M2 up, and the M4 iPad Air), unsupported. From tier and memory come the embedding batch, the matrix-multiply threshold, Vision concurrency, render concurrency and embedding concurrency. The Compute Profile sets which processors Core ML may use, whether Metal may be used for vector search and the MMR matrix, how much runs at once, how many passages the reranker reads and how much of a page is read again. An adaptive optimizer picks full, efficient or minimal for each Standard question from heat and memory pressure. Nothing picks its fourth level, balanced. Five background task identifiers are registered on iOS only. Sync is per-library, local-only or iCloud-shared, with tombstones, deletion-wins, a materialisation guard, a write-in-progress guard, and a signature cache so an unchanged store isn't re-read.

**Average Joe.** Why does the Compute Profile exist as a user choice at all? Because the app cannot promise a utilization percentage; it can promise a policy. Efficiency keeps models on CPU plus Neural Engine and runs half as much at once. Balanced, the default, adds the GPU for the import embedder. Performance lets the search models and large vector searches use the GPU too, and Full Power reads the most passages and pages. Why did the top setting get slower than Performance once? Because it requested CPU plus GPU, which excludes the Neural Engine. Why is the TOPS figure on screen a lookup? Because Apple exposes no live Neural Engine measurement. The number is a table of the figures Apple has published, and a chip Apple gave no figure for shows none.

**Dot-connector.** The two guards that came from real data loss. The materialisation guard: iCloud reports a vector store exists but the bytes aren't downloaded; without the guard, that read as an empty library and triggered a destructive overwrite. Deletion-wins plus tombstones: a device that still has the last full copy would otherwise resurrect what you deleted. A third problem was speed, not loss. The app used to look again at every library's vectors about every 1.68 seconds while idle, 2,848 loads in 164 idle seconds. The router's on-disk signature check made each look cheap. No timer like that turned up in a search of the 5.9 source, and the architecture atlas still says the trigger remains, so whether the looking still happens is unconfirmed.

**Expert.** `DeviceCapabilityService`: `utsname` for the device model, `sysctlbyname("machdep.cpu.brand_string")` on Mac, physical memory, a Metal device query for GPU limits; TOPS lookup per chip, only where Apple published a figure (A14 11, A15 15.8, A16 nearly 17, M1 11, M2 15.8, M4 38; none for A17 Pro, A18, A19, A20, M3 or M5). Ladder: Vision concurrency 4, 6 or 8 by chip and up to 16 on a Mac, 1 in a CPU-only background; PDF render concurrency 3, 4, 5 or 16, up to 64 on a Mac, capped by a per-page memory estimate of 206 MB; embedding concurrency 12 (A17 Pro), 16 (A18), 20 (A19), up to 64 on an iPad and 128 on a Mac, 2 in the background, with a batch of at least 16. Efficiency halves how much runs at once. Compute Profile to compute units: query-side models Efficiency and Balanced `.cpuAndNeuralEngine`, Performance and Full Power `.all`; ingestion embedder Efficiency `.cpuAndNeuralEngine`, the rest `.all`. Compute Profile to depth: reranker 250, 325 or 400 passages; 12, 18 or 24 regions of a page read again; 60, 90 or 120 keyword results. Depth falls to Balanced's when the device is seriously hot, in Low Power Mode, or importing in a CPU-only background. `optimizedAgenticConfig()` gives Deep Think 12 to 32 steps and a 0.95 target on every supported device. `AdaptivePipelineOptimizer`: thermal critical forces minimal; memory pressure critical forces efficient; serious thermal no longer throttles; battery alone no longer degrades; on Mac only thermal and memory matter. Before each Standard generation it waits: 200 ms on an A17 Pro, 100 on an A18, 50 on an A19 and 0 on the ultra tier, 150 ms more under critical memory pressure and 300 ms at critical heat. Its query timeout and its limit on agentic steps are values nothing reads, so a critical thermal state doesn't stop Deep Think or Maximum. `BackgroundTaskService` and `OpenIntelligenceApp`: continued ingestion, continued query (system-scheduled), index maintenance no earlier than 4 h and `requiresExternalPower`, Spotlight reindex no earlier than 2 h, app refresh no earlier than 30 min; iOS only. `IngestionLiveActivityService` updates within 0.5 s. `WorkspaceSyncService` (4,525 lines across 7 files at 5.9): debounce 2 s, bootstrap conflict detection, merge plan, tombstones, deletion-wins, materialisation guard, write-in-progress guard, vector sync signature cache. `QuotaPolicy` for document and library limits and the free-tier Maximum daily allowance; `EntitlementStore` from StoreKit; `MaximumModeQuotaStore`. `SettingsStore` snapshotted at query start. `LoggingConfiguration` for levels, categories, buffering and redaction. `GPUComputeService` kernels: batch cosine similarity (plus SIMD and threadgroup variants), batch normalize, MMR diversity; buffer pool; residency set. The vector maths on the CPU calls vDSP directly. `[evidence_level: code_verified, confidence: exact, evidence_source: DeviceCapabilityService.swift:854-886; corrected 2026-09-29 from "embedding concurrency 2 to 64"]` `[evidence_level: code_verified, confidence: exact, evidence_source: git grep finds BNNSGraphService in no file but BNNSGraphService.swift (last at 29ca8c8d), whose functions sit at :54, 108, 191, 249, 275; the live vector maths calls vDSP directly at BNNSVectorDatabase.swift:975, 986, 1165 and RAGEngine.swift:250-258; corrected 2026-09-29 from an entry that presented it as in use]`

**Expert's expert.** The bank's GPU-profile entry is right about search: the profile gates the vector-search GPU path, and module 06 has the three conditions. So is the bank's "Performance profile moves sufficiently large searches to GPU": a search over 1,000 or more vectors goes to the GPU only under Performance or Full Power, with a Metal device present. "Metal Performance Shaders" appears as a concept; the kernels in `GPUComputeService` are custom Metal functions, so treat MPS as infrastructure vocabulary rather than a distinct code path. Unified memory is why the mmap-to-Metal handoff is near-zero-copy and also why Vision, Core ML and the vector store compete inside one process budget, which is what the throttle, the buffer pool and the memory-warning listener are for. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:1122-1130; DeviceCapabilityService.swift:985-990, 1007-1012]`

## Every concept

### AdaptivePipelineOptimizer (Core, verified) and Full, Balanced, Efficient, Minimal optimization levels (Core/Conditional, verified)
- **Idiot:** the dimmer switch, with four positions.
- **Dot-connector:** full is everything permitted; nothing picks balanced; efficient shrinks batches; minimal keeps only essential retrieval and generation. Critical heat picks minimal, critical memory picks efficient. It acts on Standard's pipeline, so Deep Think and Maximum still run under critical heat.
- **Expert:** resolved per question after complexity and device state; its candidate limit, parent expansion and cooldown are read. Its agentic steps, timeout and MMR value are not.

### Balanced profile (Core, verified), Efficiency profile (Core, verified), Performance profile (Core, verified), Full Power profile (Core, verified; the word bank calls it Maximum GPU profile), Compute Profile (Core, verified; the word bank calls it GPU execution profile)
- **Idiot:** the user's four-position lever for how much silicon to use.
- **Dot-connector:** Efficiency keeps models on CPU plus Neural Engine and runs half as much at once; Balanced, the default, allows the GPU for the import embedder and rendering; Performance allows it for the search models, large vector searches and the MMR matrix, and reads more; Full Power reads the most.
- **Expert:** `GPUExecutionProfile` in `DeviceCapabilityService`; Full Power is stored as `maximum`. Its `.cpuAndGPU` bug was fixed 2026-08-26.

### BGTaskScheduler maintenance (Conditional, verified), Continued ingestion task (Conditional, verified), Continued query task (Conditional, verified)
- **Idiot:** chores that run when you're not looking.
- **Dot-connector:** continued tasks carry user-started work through backgrounding; maintenance waits for power and hours.
- **Expert:** five identifiers registered in `OpenIntelligenceApp` on iOS; index maintenance 4 h and external power; Spotlight 2 h; refresh 30 min.

### BNNSGraphService (Historical, removed in 5.7) and vDSP (Core, verified) and Unified memory (Core, verified)
- **Idiot:** the fast-maths library on the CPU, and the reason the GPU can read the same memory.
- **Dot-connector:** the live vector maths calls vDSP directly; unified memory enables near-zero-copy handoffs and means everything competes for one budget. The BNNS Graph service was a set of the same sums that nothing called.
- **Expert:** `vDSP_dotpr`, `vDSP_mmul`; `MTLResourceOptions.storageModeShared`.

### Core ML compute units (Core, verified) and Neural Engine (Core as a request, not a placement)
- **Idiot:** the list of chips the model is allowed to use; Apple picks.
- **Dot-connector:** `.cpuAndNeuralEngine` or `.all` from the profile, when the app loads its own Core ML models; no line places work on the Neural Engine; no API measures it.
- **Expert:** `MLModelConfiguration.computeUnits` in the embedding provider, reranker, live object detection, region detector and document classifier.

### Debounced workspace change (Core, verified)
- **Idiot:** wait two seconds so a burst of changes becomes one sync.
- **Dot-connector:** ingestion writes many artifacts; each one should not launch a full merge.
- **Expert:** `WorkspaceSyncService`.

### Device capability tier (Core, verified), DeviceCapabilityService (Core, verified), Hardware execution envelope (Core, verified), TOPS lookup (Support, verified)
- **Idiot:** what phone is this, and what's it allowed to do.
- **Dot-connector:** baseline, enhanced, advanced, ultra-advanced, unsupported; the envelope is the concrete constraints every heavy stage reads; TOPS is a table of Apple's published figures, not a measurement.
- **Expert:** detection at first access; consumers listed in the ladder.

### GPUComputeService (Conditional, verified) and Metal Performance Shaders (Conditional, vocabulary)
- **Idiot:** the graphics-chip maths service.
- **Dot-connector:** batch cosine, normalize and MMR kernels with CPU fallback; buffer pool; residency set.
- **Expert:** custom Metal kernels, not MPS calls per se.

### iCloud-shared sync mode (Conditional, verified), Local-only sync mode (Core, verified), WorkspaceSyncService (Conditional, verified), Sync bootstrap conflict (Conditional, verified), Sync merge plan (Conditional, verified), Sync write-in-progress guard (Core, verified), Shared vector-store materialization guard (Core, verified), Vector sync signature cache (Support, verified)
- **Idiot:** the same library on every device, without anything getting eaten.
- **Dot-connector:** per-library choice; a conflict when both sides have real libraries is surfaced, not auto-resolved; a deterministic merge plan preserves identity and deletions; sync writes can't trigger another sync; an undownloaded shared file aborts rather than overwrites; a matching signature skips deserialising every vector.
- **Expert:** `KnowledgeContainer.syncMode`; `WorkspaceSyncService`; the 20 s wait in ingestion is the same guard's cousin.

### Ingestion Live Activity (Conditional, verified) and Spotlight indexing (Conditional, verified)
- **Idiot:** progress on the lock screen, and your documents in system search.
- **Dot-connector:** durable progress without reopening; OS-level discovery without a remote service.
- **Expert:** `IngestionLiveActivityService` and the widget target; `SpotlightIndexService`; both iOS.

### LoggingConfiguration (Support, verified)
- **Idiot:** what gets logged and what gets hidden.
- **Dot-connector:** useful diagnostics without leaking document content or flooding storage.
- **Expert:** levels, categories, file buffering, redaction, shareable trace inclusion.

### Maximum-mode quota (Conditional, verified), QuotaPolicy (Core, verified), StoreKit entitlement (Core, verified)
- **Idiot:** what your plan lets you do.
- **Dot-connector:** libraries, documents and Maximum runs per day by tier, enforced in one place so UI and engine agree.
- **Expert:** `QuotaPolicy.documentLimit()`, `freeMaximumModeDailyLimit`; `EntitlementStore`, `MaximumModeQuotaStore`. From 5.9.1 `QuotaPolicy.countsAsMaximumRun` counts a run once a model has written its answer, Go Deeper included. Through 5.9 a run counted when it was sent, and Go Deeper cost none.

### Memory pressure (Core, verified) and Thermal state (Core, verified) and Query timeout (Dormant, verified) and Step cooldown (Conditional, verified)
- **Idiot:** too hot, too full, too long, take a breath.
- **Dot-connector:** nominal, warning, critical memory; nominal, fair, serious, critical thermal; a time limit that nothing enforces; a pause before each Standard answer.
- **Expert:** `AdaptivePipelineOptimizer`; the cooldown numbers are in the ladder (`applyCooldown`, called at `RAGService+QueryAnswer.swift:44`). GPU cache cleared on memory warnings. The timeout is a value (`maxQueryTimeoutSeconds`) nothing reads; the 180 s research budget in module 11 is the one wall clock.

### SettingsStore (Core, verified)
- **Idiot:** your settings, snapshotted.
- **Dot-connector:** a query reads one coherent state at start rather than live UI values mid-run.
- **Expert:** read by `QueryRuntimeCoordinator`.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, second rung.** batch sizes, concurrency, agentic depth, cooldowns. You get a GPU profile lever on top: Efficiency, Balanced, Performance, Maximum. **Corrected 2026-12-24:** 5.8 renamed the GPU execution profile to Compute Profile, and its top setting from Maximum to Full Power, because Maximum is also an Intelligence Mode. (`DeviceCapabilityService.swift:26-41`, `:1219-1237`, `AdaptivePipelineOptimizer.swift:113-135`)
- **2026-12-24, the ladder, third rung.** baseline (A17 Pro), enhanced (A18), advanced (A19), ultra-advanced (M-series), unsupported. From tier and memory come agentic step concurrency, step cooldown, vector batch, embedding batch, the matrix-multiply threshold, Vision concurrency, render concurrency and embedding concurrency. The GPU profile sets Core ML compute units, whether Metal may be used for vector search and the MMR matrix, and concurrency ceilings. **Corrected 2026-12-24:** 5.8 renamed the GPU execution profile to Compute Profile, and its top setting from Maximum to Full Power, because Maximum is also an Intelligence Mode. The step concurrency and step cooldown it listed change nothing.
- **2026-12-24, the ladder, third rung, the optimiser.** An adaptive optimiser picks full, balanced, efficient or minimal per query from
- **2026-12-24, the ladder, Average Joe.** Why does the GPU profile exist as a user choice at all? Because the app cannot promise a utilisation percentage; it can promise a policy. Efficiency keeps models on CPU plus Neural Engine and avoids GPU vector work; Maximum removes internal limits. Why did Maximum get slower than Performance once? Because it requested CPU plus GPU, which excludes the Neural Engine. Why is "38 TOPS" on screen a lookup? Because Apple exposes no live Neural Engine measurement; the number is a per-chip table. **Corrected 2026-12-24:** 5.8 renamed the GPU execution profile to Compute Profile, and its top setting from Maximum to Full Power, because Maximum is also an Intelligence Mode. The TOPS table lost its unpublished figures in 5.8 (`AppleDeviceCatalog.swift:173-186`).
- **2026-12-24, the ladder, Dot-connector.** And the open defect lives here: a 1.68-second idle timer in `WorkspaceSyncService` that fires because a container's orphaned state never resolves. It used to reload every vector store per tick, 2,848 loads in 164 idle seconds; the router's on-disk signature check made it cheap; the timer is still there. **Corrected 2026-12-24:** no timer with that period turned up in a search of the 5.9 source on 2026-12-24.
- **2026-12-24, the ladder, Expert, TOPS.** TOPS lookup per chip (35 A17 Pro, 35/38 A18/A18 Pro, 38 every M4, 45 every M5; a new Mac was once tiered as M3-era because M5 was unknown, fixed late August).
- **2026-12-24, the ladder, Expert, the numbers.** Ladder: agentic step concurrency 3 to 32, step cooldown 100 ms to 0, vector batch 128 to 16,384, embedding batch 8 to 512, Vision concurrency 2 to 64, PDF render concurrency 1 to 64 capped by a per-page memory estimate, embedding concurrency 2 to 128 (64 is the iPad ceiling; a Mac reaches 128). GPU profile to compute units: query-side models Efficiency and Balanced `.cpuAndNeuralEngine`, Performance and Maximum `.all`; ingestion embedder Efficiency `.cpuAndNeuralEngine`, the rest `.all`. **Corrected 2026-12-24:** 5.8 changed the profiles and the per-device numbers (`DeviceCapabilityService.swift:578, 687, 929, 986, 1028-1044, 1080`).
- **2026-12-24, the ladder, Expert, the optimiser.** on Mac only thermal and memory matter; query timeout and step cooldown per level.
- **2026-12-24, the ladder, Expert, WorkspaceSyncService.** `WorkspaceSyncService` (4,353 lines across 7 files after the 2026-11-05 split)
- **2026-12-24, the ladder, Expert, MonetizationPolicy.** `EntitlementStore` and `MonetizationPolicy` from StoreKit; **Corrected 2026-12-24:** that type is no longer in the source.
- **2026-12-24, the ladder, Expert, BNNSGraphService.** `BNNSGraphService` for normalisation, matrix cosine, softmax, RRF arithmetic and pairwise similarity on Accelerate, present in the source but called by nothing in the app, and removed in 5.7 on 2026-10-20.
- **2026-12-24, the ladder, Expert's expert.** The bank's GPU-profile entry is right: the profile gates **Corrected 2026-12-24:** the wording only.
- **2026-12-24, the ladder, Expert's expert, the GPU rule.** a search over 1,000 or more vectors goes to the GPU only under Performance or Maximum, with a Metal device present. Until 2026-09-29 this paragraph said the opposite of both and called it a correction, although the switch has been in `BNNSVectorDatabase.search` since `fcb61d2` (2026-07-15). **Corrected 2026-12-24:** 5.8 renamed the GPU execution profile to Compute Profile, and its top setting from Maximum to Full Power, because Maximum is also an Intelligence Mode.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** parts of the envelope above change nothing at run time, one applies only to Standard, and "M-series" is not what the ultra-advanced tier means. The agentic step concurrency (`maxConcurrentAgenticSteps`, 3 to 32) is only printed in a diagnostic summary, and the agentic step cooldown (`agenticStepCooldownMs`, 100 ms to 0) has no caller. In `AdaptivePipelineOptimizer`, the minimal level's "no agentic steps" is a `maxAgenticSteps` of 0 that nothing reads, and its `maxQueryTimeoutSeconds` has no reader either, so a critical thermal state does not stop Deep Think or Maximum, and no query timeout is applied. Its `stepCooldownMs` is read: before each Standard generation `applyCooldown` waits 200 ms on an A17 Pro, 100 on an A18, 50 on an A19 and 0 on the ultra tier, 150 ms more under critical memory pressure and 300 ms at critical heat, and nothing applies it to Deep Think or Maximum. What the device does set for the loop is `optimizedAgenticConfig()`: 5, 8, 10 or 12 to 32 steps, 20,000 to 128,000 tokens and a 0.85 to 0.95 confidence target by tier, and the steps only pick the chain's starting configuration. The tier comes from the chip by model identifier: ultra-advanced is a Mac with an M1 Ultra or an M2 or later, an iPad Pro with an M2 or later and an iPhone with an A20 or later, while M1, M1 Pro and M1 Max Macs, the M1 iPads and the M2 iPad Air are enhanced, and the M3 iPad Air and an unknown device family are advanced. The only waits inside the loops are a 1.5 second back-off after a failed session and, from 5.7, 1 second before a session while iOS 27 asks apps to use less. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/Infrastructure/Monitoring/DeviceCapabilityService.swift:624-657, :1733, :1063-1111, :1115-1530 (the tier tables), OpenIntelligence/Services/Infrastructure/Optimization/AdaptivePipelineOptimizer.swift:104-108, :115-261 and :408-413, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryAnswer.swift:44, OpenIntelligence/Services/Agentic/AgenticOrchestrator.swift:53-67, AgenticOrchestrator+ReasoningChain.swift:748, AgenticOrchestrator+Maximum.swift:970, OpenIntelligence/Services/Infrastructure/Monitoring/SystemResourceAdvice.swift:28-32, a search of every Swift file under OpenIntelligence/ for each field]` **Corrected 2026-12-24:** 5.8 replaced the per-tier Deep Think settings it lists. The rest is now in the text above.
- **2026-12-24, AdaptivePipelineOptimizer, Dot-connector.** - **Dot-connector:** full is everything permitted; balanced disables some repeated work; efficient drops HyDE, compression and iteration and shrinks batches; minimal keeps only essential retrieval and generation with no agentic steps. Critical heat picks minimal, critical memory picks efficient. **Corrected 2026-10-20:** minimal's "no agentic steps" is a value nothing reads, so Deep Think and Maximum still run under critical heat (`AdaptivePipelineOptimizer.swift:254`).
- **2026-12-24, AdaptivePipelineOptimizer, Expert.** - **Expert:** resolved per query after complexity and device state; adjusts features, candidate limits, context, rerank batch, agentic steps, cooldowns, timeout, thresholds and MMR.
- **2026-12-24, the profiles, heading.** ### Balanced profile (Core, verified), Efficiency profile (Core, verified), Performance profile (Core, verified), Maximum GPU profile (Core, verified), GPU execution profile (Core, verified) **Corrected 2026-12-24:** 5.8 renamed the GPU execution profile to Compute Profile, and its top setting from Maximum to Full Power, because Maximum is also an Intelligence Mode.
- **2026-12-24, the profiles, Dot-connector.** - **Dot-connector:** Efficiency keeps models on CPU plus Neural Engine; Balanced allows GPU for indexing and rendering; Performance allows all units; Maximum removes internal limits. It governs Core ML units, the MMR matrix, concurrency and the vector-search GPU switch: only Performance and Maximum let a large search use Metal. Until 2026-09-29 this line said it did not govern that switch.
- **2026-12-24, the profiles, Expert.** - **Expert:** `DeviceCapabilityService`; the `.cpuAndGPU` Maximum bug fixed 2026-08-26.
- **2026-12-24, BNNSGraphService, vDSP and unified memory.** ### BNNSGraphService (Dormant, verified: in the source, called by nothing; listed as Core until 2026-09-29; removed in 5.7 on 2026-10-20) and vDSP (Core, verified) and Unified memory (Core, verified) - **Idiot:** the fast-maths library on the CPU, and the reason the GPU can read the same memory. - **Dot-connector:** normalisation, matrix cosine, softmax, RRF arithmetic and pairwise similarity on Accelerate, in a service nothing calls, while the live vector maths calls vDSP directly; unified memory enables near-zero-copy handoffs and means everything competes for one budget. - **Expert:** `BNNSGraphService`, unused and removed in 5.7 on 2026-10-20; `vDSP_dotpr`, `vDSP_mmul`; `MTLResourceOptions.storageModeShared`.
- **2026-12-24, Core ML compute units, Expert.** in the embedding provider, reranker, YOLO, region detector, document classifier and the dormant QA model.
- **2026-12-24, the device tier, Dot-connector.** TOPS is a table, not a measurement.
- **2026-12-24, Maximum-mode quota, Expert.** `EntitlementStore`, `MonetizationPolicy`, `MaximumModeQuotaStore`. Hard-boundary files.
- **2026-12-24, Memory pressure and the entries beside it, heading.** and Query timeout (Core, verified) and Step cooldown (Conditional, verified)
- **2026-12-24, Memory pressure and the entries beside it, Dot-connector.** thermal; a hard latency boundary; a pause between heavy steps.
- **2026-12-24, Memory pressure and the entries beside it, Expert.** - **Expert:** `AdaptivePipelineOptimizer`; cooldown 100 ms on baseline down to 0 on ultra-advanced; GPU cache cleared on memory warnings. The bank anchors a query timeout to the optimiser; no `queryTimeout` identifier matched a grep, so treat the exact allowance as unverified; the 180 s recursive-research budget in module 11 is the verified wall clock. **Corrected 2026-10-20:** the timeout exists as a value (`maxQueryTimeoutSeconds`) and nothing reads it, so read Query timeout as Dormant. The cooldown is applied, so Step cooldown stays Conditional: before each Standard generation `applyCooldown` waits `stepCooldownMs`, 200 ms on baseline (A17 Pro), 100 on enhanced, 50 on advanced and 0 on ultra-advanced, 150 ms more under critical memory pressure and 300 ms at critical heat. The 100 ms to 0 above is `agenticStepCooldownMs`, which has no caller (`AdaptivePipelineOptimizer.swift:107-108`, `:115-261`, `:408-413`, `RAGService+QueryAnswer.swift:44`, `DeviceCapabilityService.swift:650-657`).
- **2026-12-24, SettingsStore, Expert.** ; also where the Core AI default on the 27 systems is decided. **Corrected 2026-12-24:** the Core AI embedder was retired in 5.8.
- **2026-12-24, the optimizer's levels.** An adaptive optimizer picks full, balanced, efficient or minimal for each Standard question from thermal state, memory pressure and complexity.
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
