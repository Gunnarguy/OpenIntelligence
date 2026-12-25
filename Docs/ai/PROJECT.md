# Project

What the app is for, what it does and doesn't do, and the constraints on changing it. It describes version 5.9 (build 519), and says "from 5.9.1" where the next version differs.
Line numbers were read in 5.9's code on 2026-12-24.

## Purpose

Ask questions of your own documents and get answers that cite the excerpt they came from, without
uploading the documents first.

The idea is that a good retrieval engine fits on an iPhone, and that an answer is more
trustworthy when you can see what it was built from. Most document AI requires uploading your files
first, which is the whole problem when those files are medical, legal, financial, or simply yours.

`[evidence_level: code_verified, confidence: high, evidence_source: README.md, Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md]`

## What good means

The standing rules, in my words, are in `Docs/ai/PURPOSE.md` (since 2026-11-09, so every agent loads one copy). Check any
change against them.

## Users

People with private document libraries who want to search them and don't want to upload them. The app is on the App Store,
so it's for general consumers rather than developers, and most won't check the source behind what the copy says.

## In scope

- Reading PDFs (with OCR through Vision when the text layer is unreliable), Word, Excel and PowerPoint files (`.docx`,
  `.xlsx` and `.pptx`, from their zipped XML), code, plain text, images, audio and video, and JSON and JSON Lines files as
  records (5.7). An older `.doc`, `.xls` or `.ppt` doesn't open as a ZIP, and its import fails with "Office document
  detected. For best results, export as PDF before importing."
  **Pages, Numbers and Keynote are out of scope.** They store their content as compressed protobuf in `Index/*.iwa`, and
  no Apple API reads it, so `extractTextFromIWorkDocument` fails and says to export the file. The only exception is an
  older file that is a folder with XML or text inside. The picker still offers these types, so the person sees the reason.
  `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+MediaAndOffice.swift:84-150,
  DocumentProcessor.swift:860-873 and 964-968, DocumentPicker.swift:78-79]`
- An index on the device: a vector for each passage and a SQLite FTS5 keyword index. A vector is 384 numbers from the
  bundled embedder, IBM's Granite since 5.8 (512 from `NLEmbedding` when it stands in). They are in one flat file per
  library, in arrival order, rewritten whole at each save, and a search compares the question with every one of them. The
  keyword index stems words (porter) and weights section titles. `Docs/INGESTION_PIPELINE.md` §4 has the detail.
  `[evidence_level: code_verified, confidence: high, evidence_source: CoreMLSentenceEmbeddingProvider.swift:18,
  NLEmbeddingProvider.swift:17, BNNSVectorDatabase.swift:28-30, SQLiteFullTextService.swift:242,
  SQLiteFullTextService+Chunks.swift:714]`
- Vector and keyword search together, fused with weighted reciprocal rank fusion (`k = 60`), then reranked with a
  cross-encoder. `[evidence_level: code_verified, confidence: exact, evidence_source: HybridSearchService.swift:1331,
  QueryProfileService.swift:50-51]`
