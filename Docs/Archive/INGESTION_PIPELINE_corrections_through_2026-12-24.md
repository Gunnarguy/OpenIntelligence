# Corrections to the ingestion pipeline page, through 2026-12-24

`Docs/INGESTION_PIPELINE.md` describes how the app reads and indexes a file in version 5.9. This page keeps that page's earlier wording that was wrong, and the notes that corrected it, word for word and newest first. Paths, line numbers and versions in the quoted text are those of the date it was written.

- **2026-12-24, page header.** The page now describes 5.9 and says so in its first lines. The two changes the header listed as not yet described are in the changelog under 4.9.

  # Ingestion Pipeline — source-verified at v4.6; shipped versions in `Docs/SHIPPED_VERSION.json`

  > **Documentation status:** Source-verified on 2026-07-15 against v4.6. **Not re-verified since.** `Docs/SHIPPED_VERSION.json` is the per-platform record of which version is live and which is in review; read it there, because a version number hardcoded in this header went stale with each release. Corrected 2026-09-01, having said 4.9 since July; 5.1 recorded 2026-09-02, 5.2 recorded 2026-09-11, 5.3 recorded 2026-09-20. Private Cloud Compute shipped in 5.2 on 2026-09-10 and is live on both platforms, and it still does not change ingestion: indexed content remains local until a later query explicitly selects and consents to a minimized PCC synthesis envelope.

  > **Known drift as of 2026-08-05** — in the changelog under 4.9 (now `Docs/Archive/CHANGELOG_2.0_to_5.2.md`) but not yet described below: all five workspace metadata writes are now atomic read-modify-writes through `coordinatedMergeData(at:transform:)`, closing the race where an ingestion completing mid-sync-pass left a fully intact document on disk with no metadata row pointing at it. `WorkspaceSyncService` also no longer deletes an index for a library that still has documents.
  > **Source of truth:** The code. The codebase audit this line cited, in `Docs/AUDIT/`, is not in the repository (`Docs/AUDIT/` is gitignored). For history, see `Docs/Archive/CHANGELOG_2.0_to_5.2.md` 4.8–4.9 for ingestion and sync (moved out of `CHANGELOG.md` on 2026-09-24).
  > **Scope:** Describes shipped behavior unless explicitly labeled experimental, developer-only, or scaffolded.

  This document describes the design and implementation of the import-time document ingestion pipeline, as audited at v4.6 and corrected in place since. Dated section notes carry the later changes. The tree carries work for the release being prepared as well as what shipped; `Docs/SHIPPED_VERSION.json` records what is live.

- **2026-12-24, page header, the embedder.**

  > **The embedder, corrected 2026-12-24:** since 5.8 the bundled embedder is IBM's `granite-embedding-small-english-r2`, through Core ML on every platform. Where a section below says MiniLM, a Core AI copy or a WordPiece tokenizer without a date, it describes 5.7 and earlier (the 5.8 note in section 4 has the detail).

- **2026-12-24, §1, the diagram.** Every platform embeds with Core ML since 5.8, and the overview, tags and questions wait for the import queue to empty as well as for the app to be in front. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: CoreMLSentenceEmbeddingProvider.swift, RAGService+ImportEnrichment.swift:261]`

  K[Embedding Generation - Core ML or Core AI, with a file name and section prefix]

  ENRICH[One overview passage, content tags, suggested questions. Wait while in the background]

- **2026-12-24, §1, step 4.** The stand-ins are Granite through Core ML and then `NLEmbedding` at 512. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: EmbeddingService.swift forProvider, RAGService+Import.swift:531]`

  4. **The embedder.** The library's provider, or `coreml_sentence_embedding` at 384 dimensions when the library names none. When that provider can't be loaded, `EmbeddingService.forProvider` falls back to the Core ML copy of MiniLM and last to `NLEmbedding` at 512 (EmbeddingService.swift:209-237). `addDocument` then records the stand-in on the library and **clears the library's vectors** (`invalidateVectorStore(for:clearStorage: true)`, RAGService+Import.swift:497-545).

- **2026-12-24, §1, step 11.** Granite's tokenizer is a byte-pair tokenizer (vocabulary 50,280), not WordPiece. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: embedding_tokenizer.bundle/tokenizer.json]`

  11. **The 430-token split.** Each passage is counted with the embedder's WordPiece tokenizer, and one over 430 tokens is split into `[Part N]` parts of at most 420 (DocumentProcessor+Import.swift:580, DocumentProcessor+TokenLimits.swift:29-36, DocumentProcessor+TokenLimits.swift:79-143, DocumentProcessor+TokenLimits.swift:206-230).

- **2026-12-24, §1, step 14 (and the note of 2026-11-04 inside it).** The model is Granite through Core ML on every platform, and takes the first (CLS) position. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: CoreMLSentenceEmbeddingProvider.swift]`

  14. **Embed.** Each passage is embedded as `"[<file name>] [<Section > Path>] "` and its text, translated first when the library has a translation target. The file name loses its extension, and its underscores and hyphens become spaces (RAGService+Import.swift:293-309, the file name part at RAGService+StandardRetrieval.swift:1171-1182). The model is MiniLM-L6-v2, 384 numbers a passage. The Core ML copy mean-pools and is the default on iPhone and iPad. The Core AI copy reads the first (CLS) position and is the default on a Mac with macOS 27, so the two copies give different vectors for one text (CoreMLSentenceEmbeddingProvider.swift:66-73, EmbeddingService.swift:621-626). (Corrected 2026-11-04: the Core AI copy stopped reading the CLS position when its model was re-exported in August 2026 (Atlas section 17). It now takes an `attention_mask` and mean-pools over the real tokens, 384 numbers, and its `poolingRecipe` is `mean-attention-masked/l2`, the Core ML copy's recipe; the two copies are pinned to cosine above 0.99 by `EmbeddingProviderAgreementTests`. The Mac default is `EmbeddingProviderDefaults.preferredSentenceProviderId`. `[evidence_level: code_verified, confidence: high, evidence_source: CoreAISentenceEmbeddingProvider.swift:22-23, :29, :194-208; EmbeddingService.swift:621-626; the stale doc comment at CoreAISentenceEmbeddingProvider.swift:19-20 still describes the CLS read]`) `NLEmbedding` at 512 is the last stand-in (step 4). An import stops when more than half of a batch's vectors are unusable (`EmbeddingVectorCheck.requireUsable`, RAGService+Import.swift:309).

- **2026-12-24, §1, step 20, and §5, "Saved first, improved after".** Every file the import queue manages waits for the queue to empty, a single file included. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: RAGService+ImportEnrichment.swift:261, RAGService+Import.swift:1344]`

  20. **Enrichment**: one overview passage, content tags and suggested questions (§5, "Saved first, improved after"). *(5.8: they also wait while other files are queued, and run when the queue empties.)* While the app is in the background these wait until it is in front (RAGService+Import.swift:1290-1330, RAGService+ImportEnrichment.swift:31-241, 265-281).

  **From 5.8 the work also waits while other files are queued** (`RAGService.shouldDeferEnrichment`): the queue moves straight to the next file, and `runIngestionLoop` calls `runDeferredEnrichmentsIfNeeded` as it empties. The last or only file of an import is still enriched as it lands. What is written is the same; only when. Through 5.7 each file held the next for up to 20 s of model work on an A18 Pro (three small Markdown files took 1.3 minutes, the note in `enrichImportedDocument`). While the queue runs, a question can reach a new document's passages but not yet its overview. `[evidence_level: test_verified for the decision (DeferredEnrichmentTests), code_verified for the call at the loop's end, confidence: medium; the saving on a real multi-file import is not measured]`

- **2026-12-24, §2, PDF ingestion.** These two lines contradicted the note of 2026-10-20 under them, which was right. `LayoutAwareExtractor` runs only in hybrid mode, on a PDF whose text layer is good. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: DocumentProcessor+StructuredParsing.swift detectSubBatchLayouts]`

  - **Standard Lane:** Uses PDFKit to extract the native text layer if available. [StructuredDocumentParser.swift](../../OpenIntelligence/Services/Document/Processing/StructuredDocumentParser.swift) is used to resolve structures like tables, lists, and headings.
  - **OCR Fallback Lane:** If the native text layer is missing or malformed, the pipeline invokes [LayoutAwareExtractor.swift](../../OpenIntelligence/Services/Document/Processing/LayoutAwareExtractor.swift) to render pages as images and run local Apple Vision OCR, restoring page layout anchors.

- **2026-12-24, §3, tables and lists.** A table is whole up to 380 words, and each item of a list is a passage of its own. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: DocumentProcessor+StructureChunks.swift:201, :227, :344]`

  - When structured tables or lists survive the parsing phase, they are preserved as atomic chunks to prevent layout breakage, ensuring that data cells are not separated from their column headers during retrieval.

- **2026-12-24, §3.5, the token split.** `OversizedChunkSplitter` has split passages since 5.7. It keeps every mark and changes only the space between two sentences of a line it had to cut. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: OversizedChunkSplitter.swift, DocumentProcessor+TokenLimits.swift:232]`

  The last row is the sharp one, and it is checked in the wrong unit if you are not careful. A split
  raises the chunk count while conserving content, so a count alone cannot tell a healthy split from a
  truncation — both move the number and only one keeps the text.

  But `splitOversizedChunkByTokens` separates on `.!?\n` using `components(separatedBy:)`, which
  **discards every separator**, then rejoins with `". "`, injects `[Part N]` markers, and drops
  blank-line runs entirely. No word is lost — both flush paths are present — but the character count
  moves in both directions. This band was written as exact-characters on 2026-08-28 and corrected the
  same day, before it ever ran on a real document: it would have fired on the first document
  containing an oversized chunk, which is a false alarm inside the instrument built to stop false
  confidence. Words are what the stage conserves, so words are what is checked.

  **Noted and not changed:** that the splitter rewrites `!` and `?` to `.` and collapses blank lines is
  a real property of the text that reaches embedding. Changing it changes chunk content and therefore
  every vector, so it is a separate decision with its own blast radius, not a drive-by fix.

- **2026-12-24, §4, when the bundled model changes (note of 2026-11-12).** The library is embedded again in place from its stored passages. Its vectors aren't cleared first. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: RAGService+Storage.swift, RAGService+Deletion.swift:652]`

  > **5.8 (2026-11-12):** the bundled embedder is IBM's `granite-embedding-small-english-r2` on Core ML (384 dimensions, CLS vector, two fixed-shape functions `len256` and `len512`), replacing MiniLM-L6-v2, which was trained on MS MARCO (non-commercial terms). The Core AI copy is retired and every platform embeds with Core ML. A library whose vectors came from another model is cleared and rebuilt once (`EmbeddingModelRecord`). Statements below that name MiniLM describe the pipeline through 5.7. `[evidence_level: code_verified, confidence: high]`

