# Research Fixtures

This folder holds the two committed question sets and their documents. This page says which one to use, what the licenses allow, and how the scripts build them. The scripts were read at v5.9.0 on 2026-12-24.

## Which pack to use

| Pack | Ground truth | Corpus per case | Use it for |
| :--- | :--- | :--- | :--- |
| `qasper_external_v1/` | QASPER, CC BY 4.0 | shared 40-paper pool | **measuring anything** |
| `tiny_research_suite/` | authored in this repo | only the files a case names | fast smoke checks |

`tiny_research_suite` imports only the documents each case names, so its index contains nothing that isn't the answer, and its retrieval stages sit at 1.000 by arithmetic. It can catch a regression, and it can't show an improvement. `qasper_external_v1` declares a shared `pool` that is imported for every case, so retrieval has to beat 39 distractor papers, or fewer with `--pool-limit`.

Build or verify the external pack with `scripts/build_external_fixtures.py`. `--check` works offline and validates the documents against `fixtures.lock.json`. The full reasoning is in that script's header and in `Docs/EVALS.md`.

## Licensing

This repository is public and backs a paid app, so a non-commercial dataset can't be committed to it. `prepare_rag_research_fixtures.py` refuses `financebench` (CC BY-NC 4.0) and `docvqa` unless `--accept-non-commercial` is passed, and output from those runs must stay out of git. `allenai/scifact` is CC BY-NC 2.0 while `BeIR/scifact` advertises CC BY-SA 4.0 for substantially the same data. Because they disagree, don't use either.

The script writes to this folder unless `--output-root` says otherwise. Git ignores a new pack here until `.gitignore` names it, because public datasets can have license restrictions. The two committed packs aren't ignored, so give a local experiment its own `--pack-name`.

## The tiny pack

This command writes it. It deletes the existing `tiny_research_suite/` folder first, so diff the result before keeping it:

```bash
python3 scripts/prepare_rag_research_fixtures.py --preset tiny
```

This one runs it, and `Benchmarks/README.md` says what to back up first:

```bash
python3 scripts/run_quality_matrix.py --app <path> --manifest Benchmarks/ResearchFixtures/tiny_research_suite/manifest.json
```

The tiny pack is synthetic and research-style. It exercises the benchmark harness, and it isn't an official reproduction of Vectara Open RAGBench, FinanceBench, BEIR, MultiHop-RAG, QASPER, DocVQA or RAGTruth.

## Dataset Adapters

The prep script can also turn small local or public subsets into fixture files:

- `financebench`: can download the small open-source sample when `--download`
  is passed, or read a local JSONL file.
- `beir`: can download a small BEIR subset such as `nfcorpus` when
  `--download` is passed, or read a local BEIR directory.
- `open-ragbench`: reads a local JSON/JSONL export. The main public datasets
  are larger, so the script does not download them by default.
- `multihop-rag`: reads a local JSON/JSONL export.
- `qasper`: reads a local JSON/JSONL export.
- `docvqa`: manual local import only; download requires accepting the official
  challenge/RRC terms.
- `ragtruth`: manual local import only; best used later for hallucination and
  faithfulness scoring rather than first-pass ingestion fixtures.

These adapters pick small subsets on purpose. A benchmark run only imports the files its manifest lists.

## Why Adapted Fixtures?

Many public RAG benchmarks are JSON, corpus and qrels datasets instead of raw PDFs or image folders. These benchmarks measure import and retrieval, so the adapter writes small `.md` or `.txt` files that keep the relevant context, source ids and expected answers without needing a very large dataset checkout.

## Corrections

What this page used to say, word for word.

- **2026-12-24, the command that runs the tiny pack.** The page kept a command for a script removed on 2026-07-08.

  > Run the generated manifest:
  >
  >
  > > Note: `scripts/run_rag_benchmarks.py` was removed in `abd1e3b`. Use
  > > `python3 scripts/run_quality_matrix.py --app <path>` or the in-app validation
  > > dashboard. The command below is retained for reference only.
  >
  > ```bash
  > python3 scripts/run_rag_benchmarks.py Benchmarks/ResearchFixtures/tiny_research_suite/manifest.json --open-dashboard
  > ```
