# OpenIntelligence roadmap

> **The roadmap lives in Notion, not in this file.** The public view is the
> [OpenIntelligence public roadmap](https://gunzino.notion.site/OpenIntelligence-Public-Roadmap-e4446012bb8940e6b78a745aee688075),
> and openintelligence.me draws its board from the same database. Agents reach the database with the
> `notion-roadmap` skill. This page only says where things stand, so it cannot drift the way a copy of the
> roadmap did: until 2026-09-29 this file still described Private Cloud Compute as pending weeks after it
> shipped in 5.2.
> When a release or milestone changes where things stand, update the dated section below and nothing
> else; `AGENTS.md` rule 14 lists this file for that reason.

## Where things stand (2026-12-02)

- **Live:** 5.8 on the Mac since 2026-11-20 and on iPhone and iPad since 2026-11-21, build 509 (tag `v5.8.0` at
  8e148387), the GitHub Latest release. `Docs/RELEASE_NOTES.md` says what it holds.
- **Staged, not submitted:** 5.9 on both platforms in App Store Connect with build 514 from 9c50ff59, state
  `PREPARE_FOR_SUBMISSION`. Tag `v5.9.0` and a GitHub pre-release were made on 2026-12-02. Submitting is the owner's
  call. `Docs/USER_CHANGELOG.md` says what 5.9 holds: answers about one document no longer steered by earlier answers,
  a value counts only where the document names it, "which document" answers name the cited file, the same summary on
  every import, some PDF tables read with their columns whole, and New Library and Delete Library working on the Mac.
- **Measured on 5.9's final code** (iOS 27 Simulator, Apple's on-device model, one run per build, `BenchmarkRuns/LEDGER.md`):
  20 questions asked twice, Standard 39 of 40 (5.8 38), Standard with earlier chat kept 40 (36), Deep Think 40 (35),
  Maximum 38 (40); 158 table questions, Standard 136 (135), Deep Think 139 (139); QASPER yes/no 59 of 88 (62) and its other 59 questions
  49 of 118 (51), both inside one build's run-to-run spread; import page-image checks 445 of 515 (439) with every stored passage
  identical to the commit before; retrieval golden 329 of 330 searches identical to 5.8 (the one left is open), import and parsing
  recorders identical. Not measured on 5.9: an iPhone, Private Cloud Compute. The v5.9 rows that
  close only on a phone stay open until they are seen there.

`[evidence_level: release_state_verified (App Store Connect read 2026-12-02; gh release view; git ls-remote) and measured (LEDGER.md entries "Ask twice on 5.9's final code" and "Table questions on 5.9's final code"), confidence: exact for the release state, medium for one-run figures]`

## Where things stood (2026-11-21)

- **Live:** 5.8 on the Mac since 2026-11-20 and on iPhone and iPad since 2026-11-21, build 509, released
  automatically on Apple's approval. `Docs/SHIPPED_VERSION.json` is the per-platform record, and
  `Docs/RELEASE_NOTES.md` says what it holds: a new search model and reranker, citations that open their passage
  highlighted in every kind of document, tables kept whole, answers that keep working when you leave the app,
  watched folders, and a Mac app with a sidebar and its own Settings window.
- **Open:** nothing in source. The next source change needs a `## 5.9` heading in `CHANGELOG.md` first. Rows that
  close only on a phone or Mac stay open until they are seen there.
- **Being measured:** how much an answer varies between two identical runs, and why
  (`Docs/ai/plans/consistent-answers.md`). Nothing in the app changes until those numbers are in.

`[evidence_level: release_state_verified, confidence: exact, evidence_source: Docs/SHIPPED_VERSION.json (app_store 5.8 on both platforms, written by the release watcher from App Store Connect on 2026-11-21); App Store lookup currentVersionReleaseDate 2026-11-21T15:00:16Z]`

## Where things stood (2026-11-02)

5.8 was in preparation: citations that show their passage in every kind of document, watched folders, and a clearer plans screen.

## Where things stood (2026-10-26)

- **Live:** 5.7 on iPhone, iPad and Mac since 2026-10-22, build 487, released automatically on Apple's
  approval. `Docs/SHIPPED_VERSION.json` is the per-platform record. 5.7 is about getting things in and out
  of the app: JSON and JSON Lines import as records; very large text files and PDFs over 500 MB import a
  piece at a time and resume where they stopped; Shortcuts actions that return their results, with new
  actions for adding, finding, creating and opening; Siri that asks before using Private Cloud Compute;
  Spotlight, Visual Intelligence, Handoff, widgets, and the Mac menu bar and Services; files accepted through
  "Open in", paste and the share sheet; sharing an answer with its sources and exporting a conversation;
  every label in an answer opening its passage, and Deep Think and Maximum answers checked; a very large
  library no longer slowing launch, Chat and the first question. `Docs/USER_CHANGELOG.md` has each of these
  in plain words.
- **Open:** nothing in source. On 2026-10-26 the owner said 5.7 is where he stops for a while. The next
  source change needs a `## 5.8` heading in `CHANGELOG.md` first. On 2026-10-26, at his word ("i guess 5.8"),
  the roadmap was sorted: the 27 `To Do` rows and 6 `In Progress` rows whose work is not in the 5.7 build moved
  to `v5.8`; the 96 `In Progress` rows whose work shipped in build 487 stay on `v5.7` with `Shipped On` set, open
  until they are seen on his phone or Mac.
- **Next candidates** are the roadmap's Future Backlog rows, including the ones the 2026-09-26 retrieval
  audit filed (`Docs/AuditArtifacts/RAGArchitectureAudit_2026-09-26/README.md`).

`[evidence_level: release_state_verified, confidence: exact, evidence_source: Docs/SHIPPED_VERSION.json (app_store 5.7 on both platforms); App Store Connect read 2026-10-26, iOS 5.7 and macOS 5.7 READY_FOR_SALE with build 487]`

## The old page

The sections this file carried until 2026-09-29 (the v4.7 submission gate, instrumentation, the post-4.9
retrieval arc, near-term items, third-party local models, platform integration) were written before 5.0 and
are kept as a dated record in `Docs/Archive/ROADMAP_record_through_2026-09-29.md`.
