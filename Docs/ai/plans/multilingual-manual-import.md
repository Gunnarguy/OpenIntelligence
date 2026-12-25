# Multi-language manuals: section scope, unreadable heading fonts, doubled text, and unsupported answers

This is the plan for a manual that repeats the same text in about 15 languages, where the app gave the wrong page number. It
was written and built on 2026-12-03, and the fix shipped in 5.9. One of the six test questions still gets the wrong
language's page ("Found while measuring").

Owner, the day it was proposed: "Yeh you need to fix this, and fix it fundamentally and to the best of your ability
based off of the absolute best practices".

## The case

His iPhone, build 1971.21213 (5.9 final code), one PDF: a 246-page manual holding the
same booklet in about 15 languages, imported 2026-12-02 11:19 to 11:46. Question "What page is cleaning on?", 2026-12-03
08:34 Standard and 08:35 Deep Think. [measured: the app's trace pulled from the phone, and the PDF read with PDFKit and
pdftotext on this Mac]

| | Answer | That page |
|---|---|---|
| Standard | page 98 | another booklet's back page ("Produced For:"), no text layer |
| Deep Think | page 244 | the multilingual symbols glossary (REF, LOT, CE mark); no word for cleaning on it |
| Right | PDF page 16, printed page 8, continuing on 17 | the English cleaning steps |

Deep Think's answer was labelled verified ("All claims are fully verified") although its own source-only check found 0 of
2 claims supported.

## Four defects, each general

1. **A section label outlives its pages.** `currentSectionTitle` / `currentSectionPath` are declared once per document
   (`DocumentProcessor+StructureChunks.swift:49-50`) and only replaced when a later title passes the label check
   (`trackSectionTitle`, `:147-159`); nothing ends a section. On page 240 (Korean cleaning) Vision read the heading as
   `A F(Cleaning)`; every later passage carried it: 241 (the next section), 242 (address), 244 (glossary), 246 (back page).
   The label reaches the embedded text (`passagePrefix`), the keyword index (section fields weighted 10 and 5) and the
   reranker input, so the glossary ranked first for "cleaning". A second carrier is the paragraph buffer in
   `SemanticChunker+Structure.swift:263-309` (`buildSectionPath`); a table without a title takes the section's
   (`resolveTableTitle`); `titleMatchesTrustedPageText` passes any title when the page text is empty
   (`DocumentProcessor+TextExtraction.swift:1703`). [code_verified]
2. **Headings in a font with no Unicode map are never read.** PDFKit returns the English heading on page 16 as eight
   U+FFFD characters (the Korean ones as `세척` plus ten). Page routing scores text quality on the first 1,000 characters
   as printable ASCII (`PageComplexityAnalyzer.swift:402-406`), so eight bad characters leave page 16 "trivial", the page
   is read directly and Vision never runs (`shouldForceVisionForAdaptiveRecovery` returns at once for `directText`,
   `DocumentProcessor.swift:349`). No code looks at U+FFFD. The garbage filter keeps a line of eight U+FFFD and deletes a
   longer run with the real letters beside it (`OCRConfiguration.swift:577-581`). [code_verified, measured with PDFKit]
3. **Text drawn twice for bold is stored doubled.** PDFKit returns `WWaarrnniinngg::`, `FFiigguurree 1199..`, `경경고고`,
   and passages store it (trace, 2026-12-02 11:51: "WWaarrnniinngg::" and the plain text after it). PDFKit gives each copy
   half of one glyph's box (W at x 50.02, width 1.73, then W at 51.75, width 1.49). 6,468 such pairs in this PDF. No code
   collapses them. A search for "Warning" cannot match the doubled word. [measured]
4. **A source-only check that finds nothing supported is thrown away.** `sourceOnlyVerdict`
   (`RAGService+AnswerFinishing.swift:587-595`) turns an abstention into `.keep` unless the question is a status or value
   lookup; the verdict, its warnings and `source_only_abstained` are dropped, the gates (which never read it) run, and
   their average becomes `verified:92%`. The comment at `RAGService+AgenticQuery.swift:880` says the gates are skipped
   when the check ran; they are skipped only when it replaced the answer. [code_verified]

## Published practice (read 2026-12-03)

- Section scope: a heading stack by level, a heading at level L ends every open section at L or deeper; page furniture
  never becomes a heading; zones (front, body, annex, back matter) end sections (Docling `HierarchicalChunker`, last change
  2026-11-27; GROBID segmentation; Azure Document Intelligence roles `pageHeader`/`pageFooter`/`sectionHeading`, page of
  2026-10-19; Unstructured `chunk_by_title`). No parser treats a many-language manual as its own case.
- Unmapped glyphs: count U+FFFD and private-use characters per span; OCR the regions of bad spans, the whole page above
  about 10% bad (PyMuPDF 1.27.2, 2026-03-10, region OCR "for text containing illegible characters"; PyMuPDF4LLM `chars_bad`
  10%; Marker `detect_bad_ocr`). Vision's `regionOfInterest` takes a normalised rectangle, origin lower left.
