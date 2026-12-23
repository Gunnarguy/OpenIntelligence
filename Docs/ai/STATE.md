# Current State

Updated: 2026-12-22 (5.9 live on both platforms; first crash report from a user on 5.9 read and answered; releaseszn hero still open)
Branch/worktree: `main`, primary checkout
Last verified commit: 9f7b756f

## Objective

5.9 is live with build 519: iPhone and iPad since 2026-12-16 (11:49 PT), the Mac since 2026-12-17 (App Store Connect
READY_FOR_SALE on both, read 2026-12-17). The release-day steps are done (4801f4a3, pushed; GitHub v5.9.0 final and
Latest), except the releaseszn listing, which waits only on a new hero screenshot.

## Status

- Submitted 2026-12-16 through the API at the owner's word ("Build 518, submit", then "ok go ahead and submit when it's
  done"): iOS reviewSubmission a2742278-6783-4c8b-9ac0-7fc51b681bce, macOS 85fa42a4-2ca0-42ca-8f8c-073a274ee34f, both
  records read WAITING_FOR_REVIEW. Recorded in `Docs/SHIPPED_VERSION.json` (`in_review`), CHANGELOG 5.9 and
  `Docs/Release/APP_STORE_METADATA_HISTORY.md` 5.9.
- Build 519 carries everything since 515/517: Richard's 8 GB iPad scanned-PDF crash work (f7a2125a, c9e65be6:
  `IngestionQueueSaveCoalescer`, `VisionMemoryGate`, one page image per page), search ready before the Neural Engine
  reranker loads (9505a184, bfaf08b6: CPU form first), and the notes for those (23c4815b). Run #518 (d2cb3ace) was
  superseded because the in-app What's New was written after it started.
- Notes, 23c4815b: App Store release notes in English and eight languages on both platforms (pushed with
  `scripts/asc_push_copy.rb 5.9 --apply`, read back 9 of 9 equal), the in-app What's New (`WhatsNewStore` 5.9, four new
  items), the user changelog (iPad item). A refuting reviewer caught five overstatements in the first wording; all fixed.
  Translations were read by a second agent, not a native speaker.
- Tag `v5.9.0` at 23c4815b. The GitHub v5.9.0 release was published 2026-12-17 as final and Latest, its notes the user
  changelog's 5.9 section plus the measured table. releaseszn: synced, v5.9.0 is a draft there (kind minor), changelog
  PATCHed from the store notes (both platforms merged), every check passes except the hero. The owner said "yes do all
  of it, push and publish releaseszn" (2026-12-17).
- The A/B test note is in `~/ASC/EXPERIMENTS-2026-11.md` row 1: 5.9's iOS en-US screenshots are byte-identical to 5.8's.
- Ratings (asked 2026-12-16): 5 ratings, average 4, all in the US store; 0 in GB, CA, AU, DE. OpenIntelligence had 77
  first downloads from 2026-11-21 to 12-15 (29 US). `ReviewPromptService` asks once per version, so 5.9 reopens it.

- README rewritten for 5.9 (656fffc3, pushed at his word): per-mode tables for 5.8, build 514's code and build 515's code,
  a 5.8 before/after table, a dated speed table, a limits list, and five App Store screenshots with their headlines
  cropped off (`.github/assets/screenshots/openintelligence-{iphone-answer,iphone-no-guessing,iphone-sources,
  iphone-consent,mac-answer}.png`). Two refuting reviews (31 findings, then 14) were each fixed; `verify_doc_claims.py`
  passes. `Docs/LIMITATIONS.md` got dated corrections to its two "only Standard has a figure" lines. The owner asked
  for the rewrite ("as accurate as possible towards the reality and current state of the app").
  The old June screenshots in that folder are now unreferenced and were left in place.
- Found during the README review, in the app, not fixed: the in-app Glossary's Neural Engine entry
  (`OpenIntelligence/UI/Components/Glossary.swift:352`) says Mac libraries embed with Core AI, and three Settings
  strings (`ComputeProfileCard.swift:144,159`, `SettingsView+Device.swift:239,245`) carry a "Core AI on the GPU"
  branch. `EmbeddingProviderDefaults.preferredSentenceProviderId` returns Core ML on every platform
  (`EmbeddingService.swift:615`), so the Settings branches never show. The Glossary sentence was fixed at the owner's
  word ("fix the glossary line too", 2026-12-17) and `Docs/HOW_IT_WORKS.md` line 261 corrected the same way; smoke build
  succeeded, GlossaryTests 14 of 14 passed. No CHANGELOG entry yet: pre-commit refuses `[Unreleased]` entries while no
  numbered heading is open, so add a `[UI]` line for it when the next version's heading is opened. The owner said no new version yet ("5.9 JUST CAME OUT", 2026-12-17), so `Glossary.swift` stays
  uncommitted in the working tree; the doc half (`HOW_IT_WORKS.md`) is committed.

- GitHub sweep 2026-12-17, every non-archived repo of his (28): every open Dependabot alert and code-scanning warning
  fixed and pushed. Gunzino 80d70ad and Gunnarguy-Portfolio d198404 (css-what 8.1.0 override, semver 7.8.6), GCDC
  1fecc99 (lxml >=6.1) and f619a6c (3 stale tests fixed, 44 of 44 pass), MissionToAutonomy 30eb862 (job-scout-os
  pillow 13.0.0, pypdf 6.21.4, certifi 2026.11.20, 76 alerts; 373 of 373 invariants in a fresh venv; not deployed),
  OpenCone 8c4d04d and OpenResponses b8d59c8 (CI `permissions: contents: read`).

