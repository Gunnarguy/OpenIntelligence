# Current State

Updated: 2026-12-24 (whole-app audit and a wording pass; the app changes are in this working tree, uncommitted on purpose)
Branch/worktree: `main`, primary checkout
Last verified commit: 8c47d287

## Objective

Two requests of 2026-12-24, both finished except for what needs his word:

1. "tidy everything up for me.  All, literally every single feature and capability and setting and integration".
2. "Please ensure all documentation, readmes, markdown files, navigation - everything on GitHub and user facing is matter of
   fact, true to code, and worded as I would word."

5.9 (build 519) is the live version on both platforms. He said "No new version yet", so the app changes wait here.

## Status

- **Audit:** 44 areas, 832 findings: 642 confirmed by two readers, 186 by one, 4 unproven. Two more rounds the same day
  checked the fixes themselves. 138 findings are open: 23 wait for his decision and 115 don't (41 medium, 74 low). The
  lists and the patch are in `~/OpenIntelligence-Backups/2026-12-24-tidy/` (private, not in the repository):
  `WHAT-CHANGED.md`, `STILL-OPEN.md`, `NEEDS-YOUR-WORD.md` (47 decisions), `final.patch`.
- **App changes, uncommitted:** 305 app files and 133 test files. Among the fixes: iOS is told when a background task
  ends; Discard on a paused rebuild keeps the documents; two libraries' conversations no longer share an id; an answer goes
  to the conversation it was asked in; a saved list that can't be read is kept instead of replaced; a stopped large PDF
  starts over instead of losing its first pages; rebuilding the keyword index leaves running imports alone; sync no longer
  removes a library or its documents when it's turned on; the chat no longer freezes on some Markdown; Stop, New Chat and
  Go Deeper in one window no longer end another window's answer. Two defects 5.9 still has: a file imported in the first
  moments after launch is measured with an estimate and its passages are cut in two (they stay that way until the file is
  imported again or the library is rebuilt), and a file added at the moment another import ends stays at "Queued". Late the
  same day, in the import queue: Discard on an old interrupted import deleted a finished document with the same contents,
  Undo after closing the panel brought a document back without its file, and a canceled import or a deleted library left
  copies of files and passages on the device. All of these are in 5.9.
- **Wording, app:** about 400 lines reworded in the same uncommitted files. Prompts to Apple's model and log lines weren't
  touched. `SampleDocumentManager.swift` was left, because a change there imports the guides again on every device.
- **Wording, documentation:** README, What's New, Release Notes, the changelogs, the technical pages, the study guide, the
  course, the issue templates and the agent pages were checked against 5.9's code and reworded. Old wrong statements moved
  word for word to a `## Corrections` section or to `Docs/Archive/*_corrections_through_2026-12-24.md`. Dated records (`Docs/Archive`, `Docs/AuditArtifacts`, `Docs/AUDIT`, `Docs/Research`, `BenchmarkRuns`) were left as records.
- **Commits not pushed:** 4cb84df0, 3d823136, ff0cdfc8, fb16b601, 8c47d287 and the one that holds this file.
- **Kept back with the app code, because they describe it:** `Docs/ai/codemap/`, `scripts/privacy_policy.py`, the
  passages of `Docs/INGESTION_PIPELINE.md` marked "against the working tree" and one in `Docs/BILLING_AND_LIMITS.md`. 21 of the codemap's 46 slices are
  stamped. The other 25 list files that changed after the slice was read, so read the changes before stamping them.
- **Prepared and waiting for his yes:** the push, a new GitHub description, and new text for 12 of the 16 GitHub releases
  (`~/OpenIntelligence-Backups/2026-12-24-tidy/github/`).
- **Approvals he gave (question card, 2026-12-24):** "Fix everything proven"; `RAGAppIntents.swift`, the
  `WorkspaceSyncService` files and `ChatMessage.swift` when a proven fix needs them; doc commits not pushed.
- **A crash report on 5.9, answered 2026-12-22:** iPhone 11 Pro without Apple Intelligence, `0x8BADF00D` scene-update
  watchdog in the background. Notion row 43e49a74d54f816b8debc2d04f061160 has the evidence and the next step.

## Active Constraints

- No source edit under `OpenIntelligence/` without his `PROCEED: IMPLEMENT`. No new version heading until he names one.
- Commits carry `[ci skip]` and no co-author line; push only at his word in the conversation.
- `.agents/skills/`, `.codex/config.toml`, `.codex/hooks.json`, `.codex/hooks/` are other agents' machine-local mirrors:
  neither committed nor deleted.
- No deleting command unattended (a permission prompt stalled a night on 2026-11-29).
- Public pages carry no personal, employer or money details and no user's name.

## Working Set

- Every changed app and test file in `git status`. Neither commit nor discard them without his word. When he names the next
  version, open its CHANGELOG heading, write the entries from `WHAT-CHANGED.md` (the pre-commit hook refuses
  `[Unreleased]` entries until then), and update Atlas section 15 for the conversation changes.