- Doubled glyphs: pdfplumber `dedupe_chars` (0.5.24, 2020; `extra_attrs` 0.11.2, 2024-07-06) removes characters with the
  same text and position within a tolerance.
- Context headers: Anthropic Contextual Retrieval (2024-09-19) measured the gain of a prepended context in embeddings, BM25
  and reranking (failure rate down 35%, 49%, 67%). A wrong header pulls retrieval the wrong way, so a section path is
  prepended only when it is known to cover the passage.
- Unsupported answers: RAGAS faithfulness is a score; Vertex check grounding scores each sentence (threshold 0.6); AWS
  Bedrock grounding either blocks or only detects (0.7 suggested); Self-RAG drops "no support" segments. With a small model
  as the checker, which this app's Future Backlog row shows is sometimes wrong (42749a74…), the conservative rule is a
  second, different check before acting, and a label rather than a replacement when the two disagree.

## The fix

1. **Sections end where they end** (`DocumentProcessor+StructureChunks.swift`, `SemanticChunker+Structure.swift`,
   `DocumentProcessor+StructureText.swift`, `DocumentProcessor+TextExtraction.swift`).
   - One section tracker for both carriers. A section ends at the next heading, readable or not: an unreadable heading
     closes the open section and opens an unnamed one, never keeps the old name.
   - It also ends at an empty page, at a page in another script or language than the section's (NaturalLanguage's
     `NLLanguageRecognizer` on the page's body text), and at a page with no body text (a back cover).
   - Carried onto the next page only when that page has no heading of its own, the same language, and no empty page between.
   - A table takes a section title only from its own page's section; `titleMatchesTrustedPageText` stops passing a title
     on a page with no text.
