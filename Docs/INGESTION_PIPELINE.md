# Ingestion pipeline

This page describes how the app reads a file, cuts its text into passages, turns the passages into vectors and stores them for search. It describes version 5.9 (build 519). `Docs/SHIPPED_VERSION.json` records which version is live on each platform. A sentence marked "(2026-12-24)", or a paragraph marked "added 2026-12-24 against the working tree", describes a fix that is written and isn't in 5.9. One marked "from 5.9.1" describes the next version, and is read from its code before it was released.

> **Read this file by section, never whole** (it is large): `grep -n '^## ' Docs/INGESTION_PIPELINE.md`, then the section a task touches.

- **Section 1** follows a file from the import to the point where a question can find it, with a diagram and a numbered list.
- **Sections 1.5 to 4** cover the stages one at a time: where files come from, how each type is read, how the text is cut, and the two indexes.
- **Section 5** covers speed, resuming, the import queue and the size limits.
- **Section 5b** covers token counting, and **section 6** the settings the app changes by itself.
- **The sections after 6** each cover one change made for 5.8 or 5.9.
- **Corrections**, at the end, links to the earlier wording that was wrong, with the notes that corrected it.

The code decides when this page and the code disagree. A tag in brackets says how a statement was checked and where. Its line numbers were right on the date of the check and move with later edits, so look a function up by its name. Changes to ingestion and sync before 5.3 are in `Docs/Archive/CHANGELOG_2.0_to_5.2.md`.

---

## 1. Overview

The app turns a file (a PDF, an image, text, an Office document, a recording) into passages with metadata, and stores them in two indexes: a keyword index (SQLite FTS5) and a vector index. Reading, cutting, embedding and storing all run on the device.

The two indexes aren't written at the same time. The keyword index gets the whole document before the text is cut, with one row per page for a multi-page PDF or a batch of a large one, and one row per passage after the vectors are stored. A single-page PDF and every other file get no page rows. A file imported in pieces stores its whole text once at the end, and an XML file over 50 MB stores the joined text of its passages. The diagram is in the order the code runs, and "The order the code runs", after it, gives the steps. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source: DocumentProcessor+Import.swift processDocument, RAGService+Import.swift addDocument and storeChunksInFullTextIndex, RAGService+TextStreaming.swift importLargeTextStreamed]`

```mermaid
flowchart TD
    QLOAD[Load coordinated ingestion queue] --> QMERGE[Merge deletion-wins tombstones]
    QMERGE --> QRESTORE[Read ingestion_state.json: report pages already indexed]
    QRESTORE --> QDECIDE{Interrupted work remains?}
    QDECIDE -- Continue --> A
    QDECIDE -- Stop or Discard --> QTOMB[Save a mark that the item was dropped. Dropping a repair also holds later ones back]
    EMPTY[Metadata exists but vectors or passages are missing] --> SINGLE[Sequential single-flight repair queue]
    SINGLE --> SUPPRESSED{Library repair suppressed?}
    SUPPRESSED -- Yes --> WAIT[Wait for explicit import or manual rebuild]
    SUPPRESSED -- No --> REEMBED[Embed the stored passages again. With none stored, import the file again]
    A[Import File] --> COPY[Copied into the workspace and queued, one item per file]
    COPY --> SERIAL[Serial loop: one file at a time, 120 s lease]
    SERIAL --> DUP{Same file already in this library, by SHA-256 or stored path?}
    DUP -- Yes --> SKIPDUP[Skipped: Already imported]
    DUP -- No --> QUOTA{Plan has room?}
    QUOTA -- No --> QERR[Document quota error]
    QUOTA -- Yes --> EMB[The library's embedder. A stand-in provider queues a rebuild of the library]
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
    SPOT1 --> K[Embedding with Core ML, each passage with a file name and section prefix]
    PROFILE[GPU Execution Profile] --> E
    PROFILE --> K
    K --> L[BNNS Vector Storage: one flat Float32 file per library, in arrival order, rewritten whole at each save]
    L --> SPOT2[A Spotlight entry per passage]
    SPOT2 --> J[SQLite FTS5, second write: one row per passage]
    J --> VOCAB[Library vocabulary, then the vector store is saved again]
    VOCAB --> LISTED[Document listed and saved: searchable from here]
    LISTED --> ENRICH[One overview passage, content tags, suggested questions: when the import queue is empty and the app is in front]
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
    S6 --> S7[Put on the waiting list. Overview, tags, questions and word lists come later, from a sample. Through 5.9 only the questions, at once]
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

### The order the code runs

These are the steps for a file imported whole. Steps 1 and 2 are the queue. `RAGService.addDocument` (RAGService+Import.swift:33) runs steps 3 to 7 and 13 to 21, and `DocumentProcessor.processDocument` (DocumentProcessor+Import.swift:67) runs steps 8 to 12.

1. **Copy and queue.** The file is copied into the app's workspace (§1.5), and `enqueueDocuments` saves one `IngestionItem` per file and starts the queue's task (RAGService+ImportQueue.swift).
2. **One file at a time.** `runIngestionLoop` claims a 120-second lease on the next queued item and waits for `addDocument` to finish before it takes another (RAGService+ImportQueue.swift).
3. **Library, managed copy, iCloud, duplicate check, plan.** `resolveImportLibrary` first settles which library the file goes to. `addDocument` then copies a file from outside the workspace into it (`prepareManagedDocumentURL`), waits for an iCloud placeholder to download, and hashes the file with SHA-256 (`hashAndRecordDocument`). A file the library already holds, by that hash or by its stored path, is skipped as "Already imported". Then the plan's document limit is checked. A rebuild of a document already in the library skips both checks, and an onboarding sample skips the plan check.
4. **The embedder.** The library's provider, or `coreml_sentence_embedding` at 384 dimensions when the library names none. When that provider isn't available, `EmbeddingService.forProvider` falls back to the bundled Granite model through Core ML, and last to Apple's `NLEmbedding` at 512 dimensions. `resolveEmbeddingService` then records the stand-in on the library and queues a rebuild of its other documents. When the vector size changed too, the library's search index starts over and its old files are set aside until every document is whole (`invalidateVectorStore(for:clearStorage: true)`). Through 5.9 it cleared the library's vectors in both cases, and the other documents had none until a health check noticed.
5. **File type**, from the extension (`detectDocumentType`, DocumentProcessor.swift).
6. **The chunk-size pre-scan**, when the library's `autoAdaptDimension` is on, as it is for a new library (KnowledgeContainer.swift). Before each import, the first 10 pages of a PDF, or the first 10,000 characters of a file that reads as UTF-8 text, give a plan of 280 to 420 words with 50 to 70 words of overlap, saved on the library as an `.auto` chunking directive (`prescanChunkingPlan`, `extractPreviewText`, and `buildChunkingPlan` in AdaptiveEmbeddingOptimizer.swift). Step 10 clamps it to 260 and 50 (§6).
7. **Very large files leave here.** A PDF over 10 MB goes to `importLargePDFStreamed` (batches of 15 pages) and a text, Markdown or JSON Lines file over 8 MB to `importLargeTextStreamed` (pieces of about 2 MB), and each does the rest itself (§5). Both embed each passage with its file and section prefix, as the normal path does (`RAGService.passagePrefix`; through 5.7 it was a bare `"<file name>: "` with no section). Neither writes Spotlight entries. The document's own entry comes later, when the background task refreshes the entries from the saved records, and its passages never get one. **From 5.9.1** both put the document on the same waiting list as any other import (step 20), so its overview passage, content tags, suggested questions and words for the library's vocabulary come when the queue is empty and the app is in front, made from up to 400 of its passages (§5, "Saved first, improved after"). Through 5.9 neither got an overview, tags or vocabulary, and each wrote its suggested questions itself. Both end with the library analysis (RAGService+Streaming.swift, RAGService+TextStreaming.swift). `[evidence_level: code_verified, confidence: high, evidence_source: RAGService+Streaming.swift:346, RAGService+TextStreaming.swift:353, RAGService+ImportEnrichment.swift, read 2026-12-25]`
8. **Read the text**, by type (§2). First, `processDocument` reads an XML file over 50 MB with a streaming SAX parser that returns its own passages and stores their joined text, with no page rows, so steps 9 to 12 don't run for it. When its text and attribute values need more than 50,000 passages it is read once more without the values; that reading is kept, with a last passage that says the values were left out, only when the text is at least a tenth of the text and values together, and otherwise the import fails with `tooManyPassages` (2026-12-24). It refuses any other file over 500 MB that it would read whole (`fileTooLarge`). A PDF read in page ranges by `importLargePDFStreamed` never holds the whole file as text, so that limit doesn't apply to it.
   - **PDF.** The OCR languages are first narrowed from the text layer of the first 50 pages (`detectDocumentRecognitionLanguagesIfNeeded`). The custom words Vision gets are the universal list only (`OCRConfiguration.universalCustomWords`). The document's own vocabulary is mined only in `extractTextFromPDFWithPages`, which no import reaches on a supported system (§5, "OCR language narrowing"). Phase -1 then looks at three sample pages, runs OCR on the one with the most text in a script Vision reads, and calls the text layer scrambled when the two sets of words have a Jaccard similarity (shared words over all words) under 0.15. Under 0.45 it also calls it scrambled when the layer holds five or more number tokens and those match under 0.25 (the SHX check, for CAD fonts). A scrambled layer sends every page to Vision (`validateDocumentTextLayer`). Next a document-level test picks hybrid mode, when the layer isn't scrambled and more than 60% of up to five sampled pages hold over 100 characters of acceptable text, and OCR mode otherwise (`pdfHasGoodNativeText`). `PageComplexityAnalyzer` then marks each page as direct text, spatial text, or one of three OCR levels, and the page is read from its text layer by word position or with Vision, by the rules in §2. Vision is `RecognizeDocumentsRequest` on the page drawn at 360 DPI, or at 432 DPI for a hard page, for every page of a scrambled layer and for every page under Full Power (stored as `maximum`). `RecognizeTextRequest` runs too when the structured parse caught under 30% of the words. In hybrid mode `LayoutAwareExtractor` also reads each Vision page for columns and reading order, and on a page with no structured table, unless it's a scan under a text layer, its text replaces Vision's paragraphs. Repeated headers and footers are removed (`removeRepeatedHeadersFooters`), and pictures in the PDF are described by the on-device model (`analyzeEmbeddedImages`).
   - **Photo.** The structured parse, then an `[Image: <type>]` line, the classifier's top five labels, the recognized text with any barcode or QR code first, and a `Description:` line that the on-device model (`SystemLanguageModel.default`) writes (ImageUnderstandingService.swift). **So a photo's passages hold words that aren't in the picture.**
   - **Recording.** Transcribed on the device: `SpeechAnalyzer` with a `SpeechTranscriber` first, otherwise `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true`. Eight extensions (m4a, mp3, wav, caf, aiff, mp4, mov, m4v), with aac, wave and aif added from 5.9.1, and at most 2 hours (`supportedExtensions` and `maxDurationSeconds`, SpeechAnalyzerService.swift; `maxTotalDurationSeconds`, AudioTranscriptionService.swift). The language is the one the file's name states, and otherwise English. From 5.9.1, on a device that isn't set to English, short samples of the recording decide (§2, "Audio and video").
   - **Office.** `.docx`, `.xlsx` and `.pptx` are read from their zipped XML. A legacy `.doc`, `.xls` or `.ppt` gets the same type, doesn't open as a ZIP, and throws `officeFormatNeedsConversion` (DocumentProcessor+MediaAndOffice.swift). Pages, Numbers and Keynote always throw (§2.6).
9. **Clean-up, then the first keyword-index write.** Junk OCR lines are filtered (a PDF's page by page while it's read, any other file that used OCR here), and the text is normalized off the main actor. Then **the whole cleaned document goes into the keyword index (the `documents` FTS5 table) before anything is cut** (`storeText`), with one row per page in `document_pages` when the text has more than one page or is a batch of a large PDF. A document category is then picked by keyword scoring.
10. **Cut into passages.** Target 260 words, at most 310, an overlap of 50 and a minimum of at least 60. A table over 380 words is split by rows, each item of a structured list is a passage of its own, and each table also gets a summary passage (§3). Each passage gets its metadata here. A prose passage gets its top 5 keywords, section title and path, page, up to 15 named entities (from `NLTagger` and a supplement of capitalized words that always runs), abbreviations and cross-reference targets (SemanticChunker+Boundaries.swift, SemanticChunker+Extraction.swift), and a table, list or figure passage up to 20 keywords (`extractKeywordsFromStructuredElement`).
11. **The 430-token split.** Each passage is counted with the embedder's own tokenizer (Granite's, a byte-pair tokenizer), and one over 430 tokens is split into `[Part N]` parts of at most 420 (`enforceTokenLimitOnChunks`, `OversizedChunkSplitter`).
12. **Apple's data detector over the whole text**, the first 1,000,000 characters. Its matches go to the library's vocabulary and not into the passages. **The entity index (`EntityIndexService`) is never filled**: nothing calls its `indexChunk` or `indexChunks`, and only the deletion paths and a statistics log reach it.
13. **Gazetteer terms** (names and terms collected from the text; from 5.9.1 they're kept by document and removed with it, where 5.9 kept one list that nothing was removed from), **and a Spotlight entry for the document** (`indexDocumentInSpotlight`). From 5.9.1 the entry doesn't name the document as the app's Siri item, because that item could take the tap (`DECISIONS.md`, 2026-12-25).
14. **Embed.** Each passage is embedded as `"[<file name>] [<Section > Path>] "` and its text, translated first when the library has a translation target. The file name loses its extension, and its underscores and hyphens become spaces (`passagePrefix`, `buildContextualPrefix`). The model is IBM's `granite-embedding-small-english-r2` through Core ML on every platform, 384 numbers a passage, taken from the first (CLS) position inside the model (CoreMLSentenceEmbeddingProvider.swift). `NLEmbedding` at 512 is the last stand-in (step 4). An import stops when more than half of a batch's vectors are unusable (`EmbeddingVectorCheck.requireUsable`).
15. **The vector store write.** `BNNSVectorDatabase.storeBatch` appends each vector **in arrival order** to the store's buffers in memory, and `persist()`, called right after it, rewrites the library's three files whole (`_vectors.bin` of raw Float32, `_norms.bin` and `_meta.json`), each to a temporary file that is then moved into place, vectors first. There is no index, no quantisation and no grouping. §4 has the search.
16. **A Spotlight entry per passage** (`indexChunksInSpotlight`).
17. **The second keyword-index write: one row per passage** in the `chunks` FTS5 table, stemmed, with section titles weighted (`storeChunksInFullTextIndex`, and §4).
18. **The library's vocabulary**, from the passages and the detected entities (`learnImportVocabulary`). Then `persist()` runs again, and it writes nothing unless the store changed after step 15.
19. **Listed.** The document joins the list, and the list is saved (`recordIndexedDocument`). Only from here can a question find it, because a question uses only the passages of a listed document.
20. **Enrichment**: one overview passage, content tags and suggested questions (§5, "Saved first, improved after"). For a file the import queue manages, which is every file a person adds, these run when the queue is empty and the app is in front (`enrichOrDeferImportedDocument`, `runDeferredEnrichmentsIfNeeded`). From 5.9.1 a file read in pieces waits for them the same way (step 7).
21. **Done.** The item is marked complete, the retrieval settings are tuned to the library's document types, and the library analysis is refreshed (`finishImport`).

Not done at import, on any path: clustering or topic grouping of the passages (k-means appears only in the visualization code, `AtlasLabeling.swift` and `LibraryVisualizationEngine.swift`), a summary tree above the one overview passage, and the entity index.
`[evidence_level: code_verified, confidence: high, evidence_source: 5.9's source, the functions named in each step, read on 2026-12-24; nothing built or run for this list]`

---

## 1.5 Import entry points

Everything above starts at `A[Import File]`. The three surfaces in the table stage files the same way. Files also arrive from the Share extension (`SharedInboxImport`), watched folders (`WatchedFolderService`), a dropped folder, paste (`PastedContentStaging`), the document scanner, files attached in Chat, a saved web page, the Mac's Services menu, and the Siri and Shortcuts action (`AddToLibraryIntent`), so a change to the import path has to be tried from those too. `[evidence_level: code_verified, confidence: high]`

| Surface | Platform | Mechanism |
|---|---|---|
| Library "Add Documents" | iOS | `UIDocumentPickerViewController` with `asCopy: true`, in a sheet |
| Library "Add Documents" | macOS | `MacDocumentImportPanel`, which calls `NSOpenPanel.beginSheetModal(for:)` with no SwiftUI sheet |
| Finder drag-and-drop onto the library | macOS, iPadOS | `.dropDestination(for: URL.self)` on the library area, in three parts: the header above the row of libraries, everything below it, and the import panel (`DocumentLibraryView.takingDroppedFiles(as:)`, 5.7) |

The row of libraries is in no part, so a file dropped on it isn't taken. Each part takes a drop anywhere in its frame. Through 5.6 one target went around the whole area, and on iOS 27.0 a target around the row kept its chips from being dragged into a new order: SwiftUI reported the dragged chip's own place, so no library moved. `[evidence_level: measured in the iOS 27.0 Simulator, 2026-10-19: the reorder with a probe app and with the app's own build, files dropped on the parts with the probe app only (kept in BenchmarkRuns/2026-10-19-library-reorder); confidence: medium; not tried on a Mac or an iPad; evidence_source: DocumentLibraryView.swift takingDroppedFiles(as:), libraryPicker]`

**All three copy into the app's workspace before importing**, through `ImportedFileStaging.copyIntoWorkspace` in [DocumentPicker.swift](../OpenIntelligence/Features/Documents/Components/DocumentPicker.swift). The app doesn't import by reference, because a library pointing at files outside the workspace wouldn't sync across devices and wouldn't survive the original being moved. That function also sets the copy's modification date to now, which keeps `WorkspaceSyncService`'s 15-minute sweep from treating a just-imported file as stale. When one file of a batch fails to copy, it's logged and skipped, and the others go on. `[evidence_level: code_verified, confidence: exact]`

**macOS never uses `NSOpenPanel.runModal()`.** `runModal()` starts a nested modal loop, and AppKit refuses to start one from inside a CATransaction commit, which is where SwiftUI runs `onAppear`. Until 2026-08-27 all three macOS pickers called it there, so the panel was discarded before it appeared: a capture that day recorded three `Suppressing invocation of -[NSApplication runModalForWindow:]` warnings, an `_NSDetectedLayoutRecursion`, and 2,064 lines of `CUICatalog` window-chrome relayout from the orphaned sheet. `beginSheetModal(for:)` is asynchronous and has no such restriction. `[evidence_level: device_log_proven, confidence: exact, evidence_source: macOS capture 2026-08-27]`

**Drops.** The plan is checked before any copy: `canAddDocument(currentCount:)`, with the count of every document in the app, shows the plan sheet when the document limit is already reached, and never on a plan with unlimited documents. A dropped folder is opened, and the files inside it that the app imports come in, through its subfolders, at most `folderFileRoom` of them (the plan's room left, never more than 500). Loose files are all staged and queued (`ImportedFileStaging.copyIntoWorkspaceExpandingFolders`). Each queued file is checked against the plan again when its turn comes, so the files of a drop past the limit fail one by one with the document quota error. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentLibraryView+Actions.swift handleDroppedFiles, DocumentLibraryView.swift folderFileRoom, DocumentPicker.swift copyIntoWorkspaceExpandingFolders, EntitlementStore.swift canAddDocument, RAGService+Import.swift addDocument]`

---

### Files handed over by another app (since 5.7)

`Info.plist` declares `CFBundleDocumentTypes` for the formats the import path reads (role Viewer, rank Alternate), so Files, Mail and share sheets offer the app for those files. Through 5.6 the app declared none, so it was never offered, and the main view's URL handler discarded any address that wasn't `openintelligence://`. On iPhone and iPad `LSSupportsOpeningDocumentsInPlace` is NO, so the system hands the app a copy. That key is a build setting in `project.pbxproj`, NO for the iOS SDKs and YES for macOS, because the Mac build refuses NO (a Mac always opens a file in place, and the handler copies it into the app either way).

A file another app hands over is shown before it's added. `ContentView.importOpenedFile` copies the file into the app, removes the system's copy from the app's own `Documents/Inbox` (iPhone and iPad only; on the Mac the address is the person's own file, opened in place, and is left alone), and sends it to the Documents screen as its own request (`AppDestination.openedFiles`). The Mac's Services menu and the document scanner still post `importFiles`, because the person already chose to add. The Documents screen runs the plan check and then shows `OpenedFilesSheet`, where each file opens read-only in Quick Look. Nothing joins a library until Add to Library, which copies the files into the library's folder and runs the usual import review. Don't Add removes the app's copies, and only those two close the sheet. Files handed over while the sheet is open join it.

**The name a file is stored under.** A copied file keeps its name, and gets "-2", "-3" and so on when that name is taken. From 5.9.1 a name is also taken when a listed document with other contents has it and that document's own file isn't on the device yet, which is common right after a library syncs. Through 5.9 the new file took the name, was reported as "Already imported" and wasn't added. Adding a document's own file again gives it its old name, which puts a missing file back. When the saved list of documents can't be read at all, a file never gets the name it came with, because nothing says who has it. Two files added at the same moment under one name can't replace each other: a name that another copy took first is refused, and the file gets the next one. `[evidence_level: code_verified, confidence: high, evidence_source: KnowledgeContainer.swift nextAvailableImportedDocumentURL, storeImportedFile and ImportedFileList, 2026-12-25; tests in Night591StoredNameTests]`

**A link is stored as the file it leads to** (from 5.9.1). Through 5.9 a symbolic link that a person picked was copied as a link, so the document was lost when the original moved or was deleted. `AppSupportPaths.pickedFile(at:)` finds the original, and it's copied under the picked name. A link to a folder, or one that can't be followed, is refused with the reason. `[evidence_level: code_verified, confidence: high, evidence_source: KnowledgeContainer.swift pickedFile; tests in Night591PickedLinkTests]`

**Files that were opened and neither added nor refused** (from 5.9.1). When the app is closed while the sheet is up, the copies stay, and the next launch shows them again in the same sheet, which says "You opened this file earlier and it wasn't added." Through 5.9 those copies stayed in the app's storage and nothing listed them.

- The sheet can miss the request when another screen is up, so the app asks up to three times in a launch (`ContentView.offerFilesLeftFromAnEarlierRun`). It asks again at each later launch while files are still waiting.
- It doesn't ask when the app was opened on a document (from Spotlight, an action or a link), or beside a file opened in this run, whose Don't Add would take the older ones too.
- When the plan has no room, the app says so once and the files keep waiting. With no room, 5.9 opened the plans screen and discarded the copies.
- A copy is made under the hidden name `.unfinished-copy` and renamed when it's whole, so half a file is never offered. The leftovers of a copy that was cut short are removed at a later launch.
- Don't Add removes only the files that were on screen at the tap.
- A copy that was added is removed once its document is in the library, not before. If the import fails, or the plan is full, the copy stays and is offered again. After a failed import the sheet gives the reason. If the import review is canceled, or can't read a file, the sheet comes back at once.

`[evidence_level: code_verified, confidence: high, evidence_source: DocumentPicker.swift ImportedFileStaging, OpenedFilesSheet.swift, ContentView.swift:1224-1261, DocumentLibraryView+Actions.swift showOpenedFiles, finishOpenedFiles and addOpened, read 2026-12-25]` Not run on a device.

While the sheet is open the copies wait in the local cache's `OpenedFiles` folder (`ImportedFileStaging.viewingFolder`), which iCloud sync never sweeps. `ImportedDocuments` is swept of files no document uses once they're 15 minutes old, and with a file sent by AirDrop the app's copy is the only one. The system's document browser (`DocumentGroup`) isn't used, because it would make a document window part of the app's launch for a file the person may not keep. `[evidence_level: build_verified, test_verified for the request and its link (AppLinkTests); confidence: medium; evidence_source: Info.plist; project.pbxproj; the merged Info.plist in the simulator product of 2026-10-09; OpenedFilesSheet.swift; DocumentLibraryView+Actions.swift showOpenedFiles, finishOpenedFiles, importOpenedFiles; ContentView.swift importOpenedFile]` Not opened from Files or AirDrop on a device, and not exercised on a Mac.

## 2. Text extraction lanes

### PDF ingestion

Every PDF goes through `extractStructuredPDFContent` and `extractWithStructuredParsing` (DocumentProcessor+StructuredParsing.swift). The app needs iOS or macOS 26, so the branch for older systems never runs. How a PDF is read is decided twice, once for the document and then page by page.

**For the document.** Phase -1 reads one sample page with OCR (of three sampled, the one with the most text in a script Vision reads). It calls the text layer scrambled when its words and OCR's have a Jaccard similarity under 0.15, or, under 0.45, when the layer holds five or more number tokens and those match under 0.25 (the SHX check). A scrambled layer sends every page to Vision. Otherwise `pdfHasGoodNativeText` picks hybrid mode when more than 60% of up to five sampled pages hold over 100 characters of acceptable text, and OCR mode when they don't.

**For each page.** `PageComplexityAnalyzer` picks direct text, spatial text or one of three OCR levels. A page is read from its text layer by word position (`extractTextWithSpatialOrdering`) unless one of these sends it to Vision:

- the analyzer picks OCR, or finds a scan under a text layer;
- the analyzer picks spatial text for a page with tables, dense numbers, more than one column, a complex layout, list or header patterns, low text coverage or fine print (`shouldForceVisionForAdaptiveRecovery`);
- the text layer prints no spaces between words (`textLayerLacksWordSpaces`, since 5.8), or holds a run of characters with no Unicode mapping (`TextLayerRepair.hasUnmappedRun`, since 5.9).

A page mostly in a script Vision can't read, such as Greek or Hebrew, is read from its text layer all the same, unless it's a scan under a text layer or the document's layer is scrambled (§5, "A text layer in a script Vision does not read").

**A page Vision reads** is drawn at 360 DPI, or at 432 DPI for a page with fine print, tables, columns, dense numbers, a complex layout, strong headers or little text, for every page of a scrambled layer, and for every page under Full Power (stored as `maximum`) (`preferredOCRRenderScale`). `RecognizeDocumentsRequest` in [StructuredDocumentParser.swift](../OpenIntelligence/Services/Document/Processing/StructuredDocumentParser.swift) finds its tables, lists and headings, on a half-size copy of the page unless the page is a hard one. `RecognizeTextRequest` runs too, at full size, when the structured parse caught under 30% of the words.

**In hybrid mode** [LayoutAwareExtractor.swift](../OpenIntelligence/Services/Document/Processing/LayoutAwareExtractor.swift) also reads each such page for columns and reading order. On a page with no structured table, unless it's a scan under a text layer, its text replaces Vision's paragraphs and figures, and Vision's lists and titles stay. In OCR mode it doesn't run, so it's used only for a PDF whose text layer is good, never for a scan or a scrambled layer.

Repeated headers and footers are then removed, and pictures in the PDF get a description from the on-device model. `[evidence_level: code_verified, confidence: high, evidence_source: 5.9's source, read on 2026-12-24: DocumentProcessor+StructuredParsing.swift extractStructuredPDFContent, pdfHasGoodNativeText, validateDocumentTextLayer, renderPageForParsing, detectSubBatchLayouts, parseSubBatchStructure, assembleStructuredExtractionResult; DocumentProcessor.swift preferredOCRRenderScale, shouldForceVisionForAdaptiveRecovery, shouldPreferHighResolutionStructure; StructuredDocumentParser.swift parsePageImage]`

### Image ingestion

- Standalone images (png, jpg, jpeg, heic, heif, tiff, tif, gif, bmp, webp) run through `StructuredDocumentParser.parsePageImage` first, the same `RecognizeDocumentsRequest` path PDFs use, and its output is put before the classification and the model's description from `ImageUnderstandingService`. When the parse fails, the image keeps the text recognition, the labels and the description alone. Until 2026-08-08 this path never used the structured parser. It used `VNRecognizeTextRequest`, which returns lines of text in reading order and can't say that a value belongs to a row and a column, so the same table gave cells inside a PDF and flat lines when photographed. `[evidence_level: code_verified, confidence: exact]`
- **What a photo's text holds.** After the structured parse come an `[Image: <type>]` line, `Content:` with the classifier's top five labels, `Text:` with the recognized text (any barcode or QR code first, from 5.7), and `Description:` with the sentence or two the on-device model (`SystemLanguageModel.default`) writes, or the classifier's own description when the model gives none. All of it is cut into passages, embedded and indexed like the page's words, so **a photo's passages hold words that aren't in the picture**, and a search can match the model's description or a label. `[evidence_level: code_verified, confidence: high, evidence_source: ImageUnderstandingService.swift, DocumentProcessor+ImagesAndOCR.swift]`
- **Tables in a photo.** A table is stored as its `textRepresentation`: rows, cells and a Markdown table, the text a PDF's table gets. A photo's table is cut into passages with the rest of its text, where a PDF's table is a passage of its own. A list is stored as its items and a figure as its description. From 2026-08-08 through 5.6 the image path stored Swift's own description of these parts instead (`StructuredPageContent.plainText(of:)` returned `String(describing:)`), so a photographed receipt held "table(OpenIntelligence.TableData(pageNumber: 1, rows: ..." in its text and passages. A photo imported before 5.7 keeps that text until it's imported again. `[evidence_level: measured (the household receipt's passages in the iOS 27.0 Simulator, 2026-10-20), code_verified, test_verified (StructuredPageContentTests; full suite in the iOS 27.0 Simulator on 2026-10-20: 1,300 tests, 6 skipped, 0 failures), confidence: high]`

### Camera capture

- **In a shipping build** scanning a document goes through the system's scanner (`SystemDocumentScanner`, `VNDocumentCameraViewController`), and the Lock Screen capture extension uses the system camera.
- **The app's own camera path is in Debug builds only**, since 5.7. It is `CameraVisionOverlayView`, `CameraManager`, `CaptureToRAGBridge` and `CameraOverlayGeometry`, with the chat's presenter and its "Look at Something" menu item, all behind `#if os(iOS) && DEBUG`. `LiveObjectDetectionService` is in Debug builds too, with no caller (§2.8). `DocumentCaptureView` and its `SmartCaptureManager`, `CaptureMode` and `SmartCaptureResult`, and `LiveAnalysisService`, had no caller and were deleted on 2026-11-06. `[evidence_level: build_verified and measured (an iOS Release build on 2026-10-20 holds no symbol of these types), confidence: high, evidence_source: the files' #if in 5.9's source, ChatScreen.swift, ChatScreen+Body.swift, AttachmentPicker.swift]`
- In that Debug path, a capture of a document runs `RecognizeDocumentsRequest` and prefers its structured output. A capture of anything else skips it, because a photo of a pet or a landscape has no document structure to find. When the parse fails or is empty, the flat OCR text is kept.
- Until 2026-08-08 this path had two defects. `CameraManager.analyzeCapture` sorted its OCR lines into reading order and then joined them with a space, which lost every line break, and it never reached the structured parser, so a photographed spec sheet gave flat text while the same page as a PDF gave cells. `[evidence_level: code_verified, confidence: exact]`

