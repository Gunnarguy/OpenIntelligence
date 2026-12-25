# tiny_research_suite

This is a small synthetic question set for smoke checks: 20 cases over documents written for it. `scripts/prepare_rag_research_fixtures.py` generates the pack. Its scores can't be compared with any other set's, because each case imports only the documents it names.

The manifest is `Benchmarks/ResearchFixtures/tiny_research_suite/manifest.json`.

## Running it

A Mac run writes into the app's real library. Back it up first and restore it afterwards, as `Benchmarks/baselines/README.md` describes under "Before you run anything".

```bash
cp -a ~/Library/"Application Support"/OpenIntelligence /private/tmp/oi-library-backup
python3 scripts/run_quality_matrix.py --app <path/to/OpenIntelligence.app> --manifest Benchmarks/ResearchFixtures/tiny_research_suite/manifest.json
```

## Case counts

- exact_value: 5
- lost_in_middle: 3
- missing_evidence: 2
- multi_hop: 5
- retrieval_only: 5

This pack is an adapted local fixture set, not a full official benchmark reproduction. Check each case's `source_dataset` and `license_note` in the manifest before sharing generated files.

## Corrections

- **2026-09-29, the command that runs it.** The note as it stood until 2026-12-24:

  > Note: `scripts/run_rag_benchmarks.py` was removed in `abd1e3b`. Use
  > `python3 scripts/run_quality_matrix.py --app <path>` or the in-app validation
  > dashboard. Until 2026-09-29 the command below still named the removed script; it now matches
  > what `scripts/prepare_rag_research_fixtures.py` writes.
