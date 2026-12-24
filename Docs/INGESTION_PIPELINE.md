# Ingestion Pipeline — source-verified at v4.6; shipped versions in `Docs/SHIPPED_VERSION.json`

> **Read this file by section, never whole** (about 65 KB when this line was written, about 171 KB on 2026-10-20): `grep -n '^## ' Docs/INGESTION_PIPELINE.md`, then the section a task touches.

> **Documentation status:** Source-verified on 2026-07-15 against v4.6. **Not re-verified since.** `Docs/SHIPPED_VERSION.json` is the per-platform record of which version is live and which is in review; read it there, because a version number hardcoded in this header went stale with each release. Corrected 2026-09-01, having said 4.9 since July; 5.1 recorded 2026-09-02, 5.2 recorded 2026-09-11, 5.3 recorded 2026-09-20. Private Cloud Compute shipped in 5.2 on 2026-09-10 and is live on both platforms, and it still does not change ingestion: indexed content remains local until a later query explicitly selects and consents to a minimized PCC synthesis envelope.
> **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress).** These parts were read again in the code and corrected where they disagreed with it. §1: the two indexes are not written "in parallel", the diagram is redrawn in the order the code runs, and a new list, "The order the code runs", gives the steps of a whole-file import with their lines, and the exits for very large files. §2: the PDF lane, and what a photo's passages hold. §2.7: which passages carry entities, and the entity index that nothing fills. §3: the passage sizes, tables and lists, and the token split's current lines. §4: the keyword store's columns and weights, the vector store's format and search, and what a stand-in embedder does to a library. §5: the custom words a PDF's Vision requests get ("OCR language narrowing"), and in "Saved first, improved after" the document overview's limits and where it is stored, and what the streamed paths skip. §6: what the pre-scan's plan reaches, and when a chunk size asks for a rebuild. Everything else is as it was. Line numbers in these notes are that tree's and will move: `RAGService.swift` grew 50 lines during the pass, and its lines were re-pinned to the file as it stood at 22:27 PDT.
> **Known drift as of 2026-08-05** — in the changelog under 4.9 (now `Docs/Archive/CHANGELOG_2.0_to_5.2.md`) but not yet described below: all five workspace metadata writes are now atomic read-modify-writes through `coordinatedMergeData(at:transform:)`, closing the race where an ingestion completing mid-sync-pass left a fully intact document on disk with no metadata row pointing at it. `WorkspaceSyncService` also no longer deletes an index for a library that still has documents.
> **Source of truth:** The code. The codebase audit this line cited, in `Docs/AUDIT/`, is not in the repository (`Docs/AUDIT/` is gitignored). For history, see `Docs/Archive/CHANGELOG_2.0_to_5.2.md` 4.8–4.9 for ingestion and sync (moved out of `CHANGELOG.md` on 2026-09-24).
> **Scope:** Describes shipped behavior unless explicitly labeled experimental, developer-only, or scaffolded.
> **The embedder, corrected 2026-12-24:** since 5.8 the bundled embedder is IBM's `granite-embedding-small-english-r2`, through Core ML on every platform. Where a section below says MiniLM, a Core AI copy or a WordPiece tokenizer without a date, it describes 5.7 and earlier (the 5.8 note in section 4 has the detail).

This document describes the design and implementation of the import-time document ingestion pipeline, as audited at v4.6 and corrected in place since. Dated section notes carry the later changes. The tree carries work for the release being prepared as well as what shipped; `Docs/SHIPPED_VERSION.json` records what is live.

---

## 1. Overview
The ingestion pipeline converts raw files (PDFs, images, text documents) into searchable text segments with semantic metadata, storing them in parallel lexical and vector indexes. 

*Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):* the two indexes are not written in parallel. The keyword store (SQLite FTS5) gets the whole document before the text is cut, with one row per page for a multi-page PDF or a batch of a large one, and then one row per passage after the vectors are stored. A single-page PDF and every other file get no page rows, a file imported in pieces stores its whole text once at the end, and an XML file over 50 MB stores the joined text of its passages. The diagram was redrawn to the order the code runs, and "The order the code runs", after it, gives the steps with their lines. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+Import.swift:133-143 (large XML), 285-365 (first write, page rows only for numbered text at :337, before chunking at :396), RAGService+Import.swift:339 (vectors), 1159-1210 (passage rows), RAGService+TextStreaming.swift:316-321]`

```mermaid
flowchart TD
    QLOAD[Load coordinated ingestion queue] --> QMERGE[Merge deletion-wins tombstones]
    QMERGE --> QRESTORE[Read ingestion_state.json: report pages already indexed]
    QRESTORE --> QDECIDE{Interrupted work remains?}
    QDECIDE -- Continue --> A
    QDECIDE -- Stop or Discard --> QTOMB[Persist tombstone and suppress automatic repair]
    EMPTY[Metadata exists but vector index is empty] --> SINGLE[Sequential single-flight repair queue]
    SINGLE --> SUPPRESSED{Library repair suppressed?}
    SUPPRESSED -- Yes --> WAIT[Wait for explicit import or manual rebuild]
    SUPPRESSED -- No --> A
    A[Import File] --> COPY[Copied into the workspace and queued, one item per file]
    COPY --> SERIAL[Serial loop: one file at a time, 120 s lease]
    SERIAL --> DUP{Same file already in this library, by SHA-256 or stored path?}
    DUP -- Yes --> SKIPDUP[Skipped: Already imported]
    DUP -- No --> QUOTA{Plan has room?}
    QUOTA -- No --> QERR[Document quota error]
    QUOTA -- Yes --> EMB[The library's embedder. A stand-in provider clears the library's vectors]
    EMB --> PRESCAN[Pre-scan: first 10 pages or 10,000 characters, chunk plan saved on the library]
    PRESCAN --> B{File type and size}
    B -- PDF over 10 MB --> STREAM[Batched Streaming Ingestion]
    B -- Text, Markdown or JSON Lines over 8 MB --> TPIECES[Import in pieces of whole lines]
    B -- Not XML, not read in page ranges, over 500 MB --> TOOBIG[Refused: fileTooLarge]
    B -- XML over 50 MB --> XMLSAX[Streaming SAX parse: its own passages, their joined text to FTS5, no page rows]
    XMLSAX --> SPOT1
    B -- PDF up to 10 MB --> PRIME[Narrow the OCR languages from the first 50 pages of text layer. Custom words: the universal list]
    PRIME --> PHASE1{Phase -1: one sample page read by OCR. Jaccard under 0.15, or numbers that fail the SHX check?}
    PHASE1 -- Yes, every page --> E
    PHASE1 -- No --> HYB[Document level: hybrid mode if over 60% of 5 sampled pages hold good text, else OCR mode]
    HYB --> C{Per page: marked for OCR, a scan under text, a hard page, a text layer without word spaces, or a run of glyphs with no Unicode map?}
    C -- No --> D[PDFKit text layer, read by word position, lost ligatures restored, unmapped glyphs removed, text drawn twice collapsed]
    C -- Yes --> E[Vision RecognizeDocumentsRequest at 360 or 432 DPI, RecognizeTextRequest fallback]
    E -- Good text layer --> TLT[Cells and paragraphs read from the text layer; tables from word positions where Vision's hold a fragment]
    TLT --> COV[Coverage pass: words no element's text holds become passages; elements in page order]
    COV --> G
    E -- Hybrid mode only --> LAE[LayoutAwareExtractor: columns; on a page with no table its text replaces Vision's paragraphs and figures, and the coverage pass output with them]
    LAE --> G
    B -- Text/Markdown --> F[Direct Text Read]
    B -- Image --> IMG[Structured parse, labels, OCR, codes, a description the model writes]
    B -- CSV --> CSVL[RFC 4180 parse to pipe rows]
    B -- JSON / JSON Lines --> JSONR[Parse records to field: value lines]
    B -- Office XML --> OFF[ZIP + XML: docx/xlsx/pptx. Legacy doc/xls/ppt throw]
    B -- iWork --> IWORK[Always throws; see 2.6]
    B -- Audio/Video --> AV[On-device transcription, up to 2 hours]
    D --> G[Normalizer & OCR Repair]
    E --> G
    F --> G
    IMG --> G
    CSVL --> G
    JSONR --> G
    OFF --> G
    AV --> G
    G --> J1[SQLite FTS5, first write: the whole document, with page rows for a multi-page PDF]
    J1 --> H[Semantic / Structure-aware Chunking: target 260, at most 310, overlap 50 words, metadata per passage]
    J1 -- JSON records --> HREC[One passage per record]
    HREC --> I
    H --> I[Token Boundary Enforcer: split above 430 tokens]
    I --> DETECT[Data detector over the whole text, for the vocabulary. Entity index never filled]
    DETECT --> SPOT1[Gazetteer terms and a Spotlight entry for the document]
    SPOT1 --> K[Embedding Generation - Core ML or Core AI, with a file name and section prefix]
    PROFILE[GPU Execution Profile] --> E
    PROFILE --> K
    K --> L[BNNS Vector Storage: one flat Float32 file per library, in arrival order, rewritten whole at each save]
    L --> SPOT2[A Spotlight entry per passage]
    SPOT2 --> J[SQLite FTS5, second write: one row per passage]
    J --> VOCAB[Library vocabulary, then the vector store is saved again]
    VOCAB --> LISTED[Document listed and saved: searchable from here]
    LISTED --> ENRICH[One overview passage, content tags, suggested questions. Wait while in the background]
    J --> LOCAL[Local Search Index Boundary]
    L --> LOCAL
    
    STREAM --> STATE[Load ingestion_state.json & stable doc ID]
    STATE --> S1[Process Batch of 15 Pages]
    S1 --> SKIP{Already completed?}
    SKIP -- Yes --> NEXT_BATCH{More Pages?}
    SKIP -- No --> S2[Extract Chunks: the batch's text and pages appended to FTS5 first]
    S2 --> S3[Vectorize Batch, each passage with its file and section prefix]
    PROFILE --> S3
    S3 --> S4[Store Batch: vector DB, then FTS5 rows per passage]
    S4 --> S5[Call db.persist & Update ingestion_state.json]
    S5 --> NEXT_BATCH
    NEXT_BATCH -- Yes --> S1
    NEXT_BATCH -- No --> S6[Finalize Document Metadata & Await saveToDisk]
    S6 --> S7[Pre-generate Suggested Questions. No overview, tags, Spotlight or vocabulary]
    S7 --> S8[Clean Checkpoints]

    TPIECES --> TSTATE[Load text_ingestion_state.json: stable doc ID, bytes done, record numbers]
    TSTATE --> TPENDING{A piece was being stored when the app stopped?}
    TPENDING -- Neither store has it --> T1
    TPENDING -- Both stores have it --> TCOUNT[Count it as committed]
    TPENDING -- Vector store has it, search index has none --> TFINISH[Write its index rows from the vector store, count it as committed]
    TPENDING -- The stores disagree otherwise --> TOVER[Remove the document's chunks and start over]
    TCOUNT --> T1
    TFINISH --> T1
    TOVER --> T1
    TPENDING -- No --> T1[Cut the next piece: about 2 MB, ending at a line feed]
    T1 --> T2[processDocument on the piece: records numbered for the whole file, short records packed]
    T2 --> T3[Embed the piece's passages]
    PROFILE --> T3
    T3 --> T4[Append the piece's text to the kept text; save the pending state]
    T4 --> T5[Vector store: storeBatch and persist; then the search index]
    T5 --> T6[Save the committed state]
    T6 --> TMORE{More of the file?}
    TMORE -- Yes --> T1
    TMORE -- No --> T7[Store the document's text once; add the document; clean the checkpoint]
    T7 --> S7
```

### The order the code runs *(added 2026-10-20)*

Read in the working tree on 2026-10-20 (`b868fc0` plus the 5.7 work in progress), for a file imported whole. Steps 1 and 2 are the queue, `RAGService.addDocument` (RAGService+Import.swift:33) runs steps 3 to 7 and 13 to 21, and `DocumentProcessor.processDocument` (DocumentProcessor+Import.swift:67) runs steps 8 to 12. `RAGService.swift` grew 50 lines while this was written, and its lines below were re-pinned to the file as it stood at 22:27 PDT that evening, so they will move again. Nothing was built or run for this list.

1. **Copy and queue.** The file is copied into the app's workspace (§1.5), and `enqueueDocuments` saves one `IngestionItem` per file and starts the queue's task (RAGService+ImportQueue.swift:33-115).
2. **One file at a time.** `runIngestionLoop` claims a 120-second lease on the next queued item and waits for `addDocument` to finish before it takes another (RAGService.swift:34, RAGService+ImportQueue.swift:435-496, RAGService+ImportQueue.swift:552-573).
3. **Managed copy, iCloud, duplicate check, plan.** `addDocument` copies a file from outside the workspace into it (`prepareManagedDocumentURL`, RAGService+Import.swift:1626-1637), waits for an iCloud placeholder to download, and hashes the file with SHA-256 (RAGService+Storage.swift:483-489, RAGService+Import.swift:475). A file the library already holds, by that hash or by its stored path, is skipped as "Already imported" (RAGService+Storage.swift:438-456, RAGService+Import.swift:49-126). Then the plan's document limit is checked (RAGService+Import.swift:128-176).
4. **The embedder.** The library's provider, or `coreml_sentence_embedding` at 384 dimensions when the library names none. When that provider can't be loaded, `EmbeddingService.forProvider` falls back to the Core ML copy of MiniLM and last to `NLEmbedding` at 512 (EmbeddingService.swift:209-237). `addDocument` then records the stand-in on the library and **clears the library's vectors** (`invalidateVectorStore(for:clearStorage: true)`, RAGService+Import.swift:497-545).
5. **File type**, from the extension (`detectDocumentType`, DocumentProcessor.swift:723-847).
6. **The chunk-size pre-scan**, when the library's `autoAdaptDimension` is on, as it is for a new library (KnowledgeContainer.swift:172, 226). Before each import, the first 10 pages of a PDF, or the first 10,000 characters of a file that reads as UTF-8 text, give a plan of 280 to 420 words with 50 to 70 words of overlap, saved on the library as an `.auto` chunking directive (RAGService+Import.swift:618-648, RAGService+SelfTuning.swift:89-108, AdaptiveEmbeddingOptimizer.swift:288-338). Step 10 clamps it to 260 and 50 (§6).
7. **Very large files leave here.** A PDF over 10 MB goes to `importLargePDFStreamed` (batches of 15 pages) and a text, Markdown or JSON Lines file over 8 MB to `importLargeTextStreamed` (pieces of about 2 MB), and each does the rest itself (RAGService+Import.swift:233-274, §5). Both embed each passage with its file and section prefix, as the normal path does (`RAGService.passagePrefix`; until 2026-11-08 a bare `"<file name>: "` with no section), and neither writes an overview passage, content tags, Spotlight entries or the library's vocabulary. Both write suggested questions and end with the library analysis (RAGService+Streaming.swift:142, 286, RAGService+TextStreaming.swift:350, 401, RAGService+Import.swift:250, 272).
8. **Read the text**, by type (§2). First, `processDocument` reads an XML file over 50 MB with a streaming SAX parser that returns its own passages and stores their joined text, with no page rows, so steps 9 to 12 do not run for it (DocumentProcessor+Import.swift:95-178). It refuses any other file over 500 MB (`fileTooLarge`, DocumentProcessor+Import.swift:189-193), and since that size is the whole file's (:81), a PDF over 500 MB, which takes the streamed path, is refused at its first batch. (Corrected 2026-11-04: that last clause is 5.6. The guard now applies only when `pageRange == nil`; a PDF read in page ranges by `importLargePDFStreamed` never holds the whole file as text, so it is not measured against 500 MB, and the diagram's edge from the streamed path to the refusal was removed. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+Import.swift:181-192]`)
   - **PDF.** The OCR languages are first narrowed from the text layer of the first 50 pages (`detectDocumentRecognitionLanguagesIfNeeded`, DocumentProcessor+PDFText.swift:384-399, called at DocumentProcessor+StructuredParsing.swift:46). The custom words Vision gets are the universal list only (`OCRConfiguration.universalCustomWords`, set at DocumentProcessor+Import.swift:73 and passed at DocumentProcessor+StructuredParsing.swift:105). The document's own vocabulary is mined only in `extractTextFromPDFWithPages` (DocumentProcessor+PDFText.swift:609), which is called from the branch for systems before 26 (DocumentProcessor+StructuredParsing.swift:54), which no supported OS takes (the deployment target is 26.0), and from the PDF case of `extractTextWithPageInfo` (DocumentProcessor+TextExtraction.swift:54), and no caller hands that function a PDF (DocumentProcessor+Import.swift:211-232, DocumentProcessor+ImagesAndOCR.swift:280-283). Phase -1 then looks at three sample pages, runs OCR on the one with the most text in a script Vision reads, and calls the text layer scrambled when the two sets of words have a Jaccard similarity under 0.15, or, under 0.45, when the layer holds five or more number tokens and those match under 0.25 (the SHX check). A scrambled layer sends every page to Vision (DocumentProcessor+StructuredParsing.swift:260-388). Next a document-level test picks hybrid mode, when the layer is not scrambled and more than 60% of up to five sampled pages hold over 100 characters of acceptable text, and OCR mode otherwise (`pdfHasGoodNativeText`, DocumentProcessor+StructuredParsing.swift:67-87, 121). Each page is then classified (`PageComplexityAnalyzer`: direct text, spatial text, or one of three OCR levels) and read from its text layer by word position, or with Vision when the classifier picks OCR, finds a scan under a text layer, or picks spatial text for a page with tables, dense numbers, more than one column, a complex layout, list or header patterns, low text coverage or fine print (DocumentProcessor.swift:276-303, DocumentProcessor+StructuredParsing.swift:1114-1199, PageComplexityAnalyzer.swift:1260-1266). Vision is `RecognizeDocumentsRequest` on the page rendered at 360 DPI, or at 432 DPI for a page with fine print, tables, columns, dense numbers, a complex layout, strong headers or little text, and for every page of a scrambled text layer, with `RecognizeTextRequest` when the structured parse caught under 30% of the words (DocumentProcessor.swift:236-260, StructuredDocumentParser.swift:688-790). In hybrid mode `LayoutAwareExtractor` also reads each Vision page for columns and reading order, and on a page with no structured table, unless it is a scan under a text layer, its text replaces Vision's paragraphs (DocumentProcessor+StructuredParsing.swift:396-433, 589-636, 689-692, 839-840). Repeated headers and footers are removed (DocumentProcessor+PDFText.swift:211, DocumentProcessor+StructuredParsing.swift:1328), and pictures in the PDF are described by the on-device model (`analyzeEmbeddedImages`, DocumentProcessor+StructuredParsing.swift:1321, DocumentProcessor+ImagesAndOCR.swift:33-80).
   - **Photo.** The structured parse, then an `[Image: <type>]` line, the classifier's top five labels, the recognised text with any barcode or QR code first, and a `Description:` line that the on-device model (`SystemLanguageModel.default`) writes (DocumentProcessor+ImagesAndOCR.swift:467-528, ImageUnderstandingService.swift:1166-1201). **So a photo's passages hold words that are not in the picture.**
   - **Recording.** Transcribed on the device: from 5.7 `SpeechAnalyzer` with a `SpeechTranscriber` first, otherwise `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true`. Eight extensions (m4a, mp3, wav, caf, aiff, mp4, mov, m4v), and at most 2 hours (SpeechAnalyzerService.swift:85-86, 121-122, AudioTranscriptionService.swift:217).
   - **Office.** `.docx`, `.xlsx` and `.pptx` are read from their zipped XML. A legacy `.doc`, `.xls` or `.ppt` gets the same type, does not open as a ZIP, and throws `officeFormatNeedsConversion` (DocumentProcessor+MediaAndOffice.swift:133-231, DocumentProcessor.swift:796-801). Pages, Numbers and Keynote always throw (§2.6).
9. **Clean-up, then the first keyword-store write.** Junk OCR lines are filtered (a PDF's page by page while it is read, any other file that used OCR here), the text is normalised off the main actor, and then **the whole cleaned document goes into the keyword store (the `documents` FTS5 table) before anything is cut**, with one row per page in `document_pages` when the text has more than one page or is a batch of a large PDF. A single-page PDF and every other file get no page rows (DocumentProcessor+Import.swift:285-365, page rows only for numbered text at :337, `storeText`, DocumentProcessor.swift:934). A document category is then picked by keyword scoring (DocumentProcessor+Import.swift:388-394).
10. **Cut into passages.** Target 260 words, at most 310, an overlap of 50 and a minimum of at least 60. A table over 380 words is split by rows, each item of a structured list is a passage of its own, and each table also gets a summary passage (§3, DocumentProcessor+Import.swift:396-559). Each passage gets its metadata here. A prose passage gets its top 5 keywords, section title and path, page, up to 15 named entities (from `NLTagger` and an always-on supplement of capitalised words), abbreviations and cross-reference targets (SemanticChunker+Boundaries.swift:469-530, SemanticChunker+Extraction.swift:108-186), and a table, list or figure passage up to 20 keywords (DocumentProcessor+TokenLimits.swift:378-420).
11. **The 430-token split.** Each passage is counted with the embedder's WordPiece tokenizer, and one over 430 tokens is split into `[Part N]` parts of at most 420 (DocumentProcessor+Import.swift:580, DocumentProcessor+TokenLimits.swift:29-36, DocumentProcessor+TokenLimits.swift:79-143, DocumentProcessor+TokenLimits.swift:206-230).
12. **Apple's data detector over the whole text**, the first 1,000,000 characters. Its matches go to the library's vocabulary and not into the passages (DocumentProcessor.swift:457, DocumentProcessor+Import.swift:618-624, RAGService+Import.swift:1234-1243). **The entity index (`EntityIndexService`) is never filled by this build**: nothing calls its `indexChunk` or `indexChunks`, and only the deletion paths and a statistics log reach it (EntityIndexService.swift:92-145).
13. **Gazetteer terms, and a Spotlight entry for the document** (RAGService+Import.swift:280-282, 714-735).
14. **Embed.** Each passage is embedded as `"[<file name>] [<Section > Path>] "` and its text, translated first when the library has a translation target. The file name loses its extension, and its underscores and hyphens become spaces (RAGService+Import.swift:293-309, the file name part at RAGService+StandardRetrieval.swift:1171-1182). The model is MiniLM-L6-v2, 384 numbers a passage. The Core ML copy mean-pools and is the default on iPhone and iPad. The Core AI copy reads the first (CLS) position and is the default on a Mac with macOS 27, so the two copies give different vectors for one text (CoreMLSentenceEmbeddingProvider.swift:66-73, EmbeddingService.swift:621-626). (Corrected 2026-11-04: the Core AI copy stopped reading the CLS position when its model was re-exported in August 2026 (Atlas section 17). It now takes an `attention_mask` and mean-pools over the real tokens, 384 numbers, and its `poolingRecipe` is `mean-attention-masked/l2`, the Core ML copy's recipe; the two copies are pinned to cosine above 0.99 by `EmbeddingProviderAgreementTests`. The Mac default is `EmbeddingProviderDefaults.preferredSentenceProviderId`. `[evidence_level: code_verified, confidence: high, evidence_source: CoreAISentenceEmbeddingProvider.swift:22-23, :29, :194-208; EmbeddingService.swift:621-626; the stale doc comment at CoreAISentenceEmbeddingProvider.swift:19-20 still describes the CLS read]`) `NLEmbedding` at 512 is the last stand-in (step 4). An import stops when more than half of a batch's vectors are unusable (`EmbeddingVectorCheck.requireUsable`, RAGService+Import.swift:309).
15. **The vector store write.** `BNNSVectorDatabase.storeBatch` appends each vector **in arrival order** to the store's buffers in memory, and `persist()`, called right after it, rewrites the library's three files whole (`_vectors.bin` of raw Float32, `_norms.bin` and `_meta.json`), each to a temporary file that is then moved into place, vectors first. There is no index, no quantisation and no grouping (RAGService+Import.swift:317-340, BNNSVectorDatabase.swift:26-36, 1036-1091). §4 has the search.
16. **A Spotlight entry per passage** (RAGService+Import.swift:1122-1145).
17. **The second keyword-store write: one row per passage** in the `chunks` FTS5 table, stemmed, with section titles weighted (RAGService+Import.swift:1160-1210, and §4).
18. **The library's vocabulary**, from the passages and the detected entities. Then `persist()` runs again, and it writes nothing unless the store changed after step 15 (RAGService+Import.swift:1215-1261, BNNSVectorDatabase.swift:1083-1091).
19. **Listed.** The document joins the list, and the list is saved. Only from here can a question find it: a question uses only the passages of a listed document (RAGService+Import.swift:1262-1289, the rules at RAGService+ChatHistory.swift:412-442).
20. **Enrichment**: one overview passage, content tags and suggested questions (§5, "Saved first, improved after"). *(5.8: they also wait while other files are queued, and run when the queue empties.)* While the app is in the background these wait until it is in front (RAGService+Import.swift:1290-1330, RAGService+ImportEnrichment.swift:31-241, 265-281).
21. **Done.** The item is marked complete, the retrieval settings are tuned to the library's document types, and the library analysis is refreshed (RAGService+Import.swift:1334-1362).

Not done at import, on any path: clustering or topic grouping of the passages (k-means appears only in the visualisation code, `AtlasLabeling.swift` and `LibraryVisualizationEngine.swift`), a summary tree above the one overview passage, and the entity index.
`[evidence_level: code_verified, confidence: high, evidence_source: the files and lines given in each step, read on 2026-10-20, RAGService.swift re-pinned at 22:27 PDT, nothing built or run]`

---

## 1.5 Import entry points *(added 2026-08-27)*

Everything above starts at `A[Import File]`. The three surfaces in the table reach it, and all three stage files the
same way. **Added 2026-12-24:** files also arrive from the Share extension (`SharedInboxImport`), watched folders
(`WatchedFolderService`), a dropped folder, paste (`PastedContentStaging`), the document scanner, files attached in
Chat, a saved web page, the Mac's Services menu, and the Siri and Shortcuts action (`AddToLibraryIntent`), so a change
to the import path has to be tried from those too. `[evidence_level: code_verified, confidence: high]`

| Surface | Platform | Mechanism |
|---|---|---|
| Library "Add Documents" | iOS | `UIDocumentPickerViewController` with `asCopy: true`, in a sheet |
| Library "Add Documents" | macOS | `MacDocumentImportPanel` — `NSOpenPanel.beginSheetModal(for:)`, no sheet |
| Finder drag-and-drop onto the library | macOS, iPadOS | `.dropDestination(for: URL.self)` on the library area, in three parts: the header above the row of libraries, everything below it, and the import panel (`DocumentLibraryView.takingDroppedFiles(as:)`, 5.7) |

The row of libraries is in no part, so a file dropped on it is not taken; each part takes a drop anywhere in its frame. Through 5.6 one target went around the whole area, and on iOS 27.0 a target around the row kept its chips from being dragged into a new order: SwiftUI reported the dragged chip's own place, so no library moved. `[evidence_level: measured in the iOS 27.0 Simulator, 2026-10-19: the reorder with a probe app and with the app's own build, files dropped on the parts with the probe app only (kept in BenchmarkRuns/2026-10-19-library-reorder); confidence: medium; not tried on a Mac or an iPad; evidence_source: DocumentLibraryView.swift takingDroppedFiles(as:), libraryPicker]`

**All three copy into the app-managed workspace before ingesting**, through
`ImportedFileStaging.copyIntoWorkspace` in
[DocumentPicker.swift](../OpenIntelligence/Features/Documents/Components/DocumentPicker.swift).
Importing by reference was rejected: a library pointing at files outside the workspace neither syncs
across devices nor survives the original being moved. That function is also where the
modification-date touch happens, which is what keeps `WorkspaceSyncService`'s 15-minute sweep from
treating a just-imported file as stale — the behaviour §5 and the canonical source of truth both
describe. A per-file failure is logged and skipped rather than aborting the batch.
`[evidence_level: code_verified, confidence: exact]`

**macOS never uses `NSOpenPanel.runModal()`.** `runModal()` starts a nested modal loop, and AppKit
refuses to start one from inside a CATransaction commit, which is exactly where SwiftUI runs
`onAppear`. Until 2026-08-27 all three macOS pickers did precisely that, so the panel was discarded
before it appeared: a capture that day recorded three `Suppressing invocation of -[NSApplication
runModalForWindow:]` warnings, an `_NSDetectedLayoutRecursion`, and 2,064 lines of `CUICatalog`
window-chrome relayout from the orphaned sheet. `beginSheetModal(for:)` is asynchronous and has no
such restriction. `[evidence_level: device_log_proven, confidence: exact, evidence_source: macOS capture 2026-08-27]`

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

---

### Files handed over by another app *(added 2026-10-09, for 5.7)*

Through 5.6 the app declared no document types, so Files, Mail and share sheets never offered it a file, and the main view's URL handler discarded any address that was not `openintelligence://`. `Info.plist` now declares `CFBundleDocumentTypes` for the formats the import path reads (role Viewer, rank Alternate). On iPhone and iPad `LSSupportsOpeningDocumentsInPlace` is NO, so the system hands the app a copy; that key is a build setting in `project.pbxproj`, NO for the iOS SDKs and YES for macOS, because the Mac build refuses NO (a Mac always opens a file in place, and the handler copies it into the app either way). `ContentView.importOpenedFile` copies that file into the imported-documents folder at once (`ImportedFileStaging.copyIntoWorkspace`), removes the system's copy from the app's own `Documents/Inbox` (iPhone and iPad only; on the Mac the address is the person's own file, opened in place, and is left alone), and posts `.importFiles` to `AppNavigationRequest`, where several files sent together all wait; `DocumentLibraryView.importOpenedFiles` then applies the plan's document limit and the import review exactly as it does for a picked or dropped file, and deletes the copy when the plan has no room. `[evidence_level: build_verified, confidence: high, evidence_source: Info.plist; ContentView.swift importOpenedFile; DocumentLibraryView.swift importOpenedFiles; project.pbxproj; the merged Info.plist in the simulator product of 2026-10-09]` Not exercised on a device or a Mac.

**Shown before it is added (2026-10-14).** A file "Open in" hands over is no longer imported at once. The copy goes to the Documents screen as its own request (`AppDestination.openedFiles`, kept apart from the Mac's Services menu and the document scanner, which still post `importFiles` because the person already chose to add), which runs the plan check and then shows `OpenedFilesSheet`: each file opens read-only in Quick Look, and nothing joins a library until Add to Library, which copies the files into the library's folder and runs the usual import review; Don't Add removes the app's copies, and only those two close the sheet. Files handed over while the sheet is open join it. While the sheet is open the copies wait in the local cache's `OpenedFiles` folder (`ImportedFileStaging.viewingFolder`), which iCloud sync never sweeps; `ImportedDocuments`, where they waited through the first build of this, is swept of files no document uses once they are 15 minutes old, and with a file sent by AirDrop the app's copy is the only one. Both corrected the same evening after a refuting review. The system's document browser (`DocumentGroup`) was not used, because it would make a document window part of the app's launch for a file the person may not keep. `[evidence_level: build_verified, test_verified for the request and its link (AppLinkTests); confidence: medium; evidence_source: OpenedFilesSheet.swift; DocumentLibraryView.swift showOpenedFiles, finishOpenedFiles; ContentView.swift importOpenedFile]` Not opened from Files or AirDrop on a device.

## 2. Text Extraction Lanes

### PDF Ingestion
- **Standard Lane:** Uses PDFKit to extract the native text layer if available. [StructuredDocumentParser.swift](../OpenIntelligence/Services/Document/Processing/StructuredDocumentParser.swift) is used to resolve structures like tables, lists, and headings.
- **OCR Fallback Lane:** If the native text layer is missing or malformed, the pipeline invokes [LayoutAwareExtractor.swift](../OpenIntelligence/Services/Document/Processing/LayoutAwareExtractor.swift) to render pages as images and run local Apple Vision OCR, restoring page layout anchors.
- **Corrected 2026-10-20 against the working tree:** on iOS and macOS 26 and later every PDF goes through `extractStructuredPDFContent` and `extractWithStructuredParsing`, and the lane is chosen twice, once for the document and then page by page. For the document, Phase -1 reads one sample page with OCR (of three sampled, the one with the most text in a script Vision reads) and calls the text layer scrambled when its words and OCR's have a Jaccard similarity under 0.15, or, under 0.45, when the layer holds five or more number tokens and those match under 0.25 (the SHX check). A scrambled layer sends every page to Vision. Otherwise `pdfHasGoodNativeText` picks hybrid mode when more than 60% of up to five sampled pages hold over 100 characters of acceptable text, and OCR mode when they do not. For each page, `PageComplexityAnalyzer` picks direct text, spatial text or one of three OCR levels. A page is read from its text layer by word position (`extractTextWithSpatialOrdering`) unless the analyzer picks OCR, finds a scan under a text layer, or picks spatial text for a page with tables, dense numbers, more than one column, a complex layout, list or header patterns, low text coverage or fine print. Such a page is rendered at 360 DPI (432 for a page with fine print, tables, columns, dense numbers, a complex layout, strong headers or little text, and for a scrambled text layer) and read by `RecognizeDocumentsRequest` in `StructuredDocumentParser`, with `RecognizeTextRequest` when the structured parse caught under 30% of the words. In hybrid mode `LayoutAwareExtractor` also reads each such page for columns and reading order, and on a page with no structured table, unless it is a scan under a text layer, its text replaces Vision's paragraphs while Vision's tables, lists and titles stay. In OCR mode it does not run. So the bullet above has it backwards: `LayoutAwareExtractor` runs only for a PDF whose text layer is good, never for a scan or a scrambled layer. Repeated headers and footers are then removed, and pictures in the PDF get a description from the on-device model. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor.swift:236-260, 276-303, DocumentProcessor+Import.swift:211-216, DocumentProcessor+StructuredParsing.swift:32-50, DocumentProcessor+StructuredParsing.swift:67-87, DocumentProcessor+StructuredParsing.swift:260-388, DocumentProcessor+StructuredParsing.swift:121, DocumentProcessor+StructuredParsing.swift:1114-1199, DocumentProcessor+StructuredParsing.swift:396-433, DocumentProcessor+StructuredParsing.swift:589-636, 689-692, 839-840, DocumentProcessor+StructuredParsing.swift:1321, DocumentProcessor+StructuredParsing.swift:1328, StructuredDocumentParser.swift:688-790]`

### Image Ingestion *(corrected 2026-08-08)*
- Standalone images (png/jpg/jpeg/heic/tiff/gif) run through `StructuredDocumentParser.parsePageImage` first, the same `RecognizeDocumentsRequest` path PDFs use, and its output is prepended to the classification and AI description from `ImageUnderstandingService`. A failure falls back to the previous behaviour, so this adds structure and never removes it.
- **Until 2026-08-08 this path never saw the structured parser.** It used `VNRecognizeTextRequest`, which returns text lines in reading order and cannot express that a value belongs to a row and a column, so the same table gave cell structure inside a PDF and flat lines when photographed. `[evidence_level: code_verified, confidence: exact]`
- **From 2026-08-08 to 5.7 that structure was stored as Swift's description of it.** The image path joined the parsed elements with `StructuredPageContent.plainText(of:)`, written for the coverage check, which returned `String(describing:)` for a table, a list or a figure, so a photographed receipt stored "table(OpenIntelligence.TableData(pageNumber: 1, rows: ..." in its text and passages. From 5.7 it returns `textForEmbedding`: a table's `textRepresentation` (rows, cells and a Markdown table, the text a PDF's table gets, though a photo's is cut into passages with the rest of its text where a PDF's table is a passage of its own), a list's items, a figure's description. A photo imported before 5.7 keeps its text until it is imported again. `[evidence_level: measured (the household receipt's passages in the iOS 27.0 Simulator, 2026-10-20), code_verified, test_verified (StructuredPageContentTests; full suite in the iOS 27.0 Simulator on 2026-10-20: 1,300 tests, 6 skipped, 0 failures), confidence: high]`
- **What a photo's text holds, added 2026-10-20.** After the structured parse come an `[Image: <type>]` line, `Content:` with the classifier's top five labels, `Text:` with the recognised text (any barcode or QR code first, from 5.7), and `Description:` with the sentence or two the on-device model (`SystemLanguageModel.default`) writes, or the classifier's own description when the model gives none. All of it is cut into passages, embedded and indexed like the page's words, so **a photo's passages hold words that are not in the picture**, and a search can match the model's description or a label. `[evidence_level: code_verified, confidence: high, evidence_source: ImageUnderstandingService.swift:1166-1201, 659-674, 748-773, DocumentProcessor+ImagesAndOCR.swift:467-528]`

### Camera Capture *(corrected 2026-08-08)*
- **Debug builds only, from 5.7 (2026-10-20).** `CameraManager`, `CameraVisionOverlayView`, `CaptureToRAGBridge`, `DocumentCaptureView`, `CameraOverlayGeometry` and `LiveObjectDetectionService` compile only in Debug builds (Removed 2026-11-06: `DocumentCaptureView` and its `SmartCaptureManager`, `CaptureMode` and `SmartCaptureResult`, and `LiveAnalysisService` in `CaptureToRAGBridge.swift`, had no caller and are deleted; the Debug camera path is now `CameraVisionOverlayView`, `CameraManager` and `CaptureToRAGBridge`. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentCaptureView.swift@b914298b:1, CaptureToRAGBridge.swift@b914298b:249, grep -rn "DocumentCaptureView\|LiveAnalysisService\|SmartCapture" OpenIntelligence (no hits)]`) (`#if os(iOS) && DEBUG`), with the chat's presenter and its "Look at Something" menu item, so a Release build holds none of this path. Scanning a document in a shipping build goes through the system's scanner (`SystemDocumentScanner`, `VNDocumentCameraViewController`), and the Lock Screen capture extension uses the system camera. What follows describes the Debug path. `[evidence_level: build_verified and measured (an iOS Release build on 2026-10-20 holds no symbol of these types), confidence: high, evidence_source: the six files' #if, ChatScreen.swift, AttachmentPicker.swift]`
- Document captures run `RecognizeDocumentsRequest` and prefer its structured output. Non-document captures skip it, since a photo of a pet or a landscape has no document structure to find. Failure or an empty parse leaves the flat OCR text untouched.
- **This path carried both defects.** `CameraManager.analyzeCapture` sorted its OCR observations into reading order and then joined them with a space, discarding every boundary that sort had just established, and it never reached the structured parser at all. Photographing a spec sheet produced flat text while importing the same page as a PDF produced cell structure. `[evidence_level: code_verified, confidence: exact]`

**API currency, verified 2026-08-08.** `RecognizeDocumentsRequest` is Apple's current document-understanding API, introduced at WWDC25 for iOS 26; it parses tables and groups cells into rows automatically. Nothing supersedes it. `VNRecognizeTextRequest` is retained deliberately as the fallback for images where no document is detected, and its continued presence in these files is correct rather than debt. Sources: [WWDC25 session 272](https://developer.apple.com/videos/play/wwdc2025/272/), [RecognizeDocumentsRequest](https://developer.apple.com/documentation/vision/recognizedocumentsrequest), [Recognizing tables within a document](https://developer.apple.com/documentation/Vision/recognize-tables-within-a-document).

### Text & Markdown Ingestion
- Text files, markdown notes, and source code are ingested directly. Markdown structures (headers, code blocks) are parsed to preserve hierarchical section paths.
- **Encoding, changed 2026-10-10 for 5.7.** `DocumentProcessor.decodeTextFile` decides how the bytes of a text, Markdown, code or JSON file are read, and the bytes of each piece of a large one. In order: UTF-16 by its byte-order mark; UTF-16 with no mark, when the file has zero bytes and is either not UTF-8 or a tenth control codes; UTF-8; Foundation's detection (`NSString.stringEncoding(for:encodingOptions:convertedString:usedLossyConversion:)`, lossless results only); Windows-1252; Latin-1. A leading byte-order mark is dropped and the log names any encoding other than UTF-8. Before this the order was UTF-8 then Latin-1, which never fails, so a file in any other encoding was imported as garbage with no error. Mac Roman is not handled (the detection names another encoding for it). `[evidence_level: measured on macOS 27 with a copy of the function, 13 cases; test_verified, confidence: medium, evidence_source: DocumentProcessor.swift, IngestionAccuracyTests]`

---

### JSON and JSON Lines *(added 2026-10-09, for 5.7)*

Through 5.6 a `.json` file took the code-file lane (`extractTextFromCode`, the file's text as written), and `.jsonl` and `.ndjson`, which `detectDocumentType` did not know, took the plain-text lane. Each was cut wherever the chunker's word window fell. `.jsonl` was not listed in either picker; `.ndjson` could be chosen, because its system type conforms to `public.text`, which both pickers list. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor.swift detectDocumentType and extractTextWithPageInfo at commit 7025657; DocumentPicker.swift and AttachmentPicker.swift type lists at the same commit]`

`JSONRecordExtractor` (`Services/Document/Processing/JSONRecordExtractor.swift`) reads these files as records, and `processDocument` gives each record its own passage:

- **What a record is.** One line of a `.jsonl` or `.ndjson` file; one element of a top-level array in a `.json` file; for a top-level object, one record holding its plain values, then one per member that is a non-empty object or list, and a list of objects gives one record per element (`messages[1]`, `messages[2]`).
- **What a record's text is.** A header line, `Record N of T`, then one `path: value` line per value. Nested objects extend the path with a dot (`owner.name`), a list of plain values shares one line, a list that holds objects or lists is numbered from 1. A string value keeps its own line breaks, and its lines after the first are indented by two spaces, so no line of a value starts in the first column, where a header does.
- **The file's own text is kept.** The extractor has its own reader, `JSONValue.parse`, because `JSONSerialization` loses three things a stored passage should keep. Members are written in the file's order. A number is written with the digits the file has: `12.50` stays `12.50` and `75.0` stays `75.0`. Members with the same name are all written. A null or empty member is written `null`, `""`, `[]` or `{}`, so its name is not lost. The reader refuses anything that is not valid JSON (a trailing comma, a comment, a leading zero, an unknown escape, a lone surrogate, text after the value) and nests no deeper than 200 levels.
- **Nothing is dropped.** A line of a JSON Lines file that does not parse is kept as a record holding the line as written, and the count is logged. A file that does not parse at all (comments in a `.jsonc`, a trailing comma) returns nil from the extractor and takes the text lane, as before; so does a JSON Lines file over 64 MB read in one go, because its records are held in memory next to the file's own text (since later on 2026-10-09 a `.jsonl` or `.ndjson` file over 8 MB is not read in one go at all: it is imported in pieces, each piece as records, section 5), and a `.json` file over 16 MB, because the whole file becomes one parsed tree several times its size (16 MB is a guess at what a phone can hold; it has not been measured on one). A leading byte-order mark is taken off first, and JSON Lines is split at line feeds only: JSON allows U+2028, U+2029 and U+0085 raw inside a string, and a general line reader would cut a record in two at them. That fallback is written to the log and is not shown to the person.
- **How the passages are cut.** The records are joined with a blank line into the document's text, which goes through the same cleanup and is stored for full-text search like any other document. `JSONRecordExtractor.passages(in:expectedCount:)` then cuts that text at the record headers, taking a header only in the first column and only as the next one due, and returns nil unless it finds exactly the number of records that were read. On nil, `processDocument` logs a warning and chunks the text as prose, so a header damaged by cleanup costs the record boundaries and no text. Each passage's `sectionTitle` is `Record N` and its positions are character offsets into the document's text.
- **A record over the embedding limit.** `JSONRecordExtractor.parts(of:maxTokens:countTokens:)` cuts it at its own lines before the general token enforcer sees it. Every part starts with `Record N of T, part K of M`, a single line longer than a part is cut between words, a run with no space longer than a part is cut by characters, and no character is retyped. A part still over the limit is logged.
- **The stored type is unchanged.** `.jsonl` and `.ndjson` map to `DocumentType.json`. The type is stored in each document record, and a new case would not decode on an older build reading the same library. `[evidence_level: inferred, confidence: medium, evidence_source: DocumentType is a String-raw Codable enum with no unknown-case fallback, Core/Models/DocumentChunk.swift]`
- **The pickers.** `.jsonl` has no system type on macOS 27 (`UTType(filenameExtension: "jsonl")` is dynamic and conforms only to `public.data`), so both pickers name it by extension; `.ndjson` is `public.ndjson` and conforms to `public.text`. `[evidence_level: measured, confidence: exact, evidence_source: a Swift script printing UTType(filenameExtension:) on macOS 27.0, 2026-10-09]` Since the same day `Info.plist` declares the type itself (`org.jsonlines.jsonl`, conforming to `public.text`), which is the supported way to make an extension the system does not know selectable. Whether a `.jsonl` file can now be chosen in the iOS document picker has not been tried on a device.
- **The import review.** `DocumentImportReadiness` lists `.json`, `.jsonl` and `.ndjson` with the formats that import without a warning. `.jsonc` keeps the "reduced-fidelity parsing" note, because comments make it take the text lane.

`[evidence_level: test_verified, confidence: high, evidence_source: JSONRecordExtractorTests (records, order, digits, empty members, escapes, cutting, oversized records) and IngestionFormatCoverageTests testJSONLines_GivesOnePassagePerLineWithItsFieldNames, testNDJSON_TakesTheSameRoute, testJSONArray_GivesOnePassagePerElement, testAJSONRecordOverTheEmbeddingLimit_KeepsItsTextAndItsHeader and testJSONThatDoesNotParse_StillImportsAsText, which drive real files through processDocument; run on an iOS 27.0 simulator on 2026-10-09]` Not seen on a device, and no question has been asked against an imported record there.

### Web pages *(added 2026-10-09, for 5.7)*

The "Ingest Webpage" action (`IngestURLIntent`) handed its web address to `enqueueDocuments` as if it were a file on disk and answered "Extracting webpage in the background". No code in the import path downloaded anything. `[evidence_level: code_verified, confidence: exact, evidence_source: ScreenAwarenessIntents.swift lines 99 to 114 at commit 7025657]`

`WebPageFetchService` (`Services/Document/Extraction/WebPageFetchService.swift`) is the download. It makes a GET to the address, following the site's own redirects (so the request can end at another host than the one typed), on an ephemeral `URLSession` that accepts no cookies and uses no cache. It accepts only `http` and `https`, and asks for an `http` address as `https`, because the app has no transport-security exception and plain `http` would be refused before reaching the site. The status is checked before the body is read, the read stops at 20 MB, a web page's markup is held to 5 MB (its text is found with regular expressions over the whole page), and the whole request is given 25 seconds, since a background action has about 30. What comes back becomes a file in the imported-documents folder, which is then queued like a picked file:

- **A web page** (`text/html` or `application/xhtml+xml`) becomes a Markdown file named by the page's title, with `Source:` and `Saved:` lines under the title. `readableText(fromHTML:)` removes comments and the `script`, `style`, `noscript`, `svg`, `template`, `iframe`, `head`, `nav`, `footer` and `select` elements and hidden ones (a `<button>`'s label and a `<summary>` are kept since 5.8, as text a reader sees), writes headings as `#` lines, list items as `- ` lines and a table as a pipe table with a header separator after its first row and its caption on the line before (a cell spanning columns is repeated in each, so later cells stay under their headers; a literal `|` in a cell is escaped), strips the remaining tags (only what starts like a tag, so "p < 0.05" keeps its "<"), and decodes numeric entities and the named ones in its table (the markup five, punctuation, currency, common symbols, the Latin-1 letters and a few Greek letters; HTML defines about 2,200, and one it does not know is left as written). The page is read with the character set the response names, or the one its own `<meta>` tag names, or UTF-8; bytes that fit none are replaced and that is logged. Scripts are not run, so a page that draws its text with JavaScript yields little or nothing: under 40 characters of text the fetch fails with "The page has no readable text without running its scripts."
- **A link straight to a file** the import path reads (PDF, plain text, Markdown, CSV, JSON, JSON Lines, by the response's type) is saved as that file.
- **Anything else**, a status outside 200 to 299, or a body over 20 MB fails with a message that names the reason, and the action throws it instead of reporting success.

`[evidence_level: test_verified, confidence: high, evidence_source: WebPageFetchServiceTests, which covers reading a page, a "<" in text, self-closed elements, a title over two lines, a character set named only in a meta tag, entity decoding, a page becoming Markdown, a PDF link, an error status, a body over the limit, a script-only page, an unsupported type and a non-web address; run on an iOS 27.0 simulator on 2026-10-09]` The network call itself is not covered by a test and has not been run from the action on a device.

## 2.5 Failure modes fixed on 2026-08-08

Four defects that produced *silent* degradation, meaning ingestion reported success while the content was already damaged. Recorded because each was invisible to the benchmark and each was found by reading code rather than by a failing test.

| Defect | Effect | Fix |
|---|---|---|
| OCR lines joined with a space, twice | Every ingested image became **one unbroken line**. Line items, dates and amounts concatenated into a single sentence; the chunker saw one paragraph and the embedding averaged the page. | Both joins preserve line breaks. |
| `effectiveContent` chose instead of merging | A low-quality page that captured **one table** kept the table and discarded the recovered prose the parser had already re-OCR'd. A scanned datasheet could ship with four fifths of the page absent from chunks, FTS5 and the vector index. | Keeps structured elements *and* appends recovered text, deduplicated. |
| `usedStructuredParsing` counted tables and lists only | A PDF with figures but **no tables** discarded every structured element, including embedded-image analysis produced at Neural Engine cost moments earlier. | Flag reflects whether structured extraction produced anything. |
| Camera captures never reached the structured parser | Photographing a document gave flat reading-order text while importing the same page as a PDF gave table cells. Same content, opposite quality. | Document captures run `RecognizeDocumentsRequest` and prefer its output. |

**Coverage, corrected 2026-08-09.** All four are now exercised by automated tests in `OpenIntelligenceTests/Services/Document/Processing/`. See §2.6.

The warning this section used to carry is worth keeping in its original terms, because it is the reason §2.6 exists: the evaluation corpus was 25 markdown files against 20 advertised formats, so none of the above was exercised by any automated run. A table-chunking change on 2026-08-08 destroyed 70% of retrieved table text while the benchmark reported an unchanged 16/20; it was caught only by a human noticing character counts in the running app. `[evidence_level: measured, confidence: exact, evidence_source: BenchmarkRuns/20260808-retrieval-stages]`

## 2.5.1 Two further defects, found 2026-08-09 by the fixtures in §2.6

Both were found on the **first execution** of the new fixture set, and neither was reachable by any test that existed before it.

| Defect | Effect | Fix |
|---|---|---|
| Word table text was extracted and then discarded | `extractTextFromWordXML` lifts each `<w:tbl>` out, leaves a bare `[[TABLE_n]]` marker in its place, and re-inserts the table text at that marker afterwards. But the intervening step builds its output **only** from `<w:p>...</w:p>` matches, and in OOXML a `<w:tbl>` is a *sibling* of `<w:p>`, never nested inside one. The marker therefore sat outside every paragraph match, never entered the result, and the re-insertion had nothing to replace. **Every table in every `.docx` was parsed into rows and dropped**, while the surrounding prose came through — so extraction looked like it worked. | Marker is wrapped in a `<w:p>` so it lands in the stream that step reads. Marker numbering also moved from append order to document order in the same change, but that is readability rather than a second defect: tables are replaced back-to-front, so append order labelled the last table 0 *and* stored its text at index 0. The pairing was reversed and self-consistent, and would have resolved correctly once substitution began working. Document order is worth having because the marker number now matches the table's position on the page when this is debugged from a log. |
| A fully scanned PDF reported zero OCR pages | The primary structured path hardcoded `usedOCR: false`. It renders and recognises a page image whether or not the PDF carries a text layer, so "Vision ran" is not the signal — "there was no usable native text" is. A scan that `RecognizeDocumentsRequest` read cleanly reported **0** OCR pages while one that fell through to the rescue path reported 1, which is backwards from what "OCR: N pages scanned" tells the user in Document Details. | `usedOCR` is now `isGarbled \|\| bestAvailableText.isEmpty`. |

`[evidence_level: code_verified+test_verified, confidence: exact, evidence_source: DocumentProcessor.swift extractTextFromWordXML and the structured PageParseResult, IngestionFormatCoverageTests 12/12]`

## 2.6 Format coverage, added 2026-08-09

`StructuredPageContentTests` pins the `effectiveContent` merge with no fixture and no Vision call, so that defect has a deterministic guard independent of OCR behaviour.

`IngestionFormatCoverageTests` drives real files through `processDocument` for a text-layer PDF, an image-only (scanned) PDF, a figures-only PDF, a partially legible scan, a PNG of a table, CSV, `.docx` and `.xlsx`. It asserts on **extraction**, not on answers:

- each table row returns with its label and its value on **one line**;
- a multi-line page does not collapse to one line;
- character yield holds against the characters the fixture draws, with a per-lane floor;
- the lane under test is the lane that actually ran;
- the chunk inventory has not changed shape, including that chunking did not lose what extraction already recovered.

That last group is the point. An answer score cannot see any of it: the 2026-08-08 regression held at 16/20 while destroying 70% of retrieved table text.

**Fixtures are synthesised in Swift at test time rather than committed.** Expectations and bytes derive from one `TableSpec`, so there is no hand-transcribed ground truth to drift; no binary enters an iCloud-synced repository; and the test target's file membership does not change, so hard-boundary `project.pbxproj` stays untouched. `.docx` and `.xlsx` are built by a store-only ZIP writer, which works because the reader in `DocumentProcessor` accepts `compressionMethod == 0`. Reasoning and consequences in `Docs/ai/DECISIONS.md`.

**What this does not cover, stated plainly.** A page rasterised from vector text is cleaner than anything a scanner produces, so these fixtures catch *structural* regressions and **not OCR accuracy loss on noisy input**. That is an acceptable trade because all six defects above were structural, but a real scanned corpus is still worth acquiring and this set does not replace it.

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

### Spatial extraction: the word-position arithmetic, and two branches that used to fail silently

`extractTextWithSpatialOrdering` is the column-aware reader for every PDF page that skips Vision.
It asks PDFKit where each word sits via `page.selection(for: NSRange)` and groups the results into
lines, then into columns.

**Until 2026-08-21 the range it asked with drifted off the word.** It was built from a
hand-maintained counter that under-counted two independent ways, and the two compounded:
`split(whereSeparator:)` omits empty subsequences, so every run of whitespace collapsed into a
single gap while the cursor advanced by exactly `+ 1` per gap; and `String.count` counts grapheme
clusters while `NSRange` addresses UTF-16 code units, so ligatures drifted it further. Both
under-count in the same direction, so the range stayed **in bounds** and PDFKit kept returning
bounds, for different text than the word being positioned. The word appended to the line was right
and its recorded coordinates were not. The range now derives from the `Substring`,
`NSRange(word.startIndex..<word.endIndex, in: pageString)`, where `in: pageString` is load-bearing.
`[evidence_level: code_verified+test_verified, confidence: exact, evidence_source: SpatialOffsetArithmeticTests]`

**Two branches returned a materially worse result and said nothing**, which is why a two-column
extraction defect had to be diagnosed by inference across three sessions rather than read off a
trace:

1. `guard spatialLines.count > 3` returns nil, sending the caller to raw `page.string`, which
   interleaves columns by construction. Both call sites read `... ?? text`, so a nil return was
   indistinguishable from a success.
2. When `detectColumnBoundaries` returns empty, the page is read as a single column, sorted by Y
   alone, and returned **non-nil**. Genuinely single-column pages and multi-column pages whose
   boundaries were missed both land here and cannot be told apart from inside the function; in the
   second case a Y-only sort interleaves the columns, because a left line and a right line at the
   same height sort adjacent.

Both now log. The selected `PageProcessingStrategy` is also logged per page, and equal-Y ties break
on X ascending, because `sorted(by:)` is not stable in Swift and the same page could previously
extract differently on two runs. **The instrumentation was the point of that change**, and it is
what made the attribution below possible.
`[evidence_level: code_verified, confidence: exact]`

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

### Audio and video: the failure mode is verified, transcription itself is not

*(5.8, 2026-11-03.)* A development build records which engine transcribed a recording (`speech.transcribe`: `SpeechAnalyzer` with its word count and confidence, or `SFSpeechRecognizer` with its language) and each import stage a file reaches (`import.stage`, with its type and whether the app was in the background) in `VerificationJournal`, so a device's transcription can be read off it. `[evidence_level: code_verified, confidence: high]`

*(5.8, 2026-11-03, later.)* `import.stage` also carries the file's size, the process's memory footprint, whether the item is a rebuild and, at the end, how many documents the library already held; `import.enqueue` whether the target is the guide library, the plan's counted documents and VoiceOver. New: `import.mainThreadLag` (the longest main-thread stall while `processDocument` ran, from the Debug watchdog), `import.enrichmentDeferred` and `import.deferredEnrichment` started/ok with the tag count, `import.pageComplexity` (pages, scans, tables, pages the Vision pass ran on), `import.figureDescribed`, `translation.text` (languages and the session's requested strategy, `preferredStrategy`: the preference it was made with, not what the system used), `speech.transcribe` with its language code, `embed.batch` (model, passages, passages a second, background) and `embedding.warmup`, `import.drop` and `library.paste` (counts by kind). Counts and case names only. `[evidence_level: code_verified, confidence: high]`

`say` fails from an agent shell (`-241`), so no *speech* fixture can be authored there. A silent WAV was used to check the failure mode instead, and that part is settled: ingesting audio with nothing to transcribe **throws in about 76 ms** rather than yielding an empty document that gets indexed as a success. `[evidence_level: test_verified, confidence: exact, evidence_source: IngestionFormatCoverageTests testSilentAudio, 0.076s]`

One cold-start caveat, recorded because it cost a run. On the **first** attempt of the session `SpeechAnalyzerService` logged `Starting analysis: silence.wav (1s)` and had not returned when that run was terminated for unrelated reasons; the elapsed time was never measured, so "it hung" is an inference and not an observation. Every subsequent attempt threw immediately. The plausible reading is one-time framework or model preparation. The test caps the wait at 60 s and reports a timeout as a distinct outcome so a genuine stall would be visible rather than taking the suite down.

**Still uncovered: whether transcription of real speech works at all.** No automated test exercises `.mp3`, `.wav`, `.mp4`, `.mov` or `.m4a` with actual speech in it. That needs a committed sample or a human with an audio session.

**5.7: recordings go to `SpeechTranscriber` first (written 2026-10-09).** `SpeechAnalyzerService` kept its use of `SpeechAnalyzer` behind `#if canImport(SpeechAnalyzer)`. No module has that name (the type is in `Speech`), so the condition was never true, the code under it never compiled, and every recording was transcribed by `AudioTranscriptionService` with `SFSpeechRecognizer`. The code under the condition also called methods the framework does not have. From 5.7 `analyze` tries `SpeechAnalyzer` with a `SpeechTranscriber` module (both iOS 26 and macOS 26, on device) and uses the older recognizer when that path returns nothing to use: Speech Recognition is not already allowed for the app (the framework asks no permission to transcribe a file, but the app keeps to the answer the person gave; the older path is the one that asks), the transcriber is not on the device, the language is not supported, the language's model would have to be downloaded (the import does not start a download), the file does not open as an `AVAudioFile`, or the attempt throws. `[evidence_level: build_verified, confidence: high, evidence_source: SpeechAnalyzerService.swift performSpeechAnalysis and analyze; the Speech interface in the Xcode 27.0 SDK]`

The same code shape was run as a command-line probe on a Mac (macOS 27.0) that day, on files written by `say -o` (which did work from an agent shell when writing to a file): 13.2 s of AIFF speech came back in 0.4 s as three utterances with their times and a confidence of 0.94 to 0.97 ("Rent is due on the 1st day of each month, a late charge of $75 applies after the 5th day."), an AAC `.m4a` came back in 0.1 s, and two seconds of silence came back in 0.05 s with no utterances, which `DocumentProcessor` turns into the same thrown error as before. `AssetInventory.status` read `supported`, not `installed`, on that Mac while the model was installed and working, so the test for a missing model is `assetInstallationRequest` returning a request. `[evidence_level: measured, confidence: medium, evidence_source: a swiftc probe on macOS 27.0, 2026-10-09; one machine, English only]` Not run: the app itself on a recording, an iPhone, a video container (`.mp4`, `.mov`), a language other than English, a recording of more than a few seconds. The transcriber writes numbers as digits ("60 days", "$75"), which the older recognizer may not; that changes what a transcript's passages contain.

**5.7 on iOS 27 and macOS 27: the asset input, a track at a time (written 2026-10-14).** `performSpeechAnalysis` reads the recording through `AssetInputSequenceProvider` (new in the 27 SDK), which takes any audio track AVFoundation decodes, and tries the audio tracks in order until one holds speech (`transcribeEachTrack`). A track that fails is passed over, and what it had transcribed is cleared from the live transcript the import screen shows; when no track held speech and one failed, that failure decides, and the file is opened as an `AVAudioFile` and its first track read, which is also the path before 27. Each track gets a transcriber of its own. `[evidence_level: build_verified, confidence: high, evidence_source: SpeechAnalyzerService.swift performSpeechAnalysis, transcribeEachTrack, transcribe]`

Why, measured with a probe of the same calls on macOS 27.0 that day, on `say` output made into seven files (`BenchmarkRuns/2026-10-14-asset-transcriber-probe`): an MP4 with Opus audio opened as an `AVAudioFile` and then failed to read with OSStatus -1, which in the app would have sent it to the older recognizer, and the asset input transcribed it; a MOV with a silent first audio track and the speech on the second came back with no utterances from both single-track inputs and with all three from reading each track (0.22 s); AIFF, AAC `.m4a`, MP3, MP4 and MOV with one track gave the same three utterances either way in about 0.14 s for 7 s of speech. `[evidence_level: measured, confidence: medium, evidence_source: assetprobe.swift and results.txt in that folder; one machine, English only, synthetic speech]` Not run: the app on a recording, an iPhone, a recording made by a phone or a screen recorder, a long file with a silent first track (the silent track is transcribed in full before the next is tried).

### Pictures: from 5.7 the model is shown the image it describes (written 2026-10-09)

`ImageUnderstandingService.generateAIDescription` writes the sentence or two that makes a figure, a chart or a photo findable by search. It is called for every image `analyzeDocumentImages` finds in a document and for an imported image file. Through 5.6 it never sent the image: the prompt held the labels Vision's classifier gave the image, any caption, the text recognised in it and the text around it, and the model was asked to describe a picture it had not been shown (the code carried the note "For now, we use text context since image attachment API may vary"). On iOS 27 and macOS 27, when `SystemLanguageModel.default.capabilities` contains `.vision`, a request in a session of its own attaches the image (`Attachment`, moved to the origin and scaled so its longest side is at most 1,024 pixels) with a prompt that asks for what is visible and offers the page's notes "only where they agree with the image"; the answer is capped at 256 tokens. A logo, an image whose shorter side is under 96 pixels after scaling, a moment when the system has asked apps to scale back, and a failed request all fall through to the text-only request, which is unchanged and runs in its own session. A failed image request therefore costs that image two generations. `[evidence_level: test_verified for the sizing and the prompt, build_verified for the request; confidence: high; evidence_source: AttachedImageDescriptionTests; ImageUnderstandingService.swift describeAttachedImage; the FoundationModels interface in the Xcode 27.0 SDK]`

Measured as a command-line probe on a Mac (macOS 27.0) on 2026-10-09: the on-device model reported the vision capability, and a 640 by 420 bar chart drawn for the test came back in 3.0 s (293 input tokens, 77 output) as "The figure is titled "Units shipped per year" and shows the number of units shipped per year from 2023 to 2025. The values shown are 120 units in 2023, 200 units in 2024, and 290 units in 2025.", which is what the chart showed. `[evidence_level: measured, confidence: medium, evidence_source: a swiftc probe, 2026-10-09; one image, one machine]` Not measured: the app importing a document with figures, an iPhone, what a large image costs in tokens, how much longer an import with many figures takes. There is no cap on how many of a document's images are described, as before.

The commented-out figure block in `StructuredDocumentParser.swift` ("Multi-Modal Figure Extraction", which would read `document.figures`) calls `VisualCaptioningService`, which was removed in 5.7 on 2026-10-20 because nothing referenced it; the descriptions that run are the ones above. `[evidence_level: code_verified, confidence: high, evidence_source: StructuredDocumentParser.swift, the block after the paragraph loop; grep for VisualCaptioningService]`

---

**Codes in a picture are read by Vision, not by the model's eye (added 2026-10-15, 5.7).** Shown a QR code, the on-device model wrote a link the code did not hold: "https://www.apple.com" for one holding "https://example.com/manual/X-200", in two runs on a Mac (macOS 27). `ImageUnderstandingService.readCodes` now reads every barcode and QR code in an image with Vision's `DetectBarcodesRequest` before it is described (`analyzeOneImage`, `analyzeStandaloneImage`, and `generateAIDescription` for the other callers), and the codes go first in the image's recognised text (`textWithCodes`), so the passage holds them and the prompt's 500-character cut keeps them. The prompt tells the model never to write what a code holds unless the notes list it. Where Vision's reader cannot run (the iOS Simulator cannot create it), the session gets Apple's two tools for an attached image instead, `getText` (OCRTool, 193 tokens of the window) and `readBarcodes` (BarcodeReaderTool, 198 tokens), with the image attached under the label "figure": unlabelled, the model's call named "QR Code" and found nothing. Measured on the Mac on 2026-10-15: with the tool, the model called `readBarcodes` and wrote the right link, in 25.5 s against 5.1 s without it, which is why Vision reads first; Vision read the code in 2.5 s on its first request of the run and a picture with no code in 12 ms. `[evidence_level: measured (swiftc probes on macOS 27, one image), test_verified for the prompt and the merging (ImageCodeReadingTests; Vision's reading skips in the Simulator); confidence: medium; not measured on an import on a device]`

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

**From 5.7 the whole text goes through the detector too** *(added 2026-10-14)*. From iOS and macOS 26
any string can (`StringProtocol.dataDetectorMatches`, in the same `DataDetection.swiftinterface`), so
`DocumentProcessor` runs `StructuredDocumentParser.detectedEntities(inText:characterLimit:)` on the
document's chunkable text after chunking, off the main actor, over the first 1,000,000 characters
(`textEntityCharacterLimit`), with the regex sweep for types the detector found none of, and merges
the matches into `lastDetectedEntities` without repeats; the library's vocabulary learns them as it
learns the cells'. Paragraphs, pages read from their PDF text layer, and text files are covered that
way; chunk metadata still carries no per-chunk entity list. Measured on the Mac on 2026-10-14: 0.7 to
1.1 million characters a second, and a test sentence gave two phone numbers (one British), a postal
address, an amount in euros, a flight number, a link and a date. `[evidence_level: measured for the
speed and the sentence, test_verified (TextEntityDetectionTests), confidence: medium]`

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

`[evidence_level: code_verified, confidence: exact, evidence_source: StructuredDocumentParser.swift extractDetectedData/entity(from:in:)/patternEntities; iPhoneOS27.0.sdk DataDetection.swiftinterface SemanticDetails; Vision.swiftinterface DocumentObservation.Container.Text.detectedData]`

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

*(Note 2026-10-20: superseded. The camera became reachable in Debug builds on 2026-09-11 and was kept to
them on 2026-09-13. From 5.7 this service compiles only in Debug builds as well, because its one caller,
`DocumentCaptureView`, does, so a Release build carries none of it. Removed 2026-11-06: `DocumentCaptureView` was deleted as unused, so `LiveObjectDetectionService` now has no caller; it stays in the source behind `#if DEBUG`. `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rn "LiveObjectDetectionService" OpenIntelligence (its definition and a comment in ChatScreen+Body.swift:252 only), LiveObjectDetectionService.swift:12, DocumentCaptureView.swift@b914298b:488]`)*

`[evidence_level: build_verified, confidence: high, evidence_source: LiveObjectDetectionService.swift; request and observation shapes read from iPhoneOS27.0.sdk Vision.swiftinterface 2026-09-11]`

## 3. Chunking & Token Gating

### Semantic Chunking
- Raw text is chunked using [SemanticChunker.swift](../OpenIntelligence/Services/Document/Chunking/SemanticChunker.swift). It runs adaptive windows (default size $\le 310$ words) with an overlap counted in words (from 5.7 the word tokenizer's words, as the cap on a window's size, `maxSize`, is; the window's target size is counted in runs of text between spaces, as the overlap was through 5.6; corrected 2026-10-17). A passage that reaches the end of the text ends the cut; through 5.6, and in 5.7 until 2026-10-17, the loop stepped back for the overlap there too and cut it again as a last passage lying wholly inside the one before. `[evidence_level: code_verified, confidence: high, evidence_source: SemanticChunker.swift advancePosition, which steps back `overlap` words from the end of a chunk; corrected 2026-10-09, this line said "character overlap"]`

**The sizes, corrected 2026-10-20 against the working tree.** 310 words is the ceiling, not the size a passage aims for. `processDocument` gives the chunker four numbers. The target is the library's window or the file type's preset, at most 260 words (`maxTargetSize`). A passage is at most 310 words (`safeMaxSize`). The overlap is at most 50 words (`maxOverlap`). The minimum is `max(preset, 60)` words: 80 for PDFs, text, images and CSV, 100 for Office files and recordings, and 60 for code and JSON, lowered to 60 by a dense-precision plan and raised to 100 by an elastic one. The pre-scan's plan (280 to 420 words, 50 to 70 of overlap) is at or above the clamp. The pre-scan saves a plan before each import of a PDF or of a file that reads as UTF-8 text, and the plan stays on the library for the imports it cannot preview, so once a library has one, every import into it is cut at a 260-word target with a 50-word overlap. A text shorter than the minimum becomes one passage, and a passage under 15 words is merged into the one before it, which can take that one past 310 words before the token split (§3, Token Limit Enforcement). `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+Import.swift:403-428, SemanticChunker+Chunking.swift:62-141, 180-201, 263-266, 528-566, AdaptiveEmbeddingOptimizer.swift:288-338, RAGService+Import.swift:618-648, RAGService+SelfTuning.swift:77-108]`

**Where it runs, what it costs and where it stops, corrected 2026-10-09 for 5.7.** An 88.50 MB `.jsonl` (92,730,215 characters) imported on an iPhone 16 Pro Max froze the app and iOS ended it: termination 0x8BADF00D, the scene-update watchdog, with the main thread inside `findOptimalChunkRange`. The file's pipeline trace gives the time each step held: text cleanup 57 s, the full-text store 16 s, the chunker's heading pass 30 s, its topic-word pass 17 s, its table pass 4.6 s, and 2.2 s for the first chunk. `[evidence_level: measured, confidence: high, evidence_source: the device's crash report and pipeline trace of 2026-10-09 16:31 to 16:34 PT; copies of the two reports are in BenchmarkRuns/2026-10-09-chunker-large-text, which git ignores]` Three things were wrong, and each is changed:

1. **Cost.** For every chunk the chunker split the whole rest of the text into words, measured the distance to the end of the text twice, and measured the chunk's two offsets from the start of the text, so the time grew with the square of the document. The split now stops after `targetSize` words, the distances are bounded walks, and the loop keeps the offsets as it moves. The chunks are unchanged: 75 runs of the code before and after (15 texts, four configurations each, and one run each with page ranges; 7,719 chunks) gave the same SHA-256 over every chunk's text, parent window and metadata, with Swift's hashing fixed on both sides (`SWIFT_DETERMINISTIC_HASHING=1`; without it the top-keyword list of a chunk varies from run to run of the same code, and nothing else did on the text that was checked field by field). On an Apple M3 Pro, generated JSON Lines text, before and after: 5.08 s and 3.22 s at 0.5 million characters, 13.94 s and 6.47 s at 1 million, 42.41 s and 13.30 s at 2 million, 148.52 s and 26.38 s at 4 million. `[evidence_level: measured, confidence: high, evidence_source: the harness and its outputs in BenchmarkRuns/2026-10-09-chunker-large-text]` What is left is about 8 ms a chunk on that Mac, nearly all of it the per-chunk language work (entities, keywords), and the three whole-text passes above, which were not made faster.
2. **Thread.** `SemanticChunker` is `nonisolated`, and `processDocument` calls `SemanticChunker.chunkTextOffMainActor` and `normalizeOffMainActor`, which run chunking and text cleanup on the concurrent pool. The chunker reports every 25 chunks, the status line reads "Chunking 42% (1,250 passages)", and a cancelled task stops it at the next chunk; `processDocument` then removes the full text it had stored. A report reaches the import queue only when the percentage changes, and through the rich handler alone, because a status sent to both handlers moves the queue item between the Extracting and Chunking stages, and each stage change is a haptic, a saved queue and a Live Activity update. `[evidence_level: test_verified for the off-main run cutting the same chunks, the progress order and cancellation, build_verified for the processor's calls, confidence: medium, evidence_source: SemanticChunkerLargeTextTests; DocumentProcessor.swift processDocument]` Not seen on a device. Still on the main actor, each one pass over the document, with a yield between the ones before the chunker: the whole-text counts, the category check, `enforceTokenLimitOnChunks` and the coverage check. `createStructureAwareChunks`, the path for PDFs and Office files whose structure survived, calls the chunker for long paragraphs and still does so on the main actor.
3. **Limit.** One document may have 50,000 chunks (`SemanticChunker.maxChunks`). Through 5.6 the loop stopped there and said nothing, so the rest of a longer text was never indexed. The chunker now records and logs it (only when words are left after the furthest chunk), and on the import path the document is refused: `DocumentProcessingError.tooManyPassages`, with the stored full text removed. When there are more words than 50,000 chunks of `maxSize` words can hold (`exceedsChunkLimit`), that is known from the word count, before the whole-text passes; and for a text over about 31 MB that this chunker will take, `processDocument` counts the words before the cleanup pass and before anything is stored, so the refusal comes first. `[evidence_level: test_verified for the chunker and the rule, build_verified for the processor's early count, confidence: medium, evidence_source: SemanticChunkerLargeTextTests; SemanticChunker.swift chunkText; DocumentProcessor.swift processDocument]` A text file that large is refused; it is not split into several documents and it is not streamed.
4. **Memory, added later on 2026-10-09.** With the cost fixed, the same file got far enough to show a fourth thing. Cutting a chunk hands its text to Foundation and NaturalLanguage several times, and what those calls leave behind is released only when an autorelease pool drains. Neither chunk loop had a pool, so about 123 KB a chunk stayed until the loop ended. On an Apple M3 Pro, generated JSON Lines text, peak footprint before and after a pool for each chunk: 107 MB and 22 MB at 1 million characters, 203 MB and 31 MB at 2 million, 392 MB and 47 MB at 4 million. On the iPhone two imports of the file ended at chunk 19,734 and chunk 19,755, with no crash report and no expiry in the trace. The chunks are unchanged (the same 75 digests). The trace now gets the first 40 chunks line by line and after that one line a thousand chunks; four lines a chunk had turned the file over about every ten seconds. `[evidence_level: measured for the footprints and the equality of output, inferred for memory being what ended the device runs, confidence: high for the measurement and medium for the device cause, evidence_source: the harness in BenchmarkRuns/2026-10-09-chunker-large-text; SemanticChunker.swift, both chunk loops; the device's pipeline traces of 2026-10-09 18:50 and 20:16 PT]`

**A passage ends at the end of a word, corrected 2026-10-20 for 5.7.** The end of a passage is put at the nearest sentence end within 100 characters of its target (`findNearestSentenceEnd`), found with `NLTokenizer` over that window. The tokenizer cannot see past the window, so its last sentence always "ended" at the window's edge, and where no sentence ended inside the window, in a run-on line, a list, code or JSON records, that edge was chosen and the passage ended inside a word. The window's edge now counts only where a sentence really ends (`SemanticChunker.canEndSentence`: the text's end, a line break, or a sentence's end mark with a space after it), the mirror of what 2026-10-17 did for passage starts (`canStartSentence`); with no sentence end near, the end moves to the nearest space within 100 characters (`snappedToWordBoundary`). The window kept as a passage's parent (`buildParentContent`) takes the same fallback at both edges, where it took the raw offset. A passage over the word cap (`maxSize`) was trimmed at its last tokenizer word, which in text with few spaces lies inside a run such as a JSON record; the trim steps back to the last space when one is within 200 characters, inside an ASCII run only. New imports only: the chunker's recipe in the embedding fingerprint has no version term, so libraries already built are not flagged. `[evidence_level: test_verified (SemanticChunkerTests: testNoPassageEndsInsideAWord on a run-on line and on JSON records, testWhereASentenceCanEnd, testSnappingToAWordBoundary), confidence: high for text with spaces; a token longer than 100 characters is still cut where it is, evidence_source: SemanticChunker.swift findNearestSentenceEnd, canEndSentence, snappedToWordBoundary, buildParentContent]`

### Structure-Aware Chunking
- When structured tables or lists survive the parsing phase, they are preserved as atomic chunks to prevent layout breakage, ensuring that data cells are not separated from their column headers during retrieval.
- **Corrected 2026-10-20 against the working tree:** a table is one passage only up to 380 words (`maxAtomicWords`). A larger table is split by its rows, the header row repeated in each part, and each part marked `[Part N]`. Every table also gets a second passage, a summary of the table written by the code (`tableSemantic`), and some tables one passage per row as well. A figure is held to the same 380 words. A structured list is not kept whole: each of its items becomes a passage of its own, and a list the parser did not mark atomic is cut with the prose around it. The 430-token split below can still cut any of these. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+StructureChunks.swift:57-61, 140-274 (tables), 277-308 (list items), 310-366 (figures), 90-96 (other lists), 515-706 (row split, header kept)]`
- **A structured passage's parent is its section's title, corrected 2026-10-19 for 5.7.** A prose passage stores the window around it as `parentContent`; a table, list or key-value passage stores its section's title there (`DocumentProcessor`, `parentText: currentSectionTitle`), a label rather than a window. Readers that took `parentContent ?? content` read such a passage as its title alone, so a table's rows never reached the model or the checks. Readers use `DocumentChunk.contextText` from 5.7, which keeps the parent only when it holds the passage; what is stored is unchanged. In the 60-page test PDF's library 238 of 520 passages were of this kind. See `Docs/RETRIEVAL_PIPELINE.md`, "A table's passage is read as its rows". `[evidence_level: measured (store metadata, iOS 27.0 Simulator, 2026-10-19), code_verified, confidence: high, evidence_source: DocumentProcessor.swift, DocumentChunk.swift]`

### Token Limit Enforcement
- Before indexing, `DocumentProcessor.enforceTokenLimitOnChunks` counts each chunk with the embedding model's own tokenizer (`embeddingTokenizer`, loaded by `AutoTokenizer.from(directory:)` from the `swift-tokenizers` package) and splits any chunk over `safeTokenLimit`: 430 tokens, the model's 510-token limit less 80 reserved for the contextual prefix. Without the tokenizer it estimates 3 characters per token. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor.swift:473, 543, DocumentProcessor+TokenLimits.swift:29-36, 48-57; corrected 2026-09-28, the line named BertTokenizer, which left the code on 2026-07-01 in 8bc68d3]` *(Re-read 2026-10-20 in the working tree, unchanged in substance: the limits are at DocumentProcessor+TokenLimits.swift:29-36, `enforceTokenLimitOnChunks` at DocumentProcessor+TokenLimits.swift:79-143 runs at DocumentProcessor+Import.swift:580, after the cut and before the embedder, and a passage over 430 is cut into `[Part N]` parts of at most 420 tokens at DocumentProcessor+TokenLimits.swift:208-230.)* `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+Import.swift:580, DocumentProcessor+TokenLimits.swift:29-36, DocumentProcessor+TokenLimits.swift:79-143, DocumentProcessor+TokenLimits.swift:208-230, read 2026-10-20]`

---

**A cut passage keeps its own text, corrected 2026-10-09 for 5.7.** `splitOversizedChunkByTokens` split a passage over the limit at every ".", "!", "?" and line break and joined the pieces with ". ". The stored passage then read "$75. 50" for "$75.50" and "Lease. pdf" for "Lease.pdf", every "?" and "!" became ".", and every line break became ". ", in every format. `OversizedChunkSplitter` (`Services/Document/Chunking/OversizedChunkSplitter.swift`) now builds each part from the passage's own lines, cuts a line that is too long at its sentence ends with `AnswerSentenceSplitter`, a sentence that is still too long between words, and a run with no space that is too long by itself (Chinese or Japanese prose, a base64 block) by characters. The one change to the text is that the whitespace between two sentences of a line that had to be cut becomes one space. Parts are still marked `[Part N]`. A document imported before this keeps its stored text until it is imported again. `[evidence_level: test_verified, confidence: high, evidence_source: OversizedChunkSplitterTests on an iOS 27.0 simulator, 2026-10-09; DocumentProcessor.swift splitOversizedChunkByTokens]` How often a chunk exceeds the limit in real documents has not been counted.

## 3.5 Stage conservation, added 2026-08-28

Three guards now sit on this path, and they answer different questions. Confusing them is how the
third one came to exist.

| Guard | Asks | Blind to |
|---|---|---|
| `verifyTokenizerCounts` | does the token counter vary with its input? | anything after tokenisation |
| `verifyContentCoverage` | did the finished chunks keep the extracted text? | **which stage** lost it |
| `IngestionStageLedger` | did each transition conserve its input? | anything outside `DocumentProcessor` |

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

### Localising a loss to its stage

`verifyContentCoverage` is a single end-to-end comparison across four stages: the structure-aware
path or the semantic fallback, then `sanitizeProcessedChunkMetadata`, then
`enforceTokenLimitOnChunks`. It can say text was lost and cannot say where, which leaves a bisect by
hand.

[IngestionStageLedger.swift](../OpenIntelligence/Services/Document/Processing/IngestionStageLedger.swift)
records each transition separately and gives each one a band, so a loss names its own stage:

| Transition | Band | Why |
|---|---|---|
| extraction → chunked | ≥ 0.98 | overlap repeats text so the ratio may exceed 1.0; normalisation trims a little |
| chunked → sanitized | exactly 1.0 of characters | that pass rebuilds `ChunkMetadata` and never reads or writes `chunk.text` |
| sanitized → token-limited | at least 0.99 of **words** | that pass splits rather than truncates, but it is not character-preserving |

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

The ledger also flags a run where every chunk came out the same length past three chunks. A stage
that has stopped varying with its input can still conserve characters in aggregate, so no ratio sees
it; this is the same argument `verifyTokenizerCounts` makes one layer down, applied to the chunker.

Every reading counts `chunk.text` directly and never `chunk.metadata.characterCount`. A defect in a
counter is one of the things being hunted, and auditing a stage with the count that stage recorded
makes the audit agree with the bug.

**Not covered:** chunking → embedding and embedding → index. Both live in `RAGService.swift`, outside
the `Services/Document/**` edit boundary the RepoOS router sets for ingestion work. They are the
natural next pass.

`[evidence_level: code_verified + test_verified, confidence: exact, evidence_source: IngestionStageLedgerTests, 10 cases]`

## 4. Dual Index Storage

> **5.8 (2026-11-12):** the bundled embedder is IBM's `granite-embedding-small-english-r2` on Core ML (384 dimensions, CLS vector, two fixed-shape functions `len256` and `len512`), replacing MiniLM-L6-v2, which was trained on MS MARCO (non-commercial terms). The Core AI copy is retired and every platform embeds with Core ML. A library whose vectors came from another model is cleared and rebuilt once (`EmbeddingModelRecord`). Statements below that name MiniLM describe the pipeline through 5.7. `[evidence_level: code_verified, confidence: high]`

Once chunks are generated and validated, they are written to two separate storage engines:
1. **Lexical Index:** Stored in SQLite FTS5 via [SQLiteFullTextService.swift](../OpenIntelligence/Services/Storage/SQLiteFullTextService.swift). BM25 column weights prioritize section titles and entity tags.
2. **Vector Index:** Dense query vectors (384-dimensions) are generated on the device by the bundled MiniLM model, through its Core ML copy (`EmbeddingModel.mlpackage`) or its Core AI copy (from 5.7 a new library uses Core ML on iPhone and iPad and Core AI on macOS 27), and stored in [BNNSVectorDatabase.swift](../OpenIntelligence/Services/VectorStore/BNNSVectorDatabase.swift) using Cosine Similarity.
Both indexes are isolated by `container_id` to enforce library boundaries.

*Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):*

- **The keyword store is written twice, the first time before the chunks exist.** The whole cleaned document goes into the `documents` table before the text is cut, with one row per page in `document_pages` for a multi-page PDF or a batch of a large one. A single-page PDF and every other file get no page rows, a file imported in pieces stores its whole text once at the end, and an XML file over 50 MB stores the joined text of its passages. One row per passage goes into `chunks` after the vectors are stored (§1, "The order the code runs", steps 8, 9 and 17). All three are FTS5 tables with `tokenize='porter unicode61'`, so words are stemmed and case-folded ("running" matches "run"), not matched exactly. They are in one file, `fulltext.sqlite`, and the libraries share them through a `container_id` column (the file's header comment, "separate tables per container", is out of date).
- **BM25 weights section titles and section paths, not entity tags.** `chunks` indexes `section_title`, `section_path` and `content`, and a search weights them 10, 5 and 1. There is no entity column.
- **The vectors are passage vectors**, one per passage: 384 numbers from MiniLM-L6-v2, or 512 from `NLEmbedding` when it stands in, each computed over the `"[file name] [section]"` prefix and the passage together. A question is embedded with the same model when it is asked.
- **The vector store is one flat file per library, searched by brute force.** The vectors are kept in arrival order (`storeBatch` appends them to buffers in memory), and each save (`persist()`) rewrites the library's `_vectors.bin` (raw Float32), `_norms.bin` and `_meta.json` whole, each to a temporary file moved into place, vectors first. There is no index, no quantisation, no clustering and no grouping by topic. A search computes the cosine similarity of the question with every vector in the library, with Metal on the GPU from 1,000 vectors when the device allows it and with vDSP on the CPU otherwise, then sorts out the top K. It is not an HNSW index: VecturaKit is not a dependency, so the `vecturaHNSW` store kind falls back to this store, and the "HNSW index" in `HybridSearchService`'s comments (lines 10 and 1198) describes nothing in the build.
- **A stand-in embedder clears the library.** When the library's provider can't be loaded at import and another provider stands in, the library is switched to the stand-in and its vectors are cleared before the import goes on (§1, step 4).

`[evidence_level: code_verified, confidence: high, evidence_source: SQLiteFullTextService.swift:15, 87-94, 191-196, 242-255, 321-328, SQLiteFullTextService+Chunks.swift:714-735, DocumentProcessor+Import.swift:133-143, 337-365, RAGService+TextStreaming.swift:320-321, BNNSVectorDatabase.swift:26-41, 1036-1091, 1104-1201, VectorStoreRouter.swift:154-172, Package.resolved and project.pbxproj, which name no VecturaKit, RAGService+Import.swift:497-545, 1205-1209]`

---

## 5. Performance Optimizations & Checkpointing

### Zero-Copy CGImage Processing
- To reduce memory allocations and CPU overhead during structure-aware parsing and OCR fallbacks:
- Bypasses raw pixel drawing and PNG serialization passes.
- Converts preprocessed `CIImage` instances directly to raw `CGImage` pointers utilizing `CIContext`.
- Vision's `RecognizeDocumentsRequest` and `RecognizeTextRequest` perform analysis directly on the raw `CGImage` memory block, accelerating extraction by 30%+ and avoiding OOM memory spikes.

### macOS page rendering, corrected 2026-08-29

- **The page classifier draws the page on the Mac, changed 2026-10-14 for 5.7.** `PageComplexityAnalyzer.renderPageForAnalysis` returned nil outside UIKit, so on the Mac its Vision pass (images, tables, charts, figures that the text layer does not show) never ran, and a page could be classed simple on the Mac and not on an iPhone. The Mac branch now draws the page into a Core Graphics bitmap at the same 2x scale, without the flip UIKit needs. `[evidence_level: build_verified for the Mac, confidence: medium, evidence_source: PageComplexityAnalyzer.swift renderPageForAnalysis; the same PDF has not been compared on both platforms, which is what closes backlog row 3cb49a74d54f81fbb47cec6d8ed526d8]`
- **Import summaries are written without tools, changed 2026-10-14 for 5.7.** `DocumentSummaryService` built its model configuration without `disableTools`, so each summary written during an import was handed the six library tools; it now sets `disableTools`. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentSummaryService.swift]`
- **Import summaries are written with fixed sampling, changed 2026-11-23 for 5.9.** `DocumentSummaryService` called `respond(to:)` with the framework's default sampling, so one file imported twice got two summaries, which are stored and searched; it now passes `GenerationOptions(samplingMode: .greedy)`, the form `HyDEService` uses. Each summary's log line carries a 64-bit FNV-1a fingerprint of its text (`DocumentSummaryService.fingerprint`), so two imports can be compared without the text. `[evidence_level: code_verified, confidence: high; whether two imports now match is measured by the answer test's runs]`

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

**Known remaining gap, not fixed here.** (Corrected 2026-11-04: fixed for 5.7. The `#else` branch of `renderPageForAnalysis` now draws the page into a Core Graphics bitmap context at 2x, so the Vision pass runs on the Mac; see the 2026-10-14 entry above. `[evidence_level: code_verified, confidence: exact, evidence_source: PageComplexityAnalyzer.swift:1056-1099]` The paragraph below describes 5.6.) `PageComplexityAnalyzer.renderPageForAnalysis` is
`#if canImport(UIKit) ... #else return nil #endif`, and both production call sites reach it through
`analyzeBatch`, which passes no `pageImage`. So Phase 4 of the complexity analysis — the Vision
refinement that merges `imagePresence`, `tablePresence`, `chartPresence` and `figurePresence` — never
runs on macOS, and `isMixedModeScanned` is permanently false there. Vision merges with `max(...)`, so
absent it macOS scores pages as *less* visual than iOS would, never more. Tracked separately; it is a
classification-accuracy defect rather than a performance one.

`[evidence_level: code_verified, confidence: exact, evidence_source: PageComplexityAnalyzer.swift:1056-1099 and :294-307; DocumentProcessor+PDFText.swift:571 and DocumentProcessor+StructuredParsing.swift:1227]`

### The live OCR request, corrected 2026-08-30

**The primary OCR path uses `RecognizeDocumentsRequest`, not `VNRecognizeTextRequest`.** An audit on
2026-08-29 asserted the opposite and was wrong. `extractStructuredPDFContent` routes every OS 26+
device — which is every shipping device — through `extractWithStructuredParsing` and on to
`StructuredDocumentParser`, which builds `RecognizeDocumentsRequest` directly and never calls
`OCRConfiguration.configureRequest`. The older `VNRecognizeTextRequest` survives in six places: the
text-layer validation sample, camera capture, `LayoutAwareExtractor`, and pre-26 fallbacks.

**2026-10-20, for 5.7:** each `VNRecognizeTextRequest` left in `Services/Document`, eight of them in `DocumentProcessor` (three), `ImageUnderstandingService`, `LayoutAwareExtractor`, `CoreMLRegionDetector`, `IntelligentDocumentProcessor` and `OCRConfiguration`, carries a comment saying why it stays: these move to Vision's Swift `RecognizeTextRequest` together, checked against the OCR fixtures in `IngestionFormatCoverageTests`, not one at a time. The camera's uses are outside the import path and Debug-only since 5.7. `[evidence_level: code_verified (a grep for the request in Services/Document), confidence: exact]`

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

**The function is deliberately reluctant.** It returns `nil` — meaning *keep all thirteen* — whenever
narrowing is not clearly safe: a primary detection at or below `0.8` confidence, an undetermined
language, an empty rough text layer (which is what a garbled-text-layer document produces), or a
detected language the curated list does not cover at all. The asymmetry is the whole design.
Narrowing wrongly costs recognition accuracy on text that is never recovered; keeping the full list
only costs time. A future edit that makes this eager would look like an optimisation and be a
regression.

Chinese narrows to **both** scripts. Coarse detection cannot separate Hans from Hant, and choosing
wrong there loses the text outright, so the prefix match keeps both. Eleven models dropped, not
twelve.

Both outcomes log at `info`, not `debug`:

```
[DocumentProcessor] OCR languages narrowed 13 -> 2 [en-US, en-GB] (detected English @ 0.98)
[DocumentProcessor] OCR languages NOT narrowed, keeping all 13 (detected Unknown @ 0.00)
```

The second line matters more than the first. A silent fallback to the most expensive setting is the
failure shape this repository keeps rediscovering, so the expensive path has to say so.

Call sites outside PDF ingestion — the camera capture path, `IntelligentDocumentProcessor` — pass no
`languages:` argument and are unchanged, because there is no prior text layer there to detect from.

`[evidence_level: code_verified, confidence: exact, evidence_source: iPhoneOS27.0.sdk VNRecognizeTextRequest.h:72; OCRConfiguration.narrowedRecognitionLanguages; DocumentProcessor phase 1.6; OCRLanguageNarrowingTests, 12 cases]`

**No performance figure is claimed.** The correctness argument stands on Apple's own text; the
speed argument is a plausible prior that only a device trace can settle, and the log line above
exists so that trace can attribute it.

### A text layer in a script Vision does not read *(added 2026-10-19, for 5.7)*

Before trusting a PDF's text layer, Phase -1 reads a sample page with OCR and compares the two sets of words; under
a Jaccard similarity of 0.15 the text layer is taken for a font-substitution cipher and every page goes to OCR. That
comparison means something only when OCR can read the page. Vision's text recognition (`VNRecognizeTextRequest`
revision 3, accurate) lists 33 languages in nine scripts on macOS 27: Arab, Cyrl, Deva, Hans, Hant, Jpan, Kore, Latn
and Thai. It has no model for Greek or Hebrew, and on a Greek page it returned Cyrillic and Latin look-alikes
("hayyúnon" for "εγγύηση"), so a correct Greek text layer scored 0.000, was judged a cipher, and the page imported
empty once the garbage filter had removed the OCR junk.

`OCRConfiguration.visionCanReadMostOf(_:)` is true unless a text has at least 20 letters and fewer than half of them
are in a script Vision has a model for (`scriptsVisionCanRead`, from Vision's `supportedRecognitionLanguages()` at
first use, mapped to scripts with `Locale.Language`, with those nine scripts as the fallback; that first call took 22
to 58 ms on an M3 Pro and a repeat 0.2 ms, measured with a probe on macOS 27, and the set is kept for the launch). It
is used twice:

- **Phase -1 picks its sample from pages that pass.** A document with any sampled page in a script Vision reads is
  checked with that page; one whose sampled pages all fail keeps its text layer: `Text layer kept without an OCR
  check: the sampled pages' letters are mostly in a script Vision's text recognition does not read`.
- **The page loop reads a failing page from its text layer** (`DocumentProcessor.readsTextLayerVisionCannotRead`),
  through PDFKit spatial extraction like a simple page, not through `LayoutAwareExtractor` and
  `StructuredDocumentParser`, which take their text from Vision: `Page N: read from its text layer, whose script
  Vision's text recognition does not read`. A right-to-left page (`OCRConfiguration.isMostlyRightToLeft`) keeps
  PDFKit's own order, because `spatialLineBreak` orders a line's words left to right; on macOS 27 PDFKit gave a
  Hebrew page drawn with Core Text in reading order. A page the classifier marks as a scan with a text layer over
  part of it (`isMixedModeScanned`) is not read this way: its text layer may be a stamp or a header over a scanned
  body that only Vision can read.

Still so, by design or not yet changed: a page read from its text layer gets no table or list structure from Vision;
a page under half in such a script, beside a table Vision reads, still has that script replaced by OCR; Persian and
Urdu, in Arabic script but not among Vision's languages, are still compared with Vision's Arabic reading; a scanned
page in Greek or Hebrew with no text layer still goes to OCR, and revision 3 cannot read it (`RecognizeDocumentsRequest`
was not probed); and a font named Symbol whose glyphs are Latin and which has no ToUnicode map extracts as Greek and
is now kept without a check.
`[evidence_level: test_verified (IngestionAccuracyTests: testAPDFPageOfGreekLinesImportsWithItsLines,
testAPDFPageOfHebrewLinesImportsWithItsLinesInOrder, testAScannedPageWithAGreekLineInItsTextLayerStillHasItsScannedTextRead,
testOCRChecksATextLayerOnlyInAScriptVisionReads; iOS 27 Simulator, 2026-10-19), measured (Vision's language list and
PDFKit's Hebrew order, probes on macOS 27 the same day); confidence: high for the mechanism, not seen on a device]`

### Page-Level JSON Checkpointing & State Persistence
- **Scope, clarified 2026-08-29: this applies only to `importLargePDFStreamed`, which is entered when
  `documentType == .pdf && fileSizeMB > 10` (`RAGService+Import.swift:233`).** Every PDF at or under 10 MB,
  and (until 2026-10-09) every non-PDF of any size, takes the non-streamed path and has no
  checkpoint at all. From 5.7 a text, Markdown or JSON Lines file over 8 MB has checkpoints of
  its own; see "Large text and JSON Lines, imported in pieces" below. Batch
  granularity is 15 pages, so a resume can redo up to 14 pages.
- **A restored item now reports the progress it kept, fixed 2026-08-29.** Queue restoration used to
  set `resumedItem.progress = nil` alongside `stage = .paused`, so a document that had already
  indexed 150 of 210 pages came back displaying nothing. The work was never lost, but the UI gave a
  user every reason to believe it was — and cancelling is the one action that genuinely destroys it,
  because discarding a queue item deletes the checkpoint directory while a restart does not.
  `DocumentProcessor.restoredIngestionProgress(for:knownPageCount:)` reads the state file during
  restore and supplies both the detail line and the progress fraction.

  Two properties of that reader are deliberate and worth keeping. **It never parses the document:**
  `restorePersistedIngestionQueueIfNeeded()` is `@MainActor` and runs during launch, so the page
  total is taken from the interrupted run's own persisted `metrics.pageCount` rather than from
  reopening a potentially very large PDF on the main actor. Its only I/O is one `stat` and one small
  JSON read. And **it distinguishes a corrupt state file from an absent one**: no checkpoint, a
  not-yet-started checkpoint (`lastCompletedPage == -1`), and a fingerprint that no longer matches
  all return `nil` silently because all three genuinely mean "nothing preserved", but a state file
  that exists and will not decode logs a warning, because that means a resume is about to redo work
  it did not have to. When the page total is unknown the fraction stays `nil` and the bar stays
  indeterminate rather than showing a fabricated 0%.

  `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService.swift restorePersistedIngestionQueueIfNeeded; DocumentProcessor.swift restoredIngestionProgress; RestoredIngestionProgressTests, 14 cases]`
- To prevent data loss and avoid reprocessing from page 1 during large document ingestion:
- Each page's intermediate `PageParseResult` is serialized to a Codable JSON format.
- Ingestion state and progress are tracked in a session-level `ingestion_state.json` file inside the checkpoints folder:
  `localCacheDir()/IngestionCheckpoints/<docFingerprint>/ingestion_state.json`
- `<docFingerprint>` is a SHA-256 of the file's name, its size and its first and last megabyte
  (`DocumentProcessor.computeDocumentFingerprint`, `fingerprintSample`), *changed 2026-10-21 for 5.7*. It was the
  file's path and modification date, which change when the queued copy is staged again: on the owner's iPhone an app
  update during a 913-page PDF changed the key (`0732812…` to `146c02f…` in the trace) and the 248 pages already read
  were read again from page 1. A file that cannot be read keeps the old key. `[evidence_level: test_verified
  (CheckpointFingerprintTests), measured (the owner's trace, 2026-10-21) for the defect, not yet re-run on the iPhone,
  confidence: high]`
- This state file persists a stable `documentId` (ensuring chunks are indexed under the same ID on resume), `lastCompletedPage` index, and accumulated counts (chunks, words, chars).
- If the queue is paused or the app restarts mid-ingest:
  1. The engine restores the stable `documentId` and counts from `ingestion_state.json`.
  2. The loop skips rendering, parsing, embedding, and storage tasks for any page batch where `endPage <= lastCompletedPage`.
- After successfully committing each page batch to the FTS5 index and vector DB, `db.persist()` is called to flush vector changes, and `ingestion_state.json` is updated atomically.
- Upon successful document indexing completion or user queue item discard, the temporary checkpoint directory (containing page checkpoints and the state JSON) is deleted.

### Authoritative Queue Dismissal & Automatic Repair
- Stop/X and paused-item discard add a bounded tombstone for each removed queue ID to the coordinated `ingestion_queue.json` state. The field is optional while decoding, so older queue files remain readable.
- `WorkspaceSyncService` merges tombstones before queue items. A matching stale local or shared item is filtered out, and a tombstone-only file is retained so an empty local queue can still defeat a stale iCloud snapshot.
- Empty-vector self-healing requests enter one sequential in-process scheduler. Stop/Discard persists per-library suppression in local preferences and the rebuild checks it before each safe document stage.
- A rebuild that has already removed a document completes the matching re-add before yielding, preventing cancellation from leaving catalog metadata partially deleted. A later explicit import or manual rebuild clears the suppression.
- **5.8, 2026-11-18: a rebuild's vectors are the newest copy.** The optimized rebuild (`reembedDocuments`, in place) dates each passage one millisecond after its own `createdAt` (`DocumentChunk.reembedded`; id, text and every other field kept), so it beats the identical iCloud copy and never outranks a later split of the document. The sync merge keeps the newer copy of a passage, so a rebuild is no longer undone by the iCloud copy's old vectors (`WorkspaceSyncService.mergeVectorChunks`); a passage stored without a time is the oldest copy. `[evidence_level: test_verified, confidence: high, evidence_source: VectorMergeKeepsReembeddedVectorsTests]`
- **5.8, 2026-11-03: a rebuild keeps the document.** `reembedDocuments` clears a document's passages and index entries with `removeDocument(_:keepPhysicalFile:forRebuild:)`, which leaves its record, its file and its id and records no deletion, then re-imports it with `addDocument(at:context:containerId:documentId:)` under the same id into its own library, on every import path (`processDocument(documentId:)`, `importLargePDFStreamed(documentId:)`, `importLargeTextStreamed(documentId:)`). The re-import replaces the record (`listImportedDocument`) and isn't skipped as already imported. Through 5.7 a rebuild removed and re-added the document under a new id, the recorded deletion reached the other device through iCloud and wiped its passages there, and the sync pass's sweep of unreferenced files could delete the kept file before the re-add. The library on screen no longer changes during a rebuild. A queued or running rebuild is published for the library's banner (`librariesWaitingForRebuild`, `libraryRebuildProgress`). `[evidence_level: test_verified (RebuildKeepsDocumentIdTests), not yet run across two devices, confidence: medium, evidence_source: RAGService.swift, RAGService+Streaming.swift, RAGService+TextStreaming.swift]`
- The tombstone history is capped at 512 newest IDs; a future explicit import receives a new ID and is not blocked by an older dismissal. `[evidence_level: code_verified, confidence: high_pending_runtime_validation, evidence_source: RAGService.swift, WorkspaceSyncService.swift, IngestionQueueOverlay.swift]`

### Streamed Ingestion Append Support
- To support progressive SQLite indexing during batch-based streaming ingestion:
- `SQLiteFullTextService.swift` implements optional `append` parameters on `store`, `storePages`, and `storeChunks` to bypass default UPSERT deletes.
- Document FTS5 text is combined iteratively with existing content, pages are inserted sequentially, and all batch chunks are appended.
- Page index numbers are aligned dynamically using the batch `pageRange` bounds offset to prevent page mapping collisions.
- **Every batch keeps its page rows, changed 2026-10-14 for 5.7.** `store(append: true)` clears the document's rows with `delete(for:)`, which removes its `document_pages` rows as well, and through 5.6 `storePages(append: true)` then added only the current batch's pages, so a PDF over 10 MB kept page rows for its last fifteen pages only. `DocumentProcessor.storeText` now reads the earlier rows (`retrieveAllPages`) before the text store and stores them again with the batch's own (`pageRows(keeping:adding:)`: a page the batch brings replaces the earlier row, so a batch stored again by a resumed import leaves one row per page). The fix is in the caller because `SQLiteFullTextService.swift` is a protected file; nothing in it changed. Its cost grows with the square of the page count. `[evidence_level: test_verified (PageRowsAcrossBatchesTests: three batches keep nine pages, a batch stored again keeps nine), confidence: high, evidence_source: DocumentProcessor.swift storeText, pageRows; not seen on a device]` A PDF imported before this keeps its last batch's pages until it is imported again. The appended text itself is still read whole and written back at every batch, so its cost also grows with the square of the document's length; that is not changed here.
- **Each page row carries its own page number, changed 2026-10-14 for 5.7.** Both PDF extractors insert the page-break sentinel only before a page that has text, so the pieces between breaks are the pages with text, in order. Through 5.6 `processDocument` numbered them by their place, so after a blank page every later row and `--- Page N ---` marker carried the number of the page before it, and corrective retrieval, which cites a page hit by its row's number, named that page. `DocumentProcessor.numberedPages(splitting:separator:pagesWithText:firstPageIndex:)` takes each piece's number from `PageInfo.pageTextRanges` (the pages with text, counted from 1 within a batch) plus the batch's first page, and falls back to the place only when the counts differ. A batch of one page is numbered too, so the last batch of a PDF whose page count leaves one page over keeps its row. `[evidence_level: test_verified (PageRowsAcrossBatchesTests.testPagesAreNumberedByThePagesThatHaveText), confidence: high, evidence_source: DocumentProcessor.swift numberedPages and the two page assembly loops; not seen on a device]`

- **Passage numbers carry on across batches, changed 2026-10-10 for 5.7.** `processDocument(pageRange:)` numbers each batch from zero, and the keyword index names a row `<document>_<number>`, so through 5.6 a later batch's rows that reused a number were not stored (the insert's result is not read). `importLargePDFStreamed` now renumbers each batch with `RAGService.documentNumbered` before it stores vectors or keyword rows. `[evidence_level: code_verified for the lost rows; test_verified for the premise, confidence: medium, evidence_source: RAGService+Streaming.swift, SQLiteFullTextService.swift, IngestionAccuracyTests]`

### Large text and JSON Lines, imported in pieces *(added 2026-10-09, for 5.7)*

**Why.** An 88.50 MB `.jsonl` with 189,579 records could not be imported on an iPhone 16 Pro Max. Read in one go it became a string of 92,730,215 characters, the app's footprint reached 2,830.73 MB during cleanup, and the import ended for memory with about a fifth of the text chunked. `[evidence_level: measured, confidence: high, evidence_source: the device's CPU report of 2026-10-09 18:47 PT and its pipeline traces; the record count is from a copy of the file taken for counting and not kept]`

**The library's embedding fingerprint, corrected 2026-10-19.** When this import, or a PDF over 10 MB streamed in batches (`importLargePDFStreamed`), fills a library from empty, it records the library's embedding fingerprint at the end, as the whole-file path does; through the first 5.7 builds only the whole-file path did, and the library's first question flagged it for a rebuild it did not need. The check is that the store holds exactly the passages the import wrote. `[evidence_level: code_verified, measured (iOS 27.0 Simulator trace, 2026-10-19), confidence: high, evidence_source: RAGService+Streaming.swift, RAGService+TextStreaming.swift]`

**Which files.** `DocumentProcessor.importsInPieces`: over 8 MB (`piecewiseTextBytes`) and a `.jsonl` or `.ndjson` file by extension, a text file, or a Markdown file; a `.json` file only above 64 MB, the size at which it is read as text already. The file must also be one whose line feeds are single bytes (`TextPieceReader.canBeCutAtLineFeeds`: no UTF-16 or UTF-32 byte-order mark and no zero byte in its first 4,096). Anything else takes the one-go path as before, a CSV, HTML, RTF or Office file of any size included.

**The loop** (`RAGService.importLargeTextStreamed`, in `RAGService+TextStreaming.swift`):

1. `TextPieceReader` memory-maps the file. A piece is about 2 MB and ends just after the last line feed inside that, or after the first one beyond it when a line is longer, so no line is split. A single line of plain text over 16 MB is cut at a UTF-8 character boundary; a JSON Lines record is kept whole up to the 64 MB the record reader takes, because a record cut in two is two lines that are not JSON, and every record after them would be numbered one too high.
2. The piece is written to `IngestionCheckpoints/<fingerprint>/piece/<the file's own name>` and given to `processDocument(textPiece:)`. With a piece, the processor numbers JSON Lines records for the whole file (`JSONRecordExtractor.Numbering`), packs short records into shared passages (`JSONRecordExtractor.packedRanges`, from one token count for each record; every passage is checked against the limit afterwards by the token enforcer, as for any import), and stores no document text: it hands the piece's cleaned text back.
3. The passages are embedded with the same prefix and token check as the streamed PDF import, through the embedder's progress path: sixteen at a time, with a cancellation check between, and the queue item updated every 96 ("Part 3 of 45: embedding 960 of 3,850 passages"). As one call, a piece of 3,850 passages took over two minutes on an iPhone and reported nothing; the system expired the background task thirty seconds after the app left the front, and the cancel was not seen until the call returned. Since later that night the slices are of 96 passages and the import makes them itself: each slice's vectors are appended to `piece_vectors.bin` in the checkpoint folder (`TextPieceVectors`, with `piece_vectors.bin.key` saying which piece, passages, vector size and embedder they belong to), so a piece that is stopped part-way reads them back and embeds only the rest. Progress reports inside a piece do not save the queue file (`savesQueue: false`), which is a coordinated write to a file iCloud may be syncing. Since 2026-10-10 the token check is `RAGService.embeddingText` in both paths: a passage that fits the embedder's window (`maxSafeTokens`, 512 for the bundled model) is embedded whole and one that does not is cut at the last character that fits, where before any passage over 500 tokens was cut to its first 1,500 characters with no log; each piece logs how many passages reach the window. While the import runs, iCloud sync skips this library's vector store (`WorkspaceSyncService.librariesWithUnfinishedImports`), which it used to decode whole after every piece. `[evidence_level: test_verified, confidence: medium, evidence_source: IngestionAccuracyTests, WorkspaceSyncImportGuardTests]`
4. The piece's text is appended to `document_text.txt` in the checkpoint folder, and the state file is saved with `pending` set to what the committed state will be.
5. The chunks go to the vector store (`storeBatch`, then `persist()`), then to the search index (`storeChunks(append: true)`), with chunk indexes and positions moved to the document's own (`ChunkMetadata.moved`).
6. The state file is saved with the piece committed and `pending` cleared.

When the last piece is in, the kept text is stored once (`SQLiteFullTextService.store`), the document is added to the catalog and saved, the checkpoint folder is deleted, and the suggested questions are generated from the document's first 60 chunks.

**State.** `IngestionCheckpoints/<fingerprint>/text_ingestion_state.json` (`TextStreamingIngestionState`): the document id, the library the pieces are in (an import picks its library when it starts and a resumed one starts again; if the library changed in between, the earlier pieces are removed from the other library and the file starts over), the file's size and the piece size (a different value of either starts a new import), the longest line kept whole, the pieces and records in the file, and the committed progress: bytes, pieces, records, chunks, words, characters, and the bytes and characters of kept text. A restart cuts the kept text back to the committed length.

**A piece that was being stored when the app stopped.** `TextStreamingIngestionState.recovery` compares the document's chunk count in each store with the committed and the pending counts. Neither store has the piece: it is imported again. Both have it: it counts as committed. The piece is all in the vector store and none of it is in the search index, which is the app stopping between the two saves: the piece's index rows are written from the chunks the vector store holds and it counts as committed (`Recovery.finishIndex`, since 2026-10-10; through the first two device runs this state started the document over, and on 2026-10-10 it threw away 16 parts). The stores disagree in any other way: the document's chunks are removed from both and it starts over, because neither store can remove one piece's chunks.

**A cancellation is not a failure.** `EmbeddingService` used to wrap a `CancellationError` as a provider failure, and the queue then marked the import Failed and dropped it (an iPhone, 2026-10-09, 22:41 PT). The embedder now rethrows a cancellation as one, and the queue's loop and this import treat any error thrown once the task is cancelled as the cancellation. When the system ends its background task while the app is in front, the import goes on. An item the system stopped in the background keeps its checkpoint's progress, and the Live Activity reads "Paused. Open to continue". From 5.8, opening the app ends that card, and any import card while no import is moving (`ImportLiveActivityRule.importIsMoving`); the resumed import starts a fresh one. Until then a card a launch had picked back up, or a paused import's, could stay on the Lock Screen and the Watch indefinitely. `[evidence_level: test_verified for the rule, code_verified for the end path, confidence: medium, evidence_source: ImportLiveActivityRuleTests; IngestionLiveActivityService.dismissFinished(importIsMoving:)]`

**Stopping.** A cancel by the person removes the document's chunks and its checkpoint: the running import removes its own, and a queued or paused item's committed pieces are removed by `purgeStreamedTextImport`, which all five cancel functions of the queue call, before the imported file is deleted (the checkpoint folder is found from the file's path, size and date). A cancel because background time ran out keeps both, and the queue starts again by itself when the app is in front (`resumeIngestionStoppedInBackgroundIfNeeded`). A cancelled queue task is set aside and the next one waits for it to end, so two loops are never on one file. Stop and dismiss also removes the app's own copy of each stopped file from `ImportedDocuments` once the running task has unwound (`RAGService.removeImportedCopies`, 5.7), unless a stored document or a queued import names it, and keeps every copy until the stored documents have been read; until 2026-10-20 the copy stayed, and the same file chosen again came in as "Support Tickets-2.jsonl". `[evidence_level: test_verified (PauseIngestionTests.testStoppingRemovesTheCopyOfAStoppedFileAndKeepsADocumentsFile), measured (the copy left in the iOS 27 Simulator's container, 2026-10-20), confidence: high]`

**The vector store under a cut-off save.** A piece is saved with `persist()`, which rewrites the store's files. From 5.7 the vectors are written before the metadata, and a load trims vectors the metadata does not list, so an app ended in the middle of a save leaves the library's store as it was before the save instead of deleted (`BNNSVectorDatabasePersistenceTests`). The import then finds neither store has the piece and imports it again.

`[evidence_level: test_verified for the cutting, the file rule, one piece through the processor, the numbering and packing, the moved metadata, the recovery decision and the saved state; build_verified for the loop, which no test runs; confidence: medium; evidence_source: TextPieceImportTests; RAGService+TextStreaming.swift; TextPieceReader.swift; DocumentProcessor.swift; JSONRecordExtractor.swift]`

**The main actor.** `processDocument` is main-actor code. On a 2 MB piece of the file above (4,610 records, 3,019 passages) the first version took 21 s and held the main actor for 14 s in one stretch, which is the kind of hold iOS ends an app for. A sample of the run showed all 14 s in the cleanup of chunk titles (`sanitizeProcessedChunkMetadata`), which built a new `NLLanguageRecognizer` for every label of every chunk, about 2.4 ms each. Three changes: `OCRConfiguration.detectDocumentLanguage` keeps one recognizer and resets it (under a lock, since it is called from the main actor and from the concurrent pool); the cleanup remembers each label it has cleaned, lets the main actor go every 50 chunks, and is skipped for JSON record chunks, whose titles the app writes itself; and a record's tokens are counted once and a passage's once, where they were counted up to four and three times, with the main actor let go every 100 calls. The same piece after: 5.4 s, longest hold 0.39 s. `[evidence_level: measured, confidence: high, evidence_source: a one-off test that ran the piece through processDocument on the iOS 27 simulator (Debug, Apple M3 Pro) with a 10 ms heartbeat task on the main actor, and `sample` on the test host; 2026-10-09; the test is not in the suite]` The first change was made after the tokenizer calls alone were cut and the hold did not move, which is how the cause was found; the earlier guess was wrong.

**Not done, and known.** The other whole-piece passes in `processDocument` still run on the main actor, a piece at a time. The vector store rewrites its metadata and vectors whole at every `persist()`, which is once a piece, and holds every chunk's text in memory, so the app's memory still grows with what a library holds; what no longer happens is the whole file being held at once. The kept text is read whole when it is stored at the end. The text chunker counts a passage's size in tokenizer words and its overlap in space-separated words, so on text with few spaces (JSON, code) consecutive passages overlap far more than the configured figure; that is what made the 88.50 MB file project to about 88,000 chunks as plain text, and it is not changed here. *(2026-10-17: changed, and the sentence above corrected: only the cap on a passage's size, `maxSize`, is counted in tokenizer words; its target size is counted in runs between spaces. `advancePosition` counts the overlap in the tokenizer's words of the passage alone, so on any text the overlap is the setting, moved back only to a real sentence start within 30 characters (the tokenizer's boundaries inside the window, and the window's first token only where `canStartSentence` finds the start of the text, a line break, or a sentence's end, which after `.`, `!`, `?`, the danda, and the Urdu and Arabic stops needs a space, so "3.14" and "example.com" don't count, and after `。` and the other CJK stops doesn't; the snap used to take its own window's edge for one, which started a passage mid-word); `SemanticChunkerTests.testOverlapInTextWithFewSpacesIsTheSetting` measures it on text whose runs between spaces are three words each, where it was 60 or more. A passage's top keywords with the same count are in alphabetical order, and merging a small passage keeps both lists' order (`orderedUnion`), where a dictionary and a set gave an order that changed with every launch, the variation the 2026-10-09 measurement saw without `SWIFT_DETERMINISTIC_HASHING`. Measured the same day with that harness against the chunker before and after (`BenchmarkRuns/2026-10-17-chunker-overlap-and-ties`, Apple M3 Pro): at the app's settings the overlap's median is the setting, where it was 58 to 81 words for a setting of 50 and up to 136 in JSON Lines; on those texts no non-space character is left out, before or after (the cut ends early only on a tail of 64 characters or fewer with no letter or digit); two launches print the same 75 digests, where 45 of 75 differed; and the passages lying wholly inside the one before, 92 of 287 on 150,000 characters of prose and 224 of 463 on 250,000 characters of JSON Lines, are none, once the end of the text ends the cut as the line above says. With a setting the app doesn't use (overlap 8, cap 60) one or two in the middle of the longest texts remain.)*

### Folders, empty vectors and the progress line *(added 2026-10-14, for 5.7)*

**Folders.** A folder dropped on a library, or chosen in the Mac's open panel, brings in the files
inside it whose type the app imports, through its subfolders, without hidden files or packages
(`ImportedFileStaging.copyIntoWorkspaceExpandingFolders`, `importableFiles`). A folder brings in no
more than the room left on the plan and never more than 500 files. Through 5.6 a dropped folder was
filtered out and refused, and the open panel couldn't choose one. `[evidence_level: test_verified
(FolderImportTests), confidence: medium, no drop on a device yet]`

**Empty vectors.** After the embedding call of every import path (an import, a rebuild, a PDF over
10 MB, a large text file), `EmbeddingVectorCheck.requireUsable` stops the import when more than half of
a batch's vectors are unusable (all zero, empty or not finite) and names the file in its message;
fewer are logged and stored. Through 5.6 nothing checked, and a model that returned zeros built a
library that could be searched only by its words. In the iOS Simulator, where the Core ML copy of
the model returned zeros on the units a device asks for, Core ML runs on the CPU
(`DeviceCapabilityService.simulatorComputeUnits`). `[evidence_level: test_verified
(LibraryVectorHealthTests and the full suite in the Simulator), confidence: medium]`

**Word counts.** A document's Words figure splits at any whitespace (`DocumentProcessor.wordCount(of:)`); through 5.6 it split at spaces only. A large text file counts each piece's own text and a PDF over 10 MB each batch's text as read, where both had summed their passages' counts, which counted every overlap twice. `[evidence_level: build_verified, confidence: high, evidence_source: DocumentProcessor.swift, RAGService+TextStreaming.swift, RAGService+Streaming.swift]`

**The progress line.** The PDF steps' progress lines named "[Metal GPU]" from a setting and "[ANE]" as
fixed text, neither measured; from 5.7 they name the step only. `[evidence_level: code_verified,
confidence: high, evidence_source: DocumentProcessor.swift]`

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

### A resume skips the pre-scan and the embedding its checkpoints hold *(added 2026-10-21, for 5.7)*

The complexity pre-scan leaves out pages with a `page_<n>.json` checkpoint, and `addDocument` passes the import's
checkpoint folder to `EmbeddingService.generateEmbeddings(for:cacheDirectory:progressHandler:)`, which writes each batch
of 16 vectors there (`embeddings-<SHA-256 of provider, dimension and texts>.bin`) and reads it back on a resume; the folder
is removed with the checkpoints when the import finishes. Chunking still runs again. `[evidence_level: code_verified,
not yet re-run on a device, confidence: medium]`

### The 500 MB guard does not apply to a PDF read in page ranges *(added 2026-10-21, for 5.7)*

`processDocument` rejects a file over 500 MB that it would read whole (`maxNonStreamableSizeMB`). It used to measure
the whole file on every page batch of `importLargePDFStreamed` too, so no PDF over 500 MB could be imported; a call with
a `pageRange` now skips it. `[evidence_level: code_verified, build_verified, not run with a file over 500 MB, confidence: high]`

### Page analysis and the embedding model's mode switch run off the main thread *(added 2026-10-21, for 5.7)*

`PageComplexityAnalyzer` is `nonisolated` and its `analyze` and `analyzeBatch` are `@concurrent`; it had taken the
module's default main-actor isolation, so Vision text detection for the complexity pre-scan ran on the main thread
(1.62 and 0.57 s hangs at the start of an import on the owner's iPhone, Instruments, 2026-10-21). The embedding
provider's ingestion mode (`CoreMLSentenceEmbeddingProvider.enableIngestionMode`, `disableIngestionMode`) now records
the compute units it wants, and the model is reloaded on the next embed, off the main thread; the reload had held the
main thread for 2.36 s. `[evidence_level: measured (the hangs), test_verified (IngestionModeSwitchTests), confidence: high]`

### Vision concurrency on a Mac follows the thermal state *(added 2026-10-21, for 5.7)*

`VisionOCRThrottle`'s async semaphore reads its limit at every acquire and release instead of fixing it at
launch. On a Mac the limit is `DeviceCapabilityService.thermallyLimitedVisionConcurrency`: the chip's ceiling at
`.nominal`, half of it (at least 2) at `.fair`, 2 at `.serious` and 1 at `.critical`; the synchronous queue's
`maxConcurrentOperationCount` is set from the same value before each use. No public API says whether a Mac has a
fan, and a fanless MacBook Air ran its Vision work at 100% CPU against 400% over a five-hour import at the old fixed
ceiling. iPhone and iPad keep the fixed ceiling. Operations already running finish; the limit applies to the next. **Corrected 2026-11-17:** until then none of this ran on a Mac. `isRunningOnMac` tested `uname().machine` for "Mac", and a native macOS build reports "arm64", so every Mac kept the fixed ceiling and Vision calls ran the iOS GPU drain; it is now `#if os(macOS)`. `[evidence_level: code_verified, confidence: high]` **Changed 2026-11-17:** the chip's ceiling on a Mac is no longer the chip list alone, which stopped at M4 and gave an M4 Max or an M6 Ultra what a base M4 got: it is one page per performance core (`hw.perflevel0.physicalcpu`), at most one per 2 GB of memory and 16, never below the chip generation's value (`DeviceCapabilityService.hardwareScaledVisionConcurrency`; an M3 Pro keeps 6). The thermal limit above applies to that ceiling. `[evidence_level: code_verified, build_verified on macOS, not measured on M4 or later, confidence: high]`
`[evidence_level: test_verified (VisionThermalLimitTests), not run on a fanless Mac, confidence: medium,
evidence_source: VisionOCRThrottle.swift AsyncVisionSemaphore, currentVisionConcurrencyLimit;
DeviceCapabilityService.swift thermallyLimitedVisionConcurrency]`

### Pause, text left by an unfinished import, and text set sideways *(added 2026-10-14, for 5.7)*

**Pause.** The import queue has a Pause button while an import runs (`RAGService.pauseIngestionQueue`).
The file being imported stops the way it does when iOS ends the app's background time: a file
imported in pieces keeps its checkpoint and goes on from its last saved piece, any other file starts
over, and the paused item says which. Waiting files are paused too, and the queue waits for Continue
or Discard, as after a restart. `ingestionPausedByPerson` keeps the end of the stopped import from
queueing it again (`handleContinuedIngestionExpiration` returns at once while it is set). A paused
file stays paused until Continue, Discard or its own Cancel: `updateIngestionItem` drops any other
stage for it. The cancelled task runs on to its next cancellation check, and on 2026-10-16 its
"Storing" landed after the pause on a file whose embedding had just finished, so Continue, which
takes the paused files, left that one at "Storing" with nothing importing it until the app was
opened again (a Simulator run of the accessibility audit, `pipeline_trace.log`: "The person paused 3
import(s)", then "User resumed 2"). An end (done, failed, cancelled) still lands.
`[evidence_level: test_verified (PauseIngestionTests, four tests), confidence: medium; not paused on a device]`

**Text left by an unfinished import.** An import stores the document's text in the keyword store
before its record, so an app ended in the middle of one left text with no document. Once a launch,
after the queue is restored and with no import queued or running, `removeTextOfUnfinishedImports`
removes the stored text of every document the keyword store holds and the document list read from
disk does not, through the store's own `getAllDocumentIds` and `delete(for:)` (its file is not
changed). A list that is empty or can't be read removes nothing. From 5.7 the same check removes, from the vector
stores of Local Only libraries, the passages of every document the list doesn't have (`removePassages`), with their
keyword rows: on 2026-10-15 the owner's library BDB0BCA5 held 27 and no document. iCloud libraries are left alone,
because their documents can arrive after their passages and a removal would reach the other devices. `[evidence_level:
test_verified (UnfinishedImportTextTests, PassagesFromKnownDocumentsTests), confidence: medium]`

**Text set sideways along the page.** `LayoutAwareExtractor.isMarginStrip` leaves out a text box far
taller than it is wide that sits at the left or right edge or runs most of the page's height, in
both the Vision and the PDF text-layer paths. Measured with Vision on a journal article on
2026-10-14: the publisher's download notice down the right edge of pages 2 to 8 was one box 0.011 to
0.013 wide and 0.958 tall, and it was read into the page's text. Rotated labels inside figures and
every body line stay. The journal's logo at the top of page 1, which a device import read as "IN
Pychatry an" and made a section heading, is horizontal and not touched by this. `[evidence_level:
measured for the boxes, test_verified (LayoutMarginStripTests); confidence: medium]`

**The coverage check off the main thread.** `verifyContentCoverage`, which splits the whole extracted
text and every passage into words to compare them, runs off the main actor (`@concurrent`). It held
the main thread for as long as that took on a large file. Structure-aware chunking still runs on the
main actor. `[evidence_level: code_verified, confidence: high]`

**The stage ledger's counts off the main thread** *(2026-10-16)*. The ledger's four readings
(extraction, chunked, sanitized, token-limited) counted every passage's characters and words on the
main actor, and counted words by splitting the text into a substring per word: about 430 ms a
reading for 8 MB of text on an M3 Pro (built `-O`), about 1.7 s an import, and 1.4 million substrings
each time. They are counted by `IngestionStageLedger.counts(of:)` on the concurrent pool
(`DocumentProcessor.ledgerCounts`, `@concurrent`), walking the characters without making substrings,
and `DocumentProcessor.wordCount(of:)` counts the same way. The counts are the split's
(`IngestionStageLedgerTests.testWordCountIsTheCountSplittingGives`: line breaks, CRLF, no-break and
ideographic spaces, a combining mark after a space, Greek and Chinese). The category check counts the
whole text once (15 ms for 8 MB on the same Mac) and reads a sample of at most 12,000 characters, so it
stays. Structure-aware chunking still runs on the main actor. `[evidence_level: measured (a scratch
probe on this Mac, -O, 2 and 8 MB of mixed text), test_verified, confidence: high for the Mac; the
device's times are not measured]`

---

### Word counts and words that open sentences *(added 2026-10-15, for 5.7)*

The Words figure an import reports is the document's own count of its text as read (`ProcessingMetadata.totalWords`, split at any whitespace by `DocumentProcessor.wordCount(of:)`), not a sum over its passages, which share words at their edges; a streamed XML file's passages are counted the same way. A text file of 600 different words, ten to a line, counts 600 and keeps every word in its passages (WordCountTests). The chunker's capitalized-word entity supplement leaves out words that open sentences and are never names alone: "However", "Should" and the other modal verbs, the pronouns and common sentence adverbs (SemanticChunkerTests reads a chunk five times and gets the same entities). `[evidence_level: test_verified, confidence: medium]`

### Saved first, improved after *(added 2026-10-15, for 5.7)*

An import writes its passages, their vectors and their keyword rows, saves the vector store and records the document before it calls Apple's model for the RAPTOR-lite overview, the content tags and the suggested questions (`RAGService.enrichImportedDocument`). Through 5.6 the overview and the tags came before the save, and on 2026-10-15 iOS ended a background import 53 s in, during the suggested questions that followed the save. While the app is in the background the three calls are not made: the document is listed (`RAGService.deferEnrichment`, the `deferredDocumentEnrichment` setting) and `runDeferredEnrichmentsIfNeeded` makes them when the app is in front and no import runs. A document deleted meanwhile leaves the list. `[evidence_level: test_verified (DeferredEnrichmentTests) for the list, build_verified for the order, confidence: medium]` **From 5.8 the work also waits while other files are queued** (`RAGService.shouldDeferEnrichment`): the queue moves straight to the next file, and `runIngestionLoop` calls `runDeferredEnrichmentsIfNeeded` as it empties. The last or only file of an import is still enriched as it lands. What is written is the same; only when. Through 5.7 each file held the next for up to 20 s of model work on an A18 Pro (three small Markdown files took 1.3 minutes, the note in `enrichImportedDocument`). While the queue runs, a question can reach a new document's passages but not yet its overview. `[evidence_level: test_verified for the decision (DeferredEnrichmentTests), code_verified for the call at the loop's end, confidence: medium; the saving on a real multi-file import is not measured]` *(Added 2026-10-19: moving this work after the save let a document be deleted while its overview was written, and the overview then stayed as a passage of no document, which later answers cited as "Unknown Document Summary"; no release had it. The overview and the suggested questions are now stored only for a listed document, which includes one in its undo seconds, and taken out again when the deletion began while they were stored (`RAGService.enrichmentTargetState`). `[evidence_level: test_verified (DeletedDuringEnrichmentTests: a note deleted while the import reports writing its overview leaves no passage, one deleted and undone keeps its overview), confidence: high]`)*

**What the overview is, added 2026-10-20 against the working tree.** One per document, and only when `enableDocumentSummaries` is on, which is the default, and the import is not an onboarding sample. `DocumentSummaryService` builds a sample of about 5,500 characters from the document's passages (the first, then the next ones in order, then the last when it fits) and asks for a summary of 120 words or fewer, with tools off. When `SystemLanguageModel.default` is available it asks that on-device model directly, gives up after 12 s, and then uses the sample's first 150 words instead. When it is not, the request goes through `RAGService.llmService` with a fresh `InferenceConfig`, which carries no route plan and leaves Private Cloud Compute allowed, so `FoundationModelRoutePolicy`'s planless branch decides where it runs, and no consent check is on that path. That route was not traced further: which service backs `llmService` when the on-device model is unavailable, and whether the planless branch would pick PCC for this prompt, are open. `[evidence_level: inferred, confidence: medium, evidence_source: DocumentSummaryService.swift:244-256, 270-314, LLMModel.swift:146-173, FoundationModelRoutePolicy.swift:49-66, RAGService+AnswerFinishing.swift:175-218, and no consent check in LLMService.swift, FoundationModelRoutePolicy.swift or FoundationModelSessionFactory.swift]` Either answer is cut at 150 words. The result is embedded with a `"[Document Summary: <name>]"` prefix and stored as **one passage at level 1 (`documentSummary`) in the vector store only**: it gets no keyword-store row. There is no tree above it. Levels 2 and 3 (`clusterSummary` and the library-wide one) are declared as "future" and nothing builds them. Standard's summary-first routing for overview questions searches these passages (RAGService+QueryPreparation.swift:875-911, RAGService+QueryContext.swift:724-725). The content tags and the suggested questions follow. A PDF over 10 MB and a large text file imported in pieces get no overview and no tags, only the suggested questions (§1, step 7). `[evidence_level: code_verified, confidence: high, evidence_source: RAGService.swift:1087, RAGService+ImportEnrichment.swift:44-113, DocumentSummaryService.swift:42, 62-67, 97-140, 186-224, 225-320, 369-373, DocumentChunk.swift:89-100, SettingsStore.swift:572]`

## 5b. Token counting, and the invariant that guards it

**The token counter must be asked whether it counts.** `DocumentProcessor.countTokens` returns
`try tokenizer.encode(text:addSpecialTokens:).count`. If the bundled tokenizer carries a `padding`
block, that call returns the **pad width for every input**, so the counter becomes a constant while
still looking like a measurement.

That is not hypothetical. Until 2026-08-17 both `embedding_tokenizer.bundle` and
`reranker_tokenizer.bundle` carried `"padding": {"strategy": {"Fixed": 128}}` alongside
`"truncation": {"max_length": 128}`, and three defects followed from that one block:

1. **55% of all library content never reached the embedder.** Both compiled models declare input
   shape `[1, 512]` and both Swift providers pad to 512 themselves, so the tokenizers were the only
   component capped at 128. Measured with the real WordPiece vocab over 139 live chunks: median
   chunk **273 tokens**, and **125 of 139 (90%)** truncated.
2. **The `safeTokenLimit` guard at 430 could never fire**, because `countTokens` always returned 128.
   The chunker had no working measure of its own output for the entire life of the feature.
3. **Mean pooling averaged `[PAD]` into every vector**, because the provider builds
   `attentionMask = Array(repeating: 1, count: inputIds.count)` over already-padded ids, so the mask
   marks padding as real content.

Deleting the `padding` block fixes all three, because every consumer already pads to its own fixed
width. Truncation is now 512, matching the models.

**Why it survived so long, and what now guards it.** The logs read
`maxTokens=128/430` on **3,910 of 3,910** recorded ingestions. A constant that sits inside a
plausible range looks exactly like a working measurement, and nothing asked whether it should vary.
`DocumentProcessor.verifyTokenizerCounts` now asks at load: it encodes a one-word string and a
180-word string and logs an error if they measure the same. The check is **behavioural rather than
configuration-based**, so it holds however a future tokenizer expresses padding and does not require
parsing `tokenizer.json`. It logs rather than traps, because a wrong token count degrades retrieval
silently but does not corrupt data, and refusing to ingest would be the worse failure.

**Existing libraries do not benefit until re-embedded.** Old vectors remain valid 384-dimensional
MiniLM embeddings of a truncated, padding-diluted input. Nothing detects the change, because
`KnowledgeContainer` persists only `embeddingProviderId` and `embeddingDim` and neither moves. See
the Notion row "Existing libraries keep truncated vectors because nothing detects the embedding
change".

`[evidence_level: measured, confidence: high, evidence_source: real WordPiece tokenization of 139
live chunks; 3910 constant log lines; BenchmarkRuns/tokfix showing 386 to 430 after the fix]`

## 6. Predictive Self-Tuning & Dynamic Config Optimization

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

*Corrected 2026-10-20 against the working tree:* the plan's window and overlap never change what the chunker gets. The windows the plan can name are 280 (code), 300 (structured text), 320 (maths), 380 (several languages) and 300 to 420 (prose), with 50 to 70 words of overlap, and `processDocument` clamps every request to a target of at most 260 words and an overlap of at most 50. So the "300 word window" in step 3 is cut at 260, and a library the pre-scan has planned is cut at 260 and 50 whatever its documents hold. What does reach the chunker is the plan's strategy: dense precision lowers the minimum passage to 60 words, elastic raises it to 100, and both turn on topic detection, which the code preset has off (§3, "The sizes"). The preview is read only from a PDF's first 10 pages or from a file that opens as UTF-8 text, so an image, an Office file or a recording gets no plan of its own. `[evidence_level: code_verified, confidence: high, evidence_source: AdaptiveEmbeddingOptimizer.swift:288-338, RAGService+Import.swift:618-648, RAGService+SelfTuning.swift:77-108, DocumentProcessor+Import.swift:403-428, SemanticChunker+Chunking.swift:180-201]`

### Non-Destructive Configuration Shifting
- **Chunking Strategy & Window Shifts**: Since chunk size variations do not break vector math, changes to the chunking strategy, window window size, or overlap are applied **instantly and silently** to the container configuration. The database continues to perform cosine similarity searches over existing mixed chunks, avoiding the CPU/battery drain of full database rebuilds.
- **Embedding Provider Shifts**: Changes to the embedding provider or vector dimension (e.g., from 384D Core ML to 512D Contextual; the 512D `NLContextualEmbeddingProvider` was removed 2026-11-06 because it was never constructed, so the example is historical, and libraries stamped `nl_contextual_embedding` keep their display name only. `[evidence_level: code_verified, confidence: exact, evidence_source: NLContextualEmbeddingProvider.swift@b914298b:20, DocumentChunk.swift:727]`) change the mathematical vector space. Mixing dimensions will crash similarity search; therefore, embedding shifts are blocked during active ingestion and require a full database rebuild to guarantee consistency.
- *Corrected 2026-10-20 against the working tree:* "instantly and silently" holds for a chunk size the app sets and not for one the person sets. The library's embedding fingerprint counts the chunking directive only when its source is `.manual` (`EmbeddingFingerprint.chunkerRecipe`). So the pre-scan and the self-tuner change a library's chunking without any rebuild, and a chunk size chosen in Library Settings changes the fingerprint: at the library's next question it is marked as needing a rebuild (`librariesNeedingIndexRebuild`), which the app offers and does not run on its own. The rule is from 5.6. Through 5.5 every directive counted, the app's own included, and a fingerprint stored then is re-recorded without a flag when the app's tuning was the only difference. Separately, one provider change is made by the app on its own: when the library's embedder can't be loaded at import and a stand-in is used, the library is switched to the stand-in and its vectors are cleared before the import goes on (§1, step 4). Whether the empty-index repair (§5, "Authoritative Queue Dismissal & Automatic Repair") then re-embeds the library's other documents was not traced. `[evidence_level: code_verified, confidence: high, evidence_source: EmbeddingFingerprint.swift:35-52, RAGService+Storage.swift:1263-1336, RAGService+Import.swift:497-545]`

> **Changed 2026-10-13 for 5.7.** The corpus-level analysis that follows an import (`RAGService.refreshIntelligence`) reads at most 4,000 passages of a library past that size. A report made from such a sample shifts the chunking settings as any report does and never proposes another embedding model. An import in pieces (a large text, JSON Lines or PDF file) now ends with that refresh, as an import read whole does; through 5.6 it ended without one. Nothing queues a rebuild on its own for any report: `IngestionContext.allowsSelfTuningScheduling` is false for every kind of import. `[evidence_level: test_verified for the rule about a sample (LibraryAnalysisSampleTests), code_verified for the refresh and the switch, confidence: high, evidence_source: RAGService.swift resolveAutoAdjustments, generateIntelligenceSnapshot, addDocument]`

## Enrichment waits for an answer (added 2026-11-04, for 5.8)

An import's overview (`DocumentSummaryService`) and content tags (`ContentTaggingService`), and image descriptions (`ImageUnderstandingService`), call `AnswerModelPriority.waitWhileAnswering` before their model call, outside their timeouts, so they wait while an answer runs instead of queuing ahead of it on the on-device model, which serves one request at a time. They run at once when an answer itself calls them. The import's text, passages and vectors are not affected; only when the overview and tags are written. `[evidence_level: code_verified, confidence: high, evidence_source: AnswerModelPriority.swift; DocumentSummaryService.swift; ContentTaggingService.swift; ImageUnderstandingService.swift]` (Added 2026-11-04: the same wait is made by `SuggestedQuestionsService`, `ClusterLabelService` (`atlasLabels`) and `LibraryVisualizationEngine` (`atlasAnalysis`) as well, and `AnswerModelPriority.isAnswerPath` lets a job the answer itself calls run at once. `[evidence_level: grep_verified, confidence: high, evidence_source: grep -rn waitWhileAnswering OpenIntelligence, AnswerModelPriority.swift:27-39]`)

## A PDF's extraction reports each finished page (added 2026-11-07, for 5.8)

**A PDF's import reports each page it finishes, and the system's background task sees it (2026-11-07).** On the owner's iPhone a 10-page PDF imported with the app in the background stayed at 4% for 71 s while nine of its pages were read (text recognition 9.4 s for the first four pages and structure 5 to 12.6 s a page, against 6 s for the whole file in front), and iOS ended the import's `BGContinuedProcessingTask` at 18:58:06 PT with the battery at 5%; Apple's "Performing long-running tasks on iOS and iPadOS" says the system ends first the tasks that show little progress. Every progress report during a batch of the structured parser named the batch's first page (`page: batchStart` with one batch for a short PDF), and the one at the batch's start named its last (`page: batchEnd`), so the queue item's fraction sat at the extraction stage's base. Now the batch-start report gives the pages finished, the layout and structure reports give the sub-batch's first page, and `parseSubBatchStructure` reports each page as its parse returns (rich handler only, `legacy: false`). Each whole-percent change of what the background task is told is journaled as `import.progress` (percent, stage, background). Background text recognition is still slower; iOS decides that. `[evidence_level: device_log_proven for the stall (pipeline_trace and journal, ~/Library/Developer/OpenIntelligence-evidence/2026-11-07_190219), code_verified for the page arithmetic, test_verified (ExtractionPageProgressTests), confidence: high that the reported progress stayed put; inferred that it is why iOS ended the task, with the battery at 5%]`

## A table's summary lists every row, and page furniture is never a title (added 2026-11-07, for 5.8)

`buildSemanticTableSummary` (`DocumentProcessor+StructureText.swift`) wrote "Representative rows" from the first two
rows of a table; it now lists every row, one per line, label first, when the rows fit in
`semanticSummaryRowWordLimit` (260 words), and otherwise says "It has N rows, listed in the table passage." Key-value
tables follow the same rule. `isLikelyStructuredHeading` rejects `DocumentProcessor.isPageFurnitureLabel` lines: page
counters ("10 of 27", "Page 3"), running journal citations ("Int. J. Mol. Sci. 2020, 21, 3624"), DOI, copyright and
"Downloaded from" lines, and lines ending in a function word ("International Journal of"), so none becomes a section
title or, through `resolveTableTitle`, a table title. `createStructureAwareChunks` also leaves out any paragraph or title
element whose every line is a running header or footer (`runningLineKeys`: a line with a number in it, on at least two
pages and at least half of them, found from the structured elements themselves, which `removeRepeatedHeadersFooters`
never cleaned) or a page counter, running citation, DOI or copyright line (`isRunningElement`). A table of three or more columns keys each later cell by its
row and column (`TableData.keyValuePairs`, "DHA Daily Dose: 1-2 g"; by column alone the "[Specifications]" lines lost
their row). A table's rows name each
later cell's column (`namedRowCells`: "ROW 3: DHA | Daily Dose: 1-2 g | Upper Limit: 3 g"), and the citation highlighter
strips those names, read from the passage's own HEADERS line, before it looks for the row in the page
(`PassageLocator.withoutImportLabels`). Only new imports change; question-time handling of existing
tables is in `Docs/RETRIEVAL_PIPELINE.md`, "A retrieved table summary brings its table". A table's caption is its own "Table N"
line when Vision finds one near it (`StructuredDocumentParser.tableCaption`: nearest above within a fifth of the page,
else below), titled by its number and first sentence (`numberedTableCaption`); Vision's page title is the fallback. On a
page Vision reads that has a good text layer, each table cell is read from the PDF's own
characters inside Vision's cell box (`DocumentProcessor.textLayerWords`, `StructuredDocumentParser.textLayerText`) when
they agree with Vision's reading within half by edit distance, or Vision read nothing (`textLayerAgrees`); Vision misread
a fixture's "3624" as "3024". Rotated, garbled and Vision-unreadable pages keep Vision's cells.
`[evidence_level: test_verified (TablePassageFidelityTests), confidence: high]`

## Text is stored as the file says it (added 2026-11-08, for 5.8)

- `StructuredDocumentParser.cleanOCRText` is case-sensitive and turns only a lone lowercase "l" before a digit into "1"
  ("L4-L5" stays).
- `OCRConfiguration.normalizeExtractedText` writes superscript and subscript runs as "^" and "_" before NFKC
  (`markingScriptsAndFractions`: "10³" is "10^3"), maps the fraction slash to "/", and joins a word split by a soft
  hyphen at a line end. Page numbers and cross-reference clusters are removed only at a page's edge
  (`pageEdgeLineIndexes`), not wherever a line is only a number.
- Word: `wordXMLWithInlineText` writes non-breaking hyphens, tabs, Symbol-font characters and superscript runs as text;
  `decodingXMLEntities` decodes entities in runs and table cells.
- PowerPoint: a slide's table placeholder sits inside an `<a:p>`, so tables are kept; space-only runs are kept.
- Spreadsheets: self-closing cells no longer swallow the next one, cells sit in the column their reference names, and entities are decoded.
- HTML files are read as text (`WebPageFetchService.readableText(fromHTML:)`), not kept as markup.
- Images load upright by their orientation metadata (`.applyOrientationProperty`).
- Running lines: a running-line key (digits masked as "#") counts only with three or more letters and at least twice as
  many letters as number groups, so lines of numbers and reference DOIs are not running headers. In body text a
  citation-shaped line is furniture only when it ends in a page counter, and a DOI line only when it repeats; in a
  heading or title both still are.
- Text-layer words are collected on every Vision page with a good layer and carried through the layout pass; the
  layout pass reads each Vision block from the words inside it when the readings agree, so a multi-column page's
  reading-order text is the PDF's own (`LayoutAwareExtractor.extractWithLayout(from:pageNumber:textLayerWords:)`). A
  word of four or more digits is split where its characters leave a gap over a quarter of their height
  (`digitRunPieces`: PDFKit's string printed a contents page's "11 13 13 14" as "11131314").
- A passage the token limit splits (`splitOversizedChunkByTokens`) repeats its table's Section Path, TABLE and HEADERS
  lines in every part (`tableLabelLines`).
- A table passage's 20 keywords put the codes and measurements the patterns match before the word tagger's nouns and
  verbs, deduplicated without regard to case (corrected 2026-11-11).
- Measuring it: `ExtractionFidelityRecorder` (run with `TEST_RUNNER_OI_FIDELITY_DIR`) writes the stored passages of every
  PDF in a folder, and `scripts/extraction_fidelity.py <folder> <label>` scores them against `pdftotext -layout`
  (number recall, word recall, the same for body text without lines printed on three or more pages, and invented
  numbers and words per 1,000). The import's own labels ("[Part 2.1]" lines, "ROW 3:") are left out before scoring. On 8 real PDFs
  (141 pages, 2026-11-08) body number recall went 0.898 before tonight's changes, 0.892 with them, 0.941 after the
  fixes above; body word recall 0.967, 0.966, 0.972; invented numbers 53.2, 58.2, 24.9 per 1,000; all eight imports
  594 s, 593 s, 632 s (`BenchmarkRuns/2026-11-08-extraction-fidelity/README.md`).
- A text-layer reading replaces Vision's only when it keeps at least 80% of Vision's word count (some PDFs print no
  space characters and space words by position, so their layer reads a line as one word), and only when the two are within 15% in length and a quarter apart by
  character edit distance (spacing and case ignored), or, over 2,000 characters, share an in-order word sequence of 85%;
  words are grouped into lines first, by half the median word height, then read left to right, and a paragraph's lines
  are joined by line breaks so its running header is removed line by line.
- A line printed word for word on most pages is a running line whatever its letters (`exactRunningLineKey`).
`[evidence_level: test_verified (OfficeTextFidelityTests, TablePassageFidelityTests), measured (the fidelity runs), confidence: high]`

## Text Vision put in no container is kept (added 2026-11-08, for 5.8)

Measured with 515 checks written from the page images of eight PDFs (141 pages) from the owner's library, in the
form of olmOCR-Bench (a span is present on its page, running furniture is absent, span A is read before span B, a
table cell sits on its row label's line with its column named): `scripts/ingestion_unit_tests.py <checks> <run>`. The
checks quote the papers and stay in the gitignored `BenchmarkRuns/2026-11-08-extraction-fidelity/checks/`.
`pdftotext`, the reference `extraction_fidelity.py` uses, is itself an extractor; on BL999 it prints "infuence" and
"diferent" too.

- **Coverage pass** (`StructuredDocumentParser.uncoveredBlocks`). Vision's document reading can leave a region out of
  every title, table, list and paragraph: the PAH paper's 48-row Table 1 was in no stored passage before or after the
  earlier 5.8 work. Not every word is guaranteed: a recovered block of 3 characters or fewer is dropped, a Vision
  region whose text has 80% of the words in its box counts as holding the rest, and coverage compares tokens, so a
  number a table's own row labels also print ("7" beside "Row 7") counts as held. A word is held only when an emitted element's box holds it (by a point half its height in from its
  left edge) and that element's stored text has it; a box whose text has 80% of the words inside it holds them all, so
  an OCR misread is not recovered twice. Loose words are grouped into rows (half the median height) and cells (gaps
  over 1.2 heights); a row of several cells is written "a | b | c".
- **Tables from word positions** (`TextLayerTableDetector`, a heuristic related to the text strategy of pdfplumber and
  Camelot's stream mode, not a port of either; its thresholds were set on the eight PDFs). Rows are
  lines, cells are runs of words less than 0.9 heights apart, columns are the vertical strips no cell crosses on the
  lines with nearly the most cells. A table needs 4 body rows of 3 or more cells and numbers in a quarter of its
  cells. A segment of 6 or more words over a quarter of the page wide is a cell only when it starts inside the table's
  extent (otherwise it is the page's other column); an edge column filled in under 15% of rows is dropped; a wrapped
  line joins the row above only as a value without a label, or as a label that starts in lower case or follows one
  left unfinished. A Vision table that holds under 70% as many cells as the word runs in its box is replaced by the
  detector's table; one that holds its region is kept and its words are left out of the search.
- **Vision cells on a grid** (`parseTable`): cells are placed by `rowRange` and `columnRange`. A cell over several rows
  is written in each; one over several columns in its first column, except in the first row, whose spanning headers
  name each column (a title over every column stays in the first).
- **Lost ligatures** (`LigatureRepair`). A font without ToUnicode entries for its ligature glyphs makes PDFKit drop
  them, read them as "f" or as a space. A word is filled or two pieces joined only when the result is in Apple's
  word lexicon for the page's language (`NLEmbedding.wordEmbedding(for:)`) and the broken form is not, the token has 4+
  letters and is lower case, and the page shows at least two distinct repairs that will apply. Applied to text-layer
  words, direct page text, page texts before the garbage filter, and the text mined for Vision's custom words.
- **Text layers without spaces** (`DocumentProcessor.textLayerLacksWordSpaces`): over 20% of a page's letters in
  tokens of 18+ letters (scripts written without spaces and nucleotide sequences excepted) sends the page to Vision
  and withholds its text-layer words.
- **Running lines**: keys fold compatibility forms, dashes and quotes (an en dash kept a footer from matching its
  normalized line); a bare web address on half the pages is a running line. (A page-number trim, 3-word titles
  on 60% of pages and web addresses on 3 pages were tried the same night and taken out: the refuting review showed they
  stop "Smith et al. 12" from being a running line and delete repeated real headings and support addresses.)
- **Page order** (`StructuredDocumentParser.inPageOrder`): Vision's paragraph order, with tables, lists and recovered
  text placed before the first paragraph below them in their column, else after the last above them there. A port of
  XY-Cut++'s geometric parts (recursive XY-cut, cross-layout masking; arXiv 2504.10258, authors' and PaddleX code,
  Apache-2.0) was measured against it and removed the same night: olmOCR-Bench multi_column 0.556 against Vision's
  0.562 (40 PDFs, 153 checks), and on the owner's eight PDFs it put a paragraph inside a sentence Vision kept whole.
  The paper's pre-mask needs a layout model's labels; Vision's own order comes from a trained model.
- **Office and web formats** (2026-11-08 night, `DocumentProcessor+MediaAndOffice.swift`,
  `+TablesAndTextFiles.swift`, `WebPageFetchService.readableText(fromHTML:)`): line breaks in Word and PowerPoint runs,
  table cells with several paragraphs or a "|" (escaped, read back by `String.splitOnUnescapedPipes`), Excel number
  formats and dates (`SpreadsheetNumberStyles`), shared strings, sheet order and names, Word text boxes, moved text,
  headings and list numbers (`WordParagraphStyles`), CSV encoding, quoting, delimiter and line ends, and HTML tables,
  lists, preformatted text, scripts and hidden elements. Each has a string-fixture test in `OfficeTextFidelityTests`.
- **Other scripts** (2026-11-08 night): the garbage filter (`OCRConfiguration.isGarbageText`) keeps a line of Greek,
  Hebrew, Arabic, Russian, Chinese, Japanese or Hindi inside a Latin-script document when NLLanguageRecognizer reads the
  line alone as a non-Latin language with at least 0.5 confidence, and calls mixed Cyrillic and Latin a misread only
  inside one word (nine of nine such lines were deleted before). Text in scripts written without spaces skips the
  word-length and entropy checks of `isTextQualityAcceptable` and needs 0.5 language confidence instead (Chinese,
  Japanese and Korean text layers were rejected and read by OCR). A detected language outside the curated OCR list
  keeps Vision's automatic detection (`narrowedRecognitionLanguages`). Line-end hyphen repair works in any script.
- **Footnotes and interrupted sentences** (`StructuredDocumentParser.withFootnotesLastAndSentencesJoined`): on a page
  with a text layer, a paragraph that starts with a note mark, is set in smaller type than the body (0.9 of the most
  common word height) and is the lowest text in its column goes after the page's body (Marker, PaddleX). A paragraph
  ending mid-sentence is followed by the next body paragraph that continues it, skipping captions, tables, lists and
  figures between them (docling's rule). Sources and constants are in the function's comment.
- **Running headers and footers by position** (`StructuredDocumentParser.marginalia`), a port of Marker's
  MarginaliaProcessor (Apache-2.0, validated by its authors on olmOCR-Bench): a paragraph or title entirely in the top 8%
  above all body text, or the bottom 13% below it, at most 3.5% of the page tall and 150 characters, on a page with two
  or more text blocks, is left out. It works on a single page, where repetition cannot. A block that ends in a comma or
  a hyphen, or runs to 15 words or more, is body text reaching the zone and is kept (Marker labels blocks with a layout
  model first; without one, a column's last two lines were taken for a footer on fbioe p7, 2026-11-09).
- **Scans read in quarters** (`StructuredDocumentParser.tiledTextLines`): a page without a text layer is also read as
  four overlapping quarters (8% overlap, no minimum text height), boxes mapped back from the region of interest (probed
  on this Mac: a word drawn at 0.75, 0.875 maps to 0.75, 0.877), lines crossing the middle joined; the lines feed the
  coverage pass. Measured on synthetic pages: 3 to 4.5 point print read at 0 to 0.33 of its words whole and 0.92 to
  1.00 in quarters (SAHI, arXiv 2202.06934, is the published precedent).
- **Faded scans** (`DocumentProcessor.brightnessSpread`): a page without a text layer whose 1st-to-99th percentile
  brightness spans under half the range gets contrast 1.8 and saturation 0 and nothing else (measured on a degraded
  synthetic scan: words 0.01 untouched, 0.41 stretched, 0.11 binarized).
- **Tables' grids** from the heuristic's own grid (rows are lines, columns the strips no cell crosses, a header printed
  on several lines joined per column). A port of pdfplumber's "text" strategy with its defaults
  (`TextLayerTableDetector.pdfplumberGrid`: columns where 3 or more words share a left edge, right edge or centre within
  1 point, rows at every line, edges within 3 points snapped) is kept for comparison (`OI_TABLE_GRID=pdfplumber`):
  measured 2026-11-08 it tied on olmOCR-Bench's tables (128 checks each) and lost on the eight PDFs (413 against 433
  of 515 checks; the PAH paper's table checks 36 against 53 of 60).
- Paragraph readings leave out words inside a table box; a word box wider than its height per character is clamped.
- **Figures by their captions** (`FigureRegionDetector`, a port of pdffigures2's caption detector and region proposals,
  Apache-2.0, commit 3d7ad46). A paragraph that is a "Figure N." caption by pdffigures2's rules marks a figure; its
  region runs from the caption to the nearest body text above it (else below), and body is prose paragraphs (8 or more
  words, under a quarter numbers, or 20 or more words), tables, lists, the page title and blocks in the margin zones.
  The caption becomes one figure passage, "caption" then "LABELS: line | line", the labels being the text layer's lines
  in the region; Vision's paragraphs inside the region are left out (their words are in the labels, and a word only
  they had comes back through the coverage pass). Not ported: pdffigures2's font tests and its graphics-based rules,
  which need the PDF's font identity and drawing operators; so a figure with no text inside it is not found, and only a
  page with a text layer is searched. **Off by default** (`OI_FIGURES=on` turns it on): on the owner's eight PDFs it
  found 9 figures and every stored passage was the same with it on and off (2026-11-09, runs after15 and after15nofig),
  because those pages' text reaches storage through the layout text; nothing has shown it helping yet.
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
- The streamed import paths embed each passage with its document and section prefix (`RAGService.passagePrefix`), as
  the normal path does; they used "<file>: ".

`[evidence_level: test_verified (PageTextRepairTests), measured (BenchmarkRuns/2026-11-08-extraction-fidelity, runs
after9 and later), confidence: medium: thresholds set on eight mostly English papers]`

## A table's title is its caption, not its header (added 2026-11-10, for 5.8)

When Vision reads one cell over every column of a table's first row, that cell is the table's title. `StructuredDocumentParser.parseTable` used to take the row as the header, so the columns were named "<title> | Column 2 | Column 3" and the real header became ROW 1 (KBIE_13_2100863.pdf page 6, the 2026-11-10 import check, `BenchmarkRuns/2026-11-10-rule-audit/README.md`). `liftingSpanningTitle` now drops a first row holding only that title, joins the title to the caption unless the caption already holds it, and the header check runs on the next row. A first row with any other cell filled stays. Office tables already needed two filled header cells (`inferredHeaderRow`). `[evidence_level: test_verified (TableTitleRowTests), confidence: medium; the 515 page-image checks not yet re-run]`

## OCR runs off the main thread (added 2026-11-10, for 5.8)

`DocumentProcessor` is main-actor isolated. Its three OCR helpers (`performOCRSingleAttempt`, `performOCRWithObservations`, `performOCRWithObservationsAsync`) rendered the image there and blocked in `VisionOCRThrottle.performSync`, behind the page workers holding the throttle's queue; iOS's scene-update watchdog ended a 913-page background import on the owner's iPhone on 2026-10-21 (0x8BADF00D, main thread at 2% CPU). They now hand the image to `DocumentProcessor.recognizeText`, a `@concurrent` function that renders it and runs the same `VNRecognizeTextRequest`, configured by `OCRConfiguration.configureRequest`, under `VisionOCRThrottle.perform`. Rendering a page for the structured parse (`renderPageForParsing`) still runs on the main actor. `[evidence_level: code_verified, confidence: medium; cause inferred from code, the crash report has no main-thread frames]`

## A table passage keeps the same keywords on every import (added 2026-11-07, for 5.8)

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

## Proving an import or parsing change changes nothing (added 2026-11-06, for 5.8)

`ImportGoldenTests` imports 31 fixtures into a new library per pass and records each document record, every stored passage with its vector (bit for bit, as a digest), the keyword index's rows and the vocabulary, with ids numbered by first appearance and clock fields left out; overviews and Spotlight are off and `DirectModelCallsForTesting` turns off the content tags' model call. `StructuredParsingGoldenTests` runs `DocumentProcessor.processDocument` on seven committed PDFs (the first 40 pages of the Sportage manual among them) and six drawn at test time (text layer, scan, figures only, partly legible, Greek, Hebrew), with the interrupted-import checkpoints cleared first; each document is then read a second time from the checkpoints the first read left, as a resumed import is, and the checkpoint files and the parser's live metrics are recorded too (added 2026-11-06 after a refuting review found the resume path unrecorded; the parser before its first step, `739dbaf2`, and after step P5a recorded identically). Both match exactly between two runs of the same build (32 and 13 recorded items, 2026-11-06). They exist for the decomposition of `RAGService.addDocument` and the structured PDF parser into steps (`BenchmarkRuns/2026-11-06-decomposition/PLAN.md`); the procedure is in `Docs/ai/RUNBOOK.md`. `[evidence_level: measured, confidence: exact, evidence_source: runs base-a and base-b, 2026-11-06, iOS 27 Simulator]`

## The structured PDF parser, broken into steps (2026-11-06, for 5.8)

`DocumentProcessor.extractWithStructuredParsing` and `createStructureAwareChunks` in
`DocumentProcessor+StructuredParsing.swift` are being cut into methods (since 2026-11-07, commit `95cfe7ae`, `createStructureAwareChunks` and its B steps are in `DocumentProcessor+StructureChunks.swift` and their text helpers in `DocumentProcessor+StructureText.swift`), one step per commit, each a move with no
change in behaviour: every commit builds for iOS and macOS and `StructuredParsingGoldenTests` records the 13 fixtures
identically to the commit before (`BenchmarkRuns/2026-11-06-decomposition/PLAN.md` has the order and the map).

| Step | What moved |
|---|---|
| P1 | `PageRenderData` and `PageParseResult`, declared inside `extractWithStructuredParsing`, into an extension of `DocumentProcessor` at the end of the file |
| P2 | Steps A11 to A13 (sort, flatten, embedded-image analysis, assembly of the result) into `assembleStructuredExtractionResult`, with `results` passed `inout` so the release of the page results still frees their memory |
| P3 | Step A10 (the sub-batch's counts, each page's checkpoint file, the live-metric increment) into `recordParsedBatch` |
| P4 | Step A4 (the complexity prescan of pages with no checkpoint, and the count that skip Vision) into `prescanPageComplexity` |
| P5b | Step A7's page render (the autorelease-pool block that renders a page or keeps its text layer) into `renderPageForParsing` |
| P5a | Step A7's checkpoint load (a saved page turned back into its result, metrics and placeholder render record) into `loadCheckpointedPage`; the `continue` stays in the host |
| P6 | Step A9 (structure progress and the concurrent parse of every page in a sub-batch, the task group moved whole so its child tasks keep their isolation) into `parseSubBatchStructure` |
| P7 | A8 (in hybrid mode, detects columns and tables on the sub-batch's pages that need Vision, concurrently, and merges the reading-order text into their render records) into `detectSubBatchLayouts` |
| P8 | A1 (decides once per document whether its text layer is garbled (a font-substitution cipher) by reading a sample page with OCR and comparing the two) into `validateDocumentTextLayer` |
| P9 | A6 (takes one sub-batch of pages through render (or checkpoint load), layout detection, structured parsing and its checkpoints, and adds its results) into `parseSubBatch` |
| C1 | In `createStructureAwareChunks`, the nested `appendChunk` and `flushParagraphBuffer` become private methods `appendStructureChunk` and `flushStructureParagraphs`, their bodies unchanged, the captured chunk list, index and buffer passed `inout` and the six call sites given those arguments |
| B1 | B14 (logs how many table, list and paragraph chunks the document produced) into `logStructureBreakdown` |
| B2 | B12 (turns a figure element with an image analysis into its chunk (split when oversized), its continue kept in the host) into `appendFigureChunks` |
| B3 | B11 (turns a list element into one chunk per normalised item, its continue kept in the host) into `appendListChunks` |
| B4 | B7 to B9 (turns a table element into its structural chunk (split above 380 words), its semantic summary and any compatibility rows, its continue kept in the host) into `appendTableChunks` |
| B5 | B6 (a title element updates the current section title and path the following chunks carry) into `trackSectionTitle` |
| B6 | B1 (collects the entities Vision detected in the elements and keeps them for vocabulary learning) into `collectDetectedEntities` |

## The import, broken into steps (2026-11-06, for 5.8)

`RAGService.addDocument` in `RAGService+Import.swift` is being cut into methods, one step per commit, each a move with no change in behaviour: every commit builds for the iOS Simulator, an iOS device and macOS, and `ImportGoldenTests` records the 31 fixtures identically to the commit before (`BenchmarkRuns/2026-11-06-decomposition/specs/import/README.md` has the order and what stays in `addDocument`).

| Step | What moved |
|---|---|
| I01 | Step AB (the import's ProcessingSummary from its timings, counts and chunk statistics, with the library's embedding provider) into `makeProcessingSummary` |
| I02 | AA (document) (rebuilds the imported Document with its complete processing metadata, the file hash and the import's library) into `buildCompletedDocument` |
| I03 | AA (size) (formats the file's size in MB as the B, KB or MB string the summary and telemetry show) into `formatImportFileSize` |
| I04 | U (pairs each passage with its vector and contextual prefix into DocumentChunk records and emits the Chunks prepared event) into `buildDocumentChunks` |
| I05 | S (inputs) (builds each passage's contextual prefix and the token-limited text to embed, translating first when the library asks for it) into `buildEmbeddingInputs` |
| I06 | AF (marks the item complete, records the completion time, kicks pending re-embeds and retrieval auto-tune, refreshes the library's intelligence, cleans checkpoints and schedules a self-tune rebuild if one was asked for) into `finishImport` |
| I07 | AE (defers the document's overview, tags and suggested questions when the app is in the background or more files are queued, and otherwise runs them now) into `enrichOrDeferImportedDocument` |
| I08 | AC (lists the document in its library, updates the chunk count, library stats and processing summary on the main actor, and emits Document indexed) into `recordIndexedDocument` |
| I09 | Y (teaches the library's vocabulary every passage and the Vision-detected entities, records the document, and emits Vocabulary learned) into `learnImportVocabulary` |
| I10 | X (builds the FTS5 rows (with structured table metadata) for every passage and stores them in the chunk-level full-text index) into `storeChunksInFullTextIndex` |
| I11 | W (indexes every passage in Spotlight when the setting allows it, then emits Chunks stored) into `indexChunksInSpotlight` |
| I12 | T (shows the indexing and storing stages with the embedding figures and emits Embeddings generated) into `reportEmbeddingStats` |
| I13 | S (vectors) (shows the embedding stage and generates every passage's vector with live progress, using the import's checkpoint folder as cache) into `generateChunkEmbeddings` |
| I14 | R (Step 1.5) (the self-tune corpus analysis, which can change the library's chunking and embedding settings; it does not run today because allowsSelfTuningScheduling is false for every import) into `autoAdaptConfigurationIfEnabled` |
| I15 | Q (shows the chunking stage with the extraction's live metrics and yields so the interface can draw it) into `showChunkingStage` |
| I16 | P (lists the document in Spotlight when the setting allows it and records that it did, so a failed import removes the entry) into `indexDocumentInSpotlight` |
| I17 | O (counts the document's characters, words and per-passage word statistics and emits Extraction complete) into `measureExtraction` |
| I18 | N (reads and cuts the document into passages and journals how long the main thread went unanswered meanwhile) into `parseDocumentForImport` |
| I19 | L (when the library adapts itself, pre-scans the document's text and stores the chunking plan it recommends before the import uses it) into `prescanChunkingPlan` |
| I20 | J (installs the document processor's text and rich progress handlers, which move the tracked item through its extraction stages) into `installProgressHandlers` |
| I21 | G (picks the library and its embedding service and, when the provider resolves to another one or another dimension, saves the corrected settings and clears the library's vectors) into `resolveEmbeddingService` |
| I22 | C (computes the file's hash (nil when it cannot be read) and records it with the storage path on the tracked item) into `hashAndRecordDocument` |
| I23 | B (resolves the library this import goes to: the one it was queued for if it still exists, redirected to the person's own library unless it is onboarding or a rebuild) into `resolveImportLibrary` |

## Maximum, the compute profile, turns the work up (added 2026-11-10, for 5.8; unmeasured)

With the Compute Profile set to Maximum, the app in front, the device not hot and Low Power Mode off
(`DeviceCapabilityService.isMaximumFidelityActive`; constants in `DeviceCapabilityService.MaximumFidelity`;
`OI_MAXIMUM_FIDELITY=on|off` overrides it for a benchmark): every page read by text recognition is drawn at 432 DPI (`preferredOCRRenderScale`), the layout pass runs at full size on every page (`shouldPreferHighResolutionStructure`), up to 24 hard regions a page are re-read (`prioritizedRescueRegions`), and `pdfRenderingConcurrency` holds fewer pages at once (592 MB a page). The embedding model loads with Core ML's `fastPrediction` specialization. Separately, for every profile: `VisionOCRThrottle` reads its limit and cooldown at each use (they were fixed at the launch's first Vision call), and an import's embedding batch is the chip's `embeddingConcurrency` when that is above 16.
Until this change the profiles only chose which chips may run a job. None of it is measured: benchmark day
(2026-11-11) compares Maximum with Balanced, and it ships only if it reads and finds at least as well.
`[evidence_level: code_verified, confidence: low until measured]`

**The profiles ramp (added 2026-11-10, for 5.8; unmeasured).** Depth now steps up per profile through `DeviceCapabilityService.Depth` and `activeDepth`: Efficiency and Balanced keep 5.7's values, Performance takes the midpoint and Maximum the top. Efficiency saves energy only by halving what runs at once (`paced(_:for:)`: text recognition, pages parsed and drawn, passages embedded), never by reading or searching less, because accuracy comes first. `OI_COMPUTE_PROFILE=efficiency|balanced|performance|maximum` overrides the profile for depth and pacing on one build (`OI_MAXIMUM_FIDELITY` still works). For import: rescue regions 12 / 12 / 18 / 24 (Efficiency / Balanced / Performance / Maximum, `IntelligentDocumentProcessor`); 432 DPI on every page and the full-size layout pass only in Maximum; Efficiency holds half the pages and embeds half the passages at once. `[evidence_level: code_verified, confidence: low until measured]`

## Import haptics, one per file (added 2026-11-16, for 5.8)

An import used to play a haptic at every stage of every file (`triggerIngestionHaptic`, about eight per file), and speech transcription, translation, content tagging and Spotlight indexing each played their own. Now `RAGService+ImportQueue.swift` plays a tick as each file completes, the ingested haptic when the last file still in the queue completes, and a warning when one fails; the four services play none. Haptics play only while the app is active. `[evidence_level: build_verified, confidence: medium, evidence_source: RAGService+ImportQueue.swift triggerIngestionHaptic; not felt on a device]`

## An import never changes library because its library is gone (added 2026-11-18, for 5.8)

`resolveImportLibrary` (`RAGService+Import.swift`, step B of `addDocument`) used to give an import whose library was not listed to the open library, with nothing logged. On the owner's Mac the sample guides, asked for deleted library `BDB0BCA5`, went to General on 2026-11-14 and to Library 4 on 2026-11-18. It now asks `ContainerService.libraryPresence`, which answers one of three:

- **listed**: in the list, or saved by another engine or device since the list was read. The saved list is read off the main thread first (`savedListContains`), and the list in memory is replaced only by a saved list that is not empty and holds the library, so this path never writes a default library.
- **deleted here** (in `deletedContainerIds`): journal `import.libraryGone`, throw `RAGServiceError.importLibraryGone`, before the file is copied into managed storage. The queue marks the item failed (`markIngestionFailed`).
- **not here yet** (neither): journal `import.libraryNotHereYet`, throw `importLibraryNotHereYet`. The queue puts the item back queued, unleased and marked "Waiting for its library to arrive on this device" (`returnToQueueToWaitForItsLibrary`); `nextQueuedIngestionItem` passes a marked item over while its library is unlisted and not deleted, and each workspace reload starts the queue when a marked item's library is listed (`resumeImportsWaitingForTheirLibrary`). It is never called deleted.

`nil` still means the open library (or the person's own when the guide library is open). `[evidence_level: test_verified (DeletedLibraryLeftoversTests) for the deleted and the waiting cases; code_verified for a library saved by another engine and for a waiting item starting once its library arrives, confidence: high; not yet seen on a device]`

A rebuild (`reembedDocuments`) checks its library is listed at the start of each document, takes the library's store by its own record (never `dbFor`, which hands an unlisted library the open one's store), and checks again just before the re-embed path deletes and writes a document's passages and just before the re-import path clears them (`removeDocument(forRebuild:)`). It stops at the first failed check. The documents from that one on keep their passages and their items read "Library deleted" (journal `rebuild.libraryGone`). A library gone from the list that this device did not delete goes into `librariesNeedingIndexRebuild`, so the banner offers the rebuild once it is back. A re-add refused in the gap between the last check and `addDocument` stops the rebuild the same way. `[evidence_level: test_verified for the re-import path (library deleted as the second of three documents starts: one rebuilt, two marked, both kept every passage); code_verified for the re-embed path's checks and the banner case, confidence: high]`

What a deleted library leaves behind is removed from this device where it is found:

- **Document records.** `RAGService.removeRecordsOfDeletedLibraries` (`RAGService+Storage.swift`) runs on the list read from disk, before it is applied, at launch and on every workspace reload that applies a list (every 5 s on the Mac). A record whose library is unlisted and in `ContainerService.deletedContainerIds` (this device's deletions) is left out, and this device's document list is saved without it (`saveDocumentsToDisk(droppingLocally:)`); its full text, Spotlight entry, entity rows and suggested questions are removed after that, once a launch per library. It is **not** recorded in `deleted_documents.json`, which sync merges into the shared folder: this device's list can name a library still alive in iCloud (`OpenIntelligenceEngine.deleteLibrary` calls `deleteContainer` alone; a Local Only library deleted here can share an id another device syncs), and a tombstone would delete the document on every device. No imported file is deleted (it can be the shared folder's copy), and the library's vector store is not opened (a store is opened by its library's record; searches already leave out passages of unlisted documents). A record of an unlisted library this device has not deleted is kept (it may not have arrived from iCloud yet) and counted in `library.orphanRecords` (found, removed, kept), journalled when the counts change. Records are never given another library, and records with no library are left alone. iCloud's `deleted_containers.json` is not read: its folder is resolved privately inside `WorkspaceSyncService`, a hard-boundary file. Because the sync pass keeps an unlisted library's documents as local-only, a record it writes back is left out again at the next reload.
- **Queued imports.** `purgeQueueItemsOfDeletedLibraries` (`RAGService+ImportQueue.swift`) runs at the same two points, so on every reload, and removes with a tombstone the waiting (queued or paused) items of a library known to be deleted that carry this device's lease, live or run out (`isThisDevicesItem`). A tombstone reaches every device through iCloud's copy of the queue, so an item never leased or leased by another device is left alone, in memory and on disk. Finished items stay, so a "library deleted" failure stays on screen until the queue prunes it; a file being imported is left to its import, and a never-leased queued item fails when the queue reaches it. `restorePersistedIngestionQueueIfNeeded` tombstones a restored item of a known-deleted library by the same rule; other such items are skipped as before. `DocumentLibraryView.deleteConflictedLocalLibraries` purges each library's queue before removing it.
- **Deleting a library already gone from the list.** `LibraryDeletion.delete` used to return before any local cleanup when the library was no longer listed. It now cleans up either way (journal `library.deleteLocal` with `listed`), takes the documents the library shows (`documentsForContainer`, so the first library's records with no library go with it), and asks the same rule as `ContainerService.deleteContainer` (`mayDelete`) before removing anything, so a library is never emptied and then kept. With one own library listed, `deleteContainer` used to skip an unlisted id; it now remembers it as deleted.

Also wired: "Add to Library" (`AddToLibraryIntent`) refuses a library deleted here with the not-found error Open Library uses and one not on this device yet with "That library isn't on this device yet", before storing anything; the sample import (`SampleDocumentManager.importSamples`) counts a guide copy unless its library was deleted here, and targets only a guide in a live library (`existingGuideLibrary`); the camera capture bridge (`CaptureToRAGBridge`, Debug builds only) passes the library it is given to the queue.

## A table Vision reads with too few columns is read from the words inside its box (added 2026-11-29, for 5.9)

The PAH paper's Table 7 (page 9: an empty corner over "Sample A" to "Sample E", six named columns NaP to Pyr, each name
over "(mg/kg)", a reference list printed beside it in the page's other column) was stored as six columns: "HEADERS: NaP |
Phe (mg/kg) (mg/kg) (mg/kg) | Chr (mg/kg) | Chr | ...", "ROW 2: A Sample 0.23 B | ...". A first change (27f967f0) was
taken out on 2026-11-29 (e94a8442) because reference-list words entered the table's rows and Sample D stayed split. Four
causes, each general:

- **A word's last character reported far too wide.** PDFKit gave the "3" of "0.13" a box 29 points wide (the others
  about 4) and an inflated height, so the width clamp never fired; the number sat over two columns. `textLayerWords`
  (`DocumentProcessor+Layout.swift`) checks a word wider than 0.7 of its height per character and, when its last
  character is over 2.5 times the others' average width, ends it a character and a half after that character starts
  (`trimmedLastCharacter`). 763 of 96,912 words on 179 pages were checked, 1.16 s against 1.15 s.
- **The text layer's table missed the label column and broke two-line labels** (`TextLayerTableDetector`): a column at
  the table's edge that the header lines leave out (an empty corner) is added when at least two other lines have words
  there; a label line set in under the label above and within its width is that label's second line ("Sample" over
  "A"), where a section label starts at the column's edge; a last row's label line just under it is kept; and a run of
  at most four words, each centred over a column of its own and a column gap apart, is placed word by word ("(mg/kg)
  (mg/kg) (mg/kg)" under three names), never a phrase a word space apart ("Spiking level (ug/g)").
- **Vision's grid kept with too few columns.** A Vision table counted as holding its region when it had at least 70% as
  many cells as the word runs inside it. It is now also replaced when the text layer's words inside its box make a table
  of more columns and that table holds at least 80% of those words (`TextLayerTableDetector.table(inside:words:moreColumnsThan:)`).
- **The replacement searched the whole page.** Text of the other column on the same lines became a column of its own
  ("2017;280:70e8."), and a label's second line that shared its line with such text no longer had one cell, so it became
  a row ("D | publication/wri034318"): the one cause of both wrong rows. The replacement is now read from the words whose
  centre is inside Vision's box (with a 0.004 margin, `wordRegion`), and those words are left out of the page's search.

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

Measured on the 8 PDFs of 2026-11-08 against their 515 page-image checks: 445 against 439 before the change, table checks 137
against 131 of 174, Table 7 all 8 against 2, no file fewer in any column; 5 passages differ from before (16 uncorrected), read
against the page. It replaces one table in those files (Table 7), so it is proven on one. Not covered: an agreement check
against Vision's cells, row labels that span rows, values only Vision reads, poor OCR text layers, one-cell header or foot
lines, right-to-left tables.
`[evidence_level: measured (BenchmarkRuns/2026-11-29-table-box and 2026-11-30-table-box-2) and test_verified
(PageTextRepairTests), confidence: high for those files]`

## A multi-language manual: unmapped heading fonts, doubled bold, and where a section ends (added 2026-12-03, for 5.9)

A 246-page instructions-for-use manual holding one booklet in about fifteen languages answered "What page is cleaning
on?" with its symbols glossary on page 244, on the owner's iPhone on 2026-12-03 (plan and evidence:
`Docs/ai/plans/multilingual-manual-import.md`). Three import defects, each general:

- **Unmapped glyphs.** Every section heading of that manual is set in a font with no Unicode map: PDFKit gives the
  English "Cleaning" on page 16 as eight U+FFFD. Page routing scored text quality on the first 1,000 characters, so the
  page read as trivial and Vision never ran. A page whose text layer holds a run of three or more unmapped characters
  (U+FFFD or private use) is now read by Vision (`TextLayerRepair.hasUnmappedRun`, in `renderPageForParsing` beside the
  word-space rule), whose merge keeps the text layer's words wherever the two agree. A Vision title is accepted against
  such a page when the text layer holds an unmapped run about as long as the title (`titleMatchesTrustedPageText`).
  Unmapped characters are removed wherever text-layer text is stored (`OCRConfiguration.normalizeExtractedText`, the
  garbage filter before it judges a line, and `textLayerWords`), so the real letters beside them are kept: the filter
  used to delete "멸균" with the fifteen U+FFFD after it.
- **Text drawn twice for bold.** PDFKit gives such text with every character doubled ("WWaarrnniinngg::", 6,468 pairs
  in that manual). A token doubled pair by pair as a whole, three pairs or more with a letter, is collapsed, and so is a
  fully doubled token next to it that doubles a non-digit ("1199.." to "19."); a leading run of two or more doubled
  Hangul syllables is collapsed in its token. Real double letters, numbers and hexadecimal colours are kept
  (`TextLayerRepair`, `MultilingualManualImportTests`). Bold printed against the next word with no space is collapsed at
  the start of the token and the space put back (not in Chinese or Japanese), and long doubled runs inside Chinese and
  Japanese tokens are collapsed. Over the whole manual it changed 1,112 lines, each of which only lost copies of the
  character before them, unmapped glyphs or whitespace, and at most gained a space (checked by aligning each line).
- **Where a section ends.** A title stayed on every later passage until another readable title replaced it, so the
  Korean "cleaning" heading on page 240 labelled the sterilization page, an address, the glossary and the back page.
  `SectionScope` ends a section at the next heading, readable or not, at an empty page, and at a page confidently in
  another language than the heading's page (`NLLanguageRecognizer`, 120 characters and 80% at least); the paragraph
  buffer is cut there too, so `SemanticChunker`'s own heading detection cannot carry the title past it. The import logs
  "Sections ended before the next readable heading" with the count for each reason.
  A cut buffer can hold fewer words than `SemanticChunker`'s minimum; it then becomes one passage through
  `createSingleChunk`, which gave every such passage no page until 2026-12-03 (`SemanticChunker.startPage`: the page
  holding its first character now). Found by the parsing recorder: the table of contents of `2024-sportage.pdf` lost p.6
  [measured: `BenchmarkRuns/2026-12-03-manual-fix`, evidence_level: measured, confidence: high].
- **Empty pages.** A page with no text is rendered whole for image analysis (`extractImagesFromPDFPage`, strategy 2),
  and an empty one was described by the model as "A blank white rectangle" and stored as a figure passage: 11 of the
  manual's pages, one cited as the page of the cleaning steps. `ImageUnderstandingService.analyzeDocumentImages` now
  drops an image whose colour channels each span 6 of 255 or less inside a 1% margin (`isVisuallyBlank`, Core Image's
  `CIAreaMinMax`; the margin skips the part-drawn edge column of a page whose width is not a whole number of pixels)
  before classification, OCR and description, and logs "image is a single colour, not described or stored".

Libraries imported before keep their passages until the file is imported again.
`[evidence_level: code_verified, measured (PDFKit on the manual, 2026-12-03), test_verified (MultilingualManualImportTests),
confidence: high for the rules; the manual's re-import is checked on device]`


## A scanned import on a small-memory iPad: main-thread load and Vision width (added 2026-12-10, for 5.9)

An 8 GB iPad Air (M1) on iPadOS 27.3 beta ended three times on one long scanned PDF in 5.8: twice inside Apple's
TextRecognition, once killed by the scene-update watchdog in the background with its main thread laying out the import
log. Plan, evidence and cited lines: `Docs/ai/plans/ipad-import-crashes.md`. What changed:

- **Queue saves.** `RAGService.updateIngestionItem` saves the persisted queue at once on a change of stage, an end, a
  pause or a requeue, and coalesces progress within a stage to one save every two seconds (`IngestionQueueSaveCoalescer`, one per engine).
  A stopped file still resumes from its page checkpoints, which are written separately.
- **The panel in the background.** `IngestionQueueOverlay` keeps drawing the queue as it was when the scene left the
  foreground; `IngestionConsoleView` is `Equatable` and is laid out again only when its lines change.
- **Page drawing.** `parseSubBatch` yields the main actor after each page it draws. Drawing itself is still on the main
  actor `[code_verified]`.
- **Vision memory gate.** `VisionMemoryGate` (VisionOCRThrottle.swift): the chip's width stays, and a job that would
  start beside another waits while the memory left to the app is under 768 MB (at most 10 s). A job alone always
  starts; the Simulator and the Mac never wait. Same requests and pixels.
- **One full-size copy a page.** `StructuredDocumentParser.parsePageImage` draws the full-size image once and reuses it
  for the tiled pass and both fallbacks.

`[evidence_level: code_verified, test_verified (QueueSaveCoalescingTests, VisionMemoryGateTests); confidence:
medium for the watchdog, low for the TextRecognition crashes; not measured on a device]`