**Which Vision request.** `RecognizeDocumentsRequest` is Apple's document-understanding request, introduced at WWDC25 for iOS 26. It parses tables and groups cells into rows by itself, and nothing had replaced it when Apple's documentation was read on 2026-08-08. `VNRecognizeTextRequest` stays on purpose, for images where no document is found and for the text-only checks listed in §5. Sources: [WWDC25 session 272](https://developer.apple.com/videos/play/wwdc2025/272/), [RecognizeDocumentsRequest](https://developer.apple.com/documentation/vision/recognizedocumentsrequest), [Recognizing tables within a document](https://developer.apple.com/documentation/Vision/recognize-tables-within-a-document).

### Text and Markdown ingestion
- Text files, Markdown notes and source code are read directly. Markdown's headers and code blocks are parsed, so a passage keeps the path of the sections it's under.
- **Encoding** (since 5.7). `DocumentProcessor.decodeTextFile` decides how the bytes of a text, Markdown, code or JSON file, or of each piece of a large one, are read. It tries, in order:
  1. UTF-16 by its byte-order mark;
  2. UTF-16 with no mark, when the file has zero bytes and is either not UTF-8 or a tenth control codes;
  3. UTF-8;
  4. Foundation's detection (`NSString.stringEncoding(for:encodingOptions:convertedString:usedLossyConversion:)`, lossless results only);
  5. Windows-1252, then Latin-1.

  A leading byte-order mark is dropped, and the log names any encoding other than UTF-8. Through 5.6 the order was UTF-8 then Latin-1, which never fails, so a file in any other encoding was imported as garbage with no error. Mac Roman isn't handled (the detection names another encoding for it). `[evidence_level: measured on macOS 27 with a copy of the function, 13 cases; test_verified, confidence: medium, evidence_source: DocumentProcessor.swift, IngestionAccuracyTests]`

---

### JSON and JSON Lines (since 5.7)

`JSONRecordExtractor` (`Services/Document/Processing/JSONRecordExtractor.swift`) reads these files as records, and `processDocument` gives each record its own passage. Through 5.6 they were read as code or plain text and cut wherever the chunker's word window fell, and `.jsonl` was in neither picker. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor.swift detectDocumentType and extractTextWithPageInfo at commit 7025657; DocumentPicker.swift and AttachmentPicker.swift type lists at the same commit]`

- **What a record is.** One line of a `.jsonl` or `.ndjson` file, or one element of a top-level array in a `.json` file. A top-level object gives one record holding its plain values, then one per member that is a non-empty object or list, and a list of objects gives one record per element (`messages[1]`, `messages[2]`).
- **What a record's text is.** A header line, `Record N of T`, then one `path: value` line per value. Nested objects extend the path with a dot (`owner.name`), a list of plain values shares one line, and a list that holds objects or lists is numbered from 1. A string value keeps its own line breaks. Its lines after the first are indented by two spaces, so no line of a value starts in the first column, where a header does.
- **The file's own text is kept.** The extractor has its own reader, `JSONValue.parse`, because `JSONSerialization` loses details a stored passage should keep. Members are written in the file's order. A number is written with the digits the file has: `12.50` stays `12.50` and `75.0` stays `75.0`. Members with the same name are all written. A null or empty member is written `null`, `""`, `[]` or `{}`, so its name isn't lost. The reader refuses anything that isn't valid JSON (a trailing comma, a comment, a leading zero, an unknown escape, a lone surrogate, text after the value) and nests no deeper than 200 levels.
- **No text is dropped.** A line of a JSON Lines file that doesn't parse is kept as a record holding the line as written, and the count is logged. A leading byte-order mark is taken off first. JSON Lines is split at line feeds only, because JSON allows U+2028, U+2029 and U+0085 raw inside a string, and a general line reader would cut a record in two at them.
- **What is read as plain text instead.** Three cases: a file that doesn't parse at all (comments in a `.jsonc`, a trailing comma), a `.json` file over 16 MB, and a JSON Lines file over 64 MB read whole. The whole of a `.json` file becomes one parsed tree several times its size, and 16 MB is a guess at what a phone can hold, not measured on one. A `.jsonl` or `.ndjson` file over 8 MB is normally imported in pieces, each piece as records (§5), so the 64 MB limit rarely applies. The switch to plain text is logged and isn't shown to the person.
- **How the passages are cut.** The records are joined with a blank line into the document's text, which goes through the same cleanup and is stored for full-text search like any other document. `JSONRecordExtractor.passages(in:expectedCount:)` then cuts that text at the record headers. It takes a header only in the first column and only as the next one due, and returns nil unless it finds exactly the number of records that were read. On nil, `processDocument` logs a warning and cuts the text as prose, so a header damaged by cleanup costs the record boundaries and no text. Each passage's `sectionTitle` is `Record N`, and its positions are character offsets into the document's text.
- **A record over the embedding limit.** `JSONRecordExtractor.parts(of:maxTokens:countTokens:)` cuts it at its own lines before the general token limit sees it. Every part starts with `Record N of T, part K of M`. A single line longer than a part is cut between words, a run with no space longer than a part is cut by characters, and no character is changed. A part still over the limit is logged.
- **The stored type is unchanged.** `.jsonl` and `.ndjson` map to `DocumentType.json`. The type is stored in each document record, and a new case wouldn't decode on an older build reading the same library. `[evidence_level: inferred, confidence: medium, evidence_source: DocumentType is a String-raw Codable enum with no unknown-case fallback, Core/Models/DocumentChunk.swift]`
- **The pickers.** `.ndjson` is `public.ndjson` and conforms to `public.text`, which both pickers list. `.jsonl` has no system type on macOS 27 (`UTType(filenameExtension: "jsonl")` is dynamic and conforms only to `public.data`), so both pickers name it by extension. `[evidence_level: measured, confidence: exact, evidence_source: a Swift script printing UTType(filenameExtension:) on macOS 27.0, 2026-10-09]` `Info.plist` also declares the type (`org.jsonlines.jsonl`, conforming to `public.text`), which is the supported way to make an extension the system doesn't know selectable. Whether a `.jsonl` file can be chosen in the iOS document picker hasn't been tried on a device.
- **The import review.** `DocumentImportReadiness` lists `.json`, `.jsonl` and `.ndjson` with the formats that import without a warning. `.jsonc` keeps the "reduced-fidelity parsing" note, because comments make it plain text.

`[evidence_level: test_verified, confidence: high, evidence_source: JSONRecordExtractorTests (records, order, digits, empty members, escapes, cutting, oversized records) and IngestionFormatCoverageTests testJSONLines_GivesOnePassagePerLineWithItsFieldNames, testNDJSON_TakesTheSameRoute, testJSONArray_GivesOnePassagePerElement, testAJSONRecordOverTheEmbeddingLimit_KeepsItsTextAndItsHeader and testJSONThatDoesNotParse_StillImportsAsText, which drive real files through processDocument; run on an iOS 27.0 simulator on 2026-10-09]` Not seen on a device, and no question has been asked against an imported record there.

### Web pages (since 5.7)

`WebPageFetchService` (`Services/Document/Extraction/WebPageFetchService.swift`) downloads the page for the "Ingest Webpage" action (`IngestURLIntent`). Through 5.6 the action handed the web address to `enqueueDocuments` as if it were a file on disk and answered "Extracting webpage in the background", and no code in the import path downloaded anything. `[evidence_level: code_verified, confidence: exact, evidence_source: ScreenAwarenessIntents.swift lines 99 to 114 at commit 7025657]`

**The request** is a GET to the address, following the site's own redirects, so it can end at another host than the one typed. It uses an ephemeral `URLSession` that accepts no cookies and uses no cache. It takes only `http` and `https`, and asks for an `http` address as `https`, because the app has no transport-security exception and iOS would refuse plain `http`. The status is checked before the body is read.

**Limits.** The read stops at 20 MB. A web page's markup is held to 5 MB, because its text is found with regular expressions over the whole page. The whole request gets 25 seconds, because a background action has about 30.

What comes back becomes a file in the imported-documents folder, which is then queued like a picked file:

- **A web page** (`text/html` or `application/xhtml+xml`) becomes a Markdown file named by the page's title, with `Source:` and `Saved:` lines under the title. `readableText(fromHTML:)` makes its text:
  - It removes comments, hidden elements, and the `script`, `style`, `noscript`, `svg`, `template`, `iframe`, `head`, `nav`, `footer` and `select` elements. A `<button>`'s label and a `<summary>` are kept (since 5.8), because a reader sees them.
  - Headings become `#` lines and list items `- ` lines. A table becomes a pipe table with a header separator after its first row and its caption on the line before. A cell spanning columns is repeated in each, so later cells stay under their headers, and a `|` in a cell is escaped.
  - The remaining tags are taken out, and only what starts like a tag, so "p < 0.05" keeps its "<".
  - Numeric entities are decoded, and the named ones in its table: the markup five, punctuation, currency, common symbols, the Latin-1 letters and a few Greek letters. HTML defines about 2,200, and one the table doesn't have is left as written.
  - The page is read with the character set the response names, or the one its own `<meta>` tag names, or UTF-8. Bytes that fit none are replaced, and that is logged.
  - Scripts aren't run, so a page that draws its text with JavaScript gives little or nothing. Under 40 characters of text, the fetch fails with "The page has no readable text without running its scripts."
- **A link straight to a file** the import path reads (PDF, plain text, Markdown, CSV, JSON, JSON Lines, by the response's type) is saved as that file.
- **Anything else**, a status outside 200 to 299, or a body over 20 MB fails with a message that names the reason, and the action throws it instead of reporting success.

`[evidence_level: test_verified, confidence: high, evidence_source: WebPageFetchServiceTests, which covers reading a page, a "<" in text, self-closed elements, a title over two lines, a character set named only in a meta tag, entity decoding, a page becoming Markdown, a PDF link, an error status, a body over the limit, a script-only page, an unsupported type and a non-web address; run on an iOS 27.0 simulator on 2026-10-09]` The network call itself isn't covered by a test and hasn't been run from the action on a device.

## 2.5 Four defects fixed on 2026-08-08

In each of these the import reported success while the stored text was already damaged. They were found by reading the code. The benchmark didn't show any of them, because its files at the time were 25 Markdown documents and the app lists 20 formats.

| Defect | Effect | Fix |
|---|---|---|
| OCR lines joined with a space, twice | Every imported image became **one unbroken line**. Line items, dates and amounts ran into a single sentence, the chunker saw one paragraph, and the embedding averaged the page. | Both joins keep the line breaks. |
| `effectiveContent` chose instead of merging | A low-quality page that captured **one table** kept the table and dropped the prose the parser had already read again with OCR. A scanned datasheet could lose four fifths of a page from its passages, the keyword index and the vector index. | It keeps the structured elements and adds the recovered text, without repeats. |
| `usedStructuredParsing` counted tables and lists only | A PDF with figures but **no tables** lost every structured element, the analysis of its embedded images included. | The flag says whether structured extraction produced anything. |
| Camera captures never reached the structured parser | Photographing a document gave flat text in reading order, while importing the same page as a PDF gave table cells. | A document capture runs `RecognizeDocumentsRequest` and prefers its output. |

All four are covered by tests in `OpenIntelligenceTests/Services/Document/Processing/` (§2.6). A table-chunking change on 2026-08-08 lost 70% of retrieved table text while the benchmark still scored 16 of 20. It was caught by reading character counts in the running app. `[evidence_level: measured, confidence: exact, evidence_source: BenchmarkRuns/20260808-retrieval-stages]`

## 2.5.1 Two more defects, found on 2026-08-09 by the fixtures in §2.6

Both showed up the first time the new fixtures ran, and no earlier test could reach either.

| Defect | Effect | Fix |
|---|---|---|
| Word table text was extracted and then dropped | `extractTextFromWordXML` lifts each `<w:tbl>` out, leaves a `[[TABLE_n]]` marker in its place, and puts the table's text back at the marker afterwards. The step between builds its output **only** from `<w:p>...</w:p>` matches, and in a Word file a `<w:tbl>` sits beside `<w:p>`, never inside one. So the marker was outside every paragraph match, never entered the result, and there was nothing to replace. **Every table in every `.docx` was parsed into rows and dropped**, while the prose around it came through. | The marker is wrapped in a `<w:p>`, so that step reads it. Markers are also numbered in document order now, so a marker's number matches the table's place in the document. The old numbering ran backwards but matched itself, so it wasn't a second defect. |
| A fully scanned PDF reported zero OCR pages | The structured path set `usedOCR: false` for every page. It draws and reads a page image whether or not the PDF has a text layer, so "Vision ran" isn't the signal. The signal is that there was no usable text layer. A scan that `RecognizeDocumentsRequest` read well reported **0** OCR pages, and one that needed the rescue path reported 1, so "OCR: N pages scanned" in Document Details was wrong. | `usedOCR` is now `isGarbled \|\| bestAvailableText.isEmpty`. |

`[evidence_level: code_verified+test_verified, confidence: exact, evidence_source: DocumentProcessor.swift extractTextFromWordXML and the structured PageParseResult, IngestionFormatCoverageTests 12/12]`

## 2.6 Format coverage (added 2026-08-09)

`StructuredPageContentTests` checks the `effectiveContent` merge with no fixture and no Vision call, so that test gives the same result however OCR behaves.

`IngestionFormatCoverageTests` runs real files through `processDocument`: a PDF with a text layer, an image-only (scanned) PDF, a figures-only PDF, a partly legible scan, a PNG of a table, CSV, `.docx` and `.xlsx`. It checks the **extraction**, not the answers:

- each table row comes back with its label and its value on **one line**;
- a page of several lines doesn't collapse to one line;
- the number of characters read holds against the number the fixture draws, with a floor for each lane;
- the lane under test is the lane that ran;
- the passages have the same shape as before, and cutting them lost nothing the extraction had read.

An answer score shows none of these: the change of 2026-08-08 kept its 16 of 20 while it lost 70% of retrieved table text.

**The fixtures are made in Swift when the test runs and aren't committed.** The file and the expected text come from one `TableSpec`, so nothing is transcribed by hand, no binary goes into a repository that iCloud syncs, and the test target's files don't change, so `project.pbxproj` isn't touched. `.docx` and `.xlsx` are built by a ZIP writer that stores without compressing, which works because the reader in `DocumentProcessor` accepts `compressionMethod == 0`. The reasons are in `Docs/ai/DECISIONS.md`.

**What this doesn't cover.** A page drawn from vector text is cleaner than anything a scanner produces, so these fixtures catch structural defects and **not a loss of OCR accuracy on poor input**. All six defects above were structural. A real set of scans is still worth having, and these fixtures don't replace it.

### iWork files are always refused

The app has never read a Pages, Numbers or Keynote file. `extractTextFromIWorkDocument`:

1. looks inside **directories only**, so a single-file `.pages`, which is what Pages on iOS always writes, never reaches a read of its content;
2. for the package form, looks for members with the extension `xml` or `txt`, while current iWork stores its content as compressed protobuf in `Index/*.iwa`.

Both paths end at `throw DocumentProcessingError.iWorkExtractionFailed`, so the import fails with a message and nothing is indexed as an empty document. Two tests check both shapes. `[evidence_level: code_verified+test_verified, confidence: exact]`

On 2026-08-21 five places that people see still said the app supported iWork (`README.md`, the App Store description, `Docs/ai/PROJECT.md`, the picker caption, and the error string, which called support "limited"). They were corrected after two checks:

- The iOS 27 SDK on this Mac has **no** API that extracts text from an iWork file. `iPhoneOS.sdk/System/Library/Frameworks` was searched for iWork and `iwa` symbols and for Apple's `com.apple.iwork.*` type identifiers with a route to the content, and there were none.
- Drawing the file with Quick Look and reading it with Vision reaches **page 1 only**: `QLThumbnailGenerator` takes no page index, and `QLPreviewController` is a screen with no other access.

So reading these files means parsing Apple's undocumented `.iwa` protobuf. `ZIPArchive` has a file of its own, so a new reader could use its unzip code. **The formats stay in the picker on purpose**, so that a person who picks one gets the explanation. Taking them out would bring back a defect that was already fixed (`Docs/Archive/CHANGELOG_2.0_to_5.2.md:48`). `[evidence_level: code_verified+sdk_verified, confidence: exact]`

### Spatial extraction: reading a page by word position

`extractTextWithSpatialOrdering` reads every PDF page that skips Vision. It asks PDFKit where each word sits, with `page.selection(for: NSRange)`, and groups the words into lines and then into columns.

**The range comes from the word itself**: `NSRange(word.startIndex..<word.endIndex, in: pageString)`. Until 2026-08-21 it came from a counter kept by hand that fell behind in two ways. `split(whereSeparator:)` leaves out empty pieces, so a run of several spaces counted as one, and `String.count` counts characters as a reader sees them while `NSRange` counts UTF-16 units, so ligatures moved it further. The range stayed inside the page, so PDFKit kept returning positions, but for different text than the word being placed. `[evidence_level: code_verified+test_verified, confidence: exact, evidence_source: SpatialOffsetArithmeticTests]`

**Two cases give a worse result, and both are logged:**

1. A page with three lines or fewer (`guard spatialLines.count > 3`) returns nil, and the caller uses raw `page.string`, which mixes columns together. Both callers read `... ?? text`, so before the log line a nil return looked the same as a success.
2. When `detectColumnBoundaries` finds none, the page is read as a single column from top to bottom. A page that really has one column and a page whose columns were missed both end up here. In the second case the columns are mixed, because a left line and a right line at the same height sort next to each other.

The page's `PageProcessingStrategy` is logged too. Lines at the same height are ordered from left to right, because `sorted(by:)` isn't stable in Swift and one page could be read differently on two runs. `[evidence_level: code_verified, confidence: exact]`

#### Columns: a gap across the page starts a new line (2026-08-24)

`DocumentProcessor.spatialLineBreak(wordBounds:currentLineBounds:currentLineY:)` returns `.none`, `.verticalGap` or `.horizontalGap`, and a horizontal gap starts a new line. A horizontal gap is a move back to or past the line's own left edge, or a jump forward wider than 1.5 times the height of the letters (at least 8 points), which is a gutter and not a space between words. Scaling by the height of the letters keeps the rule right at any page size. Lines then stay inside one column, and the column grouping works on them.

Before this, words were put into a `SpatialLine` by height alone. `page.string` on a two-column PDF gives words row by row across the gutter, so a left word and a right word at the same height went into one line. A line's `xPosition` is the mean of its words' midpoints, so that line sat near the middle of the page. `detectColumnBoundaries` looks for a gap wider than 10% of the page between those means, found none, and the columns were mixed. A change to `detectColumnBoundaries` couldn't have fixed it, because the positions had already been averaged across the gutter.

The function takes only geometry, so it can be tested without a journal PDF on a device. Seven cases in `DocumentProcessorTests` cover the jump across a gutter, the wrap to the left margin, ordinary word spacing, the next row, the two cases with no line started, and that the threshold follows the type size. A page whose words arrive across a gutter says so in the log.

The language detector's non-English results aren't a sign of mixed columns. One document read as non-English on 118 of 552 passages, and that was proposed as a detector. With the order fixed the count barely moved (126 to 123). Those passages are reference-list entries such as *"Weissbourd B, Ren J, DeLoach KE, Guenthner CJ, Miyamichi K"*: surnames and initials with no ordinary words, which a language recognizer calls Indonesian or Dutch. `[evidence_level: device_log_proven, confidence: exact, evidence_source: PostPostFixAgain.txt, lang distribution before and after the fix]`

`[evidence_level: code_verified+test_verified, confidence: exact, evidence_source: DocumentProcessor.spatialLineBreak; DocumentProcessorTests, 7 cases; device capture 2026-08-24]`

#### Line order in the Vision path (2026-08-24)

`LayoutAwareExtractor.readingOrderPrecedes(lhsTopY:lhsMinX:rhsTopY:rhsMinX:)` orders lines strictly by their position down the page, and by the left edge only for an exact tie. It needs no tolerance, because `groupBlocksByLine` has already joined the pieces of one printed line, with a tolerance taken from the height of the letters. It's used at all three places in the file that order lines, and `detectAndSeparateTables` puts its blocks into row buckets for the same reason. Three unit tests check the order, that it's consistent for any three lines, and that the left edge never overrides a real difference in height.

It replaced this comparison in `buildReadingOrderText`:

```swift
if abs(lhs.topY - rhs.topY) > 0.02 { return lhs.topY > rhs.topY }
return lhs.minX < rhs.minX
```

A journal page has about 55 lines, so neighboring lines sit about 0.015 of the page apart, under the 0.02. Neighboring lines were therefore ordered by their left edges, and an indented line jumped ahead of the line above it. The comparison also isn't consistent: lines at 0.500, 0.485 and 0.470 count as equal in pairs while the first and last don't, and `sorted(by:)` gives an unspecified result for a comparison like that.

On the journal article where this was found, Vision's own transcript of page 1 was in the right order (*"…dynamics that regulate diverse aspects of motivation-related behavior. Dopamine and serotonin transiently modulate moment-to-moment behavior at timescales ranging from sub-second to minutes…"*), and the text the app stored had the same lines in the order 2, 1, 4, 3. No text was lost and nothing was read across the gutter, so the checks on readable text passed. After the fix, all eight pages' stored text matched the order of Vision's transcript on a device on 2026-08-24, with `layoutTextChars` unchanged at 5,717.

A second defect was fixed the same day and wasn't the cause: `groupBlocksByLine` matched a block to a line with `groups.keys.first { abs($0 - block.topY) < lineTolerance }`, and `Dictionary.keys` comes in hash order, so a block near two lines joined either one and the grouping could change from run to run. Blocks are now taken from the top down and matched to the nearest line. `[evidence_level: device_log_proven+build_verified+test_verified, confidence: exact, evidence_source: PostFix.txt TRANSCRIPT PROBE vs PAGE TEXT PROBE across all 8 pages]`

### Audio and video

A recording goes to `SpeechAnalyzer` first (`SpeechAnalyzerService.performSpeechAnalysis`), with a `SpeechTranscriber`, on the device. On iOS 27 and macOS 27 the file is read through `AssetInputSequenceProvider`, which takes any audio track AVFoundation decodes, and the tracks are tried in order until one holds speech (`transcribeEachTrack`). A track that fails is passed over, and what it had transcribed is cleared from the live transcript on the import screen. When no track held speech and one failed, the file is opened as an `AVAudioFile` and its first track is read, which is also what happens before 27. Each track gets its own transcriber. `[evidence_level: build_verified, confidence: high, evidence_source: SpeechAnalyzerService.swift performSpeechAnalysis, transcribeEachTrack]`

The app uses the older recognizer (`AudioTranscriptionService`, `SFSpeechRecognizer`) when that path returns nothing it can use:

- Speech Recognition isn't already allowed for the app. Apple's framework asks no permission to transcribe a file, but the app keeps to the answer the person gave, and the older path is the one that asks.
- The transcriber isn't on the device, the language isn't supported, or the language's model would have to be downloaded (an import doesn't start a download).
- The file doesn't open as an `AVAudioFile`, or the attempt throws.

`[evidence_level: build_verified, confidence: high, evidence_source: SpeechAnalyzerService.swift performSpeechAnalysis and analyze; the Speech interface in the Xcode 27.0 SDK]` Through 5.6 every recording went to the older recognizer, because the newer code sat behind `#if canImport(SpeechAnalyzer)`. No module has that name (the type is in `Speech`), so that code never compiled.

**The language of a recording.** The file's name decides when it states one: the English name of a language ("lecture spanish.m4a"), or its two-letter code as the last word before the extension ("lecture_fr.m4a"). It knows Spanish, French, German, Chinese and Japanese, and English from 5.9.1. Through 5.9 every other recording was transcribed in English, whatever was spoken in it.

From 5.9.1 a recording whose name states no language is handled like this:

1. On a device set to English it's still transcribed in English, and no sample is taken.
2. On a device in another language, the candidates are the languages the person lists in Settings, in their order and two at most, then English. Only the ones this device can transcribe with nothing to download are tried (`DocumentProcessor.likelySpeechLanguages`, `SpeechAnalyzerService.canTranscribe`).
3. With more than one candidate, a sample of up to 20 seconds, a third of the way in, is transcribed in each (`likeliestLanguage`). The person's first language is kept unless the transcriber is at least 55% sure of another one, and surer of it by a tenth. A second sample, two thirds of the way in, then has to agree. A recording of 20 seconds or less is read whole as one sample. A sample with no speech, music for example, isn't counted. If no sample has speech, the recording is transcribed in English, as it was through 5.9.
4. The samples need the Speech Recognition permission. Without it the person's first language is used.

The import's progress text names the language ("transcribing audio in German"). To choose one yourself, put it in the file's name before you add the file. A recording that's already in the library has to be deleted first, because the same contents under another name count as already imported. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+MediaAndOffice.swift extractTextFromAudioVideo, speechLanguages, likelySpeechLanguages and speechLanguage; SpeechAnalyzerService.swift languageSamples, agreedLanguage, likeliestLanguage and surerLanguage; read 2026-12-25]` The 55% and the tenth come from one test on a Mac on 2026-12-24 (macOS 27.2, clips of 12 to 18 seconds in the system's voices), where the English model was 59% to 97% sure of English and 2% to 42% sure of seven other languages. No other language's model was measured, and no recording of a real person.