- **2026-12-24, §4, the two indexes.** BM25 weights titles, paths and content 10, 5 and 1, with no entity column. The vectors come from Granite through Core ML. `HybridSearchService`'s header comment now says there is no HNSW index. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: SQLiteFullTextService+Chunks.swift, HybridSearchService.swift:11]`

  Once chunks are generated and validated, they are written to two separate storage engines:
  1. **Lexical Index:** Stored in SQLite FTS5 via [SQLiteFullTextService.swift](../../OpenIntelligence/Services/Storage/SQLiteFullTextService.swift). BM25 column weights prioritize section titles and entity tags.
  2. **Vector Index:** Dense query vectors (384-dimensions) are generated on the device by the bundled MiniLM model, through its Core ML copy (`EmbeddingModel.mlpackage`) or its Core AI copy (from 5.7 a new library uses Core ML on iPhone and iPad and Core AI on macOS 27), and stored in [BNNSVectorDatabase.swift](../../OpenIntelligence/Services/VectorStore/BNNSVectorDatabase.swift) using Cosine Similarity.
  Both indexes are isolated by `container_id` to enforce library boundaries.

- **2026-12-24, §5, the live OCR request (and the note of 2026-10-20).** Six uses are left in `Services/Document`, because the three in `DocumentProcessor` became one in 5.8. Outside it are the Debug-only camera and two in `VisualIntelligenceIntents`. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: a grep for VNRecognizeTextRequest]`

  **The primary OCR path uses `RecognizeDocumentsRequest`, not `VNRecognizeTextRequest`.** An audit on
  2026-08-29 asserted the opposite and was wrong. `extractStructuredPDFContent` routes every OS 26+
  device — which is every shipping device — through `extractWithStructuredParsing` and on to
  `StructuredDocumentParser`, which builds `RecognizeDocumentsRequest` directly and never calls
  `OCRConfiguration.configureRequest`. The older `VNRecognizeTextRequest` survives in six places: the
  text-layer validation sample, camera capture, `LayoutAwareExtractor`, and pre-26 fallbacks.

  **2026-10-20, for 5.7:** each `VNRecognizeTextRequest` left in `Services/Document`, eight of them in `DocumentProcessor` (three), `ImageUnderstandingService`, `LayoutAwareExtractor`, `CoreMLRegionDetector`, `IntelligentDocumentProcessor` and `OCRConfiguration`, carries a comment saying why it stays: these move to Vision's Swift `RecognizeTextRequest` together, checked against the OCR fixtures in `IngestionFormatCoverageTests`, not one at a time. The camera's uses are outside the import path and Debug-only since 5.7. `[evidence_level: code_verified (a grep for the request in Services/Document), confidence: exact]`

  Two consequences, both fixed here.

- **2026-12-24, §5, stopping a large text import.** The folder's name has come from the file's name, size, first megabyte and last megabyte since 2026-10-21. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: DocumentProcessor+Checkpointing.swift:48]`

  (the checkpoint folder is found from the file's path, size and date)

- **2026-12-24, §5, the import summary view.** MiniLM and its two copies were the 5.7 embedder. Since 5.8 it is Granite, through Core ML on every platform. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: CoreMLSentenceEmbeddingProvider.swift]`

  **The import summary and the import panel (2026-10-18).** `ProcessingSummaryView` showed "Dimensions 512"
  and "Neural Engine accelerated" for every library. MiniLM, the default on every device, writes 384, and
  only the Core ML copy is planned onto the Neural Engine (150 of 161 operations under `.all`, `MLComputePlan` on an
  M3 Pro with macOS 27, 2026-10-18, `BenchmarkRuns/2026-10-18-compute-plan`); the
  Core AI copy, the default on a Mac with macOS 27, runs on the GPU. From 5.7 the view reads both from the
  library's provider (`ProcessingSummary.embeddingDimensions`, `embeddingRunsOn`). Nothing presents the view
  today (its `#Preview` is the only instance, and `RAGService.lastProcessingSummary` has no reader), so this
  corrects text no one saw, before anyone wires it up. The import panel's
  processing-mode button wrote `gpuAccelerationLevel`, which `DeviceCapabilityService` reads only when no
  GPU profile is stored, and one is stored at every launch, so the button changed its own label and
  nothing else; it now steps through the four profiles through the setter Settings uses. The Live
  Activity's "Nx GPU" read `gpuConcurrency`, a figure nothing else in the app applied, and is replaced by
  the pages rendered and recognised at once; its mode names the profile the import runs with, or "No GPU
  (background)". `[evidence_level: code_verified, plus measured for the Neural Engine plan (one M3 Pro), confidence: high, evidence_source: DocumentChunk.swift
  ProcessingSummary, ProcessingSummaryView.swift, IngestionQueueOverlay.swift, IngestionLiveActivityService.swift,
  DeviceCapabilityService.swift migrateGPUExecutionProfile; not yet seen on a device]`

- **2026-12-24, §5, a resume.** A batch is at least 16 vectors, more on a chip that embeds more at once, and the model is in the file's name since 5.8. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: DeviceCapabilityService.swift:687, EmbeddingService.swift embeddingCacheName]`

  which writes each batch
  of 16 vectors there (`embeddings-<SHA-256 of provider, dimension and texts>.bin`)

- **2026-12-24, §5, the overview.** It gives up after 30 s since 5.8. The sample takes the passages with the highest `semanticDensity`, not the next ones in order. A request with no route plan always runs on the device, so the question left open is answered: it doesn't go to Private Cloud Compute. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: DocumentSummaryService.swift:47, :202, FoundationModelRoutePolicy.swift:49-66]`

  **What the overview is, added 2026-10-20 against the working tree.** One per document, and only when `enableDocumentSummaries` is on, which is the default, and the import is not an onboarding sample. `DocumentSummaryService` builds a sample of about 5,500 characters from the document's passages (the first, then the next ones in order, then the last when it fits) and asks for a summary of 120 words or fewer, with tools off. When `SystemLanguageModel.default` is available it asks that on-device model directly, gives up after 12 s, and then uses the sample's first 150 words instead. When it is not, the request goes through `RAGService.llmService` with a fresh `InferenceConfig`, which carries no route plan and leaves Private Cloud Compute allowed, so `FoundationModelRoutePolicy`'s planless branch decides where it runs, and no consent check is on that path. That route was not traced further: which service backs `llmService` when the on-device model is unavailable, and whether the planless branch would pick PCC for this prompt, are open. `[evidence_level: inferred, confidence: medium, evidence_source: DocumentSummaryService.swift:244-256, 270-314, LLMModel.swift:146-173, FoundationModelRoutePolicy.swift:49-66, RAGService+AnswerFinishing.swift:175-218, and no consent check in LLMService.swift, FoundationModelRoutePolicy.swift or FoundationModelSessionFactory.swift]` Either answer is cut at 150 words. The result is embedded with a `"[Document Summary: <name>]"` prefix and stored as **one passage at level 1 (`documentSummary`) in the vector store only**: it gets no keyword-store row. There is no tree above it. Levels 2 and 3 (`clusterSummary` and the library-wide one) are declared as "future" and nothing builds them. Standard's summary-first routing for overview questions searches these passages (RAGService+QueryPreparation.swift:875-911, RAGService+QueryContext.swift:724-725). The content tags and the suggested questions follow. A PDF over 10 MB and a large text file imported in pieces get no overview and no tags, only the suggested questions (§1, step 7). `[evidence_level: code_verified, confidence: high, evidence_source: RAGService.swift:1087, RAGService+ImportEnrichment.swift:44-113, DocumentSummaryService.swift:42, 62-67, 97-140, 186-224, 225-320, 369-373, DocumentChunk.swift:89-100, SettingsStore.swift:572]`

