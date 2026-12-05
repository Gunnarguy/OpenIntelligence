# Current State

Updated: 2026-12-03 17:20 (the multi-language manual fix committed as ed0be306, not pushed, installed on his iPhone; build 514 at 9c50ff59 is still what is attached in App Store Connect and does not hold it)
Branch/worktree: `main`, primary checkout
Last verified commit: ed0be306

## Objective

**Ship 5.9 with the multi-language manual fix.** He said the fix is for 5.9 ("Proceed, implement, and no, this is for
5.9", 2026-12-03). It is committed on main as ed0be306 (`[ci skip]`, **not pushed**). Build 514 (9c50ff59), attached to
both 5.9 records, does not contain it. Shipping it needs his word on two things: push, and a new Xcode Cloud build
attached in place of 514 (the `v5.9.0` tag at 9c50ff59 would then be moved or replaced). Two standing objectives continue
after it: the same documents and question give the same, right answer (`Docs/ai/plans/consistent-answers.md`), and
releases that cost less to build than 5.8 did (`Docs/ai/RETRO_5.8.md`).

**The fix (ed0be306), plan and results in `Docs/ai/plans/multilingual-manual-import.md`.** His Stryker manual "Urology
Hardware.pdf" (246 pages, about 15 languages; the manufacturer's file, never commit it; copies in `/private/tmp/oi-ifu-q/fixtures/`
and `/private/tmp/oi-ifu/`) answered "What page is cleaning on?" with page 98 (empty) in Standard and 244 (symbols glossary)
in Deep Think on his phone. Right answer: PDF page 16 (printed 8), continuing on 17. Seven general causes fixed: headings
in a font with no Unicode map (U+FFFD) now read by Vision; bold drawn twice stored once (`TextLayerRepair.swift`); a
section title ends at the next heading, an empty page or a language change (`SectionScope.swift`); every evidence label
carries the page, `(file, p.N)`, in Deep Think and Maximum too (`SessionEvidencePlan.sourceReference`); empty pages not
stored as figures (`ImageUnderstandingService.isVisuallyBlank`, measured inside a 1% margin because a 269.972-point page's
last pixel column renders grey); a source-only check that supports no claim is labelled `source_only_unsupported`;
"fidelity" in the answer card renamed "passage match".

## Status

**Benchmarks done 2026-12-05 07:38: fc162189 passes every set** (`BenchmarkRuns/2026-12-03-manual-fix/SCORES.md`, ledger "The multi-language manual fix on every set"): ask twice 160 of 160 (9c50ff59's code 157), Standard tables 142 (136), Deep Think tables 135 (139, line 134), QASPER yes/no 55 (59, line 55), QASPER other 47 (49), page-image checks 445 (445), retrieval golden 330 of 330 on a shared library, unit suite one flaky timing test (fails on 9c50ff59 too). fc162189 = ed0be306 + `SemanticChunker.startPage` (a small passage kept no page; found by this run's parsing recorder) + the user notes and the store line in eight languages. His answers 2026-12-03: move the `v5.9.0` tag to the new build's commit ("Yes, move it"); the store What's New in all eight languages ("Yes, add it everywhere").

| | |
|---|---|
| Live on the App Store | 5.8, build 509 (8e148387, tag `v5.8.0`, GitHub Latest), the Mac since 2026-11-20, iPhone and iPad since 2026-11-21 |
| 5.9 | Build 514 from 9c50ff59 attached to both records, read back 2026-12-02: iOS and macOS PREPARE_FOR_SUBMISSION, release AFTER_APPROVAL. English and seven languages on both, read back equal 2026-12-01. Submit gate 0 FAIL, 1 WARN (the tag, now made), 153 PASS |
| Tag and release | `v5.9.0` at 9c50ff59 on origin; GitHub release "OpenIntelligence v5.9 (iOS & macOS)" is a **pre-release**, v5.8.0 stays Latest (the Latest release is the version that is live) |
| `Docs/SHIPPED_VERSION.json` | app_store 5.8, preparing 5.9, in_review empty: correct until he submits |
| His devices | iPhone 5.9 (1974.31714) = ed0be306, installed 2026-12-03 17:14 over Wi-Fi, not yet opened. Mac 5.9 (1962.021213) = 9c50ff59, installed 2026-12-02 12:15 (no manual fix) |