**A recording with no speech is refused.** A silent WAV throws in about 76 ms, so it isn't stored as an empty document. `[evidence_level: test_verified, confidence: exact, evidence_source: IngestionFormatCoverageTests testSilentAudio, 0.076s]` On the first attempt of that session the analyzer had logged `Starting analysis: silence.wav (1s)` and hadn't returned when the run was ended for another reason, and its time wasn't measured. Every later attempt threw at once. It may be one-time preparation of the framework or the model. The test waits at most 60 s and reports a timeout as its own result.

A long recording is read in segments by the older recognizer, and a segment with no speech in it is passed over. Apple reports that as code 1110 in `kAFAssistantErrorDomain`. Through 5.9 the app looked for the code in another domain, so only the English words "No speech" matched, and on a device in another language one silent stretch failed the whole recording. From 5.9.1 the domain is the right one (`AudioTranscriptionService.saysNoSpeech`). `[evidence_level: code_verified, confidence: high]`

**Measured on a Mac, not in the app.**

- 2026-10-09, macOS 27.0, a command-line probe with the same code shape on files written by `say -o`: 13.2 s of AIFF speech came back in 0.4 s as three utterances with their times and a confidence of 0.94 to 0.97 ("Rent is due on the 1st day of each month, a late charge of $75 applies after the 5th day."), an AAC `.m4a` in 0.1 s, and two seconds of silence in 0.05 s with no utterances. `AssetInventory.status` read `supported`, not `installed`, while the model was installed and working, so the app's test for a missing model is `assetInstallationRequest` returning a request. `[evidence_level: measured, confidence: medium, evidence_source: a swiftc probe on macOS 27.0, 2026-10-09; one machine, English only]`
- 2026-10-14, a probe of the asset input on seven files made from `say` output (`BenchmarkRuns/2026-10-14-asset-transcriber-probe`): an MP4 with Opus audio opened as an `AVAudioFile` and then failed to read with OSStatus -1, and the asset input transcribed it. A MOV with a silent first track and the speech on the second came back with no utterances when one track was read and with all three when each track was (0.22 s). AIFF, AAC `.m4a`, MP3, MP4 and MOV with one track gave the same three utterances either way, in about 0.14 s for 7 s of speech. `[evidence_level: measured, confidence: medium, evidence_source: assetprobe.swift and results.txt in that folder; one machine, English only, synthetic speech]`

**Not tested.** No automated test transcribes real speech in a `.mp3`, `.wav`, `.mp4`, `.mov` or `.m4a`. When these notes were written the following had not been run: the app on a recording, an iPhone, a recording made by a phone or a screen recorder, a video container in the app, a language other than English, or a long file with a silent first track (that track is transcribed in full before the next is tried). The transcriber writes numbers as digits ("60 days", "$75"), which the older recognizer may not, and that changes what a transcript's passages hold.

**What a development build records.** `VerificationJournal` in a development build holds counts and case names, never text. `[evidence_level: code_verified, confidence: high]`

- `speech.transcribe`: which engine transcribed a recording (`SpeechAnalyzer` with its word count and confidence, or `SFSpeechRecognizer`) and its language code.
- `speech.language` (from 5.9.1): how sure the transcriber was of a sample in each language.
- `import.stage`: each stage a file reaches, with its type, its size, whether the app was in the background, the process's memory footprint, whether the item is a rebuild, and at the end how many documents the library already held.
- `import.enqueue`: whether the target is the guide library, the plan's counted documents, and VoiceOver.
- `import.mainThreadLag`: the longest main-thread stall while `processDocument` ran, from the Debug watchdog.
- `import.enrichmentDeferred` and `import.deferredEnrichment` (started or ok, with the tag count).
- `import.pageComplexity` (pages, scans, tables, pages the Vision pass ran on) and `import.figureDescribed`.
- `translation.text`: the languages and `preferredStrategy`, which is what the session was made with, not what the system used.
- `embed.batch` (model, passages, passages a second, background) and `embedding.warmup`.
- `import.drop` and `library.paste` (counts by kind).

### Pictures: the model is shown the image it describes (since 5.7)

`ImageUnderstandingService.generateAIDescription` writes the sentence or two that lets a search find a figure, a chart or a photo. It runs for every image `analyzeDocumentImages` finds in a document and for an imported image file, and there is no cap on how many of a document's images are described.

On iOS 27 and macOS 27, when `SystemLanguageModel.default.capabilities` contains `.vision`, a request in a session of its own attaches the image (`Attachment`, moved to the origin and scaled so its longest side is at most 1,024 pixels). The prompt asks for what is visible and offers the page's notes "only where they agree with the image", and the answer is capped at 256 tokens. A logo, an image whose shorter side is under 96 pixels after scaling, a moment when the system has asked apps to scale back, and a failed request all go to a text-only request in its own session, so a failed image request costs that image two generations. The text-only prompt holds the labels Vision's classifier gave the image, any caption, the text recognized in it and the text around it. Through 5.6 that was the only request, so the model described a picture it hadn't been shown. `[evidence_level: test_verified for the sizing and the prompt, build_verified for the request; confidence: high; evidence_source: AttachedImageDescriptionTests; ImageUnderstandingService.swift describeAttachedImage; the FoundationModels interface in the Xcode 27.0 SDK]`

Measured with a command-line probe on a Mac (macOS 27.0) on 2026-10-09: a 640 by 420 bar chart drawn for the test came back in 3.0 s (293 input tokens, 77 output) as "The figure is titled "Units shipped per year" and shows the number of units shipped per year from 2023 to 2025. The values shown are 120 units in 2023, 200 units in 2024, and 290 units in 2025.", which is what the chart showed. `[evidence_level: measured, confidence: medium, evidence_source: a swiftc probe, 2026-10-09; one image, one machine]` Not measured: the app importing a document with figures, an iPhone, what a large image costs in tokens, and how much longer an import with many figures takes.

A commented-out block in `StructuredDocumentParser.swift` ("Multi-Modal Figure Extraction", which would read `document.figures`) calls `VisualCaptioningService`, which was removed in 5.7 because nothing used it. The descriptions that run are the ones above. `[evidence_level: code_verified, confidence: high, evidence_source: StructuredDocumentParser.swift, the block after the paragraph loop; grep for VisualCaptioningService]`

**Codes in a picture are read by Vision** (since 5.7). `ImageUnderstandingService.readCodes` reads every barcode and QR code in an image with Vision's `DetectBarcodesRequest` before the image is described (`analyzeOneImage`, `analyzeStandaloneImage`, and `generateAIDescription` for the other callers). The codes go first in the image's recognized text (`textWithCodes`), so the passage holds them and the prompt's 500-character cut keeps them, and the prompt tells the model never to write what a code holds unless the notes list it. Shown a QR code without this, the on-device model wrote a link the code didn't hold: "https://www.apple.com" for one holding "https://example.com/manual/X-200", in two runs on a Mac (macOS 27).