- Answers with citations you can tap to see the source excerpt.
- Writing the final answer on Apple Private Cloud Compute, optionally and with consent. A new install starts with the
  route Hybrid and the PCC permission "Ask when needed", so the first question the route planner sends to PCC brings up
  the consent sheet (Always Allow, Just Once, Deny). After Always Allow, later sends are not asked about. PCC needs iOS or
  macOS 27, a build made with Swift 6.4 or later, the app's entitlement, and quota left. `[evidence_level:
  code_verified, confidence: high, evidence_source: SettingsStore.swift:44-50 and 485, LLMModel.swift:218,
  RAGService+StandardRetrieval.swift:880, FoundationModelSessionFactory.swift:86]`
- Three answer modes. **Standard**, the default for a new install, gathers its evidence in one pass and writes the answer once. It
  can then retry for missing citations, repair a malformed answer, and write the answer once more when an on-device judge
  finds it doesn't fully answer the question (5.8). The nine verification gates run once and never send the answer back to the
  model. Standard can withhold an answer they score low. A lookup whose gates failed gets the source-only check, two
  on-device calls that can rewrite or withhold it, unless the extracted-value override already replaced its answer.
  **Deep Think** and **Maximum** search with several phrasings. When what they find grades excellent or good, they read it
  over several sessions, on the device unless PCC is picked in the model picker, before a final synthesis, with no tools
  in any session. They run the gates too (since 5.7), as a label only. `Docs/HOW_IT_WORKS.md` section 07 has the loop and
  its stop rules. `[evidence_level: code_verified, confidence: high, evidence_source: SettingsStore.swift:645-651,
  RAGService+QueryPipeline.swift:244 and 963, RAGService+QueryAnswer.swift:52 and 391,
  RAGService+AnswerResponsiveness.swift:109, RAGService+QueryExits.swift:579, RAGService+Generation.swift:1004,
  AgenticOrchestrator.swift:388 and 684, AgenticOrchestrator+ReasoningChain.swift:639]`
- iCloud sync of the document library across a user's own devices.
- Siri Shortcuts and App Intents.
- Paid tiers with quotas.

## Out of scope, deliberately

- No account and no server operated by this project.
- No third-party AI service anywhere in the path. Not OpenAI, not Anthropic, not Google.
- No uploading documents to make search work. Retrieval is local, always.
- Not a web app or a cross-platform app. Apple platforms only.

These are decisions, not gaps in the roadmap.

## Platforms and toolchain

`[evidence_level: code_verified, confidence: exact, evidence_source: project.pbxproj, Package.swift, read at v5.9.0 on 2026-12-24]`

- Deployment target iOS 26.0 and macOS 26.0 (iOS 27.0 for the UI tests). Some capabilities are gated to 27+, notably native
  Private Cloud Compute execution.
- SwiftUI, in Swift 5 language mode: `SWIFT_VERSION = 5.0` in the Debug and Release configurations of all seven targets, and
  `swiftLanguageModes: [.v5]` in `Package.swift`, whose tools version is 6.0. The vendored `swift-transformers` package
  declares tools 6.0 and sets no language mode. `[evidence_level: code_verified+grep_verified, confidence: exact,
  evidence_source: grep -o 'SWIFT_VERSION = [^;]*' OpenIntelligence.xcodeproj/project.pbxproj (14 matches, all 5.0);
  Package.swift:1 and 109-111]`
- Built with Xcode 27.0 (`27A266a`, Swift 6.4) at `/Applications/Xcode.app`; the beta application was removed on 2026-09-10 (`CLAUDE.md`).
- Targets: `OpenIntelligence` (app), `OpenIntelligenceEngine` (an Xcode framework target; `Package.swift` also builds it as
  a SwiftPM library), `OpenIntelligenceLiveActivities` (widget extension), `OpenIntelligenceShare` (share extension),
  `OpenIntelligenceCapture` (the Lock Screen camera, iOS only, 5.7), `OpenIntelligenceTests` and
  `OpenIntelligenceUITests`.
- The engine as a package, from 5.9.1. It's set up to build from a checkout of the repository. Another package can't
  depend on it by its address, because it sets its own compiler flags and depends on the `swift-transformers` package
  inside the checkout. A target that uses it turns on C++ interoperability too: `.interoperabilityMode(.Cxx)` in a
  package, `SWIFT_OBJC_INTEROP_MODE = objcxx` in Xcode. Its public type is `OIEngine`, with the free plan's limits: one
  library, "Library 1", which is there from the start, and five documents. A sixth file fails, and
  `OIIngestResult.warnings` has a line with the reason for each file that failed. `startNewConversation(in:)` clears what
  the engine remembers of a library's conversation. The package ships its two search models uncompiled, compiles each
  once, and keeps the result in the engine's own storage folder. Through 5.9 the package was missing the interoperability setting, without which its source
  doesn't compile, and it never compiled the models, so every import in it failed.
  `[evidence_level: code_verified, confidence: high, evidence_source: Package.swift, SDK/OpenIntelligenceEngine.swift,
  RerankerModelLocation.swift, read 2026-12-25; not built or run]`

## Critical dependencies

- **Apple Foundation Models**, for on-device and Private Cloud Compute generation. The public SDK
  exposes no model-tier selector and no server-side architecture or context window, so do not name
  either in code or copy. The on-device model and its window are read from the device, never fixed:
  `SystemLanguageModel.default.contextSize` (4,096 to 8,192 by device and system version) and, on iOS
  and macOS 27, `SystemLanguageModel.variant.displayName` ("AFM 3 Core" or "AFM 3 Core Advanced", one
  per device, chosen by the system). See `Docs/ai/DECISIONS.md` 2026-11-17.
  [evidence_level: code_verified, confidence: high]
- **Core ML**, for the bundled cross-encoder reranker at
  `OpenIntelligence/Resources/MLModels/ReRankerModel.mlpackage`. `THIRD_PARTY_NOTICES.md` binds it to
  `ibm-granite/granite-embedding-reranker-english-r2`, Apache 2.0 and trained without MS MARCO, by exact path
  (since 5.8; `cross-encoder/ms-marco-TinyBERT-L2-v2` through 5.7).
- **Core ML**, for the bundled sentence embedder, `ibm-granite/granite-embedding-small-english-r2`, on every
  platform since 5.8 (`EmbeddingProviderDefaults.preferredSentenceProviderId` in `EmbeddingService.swift`).
  Through 5.7 the embedder was `sentence-transformers/all-MiniLM-L6-v2` in a Core ML copy and a Core AI copy;
  it was retired for its training data's terms, and there is no Core AI copy of the Granite model
  (`THIRD_PARTY_NOTICES.md`).
- **swift-transformers**, vendored locally at `OpenIntelligence/swift-transformers`, for tokenizers.
- **Vision**, for OCR.
- **StoreKit 2**, for billing.
- **iCloud Drive**, for library sync, and no CloudKit. No Swift file imports CloudKit or uses `CKContainer`, `CKDatabase` or
  `CKRecord`, and the app's `com.apple.developer.icloud-services` entitlement lists only `CloudDocuments`. The sync is
  `WorkspaceSyncService`, which watches the app's iCloud documents with `NSMetadataQuery`. `[evidence_level:
  code_verified+grep_verified, confidence: exact, evidence_source: grep -E 'import CloudKit|CKContainer|CKDatabase|CKRecord'
  over the Swift at v5.9.0 (no match); OpenIntelligence.entitlements]`

External services used by the project but not by the app: Notion (roadmap), App Store Connect and
Xcode Cloud (release; as recorded 2026-09-22 it archives and has no test action, see
`Docs/ai/RUNBOOK.md` `## Release`). There is no GitHub Actions workflow:
`.github/` holds only templates and assets (checked 2026-09-24).

