# Current State

Updated: 2026-12-01 16:55 (5.9 staged, waits for his Submit; the table run is paused at his word, Deep Think 4 of 16 parts done)
Branch/worktree: `main`, primary checkout
Last verified commit: 9c50ff59

## Objective

**Make 5.9 and later cheaper to build than 5.8 was**, by the fixes in `Docs/ai/RETRO_5.8.md` (owner, 2026-11-20:
"create a bulletproof productivity engine"; then "do all of them, now", with the condition "only if it helps you help
me ... dont want more hoops"). Nine of the ten are built; the tenth (smaller releases) is his call. 5.8 itself is
submitted and needs nothing by hand until Apple answers.

**Second objective, opened 2026-11-20 by the owner: the same documents and the same question give the same, right
answer** ("any kind of variation ... defeats the whole purpose of the app"). He gave the word on 2026-11-21 and the first
measurements are done (Exact Next Action). App changes that follow
go into 5.9 with his `PROCEED: IMPLEMENT`. Everything is in `Docs/ai/plans/consistent-answers.md`: the side-by-side
table of Standard, Deep Think and Maximum, the questions, and the decision rules written before the runs.

## Status

**5.8 is live on both platforms: build 509 (8e148387, tag `v5.8.0`), the Mac since 2026-11-20 and iPhone and iPad
since 2026-11-21 07:00 PT.** The release watcher recorded it (98511cae) and unloaded itself. The go-live lines are in
`README.md`, `Docs/README.md`, `Docs/HOW_IT_WORKS.md`, `Docs/ROADMAP.md`, `Docs/RELEASE_NOTES.md` and the copy history.
Both promotional texts were rewritten on 2026-11-20 without figures at the owner's word. Four custom product pages
were submitted for review on 2026-11-21 03:20 PT (`Docs/Release/CUSTOM_PRODUCT_PAGES.md`). No app code has changed
since the tag.

Store copy changed on 2026-11-20 while waiting for review, each at the owner's word and read back equal: promotional
text with percentages, the description as bullets with a `MEASURED IN 5.8` section, both What's New texts rewritten
for a general reader, the two new age-rating declarations answered No. The Mac's What's New could not take a later
correction (409, already IN_REVIEW); the three sentences concerned are in the 5.8 entry of
`Docs/Release/APP_STORE_METADATA_HISTORY.md` and in `Docs/ai/CLAIMS.json` notes.

| # | Fix | Tool | Skill | Proven by |
|---|---|---|---|---|
| 1 | Submit gate | `scripts/asc_submit_gate.py <version>` (through `zsh -ic`) | runbook "The submit gate" | live 5.8: 0 FAIL, 0 WARN, 26 PASS; fails the 2026-11-19 description |
| 2 | Phone watch | `scripts/phone_watch.py` under Monitor | `phone-watch` | reported his launch of 09:38 with build and commit; not yet a full testing session |
| 3 | Build number per phone build | `scripts/install_to_phone.py` | (memory) | phone shows 5.8 (1876.200935) = 19c36f86 |
| 4 | Lifecycle scenarios | `scripts/lifecycle_scenarios.py` | `lifecycle-check` | 6 of 6 passed twice, 10.5 minutes |
| 5 | Sessions and context | `scripts/release_status.py`; compaction count in the session-start hook; memory index regrouped; `Docs/ai/ARCHITECTURE_DETAIL.md` | `project-orient` | read set 34.6 KB of 40 KB (router test passes again) |
| 6 | Baseline before quality work | `scripts/paired_run.py` | `measure-answers` | first real run, the same build twice: Standard 80% (16 of 20) then 90% (18 of 20), so 2 of 20 flip from noise |
| 7 | Show UI first | `Docs/ai/DESIGN.md`, `scripts/ui_shots.py` | `ui-change` | 40 rulings, 72 quotes checked; identical code reads 0 of 145 screens changed, a renamed label and an 11% block are caught; no real UI change run through it yet |
| 8 | Claims register | `Docs/ai/CLAIMS.json`, `scripts/check_claims.py`, in the gate | rule `user-facing-copy` | 149 numbers, 0 without evidence |
| 9 | Release watch | `scripts/release_health.py`, launchd Mondays 09:15 | (runbook) | first read: 2 reviews, 4 from 5, no Apple performance data yet |
| 10 | Smaller releases | | | the owner's call |

## Active Constraints

- No source edit under `OpenIntelligence/` without the owner's `PROCEED: IMPLEMENT`; all of the above is scripts,
  skills, docs, one UI-test file and one hook.
- 5.8 is unreleased: no new version heading, and do not edit `Docs/SHIPPED_VERSION.json`, the `## v5.8` heading in
  `Docs/USER_CHANGELOG.md` or `OpenIntelligence/Resources/VersionHistory.md` (launchd `com.gunnarguy.oi-release-watch`
  does it and pushes). `git fetch` and check `git rev-list --count HEAD..origin/main` before each commit.
- Submitting to Apple and starting an Xcode Cloud build are the owner's word each time. Commits carry `[ci skip]`.
- The standing approvals of 2026-11-18 were for 5.8. Ask once when 5.9 work starts.
- An install to his phone that is not a fix he is waiting on gets one line to him first (2026-11-20: "im officially
  confused why you just built another version to my phone").
- `.agents/skills/`, `.codex/config.toml`, `.codex/hooks.json`, `.codex/hooks/` are other agents' machine-local mirrors:
  neither committed nor deleted, hidden from `git status` by this checkout's `info/exclude`.
- Scratch copies never include `.env*` (the scripts exclude it since 2026-11-20).

## Working Set

| File | Why |
|---|---|
| `Docs/ai/RETRO_5.8.md` | The ten gaps with their evidence, and the "Built so far" table. |
| `Docs/ai/RUNBOOK.md` | One section per tool, each added 2026-11-20. |
| `scripts/*.py` named in the table, each with `scripts/test_<name>.py` | 133 tests in eight files, none needing a simulator or network. |
| `.claude/skills/{phone-watch,lifecycle-check,ui-change,measure-answers}/SKILL.md` | When to use each tool; their descriptions load every session. |
| `Docs/ai/DESIGN.md`, `Docs/ai/CLAIMS.json`, `Docs/ai/ARCHITECTURE_DETAIL.md` | The rulings, the register, and the three sections moved out of the map. |
| `~/Library/Developer/OpenIntelligence-evidence/` | Outside the repository: the phone journal copy, install record, lifecycle and UI-shot run folders. |

- `scripts/stability_battery.py`, `scripts/test_stability_battery.py`, `Docs/ai/plans/consistent-answers.md`,
  `EvaluationSampling` in `OpenIntelligenceTests/Services/Evaluation/AnswerQualityEvaluationTests.swift`: the
  consistent-answers work. Scratch copy and build products for it are in `/private/tmp/oi-stability` (safe to delete).

## Verification

- Eight test files -> all pass: `test_asc_submit_gate` 16, `test_phone_watch` 8, `test_install_to_phone` 6,
  `test_lifecycle_scenarios` 13, `test_ui_shots` 6, `test_release_health` 3, `test_check_claims` 25, `test_paired_run` 56.
- `python3 .codex/skills/route-openintelligence-work/scripts/test_repoos_router.py` -> OK (it failed at 48,493 bytes
  before the move). `python3 scripts/verify_doc_claims.py` -> 2,365 claims, all match. `python3 scripts/secret_scan.py`
  -> clean. `bash scripts/test_stop_handoff.sh` -> 11 passed.
- `zsh -ic 'python3 scripts/asc_submit_gate.py 5.8'` -> 0 FAIL, 0 WARN, 26 PASS (2026-11-20 11:44).
- `python3 scripts/lifecycle_scenarios.py` -> 6 of 6, twice. `zsh -ic 'python3 scripts/release_health.py'` -> report,
  then "Nothing new". `python3 scripts/release_status.py` -> 8 lines in 0.7 s.
- `python3 scripts/ui_shots.py pair --before HEAD` -> 145 shots a side, 9 tests, 0 failures, about 20 minutes a side.
  Three captures of the same code compare as 0 of 145 changed (41 and 48 shots scrolled to a different place).
- `python3 scripts/paired_run.py pair --before HEAD --after HEAD --name noise` -> ran to the end (two 3-minute builds,
  runs of 12 and 9 minutes): 80% (16 of 20) and 90% (18 of 20), "within run-to-run noise"; entry in
  `BenchmarkRuns/LEDGER.md`.

- `python3 scripts/test_stability_battery.py` -> 8 tests OK. `xcodebuild build-for-testing` of the staged tree with
  the test change (generic iOS Simulator, `/private/tmp/oi-stability/dd`) -> `** TEST BUILD SUCCEEDED **`, 2026-11-20
  14:50. `python3 scripts/stability_battery.py --report` -> the two as-shipped runs, 80% and 90%, 1 of 18 answers the
  same. No battery run has been made, and the full unit suite was not run on the test change.

## Blockers / Unknowns

- One branch, `main`, locally and on GitHub; one worktree. The Mac redesign and TipKit sessions are archived; the
  tour's open items for 5.9 are on its roadmap row (40d49a74d54f81218bd0d100b44984e0).
- The memory audit of 2026-11-20 found 31 contradictions; 18 notes carry a dated correction and the rest are listed
  in this session's transcript only. The old index is at
  `~/Library/Developer/OpenIntelligence-evidence/memory-index-before-2026-11-20.md`.
- `codemap.py check` reports 4 errors and 272 warnings (citations that moved in the 5.8 file split); 5 run folders
  under `BenchmarkRuns/` have no `LEDGER.md` entry.
- `python3 .claude/skills/repo-map/scripts/test_build_map.py` has 2 failures that predate this work (a type named in
  `Docs/HOW_IT_WORKS.md`, and UI test classes it counts as removed). `bash scripts/test_verify_doc_claims.sh` -> 8 passed.

## Known and not fixed in the app (carried from 2026-11-19)

- Identical files under two names import as one ("Already imported"); the queue card said "Paused after app restart"
  though the app had not restarted.
- Mac: Services Ask fills the other window's field with two windows open; Finder Add on an iCloud file not downloaded
  shows nothing for about 2 minutes.
- `scripts/score_answer_eval.py` fails a right refusal that later lists any dollar amount.
- Held for after 5.8 (Future Backlog, patches in `BenchmarkRuns/2026-11-18-held-after-5.8/`): Standard's planner model
  call (2.5 to 12 s before every question), and the case-insensitive Code/Standard spec patterns.
- Search setup after an install took 55 to 99 s (embedding) and 87 to 131 s (reranker) on the iPhone at thermal state
  serious. Main-thread stalls on Chat during rebuilds (worst 1,658 ms); the fix 641c7aa9 is not yet seen on the phone.
- The app never says the phone's storage is full (Future Backlog 41b49a74d54f81eebbc3fbbee08a878d).
- Open UI asks with no answer: the Standard picker's capsule on the Mac, the colour and icon pickers, repeated
  plan-card bullets. `AtlasLabeling.titleCase` writes "Ipad & Iphone".
- Not yet seen on the phone: bcb9f12e (an answer left mid-way finishing with full evidence), 0a2e346a (Siri Ask with a
  rate limit).

## Exact Next Action

**5.9 is staged and waits for his Submit (2026-12-01 13:38).** Build 514 = 9c50ff59 is attached to both 5.9 records; English and seven languages are on
both, read back equal (8 of 8); `asc_submit_gate.py 5.9` 0 FAIL, 1 WARN (tag v5.9.0 does not exist: make it and the GitHub release when he submits),
153 PASS. Text figures are the final code's (d4636355, app code 9dea14f0): Standard 39, with memory 40, Deep Think 40, Maximum 38 of 40 (5.8: 38, 36, 35, 40).
1. His: Submit in App Store Connect (both platforms). Optional before it: his phone pass (https://claude.ai/artifact/G5EBhnCH3MfXeGmAdp9XDW).
2. PAUSED 16:55 at his word ("pause it, I'll say when I'm going to bed"), holds nothing up: `BenchmarkRuns/2026-12-01-59-close/run2.sh`.
   Done: Standard all 158 on the final code 138 (5.8 135, b2d121fc 135; +5 / -2 against 5.8, p 0.45); Deep Think slices 0 to 3, 31 of 40 (5.8 31,
   b2d121fc 28, 09d8b464 31). Left: Deep Think slices 4 to 15 (118 questions, about 4 hours). **When he says he is going to bed:** start `run2.sh` with the
   Bash tool's background option (no rebuild; finished parts are skipped), arm a 2-hourly check, and when it prints RUN DONE score with the script in the
   ledger entry "Table questions on 5.9's final code", update that entry and this line, commit `[ci skip]`, push, tell him in two lines (say plainly if
   Deep Think is 133 or lower), then delete the OI close Simulators and `/private/tmp/oi-close`. No line in the README is crossed so far.
3. The repository is OUT of iCloud sync again (2026-12-01 12:02, 144,448 files, 0 evicted). What took the mark off is not known; OpenClinic, OpenManual,
   ASCDash and OpenCore still have none. Check `xattr -l . | grep ignore` first when reads stall.
4. Phone, seen 2026-12-01 by mirroring (5.9 1954.10534): a Deep Think answer left in the background was ended by iOS after about 35 s (the system card read
   "Task failed"; no crash report) and resumed by itself on reopening (`answer.resumed`). Mirroring stops when he changes Spaces or takes the phone.
5. Found 2026-12-01, on the board, not fixed: a deleted library leaves its vocabulary file (document phrases) and transcript; opening a file from Finder opens
   a new window each time; a drag from the chat's left 16 points does not scroll; Quotes only lists a model-written summary as the documents' own words; an
   import failed once when the embedder's tokenizer loaded slowly under load.
Eight roadmap rows closed 2026-12-01 (six Mac screens, deleted library stays deleted, Granite reranker, setup card, cold-launch Quotes only, PDF text fidelity,
"answers the question", refusal not carried). About 70 v5.8 rows stay open; most need his phone (`BenchmarkRuns/2026-11-29-row-triage`).

**The named-value rule (2026-12-01, `BenchmarkRuns/2026-11-30-named-rule`, rule written before the run): applied, 830b7efe.** A yes/no question
(English first word) goes without the value rules: 5.8 62 of 88, 5.9 56, with it 62; a rewording in every language 57, not kept. The
difference is two questions. On 8f0997fa: unit suite 1,963 run, 23 skipped, 0 failures; smoke and macOS builds succeeded. One Standard ask
of three also hedged on a value question (arXiv 2507.13575's parameters), not measured against 5.8.
**Large imports settled (Simulator):** a 12.9 MB PDF is identical in 5.8 and 5.9; a 913-page one differs on 2 pages (code listings), no words lost.
The review's faults in 09d8b464 are corrected by e5c0a69a except its points 6 to 9, 11, 13 and 15 (listed in
`BenchmarkRuns/2026-11-30-table-box-2/README.md`).
5.8 rows on 2026-12-01: 8 stuck ones reworded (one moved to Future Backlog), 4 closed (Mac route menu, Services, near-copy order, "2.5
billion"); SourceOnly stays for later (owner). New rows: the Mac prompts (above) and a deleted library's leftover transcript (Future Backlog).
Not measured on 5.9's final code: Deep Think's other 118 table questions (paused; 31 of the first 40, 5.8 31), the iPhone, Private Cloud Compute. Measured
2026-12-01: QASPER's other 59 questions 55 of 118 (5.8 51), Standard all 158 table questions 138 (5.8 135). Make runs fast: the `testing-routes` skill.
The 8 built v5.9 Notion rows are In Progress until his iPhone check; the table row is 42549a74.

**The 5.9 suite is done (2026-11-24 to 11-27; ledger entry "2026-11-24 to 11-27 The 5.9 suite"; detail in
`BenchmarkRuns/2026-11-24-59-suite/findings.md`).** 5.8 (ff449e9d) against 5.9 (b2d121fc), iOS 27 Simulator, Apple's
model: retrieval golden 330 of 330 identical, parsing 13 of 13, import identical apart from two picture passages;
Standard on 158 table questions 135 = 135; QASPER 3 papers 48 against 45 (p = 0.45) and 10 papers 37 against 34
(p = 0.63). **One regression: Deep Think on table values, 139 against 131 of 158 (+2 / -10, p = 0.04)**, read by hand
as 6 values under another label and 2 "No. (%)" cells answered as the percentage alone; filed as a 5.9 row. A fix
(Deep Think's answer-first sentence asks again for the exact whole value with its label, plus the value-must-be-named
rule; `deepthink-label-fix.diff` in that folder) reached 137 but failed two of the three clauses written before the
runs (+3 / -5 against 5.8; Maximum ask twice 19, 18 against 19, 20), so no app code changed. Next for that row, in a
fresh session: restore 5.8's answer-first wording as one sentence without the colon, measure Deep Think and Maximum
separately (Maximum shares the sentence), and look at the "No. (%)" partial in both modes.

**Measured and not kept (2026-11-28 07:47): candidate A, 5.8's answer-first string and its second copy put back word for
word (`BenchmarkRuns/2026-11-27-deepthink-58-wording/`, ledger entry "Deep Think with 5.8's answer-first prompt put
back").** Deep Think on the 158 table questions 135 (5.8 139, 5.9 131; against 5.8 +2 / -6), so it fails the rule written
before the runs; Maximum asked twice 20, 20; Deep Think asked twice 20, 20 [measured]. 5.8's wording also brings back
the heading defect (15 of 158 answers open with its phrase; 5.9 0). No app code changed. Two wordings (label fix 137,
A 135) both land between 5.9 and 5.8, and A and 5.8 (same prompts) still disagree on 8 of 158, so the 5.9 drop may be
partly run-to-run variation [inferred].

**Two fixes built at his word (2026-11-28, "Proceed: Implement"), measured 2026-11-29, both failed their rules and both
taken out ("take it out i guess?").** Ledger entry "Two table fixes for the Deep Think regression"; `findings.md` in
`BenchmarkRuns/2026-11-28-table-cell` and `2026-11-28-table-import`. Table cell (29b3dc70) 134 of 158 against 5.8's 139 and
5.9's 131; table import (27f967f0) 444 of 515 page checks against 439 but Table 7's Sample D still fails and reference-list
words entered the table. Removed in f947b741 and e94a8442. **The regression
(131 against 139) is not fixed.** Found while reading: `SourceOnlyAnswerService` replaced Deep Think answers with one wrong
sentence (3 of the table-cell run's 7 losses had stated the right cell); not shown to cause the regression.

**Final checks on e94a8442 (2026-11-29, `BenchmarkRuns/2026-11-29-final-59`):** unit suite 1,954 run, 23 skipped, 1 failure (the
version-history line below, older than this work); simulator smoke build and macOS build succeeded [test_verified,
build_verified]. QASPER and the goldens were not rerun: app code equals d1fb66ea's, and b2d121fc's (the suite's) apart from
`PrivacyPolicyView`. Not covered: Private Cloud Compute, the iPhone, questions not worded like the benchmark's, an
independent review (not picked).

**He answered yes to both on 2026-11-29, and both are done and committed, not pushed** (his one push, 2bb17bac, is used;
ask). (1) The import fix bounded to Vision's table box: 09d8b464, **passed its rule and kept** (rule written before any
build; `BenchmarkRuns/2026-11-29-table-box/findings.md`, ledger entry "The table import fix bounded to Vision's box, kept").
445 of 515 page-image checks against 439, Table 7 8 of 8 against 2, no file fewer in any column, the 16 passages that differ
read against the page [measured]. Proven on two tables; Table 2's "CV (%)" over two columns became an empty column. (2) The
history line: 8a304aa1, `VersionHistoryTests` 3 of 3. On 09d8b464: unit suite 1,958 run, 23 skipped, 0 failures
[test_verified]; smoke build succeeded [build_verified]. His phone has 5.9 (1938.291156) = 2bb17bac, without these.

**Deep Think's table drop, settled 2026-11-30: not a regression** (findings and ledger entry of that name). [measured]

**Open 5.8 rows read one by one at his word (2026-11-29):** 104 open, 16 closed on device evidence (each refuted by an independent
reviewer first; 4 of 20 proposed closes were not kept), 88 left: 46 need his iPhone, 10 his Mac, 18 an agent can prove, 8 show the
condition unmet or needing his re-scope, 4 have unbuilt parts, 2 wait on an event. Verdict, quoted condition, proof and what is left
per row: `BenchmarkRuns/2026-11-29-row-triage/part1.json` to `part4.json`, `review.json` (not in git). Five Future Backlog rows
filed that day (42749a74...). `phone_evidence.py` gave false PASSes on two rows (Focus filter lifted only; a cancelled image share).

**Exact next action:** his two decisions in item 1 above; nothing is pushed (the commits since 2bb17bac are local) or installed. SourceOnly replacing Deep Think answers is a separate finding with no approval. Then the 5.9 phone pass and
he submits.

**5.9 is open and items 1 to 7 and 9 of the 5.9 proposal are built (b2d121fc, pushed), at the owner's word
("Proceed: implement until this is all said and done").** `## 5.9` is open in `CHANGELOG.md` (5.8's heading dated
November 21, 2026); `Docs/SHIPPED_VERSION.json` preparing is 5.9; no 5.9 record exists in App Store Connect and no
Xcode Cloud build has run (every commit `[ci skip]`). What each item changed, and what was left out on purpose
(Deep Think's length by intent, by his rule that its answers stay as long; the source-only re-check after
Evidence-First; the privacy policy's version line), is in `Docs/ai/plans/consistent-answers.md`, "5.9: items 1 to 7
and 9 built". Roadmap rows on `v5.9`, all In Progress until a check on his iPhone: items 1 to 6 (six rows filed
2026-11-23) and item 9 on row 40049a74d54f81ad96e4d16a98c9a80d; item 7 on 41e49a74d54f81babdece4a65cd789c9.

Measured so far (ask twice, ledger entry "2026-11-23 The 5.9 fixes, ask twice"): Standard 20, 20; Standard with memory
kept 18, 18 before and 20, 20 after; Standard on 5.8's unlabelled tables 17, 18 before and 19, 19 after; Deep Think
20, 20 (5.8: 18, 17). 234 unit tests pass on the Simulator. Xcode Cloud run 510: two `FiveChecksSimulatorTests` fail
only in the cloud (they pass on this Mac at ff449e9d and b2d121fc); worth a Future Backlog row.

**The overnight queue is done (2026-11-24 01:37), run after Silent Storm and ProtPhone at the owner's word.** Every
mode with the 5.9 fixes, each question asked twice (ledger entries of 2026-11-23 and 24): Standard 20, 20; Deep Think
20, 20; Maximum 19, 20, whose one miss is a correct refusal opened by an unrelated document's summary (Future Backlog
row filed). Item 7: Deep Think at step temperature 0.5, 0.2 and 0.1 all 20, 20 with no flips, so by the rule written
before the runs 0.5 stays and no code changed. Item 6: every model-written import summary had the same fingerprint in
all six imports; the only differences were 30-second-timeout fallbacks under load (Future Backlog). Three Future
Backlog rows were filed 2026-11-24: that Maximum lead, the timeout fallback, and the two `FiveChecksSimulatorTests`
that fail only in Xcode Cloud.

**Next, in this order:** (1) the owner's iPhone check for each 5.9 row (`device-pass` skill: one Ask About a Document
after a chat about another document; a follow-up "And when is it due?"; a table question that should read Verified; a
Deep Think "which document" question; two imports of one file with matching fingerprints in the log); (2) done 2026-11-27: the 5.9 suite above; (3) the privacy
policy's "describes version 5.7" line, after reading what 5.8 and 5.9 send, here and on gunndamental.com (Gunzino);
(4) What's New and `Docs/USER_CHANGELOG.md` for 5.9 in his voice when he is ready to submit; a 5.9 record in App Store
Connect is his to create.

The Mac is kept awake by `caffeinate -dimsu` in its own Terminal tab at the owner's word ("keep my mac awake ... until i
say otherwise"); stop that tab only when he says so.

Results in short (rule of 2026-11-22): on one imported library Standard scored 16, 16, 16 with no question changing
sides, so its variation came with re-importing; Deep Think as shipped 15, 16, 15, 14, 16 and greedy 18, 17, 16, 16, 16;
Maximum as shipped 18, 17 and greedy 18, 18. The four custom product pages were approved by Apple (read 2026-11-22).

Still standing: file Future Backlog rows in Notion for the items under "Known and not fixed in the app" above (the
continuation trigger on a final list item without a period, Apple's background rate limit, Siri scope and
open-document, the DHA named-document row, Standard's planner model call, the Mac Dock/Space behaviour of the details
sheet), after checking each against the existing rows. For 5.9, correct the Mac release notes' three sentences and
re-measure or remove the description's `MEASURED IN 5.8` section. The next source change needs a `## 5.9` heading in
`CHANGELOG.md` and his `PROCEED: IMPLEMENT`.