Where Vision's reader can't run (the iOS Simulator can't create it), the session gets Apple's two tools for an attached image instead, `getText` (OCRTool, 193 tokens of the window) and `readBarcodes` (BarcodeReaderTool, 198 tokens), with the image attached under the label "figure". Unlabeled, the model's call named "QR Code" and found nothing. Measured on the Mac on 2026-10-15: with the tool, the model called `readBarcodes` and wrote the right link, in 25.5 s against 5.1 s without it, so Vision reads first. Vision read the code in 2.5 s on its first request of the run, and a picture with no code in 12 ms. `[evidence_level: measured (swiftc probes on macOS 27, one image), test_verified for the prompt and the merging (ImageCodeReadingTests; Vision's reading skips in the Simulator); confidence: medium; not measured on an import on a device]`

## 2.7 Entities: dates, amounts, addresses and names

`RecognizeDocumentsRequest` runs data detection in the same pass that produces the transcript, and returns the results in `DocumentObservation.Container.Text.detectedData`, as `[DataDetectorMatch]`. Each match has a `boundingRegion` and a `DataDetector.Match.SemanticDetails` value, a ten-case enum of parsed results.

**What Apple's detector returns**, read in `DataDetection.swiftinterface` in the iOS 27 SDK on 2026-09-11: `link`, `emailAddress`, `phoneNumber`, `postalAddress` (with street, city, state, postal code and region split out), `calendarEvent` (`Date` values plus time zones and an all-day flag), `moneyAmount` (`Decimal` plus a `Locale.Currency`), `measurement` (value plus candidate dimensions), `flightNumber`, `shipmentTrackingNumber`, and `paymentIdentifier`. The values are parsed, so an amount arrives as a number and a currency. `DetectedEntity` keeps both forms: `value` is the parsed one and `rawText` is the text as printed, because a person may search for either.

`StructuredDocumentParser.extractDetectedData` has read these since 2026-09-11. Before that it used five hand-written regular expressions that matched email addresses, US phone numbers, `http(s)` links, three currency symbols and two numeric date shapes, so a European invoice gave no amounts, an international phone number gave nothing, and a postal address was never found. The expressions are kept and run only for the types Apple returned nothing for. `detectedData` is empty when the structured parse fell back to plain text recognition, which is the low-quality scan where one email address may be the only thing to extract.

`extractDetectedData` is called from `parseTable` only, so the matches from Vision's pass come from table cells.

**The whole text goes through the detector too** (since 5.7). From iOS and macOS 26 any string can (`StringProtocol.dataDetectorMatches`), so `DocumentProcessor` runs `StructuredDocumentParser.detectedEntities(inText:characterLimit:)` on the document's text after chunking, off the main actor, over the first 1,000,000 characters (`textEntityCharacterLimit`), with the regular expressions for types the detector found none of. It adds the matches to `lastDetectedEntities` without repeats. That covers paragraphs, pages read from their text layer, and text files. Measured on the Mac on 2026-10-14: 0.7 to 1.1 million characters a second, and a test sentence gave two phone numbers (one British), a postal address, an amount in euros, a flight number, a link and a date. `[evidence_level: measured for the speed and the sentence, test_verified (TextEntityDetectionTests), confidence: medium]`

**Where the entities go.** The whole-text matches go to the library's vocabulary and to no passage. Every passage has `ChunkMetadata.entities`:

| Passage | What its `entities` hold |
|---|---|
| Prose | up to 15 names, from `NLTagger` and a supplement of capitalized words that always runs |
| Table | the detector's matches for its table |
| Figure | the image classifier's labels |
| List from a PDF | nothing, because the PDF path builds its list elements with no entities |

`EntityIndexService`, meant to map names to passages, is never filled: nothing calls its `indexChunk` or `indexChunks`, and nothing outside the service calls its lookups (`chunksForEntity`, `chunksForEntities`). `[evidence_level: code_verified, confidence: high, evidence_source: SemanticChunker+Boundaries.swift, SemanticChunker+Extraction.swift, DocumentProcessor+StructuredParsing.swift, DocumentProcessor+StructureChunks.swift, DocumentProcessor+Import.swift:618-624, EntityIndexService.swift, and a search of 5.9's source for callers]`

`[evidence_level: code_verified, confidence: exact, evidence_source: StructuredDocumentParser.swift extractDetectedData/entity(from:in:)/patternEntities; iPhoneOS27.0.sdk DataDetection.swiftinterface SemanticDetails; Vision.swiftinterface DocumentObservation.Container.Text.detectedData]`

## 2.8 Object detection: in Debug builds only, with no caller

`LiveObjectDetectionService` runs detectors that ship in the system and need no download. It compiles only in Debug builds since 5.7, and nothing calls it since `DocumentCaptureView` was deleted on 2026-11-06, so a build from the App Store has none of it. `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rn "LiveObjectDetectionService" in 5.9's source (its own file and a comment in ChatScreen+Body.swift only), LiveObjectDetectionService.swift:12]`

| Request | Returns | Box |
|---|---|---|
| `DetectHumanRectanglesRequest` | people, with an upper-body flag | yes |
| `DetectFaceRectanglesRequest` | faces | yes |
| `RecognizeAnimalsRequest` | species label | yes |
| `DetectBarcodesRequest` | decoded payload, symbology | yes |
| `ClassifyImageRequest` | scene and object labels | **no** |

Scene labels carry `isSceneLevel`, so a caller can show them as text. Each detector runs through `VisionOCRThrottle` separately, so one that fails doesn't lose the rest of the frame's results. A Core ML detector can be added with `configure(withModelNamed:)`, and its results are merged with the built-in ones.

It replaced `YOLODetectionService` on 2026-09-11. That service looked in the app for Apple's downloadable YOLOv3 model under four names, and none of those files was ever in this repository, so every call fell back to `VNClassifyImageRequest` and `VNRecognizeAnimalsRequest`. Classification labels have no position, and the fallback gave each one a box around the whole frame, so the only thing it could draw a real box around was an animal.

`[evidence_level: build_verified, confidence: high, evidence_source: LiveObjectDetectionService.swift; request and observation shapes read from iPhoneOS27.0.sdk Vision.swiftinterface 2026-09-11]`

## 3. Cutting text into passages

### Semantic chunking

[SemanticChunker.swift](../OpenIntelligence/Services/Document/Chunking/SemanticChunker.swift) cuts the text into overlapping windows.

**The sizes.** `processDocument` gives the chunker four numbers:

- **Target:** the library's window or the file type's preset, at most 260 words (`maxTargetSize`).
- **Ceiling:** at most 310 words (`safeMaxSize`).
- **Overlap:** at most 50 words (`maxOverlap`).
- **Minimum:** `max(preset, 60)` words. That is 80 for PDFs, text, Markdown, images and CSV, 100 for Office files and recordings, and 60 for code and JSON. A dense-precision plan lowers it to 60 and an elastic one raises it to 100.

The pre-scan's plan (280 to 420 words, 50 to 70 of overlap) is at or above those limits. The pre-scan saves a plan before each import of a PDF or of a file that reads as UTF-8 text, and the plan stays on the library for the imports it can't preview. So once a library has one, every import into it is cut at a 260-word target with a 50-word overlap. A text shorter than the minimum becomes one passage. A passage under 15 words is merged into the one before it, which can take that one past 310 words before the token split below. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source: SemanticChunker+Chunking.swift:80-85 and applyingStrategy, the merge at the end of chunkText; DocumentProcessor+Import.swift; AdaptiveEmbeddingOptimizer.swift buildChunkingPlan; RAGService+SelfTuning.swift]`

**How the words are counted.** The target is counted in runs of text between spaces. The ceiling and the overlap are counted in the word tokenizer's words. A passage that reaches the end of the text ends the cut. Through 5.6 the loop stepped back for the overlap there too, and cut a last passage that lay wholly inside the one before. `[evidence_level: code_verified, confidence: high, evidence_source: SemanticChunker+Boundaries.swift advancePosition]`

**What a large text showed.** On 2026-10-09 an 88.50 MB `.jsonl` (92,730,215 characters) imported on an iPhone 16 Pro Max froze the app, and iOS ended it: termination 0x8BADF00D, the scene-update watchdog, with the main thread inside `findOptimalChunkRange`. The file's pipeline trace gives the time each step held: text cleanup 57 s, the full-text store 16 s, the chunker's heading pass 30 s, its topic-word pass 17 s, its table pass 4.6 s, and 2.2 s for the first chunk. `[evidence_level: measured, confidence: high, evidence_source: the device's crash report and pipeline trace of 2026-10-09 16:31 to 16:34 PT; copies of the two reports are in BenchmarkRuns/2026-10-09-chunker-large-text, which git ignores]` Four things were changed for 5.7:

1. **Cost.** For every chunk the chunker split the whole rest of the text into words and measured distances from both ends of it, so the time grew with the square of the document. The split now stops after `targetSize` words, the distances are bounded walks, and the loop keeps the offsets as it moves. The chunks didn't change: 75 runs of the code before and after (15 texts, four configurations each, and one run each with page ranges; 7,719 chunks) gave the same SHA-256 over every chunk's text, parent window and metadata, with Swift's hashing fixed on both sides (`SWIFT_DETERMINISTIC_HASHING=1`). On an Apple M3 Pro, generated JSON Lines text, before and after: 5.08 s and 3.22 s at 0.5 million characters, 13.94 s and 6.47 s at 1 million, 42.41 s and 13.30 s at 2 million, 148.52 s and 26.38 s at 4 million. `[evidence_level: measured, confidence: high, evidence_source: the harness and its outputs in BenchmarkRuns/2026-10-09-chunker-large-text]` What was left was about 8 ms a chunk on that Mac, nearly all of it the language work for each chunk (entities, keywords), and the three whole-text passes above, which were not made faster.
2. **Thread.** `SemanticChunker` is `nonisolated`, and `processDocument` calls `SemanticChunker.chunkTextOffMainActor` and `normalizeOffMainActor`, which run chunking and text cleanup on the concurrent pool. The chunker reports every 25 chunks, the status line reads "Chunking 42% (1,250 passages)", and a canceled task stops it at the next chunk; `processDocument` then removes the full text it had stored. A report reaches the import queue only when the percentage changes, and through the rich handler alone, because a status sent to both handlers moves the queue item between the Extracting and Chunking stages, and each stage change saves the queue and updates the Live Activity. `[evidence_level: test_verified for the off-main run cutting the same chunks, the progress order and cancellation, build_verified for the processor's calls, confidence: medium, evidence_source: SemanticChunkerLargeTextTests; DocumentProcessor+Import.swift processDocument]` Not seen on a device. Still on the main actor, each one pass over the document, with a yield between the ones before the chunker: the whole-text counts, the category check and `enforceTokenLimitOnChunks`. `createStructureAwareChunks`, the path for documents whose structure survived, calls the chunker for long paragraphs and does so on the main actor.
3. **Limit.** One document may have 50,000 chunks (`SemanticChunker.maxChunks`). Through 5.6 the loop stopped there and said nothing, so the rest of a longer text was never indexed. The chunker now records and logs it (only when words are left after the furthest chunk), and the import refuses the document with `DocumentProcessingError.tooManyPassages` and removes the stored full text. When there are more words than 50,000 chunks of `maxSize` words can hold (`exceedsChunkLimit`), that is known from the word count, before the whole-text passes. For a text over about 31 MB that this chunker will take, `processDocument` counts the words before the cleanup pass and before anything is stored, so the refusal comes first. `[evidence_level: test_verified for the chunker and the rule, build_verified for the processor's early count, confidence: medium, evidence_source: SemanticChunkerLargeTextTests; SemanticChunker+Chunking.swift chunkText; DocumentProcessor+Import.swift processDocument]` A text or Markdown file over 8 MB is imported in pieces instead (§5), and each piece is cut by itself.
4. **Memory.** Cutting a chunk hands its text to Foundation and NaturalLanguage several times, and what those calls leave behind is released only when an autorelease pool drains. Neither chunk loop had a pool, so about 123 KB a chunk stayed until the loop ended. Each chunk now has one. On an Apple M3 Pro, generated JSON Lines text, peak footprint before and after: 107 MB and 22 MB at 1 million characters, 203 MB and 31 MB at 2 million, 392 MB and 47 MB at 4 million. On the iPhone two imports of the file had ended at chunk 19,734 and chunk 19,755, with no crash report and no expiry in the trace. The chunks are unchanged (the same 75 digests). The trace gets the first 40 chunks line by line and after that one line a thousand chunks, because four lines a chunk had filled the file about every ten seconds. `[evidence_level: measured for the footprints and the equality of output, inferred for memory being what ended the device runs, confidence: high for the measurement and medium for the device cause, evidence_source: the harness in BenchmarkRuns/2026-10-09-chunker-large-text; both chunk loops; the device's pipeline traces of 2026-10-09 18:50 and 20:16 PT]`

**A passage ends at the end of a word** (since 5.7). The end of a passage is put at the nearest sentence end within 100 characters of its target (`findNearestSentenceEnd`), found with `NLTokenizer` over that window. The window's edge counts as an end only where a sentence really ends (`SemanticChunker.canEndSentence`: the text's end, a line break, or a sentence's end mark with a space after it), and `canStartSentence` does the same for passage starts. With no sentence end near, the end moves to the nearest space within 100 characters (`snappedToWordBoundary`). The window kept as a passage's parent (`buildParentContent`) uses the same rule at both edges. A passage over the word ceiling (`maxSize`) is cut back to the last space when one is within 200 characters, inside an ASCII run only. Through 5.6 the tokenizer's last sentence always "ended" at the window's edge, so in a run-on line, a list, code or JSON records a passage could end inside a word. New imports only: the chunker's part of the embedding fingerprint has no version, so libraries already built aren't flagged. `[evidence_level: test_verified (SemanticChunkerTests: testNoPassageEndsInsideAWord on a run-on line and on JSON records, testWhereASentenceCanEnd, testSnappingToAWordBoundary), confidence: high for text with spaces; a token longer than 100 characters is still cut where it is, evidence_source: SemanticChunker+Boundaries.swift findNearestSentenceEnd, canEndSentence, snappedToWordBoundary, buildParentContent]`

### Structure-aware chunking

- **Tables.** A table is one passage up to 380 words (`maxAtomicWords`). A larger one is split by its rows, with the header row repeated in each part and each part marked `[Part N]`. Every table also gets a second passage, a summary of the table written by the code (`tableSemantic`), and some tables one passage per row as well.
- **Figures** have the same 380-word limit.
- **Lists.** Each item of a structured list is a passage of its own. A list the parser didn't mark atomic is cut with the prose around it.
- The 430-token split below can still cut any of these. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor+StructureChunks.swift appendTableChunks, appendListChunks, appendFigureChunks and the row split]`
- **A structured passage's parent is its section's title.** A prose passage stores the window around it as `parentContent`. A table, list or key-value passage stores its section's title there (`parentText: currentSectionTitle`), a label and not a window. Readers use `DocumentChunk.contextText`, which keeps the parent only when it holds the passage. Through 5.6 readers took `parentContent ?? content` and read such a passage as its title alone, so a table's rows never reached the model or the checks. What is stored didn't change. In the 60-page test PDF's library 238 of 520 passages were of this kind. See `Docs/RETRIEVAL_PIPELINE.md`, "A table's passage is read as its rows". `[evidence_level: measured (store metadata, iOS 27.0 Simulator, 2026-10-19), code_verified, confidence: high, evidence_source: DocumentProcessor+StructureChunks.swift, DocumentChunk.swift]`

### Token Limit Enforcement

After the cut and before the embedder, `DocumentProcessor.enforceTokenLimitOnChunks` counts each passage with the embedding model's own tokenizer (`embeddingTokenizer`, loaded by `AutoTokenizer.from(directory:)` from the `swift-tokenizers` package) and splits any passage over `safeTokenLimit`. That limit is 430 tokens: 510, less 80 kept for the file and section prefix. Each part is at most 420 tokens and is marked `[Part N]`. Without the tokenizer it estimates one token for every 3 characters, plus 2. `[evidence_level: code_verified, confidence: exact, evidence_source: read in 5.9's source: DocumentProcessor+TokenLimits.swift:29-36, countTokens at :46, enforceTokenLimitOnChunks at :79, splitOversizedChunkByTokens at :232]`

**A split passage keeps its own text** (since 5.7). `OversizedChunkSplitter` (`Services/Document/Chunking/OversizedChunkSplitter.swift`) builds each part from the passage's own lines. It cuts a line that's too long at its sentence ends with `AnswerSentenceSplitter`, a sentence that's still too long between words, and a run with no space that's too long by itself (Chinese or Japanese prose, a base64 block) by characters. The one change to the text is that the whitespace between two sentences of a line that had to be cut becomes one space. Through 5.6 the split was made at every ".", "!", "?" and line break and the pieces were joined with ". ", so the stored passage read "$75. 50" for "$75.50" and "Lease. pdf" for "Lease.pdf". A document imported before 5.7 keeps its stored text until it's imported again. `[evidence_level: test_verified, confidence: high, evidence_source: OversizedChunkSplitterTests on an iOS 27.0 simulator, 2026-10-09; DocumentProcessor+TokenLimits.swift splitOversizedChunkByTokens]` How often a passage goes over the limit in real documents hasn't been counted.

## 3.5 Stage conservation (added 2026-08-28)

Three checks compare what goes into a stage with what comes out. Each answers a different question.

| Check | Asks | Doesn't see |
|---|---|---|
| `verifyTokenizerCounts` | does the token count change with its input? | anything after tokenization |
| `verifyContentCoverage` | did the finished passages keep the extracted text? | **which stage** lost it |
| `IngestionStageLedger` | did each stage keep its input? | anything outside `DocumentProcessor` |

### Coverage is measured by words and by characters

`verifyContentCoverage` measures two things. `coverage` is the share of the document's different words that appear in the passages, and `charRatio` is the passages' characters as a share of the extracted ones. It logs a warning when either is under 90%, or when `charRatio` is over 200%, and the warning always gives both numbers.

Both are needed because they fail differently. A long document has used nearly all its different words by the halfway point, so when the back half is lost, `coverage` stays above 90 and only `charRatio` drops. Over 200% means the passages repeat text beyond what the overlap explains. The configured overlap puts a sound document at about 115% to 125%. High word coverage beside low volume means the text was cut short, which is a different fault from both being low.

Until 2026-08-28 `charRatio` was computed and written into the debug line for a healthy document, and compared with nothing, so a document that had lost its back half passed without a warning.

`[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor.verifyContentCoverage before 2026-08-28: charRatio assigned once, interpolated into one Log.debug, no comparison anywhere in the file; the three bounds read in 5.9's DocumentProcessor+TokenLimits.swift:367-369]`

### Finding which stage lost text

`verifyContentCoverage` is one comparison across several stages: the cut (structure-aware or semantic), then `sanitizeProcessedChunkMetadata`, then `enforceTokenLimitOnChunks`. It can say text was lost and can't say where. [IngestionStageLedger.swift](../OpenIntelligence/Services/Document/Processing/IngestionStageLedger.swift) records each step separately with a limit of its own, so a loss names its stage:

| Step | Limit | Why |
|---|---|---|
| extraction → chunked | at least 0.98 of characters | overlap repeats text, so the ratio can pass 1.0; normalization trims a little |
| chunked → sanitized | exactly 1.0 of characters | that pass rebuilds `ChunkMetadata` and never reads or writes `chunk.text` |
| sanitized → token-limited | at least 0.99 of **words** | that pass splits passages and adds `[Part N]` marks, so the number of characters changes and the words don't |

The last limit was written as exact characters on 2026-08-28 and changed the same day, before it ran on a real document, because every document with an oversized passage would have tripped it.

The ledger also flags a run of more than three passages that all came out the same length. A stage that has stopped varying with its input can still keep the total number of characters, and no ratio shows that. `verifyTokenizerCounts` makes the same test of the token counter.

Every reading counts `chunk.text` itself and never `chunk.metadata.characterCount`, because a wrong counter is one of the faults the ledger looks for.

**Not covered:** passages to vectors, and vectors to the index. Both run in `RAGService`.

`[evidence_level: code_verified + test_verified, confidence: exact, evidence_source: IngestionStageLedgerTests, 10 cases]`

## 4. The two indexes

The passages go into two stores, and both keep libraries apart by `container_id` or by file.

**The keyword index** is SQLite FTS5, in [SQLiteFullTextService.swift](../OpenIntelligence/Services/Storage/SQLiteFullTextService.swift).

- It is written twice, the first time before the passages exist. The whole cleaned document goes into the `documents` table before the text is cut, with one row per page in `document_pages` for a multi-page PDF or a batch of a large one. One row per passage goes into `chunks` after the vectors are stored (§1, steps 8, 9 and 17).
- All three tables use `tokenize='porter unicode61'`, so words are stemmed and case-folded ("running" matches "run") and not matched exactly.
- `chunks` indexes `section_title`, `section_path` and `content`, and a BM25 search weights them 10, 5 and 1. There is no column for entities.
- The tables are in one file, `fulltext.sqlite`, which the libraries share through a `container_id` column. The file's header comment, "separate tables per container", is out of date.

**The vector index** is [BNNSVectorDatabase.swift](../OpenIntelligence/Services/VectorStore/BNNSVectorDatabase.swift).

- It holds one vector per passage, computed over the `"[file name] [section]"` prefix and the passage together. A question is embedded with the same model when it's asked.
- The bundled model is IBM's `granite-embedding-small-english-r2`, through Core ML on every platform: 384 numbers, taken from the first (CLS) position, with two fixed input sizes, `len256` and `len512`. When it isn't available, `NLEmbedding` stands in with 512 numbers. A bundled model that is available and fails to load stops the import with an error.
- Each library has one flat set of vectors in arrival order. `storeBatch` appends to buffers in memory, and each `persist()` rewrites the library's `_vectors.bin` (raw Float32), `_norms.bin` and `_meta.json` whole, each to a temporary file moved into place, vectors first.
- A search computes the cosine similarity of the question with every vector in the library and sorts out the top K. It uses Metal on the GPU from 1,000 vectors when the device allows it, and vDSP on the CPU otherwise. There is no index, no quantisation, no clustering and no grouping by topic. VecturaKit, which would give an HNSW index, isn't a dependency, so the `vecturaHNSW` store kind falls back to this store.

**When the embedder changes.**

- *A new bundled model* (`EmbeddingModelRecord`). 5.8 replaced MiniLM-L6-v2, whose training data (MS MARCO) has non-commercial terms, with Granite. A library whose vectors came from another model is embedded again once from its stored passages, in place, and its vectors aren't cleared first. Nothing is embedded again when iCloud has already brought the new model's vectors.
- *A stand-in at import.* When the library's provider isn't available and another one stands in, the library is switched to the stand-in and its other documents are queued for a rebuild (§1, step 4), because the two models' vectors can't be compared.

`[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source: SQLiteFullTextService.swift, SQLiteFullTextService+Chunks.swift, RAGService+TextStreaming.swift, BNNSVectorDatabase.swift storeBatch, persist and the GPU threshold at :1122, VectorStoreRouter.swift, CoreMLSentenceEmbeddingProvider.swift, RAGService+Storage.swift, RAGService+Deletion.swift, RAGService+Import.swift resolveEmbeddingService; Package.resolved and project.pbxproj, which name no VecturaKit]`

---

## 5. Speed, checkpoints and size limits

### Page images go to Vision without being encoded
- A page is drawn into a bitmap, and the preprocessed `CIImage` becomes a `CGImage` through `CIContext`. No page is written out as a PNG or a TIFF on the way.
- Vision's `RecognizeDocumentsRequest` and `RecognizeTextRequest` read that `CGImage` in memory, which avoids running out of memory. The 4.4 release notes put the speed gain at 30% or more, and I found no measurement of it.

### Drawing a PDF page on a Mac

`renderPDFPageAsImage` has one implementation for iPhone and iPad and one for the Mac.

**The Mac branch** draws into a `CGBitmapContext` at the exact pixel size, opaque, and reads it out with `makeImage()`. It has the same bottom-left origin as the context it replaced on 2026-08-29, so pages keep their orientation. Before that date it used `NSImage(size:)` and `lockFocus()`, then `tiffRepresentation`, `NSBitmapImageRep(data:)` and `.cgImage`, which cost two things on the Mac only:

- `lockFocus` sizes its bitmap from the display's scale factor, so a Retina Mac drew four times the pixels asked for. It's deprecated because, in the words of `AppKit/NSImage.h`, it "is incompatible with resolution-independent drawing".
- `tiffRepresentation` encoded the whole page as an uncompressed TIFF in memory, and `NSBitmapImageRep(data:)` decoded it again.

A standalone AppKit probe on a Mac with `NSScreen.main.backingScaleFactor` = 2.0, running the old code path at the default `scale = 5.0`:

| | requested | actual raster | per-page bytes |
|---|---|---|---|
| `NSImage.lockFocus` + TIFF | 3060x3960 | **6120x7920** (4.0x the pixels, 16 bits per component) | **370 MB**, encoded then decoded |
| `CGBitmapContext` (now) | 3060x3960 | 3060x3960 (1.0x) | 46 MB, no serialization |

The page image takes an eighth of the memory, and about 740 MB of memory traffic a page is gone. The effect on the time a real document takes hasn't been measured. The new context also doesn't change `NSGraphicsContext.current`, which `lockFocus` does, and which every Vision operation running at the same time shares.

`[evidence_level: measured, confidence: exact, evidence_source: standalone AppKit probe on this host 2026-08-29; DocumentProcessor.swift renderPDFPageAsImage; MacOSX27.0.sdk AppKit/NSImage.h:294; macOS Debug build succeeded 2026-08-29]`

**The time each page takes to draw is logged:** `Rendered PDF page at WxHpx (N DPI) in X.Xms via <backend>, CPU raster[, post-process attached]`. With the `Page N: OCR extracted ... (Y.YYs)` line, it separates drawing from OCR for each page. When a 210-page PDF took five hours on a Mac, nothing in the log could say which of the two took the time. A later live trace put drawing at 12 to 16 ms a page at 360 DPI, so nearly all of a long import is Vision's recognition. `[evidence_level: doc_claim_only, confidence: medium, evidence_source: Docs/EdgeToEdge/02_File_extraction_and_document_understanding.md:15 and HANDOFF.md at d5cc916; not re-run]`

Drawing is CPU work on both platforms. The line used to end in `[GPU-accelerated]`, which was fixed text chosen by the `useGPUForPDFRendering` setting and not a measurement. That setting attaches a chain of Core Image steps, and Core Image does nothing until the image is read, so no GPU work has run when the line is written.

**The hardware HUD** hears of those steps: both branches call `HardwareTelemetryState.reportGPUCompute(operation: .imageProcessing)` when a page gets them (the Mac branch since 5.8). It marks work handed to Metal, not a measurement of the GPU. `[evidence_level: code_verified, build_verified, confidence: medium]`

**The page classifier draws the page on the Mac too** (since 5.7). `PageComplexityAnalyzer.renderPageForAnalysis` draws it into a Core Graphics bitmap at 2x, without the flip UIKit needs. Through 5.6 it returned nil outside UIKit, so on a Mac the classifier's Vision pass (images, tables, charts and figures that the text layer doesn't show) never ran, `isMixedModeScanned` was always false, and a page could be classed simple on a Mac and not on an iPhone. The same PDF hasn't been compared on both platforms, and that comparison is what closes backlog row 3cb49a74d54f81fbb47cec6d8ed526d8. `[evidence_level: code_verified, build_verified for the Mac, confidence: medium, evidence_source: PageComplexityAnalyzer.swift renderPageForAnalysis (:1056) and analyzeBatch (:378)]`