- Crash report from a user on 5.9 (519), 2026-12-22, answered by email the same day. iPhone 11 Pro, iOS 27.2 beta 2, no
  Apple Intelligence: `0x8BADF00D` scene-update watchdog, 10 s, in the background, thermal state serious, the app at 5% of
  the CPU, no import or answer running. Read from the report: SwiftUI and UIKit layout on the main thread. Inferred, not
  proven: the app had just started, either opened and left or started by iOS for a background task. Notion row
  43e49a74d54f816b8debc2d04f061160 (Future Backlog) has the evidence, the next step and the closing condition. The same
  report came a second time, byte-identical: one crash, not two. The private ledger is in the `reply-check` skill.
- README, how Deep Think and Maximum use the gates: corrected 2026-12-22 against `RAGService+AgenticQuery.swift` (the
  `verifyAgenticAnswer` call and its comment). The gates do run on a kept answer and only label it; the README had said
  they don't run.

## Active Constraints

- No source edit under `OpenIntelligence/` without his `PROCEED: IMPLEMENT`. No new version
  heading until he names one ("5.9 JUST CAME OUT", 2026-12-17).
- Commits carry `[ci skip]` and no co-author line; push only at his word in the conversation.
- `.agents/skills/`, `.codex/config.toml`, `.codex/hooks.json`, `.codex/hooks/` are other agents' machine-local mirrors:
  neither committed nor deleted.
- No deleting command unattended (a permission prompt stalled a night on 2026-11-29).

## Working Set

- `Docs/SHIPPED_VERSION.json`: 5.9 live on both platforms (4801f4a3).
- `OpenIntelligence/UI/Components/Glossary.swift`: uncommitted on purpose, see Status.
- `Docs/Release/APP_STORE_METADATA_HISTORY.md` 5.9 entry: what was submitted, the submission ids.
- `fastlane/metadata/en-US/release_notes.txt` (Mac), `fastlane/metadata-ios/en-US/release_notes.txt`,
  `fastlane/metadata-locales-draft/{ios,mac}/<locale>/release_notes.txt`: the submitted notes (es-ES and es-MX edited together).
- `OpenIntelligence/Features/Onboarding/WhatsNewStore.swift` (5.9 entry), `Docs/USER_CHANGELOG.md`, `VersionHistory.md`.
- `Docs/ai/CLAIMS.json`: not_claims gained "on an iPad with 8 GB of memory".

## Verification

- `~/.agents/bin/buildlock -- bash scripts/build_simulator_smoke.sh` on the notes change -> succeeded twice, no warning in
  `WhatsNewStore.swift`.
- `python3 scripts/check_claims.py` -> 0 FAIL, 0 WARN, 0 uncovered.
- Xcode Cloud #519 -> SUCCEEDED (Archive iOS, Archive macOS, TestFlight internal both), commit 23c4815b.
- `zsh -ic 'python3 scripts/asc_submit_gate.py 5.9'` after attaching 519 -> 0 FAIL, 0 WARN, 172 PASS; tag and build both 23c4815b.
- API read-back after submitting -> both 5.9 records WAITING_FOR_REVIEW, releaseType AFTER_APPROVAL.
- Not verified: 519 on any device. Its app code equals bfaf08b6, installed on his iPhone 2026-12-10 (reranker CPU form
  ready on launch there); the iPad fix has never run on an 8 GB iPad.

## Blockers / Unknowns

- Answer-quality drops on fc162189 against 9c50ff59 (Deep Think tables 135 v 139, QASPER yes/no 55 v 59, other 47 v 49) are each inside 9c50ff59's own run-to-run spread (yes/no per question: 3 better, 7 worse, p 0.34); three other sets rose. Settling them takes a back-to-back rerun of both builds, about 4 hours, and it runs only in the Mac's iOS 27 Simulator: Xcode Cloud has no Apple model (run 511) and `AnswerQualityEvaluationTests` reads fixtures through `#filePath`. Offered 2026-12-05; he has not asked for it.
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

1. releaseszn hero: a real screenshot of 5.9, at least 1200x630, aspect 4:5 to 1.91:1, different from 5.8's
   (`~/ASC/releaseszn-hero-raw.png`, the Guide library answer). The App Store screenshots are composited marketing art,
   not raw captures. Capturing one means opening the Mac app on his screen, so ask him right before. Then POST it as
   media (role hero, release_tag v5.9.0), poll until hero_ok, run `/check`, and POST `/publish` (he already said publish).
   Steps and token: memory `releaseszn-listing`.
2. Then the larger follow-ups, each in a fresh session: website copy beyond the version number (`site-release` skill)
   and release posts (`post-desk`).
3. Richard's iPad fix closes only when a long scanned PDF on an 8 GB iPad finishes after leaving the app partway and no new
   report comes (Notion row 43149a74d54f81c39726ccaba8566859). Ledger: `~/.claude/skills/reply-check/ledgers/richard-hesketh.md`
   (private). Clean-up after it closes: unmount `/Volumes/SD/Scratch/ipsw-24C5058a/mnt` and delete that folder.
