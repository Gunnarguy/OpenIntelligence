# OpenIntelligence RAG Benchmarks

This folder holds the question sets for the app's search and answers, and the documents they ask about. It describes the scripts as they are in 5.9, read at v5.9.0 on 2026-12-24. What the runs found is in [`Docs/EVALS.md`](../Docs/EVALS.md) and [`BenchmarkRuns/LEDGER.md`](../BenchmarkRuns/LEDGER.md).

A benchmark uses the app's own pipeline. The runner launches a Debug build with `--rag-validation`, and `DebugRAGValidationHarness` imports the documents, asks the question through `RAGService.queryWithAudit` and prints a report, which the runner scores. It doesn't change retrieval, ranking, generation or verification.

There are two ways to run a set:

- `python3 scripts/run_quality_matrix.py --app <path>` runs every case under every quality mode and reports the differences. Use this one.
- The validation dashboard in a Debug build (`ValidationDashboardView`, under the developer diagnostics) opens a manifest or one document and shows each case's report. It doesn't score the answers, and it finds a manifest's documents only when the manifest sits directly in `Benchmarks/`.

## Manifest Format

Benchmark manifests are JSON files with a top-level `cases` array:

```json
{
  "version": 1,
  "name": "my-local-suite",
  "defaults": {
    "quality_mode": "standard",
    "timeout_seconds": 300
  },
  "pool": ["Benchmarks/Fixtures/distractor_manual.pdf"],
  "cases": [
    {
      "id": "fuel_capacity",
      "category": "exact_value",
      "input_files": ["Benchmarks/Fixtures/private_manual.pdf"],
      "query": "How many gallons of gasoline can this vehicle hold?",
      "quality_mode": "standard",
      "expected_behavior": "answer",
      "expected_answer_patterns": ["(?i)\\b14\\.3\\s*(us\\s*)?gal(lons?)?\\b"],
      "expected_source": {
        "filename": "private_manual.pdf",
        "page": 2
      },
      "expected_sources": [
        {"filename": "private_manual.pdf", "page": 2}
      ]
    }
  ]
}
```

`scripts/run_quality_matrix.py` takes the modes from `--modes` and the time limit from `--timeout` (600 s by default), so it ignores a manifest's `quality_mode` and `timeout_seconds`. The dashboard reads `quality_mode`. Neither reads the `page` of an expected source.

The runner also reads three optional fields:

- `pool` (top level): repository-relative paths imported for every case, so retrieval has distractors to beat. `--pool-limit N` keeps the case's own documents and fills the remaining slots in manifest order. `qasper_external_v1` declares a 40-paper pool, and `tiny_research_suite` has none.
- `expected_sources` (per case): every document the answer needs, as `filename`/`page` objects. All of them are passed as the documents retrieval should find. Without the list the runner uses `expected_source.filename`. Cases whose `expected_behavior` is `abstain` aren't scored on retrieval.
- `expected_evidence` (per case): objects whose `excerpt` is matched against the retrieved passages, to report whether the answer's passage reached the model.

`[evidence_level: code_verified, confidence: high, evidence_source: scripts/run_quality_matrix.py run_one, score and main; ValidationDashboardViewModel.swift runSuite; top-level and case keys of Benchmarks/ResearchFixtures/*/manifest.json; read at v5.9.0 on 2026-12-24]`

The categories in use:

- `exact_value`
- `table_spec`
- `missing_evidence`
- `lost_in_middle`
- `multi_hop`
- `summary`
- `retrieval_only`

`scripts/build_eval_dataset.py` converts `exact_value`, `retrieval_only`, `lost_in_middle`, `multi_hop` and `missing_evidence`. It has no mapping for `table_spec` or `summary`.

`expected_behavior` is one of two values:

- `answer`: every regex in `expected_answer_patterns` must match, and an answer that abstains is a miss.
- `abstain`: the response must contain an abstention phrase such as "not enough information" or "cannot determine".

`input_files` are resolved from the root of the repository. Private documents go in `Benchmarks/Fixtures/`, with a name that starts with `private_`. Git ignores those names and every PDF. A document there with another name isn't ignored.

## Running

`Docs/ai/RUNBOOK.md`, section "## Retrieval benchmark", says how to build the unsigned macOS Debug app the runner needs and gives the `scripts/run_quality_matrix.py --app <path>` commands. The tiny pack is the default, and `--manifest` picks the QASPER one.