- **2026-12-24, §5b, token counting.** This describes MiniLM's tokenizer. Granite's has no truncation block, and the embedder cuts at 512. `EmbeddingFingerprint` hashes the tokenizer and `EmbeddingModelRecord` records the model, so a change is detected. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source on 2026-12-24: EmbeddingFingerprint.swift, EmbeddingModelRecord]`

  Deleting the `padding` block fixes all three, because every consumer already pads to its own fixed
  width. Truncation is now 512, matching the models.

  **Existing libraries do not benefit until re-embedded.** Old vectors remain valid 384-dimensional
  MiniLM embeddings of a truncated, padding-diluted input. Nothing detects the change, because
  `KnowledgeContainer` persists only `embeddingProviderId` and `embeddingDim` and neither moves. See
  the Notion row "Existing libraries keep truncated vectors because nothing detects the embedding
  change".

- **2026-12-24, §6, the pre-scan and changes without a rebuild.** The notes of 2026-10-20 under these were right, and the text now says what they say.

  To prevent wasteful document rebuild loops (re-extraction and re-embedding), the pipeline implements **Predictive Self-Tuning** and **Non-Destructive Adjustments** to optimize the RAG parameters *before* ingestion starts:

  ### Predictive Document Pre-Scan
  When a document is selected for import and the container's `autoAdaptDimension` flag is enabled:
  1. **Sample Extraction**: The system extracts a raw text preview from the first 10 pages of the document (or the first 10,000 characters).
  2. **Feature Analysis**: The `LibraryIntelligenceCenter` analyzes the preview for structural, linguistic, and content signals:
     - **Code/Math Content**: Regex and keyword patterns scan for syntax or equations.
     - **Layout Structure**: Measures list patterns, table structures, and multi-column density.
     - **Language Properties**: Classifies vocabulary richness, multilingual complexity, and technical jargon density.
  3. **Pre-Ingestion Adaptation**: Based on these signals, the engine resolves the optimal `ChunkingPlan` (e.g. `densePrecision` strategy, `300` word window for structured text/code) *before* processing page 1.
  4. **Dynamic Container Tuning**: The container’s active `chunkingDirective` is updated to `.auto` with these parameters. The ingestion pipeline processes the current document and all subsequent imports using this custom-tuned configuration immediately, eliminating the need to re-process the file.

  ### Non-Destructive Configuration Shifting
  - **Chunking Strategy & Window Shifts**: Since chunk size variations do not break vector math, changes to the chunking strategy, window window size, or overlap are applied **instantly and silently** to the container configuration. The database continues to perform cosine similarity searches over existing mixed chunks, avoiding the CPU/battery drain of full database rebuilds.
  - **Embedding Provider Shifts**: Changes to the embedding provider or vector dimension (e.g., from 384D Core ML to 512D Contextual; the 512D `NLContextualEmbeddingProvider` was removed 2026-11-06 because it was never constructed, so the example is historical, and libraries stamped `nl_contextual_embedding` keep their display name only. `[evidence_level: code_verified, confidence: exact, evidence_source: NLContextualEmbeddingProvider.swift@b914298b:20, DocumentChunk.swift:727]`) change the mathematical vector space. Mixing dimensions will crash similarity search; therefore, embedding shifts are blocked during active ingestion and require a full database rebuild to guarantee consistency.

- **2026-12-24, Maximum, the compute profile.** The import side was measured on 2026-11-11: the stored text was identical under Balanced, Performance and Maximum on both sets. `[evidence_level: measured, confidence: high for those sets, evidence_source: BenchmarkRuns/LEDGER.md, 2026-11-11 compute profiles]`

  ## Maximum, the compute profile, turns the work up (added 2026-11-10, for 5.8; unmeasured)

  With the Compute Profile set to Maximum, the app in front, the device not hot and Low Power Mode off
  (`DeviceCapabilityService.isMaximumFidelityActive`; constants in `DeviceCapabilityService.MaximumFidelity`;
  `OI_MAXIMUM_FIDELITY=on|off` overrides it for a benchmark): every page read by text recognition is drawn at 432 DPI (`preferredOCRRenderScale`), the layout pass runs at full size on every page (`shouldPreferHighResolutionStructure`), up to 24 hard regions a page are re-read (`prioritizedRescueRegions`), and `pdfRenderingConcurrency` holds fewer pages at once (592 MB a page). The embedding model loads with Core ML's `fastPrediction` specialization. Separately, for every profile: `VisionOCRThrottle` reads its limit and cooldown at each use (they were fixed at the launch's first Vision call), and an import's embedding batch is the chip's `embeddingConcurrency` when that is above 16.
  Until this change the profiles only chose which chips may run a job. None of it is measured: benchmark day
  (2026-11-11) compares Maximum with Balanced, and it ships only if it reads and finds at least as well.
  `[evidence_level: code_verified, confidence: low until measured]`

  **The profiles ramp (added 2026-11-10, for 5.8; unmeasured).** Depth now steps up per profile through `DeviceCapabilityService.Depth` and `activeDepth`: Efficiency and Balanced keep 5.7's values, Performance takes the midpoint and Maximum the top. Efficiency saves energy only by halving what runs at once (`paced(_:for:)`: text recognition, pages parsed and drawn, passages embedded), never by reading or searching less, because accuracy comes first. `OI_COMPUTE_PROFILE=efficiency|balanced|performance|maximum` overrides the profile for depth and pacing on one build (`OI_MAXIMUM_FIDELITY` still works). For import: rescue regions 12 / 12 / 18 / 24 (Efficiency / Balanced / Performance / Maximum, `IntelligentDocumentProcessor`); 432 DPI on every page and the full-size layout pass only in Maximum; Efficiency holds half the pages and embeds half the passages at once. `[evidence_level: code_verified, confidence: low until measured]`

- **2026-11-30, A table Vision reads with too few columns.**

  Not changed: a table Vision holds only a fragment of (under 70% as many cells) is still searched for over the whole page,
  because there Vision's box is not the table's, and text beside such a table can still enter it.

  Corrected 2026-11-30, after an independent review found faults in the change above and running the detector confirmed them:

  - A column counts toward "more columns" only when its body holds a letter or a number (`valueColumnCount`): a header centred
    over two columns ("CV (%)") and a currency sign set apart from its number make empty ones. And every number printed in the
    box has to be in the table, as often as it is printed, or Vision's table stays.
  - A line just under the last row joins its label only when it is set in from the label's start and inside its width, or when
    it is within that width and the label is unfinished. A footnote at the table's edge stays out. A set-in line joins the line
    above only when that line has values, so an indented subheading under a heading stays its own row.
  - Under an added label column (an empty corner), numbers under numbers are a row of their own (a second replicate); a value in
    brackets, or under text, still continues its cell.
  - `trimmedLastCharacter` trims only when the last character sits after the others, so right-to-left words are left alone.

- **2026-11-17, §5, Vision concurrency on a Mac.**

  `VisionOCRThrottle`'s async semaphore reads its limit at every acquire and release instead of fixing it at
  launch. On a Mac the limit is `DeviceCapabilityService.thermallyLimitedVisionConcurrency`: the chip's ceiling at
  `.nominal`, half of it (at least 2) at `.fair`, 2 at `.serious` and 1 at `.critical`; the synchronous queue's
  `maxConcurrentOperationCount` is set from the same value before each use. No public API says whether a Mac has a
  fan, and a fanless MacBook Air ran its Vision work at 100% CPU against 400% over a five-hour import at the old fixed
  ceiling. iPhone and iPad keep the fixed ceiling. Operations already running finish; the limit applies to the next. **Corrected 2026-11-17:** until then none of this ran on a Mac. `isRunningOnMac` tested `uname().machine` for "Mac", and a native macOS build reports "arm64", so every Mac kept the fixed ceiling and Vision calls ran the iOS GPU drain; it is now `#if os(macOS)`. `[evidence_level: code_verified, confidence: high]` **Changed 2026-11-17:** the chip's ceiling on a Mac is no longer the chip list alone, which stopped at M4 and gave an M4 Max or an M6 Ultra what a base M4 got: it is one page per performance core (`hw.perflevel0.physicalcpu`), at most one per 2 GB of memory and 16, never below the chip generation's value (`DeviceCapabilityService.hardwareScaledVisionConcurrency`; an M3 Pro keeps 6). The thermal limit above applies to that ceiling. `[evidence_level: code_verified, build_verified on macOS, not measured on M4 or later, confidence: high]`
  `[evidence_level: test_verified (VisionThermalLimitTests), not run on a fanless Mac, confidence: medium,
  evidence_source: VisionOCRThrottle.swift AsyncVisionSemaphore, currentVisionConcurrencyLimit;
  DeviceCapabilityService.swift thermallyLimitedVisionConcurrency]`

- **2026-11-12, Text Vision put in no container is kept.**

  - **Where this does not reach storage.** In hybrid mode, on a page with no table, `LayoutAwareExtractor`'s text (the
    whole text layer in column order) replaces every paragraph and figure the parser returns
    (DocumentProcessor+StructuredParsing.swift, `pageUsesHybridOverride`). On those pages the coverage pass, page order,
    footnote order and figures do not apply; nothing is lost, since the layout text is the whole layer. (Corrected 2026-11-12: it was not. The layout pass read the text layer only inside Vision's blocks of confidence 0.5 or more, so words in no block were dropped; fbioe-12-1379574 p12 lost four numbers of a table row and its reference pages 55 and 62. `extractWithLayout` now adds the words no block holds as blocks of their own, by `uncoveredBlocks`, except a run of four or more words three quarters of whose words the blocks already hold; they join the column their centre falls in after the columns are found, because added before, a page number or header line on 82 pages changed the columns and 5 passing sentences came apart.) (Also 2026-11-12: a table region from text-layer word positions now takes a line that overlaps the region's rows of three or more cells, not only the line above it, so a wrapped value followed by a label line no longer splits a table.) The margin rule
    does apply: the lines it found on that page are taken out of the layout text (`StructuredPageContent.marginalTexts`,
    `DocumentProcessor.withoutLines`). Without that, a header the rule removed on every table page stayed on the other
    pages, appeared on too few pages for the cross-page running-line rule, and opened a passage (TableFidelityTests,
    2026-11-09). The lines the margin rule left out also travel with the page's elements
    (`StructuredElementWrapper.marginalLines`) and the cross-page rule counts them as printed there, so a header removed
    by position on some pages is still seen to repeat and is removed on the pages the margin rule missed (stripping alone
    lost one such check on BST, run after16). A figure there is replaced with the paragraphs,
    since the layout text holds its caption and labels (kept, it stored the caption twice).

- **2026-11-11, A table passage keeps the same keywords on every import.**

  `DocumentProcessor.extractKeywordsFromStructuredElement` keeps at most 20 keywords for a table or list passage. Through
  5.7 it returned `Array(Set(keywords)).prefix(20)`, so each import kept a different 20 (a Set's order is seeded per
  process). It now keeps the first 20 in the order they appear, identifiers and measurements before nouns and verbs, deduplicated
  without regard to case (on Xcode Cloud's simulators the word tagger read "ABC-101" as a noun, and its lowercase copies
  took every place). *(2026-11-11: that ordering sorted the tagger's words by whether they had digits, and "abc-101" has
  digits, so its lowercase copy still came first and the code was dropped as its duplicate; `StructuredKeywordOrderTests`
  failed on Xcode Cloud in runs 495 to 497. The pattern matches, codes then measurements, now come first as matched, then
  the tagger's nouns and verbs. A table passage's keyword list can change order on re-import, so `ImportGoldenTests` and
  `StructuredParsingGoldenTests` recordings with such a table differ in `keywords` until re-recorded.)* Keyword search also breaks equal `bm25` scores by id
  (`document_id`, `chunk_id`, `page_id`) in the query files `SQLiteFullTextService+Search.swift`, `+Chunks.swift` and
  `+Documents.swift`; the schema is unchanged, so nothing is reindexed.
  `[evidence_level: test_verified (StructuredKeywordOrderTests), code_verified; confidence: high]`

- **2026-11-11, Text is stored as the file says it, table keywords.**

  - A table passage's 20 keywords put the codes and measurements the patterns match before the word tagger's nouns and
    verbs, deduplicated without regard to case (corrected 2026-11-11).

- **2026-11-06, §2, camera capture (with the note of 2026-10-20).**

  - **Debug builds only, from 5.7 (2026-10-20).** `CameraManager`, `CameraVisionOverlayView`, `CaptureToRAGBridge`, `DocumentCaptureView`, `CameraOverlayGeometry` and `LiveObjectDetectionService` compile only in Debug builds (Removed 2026-11-06: `DocumentCaptureView` and its `SmartCaptureManager`, `CaptureMode` and `SmartCaptureResult`, and `LiveAnalysisService` in `CaptureToRAGBridge.swift`, had no caller and are deleted; the Debug camera path is now `CameraVisionOverlayView`, `CameraManager` and `CaptureToRAGBridge`. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentCaptureView.swift@b914298b:1, CaptureToRAGBridge.swift@b914298b:249, grep -rn "DocumentCaptureView\|LiveAnalysisService\|SmartCapture" OpenIntelligence (no hits)]`) (`#if os(iOS) && DEBUG`), with the chat's presenter and its "Look at Something" menu item, so a Release build holds none of this path. Scanning a document in a shipping build goes through the system's scanner (`SystemDocumentScanner`, `VNDocumentCameraViewController`), and the Lock Screen capture extension uses the system camera. What follows describes the Debug path. `[evidence_level: build_verified and measured (an iOS Release build on 2026-10-20 holds no symbol of these types), confidence: high, evidence_source: the six files' #if, ChatScreen.swift, AttachmentPicker.swift]`

- **2026-11-04, §1, step 8.**

  8. **Read the text**, by type (§2). First, `processDocument` reads an XML file over 50 MB with a streaming SAX parser that returns its own passages and stores their joined text, with no page rows, so steps 9 to 12 do not run for it (DocumentProcessor+Import.swift:95-178).

  It refuses any other file over 500 MB (`fileTooLarge`, DocumentProcessor+Import.swift:189-193), and since that size is the whole file's (:81), a PDF over 500 MB, which takes the streamed path, is refused at its first batch. (Corrected 2026-11-04: that last clause is 5.6. The guard now applies only when `pageRange == nil`; a PDF read in page ranges by `importLargePDFStreamed` never holds the whole file as text, so it is not measured against 500 MB, and the diagram's edge from the streamed path to the refusal was removed. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+Import.swift:181-192]`)

- **2026-11-04, §5, the page classifier on a Mac.**

  **Known remaining gap, not fixed here.** (Corrected 2026-11-04: fixed for 5.7. The `#else` branch of `renderPageForAnalysis` now draws the page into a Core Graphics bitmap context at 2x, so the Vision pass runs on the Mac; see the 2026-10-14 entry above. `[evidence_level: code_verified, confidence: exact, evidence_source: PageComplexityAnalyzer.swift:1056-1099]` The paragraph below describes 5.6.) `PageComplexityAnalyzer.renderPageForAnalysis` is
  `#if canImport(UIKit) ... #else return nil #endif`, and both production call sites reach it through
  `analyzeBatch`, which passes no `pageImage`. So Phase 4 of the complexity analysis — the Vision
  refinement that merges `imagePresence`, `tablePresence`, `chartPresence` and `figurePresence` — never
  runs on macOS, and `isMixedModeScanned` is permanently false there. Vision merges with `max(...)`, so
  absent it macOS scores pages as *less* visual than iOS would, never more. Tracked separately; it is a
  classification-accuracy defect rather than a performance one.

  `[evidence_level: code_verified, confidence: exact, evidence_source: PageComplexityAnalyzer.swift:1056-1099 and :294-307; DocumentProcessor+PDFText.swift:571 and DocumentProcessor+StructuredParsing.swift:1227]`

