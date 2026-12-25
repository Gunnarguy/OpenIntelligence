# Local Benchmark Fixtures

This folder is for private documents used in local benchmark runs.

Git ignores every file here except this page (`.gitignore`), so a private file can't be committed by accident. The names in the sample manifest start with `private_`.

`Benchmarks/rag_validation_sample.json` uses placeholder names from this folder. A case whose file is missing is recorded as an error (`missing fixtures`), and the run goes on.

## Corrections

- **2026-12-24, what git ignores and what a missing file does.** This page said the whole folder was ignored and a missing file was skipped. Only names starting with `private_` and PDFs were ignored until that day, when `.gitignore` was changed to cover the folder, and a missing file is recorded as an error. Checked with `git check-ignore` and `scripts/run_quality_matrix.py` `run_one`.

  > Put private benchmark documents here when running local RAG validation.
  >
  > Files in this folder are ignored by git so private manuals, policies, PDFs,
  > images, and exports do not get committed accidentally. The sample manifest uses
  > placeholder names from this folder; missing files are reported as skipped cases.
