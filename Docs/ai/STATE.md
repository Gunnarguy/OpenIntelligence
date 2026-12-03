# Current State

Updated: 2026-12-03 08:40 (5.9 tagged v5.9.0, staged with build 514, waiting for his Submit; every 5.9 figure measured on the final code; the retrieval golden's open search closed; final build on his iPhone and Mac)
Branch/worktree: `main`, primary checkout
Last verified commit: 9c50ff59 (build 514, tag `v5.9.0`); docs since then only

## Objective

**Ship 5.9.** The code is final and measured. What is left is his: Submit in App Store Connect, and optionally his phone
pass first. Two standing objectives continue after it: the same documents and question give the same, right answer
(owner, 2026-11-20; plan `Docs/ai/plans/consistent-answers.md`), and releases that cost less to build than 5.8 did
(`Docs/ai/RETRO_5.8.md`, nine of ten fixes built, the tenth, smaller releases, is his call).

## Status

| | |
|---|---|
| Live on the App Store | 5.8, build 509 (8e148387, tag `v5.8.0`, GitHub Latest), the Mac since 2026-11-20, iPhone and iPad since 2026-11-21 |
| 5.9 | Build 514 from 9c50ff59 attached to both records, read back 2026-12-02: iOS and macOS PREPARE_FOR_SUBMISSION, release AFTER_APPROVAL. English and seven languages on both, read back equal 2026-12-01. Submit gate 0 FAIL, 1 WARN (the tag, now made), 153 PASS |
| Tag and release | `v5.9.0` at 9c50ff59 on origin; GitHub release "OpenIntelligence v5.9 (iOS & macOS)" is a **pre-release**, v5.8.0 stays Latest (the Latest release is the version that is live) |
| `Docs/SHIPPED_VERSION.json` | app_store 5.8, preparing 5.9, in_review empty: correct until he submits |
| His devices | iPhone 5.9 (1971.21213) = aab6cf6 and Mac 5.9 (1962.021213) = 9c50ff59, installed 2026-12-02 12:13 and 12:15; aab6cf6 has 9c50ff59's app code (no diff under OpenIntelligence/ or the project) |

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
| `CHANGELOG.md` `## 5.9` | Every engineering change of 5.9 with evidence tags, including what was tried and taken out |
| `Docs/USER_CHANGELOG.md` `## v5.9` | The user-facing notes; the GitHub pre-release carries them |
| `BenchmarkRuns/LEDGER.md` | Every run since 5.8, one entry per folder (0 folders without one, 2026-12-02) |
| `BenchmarkRuns/2026-12-01-59-close/` | The final table run: README rule, `run3.sh`, `out/`, `run-fin.json`, `score-deep.txt` |
| `Docs/ai/plans/consistent-answers.md` | The 5.9 proposal, items 1 to 9, what was built and left out |

## Verification

- `gh release view v5.9.0` -> pre-release, tag v5.9.0; `git ls-remote --tags origin v5.9.0` -> 9c50ff59 (2026-12-02).
- App Store Connect read (2026-12-02): both 5.9 records PREPARE_FOR_SUBMISSION, AFTER_APPROVAL, build 514.
- `python3 scripts/evidence_reach.py answers /private/tmp/oi-tc-tables .../run-58.json .../run-59.json .../run-fin.json`
  -> run-fin 139 of 158, 0 errors, median 178 s, +3 / -3 against 5.8 (2026-12-02 04:4x).
- Unit suite on 9dea14f0: 1,963 run, 23 skipped, 0 failures; `WhatsNewCoverageTests` and `VersionHistoryTests` on
  9c50ff59: 7 tests, 0 failures (2026-12-01).

## Blockers / Unknowns

- None for submitting. Left for his word: delete the Simulators "OI close A" and "OI close B" (both shut down) and
  `/private/tmp/oi-close` and `/private/tmp/oi-tc-tables` (not done unattended).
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

1. **His:** Submit 5.9 in App Store Connect, both platforms (build 514 is attached). Optional before it: the phone pass
   (https://claude.ai/artifact/G5EBhnCH3MfXeGmAdp9XDW), which is also what closes the 9 v5.9 rows.
2. **When he says he submitted:** read both records back (WAITING_FOR_REVIEW), record `in_review` in
   `Docs/SHIPPED_VERSION.json`, and ask whether he wants a release watcher like 5.8's.
3. **When 5.9 is live:** the go-live steps under Active Constraints.
4. After that, start from the roadmap's Future Backlog, not from what was just noticed; the next version needs a
   `## 5.10` (or his number) heading in `CHANGELOG.md` first.