- **2026-11-04, Enrichment waits for an answer.**

  (Added 2026-11-04: the same wait is made by `SuggestedQuestionsService`, `ClusterLabelService` (`atlasLabels`) and `LibraryVisualizationEngine` (`atlasAnalysis`) as well, and `AnswerModelPriority.isAnswerPath` lets a job the answer itself calls run at once. `[evidence_level: grep_verified, confidence: high, evidence_source: grep -rn waitWhileAnswering OpenIntelligence, AnswerModelPriority.swift:27-39]`)

- **2026-10-20, page header.**

  > **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress).** These parts were read again in the code and corrected where they disagreed with it. §1: the two indexes are not written "in parallel", the diagram is redrawn in the order the code runs, and a new list, "The order the code runs", gives the steps of a whole-file import with their lines, and the exits for very large files. §2: the PDF lane, and what a photo's passages hold. §2.7: which passages carry entities, and the entity index that nothing fills. §3: the passage sizes, tables and lists, and the token split's current lines. §4: the keyword store's columns and weights, the vector store's format and search, and what a stand-in embedder does to a library. §5: the custom words a PDF's Vision requests get ("OCR language narrowing"), and in "Saved first, improved after" the document overview's limits and where it is stored, and what the streamed paths skip. §6: what the pre-scan's plan reaches, and when a chunk size asks for a rebuild. Everything else is as it was. Line numbers in these notes are that tree's and will move: `RAGService.swift` grew 50 lines during the pass, and its lines were re-pinned to the file as it stood at 22:27 PDT.

- **2026-10-20, §1, the two indexes.**

  The ingestion pipeline converts raw files (PDFs, images, text documents) into searchable text segments with semantic metadata, storing them in parallel lexical and vector indexes. 

  *Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):* the two indexes are not written in parallel. The keyword store (SQLite FTS5) gets the whole document before the text is cut, with one row per page for a multi-page PDF or a batch of a large one, and then one row per passage after the vectors are stored. A single-page PDF and every other file get no page rows, a file imported in pieces stores its whole text once at the end, and an XML file over 50 MB stores the joined text of its passages. The diagram was redrawn to the order the code runs, and "The order the code runs", after it, gives the steps with their lines. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+Import.swift:133-143 (large XML), 285-365 (first write, page rows only for numbered text at :337, before chunking at :396), RAGService+Import.swift:339 (vectors), 1159-1210 (passage rows), RAGService+TextStreaming.swift:316-321]`

- **2026-10-20, §1, the order the code runs.**

  Read in the working tree on 2026-10-20 (`b868fc0` plus the 5.7 work in progress), for a file imported whole. Steps 1 and 2 are the queue, `RAGService.addDocument` (RAGService+Import.swift:33) runs steps 3 to 7 and 13 to 21, and `DocumentProcessor.processDocument` (DocumentProcessor+Import.swift:67) runs steps 8 to 12. `RAGService.swift` grew 50 lines while this was written, and its lines below were re-pinned to the file as it stood at 22:27 PDT that evening, so they will move again. Nothing was built or run for this list.

  `[evidence_level: code_verified, confidence: high, evidence_source: the files and lines given in each step, read on 2026-10-20, RAGService.swift re-pinned at 22:27 PDT, nothing built or run]`

- **2026-10-20, §2, PDF ingestion.**

  - **Corrected 2026-10-20 against the working tree:** on iOS and macOS 26 and later every PDF goes through `extractStructuredPDFContent` and `extractWithStructuredParsing`, and the lane is chosen twice, once for the document and then page by page. For the document, Phase -1 reads one sample page with OCR (of three sampled, the one with the most text in a script Vision reads) and calls the text layer scrambled when its words and OCR's have a Jaccard similarity under 0.15, or, under 0.45, when the layer holds five or more number tokens and those match under 0.25 (the SHX check). A scrambled layer sends every page to Vision. Otherwise `pdfHasGoodNativeText` picks hybrid mode when more than 60% of up to five sampled pages hold over 100 characters of acceptable text, and OCR mode when they do not. For each page, `PageComplexityAnalyzer` picks direct text, spatial text or one of three OCR levels. A page is read from its text layer by word position (`extractTextWithSpatialOrdering`) unless the analyzer picks OCR, finds a scan under a text layer, or picks spatial text for a page with tables, dense numbers, more than one column, a complex layout, list or header patterns, low text coverage or fine print. Such a page is rendered at 360 DPI (432 for a page with fine print, tables, columns, dense numbers, a complex layout, strong headers or little text, and for a scrambled text layer) and read by `RecognizeDocumentsRequest` in `StructuredDocumentParser`, with `RecognizeTextRequest` when the structured parse caught under 30% of the words. In hybrid mode `LayoutAwareExtractor` also reads each such page for columns and reading order, and on a page with no structured table, unless it is a scan under a text layer, its text replaces Vision's paragraphs while Vision's tables, lists and titles stay. In OCR mode it does not run. So the bullet above has it backwards: `LayoutAwareExtractor` runs only for a PDF whose text layer is good, never for a scan or a scrambled layer. Repeated headers and footers are then removed, and pictures in the PDF get a description from the on-device model. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor.swift:236-260, 276-303, DocumentProcessor+Import.swift:211-216, DocumentProcessor+StructuredParsing.swift:32-50, DocumentProcessor+StructuredParsing.swift:67-87, DocumentProcessor+StructuredParsing.swift:260-388, DocumentProcessor+StructuredParsing.swift:121, DocumentProcessor+StructuredParsing.swift:1114-1199, DocumentProcessor+StructuredParsing.swift:396-433, DocumentProcessor+StructuredParsing.swift:589-636, 689-692, 839-840, DocumentProcessor+StructuredParsing.swift:1321, DocumentProcessor+StructuredParsing.swift:1328, StructuredDocumentParser.swift:688-790]`

- **2026-10-20, §2.7, entities.**

  *Corrected 2026-10-20 against the working tree:* "chunk metadata still carries no per-chunk entity list" is true
  of the detector's matches only. Every passage carries `ChunkMetadata.entities`: a prose passage up to 15 names,
  from `NLTagger` and an always-on supplement of capitalised words, a table passage the detector's matches for its
  table, and a figure passage the image classifier's labels. A list passage from a PDF carries none, because the
  PDF path builds its list elements with no entities. The whole-text matches above go to the library's vocabulary
  and to no passage. And the entity index meant to map names to passages, `EntityIndexService`, is never filled by this build:
  nothing calls its `indexChunk` or `indexChunks`, and nothing outside the service calls its lookups
  (`chunksForEntity`, `chunksForEntities`).
  `[evidence_level: code_verified, confidence: high, evidence_source: SemanticChunker+Boundaries.swift:500, SemanticChunker+Extraction.swift:108-186,
  DocumentProcessor+StructuredParsing.swift:606-618, DocumentProcessor+StructureChunks.swift:176, 206, 234, 265, 301, 334, DocumentProcessor+Import.swift:618-624, RAGService+Import.swift:1234-1243,
  EntityIndexService.swift:92-145, and a search of the source for callers]`

- **2026-10-20, §2.8, object detection.**

  *(Note 2026-10-20: superseded. The camera became reachable in Debug builds on 2026-09-11 and was kept to
  them on 2026-09-13. From 5.7 this service compiles only in Debug builds as well, because its one caller,
  `DocumentCaptureView`, does, so a Release build carries none of it. Removed 2026-11-06: `DocumentCaptureView` was deleted as unused, so `LiveObjectDetectionService` now has no caller; it stays in the source behind `#if DEBUG`. `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rn "LiveObjectDetectionService" OpenIntelligence (its definition and a comment in ChatScreen+Body.swift:252 only), LiveObjectDetectionService.swift:12, DocumentCaptureView.swift@b914298b:488]`)*

- **2026-10-20, §3, the sizes.**

  - Raw text is chunked using [SemanticChunker.swift](../../OpenIntelligence/Services/Document/Chunking/SemanticChunker.swift). It runs adaptive windows (default size $\le 310$ words) with an overlap counted in words (from 5.7 the word tokenizer's words, as the cap on a window's size, `maxSize`, is; the window's target size is counted in runs of text between spaces, as the overlap was through 5.6; corrected 2026-10-17). A passage that reaches the end of the text ends the cut; through 5.6, and in 5.7 until 2026-10-17, the loop stepped back for the overlap there too and cut it again as a last passage lying wholly inside the one before. `[evidence_level: code_verified, confidence: high, evidence_source: SemanticChunker.swift advancePosition, which steps back `overlap` words from the end of a chunk; corrected 2026-10-09, this line said "character overlap"]`

  **The sizes, corrected 2026-10-20 against the working tree.** 310 words is the ceiling, not the size a passage aims for. `processDocument` gives the chunker four numbers. The target is the library's window or the file type's preset, at most 260 words (`maxTargetSize`). A passage is at most 310 words (`safeMaxSize`). The overlap is at most 50 words (`maxOverlap`). The minimum is `max(preset, 60)` words: 80 for PDFs, text, images and CSV, 100 for Office files and recordings, and 60 for code and JSON, lowered to 60 by a dense-precision plan and raised to 100 by an elastic one. The pre-scan's plan (280 to 420 words, 50 to 70 of overlap) is at or above the clamp. The pre-scan saves a plan before each import of a PDF or of a file that reads as UTF-8 text, and the plan stays on the library for the imports it cannot preview, so once a library has one, every import into it is cut at a 260-word target with a 50-word overlap. A text shorter than the minimum becomes one passage, and a passage under 15 words is merged into the one before it, which can take that one past 310 words before the token split (§3, Token Limit Enforcement). `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+Import.swift:403-428, SemanticChunker+Chunking.swift:62-141, 180-201, 263-266, 528-566, AdaptiveEmbeddingOptimizer.swift:288-338, RAGService+Import.swift:618-648, RAGService+SelfTuning.swift:77-108]`

- **2026-10-20, §3, the end of a passage.**

  **A passage ends at the end of a word, corrected 2026-10-20 for 5.7.** The end of a passage is put at the nearest sentence end within 100 characters of its target (`findNearestSentenceEnd`), found with `NLTokenizer` over that window. The tokenizer cannot see past the window, so its last sentence always "ended" at the window's edge, and where no sentence ended inside the window, in a run-on line, a list, code or JSON records, that edge was chosen and the passage ended inside a word. The window's edge now counts only where a sentence really ends (`SemanticChunker.canEndSentence`: the text's end, a line break, or a sentence's end mark with a space after it), the mirror of what 2026-10-17 did for passage starts (`canStartSentence`); with no sentence end near, the end moves to the nearest space within 100 characters (`snappedToWordBoundary`). The window kept as a passage's parent (`buildParentContent`) takes the same fallback at both edges, where it took the raw offset. A passage over the word cap (`maxSize`) was trimmed at its last tokenizer word, which in text with few spaces lies inside a run such as a JSON record; the trim steps back to the last space when one is within 200 characters, inside an ASCII run only. New imports only: the chunker's recipe in the embedding fingerprint has no version term, so libraries already built are not flagged. `[evidence_level: test_verified (SemanticChunkerTests: testNoPassageEndsInsideAWord on a run-on line and on JSON records, testWhereASentenceCanEnd, testSnappingToAWordBoundary), confidence: high for text with spaces; a token longer than 100 characters is still cut where it is, evidence_source: SemanticChunker.swift findNearestSentenceEnd, canEndSentence, snappedToWordBoundary, buildParentContent]`

- **2026-10-20, §3, tables.**

  - **Corrected 2026-10-20 against the working tree:** a table is one passage only up to 380 words (`maxAtomicWords`). A larger table is split by its rows, the header row repeated in each part, and each part marked `[Part N]`. Every table also gets a second passage, a summary of the table written by the code (`tableSemantic`), and some tables one passage per row as well. A figure is held to the same 380 words. A structured list is not kept whole: each of its items becomes a passage of its own, and a list the parser did not mark atomic is cut with the prose around it. The 430-token split below can still cut any of these. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+StructureChunks.swift:57-61, 140-274 (tables), 277-308 (list items), 310-366 (figures), 90-96 (other lists), 515-706 (row split, header kept)]`

- **2026-10-20, §3, the token limit.**

  - Before indexing, `DocumentProcessor.enforceTokenLimitOnChunks` counts each chunk with the embedding model's own tokenizer (`embeddingTokenizer`, loaded by `AutoTokenizer.from(directory:)` from the `swift-tokenizers` package) and splits any chunk over `safeTokenLimit`: 430 tokens, the model's 510-token limit less 80 reserved for the contextual prefix. Without the tokenizer it estimates 3 characters per token. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor.swift:473, 543, DocumentProcessor+TokenLimits.swift:29-36, 48-57; corrected 2026-09-28, the line named BertTokenizer, which left the code on 2026-07-01 in 8bc68d3]` *(Re-read 2026-10-20 in the working tree, unchanged in substance: the limits are at DocumentProcessor+TokenLimits.swift:29-36, `enforceTokenLimitOnChunks` at DocumentProcessor+TokenLimits.swift:79-143 runs at DocumentProcessor+Import.swift:580, after the cut and before the embedder, and a passage over 430 is cut into `[Part N]` parts of at most 420 tokens at DocumentProcessor+TokenLimits.swift:208-230.)* `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+Import.swift:580, DocumentProcessor+TokenLimits.swift:29-36, DocumentProcessor+TokenLimits.swift:79-143, DocumentProcessor+TokenLimits.swift:208-230, read 2026-10-20]`