**5.9 against 5.8, every figure on the final code, iOS 27 Simulator, Apple's model, one run per build** [measured;
ledger entries "Ask twice on 5.9's final code", "Table questions on 5.9's final code", "Everything on 5.9's final code"].
Build 514 (9c50ff59) is the app code of 9dea14f0 plus What's New and version-history text; "final" is 9c50ff59, or d4636355
where the row says so (app code 9dea14f0, the same answer code):

| Test | 5.8 | 5.9 final | Read |
|---|---|---|---|
| 20 questions asked twice, Standard | 38 of 40 | 39 | d4636355 |
| Same, earlier turns kept | 36 | 40 | d4636355 |
| Same, Deep Think | 35 | 40 | d4636355 |
| Same, Maximum | 40 | 38 | d4636355 |
| 158 table questions, Standard | 135 | 136 | slices 0-1 today 69 of 80, 2-3 on 2026-12-01 67 of 78 |
| 158 table questions, Deep Think | 139 | 139 (about 137 by hand) | d4636355 |
| QASPER yes/no, 88 asks | 62 | 59 | 1 under the run's line of 60; the final's four runs 15, 14, 14, 16 against 5.8's 14 to 17: inside one build's spread (+2 / -3, p 1.00) |
| QASPER other 59 questions, 118 asks | 51 | 49 | 2 under the line of 51; e5c0a69a sends the same prompts and got 55, so one run moves by about 6 (+8 / -10 against 5.8, p 0.81) |
| Import page-image checks, 515 | 439 | 445, every stored passage identical to e5c0a69a (8 of 8 files) | passes |
| Retrieval golden, 330 searches | | 329 identical to 5.8 (one shared library) | passes: the one that differed returns 20 rows on a fresh library on both builds; it came from the shared library (`2026-12-02-golden-fresh`, 2026-12-03) |
| Same golden, the library imported twice | 94 of 330 identical | 298 of 330 identical | a 5.9 gain: import summaries are written the same way; the 32 left trace to 5 summaries that hit the 30-second timeout in one run |
| Import recorder 32, parsing recorder 13 | | identical to 5.8 | passes |
| Unit suite | | 1,963 run, 23 skipped, 0 failures | 9dea14f0 |