**Import summaries** (`DocumentSummaryService`) are written with the library tools off since 5.7; before that, each summary was handed the six library tools. Since 5.9 they use fixed sampling (`GenerationOptions(samplingMode: .greedy)`, the form `HyDEService` uses), because one file imported twice had got two different summaries, and summaries are stored and searched. Each summary's log line carries a 64-bit FNV-1a fingerprint of its text (`DocumentSummaryService.fingerprint`), so two imports can be compared without the text. `[evidence_level: code_verified, confidence: high; whether two imports now match is measured by the answer test's runs]`

### The live OCR request

**The main OCR path uses `RecognizeDocumentsRequest`.** `extractStructuredPDFContent` sends every PDF through `extractWithStructuredParsing` to `StructuredDocumentParser`, which builds the request itself and doesn't call `OCRConfiguration.configureRequest`.

**Where the older `VNRecognizeTextRequest` is still used.** Six places in `Services/Document`: `DocumentProcessor+ImagesAndOCR.swift` (one shared `recognizeText`, which the text-layer check uses), `ImageUnderstandingService`, `LayoutAwareExtractor`, `CoreMLRegionDetector`, `IntelligentDocumentProcessor` and `OCRConfiguration`. They are meant to move to Vision's Swift `RecognizeTextRequest` together, checked against the OCR fixtures in `IngestionFormatCoverageTests`, and a comment beside five of them says so. Outside the import path, `VisualIntelligenceIntents` uses it twice and the Debug-only camera uses it. `[evidence_level: code_verified, confidence: exact, evidence_source: a grep for the request in 5.9's source]`

**Its languages come from the document.** `extractStructuredPDFContent` detects them once per document, before anything is read, and passes them through `parsePageImage(_:pageNumber:customWords:recognitionLanguages:...)` into `request.textRecognitionOptions`. `automaticallyDetectLanguage` is on only when no languages were detected. The narrowing was first added on 2026-08-29 in `extractTextFromPDFWithPages`, which no supported system reaches, so it never ran: `OCR languages narrowed` appeared in no capture. It was moved on 2026-08-30.

**The smallest text it looks for** is `minimumTextHeightFraction` = `0.004`, since 2026-08-30. It was `0.0`, which means every size. The value is a fraction of the **image's height**, so it doesn't depend on the drawing scale: a 6 pt letter on a 792 pt page is 0.0076 of the image at 144 or at 432 DPI. `0.004` is about **3 pt** text on US Letter and **2.4 pt** on A5. Apple's header for the property of the same name on `VNRecognizeTextRequest` says what `0.0` costs: "the image gets processed at the highest possible resolution with no downscaling. With that the processing time will be the longest and the memory usage the highest."

Text smaller than the limit isn't recognized, and no later stage can tell it was there. So if the number proves wrong it should be lowered, and raising it needs a measurement first. The time it saves hasn't been measured.

`[evidence_level: code_verified, confidence: exact, evidence_source: StructuredDocumentParser.swift RecognizeDocumentsRequest configuration and :647; DocumentProcessor.extractStructuredPDFContent branch; iPhoneOS27.0.sdk VNRecognizeTextRequest.h:77 for the 0.0 semantics; live pipeline_trace.log showing zero narrowing lines before this change]`

### OCR language narrowing

`OCRConfiguration.recognitionLanguages` lists thirteen languages, `ja-JP`, `ko-KR`, `zh-Hans` and `zh-Hant` among them. When the app can tell which language a PDF is in, Vision gets only the matching ones and stops detecting the language by itself.

**The reason is accuracy.** Vision's automatic detection can be wrong, and a wrong detection corrects the text against the wrong language's words. Apple's header describes it:

> "Language detection will try to automatically identify the script/langauge during the detection and
> use the appropiate model for recognition and language correction… it will for instance determine if
> text is latin vs chinese **so you don't have to pick the language model in the first case**. But as
> the language correction cannot always guarantee the correct detection, it is advisable to set the
> languages, if you have domain knowledge of what language to expect. The default value is NO."

It may be faster too, because there are fewer languages to correct against and no detection for each request. Apple gives no figure, and it hasn't been measured here.

**How it works.** `detectDocumentRecognitionLanguagesIfNeeded`, called at the top of `extractStructuredPDFContent`, joins the text layer of the first 50 pages, runs `LanguageDetectionService.analyzeDocument` on it once per document, and `OCRConfiguration.narrowedRecognitionLanguages(matching:)` turns the result into a part of the list.

**It keeps all thirteen when it isn't sure:** a detection at or below `0.8` confidence, an undetermined language, an empty text layer (a scan, or a scrambled layer), or a language that isn't in the list. A wrong narrowing loses text that nothing later recovers, and the full list costs only time. Chinese narrows to **both** scripts, because the detection can't tell simplified from traditional.

Both results are logged at `info`:

```
[DocumentProcessor] OCR languages narrowed 13 -> 2 [en-US, en-GB] (detected English @ 0.98)
[DocumentProcessor] OCR languages NOT narrowed, keeping all 13 (detected Unknown @ 0.00)
```

`IntelligentDocumentProcessor` and the Debug-only camera pass no languages, because they have no text layer to detect from.

`[evidence_level: code_verified, confidence: exact, evidence_source: iPhoneOS27.0.sdk VNRecognizeTextRequest.h:72; OCRConfiguration.narrowedRecognitionLanguages; DocumentProcessor+PDFText.swift detectDocumentRecognitionLanguagesIfNeeded; OCRLanguageNarrowingTests, 12 cases]`

**A PDF's own vocabulary doesn't reach Vision.** The code that mines a document's words for Vision's custom words is only in `extractTextFromPDFWithPages`, and no import gets there. Its two callers are the branch for systems before iOS and macOS 26, which the app doesn't run on, and the PDF case of `extractTextWithPageInfo`, which nothing hands a PDF. So a PDF's Vision requests get the universal custom words (`OCRConfiguration.universalCustomWords`, set at the start of `processDocument`) and none of the document's own. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source: DocumentProcessor+Import.swift processDocument, DocumentProcessor+TextExtraction.swift extractTextWithPageInfo, DocumentProcessor+PDFText.swift extractTextFromPDFWithPages, DocumentProcessor+StructuredParsing.swift extractStructuredPDFContent, and a search for their callers; project.pbxproj deployment targets]`

### A text layer in a script Vision does not read (since 5.7)

Phase -1 compares a PDF's text layer with an OCR reading of a sample page, and under a Jaccard similarity of 0.15 it takes the layer for a scrambled font and sends every page to OCR. That comparison means something only when OCR can read the page. Vision's text recognition (`VNRecognizeTextRequest` revision 3, accurate) lists 33 languages in nine scripts on macOS 27: Arab, Cyrl, Deva, Hans, Hant, Jpan, Kore, Latn and Thai. It has no model for Greek or Hebrew. On a Greek page it returned Cyrillic and Latin look-alikes ("hayyúnon" for "εγγύηση"), so through 5.6 a correct Greek text layer scored 0.000, was judged scrambled, and the page imported empty once the filter for junk OCR lines had run.

`OCRConfiguration.visionCanReadMostOf(_:)` is true unless a text has at least 20 letters and fewer than half of them are in a script Vision has a model for. The scripts come from Vision's `supportedRecognitionLanguages()` at first use, mapped with `Locale.Language` (`scriptsVisionCanRead`), with those nine as the fallback. That first call took 22 to 58 ms on an M3 Pro and a repeat 0.2 ms, in a probe on macOS 27, and the set is kept until the app closes. It's used twice:

- **Phase -1 picks its sample from pages that pass.** A document with any sampled page in a script Vision reads is checked with that page. When none of the sampled pages passes, the document keeps its text layer: `Text layer kept without an OCR check: the sampled pages' letters are mostly in a script Vision's text recognition does not read`.
- **The page loop reads a failing page from its text layer** (`DocumentProcessor.readsTextLayerVisionCannotRead`), by word position like a simple page, and not through `LayoutAwareExtractor` and `StructuredDocumentParser`, which take their text from Vision: `Page N: read from its text layer, whose script Vision's text recognition does not read`. A right-to-left page (`OCRConfiguration.isMostlyRightToLeft`) keeps PDFKit's own order, because `spatialLineBreak` orders a line's words from left to right; on macOS 27 PDFKit gave a Hebrew page drawn with Core Text in reading order. A page the classifier marks as a scan with a text layer over part of it (`isMixedModeScanned`) isn't read this way, because its text layer may be a stamp or a header over a scanned body that only Vision can read.

What this doesn't change:

- A page read from its text layer gets no tables or lists from Vision.
- A page with less than half its letters in such a script, beside a table Vision reads, still has that script replaced by OCR.
- Persian and Urdu are in Arabic script but aren't among Vision's languages, and they're still compared with Vision's Arabic reading.
- A scanned page in Greek or Hebrew with no text layer still goes to OCR, and revision 3 can't read it. `RecognizeDocumentsRequest` wasn't tried on one.
- A font named Symbol whose glyphs are Latin and which has no ToUnicode map extracts as Greek and is now kept without a check.

`[evidence_level: test_verified (IngestionAccuracyTests: testAPDFPageOfGreekLinesImportsWithItsLines, testAPDFPageOfHebrewLinesImportsWithItsLinesInOrder, testAScannedPageWithAGreekLineInItsTextLayerStillHasItsScannedTextRead, testOCRChecksATextLayerOnlyInAScriptVisionReads; iOS 27 Simulator, 2026-10-19), measured (Vision's language list and PDFKit's Hebrew order, probes on macOS 27 the same day); confidence: high for the mechanism, not seen on a device]`

### Page-level checkpoints and the saved state of an import

**Which files have checkpoints.** A PDF over 10 MB, imported by `importLargePDFStreamed` in batches of 15 pages (`isLargePDF`, RAGService+Import.swift:234), and a text, Markdown or JSON Lines file over 8 MB, which has checkpoints of its own (see "Large text and JSON Lines, imported in pieces"). Every other file is read whole. After a pause or a restart it runs again, but it loads the PDF pages and the vector batches it had saved. A resumed PDF can redo up to 14 pages.

**What is saved.**

- Each page's `PageParseResult` is saved as JSON.
- The import's state is in `localCacheDir()/IngestionCheckpoints/<docFingerprint>/ingestion_state.json`: the document's id, so passages are indexed under the same id after a resume, the index of the last finished page (`lastCompletedPage`), and the counts of passages, words and characters.
- `<docFingerprint>` is a SHA-256 of the file's name, its size and its first and last megabyte (`DocumentProcessor.computeDocumentFingerprint`, `fingerprintSample`), since 5.7. It had been the file's path and modification date, which change when the queued copy is staged again: on an iPhone, an app update during a 913-page PDF changed the key (`0732812…` to `146c02f…` in the trace), and the 248 pages already read were read again from page 1. A file that can't be read keeps the old key. `[evidence_level: test_verified (CheckpointFingerprintTests), measured (the owner's trace, 2026-10-21) for the defect, not yet re-run on the iPhone, confidence: high]`

**Saving and resuming.** After each batch is in both indexes, `db.persist()` writes the vectors and `ingestion_state.json` is replaced atomically. When the queue was paused or the app restarted, the import takes its document id and counts from that file, and skips drawing, reading, embedding and storing for every batch where `endPage <= lastCompletedPage`. The checkpoint folder is deleted when the document is finished or its queue item is discarded.

**A restored item shows the progress it kept.** `DocumentProcessor.restoredIngestionProgress(for:knownPageCount:)` reads the state file when the queue is restored, and gives the detail line and the fraction done. Until 2026-08-29 the restore set `resumedItem.progress = nil`, so a document with 150 of 210 pages indexed came back showing nothing. The work was still there, but a person who took it for lost and discarded it then did lose it, because discarding an item deletes its checkpoints.

- It never opens the document. `restorePersistedIngestionQueueIfNeeded()` runs on the main actor at launch, so the page total comes from the interrupted run's own saved `metrics.pageCount`. When the total isn't known, the bar stays indeterminate and doesn't show 0%.
- A state file that exists and can't be decoded logs a warning, because the resume will then redo work. No checkpoint, a checkpoint with no finished batch (`lastCompletedPage == -1`) and a fingerprint that no longer matches all mean there's nothing to resume, and return `nil` with no warning.

`[evidence_level: code_verified, confidence: exact, evidence_source: RAGService.swift restorePersistedIngestionQueueIfNeeded; DocumentProcessor.swift restoredIngestionProgress; RestoredIngestionProgressTests, 14 cases]`

### Dismissed queue items, and automatic repair
- Stopping an import, or discarding a paused one, adds a tombstone (a record that the item was removed) for its queue ID to the coordinated `ingestion_queue.json`. The field is optional when decoding, so older queue files can still be read.
- `WorkspaceSyncService` merges tombstones before queue items, so a stale copy of the same item, local or from iCloud, is filtered out. A file with only tombstones is kept, so that an empty local queue still wins over a stale copy in iCloud.
- Empty stores, empty vectors and listed documents with no passages go to one scheduler that runs repairs one at a time. Stopping or discarding a repair saves a per-library mark in local preferences that holds later ones back, and the rebuild checks it before each stage of a document at which it can stop safely.
- **A rebuild takes a document's passages away only when the ones that replace them are ready** (from 5.9.1, `clearForItsReplacement`). When the file can't be read, the document keeps what it had, and its row says so. A text file read in pieces is the exception: it's replaced from its first piece on, because its passages don't all fit in an iPhone's memory, and one that stops partway is flagged by the health check and finished by Rebuild. Through 5.9 a rebuild cleared the stored text, pages, tables and passages first, so a file that couldn't be read then left the document empty. A later import or a manual rebuild clears the mark.
- **A rebuild's vectors are the newest copy** (since 5.8). The rebuild in place (`reembedDocuments`) dates each passage one millisecond after its own `createdAt` (`DocumentChunk.reembedded`; id, text and every other field kept), so it wins over the identical iCloud copy and never outranks a later split of the document. The sync merge keeps the newer copy of a passage, so a rebuild is no longer undone by the iCloud copy's old vectors (`WorkspaceSyncService.mergeVectorChunks`). A passage stored without a time counts as the oldest copy. `[evidence_level: test_verified, confidence: high, evidence_source: VectorMergeKeepsReembeddedVectorsTests]`
- **A rebuild keeps the document** (since 5.8). `reembedDocuments` embeds the stored passages again in place. When the chunk settings changed, or neither index has the passages, it imports the file again and, once that is read, clears the document's old entries with `removeDocument(_:keepPhysicalFile:forRebuild:)`, which leaves its record, its file and its id and records no deletion. The import is `addDocument(at:context:containerId:documentId:)` under the same id into its own library, on every import path (`processDocument(documentId:)`, `importLargePDFStreamed(documentId:)`, `importLargeTextStreamed(documentId:)`). It replaces the record (`listImportedDocument`) and isn't skipped as already imported. Through 5.7 a rebuild removed the document and added it back under a new id, so the recorded deletion reached the other device through iCloud and wiped its passages there, and the sync pass that removes files no document uses could delete the kept file before it was added back. The library on screen no longer changes during a rebuild. A queued or running rebuild is published for the library's banner (`librariesWaitingForRebuild`, `libraryRebuildProgress`). `[evidence_level: test_verified (RebuildKeepsDocumentIdTests), not yet run across two devices, confidence: medium, evidence_source: RAGService.swift, RAGService+Streaming.swift, RAGService+TextStreaming.swift]`
- The newest 512 tombstones are kept. A new import of the same file gets a new ID, so an older dismissal doesn't block it. `[evidence_level: code_verified, confidence: high_pending_runtime_validation, evidence_source: RAGService.swift, WorkspaceSyncService.swift, IngestionQueueOverlay.swift]`

### The queue's end, Cancel and rebuilds *(added 2026-12-24, against the working tree)*

From 5.9.1 a rebuild is named as one everywhere it shows while the app is in the background. The system's card reads
"Rebuilding a library", the Live Activity is headed "Library Rebuild" with lines that start "Rebuild:", its end counts
"documents rebuilt", and the notification says "Rebuild finished" or "Rebuild stopped". Through 5.9 the card read
"Importing documents" from its first progress on, so a rebuild the app had started by itself looked like an import the
person had started. `[evidence_level: code_verified, confidence: high, evidence_source: ImportProgress.swift isRebuild and title, IngestionLiveActivityService.swift, IngestionLiveActivityStageText.swift, IngestionLiveActivityWidget.swift:51, CompletionNotificationService.swift, read 2026-12-25]`

The import loop ends in the same main-actor step in which it finds no file to take
(`RAGService.nextQueuedIngestionItem(orEndingLoop:)`). Through 5.9 it ended in a later step, and a file added between the
two saw a loop still running: nothing started it, and it stayed at "Queued" until something else started the queue. The
old loop failed `ImportQueueHandoverTests` in its first rounds, and the new one passes all 150.

`importInHand` names the file the loop has taken. Its row still reads "Queued" while the file is found, downloaded and
compared with what the library holds, and Cancel in that moment only marked the row through 5.9: the import went on.
Cancelling a rebuild, or deleting a library that is being rebuilt, leaves another library's import running. A file that
waits for its library keeps saying so when the background time runs out, which is what `resumeImportsWaitingForTheirLibrary`
looks for. `[evidence_level: test_verified, confidence: high]` in the iOS 27 Simulator, not on a device.

Cancel, Stop and Discard take out the files still waiting and nothing that is in the library
(`RAGService.removeWhatCancelledImportsLeft`). Each waits for an import that was set aside to end, because its last save
can still list the document, and then removes the passages and page checkpoint of a file that wasn't listed before the
app's own copy of it: the checkpoint is found by the file's contents. The copy stays when a listed document, a queued row
or a deletion that can still be undone names it. Through 5.9 Discard also deleted a listed document with the same
contents, so a file added again and finished went when its old interrupted row was discarded, and the copy of a file
cancelled while it was being imported stayed. Deleting a library first waits for an import that was set aside, then
removes what its unfinished imports had stored, because `ContainerService.deleteContainer` leaves the stores in place.
It waits for a removal that Cancel or Discard started a moment before. Before the stored documents are read, the
passages and the copy stay, and a later launch takes out the passages that no document names
(`removeTextOfUnfinishedImports`, Local Only libraries). `StorageRebuildQueueTests` and `StorageImportQueueTests` cover each case.
`[evidence_level: test_verified, confidence: high]` in the iOS 27 Simulator, not on a device.

**A failed import keeps its row and its file (from 5.9.1).** The next launch shows it paused under "Try the import again?",
with "Wasn't imported last time". Continue tries again as a new row, and Discard removes the row and the app's copy.
Closing the panel in the session where it failed only puts it away until the next launch (`failuresPutAway`). In the saved queue it's a failed row with no end time (`RAGService.savedFailure`), so it doesn't hold back
that library's sync. A rebuild, a guide, a file from a watched folder and a file opened from another app are left out,
because each has another copy (`importsWithAnotherCopy`). Through 5.9 the row left the saved queue after 15 minutes, and
iCloud Sync could set the file aside and delete it 30 days later. A scan has no other copy.

**Files the plan has no room for wait in the same panel (from 5.9.1)**, paused with "Waiting for room in your plan"
(`RAGService.keepUntilThereIsRoom`), and the plans screen says so. Through 5.9 the app deleted its copies of them.

**An import into a library this device doesn't list stays in every save of the queue (from 5.9.1)**, unless that library
was deleted here (`rowsOfUnlistedLibraries`). A library can be missing for one launch, when its list couldn't be read or
iCloud hasn't brought it yet. Through 5.9 the next save dropped the import.
`[evidence_level: code_verified, confidence: high, evidence_source: RAGService+ImportQueue.swift, RAGService+ChatHistory.swift, DocumentLibraryView+Actions.swift, read 2026-12-25; tests in Night591KeptImportsTests]`
Not run on a device.

### Streamed Ingestion Append Support
A file imported in batches adds to the keyword index as it goes.

- `store`, `storePages` and `storeChunks` in `SQLiteFullTextService.swift` take an optional `append`, which skips the delete that a plain store does first.
- Each batch's text is joined to the document's text so far, and its pages and passages are added after the earlier ones. The batch's `pageRange` gives its pages their numbers in the whole document.
- **Every batch keeps its page rows** (since 5.7). `store(append: true)` clears the document's rows with `delete(for:)`, its `document_pages` rows included. So `DocumentProcessor.storeText` reads the earlier rows first (`retrieveAllPages`) and stores them again with the batch's own (`pageRows(keeping:adding:)`). A page the batch brings replaces the earlier row, so a batch stored twice by a resumed import leaves one row per page. Through 5.6 only the current batch's pages were added back, so a PDF over 10 MB kept page rows for its last fifteen pages, and one imported then keeps only those until it's imported again. The cost grows with the square of the page count, and so does the cost of the appended text, which is read whole and written back at every batch. `[evidence_level: test_verified (PageRowsAcrossBatchesTests: three batches keep nine pages, a batch stored again keeps nine), confidence: high, evidence_source: DocumentProcessor.swift storeText, pageRows; not seen on a device]`
- **Each page row carries its own page number** (since 5.7). Both PDF extractors put a page break only before a page that has text, so the pieces between breaks are the pages with text, in order. `DocumentProcessor.numberedPages(splitting:separator:pagesWithText:firstPageIndex:)` takes each piece's number from `PageInfo.pageTextRanges` (the pages with text, counted from 1 within a batch) plus the batch's first page, and uses the piece's place only when the counts differ. Through 5.6 the place was always used, so after a blank page every later row and `--- Page N ---` marker carried the number of the page before it, and corrective retrieval, which cites a page by its row's number, named that page. A batch of one page is numbered too, so the last batch keeps its row when one page is left over. `[evidence_level: test_verified (PageRowsAcrossBatchesTests.testPagesAreNumberedByThePagesThatHaveText), confidence: high, evidence_source: DocumentProcessor.swift numberedPages and the two page assembly loops; not seen on a device]`
- **Passage numbers carry on across batches** (since 5.7). `processDocument(pageRange:)` numbers each batch from zero, and the keyword index names a row `<document>_<number>`. `importLargePDFStreamed` renumbers each batch with `RAGService.documentNumbered` before it stores vectors or keyword rows. Through 5.6 it didn't, so a later batch's rows that reused a number weren't stored, and nothing read the insert's result. `[evidence_level: code_verified for the lost rows; test_verified for the premise, confidence: medium, evidence_source: RAGService+Streaming.swift, SQLiteFullTextService.swift, IngestionAccuracyTests]`

### Large text and JSON Lines, imported in pieces (since 5.7)

**Why.** An 88.50 MB `.jsonl` with 189,579 records couldn't be imported on an iPhone 16 Pro Max. Read whole, it became a string of 92,730,215 characters, the app's memory reached 2,830.73 MB during cleanup, and the import ended for memory with about a fifth of the text cut into passages. `[evidence_level: measured, confidence: high, evidence_source: the device's CPU report of 2026-10-09 18:47 PT and its pipeline traces; the record count is from a copy of the file taken for counting and not kept]`

**Which files.** `DocumentProcessor.importsInPieces`: over 8 MB (`piecewiseTextBytes`) and a `.jsonl` or `.ndjson` file by extension, a text file, or a Markdown file. A `.json` file goes in pieces only above 64 MB, the size from which it's read as text. The file must also be one whose line feeds are single bytes (`TextPieceReader.canBeCutAtLineFeeds`: no UTF-16 or UTF-32 byte-order mark and no zero byte in its first 4,096). Anything else is read whole, a CSV, HTML, RTF or Office file of any size included.

**The loop** (`RAGService.importLargeTextStreamed`, in `RAGService+TextStreaming.swift`):

1. `TextPieceReader` memory-maps the file. A piece is about 2 MB and ends just after the last line feed inside that, or after the first one beyond it when a line is longer, so no line is split. A single line of plain text over 16 MB is cut at a UTF-8 character boundary. A JSON Lines record is kept whole up to 64 MB, the most the record reader takes, because a record cut in two is two lines that aren't JSON, and every record after them would be numbered one too high.
2. The piece is written to `IngestionCheckpoints/<fingerprint>/piece/<the file's own name>` and given to `processDocument(textPiece:)`. With a piece, the processor numbers JSON Lines records for the whole file (`JSONRecordExtractor.Numbering`) and packs short records into shared passages (`JSONRecordExtractor.packedRanges`, from one token count for each record; the token limit checks every passage afterwards, as for any import). It stores no document text, and hands the piece's cleaned text back.
3. The passages are embedded with the same prefix and token check as the streamed PDF import, in slices of 96, with a check for a cancel between them and the queue item updated ("Part 3 of 45: embedding 960 of 3,850 passages"). Each slice's vectors are appended to `piece_vectors.bin` in the checkpoint folder (`TextPieceVectors`, with `piece_vectors.bin.key` saying which piece, passages, vector size and embedder they belong to), so a piece stopped partway reads them back and embeds only the rest. A piece embedded in one call, as in the first version, took over two minutes for 3,850 passages on an iPhone and reported nothing. iOS ended the background task thirty seconds after the app left the front, and the cancel wasn't seen until the call returned.
   - Progress reports inside a piece don't save the queue file (`savesQueue: false`), because each save is a coordinated write to a file iCloud may be syncing.
   - The token check is `RAGService.embeddingText` on both streamed paths: a passage that fits the embedder's window (`maxSafeTokens`, 512 for the bundled model) is embedded whole, and one that doesn't is cut at the last character that fits. Before 2026-10-10 any passage over 500 tokens was cut to its first 1,500 characters, with no log. Each piece logs how many passages reach the window.
   - While the import runs, iCloud sync skips this library's vector store (`WorkspaceSyncService.librariesWithUnfinishedImports`), which it used to decode whole after every piece.

   `[evidence_level: test_verified, confidence: medium, evidence_source: IngestionAccuracyTests, WorkspaceSyncImportGuardTests; the slice size read in 5.9's RAGService+TextStreaming.swift:621]`
4. The piece's text is appended to `document_text.txt` in the checkpoint folder, and the state file is saved with `pending` set to what the committed state will be.
5. The passages go to the vector store (`storeBatch`, then `persist()`), then to the search index (`storeChunks(append: true)`), with passage numbers and positions moved to the document's own (`ChunkMetadata.moved`).
6. The state file is saved with the piece committed and `pending` cleared.

When the last piece is in, the kept text is stored once (`SQLiteFullTextService.store`), the document is added to the list and saved, the checkpoint folder is deleted, and the document is put on the waiting list for its overview, tags, suggested questions and word lists (from 5.9.1, "Saved first, improved after" below). Through 5.9 the suggested questions were written here from the document's first 60 passages, and the rest was never made.

**State.** `IngestionCheckpoints/<fingerprint>/text_ingestion_state.json` (`TextStreamingIngestionState`) holds:

- the document id, and the library the pieces are in (an import picks its library when it starts and a resumed one starts again; if the library changed in between, the earlier pieces are removed from the other library and the file starts over);
- the file's size and the piece size (a different value of either starts a new import), and the longest line kept whole;
- the pieces and records in the file, and the committed progress: bytes, pieces, records, passages, words, characters, and the bytes and characters of kept text. A restart cuts the kept text back to the committed length.

**The library's embedding fingerprint.** When this import, or a PDF over 10 MB, fills a library from empty, it records the library's embedding fingerprint at the end, as an import read whole does. The check is that the store holds exactly the passages the import wrote. Before 2026-10-19 only the whole-file path recorded it, so the library's first question marked it for a rebuild it didn't need. `[evidence_level: code_verified, measured (iOS 27.0 Simulator trace, 2026-10-19), confidence: high, evidence_source: RAGService+Streaming.swift, RAGService+TextStreaming.swift]`

**A piece that was being stored when the app stopped.** `TextStreamingIngestionState.recovery` compares the document's passage count in each store with the committed and the pending counts.

- Neither store has the piece: it's imported again.
- Both have it: it counts as committed.
- The vector store has all of it and the search index none, which is the app stopping between the two saves: the piece's index rows are written from the passages the vector store holds, and it counts as committed (`Recovery.finishIndex`). In the first two device runs this started the document over, and on 2026-10-10 it threw away 16 parts.
- The stores disagree in any other way: the document's passages are removed from both and it starts over, because neither store can remove one piece's passages.

**A cancel isn't a failure.** `EmbeddingService` rethrows a cancellation as one, and the queue's loop and this import treat any error thrown once the task is canceled as the cancellation. Through 2026-10-09 it was wrapped as a provider failure, and the queue marked the import Failed and dropped it. When the system ends its background task while the app is in front, the import goes on. An item the system stopped in the background keeps its checkpoint's progress, and the Live Activity reads "Paused. Open to continue". From 5.8, opening the app ends that card, and any import card while no import is moving (`ImportLiveActivityRule.importIsMoving`), and the resumed import starts a fresh one. Until then such a card could stay on the Lock Screen and the Watch indefinitely. `[evidence_level: test_verified for the rule, code_verified for the end path, confidence: medium, evidence_source: ImportLiveActivityRuleTests; IngestionLiveActivityService.dismissFinished(importIsMoving:)]`

**Stopping.** A cancel by the person removes the document's passages and its checkpoint. The running import removes its own. A queued or paused item's committed pieces are removed by `purgeStreamedTextImport`, which all five cancel functions of the queue call before the imported file is deleted, because the checkpoint folder is found from the file itself. A cancel because background time ran out keeps both, and the queue starts again by itself when the app is in front (`resumeIngestionStoppedInBackgroundIfNeeded`). A canceled queue task is set aside and the next one waits for it to end, so two loops are never on one file. Stop and dismiss also removes the app's own copy of each stopped file from `ImportedDocuments` once the running task has ended (`RAGService.removeImportedCopies`), unless a stored document or a queued import names it, and keeps every copy until the stored documents have been read. Until 2026-10-20 the copy stayed, and the same file chosen again came in as "Support Tickets-2.jsonl". `[evidence_level: test_verified (PauseIngestionTests.testStoppingRemovesTheCopyOfAStoppedFileAndKeepsADocumentsFile), measured (the copy left in the iOS 27 Simulator's container, 2026-10-20), confidence: high]`

**A save that's cut off.** A piece is saved with `persist()`, which rewrites the store's files. The vectors are written before the metadata, and a load drops vectors the metadata doesn't list, so an app ended in the middle of a save leaves the library's store as it was before the save (`BNNSVectorDatabasePersistenceTests`). Through 5.6 it could leave it deleted. The import then finds that neither store has the piece and imports it again.

`[evidence_level: test_verified for the cutting, the file rule, one piece through the processor, the numbering and packing, the moved metadata, the recovery decision and the saved state; build_verified for the loop, which no test runs; confidence: medium; evidence_source: TextPieceImportTests; RAGService+TextStreaming.swift; TextPieceReader.swift; DocumentProcessor.swift; JSONRecordExtractor.swift]`

**The main actor.** `processDocument` runs on the main actor. On a 2 MB piece of the file above (4,610 records, 3,019 passages) the first version took 21 s and held the main actor for 14 s in one stretch, long enough for iOS to end an app. All 14 s were in the cleanup of passage titles (`sanitizeProcessedChunkMetadata`), which built a new `NLLanguageRecognizer` for every label of every passage, about 2.4 ms each. Three changes brought the same piece to 5.4 s, with a longest hold of 0.39 s:

- `OCRConfiguration.detectDocumentLanguage` keeps one recognizer and resets it, under a lock, because it's called from the main actor and from the concurrent pool.
- The cleanup remembers each label it has cleaned, lets the main actor go every 50 passages, and is skipped for JSON record passages, whose titles the app writes itself.
- A record's tokens and a passage's are each counted once, where they were counted up to four and three times, and the main actor is let go every 100 counts.

`[evidence_level: measured, confidence: high, evidence_source: a one-off test that ran the piece through processDocument on the iOS 27 simulator (Debug, Apple M3 Pro) with a 10 ms heartbeat task on the main actor, and sample on the test host; 2026-10-09; the test is not in the suite]`

**How a passage's overlap is counted.** The target size is counted in runs between spaces and the ceiling, `maxSize`, in the word tokenizer's words. `advancePosition` counts the overlap in the tokenizer's words of the passage alone, so the overlap is the setting on any text. It moves back only to a real sentence start within 30 characters, and `canStartSentence` takes one only at the start of the text, after a line break, or after a sentence's end. After `.`, `!`, `?`, the danda, and the Urdu and Arabic stops a sentence's end needs a space, so "3.14" and "example.com" don't count, and after `。` and the other CJK stops it doesn't.

Until 2026-10-17 the overlap was counted in runs between spaces, so on text with few spaces (JSON, code) neighboring passages overlapped far more than the setting, and the 88.50 MB file was projected to make about 88,000 passages as plain text. Measured on 2026-10-17 against the chunker before and after (`BenchmarkRuns/2026-10-17-chunker-overlap-and-ties`, Apple M3 Pro), at the app's settings:

- The overlap's median is the setting. It was 58 to 81 words for a setting of 50, and up to 136 in JSON Lines.
- No character other than a space is left out, before or after. The cut ends early only on a tail of 64 characters or fewer with no letter or digit.
- Two launches give the same 75 digests, where 45 of 75 differed. A passage's top keywords with the same count are in alphabetical order, and merging a small passage keeps both lists' order (`orderedUnion`), where a dictionary and a set gave an order that changed with every launch.
- No passage lies wholly inside the one before, where 92 of 287 did on 150,000 characters of prose and 224 of 463 on 250,000 characters of JSON Lines. With a setting the app doesn't use (overlap 8, cap 60), one or two in the middle of the longest texts remain.

`SemanticChunkerTests.testOverlapInTextWithFewSpacesIsTheSetting` checks the overlap on text whose runs between spaces are three words each, where it was 60 or more.

**Not done.** The other passes over a whole piece in `processDocument` still run on the main actor, a piece at a time. The vector store rewrites its metadata and vectors whole at every `persist()`, which is once a piece, and holds every passage's text in memory, so the app's memory still grows with what a library holds. The kept text is read whole when it's stored at the end.

### Folders, empty vectors and the progress line (since 5.7)

**Folders.** A folder dropped on a library, or chosen in the Mac's open panel, brings in the files inside it whose type the app imports, through its subfolders, without hidden files or packages (`ImportedFileStaging.copyIntoWorkspaceExpandingFolders`, `importableFiles`). A folder brings in no more than the room left on the plan and never more than 500 files. Through 5.6 a dropped folder was refused, and the open panel couldn't choose one. `[evidence_level: test_verified (FolderImportTests), confidence: medium, no drop on a device yet]`

**Empty vectors.** After the embedding call of every import path (an import, a rebuild, a PDF over 10 MB, a large text file), `EmbeddingVectorCheck.requireUsable` stops the import when more than half of a batch's vectors are unusable (all zero, empty or not finite) and names the file in its message. Fewer are logged and stored. Through 5.6 nothing checked, so a model that returned zeros built a library that could be searched only by its words. In the iOS Simulator, Core ML runs on the CPU (`DeviceCapabilityService.simulatorComputeUnits`), because the model of that time returned zeros there on the units a device asks for. `[evidence_level: test_verified (LibraryVectorHealthTests and the full suite in the Simulator), confidence: medium]`

**Word counts.** A document's Words figure splits at any whitespace (`DocumentProcessor.wordCount(of:)`). A large text file counts each piece's own text, and a PDF over 10 MB each batch's text as read. Through 5.6 the split was at spaces only, and both of those added up their passages' counts, which counted every overlap twice. `[evidence_level: build_verified, confidence: high, evidence_source: DocumentProcessor.swift, RAGService+TextStreaming.swift, RAGService+Streaming.swift]`

**The progress line** names the step only. Through 5.6 the PDF steps' lines said "[Metal GPU]" from a setting and "[ANE]" as fixed text, and neither was measured. `[evidence_level: code_verified, confidence: high, evidence_source: DocumentProcessor.swift]`

**The import summary view.** `ProcessingSummaryView` reads the number of dimensions and the processor from the library's embedder (`ProcessingSummary.embeddingDimensions`, `embeddingRunsOn`). Through 5.6 it said "Dimensions 512" and "Neural Engine accelerated" for every library, while the default embedder of the time (MiniLM) wrote 384 numbers and its copy for the Mac ran on the GPU. No one saw either text, because nothing presents the view: its `#Preview` is the only instance, and `RAGService.lastProcessingSummary` has no reader. In 5.7, 150 of the 161 operations of MiniLM's Core ML copy were planned onto the Neural Engine under `.all` (`MLComputePlan` on an M3 Pro with macOS 27, 2026-10-18, `BenchmarkRuns/2026-10-18-compute-plan`).