A Mac run writes into the library in `~/Library/Application Support/OpenIntelligence`, so back it up first, as [`baselines/README.md`](baselines/README.md) describes. `--simulator <UDID>` runs in an iOS Simulator instead and writes only to that Simulator's library. It needs a Debug build whose Simulator model switches are patched (`scripts/sim_model_copy.py`).

## Output

`scripts/run_quality_matrix.py` writes `BenchmarkRuns/<timestamp>-matrix/` with `report.md`, `results.json` and a report per case under `reports/`. Git ignores the run folders, so none of them is in a clone. What each run tested and settled goes in `BenchmarkRuns/LEDGER.md`, which is tracked.

## Research Fixture Packs

`Benchmarks/ResearchFixtures/README.md` says which pack to use (`qasper_external_v1` for measuring anything, `tiny_research_suite` for smoke checks) and what the licenses allow.

`python3 scripts/prepare_rag_research_fixtures.py --preset tiny` generated the tiny pack. Running it again deletes and rewrites the tracked `tiny_research_suite/` folder (`ensure_clean_pack`, with `--overwrite` on by default), so diff the result before keeping it.

## Limitations

- This is a debug harness for a Mac or an iOS Simulator. It isn't telemetry, and the runner has no option for an iPhone.
- It scores the text of the validation report, so it depends on the report's current format.
- It checks whether the expected documents and passages were retrieved. It doesn't check whether each citation supports its sentence.
- The time it reports is the whole launch, import and answer, not one stage.
- It doesn't create or commit private fixtures.

## Corrections

What this page used to say, word for word, newest first. The text above is the corrected version.

- **2026-12-24, the note at the top.** The studio is still broken in 5.9 for the reason it gives (`scripts/rag_benchmark_studio.py`, `RUNNER`).

  > ⚠️ **`scripts/run_rag_benchmarks.py` no longer exists.** It was removed in `abd1e3b`
  > (2026-07-08) when the harness moved in-app as the RAG validation dashboard. Every
  > command below that invokes it will fail. They are preserved because the flags and
  > workflows document intent that has not been reimplemented yet.
  >
  > **What works today:**
  > - `python3 scripts/run_quality_matrix.py --app <path>` — runs every case under every
  >   quality mode and reports the deltas. This is the supported entry point.
  > - The in-app validation dashboard (`ValidationDashboardView`), which drives the same
  >   `DebugRAGValidationHarness` with a live UI runloop.
  >
  > `scripts/rag_benchmark_studio.py` is also broken for the same reason: its `RUNNER`
  > constant points at the removed script.

- **2026-12-24, what a run keeps.** The runner keeps one text report per case under `reports/`.

  > The runner launches the Debug build with `--rag-validation`, lets
  > `DebugRAGValidationHarness` ingest/query through `RAGService.queryWithAudit`,
  > then preserves each case's `rag_validation_report.txt` and `pipeline_trace.log`.

- **2026-12-24, how an answer case is scored.** Every pattern must match, not one of them.

  > - `answer`: the response should match at least one expected regex when patterns
  >   are provided.

- **2026-12-24, what git ignores in `Benchmarks/Fixtures/`.** Only `private_*` names and PDFs are ignored.

  > `input_files` are resolved relative to the repo root. Use
  > `Benchmarks/Fixtures/` for private local documents. That folder is git-ignored.

- **2026-12-24, an iPhone as a target.** The script that ran cases on a phone was removed on 2026-07-08.

  > - This is a local debug harness for this Mac, Simulator, or a connected physical device,
  >   not a production telemetry system.

- **2026-12-24, the plan for a JSON report.** `DebugRAGValidationHarness` still prints text.

  > The next useful improvement is adding a structured JSON output directly from
  > `DebugRAGValidationHarness` so the runner no longer has to parse the text report.

- **2026-09-29, the three manifest fields.** The line numbers have moved since.

  > `[evidence_level: code_verified, confidence: high, evidence_source: scripts/run_quality_matrix.py:452 (expected_evidence), :647-657 and :1101 (pool), :696-705 (expected_sources); top-level and case keys of Benchmarks/ResearchFixtures/*/manifest.json, read 2026-09-29]`

