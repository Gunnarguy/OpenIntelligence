# OpenIntelligence Documentation Atlas & Index

This index organizes the repository's documentation by purpose, lifecycle state, and the code it maps to.

**New here? Read these, in order:** [How OpenIntelligence Works](HOW_IT_WORKS.md) (every stage of both pipelines,
plain and technical side by side), [Limitations](LIMITATIONS.md) (what is slow, missing or unverified), then the
[Architecture Atlas](OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md). For the code itself, [the file map](ai/FILE_MAP.md)
says which file holds what, and the [codemap](ai/codemap/INDEX.md) gives each feature's code to read first.

> **Reconciled 2026-09-24.** This index no longer copies the live version number, because copies of it went stale; read what is live and what is in review from `Docs/SHIPPED_VERSION.json`. 5.2 was the Private Cloud Compute release and shipped on 2026-09-10, so PCC is live to users rather than staged; `Docs/SHIPPED_VERSION.json` is the per-platform record and `Docs/SHIPPED_CAPABILITIES.json` is the per-capability one.
>
> Lifecycle state describes the **document**, not the code. A document can be an Active Reference and still be verified at an older version; where that is true, the entry says which version, and the document's own header carries the detail.

---

## Category 1: Canonical System Architecture & Truth

The active source of truth for architecture, modules, and namespaces.

| Document | Lifecycle State | Purpose & Code Subsystems |
| :--- | :--- | :--- |
| [CANONICAL_SOURCE_OF_TRUTH.md](CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md) | **Canonical Ground Truth** | Absolute reference for product definitions, sync limits, routing consent, and implementation rules. Outranks every other document here, including this index. |
| [OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md](OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md) | **Active Reference** — generated from the July 2026 audit, not regenerated since | Subsystem map, execution flows, system boundaries. Its component count predates the current tree; see its header. |
| [ARCHITECTURE_v4.1.md](Archive/ARCHITECTURE_v4.1.md) | *Archived 2026-09-29*, historical, written at v4.1 | Formerly `Docs/ARCHITECTURE.md`, renamed on archiving because that name matched the live `Docs/ai/ARCHITECTURE.md`. Superseded by that file, the Atlas and the codemap. |
| [ROADMAP.md](ROADMAP.md) | *Pointer to Notion since 2026-09-29* | **Notion is authoritative for the roadmap.** This file says only where releases stand; its pre-5.0 body is kept at `Archive/ROADMAP_record_through_2026-09-29.md`. Reach the database with the `notion-roadmap` skill. |
| [LIMITATIONS.md](LIMITATIONS.md) | **Active Reference** | Product, safety, and technical boundaries, including which quality modes have a measured accuracy baseline and which do not. |
| [RELEASE_NOTES.md](RELEASE_NOTES.md) | **Active Changelog** | Version release summaries and breaking dependency changes. |
| [USER_CHANGELOG.md](USER_CHANGELOG.md) | **Active Changelog** | User-facing updates in plain language. Current through the live version (`Docs/SHIPPED_VERSION.json`). Mirrored into the app at `OpenIntelligence/Resources/VersionHistory.md`; `VersionHistoryTests` makes that copy a build input, so the two must not drift. |
| [HOW_IT_WORKS.md](HOW_IT_WORKS.md) | **Active Reference** | The step-by-step walkthrough of how a document is read and a question answered; `README.md` sends readers here. The short root overview that shared its name moved to `Archive/HOW_IT_WORKS_root_overview_v2.0.md` on 2026-09-29. |
| [AppleIntelligenceTransitionPlan.md](AppleIntelligenceTransitionPlan.md) | *Historical plan, still on `AGENTS.md` rule 14's update list* | Its own banner says the phase plan is finished. App code comments in `ContainerSettingsSheet.swift` cite it by line, so it stays in place until an app release can update them. |
| [DEMO.md](DEMO.md) | *Historical reference* | The demo walkthrough and the list of material never to use on camera. |

---

## Category 2: RAG Pipeline Specifications

Step-by-step execution mechanics for ingestion and query retrieval.