2. **Read headings the text layer cannot** (`PageComplexityAnalyzer.swift`, `DocumentProcessor+StructuredParsing.swift`,
   `DocumentProcessor.swift`, `OCRConfiguration.swift`).
   - Count unmapped characters (U+FFFD, private use) per line over the whole page, not a 1,000-character prefix.
   - A page with any run of three or more sends that page to Vision. The reconciliation that already exists keeps the text
     layer's words wherever it agrees with Vision, so body text is unchanged and Vision fills the heading. Region-only OCR
     (PyMuPDF's form) is the faster version, built only if the measured import time asks for it.
   - The garbage filter removes unmapped runs and keeps the real letters beside them; no U+FFFD is ever stored.
   - Vision has no Greek or Hebrew OCR: on those pages the run is removed and the line kept.
3. **Collapse text drawn twice** (`DocumentProcessor+PDFText.swift` or the text-layer reader).
   - A run where every character is doubled, two or more tokens or one token of six or more characters, collapses to
     single characters ("WWaarrnniinngg::" to "Warning:", "FFiigguurree 1199.." to "Figure 19.").
   - PDFKit's character boxes confirm it (each copy about half a glyph wide), as pdfplumber's `dedupe_chars` uses position.
   - Real doubled letters are untouched: "bookkeeper", "Luettelonumero", "Partijcode", "1100", "AA" are not whole doubled
     runs. Unit tests hold a list of these.
4. **An answer the check finds unsupported is never labelled verified** (`RAGService+AnswerFinishing.swift`,
   `RAGService+AgenticQuery.swift`, `VerificationOutcome.swift`, `ResponseDetailsView.swift`).
   - When the source-only check finds 0 claims supported (and judged at least one, over 85% or more of the answer), the
     answer stays as written and is labelled not supported (`source_only_unsupported`), with the claims it could not
     find as warnings. Only the existing status and value lookups keep their replacement. No answer text is replaced by
     this change, which protects the right answers the Future Backlog row records.
   - **Changed while building (2026-12-03): no second, model-free check.** The plan had a number-and-phrase match against
     the cited passages decide between the gates' label and this one. In this very case it would have passed the wrong
     answer: every glossary passage's own label sentence reads "This document table from [the manual].pdf page 244
     describes …", so "244" is in the cited text. A label is all this changes, and a disagreement between checks is
     itself a reason not to say verified (the published rule: show the answer with a not-verified notice).
   - The "fidelity" percentage on the details card is retrieval similarity; it gets its real name.
   - The Self-RAG loop logs the research answer it set aside, so a "kept the long answer" decision can be judged next time
     (today's 32-character answer is in no log).
5. **Libraries already imported** keep the old labels until the file is imported again. His manual is re-imported on the
   phone as part of the device check. A prompt to re-process older imports is not part of this change.

## Found while measuring (2026-12-03, same approval)

Six questions on the manual, iOS 27 Simulator, Apple's on-device model, the build before these two changes against
9c50ff59 (`reach-{basem,fixm}.json`, not kept in the repository):

| Question | 9c50ff59 Standard | Fixed Standard | 9c50ff59 Deep Think | Fixed Deep Think |
|---|---|---|---|---|
| What page is cleaning on? (16) | no page | **page 16** | no page | pages 17 and 214, not 16 |
| The page after it (17) | 214, 241, 243, 245 | 241, 243, 245 | 244 | 241 |
| A temperature range (38 to 48 °C) | right | right | right | right |
| A named check | right | right | right | right |
| LOT symbol (batch code) | not found | batch code, then "do not state" | right | right |
| Clean before first use (yes) | right | right | right | right |

Two more general defects explain the wrong pages that were left:

6. **Deep Think and Maximum never see a passage's page.** They label evidence in the compact form, which drops it, so the
   only pages the model can name are those written into some passage's own text (a table or figure label, which here
   came from the Korean and Chinese booklets). The compact label now carries `p.N`.
7. **Empty pages are stored as figures.** 11 pages with no ink (measured: every pixel 255) were rendered for image
   analysis and stored as "A blank white rectangle"; page 98 was 9c50ff59's Standard answer on the phone. A single-colour
   image is now skipped before analysis, read inside a 1% margin: the pages are 269.972 points wide, so at 2x the image's
   last column is part-drawn grey, and the first build of the check, which read the whole image, skipped none.

**The final code, same six questions, same Simulator, 2026-12-03 15:16** (`reach-finm.json`): "What page is cleaning on?"
gets page 16 in Standard and pages 16 and 17 in Deep Think; the temperature range, the named check, LOT (Standard now lists
the batch code with no "do not state") and first use right in both. Page 17's question still gets 241 in both modes:
the right section in the Korean booklet and not the English one, and the next thing to look at.
The manual recorded on the final code: 1,179 passages, 0 U+FFFD, 0 doubled tokens, 0 empty-page figures (1,168, 953,
2,287 and 11 on 9c50ff59); page 16 labelled "Cleaning", page 244 unlabelled. A first run of these questions hung for two
hours inside Vision's layout analysis on page 128 while a full build ran beside it (swap at 10.4 GB); alone, the same
code imported the whole manual twice, in 11 and 12 minutes.

8. **A small passage has no page.** Found by the parsing recorder while the full sets ran (2026-12-03 23:36, `BenchmarkRuns/2026-12-03-manual-fix`): the table of contents of `2024-sportage.pdf` (page 6) became two passages with no page. `SemanticChunker.createSingleChunk`, used for any text under the chunker's minimum words, always set the page to nil; the section scope above cuts the paragraph buffer at every section end, so such small buffers became common. It now takes the page holding the text's first character (`startPage`), tested by `testASmallPassageKeepsItsPage`. The same recording on 9c50ff59 already had 10 passages with no page in that manual. The benchmark run was stopped and started again on the commit with this change, so every set measures the code that ships.

Left as found, not fixed here: Standard's LOT answer lists the batch code and then says "The excerpts do not state what
the LOT symbol means", the wording the named-value rule in Standard's prompt asks for (`RAGService+QueryAnswer.swift:462`)
written by the model beside the value it had found. Seen in one run and not in the final run: noted, not a 5.9 fix.

## How it is proved

- Unit tests for each rule: sections across an empty page, a language change, an unreadable heading, a back page; the
  unmapped-character count and the routing; the garbage filter keeping letters; the doubled-run collapse and the list of
  real doubles; the verdict and the second check.
- A small PDF built in the test (no third-party document is committed: the manual is the manufacturer's): two booklets in
  two languages, a heading in a font with no Unicode map, a bold line drawn twice, a glossary page after an empty page.
- Rule 6, every set, on the iOS 27 Simulator, one Simulator at a time, against 5.9's final code with the decision rules
  written first: the 515 page-image checks, the import and parsing recorders (differences read one by one; section paths
  are expected to change), the retrieval golden on one shared library, the 158 table questions in Standard and Deep Think,
  QASPER, and the 20-question test asked twice. About a day of Mac time.
- The manual itself, on this Mac's Simulator and then on his iPhone after re-import: "What page is cleaning on?" in
  Standard and Deep Think must name page 16 (printed 8) or the English section; page 244 must carry no section label; no
  stored passage holds U+FFFD or a doubled run.
- Not covered: Greek and Hebrew headings in such fonts (Vision cannot read them), and region-only OCR unless built.

## Files touched

All under `OpenIntelligence/Services/Document/**`, `OpenIntelligence/Services/RAG/Orchestration/RAGService+AnswerFinishing.swift`,
`RAGService+AgenticQuery.swift`, `AgenticOrchestrator+SelfRAG.swift` (one log line), `Core/Models/VerificationOutcome.swift`,
the details view, and their tests. No hard-boundary file. Docs in the same change: `Docs/INGESTION_PIPELINE.md`
(section scope row B6, §2 routing), `Docs/RETRIEVAL_PIPELINE.md:87` (the verdict policy), `CHANGELOG.md`, the codemap
slices `codemap.py affected` names, and the Notion rows.
