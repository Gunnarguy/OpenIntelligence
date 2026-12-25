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