## Constraints that change implementation decisions

1. **The repository lives in iCloud-synced `~/Documents`.** It causes more
   false build failures than anything else. See [DECISIONS.md](DECISIONS.md) and [RUNBOOK.md](RUNBOOK.md).
2. **A schema, on-disk format, or embedding-dimension change makes every existing user reindex
   their whole library.** Migrations must be additive first, then swap.
3. **Claims in the app are claims about code.** The Settings capability list is captioned to users as
   live behavior and has repeatedly described features with no call sites and figures with no
   measurement. Verify before adding, and verify harder before removing.
4. **`RAGAppIntents.swift` uses 10 of 10 Siri shortcut slots since 5.7** (9 through 5.6; "Find Passages" took
   the tenth). An eleventh stops every one registering with no error, and `AppShortcutsProviderTests` fails the
   suite at eleven.
5. **The tests check components, and few check the seams between them.** At 5.9 `OpenIntelligenceTests` has 262 Swift files
   and 1,991 `func test` declarations. `ModelExecutionPlannerTests` covers the routing decision
   `ModelExecutionPlanner.makePlan` (9 of its 13 tests), `SourceOnlyStandardGateTests` covers
   `RAGService.standardSkipsSourceOnlyCheck`, the rule that lets Standard skip the source-only check once the gates pass,
   and `WorkspaceSyncImportGuardTests` covers the sync pass's import guard and its chunk merge.
   `VerificationGateService.verify` is called in `NumericSanityGateTests`, `SemanticGroundingClaimTests`,
   `ClaimCheckEvaluationTests` and others. `PlanlessRouteTests` calls `determineRoute`, and
   `StandardPipelineGoldenTests` runs a Standard question from retrieval to answer with a stand-in model, only when
   asked to. Two devices' libraries are still never reconciled in a test. Most of the serious defects were found between
   subsystems. `[evidence_level: grep_verified, confidence: exact, evidence_source: grep -c 'func test' over
   OpenIntelligenceTests at v5.9.0]`