**The import panel and the Live Activity** (since 5.7). The panel's processing-mode button steps through the four compute profiles, through the same setter Settings uses. Before, it wrote `gpuAccelerationLevel`, which `DeviceCapabilityService` reads only when no profile is stored, and one is stored at every launch, so the button changed its own label and nothing else. The Live Activity shows the pages drawn and recognized at once, and names the profile the import runs with, or "No GPU (background)". Before, its "Nx GPU" read `gpuConcurrency`, a figure nothing else in the app used, which was removed. `[evidence_level: code_verified, plus measured for the Neural Engine plan (one M3 Pro), confidence: high, evidence_source: DocumentChunk.swift ProcessingSummary, ProcessingSummaryView.swift, IngestionQueueOverlay.swift, IngestionLiveActivityService.swift, DeviceCapabilityService.swift migrateGPUExecutionProfile; not yet seen on a device]`

### A resume skips the pre-scan and the embedding its checkpoints hold (since 5.7)

The complexity pre-scan leaves out pages with a `page_<n>.json` checkpoint that holds text or elements (2026-12-24: a page saved empty is read again, `DocumentProcessor.savedPage(at:)`). `addDocument` passes the import's checkpoint folder to `EmbeddingService.generateEmbeddings(for:cacheDirectory:progressHandler:)`, which writes each batch of vectors there and reads it back on a resume. A batch holds at least 16 passages, more on a chip that runs more at once (`DeviceCapabilityService.embeddingBatchSize`). The file is `embeddings-<SHA-256 of provider, model, dimension and texts>.bin`, with the model in the name since 5.8, so an import that stopped under the old model can't resume with its vectors. The folder is removed with the checkpoints when the import finishes. Cutting into passages still runs again. `[evidence_level: code_verified, not yet re-run on a device, confidence: medium]`

### The 500 MB guard does not apply to a PDF read in page ranges (since 5.7)

`processDocument` refuses a file over 500 MB that it would read whole (`maxNonStreamableSizeMB`), and a call with a `pageRange` skips that check. Through 5.6 it measured the whole file on every batch of `importLargePDFStreamed` too, so no PDF over 500 MB could be imported. `[evidence_level: code_verified, build_verified, not run with a file over 500 MB, confidence: high]`

### Page analysis and the embedding model's mode switch run off the main thread (since 5.7)

`PageComplexityAnalyzer` is `nonisolated`, and its `analyze` and `analyzeBatch` are `@concurrent`. It had taken the module's default main-actor isolation, so Vision's text detection for the pre-scan ran on the main thread and hung the app for 1.62 and 0.57 s at the start of an import on an iPhone (Instruments, 2026-10-21). The embedder's ingestion mode (`CoreMLSentenceEmbeddingProvider.enableIngestionMode`, `disableIngestionMode`) records the compute units it wants, and the model is reloaded on the next embed, off the main thread. The reload had held the main thread for 2.36 s. `[evidence_level: measured (the hangs), test_verified (IngestionModeSwitchTests), confidence: high]`

### Vision concurrency on a Mac follows the thermal state (since 5.8)

**The ceiling.** On a Mac, Vision reads one page at a time for each performance core (`hw.perflevel0.physicalcpu`), at most one per 2 GB of memory and 16 in all, and never fewer than the chip generation's own figure (`DeviceCapabilityService.hardwareScaledVisionConcurrency`; an M3 Pro keeps 6). Before 2026-11-17 a list of chips set it alone and stopped at M4, so an M4 Max or an M6 Ultra got what a base M4 got. `[evidence_level: code_verified, build_verified on macOS, not measured on M4 or later, confidence: high]`

**The thermal limit.** `VisionOCRThrottle` reads its limit at every acquire and release (`DeviceCapabilityService.thermallyLimitedVisionConcurrency`):

| Thermal state | Pages at once |
|---|---|
| `.nominal` | the ceiling |
| `.fair` | half of it, at least 2 |
| `.serious` | 2 |
| `.critical` | 1 |

The synchronous queue's `maxConcurrentOperationCount` is set from the same value before each use. Operations already running finish, and the limit applies to the next one. No public API says whether a Mac has a fan, and at the old fixed ceiling a fanless MacBook Air ran its Vision work at 100% CPU against 400% over a five-hour import. iPhone and iPad keep a fixed ceiling.

The thermal limit has run on a Mac only since 2026-11-17 (5.8). `isRunningOnMac` tested `uname().machine` for "Mac", and a native Mac build reports "arm64", so in 5.7 every Mac kept the fixed ceiling and its Vision calls ran the iOS GPU drain. It's now `#if os(macOS)`. `[evidence_level: code_verified, confidence: high]`

`[evidence_level: test_verified (VisionThermalLimitTests), not run on a fanless Mac, confidence: medium, evidence_source: VisionOCRThrottle.swift AsyncVisionSemaphore, currentVisionConcurrencyLimit; DeviceCapabilityService.swift thermallyLimitedVisionConcurrency]`

### Pause, text left by an unfinished import, and text set sideways (since 5.7)

**Pause.** The import queue has a Pause button while an import runs (`RAGService.pauseIngestionQueue`). The file being imported stops the way it does when iOS ends the app's background time: a file imported in pieces keeps its checkpoint and goes on from its last saved piece, any other file runs again from the pages and vectors it had saved, and the paused item says which. Waiting files are paused too, and the queue waits for Continue or Discard, as after a restart. `ingestionPausedByPerson` keeps the end of the stopped import from queueing it again (`handleContinuedIngestionExpiration` returns at once while it's set).

A paused file stays paused until Continue, Discard or its own Cancel, because `updateIngestionItem` drops any other stage for it. The canceled task runs on to its next cancellation check. On 2026-10-16 its "Storing" arrived after the pause, for a file whose embedding had just finished, so Continue, which takes the paused files, left that one at "Storing" until the app was opened again (a Simulator run of the accessibility audit, `pipeline_trace.log`: "The person paused 3 import(s)", then "User resumed 2"). A final stage (done, failed, canceled) still gets through. `[evidence_level: test_verified (PauseIngestionTests, four tests), confidence: medium; not paused on a device]`

**Text left by an unfinished import.** An import stores the document's text in the keyword index before the document's record, so an app ended between the two leaves text with no document. Once a launch, after the queue is restored and with no import queued or running, `removeTextOfUnfinishedImports` removes the stored text of every document the keyword index holds and the saved document list doesn't, through the store's own `getAllDocumentIds` and `delete(for:)`. A list that is empty or can't be read removes nothing.

The same check removes, from the vector stores of Local Only libraries, the passages of every document the list doesn't have (`removePassages`), with their keyword rows. On 2026-10-15 one of my libraries (BDB0BCA5) held 27 such passages and no document. iCloud libraries are left alone, because their documents can arrive after their passages, and a removal would reach the other devices. `[evidence_level: test_verified (UnfinishedImportTextTests, PassagesFromKnownDocumentsTests), confidence: medium]`

**Text set sideways along the page.** `LayoutAwareExtractor.isMarginStrip` leaves out a text box far taller than it is wide that sits at the left or right edge or runs most of the page's height, in both the Vision and the PDF text-layer paths. On a journal article read with Vision on 2026-10-14, the publisher's download notice down the right edge of pages 2 to 8 was one box, 0.011 to 0.013 of the page wide and 0.958 tall, and it was read into the page's text. Rotated labels inside figures and every body line stay. The journal's logo at the top of page 1 is horizontal and isn't affected; a device import read it as "IN Pychatry an" and made it a section heading. `[evidence_level: measured for the boxes, test_verified (LayoutMarginStripTests); confidence: medium]`

**Checks that run off the main thread.** `verifyContentCoverage`, which splits the whole text and every passage into words, held the main thread on a large file and is now `@concurrent`. `[evidence_level: code_verified, confidence: high]`

The stage ledger's four readings do the same (`IngestionStageLedger.counts(of:)`, `DocumentProcessor.ledgerCounts`). They had counted words by making a substring for each one: about 430 ms a reading for 8 MB of text on an M3 Pro (built `-O`), about 1.7 s an import, and 1.4 million substrings each time. They and `DocumentProcessor.wordCount(of:)` now walk the characters without making substrings, and give the same counts (`IngestionStageLedgerTests.testWordCountIsTheCountSplittingGives`: line breaks, CRLF, no-break and ideographic spaces, a combining mark after a space, Greek and Chinese).

Still on the main actor: the whole-text counts, the 430-token check, the category check, which counts the whole text once (15 ms for 8 MB on the same Mac) and reads a sample of at most 12,000 characters, and structure-aware chunking. `[evidence_level: measured (a scratch probe on this Mac, -O, 2 and 8 MB of mixed text), test_verified, confidence: high for the Mac; the device's times are not measured]`

---

### Word counts and words that open sentences (since 5.7)

The Words figure an import reports is the document's own count of its text as read (`ProcessingMetadata.totalWords`), not a sum over its passages, which share words at their edges. A streamed XML file's passages are counted the same way. A text file of 600 different words, ten to a line, counts 600 and keeps every word in its passages (WordCountTests).

The chunker's supplement of capitalized words, which finds names `NLTagger` missed, leaves out words that open sentences and are never names alone: "However", "Should" and the other modal verbs, the pronouns and common sentence adverbs (SemanticChunkerTests reads a passage five times and gets the same entities). `[evidence_level: test_verified, confidence: medium]`

### Saved first, improved after (since 5.7)

An import writes its passages, their vectors and their keyword rows, saves the vector store and records the document, and only then calls Apple's model for the overview, the content tags and the suggested questions (`RAGService.enrichImportedDocument`). Through 5.6 the overview and the tags came before the save. On 2026-10-15 iOS ended a background import 53 s in, during the suggested questions that followed the save.

**When the model work runs.** Every file the import queue manages waits. The document is put on a list (`RAGService.deferEnrichment`, the `deferredDocumentEnrichment` setting), and `runDeferredEnrichmentsIfNeeded` does the work when the queue is empty and the app is in front (`RAGService.shouldDeferEnrichment`). A single file waits too, so its card says Complete when it can be searched: on an iPhone, a 27-page PDF had been searchable for 46.5 s before its card said so. A document deleted meanwhile leaves the list. An onboarding sample doesn't wait, and gets no overview.

**Files read in pieces (from 5.9.1).** A PDF over 10 MB and a text, Markdown or JSON Lines file over 8 MB go on the same list, marked as read in pieces. Their overview, content tags, suggested questions and the words the library learns are made from at most 400 stored passages (`enrichmentSampleLimit`), spread evenly from the first to the last. A file with 400 passages or fewer is read whole. The sample is picked from the store's records, which hold no text, so only those passages are read. Through 5.9 such a file got suggested questions and nothing else.

A file that 5.9 imported this way gets the same work without being added again. At launch, and each time the waiting work starts, the app lists the documents that have passages and neither processing details nor tags, which only a file read in pieces lacks (`deferEnrichmentMissedByFilesReadInPieces`). Suggested questions it already has are kept. A scan whose stored passages hold no words gets none of it, because an overview made from little but the file's name could be cited in an answer. `[evidence_level: code_verified, confidence: high, evidence_source: RAGService+ImportEnrichment.swift enrichmentSampleLimit, enrichmentSampleIndices, passagesToEnrich, learnWords, deferEnrichmentMissedByFilesReadInPieces and runDeferredEnrichmentsIfNeeded, read 2026-12-25]` Not run on a device.