- `Docs/USER_CHANGELOG.md` and `OpenIntelligence/Resources/VersionHistory.md` must stay byte-identical.
- `Docs/ai/CLAIMS.json` quotes sentences from the docs, so run `scripts/check_claims.py` after any wording change.
- `Docs/SHIPPED_VERSION.json`: 5.9 live on both platforms.

## Verification

- `xcodebuild build-for-testing` (iOS 27 Simulator) on the final sources -> TEST BUILD SUCCEEDED (b21). It adds no
  warning that 5.9's own code doesn't already give.
- Unsigned Mac build of the same sources -> BUILD SUCCEEDED (mac12)
- Unit tests -> the whole suite ran on the build of that afternoon (b12): 2,533 passed, 2 failed, 23 skipped (most need
  Apple's model or a benchmark set). Both failures were fixed. The 78 classes that later changes touch ran on a later build
  (b17): 553 passed, 9 skipped, 3 failed, each explained and fixed since. The classes that the last changes to the import
  queue touch ran on the final build: 17 classes, 138 passed, 0 failed, 0 skipped. The nine tests written for those
  changes fail on the queue's code from before them.
- Not run: IngestionAccuracyTests, MultilingualManualImportTests and the entity-binding evaluation (long).
  `ModelEnvironmentProbeTests` crashes in an unsigned build: it calls Private Cloud Compute on purpose and the build lacks
  the entitlement.
- `check_claims.py` -> 0 FAIL, 0 WARN. `verify_doc_claims.py` -> every claim matches. `secret_scan.py` -> clean.
  `codemap.py check` -> 46 slices, 0 errors, 352 warnings (files changed since their slice was stamped).
- **Not verified:** the app changes on any device, and the import and answer-text changes against the benchmark sets. The
  Mac build was compiled and never opened. Run the benchmark sets before a release.
- The iPad fix in 519 has never run on an 8 GB iPad.

## Blockers / Unknowns

- Answer-quality drops on fc162189 against 9c50ff59 (Deep Think tables 135 v 139, QASPER yes/no 55 v 59, other 47 v 49) are
  each inside 9c50ff59's own run-to-run spread. Settling them takes a back-to-back rerun of both builds, about 4 hours, in
  the Mac's iOS 27 Simulator. Offered 2026-12-05; he hasn't asked for it.
- A question asking which page a section is on can answer with a page of another language in a multilingual manual.
  Its list items carry no section, because `SemanticChunker`'s heading carrier is separate from `SectionScope`.
- Notion row 42b49a74d54f81c09aadea6ece199a89 (v5.9, In Progress) closes when his iPhone, after re-import, names page 16
  in both modes and every benchmark set is re-measured on ed0be306 with no loss beyond one build's spread.
- The repository was out of iCloud sync on 2026-12-01; what removed the mark before isn't known. Check
  `xattr -l . | grep ignore` first when reads stall.

## Known and not fixed in the app (carried from 2026-11-19, and not re-read against the fixes above)

- Identical files under two names import as one ("Already imported").
- Mac: Services Ask fills the other window's field with two windows open; Finder Add on an iCloud file not downloaded
  shows nothing for about 2 minutes; opening a file from Finder opens a new window each time.
- Held (Future Backlog, patches in `BenchmarkRuns/2026-11-18-held-after-5.8/`): Standard's planner model call, and the
  case-insensitive Code/Standard spec patterns.
- The app never says the phone's storage is full (Future Backlog 41b49a74d54f81eebbc3fbbee08a878d).
- `SourceOnlyAnswerService` replaces some right Deep Think answers with a wrong sentence, in 5.8 too: Future Backlog
  (42749a74d54f81d58078e8a700d28819), left for later at his word.
- Deep Think opens some "No. (%)" table cells with the percentage alone.
- Not yet seen on the phone: bcb9f12e (an answer left midway finishing with full evidence), 0a2e346a (Siri Ask with a rate
  limit), 641c7aa9 (main-thread stalls on Chat during rebuilds).

## Exact Next Action

1. If he hasn't answered yet: ask whether to push the documentation commits and update the GitHub page.
2. Ask him for the decisions in `NEEDS-YOUR-WORD.md`, in the file's order.
3. Then build the working tree to his iPhone and a Mac copy, and re-measure the benchmark sets (`measure-answers` skill).
4. Then continue `STILL-OPEN.md` from the top.

Older follow-ups, each in a fresh session: website copy (`site-release`), release posts (`post-desk`), and the iPad
scanned-PDF fix, which closes when a long scanned PDF on an 8 GB iPad finishes after leaving the app partway (Notion row
43149a74d54f81c39726ccaba8566859); then unmount `/Volumes/SD/Scratch/ipsw-24C5058a/mnt` and delete that folder.