| Document | Lifecycle State | Purpose & Code Subsystems |
| :--- | :--- | :--- |
| [RETRIEVAL_PIPELINE.md](RETRIEVAL_PIPELINE.md) | **Active Specification** — narrative source-verified at v4.6, claims re-checked 2026-09-01; shipped version in `SHIPPED_VERSION.json` | The query loop, reciprocal rank fusion, Lost-in-the-Middle context packing, and verification gates. Its header lists the 4.8–4.9 retrieval changes it does not yet describe. |
| [INGESTION_PIPELINE.md](INGESTION_PIPELINE.md) | **Active Specification** — source-verified at v4.6; shipped version in `SHIPPED_VERSION.json` | Vision OCR preprocessing, semantic chunking, subword validation, SQLite/BNNS storage. Header lists the 4.9 atomic-write changes not yet described. |
| [RAG_TECHNICAL.md](Engineering/RAG_TECHNICAL.md) | **Deep-Dive Specification** | Code examples, class interfaces, parameters, algorithms (MMR, TinyBERT cross-encoders). |
| [FULL_SYSTEM_TRACE.md](Engineering/FULL_SYSTEM_TRACE.md) | **Active Reference** — source-verified 2026-09-01 at `4840078` | **The execution trace**: launch, navigation, ingestion, a Standard query, the agentic modes, every hardware-unit request and the concurrency map, the iOS/macOS split, and a claims audit of the two earlier walkthroughs. Read this for *which unit runs what and how the code decides*. |
| [STUDY_GUIDE.md](STUDY_GUIDE.md) | **Active Reference** — written 2026-09-02 at `273b007`, facts corrected 2026-09-29 | **The course.** Seventeen modules in pipeline order: what each part is, why it exists, where it runs, its share of the 612-concept word bank, corrections, an explain-it checklist and a quiz. Sources: the Terra word bank and Opus walkthrough under `Research/`, numbers from `Engineering/FULL_SYSTEM_TRACE.md`. |
| [EdgeToEdge/00_START_HERE.md](EdgeToEdge/00_START_HERE.md) | **Active Reference** — written 2026-09-02 at `9c6fcbc` | **Every one of the 612 concepts, edge to edge.** Seventeen modules; each has a seven-rung ladder (five-year-old to expert's expert) and every concept at three rungs with its status and a verification note. Identifier-like names grepped against the tree; numbers from the trace; thirteen corrections to the earlier documents in one table. `EdgeToEdge/EDGE_TO_EDGE_FULL.md` is the one-paste version. |
| [Audio/STUDY_GUIDE_AUDIO_FULL.txt](Audio/STUDY_GUIDE_AUDIO_FULL.txt) | **Active Reference** — rewritten 2026-09-02, facts corrected 2026-09-29 | The study guide as a spoken course: five passes over the whole machine, each one deeper (explained like you're five, beginner, engineer, researcher, tie-together), about 80 minutes. `Audio/Reference_word_bank/` is the 612-term glossary read aloud, for lookup only. |
| [STORAGE_AND_PIPELINE_TRACE.md](Archive/STORAGE_AND_PIPELINE_TRACE.md) | *Archived 2026-09-29*, self-labelled superseded April trace | Prototype data flows, relational schema, legacy iCloud Drive sync boundaries. |

---

## Category 3: Platform Routing, Security, & Monetization

StoreKit boundaries, private routing enclaves, and local capability checks.

| Document | Lifecycle State | Purpose & Code Subsystems |
| :--- | :--- | :--- |
| [PRIVACY_AND_ROUTING.md](PRIVACY_AND_ROUTING.md) | **Active Reference** — source-verified at v4.6 | Routing boundaries (`FoundationModelRoutePolicy.swift`) and local vs. Private Cloud Compute escalation. Header notes the routing-picker defect fixed 2026-07-30. |
| [BILLING_AND_LIMITS.md](BILLING_AND_LIMITS.md) | **Active Reference** — product IDs re-checked 2026-08-05 | StoreKit 2 product registry, quota policies (`QuotaPolicy.swift`), legacy subscription protections. Notes the discontinued Document Pack. |
| [PRIVATE_CLOUD_COMPUTE.md](Engineering/PRIVATE_CLOUD_COMPUTE.md) | **Active Reference** | Security properties, stateless enclaves, and verification tooling for Apple's PCC architecture. |
| [APPLE_MODELS.md](Engineering/APPLE_MODELS.md) | **Active Reference** | Foundation Models framework details (`LanguageModelSession`), prompt compilation, token budgets. |
| [HARD_LIMITS.md](Engineering/HARD_LIMITS.md) | **Active Reference** — LLM-constraints table re-verified 2026-09-29; other sections as dated in the file | **Token boundaries and the public-claim constraints they create**, plus measured device throughput. Read this before writing any performance or capability claim. |

---

## Category 4: Academic & Engineering Research

Research grounding the implementation.

| Document | Lifecycle State | Purpose & Code Subsystems |
| :--- | :--- | :--- |
| [RESEARCH_PAPERS_REFERENCE_SHEET.md](Research/RESEARCH_PAPERS_REFERENCE_SHEET.md) | **Active Reference** | Academic map: RAPTOR trees, SBERT, UMAP/t-SNE, Porter stemming, guided decoding. |
| [AUDIO_STUDY_GUIDE_V2_TERRA_2026-08-27.md](Research/AUDIO_STUDY_GUIDE_V2_TERRA_2026-08-27.md) | *Source material* — generated by GPT-5.6 Terra 2026-08-27, not source-verified here | The 612-concept controlled word bank with status labels and code anchors; all 153 cited paths exist. Its corrections are listed in `STUDY_GUIDE.md` and `Engineering/FULL_SYSTEM_TRACE.md` §9. The `_TTS_PACK` zip beside it splits the same text for text-to-speech. |
| [HOW_OPENINTELLIGENCE_WORKS_OPUS_2026-08-22.txt](Research/HOW_OPENINTELLIGENCE_WORKS_OPUS_2026-08-22.txt) | *Source material* — plain-text export of the Claude Opus 5 walkthrough artifact, republished 2026-08-22 | The reasons behind each part, written for a walkthrough. One claim is wrong (audio transcription); see `Engineering/FULL_SYSTEM_TRACE.md` §9.1. |
| [RAG_AND_RETRIEVAL_2024_2026.md](Research/RAG_AND_RETRIEVAL_2024_2026.md) | **Active Reference** | Retrieval literature underpinning the upgrade plan. |
| [EMBEDDING_AND_INGESTION_UPGRADE_2026-08.md](Research/EMBEDDING_AND_INGESTION_UPGRADE_2026-08.md) | **Active Research** | The survey behind the post-4.9 retrieval arc. Paired with the engineering plan in Category 5. |
| [APPLE_DOCUMENT_INTELLIGENCE.md](Archive/APPLE_DOCUMENT_INTELLIGENCE.md) | *Archived 2026-09-29* | A pre-WWDC 2026 copy of Apple's document APIs; the `apple-api-truth` skill holds the maintained facts, and `Research/DOCUMENT_INTELLIGENCE_AND_OCR.md` the sources. |
| [APPLE_FM_TECH_REPORT_2025.md](Engineering/APPLE_FM_TECH_REPORT_2025.md) | **Active Reference** | Apple's pre-trained SLM specs: quantization schedules, palettization. |
| [COREML_METAL_ON_DEVICE_AI.md](Research/COREML_METAL_ON_DEVICE_AI.md) | **Active Reference** | Core ML loading parameters, `MLComputeUnits` selection, Metal performance shaders. |
| [DOCUMENT_INTELLIGENCE_AND_OCR.md](Research/DOCUMENT_INTELLIGENCE_AND_OCR.md) | **Active Reference** | `RecognizeDocumentsRequest` vs. `VNRecognizeTextRequest` configuration. |
| [APPLE_INTELLIGENCE_AND_FOUNDATION_MODELS.md](Research/APPLE_INTELLIGENCE_AND_FOUNDATION_MODELS.md) | **Active Reference** | Foundation Models capabilities and constraints. |
| [CAG_AND_CONTEXT_ENGINEERING_2024_2026.md](Research/CAG_AND_CONTEXT_ENGINEERING_2024_2026.md) | **Active Reference** | Cache-augmented generation and context engineering literature. |

---

## Category 5: Planning, CI, & Evaluations

Measuring and verifying outputs, and the plan for what comes next.

**Two machine-read markers live here and are load-bearing.** Both are consumed by CI
and by the three public websites, and both exist because a claim drifted from reality
and nothing caught it. Update the marker before the copy, never after.

| Marker | What it answers | Read by |
| :--- | :--- | :--- |
| [SHIPPED_VERSION.json](SHIPPED_VERSION.json) | What is live on the App Store, as opposed to what is being prepared. `CHANGELOG.md`'s first heading is the release being *built*, which is not the same thing. | gunndamental.com, the portfolio and openintelligence.me, each on a daily cron. Written after this site advertised 5.0 while 4.9 was the newest anyone could install. |
| [SHIPPED_CAPABILITIES.json](SHIPPED_CAPABILITIES.json) | Which advertised capabilities actually exist in a shipping build. A capability marked `built_not_enabled` must be written in the future tense everywhere; PCC flipped to `shipping` on 2026-09-10 with 5.2 and is now written in the present. | `scripts/verify_capabilities.py`, in CI. Written after 19 places across three sites described PCC as live before it was. |

| Document | Lifecycle State | Purpose & Code Subsystems |
| :--- | :--- | :--- |
| [RETRIEVAL_UPGRADE_PLAN_2026-08.md](Engineering/RETRIEVAL_UPGRADE_PLAN_2026-08.md) | **Active Plan** — partly implemented (1B done, 2A's metrics done); per-item status dated 2026-09-29 in the file | The sequenced post-4.9 retrieval and ingestion work. Item 2A (benchmark harness) comes first because everything else is unfalsifiable without it. |
| [EVALS.md](EVALS.md) | **Active Reference** — verified at v4.4 | Quality gate targets, `.jsonl` dataset examples, CI test execution. Its header explains why no Deep Think or Maximum score is currently valid. |

> A previous version of this index listed an `EVALS_ATLAS.md` entry that pointed at `EVALS.md`, the same file as the row above it. There is no separate atlas; the duplicate has been removed.

---

## Category 6: Developer Agent Playbooks

Operating protocol for any agent or engineer modifying the codebase.

| Document | Lifecycle State | Purpose & Code Subsystems |
| :--- | :--- | :--- |
| [SUPERSEDING_EVIDENCE_PROTOCOL.md](AgentPlaybooks/00_SUPERSEDING_EVIDENCE_PROTOCOL.md) | **Active Directive** | Resolving architectural contradictions and scoring codebase claims. Evidence tagging is mandatory. |
| [TASK_ROUTER_AND_CHANGE_CONTROL.md](AgentPlaybooks/07_TASK_ROUTER_AND_CHANGE_CONTROL.md) | **Superseded**, kept as history | The router's first version; the RepoOS preflight and its change-impact matrix route tasks now (`AGENTS.md` rule 11, and the file's own status line). |
| [PHASE_1A_IMPLEMENTATION_PLAN.md](Archive/06_PHASE_1A_IMPLEMENTATION_PLAN.md) | *Archived 2026-09-29* | Evidence Threads Phase 1A tasks; Phases 1A to 1D are complete (`AGENTS.md` rule 13). |
| [RepoOS Command Center](RepoOS/00_REPO_COMMAND_CENTER.md) | **Active Directive** | One-page entry point: document authority order (a ranking, not a reading list), edit boundaries, required tests. |
| [Docs/ai/INDEX.md](ai/INDEX.md) | **Agent entry point** | Where an agent session starts. Every task reads `ai/STATE.md` (current objective and next action), the superseding protocol and `ai/ARCHITECTURE.md` (component map), then only what the preflight's route names (`AGENTS.md` rule 15). `ai/PROJECT.md`, `ai/DECISIONS.md` and `ai/RUNBOOK.md` are read on demand. |
| [STATE_record_through_2026-10-10.md](Archive/STATE_record_through_2026-10-10.md) | *Archived 2026-10-12* | The long form `ai/STATE.md` had grown to (1,129 lines), kept word for word: the status and verification blocks from 2026-09-29 to 2026-10-10, the open checks for 5.6 and earlier, and the owner decisions still open. `ai/STATE.md` was rewritten short that day and points to it. |

---

## Category 7: Audit & Governance Artifacts

Inventories and maps compiled during audit checkpoints. Per the RepoOS Command Center, treat `FULL_REPO_*` and `PRODUCT_POSITIONING_*` as dated snapshots, not source of truth.

| Document | Path | Purpose |
| :--- | :--- | :--- |
| Phase Ledger | [PHASE_LEDGER.md](AuditArtifacts/ArchitectureAtlas/PHASE_LEDGER.md) | Completion status of repository audits (Phases 0 to 9B, plus the final review). |
| Component Inventory | [component_inventory.csv](AuditArtifacts/ArchitectureAtlas/component_inventory.csv) | Swift components, method hashes, database triggers, metrics. |
| Subsystem Map | [subsystem_map.md](AuditArtifacts/ArchitectureAtlas/subsystem_map.md) | Subsystem divisions mapping features back to files. |
| Verification Matrix | [document_claim_matrix.csv](AuditArtifacts/Verification/document_claim_matrix.csv) | Maps public claims to codebase logic, to prevent false claims. |

### Dated snapshots, moved to `Archive/` on 2026-11-07

Six dated audits used to sit at the top of `Docs/` beside the reference documents, looking authoritative while
describing a tree that had moved. On 2026-11-07, at the owner's word, they moved to `Archive/`. They were kept,
not deleted, and their 112 relative links and the 6 inbound links from this index were rewritten in the same
change. The two earlier refusals (2026-08-17 and 2026-09-29) were about links that would break; no link broke this
time. The dated inventories under `AuditArtifacts/` (15 files) still name the old paths, as records of their time. They remain point-in-time records of what was believed on a date. None is a source of truth.

| Document | Lifecycle State | Note |
| :--- | :--- | :--- |
| [FULL_REPO_LINE_BY_LINE_AUDIT.md](Archive/FULL_REPO_LINE_BY_LINE_AUDIT.md) | *Dated snapshot* | Referenced only from within `AuditArtifacts/` phase documents. |
| [FULL_REPO_EVIDENCE_THREADS_ARCHITECTURE_AUDIT.md](Archive/FULL_REPO_EVIDENCE_THREADS_ARCHITECTURE_AUDIT.md) | *Dated snapshot* | Paired with its verification document below. |
| [FULL_REPO_EVIDENCE_THREADS_AUDIT_VERIFICATION.md](Archive/FULL_REPO_EVIDENCE_THREADS_AUDIT_VERIFICATION.md) | *Dated snapshot* | Verifies the document above. |
| [PRODUCT_POSITIONING_AND_EVIDENCE_THREADS_AUDIT.md](Archive/PRODUCT_POSITIONING_AND_EVIDENCE_THREADS_AUDIT.md) | *Dated snapshot, superseded by V2* | Read V2 instead. |
| [PRODUCT_POSITIONING_AND_EVIDENCE_THREADS_AUDIT_V2.md](Archive/PRODUCT_POSITIONING_AND_EVIDENCE_THREADS_AUDIT_V2.md) | *Dated snapshot* | Positioning as understood at the time of writing. |
| [PCC_Dynamic_Routing_Audit_Spec.md](Archive/PCC_Dynamic_Routing_Audit_Spec.md) | *Dated spec* | Cited from `Archive/CHANGELOG_2.0_to_5.2.md`; still the only spec of the open PCC test matrix. |

Two stay at the top level for now, because the RepoOS router and its tests read them by path:
[DOCUMENTATION_CONSISTENCY_AUDIT.md](DOCUMENTATION_CONSISTENCY_AUDIT.md) (an active directive, referenced by 29
files on 2026-09-29) and [AppleIntelligenceTransitionPlan.md](AppleIntelligenceTransitionPlan.md) (a historical
plan still on `AGENTS.md` rule 14's update list). Moving them means changing the router in the same commit.

**Why dated audits are kept rather than deleted.** They record what was believed and when, which is
load-bearing more often than it looks. On 2026-08-17 the note in
`AuditArtifacts/Verification/LIBRARY_SURFACES_AUDIT_2026-08-11.md:196`, which said the "40%+ faster"
Settings claims were *flagged rather than asserted* and to run `oi-claim-audit` before touching them,
is what allowed those claims to be resolved correctly instead of guessed at. Deleting an audit
destroys the reasoning as well as the conclusion.
