<p align="center">
   <img src=".github/assets/openintelligence-app-icon.png" alt="OpenIntelligence app icon" width="132" height="132">
</p>

<h1 align="center">OpenIntelligence</h1>

<p align="center">
   <strong>Ask your own documents anything. Answers cite the passages they came from, and your documents leave your device for an answer only if you allow it.</strong>
</p>

<p align="center">
   <a href="https://apps.apple.com/app/apple-store/id6756559175?pt=127101782&ct=GitHub_Repo&mt=8"><img alt="Download OpenIntelligence on the App Store" src="https://img.shields.io/badge/App%20Store-Download-0D96F6?style=for-the-badge&logo=appstore&logoColor=white"></a>
   <a href="Docs/HOW_IT_WORKS.md"><img alt="Read how OpenIntelligence works" src="https://img.shields.io/badge/How%20it%20works-Read-6E56CF?style=for-the-badge"></a>
   <a href="Docs/OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md"><img alt="Read the OpenIntelligence architecture guide" src="https://img.shields.io/badge/Architecture-Read-111827?style=for-the-badge"></a>
   <a href="https://gunzino.notion.site/OpenIntelligence-Public-Roadmap-e4446012bb8940e6b78a745aee688075"><img alt="View the OpenIntelligence public roadmap" src="https://img.shields.io/badge/Public-Roadmap-FF6B6B?style=for-the-badge&logo=notion&logoColor=white"></a>
</p>

<p align="center">
   <img alt="Version 5.9 on the App Store" src="https://img.shields.io/badge/version-5.9-2EA043">
   <img alt="iPhone, iPad and Mac" src="https://img.shields.io/badge/platforms-iPhone%20%C2%B7%20iPad%20%C2%B7%20Mac-555555">
   <img alt="Works offline" src="https://img.shields.io/badge/offline-yes-2EA043">
   <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-555555">
</p>

---

