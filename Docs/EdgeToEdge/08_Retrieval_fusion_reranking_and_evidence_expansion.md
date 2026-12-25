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