- **2026-10-20, §4, the two indexes.**

  *Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):*

  - **The keyword store is written twice, the first time before the chunks exist.** The whole cleaned document goes into the `documents` table before the text is cut, with one row per page in `document_pages` for a multi-page PDF or a batch of a large one. A single-page PDF and every other file get no page rows, a file imported in pieces stores its whole text once at the end, and an XML file over 50 MB stores the joined text of its passages. One row per passage goes into `chunks` after the vectors are stored (§1, "The order the code runs", steps 8, 9 and 17). All three are FTS5 tables with `tokenize='porter unicode61'`, so words are stemmed and case-folded ("running" matches "run"), not matched exactly. They are in one file, `fulltext.sqlite`, and the libraries share them through a `container_id` column (the file's header comment, "separate tables per container", is out of date).
  - **BM25 weights section titles and section paths, not entity tags.** `chunks` indexes `section_title`, `section_path` and `content`, and a search weights them 10, 5 and 1. There is no entity column.
  - **The vectors are passage vectors**, one per passage: 384 numbers from MiniLM-L6-v2, or 512 from `NLEmbedding` when it stands in, each computed over the `"[file name] [section]"` prefix and the passage together. A question is embedded with the same model when it is asked.
  - **The vector store is one flat file per library, searched by brute force.** The vectors are kept in arrival order (`storeBatch` appends them to buffers in memory), and each save (`persist()`) rewrites the library's `_vectors.bin` (raw Float32), `_norms.bin` and `_meta.json` whole, each to a temporary file moved into place, vectors first. There is no index, no quantisation, no clustering and no grouping by topic. A search computes the cosine similarity of the question with every vector in the library, with Metal on the GPU from 1,000 vectors when the device allows it and with vDSP on the CPU otherwise, then sorts out the top K. It is not an HNSW index: VecturaKit is not a dependency, so the `vecturaHNSW` store kind falls back to this store, and the "HNSW index" in `HybridSearchService`'s comments (lines 10 and 1198) describes nothing in the build.
  - **A stand-in embedder clears the library.** When the library's provider can't be loaded at import and another provider stands in, the library is switched to the stand-in and its vectors are cleared before the import goes on (§1, step 4).

  `[evidence_level: code_verified, confidence: high, evidence_source: SQLiteFullTextService.swift:15, 87-94, 191-196, 242-255, 321-328, SQLiteFullTextService+Chunks.swift:714-735, DocumentProcessor+Import.swift:133-143, 337-365, RAGService+TextStreaming.swift:320-321, BNNSVectorDatabase.swift:26-41, 1036-1091, 1104-1201, VectorStoreRouter.swift:154-172, Package.resolved and project.pbxproj, which name no VecturaKit, RAGService+Import.swift:497-545, 1205-1209]`

- **2026-10-20, §5, a PDF's own vocabulary.**

  During PDF ingestion that knowledge is already available. Phase 1.5 of
  `extractTextFromPDFWithPages` already joins the first 50 pages of PDFKit text to mine
  document-specific vocabulary; phase 1.6 now runs `LanguageDetectionService.analyzeDocument` over
  that same string, once per document, and `OCRConfiguration.narrowedRecognitionLanguages(matching:)`
  turns the result into a subset of the curated list. `configureRequest` takes it as an optional
  `languages:` parameter and disables `automaticallyDetectsLanguage` when it is present.

  *Corrected 2026-10-20 against the working tree:* the language detection was moved to the live path
  (`detectDocumentRecognitionLanguagesIfNeeded`, called at the top of `extractStructuredPDFContent`), and the
  vocabulary mining was not. It is still only in `extractTextFromPDFWithPages` (DocumentProcessor+PDFText.swift:609), which has two callers: the
  branch for systems before 26 (DocumentProcessor+StructuredParsing.swift:54), which no supported OS takes (the deployment target is iOS and macOS 26.0),
  and the PDF case of `extractTextWithPageInfo` (DocumentProcessor+TextExtraction.swift:54). No caller hands that function a PDF: `processDocument` sends
  PDFs to `extractStructuredPDFContent` and only other files to it (DocumentProcessor+Import.swift:211-232), and `processDocumentWithVisualUnderstanding`
  uses it only for other files (DocumentProcessor+ImagesAndOCR.swift:280-283) and has no caller of its own. So on every supported device a PDF's Vision
  requests get the universal custom words (`OCRConfiguration.universalCustomWords`, set at the start of
  `processDocument`) and none of the document's own. `[evidence_level: code_verified, confidence: high,
  evidence_source: DocumentProcessor+Import.swift:73, 211-232, DocumentProcessor+TextExtraction.swift:54, DocumentProcessor+PDFText.swift:384-399, DocumentProcessor+PDFText.swift:609, DocumentProcessor+StructuredParsing.swift:32-55, DocumentProcessor+StructuredParsing.swift:105, DocumentProcessor+StructuredParsing.swift:503, DocumentProcessor+ImagesAndOCR.swift:280-283, a
  grep of the source for callers of extractTextWithPageInfo, extractTextFromPDFWithPages and
  processDocumentWithVisualUnderstanding, project.pbxproj deployment targets]`

- **2026-10-20, §6, the pre-scan.**

  *Corrected 2026-10-20 against the working tree:* the plan's window and overlap never change what the chunker gets. The windows the plan can name are 280 (code), 300 (structured text), 320 (maths), 380 (several languages) and 300 to 420 (prose), with 50 to 70 words of overlap, and `processDocument` clamps every request to a target of at most 260 words and an overlap of at most 50. So the "300 word window" in step 3 is cut at 260, and a library the pre-scan has planned is cut at 260 and 50 whatever its documents hold. What does reach the chunker is the plan's strategy: dense precision lowers the minimum passage to 60 words, elastic raises it to 100, and both turn on topic detection, which the code preset has off (§3, "The sizes"). The preview is read only from a PDF's first 10 pages or from a file that opens as UTF-8 text, so an image, an Office file or a recording gets no plan of its own. `[evidence_level: code_verified, confidence: high, evidence_source: AdaptiveEmbeddingOptimizer.swift:288-338, RAGService+Import.swift:618-648, RAGService+SelfTuning.swift:77-108, DocumentProcessor+Import.swift:403-428, SemanticChunker+Chunking.swift:180-201]`

- **2026-10-20, §6, changes without a rebuild.**

  - *Corrected 2026-10-20 against the working tree:* "instantly and silently" holds for a chunk size the app sets and not for one the person sets. The library's embedding fingerprint counts the chunking directive only when its source is `.manual` (`EmbeddingFingerprint.chunkerRecipe`). So the pre-scan and the self-tuner change a library's chunking without any rebuild, and a chunk size chosen in Library Settings changes the fingerprint: at the library's next question it is marked as needing a rebuild (`librariesNeedingIndexRebuild`), which the app offers and does not run on its own. The rule is from 5.6. Through 5.5 every directive counted, the app's own included, and a fingerprint stored then is re-recorded without a flag when the app's tuning was the only difference. Separately, one provider change is made by the app on its own: when the library's embedder can't be loaded at import and a stand-in is used, the library is switched to the stand-in and its vectors are cleared before the import goes on (§1, step 4). Whether the empty-index repair (§5, "Authoritative Queue Dismissal & Automatic Repair") then re-embeds the library's other documents was not traced. `[evidence_level: code_verified, confidence: high, evidence_source: EmbeddingFingerprint.swift:35-52, RAGService+Storage.swift:1263-1336, RAGService+Import.swift:497-545]`

- **2026-10-19, §1.5, drops.**

  **Drops are filtered before staging.** Directories are excluded, because the pipeline has no concept
  of a folder document and `copyItem` would copy one wholesale. Quota is checked before any copy, so a
  drop that would exceed the document limit raises the paywall instead of half-importing.
  `[evidence_level: code_verified, confidence: exact]`

  Corrected 2026-10-19: the first sentence describes 5.6, and the second says more than the code does. From 5.7 a dropped folder is opened, and the files inside
  it that the app imports come in, through its subfolders, at most `folderFileRoom` of them (the plan's room
  left, never more than 500); loose files are all staged (`ImportedFileStaging.copyIntoWorkspaceExpandingFolders`).
  The plan check before any copy is `canAddDocument(currentCount:)` with the count of every document in the
  app, so it raises the paywall when the plan's document limit is already reached, not when a drop would take
  the count past it, and never on a plan with unlimited documents.
  `[evidence_level: code_verified, confidence: high, evidence_source: DocumentLibraryView.swift handleDroppedFiles, folderFileRoom; DocumentPicker.swift copyIntoWorkspaceExpandingFolders; EntitlementStore.swift canAddDocument]`
  What happens to the files of a drop larger than the room left, after staging, was not read for this note.
  `[evidence_level: unverified, confidence: low, evidence_source: enqueueDocumentIngestion and the import queue not read on 2026-10-19]`

- **2026-10-19, §3, a structured passage's parent.**

  - **A structured passage's parent is its section's title, corrected 2026-10-19 for 5.7.** A prose passage stores the window around it as `parentContent`; a table, list or key-value passage stores its section's title there (`DocumentProcessor`, `parentText: currentSectionTitle`), a label rather than a window. Readers that took `parentContent ?? content` read such a passage as its title alone, so a table's rows never reached the model or the checks. Readers use `DocumentChunk.contextText` from 5.7, which keeps the parent only when it holds the passage; what is stored is unchanged. In the 60-page test PDF's library 238 of 520 passages were of this kind. See `Docs/RETRIEVAL_PIPELINE.md`, "A table's passage is read as its rows". `[evidence_level: measured (store metadata, iOS 27.0 Simulator, 2026-10-19), code_verified, confidence: high, evidence_source: DocumentProcessor.swift, DocumentChunk.swift]`

- **2026-10-19, §5, the library's embedding fingerprint.**

  **The library's embedding fingerprint, corrected 2026-10-19.** When this import, or a PDF over 10 MB streamed in batches (`importLargePDFStreamed`), fills a library from empty, it records the library's embedding fingerprint at the end, as the whole-file path does; through the first 5.7 builds only the whole-file path did, and the library's first question flagged it for a rebuild it did not need. The check is that the store holds exactly the passages the import wrote. `[evidence_level: code_verified, measured (iOS 27.0 Simulator trace, 2026-10-19), confidence: high, evidence_source: RAGService+Streaming.swift, RAGService+TextStreaming.swift]`

- **2026-10-17, §5, the overlap in text with few spaces.**

  **Not done, and known.** The other whole-piece passes in `processDocument` still run on the main actor, a piece at a time. The vector store rewrites its metadata and vectors whole at every `persist()`, which is once a piece, and holds every chunk's text in memory, so the app's memory still grows with what a library holds; what no longer happens is the whole file being held at once. The kept text is read whole when it is stored at the end. The text chunker counts a passage's size in tokenizer words and its overlap in space-separated words, so on text with few spaces (JSON, code) consecutive passages overlap far more than the configured figure; that is what made the 88.50 MB file project to about 88,000 chunks as plain text, and it is not changed here. *(2026-10-17: changed, and the sentence above corrected: only the cap on a passage's size, `maxSize`, is counted in tokenizer words; its target size is counted in runs between spaces. `advancePosition` counts the overlap in the tokenizer's words of the passage alone, so on any text the overlap is the setting, moved back only to a real sentence start within 30 characters (the tokenizer's boundaries inside the window, and the window's first token only where `canStartSentence` finds the start of the text, a line break, or a sentence's end, which after `.`, `!`, `?`, the danda, and the Urdu and Arabic stops needs a space, so "3.14" and "example.com" don't count, and after `。` and the other CJK stops doesn't; the snap used to take its own window's edge for one, which started a passage mid-word); `SemanticChunkerTests.testOverlapInTextWithFewSpacesIsTheSetting` measures it on text whose runs between spaces are three words each, where it was 60 or more. A passage's top keywords with the same count are in alphabetical order, and merging a small passage keeps both lists' order (`orderedUnion`), where a dictionary and a set gave an order that changed with every launch, the variation the 2026-10-09 measurement saw without `SWIFT_DETERMINISTIC_HASHING`. Measured the same day with that harness against the chunker before and after (`BenchmarkRuns/2026-10-17-chunker-overlap-and-ties`, Apple M3 Pro): at the app's settings the overlap's median is the setting, where it was 58 to 81 words for a setting of 50 and up to 136 in JSON Lines; on those texts no non-space character is left out, before or after (the cut ends early only on a tail of 64 characters or fewer with no letter or digit); two launches print the same 75 digests, where 45 of 75 differed; and the passages lying wholly inside the one before, 92 of 287 on 150,000 characters of prose and 224 of 463 on 250,000 characters of JSON Lines, are none, once the end of the text ends the cut as the line above says. With a setting the app doesn't use (overlap 8, cap 60) one or two in the middle of the longest texts remain.)*

- **2026-10-14, §5, the page classifier on a Mac.**

  - **The page classifier draws the page on the Mac, changed 2026-10-14 for 5.7.** `PageComplexityAnalyzer.renderPageForAnalysis` returned nil outside UIKit, so on the Mac its Vision pass (images, tables, charts, figures that the text layer does not show) never ran, and a page could be classed simple on the Mac and not on an iPhone. The Mac branch now draws the page into a Core Graphics bitmap at the same 2x scale, without the flip UIKit needs. `[evidence_level: build_verified for the Mac, confidence: medium, evidence_source: PageComplexityAnalyzer.swift renderPageForAnalysis; the same PDF has not been compared on both platforms, which is what closes backlog row 3cb49a74d54f81fbb47cec6d8ed526d8]`

- **2026-10-09, §3, the token split.**

  **A cut passage keeps its own text, corrected 2026-10-09 for 5.7.** `splitOversizedChunkByTokens` split a passage over the limit at every ".", "!", "?" and line break and joined the pieces with ". ". The stored passage then read "$75. 50" for "$75.50" and "Lease. pdf" for "Lease.pdf", every "?" and "!" became ".", and every line break became ". ", in every format. `OversizedChunkSplitter` (`Services/Document/Chunking/OversizedChunkSplitter.swift`) now builds each part from the passage's own lines, cuts a line that is too long at its sentence ends with `AnswerSentenceSplitter`, a sentence that is still too long between words, and a run with no space that is too long by itself (Chinese or Japanese prose, a base64 block) by characters. The one change to the text is that the whitespace between two sentences of a line that had to be cut becomes one space. Parts are still marked `[Part N]`. A document imported before this keeps its stored text until it is imported again. `[evidence_level: test_verified, confidence: high, evidence_source: OversizedChunkSplitterTests on an iOS 27.0 simulator, 2026-10-09; DocumentProcessor.swift splitOversizedChunkByTokens]` How often a chunk exceeds the limit in real documents has not been counted.

- **2026-09-11, §2.7, entities.**

  ## 2.7 Entity detection: Vision already did the work, and it was discarded

  *Corrected 2026-09-11.*

  `RecognizeDocumentsRequest` runs data detection during the same pass that produces the transcript
  and returns the results on `DocumentObservation.Container.Text.detectedData`, as
  `[DataDetectorMatch]`. Each match carries a `boundingRegion` and a
  `DataDetector.Match.SemanticDetails` value, which is a ten-case enum of **parsed** results.

  `StructuredDocumentParser.extractDetectedData` read none of it. It took the `Text` value, used only
  `.transcript`, and re-derived entities from five hand-written regexes, under a comment saying that
  full integration "requires additional API verification". The results of the work Vision had already
  done were dropped on the floor.

  **What the regexes could and could not see.** They matched email addresses, US-format phone numbers,
  `http(s)` URLs, three currency symbols, and two numeric date shapes. So a European invoice produced
  no amounts, an international phone number produced nothing, and a postal address was invisible.

  **What Apple's detector returns**, verified against `DataDetection.swiftinterface` in the iOS 27 SDK
  on 2026-09-11: `link`, `emailAddress`, `phoneNumber`, `postalAddress` (with street, city, state,
  postal code and region split out), `calendarEvent` (`Date` values plus time zones and an all-day
  flag), `moneyAmount` (`Decimal` plus a `Locale.Currency`), `measurement` (value plus candidate
  dimensions), `flightNumber`, `shipmentTrackingNumber`, and `paymentIdentifier`.

  The difference is not only breadth. Apple returns parsed values rather than matched substrings, so
  an amount arrives as a number and a currency instead of as whatever characters sat between two
  separators. `DetectedEntity` now keeps both: `value` is the normalised form, `rawText` is the text as
  printed on the page, because a reader may later search for either.

  **The regexes are kept, not deleted**, and run only for the entity types Apple returned nothing for.
  `detectedData` is empty whenever the structured parse degraded to plain-text recognition, and that
  is exactly the low-quality scan where one email address may be the only thing on the page worth
  extracting.

  **A limit worth stating.** `extractDetectedData` is called from `parseTable` only, so entities are
  still harvested from **table cells and not from paragraphs**. Most documents are not tables. Closing
  that gap means carrying a page-level entity list through `StructuredPageContent` into
  `DocumentProcessor`'s chunk metadata, which touches several element-construction paths including the
  markdown-table and PDF-text lanes. It is tracked separately rather than bundled in here.

- **2026-09-11, §2.8, object detection.**

  ## 2.8 Object detection: the model it looked for was never in the bundle

  *Corrected 2026-09-11.*

  `YOLODetectionService` was written against Apple's downloadable YOLOv3 CoreML model. `loadModel()`
  searched the resource bundle for `YOLOv3Tiny`, `YOLOv3`, `YOLOv3TinyInt8LUT` and `YOLOv3Int8LUT` as
  `.mlmodelc`. **None of those files exist in this repository and none ever did.** `isModelLoaded` was
  therefore permanently false, the 80-entry COCO class list the service carried was read by no code
  path, and every call fell through to a fallback of `VNClassifyImageRequest` plus
  `VNRecognizeAnimalsRequest`.

  Image classification returns labels with **no spatial extent**. The fallback gave each one
  `CGRect(x: 0, y: 0, width: 1, height: 1)` so it would satisfy the overlay's box-drawing code. A
  feature described as object detection with bounding boxes could, at best, box an animal, and would
  otherwise have drawn five rectangles around the entire frame stacked on one another.

  `LiveObjectDetectionService` replaces it with detectors that ship in the OS and need no download:

  | Request | Returns | Box |
  |---|---|---|
  | `DetectHumanRectanglesRequest` | people, with an upper-body flag | yes |
  | `DetectFaceRectanglesRequest` | faces | yes |
  | `RecognizeAnimalsRequest` | species label | yes |
  | `DetectBarcodesRequest` | decoded payload, symbology | yes |
  | `ClassifyImageRequest` | scene and object labels | **no** |

  Scene labels now carry `isSceneLevel` instead of a fabricated full-frame rectangle, so a caller
  renders them as text. Each detector runs through `VisionOCRThrottle` separately, so one failing does
  not lose the rest of the frame's results. A CoreML detector is still supported through
  `configure(withModelNamed:)` and merges with the built-ins rather than replacing them; nothing
  searches for a model that is not there.

  **This does not make the camera reachable.** `ChatScreen` still passes `onVisionCapture: nil` and
  the presenting `fullScreenCover` is still commented out, so the detector is correct and still
  unreached. That is tracked separately as a product decision, not a defect.

- **2026-08-30, §5, the live OCR request.**

  ### The live OCR request, corrected 2026-08-30

  **The primary OCR path uses `RecognizeDocumentsRequest`, not `VNRecognizeTextRequest`.** An audit on
  2026-08-29 asserted the opposite and was wrong. `extractStructuredPDFContent` routes every OS 26+
  device — which is every shipping device — through `extractWithStructuredParsing` and on to
  `StructuredDocumentParser`, which builds `RecognizeDocumentsRequest` directly and never calls
  `OCRConfiguration.configureRequest`. The older `VNRecognizeTextRequest` survives in six places: the
  text-layer validation sample, camera capture, `LayoutAwareExtractor`, and pre-26 fallbacks.

  Two consequences, both fixed here.

  **The language narrowing added on 2026-08-29 never executed.** It was placed in
  `extractTextFromPDFWithPages`, the pre-26 fallback branch, and it configured `OCRConfiguration`,
  which the live request does not use. Verified against a live trace: `OCR languages narrowed`
  appeared zero times across every capture. Detection is now hoisted into
  `extractStructuredPDFContent` above the version branch, made idempotent, and threaded through
  `parsePageImage(_:pageNumber:customWords:recognitionLanguages:...)` into
  `request.textRecognitionOptions`. `automaticallyDetectLanguage` is now derived —
  `(recognitionLanguages == nil)` — rather than hardcoded `true` beside an explicit thirteen-language
  list, which asserted both halves of a contradiction.

  **`minimumTextHeightFraction` was `0.0` on the live request too**, with the comment "Detect all text
  sizes". It is now `0.004`.

  The value is a fraction of **image height**, so it is invariant to render scale: a 6 pt glyph on a
  792 pt page is 0.0076 of the image whether rasterised at 144 or 432 DPI. One constant is therefore
  safe across every render setting. `0.004` corresponds to roughly **3 pt** text on US Letter and
  **2.4 pt** on A5 — below the smallest legible print in any real document.

  Apple's header for the identically-named property on `VNRecognizeTextRequest` is the primary source
  for what `0.0` costs: "the image gets processed at the highest possible resolution with no
  downscaling. With that the processing time will be the longest and the memory usage the highest."
  The new API's property carries the same name, type and documented meaning.

  `[evidence_level: code_verified, confidence: exact, evidence_source: StructuredDocumentParser.swift RecognizeDocumentsRequest configuration; DocumentProcessor.extractStructuredPDFContent branch; iPhoneOS27.0.sdk VNRecognizeTextRequest.h:77 for the 0.0 semantics; live pipeline_trace.log showing zero narrowing lines before this change]`

  **Direction of caution.** Text below the floor is not recognised at all and no later stage can tell
  it was there. This is a number to lower if it proves wrong, never to raise casually. **No wall-clock
  figure is claimed**; the per-page render timing already logged is what will measure it.

- **2026-08-29, §5, drawing a page on a Mac.**

  ### Zero-Copy CGImage Processing
  - To reduce memory allocations and CPU overhead during structure-aware parsing and OCR fallbacks:
  - Bypasses raw pixel drawing and PNG serialization passes.
  - Converts preprocessed `CIImage` instances directly to raw `CGImage` pointers utilizing `CIContext`.
  - Vision's `RecognizeDocumentsRequest` and `RecognizeTextRequest` perform analysis directly on the raw `CGImage` memory block, accelerating extraction by 30%+ and avoiding OOM memory spikes.

  The zero-copy claim above was true of the iOS branch and false of the macOS one. `renderPDFPageAsImage`
  has always had two implementations, and only the UIKit half did what this section describes.

  **What the macOS branch used to do.** `NSImage(size:)` + `lockFocus()`, then `tiffRepresentation` ->
  `NSBitmapImageRep(data:)` -> `.cgImage`. Two costs, both macOS-only and both invisible in the logs:

  - `lockFocus` is deprecated, and `AppKit/NSImage.h` gives the reason: it "is incompatible with
    resolution-independent drawing". It sizes its backing store from the display's scale factor.
  - `tiffRepresentation` then encoded that whole raster to uncompressed TIFF in memory and
    `NSBitmapImageRep(data:)` decoded it straight back. A full CPU serialize/deserialize round-trip,
    per page. Exactly the "PNG serialization pass" the section above says the pipeline avoids.

  **Measured, not estimated.** A standalone AppKit probe on this host (`NSScreen.main.backingScaleFactor`
  = 2.0) reproducing the old code path at the default `scale = 5.0`:

  | | requested | actual raster | per-page bytes |
  |---|---|---|---|
  | `NSImage.lockFocus` + TIFF | 3060x3960 | **6120x7920** (4.0x the pixels, 16 bits per component) | **370 MB**, encoded then decoded |
  | `CGBitmapContext` (now) | 3060x3960 | 3060x3960 (1.0x) | 46 MB, no serialization |

  Eight times less raster, and roughly 740 MB of per-page memory traffic removed. The wall-clock effect
  on a real document has **not** been measured yet; do that on device before quoting a speedup.

  **What it does now.** A `CGBitmapContext` at explicit pixel dimensions, opaque, drawn into directly
  and read out with `makeImage()`. No oversize, no serialization, and no mutation of
  `NSGraphicsContext.current`, which `lockFocus` touches and which is process-global state shared with
  every concurrent Vision operation. A `CGBitmapContext` has the same bottom-left origin as the
  `lockFocus` context it replaces, so the existing transform and page orientation are unchanged.

  `[evidence_level: measured, confidence: exact, evidence_source: standalone AppKit probe on this host 2026-08-29; DocumentProcessor.swift renderPDFPageAsImage; MacOSX27.0.sdk AppKit/NSImage.h:294; macOS Debug build succeeded 2026-08-29]`

  **Per-page render timing is now logged.** The line reads
  `Rendered PDF page at WxHpx (N DPI) in X.Xms via <backend>, CPU raster[, post-process attached]`.
  Two things about it matter:

  - The old line ended in `[GPU-accelerated]`, which was a **string literal selected by the
    `useGPUForPDFRendering` flag**, not a measurement. The raster is CPU work on both platforms, and
    the Core Image chain that flag selects is lazy, so no GPU work has run when the line is emitted. A
    tester reading `[ANE]` and `[GPU metal]` in the logs while Activity Monitor showed only CPU was
    reading a claim about a setting, and it pointed the investigation away from the real bottleneck.
  - Paired with the existing `Page N: OCR extracted ... (Y.YYs)` line, it splits render cost from OCR
    cost per page, which is the measurement that did not exist when a 210-page PDF took five hours on
    a Mac and nothing in the log said which stage owned the time.

  - **5.8, 2026-11-04:** the hardware HUD hears of the post-process on a Mac as on iPhone. Both branches of
    `renderPDFPageAsImage` now call `HardwareTelemetryState.reportGPUCompute(operation: .imageProcessing)` when a page
    gets the OCR post-process; through 5.7 only the UIKit branch did, so the Mac's HUD showed nothing for it. It marks
    work handed to the Metal-backed context, which runs when the page image is read, not a measurement of the GPU.
    `[evidence_level: code_verified, build_verified, confidence: medium]`

    Measured since on a live trace: rendering costs 12 to 16 ms a page at 360 DPI, so a multi-hour
    ingest is Vision recognition. Look for OCR speed in recognition, not in rasterisation.
    `[evidence_level: doc_claim_only, confidence: medium, evidence_source: Docs/EdgeToEdge/02_File_extraction_and_document_understanding.md:15 and HANDOFF.md at d5cc916; not re-run]`

- **2026-08-29, §5, OCR language narrowing.**

  ### OCR language narrowing, added 2026-08-29

  `OCRConfiguration.recognitionLanguages` carries thirteen languages — including `ja-JP`, `ko-KR`,
  `zh-Hans` and `zh-Hant` — and until now every `VNRecognizeTextRequest` in the codebase received all
  of them, alongside `automaticallyDetectsLanguage = true`.

  **The documented reason to narrow is accuracy, not speed**, and an earlier draft of this section had
  that backwards. Apple's header describes what the flag does:

  > "Language detection will try to automatically identify the script/langauge during the detection and
  > use the appropiate model for recognition and language correction… it will for instance determine if
  > text is latin vs chinese **so you don't have to pick the language model in the first case**. But as
  > the language correction cannot always guarantee the correct detection, it is advisable to set the
  > languages, if you have domain knowledge of what language to expect. The default value is NO."

  Two things follow. Vision was already identifying the script and selecting a model, so "thirteen
  models were being loaded" was never established and should not be claimed. What Apple *does* state is
  that the auto-detection **can be wrong**, and a wrong detection applies language correction against
  the wrong lexicon — which corrupts text rather than merely slowing it down. Setting the languages is
  the documented remedy.

  A speed benefit is likely as well: fewer candidates to correct against, and the per-request script
  detection no longer runs at all. Apple does not quantify it, and neither does this document.

- **2026-08-29, §5, page-level checkpoints.**

  - **Scope, clarified 2026-08-29: this applies only to `importLargePDFStreamed`, which is entered when
    `documentType == .pdf && fileSizeMB > 10` (`RAGService+Import.swift:233`).** Every PDF at or under 10 MB,
    and (until 2026-10-09) every non-PDF of any size, takes the non-streamed path and has no
    checkpoint at all. From 5.7 a text, Markdown or JSON Lines file over 8 MB has checkpoints of
    its own; see "Large text and JSON Lines, imported in pieces" below. Batch
    granularity is 15 pages, so a resume can redo up to 14 pages.

- **2026-08-28, §3.5, what the coverage check compared.**

  ### The metric that was computed and never compared

  `verifyContentCoverage` measured two things and asserted on one. `coverage` is a set intersection of
  unique words and had a `< 90` threshold. `charRatio` — the same comparison by character volume — was
  computed, formatted into the **healthy-path debug line**, and never compared against anything.

  Those two metrics fail differently, and the difference is the whole point. Unique vocabulary
  saturates long before content does: truncate the back half of a real document and nearly every
  distinct three-letter-or-longer word still appears in the front half, so `coverage` stays above 90
  and the function stays silent while half the document is gone. `charRatio` is the number that moves
  in that case, and it was the number with no threshold.

  It now has two bounds. Below 90% means text was dropped between extraction and the finished chunks.
  Above 200% means chunks are duplicating content beyond what overlap explains; configured overlap puts
  a healthy document around 115–125%, so the ceiling has wide margin and still catches the
  duplicate-import shape. Both numbers are reported on every warning whichever bound trips, because
  high word coverage beside low volume is the truncation signature specifically, and is a different
  fault from both being low.

  `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor.verifyContentCoverage before 2026-08-28 — charRatio assigned once, interpolated into one Log.debug, no comparison anywhere in the file]`

- **2026-08-24, §2.6, columns and line order in a PDF page.**

  #### Attribution closed 2026-08-24: the column signal was destroyed before column detection ran

  The damage was upstream of every check meant to catch it, which is why branch 2 above looked like
  the defect and was only a symptom of it.

  Words were grouped into a `SpatialLine` on a **vertical test alone**. `page.string` on a two-column
  PDF emits words row by row across the gutter, so a left-column word and a right-column word at the
  same height arrive adjacent at the same Y and were merged into one line. That line's `xPosition` is
  the **mean** of its words' midpoints, so it lands near the page centre.

  `detectColumnBoundaries` then looks for a gap wider than 10% of the page across those means. Once
  every line sits at the centre there is no gap, so it returns empty, branch 2 sorts by Y, and the
  columns interleave. **Neither a smarter `detectColumnBoundaries` nor the tie-break could have fixed
  this**: both operate on X positions that have already been averaged across the gutter.

  `DocumentProcessor.spatialLineBreak(wordBounds:currentLineBounds:currentLineY:)` now returns
  `.none`, `.verticalGap` or `.horizontalGap`, and a horizontal discontinuity starts a new line: a
  move back to or past the line's own left edge, or a forward jump wider than `1.5 ×` glyph height
  (floored at 8pt), which is a gutter rather than a word space. Scaling by glyph height keeps the
  threshold correct at any page size. Lines then stay inside one column, `xPosition` becomes genuinely
  bimodal, and the existing column grouping and per-column top-to-bottom assembly work as designed
  with no further change.

  It is `nonisolated static` and takes only geometry, so this is the first part of the two-column path
  that can be exercised without ingesting a real journal PDF on a device. Seven cases in
  `DocumentProcessorTests` cover the gutter crossing, the left-margin wrap, ordinary word spacing,
  the next row, both no-line-started guards, and that the threshold scales with type size.

  A page whose words arrive across a gutter now says so, so a genuinely single-column page and a
  two-column page are no longer indistinguishable in a trace.

  Device evidence this closes: a stored chunk read *"…in locomotors are more diverse, consisting of
  Gi-coupled 5-HT, and 5-HTS. tion, reinforcement learning…"* — lines emitted out of order, with
  "locomotion" severed across the join.

  **Withdrawn: the non-English detections are not a scrambling signal.** This document was read as
  non-English on 118 of 552 chunks, and that was proposed here as a free interleaving detector. The
  corrected capture disproves it: with the ordering fixed and every page matching Vision's transcript,
  the distribution barely moved (126 non-English chunks to 123). Inspecting them shows why — they are
  reference-list entries such as *"Weissbourd B, Ren J, DeLoach KE, Guenthner CJ, Miyamichi K"*, which
  are surnames and initials with no function words, and any language recogniser will call those
  Indonesian or Dutch. The signal was reading bibliographies, not damage.
  `[evidence_level: device_log_proven, confidence: exact, evidence_source: PostPostFixAgain.txt, lang distribution before and after the fix]`
  `[evidence_level: code_verified+test_verified, confidence: exact, evidence_source: DocumentProcessor.spatialLineBreak; DocumentProcessorTests, 7 cases; device capture 2026-08-24, not yet device-verified]`

  #### 2026-08-24, same evening: the real defect was line ordering in the Vision path, not columns

  Two paired probes settled this in one device run and corrected two prior diagnoses.

  `DocumentObservation.text.transcript` for page 1 reads *"…dynamics that regulate diverse aspects of
  motivation-related behavior. Dopamine and serotonin transiently modulate moment-to-moment behavior at
  timescales ranging from sub-second to minutes…"* — correct and continuous. **Vision's own reading
  order was never the problem.**

  The text that actually won for that page — `winner=layoutText` on all 8 pages — emitted those same
  lines in the order **2, 1, 4, 3**. Adjacent pairs swapped. Pages 3 and 5 take the PDFKit spatial path,
  carry its `speci c` ligature drops, and read correctly, which localises the defect to
  `LayoutAwareExtractor`.

  `groupBlocksByLine` matched a block to a line with
  `groups.keys.first { abs($0 - block.topY) < lineTolerance }`. `Dictionary.keys` iterates in hash
  order, so a block within tolerance of more than one line joined an **arbitrary** one. The grouping
  therefore depended on Vision's block order and on the per-process hash seed, so the same page could
  group differently between runs. Blocks are now consumed top-to-bottom and matched to the *nearest*
  line from sorted keys.

  **Nothing was read across the gutter and no text was lost.** Every word was present and correctly
  recognised, in the wrong order — which is exactly why it passed a printable-ratio and entropy quality
  gate, and why the repeated non-English detections were a symptom of scrambled word sequences rather
  than of missing text.

  **Correction, same evening.** The paragraph above attributed this to `groupBlocksByLine`'s
  `Dictionary.keys.first` lookup. That is a real defect and it was **not** the cause: the capture after
  fixing it was byte-identical, `layoutTextChars=5717` before and after, with the same transposition.

  The cause is one level up, in `buildReadingOrderText`:

  ```swift
  if abs(lhs.topY - rhs.topY) > 0.02 { return lhs.topY > rhs.topY }
  return lhs.minX < rhs.minX
  ```

  **The threshold is larger than the quantity it compares.** A journal page carries roughly 55 lines,
  so consecutive lines sit about 0.015 apart in normalised coordinates — under 0.02. The vertical test
  therefore never fired between neighbouring lines, and `minX` decided their order: body text sorted by
  left edge, so an indented or hyphenated line jumps ahead of the line above it.

  **And it is not a strict weak ordering.** Lines at 0.500, 0.485 and 0.470 make both inner pairs
  compare equal while the outer pair compares ordered. `sorted(by:)` is documented as producing an
  unspecified result when given such a predicate, which is why the output was scrambled rather than
  merely imprecise.

  `readingOrderPrecedes(lhsTopY:lhsMinX:rhsTopY:rhsMinX:)` replaces it: strictly by position down the
  page, left edge only for an exact tie. No epsilon is required, because `groupBlocksByLine` has
  already collapsed a physical line into one element using a tolerance derived from real glyph height.
  Applied to all three call sites in the file rather than the one that was proven, and the same
  non-transitive shape in `detectAndSeparateTables` is now row-bucket quantisation, which keeps its
  legitimate row-then-left-to-right intent while being transitive. Three unit tests pin the ordering,
  the transitivity, and that the left edge never overrides a real vertical difference.

  **Device-verified 2026-08-24.** After the comparator fix, all eight pages' stored text matches
  Vision's transcript order. Page 1 now reads *"dynamics that regulate diverse aspects of
  motivation-related / behavior. Dopamine and serotonin transiently modulate / moment-to-moment
  behavior at timescales ranging from / sub-second to minutes…"* against the previous *2, 1, 4, 3*.
  `layoutTextChars` is unchanged at 5,717, confirming the text was only ever misordered and never lost.
  The paired probes were removed once they had done their job; the three comparator unit tests replace
  them, and unlike a log line they fail against the old predicate.

  Correcting the entry above it: the `952d85f` note described this as gutter interleaving. It is not.
  That commit stands on its own — `extractTextWithSpatialOrdering` genuinely did merge across a gutter
  and now has 7 tests where it had none — but that path handles 2 of 8 pages here and found nothing to
  correct on either, and the language-detection distribution was byte-identical before and after it.
  `[evidence_level: device_log_proven+build_verified+test_verified, confidence: exact, evidence_source: PostFix.txt TRANSCRIPT PROBE vs PAGE TEXT PROBE across all 8 pages]`

- **2026-08-21, §2.6, iWork files.**

  ### iWork extraction does not work for any document current iWork produces

  Not a regression; it has never worked, and the reason is structural rather than a parsing bug. `extractTextFromIWorkDocument`:

  1. inspects **directories only**, so a single-file `.pages` — what Pages on iOS always writes — never reaches a content read at all;
  2. for the package form, looks for members with extension `xml` or `txt`, while modern iWork stores content as compressed protobuf in `Index/*.iwa`.

  Both paths end at `throw DocumentProcessingError.iWorkExtractionFailed`. That is the acceptable half of the answer: it fails loudly, so nothing is indexed as a silent empty. Two tests pin both shapes so that cannot quietly change. `[evidence_level: code_verified+test_verified, confidence: exact]`

  **2026-08-21: the outward claims now match this, and the escape hatches were checked before removing
  them.** Five user-facing places still advertised iWork support (`README.md`, the App Store
  description, `Docs/ai/PROJECT.md`, the picker caption, and the error string, which called support
  "limited" when it is zero). Per the claim-audit rule the removal was evidenced in both directions,
  not just by absence:

  - The iOS 27 SDK on this machine exposes **no** iWork text-extraction API. Swept
    `iPhoneOS.sdk/System/Library/Frameworks` for iWork/`iwa` symbols and for Apple-declared
    `com.apple.iwork.*` type identifiers with a route to content. Nothing.
  - The obvious workaround is closed as well. Rendering the file with QuickLook and running the
    existing Vision OCR over it reaches **page 1 and no further**: `QLThumbnailGenerator` takes no
    page index, and `QLPreviewController` is UI-only.

  So implementing this genuinely means parsing Apple's undocumented `.iwa` protobuf, and
  `ZIPArchive` being file-scoped private means a new reader cannot even see the unzip helper without
  an access-level change. **The formats stay in the picker on purpose** so the failure is reachable
  and explained; removing them re-creates the defect `CHANGELOG.md:162` already fixed (that line is now `Docs/Archive/CHANGELOG_2.0_to_5.2.md:48`).
  `[evidence_level: code_verified+sdk_verified, confidence: exact]`

- **2026-08-09, §2.5, coverage of the four defects.**

  ## 2.5 Failure modes fixed on 2026-08-08

  Four defects that produced *silent* degradation, meaning ingestion reported success while the content was already damaged. Recorded because each was invisible to the benchmark and each was found by reading code rather than by a failing test.

  **Coverage, corrected 2026-08-09.** All four are now exercised by automated tests in `OpenIntelligenceTests/Services/Document/Processing/`. See §2.6.

  The warning this section used to carry is worth keeping in its original terms, because it is the reason §2.6 exists: the evaluation corpus was 25 markdown files against 20 advertised formats, so none of the above was exercised by any automated run. A table-chunking change on 2026-08-08 destroyed 70% of retrieved table text while the benchmark reported an unchanged 16/20; it was caught only by a human noticing character counts in the running app. `[evidence_level: measured, confidence: exact, evidence_source: BenchmarkRuns/20260808-retrieval-stages]`

- **2026-08-08, §2, images and the camera.**

  ### Image Ingestion *(corrected 2026-08-08)*
  - Standalone images (png/jpg/jpeg/heic/tiff/gif) run through `StructuredDocumentParser.parsePageImage` first, the same `RecognizeDocumentsRequest` path PDFs use, and its output is prepended to the classification and AI description from `ImageUnderstandingService`. A failure falls back to the previous behaviour, so this adds structure and never removes it.
  - **Until 2026-08-08 this path never saw the structured parser.** It used `VNRecognizeTextRequest`, which returns text lines in reading order and cannot express that a value belongs to a row and a column, so the same table gave cell structure inside a PDF and flat lines when photographed. `[evidence_level: code_verified, confidence: exact]`
  - **From 2026-08-08 to 5.7 that structure was stored as Swift's description of it.** The image path joined the parsed elements with `StructuredPageContent.plainText(of:)`, written for the coverage check, which returned `String(describing:)` for a table, a list or a figure, so a photographed receipt stored "table(OpenIntelligence.TableData(pageNumber: 1, rows: ..." in its text and passages. From 5.7 it returns `textForEmbedding`: a table's `textRepresentation` (rows, cells and a Markdown table, the text a PDF's table gets, though a photo's is cut into passages with the rest of its text where a PDF's table is a passage of its own), a list's items, a figure's description. A photo imported before 5.7 keeps its text until it is imported again. `[evidence_level: measured (the household receipt's passages in the iOS 27.0 Simulator, 2026-10-20), code_verified, test_verified (StructuredPageContentTests; full suite in the iOS 27.0 Simulator on 2026-10-20: 1,300 tests, 6 skipped, 0 failures), confidence: high]`

  - Document captures run `RecognizeDocumentsRequest` and prefer its structured output. Non-document captures skip it, since a photo of a pet or a landscape has no document structure to find. Failure or an empty parse leaves the flat OCR text untouched.
  - **This path carried both defects.** `CameraManager.analyzeCapture` sorted its OCR observations into reading order and then joined them with a space, discarding every boundary that sort had just established, and it never reached the structured parser at all. Photographing a spec sheet produced flat text while importing the same page as a PDF produced cell structure. `[evidence_level: code_verified, confidence: exact]`
