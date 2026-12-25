# OpenIntelligence documentation

Every document in this repository, sorted by what you'd open it for.

**New here?** Read these three, in order:

1. [How OpenIntelligence works](HOW_IT_WORKS.md): every step from importing a file to the cited answer, plain and
   technical side by side.
2. [Limitations](LIMITATIONS.md): what the app can't do, and what hasn't been measured.
3. [The architecture atlas](OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md): the parts of the app and how they connect.

| Looking for | Go to |
| :--- | :--- |
| The code behind a feature | [Codemap](ai/codemap/INDEX.md), then [the file map](ai/FILE_MAP.md) for the types split over several files |
| Which version is live on each platform | [SHIPPED_VERSION.json](SHIPPED_VERSION.json) |
| What's planned | [The public roadmap](https://gunzino.notion.site/OpenIntelligence-Public-Roadmap-e4446012bb8940e6b78a745aee688075) |
| Every measured run, with its result | [BenchmarkRuns/LEDGER.md](../BenchmarkRuns/LEDGER.md) |

If two documents disagree, the code wins, and after it the
[product definitions](CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md).

## How it works

| Document | What's in it |
| :--- | :--- |
| [How OpenIntelligence works](HOW_IT_WORKS.md) | The walkthrough: reading a file, finding passages, writing and checking an answer |
| [Ingestion pipeline](INGESTION_PIPELINE.md) | How a file is read, split into passages, embedded and indexed |
| [Retrieval pipeline](RETRIEVAL_PIPELINE.md) | How a question is searched, ranked, packed for the model, answered and checked |
| [Architecture atlas](OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md) | Components, storage, app flows and which part owns what |
| [Product definitions](CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md) | What each mode, limit and term means, in numbered sections other documents cite |
| [RAG technical notes](Engineering/RAG_TECHNICAL.md) | Types, parameters and algorithms, with code |
| [Full system trace](Engineering/FULL_SYSTEM_TRACE.md) | Which chip or service runs each step, from launch to answer. Traced on 2026-09-01 at `4840078` and not repeated since |

## Privacy, plans and limits