## Source-of-truth locations

| Question | Authority |
|---|---|
| Does the app do X? | The source. Then `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md`. |
| What is planned? | The Notion roadmap database, not `Docs/ROADMAP.md`. |
| What version is this? | The first `## <number>` heading in `CHANGELOG.md`, which drives `MARKETING_VERSION`. |
| What may I edit? | The route from the RepoOS preflight, plus `Docs/RepoOS/03_FORBIDDEN_EDIT_BOUNDARIES.md`. |
| How do agents behave here? | `AGENTS.md`, then `CLAUDE.md` for Claude Code specifically. |
| What is happening right now? | [STATE.md](STATE.md). |

## Corrections

### 2026-12-24

- **2026-12-24, the opening.** Was: Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress), where "In scope"
  disagreed with the code or left out what it does: which Office files fail, what the vector index is, the
  weighted fusion, the defaults a new install starts with for Private Cloud Compute, and the three answer
  modes, with a pointer to `Docs/HOW_IT_WORKS.md` section 07 for the loop. Line numbers are that tree's, with
  `RAGService.swift` re-pinned to the file as it stood at 22:27 PDT, and they will move.
- **2026-12-24, Purpose.** With consent, the excerpts an answer needs can go to Apple Private Cloud Compute, so "ever" was too strong. The end of the first sentence changed. Was: the documents ever leaving the device.
- **2026-12-24, In scope, file types.** The code reads an older iWork package folder that holds XML or text, so "every such file" was too strong. Was: Ingesting PDFs (including OCR through Vision when the text layer is unreliable), Office files,
    code, plain text, images, audio, and video, and from 5.7 JSON and JSON Lines files as records. **Pages, Numbers and Keynote are explicitly out of
    scope**: modern iWork stores content as compressed protobuf in `Index/*.iwa`, no Apple API
    exposes it, and `extractTextFromIWorkDocument` throws on every such file by construction. The
    picker still offers them so the failure is reachable and explained rather than hidden.
    Corrected 2026-10-20: "Office files" means `.docx`, `.xlsx` and `.pptx`, read from their zipped XML. A
    legacy `.doc`, `.xls` or `.ppt` does not open as a ZIP, and its import fails with "Office document
    detected. For best results, export as PDF before importing." `[evidence_level: code_verified,
    confidence: high, evidence_source: DocumentProcessor+MediaAndOffice.swift:133-231, DocumentProcessor.swift:796-801, DocumentProcessor.swift:899-900]`
- **2026-12-24, In scope, the index.** A 2026-10-20 note, now in the text. Was: On-device indexing: dense vectors plus a SQLite FTS5 keyword index.
    Corrected 2026-10-20: the vectors are 384 numbers a passage from the bundled embedder, IBM's Granite since 5.8 (512 from `NLEmbedding`
    when it stands in), kept in one flat file per library in arrival order, rewritten whole at each save, and
    searched by comparing the question with every vector, not through an approximate index such as HNSW. The keyword index stems words
    (porter) and weights section titles. `Docs/INGESTION_PIPELINE.md` §4 has the detail. `[evidence_level:
    code_verified, confidence: high, evidence_source: CoreMLSentenceEmbeddingProvider.swift:66,
    EmbeddingService.swift:181-213, BNNSVectorDatabase.swift:26-41, 1104-1201, SQLiteFullTextService.swift:242-255,
    SQLiteFullTextService+Chunks.swift:714-735]`
- **2026-12-24, In scope, retrieval.** A 2026-10-20 note, now in the text. Was: Hybrid retrieval with reciprocal rank fusion and cross-encoder reranking.
    Added 2026-10-20: the fusion is weighted, with `k = 60`. `[evidence_level: code_verified, confidence:
    exact, evidence_source: HybridSearchService.swift:1328-1334, QueryProfileService.swift:49-52]`
- **2026-12-24, In scope, Private Cloud Compute.** A 2026-10-20 note, now in the text. Was: Optional final-answer generation on Apple Private Cloud Compute, with consent.
    Corrected 2026-10-20: a new install starts with the route Hybrid and the PCC permission "Ask when
    needed", so the first question the route planner sends to PCC brings up the consent sheet (Always Allow,
    Just Once, Deny), and after Always Allow later sends are not asked about. PCC needs iOS or macOS 27, a
    build made with Swift 6.4 or later, the app's entitlement, and quota left. `[evidence_level:
    code_verified, confidence: high, evidence_source: SettingsStore.swift:44-50, 450-462, LLMModel.swift:218,
    264-268, ChatScreen+Sending.swift:316-334, RAGService+StandardRetrieval.swift:873-927, FoundationModelSessionFactory.swift:86-110]`
- **2026-12-24, In scope, the answer modes.** An entry of 2026-10-20 that said "one generation"; the judge and its rewrite came in 5.8. Was: Three answer modes (added 2026-10-20): Standard, the default for a new install, gathers its evidence in
    one pipeline and writes the answer in one generation, with at most a citation retry and an integrity repair
    on the same route. The nine verification gates then run once and never send the answer back to the model:
    Standard can withhold an answer they score low, and a lookup whose gates failed, unless the extracted-value
    override already replaced its answer, then gets the source-only check, two on-device calls that can rewrite
    or withhold it. Deep Think and Maximum search with several phrasings and, when what they find grades
    excellent or good, read it over several sessions, on the device unless the person picked PCC in the model
    picker, before a final synthesis, with no tools in any session. They run the gates from 5.7, as a label only
    (in 5.6 those answers read Not Checked). `Docs/HOW_IT_WORKS.md` section 07 has the loop and its stop rules.
    `[evidence_level: code_verified, confidence: high, evidence_source: SettingsStore.swift:617-624,
    RAGService+QueryPipeline.swift:224, RAGService+AgenticQuery.swift:802-826, RAGService+QueryAnswer.swift:66-166, RAGService+QueryPipeline.swift:937, RAGService+QueryAnswer.swift:819-865, RAGService+QueryAnswer.swift:363-387, RAGService+AnswerFinishing.swift:428-453,
    AgenticOrchestrator.swift:180, 386-985, AgenticOrchestrator+ReasoningChain.swift:623, RAGService+Agentic.swift:208-220]`
- **2026-12-24, Platforms and toolchain, Swift.** A 2026-10-27 note, now in the text. Was: Swift tools 6.0, SwiftUI.
    Corrected 2026-10-27: "Swift tools 6.0" is the root `Package.swift`'s tools version, not the language mode.
    The app targets and the root package compile in Swift 5 language mode: `SWIFT_VERSION = 5.0` in the Debug and
    Release configurations of all seven targets in `project.pbxproj` (the project-level pair sets none), and
    `swiftLanguageModes: [.v5]` in `Package.swift`. The vendored `swift-transformers` package declares tools 6.0 and
    sets no language mode, so the Swift 5 clause here does not cover it.
    `[evidence_level: code_verified+grep_verified, confidence: exact, evidence_source: grep -o 'SWIFT_VERSION = [^;]*' OpenIntelligence.xcodeproj/project.pbxproj (14 matches, all 5.0) and a parse of its 16 XCBuildConfiguration blocks against their configuration lists; Package.swift:1 and 97-99; OpenIntelligence/swift-transformers/Package.swift:1; read at 1e4a718]`
- **2026-12-24, Platforms and toolchain, targets.** In the Xcode project the engine is a framework target. The SwiftPM library of the same name is in `Package.swift`. Was: Targets: `OpenIntelligence` (app), `OpenIntelligenceEngine` (SwiftPM library),
    `OpenIntelligenceLiveActivities` (widget extension), `OpenIntelligenceShare` (share extension), `OpenIntelligenceCapture`
    (the Lock Screen camera, iOS only, 5.7), `OpenIntelligenceTests` and `OpenIntelligenceUITests` (the other three added
    2026-11-07 from `project.pbxproj`, which names seven `productName`s).
- **2026-12-24, Critical dependencies, iCloud.** A 2026-10-27 note, now in the text. Was: **CloudKit / iCloud Drive**, for library sync.
    Corrected 2026-10-27: iCloud Drive only, no CloudKit. No Swift file imports CloudKit or uses `CKContainer`,
    `CKDatabase` or `CKRecord`, and the app's `com.apple.developer.icloud-services` entitlement lists only
    `CloudDocuments` (the Share and Live Activities extensions have no iCloud entitlement). Library sync is
    `WorkspaceSyncService`, which watches the ubiquitous documents scope with `NSMetadataQuery`.
    `[evidence_level: code_verified+grep_verified, confidence: exact, evidence_source: git grep -E 'import CloudKit|CKContainer|CKDatabase|CKRecord' over all Swift (no match); plutil -p of OpenIntelligence.entitlements, OpenIntelligenceShare.entitlements and OpenIntelligenceLiveActivities.entitlements; WorkspaceSyncService.swift@1e4a718:3648-3649 (NSMetadataQuery over NSMetadataQueryUbiquitousDocumentsScope); Docs/DOCUMENTATION_CONSISTENCY_AUDIT.md section 3, "Sync"; read at 1e4a718]`
- **2026-12-24, Constraints, the tests.** Counts of September and October. Was: 5. **The suite is 832 tests as of 2026-10-12 (1,364 by 2026-10-21, recounted at the end of this item; 106 Swift files under `OpenIntelligenceTests`; it was 504
     tests in 65 files on 2026-09-28), and it tests components, not the seams between them.** The 65 counted
     on 2026-09-28 were 63 test files and two ingestion fixture builders. Some pieces now
     have unit tests: `ModelExecutionPlannerTests` covers the routing decision
     `ModelExecutionPlanner.makePlan` (9 of its 13 tests; the other 4 cover the route badge and the receipt's Codable round trip), and `SourceOnlyStandardGateTests` covers
     `RAGService.standardSkipsSourceOnlyCheck`, the rule that lets Standard skip the source-only check
     once the gates pass. Since then `VerificationGateService.verify` has callers in `NumericSanityGateTests`,
     `SemanticGroundingClaimTests` and `ClaimCheckEvaluationTests`, and `WorkspaceSyncImportGuardTests` covers the
     sync pass's import guard and its chunk merge (checked 2026-10-12). No test calls
     `FoundationModelRoutePolicy.determineRoute`, none reconciles two devices' libraries, and none runs a question
     end to end from retrieval to answer. `PlanlessRouteTests` calls `determineRoute`, and
     `StandardPipelineGoldenTests` runs a Standard question from retrieval to answer with a stand-in model, only when
     asked to. Two devices' libraries are still never reconciled in a test. The seams
     between subsystems are where the real defects have been found.
     `[evidence_level: test_verified_by_prior_session, confidence: high, evidence_source: full iOS suite on the merged tree, 504 tests, 4 skipped, 0 failures (Docs/ai/STATE.md, Verification 2026-09-28); git ls-files OpenIntelligenceTests (65 Swift files, 63 declaring an XCTestCase, 504 func test declarations) and a grep of that folder for each named symbol, 2026-09-29. Superseded figure: 173 tests across 22 files, recorded 2026-08-07]`

### 2026-11-21

- **2026-11-21, Critical dependencies, the embedder.** Was: Corrected 2026-11-21: this entry still described the 5.7 arrangement.

### 2026-10-28

- **2026-10-28, Constraints, the tests.** Was:    Recounted 2026-10-28 at the 5.7 code (`a7276983`; `OpenIntelligenceTests` is unchanged at `90d78d6`): the last
     full run recorded before the 5.7 build is 1,364 tests on 2026-10-21, and the folder holds 189 Swift files with
     1,369 `func test` declarations.
     `[evidence_level: test_verified_by_prior_session (the run) and grep_verified (the counts), confidence: high, evidence_source: CHANGELOG.md, the IngestionModeSwitchTests entry's "full suite 1,364 tests" (first in 4e28ed78, 2026-10-21); git ls-tree and git grep 'func test' on OpenIntelligenceTests at a7276983, 2026-10-28]`