What is written is the same, and only the time changes. Through 5.7 each file held the next one for up to 20 s of model work on an A18 Pro (three small Markdown files took 1.3 minutes, by the note in `enrichImportedDocument`). While the queue runs, a question can reach a new document's passages and not yet its overview. `[evidence_level: test_verified for the decision and the list (DeferredEnrichmentTests), code_verified for the call at the loop's end, confidence: medium; the saving on a real multi-file import is not measured]`

**A document deleted while its overview is written.** The overview and the suggested questions are stored only for a document that's still listed, which includes one in its undo seconds, and are taken out again when the deletion began while they were being stored (`RAGService.enrichmentTargetState`). Without that check the overview stayed as a passage of no document, and later answers cited it as "Unknown Document Summary". No release had that defect. `[evidence_level: test_verified (DeletedDuringEnrichmentTests: a note deleted while the import reports writing its overview leaves no passage, one deleted and undone keeps its overview), confidence: high]`

**A document this engine doesn't list, added 2026-12-24 against the working tree.** It leaves the waiting list only when the saved document list doesn't name it either (`RAGService.isListedByAnotherEngine`). A Shortcut has an engine of its own until the app's window opens, and through 5.9 its run dropped what the app had imported meanwhile as deleted, so those documents never got an overview or tags. The app's own engine is started again when another one's run ends. `[evidence_level: test_verified, confidence: high]`

**What the overview is.** Each document gets one, when `enableDocumentSummaries` is on, which is the default, and the import isn't an onboarding sample.

1. `DocumentSummaryService` builds a sample of up to 5,500 characters from the document's passages: the first, then the ones with the highest `semanticDensity`, then the last when it fits.
2. It asks for a summary of 120 words or fewer, with tools off. When `SystemLanguageModel.default` is available it asks that on-device model directly, and after 30 s (12 s through 5.7) it gives up and uses the sample's first 150 words. The answer is cut at 150 words.
3. The result is embedded with a `"[Document Summary: <name>]"` prefix and stored as **one passage at level 1 (`documentSummary`), in the vector store only**. It has no keyword row.

When the on-device model isn't available, the request goes through `RAGService.llmService` with an `InferenceConfig` that carries no route plan. `FoundationModelRoutePolicy.determineRoute` sends every request with no plan to the on-device model, so the document's text doesn't go to Private Cloud Compute for its overview. When that request fails too, the sample's first 150 words are used. `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source: DocumentSummaryService.swift generateSummaryViaLLM, FoundationModelRoutePolicy.swift:49-66, AppleFoundationLLMService.swift:512 and :1103; not run with the model unavailable]`

Standard's overview routing searches these passages (RAGService+QueryPreparation.swift, RAGService+QueryContext.swift). There's no tree above them: levels 2 and 3 (`clusterSummary` and a library-wide one) are declared as "future", and nothing builds them. The content tags and the suggested questions follow the overview. Through 5.9 a PDF over 10 MB and a large text file imported in pieces got only the suggested questions. From 5.9.1 they get all three (above). `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source: RAGService+ImportEnrichment.swift, DocumentSummaryService.swift, DocumentChunk.swift, SettingsStore.swift]`

## 5b. Token counting, and the check that guards it

`DocumentProcessor.countTokens` returns `try tokenizer.encode(text:addSpecialTokens:).count` from the embedding model's own tokenizer, and the 430-token split (§3) depends on it. If a bundled tokenizer carries a `padding` block, that call returns the pad width for **every** input, so the count becomes a constant and still looks like a measurement. The bundled Granite tokenizers have no `padding` and no `truncation` block, and `embed` cuts its input at 512 tokens. `[evidence_level: code_verified, confidence: high, evidence_source: the tokenizer.json files in 5.9's embedding_tokenizer.bundle and reranker_tokenizer.bundle; CoreMLSentenceEmbeddingProvider.swift maxSafeTokens]`

**The check.** `DocumentProcessor.verifyTokenizerCounts` runs when the tokenizer loads. It encodes a one-word string and a 180-word string and logs an error if they measure the same. It tests what the tokenizer does and doesn't read `tokenizer.json`, so it holds however a later tokenizer expresses padding. It logs and doesn't stop the import, because a wrong count makes answers worse without damaging any data.

**What the padding block did.** Until 2026-08-17 both tokenizers (then for MiniLM and TinyBERT, the models 5.8 replaced) carried `"padding": {"strategy": {"Fixed": 128}}` beside `"truncation": {"max_length": 128}`. Three defects came from it:

1. **55% of all library content never reached the embedder.** Both compiled models took an input of `[1, 512]` and both Swift providers padded to 512 themselves, so the tokenizers were the only part capped at 128. Measured with the real vocabulary over 139 live passages: a median of **273 tokens**, and **125 of 139 (90%)** cut short.
2. **The limit of 430 tokens could never be reached**, because `countTokens` always returned 128. The logs read `maxTokens=128/430` on **3,910 of 3,910** recorded imports, and the number looked plausible, so nobody asked whether it should vary.
3. **`[PAD]` was averaged into every vector.** The provider built its attention mask as `Array(repeating: 1, count: inputIds.count)` over ids that were already padded, so padding counted as content.

Removing the block fixed all three. A library's old vectors stayed as they were until it was embedded again, and at the time nothing detected the change. Since then `EmbeddingFingerprint`, which hashes the bundled `tokenizer.json` with the provider, dimension, length limit, pooling and model revision, marks such a library as needing a rebuild. From 5.8 a library whose vectors came from another model is also embedded again (§4).

`[evidence_level: measured, confidence: high, evidence_source: real WordPiece tokenization of 139 live chunks; 3910 constant log lines; BenchmarkRuns/tokfix showing 386 to 430 after the fix; EmbeddingFingerprint.swift and EmbeddingModelRecord read in 5.9's source]`

**A count waits for its tokenizer, added 2026-12-24 against the working tree.** The document reader and the Core ML
embedder each load a tokenizer in the background when they are made. Until that load ended, `countTokens` returned an
estimate of one token for every 3 characters plus 2, and through 5.9 nothing waited for it. A file imported in the first
moments after launch was measured with the estimate: a passage over about 1,290 characters was split in two although it
fit, and embedding text over about 1,530 characters was cut, so its vector covered only the start. The embedder itself
gave up after 1 s and the import could fail. The stored text was whole each time, so keyword search was not affected.
From 5.9.1 every place that counts for a passage or for embedding text calls `waitForTokenizer()` first, and `embed` waits for
the load to end. A tokenizer that fails to load still leaves the estimate in place. Passages a file already got this way
stay until the document is deleted and its file added again. Rebuild doesn't mend them, because it embeds the stored
passages again. It reads the file itself only when the library's chunk settings have changed or its passages are gone.
`[evidence_level: test_verified, confidence: high, evidence_source: RoundTwoImportTextChunkerTests, whose two tests fail
with the waits removed; not reproduced on a device]`

## 6. Settings the app changes by itself

The app tunes a library's settings before an import starts, so the document doesn't have to be cut and embedded twice.

### The pre-scan
When the library's `autoAdaptDimension` is on:
1. **Sample.** The app reads the first 10 pages of a PDF, or the first 10,000 characters of a file that opens as UTF-8 text. An image, an Office file or a recording gets no plan of its own.
2. **Look for signals.** `LibraryIntelligenceCenter` reads the sample for code and maths (regular expressions and keywords), layout (lists, tables, several columns), and language (vocabulary, several languages, technical terms).
3. **Pick a plan.** The result is a `ChunkingPlan`: a strategy, a window of 280 words (code), 300 (structured text), 320 (maths), 380 (several languages) or 300 to 420 (prose), and 50 to 70 words of overlap.
4. **Save it.** The plan is saved as the library's `chunkingDirective` with the source `.auto`, before page 1 is read, and applies to this document and later ones.

**Only the plan's strategy changes how a document is cut.** `processDocument` limits every request to a target of 260 words and an overlap of 50, and every plan is at or over both, so a library with a plan is cut at 260 and 50 whatever its documents hold. Dense precision lowers the minimum passage to 60 words, elastic raises it to 100, and both turn on topic detection, which the code preset has off (§3, "The sizes"). `[evidence_level: code_verified, confidence: high, evidence_source: read in 5.9's source: AdaptiveEmbeddingOptimizer.swift buildChunkingPlan, RAGService+Import.swift prescanChunkingPlan, RAGService+SelfTuning.swift, DocumentProcessor+Import.swift processDocument, SemanticChunker+Chunking.swift applyingStrategy]`

### Changes with and without a rebuild
- **A chunk size the app sets** (the pre-scan, the self-tuner) applies to later imports and rebuilds nothing. Passages of different sizes can be searched together, because the vectors have the same size and meaning.
- **A chunk size the person sets** in Library Settings changes the library's embedding fingerprint, which counts the chunking directive only when its source is `.manual` (`EmbeddingFingerprint.chunkerRecipe`). At its next question the library is marked as needing a rebuild (`librariesNeedingIndexRebuild`), which the app offers and doesn't start by itself. This rule is from 5.6. Through 5.5 every directive counted, the app's own included, and a fingerprint stored then is recorded again without a mark when the app's tuning was the only difference.
- **A different embedding provider or vector size** makes vectors that can't be compared with the old ones, so it needs a rebuild of the library. Nothing blocks the change while an import runs: Save asks whether to rebuild now, and a rebuild leaves out files still in the import queue. The app makes such a change by itself in two places. When the library's embedder isn't available at import, a stand-in takes over (§1, step 4). And when a library's provider or vector size doesn't match the one in use, the app saves the new one. Both queue a rebuild, and the index starts over only if the size changed. Its old files are set aside, not deleted, until every document is whole (from 5.9.1).

`[evidence_level: code_verified, confidence: high, evidence_source: EmbeddingFingerprint.swift, RAGService+Storage.swift, RAGService+Import.swift resolveEmbeddingService]`

`NLContextualEmbeddingProvider` (512 numbers) was removed on 2026-11-06 because nothing ever constructed it, and libraries stamped `nl_contextual_embedding` keep only their display name. `[evidence_level: code_verified, confidence: exact, evidence_source: NLContextualEmbeddingProvider.swift@b914298b:20, DocumentChunk.swift:727]`

**The analysis after an import** (`RAGService.refreshIntelligence`) reads at most 4,000 passages of a library past that size (since 5.7). A report made from such a sample shifts the chunking settings as any report does, and never proposes another embedding model. An import in pieces (a large text, JSON Lines or PDF file) ends with that refresh as an import read whole does; through 5.6 it didn't. No report queues a rebuild by itself, because `IngestionContext.allowsSelfTuningScheduling` is false for every kind of import. `[evidence_level: test_verified for the rule about a sample (LibraryAnalysisSampleTests), code_verified for the refresh and the switch, confidence: high, evidence_source: RAGService.swift resolveAutoAdjustments, generateIntelligenceSnapshot, addDocument]`

## Enrichment waits for an answer (since 5.8)

The on-device model serves one request at a time. So an import's overview (`DocumentSummaryService`), its content tags (`ContentTaggingService`) and its image descriptions (`ImageUnderstandingService`) call `AnswerModelPriority.waitWhileAnswering` before their model call. They wait while an answer runs, and the wait doesn't count toward their timeouts. `SuggestedQuestionsService`, `ClusterLabelService` (`atlasLabels`) and `LibraryVisualizationEngine` (`atlasAnalysis`) wait the same way. A job that the answer itself calls runs at once (`AnswerModelPriority.isAnswerPath`). The import's text, passages and vectors don't wait. `[evidence_level: code_verified, confidence: high, evidence_source: AnswerModelPriority.swift; DocumentSummaryService.swift; ContentTaggingService.swift; ImageUnderstandingService.swift; a grep for waitWhileAnswering in the source]`

## A PDF's extraction reports each finished page (since 5.8)

`parseSubBatchStructure` reports each page as its parse returns, the report at a batch's start gives the pages finished so far, and the layout and structure reports give the first page of their part of the batch. Each whole-percent change the system's background task is told is recorded in a development build as `import.progress` (percent, stage, background).

Through 5.7 every report during a batch named the batch's first page, and the one at its start named its last. A short PDF is one batch, so its progress didn't move while it was read. On 2026-11-07 a 10-page PDF imported on an iPhone with the app in the background stayed at 4% for 71 s while nine of its pages were read, and iOS ended the import's `BGContinuedProcessingTask` at 18:58:06 PT with the battery at 5%. Apple's "Performing long-running tasks on iOS and iPadOS" says the system ends first the tasks that show little progress. Text recognition took 9.4 s for the first four pages and structure 5 to 12.6 s a page, against 6 s for the whole file with the app in front. It's still slower in the background, which iOS decides. `[evidence_level: device_log_proven for the stall (pipeline_trace and journal, ~/Library/Developer/OpenIntelligence-evidence/2026-11-07_190219), code_verified for the page arithmetic, test_verified (ExtractionPageProgressTests), confidence: high that the reported progress stayed put; inferred that it is why iOS ended the task, with the battery at 5%]`

## A table's summary lists every row, and page furniture is never a title (since 5.8)

**The summary.** `buildSemanticTableSummary` (`DocumentProcessor+StructureText.swift`) lists every row of a table, one per line, label first, when the rows fit in `semanticSummaryRowWordLimit` (260 words), and otherwise says "It has N rows, listed in the table passage." Key-value tables follow the same rule. Through 5.7 it wrote "Representative rows" from the first two.

**Titles.** `isLikelyStructuredHeading` refuses the lines `DocumentProcessor.isPageFurnitureLabel` finds: page counters ("10 of 27", "Page 3"), running journal citations ("Int. J. Mol. Sci. 2020, 21, 3624"), DOI, copyright and "Downloaded from" lines, and lines ending in a function word ("International Journal of"). So none becomes a section title or, through `resolveTableTitle`, a table title.

**Running lines.** `createStructureAwareChunks` leaves out any paragraph or title whose every line is a running header or footer, a page counter, a running citation, or a DOI or copyright line (`isRunningElement`). A running header or footer (`runningLineKeys`) is a line with a number in it, on at least two pages and at least half of them. They are found from the structured elements themselves, which `removeRepeatedHeadersFooters` never cleaned.

**Rows name their columns.** Each later cell of a table's row names its column (`namedRowCells`: "ROW 3: DHA | Daily Dose: 1-2 g | Upper Limit: 3 g"). The citation highlighter strips those names, read from the passage's own HEADERS line, before it looks for the row in the page (`PassageLocator.withoutImportLabels`). In a table of three or more columns, `TableData.keyValuePairs` keys each later cell by its row and column ("DHA Daily Dose: 1-2 g"). By column alone, the "[Specifications]" lines lost their row.

**Captions.** A table's caption is its own "Table N" line when Vision finds one near it (`StructuredDocumentParser.tableCaption`: the nearest above within a fifth of the page, else below), titled by its number and first sentence (`numberedTableCaption`). Otherwise it's Vision's page title.

**Cells from the text layer.** On a page Vision reads that has a good text layer, each table cell is read from the PDF's own characters inside Vision's cell box (`DocumentProcessor.textLayerWords`, `StructuredDocumentParser.textLayerText`), when the two readings agree within half by edit distance or Vision read nothing (`textLayerAgrees`). Vision had misread a test file's "3624" as "3024". Rotated pages, pages with a scrambled layer and pages Vision can't read keep Vision's cells.

Only new imports change. What happens to existing tables when a question is asked is in `Docs/RETRIEVAL_PIPELINE.md`, "A retrieved table summary brings its table". `[evidence_level: test_verified (TablePassageFidelityTests), confidence: high]`

## Text is stored as the file says it (since 5.8)

**Characters**

- `StructuredDocumentParser.cleanOCRText` is case-sensitive, and turns only a lone lowercase "l" before a digit into "1" ("L4-L5" stays).
- `OCRConfiguration.normalizeExtractedText` writes superscript and subscript runs with "^" and "_" before Unicode normalization (NFKC) (`markingScriptsAndFractions`: "10³" is "10^3"), turns the fraction slash into "/", and joins a word split by a soft hyphen at a line end. Page numbers and groups of cross-references are removed only at a page's edge (`pageEdgeLineIndexes`), not wherever a line is only a number.

**File types**

- Word: `wordXMLWithInlineText` writes non-breaking hyphens, tabs, Symbol-font characters and superscript runs as text, and `decodingXMLEntities` decodes entities in runs and table cells.
- PowerPoint: tables are kept (a slide's table placeholder sits inside an `<a:p>`), and so are runs of only spaces.
- Spreadsheets: a self-closing cell no longer swallows the next one, cells sit in the column their reference names, and entities are decoded.
- HTML files are read as text (`WebPageFetchService.readableText(fromHTML:)`), not kept as markup.
- Images load upright by their orientation metadata (`.applyOrientationProperty`).

**Running lines**

- A running line's key has its digits masked as "#". It counts only with three or more letters and at least twice as many letters as groups of digits, so lines of numbers and reference DOIs aren't running headers.
- A line printed word for word on most pages is a running line whatever its letters (`exactRunningLineKey`).
- In body text, a line shaped like a citation is furniture only when it ends in a page counter, and a DOI line only when it repeats. In a heading or a title, both always are.

**Words from the text layer**

- They're collected on every Vision page with a good layer. The layout pass reads each Vision block from the words inside it when the two readings agree, so on a page with several columns the text in reading order is the PDF's own (`LayoutAwareExtractor.extractWithLayout(from:pageNumber:textLayerWords:)`).
- The layer's reading replaces Vision's only when it keeps at least 80% of Vision's word count, because some PDFs print no space characters and their layer reads a line as one word. The two must also be within 15% in length and a quarter apart by character edit distance (spacing and case ignored). Over 2,000 characters, they must share 85% of their words in order instead.
- Words are grouped into lines first, by half the median word height, then read from left to right. A paragraph's lines are joined by line breaks, so its running header is removed line by line.
- A word of four or more digits is split where its characters leave a gap over a quarter of their height (`digitRunPieces`), because PDFKit's string gave a contents page's "11 13 13 14" as "11131314".

**Table passages**

- When the token limit splits a passage (`splitOversizedChunkByTokens`), every part repeats its table's Section Path, TABLE and HEADERS lines (`tableLabelLines`).
- A table passage's 20 keywords put the codes and measurements its patterns match before the word tagger's nouns and verbs, without repeats in another case.

**Measured.** `ExtractionFidelityRecorder` (run with `TEST_RUNNER_OI_FIDELITY_DIR`) writes the stored passages of every PDF in a folder, and `scripts/extraction_fidelity.py <folder> <label>` scores them against `pdftotext -layout`: the share of numbers and of words kept, the same for body text without lines printed on three or more pages, and the invented numbers and words per 1,000. The import's own labels ("[Part 2.1]" lines, "ROW 3:") are left out first. On 8 real PDFs (141 pages, 2026-11-08, `BenchmarkRuns/2026-11-08-extraction-fidelity/README.md`):

| | Before that day's changes | With the first of them | After the fixes above |
|---|---|---|---|
| Body numbers kept | 0.898 | 0.892 | 0.941 |
| Body words kept | 0.967 | 0.966 | 0.972 |
| Invented numbers per 1,000 | 53.2 | 58.2 | 24.9 |
| Time for all eight imports | 594 s | 593 s | 632 s |

`[evidence_level: test_verified (OfficeTextFidelityTests, TablePassageFidelityTests), measured (the fidelity runs), confidence: high]`

## Text Vision put in no container is kept (since 5.8)

**How it was measured.** 515 checks were written from the page images of eight PDFs (141 pages) from my own library, in the form olmOCR-Bench uses: a span is present on its page, running furniture is absent, span A is read before span B, a table cell sits on its row label's line with its column named. `scripts/ingestion_unit_tests.py <checks> <run>` runs them. The checks quote the papers, so they stay in the gitignored `BenchmarkRuns/2026-11-08-extraction-fidelity/checks/`. `pdftotext`, the reference `extraction_fidelity.py` uses, makes mistakes of its own: on BL999 it prints "infuence" and "diferent" too.

### Text and tables

**The coverage pass** (`StructuredDocumentParser.uncoveredBlocks`). Vision's document reading can leave a region out of every title, table, list and paragraph. The 48-row Table 1 of the PAH paper was in no stored passage before or after the earlier 5.8 work. This pass finds the words nothing holds and stores them.

- A word is held only when an emitted element's box holds it (by a point half its height in from its left edge) and that element's stored text has it. A box whose text has 80% of the words inside it holds them all, so an OCR misread isn't recovered twice.
- Loose words are grouped into rows (half the median height) and cells (gaps over 1.2 heights), and a row of several cells is written "a | b | c".
- Not every word is guaranteed. A recovered block of 3 characters or fewer is dropped, a region at 80% counts as holding the rest, and a number that a table's own row labels also print ("7" beside "Row 7") counts as held.

**Tables from word positions** (`TextLayerTableDetector`). This is a heuristic related to the text strategy of pdfplumber and to Camelot's stream mode, not a port of either, and its thresholds were set on the eight PDFs.

- Rows are lines. Cells are runs of words less than 0.9 heights apart. Columns are the vertical strips no cell crosses on the lines with nearly the most cells. A header printed on several lines is joined per column.
- A table needs 4 body rows of 3 or more cells, and numbers in a quarter of its cells.
- A segment of 6 or more words over a quarter of the page wide is a cell only when it starts inside the table's extent. Otherwise it's the page's other column.
- An edge column filled in under 15% of rows is dropped. A wrapped line joins the row above only as a value without a label, or as a label that starts in lower case or follows one left unfinished.
- A Vision table that holds under 70% as many cells as the word runs in its box is replaced by the detector's table. One that holds its region is kept, and its words are left out of the search.
- A port of pdfplumber's "text" strategy with its defaults (`TextLayerTableDetector.pdfplumberGrid`: columns where 3 or more words share a left edge, right edge or center within 1 point, rows at every line, edges within 3 points snapped) is kept for comparison (`OI_TABLE_GRID=pdfplumber`). On 2026-11-08 it tied on olmOCR-Bench's tables (128 checks each) and lost on the eight PDFs (413 against 433 of 515 checks; the PAH paper's table checks 36 against 53 of 60).

**Vision's cells on a grid** (`parseTable`). Cells are placed by `rowRange` and `columnRange`. A cell over several rows is written in each. One over several columns is written in its first column, except in the first row, where a header over several columns names each of them (a title over every column stays in the first).

**Lost ligatures** (`LigatureRepair`). A font with no ToUnicode entries for its ligature glyphs makes PDFKit drop them, or read them as "f" or as a space. A word is filled in, or two pieces joined, only when the result is in Apple's word lexicon for the page's language (`NLEmbedding.wordEmbedding(for:)`) and the broken form isn't, the token has 4 or more letters and is lower case, and the page shows at least two different repairs that will apply. It runs on text-layer words, direct page text, page texts before the filter for junk lines, and the text mined for Vision's custom words.

**Text layers without spaces** (`DocumentProcessor.textLayerLacksWordSpaces`). When over 20% of a page's letters are in tokens of 18 or more letters, the page goes to Vision and its text-layer words aren't used. Scripts written without spaces and nucleotide sequences are excepted.

**Boxes.** Paragraph readings leave out words inside a table's box, and a word box wider than its height per character is clamped.

### Order, headers and footnotes

**Page order** (`StructuredDocumentParser.inPageOrder`). Paragraphs stay in Vision's order. Tables, lists and recovered text go before the first paragraph below them in their column, or else after the last above them there. A port of the geometric parts of XY-Cut++ (recursive XY-cut, cross-layout masking; arXiv 2504.10258, authors' and PaddleX code, Apache-2.0) was measured against it and removed the same night: olmOCR-Bench multi_column 0.556 against Vision's 0.562 (40 PDFs, 153 checks), and on the eight PDFs it put a paragraph inside a sentence Vision kept whole. The paper's pre-mask needs a layout model's labels, and Vision's own order comes from a trained model.

**Running lines.** Keys fold compatibility forms, dashes and quotes, because an en dash had kept a footer from matching its normalized line. A bare web address on half the pages is a running line. A page-number trim, 3-word titles on 60% of pages and web addresses on 3 pages were tried the same night and taken out. A review that tried to refute them showed they stop "Smith et al. 12" from being a running line and delete repeated real headings and support addresses.

**Running headers and footers by position** (`StructuredDocumentParser.marginalia`), a port of Marker's MarginaliaProcessor (Apache-2.0, validated by its authors on olmOCR-Bench). It leaves out a paragraph or title that is entirely in the top 8% of the page above all body text, or in the bottom 13% below it, at most 3.5% of the page tall and 150 characters long, on a page with two or more text blocks. It works on a single page, where nothing repeats. A block that ends in a comma or a hyphen, or runs to 15 words or more, is body text and is kept. Marker labels blocks with a layout model first, and without one a column's last two lines were taken for a footer on fbioe p7 (2026-11-09).

**Footnotes and interrupted sentences** (`StructuredDocumentParser.withFootnotesLastAndSentencesJoined`). On a page with a text layer, a paragraph goes after the page's body when it starts with a note mark, is set in smaller type than the body (0.9 of the most common word height) and is the lowest text in its column (the rule Marker and PaddleX use). A paragraph ending mid-sentence is followed by the next body paragraph that continues it, skipping captions, tables, lists and figures between them (docling's rule). Sources and constants are in the function's comment.

### Scans, scripts and file types

**Scans read in quarters** (`StructuredDocumentParser.tiledTextLines`). A page without a text layer is also read as four overlapping quarters (8% overlap, no minimum text height). The boxes are mapped back, lines crossing the middle are joined, and the lines feed the coverage pass. On synthetic pages, 3 to 4.5 point print was read at 0 to 0.33 of its words on the whole page and 0.92 to 1.00 in quarters. SAHI (arXiv 2202.06934) is the published precedent. The mapping was checked with a probe on a Mac: a word drawn at 0.75, 0.875 maps to 0.75, 0.877.

**Faded scans** (`DocumentProcessor.brightnessSpread`). A page without a text layer whose 1st-to-99th percentile brightness spans under half the range gets contrast 1.8 and saturation 0 and nothing else. On a degraded synthetic scan the share of words read was 0.01 untouched, 0.41 stretched and 0.11 binarized.

**Other scripts.**

- The filter for junk OCR lines (`OCRConfiguration.isGarbageText`) keeps a line of Greek, Hebrew, Arabic, Russian, Chinese, Japanese or Hindi inside a Latin-script document when NLLanguageRecognizer reads the line alone as a non-Latin language with at least 0.5 confidence. It calls mixed Cyrillic and Latin a misread only inside one word. Before, nine of nine such lines were deleted.
- Text in scripts written without spaces skips the word-length and entropy checks of `isTextQualityAcceptable` and needs 0.5 language confidence instead. Chinese, Japanese and Korean text layers had been rejected and read by OCR.
- A detected language outside the OCR list keeps Vision's automatic detection (`narrowedRecognitionLanguages`).
- The repair of hyphens at line ends works in any script.

**Office and web formats** (`DocumentProcessor+MediaAndOffice.swift`, `+TablesAndTextFiles.swift`, `WebPageFetchService.readableText(fromHTML:)`). Each has a test in `OfficeTextFidelityTests`:

- Word and PowerPoint: line breaks in runs, and table cells with several paragraphs or a "|" (escaped, and read back by `String.splitOnUnescapedPipes`).
- Word: text boxes, moved text, headings and list numbers (`WordParagraphStyles`).
- Excel: number formats and dates (`SpreadsheetNumberStyles`), shared strings, sheet order and names.
- CSV: encoding, quoting, delimiter and line ends.
- HTML: tables, lists, preformatted text, scripts and hidden elements.

### Figures by their captions: off by default

`FigureRegionDetector` is a port of pdffigures2's caption detector and region proposals (Apache-2.0, commit 3d7ad46). `OI_FIGURES=on` turns it on.

- A paragraph that is a "Figure N." caption by pdffigures2's rules marks a figure. Its region runs from the caption to the nearest body text above it, or else below. Body is prose paragraphs (8 or more words, under a quarter numbers, or 20 or more words), tables, lists, the page title and blocks in the margin zones.
- The caption becomes one figure passage, "caption" then "LABELS: line | line", where the labels are the text layer's lines in the region. Vision's paragraphs inside the region are left out, because their words are in the labels, and a word only they had comes back through the coverage pass.
- pdffigures2's font tests and its graphics-based rules aren't ported, because they need the PDF's font identity and drawing operators. So a figure with no text inside it isn't found, and only a page with a text layer is searched.

On the eight PDFs it found 9 figures, and every stored passage was the same with it on and off (2026-11-09, runs after15 and after15nofig), because those pages' text reaches storage through the layout text. No measurement so far shows it helping.

### Where these rules don't reach the stored text

In hybrid mode, on a page with no table, `LayoutAwareExtractor`'s text (the whole text layer in column order) replaces every paragraph and figure the parser returns (DocumentProcessor+StructuredParsing.swift, `pageUsesHybridOverride`). On those pages the coverage pass, page order, footnote order and figures don't apply. A figure is replaced with the paragraphs, because the layout text holds its caption and labels, and keeping it stored the caption twice.

- **Words in no Vision block.** `extractWithLayout` adds them as blocks of their own, found by `uncoveredBlocks`, except a run of four or more words when the blocks already hold three quarters of them. They join the column their center falls in, after the columns are found. Added before that, a page number or header line on 82 pages changed the columns, and 5 sentences that had passed came apart. Before 2026-11-12 the layout pass read the text layer only inside Vision's blocks of confidence 0.5 or more, and words in no block were dropped: fbioe-12-1379574 p12 lost four numbers of a table row and its reference pages 55 and 62.
- **Wrapped lines in a table.** A table region from text-layer word positions takes a line that overlaps the region's rows of three or more cells, not only the line above it, so a wrapped value followed by a label line doesn't split a table (since 2026-11-12).
- **The margin rule does apply.** The lines it found on that page are taken out of the layout text (`StructuredPageContent.marginalTexts`, `DocumentProcessor.withoutLines`). Without that, a header the rule removed on every table page stayed on the other pages, appeared on too few pages for the cross-page rule, and opened a passage (TableFidelityTests, 2026-11-09). Those lines also travel with the page's elements (`StructuredElementWrapper.marginalLines`), and the cross-page rule counts them as printed there. So a header removed by position on some pages is still seen to repeat and is removed on the pages the margin rule missed (stripping alone lost one such check on BST, run after16).

**Prefix.** The streamed import paths embed each passage with its document and section prefix (`RAGService.passagePrefix`), as the normal path does. Through 5.7 they used "<file>: ".

`[evidence_level: test_verified (PageTextRepairTests), measured (BenchmarkRuns/2026-11-08-extraction-fidelity, runs after9 and later), confidence: medium: thresholds set on eight mostly English papers]`

## A table's title is its caption, not its header (since 5.8)

When Vision reads one cell over every column of a table's first row, that cell is the table's title. `liftingSpanningTitle` drops a first row that holds only that title and joins the title to the caption unless the caption already holds it, and the header check runs on the next row. A first row with any other cell filled stays. Through 5.7 `StructuredDocumentParser.parseTable` took the row as the header, so the columns were named "<title> | Column 2 | Column 3" and the real header became ROW 1 (KBIE_13_2100863.pdf page 6, found by the import check of 2026-11-10, `BenchmarkRuns/2026-11-10-rule-audit/README.md`). Office tables already needed two filled header cells (`inferredHeaderRow`). `[evidence_level: test_verified (TableTitleRowTests), confidence: medium; the 515 page-image checks not yet re-run]`

## OCR runs off the main thread (since 5.8)

`DocumentProcessor` runs on the main actor. Its OCR helpers (`performOCRSingleAttempt`, `performOCRWithObservations`, `performOCRWithObservationsAsync`) hand the image to `DocumentProcessor.recognizeText`, a `@concurrent` function that renders it and runs the `VNRecognizeTextRequest`, configured by `OCRConfiguration.configureRequest`, under `VisionOCRThrottle.perform`.

Through 5.7 they rendered the image on the main actor and waited there in `VisionOCRThrottle.performSync`, behind the page workers holding the throttle's queue. On 2026-10-21 iOS ended a 913-page background import on an iPhone through its scene-update watchdog (0x8BADF00D, main thread at 2% CPU). `[evidence_level: code_verified, confidence: medium; cause inferred from code, the crash report has no main-thread frames]`

## A table passage keeps the same keywords on every import (since 5.8)

`DocumentProcessor.extractKeywordsFromStructuredElement` keeps at most 20 keywords for a table or list passage: codes first, then measurements, in the order the patterns match them, then the word tagger's nouns and verbs, without repeats in another case. Through 5.7 it returned `Array(Set(keywords)).prefix(20)`, and a Set's order changes with every launch, so each import kept a different 20.

The patterns come first because, on Xcode Cloud's simulators, the tagger read "ABC-101" as a noun and its lowercase copies took every place. The first version of the fix sorted the tagger's words by whether they had digits. "abc-101" has digits, so the lowercase copy still came first and the code was dropped as its duplicate, and `StructuredKeywordOrderTests` failed in Xcode Cloud runs 495 to 497 until 2026-11-11. A recording of `ImportGoldenTests` or `StructuredParsingGoldenTests` made before then differs in `keywords` until it's recorded again.

Keyword search also breaks equal `bm25` scores by id (`document_id`, `chunk_id`, `page_id`) in the query files `SQLiteFullTextService+Search.swift`, `+Chunks.swift` and `+Documents.swift`. The schema didn't change, so nothing is indexed again. `[evidence_level: test_verified (StructuredKeywordOrderTests), code_verified; confidence: high]`

## Proving an import or parsing change changes nothing (since 5.8)

Two recorders write down everything an import stores, so that two builds can be compared.

**`ImportGoldenTests`** imports 31 fixtures into a new library per pass. It records each document record, every stored passage with its vector (bit for bit, as a digest), the keyword index's rows and the vocabulary, with ids numbered by first appearance and clock fields left out. Overviews and Spotlight are off, and `DirectModelCallsForTesting` turns off the content tags' model call.

**`StructuredParsingGoldenTests`** runs `DocumentProcessor.processDocument` on seven committed PDFs (the first 40 pages of the Sportage manual among them) and six drawn at test time (text layer, scan, figures only, partly legible, Greek, Hebrew), with the interrupted-import checkpoints cleared first. Each document is then read a second time from the checkpoints the first read left, as a resumed import is. The checkpoint files and the parser's live metrics are recorded too.

Both match exactly between two runs of the same build (32 and 13 recorded items, 2026-11-06). They were written for splitting `RAGService.addDocument` and the structured PDF parser into steps (`BenchmarkRuns/2026-11-06-decomposition/PLAN.md`), and the procedure is in `Docs/ai/RUNBOOK.md`. The second read was added on 2026-11-06, after a review that tried to refute the recorder found that a resumed import wasn't recorded; the parser before its first step (`739dbaf2`) and after step P5a recorded identically. `[evidence_level: measured, confidence: exact, evidence_source: runs base-a and base-b, 2026-11-06, iOS 27 Simulator]`

## The structured PDF parser, broken into steps (2026-11-06, for 5.8)

`DocumentProcessor.extractWithStructuredParsing` (`DocumentProcessor+StructuredParsing.swift`) and `createStructureAwareChunks` were cut into methods, one step per commit, each a move with no change in behavior. Every commit built for iOS and macOS, and `StructuredParsingGoldenTests` recorded the 13 fixtures identically to the commit before (`BenchmarkRuns/2026-11-06-decomposition/PLAN.md` has the order and the map). Since 2026-11-07 (commit `95cfe7ae`) `createStructureAwareChunks` and its B steps are in `DocumentProcessor+StructureChunks.swift`, and their text helpers in `DocumentProcessor+StructureText.swift`.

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
| B3 | B11 (turns a list element into one chunk per normalized item, its continue kept in the host) into `appendListChunks` |
| B4 | B7 to B9 (turns a table element into its structural chunk (split above 380 words), its semantic summary and any compatibility rows, its continue kept in the host) into `appendTableChunks` |
| B5 | B6 (a title element updates the current section title and path the following chunks carry) into `trackSectionTitle` |
| B6 | B1 (collects the entities Vision detected in the elements and keeps them for vocabulary learning) into `collectDetectedEntities` |

## The import, broken into steps (2026-11-06, for 5.8)

`RAGService.addDocument` in `RAGService+Import.swift` was cut into methods, one step per commit, each a move with no change in behavior. Every commit built for the iOS Simulator, an iOS device and macOS, and `ImportGoldenTests` recorded the 31 fixtures identically to the commit before (`BenchmarkRuns/2026-11-06-decomposition/specs/import/README.md` has the order and what stays in `addDocument`). "The order the code runs" (§1) says what each method does today.

| Step | What moved |
|---|---|
| I01 | Step AB (the import's ProcessingSummary from its timings, counts and chunk statistics, with the library's embedding provider) into `makeProcessingSummary` |
| I02 | AA (document) (rebuilds the imported Document with its complete processing metadata, the file hash and the import's library) into `buildCompletedDocument` |
| I03 | AA (size) (formats the file's size in MB as the B, KB or MB string the summary and telemetry show) into `formatImportFileSize` |
| I04 | U (pairs each passage with its vector and contextual prefix into DocumentChunk records and emits the Chunks prepared event) into `buildDocumentChunks` |
| I05 | S (inputs) (builds each passage's contextual prefix and the token-limited text to embed, translating first when the library asks for it) into `buildEmbeddingInputs` |
| I06 | AF (marks the item complete, records the completion time, kicks pending re-embeds and retrieval auto-tune, refreshes the library's intelligence, cleans checkpoints and schedules a self-tune rebuild if one was asked for) into `finishImport` |
| I07 | AE (puts off the document's overview, tags and suggested questions when the import queue is handling the file, more files are queued or the app is in the background, and otherwise runs them now) into `enrichOrDeferImportedDocument` |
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
| I21 | G (picks the library and its embedding service and, when the provider resolves to another one or another dimension, saves the corrected settings and queues the library's rebuild, starting its index over when the size changed) into `resolveEmbeddingService` |
| I22 | C (computes the file's hash (nil when it cannot be read) and records it with the storage path on the tracked item) into `hashAndRecordDocument` |
| I23 | B (resolves the library this import goes to: the one it was queued for if it still exists, redirected to the person's own library unless it is onboarding or a rebuild) into `resolveImportLibrary` |

## Full Power, the compute profile, turns the work up (since 5.8)

The four compute profiles used to choose only which chips may run a job. Since 5.8 they also set how much work a page gets (`DeviceCapabilityService.Depth`, `activeDepth`). For an import:

| | Efficiency | Balanced | Performance | Full Power |
|---|---|---|---|---|
| Hard regions read again on a page, at most (`prioritizedRescueRegions`) | 12 | 12 | 18 | 24 |
| Every page read by text recognition drawn at 432 DPI (`preferredOCRRenderScale`) | no | no | no | yes |
| Layout pass at full size on every page (`shouldPreferHighResolutionStructure`) | no | no | no | yes |
| Pages held and passages embedded at once | half | all | all | fewer pages (592 MB each, `pdfRenderingConcurrency`) |

- **Efficiency** saves energy by running half as much at once (`paced(_:for:)`) and never by reading less, because accuracy comes first. Efficiency and Balanced keep 5.7's values.
- **Maximum** also loads the embedding model with Core ML's `fastPrediction` specialization. The constants are in `DeviceCapabilityService.MaximumFidelity`.
- **Performance and Maximum fall back to Balanced's depth** during a background import, while the device is hot, and in Low Power Mode (`activeDepth`). An iPad mini runs Maximum as Performance.
- **On every profile** `VisionOCRThrottle` reads its limit and cooldown at each use, where they had been fixed at the first Vision call after launch, and an import's embedding batch is the chip's `embeddingConcurrency` when that is above 16.
- For a benchmark, `OI_COMPUTE_PROFILE=efficiency|balanced|performance|maximum` overrides the profile for depth and pacing, and `OI_MAXIMUM_FIDELITY=on|off` turns Maximum's on or off.

**Measured on 2026-11-11** (`BenchmarkRuns/2026-11-11-compute-profiles`, one run per profile on build ee2ce21b): the stored text was identical under Balanced, Performance and Maximum, on the 8 fidelity PDFs and on 160 olmOCR-Bench pages (465 of 755 checks each). So on those two sets the extra work at import changed nothing that was stored. The times of those runs can't be compared. `[evidence_level: code_verified for the settings, measured for the stored text (BenchmarkRuns/LEDGER.md, 2026-11-11 compute profiles), confidence: high for those two sets]`

## Import haptics, one per file (since 5.8)

`RAGService+ImportQueue.swift` plays a tick as each file completes, the ingested haptic when the last file still in the queue completes, and a warning when one fails, and only while the app is active. Through 5.7 an import played one at every stage of every file (`triggerIngestionHaptic`, about eight per file), and speech transcription, translation, content tagging and Spotlight indexing each played their own. Those four play none now. `[evidence_level: build_verified, confidence: medium, evidence_source: RAGService+ImportQueue.swift triggerIngestionHaptic; not felt on a device]`

## An import never changes library because its library is gone (since 5.8)

Through 5.7 `resolveImportLibrary` (`RAGService+Import.swift`, step B of `addDocument`) gave an import whose library wasn't listed to the open library, and logged nothing. On my Mac the sample guides, asked for deleted library `BDB0BCA5`, went to General on 2026-11-14 and to Library 4 on 2026-11-18.

**An import** now asks `ContainerService.libraryPresence`, which gives one of three answers:

- **Listed**: the library is in the list, or another engine or device saved it since the list was read. The saved list is read off the main thread first (`savedListContains`). The list in memory is replaced only by a saved list that isn't empty and holds the library, so this path never writes a default library.
- **Deleted here** (in `deletedContainerIds`): the import throws `RAGServiceError.importLibraryGone` before the file is copied into managed storage (journal `import.libraryGone`), and the queue marks the item failed (`markIngestionFailed`).
- **Not here yet** (neither): it throws `importLibraryNotHereYet` (journal `import.libraryNotHereYet`). The queue puts the item back with no lease, marked "Waiting for its library to arrive on this device" (`returnToQueueToWaitForItsLibrary`). `nextQueuedIngestionItem` passes a marked item over while its library is unlisted and not deleted, and each workspace reload starts the queue when a marked item's library is listed (`resumeImportsWaitingForTheirLibrary`). It's never called deleted.

`nil` still means the open library, or the person's own when the guide library is open. `[evidence_level: test_verified (DeletedLibraryLeftoversTests) for the deleted and the waiting cases; code_verified for a library saved by another engine and for a waiting item starting once its library arrives, confidence: high; not yet seen on a device]`

**A rebuild** (`reembedDocuments`) checks that its library is listed at the start of each document. It takes the library's store by its own record, never through `dbFor`, which hands an unlisted library the open one's store. It checks again just before the re-embed path deletes and writes a document's passages, and just before the re-import path begins, which clears them later (`clearForItsReplacement`). It stops at the first failed check, and at a re-add refused between the last check and `addDocument`. The documents from that one on keep their passages, and their items read "Library deleted" (journal `rebuild.libraryGone`). A library gone from the list that this device didn't delete goes into `librariesNeedingIndexRebuild`, so the banner offers the rebuild once it's back. `[evidence_level: test_verified for the re-import path (library deleted as the second of three documents starts: one rebuilt, two marked, both kept every passage); code_verified for the re-embed path's checks and the banner case, confidence: high]`

What a deleted library leaves behind is removed from this device where it's found.

**Document records** (`RAGService.removeRecordsOfDeletedLibraries`, `RAGService+Storage.swift`).

- It runs on the list read from disk, before the list is applied, at launch and on every workspace reload that applies a list (every 5 s on the Mac).
- A record is left out when its library is unlisted and in `ContainerService.deletedContainerIds`, this device's own deletions. The device's document list is saved without it (`saveDocumentsToDisk(droppingLocally:)`). Its full text, Spotlight entry, entity rows and suggested questions are removed after that, once a launch per library.
- It is **not** recorded in `deleted_documents.json`, which sync merges into the shared folder. This device's list can name a library that is still alive in iCloud: `OpenIntelligenceEngine.deleteLibrary` calls `deleteContainer` alone, and a Local Only library deleted here can share an id another device syncs. A tombstone would delete the document on every device.
- No imported file is deleted, because it can be the shared folder's copy. The library's vector store isn't opened, because a store is opened by its library's record, and searches already leave out passages of unlisted documents.
- A record of an unlisted library that this device hasn't deleted is kept, because it may not have arrived from iCloud yet, and counted in `library.orphanRecords` (found, removed, kept), recorded when the counts change. Records are never given another library, and records with no library are left alone.
- iCloud's `deleted_containers.json` isn't read, because its folder is resolved privately inside `WorkspaceSyncService`, a file changed only with my approval. The sync pass keeps an unlisted library's documents as local-only, so a record it writes back is left out again at the next reload.

**Queued imports** (`purgeQueueItemsOfDeletedLibraries`, `RAGService+ImportQueue.swift`).

- It runs at the same two points, and removes with a tombstone the waiting (queued or paused) items of a library known to be deleted that carry this device's lease, live or run out (`isThisDevicesItem`).
- A tombstone reaches every device through iCloud's copy of the queue, so an item never leased, or leased by another device, is left alone, in memory and on disk. A never-leased queued item fails when the queue reaches it.
- Finished items stay, so a "library deleted" failure stays on screen until the queue prunes it. A file being imported is left to its import.
- `restorePersistedIngestionQueueIfNeeded` tombstones a restored item of a known-deleted library by the same rule, and skips other such items as before. `DocumentLibraryView.deleteConflictedLocalLibraries` purges each library's queue before removing it.

**Deleting a library already gone from the list.** `LibraryDeletion.delete` cleans up whether or not the library is listed (journal `library.deleteLocal` with `listed`); through 5.7 it returned before any local cleanup when it wasn't. It takes the documents the library shows (`documentsForContainer`, so the first library's records with no library go with it), and asks the same rule as `ContainerService.deleteContainer` (`mayDelete`) before removing anything, so a library is never emptied and then kept. With one own library listed, `deleteContainer` used to skip an unlisted id, and it now remembers it as deleted.