Not measured on 5.9: an iPhone, Private Cloud Compute (the Simulator cannot reach it), any question set beyond these.
The Deep Think table drop measured on b2d121fc in the 5.9 suite (131 against 139) is not on the final code; a
four-ask repeat of its 26 flipping questions on 09d8b464 found no regression (86 of 104 against 5.8's 78). Lesson kept in memory
(`measure-the-spread-before-chasing-a-drop`): run one build twice on a set before calling a drop a regression.

**Roadmap (Notion, v5.9, read 2026-12-02):** 12 rows. 1 Completed (Mac New Library and Delete Library). 11 In Progress,
each with a dated 2026-12-02 note: 9 wait only on his iPhone check (the 5.9 checklist,
https://claude.ai/artifact/G5EBhnCH3MfXeGmAdp9XDW), the store-languages row waits on the live listing, the dead-paths
row on the release. About 70 v5.8 rows stay open, most needing his phone (`BenchmarkRuns/2026-11-29-row-triage`).

## Active Constraints

- Submitting to Apple is his word each time. When 5.9 goes live: move `Docs/SHIPPED_VERSION.json` (app_store per
  platform, then both), date `## v5.9` in `Docs/USER_CHANGELOG.md` and `OpenIntelligence/Resources/VersionHistory.md`,
  make the v5.9.0 GitHub release Latest (not a pre-release) and rewrite its first line, and follow the `site-release`
  skill. No 5.9 release watcher exists (5.8's unloaded itself); set one up only at his word.
- No source edit under `OpenIntelligence/` without his `PROCEED: IMPLEMENT`. Build 514 is frozen: any copy change
  that the app shows (What's New, version history) now differs from what ships.
- Commits carry `[ci skip]` and no co-author line; push only at his word in the conversation.
- `.agents/skills/`, `.codex/config.toml`, `.codex/hooks.json`, `.codex/hooks/` are other agents' machine-local mirrors:
  neither committed nor deleted.
- No deleting command unattended (a permission prompt stalled a night on 2026-11-29).

## Working Set

| File | Why |
|---|---|
| `Docs/ai/plans/multilingual-manual-import.md` | The manual fix: causes, results tables, "Found while measuring", open items |
| `OpenIntelligence/Services/Document/Processing/SectionScope.swift`, `TextLayerRepair.swift` | New in ed0be306 |
| `OpenIntelligenceTests/Services/Document/Processing/MultilingualManualImportTests.swift` | 14 tests for the fix; one opt-in through `TEST_RUNNER_OI_BLANK_PDF` |
| `OpenIntelligence/Services/Document/Classification/ImageUnderstandingService.swift` | Empty-page filter before image description |
| `CHANGELOG.md` `## 5.9` | Every engineering change of 5.9, the manual fix included. `Docs/USER_CHANGELOG.md` and `WHATS_NEW.md` do NOT mention the fix yet |
| `BenchmarkRuns/LEDGER.md` | Every run since 5.8; the manual fix's measurements live in the plan and `/private/tmp/oi-ifu*`, not yet in a BenchmarkRuns folder |

## Verification

- ed0be306, iOS 27 Simulator, Apple's model, six questions on the manual (`/private/tmp/oi-ifu-q/reach-finm.json` against
  `reach-basem.json`): cleaning page 16 (Standard) and 16 and 17 (Deep Think), against no page on 9c50ff59; detergent
  temperature, protein check, LOT symbol and first use right in both modes; sterilization answers 241 (the Korean page),
  not 17 (2026-12-03).
- Manual recorded on ed0be306 against 9c50ff59 (`/private/tmp/oi-ifu/{base,fin2}`): U+FFFD stored 953 to 0, doubled
  tokens 2,287 to 0, empty-page figures 11 to 0, passages 1,168 to 1,179.
- 223 of 223 tests in 15 affected classes passed; `MultilingualManualImportTests` 14 of 14 after the margin change;
  `bash scripts/build_simulator_smoke.sh` -> BUILD SUCCEEDED, no warning that a from-scratch build of 9c50ff59 lacks
  (129 sites there) (2026-12-03).
- `python3 scripts/install_to_phone.py` -> "installed 5.9 (1974.31714) = ed0be306, not launched" (2026-12-03 17:14).
- NOT run on ed0be306: the full benchmark sets (rule 6). Everything below is on 9c50ff59.
- `gh release view v5.9.0` -> pre-release, tag v5.9.0; `git ls-remote --tags origin v5.9.0` -> 9c50ff59 (2026-12-02).
- App Store Connect read (2026-12-02): both 5.9 records PREPARE_FOR_SUBMISSION, AFTER_APPROVAL, build 514.
- `python3 scripts/evidence_reach.py answers /private/tmp/oi-tc-tables .../run-58.json .../run-59.json .../run-fin.json`
  -> run-fin 139 of 158, 0 errors, median 178 s, +3 / -3 against 5.8 (2026-12-02 04:4x).
- Unit suite on 9dea14f0: 1,963 run, 23 skipped, 0 failures; `WhatsNewCoverageTests` and `VersionHistoryTests` on
  9c50ff59: 7 tests, 0 failures (2026-12-01).

## Blockers / Unknowns

- Decided: ed0be306 ships in 5.9 (Exact Next Action 2). Nothing pushed or built in the cloud yet.
- Open from the fix: "What page are the sterilization instructions on?" answers 241 (Korean) not 17. Page 17's list items
  carry no section because `SemanticChunker`'s heading carrier is separate from `SectionScope`; verify by reading the
  stored passages of page 17 in `/private/tmp/oi-ifu/fin2`.
- One six-question run hung 2 hours in Vision layout analysis on page 128 while a full build ran beside it (swap 10.4 GB);
  rerun alone it finished in 27 minutes. Environmental, not proven a defect.
- Notion row 42b49a74d54f81c09aadea6ece199a89 (v5.9, In Progress) closes when his iPhone, after re-import, names page 16
  in both modes AND every benchmark set is re-measured on ed0be306 with no loss beyond one build's spread.
- The repository was out of iCloud sync on 2026-12-01 (144,448 files, 0 evicted); what removed the mark before is not
  known. Check `xattr -l . | grep ignore` first when reads stall.
- Phone, seen 2026-12-01 by mirroring: a Deep Think answer left in the background was ended by iOS after about 35 s
  ("Task failed", no crash report) and resumed by itself on reopening (`answer.resumed`).
- `codemap.py check` reports broken and moved citations from the 5.8 file split (session brief).

## Known and not fixed in the app (carried from 2026-11-19)

- Identical files under two names import as one ("Already imported"); the queue card said "Paused after app restart"
  though the app had not restarted.
- Mac: Services Ask fills the other window's field with two windows open; Finder Add on an iCloud file not downloaded
  shows nothing for about 2 minutes.
- Fixed since: `scripts/score_answer_eval.py` failing a right refusal that later lists a dollar amount (a67ae343, item 8).
- Held for after 5.8 (Future Backlog, patches in `BenchmarkRuns/2026-11-18-held-after-5.8/`): Standard's planner model
  call (2.5 to 12 s before every question), and the case-insensitive Code/Standard spec patterns.
- Search setup after an install took 55 to 99 s (embedding) and 87 to 131 s (reranker) on the iPhone at thermal state
  serious. Main-thread stalls on Chat during rebuilds (worst 1,658 ms); the fix 641c7aa9 is not yet seen on the phone.
- The app never says the phone's storage is full (Future Backlog 41b49a74d54f81eebbc3fbbee08a878d).
- Open UI asks with no answer: the Standard picker's capsule on the Mac, the colour and icon pickers, repeated
  plan-card bullets. `AtlasLabeling.titleCase` writes "Ipad & Iphone".
- Not yet seen on the phone: bcb9f12e (an answer left mid-way finishing with full evidence), 0a2e346a (Siri Ask with a
  rate limit).

- Found 2026-12-01, on the board, not fixed: a deleted library leaves its vocabulary file and transcript; opening a file
  from Finder opens a new window each time; a drag from the chat's left 16 points does not scroll; Quotes only lists a
  model-written summary as the documents' own words; an import failed once when the embedder's tokenizer loaded slowly.
- `SourceOnlyAnswerService` replaces some right Deep Think answers with a wrong sentence, in 5.8 too: Future Backlog
  (42749a74d54f81d58078e8a700d28819), left for later at his word.
- Deep Think opens some "No. (%)" table cells with the percentage alone: 3 of the final run's losses to 5.8. Of the 8
  "count (percent)" cells, 5.8 gave the count on 7 and the final code on 6: the Cancer cell "109 (3.6)" lost it, and
  "280 (9.3)" is missed whole by both.

## Exact Next Action

1. **His:** open the app on his iPhone (build 1974.31714), re-import "Urology Hardware.pdf", ask "What page is cleaning
   on?" in Standard and Deep Think; page 16 in both is the device check for the Notion row above.
2. **Decided 2026-12-03, his words "Yes, new build":** ed0be306 ships in 5.9 in place of build 514. That answer was to
   "If yes, I run the full benchmarks on it, then push and attach a new build in place of 514", so it covers the benchmark
   re-run, pushing main, starting an Xcode Cloud build and attaching it to both 5.9 records. Order: write the decision
   rules first in a new `BenchmarkRuns/2026-12-03-manual-fix/README.md`; re-run every set `BenchmarkRuns/2026-12-02-59-final/`
   ran (its README and `handover4.sh` give the commands) on ed0be306, comparing with that folder's 9c50ff59 results;
   add the fix to `Docs/USER_CHANGELOG.md` `## v5.9` and `WHATS_NEW.md`; a ledger entry; then push without `[ci skip]`,
   attach the new build, read both records back. Moving the `v5.9.0` tag on origin is not covered: ask him. Submitting
   stays his.
3. **When he says he submitted:** read both records back (WAITING_FOR_REVIEW), record `in_review` in
   `Docs/SHIPPED_VERSION.json`, and ask whether he wants a release watcher like 5.8's. When live: the go-live steps
   under Active Constraints.