- **2026-09-29, the "Running" section.**

  > See `Docs/ai/RUNBOOK.md`, section "## Retrieval benchmark": how to build the unsigned macOS
  > Debug app the harness needs, and the `scripts/run_quality_matrix.py --app <path>` commands, with
  > `--manifest` for the QASPER pack (the tiny suite is the default). Replaced 2026-09-29: this section used to show
  > `scripts/run_rag_benchmarks.py --dry-run`, which was removed in `abd1e3b`; the old text is in
  > `git log -p -- Benchmarks/README.md`.

- **2026-09-29, the "Output" section.**

  > See `Docs/ai/RUNBOOK.md`, section "## Retrieval benchmark": `scripts/run_quality_matrix.py` writes
  > `BenchmarkRuns/<timestamp>-matrix/` with `report.md`, `results.json` and a per-case report under
  > `reports/`, and `BenchmarkRuns/` is gitignored, so no run survives a fresh clone. What each run
  > tested and settled goes in `BenchmarkRuns/LEDGER.md`. Replaced 2026-09-29: this section described
  > the output and scoring of the removed `scripts/run_rag_benchmarks.py` (dashboards, `summary.md`,
  > `BenchmarkRuns/latest/`); the old text is in `git log -p -- Benchmarks/README.md`.

- **2026-09-29, the "Research Fixture Packs" section.**

  > See `Benchmarks/ResearchFixtures/README.md` for which pack to use (`qasper_external_v1` for
  > measuring anything, `tiny_research_suite` for smoke checks) and for licensing, and
  > `Docs/ai/RUNBOOK.md`, section "## Retrieval benchmark", for running them.
  > `python3 scripts/prepare_rag_research_fixtures.py --preset tiny` is what generated the tiny pack.
  > Running it deletes and rewrites the tracked `tiny_research_suite/` folder (`ensure_clean_pack`,
  > with `--overwrite` on by default), so diff the result before keeping it.
  > Replaced 2026-09-29: this section ran the packs with the removed `scripts/run_rag_benchmarks.py`;
  > the old text is in `git log -p -- Benchmarks/README.md`.