**Other places that name a library.**

- "Add to Library" (`AddToLibraryIntent`) refuses a library deleted here with the not-found error Open Library uses, and one not on this device yet with "That library isn't on this device yet", before storing anything.
- The sample import (`SampleDocumentManager.importSamples`) counts a guide copy unless its library was deleted here, and targets only a guide in a live library (`existingGuideLibrary`).
- The camera's capture bridge (`CaptureToRAGBridge`, Debug builds only) passes the library it is given to the queue.

## A table Vision reads with too few columns is read from the words inside its box (since 5.9)

The PAH paper's Table 7 (page 9) has an empty corner over "Sample A" to "Sample E", six named columns NaP to Pyr with "(mg/kg)" under each name, and a reference list beside it in the page's other column. Through 5.8 it was stored as six columns: "HEADERS: NaP | Phe (mg/kg) (mg/kg) (mg/kg) | Chr (mg/kg) | Chr | ...", "ROW 2: A Sample 0.23 B | ...". A first fix (27f967f0) was taken out on 2026-11-29 (e94a8442), because words of the reference list entered the table's rows and Sample D stayed split. There were four causes, each a general one:

- **A word's last character reported far too wide.** PDFKit gave the "3" of "0.13" a box 29 points wide (the others about 4) and too tall, so the width clamp never applied and the number sat over two columns. `textLayerWords` (`DocumentProcessor+Layout.swift`) checks a word wider than 0.7 of its height per character. When its last character is over 2.5 times the others' average width, the word ends a character and a half after that character starts (`trimmedLastCharacter`). It trims only when the last character sits after the others, so right-to-left words are left alone. 763 of 96,912 words on 179 pages were checked, in 1.16 s against 1.15 s.
- **The text layer's table missed the label column and broke two-line labels** (`TextLayerTableDetector`).
  - A column at the table's edge that the header lines leave out (an empty corner) is added when at least two other lines have words there. Under such a column, numbers under numbers are a row of their own (a second replicate), and a value in brackets, or under text, continues its cell.
  - A label line set in under the label above and within its width is that label's second line ("Sample" over "A"), while a section label starts at the column's edge. A set-in line joins the line above only when that line has values, so an indented subheading under a heading stays its own row.
  - A line just under the last row joins its label only when it's set in from the label's start and inside its width, or when it's within that width and the label is unfinished. A footnote at the table's edge stays out.
  - A run of at most four words, each centered over a column of its own and a column gap apart, is placed word by word ("(mg/kg) (mg/kg) (mg/kg)" under three names), and never a phrase a word space apart ("Spiking level (ug/g)").
- **Vision's table kept with too few columns.** A Vision table counted as holding its region when it had at least 70% as many cells as the word runs inside it. It's now also replaced when the text layer's words inside its box make a table of more columns that holds at least 80% of those words (`TextLayerTableDetector.table(inside:words:moreColumnsThan:)`). A column counts toward "more" only when its body holds a letter or a number (`valueColumnCount`), because a header centered over two columns ("CV (%)") and a currency sign set apart from its number make empty ones. Every number printed in the box has to be in the new table, as often as it's printed, or Vision's stays.
- **The replacement searched the whole page.** Text of the other column on the same lines became a column of its own ("2017;280:70e8."), and a label's second line that shared its line with such text became a row ("D | publication/wri034318"). That caused both wrong rows. The replacement is now read from the words whose center is inside Vision's box (with a 0.004 margin, `wordRegion`), and those words are left out of the page's search.

**Measured** on the 8 PDFs of 2026-11-08 with their 515 page-image checks: 445 pass against 439 before, table checks 137 against 131 of 174, Table 7 all 8 against 2, and no file does worse in any column. 5 passages differ from before (16 before the corrections of 2026-11-30), read against the page. It replaces one table in those files, Table 7, so it's proven on one.

**Not covered:** an agreement check against Vision's cells, row labels that span rows, values only Vision reads, poor OCR text layers, one-cell header or foot lines, and right-to-left tables. A table Vision holds only a fragment of (under 70% as many cells) is still searched for over the whole page, because there Vision's box isn't the table's, so text beside such a table can still enter it.
`[evidence_level: measured (BenchmarkRuns/2026-11-29-table-box and 2026-11-30-table-box-2) and test_verified (PageTextRepairTests), confidence: high for those files]`

## A multi-language manual: unmapped heading fonts, doubled bold, and where a section ends (since 5.9)

A 246-page manual holds one booklet in about fifteen languages. On an iPhone on 2026-12-03, "What page is cleaning on?" was answered with its symbols glossary on page 244 (plan and evidence: `Docs/ai/plans/multilingual-manual-import.md`). The import had four defects, each a general one:

- **Letters with no Unicode value.** Every section heading of that manual is set in a font with no Unicode map: PDFKit gives the English "Cleaning" on page 16 as eight U+FFFD.
  - A page whose text layer holds a run of three or more unmapped characters (U+FFFD or private use) is now read by Vision (`TextLayerRepair.hasUnmappedRun`, in `renderPageForParsing` beside the word-space rule), and the merge keeps the text layer's words wherever the two agree. Before, the page's quality was scored on its first 1,000 characters, so it read as trivial and Vision never ran.
  - A Vision title is accepted on such a page when the text layer holds an unmapped run about as long as the title (`titleMatchesTrustedPageText`).
  - Unmapped characters are removed wherever text-layer text is stored (`OCRConfiguration.normalizeExtractedText`, the filter for junk lines before it judges a line, and `textLayerWords`), so the real letters beside them are kept. The filter used to delete "멸균" with the fifteen U+FFFD after it.
- **Text drawn twice for bold.** PDFKit gives such text with every character doubled ("WWaarrnniinngg::", 6,468 pairs in that manual).
  - A token doubled pair by pair as a whole, three pairs or more with a letter, is collapsed, and so is a fully doubled token next to it that doubles a non-digit ("1199.." to "19."). A leading run of two or more doubled Hangul syllables is collapsed in its token. Real double letters, numbers and hexadecimal colors are kept (`TextLayerRepair`, `MultilingualManualImportTests`).
  - Bold printed against the next word with no space is collapsed at the start of the token and the space put back (not in Chinese or Japanese), and long doubled runs inside Chinese and Japanese tokens are collapsed.
  - Over the whole manual it changed 1,112 lines. Each of them only lost copies of the character before them, unmapped glyphs or whitespace, and at most gained a space (checked by aligning each line).
- **Where a section ends.** A title stayed on every later passage until another readable title replaced it, so the Korean "cleaning" heading on page 240 labeled the next page, an address, the glossary and the back page.
  - `SectionScope` ends a section at the next heading, readable or not, at an empty page, and at a page confidently in another language than the heading's page (`NLLanguageRecognizer`, at least 120 characters and 80%). The paragraph buffer is cut there too, so `SemanticChunker`'s own heading detection can't carry the title past it. The import logs "Sections ended before the next readable heading" with the count for each reason.
  - A cut buffer can hold fewer words than `SemanticChunker`'s minimum, and then becomes one passage through `createSingleChunk`. Such a passage gets the page that holds its first character (`SemanticChunker.startPage`). Until 2026-12-03 it got no page: the parsing recorder showed the table of contents of `2024-sportage.pdf` losing p.6 [measured: `BenchmarkRuns/2026-12-03-manual-fix`, evidence_level: measured, confidence: high].
- **Empty pages.** A page with no text is drawn whole for image analysis (`extractImagesFromPDFPage`, strategy 2). The model described an empty one as "A blank white rectangle", and it was stored as a figure passage: 11 of the manual's pages, one of them cited as the page of the cleaning steps. `ImageUnderstandingService.analyzeDocumentImages` now drops an image whose color channels each span 6 of 255 or less inside a 1% margin (`isVisuallyBlank`, Core Image's `areaMinMax` filter), before classification, OCR and description, and logs "image is a single colour, not described or stored". The margin skips the part-drawn edge column of a page whose width isn't a whole number of pixels.

A library imported before 5.9 keeps its passages until the file is imported again. `[evidence_level: code_verified, measured (PDFKit on the manual, 2026-12-03), test_verified (MultilingualManualImportTests), confidence: high for the rules; the manual's re-import is checked on device]`

## A scanned import on a small-memory iPad: main-thread load and Vision width (since 5.9)

In 5.8, one long scanned PDF ended the app three times on an 8 GB iPad Air (M1) with iPadOS 27.3 beta. Twice it ended inside Apple's TextRecognition. Once the scene-update watchdog ended it in the background, with its main thread laying out the import log. The plan, evidence and cited lines are in `Docs/ai/plans/ipad-import-crashes.md`. What changed:

- **Queue saves.** `RAGService.updateIngestionItem` saves the queue at once on a change of stage, an end, a pause or a requeue, and puts progress within a stage into one save every two seconds (`IngestionQueueSaveCoalescer`, one per engine). A stopped file still resumes from its page checkpoints, which are written separately.
- **The panel in the background.** `IngestionQueueOverlay` keeps drawing the queue as it was when the scene left the foreground. `IngestionConsoleView` is `Equatable`, and is laid out again only when its lines change.
- **Page drawing.** `parseSubBatch` yields the main actor after each page it draws. Drawing itself is still on the main actor `[code_verified]`.
- **Vision memory gate** (`VisionMemoryGate`, VisionOCRThrottle.swift). A Vision job that would start beside another waits, at most 10 s, while the memory left to the app is under 768 MB. A job alone always starts, and the Simulator and the Mac never wait. The chip's limit on jobs at once, the requests and the pixels are the same.
- **One full-size copy a page.** `StructuredDocumentParser.parsePageImage` draws the full-size image once and uses it again for the pass in quarters and both fallbacks.

`[evidence_level: code_verified, test_verified (QueueSaveCoalescingTests, VisionMemoryGateTests); confidence: medium for the watchdog, low for the TextRecognition crashes; not measured on a device]`

## Corrections

This page's earlier wording that was wrong, with the notes that corrected it, is in [INGESTION_PIPELINE_corrections_through_2026-12-24.md](Archive/INGESTION_PIPELINE_corrections_through_2026-12-24.md), newest first. Later corrections go here, in the same form.

- **2026-12-24, §5b, "A count waits for its tokenizer", the last sentence.** A rebuild embeds the stored passages again, so it leaves these as they are. Was: "Passages a file already got this way stay until it is imported again or its library is rebuilt."