OpenIntelligence is a research librarian for the documents you own.  You import PDFs, Office files, scans, code,
recordings or plain text, and it reads them, organizes them into a searchable library and answers questions about
them, with citations to the passages each answer came from.  When your documents don't hold the answer, it's built
to say so instead of guessing, and [What it doesn't do well yet](#what-it-doesnt-do-well-yet) says how often it still
guesses.

Everything that makes it work runs on your iPhone, iPad or Mac: reading the files, indexing them, searching them,
ranking what it found and checking the answer.  It works in airplane mode.  Apple's on-device model writes the
answer, and on iOS, iPadOS and macOS 27 you can let Apple's Private Cloud Compute write it instead: for every answer
from your documents (the PCC route), or only when the evidence is too big for the device or a Deep Think or Maximum answer draws on
several documents (Hybrid).  The app asks you first unless you've set it to allow without asking, and Show Details
says how much would be sent and why.  There's no account, no server of mine, and no third-party AI service writes or checks an answer.

I built it because most document AI makes you upload your files first, and when those files are medical, legal,
financial or just yours, that's the whole problem.  It's a free download with paid plans, made by one person, and
the code is public under MIT so anyone can check what it does.

<p align="center">
  <img src=".github/assets/screenshots/openintelligence-iphone-answer.png" alt="An answer about a lease's notice period, with a fact check of three verified claims, each linked to its page" width="24%">
  <img src=".github/assets/screenshots/openintelligence-iphone-no-guessing.png" alt="Asked whether pets are allowed, the app says neither document mentions pets and lists the gap" width="24%">
  <img src=".github/assets/screenshots/openintelligence-iphone-sources.png" alt="Response details: a verified answer, its on-device route and the source passages with page numbers and scores" width="24%">
  <img src=".github/assets/screenshots/openintelligence-iphone-consent.png" alt="The Private Cloud Compute prompt, asking before anything leaves the device" width="24%">
</p>

<p align="center">
  <img src=".github/assets/screenshots/openintelligence-mac-answer.png" alt="OpenIntelligence on a Mac: a cited answer with its fact check" width="80%">
</p>

<p align="center"><sub>The App Store screenshots, with their headlines cropped off. They're made from 5.8 captures with one card enlarged over each screen.</sub></p>

## Contents

- [At a glance](#at-a-glance)
- [The three quality modes](#the-three-quality-modes)
- [What 5.9 measured, mode by mode](#what-59-measured-mode-by-mode)
- [What 5.8 measured](#what-58-measured)
- [How long things take](#how-long-things-take)
- [What it reads](#what-it-reads)
- [How an answer is built](#how-an-answer-is-built)
- [Where your files go](#where-your-files-go)
- [What it doesn't do well yet](#what-it-doesnt-do-well-yet)
- [How the claims here are checked](#how-the-claims-here-are-checked)
- [Plans](#plans)
- [For developers](#for-developers)

## At a glance

| | |
| :-- | :-- |
| **Current version** | 5.9, live on iPhone and iPad since December 16, 2026 and on the Mac since December 17, 2026 (build 519). [What changed](Docs/USER_CHANGELOG.md) |
| **Runs on** | A device that can run Apple Intelligence, such as an iPhone 15 Pro or later or an M1-or-later iPad or Mac, on iOS, iPadOS or macOS 26 or later. Private Cloud Compute needs 27. |
| **Writes answers with** | Apple's Foundation Models: the on-device model, or Private Cloud Compute when you approve it. The app reads which on-device model it has, and it can't pick one. |
| **Searches with** | IBM's [Granite embedding small English R2](https://huggingface.co/ibm-granite/granite-embedding-small-english-r2) for meaning and SQLite FTS5 (BM25) for exact words, then IBM's [Granite reranker English R2](https://huggingface.co/ibm-granite/granite-embedding-reranker-english-r2). Both are Apache 2.0 and run on the device through Core ML. They replaced MiniLM (the embedder) and TinyBERT (the reranker) in 5.8, because both were trained on MS MARCO, whose terms are for non-commercial research. |
| **Network** | Used to fetch a file or web page you import that isn't on the device, to sync iCloud Drive libraries, for prices, purchases and the app's own rating on the plan screen, to load a language's word classes for the Atlas, to download Apple's speech model the first time you dictate, for Apple's own Illustrate and Translate sheets, and for Private Cloud Compute if you allow it. Import, search and on-device answers work with no connection. |
| **Answer modes** | Standard, Deep Think and Maximum, [below](#the-three-quality-modes). |
| **Routes** | On-Device (a question you type in Chat is answered on the device), PCC (asks Private Cloud Compute, and falls back to the device), Hybrid (decides per question from what was found). |
| **Libraries** | Separate libraries, each with its own index, stored Local Only or in iCloud Drive (paid plans), with saved conversations per library. |
| **Apple surfaces** | Siri and Shortcuts actions, Spotlight, Visual Intelligence, a Share extension, Handoff, and on the Mac a menu bar item, Services menu entries and keyboard shortcuts. |
| **License** | MIT. Third-party models and code: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). |

## The three quality modes

You pick a mode per question.  The quoted descriptions are the ones the app shows.

| Mode | What it does | Good for | Free plan |
|---|---|---|---|
| **Standard** | "Usually one answer, checked by up to nine gates, searching more when the first search is thin." It usually starts from at least 30 candidate passages, re-ranks them and writes one answer. If its checks fail, it refuses when its confidence is low, and otherwise shows the answer labeled Unverified. For a lookup, the source check can replace the answer. | Lookups: a date, a clause, a value, a definition | Unlimited |
| **Deep Think** | "Up to 5 searches first, then more as needed, and after a strong or good search a chain of up to 8 reasoning sessions." It searches with several rewordings of the question, reasons over the results in steps, and writes from the passages those steps cited, opening with the answer. A numeric lookup with a clear source match is answered from that passage directly. | Questions that need several passages or documents | Unlimited |
| **Maximum** | "After its strongest searches, a wider one and up to 50 reasoning sessions, until its findings settle." When its first search is graded excellent, its final step reads the top source passages beside its notes. When it's only graded good, that step writes from the notes. | Questions across a whole library | 3 a day |

Deep Think and Maximum never refuse an answer on Standard's gates.  Their source-only check runs after the answer is
written, and it can still replace an answer.  When it keeps the answer, the gates run once and only set the label.  From
5.9, when the source-only check finds none of an answer's claims supported, it keeps the answer and labels it
**Unverified**.

## What 5.9 measured, mode by mode

Each table compares 5.8 with 5.9 on the same questions, run in the iOS 27 Simulator on my M3 Pro Mac with Apple's
on-device model, through the app's own pipeline.  The Simulator uses the Mac's model, so these aren't iPhone runs.

There are two 5.9 columns because the sets were run twice in 5.9's cycle.  **Build 514's code** is what the App
Store text quotes.  **Build 515's code** added the fix for manuals printed in many languages, and every set was run
again on it.  Build 519, the one that shipped, adds the Mac window fix, the crash report email, the iPad import
changes and search starting on the reranker's CPU form at launch.  Those aren't expected to change answers (the CPU
form ranked 30 question and passage pairs in the same order as the Neural Engine form on a Mac), but the sets weren't
run a third time.

### Everyday questions, each asked twice

20 questions over a small library of synthetic test documents: 8 facts, 5 exact values, 5 that need more than one
document, and 2 whose answer isn't in any document, where the right answer is to say so.  Each question is asked
twice, so 40 answers per row, scored by rule against the reference.

| Mode | 5.8 | 5.9, build 514's code | 5.9, build 515's code |
|---|---|---|---|
| Standard | 95% (38 of 40) | 98% (39 of 40) | **100% (40 of 40)** |
| Standard, after an earlier chat about other documents | 90% (36 of 40) | 100% (40 of 40) | **100% (40 of 40)** |
| Deep Think | 88% (35 of 40) | 100% (40 of 40) | **100% (40 of 40)** |
| Maximum | 100% (40 of 40) | 95% (38 of 40) | **100% (40 of 40)** |

The second row is the defect 5.9 was mostly about.  In Ask About a Document, and in a Siri or Shortcuts question
about a document, an earlier answer in the chat could leak into the next one, and it can't now.  A question in Chat
still reads the conversation, so a follow-up keeps working.

### Table values from research papers

158 questions, each asking for one value from a table in one of 7 research papers (cells like "109 (3.6)" or
"3.2±0.2").

| Mode | 5.8 | 5.9, build 514's code | 5.9, build 515's code |
|---|---|---|---|
| Standard | 85% (135 of 158) | 86% (136 of 158) | **90% (142 of 158)** |
| Deep Think | 88% (139 of 158) | 88% (139 of 158) | **85% (135 of 158)** |

Deep Think's 135 on build 515's code is 5 lost and 1 gained against 139, and four of the five losses are among the 26
questions known to flip between runs of the same build.  Read by hand, several of Deep Think's misses give the
percentage of a "count (percent)" cell without the count.

### Questions about research papers (QASPER)

81 questions from [QASPER](https://allenai.org/data/qasper), a public set of questions about NLP papers, asked with 3
and with 10 papers in the library.  It's the hardest set here, and it's where the app is weakest.

| Set | 5.8 | 5.9, build 514's code | 5.9, build 515's code |
|---|---|---|---|
| 22 yes/no questions, 88 answers (two runs) | 70% (62 of 88) | 67% (59 of 88) | 63% (55 of 88) |
| 59 other questions, 118 answers | 43% (51 of 118) | 42% (49 of 118) | 40% (47 of 118) |

These drops are inside the spread of a single build.  Two builds that send the model the same prompts scored 55 and
49 on the second row, and on the yes/no questions 5.8's own runs ranged from 14 to 17 of 22.  So I can't say 5.9 is
worse here, and I can't say it isn't.  Settling it takes both builds run back to back several times, which I haven't
done yet.

### Import fidelity

What a document looks like after import matters more than anything after it, because a lost table cell or number
can't be recovered later.  These checks compare what was stored with the page image, on 8 research papers.

| Check | 5.8 | 5.9 |
|---|---|---|
| All page-image checks (text, tables, numbers) | 85% (439 of 515) | **86% (445 of 515)** |
| Table checks | 75% (131 of 174) | **79% (137 of 174)** |

And one real document: a 246-page manual with the same instructions in about 15 languages, asked "What page is
cleaning on?".  Before the fix, on build 514's code, Standard named page 98, which is empty, and Deep Think page 244,
the symbols page at the back, on my iPhone, and in the Simulator neither mode named a page.  On build 515's code in
the Simulator, on the fix itself, Standard named page 16, the English cleaning section, and Deep Think pages 16 and
17.  Build 515's code carries that fix plus one more page change, and I haven't asked the question again on it or on
my iPhone yet, and documents imported before 5.9 keep their old reading until you import them again.

### Search stays the same, and imports repeat

| Check | Result |
|---|---|
| 330 recorded searches, build 514's code against 5.8 on the same library | 329 identical (the one difference was the test reusing a library two stopped runs had left, not the code) |
| Build 514's search over build 515's import of the same files | 330 identical |
| Two fresh imports, one per build, the same 330 searches | 291 identical, and 34 of the 39 differences come from the one manual whose passages the fix changed |
| The same library imported twice, searches that return identical results | 94 of 330 on 5.8, **298 of 330 on 5.9** (build 514's code) |

The last row is because 5.9 writes the same summary for the same file whenever the model answers within 30 seconds,
where 5.8 wrote a different one on each import, and the summaries are searched too.  In that run 5 of 60 summaries
timed out and fell back to an extractive one, which accounts for most of the 32 searches that still differed.

How to read all of this: one 20-question set is small, and almost every row is one run per build.  A gap of one or
two questions is inside what a single build moves between runs.  Every run is in [`BenchmarkRuns/LEDGER.md`](BenchmarkRuns/LEDGER.md), with its rule when one was written before it started, and
what it did and didn't settle.

## What 5.8 measured

5.8 was the bigger release: new search models, a new reranker, Deep Think and Maximum reading the source passages,
and a redesigned Mac app.  Same Simulator setup unless a Mac is named, one run per arm.

### Against 5.7

| The 20 everyday questions, the 17 scored the same way in both | 5.7 | 5.8 |
|---|---|---|
| Standard | 9 of 17 | **15 of 17** |
| Deep Think | 11 of 17 | **14 of 17** |
| Maximum | 9 of 17 | **14 of 17** |

### Inside 5.8's development, before and after each change

These compare 5.8's own code just before a change with the same code after it.

| Change | Before | After |
|---|---|---|
| Granite embedder replaces MiniLM: the right document in the top five, Standard (19 questions, the commit before the swap against the swap) | 10 of 19 | **15 of 19** |
| Granite reranker replaces TinyBERT: the passage holding the answer in the top five (246 research-paper questions, on a Mac) | 103 (42%) | **119 (48%)** |
| A new passage finder: passages highlighted over at least 60% of their text (10,029 passages in 44 PDFs, on a Mac) | 58% | **89%** |
| The November 8 import work: page-image checks on the 8 test papers | 344 of 515 | **439 of 515** |
| Deep Think's final step reads the whole window instead of stopping at 3,200 tokens (53 table questions) | 47 right | **49 right** |
| Deep Think opens with the answer (53 table questions) | 45 right, median 82 s | 46 right, **median 68 s** (a tie on accuracy, faster) |
| Maximum reads the source passages in its final step, with the answer first (30 table questions) | 8 right, median 117 s | **25 right, median 79 s** |

The embedder row is the best of four search measurements: on 92 Deep Think questions the top five went from 51% to
61%, and on 36 Maximum questions the top result went from 47% to 44%.

## How long things take

Times depend on the device, the library and the question, so each row says where and when it was measured.

| What | Time | Where it was measured |
|---|---|---|
| Writing speed, on-device model | about 27 tokens a second | iPhone with A18 Pro, a development build, July 30, 2026 (before iOS 27.2.1 changed the window) |
| Writing speed, Private Cloud Compute | about 86 tokens a second | same iPhone and day |
| Time to the first word | 2.2 to 3.2 s on the device, 2.2 to 2.5 s on Private Cloud Compute | same iPhone and day |
| Reranker ready after launch | its CPU form loaded in 2.0 and 2.7 s, and ranks about four times slower until the Neural Engine form takes over | M3 Pro Mac, 5.9. The app starts loading it 4 s after launch. Not timed on an iPhone |
| A Deep Think question on an 8,410-passage library | 236 and 271 s, two runs | iPhone 16 Pro Max, a 5.8 development build, before Deep Think opened with the answer (November 4, 2026) |
| A Deep Think table question | median 178 s | iOS 27 Simulator on an M3 Pro Mac, build 514's code, two runs at once and a reranker score cache on, so not a user's time |
| A Maximum table question | median 79 s | iOS 27 Simulator on an M3 Pro Mac, 5.8 development code |

Standard hasn't been timed on its own in 5.9.  It's usually one search and one answer, so it's the quick mode.  Deep Think and
Maximum are slow on purpose: accuracy comes first here, and a change only goes in to make them faster when the
answers stay as accurate, as complete and as well cited.

## What it reads

| | |
| :-- | :-- |
| **Documents** | PDFs, with their tables and the captions and text of their figures (a chart or picture itself is only read on a page with no text), Word, Excel and PowerPoint, plain text, Markdown and CSV, JSON and JSON Lines (as records), and source code |
| **Scans and images** | Vision reads scanned pages, photos and pages whose text layer is unreliable, tables included |
| **Audio and video** | Transcribed on the device |
| **Pages, Numbers, Keynote** | Export to PDF first |
| **Big files** | A PDF over 10 MB imports in batches of 15 pages with a checkpoint per page, so it survives memory pressure and restarts. Text, Markdown and JSON Lines over 8 MB import in pieces of about 2 MB, and an 88.5 MB JSON Lines file finished on an iPhone 16 Pro Max as 144,247 passages (October 10, 2026). Any other file that would need more than 50,000 passages is refused with a message |
| **Watched folders** | On Pro and Lifetime a library can watch a folder: new files import by themselves and a changed file replaces the version it imported. Your originals are never changed |

A citation opens the document with its passage highlighted and says whether the words were found exactly.  For Word,
Excel and similar files that's the text the app read, not the original page.  In 5.8's measurement, 89% of 10,029
passages in 44 PDFs, on a Mac, were highlighted over at least 60% of their text, and scanned pages weren't measured.

The app also shows its work as it goes.  A live pipeline view names each stage of an import as it runs, and every
figure on screen defines itself where it sits, in a plain register and a technical one: tapping `38 TOPS` says what
the number is, and that it's a per-chip rating rather than a measurement.

## How an answer is built

```
Import    →  extract (text layer, or Vision) → chunk → embed → index (vectors + full text)

Question  →  hybrid search (meaning + exact words) → fuse → re-rank → diversify
          →  expand to parent sections → pack the evidence → answer → verify
```

Vector search and BM25 keyword search run side by side, merge through Reciprocal Rank Fusion, and are re-ranked by
the cross-encoder.  MMR then keeps the evidence varied, so the model doesn't get five phrasings of one paragraph.  The
answer streams in as it's written, and the checks then compare the finished answer with the retrieved text.  The full
walk-through of both pipelines, plain and technical side by side, is
[How OpenIntelligence Works](Docs/HOW_IT_WORKS.md).

## Where your files go

- **On-Device** plans and writes the answer to a question you type in Chat on the device.  Go Deeper, and questions
  asked with Siri or Shortcuts, follow the Private Cloud Compute permission instead.
- **PCC** asks for Private Cloud Compute and falls back to the device when entitlement, availability, quota, network
  or your consent blocks it.
- **Hybrid** decides per question from the evidence it actually found.
- The app asks once the passages for your question are chosen, never at launch.  You can allow once, always, or deny,
  and Show Details says how much would be sent and why.
- Search, ranking and checking stay on the device whichever model writes the answer.
- A Standard answer carries a badge saying where it ran, taken from the run itself and not from the setting.  In 5.9
  a Deep Think or Maximum answer shows one only with On-Device picked.
- No third-party AI provider writes or checks an answer, and there's no server of mine.

The rules and their code are in [Privacy and Routing](Docs/PRIVACY_AND_ROUTING.md).

## What it doesn't do well yet

- **Open questions about research papers.** About 40% on QASPER's questions that aren't yes/no.  Short factual
  lookups and table values are much stronger than open-ended questions about dense papers.
- **Saying "not in your documents" every time.** On QASPER, Standard made up an answer to 4 of 83 questions with 3
  papers in the library and 5 of 83 with 10, on 5.9's development code (5.8: 4 and 4).  On QASPER's two questions
  that have no answer in the papers, 4 to 6 of 8 answers gave one anyway, on both 5.8 and 5.9.
- **Deep Think on "count (percent)" table cells.** It sometimes gives the percentage without the count.
- **The source-only check.** On some Deep Think lookups it can replace a right answer with a wrong sentence.  It did
  in 5.8 too, and it's on the backlog.
- **Manuals in many languages.** The page fix in 5.9 works for the section measured, and a question about another
  section can still land on that section in another language.
- **Summaries under load.** An import summary that takes more than 30 seconds falls back to an extractive one, so two
  imports of the same file can still differ.
- **Right after an install.** In 5.8, getting search ready took 55 to 99 s for the embedder and 87 to 131 s for the
  reranker on my iPhone when it was hot (5.9 starts the reranker's faster CPU form first), and an import started before the embedder had loaded failed in a test run.
- **In the background.** iOS ended a Deep Think answer left in the background after about 35 seconds, and it picked
  up again when the app was reopened.
- **Duplicates.** Identical files under two names import as one ("Already imported").
- **Full storage.** The app doesn't tell you when the device runs out of space.
- **Languages.** The search models are English models, so documents in other languages search less well.  Vision's
  text recognition doesn't read Greek or Hebrew.
- **What hasn't been measured.** 5.9's answer sets ran in the Simulator, not on an iPhone.  Build 519 hasn't been run
  on a device.  Its app code is the same as the copy that's been on my iPhone since December 10.  The iPad import fix hasn't
  been tried on an 8 GB iPad.  Private Cloud Compute wasn't measured on 5.9, and its edge cases (quota running out,
  the network changing mid-answer, consent from the background) aren't verified.
- **Not for decisions that need certainty.** It isn't validated for clinical, legal, financial or safety-critical
  use.  Citations show where an answer came from, and they aren't proof that it's complete.

The full list is in [Limitations](Docs/LIMITATIONS.md) and [Hard Limits](Docs/Engineering/HARD_LIMITS.md).

## How the claims here are checked

- **Every measured figure on this page traces to a run or a dated measurement.**
  [`BenchmarkRuns/LEDGER.md`](BenchmarkRuns/LEDGER.md) has one entry per run: the commit, the rule set before it
  ran, and what it settled and didn't.  The writing-speed figures are in
  [Hard Limits](Docs/Engineering/HARD_LIMITS.md).  The App Store text's figures are tied to their evidence in
  [`Docs/ai/CLAIMS.json`](Docs/ai/CLAIMS.json), and a check refuses a release whose copy has a number with no
  evidence behind it.  Plan limits come from the code.
- **Recorders pin exact behavior.**  `StandardPipelineGoldenTests` (35 Standard asks answered by a stand-in model:
  every passage, score bit pattern and prompt), `ImportGoldenTests` (every passage, vector and index row of a fresh
  import), `StructuredParsingGoldenTests` (the PDF parser's output and checkpoints) and
  `DeepThinkRetrievalGoldenTests` (760 searches across window sizes, 330 at the device's window).  By default each
  records twice per run and fails if the two passes differ.
- **Moved code is checked for the same results.**  In November 2026 the three largest functions (about 8,900 lines) were
  cut into about 120 named steps and recorded identically before and after.  The record is in the
  [Atlas, section 22](Docs/OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md).
- **The release build is checked.**  Every archive is checked with `nm -u` for Private Cloud Compute symbols, so a
  release can't go out with that code missing, or with it there by mistake.
- **The unit suite** ran 1,979 tests on build 515's code, with one failure: a timing test that also fails on the
  earlier code.  The tests added in builds 516 to 519 weren't all run.

## Plans

Every plan runs the same models and the same three modes.  The differences are how much you can keep.

| | Free | Pro (monthly or yearly) | Lifetime (one payment) |
|---|---|---|---|
| Documents | 5 | 1,000 | Unlimited |
| Libraries | 1 | 10 | 20 |
| Conversations per library | 5 | 20 | Unlimited |
| Maximum | 3 a day | No cap | No cap |
| Watched folders, iCloud Drive libraries | | Yes | Yes |

Prices are on the [App Store listing](https://apps.apple.com/app/apple-store/id6756559175?pt=127101782&ct=GitHub_Repo&mt=8).

## For developers

### Building

Releases are built by Xcode Cloud with Xcode 27 (Swift 6.4), and the deployment target is iOS 26.0.  With an older
SDK the iOS and macOS 27 paths, native Private Cloud Compute among them, compile out.  Usable Neural Engine
throughput needs Apple silicon (M1 or later, A17 Pro or later).

```bash
./scripts/build_simulator_smoke.sh
```

```bash
./scripts/check_icloud_conflicts.sh
```

Build with a `-derivedDataPath` outside the repository, because the maintainer's copy lives in iCloud Drive.  Tests,
benchmarks and the release procedure are in the [runbook](Docs/ai/RUNBOOK.md).

### Codebase map

| Module | Core files | Responsibility |
| :--- | :--- | :--- |
| **Ingestion** | `DocumentProcessor.swift`, `LayoutAwareExtractor.swift` | Extraction, Vision OCR, structure recovery |
| **Chunking** | `SemanticChunker.swift`, `ContentTaggingService.swift` | Section-aware chunking, entities, metadata |
| **Indexing** | `SQLiteFullTextService.swift`, `BNNSVectorDatabase.swift` | SQLite FTS5 and BNNS vector storage |
| **Retrieval** | `HybridSearchService.swift`, `ContextPackingService.swift` | Hybrid merge, parent sections, token packing |
| **Orchestration** | `RAGService.swift` and its `RAGService+*.swift` files, `RAGEngine.swift`, `AgenticOrchestrator.swift` | The pipelines, re-ranking, MMR, Deep Think and Maximum |
| **Foundation Models** | `LLMService.swift`, `FoundationModelRoutePolicy.swift` | On-device execution, Private Cloud Compute, routing receipts |
| **Citations** | `PassageFinder.swift` | Finding a cited passage in its document to highlight it |
| **Evidence Threads** | `EvidenceThread.swift`, `EvidenceThreadStore.swift` | Conversations and their verification state |
| **Storage and Sync** | `SettingsStore.swift`, `WorkspaceSyncService.swift` | Plans and limits, iCloud workspace sync |
| **Interface** | `ChatScreen.swift`, `DocumentLibraryView.swift` | Chat and library |
| **Vocabulary** | `Glossary.swift`, `GlossaryViews.swift` | One definition per term in two registers, attached in place |
| **Shortcuts** | `RAGAppIntents.swift`, `SearchPassagesIntent.swift`, `AddToLibraryIntent.swift`, `LibraryIntents.swift`, `OpenItemIntents.swift`, `ScreenAwarenessIntents.swift`, `VisualIntelligenceIntents.swift` | Siri and App Intents |

The [file map](Docs/ai/FILE_MAP.md) says which file of a split type holds what, and the
[codemap](Docs/ai/codemap/INDEX.md) names the code to read first for each feature.

### Documentation

- **Start here:** [How OpenIntelligence Works](Docs/HOW_IT_WORKS.md).
- **Everything else:** the [documentation map](Docs/README.md).
- **History:** the [engineering changelog](CHANGELOG.md), [what's new for users](Docs/USER_CHANGELOG.md), the
  [public roadmap](https://gunzino.notion.site/OpenIntelligence-Public-Roadmap-e4446012bb8940e6b78a745aee688075).

## License

MIT.  See [LICENSE](LICENSE).