- **2026-09-29, the document studio.** The whole section described a tool that no longer runs. It also said the iOS Simulator can't generate with Apple's model, which the iOS 27.0 Simulator does on an M3 Pro Mac (measured 2026-10-01).

  > ## Ad Hoc Document Studio
  >
  > > **Historical (2026-09-29). Nothing in this section works today.** `scripts/rag_benchmark_studio.py`
  > > still points its `RUNNER` at the removed `scripts/run_rag_benchmarks.py` (line 35), and the Mac
  > > Catalyst path it describes is gone: the app target sets `SUPPORTS_MACCATALYST = NO` in both Debug
  > > and Release (`OpenIntelligence.xcodeproj/project.pbxproj:795`, `:860`) and builds for native macOS
  > > instead. Kept for the flags and workflows it records. `[evidence_level: code_verified,
  > > confidence: exact, evidence_source: scripts/rag_benchmark_studio.py:35; project.pbxproj:794-796,
  > > 859-861; ls scripts/run_rag_benchmarks.py (absent), 2026-09-29]`
  >
  > For document-specific testing without hand-writing a manifest, start the local
  > studio on this Mac:
  >
  > ```bash
  > python3 scripts/rag_benchmark_studio.py --open
  > ```
  >
  > If `--open` is blocked by your shell session, open this URL manually:
  >
  > ```text
  > http://127.0.0.1:8765/
  > ```
  >
  > The studio page lets you drop one or more local documents, add question rows,
  > choose quality/runtime settings, and press **Run Benchmark**. It writes the
  > uploaded files and generated manifest under `BenchmarkRuns/<run-id>/`, then
  > invokes `scripts/run_rag_benchmarks.py` with the existing debug validation
  > harness. The page polls the local server for progress and links directly to the
  > run dashboard, `results.json`, and generated manifest.
  >
  > By default the studio uses:
  >
  > - target runtime: this MacBook, through the Debug Mac Catalyst destination
  > - benchmark entitlement: `lifetime`
  > - PCC consent: `allow`
  > - app refresh limit: disabled through the runner default
  >
  > Note: the Mac runtime here is an App Catalyst evaluation path, not a separate native macOS app target.
  > *(Historical: the app now builds for native macOS and Catalyst is off; see the note at the top of this section.)*
  >
  > *(Historical.)* The Debug configuration enables Mac Catalyst for benchmarking. The runner uses
  > that path when you choose `--runtime mac`, copies uploaded documents into the
  > app's Mac container, launches the debug harness locally, then copies the report
  > and trace back into `BenchmarkRuns/<run-id>/`.
  >
  > Run the benchmark on this MacBook directly:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json --open-dashboard
  > ```
  >
  > The runner defaults to `--runtime mac` in this repo. Pass `--runtime simulator`
  > or `--runtime device` only when you explicitly want those targets.
  >
  > Run the benchmark on an available iOS Simulator:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json \
  >   --runtime simulator
  > ```
  >
  > Run the benchmark on a connected physical iPhone or iPad:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json \
  >   --runtime device \
  >   --device "iPhone 16 Pro Max" \
  >   --open-dashboard
  > ```
  >
  > Useful options:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json \
  >   --runtime device \
  >   --device "iPhone 17 Pro" \
  >   --output-dir BenchmarkRuns \
  >   --timeout-seconds 420
  > ```
  >
  > Benchmark launches preset Apple PCC consent to `allow` and benchmark entitlement
  > to `lifetime` by default. That keeps fresh debug installs off the consent sheet
  > and out of the free-tier 5-document cap while the benchmark measures RAG
  > behavior. To exercise the normal user prompt path instead:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json \
  >   --runtime device \
  >   --pcc-consent default
  > ```
  >
  > Use `--pcc-consent deny` only when testing expected no-cloud behavior.
  > Use `--benchmark-entitlement current` to leave the app's existing debug
  > entitlement state alone, or `--benchmark-entitlement free` when intentionally
  > testing free-tier quota behavior.
  >
  > The runner builds `OpenIntelligence` in Debug by default and launches one
  > isolated app run per case on the selected Mac, simulator, or device runtime.
  >
  > The old reinstall-after-5-files workaround is still available, but it is no
  > longer the default:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/ResearchFixtures/tiny_research_suite/manifest.json \
  >   --runtime device \
  >   --benchmark-entitlement free \
  >   --app-refresh-file-limit 5
  > ```
  >
  > The entitlement preset and refresh option are debug-harness only. They do not
  > change `QuotaPolicy`, `RAGService`, retrieval, ranking, generation, or
  > verification behavior.
  >
  > Builds use reusable derived data at `/tmp/openintelligence-rag-bench/DerivedData`
  > so later runs do not pay a full clean-build cost every time. Use
  > `--derived-data` to override it. With `--runtime mac`, the runner builds for
  > Xcode's Mac Catalyst destination (historical: Catalyst is off), copies each case's fixture files into the
  > app's Mac container, launches the debug harness locally, then copies the report
  > and trace back into
  > `BenchmarkRuns/<run-id>/cases/<case-id>/storage/`. With `--runtime device`, the
  > runner builds with the generic iOS device destination, installs through
  > `xcrun devicectl`, and uses the app data container on the connected device.
  >
  > If Xcode gets stuck in simulator/device discovery, cap the build step:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json \
  >   --build-timeout-seconds 600
  > ```
  >
  > Important runtime limitation: answer-generation cases that reach Apple
  > Foundation Models should run with `--runtime mac` on this Apple silicon Mac or
  > `--runtime device` on a supported physical device. The iOS Simulator can still
  > exercise build/install/ingestion plumbing, but it cannot complete Foundation
  > Models generation. In that case the report is still preserved, but the case
  > fails with the harness error.
  >
  > The PCC consent and entitlement presets are debug-harness only. PCC writes the
  > same `cloudConsent.applePCC` app setting that the consent sheet persists, and
  > the entitlement preset seeds the Debug app's entitlement defaults before the
  > benchmark `RAGService` instance is created. Neither changes production app
  > behavior.
  >
  > Open the visual dashboard after a run:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json --open-dashboard
  > ```
  >
  > Add auto-refresh while a run is still writing partial results:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json --watch-dashboard
  > ```
  >
  > To open the auto-refreshing dashboard at the start of a real run, combine both:
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/rag_validation_sample.json --watch-dashboard --open-dashboard
  > ```
  >
  > The newest run is always available at:
  >
  > ```text
  > BenchmarkRuns/latest/dashboard.html
  > ```
