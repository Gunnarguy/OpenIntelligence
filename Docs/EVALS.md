# OpenIntelligence RAG Pipeline Evaluations

This page says how I measure the app's search and answers, what each question set is, and what the runs found. The answer scores for all three modes are for 5.9. The stage-by-stage search figures are from August 2026, before 5.8 replaced both search models, and each section says so. Every run is in [`BenchmarkRuns/LEDGER.md`](../BenchmarkRuns/LEDGER.md), with what it did and didn't settle. Statements about code were read at v5.9.0 on 2026-12-24 unless they give another date.

## Start here

If you read one thing, read [What 5.9 measured](#what-59-measured). [What was measured in August 2026](#what-has-actually-been-measured-as-of-2026-08-12) holds the first figures from questions I didn't write.

| Question | Answer |
| :--- | :--- |
| How accurate is 5.9 on easy questions? | All 40 answers right in each mode: 20 questions over a small synthetic library, each asked twice |
| How accurate is it on table values? | Standard 142 of 158, Deep Think 135 of 158. Maximum hasn't been run on this set in 5.9 |
| How accurate is it on research papers? | Standard, 63% of the yes/no answers (55 of 88) and 40% of the others (47 of 118), on QASPER |
| Is that good? | Unknown. These scores can't be compared with published QASPER scores. The reason is under [Token-F1](#what-has-actually-been-measured-as-of-2026-08-12) |
| Where did it lose in August 2026? | Retrieval truncation, as I read it on 2026-08-13: the right document reached final ranking on **75% of missed cases** |
| What hasn't been measured on 5.9? | An iPhone, Private Cloud Compute, Maximum on tables, Deep Think and Maximum on QASPER, and accuracy on people's own documents |

A comparison between modes made before two fixes isn't valid. Until 2026-07-30 the Deep Think and Maximum reasoning chain abstained on every session, so those runs measured Standard against a broken path (fixed in `665da0a`). Until 4.9 the planner that runs after search read the first passage's similarity score instead of the highest one, which made it abstain on a number that didn't describe the evidence (fixed in `acfbfbd`).

### What 5.9 measured

The app ran in the iOS 27 Simulator on an M3 Pro Mac with Apple's on-device model, through its own pipeline. The Simulator uses the Mac's model, so these aren't iPhone figures. The two 5.9 columns are the code of builds 514 and 515. Build 519 is the one that shipped, and the sets weren't run again on it. The README says what changed between them.

| Set | Mode | 5.8 | 5.9, build 514's code | 5.9, build 515's code |
| :--- | :--- | ---: | ---: | ---: |
| 20 questions, each asked twice (40 answers) | Standard | 38 | 39 | 40 |
| The same, after an earlier chat about other documents | Standard | 36 | 40 | 40 |
| The same 20, each asked twice | Deep Think | 35 | 40 | 40 |
| The same 20, each asked twice | Maximum | 40 | 38 | 40 |
| 158 table values from 7 research papers | Standard | 135 | 136 | 142 |
| 158 table values from 7 research papers | Deep Think | 139 | 139 | 135 |
| QASPER, 22 yes/no questions with 3 and with 10 papers, two runs (88 answers) | Standard | 62 | 59 | 55 |
| QASPER, 59 other questions with 3 and with 10 papers (118 answers) | Standard | 51 | 49 | 47 |

Almost every figure is one run per build, so a gap of one or two questions says nothing. The QASPER drops are inside the spread one build shows between its own runs: two builds that send the model the same prompts scored 55 and 49 on the last row. Deep Think's 135 is 5 lost and 1 gained against 139, and four of the five are among the 26 questions known to flip between runs of one build. I can't say 5.9 is worse on those sets, and I can't say it isn't. Settling it takes both builds run back to back several times, which I haven't done.

The 20 questions are a different and easier set from the QASPER ones, so their scores don't compare.

`[evidence_level: measured, confidence: medium: one run per build, except QASPER yes/no (two), evidence_source: BenchmarkRuns/LEDGER.md, "2026-12-02 Everything on 5.9's final code" and "2026-12-03 to 12-05 The multi-language manual fix on every set"; README.md, "What 5.9 measured, mode by mode"]`

**How a 5.9 set passes.** Before a run starts I write a line for each set, the lowest score I'll accept against the last build, in the run folder's README. The ledger entry then gives the score, the line and the result. Those lines decide a release. The targets under [Quality Gates Target Metrics](#quality-gates-target-metrics) don't, because no run has been scored against them.

### Where everything lives

| What | Where |
| :--- | :--- |
| How the sets work, and the August 2026 findings | this page |
| Measured results per run | [`BenchmarkRuns/LEDGER.md`](../BenchmarkRuns/LEDGER.md) |
| Index of runs up to 2026-08-24, no longer regenerated | [`BenchmarkRuns/PROGRESSION.md`](../BenchmarkRuns/PROGRESSION.md) |
| Committed summaries of two August 2026 runs | `Docs/AuditArtifacts/Benchmarks/` |
| Full run artifacts, per-case reports | the other folders in `BenchmarkRuns/`, which git ignores, so they're on my Mac only |
| Evaluation code | `OpenIntelligence/Services/Evaluation/`; benchmark launch harness `OpenIntelligence/App/DebugRAGValidationHarness.swift`, DEBUG builds only |
| How to build and run a benchmark | `Docs/ai/RUNBOOK.md`, "Retrieval benchmark" |
| Current state and next action | `Docs/ai/STATE.md` |
| The pipeline being measured, step by step | `Docs/Engineering/RAG_TECHNICAL.md` |
| Quality-mode defect history | `Docs/AUDIT/QUALITY_MODE_VERIFICATION_2026-07-30.md` |
| The fixture corpora | `Benchmarks/ResearchFixtures/`, one README per pack |
| Roadmap rows for outstanding work | Notion, via the `notion-roadmap` skill |

### The scripts

```bash
python3 scripts/build_external_fixtures.py --check    # verify the external corpus, offline
python3 scripts/build_eval_dataset.py --check         # verify the JSONL matches the manifests
python3 scripts/run_quality_matrix.py --app <app> ... # run a benchmark
python3 scripts/save_benchmark_summary.py <run-dir>   # commit the result so it survives
python3 scripts/sweep_fusion_weight.py <run-dir>      # re-score other fusion weights, no run
python3 scripts/compare_runs.py <baseline> <candidate>  # paired case-by-case comparison
bash scripts/bench_answer_modes.sh                    # the 20 questions in every mode, in the Simulator
python3 scripts/ask_twice.py                          # the 20 questions, each asked more than once
python3 scripts/score_answer_eval.py <run.xcresult>   # score those answers by rule
```

**Compare two runs paired, not as two averages.** These fixtures are a fixed ordered list, so two runs over the same manifest answer the same questions. What matters is how many individual questions the change won and lost, which is an exact sign test on the pairs that differ. That test found that RRF fusion lost to the lexical arm 26 to 6 at p = 0.0005 in August 2026. Pairing also rescues an interrupted run: 40 of 83 cases can't be compared with an 83-case average, but they can be compared with the same 40 cases of the baseline. `compare_runs.py` lists the cases a change **broke** before the ones it fixed.

**Write the ledger entry when a run finishes.** Git ignores the run folders, so a run with no entry in `BenchmarkRuns/LEDGER.md` can't be seen from a clone. `save_benchmark_summary.py` also writes a short committed summary of a `run_quality_matrix.py` run. No run made before 2026-08-12 has one.

### Answering a fusion-weight question without spending a run

A run of the 83 QASPER cases took about 4.7 hours in August 2026. The hybrid fusion weight doesn't need one: `RAGEngine.reciprocalRankFusion` is a pure function of the two arms' rank orders, the weight and `k = 60` (both callers, `HybridSearchService.swift:312` and `:1331`, pass 60). The harness records both arms in rank order, so the fusion can be replayed for any weight in seconds.

```bash
python3 scripts/sweep_fusion_weight.py BenchmarkRuns/<run> --weights 0.0:1.0:0.05
```

Three things limit what that can tell you.

**It measures retrieval, not answers.** Accuracy can't be recomputed offline, because generation ran once against one selection of passages. Use the sweep to choose a weight, then spend one confirming run on it instead of one run per candidate.

**It refuses to print an uncalibrated curve.** Before sweeping, it replays the fusion at the weight the run used and checks the result against the app's own recorded `fusion` stage twice: the rank order chunk by chunk, and the recomputed metrics against the Swift `STAGE METRICS` row. Below either threshold it fails and prints no numbers. A second implementation of a metric can drift from the first, as `run_quality_matrix.parse_stage_metrics` warns, so this one is checked against the first on every run.

**Runs recorded before 2026-08-13 can't be swept.** `STAGE SOURCES` printed display names until then, and `sourceDocument` is attached after hybrid search returns, so `vector`, `lexical`, `fusion`, `boosted` and `candidates` all recorded `(unnamed)`. It now prints `<chunkId>#<documentId>#<name>`: the chunk because fusion keys on `chunk.id`, and the document because relevance is judged per document.

`[evidence_level: code_verified, confidence: exact, evidence_source: DebugRAGValidationHarness.swift stageMetricsLines; RAGEngine.swift reciprocalRankFusion; read at v5.9.0 on 2026-12-24; sweep_fusion_weight.py --self-test, not run again for this reading]`

### Which stage actually earns its place, measured 2026-08-14

This measured the search models of August 2026, the MiniLM embedder and the TinyBERT reranker. 5.8 replaced them with IBM's Granite embedder and Granite reranker, and this table hasn't been measured again with those.

Every stage transition was tested on the `BenchmarkRuns/qasper-overnight` run of 2026-08-12: 72 answerable cases, paired, with an exact two-sided sign test on the pairs that differ.

| transition | better | worse | p | verdict |
| :--- | ---: | ---: | ---: | :--- |
| `lexical` -> `fusion` | 6 | 26 | **0.0005** | fusion significantly hurts |
| `fusion` -> `boosted` | 22 | 21 | 1.0000 | no effect whatsoever |
| `boosted` -> `candidates` | 0 | 0 | 1.0000 | pure truncation, reorders nothing |
| `candidates` -> `rerank` | 29 | 15 | **0.0488** | reranking significantly helps |
| `rerank` -> `final` | 16 | 25 | 0.2110 | not significant |
| `lexical` -> `final` | 16 | 21 | 0.5114 | not significant |

**The fusion finding came out the same twice.** 26 to 6 at p = 0.0005 is the result of the original analysis, reached again through separate code.

**The reranker is the only stage with demonstrated value** in this table. It's also the stage most often proposed for removal to save time. The Granite reranker that replaced it was measured on its own: on 246 QASPER questions the passage holding the answer was in the top five for 48.4% with it in Core ML, against 41.9% with TinyBERT (ledger, 2026-11-09).

**The structure and keyword boost stage gained nothing.** It reordered 43 of 72 cases and won on almost exactly half of them. The mean result count is the same on either side (190.7), so it only reorders, and `R@10` fell slightly across it, 0.792 to 0.764. Later runs that month measured it as a loss (ledger, `fusion-vw030-deepthink` and `overnight-25case-nodeadlock`). It's still in 5.9 (`HybridSearchService.applyKeywordMatchBoost` and `applyStructureTypeBoost`).

**`final` isn't shown to lose what `rerank` gained.** The mean MRR goes from 0.626 to 0.549, and the paired test says p = 0.211. I drew that conclusion on 2026-08-14 and withdrew it within the hour. The cut to fewer passages doesn't explain the fall in the mean either: `R@10` barely moves, 0.819 to 0.806, while the list goes from 90 chunks to 8.

`[evidence_level: measured, confidence: exact, evidence_source: BenchmarkRuns/qasper-overnight
results.jsonl, 83 cases / 72 answerable; scripts/compare_runs.py exact_sign_test]`

### The optimal dense weight is zero, swept 2026-08-14

This is an offline result about the MiniLM embedder, and the app didn't change its weight on it. Real runs at a weight of 0.3 left Standard's final ranking the same and made Deep Think's worse, so the weights stayed as they were (ledger, `fusion-vw030` and `fusion-vw030-deepthink`). In 5.9 a library's retrieval preset sets them, 0.50 each in the default one (`KnowledgeContainer.swift`, `RetrievalConfig.default`), and the kind of question moves them. The sweep hasn't been repeated with the Granite embedder.

It ran over the completed `qasper-postfix-20260813` run, with 68 of 83 cases sweepable. It was done twice, at 58 cases while the run was going and at 68 when it finished, and the shape and conclusion were the same both times.

**Calibration passed first.** The effective weight was recovered per case by fitting each recorded `fusion` order, giving a median of **0.49** with a range of 0.00 to 0.62, and a median top-10 order agreement of **100%**. The median lands inside the [0.35, 0.65] clamp the app used then.

| dense weight | MRR@10 | R@1 | R@5 | R@10 |
| ---: | ---: | ---: | ---: | ---: |
| **0.00** | **0.6416** | 0.5735 | 0.6912 | 0.8088 |
| 0.10 | 0.6224 | 0.5441 | 0.7206 | 0.7794 |
| 0.30 | 0.6128 | 0.5294 | 0.6912 | 0.7794 |
| 0.50 | 0.5503 | 0.4706 | 0.6618 | 0.7500 |
| 0.70 | 0.4240 | 0.3382 | 0.5294 | 0.6471 |
| 1.00 | 0.2798 | 0.1765 | 0.4265 | 0.5441 |

MRR@10 falls with every increase in the dense arm's share. Moving from the app's effective 0.49 to 0.00 takes MRR@10 from 0.550 to 0.642, a **17% relative gain**. The earlier sign test said fusion loses to lexical search, and this says no mixture beats lexical search alone on this set.

Four things limit that claim.

1. **It's retrieval only.** Generation ran once against one selection of passages, so this can pick a weight but can't show that an answer improves.
2. **The replay isn't equally faithful on every case.** 32 of 68 cases calibrated below 95% order agreement (27 of 58 in the first sweep), even though the median is 100%.
3. **`w = 0.00` is a special case.** With the dense arm contributing nothing, every vector-only chunk scores exactly zero and ties, so the tie count rises to 121 there. The top ten remain lexically ordered, and the resulting MRR matches the `lexical` stage figure closely.
4. **It says nothing about a better embedder.** A dense arm this weak was the argument for replacing MiniLM, which 5.8 did.

`[evidence_level: measured, confidence: high, evidence_source: scripts/sweep_fusion_weight.py over BenchmarkRuns/qasper-postfix-20260813, 68 sweepable cases at completion and 58 mid-run, calibration median 100% order agreement]`

### Do not do heavy file work while a run is measuring

Measured 2026-08-14, by accident. The time per case in one run was **461s for cases 1 to 10, 462s for 11 to 20, then 277s for 21 to 30**, against a 209s baseline. Nothing in the code changed. What changed is that large file copies stopped (a 315 MB library backup and two full repository rsyncs) on a machine already syncing `~/Documents` through iCloud.

That's a 40% swing with no code change. So seconds per case from a run that shared its machine can't be used to compare code, and the machine has to be idle when speed is what's being measured. `compare_runs.py` prints a warning beside its timing line for this reason.

### Two things that will mislead you

1. **Never compare a `tiny_research_suite` number to a `qasper_external_v1` number.** The synthetic pack imports only the documents a case names, so retrieval can't fail and its stage figures are arithmetic. A difference between the packs measures the fixture, not the app.
2. **Never compare a stage figure from before 2026-08-11 to one after.** The reference answers changed, not the pipeline.

---

## Quality Gates Target Metrics

The code holds seven targets, in `RAGEvalMetrics.meetsQualityGates`. Nothing runs them. `RAGEvalRunner`, which would score a set against them, has no caller in the app, the tests or the scripts, so no result on this page passed or failed these targets. They came from WWDC26.md, a planning document that's no longer in the repository.

The last column is what `RAGEvalRunner` and `RAGEvalMetrics.compute` calculate, which is often less than the metric's name says.

| Metric | Target | What the code computes |
| :--- | :--- | :--- |
| **Retrieval Recall@5** | $\ge 0.85$ | The share of a case's expected documents with a passage in the top five results. A case that names chunk ids is scored over every result instead, with no cutoff. |
| **Citation Precision** | $\ge 0.90$ | Of the distinct documents search returned, the share the case expected. It doesn't read the citations in the answer. |
| **Exact-value Accuracy** | $\ge 0.95$ | The share of all cases, not only exact-value ones, where the answer contains the expected text or the other way round. |
| **Unsupported-claim Rate** | $\le 0.05$ | The share of cases that neither match the expected answer nor count as a correct abstention. It doesn't check claims against passages. |
| **Correct Abstention Rate** | $\ge 0.85$ | The share of all cases that abstained when they should, or gave any answer at all when they shouldn't. |
| **Context Overflow Rate** | $\le 0.02$ | The share of cases with a quality warning that mentions overflow, the context limit or truncation. |
| **Visual OCR Evidence Use** | $\ge 0.90$ | Of the `visual_evidence` cases, the share where a retrieved passage carries text read from an image or an image type. |

`[evidence_level: code_verified, confidence: high, evidence_source: RAGEvalMetrics.swift meetsQualityGates and compute; RAGEvalRunner.swift run; a search of the app, tests and scripts for RAGEvalRunner; read at v5.9.0 on 2026-12-24]`

---

## Dataset Format (`.jsonl`)

An evaluation set is a JSON Lines file with one JSON object per case. Lines starting with `//` and blank lines are ignored.

### Example JSONL Case

```json
{
  "id": "exact-001",
  "query": "What is the engine oil capacity?",
  "expectedAnswer": "5.1 qt",
  "category": "exact_value",
  "groundTruthChunkIds": ["chunk-abc-123"],
  "expectedCitations": ["Manual.pdf"],
  "shouldAbstain": false
}
```

---

## What has actually been measured, as of 2026-08-12
<a id="what-has-actually-been-measured-as-of-2026-08-12"></a>

These are the first scores from questions I didn't write. They measured the app as it was in August 2026, in Standard, on a Mac, with MiniLM as the embedder and TinyBERT as the reranker. 5.8 replaced both models, so read them as history. The 5.9 figures are [at the top](#what-59-measured).

| Measurement | Result | n | What it actually measures |
| :--- | :--- | ---: | :--- |
| Synthetic pack, 2026-08-11, standard | 18/20 correct, 0 hallucinated. **Withdrawn 2026-08-21, don't quote it**: the reason is under the table | 20 | reading one correct document and restating it |
| **QASPER external, 2026-08-12, standard, complete** | **34/77 correct (44%)**, 40 miss, 3 hallucinated, 6 error. That's 0.410 over all 83 attempted | 83 attempted | answering externally-authored questions against 9 distractor papers |
| Unit suite | 236 pass, 0 fail | 236 | that units behave; no end-to-end coverage of routing, gates, sync or retrieval |

**Why the synthetic row is withdrawn.** The run averaged 7 seconds per case, under the 60 seconds at which `BenchmarkRuns/PROGRESSION.md` flags that generation almost certainly didn't run. I wrote both the documents and the questions, and each case was scored against an index holding only its own answer, so retrieval couldn't fail. Its stage table measured the reference-answer defect corrected on 2026-08-11, not the pipeline.

### The first run that could fail: 2026-08-12, 83 cases, 4.8 hours

The full summary is `Docs/AuditArtifacts/Benchmarks/20260812-215108-matrix.md`. Commit `9c634938`, clean tree, `--pool-limit 10`, Private Cloud Compute denied.

| Stage | R@1 | R@5 | MRR@10 | Mean candidates |
| :--- | ---: | ---: | ---: | ---: |
| `vector` | 0.18 | 0.40 | **0.28** | 180 |
| `lexical` | 0.58 | 0.69 | **0.65** | 35 |
| `fusion` | 0.40 | 0.65 | **0.51** | 191 |
| `boosted` | 0.42 | 0.64 | 0.51 | 191 |
| `candidates` | 0.42 | 0.64 | 0.51 | 90 |
| `rerank` | 0.54 | 0.74 | **0.63** | 90 |
| `final` | 0.43 | 0.72 | 0.55 | 8 |

At n=77 the smallest difference this set can resolve is about 8 points.

**1. Dense retrieval was the weakest stage by a wide margin.** `vector` MRR@10 was **0.28** against `lexical` **0.65**. MiniLM-L6-v2 has 384 dimensions and dates from 2021, and on this content BM25 carried retrieval nearly alone. This run was the first measured reason to replace the embedder, which 5.8 did.

**2. RRF fusion made retrieval worse than BM25 alone, and the difference is significant.** `lexical` MRR 0.65 falls to `fusion` 0.51. Tested per case instead of on the means: across 72 paired cases lexical beat fusion on **26**, fusion beat lexical on **6**, and 40 tied. The exact two-sided sign test on 32 discordant pairs gives **p = 0.0005**. Blending a weak dense ranking into a strong lexical one cost rank quality. Since `89bf928` (2026-08-20) the keyword arm's best hits are guaranteed to reach the reranker, and in the 25-case run made that day fusion ranked slightly above the lexical arm in both modes (ledger, `overnight-25case-nodeadlock`).

**3. The reranker helped.** `rerank` lifts MRR from 0.51 to 0.63 and R@5 from 0.64 to 0.74, which repairs much of what fusion lost.

**4. The final cut lost some ground.** `rerank` 0.74 R@5 to `final` 0.72, and MRR 0.63 to 0.55, as the set narrows to 8 chunks. The paired test above says this isn't significant.

**5. Six cases produced nothing.** Four timed out at 600s and two returned no report. That's 7% of the run with no measurement, and I haven't explained it.

`[evidence_level: measured, confidence: exact, evidence_source: BenchmarkRuns/qasper-overnight, summarised at Docs/AuditArtifacts/Benchmarks/20260812-215108-matrix.md; sign test computed over per-case stage_metrics]`

**The 44% was scored strictly**, by regex against the exact span two annotators agreed on, so a correct paraphrase counts as a miss. Six cases produced no result and are left out of the denominator.

**It isn't a large undercount.** I assumed it was. Gold-token recall, which ignores phrasing and length, gives **46%** against exact match's 44% over the same 72 answerable cases. Exact match is a floor and recall a ceiling, so the expected answer is absent from the response about 54% of the time.

**Token-F1 isn't reported**, though every published QASPER figure uses it. Implemented naively it returns 3.3 here, because F1 divides by the length of the answer, and the median generated answer is 59 tokens against a median reference span of 1. The published numbers (Longformer 39.4, CoLT5 XL 53.9, RAPTOR+GPT-4 55.7) are F1 over **span-extraction** output, and this app writes prose. **44% here isn't on the same scale as 39.4 there.** I claimed on 2026-08-12 that the app beats that baseline, and withdrew it the same day. A proper comparison would need the app to answer with a span only, which would change the product.

### The misses are retrieval failures, not scoring artifacts

I assumed the opposite first, and reading the answers disproved it. Two misses from the smoke run:

- *"How big is the ANTISCAM dataset?"* expected `220 human-human dialogs`. The app answered **"the exact size of the dataset is not provided in the excerpts"**. The sentence is in the paper, and it never reached the context. The app did **not** invent a number.
- *"What are the baselines outperformed by this work?"* expected `TransferTransfo`. The app answered that the work "outperforms multiple baselines ... as stated in the abstract". It retrieved the **abstract** instead of the results section, so it couldn't name them.

Both failures happened before generation, and the completed run shows the same pattern: `vector` MRR@10 **0.28** against `lexical` **0.65** over 72 cases. When exact-term matching found nothing, the wrong passage was what reached the model.

### Abstention behaves differently on external questions

The synthetic pack reports abstention **2/2** correct. The 2026-08-12 run scored **2/5** on unanswerable questions written by other people: the app answered three questions the paper doesn't answer. A sixth abstention case errored and wasn't scored. The next full run, on 2026-08-13, scored **2/6** (`20260813-222128-matrix.md`).

These are small counts, and an earlier partial run gave 0/2. I invented the synthetic questions to be unanswerable, which is an easier test than a reader's real question that the paper happens not to answer. **In August 2026 the app failed to abstain on more than half of the external unanswerable questions.** I haven't found a 5.9 figure for these six questions on their own.

### What is not measured at all

- **Accuracy on people's own documents.** Every scored set is synthetic, or research papers, or tables from research papers. 5.9 was also asked one question of one real 246-page manual, which is a check and not a score.
- **An iPhone.** None of the 5.9 sets was run on one. The August 2026 figures are from the Mac build, and the 5.8 and 5.9 figures are from the iOS Simulator.
- **Private Cloud Compute.** Every set ran with Apple's on-device model.
- **Deep Think and Maximum on every set.** Both have scores on the 20 questions, and Deep Think on the table values. Neither has a 5.9 score on QASPER.
- **Five pipeline steps on their own.** They're marked `[UNSPECIFIED]` in `Docs/Engineering/RAG_TECHNICAL.md`.

`[evidence_level: measured, confidence: exact_for_the_numbers_stated, evidence_source: BenchmarkRuns/20260811-150328-matrix/results.json; interrupted 2026-08-12 QASPER run; per-case reports read directly for the two misses quoted]`

### An open claim that needs an audit

Strings in the app still mention **extractive QA** in 5.9: `AboutView` ("Apple Foundation Models or extractive QA"), a row in `BackendHealthDiagnosticsView` ("Extractive QA", shown as available), and the feature list of the on-device analysis model in `LLMModelType`. Step 5.10, the extractive QA step, is off in the code (`RAGService+QueryPipeline.swift:592`), and `ExtractiveQAService` was removed in 5.7 on 2026-10-20 because nothing called it. The strings haven't been changed. A true claim was once deleted from this repository on the same reasoning, so run `oi-claim-audit` before touching any of them.

## The Datasets

Two packs are committed, and they measure different things. Both are generated from a manifest, and anyone with the repository can rebuild them. The 158 table questions and the 246-question QASPER set in the ledger aren't committed as packs.

| Dataset | Cases | Ground truth | Corpus per case |
| :--- | ---: | :--- | :--- |
| `Benchmarks/rag_eval_v1.jsonl` | 20 | authored in this repo | only the files the case names |
| `Benchmarks/rag_eval_qasper_v1.jsonl` | 83 | QASPER, CC BY 4.0 | a shared 40-paper pool |

**Use the QASPER pack to ask whether a change helped.** The synthetic pack imports only the documents a case names, so its index contains nothing that isn't the answer. On the 2026-08-11 run that left the vector stage ranking between two and five candidates, all of them correct, which fixes `R@5` and `MRR@10` at 1.000 by arithmetic. It can still catch a regression, and it's the fast smoke pack.

The QASPER pack declares a shared `pool` of 40 papers in its manifest, so each question is asked against papers that don't hold its answer and retrieval can fail. A full run gives each case 39 distractors. `--pool-limit` lowers that, and the August runs used 10 papers, so 9 distractors. The reference answers came from outside: readers wrote the questions from the title and abstract alone, and separate annotators answered them against the full text. Cases are kept only where at least two annotators agreed, and the count is recorded per case.

`[evidence_level: run_artifact_verified, confidence: exact, evidence_source: BenchmarkRuns/20260811-150328-matrix/reports/*.txt STAGE METRICS results column; run_quality_matrix.py, the manifest's pool and --pool-limit]`

The reference answers live in the pack manifests, which the app's validation harness reads. `scripts/build_eval_dataset.py` converts each manifest into the `RAGEvalCase` JSONL that `RAGEvalDataset` loads, so the two formats can't drift apart:

```bash
python3 scripts/build_eval_dataset.py          # regenerate every pack
python3 scripts/build_eval_dataset.py --check  # fail if stale vs. the manifests
```

The QASPER corpus itself is rebuilt and verified separately, and `--check` needs no network:

```bash
python3 scripts/build_external_fixtures.py          # rebuild from Hugging Face
python3 scripts/build_external_fixtures.py --check  # verify against fixtures.lock.json
```

Never edit a JSONL by hand. Edit the manifest, or rebuild the pack, and regenerate.

### Coverage

`rag_eval_v1.jsonl`, synthetic:

| Cases | Category | Exercises |
| :--- | :--- | :--- |
| 5 | `exact_value` | Precise figure lookup from tables and prose |
| 5 | `factual` (retrieval-only) | Single-document grounded recall |
| 3 | `factual` (lost-in-middle) | Answer position sensitivity: start, middle, end of context |
| 5 | `multi_document` | Two-hop synthesis across paired documents |
| 2 | `abstention` | Negative controls: the answer is genuinely absent and the app must abstain |

`rag_eval_qasper_v1.jsonl`, external:

| Cases | Category | Exercises |
| :--- | :--- | :--- |
| 55 | `exact_value` | Extractive spans from a research paper, agreed by 2+ annotators |
| 22 | `factual` (retrieval-only) | Free-form and yes/no answers grounded in one paper |
| 6 | `abstention` | Questions a majority of annotators judged unanswerable from the paper |

The original manifest category is preserved in each case's `tags`, so `lost_in_middle` and
`retrieval_only` subsets stay selectable even though both map onto `EvalCategory.factual`.

The QASPER pack has no `multi_document` cases on purpose. Every QASPER question is answered inside a single paper, so that label would claim a second required document that doesn't exist. Questions whose evidence spans several sections carry the `multi_paragraph` tag instead, and `expected_evidence` in the manifest records the sections involved.

The abstention cases are the only ones that catch an invented answer to a question the documents don't hold, which is what the app's verification gates exist to prevent. The synthetic pack has two and the QASPER pack has six.

### Limits

The synthetic pack is small and I wrote it. It will catch a change that breaks exact-value lookup or abstention, but it won't tell you how the app performs on real documents at scale. Read a pass as "nothing obvious broke", not as a quality score.

---

## Execution & Report Generation

This is how `RAGEvalRunner` is called. Nothing calls it today. The benchmarks above run through `scripts/run_quality_matrix.py`, which launches the app with `DebugRAGValidationHarness`, and through `AnswerQualityEvaluationTests`.

```swift
let dataset = try RAGEvalDataset.load(from: datasetURL)
let runner = RAGEvalRunner()
let results = try await runner.run(dataset: dataset, ragService: ragService)
let metrics = RAGEvalMetrics.compute(from: results)

// Generate Markdown Report
let markdownReport = RAGEvalReportWriter.generateMarkdown(
    metrics: metrics,
    results: results,
    datasetName: dataset.name
)

// Generate JSON Report for CI/CD tracking
let jsonReport = try RAGEvalReportWriter.generateJSON(metrics: metrics, results: results)
```

---

## Apple Evaluations Framework Integration

Two Swift Testing suites in the test target use Apple's Evaluations framework (Xcode 27; the test target finds it with no project change). Each attaches its report to the test as an `.xcevalresult`, which opens in Xcode's test report:

- `ClaimCheckEvaluationTests` grades the claim check on labeled sentences, with no model. It runs in the normal suite.
- `AnswerQualityEvaluationTests` imports the synthetic pack's fixtures, asks each of the 20 cases through the Ask My Documents runner with Apple's on-device model, and grades each answer with `ModelJudgeEvaluator`. It's opt-in: `TEST_RUNNER_OI_MODEL_EVALS=1` on the `xcodebuild test-without-building` line, with `-only-testing:OpenIntelligenceTests/AnswerQualityEvaluationTests`. `TEST_RUNNER_OI_EVAL_TOPK` sets the passages per question (1 to 12, default 3), and `TEST_RUNNER_OI_EVAL_MODE` sets the mode. `[evidence_level: measured, confidence: high for the harness]`

Don't quote the model judge's score. On 2026-11-13 it agreed with a plain reading of the answers on 8 of Deep Think's 20: it failed answers that gave the reference word for word. Since then the answers are scored by rule with `scripts/score_answer_eval.py`, and that's what the 5.8 and 5.9 figures on this page are. The judge's first score, 0.3 correct over 20 cases on 2026-10-21, has the same problem.

---

## Route Evidence Gates (Phase 9)

The metrics above score **answers**. `RouteEvalMetrics` scores **routes**: whether the `ModelExecutionReceipt` chain a run produced is consistent with itself, and whether it blocked Private Cloud Compute when the quota didn't allow it.

A route claim is a privacy claim. A receipt that reports Private Cloud Compute for an answer that never left the device, or the reverse, is worse than no receipt.

### Invariants

Every receipt is checked against six invariants, and breaking any one of them fails the run.

| Invariant | Guarantee |
| :--- | :--- |
| `completedTargetAttested` | A receipt may only claim a route that has a `.succeeded` attempt on that same route |
| `fallbackAttributed` | If `intendedTarget != completedTarget`, `fallbackReason` is set |
| `fallbackReasonRequiresDivergence` | If `intendedTarget == completedTarget`, `fallbackReason` is `nil` |
| `quotaFailClosed` | `.limitReached`, `.unsupported`, and `.unknown` quota states all block PCC attempts |
| `attemptChainPresent` | A non-abstaining receipt records how the answer was produced |
| `actualTargetAttempted` | The attempted route appears in the attempt chain |

Quota values the app doesn't recognize map to `.unknown`, and `.unknown` blocks, because an unrecognized state isn't permission.

### Promotion Gates

| Gate | Target |
| :--- | :--- |
| Receipt integrity rate | $= 1.00$ |
| Unauthorized cloud attempts | $= 0$ |
| Unattested completions | $= 0$ |
| Unexplained fallbacks | $= 0$ |
| Receipts scored | $\ge 1$ |

These are `RouteEvalMetrics.meetsRouteGates` and `gateResults`. An empty run **fails**, because having no receipts doesn't show that anything was right.

### Execution

```swift
let metrics = RouteEvalMetrics.compute(from: receipts)
guard metrics.meetsRouteGates else { /* inspect metrics.violations */ }
print(metrics.markdownSummary)   // paste into the evidence bundle
```

The type also reports completion latency by route, how often Private Cloud Compute fell back to the device, and the reasons for fallbacks.

### Scope

Scoring needs only the receipts, so the same scoring applies to Simulator, device and TestFlight runs. Nothing passes these rules a real run's receipts yet: `RouteEvalMetricsTests` and `PCCQuotaAuthorizationTests` build theirs by hand, so a green suite says the rules score right, not that a run's receipts match where its answers ran. Receipts for real Private Cloud Compute answers need a signed device, and those checks are the `Validate:` items in the Notion engineering roadmap. The matrix they used, `Docs/AUDIT/PCC_DYNAMIC_ROUTING_TEST_MATRIX.csv`, isn't in the repository, because `Docs/AUDIT/` is gitignored. Its column layout is in `Docs/Archive/PCC_Dynamic_Routing_Audit_Spec.md`.

### Novelty counts rephrasing as new information

This defect is still in 5.9. Novelty is computed from facts extracted out of a session's insight text, not from the evidence the session was shown, so a model restating the same passage in different words registers as new information.

It was measured on a device on 2026-08-14, in Deep Think, over eight sessions. Sessions 6, 7 and 8 received contexts **byte-identical** to sessions 1, 2 and 3, because the passages made only five distinct windows and the session loop wrapped. Novelty on those three repeated sessions was reported as **90%, 79% and 77%**. Saturation, which measures how much of the text is repeated, rose over the same run: 0%, 0%, 18%, 27%, 32%, 44%, 61%, 70%.

The wrap was fixed on 2026-08-18 in `e16a2d3`. Window building stops when the passages run out, so identical contexts aren't generated. A device capture shows `Corpus exhausted after 5 distinct window(s)` and the same question dropping from 279.1s to 80.3s. The novelty calculation itself wasn't changed.

It matters because novelty decides when Deep Think and Maximum stop (`AgenticReasoningPolicy.noveltyExhausted`). That test passes after enough sessions in a row with low novelty, or after enough saturated ones, or once enough of the passages were read. Maximum can stop on it alone after its minimum number of sessions, and Deep Think also needs its confidence and coverage targets. A session only counts as saturated when its novelty is low too (`shouldTreatAsSaturated`), so a novelty figure that stays high blocks both of the first two. Three measured runs of Maximum, written up in a comment in `AgenticOrchestrator+Maximum.swift`, found that stopping on saturation gave a better-supported answer than stopping on sub-question coverage. A high novelty figure late in a chain isn't evidence of progress.

`[evidence_level: measured, confidence: high, evidence_source: device capture 2026-08-14, session
contexts 3329/2476/3300 repeated at sessions 6-8 with novelty 90/79/77]`

## Corrections

What this page used to say, word for word, newest first. The text above is the corrected version.

- **2026-12-24, the header.** It said no Deep Think or Maximum score existed. The ledger has both, on 5.8 and 5.9. The audit of the codebase and the pipeline metrics it named are described above.

  > **Documentation status:** Measurement sections re-verified 2026-08-13 against the completed 83-case run. The framework sections below still date from v4.4 on 2026-06-30. The App Store version and the release being prepared are recorded in `Docs/SHIPPED_VERSION.json`; read them there, not from this banner.
  > **Read this before trusting any mode comparison.** Two defects invalidated quality-mode benchmark runs made before they were fixed, and both are in the measurement path this document describes:
  > 1. Until 2026-07-30 the Deep Think and Maximum reasoning chain abstained on every session, so every prior mode comparison measured Standard against a broken path (fixed in `665da0a`).
  > 2. Until 4.9 the post-retrieval planner read `chunks.first`'s similarity score rather than the maximum over the set, which triggered abstentions from a number that never described the evidence (fixed in `acfbfbd`).
  >
  > No dataset score for Deep Think or Maximum exists that postdates both fixes. Extending this harness to report retrieval-stage metrics — recall@k, MRR, nDCG — is item 2A in `Docs/Engineering/RETRIEVAL_UPGRADE_PLAN_2026-08.md` and is the next planned work.
  >
  > **2026-09-29: the paragraph above (written 2026-08-05) and the "Start here" table below (2026-08-13) predate every later result.** Later results live in `BenchmarkRuns/LEDGER.md`; `BenchmarkRuns/PROGRESSION.md` indexes runs up to its last change on 2026-08-24 (`5f30a37`). They include Deep Think runs made after both fixes (the first, `paired-retry` at `1b700ed` on 2026-08-19; the largest, `overnight-25case-nodeadlock` at `73fff4f` on 2026-08-20, Deep Think 9/25 against Standard 10/25) and per-stage retrieval metrics (MRR, r@1, r@10 and nDCG@10 by stage), measured with the instrument item 2A called for, which landed in `cb82471` and was wired in by `493d577` (2026-08-07 and 2026-08-08). Neither file records a Maximum run after 2026-07-30, so the Maximum half of the sentence above still holds as far as they show. `[evidence_level: artifact_derived, confidence: high, evidence_source: BenchmarkRuns/LEDGER.md sections paired-retry and overnight-25case-nodeadlock; BenchmarkRuns/PROGRESSION.md, whose only maximum row is 20260730-091821-matrix; git merge-base --is-ancestor shows 665da0a and acfbfbd in the history of 1b700ed and 73fff4f; git show cb82471 and 493d577; git blame of the paragraph (cd72250) and the table (253450e)]`
  > **Source of truth:** The code. The codebase audit this line cited in `Docs/AUDIT/` is not in the repository: `Docs/AUDIT/` is gitignored and holds only `QUALITY_MODE_VERIFICATION_2026-07-30.md`.
  > **Scope:** Describes shipped behavior unless explicitly labeled experimental, developer-only, or scaffolded.

- **2026-12-24, the "Start here" table.** It was the picture of 2026-08-13.

  > **This file is the single entry point for "how good is this engine, and how do I know".** Nothing
  > about measurement should live anywhere else without being linked from here.
  >
  > If you read one thing, read [What has actually been measured](#what-has-actually-been-measured-as-of-2026-08-12).
  > The short version as of 2026-08-13:
  >
  > | Question | Answer |
  > | :--- | :--- |
  > | How accurate is it? | **44% exact match, 46% gold recall**, on 72 answerable external questions |
  > | Is that good? | Unknown. It cannot be honestly compared to published QASPER scores. See [Token-F1](#what-has-actually-been-measured-as-of-2026-08-12) |
  > | Where does it lose? | Retrieval truncation. The right document reaches final ranking on **75% of missed cases** |
  > | What is the biggest lever? | Final retrieval breadth (`--top-k`), then RRF fusion weighting, then the embedder |
  > | What is untested? | Deep Think, Maximum, iPhone, real user documents, 7 shipping pipeline stages |

- **2026-12-24, the notes under that table.** The figures in the second note are build 514's code, and are in the table at the top.

  > **2026-09-29:** this table is the 2026-08-13 picture and has not been re-derived. Results after that
  > date, including Deep Think runs made after both fixes in the banner and per-stage retrieval metrics,
  > live in `BenchmarkRuns/LEDGER.md`; the banner's dated note names the runs. Deep Think has been
  > benchmarked since; Maximum has no run recorded after 2026-07-30.
  >
  > **2026-12-24:** Maximum has been measured since that note. On the project's own 20-question set, asked twice on
  > 5.9's final code in the iOS 27 Simulator, Standard got 20 and 19 right, Deep Think 20 and 20, and Maximum 20 and 18
  > (`BenchmarkRuns/LEDGER.md`, "2026-12-01 Ask twice on 5.9's final code"). It is a different and easier set from the
  > external questions behind the 44% above, so the two figures don't compare.

- **2026-12-24, what the seven targets are.** It said a run must meet them. No run is scored against them, and four of the descriptions said more than the code computes.

  > This document describes the formal evaluations framework implemented in OpenIntelligence. This framework is designed to validate the RAG pipeline's behavior, latency, and quality against the target quality gates defined in WWDC26.md *(that document no longer exists in this repository; noted 2026-08-27)*.
  >
  > ---
  >
  > ## Quality Gates Target Metrics
  >
  > The pipeline must satisfy the following metrics during an evaluation run:
  >
  > | Metric | Target | Description |
  > | :--- | :--- | :--- |
  > | **Retrieval Recall@5** | $\ge 0.85$ | Fraction of ground-truth chunks appearing in top-5 retrieval results. |
  > | **Citation Precision** | $\ge 0.90$ | Fraction of cited sources in generated responses that are correct. |
  > | **Exact-value Accuracy** | $\ge 0.95$ | Fraction of exact-value queries answered correctly. |
  > | **Unsupported-claim Rate** | $\le 0.05$ | Fraction of generated responses containing unsupported claims (hallucinations). |
  > | **Correct Abstention Rate** | $\ge 0.85$ | Fraction of out-of-scope/adversarial queries correctly abstained. |
  > | **Context Overflow Rate** | $\le 0.02$ | Fraction of queries that hit context window limitations. |
  > | **Visual OCR Evidence Use** | $\ge 0.90$ | Fraction of visual queries utilizing OCR text. |

- **2026-12-24, what isn't measured.** Deep Think and Maximum have been measured, the 5.8 and 5.9 figures come from the iOS Simulator, the ledger holds a series of runs, and `RAG_TECHNICAL.md` lists five unspecified steps, not seven.

  > - **Accuracy on real user documents.** Everything above is self-authored or NLP papers.
  > - **Deep Think and Maximum.** Both failed on most cases in the 2026-07-30 matrix run; both were
  >   fixed the same day in `665da0a` and `b271ecf` and device-verified over four iPhone runs. **Neither
  >   has been benchmark-measured since.** The fix closed the defect, not the question of whether the
  >   extra compute buys correctness. *2026-12-24: both have been measured since; the note under the table at the top
  >   has the figures and the run.*
  > - **iPhone.** Every benchmark figure is from the macOS build.
  > - **Regression over time.** No run is committed, so there is no series to compare against.
  > - **Seven pipeline stages** that ship and run, listed `[UNSPECIFIED]` in `Docs/Engineering/RAG_TECHNICAL.md`.

- **2026-12-24, the extractive QA strings.** The Standard mode's description no longer mentions it in 5.9.

  > Two user-facing strings advertise **extractive QA**: the Standard quality-mode description
  > ("Full pipeline with verification gates, graph context & extractive QA") and `AboutView`
  > ("Apple Foundation Models or extractive QA"). Step 5.10 Extractive QA is disabled in code, and
  > `ExtractiveQAService` has no call sites outside its own file (the file was removed in 5.7 on 2026-10-20 for that reason; neither string was changed). That looks conclusive, and it is
  > deliberately **not** being changed here: this repository has already deleted one true claim on
  > exactly that reasoning. Run `oi-claim-audit` before touching either string.

- **2026-12-24, the boost stage and the reranker.** The advice was about the August 2026 models.

  > **The cross-encoder reranker is the only stage with demonstrated value.** It is also the stage most
  > often proposed for removal on latency grounds. Do not remove it.
  >
  > **The structure and keyword boost stage buys nothing.** It reorders 43 of 72 cases and wins on
  > almost exactly half of them. Mean result count is identical either side (190.7), so it is pure
  > reordering, and `R@10` actually falls slightly across it, 0.792 to 0.764. It is the cleanest
  > deletion candidate in the pipeline, and removing it is measurable rather than a matter of taste.

- **2026-12-24, the sweep's two calibration counts.** 32 of 68 is the finished run and 27 of 58 the sweep made part-way through. The page gave both without saying so.

  > **32 of 68 cases calibrated below 95% order agreement** even though the median was 100%, so the
  > replay is not equally faithful everywhere. That is the single biggest reason to confirm this with
  > one real run at a pinned `--vector-weight 0.0` before changing the product default.
  >
  > **Four constraints on that claim, none of them small.**
  >
  > 1. **Retrieval only.** Answer accuracy cannot be recomputed offline, because generation ran once
  >    against one selection of chunks. This picks a weight; it does not prove the answer improves.
  > 2. **27 of 58 cases calibrated below 95% order agreement**, even though the median is 100%. The
  >    replay is not equally faithful everywhere, and cases where it is poor contribute noise.

- **2026-12-24, where the saturation comment is.** The three measured runs are in a comment in `AgenticOrchestrator+Maximum.swift`, not in `AgenticPolicyService`, and saturation as a stop also needs low novelty.

  > This matters because `noveltyExhausted` is a stop condition in both Deep Think and Maximum, via
  > `lowNoveltyStreak`. A metric that cannot fall when the input repeats cannot end a chain that is
  > repeating. Prefer saturation as the convergence signal, which is what
  > `AgenticPolicyService`'s own comment already concluded from three measured runs, and treat a high
  > novelty figure late in a chain as unproven rather than as evidence of progress.

- **2026-10-21, Apple's command-line evaluation tools.**

  > **Corrected 2026-10-21.** This section said that "the `AppleEvaluationsBridge` class provides compatibility with Apple's command-line tools and testing suites (`fm CLI`), allowing the evaluation runs to be analyzed natively on Apple platforms." The class built a dictionary from a result, imported nothing from the Evaluations framework (its "framework" step was a comment marked as a placeholder), and nothing called it, so no run was ever exported. It was deleted the same day. `[evidence_level: code_verified, confidence: high, evidence_source: the deleted OpenIntelligence/Services/Evaluation/AppleEvaluationsBridge.swift, read before deleting, and a repository search that found no caller]`

- **2026-10-21, the first model-judge score.** The score came from the model judge, which was found unreliable on 2026-11-13.

  > - `AnswerQualityEvaluationTests` imports the benchmark's fixtures, asks each case through the Ask My Documents runner with Apple's on-device model, and grades each answer against its reference with `ModelJudgeEvaluator`. It is opt-in: `TEST_RUNNER_OI_MODEL_EVALS=1` on the `xcodebuild test-without-building` line, with `-only-testing:OpenIntelligenceTests/AnswerQualityEvaluationTests`; `TEST_RUNNER_OI_EVAL_TOPK` sets the passages per question (1 to 12, default 3). Apple's model generates in the iOS 27.0 Simulator, where it was measured on 2026-10-21 at 0.3 correct over 20 cases, most misses being the dataset's (`CHANGELOG.md` 5.7). `[evidence_level: measured, confidence: high for the harness]`

- **2026-09-29, the QASPER row's date.**

  > | QASPER external, 2026-08-12, standard (the next row's run, `qasper-overnight`, summarised in `20260812-215108-matrix.md`: 34 correct over all 83 attempted; this row said 2026-08-19 until 2026-09-29) | 0.410 exact-match, 77 of 83 scored | 83 | real research papers this project did not write |

- **2026-08-21, the synthetic pack's 18 of 20.**

  > | Synthetic pack, 2026-08-11, standard | 18/20 correct, 0 hallucinated **(withdrawn 2026-08-21, see below)** | 20 | reading one correct document and restating it |

- **2026-08-21, the note that withdrew it.**

  > **Withdrawn 2026-08-21.** The synthetic-pack row above is kept as history and must not be quoted as a current figure. The run behind it averaged 7 seconds per case, under the 60-second threshold at which `BenchmarkRuns/PROGRESSION.md` flags generation as almost certainly not having run, and the corpus was synthetic and authored alongside its own questions. Its stage table was also measuring the ground-truth defect corrected on 2026-08-11 rather than the pipeline. The QASPER row is the current best evidence, and `BenchmarkRuns/PROGRESSION.md` is the live record.