| Document | What's in it |
| :--- | :--- |
| [Privacy policy](https://gunndamental.com/openintelligence/privacy/) | The policy the App Store listing links to, also in the app under Settings, About |
| [Privacy and routing](PRIVACY_AND_ROUTING.md) | When an answer is written on the device, when Private Cloud Compute can write it, and everything else that uses the network |
| [Private Cloud Compute](Engineering/PRIVATE_CLOUD_COMPUTE.md) | What Apple has published about it |
| [Plans and limits](BILLING_AND_LIMITS.md) | Free, Pro and Lifetime, their product ids, and what each allows |
| [Hard limits](Engineering/HARD_LIMITS.md) | Token windows, passage sizes, measured device speeds, and what can be claimed from them |
| [Limitations](LIMITATIONS.md) | What the app can't do, and what hasn't been measured |
| [Apple's models](Engineering/APPLE_MODELS.md) | The Foundation Models framework as the app uses it |
| [Apple's 2025 model report](Engineering/APPLE_FM_TECH_REPORT_2025.md) | Notes on the figures Apple published |

## What changed

| Document | What's in it |
| :--- | :--- |
| [What's new](../WHATS_NEW.md) | The highlights of each version |
| [User changelog](USER_CHANGELOG.md) | Everything a person using the app would notice, by version. The app shows the same text in Settings |
| [Engineering changelog](../CHANGELOG.md) | Every change since 5.3, with the evidence for it. [2.0 to 5.2](Archive/CHANGELOG_2.0_to_5.2.md) is in the archive |
| [Release notes](RELEASE_NOTES.md) | The technical changes, version by version, for older releases |
| [App Store text by version](Release/APP_STORE_METADATA_HISTORY.md) | What each listing said |
| [Custom product pages](Release/CUSTOM_PRODUCT_PAGES.md) | The App Store pages made for 5.8 |
| [Roadmap](ROADMAP.md) | Points to the Notion roadmap, which is the real one |

## Tests and measurements

| Document | What's in it |
| :--- | :--- |
| [Benchmark ledger](../BenchmarkRuns/LEDGER.md) | One entry per run: what was measured, on which build, and the result |
| [Evaluations](EVALS.md) | How the answer checks and benchmark sets work |
| [Open measurements](ai/MEASUREMENTS.md) | What hasn't been measured yet, and what each would take |
| [Benchmarks](../Benchmarks/README.md) | The test sets and how to run them |
| [Test documents](TestDocuments/README.md) | Small files for trying an import |

## Learn the whole system

Written in September 2026 as a course, and brought up to 5.9 on December 24, 2026. The start pages say what was read
again for that and what wasn't.

| Document | What's in it |
| :--- | :--- |
| [Study guide](STUDY_GUIDE.md) | Seventeen modules in pipeline order, each with a quiz |
| [Edge to edge](EdgeToEdge/00_START_HERE.md) | 612 terms in seventeen modules, from plain language to the exact numbers. [One file](EdgeToEdge/EDGE_TO_EDGE_FULL.md) holds all of it |
| [Audio version](Audio/README.md) | The study guide written to be read aloud, about 100 minutes, plus the glossary |

## Research and plans

| Document | What's in it |
| :--- | :--- |
| [Research index](Research/README.md) | Papers and Apple documentation behind the design, with links |
| [Retrieval upgrade plan](Engineering/RETRIEVAL_UPGRADE_PLAN_2026-08.md) | August 2026 plan. Its status block says which items were built |
| [Embedding ledger](Engineering/V5_EMBEDDING_ARC_LEDGER.md) | Working notes from the 5.0 embedding work |
| [Embedding export fix](Engineering/EMBEDDING_MEAN_POOLING_REEXPORT.md) | A wrong export of the 5.0 embedding model, and how it was found and fixed in August 2026. 5.8 replaced that model |
| [Tips in the app](Engineering/ONBOARDING_TOUR_PLAN.md) | The plan for the tips added in 5.8, and the code each one describes |
| 5.0 audits: [flow](Engineering/V50_FLOW_AUDIT.md), [speed](Engineering/V50_PERF_AUDIT.md), [defects](Engineering/V50_STAGE1_DIAGNOSIS.md) | August 2026 findings, with what was fixed since |
| [Apple Intelligence plan](AppleIntelligenceTransitionPlan.md) | The 2026 plan for Foundation Models. Finished, kept because code comments cite it |

## For anyone changing the code, people and agents

| Document | What's in it |
| :--- | :--- |
| [AGENTS.md](../AGENTS.md) and [CLAUDE.md](../CLAUDE.md) | The rules for coding agents, starting with what the app is for |
| [Handoff](../HANDOFF.md) and [current state](ai/STATE.md) | Where the work stands and what's next |
| [Agent index](ai/INDEX.md) | Which file to read for which question |
| [Runbook](ai/RUNBOOK.md) | How to build, test, release and recover |
| [Decisions](ai/DECISIONS.md) | Why things are the way they are |
| [Design rulings](ai/DESIGN.md) | How the app should look and read |
| [Repo command center](RepoOS/00_REPO_COMMAND_CENTER.md) | Task routes, files that need approval, and required tests |
| [Playbooks](AgentPlaybooks/README.md) | Rules for evidence and for updating documents |
| [Demo rules](DEMO.md) | What to show in a demo, and what never to use |
| [Documentation audit](DOCUMENTATION_CONSISTENCY_AUDIT.md) | July 2026 findings the task router still reads |

Two files are read by scripts and by the app's websites, so change them before the text that depends on them:

| File | What it says | Read by |
| :--- | :--- | :--- |
| [SHIPPED_VERSION.json](SHIPPED_VERSION.json) | Which version is live on each platform. The first heading in `CHANGELOG.md` can be a later version still being built | gunndamental.com, gunnarguy.me and openintelligence.me |
| [SHIPPED_CAPABILITIES.json](SHIPPED_CAPABILITIES.json) | Which advertised features are in a released build | `scripts/verify_capabilities.py`, at the start of every Xcode Cloud build |

## Old records

These say what was believed on a date. None of them describes the app today, and they're kept because later work
refers back to them.

| Where | What's in it |
| :--- | :--- |
| [Archive](Archive/README.md) | Documents that were replaced, with what replaced each one |
| [AuditArtifacts](AuditArtifacts/) | Inventories and findings from the 2026 audits. [The phase ledger](AuditArtifacts/ArchitectureAtlas/PHASE_LEDGER.md) lists them |
| [AUDIT](AUDIT/) | The Private Cloud Compute and answer mode audits of July 2026 |
