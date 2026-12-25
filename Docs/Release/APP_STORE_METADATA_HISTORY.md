# App Store metadata history

Every version of the App Store copy this repository has pushed, oldest at the bottom: release
notes per platform, promotional text, and the description, name, subtitle and keywords when they
changed. Reconstructed on 2026-09-14 from the git history of `fastlane/metadata/` and
`fastlane/metadata-ios/` (47 commits, 67 distinct file versions), at the owner's request.

**Why it exists.** `fastlane/metadata*` holds only the *current* copy; the moment a release is
staged, the previous release's text is gone from the working tree. `.claude/rules/user-facing-copy.md`
records what that cost: release notes drifted through three shapes because each one was written
without looking at the last. This file is the last one, and every one before it.

**How to use it.**

1. **Before writing a release's copy**, read the two most recent entries here. Match their shape
   and voice. `WHATS_NEW.md` and `Docs/USER_CHANGELOG.md` are the sources for the *content*; this
   file is the source for the *form*.
2. **When you write a release's copy**, copy the template below into the top of the "Versions"
   section and fill it in: version, platforms, the date it went live (from
   `Docs/SHIPPED_VERSION.json`, never from `CHANGELOG.md`'s heading, which is the version being
   prepared), the commit, and the text verbatim. Pre-commit enforces two things whenever
   `fastlane/metadata*` is staged (`scripts/enforce_docs_hook.sh`): this file is staged too, and it
   holds a `### <version>` heading for the version `Docs/SHIPPED_VERSION.json` says is being
   prepared. It also checks the shape of a staged `release_notes.txt` against the template: an
   intro paragraph, at least one ALL-CAPS section heading, `• ` bullets, under 4,000 characters;
   and `promotional_text.txt` under 170.
3. **Do not edit an old entry's text.** It is what the store showed. If it turns out to be wrong,
   add a dated note under it, as the 5.2 entry does.

**What it is not.** App Store Connect is the authority for what is live. This records what the
repo pushed and when; where the store may have shown something else, the entry says so.

`[evidence_level: code_verified, confidence: exact, evidence_source: git log -- fastlane/metadata fastlane/metadata-ios, 2026-04-15 to 2026-09-10; Docs/SHIPPED_VERSION.json _comment history for live dates; Docs/USER_CHANGELOG.md headings for release dates the marker file predates]`

## Template for the next version

The shape is the one 5.1 and 5.2 shipped in, which is the shape every future release keeps. Copy
this block to the top of "Versions, newest first" and replace the angle-bracket parts. Nothing
else about the block changes: not the field order, not the headings, not the code fences.

```markdown
### <X.Y>

- **Platforms:** <iOS, macOS | iOS only | macOS only>
- **Live:** <YYYY-MM-DD on both platforms, build <N> (`Docs/SHIPPED_VERSION.json`)> | not yet; records in PREPARE_FOR_SUBMISSION
- **Final release notes commit:** `<sha>` (<YYYY-MM-DD>)
- **Notes:** <what changed since the previous entry's copy, and any platform divergence; omit the line if nothing is worth saying>

**Release notes (`fastlane/metadata/`<, the macOS copy | , both platforms>):**

```text
<One or two sentences of plain prose saying what this release is about. No heading, no bullet.>


<SECTION NAME IN CAPS, A SHORT NOUN PHRASE>

• <One bullet per change: a full sentence or two, plain language, what a user notices first.>

• <Next bullet.>


<NEXT SECTION IN CAPS>

• <...>


<One closing line, the same every release unless the truth changed: "Everything still runs on your device." or the 5.2 form, "Everything except that one writing step still runs on your device.">
```

**Release notes (`fastlane/metadata-ios/`, `<sha>` <date>):** <only when iOS and macOS differ; otherwise delete this block and say "both platforms" above>

**Promotional text** (`<sha>`):

```text
<One or two sentences, at most 170 characters, naming the single thing a store visitor should know this release. No version number.>
```

**Description** (`<sha>`): <only when `description.txt` changed; otherwise delete this block>
```

**The rules the template encodes.**

- The release notes open with prose, never a heading, and close with the device line. Section
  headings are short noun phrases in capitals with two blank lines before them and one after.
  Bullets are `• ` (U+2022 and a space), each a complete sentence a user could act on, one per
  change, blank line between bullets. No em dashes anywhere in store copy; `bd70890` stripped them
  on 2026-07-28 and they have not come back.
- Sections are ordered by what a user notices first, not by subsystem. A correction to a claim in
  the previous release gets its own section, headed as such (5.2: "A CORRECTION FROM 5.1").
- Numbers only when measured, with the hardware named (5.2: "on an iPhone with the A18 Pro").
- Limits, from App Store Connect: release notes 4,000 characters, promotional text 170,
  description 4,000. `492bfc7` trimmed 4,972 to fit on 2026-06-10, after the fact.
- Per-platform notes exist only when the platforms genuinely differ (5.1, when iOS was two Mac
  releases behind). When they do not, one text in `fastlane/metadata/` and the same text in
  `fastlane/metadata-ios/`, and the entry says "both platforms". 5.2's divergence (the macOS copy
  rewritten on 2026-09-10, the iOS copy not) is the mistake this line exists to prevent.

`[evidence_level: code_verified, confidence: exact, evidence_source: the 5.1 and 5.2 entries below; scripts/enforce_docs_hook.sh metadata block; App Store Connect field limits as enforced by fastlane deliver]`

## The pieces that carry over (continuity)

Added 2026-11-03 at the owner's request, so each release reads like the last one and nothing is
invented fresh. The template above fixes the shape; this fixes the recurring wording. Each piece is
taken from copy that shipped. Change one only when the truth changed, and say so in the entry's
**Notes** line.

| Piece | Use | Shipped in |
|---|---|---|
| Opening line | "This one's about <one plain theme>." then one sentence naming the three or four biggest changes | 5.7 |
| Closing line | "Everything still runs on your device, unless you okay Apple's Private Cloud Compute." | 5.5, 5.6, 5.7 |
| Section names | Reuse before inventing: `YOUR DOCUMENTS`, `ANSWERS`, `YOUR LIBRARY`, `LARGE LIBRARIES`, `SHARING`, `SIRI, SHORTCUTS AND SPOTLIGHT`, `PLANS`, `PRIVATE CLOUD COMPUTE`, `GETTING STARTED`, and `ALSO` last for the small items | 5.5 to 5.7 |
| Section order | What a person notices first: their documents, then answers, then everything else, `ALSO` last | 5.6, 5.7 |
| Promotional text | "New in <X.Y>: <the theme>. <two to four things, plain nouns>. Needs Apple Intelligence." Under 170 characters | 5.7 |
| Bullets | What the person can now do or will notice, in their words ("You can drop a file..."), not the component's name | every release since 5.1 |
| Requirement | "Needs Apple Intelligence" in the promo; the device list (iPhone 15 Pro, iPhone 16 or later, M1 iPad or Mac) only where there is room | 5.6, 5.7 |

Never in store copy: em dashes, unmeasured numbers, or a feature the app doesn't have. The voice is
Gunnar's: plain, accountable, no hype words.

`[evidence_level: code_verified, confidence: exact, evidence_source: fastlane/metadata/en-US/release_notes.txt and promotional_text.txt at 3face1fb (5.7); the 5.4 to 5.6 entries below]`

## Current listing text, as of 2026-09-14 (the description was superseded in the repo on 2026-09-18; see the 5.3 entry below. This was the listing until 5.3 went live on 2026-09-18.)

The description, name and promotional text that `push_metadata` would send today. The description
changed eleven times between 2026-04-15 and 2026-09-02; the full sequence is in git and only the
current one is reproduced here.

**Name** (`fastlane/metadata/en-US/name.txt`, pinned `94f6546` 2026-08-31):


```text
OpenIntelligence
```

**Description** (`fastlane/metadata/en-US/description.txt`, last changed `a375fc8` 2026-09-02):

```text
You already have the answers. They're just buried in a 300-page manual, a folder of contracts, a semester of lecture recordings, or a codebase you inherited.

OpenIntelligence reads what you import and answers questions about it in plain language, with citations you can tap to see exactly where each claim came from. And when your files don't actually contain the answer, it tells you so instead of guessing confidently.

ANSWERS START IN YOUR FILES

Not in a chatbot's imagination. OpenIntelligence searches your library first, pulls the exact passages that matter, and only then writes, using Apple's on-device Apple Intelligence models. Requires an Apple Intelligence-capable device: iPhone 15 Pro or later, or an M1-or-later iPad or Mac, on iOS/iPadOS/macOS 26. Your device already had the intelligence. This gives it your knowledge, and rules of evidence.

WHAT YOU CAN DO

- Summarize long documents, recordings, or entire libraries.
- Compare claims and details across multiple sources.
- Find exact facts, dates, specifications, measurements, and table values.
- Ask follow-up questions without losing the sources or the thread.
- Choose Standard for quick factual work, Deep Think for multi-step questions, or Maximum for broader evidence synthesis.

BRING YOUR OWN MATERIAL

Import PDFs, Office documents, text and Markdown files, CSVs, code, images and scans, audio, or video. Pages, Numbers and Keynote files need to be exported to PDF first. OpenIntelligence extracts text, uses Vision OCR where needed, transcribes speech, and builds a searchable index for each library.

HOW ANSWERS ARE BUILT

Exact keyword matching and semantic search work together to retrieve the passages that matter. Apple Foundation Models turn those passages into a natural-language response. Then the app checks its own answer against the passages it actually used, so you can inspect what it's standing on instead of taking its word.

If the sources do not establish an answer, the app flags weak support or abstains. No confident filler.

WHERE YOUR FILES GO (AND DON'T)

Reading your files, searching them, and choosing what to cite all happen on your device, start to finish, before anything is written. On-device answers need no connection at all. On a plane, in a dead zone, in a locked-down office, your library still works. For longer, evidence-heavy questions on iOS, iPadOS or macOS 27, you can optionally allow Apple Private Cloud Compute to write the answer. The app shows you exactly what would be sent and asks you to approve it first, and Apple's servers keep nothing afterwards. Your material is never sent to a third-party AI provider.

ANSWERS YOU CAN INSPECT

Inline citations connect answers to their supporting pages and passages, one tap from claim to source. If you want more, response details go deeper: source snippets, retrieval quality, verification warnings, timing, and the route that actually produced the answer. The optional telemetry interface goes deeper when you want it and stays out of the way when you don't.

LIBRARIES THAT FIT YOUR WORK

Keep different subjects, projects, or clients in separate libraries. Choose Local Only or iCloud Drive for each library, and organize ongoing research in saved conversation threads. Siri and Shortcuts actions are available for common document and library workflows.

OpenIntelligence is built and maintained by one developer. Pro and Lifetime support directly fund continued development. To everyone already supporting the app: thank you. It has been a wild journey.

Privacy Policy: https://gunzino.me/openintelligence/privacy
```

**Promotional text**, both platforms (`a375fc8` 2026-09-02):

```text
Private Cloud Compute is on. Questions too big for the on-device model can be written on Apple's servers, after you approve exactly what would be sent.
```

## Versions, newest first

### 5.9.1

- **Platforms:** iOS, macOS
- **Live:** not yet.  Nothing is uploaded to App Store Connect, there is no 5.9.1 record there, and the owner hasn't read this text.
- **Final release notes commit:** none yet.  The text below is the working copy of 2026-12-25.
- **Notes:** the text has all of 5.9.1's work, the iCloud Sync work of 2026-12-25 included.  It leads with the advice to update every device that shares libraries, because 5.9 could delete files from iCloud.  3,982 characters on the Mac and 3,983 on iPhone and iPad, of 4,000.
- **Where the two differ:** the Mac's text has the Export Conversation line, and the one for iPhone and iPad has the VoiceOver line.  The unlock, recording, Just Once, Illustrate and two-windows lines name the platform's own devices.
- **Figures:** the actions that need an unlock, and the keyword search results in Japanese, Chinese and Thai, are in `Docs/ai/CLAIMS.json`.  The search results are 20 questions a language against one license text, with the keyword index alone, from a small program on a Mac.  The entries for 5.9's release notes left the register, because their text left the copy.
- **Promotional text:** unchanged from 5.9 on both platforms.
- **Languages, 2026-12-25:** the drafts in `fastlane/metadata-locales-draft/` for de-DE, fr-FR, es-ES, es-MX (a copy of es-ES), pt-BR, ja, zh-Hans and zh-Hant have 5.9.1's release notes on both platforms, and the description's three changed lines.  Each description also says the search models are English models, so finding the right passage is weaker in other languages.  Apple's own names for Private Cloud Compute, Apple Intelligence and iCloud Drive are used where Apple translates them.  To stay under 4,000 characters, the German, French, Spanish and Portuguese notes leave out the last bullets (ALSO, the partial answer, the conversation another device deleted, Local Only deletions, and in French also "#1 question"), and their descriptions leave out "No confident filler" and "It has been a wild journey".  They're drafts, machine-translated and not read by a native speaker, and they aren't in App Store Connect.  Promotional text is unchanged.
- **Description, 2026-12-25, both platforms:** three lines changed, because 5.9's said more than the app does.  With Always Allow on, the app sends without asking, and it can't promise to notice every question the files don't answer.  3,996 characters.

**Description lines that changed, as they read now:**

```text
- When your files don't contain the answer, it's built to say so instead of guessing.

- For longer, evidence-heavy questions on iOS, iPadOS or macOS 27, you can allow Apple Private Cloud Compute to do the writing. It asks first and says how much would be sent and why, unless you turn that off. Apple says its servers keep nothing afterwards.

Every plan runs the same model: Apple Intelligence on your device, Deep Think, and Private Cloud Compute if you allow it.
```

**The same lines in 5.9:**

```text
- When your files don't contain the answer, it says so instead of guessing.

- For longer, evidence-heavy questions on iOS, iPadOS or macOS 27, you can allow Apple Private Cloud Compute to do the writing. The app shows you how much would be sent and why, and asks you first. Apple says its servers keep nothing afterwards.

Every plan runs the same model: Apple Intelligence on your device, Deep Think, and Private Cloud Compute after you approve what is sent.
```

**Release notes (`fastlane/metadata/`, the macOS copy):**

```text
5.9.1 is mostly bug fixes, and keyword search in Japanese, Chinese and Thai is new.  In 5.9, Discard and Undo during an import or a rebuild could lose a document, and turning on iCloud Sync could remove a library.


THE SHORT VERSION

• If you use iCloud Sync, update the app on every device that shares your libraries.  In 5.9, if iCloud hadn't yet sent a device its list of documents, one sync there could delete from iCloud the files that device didn't know about.  I found it by reading the code and don't know of anyone it happened to.  A device still on 5.9 can do it.

• Files added right after you open the app no longer get passages cut in two.  The ones 5.9 cut stay that way until you delete the document and add its file again.  Rebuild doesn't fix them.

• Discard only takes out files that are still waiting, and Undo brings a document back with its file.  In 5.9, Discard could delete a finished document, and Undo could bring back only its entry in the list.

• 14 Siri and Shortcuts actions need your Mac unlocked now, like Ask My Documents, Find Passages and Export Conversation.  An automation that runs one while it's locked stops and asks for the unlock.


YOUR DOCUMENTS

• A rebuild keeps each document as it was until the new version is ready.  5.9 cleared it first, so one it couldn't read again was left empty.

• Files that failed to import, or that your plan has no room for, wait in the import panel until you decide.

• A file you opened from another app is offered again if the app closed before you answered.

• If your Mac isn't set to English, recordings in your language are transcribed in it.  5.9 took them for English.

• A scanned PDF page turned sideways is read whole, PowerPoint slides come in the order you see them, and a Word table with merged cells keeps its columns.  Documents you already imported keep the old reading until you delete and add them again.


ANSWERS

• Keyword search finds words in Japanese, Chinese and Thai.  I asked 20 questions in each about a license text, with keyword search alone, on a Mac.  The right passage came first for 18, 17 and 17 of them, where 5.9 got 0, 0 and 3.

• Searching for CO2 finds CO₂, and the other way round.

• Standard says so when a search finds nothing in your documents.  5.9 answered from what the model knows, with a No Sources label.

• A range is given whole.  Where the document says "30-35 psi", Deep Think or Maximum could answer "35 psi".

• Answers in Chinese, Japanese, Korean and Russian keep all their sentences, and the end of an answer isn't cut off.


PRIVATE CLOUD COMPUTE

• Just Once only covers the question you gave it for.  With two windows open and a question running in each, it could also send the other question there without asking.  I found that in the code and haven't seen it happen.

• On-Device covers every question.  Go Deeper, Siri, Shortcuts and questions about an image could still use Private Cloud Compute if you'd allowed it.

• Illustrate asks first on macOS 27, where Apple makes the picture on its servers.  5.9 didn't ask.


CHAT

• A message like "#1 question" no longer freezes the app.

• With two windows open, Stop or New Chat in one no longer ends the Deep Think or Maximum answer the other is writing.

• A long conversation keeps all its messages.  5.9 dropped the oldest ones.

• An answer you stopped, or that an error cut off, says it's partial.


ICLOUD SYNC

• Turning on iCloud Sync no longer removes a library that another device had deleted from iCloud.

• If another device deletes a conversation with messages only this one has, this one keeps it and tells you.

• A deletion in a Local Only library stays on this device.


ALSO

• You can save an exported conversation.  The Save panel didn't open, and nothing told you.

• A Maximum run that fails or that you stop isn't counted.  Go Deeper uses one now when Maximum is selected.


Everything still runs on your device, unless you approve Apple's Private Cloud Compute.
```

**Release notes (`fastlane/metadata-ios/`):**

```text
5.9.1 is mostly bug fixes, and keyword search in Japanese, Chinese and Thai is new.  In 5.9, Discard and Undo during an import or a rebuild could lose a document, and turning on iCloud Sync could remove a library.


THE SHORT VERSION

• If you use iCloud Sync, update the app on every device that shares your libraries.  In 5.9, if iCloud hadn't yet sent a device its list of documents, one sync there could delete from iCloud the files that device didn't know about.  I found it by reading the code and don't know of anyone it happened to.  A device still on 5.9 can do it.

• Files added right after you open the app no longer get passages cut in two.  The ones 5.9 cut stay that way until you delete the document and add its file again.  Rebuild doesn't fix them.

• Discard only takes out files that are still waiting, and Undo brings a document back with its file.  In 5.9, Discard could delete a finished document, and Undo could bring back only its entry in the list.

• 14 Siri and Shortcuts actions need your iPhone or iPad unlocked now, like Ask My Documents, Find Passages and Export Conversation.  An automation that runs one while it's locked stops and asks for the unlock.


YOUR DOCUMENTS

• A rebuild keeps each document as it was until the new version is ready.  5.9 cleared it first, so one it couldn't read again was left empty.

• Files that failed to import, or that your plan has no room for, wait in the import panel until you decide.

• A file you opened from another app is offered again if the app closed before you answered.

• If your iPhone or iPad isn't set to English, recordings in your language are transcribed in it.  5.9 took them for English.

• A scanned PDF page turned sideways is read whole, PowerPoint slides come in the order you see them, and a Word table with merged cells keeps its columns.  Documents you already imported keep the old reading until you delete and add them again.


ANSWERS

• Keyword search finds words in Japanese, Chinese and Thai.  I asked 20 questions in each about a license text, with keyword search alone, on a Mac.  The right passage came first for 18, 17 and 17 of them, where 5.9 got 0, 0 and 3.

• Searching for CO2 finds CO₂, and the other way round.

• Standard says so when a search finds nothing in your documents.  5.9 answered from what the model knows, with a No Sources label.

• A range is given whole.  Where the document says "30-35 psi", Deep Think or Maximum could answer "35 psi".

• Answers in Chinese, Japanese, Korean and Russian keep all their sentences, and the end of an answer isn't cut off.


PRIVATE CLOUD COMPUTE

• Just Once only covers the question you gave it for.  With two windows open on an iPad and a question running in each, it could also send the other question there without asking.  I found that in the code and haven't seen it happen.

• On-Device covers every question.  Go Deeper, Siri, Shortcuts and questions about an image could still use Private Cloud Compute if you'd allowed it.

• Illustrate asks first on iOS and iPadOS 27, where Apple makes the picture on its servers.  5.9 didn't ask.


CHAT

• A message like "#1 question" no longer freezes the app.

• With two windows open on an iPad, Stop or New Chat in one no longer ends the Deep Think or Maximum answer the other is writing.

• A long conversation keeps all its messages.  5.9 dropped the oldest ones.

• An answer you stopped, or that an error cut off, says it's partial.


ICLOUD SYNC

• Turning on iCloud Sync no longer removes a library that another device had deleted from iCloud.

• If another device deletes a conversation with messages only this one has, this one keeps it and tells you.

• A deletion in a Local Only library stays on this device.


ALSO

• A Maximum run that fails or that you stop isn't counted.  Go Deeper uses one now when Maximum is selected.

• VoiceOver says Send, Stop and Remove.


Everything still runs on your device, unless you approve Apple's Private Cloud Compute.
```

### 5.9

- **Platforms:** iOS, macOS
- **Live:** iPhone and iPad 2026-12-16 (11:49 PT), the Mac 2026-12-17, both with build 519 (App Store Connect READY_FOR_SALE, read 2026-12-17). Submitted for review 2026-12-16 with build 519 (23c4815b) on both platforms, release AFTER_APPROVAL: iOS submission a2742278-6783-4c8b-9ac0-7fc51b681bce, macOS 85fa42a4-2ca0-42ca-8f8c-073a274ee34f, both WAITING_FOR_REVIEW (read back through the API)
- **Final release notes commit:** 23c4815b (2026-12-16), the text submitted with build 519. Before that, the text below is the first copy for 5.9 (2026-12-01), from the drafts of 2026-11-30, in the repository at the owner's word ("Put drafts in the repo"). Nothing is uploaded to App Store Connect and the owner has not read it.
- **Notes:** every figure is in `BenchmarkRuns/LEDGER.md` (the ask-twice runs of 2026-11-23 and 24, the import run of 2026-11-30). Promotional text and description rewritten the same day (below), at the owner's word ("square all of those things off"; upload approved, with seven languages, when the checks pass).
- **Promotional text, 2026-12-01, both platforms:** "Tap a citation and your document opens with the exact words highlighted.  Ask about one document and only that document is read.  Needs Apple Intelligence." Two full sentences, no figures and no version number, as he chose for 5.8 ("the owner's pick", 2026-11-20); the second is 5.9's own.
- **Description, 2026-12-01:** `MEASURED IN 5.8` is `MEASURED`: 20 test questions asked twice in Standard and Deep Think, 89% of passages highlighted (5.8's result, named so), 86% of 515 import checks (445). The numbers-kept figure is gone because it was not measured again. 3,989 characters. Every figure is in `Docs/ai/CLAIMS.json`.
- **Languages, 2026-12-01:** de-DE, fr-FR, es-ES, pt-BR, ja, zh-Hans, zh-Hant in `fastlane/metadata-locales-draft/`, with release notes new that day; drafted by one agent and read against the English by another, not by a native speaker. Follow-up and "which document" detection match English questions only (`pointsBack`, `asksWhichDocument`), so those notes say English questions.
- **The manual fix line, 2026-12-03:** one YOUR DOCUMENTS bullet ("A manual printed in many languages gets the right page") added to the release notes in English and the seven languages, iOS and macOS, at the owner's word ("Yes, add it everywhere"), to ship with a new build in place of 514. Written by one agent and read against the English by a second, which found two errors (pt-BR lost "both"; es-ES used the Latin American past tense) and five phrasings, all applied; not read by a native speaker. The manual is not named (his work document). Claims entry `manual-right-page-notes`. Uploaded 2026-12-05 07:5x with `asc_push_copy.rb 5.9 --apply`, after every set passed on fc162189 (`BenchmarkRuns/2026-12-03-manual-fix`): read back 8 of 8 equal on each platform; build 515 attached the same morning.
- **Build 518's lines, 2026-12-16:** at the owner's "Ensure all update notes are good, what's new, release notes, etc", before 5.9 was submitted. Xcode Cloud run 518 was started before these lines existed, so the build submitted is the next run, whose What's New carries them. The release notes in English and the eight languages (es-MX included), iOS and macOS, gained four lines each: questions no longer wait on "Getting search ready" and an answer the source check can't back up shows Unverified (ANSWERS), the 8 GB iPad scanned-PDF import (YOUR DOCUMENTS, iOS) or closing the window quits the app (YOUR DOCUMENTS, macOS), and a crash report carries the whole report (ALSO). The opening line's "all of it is about the answers" became "most of it", since three of the new lines are not about answers. The iPad line says it was not tried on an 8 GB iPad, because it was not. Translations by the agent, read against the English by a second agent (it caught es and pt-BR quote marks, two Japanese lines missing "now" and a past tense lost in Chinese), not by a native speaker. Every locale is under 4,000 characters (the longest, fr-FR macOS, 3,846). The Unverified line names Deep Think and Maximum, and the macOS crash-report line says a mail app other than Mail gets the file shown in Finder. The in-app What's New gained the same four items, and the user changelog the iPad item.

**Release notes (`fastlane/metadata/`, the macOS copy, as of 2026-12-16; `fastlane/metadata-ios/` lacks the two Mac-only YOUR DOCUMENTS bullets (New Library and Delete, closing the window) and the crash line's Finder sentence, and has the 8 GB iPad bullet instead):**

```text
5.9 is a smaller update, and most of it is about the answers being right, and staying right when you ask again.


THE SHORT VERSION

• More right answers in Standard and Deep Think.  I asked 20 test questions twice in each mode.  Standard went from 95% right (38 of 40) to 98% (39 of 40) and Deep Think from 88% (35 of 40) to 100% (40 of 40).  Maximum got 95% (38 of 40), and it was 100% (40 of 40) before.  That's one set of 20 questions, in the iOS 27 Simulator.

• Asking about one document only reads that document.  Before this, an earlier answer in the chat could end up in the next one.  With an earlier chat kept, Standard went from 90% right (36 of 40) to 100% (40 of 40).


ANSWERS

• Ask About a Document, and a Siri or Shortcuts question about a document, no longer use the chat's earlier answers.

• A follow-up like "and when is it due?" still uses the earlier question, and the check on an answer only reads earlier turns when your question points back at them.

• A number counts as found only when the document says what that number is.  Asked about a warranty no document covers, Standard gave a value from somewhere else in 22% of tries (4 of 18).

• "Which document" answers name the document they came from, even when other documents are mentioned.

• Deep Think no longer opens with the words of its own instruction.  4% of answers did (13 of 360).

• Questions no longer wait a minute on "Getting search ready".  A first version of search is ready within a few seconds of opening the app, while the faster Neural Engine version gets ready behind it.

• A Deep Think or Maximum answer the source check backs none of now shows Unverified.


YOUR DOCUMENTS

• On the Mac, New Library and Delete Library work again.  In 5.8 they did nothing, because the questions they ask were never shown.

• Importing the same file twice writes the same summary.  Two imports used to get two different summaries, so two libraries with the same files didn't answer alike.

• Some PDF tables came in with their columns merged, so values sat under the wrong names.  More of them import whole now: 79% of 174 table checks on my eight test papers (137), up from 75% (131).

• A manual printed in many languages gets the right page.  On a 246-page manual with the same instructions in about 15 languages, "What page is cleaning on?" named the wrong page, and now Standard and Deep Think both name page 16, the English cleaning section.  Documents you already imported keep the old reading until you import them again.

• Closing the window quits the app, once anything it's still importing or writing is done.  It used to keep running in the menu bar with nothing that could quit it.  The menu bar panel has a Quit button now.


ALSO

• The privacy policy in the app and on my site covers 5.8 and 5.9, with a line about conversations.

• A crash report you email now has the whole report attached, and still none of your documents, questions or answers.  If your mail app isn't Mail, Finder shows you the file to attach.


Everything still runs on your device, unless you approve Apple's Private Cloud Compute.
```

### 5.8

- **Platforms:** iOS, macOS
- **Description, 2026-11-06:** the closing privacy line is `Privacy Policy: gunndamental.com/openintelligence/privacy/` (was `https://gunzino.me/...`; the scheme dropped to stay under 4,000 characters, since store text is not a link; which now 301-forwards after the domain move). App Store Connect's privacy URL field already reads gunndamental.com.
- **Live:** the Mac since 2026-11-20 (first read `READY_FOR_DISTRIBUTION` by the release watcher at 17:34 PT) and iPhone and iPad since 2026-11-21 07:00 PT (App Store lookup `currentVersionReleaseDate` 2026-11-21T15:00:16Z), build 509, released automatically on approval. Before that: submitted 2026-11-19 ~13:55 PT with build 506, pulled ~14:30 at the owner's word, and submitted again ~15:50 PT with build 509 (`8e148387`) on both platforms, release AFTER_APPROVAL, both WAITING_FOR_REVIEW (submissions 001409e4 iOS, f3ea2da1 macOS)
- **Rejected 2026-11-20, 02:51 (iOS) and 02:52 (macOS), Guideline 3.1.2 (Business: Payments, Subscriptions), by an automated check:** the submission offers auto-renewable subscriptions (Pro Monthly, Pro Annual) and the description had no functional link to the Terms of Use (EULA). The app uses Apple's standard EULA (the plans screen links it, `PlanUpgradeSheet.swift`), so the description now ends with `Terms of Use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/` under the privacy line. To stay under 4,000, the sentence "The optional telemetry interface goes deeper when you want it and stays out of the way when you don't." was cut, since the sentence before it already says response details go deeper. 3,981 characters. Written to both App Store Connect localizations (en-US, iOS and macOS) through the API on 2026-11-20 and read back equal; the URL answered HTTP 200. Build 509 is unchanged; resubmission is the owner's.
- **Promotional text, 2026-11-20, at the owner's word ("Update promo text to %s"):** the Standard result is given as a percentage with its count beside it, "right on 88% of test questions (15 of 17), up from 53% in 5.7" (15 of 17 is 88.2%, 9 of 17 is 52.9%; `Docs/USER_CHANGELOG.md`, "Measured against 5.7"), where both platforms read "right on 15 of 17 test questions where 5.7 got 9". 169 characters on the Mac and 168 on iPhone and iPad, limit 170. Written to both 5.8 localizations through the API while the version waited for review (promotional text can change without a new submission) and read back equal; both records still read `WAITING_FOR_REVIEW`. The release notes keep their counts: What's New cannot change while a version is in review.
- **Promotional text on iPhone and iPad, 2026-11-20 afternoon, at the owner's word ("talk about all the cool shit that's in this version instead of raw %s and even comparative numbers"):** the percentage text above was replaced on the iOS record only with four things the release holds and no figures: "New in 5.8: tap a citation to see the exact words, answers keep going when you leave the app, tables stay whole and search runs on a new model.  Needs Apple Intelligence." (170 characters, limit 170). Each is a line of the iOS release notes: a citation opening the document on the exact words, an answer that keeps going when you leave the app, tables kept whole, and the search model changed to IBM's Granite. Written to the iOS 5.8 localization through the API while it read `WAITING_FOR_REVIEW` and read back equal. The Mac record keeps the percentage text: Mac 5.8 was approved and went live the same day (`READY_FOR_DISTRIBUTION`, seen by the release watcher), and its text was not part of this ask. `Docs/ai/CLAIMS.json`'s `standard-88-promo` entry now names the Mac file only.
- **Promotional text on iPhone and iPad, 2026-11-20 evening, the owner's pick:** he called the four-item text above "still a pretty bad promo text" (a comma list, with the search model in it), and chose the second of three full-sentence versions: "The biggest update yet.  Tap a citation and your document opens with the exact words highlighted.  Leave mid-answer and it keeps working.  Needs Apple Intelligence." (164 characters). Two things from the iOS release notes, no version number and no figures: a citation opening the document with the exact words highlighted, and an answer that keeps working when you leave. Written to the iOS 5.8 localization through the API while it read `WAITING_FOR_REVIEW` and read back equal. The four-item text was on the record for about an hour and never on a live version.
- **Promotional text on the Mac, 2026-11-20 evening, at the owner's word ("Then yeah change mac too"), on the LIVE version:** Mac 5.8 was `READY_FOR_DISTRIBUTION` and its page showed "New in 5.8, the biggest update yet: a Mac app that works like one, and Standard right on 88% of test questions (15 of 17), up from 53% in 5.7.  Needs Apple Intelligence." from its release that day until this change. It now reads "The biggest update yet: a Mac app that works like one.  Tap a citation and your document opens with the exact words highlighted.  Needs Apple Intelligence." (155 characters): the Mac phrase from the text it replaces and the citation sentence the owner chose for iPhone, no version number and no figures. The PATCH on the live localization returned without error and the text read back equal, so promotional text is still editable on a live version (as on 2026-09-30). The percentage stays in the description's `MEASURED IN 5.8` section and in the release notes; `Docs/ai/CLAIMS.json`'s `standard-88-promo` entry is removed because no promotional text carries the claim now.
- **Custom product pages, 2026-11-21, at the owner's word (App Store pages, "Submit for review too"):** four new pages for iPhone and iPad, each with its own promotional text in the form he chose on 2026-11-20 (full sentences, no figures, no version number) and its own screenshot order, submitted for review at 03:20 PT in a submission of their own; the default page, the 5.8 version and the four older pages are unchanged. Exact words: "Tap a citation and your document opens with the exact words highlighted.  Every answer comes from your own files, with the passage it used.  Needs Apple Intelligence." Private files: "Ask about the files you wouldn't upload anywhere.  Nothing you import leaves your device unless you allow it, and it works in airplane mode.  Needs Apple Intelligence." Hard questions: "Choose how hard it thinks.  Standard answers fast, and Deep Think works through a multi-step question and checks every claim it lists.  Needs Apple Intelligence." New look: "The biggest update yet.  Settings has fewer, fuller pages, small tips show you around and every answer shows where it came from.  Needs Apple Intelligence." Ids, links, screenshots and every write: `Docs/Release/CUSTOM_PRODUCT_PAGES.md`.
- **Description, 2026-11-20, at the owner's word ("And description if possible, I love bullet points"):** the same claims as bullets under the same headings, and a new section, `MEASURED IN 5.8`, with three results from the release notes as percentages with their counts: Standard 88% of 17 mixed test questions (15), up from 53% in 5.7, one run each; 89% of cited passages highlighted over most of their length on 44 PDFs on a Mac, up from 58%; 85% of 515 import checks on eight test papers (439), up from 67% (344), and numbers kept 94%, up from 90%. `ANSWERS YOU CAN INSPECT` is folded into the first section (the inline-citation line) and `HOW ANSWERS ARE BUILT` (the response-details line); the device requirement is a bullet in the first section; the opening paragraph, "Not in a chatbot's imagination.", "Your device already had the intelligence...", the plans, the closing paragraph and the two links are unchanged. Sentences shortened to fit, with no claim withdrawn: "so you can inspect what it's standing on instead of taking its word" and "start to finish" are cut, "transcribes speech" reads "transcribed", "optionally allow" reads "allow". 3,989 characters. Written to both 5.8 localizations through the API while the version waited for review (a description edit was accepted in that state, measured the same day) and read back equal; both records still read `WAITING_FOR_REVIEW`. The section names a version, so it has to be measured again or removed for 5.9.
- **Release notes, 2026-11-20, at the owner's word (the notes were "hard to digest" and "not explained in a way that every crowd would understand"; "Yes" to the draft):** both platforms rewritten for a general reader and written to App Store Connect while the version waited for review, read back equal (3,980 characters for the Mac, 3,994 for iPhone and iPad; the 2026-11-19 text they replace is at `3d0276d6`). They open with `THE SHORT VERSION`, four bullets (more right answers, citations on the exact words, tables and numbers through import, the one-time rebuild), each bullet starts with what a person notices, and every result leads with its percentage and keeps its count: Standard 53% to 88% (9 to 15 of 17), Deep Think 65% to 82% (11 to 14), Maximum 53% to 82% (9 to 14); right document in the top five 53% to 79% (10 to 15 of 19); reranker 42% to 48% (103 to 119 of 246); Deep Think table questions 89% to 92% (47 to 49 of 53); Maximum table values 27% to 83% (8 to 25 of 30); import checks 67% to 85% (344 to 439 of 515); citations lost on the iPhone 29% (8 of 28). `A ONE-TIME REBUILD` is now `SEARCH`, and `MEASURED AGAINST 5.7` is the first bullet of the short version. Cut or shortened to fit, with each fact still in `Docs/USER_CHANGELOG.md`: "up to about 6,000 tokens at an 8K window", "no longer stops after 1,600 more characters" (now "Long answers no longer stop short"), "the badge agrees with Fact Check", "tokens per second is the answer's own writing speed", the Guide library "stays as it came", "a rebuild leaves your other devices alone", and on iPhone and iPad "says which step it's on". The What's New screen inside build 509 keeps the earlier wording.
- **Age rating, 2026-11-20, at the owner's word ("Yes"):** the two declarations Apple added on 2026-11-16 (its notice of 2026-11-02: required "when submitting an app update", and for every app by 2027-01-12) were empty on the 5.8 record and are now answered No through the API: Dating and Relationships (the app has none) and Shared Location (no location code in the app; the build's bundle reads `usesLocationServices` false). Read back false and false; the rating still computes 4+ and the record still reads `WAITING_FOR_REVIEW`. Found by `scripts/asc_submit_gate.py`, which now fails on an unanswered question.
- **Release notes corrected the same day, iPhone and iPad only:** `scripts/check_claims.py` (new that day; every figure in the store copy now points at its evidence in `Docs/ai/CLAIMS.json`) found no wrong figure and four sentences whose wording had drifted from what was measured, two of them from that morning's rewrite. On iPhone and iPad the Deep Think bullet now keeps its two results apart and names the window ("Reading more of what its searches cited, at an 8K window, it got 92% of 53 table questions right (49), up from 89% (47)"), and to make room "and rating is Apple's own sheet" and "and your first library is now Library 1" are cut; 3,982 characters, written and read back equal. **The Mac text could not be changed:** the Mac version had moved to `IN_REVIEW` and App Store Connect answered 409 (`Attribute 'whatsNew' cannot be edited at this time`), so the Mac keeps the morning's text, in which the Deep Think bullet joins the answer-first run (14 s; 46 against 45 of 53) with the 8K reading-limit run (49 against 47), "470 to 715 times an hour" reads as file rewrites where the count is library reloads, and the Atlas's "24 to 61 seconds" is an iPhone figure. Each figure is right; the notes on those entries in `Docs/ai/CLAIMS.json` say what the sentence should be. They go in if the Mac version becomes editable again, otherwise with 5.9.
- **Final release notes commit:** not yet committed; the text below is the working tree of 2026-11-19 (the previous text was the 2026-11-18 `8f63d7f8` notes and the 2026-11-17 promotional text)
- **Notes:** the first copy written for 5.8, built from `Docs/USER_CHANGELOG.md`'s 5.8 section and following "The pieces that carry over": the "This one's about" opening, the closing device line, reused section names (`GETTING STARTED` is new, for the tour and the guide library), and the promotional text's "New in X.Y:" form. The two platforms differ in two places: the watched folder's line (the Mac checks every few minutes while open, iPhone and iPad when the app opens) and the iPhone and iPad line about the Lock Screen and Watch card, which the Mac doesn't have. 2,535 characters for the Mac and 2,616 for iPhone and iPad, after the launch-freeze, rebuild, Atlas and two-window lines were added the same day; promotional text 159. Not pushed to App Store Connect.
- **Release notes, 2026-11-14:** a MEASURED AGAINST 5.7 block after the opening (15, 14 and 14 right of 17 like-for-like questions against 9, 11 and 9). 3,761 characters for the Mac, 3,631 for iPhone and iPad. Not pushed to App Store Connect.
- **Description, 2026-11-14:** the plans sentence now names watched folders and conversations for Pro and Lifetime, both gated in 5.8 and missing from it; "monthly or yearly" and "no renewal" were cut to fit. 3,993 of 4,000 characters, the same text for both platforms. Not pushed to App Store Connect.
- **Release notes, promotional text and description, 2026-11-17:** written again for what landed from 2026-11-15 to 2026-11-17 and for the context-window findings. ANSWERS gains one bullet per platform: Apple's two on-device models as its "Detecting available Apple Foundation Models" page gives them (AFM 3 Core 4K to 8K, AFM 3 Core Advanced 8K; fetched 2026-11-17), the hardware each copy names its measured window on (macOS: the owner's M3 Pro Mac, AFM 3 Core Advanced, 8,192; iOS: his iPhone 16 Pro Max, 4,096 on iOS 27.0.1 and 8,192 on iOS 27.2.1, with no claim about which release changed it), continuation past the old 1,600-character cap (`3fb31070`), the passage-shortening estimate that assumed 4,096 (`63ad336b`) and Model & Privacy naming the model (`9bd8c53a`). The iOS copy adds the resumed or flagged answer after iOS pauses the model (`3fb31070`) and the background sync close (`641c7aa9`); ALSO now carries the Settings regrouping (`fa81bf58`, `1231ab96`), the Mac's one-click route menu (`6ff765fa`) and its model name and page reading (`566241c3`, `3fb31070`) on macOS, and the left-edge swipe for Evidence Threads (`0e2a5bdc`) on iOS. To stay under 4,000, three clauses were shortened (the tips' "one at a time and only when they're useful", "not on every launch", and on iOS the citation line's three outcomes) and smaller ALSO items were merged; the facts behind them are unchanged in `Docs/USER_CHANGELOG.md`. A ONE-TIME REBUILD now has two blank lines before it, as the template asks. Nothing in Deep Think's final-step evidence budget is described, because that measurement is still running. 3,963 characters for the Mac and 3,970 for iPhone and iPad. Promotional text 158: "long answers that no longer stop at 1,600 characters" replaces the citations-only ending. Description 3,997: the device sentence reads "like iPhone 15 Pro or later or an M1-or-later iPad or Mac", because Apple's list (support.apple.com/en-us/121115, as `AppleIntelligenceCopy.supportedDevices` quotes it) also has the MacBook Neo and the A17 Pro and A20 Pro iPad mini, which the old wording ruled out. Not pushed to App Store Connect.
- **Notes, 2026-11-17:** several small changes share an ALSO bullet on each platform to keep the release notes under 4,000 characters; the facts behind each are in `Docs/USER_CHANGELOG.md`.
- **Release notes, 2026-11-19, 12:40:** the iPhone and iPad ON IPHONE AND IPAD bullet's first sentence, at the owner's word ("Yes, swap it"): every answer now keeps working in the background (`4bf4fb5e`) and a written answer is kept if iOS ends the app (`7abf10eb`), so "An answer iOS pauses when you leave resumes when you come back, or says it stopped early; on my iPhone a Standard answer had stalled 23 seconds after I left." became "An answer keeps working after you leave and finishes there when Apple Intelligence allows it, otherwise as soon as you're back, and a finished answer is never lost." 3,964 characters. The Mac notes have no such bullet.
- **Corrected 2026-11-17, after review:** the passage-shortening estimate is gone from the release notes, because it changes only a log line (the count compressed is `min(candidates, 5)` on every window, and the step runs only in Deep Think). The 1,600 sentence now says a continuation used to stop after 1,600 more characters and now runs on into the room the window leaves, since the cap limited what a continuation added, never the whole answer. On the Mac, ALSO says Device & Performance "shows your Mac's model name". Promotional text, both platforms: "long answers with room to finish" replaces "long answers that no longer stop at 1,600 characters". The ALSO bullets stay merged. 3,919 characters for the Mac and 3,924 for iPhone and iPad; promotional text 138 (`wc -m` in a UTF-8 locale, as above). Not pushed to App Store Connect.
- **Rewritten 2026-11-19, for submission:** at the owner's word that 5.8 is the biggest update since launch and its copy must show everything that changed with the measured numbers, both release notes were made dense rather than cut: each bullet carries several changes from `WHATS_NEW.md`'s `## 5.8`, and every figure is a count from `WHATS_NEW.md`, `CHANGELOG.md` or `BenchmarkRuns/LEDGER.md`. The reranker's 48% and 42% are now 119 and 103 of 246 (the ledger's 48.4% Core ML and 41.9% MiniLM with TinyBERT on QASPER 80, `2026-11-09-reranker-swap`). New figures: search's right document in the top five on 15 of 19 against 10; Deep Think 49 of 53 against 47 at an 8K window, and about 14 seconds sooner at the median from opening with the answer; Maximum's median 79 s against 117; citations marked over most of the passage 58% to 89% on 44 PDFs (Mac); numbers kept 90% to 94%; the Atlas's 24 to 61 s per open. The macOS copy adds ON THE MAC (the sidebar, the Settings window, the Documents table with its details pane, answer details beside the chat, the share menu, the Save panel, the Atlas window, from `CHANGELOG.md`'s "[UI] The Mac app is laid out as a Mac app" entry) and the Mac's 470 to 715 iCloud reloads an hour, two windows on one engine and the menu bar library picker; it drops "Chat no longer turns white when you tap its tab", since the Mac has no tabs now. The iOS copy adds ON IPHONE AND IPAD (an answer iOS pauses resumes, 23 s on his iPhone; imports keep going in the background; not closed while iCloud syncs; the Lock Screen and Watch card; the left-edge swipe; the X-Ray outline; portrait on iPhone) and 8 of 28 answers that had lost their citations on his iPhone. Both add the Guide library and Library 1, tokens per second, a list item's number staying with its subject, and Fact Check's "no". One line after MEASURED AGAINST 5.7 says the answer and search figures are from the iOS 27 Simulator unless a Mac (or, on iOS, his iPhone) is named. Promotional text now differs by platform: the Mac's names the Mac layout. 3,962 characters for the Mac and 3,957 for iPhone and iPad (`LC_ALL=en_US.UTF-8 wc -m`; in the C locale `wc -m` counts bytes, 3,996 and 3,991, which is where the 4,009 and 4,012 reported for the 2026-11-18 text came from: that text was 3,969 and 3,974 characters); promotional text 157 for the Mac and 156 for iPhone and iPad (`wc -m`, newline included). Description and keywords unchanged. `fastlane/review_notes/5.8.txt` written (1,120 characters); the dry run of `scripts/asc_listing_extras.rb 5.8` on 2026-11-19 said the notes on both records would be 5,111 characters against Apple's 4,000, so older versions' additions must come out of the notes on the record first. Not pushed to App Store Connect.
- **Rewritten 2026-11-13:** the 11-03 copy (55366647) left out everything since: the new search model and its one-time rebuild, the Granite reranker, table and number fidelity, citations on their exact words, Deep Think's changes, Quotes only, no blank answers, and the launch, Chat and sync fixes. The notes, promotional text and What's New below were written again from `Docs/USER_CHANGELOG.md` and `CHANGELOG.md`, every figure from a run record (the reranker's 49% against 42% on 246 questions, `BenchmarkRuns/2026-11-09-reranker-swap`; import checks 439 against 344 of 515, `BenchmarkRuns/2026-11-12-tables/tab-fin` and `2026-11-08-extraction-fidelity/before`). Checked with `gunnar-voice/lint.py --register notes`: no errors or warnings. Not pushed to App Store Connect.

**Release notes (`fastlane/metadata/`, the macOS copy):**

```text
5.8 is the biggest update since launch.  Answers are right more often, you can see exactly where each one came from, and on the Mac it now works like a Mac app.


THE SHORT VERSION

• More right answers.  On 17 test questions asked the same way in 5.7 and 5.8, Standard went from 53% right to 88% (9 to 15 of 17), Deep Think from 65% to 82% (11 to 14) and Maximum from 53% to 82% (9 to 14).  One run each, in the iOS 27 Simulator unless a Mac is named.

• Tap a citation and the document opens with the exact words highlighted.  On 44 PDFs on a Mac, 89% of passages were marked over most of their length, up from 58%.

• Tables and numbers survive import.  My eight test papers pass 85% of 515 import checks (439), up from 67% (344), and 94% of numbers are kept, up from 90%.

• One thing to know: each library rebuilds its search once, the first time you open it.  Nothing is imported again.


ON THE MAC

• A sidebar holds Chat, Documents, Atlas, Database, your libraries and your conversations.  Each area keeps its place, so an answer keeps going while you read something else.

• Settings is its own window, Documents is a sortable table with details beside it, answer details open beside the chat, and Share, Export and the Atlas map use the Mac's own menu, Save panel and window.

• Libraries no longer reload for no reason.  iCloud files were rewritten when nothing had changed, 470 to 715 times an hour on my Mac.  Two windows share one engine, the menu bar item asks any library, and a bigger Mac reads more scanned pages at once.


SEARCH

• Search finds the right document more often: in the top five for 79% of test questions (15 of 19), up from 53% (10).  It now uses IBM's Granite model in place of MiniLM, whose training data was licensed for research only.

• The passage holding the answer reached the top five on 48% of 246 research-paper questions (119), up from 42% (103), on a Mac.

• The one-time rebuild keeps your text and keeps your Mac awake until it's done.  If you share libraries over iCloud, update every device.


ANSWERS

• Deep Think opens with the answer, about 14 seconds sooner at the median, and got 92% of 53 table questions right (49), up from 89% (47).  It checks every claim it lists, and if you leave it finishes when you come back.

• Maximum reads the source passages themselves: 83% of 30 table values right (25), up from 27% (8), in 79 seconds at the median where it took 117.

• Long answers no longer stop short, and every answer keeps its citations.  On M3 or later Macs Apple's larger model has room for 8K tokens (8,192 on my M3 Pro), and Model & Privacy names the model you have.

• Fact Check is fairer: a list item's number stays with its subject, a "no" about something else doesn't count against an answer, and Needs Verification means a claim failed.

• Quotes only quotes your documents word for word, "which document" gets the file's name, a follow-up answers your latest question, and no answer is blank.


YOUR DOCUMENTS

• Tables stay whole under their column names, and faded scans, fine print and other scripts are read.

• On Pro and Lifetime a library can watch a folder: new files in it import by themselves.  It checks every few minutes while the app is open and never changes your originals.

• The guides have their own Guide library, which doesn't count toward your plan, and your first library is now Library 1.

• Several files no longer wait on each other, an import reads Complete once you can search it, and sync never deletes a document it can't place.


ALSO

• No launch freeze from a watched folder or iCloud, the Atlas no longer spends 24 to 61 seconds on every open, and "Getting search ready" happens once and says which step it's on.

• Settings has fewer, fuller pages, On-Device, Hybrid and PCC are one click, small tips show you around, plans are compared side by side, and rating is Apple's own sheet.


Everything still runs on your device, unless you approve Apple's Private Cloud Compute.
```

**Release notes (`fastlane/metadata-ios/`, the same working tree of 2026-11-19):**

```text
5.8 is the biggest update since launch.  Answers are right more often, you can see exactly where each one came from, and an answer keeps going when you leave the app.


THE SHORT VERSION

• More right answers.  On 17 test questions asked the same way in 5.7 and 5.8, Standard went from 53% right to 88% (9 to 15 of 17), Deep Think from 65% to 82% (11 to 14) and Maximum from 53% to 82% (9 to 14).  One run each, in the iOS 27 Simulator unless a Mac or my iPhone is named.

• Tap a citation and the document opens with the exact words highlighted.  On 44 PDFs on a Mac, 89% of passages were marked over most of their length, up from 58%.

• Tables and numbers survive import.  My eight test papers pass 85% of 515 import checks (439), up from 67% (344), and 94% of numbers are kept, up from 90%.

• One thing to know: each library rebuilds its search once, the first time you open it.  Nothing is imported again.


ON IPHONE AND IPAD

• An answer keeps working after you leave and finishes there when Apple Intelligence allows it, otherwise as soon as you're back.  A finished answer is never lost.

• Imports keep going in the background, and the app is no longer closed there while iCloud syncs.

• A finished import's card leaves the Lock Screen and your Watch when you open the app, a swipe in from the left opens Evidence Threads, the X-Ray outlines your chip itself on recent models, and iPhone stays upright.


SEARCH

• Search finds the right document more often: in the top five for 79% of test questions (15 of 19), up from 53% (10).  It now uses IBM's Granite model in place of MiniLM, whose training data was licensed for research only.

• The passage holding the answer reached the top five on 48% of 246 research-paper questions (119), up from 42% (103), on a Mac.

• The one-time rebuild keeps your text.  A large library takes a while and carries on in the background.  If you share libraries over iCloud, update every device.


ANSWERS

• Deep Think opens with the answer, about 14 seconds sooner at the median.  Reading more of what its searches cited, at an 8K window, it got 92% of 53 table questions right (49), up from 89% (47).  It checks every claim it lists.

• Maximum reads the source passages themselves: 83% of 30 table values right (25), up from 27% (8), in 79 seconds at the median where it took 117.

• Long answers no longer stop short, and every answer keeps its citations, where 29% on my iPhone had lost them (8 of 28).

• Apple's on-device model has room for 4K to 8K tokens, and its larger one 8K on iPhone Air, iPhone 17 Pro and 18 Pro, iPhone Duo and M4 or later iPads.  My iPhone 16 Pro Max read 4,096 on iOS 27.0.1 and 8,192 on iOS 27.2.1.  Model & Privacy names the model you have.

• Fact Check is fairer: a list item's number stays with its subject, a "no" about something else doesn't count against an answer, and Needs Verification means a claim failed.

• Quotes only quotes your documents word for word, "which document" gets the file's name, a follow-up answers your latest question, and no answer is blank.


YOUR DOCUMENTS

• Tables stay whole under their column names, and faded scans, fine print and other scripts are read.

• On Pro and Lifetime a library can watch a folder: new files in it import by themselves.  It checks each time you open the app and never changes your originals.

• The guides have their own Guide library, which doesn't count toward your plan.

• Several files no longer wait on each other, an import reads Complete once you can search it, and sync never deletes a document it can't place.


ALSO

• No launch freeze from a watched folder or iCloud, the Atlas no longer spends 24 to 61 seconds on every open, Chat no longer turns white, and "Getting search ready" happens once.

• Settings has fewer, fuller pages, small tips show you around, two iPad windows share one engine, and plans are compared side by side.


Everything still runs on your device, unless you approve Apple's Private Cloud Compute.
```

**Promotional text** (`fastlane/metadata/`, the macOS copy):

```text
The biggest update yet: a Mac app that works like one.  Tap a citation and your document opens with the exact words highlighted.  Needs Apple Intelligence.
```

**Promotional text** (`fastlane/metadata-ios/`):

```text
The biggest update yet.  Tap a citation and your document opens with the exact words highlighted.  Leave mid-answer and it keeps working.  Needs Apple Intelligence.
```

**Description** (both platforms; `fastlane/metadata-ios/en-US/description.txt` is a link to the macOS file):

```text
Ask a question about your own PDFs, contracts, lecture recordings or code, and get an answer with the exact passage it came from. Nothing you import leaves your device unless you allow it. Free to start, no account, no API key.

ANSWERS START IN YOUR FILES

Not in a chatbot's imagination.

- OpenIntelligence searches your library first and pulls the exact passages that matter.
- Only then does it write, in plain language, using Apple's on-device Apple Intelligence models.
- Inline citations connect every answer to its supporting pages and passages, one tap from claim to source.
- When your files don't contain the answer, it says so instead of guessing.
- Requires an Apple Intelligence-capable device, like iPhone 15 Pro or later or an M1-or-later iPad or Mac, on iOS/iPadOS/macOS 26.

Your device already had the intelligence. This gives it your knowledge, and rules of evidence.

MEASURED IN 5.8

- 88% of my 17 mixed test questions answered right in Standard (15 of 17), up from 53% in 5.7. One run each.
- 89% of cited passages highlighted over most of their length, across 44 PDFs on a Mac, up from 58%.
- 85% of 515 import checks passed on my eight test papers (439), up from 67%, and 94% of numbers kept, up from 90%.

WHAT YOU CAN DO

- Summarize long documents, recordings, or entire libraries.
- Compare claims and details across multiple sources.
- Find exact facts, dates, specifications, measurements, and table values.
- Ask follow-up questions without losing the sources or the thread.
- Choose Standard for quick factual work, Deep Think for multi-step questions, or Maximum for broader evidence synthesis.

BRING YOUR OWN MATERIAL

- PDFs, Office documents, text and Markdown files, CSVs and code.
- Images and scans, read with Vision OCR where needed.
- Audio and video, transcribed.
- Pages, Numbers and Keynote files: export to PDF first.

HOW ANSWERS ARE BUILT

- Exact keyword matching and semantic search work together to find those passages.
- Apple Foundation Models turn them into a natural-language response.
- The app then checks its own answer against the passages it actually used.
- If the sources do not establish an answer, it flags weak support or abstains. No confident filler.
- Response details show source snippets, retrieval quality, verification warnings, timing, and the route that produced the answer.

WHERE YOUR FILES GO (AND DON'T)

- Reading your files, searching them, and choosing what to cite all happen on your device, before anything is written.
- On-device answers need no connection at all. On a plane, in a dead zone, in a locked-down office, your library still works.
- For longer, evidence-heavy questions on iOS, iPadOS or macOS 27, you can allow Apple Private Cloud Compute to do the writing. The app shows you how much would be sent and why, and asks you first. Apple says its servers keep nothing afterwards.
- Your material is never sent to a third-party AI provider.

LIBRARIES THAT FIT YOUR WORK

- Separate libraries, each with its own searchable index, for different subjects, projects, or clients.
- Local Only or iCloud Drive (paid plans) for each library.
- Saved conversation threads for ongoing research.
- Siri and Shortcuts actions for common document and library workflows.

PLANS

Every plan runs the same model: Apple Intelligence on your device, Deep Think, and Private Cloud Compute after you approve what is sent.

- Free: 5 documents, 1 library, Maximum 3 times a day.
- Pro: no Maximum cap, 1,000 documents, 10 libraries, more conversations, watched folders.
- Lifetime, one payment: unlimited documents and conversations, 20 libraries, watched folders.

OpenIntelligence is built and maintained by one developer. Pro and Lifetime support directly fund continued development. To everyone already supporting the app: thank you. It has been a wild journey.

Privacy Policy: gunndamental.com/openintelligence/privacy/
Terms of Use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
```

### 5.7

- **Platforms:** iOS, macOS
- **Live:** 2026-10-22 on both platforms, build 487 (Xcode Cloud #487 from `8f9621b`), released automatically on Apple's approval (release AFTER_APPROVAL): macOS at 16:29:04 PT (the Mac version history on the App Store page) and iOS at 20:06:50 PT (the App Store lookup's currentVersionReleaseDate). Read back from App Store Connect on 2026-10-26: iOS 5.7 and macOS 5.7 both READY_FOR_SALE with build 487. Submitted for review that afternoon (below). The records were created 2026-10-09 and read through the App Store Connect API on 2026-10-12 at about 20:25 PT in PREPARE_FOR_SUBMISSION.
- **Final release notes commit:** the 2026-10-12 `[ci skip]` commit that adds this entry and `fastlane/review_notes/5.7.txt`
- **Fifth copy (2026-10-17):** the fourth copy with what was built since, at the owner's word ("Push both"): a cited point opening its PDF page with the passage highlighted, the plainer chat with Technical Details, sharing a web page or text to the app from any app, Scan into Library on the Lock Screen or the Action button (iPhone and iPad), the widget that shows the open library and the last answer (iPhone and iPad), Copy Link, the import queue's Pause button in the large-file line, and VoiceOver names for every switch and slider. To stay within the store's 4,000 characters on iPhone and iPad, the line about new libraries using the faster copy of the search model went (iPhone and iPad), the line about the step that passes over a repeated passage went from both, and several lines were shortened. 3,809 characters for the Mac and 3,985 for iPhone and iPad, as the store counts them. Pushed to the two 5.7 records on 2026-10-17 with `fastlane push_metadata version:5.7`, the Mac copy finishing at 22:40:08 PT and the iPhone and iPad copy at 22:40:22 PT (the iOS run swaps the iOS files in under a trap, and the Mac files' checksums matched afterwards); both runs exited 0 with `submit_for_review` false. Read back through the App Store Connect API right after: both records PREPARE_FOR_SUBMISSION, What's New and promotional text identical to the files. Nothing was submitted. The same evening the 5.7 iPhone record got its product page header and search result image (`scripts/asc_upload_listing_art.rb`, `Docs/ai/RUNBOOK.md`). `[evidence_level: measured, confidence: high, evidence_source: the two fastlane logs and the read-back]`
- **Sixth copy (2026-10-22):** rewritten, not appended, so the notes cover all of 5.7 (resumed imports, PDFs over 500 MB, Ask again, the Paused banner, label and search fixes, faster opening, one look across the app). iOS 3,945 characters, macOS 3,910; promotional text 169 characters on both platforms, leading with getting things in and out. Written at the owner's word ("fix all of that up, update those docs"); uploaded the same day and read back as identical to the repo at submission (below).

Submitted for review 2026-10-22 with build 487 on iOS (4c1e962d-2e21-43a4-b415-164587809746) and macOS (ae43affe-15f8-4f03-b58a-65e22d9b5a6b), both WAITING_FOR_REVIEW, with the sixth copy above read back as identical to the repo.
- **Fourth copy (2026-10-16):** the third copy with one line added at the end of ALSO for the accessibility work of 2026-10-16 (darker gray text, black or white words on colored labels, a deeper blue in light mode, and on iPhone and iPad text on Chat, Documents and Settings that grows with the text size; the Mac line leaves out the text size, which macOS does not have). 3,803 characters for the Mac and 3,923 for iPhone and iPad, as the store counts them. Pushed to the two 5.7 records on 2026-10-16 with `fastlane push_metadata version:5.7`: the Mac copy finishing at 08:43:51 PT, and, after Claude Code's permission check refused the next step as a production deploy, the iPhone and iPad copy at the owner's word ("yes push the iphone notes too"), finishing at 09:19:36 PT (the iOS run swaps the iOS files in under a trap, and the Mac files' checksums matched afterwards). Each log names its platform, `app_version` 5.7 and `submit_for_review` false. Read back through the App Store Connect API after each push: both records PREPARE_FOR_SUBMISSION, What's New and promotional text identical to the files. Nothing was submitted. `[evidence_level: measured, confidence: high, evidence_source: the two fastlane logs of 2026-10-16; a GET of each record's en-US appStoreVersionLocalization compared with the files]`
- **Third copy (2026-10-15):** the second copy with what was built after it: the import queue's Pause button, addresses, phone numbers, dates and amounts found anywhere in a document, Set Answer Mode and Get Settings in the list of new actions, the Lock Screen's Stop button for a long answer (iPhone and iPad), and Deep Think and Maximum answers checked like Standard ones. 3,693 characters for the Mac and 3,744 for iPhone and iPad. Pushed to the two 5.7 records on 2026-10-15 with `fastlane push_metadata version:5.7`, macOS finishing at 06:51:12 PT and iOS at 06:52:18 PT (the iOS run swaps the iOS files in under a trap, and the Mac files' checksums matched afterwards); each log names its platform and `app_version` 5.7, `fastlane/report.xml` held no failure after either, and nothing was submitted. Read back through the App Store Connect API right after: both records, still PREPARE_FOR_SUBMISSION, hold What's New and promotional text identical to the files (3,693 and 3,744 characters as the store counts them). The description, keywords, subtitle, promotional text and App Review's notes were not changed. `[evidence_level: measured, confidence: high, evidence_source: the two fastlane logs of 2026-10-15; fastlane/report.xml; a GET of each record's en-US appStoreVersionLocalization compared with the files]` The second copy below is kept as it was.
- **Second copy (2026-10-14):** written after the roadmap was reconciled and 5.7 had grown past the first copy: Siri asking before Private Cloud Compute, Spotlight and Visual Intelligence, dictation, the Mac menu bar and Services, Lock Screen progress, Handoff and conversation sync, Check a Claim, PDF export, and the evening's fixes (iCloud sending only changed files, the empty-vector check, MMR). 3,331 characters for the Mac and 3,362 for iPhone and iPad. Pushed to the two 5.7 records on 2026-10-14 with `fastlane push_metadata version:5.7`, macOS finishing at 22:19:07 PT and iOS at 22:19:30 PT (the iOS run swaps the iOS files in under a trap, and the Mac files' checksums matched afterwards); each log names its platform and `app_version` 5.7, `fastlane/report.xml` held no failure after either, and nothing was submitted. Read back through the App Store Connect API right after: both records, still PREPARE_FOR_SUBMISSION, hold What's New and promotional text identical to the files. The description, keywords, subtitle, promotional text and App Review's notes were not changed. The 2026-10-12 copy below is kept as it was. `[evidence_level: measured, confidence: high, evidence_source: the two fastlane logs of 2026-10-14; fastlane/report.xml; a GET of each record's en-US appStoreVersionLocalization compared with the files]`
- **Notes:** the first copy written for 5.7. It was pushed to the two 5.7 records on 2026-10-12 with `fastlane push_metadata version:5.7`, macOS at 20:11 PT and iOS at 20:16 PT (the swap procedure in `Docs/ai/RUNBOOK.md`); each log names its platform and `app_version` 5.7, and `fastlane/report.xml` held no failure after either. Nothing was submitted. The two platforms' notes differ in four places: iPhone and iPad say "Open in", the Mac says a file can be dropped on the app's icon; iPhone and iPad have the line about new libraries using the faster copy of the search model, which does not apply to the Mac; iPhone and iPad have "Touch and hold the app icon", the Mac has the keyboard shortcuts; and the Mac has "Copy works on the Mac". The description, keywords, subtitle and promotional text are unchanged from 5.6. The description is 3,997 of 4,000 characters, so it does not name JSON import, Shortcuts results or sharing, and adding any of them means cutting something. `fastlane/review_notes/5.7.txt` (946 characters) was appended to App Review's notes on both records with `scripts/asc_listing_extras.rb 5.7 --apply` (HTTP 200 for each), which took them from 3,042 to 3,990 characters of Apple's 4,000; a first draft of 1,431 characters did not fit. The next version's addition will not fit until the additions for versions already reviewed are taken out of those notes. Two lines describe behaviour that has been built and not yet seen where a person would use it, and each needs seeing before 5.7 is submitted: "Open in" on an iPhone or iPad, and dropping a file on the app's icon on a Mac. `[evidence_level: measured for the pushes and the character counts (the two fastlane logs and the script's output of 2026-10-12); code_verified for the two lines named last, confidence: high, evidence_source: fastlane/report.xml; scripts/asc_listing_extras.rb output; CHANGELOG.md, the "Open in" entry]`

**Release notes (`fastlane/metadata/`, the macOS copy):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records now, Shortcuts can search your library, add to it and make new libraries, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records.  Each record is its own passage, with its field names and its numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time.  An 88 MB file with 189,579 records took 2.8 GB of memory on an iPhone and iOS closed the app before it was a fifth done.  Now each piece is indexed and saved before the next one starts, and an interrupted import picks up where it was.

• You can drop a file on the app's icon, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept.  A cell that held only a small number, a year or a part code was dropped when the file was imported.

• Pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Keyword search covers every page of a large PDF.  A PDF over 10 MB that you imported before needs importing again.

• Recordings use Apple's newer transcriber, and pictures are described from the picture itself.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened and went through it again before the first question.  Now it's read once, and those steps work from an even sample.

• The Atlas opens and finishes on a very large library, and it names its clusters and axes from your own documents.  The names used to come from a built-in list of subjects, and they could change from one launch to the next.


SHORTCUTS AND SIRI

• Actions hand back what they found, so the next step of a shortcut can use the answer, its sources, your documents or your conversations.

• New actions: Find Passages, Add to Library, Create Library, Set Active Library, Open Library and Open Document.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• "Ask About a Document" only reads that document, and "Save a Web Page" downloads the page now.

• Keyboard shortcuts: Shift-Command-N starts a new conversation, Command-O adds documents, Command-F searches the library, and Command-] and Command-[ switch libraries.


SHARING

• A shared answer takes its sources with it, and the chat menu has Export Conversation, as Markdown or JSON Lines.

• Copy works on the Mac.  The Copy button under an answer showed "Copied" and copied nothing.


ANSWERS

• Sentences from your documents aren't cut in half before the model reads them.

• Numbers are checked as numbers.  An answer said a model had "2.5 billion" parameters, and it passed because another model in a table was named "Qwen-2.5-3B".  It doesn't pass now.


ALSO

• A notification when an import or a long answer is done, if you turn it on in Settings.

• Redeem a Code on the plans screen.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Release notes (`fastlane/metadata-ios/`, the same commit, 2026-10-12):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records now, Shortcuts can search your library, add to it and make new libraries, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records.  Each record is its own passage, with its field names and its numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time.  An 88 MB file with 189,579 records took 2.8 GB of memory on an iPhone and iOS closed the app before it was a fifth done.  Now each piece is indexed and saved before the next one starts, and an interrupted import picks up where it was.

• OpenIntelligence shows up under "Open in", and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept.  A cell that held only a small number, a year or a part code was dropped when the file was imported.

• Pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Keyword search covers every page of a large PDF.  A PDF over 10 MB that you imported before needs importing again.

• Recordings use Apple's newer transcriber, and pictures are described from the picture itself.

• New libraries on iPhone and iPad use the faster of the app's two copies of its search model.  A library you already have keeps the one it was built with.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened and went through it again before the first question.  Now it's read once, and those steps work from an even sample.

• The Atlas opens and finishes on a very large library, and it names its clusters and axes from your own documents.  The names used to come from a built-in list of subjects, and they could change from one launch to the next.


SHORTCUTS AND SIRI

• Actions hand back what they found, so the next step of a shortcut can use the answer, its sources, your documents or your conversations.

• New actions: Find Passages, Add to Library, Create Library, Set Active Library, Open Library and Open Document.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• "Ask About a Document" only reads that document, and "Save a Web Page" downloads the page now.

• Touch and hold the app icon for Ask, Add Document and Scan Document.


SHARING

• A shared answer takes its sources with it, and the chat menu has Export Conversation, as Markdown or JSON Lines.


ANSWERS

• Sentences from your documents aren't cut in half before the model reads them.

• Numbers are checked as numbers.  An answer said a model had "2.5 billion" parameters, and it passed because another model in a table was named "Qwen-2.5-3B".  It doesn't pass now.


ALSO

• A notification when an import or a long answer is done, if you turn it on in Settings.

• Redeem a Code on the plans screen.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Promotional text** (unchanged from 5.6, set 2026-10-07):

```text
Ask your own PDFs, contracts and notes, and see the passage each answer came from.  It needs Apple Intelligence: iPhone 15 Pro, iPhone 16 or later, or an M1 iPad or Mac.
```

**Second copy, release notes (`fastlane/metadata/`, the macOS copy, 2026-10-14):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, each with its field names and numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time, and an interrupted import picks up where it was.  An 88 MB file used to take 2.8 GB of memory on an iPhone, and iOS closed the app before it was a fifth done.

• You can drop a file on the app's icon, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened.  Now it's read once, and those steps work from an even sample.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Open Library, Open Document and Export Conversation.

• When a question from Siri needs Private Cloud Compute and you haven't said yes or no to it yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents in your libraries that mention what the camera sees.

• On the Mac: a menu bar icon, Ask and Add in the Services menu, and keyboard shortcuts, like Shift-Command-N for a new conversation and Command-O to add documents.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.

• Copy works on the Mac.  The Copy button under an answer showed "Copied" and copied nothing.


ANSWERS

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• The step that passes over a passage repeating one already picked never did anything before the model wrote.  It works now, so an answer sees more than one part of your documents.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Second copy, release notes (`fastlane/metadata-ios/`, 2026-10-14):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, each with its field names and numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time, and an interrupted import picks up where it was.  An 88 MB file used to take 2.8 GB of memory on an iPhone, and iOS closed the app before it was a fifth done.

• OpenIntelligence shows up under "Open in" from Files, Mail and the share sheet, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.

• New libraries on iPhone and iPad use the faster copy of the search model.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened.  Now it's read once, and those steps work from an even sample.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Open Library, Open Document and Export Conversation.

• When a question from Siri needs Private Cloud Compute and you haven't said yes or no to it yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents in your libraries that mention what the camera sees.

• Touch and hold the app icon for Ask, Add Document and Scan Document, add the widget to the Home Screen or the Lock Screen, and long answers show their progress there too.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.


ANSWERS

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• The step that passes over a passage repeating one already picked never did anything before the model wrote.  It works now, so an answer sees more than one part of your documents.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Third copy, release notes (`fastlane/metadata/`, the macOS copy, 2026-10-15):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, each with its field names and numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time, and an interrupted import picks up where it was.  An 88 MB file used to take 2.8 GB of memory on an iPhone, and iOS closed the app before it was a fifth done.  The import queue has a Pause button now too.

• You can drop a file on the app's icon, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Addresses, phone numbers, dates and amounts are found anywhere in a document now, not only in its tables.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened.  Now it's read once, and those steps work from an even sample.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Set Answer Mode, Get Settings, Open Library, Open Document and Export Conversation.

• When a question from Siri needs Private Cloud Compute and you haven't said yes or no to it yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents in your libraries that mention what the camera sees.

• On the Mac: a menu bar icon, Ask and Add in the Services menu, and keyboard shortcuts, like Shift-Command-N for a new conversation and Command-O to add documents.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.

• Copy works on the Mac.  The Copy button under an answer showed "Copied" and copied nothing.


ANSWERS

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• The step that passes over a passage repeating one already picked never did anything before the model wrote.  It works now, so an answer sees more than one part of your documents.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.

• Deep Think and Maximum answers get the same checks a Standard answer does, and Deep Think keeps its full answer instead of swapping it for one short line that can be wrong.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Third copy, release notes (`fastlane/metadata-ios/`, 2026-10-15):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, each with its field names and numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time, and an interrupted import picks up where it was.  An 88 MB file used to take 2.8 GB of memory on an iPhone, and iOS closed the app before it was a fifth done.  The import queue has a Pause button now too.

• OpenIntelligence shows up under "Open in" from Files, Mail and the share sheet, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Addresses, phone numbers, dates and amounts are found anywhere in a document now, not only in its tables.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.

• New libraries on iPhone and iPad use the faster copy of the search model.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened.  Now it's read once, and those steps work from an even sample.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Set Answer Mode, Get Settings, Open Library, Open Document and Export Conversation.

• When a question from Siri needs Private Cloud Compute and you haven't said yes or no to it yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents in your libraries that mention what the camera sees.

• Touch and hold the app icon for Ask, Add Document and Scan Document, add the widget to the Home Screen or the Lock Screen, and long answers show their progress there too, with a Stop button.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.


ANSWERS

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• The step that passes over a passage repeating one already picked never did anything before the model wrote.  It works now, so an answer sees more than one part of your documents.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.

• Deep Think and Maximum answers get the same checks a Standard answer does, and Deep Think keeps its full answer instead of swapping it for one short line that can be wrong.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Fourth copy, release notes (`fastlane/metadata/`, the macOS copy, 2026-10-16):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, each with its field names and numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time, and an interrupted import picks up where it was.  An 88 MB file used to take 2.8 GB of memory on an iPhone, and iOS closed the app before it was a fifth done.  The import queue has a Pause button now too.

• You can drop a file on the app's icon, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Addresses, phone numbers, dates and amounts are found anywhere in a document now, not only in its tables.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened.  Now it's read once, and those steps work from an even sample.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Set Answer Mode, Get Settings, Open Library, Open Document and Export Conversation.

• When a question from Siri needs Private Cloud Compute and you haven't said yes or no to it yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents in your libraries that mention what the camera sees.

• On the Mac: a menu bar icon, Ask and Add in the Services menu, and keyboard shortcuts, like Shift-Command-N for a new conversation and Command-O to add documents.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.

• Copy works on the Mac.  The Copy button under an answer showed "Copied" and copied nothing.


ANSWERS

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• The step that passes over a passage repeating one already picked never did anything before the model wrote.  It works now, so an answer sees more than one part of your documents.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.

• Deep Think and Maximum answers get the same checks a Standard answer does, and Deep Think keeps its full answer instead of swapping it for one short line that can be wrong.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.

• Easier to read: darker gray text, black or white words on colored labels, and a deeper blue in light mode.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Fourth copy, release notes (`fastlane/metadata-ios/`, 2026-10-16):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, each with its field names and numbers kept exactly as the file has them.

• Very large text and JSONL files import a piece at a time, and an interrupted import picks up where it was.  An 88 MB file used to take 2.8 GB of memory on an iPhone, and iOS closed the app before it was a fifth done.  The import queue has a Pause button now too.

• OpenIntelligence shows up under "Open in" from Files, Mail and the share sheet, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Addresses, phone numbers, dates and amounts are found anywhere in a document now, not only in its tables.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.

• New libraries on iPhone and iPad use the faster copy of the search model.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages in one library, the app read all of it twice every time it opened.  Now it's read once, and those steps work from an even sample.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Set Answer Mode, Get Settings, Open Library, Open Document and Export Conversation.

• When a question from Siri needs Private Cloud Compute and you haven't said yes or no to it yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents in your libraries that mention what the camera sees.

• Touch and hold the app icon for Ask, Add Document and Scan Document, add the widget to the Home Screen or the Lock Screen, and long answers show their progress there too, with a Stop button.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.


ANSWERS

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• The step that passes over a passage repeating one already picked never did anything before the model wrote.  It works now, so an answer sees more than one part of your documents.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.

• Deep Think and Maximum answers get the same checks a Standard answer does, and Deep Think keeps its full answer instead of swapping it for one short line that can be wrong.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.

• Easier to read: darker gray text, black or white words on colored labels, a deeper blue in light mode, and text on Chat, Documents and Settings that grows with your text size.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```


**Fifth copy, release notes (`fastlane/metadata/`, the macOS copy, 2026-10-17):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, with their field names and numbers kept as they are.

• Very large text and JSONL files import a piece at a time, an interrupted import picks up where it was, and the import queue has a Pause button.

• You can drop a file on the app's icon, and the Documents screen has a Paste button for a copied file, a web address or text.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Addresses, phone numbers, dates and amounts are found anywhere in a document now, not only in its tables.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages, the app read them all twice at every launch, and now it's once.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Set Answer Mode, Get Settings, Open Library, Open Document and Export Conversation.

• If a question from Siri needs Private Cloud Compute and you haven't decided yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents that mention what the camera sees.

• On the Mac: a menu bar icon, Ask and Add in the Services menu, and keyboard shortcuts, like Shift-Command-N for a new conversation and Command-O to add documents.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.

• Copy Link on a document or a library opens it in the app on your other devices, or the App Store where it isn't.

• Copy works on the Mac.  The Copy button under an answer showed "Copied" and copied nothing.


ANSWERS

• Tap a point in an answer and the PDF it came from opens on that page, with the passage highlighted.

• The chat is plainer to look at.  Technical Details, under ⋯ or in Settings, brings back the stats and every step, and it stays on if you've used the app before.

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.

• Deep Think and Maximum answers get the same checks a Standard answer does, and Deep Think keeps its full answer instead of swapping it for one short line that can be wrong.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.

• Easier to read: darker gray text, black or white words on colored labels, and a deeper blue in light mode.  VoiceOver names every switch and slider.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Fifth copy, release notes (`fastlane/metadata-ios/`, 2026-10-17):**

```text
This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.


YOUR DOCUMENTS

• JSON and JSONL files import as records, with their field names and numbers kept as they are.

• Very large text and JSONL files import a piece at a time, an interrupted import picks up where it was, and the import queue has a Pause button.

• Share a web page or text to OpenIntelligence from any app, send it files with "Open in", or tap Paste on the Documents screen for a copied file, address or text.

• Scan into Library on the Lock Screen or the Action button takes a page without unlocking.

• Numbers in tables are kept, pages in Greek, Chinese, Arabic and other scripts keep their text, and text files that aren't UTF-8 come in readable.

• Addresses, phone numbers, dates and amounts are found anywhere in a document now, not only in its tables.

• An import stops and says so if the search model comes back empty, and a document that went missing from search is rebuilt when you open its library.


LARGE LIBRARIES

• A very large library doesn't hold the app up.  With 144,247 passages, the app read them all twice at every launch, and now it's once.

• The Atlas opens on a very large library, and it names its clusters and axes from your own documents.


SIRI, SHORTCUTS AND SPOTLIGHT

• Actions hand back what they found, so the next step of a shortcut can use the answer and its sources.  "Ask My Documents" and "Ask a Library" have a Mode menu.

• New actions: Find Passages, Check a Claim, Add to Library, Create Library, Set Active Library, Set Answer Mode, Get Settings, Open Library, Open Document and Export Conversation.

• If a question from Siri needs Private Cloud Compute and you haven't decided yet, the app comes up and asks first.

• Spotlight keeps your documents until you delete them, and tapping one opens it.  Visual Intelligence lists the documents that mention what the camera sees.

• Touch and hold the app icon for Ask, Add Document and Scan Document, add the widgets to the Home Screen or the Lock Screen (one shows the library you have open and your last answer), and long answers show their progress there too, with a Stop button.


SHARING

• A shared answer takes its sources with it, Image makes a card of an answer to post, and Export Conversation saves a conversation as Markdown, JSON Lines or PDF.

• Copy Link on a document or a library opens it in the app on your other devices, or the App Store where it isn't.


ANSWERS

• Tap a point in an answer and the PDF it came from opens on that page, with the passage highlighted.

• The chat is plainer to look at.  Technical Details, under ⋯ or in Settings, brings back the stats and every step, and it stays on if you've used the app before.

• Ask out loud: the chat field has a microphone, and dictation runs on your device.

• Sentences from your documents aren't cut in half before the model reads them, numbers are checked as numbers, and a code like E1 counts as a keyword.

• Deep Think and Maximum answers get the same checks a Standard answer does, and Deep Think keeps its full answer instead of one short line that can be wrong.


ALSO

• Handoff, and conversations in an iCloud library sync with it.  iCloud only sends a library's files when they change.

• A notification when an import or a long answer is done, if you turn it on.  On iOS 27 and macOS 27 the app can offer to email me a crash report, and it only goes anywhere if you send it.

• Redeem a Code on the plans screen.

• Easier to read: darker gray text, black or white words on colored labels, a deeper blue in light mode, and text on Chat, Documents and Settings that grows with your text size.  VoiceOver names every switch and slider.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

### 5.6

- **Platforms:** iOS, macOS
- **Live:** 2026-10-08 on both platforms, build 485: macOS at 13:18:29 PT and iOS at 13:18:35 PT, each released through the App Store Connect API at the owner's word ("go ahead and release them") after Apple approved both that day (each request returned 201 and both records read READY_FOR_SALE seconds later). Submitted for review on both platforms on 2026-10-07 at 21:51 PT with build 485 (Xcode Cloud #485 from `2bee971`), release MANUAL, at the owner's word ("get it into review for both MacOS and iOS"): iOS submission `bb5c00b8-1ba3-40f4-859a-e6fb8b449a39` on version `cc6721c1-c796-4802-a45b-be1c6deb9616`, macOS submission `af0c0bb9-5e6d-4c06-a945-fdfd1140cc49` on version `7120f818-f7fd-48ad-95f7-8d14d539469c`; both records read WAITING_FOR_REVIEW afterwards (records created by the owner 2026-10-01)
- **Final release notes commit:** the 2026-10-07 `[ci skip]` commit that adds the YOUR LIBRARY section and `fastlane/review_notes/5.6.txt`; `7236c8a` (2026-10-07) wrote the rest
- **Notes:** the promotional text is the first to say who the app is for and what it needs, and it replaced a release note. It was set through the App Store Connect API at the owner's word on 2026-10-07 at 08:13 PT, on the live 5.5 records and the 5.6 records, both platforms, each PATCH returning 200 and read back equal. The release notes were written before any device check of the fixes they describe; they are to be re-read against the owner's phone run before anything is pushed or submitted. On 2026-10-07 at 21:47 PT, before the submission, the notes gained one section, YOUR LIBRARY, for the rebuild-banner fix in `2bee971`, which build 485 carries and the first draft predates; it was the one later change seen on a device (the owner's iPhone log, 20:52 to 20:56 PT: a new library recorded its fingerprint and four questions raised no rebuild flag). The Deep Think change in the same commit is left out of store copy because no Deep Think question had run on a device. The ten original fixes had no device run sheet when the owner said to submit; release is MANUAL, so nothing in these notes is public until he releases. `scripts/asc_prepare_release.rb 5.6 485 --apply` attached the build and wrote What's New, the description and the keywords on both platforms, and `scripts/asc_listing_extras.rb 5.6 --apply` appended `fastlane/review_notes/5.6.txt` to the App Review notes (2,183 to 3,042 characters, HTTP 200 on each) and changed nothing else. One text for both platforms: the last bullet names iPhone and iPad because the Mac draws the hardware readout inside its window.

**Release notes (`fastlane/metadata/`, both platforms):**

```text
This one's about your first few answers.  The citations open now, numbers and times come through the way your document wrote them, and the Verified badge only shows when a check actually ran and passed.


ANSWERS

• The citations in an answer open now.  An answer cites its sources as [S1], [S2] and so on, and tapping one did nothing.

• Numbers and times stay the way your document wrote them.  A cleanup step rebuilt every answer and split it at every period, so "$300.00" came out with a space in the middle and "10:00 p.m." lost its "m."

• Two facts don't get merged into one.  That same cleanup could treat "E1 is an open circuit" and "E2 is a short circuit" as one sentence said twice and drop one of them.

• Answers stop ending with a line from my own prompt.

• No more asterisks in Fact Check, or "###" and "**" while an answer's being written.


THE VERIFIED BADGE

• Verified means a check ran and passed.  It used to show on answers whose checks failed or never ran.  Now an answer says Verified, Unverified or Not Checked.

• A right answer doesn't get "Verification failed" under it when the claim check already supported every sentence.


YOUR LIBRARY

• A healthy library isn't told to rebuild its search index.  The Documents tab could say "This library needs its search index rebuilt" after you imported a file and asked one question, and say it again after you tapped Rebuild.


PRIVATE CLOUD COMPUTE

• In Deep Think and Maximum, "Just Once" on the consent sheet carried over to your next question.  Now it covers one question.


GETTING STARTED

• The app tells you when your device can't run Apple Intelligence, or when it's turned off or still downloading, and what still works without it.

• An empty library doesn't suggest questions it can't answer.

• On iPhone and iPad, the hardware readout waits until you're past the welcome screen.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Promotional text** (`7236c8a`; live in App Store Connect since 2026-10-07 08:13 PT):

```text
Ask your own PDFs, contracts and notes, and see the passage each answer came from.  It needs Apple Intelligence: iPhone 15 Pro, iPhone 16 or later, or an M1 iPad or Mac.
```

### 5.5

- **Platforms:** iOS, macOS
- **Live:** 2026-09-30 on both platforms, build 483: iOS at 06:31 PT and macOS at 10:14 PT, each released through the App Store Connect API at the owner's word. Submitted for review on both platforms on 2026-09-29 at 11:31 PT with build 482, release MANUAL (iOS `d7b9bb32-0694-41fc-9692-75cc63cb4a7f`, macOS `73bc0eaa-c670-479c-941e-b75998ac0142`, created by the owner 2026-09-25); pulled from review by the owner the same afternoon, while still waiting, to carry the plans screen's comparisons, and resubmitted with the build that carries them (see `Docs/SHIPPED_VERSION.json`)
- **Final release notes commit:** the 2026-09-29 commit that adds the PLANS section and changes the first line to "One fix and lower prices this time."; an earlier 2026-09-29 commit changed the closing line and the description, and the 2026-09-28 commit wrote the rest
- **Notes:** one user-facing fix so far, the "how much" extractor change. Written in the owner's voice, and it says what the fix does not do: re-asked on the Mac on 2026-09-26, Deep Think still answered the notice question "at least 30 days" where the lease says 60, marked Verified. The closing line is rewritten, because "that one writing step" had pointed at nothing since 5.3. The promotional text replaces 5.4's, which described 5.3's changes; the live 5.4 records carry the sale line until `openintelligence-end-lifetime-sale` runs on 2026-09-30. On 2026-09-29 the closing line became "unless you okay Apple's Private Cloud Compute", because with Private Cloud Compute chosen in the model picker, Deep Think and Maximum send their reasoning passes there too, not only the final writing step (`AgenticOrchestrator.swift:9000-9014`). The description stopped offering iCloud Drive sync to every plan (it is Pro and Lifetime, `WorkspaceSyncService.swift:411-413`) and says Private Cloud Compute can "do the writing" for the same reason as the closing line. Build 482 adds a subscription fix with no store note: a Pro subscription gives Pro while it is active, and nobody who already had Lifetime loses it. The text submitted with build 482 opened "One fix this time." and had no PLANS section; it was never shown on the store. The PLANS section states US prices; Pro's bullet dates them October 1, and Lifetime's has no date and is true from 2026-09-30. It says other countries are "lower in most", because Pro Annual drops in 161 storefronts and Pro Monthly in 166, with the rest unchanged.

**Release notes (`fastlane/metadata/`, both platforms):**

```text
One fix and lower prices this time.  A "how much" question could get answered with a number from a totally different document, with a Verified badge on it.


ANSWERS

• On my Mac, "How much notice do I have to give before I move out?" came back "1 lb." from an air fryer manual, marked Verified.  Any "how much" made the app treat every measurement it found as a possible answer, and a weight like "1 lb" could pass for a liquid.  Now it only goes looking for a volume when you ask about fuel, gas, oil, coolant or a tank, or what something holds, so that question goes to the model instead.

• The model still got that one wrong on my Mac (it said at least 30 days, the lease says 60) and still marked it Verified, so I'm not done with it.

• When you ask how much something holds, a capacity written without a space, like "4.5L", counts as liters now.


PLANS

• From October 1, Pro is $4.99 a month or $24.99 a year in the US, down from $5.99 and $29.99, and it's lower in most other countries too.  If you're already subscribed, you renew at the lower price automatically.

• Lifetime is $49.99, down from its $59.99 regular price, and it's just called Lifetime now.

• The plans screen shows what Annual saves over twelve months of Monthly and what it works out to per month, and it says when Lifetime costs less than a year of Monthly, all from your own App Store's prices.


Everything still runs on your device, unless you okay Apple's Private Cloud Compute.
```

**Promotional text** (2026-09-28):

```text
You can type again the moment an answer's written, most Deep Think and Maximum answers stream, and "how much" questions stop grabbing numbers from the wrong document.
```

**Description** (`fastlane/metadata/en-US/description.txt`, 2026-09-29):

```text
Ask a question about your own PDFs, contracts, lecture recordings or code, and get an answer with the exact passage it came from. Nothing you import leaves your device unless you allow it. Free to start, no account, no API key.

OpenIntelligence reads what you import and answers in plain language, with citations you can tap to see where each claim came from. When your files don't contain the answer, it says so instead of guessing.

ANSWERS START IN YOUR FILES

Not in a chatbot's imagination. OpenIntelligence searches your library first, pulls the exact passages that matter, and only then writes, using Apple's on-device Apple Intelligence models. Requires an Apple Intelligence-capable device: iPhone 15 Pro or later, or an M1-or-later iPad or Mac, on iOS/iPadOS/macOS 26. Your device already had the intelligence. This gives it your knowledge, and rules of evidence.

WHAT YOU CAN DO

- Summarize long documents, recordings, or entire libraries.
- Compare claims and details across multiple sources.
- Find exact facts, dates, specifications, measurements, and table values.
- Ask follow-up questions without losing the sources or the thread.
- Choose Standard for quick factual work, Deep Think for multi-step questions, or Maximum for broader evidence synthesis.

BRING YOUR OWN MATERIAL

Import PDFs, Office documents, text and Markdown files, CSVs, code, images and scans, audio, or video. Pages, Numbers and Keynote files need to be exported to PDF first. OpenIntelligence extracts text, uses Vision OCR where needed, transcribes speech, and builds a searchable index for each library.

HOW ANSWERS ARE BUILT

Exact keyword matching and semantic search work together to retrieve the passages that matter. Apple Foundation Models turn those passages into a natural-language response. Then the app checks its own answer against the passages it actually used, so you can inspect what it's standing on instead of taking its word.

If the sources do not establish an answer, the app flags weak support or abstains. No confident filler.

WHERE YOUR FILES GO (AND DON'T)

Reading your files, searching them, and choosing what to cite all happen on your device, start to finish, before anything is written. On-device answers need no connection at all. On a plane, in a dead zone, in a locked-down office, your library still works. For longer, evidence-heavy questions on iOS, iPadOS or macOS 27, you can optionally allow Apple Private Cloud Compute to do the writing. The app shows you how much would be sent and why, and asks you first. Apple says its servers keep nothing afterwards. Your material is never sent to a third-party AI provider.

ANSWERS YOU CAN INSPECT

Inline citations connect answers to their supporting pages and passages, one tap from claim to source. If you want more, response details go deeper: source snippets, retrieval quality, verification warnings, timing, and the route that actually produced the answer. The optional telemetry interface goes deeper when you want it and stays out of the way when you don't.

LIBRARIES THAT FIT YOUR WORK

Keep different subjects, projects, or clients in separate libraries. Choose Local Only or iCloud Drive (paid plans) for each library, and organize ongoing research in saved conversation threads. Siri and Shortcuts actions are available for common document and library workflows.

PLANS

Every plan runs the same model: Apple Intelligence on your device, Deep Think, and Private Cloud Compute after you approve what is sent. Free: 5 documents, one library, Maximum mode three times a day. Pro lifts that cap and grows to 1,000 documents and 10 libraries, monthly or yearly. Lifetime: one payment, unlimited documents, 20 libraries, Maximum every day, no renewal.

OpenIntelligence is built and maintained by one developer. Pro and Lifetime support directly fund continued development. To everyone already supporting the app: thank you. It has been a wild journey.

Privacy Policy: https://gunzino.me/openintelligence/privacy
```

### 5.4

- **Platforms:** iOS, macOS
- **Live:** 2026-09-24 on both platforms, build 478: iOS at 14:32 PT and macOS at 17:00 PT, each released through the App Store Connect API at the owner's request after approval, because the Release button in App Store Connect would not work for him (`Docs/SHIPPED_VERSION.json`). Records: iOS `edac9a46-fd9c-4082-99f8-372008d20289`, macOS `0e7e7d98-9878-4418-b977-3bc0b04ddf96`
- **Final release notes commit:** the 2026-09-23 commit after `3ad7ed6` that rewrote them for function and performance; revise if 5.4 gains more user-facing entries before it ships
- **Notes:** this entry exists for the promotional text, which is the only copy that changed. **The two repo trees had drifted apart and both were wrong for 5.4.** `fastlane/metadata*` is a push source, not a record of what is live, and both trees held the 5.3 *sale* text while App Store Connect's 5.4 records already held non-sale text. A `fastlane` push for 5.4 would therefore have put a sale line onto a release that ships after the sale ends on 2026-09-30. Both trees now carry the same non-sale text that is already on the 5.4 records, so the repo and the store agree. **The sale text still stands on the live 5.3 records and is corrected separately:** it said "Lifetime is 33% off", which one string cannot be across storefronts that measure 32.2% in India, 30.8% in Mexico and 40.0% in Australia, while the app computes and shows the true percentage for the customer's own storefront. `scripts/asc_fix_listing_copy.rb` replaces it on both live records and drops the figure. "Unlimited documents" is kept there deliberately: `QuotaPolicy.lifetimeDocumentLimit` is `unlimitedDocumentLimit`, so for Lifetime it is true.

**Promotional text (`fastlane/metadata/` and `fastlane/metadata-ios/`, both platforms, 166 characters):**

```text
The sample library's questions are back, the welcome screens follow light and dark, and a new off-by-default setting adapts each answer to the question you asked.
```

**Release notes (`fastlane/metadata/`, both platforms, written 2026-09-22):** in the two `release_notes.txt` files; the text is the 5.4 section of `WHATS_NEW.md` in the store's shape. Subtitle "Chat With Your Files Offline" and the keywords were written into both trees the same day; before that they existed only in App Store Connect. The description's opening was rewritten for a buyer.

**Screenshots and keywords, 2026-09-22.** The iPhone and iPad sets were replaced with four captioned scenes, in order: "Ask your own documents anything / Every claim cites the page it came from", "It tells you when your files don't say it / No guessing. No made-up answers.", "See where every answer came from / The real passages, page by page", "Built on Apple Intelligence / On your device. Private Cloud Compute only when you approve it." Keywords became `ai,llm,pdf,private,local,apple,intelligence,document,search,summarize,ocr,transcribe,research,manual` (100 characters), replacing "rag" with "manual". The macOS set is unchanged, still seven captures from 2026-06-21.

**Also corrected outside the metadata trees, recorded here because it is store copy:** both Pro subscription descriptions in App Store Connect read "unlimited documents and 5 libraries". `QuotaPolicy.proDocumentLimit` is `1_000` and `proLibraryLimit` is `10`, so both halves were wrong and the library count understated the plan. Corrected to "up to 1,000 documents and 10 libraries" by the same script.


**Description corrected 2026-09-22, before submission.** Two sentences overstated privacy. "Nothing you import leaves your device" is false on the Private Cloud Compute path, where `CloudEvidenceMinimizer` sends passage text with document names and page numbers once consent is given; it now reads "Nothing you import leaves your device unless you allow it". "The app shows you exactly what would be sent" overstated `CloudConsentPromptView`, which shows the provider, model, prompt and context character counts, the passage count, the payload size and the reason, never the text; it now reads "The app shows you how much would be sent and why, and asks you first", and the retention sentence is attributed to Apple rather than promised. Description length 3,986 of 4,000. The live 5.3 description keeps the "exactly what would be sent" sentence until 5.4 replaces it. The same overstatement is in the in-app sample guide (`SampleDocumentManager.swift:59`), `README.md:31`, `Docs/HOW_IT_WORKS.md:44` and `Docs/STUDY_GUIDE.md:1650`, which are outside the store-copy route and unchanged. `[evidence_level: code_verified, confidence: high, evidence_source: ModelExecutionPlanner.swift CloudEvidenceMinimizer; CloudConsentPromptView.swift:164-183; CANONICAL section 8]`

**Corrections and additions, 2026-09-23, before submission.** None of these is in App Store Connect until the owner runs `scripts/asc_prepare_release.rb 5.4 <build> --apply` and then `scripts/asc_listing_extras.rb 5.4 --apply`; the permission classifier refuses both from an agent, and `api.appstoreconnect.apple.com` was unreachable from the agent shell that morning while Apple reported no incident. Read the records back after the run before treating any line below as live.

- **What's New.** "Never twice in four months" now reads "Never twice in four months on its own", in both `release_notes.txt` files and `WHATS_NEW.md`. The 120-day gate covers only the automatic request (`ReviewPromptService`); a thumbs-up followed by "I love it" calls `requestReview` again, limited to once per version and 14 days apart (`ChatScreen.swift` thumbs-up alert). The in-app text that makes the same promise (`WhatsNewStore.swift`, `Docs/USER_CHANGELOG.md`, `OpenIntelligence/Resources/VersionHistory.md`) now says "on the app's own initiative" and ships in the build after 472.
- **The Pro subscription line above did not land.** A GET at 22:02 PT on 2026-09-22 still read "Annual billing for unlimited documents and 5 libraries." and "Monthly billing for unlimited documents and 5 libraries"; Apple refused the earlier PATCH with 409 UNMODIFIABLE (`scripts/asc_fix_listing_copy.rb`), and those target strings were 58 and 59 characters against a 55-character limit. `scripts/asc_listing_extras.rb` retries with "Annual billing for 1,000 documents and 10 libraries." and "Monthly billing for 1,000 documents and 10 libraries.", and corrects Lifetime's "Permanent Pro - 10 Libraries + Unlimited Documents" to 20 libraries (`QuotaPolicy.lifetimeLibraryLimit`). A 409 again means the change goes through the App Store Connect web page with the next submission.
- **Promotional text.** The 5.4 records hold the non-sale line above because 5.4 was expected after the sale. Released before 2026-09-30, 5.4 would drop the sale line from the store page early, so `scripts/asc_listing_extras.rb` copies the live 5.3 sale line onto 5.4 through 2026-09-29, and `scripts/asc_end_sale.rb` replaces it on whichever version is live on 2026-09-30.
- **2026-09-30:** the sale promotional text was replaced with the non-sale text by `scripts/asc_end_sale.rb` at about 08:00 PT, on the 5.2, 5.3 and 5.4 records of both platforms (six records, HTTP 200 each), the live macOS 5.4 listing among them. iOS 5.5, live since 06:31 PT, never carried the sale line.
- **App Review notes.** The 5.3 notes told the reviewer to try Maximum and said nothing of the three-a-day cap. `fastlane/review_notes/5.4.txt` is appended on both platforms.
- **Subscription images.** Neither subscription had one, and a win-back offer is promoted on the App Store only with an approved image (StoreKit, "Supporting win-back offers", read 2026-09-22). `fastlane/iap_images/pro_monthly.png` and `pro_annual.png`: 1024 x 1024, RGB, no text, the flame symbol the app uses for Maximum mode on two different gradients, drawn by `scripts/render_iap_images.swift`. They are reviewed with the next submission.
- **Written 2026-09-23 by the owner's run, read back GET-only at 08:40 PT.** Both 5.4 records: build 474 attached, What's New with "on its own", App Review notes 701 to 1,116 characters with the 5.4 addition, promotional text the live sale line. Both subscription images uploaded, state `PREPARE_FOR_SUBMISSION`, so they need the subscriptions included in the next submission. All three descriptions were refused again: HTTP 409 `ENTITY_ERROR.ATTRIBUTE.INVALID.UNMODIFIABLE`, "Cannot edit SubscriptionLocalization when it is in ACTIVE state" (and the same for the Lifetime `InAppPurchaseLocalization`). The store still shows "unlimited documents and 5 libraries" for Pro and "10 Libraries" for Lifetime; the app itself never displays these strings.

**Release notes rewritten 2026-09-23, before submission, at the owner's direction: function and performance only.** The answer work that `faed0d6` had pushed as 5.5 belongs to 5.4 (`Docs/ai/DECISIONS.md`, 2026-09-23), and the owner asked that the notes say what the app does rather than how it sells. The plans screen at the end of setup, the paywall's two checkable facts, the rating request and the enforced Maximum cap are no longer in the notes, `WHATS_NEW.md`, `Docs/USER_CHANGELOG.md` or the in-app What's New; they remain in `CHANGELOG.md`, true as written. This text supersedes the What's New the owner's run wrote to both records at 08:40 PT, and reaches App Store Connect only when `scripts/asc_prepare_release.rb 5.4 <build> --apply` runs with the first build that carries it. Identical on both platforms (1,357 characters), because that script writes one text to both records; iPhone-only items say "On iPhone" or "If iOS". Rewritten again that evening in the owner's own voice, at his direction (first person, contractions, double spaces after sentences, per `job-scout-os/context/voice_profile.md` in MissionToAutonomy); the text below is that version, and it went to App Store Connect with the build that carries the matching in-app screen.

**Screenshots replaced 2026-09-23, before the 22:03 PT resubmission, at the owner's direction** ("they should be so good and compelling anyone would wanna download it"). All three platforms, from `scripts/compose_store_screenshots.py`: a drawn device or the Mac window on the lit blue panel, one enlarged callout per scene, headlines unchanged in wording where they existed.

| # | iPhone (9) and iPad (7) | Mac (6) |
|---|---|---|
| 1 | Ask your own documents anything | Ask your own documents anything |
| 2 | It tells you when your files don't say it | It tells you when your files don't say it |
| 3 | See where every answer came from | Built on Apple Intelligence |
| 4 | No server. No account. (iPhone only) | Your whole library, mapped in 3D |
| 5 | Built on Apple Intelligence | Nothing hidden under the hood |
| 6 | Your whole library, mapped in 3D (iPhone only, from the owner's phone) | It explains itself |
| 7 | Nothing hidden under the hood | |
| 8 | It explains itself | |
| 9 | Bring any file you've got | |

The Mac set replaces the seven captures from 2026-06-21. Procedure and what is kept off the listing: `Docs/ai/RUNBOOK.md`, "Second pass, 2026-09-23".

```text
This one's all about answers.  They're done when the last word shows up, most Deep Think and Maximum answers write out in front of you now, and on iPhone the app tells you when one finishes while you're off doing something else.


FASTER ANSWERS

• Standard was sitting on answers that were already done.  If you asked for one specific fact, it ran a second check after the answer was written, and the cursor kept blinking with the text box locked (19 seconds to almost three minutes on my Mac).  That check didn't change a single answer I measured, so now it only runs when the app's own verification flags something.

• You can type while an answer gets checked.  Send your next question or hit Stop and the answer stays, sources and all.


ANSWERS AS THEY'RE WRITTEN

• Deep Think and Maximum used to show nothing until every single step was done, then dump the whole answer at once.  Now you watch the final answer get written for most questions, with "Refining…" while a later step might still improve it.

• Short Standard answers stream too.  They used to get written in one piece and then played back.


WHEN YOU LOOK AWAY

• On iPhone you get a light tap when an answer's done, plus a badge on the Chat tab if you were somewhere else.

• The timer keeps running when you come back to an answer that's still going.  It used to freeze at the moment you left.

• If iOS cuts off the app's background time before an answer finishes, whatever it already wrote stays in the chat with a note saying why.  Before, it just disappeared.


Everything except that one writing step still runs on your device.
```

### 5.3

- **Platforms:** iOS, macOS
- **Live:** 2026-09-18 on both platforms, build 464, released manually by the owner after approval (`Docs/SHIPPED_VERSION.json`). The promotional text recorded below is the **sale** text; replace it after 2026-09-30 with the non-sale text noted under it.
- **Final release notes commit:** the one that adds this entry (2026-09-18)
- **Notes:** the first release written into the template above. One text for both platforms, in both `fastlane/metadata/` and `fastlane/metadata-ios/`, because the platforms do not diverge in 5.3. The description gains a PLANS block, written to the rule in `Docs/BILLING_AND_LIMITS.md`: a plan is described by what it gates, and the model as what every plan includes. No trial is mentioned anywhere; Pro Annual's 7-day free trial was withdrawn the same day. Release notes 3002 characters, promotional text 157 (the sale text; see the note under it), description 3,979, all against the 4,000 / 170 / 4,000 limits.
- **2026-09-30:** the sale promotional text was replaced with the non-sale text by `scripts/asc_end_sale.rb` at about 08:00 PT, on the 5.2, 5.3 and 5.4 records of both platforms (six records, HTTP 200 each), the live macOS 5.4 listing among them. iOS 5.5, live since 06:31 PT, never carried the sale line.

**Release notes (`fastlane/metadata/`, both platforms):**

```text
This release is about what you see first: the sample library's questions, the welcome screens, and the upgrade screen. Underneath it, documents are read with Apple's own detector and there is a new, off-by-default control over how answers are written.


THE SAMPLE LIBRARY MAKES SENSE AGAIN

• The three sample documents come with questions written by hand to walk you through the app. One leftover duplicate of a sample was enough to switch them off and replace them with questions built from templates, which is where "What is nothing?" came from. Duplicates are cleaned up on your next visit to Documents, and the written questions show whenever the three samples are there.

• When Apple Intelligence has nothing well-grounded to ask about a document, the app now shows no suggestion rather than a bad one.


READING YOUR DOCUMENTS

• Addresses, phone numbers, dates, amounts of money, measurements, flight numbers and tracking numbers inside tables are now recognised by Apple's own detector instead of pattern matching that only understood US phone numbers. Prose on the same page does not yet contribute; that is the current limit, stated plainly.


ANSWERING

• Three sliders in Model Parameters said they changed how the model picks words. Apple's generation API has no penalty setting of any kind, so they never did, on the device or on Private Cloud Compute. They now say so.

• New, and off until you turn it on: Adapt to the question. The app picks a temperature and a length from what you asked, so looking up a value gives the same number twice and comparing two things gets room to work. It applies in Standard, Deep Think and Maximum. It is off because nobody has shown it produces better answers yet; it is a setting you can judge for yourself.

• You can write your own reasoning profile for the questions that reason on Private Cloud Compute, in your own words, in Model Parameters.


THE WELCOME SCREENS AND THE UPGRADE SCREEN

• The welcome screens follow your light or dark setting. In light mode the status bar was nearly invisible against them; it is not now.

• A thumbs-up on an answer now offers to rate the app, write a review, or send feedback, once per version. The Lifetime card says how many months of Pro Annual its price buys, from the store's own prices.

• While Lifetime is on sale, one line at the top of Chat and Documents says the real discount and the last day, computed from the store's own price. Dismiss it and it stays away. And once, after the fourth answer the app has verified against your files, it shows you the plans; it will not ask again.

• The upgrade screen leads with what a plan actually changes. Every plan runs the same model, on your device, with Deep Think and consent-gated Private Cloud Compute included. Pro and Lifetime lift the daily cap on Maximum mode and raise the document and library limits. Pro Annual no longer offers a free trial; it is one payment a year.


Everything except that one writing step still runs on your device.
```

**Promotional text**, both platforms:

```text
Lifetime is 33% off until September 29: one payment, no renewal, no daily cap on Maximum mode, unlimited documents. Every plan runs the same on-device model.
```

*Promotional text is the one field editable on a live version. The sale text above was set by API on 2026-09-18 on the live 5.2 records and the 5.3 records, both platforms. **After 2026-09-30 it must be replaced**, on whichever version is live, with the non-sale text: "The sample library's questions are back, the welcome screens follow light and dark, and a new off-by-default setting adapts each answer to the question you asked." (162 characters). A sale promo outliving its sale is a false claim on the listing.*

**Description** (`fastlane/metadata/en-US/description.txt`, `6a6a520` 2026-09-18):

```text
You already have the answers. They're just buried in a 300-page manual, a folder of contracts, a semester of lecture recordings, or a codebase you inherited.

OpenIntelligence reads what you import and answers questions about it in plain language, with citations you can tap to see exactly where each claim came from. And when your files don't actually contain the answer, it tells you so instead of guessing confidently.

ANSWERS START IN YOUR FILES

Not in a chatbot's imagination. OpenIntelligence searches your library first, pulls the exact passages that matter, and only then writes, using Apple's on-device Apple Intelligence models. Requires an Apple Intelligence-capable device: iPhone 15 Pro or later, or an M1-or-later iPad or Mac, on iOS/iPadOS/macOS 26. Your device already had the intelligence. This gives it your knowledge, and rules of evidence.

WHAT YOU CAN DO

- Summarize long documents, recordings, or entire libraries.
- Compare claims and details across multiple sources.
- Find exact facts, dates, specifications, measurements, and table values.
- Ask follow-up questions without losing the sources or the thread.
- Choose Standard for quick factual work, Deep Think for multi-step questions, or Maximum for broader evidence synthesis.

BRING YOUR OWN MATERIAL

Import PDFs, Office documents, text and Markdown files, CSVs, code, images and scans, audio, or video. Pages, Numbers and Keynote files need to be exported to PDF first. OpenIntelligence extracts text, uses Vision OCR where needed, transcribes speech, and builds a searchable index for each library.

HOW ANSWERS ARE BUILT

Exact keyword matching and semantic search work together to retrieve the passages that matter. Apple Foundation Models turn those passages into a natural-language response. Then the app checks its own answer against the passages it actually used, so you can inspect what it's standing on instead of taking its word.

If the sources do not establish an answer, the app flags weak support or abstains. No confident filler.

WHERE YOUR FILES GO (AND DON'T)

Reading your files, searching them, and choosing what to cite all happen on your device, start to finish, before anything is written. On-device answers need no connection at all. On a plane, in a dead zone, in a locked-down office, your library still works. For longer, evidence-heavy questions on iOS, iPadOS or macOS 27, you can optionally allow Apple Private Cloud Compute to write the answer. The app shows you exactly what would be sent and asks you to approve it first, and Apple's servers keep nothing afterwards. Your material is never sent to a third-party AI provider.

ANSWERS YOU CAN INSPECT

Inline citations connect answers to their supporting pages and passages, one tap from claim to source. If you want more, response details go deeper: source snippets, retrieval quality, verification warnings, timing, and the route that actually produced the answer. The optional telemetry interface goes deeper when you want it and stays out of the way when you don't.

LIBRARIES THAT FIT YOUR WORK

Keep different subjects, projects, or clients in separate libraries. Choose Local Only or iCloud Drive for each library, and organize ongoing research in saved conversation threads. Siri and Shortcuts actions are available for common document and library workflows.

PLANS

Every plan runs the same model: Apple Intelligence on your device, Deep Think, and Private Cloud Compute after you approve what is sent. Free: 5 documents, one library, Maximum mode three times a day. Pro lifts that cap and grows to 1,000 documents and 10 libraries, monthly or yearly. Lifetime: one payment, unlimited documents, 20 libraries, Maximum every day, no renewal.

OpenIntelligence is built and maintained by one developer. Pro and Lifetime support directly fund continued development. To everyone already supporting the app: thank you. It has been a wild journey.

Privacy Policy: https://gunzino.me/openintelligence/privacy
```

### 5.2

- **Platforms:** iOS, macOS
- **Live:** Live 2026-09-10 on both platforms, build 451 (`Docs/SHIPPED_VERSION.json`).
- **Final release notes commit:** `8ef6ab8` (2026-09-10)
- **Notes:** Two rewrites on 2026-09-10: `1e4d9d1` said Deep Think and Maximum now ask for the reasoning they describe; `8ef6ab8` put the notes in the 5.1 shape, scoped to what changed since 5.1. **Only `fastlane/metadata/` (the macOS copy) received them. `fastlane/metadata-ios/` still holds the 2026-09-02 text from `a375fc8`, headed PRIVATE CLOUD COMPUTE, TURNED ON.** Whether the iOS listing was pushed from the old text or the new one is not recorded in the repo; App Store Connect is the authority.

**Release notes (`fastlane/metadata/`, the macOS copy):**

```text
This release turns on Private Cloud Compute. It needs iOS, iPadOS or macOS 27; on earlier systems everything continues to run on the device exactly as it did in 5.1.


PRIVATE CLOUD COMPUTE

• When a question needs more room than the model on your device can hold, the app can now hand that single writing step to Apple's Private Cloud Compute. Reading your files, searching them, choosing what to cite and checking the finished answer still happen on your device.

• Nothing leaves without asking. Before anything is sent, a sheet shows you what would go: how many passages, how large, and why. Allow it once, allow it always, or keep everything on the device. You can also pin routing to On-Device in Settings and the question never comes up.

• Every answer says where it was written. Expand the metrics bar under an answer to see On-Device or Private Cloud Compute.

• Apple's servers keep nothing after the answer, the connection is end-to-end encrypted, and the request is not accessible to Apple or to the developer.

• Measured on an iPhone with the A18 Pro: roughly 86 tokens per second from Private Cloud Compute, against 27 on the device.


DEEP THINK AND MAXIMUM ASK FOR MORE

• iOS 27 lets an app tell the server model how hard to think, and only one of the paths that write an answer was asking. The most common one was not, so those two modes often ran at ordinary effort while describing themselves as doing more. All of them ask now.

• Expect both modes to take longer than they did in 5.1, and to use more of your daily Private Cloud Compute allowance.


A CORRECTION FROM 5.1

• How It Works and the About screen told every iOS 26 user that the app asks before sending a question to Private Cloud Compute. Those builds could not send anything anywhere. Both screens now describe the build you are actually running, and so do the built-in guides, the Glossary and the Settings capability list.


Everything except that one writing step still runs on your device.
```

**Release notes (`fastlane/metadata-ios/`, `a375fc8` 2026-09-02):**

```text
PRIVATE CLOUD COMPUTE, TURNED ON

Every release since 4.6 has carried Apple's Private Cloud Compute support compiled out, waiting on iOS and macOS 27. This one turns it on. Requires iOS, iPadOS or macOS 27; on earlier systems everything continues to run on the device.

• When a question needs more room than the model on your device can hold, the app can now hand that single writing step to Apple's Private Cloud Compute. Reading your files, searching them, choosing what to cite and checking the finished answer still happen on your device, exactly as before.

• Nothing leaves without asking. Before anything is sent, a sheet shows you what would go: how many passages, how large, and why. Allow it once, allow it always, or keep everything on the device. You can also pin routing to On-Device in Settings and the question never comes up.

• Every answer says where it was written. Expand the metrics bar under an answer to see On-Device or Private Cloud Compute.

• Apple's servers keep nothing after the answer, the connection is end-to-end encrypted, and the request is not accessible to Apple or to the developer.

• Measured on an iPhone with the A18 Pro: roughly 86 tokens per second from Private Cloud Compute, against 27 on the device.


ALSO IN THIS RELEASE

• How It Works and the About screen said the app asks before sending to Private Cloud Compute, on builds that could not send anything. They now describe the build you are running, and so do the built-in guides, the Glossary and the Settings capability list.
```

**Promotional text (iOS)** (`a375fc8`):

```text
Private Cloud Compute is on. Questions too big for the on-device model can be written on Apple's servers, after you approve exactly what would be sent.
```

### 5.1

- **Platforms:** iOS, macOS
- **Live:** macOS live 2026-09-02 (build 433); iOS recorded as shipped the same day at the owner's decision while in review, approved 2026-09-02.
- **Final release notes commit:** `5a291dc` (2026-08-31)
- **Notes:** The first release with per-platform notes: iOS was two Mac-only releases behind (5.0.1, 5.0.2), so `029c798` gave `fastlane/metadata-ios/` its own text that brings iPhone and iPad up to date. The lane could not push different notes per platform; see RUNBOOK.

**Release notes (`fastlane/metadata/`, the macOS copy):**

```text
Most of this release is about the Mac, where importing a large document had become slow enough to be unusable. The text recognition changes apply to iPhone and iPad as well.


THE MAC WAS DOING FOUR TIMES THE WORK

• Every page of every PDF was drawn at four times the resolution it asked for, then encoded to an uncompressed image in memory and decoded straight back again, once per page. Measured on a Retina display that is roughly 370 MB written and read per page, for nothing. The iPhone never did this. It now draws each page once, at the size it asked for.

• With the app open and untouched, it was re-reading the search index of every library about seventeen times a second. Left running for a few hours it built up a backlog of work it could never catch up on and stopped responding. It now re-reads an index only when that index has actually changed.


A PAUSED IMPORT NO LONGER LOOKS LOST

• If you quit while a large PDF was still importing, reopening the app showed it sitting at zero, as though the work was gone. It never was. The app has always resumed from the last page it finished. But the screen said otherwise, and the one action that does throw that progress away is removing the item, which is exactly what the screen was inviting you to do. A resumed import now tells you how far it got.


TEXT RECOGNITION

• The app was asking the system to guess what language each page was written in, on every page, while simultaneously handing it a list of thirteen languages. Those two instructions contradict each other, and a wrong guess means your text is corrected against the wrong dictionary, which damages it rather than just slowing things down. The language is now worked out once, from the document itself.

• Page images were being handed to text recognition at the highest possible resolution with no downscaling at all, which is the slowest setting available. Recognition now scales to what is needed to read the smallest print a real document contains.


Everything still runs on your device.
```

**Release notes (`fastlane/metadata-ios/`, `029c798` 2026-08-31):**

```text
Two releases went out on the Mac that iPhone and iPad never received. This one brings them across, along with the changes made since.


OPENING AND MOVING AROUND

• The Documents tab made you wait while it counted your cached documents. That count fed a single row which stays hidden unless the number is above zero, and on the device this was traced on it was always zero, so the row was never drawn. You waited for a number that was then thrown away. It now loads in the background and the tab opens straight away.

• Switching libraries was the slow thing people actually noticed, and nothing on that path was being measured, so four separate attempts to find the cause had missed it. It is measured now, and faster.

• "Analyzing corpus…" was an empty state wearing a progress spinner. It could never finish, because nothing was running behind it.


THINGS THAT WERE TELLING YOU THE WRONG THING

• The Semantic Atlas labelled a neuroscience paper "API Reference" and "Glossary". The fault was in three separate places, not one.

• Turning the execution profile up removed hardware instead of adding it, and the control itself was a dropdown showing one option while hiding three, on a setting whose only purpose is choosing between them.

• The Deep Think card described a minimum number of reasoning steps that does not exist.

• Temperature stayed adjustable under a sampling mode that ignores it entirely.

• The hardware panel reported a limit of 1,073,741,824 threads, which is 1024 cubed and not a real ceiling. It also now reports free memory rather than a number that looked like it but was not.


DOCUMENTS

• Refreshing one of the built-in samples left the old copy behind, so the library grew a duplicate every time you did it.

• A tag that appears exactly once in a document no longer gets treated as a description of the whole thing.


TEXT RECOGNITION

• The app was asking the system to guess what language each page was written in, on every page, while also handing it a list of thirteen languages. Those two instructions contradict each other, and a wrong guess means your text is corrected against the wrong dictionary, which damages it rather than just slowing things down. The language is now worked out once, from the document itself.

• Page images went to text recognition at the highest possible resolution with no downscaling, which is the slowest setting available. Recognition now scales to what is needed to read the smallest print a real document contains.


IF YOU QUIT MID-IMPORT

• A large PDF interrupted by quitting the app came back showing zero progress, as though the work was gone. It never was: the app resumes from the last page it finished. But the screen said otherwise, and removing the item is the one action that does discard that progress. A resumed import now tells you how far it got.


Everything still runs on your device.
```

**Promotional text** (`5a291dc`):

```text
Large documents import far faster on Mac, and the app no longer works away in the background while idle. Text recognition got quicker and more accurate.
```

**Promotional text (iOS)** (`029c798`):

```text
iPhone and iPad catch up on two Mac-only releases: a faster Documents tab, clearer library switching, and better text recognition.
```

### 5.0.2

- **Platforms:** macOS only
- **Live:** Live 2026-08-28 (`Docs/SHIPPED_VERSION.json`); build 389 superseded 388.
- **Final release notes commit:** `a3a4575` (2026-08-27)
- **Notes:** Mac only. The two ways to get a document in were broken or absent in 5.0 and 5.0.1.

**Release notes:**

```text
On the Mac there was no way to get a document into the app. Both ways in were broken. This release fixes them.


GETTING DOCUMENTS IN

• The Add Documents button opened nothing. It asked macOS for a file picker at the one moment the system refuses to open one, so the request was discarded and no window ever appeared. The same fault hit the two file buttons inside a chat, where it was worse: those open into a panel that is otherwise empty, so there was no button to fall back to and no sign anything had gone wrong.

• You can now drag files from Finder straight into a library. This had never worked, because nothing in the app was listening for a dropped file. The whole library area accepts them, so a drop does not have to be aimed at anything precise, and dropped files go through the same size and quota checks and the same import review as files picked with the button. Folders are not accepted yet, so drop the files from inside them instead.


LIBRARY SETTINGS

• Library Settings was unreadable on the Mac. It was drawn as a narrow strip down the left with a large blank area beside it, squeezed hard enough that words broke apart mid-way — "Documents" came out as "Doc ume nts". It was built on an older navigation container that macOS turns into a two-pane layout meant for a sidebar and a detail view, which is not what a settings screen wants. It now uses a single column at a sensible width. Other screens still use that older container and may show the same thing; those are being worked through separately.


YOUR DOCUMENTS

• The built-in sample documents were quietly duplicating themselves. When a sample is corrected in a new version, the app replaces your copy with the updated one. It was deleting the original but not any duplicate an earlier update had already left behind, so each round added another. One library ended up with five documents for three samples. This matters beyond tidiness: the app answers out of these documents, so a duplicate meant the same passage counted twice when it decided what to quote. Existing duplicates are cleaned up on the next update, and documents you named yourself are never touched, even if the name looks similar.


iPhone and iPad are unchanged by this release.
```

**Promotional text** (`a3a4575`):

```text
Importing on Mac works now: the Add Documents button opens, and you can drag files straight in from Finder. Everything still runs on your device.
```

### 5.0.1

- **Platforms:** macOS only
- **Live:** Approved and live 2026-08-27.
- **Notes:** No metadata commit sits between the 5.0 notes (`a1508d6`, 2026-08-25) and the 5.0.2 notes (`a3a4575`, 2026-08-27), so the repo holds no distinct 5.0.1 copy. What the store showed for 5.0.1 is not recorded here.


### 5.0

- **Platforms:** iOS, macOS
- **Live:** macOS live 2026-08-26 (build 379); iOS approved 2026-08-27 (build 386). `Docs/USER_CHANGELOG.md` dates the release August 10, 2026.
- **Final release notes commit:** `a1508d6` (2026-08-25)
- **Notes:** `a0fd9e0` (2026-08-24) fixed a listing that was advertising 4.9; `96e73a1` added the vector-deletion fix; `a1508d6` (2026-08-25) corrected a claim that `91ea045` had made false. 3,997 characters, against the 4,000 limit.

**Release notes:**

```text
Documents were quietly losing parts of themselves, answers were built from a fraction of what was found, and the app rewrote your library on every launch. 5.0 is the fix for all three.


SEARCH

• The part of the app that reads what a passage means was looking at one position in it instead of the whole thing. It reads all of it now.
• A broken length check returned the same number for every input, so long passages were cut short before they were ever indexed.
• Libraries you already have will offer to rebuild their index once, because anything indexed before this update was built the old way. Nothing is deleted and the library keeps working while you decide.
• Keyword and meaning-based search combined stopped scoring worse than keyword search alone, and strong keyword matches are no longer dropped before ranking.


ANSWERS

• Deep Think was writing from a fraction of what it found, discarding its own best passages before the first word. It keeps them now, and says what it left out.
• Citations are checked against the real source list. An answer could cite a source number past the end of its own list.
• Deep Think is about three times faster, and stops when it runs out of new material instead of re-reading the same passages.
• A long answer no longer fails at the last step after minutes of work.


YOUR DOCUMENTS

• Tables in Word documents were read and then thrown away. A file could import looking complete with all of its numbers missing.
• Images keep their layout instead of collapsing into one line of text.
• A page the reader knew it had read badly is no longer repaired and then discarded.
• Importing certain files could deadlock the whole queue until you force-quit.


YOUR LIBRARIES

• A document you import no longer loses its searchability to the app's own housekeeping, which deleted a just-built index and said nothing. If one is lost, the app says so and rebuilds in about four seconds.
• "Remove Local Copies" is now "Remove All Documents", because that is what it did. It deleted from iCloud and your other devices while telling you Sync Now could bring them back. It could not.
• Deleting a library from its settings screen no longer removes it here when iCloud refused.
• Changing the embedding model no longer wipes your vectors before you agree to rebuild them.


SPEED

• The app starts faster. A 43 MB model loaded on every launch before anything appeared on screen.
• iCloud stopped re-uploading libraries that had not changed. One launch could rewrite hundreds of megabytes identical to what was already there.
• Leaving the chat no longer cancels the answer you were waiting for, and coming back keeps your place.


SETTINGS

• Settings is a searchable list instead of one long scroll. Type "temperature" and you land on it.
• Temperature and response length are reachable. They were built with no way into them.
• Choose Top-K, Top-P or Greedy. The app used to decide, and always picked the same one.
• Turn on Reproducible answers and the same question returns the same answer.
• Five switches that never controlled anything are no longer switches.
• Tap any figure the app shows you and it explains itself, plainly first and in detail if you want it.


THINGS WE WERE CLAIMING THAT WEREN'T TRUE

• Settings listed eight agentic tools and all eight were the wrong ones. Four are wired up. Those four are what it names now.
• We removed the claim that answers can run on Apple's Private Cloud Compute today. Shipped builds do not contain it yet.
• Pages, Numbers and Keynote were advertised and never worked. They are no longer advertised, and importing one now fails clearly.
• Speed figures that were never measured are gone, including from the sample documents the app reads back to you as fact.
• Every remaining capability line was checked against the code that would have to run it.


ALSO

• The app icon follows your device's dark mode.
• iPhone 17 and M5 hardware no longer reports itself as "A12 or Older".
```

### 4.9

- **Platforms:** iOS, macOS
- **Live:** Cut 2026-08-02 (`5e6e863`, "release: cut 4.9 for iOS and macOS"); `Docs/USER_CHANGELOG.md` dates it August 2, 2026. Store live date not recorded in the repo.
- **Final release notes commit:** `d29583b` (2026-08-03)
- **Notes:** `d29583b` (2026-08-03) added the atomic workspace-metadata write after the cut.

**Release notes:**

```text
Deep Think and Maximum were not wired up correctly in previous releases. This release fixes that, and everything it uncovered.


DEEP THINK AND MAXIMUM

• Both modes now reason across your documents. Previously they returned Standard quality answers after a much longer wait.
• Answers cite their sources in every mode. Maximum produced none at all.
• Both stop once they stop finding new material, typically halving Maximum's run time.
• A single failed pass no longer ends a query.
• Resolved "The selected model isn't available right now."


PRIVACY AND ROUTING

• On-Device now covers the entire query, including the final answer.
• The model picker governs every mode. It previously reached Standard only, so Deep Think and Maximum fell back to a default.


WHAT YOU SEE

• The live pipeline names each stage correctly, including verification and query rewriting.
• Reasoning detail wraps instead of cutting off mid-sentence.
• Follow-up suggestions come from the answer rather than stray words.
• Raw model output no longer appears in answers.
• Passes skipped for having no relevant text are shown instead of leaving gaps.
• An answer reporting that your documents do not cover something is kept, not replaced with generic help text.


YOUR LIBRARIES

• Fixed documents disappearing shortly after import. A document that finished importing while the app was saving your library could be dropped from the list, even though it had imported correctly.
• Documents processed on one device no longer need re-importing on another.
• Libraries no longer appear to lose documents while iCloud is still catching up.


ALSO

• Document import works on Mac. The file picker there was a placeholder.
• Opening the app after an update now shows what changed.
```

### 4.8

- **Platforms:** iOS
- **Live:** `Docs/USER_CHANGELOG.md` dates it July 31, 2026. Store live date not recorded in the repo.
- **Final release notes commit:** `23d4df1` (2026-08-02)
- **Notes:** Three drafts on 2026-07-30/31 (`1c5442f`, `8cad627` to cover all 36 commits, `de2fac1` reformatted for the store), then `23d4df1` recorded the iCloud sync fix.

**Release notes:**

```text
Deep Think and Maximum were not wired up correctly in previous releases. This release fixes that, and everything it uncovered.


DEEP THINK AND MAXIMUM

• Both modes now reason across your documents. Previously they returned Standard quality answers after a much longer wait.
• Answers cite their sources in every mode. Maximum produced none at all.
• Both stop once they stop finding new material, typically halving Maximum's run time.
• A single failed pass no longer ends a query.
• Resolved "The selected model isn't available right now."


PRIVACY AND ROUTING

• On-Device now covers the entire query, including the final answer.
• The model picker governs every mode. It previously reached Standard only, so Deep Think and Maximum fell back to a default.


WHAT YOU SEE

• The live pipeline names each stage correctly, including verification and query rewriting.
• Reasoning detail wraps instead of cutting off mid-sentence.
• Follow-up suggestions come from the answer rather than stray words.
• Raw model output no longer appears in answers.
• Passes skipped for having no relevant text are shown instead of leaving gaps.
• An answer reporting that your documents do not cover something is kept, not replaced with generic help text.


ALSO

• iCloud libraries no longer ask you to re-import documents another device already processed, and a library's search index is no longer removed while iCloud is still catching up.
• Document import works on Mac. The file picker there was a placeholder.
• Opening the app after an update now shows what changed.
```

### 4.7 (iOS) / 3.0 (macOS)

- **Platforms:** iOS, macOS
- **Live:** `Docs/USER_CHANGELOG.md` dates 4.7 July 28, 2026. Store live date not recorded in the repo.
- **Final release notes commit:** `bd70890` (2026-07-28)
- **Notes:** The 2026-07-28 rewrite around distrust repair (`f6ae713`), a human What's New (`71b7194`), and every em dash stripped (`bd70890`). The `push_metadata` lane was added the same day.

**Release notes:**

```text
This update makes OpenIntelligence more precise about what it tells you.

- Labels now say exactly where each answer ran: on your device, or Apple Private Cloud Compute with your permission. Nothing claims more than the system can verify.
- The key ideas pulled from your documents now come out the same every time, for steadier search and more reliable connections across files.
- New internal checks make sure every answer's recorded route matches what actually ran.

Same goal as always: ask hard questions of your own files, see exactly where every answer came from, and trust what you can verify, not what you're told.
```

**Promotional text** (`bd70890`):

```text
Apple Intelligence, put to work on your files. Ask real questions, get answers with citations you can tap and check. When your files don't hold the answer, it says so.
```

### 4.6

- **Platforms:** iOS, macOS
- **Live:** `Docs/USER_CHANGELOG.md` dates it July 15, 2026.
- **Final release notes commit:** `8569642` (2026-07-15)

**Release notes:**

```text
Version 4.6 is a major Apple Intelligence routing, transparency, and reliability update for OpenIntelligence.

EVIDENCE-FIRST MODEL ROUTING

- OpenIntelligence now searches your library before deciding where an answer should run. The decision uses the evidence actually found, the amount of context required, and whether the question needs synthesis across multiple documents.
- Normal work remains on-device. On supported iOS, iPadOS, and macOS 27 systems, longer evidence-backed requests can use Apple's native Private Cloud Compute when entitlement, availability, network, quota, and consent requirements are satisfied.
- Missing or weak evidence never triggers cloud escalation. The app can stay local or abstain when the library does not contain enough information.

CLEARER CONSENT AND EXECUTION HISTORY

- Private Cloud Compute consent now happens after the final evidence package is prepared. The confirmation view explains why PCC was selected and shows the number of source passages, context size, and estimated payload size.
- Saved response details now distinguish the intended route, attempted route, route that actually ran, any fallback, and the route that completed the answer.
- Automatic mode can fall back on-device before meaningful response text has streamed. Cloud and local partial answers are never stitched together, and Cloud Only requests report why they could not run instead of silently changing routes.
- Model labels and diagnostics now reflect the Apple model route the public SDK actually executed instead of claiming a selectable model tier that the operating system does not expose.

PRIVATE CLOUD COMPUTE SUPPORT

- Enabled OpenIntelligence's approved native PCC capability for supported builds and added platform-specific entitlement checks for iPhone, iPad, and Mac.
- Availability and quota are checked again immediately before a PCC session begins. Unknown or unavailable quota states fail safely and do not authorize cloud execution.
- Retrieval, evidence selection, citation checking, and final verification remain on-device even when PCC performs the final synthesis step.

INGESTION THAT RESPECTS STOP

- Closing or discarding an ingestion queue now records that decision during iCloud reconciliation, preventing those exact jobs from reappearing after a workspace reload or stale sync snapshot.
- Automatic repair of an empty document index now runs one library at a time and stays disabled for a dismissed library on that device until you explicitly import or rebuild again.
- Cancellation waits for a safe document boundary so stopping a repair does not leave half-removed catalog metadata behind.

INDEXING AND EXTRACTION RELIABILITY

- Knowledge-index migrations now use a fixed, code-owned migration catalog with stricter identifier validation, reducing the risk of malformed database upgrades.
- Document chunk metadata has a deterministic fallback when system language tagging cannot return named entities, keeping retrieval useful in asset-constrained environments.
- Expanded regression coverage now protects model routing, fallback behavior, embeddings, citation parsing, structured answers, ingestion recovery, and launch configuration.

Version 4.6 keeps OpenIntelligence focused on the same goal: help you question complex source material, understand how each answer was produced, and return to the evidence when you need to verify it.
```

**Promotional text** (`8569642`):

```text
Turn your Apple Intelligence-capable device into a source-grounded research engine for your files—local hybrid search, inspectable citations, and evidence-driven PCC.
```

### 4.2

- **Platforms:** iOS
- **Live:** `Docs/USER_CHANGELOG.md` dates it June 2026; `3e2e961` bumped build 71 for the Xcode 27 RC submission on 2026-06-18.
- **Final release notes commit:** `3e2e961` (2026-06-18)
- **Notes:** The 4.0/4.1/4.2 notes were one running "Changes since 3.7.5" text through seven commits (2026-06-10 to 06-18); `492bfc7` trimmed it to meet the 4,000-character limit. `3e2e961` is the first headed "Version 4.2".

**Release notes:**

```text
Version 4.2:
- Modernized UI for macOS/iOS: Completely rebuilt the live telemetry HUD with ultra-thin materials, interactive haptics, and smooth symbol animations.
- Dynamic Verification Gates: The visual HUD for RAG telemetry now adapts its pipeline dynamically based on your active Quality Mode.
- Fixed Chat History Persistence: Resolved an issue that sometimes skipped loading your previous chat history during a cold boot.
- Granular Hardware Telemetry: The Execution Badge now dynamically fetches and displays exact onboard RAM allocations alongside TOPS processing power.
- Accuracy in Retrieval Metrics: Corrected UI labels to differentiate between semantic Database Matching (Vector Similarity) and active LLM reasoning thresholds (Total Confidence).
- Agentic Tool Visibility: The telemetry HUD now surfaces implicit, hidden engine calls (such as Vector Search Engine lookups) during standard modes that do not trigger recursive tool event streams.
- Clean Sub-second Telemetry: Fixed a visual bug presenting Time-To-First-Token in raw oversized milliseconds (e.g., 12000ms), standardizing values to an elegant `under 1.2s` formatted duration.
- Native Resizable Telemetry Drawer: Completely rebuilt the expanded metrics panel to behave like a fluid, native iOS bottom sheet. Users can now physically pull the handle down to manually resize the metrics view seamlessly during live telemetry inspection or recording.
```

### 4.1

- **Platforms:** iOS
- **Live:** `Docs/USER_CHANGELOG.md` groups 4.0 and 4.1 under the WWDC26 Apple Intelligence update.
- **Final release notes commit:** `b378eac` (2026-06-12)

**Release notes:**

```text
Changes since 3.7.5:

Version 4.1:
- Core AI Sentence Embedding Provider: Added CoreAISentenceEmbeddingProvider for high-speed, local silicon-accelerated vector calculations on Apple device hardware.
- Real-Time Thinking Telemetry: Added ThinkingStreamView inside the UnifiedMetricsBar to show live reasoning and model processing states.
- Enhanced Suggested Questions: Upgraded SuggestedQuestions with a two-pass section-diversity selector and strict POS-tagging grammar filters to generate high-quality follow-ups.
- Metal GPU-accelerated retrieval: Integrated a custom Metal compute shader pipeline with SIMD4 and threadgroup-level execution, driving a 4x speedup in batch cosine similarity RAG retrieval.
- Atomic Database & Purging: Hardened RAG pipeline with atomic vector database writes and cascading file/index deletion of discarded uploads to prevent data corruption.
- Thread-Safe Safety Routing: Thread-safe MainActor routing for LLM availability checks.

Version 4.0:
- Dynamic Model Routing (On-Device & PCC): Automatically routes queries based on complexity and context size. Standard queries execute locally using the 4K-token on-device model, while complex logic scales to Private Cloud Compute (PCC) enclaves supporting a 32K-token context window.
- Under the Hood Telemetry Dashboard: Added an interactive details popover detailing active model routing, token budgets, execution path telemetry, and pulsing status indicators.
- Core AI Engine Integration: Integrates a direct, custom local Core AI silicon execution engine and model registry.
- Native Liquid Glass UI: Re-engineered key view components with premium native glasscard modifiers for an immersive visual experience.
- RAG Evaluations Suite: Built-in dataset validation against target Recall@5 and Citation Precision quality gates, exposing an Apple Evaluations Bridge for native CLI testing compatibility.
- Agentic Retry Safeguard: Hardened agentic RAG reasoning cycles to preserve non-empty drafts and protect against rate-limit empty responses.
- Brand Realignment: Realigned all branding assets, HUD panels, and logs to standardized "Apple Intelligence" styling.
```

### 4.0

- **Platforms:** iOS
- **Live:** Build 46, 2026-06-10.
- **Final release notes commit:** `492bfc7` (2026-06-10)
- **Notes:** `8eae662` was 4,972 characters; `492bfc7` trimmed it to the 4,000 limit the same day.

**Release notes:**

```text
Changes since 3.7.5:

Version 4.0:
- Dynamic Model Routing (On-Device & PCC): Automatically routes queries based on complexity and context size. Standard queries execute locally using the 4K-token on-device model, while complex logic scales to Private Cloud Compute (PCC) enclaves supporting a 32K-token context window.
- Under the Hood Telemetry Dashboard: Added an interactive details popover detailing active model routing, token budgets, execution path telemetry, and pulsing status indicators.
- Core AI Engine Integration: Integrates a direct, custom local Core AI silicon execution engine and model registry.
- Native Liquid Glass UI: Re-engineered key view components with premium native glasscard modifiers for an immersive visual experience.
- RAG Evaluations Suite: Built-in dataset validation against target Recall@5 and Citation Precision quality gates, exposing an Apple Evaluations Bridge for native CLI testing compatibility.
- Agentic Retry Safeguard: Hardened agentic RAG reasoning cycles to preserve non-empty drafts and protect against rate-limit empty responses.
- Brand Realignment: Realigned all branding assets, HUD panels, and logs to standardized "Apple Intelligence" styling.
```

### 3.7 / 3.7.1

- **Platforms:** iOS
- **Live:** 3.7 build 39 on 2026-05-22; 3.7.1 build 43 resubmitted 2026-05-23.
- **Final release notes commit:** `a666a9b` (2026-05-28)
- **Notes:** "Changes since 3.6" text through five commits, the last (`a666a9b`, 2026-05-28) alongside a BNNS and consent-view refactor.

**Release notes:**

```text
Changes since 3.6:

Version 3.7.5:
- Hardened iCloud synchronization concurrency by offloading all synchronous database merging, file copying, and conflict resolutions off the Main Actor (UI Thread) to completely eliminate UI freezes and watchdog crashes.
- Accelerated multi-device data transfers using parallel Swift TaskGroups to download iCloud ubiquitous files concurrently rather than sequentially.
- Hardened download error recovery, ensuring isolated iCloud file download failures or timeouts do not stall or fail the entire library synchronization.

Version 3.7/3.7.1:
- Resolved a gesture conflict on iOS where long-pressing library pills in the horizontal scroll view failed to trigger the context menu, fully restoring library deletion on iPhones.
- Preserved full library identity in the Documents pill strip more reliably by preventing the document-count badge from collapsing names into ambiguous truncation.
- Fixed a synchronization issue in iCloud Sync where deleted libraries could be merged back and resurrected on other devices, and implemented deletion tombstones to automatically propagate deletions across all synced devices.
- Added automated local cleanup of vector databases, Spotlight search indexes, and UI presentation caches when a synced library is deleted on another device.
- Documents was tightened again with cleaner library pills, a less crowded header, smaller sync controls, and clearer organization/management surfaces.
- Shared-workspace and background-ingestion plumbing are more robust, with safer queue cleanup, cleaner reconciliation, and better handling for long-running work.
- Camera capture, OCR-heavy pages, and mixed digital/scanned documents import more reliably.
- Clean digital text is preserved more faithfully, while noisy scans and image-heavy pages still get the heavier recovery path when they need it.
- Retrieval is stronger across Standard, Deep Think, and Maximum, with better context packing, better use of surrounding document context, and less drift away from the source.
- Suggested questions and follow-ups are more grounded in the active library and less repetitive across refreshes.
- Chat handles direct attachments and captured content more smoothly, so it is easier to bring new material into the conversation flow.
- Answer inspection is much richer now, with clearer source review, timing, retrieval-quality, and evidence-detail surfaces when you want to see how a response was built.
- Technical answers and structured output render more cleanly, including stronger code block handling and clearer response detail views.
- Diagnostics and device-aware performance behavior are more stable on larger libraries and longer-running work, with deeper inspection tools behind the scenes for validation and monitoring.
- Added native App Store rating and review prompting triggers after successful query tasks.
- Resolved Mac Catalyst layout truncations, including the Sync Mode picker, action chips, and scrollable library selector pills.
- Enabled full iCloud ubiquity container access and network permissions for Mac Catalyst by packaging universal sandbox entitlements.
- Resolved Xcode build catalog warnings with a unified universal AppIcon configuration across iOS and macOS targets.
- Redesigned the Silicon hardware telemetry HUD to dynamically rotate motherboard borders (SoC and Taptic outlines) to match device layout rotation, added iPad layout coordinates, and cleanly hid visual outlines on Mac targets.
- Hardened suggested questions and 3D visualization keywords to aggressively filter out OCR junk, syntax noise, and generic templates.

This release is about making OpenIntelligence feel more complete from import to answer review: fewer weak spots between "I added a file" and "I trust this answer."
```

### 3.6

- **Platforms:** iOS
- **Live:** 2026-05-14 to 05-15 (per-library iCloud libraries).
- **Final release notes commit:** `9758f6e` (2026-05-15)

**Release notes:**

```text
Changes since 3.5:

Version 3.6 adds optional iCloud reuse for the libraries you choose, without giving up the app's local-first default.

If you've been loading a large library on iPad and wishing that exact processed library could show up on iPhone or your other devices without starting over, this is the update aimed at that problem.

Shoutout to Tim for asking for this.

- Every library can now be set to Local Only or iCloud Drive individually.
- Local Only libraries stay fully on-device unless you explicitly change them.
- Libraries you mark iCloud Drive can reuse imported files and processed state across your own Apple devices on the same iCloud account.
- Shared-library refresh and review is clearer now, so additions or removals from another device are easier to understand before you pull them in or remove them here too.
- Same-name shared libraries are much less likely to merge together unexpectedly.
- iCloud library sync is now positioned as a paid workspace feature, and paid plan capacity is clearer: Pro supports up to 10 libraries and Lifetime supports up to 20.
- If a long-running import is interrupted on one device, another device can pick up queued work for that iCloud library instead of forcing a full restart.
- Plain text and other digital documents are preserved more faithfully during import, with safer handling for text, markdown, code, CSV, transcripts, and Office-style files.
- This follow-up 3.6 build also smooths the Documents layout, improves import cancellation, and prevents old queued work from deleted libraries from coming back unexpectedly.

This release is about making cross-device reuse practical without compromising the app's privacy-first, local-by-default model.
```

### 2.1.1

- **Platforms:** iOS
- **Live:** 2026-04-15 to 04-19; the earliest App Store copy in this repository.
- **Final release notes commit:** `fa7792c` (2026-04-19)
- **Notes:** Also the only versions of `subtitle.txt` and `keywords.txt` ever committed (`fa7792c`, `170121f`).

**Release notes:**

```text
Version 2.1.1

NEURAL ANSWERS
- Better source-backed answers with clearer source review
- Better handling when the app does not have enough evidence to answer

BETTER REVIEW
- Clearer answer review and source inspection in chat
- Improved behavior with larger or messier files

PRODUCT COPY
- Cleaner onboarding, settings, and App Store wording
```

**Promotional text** (`fa7792c`):

```text
Private neural document answers on iPhone. Import PDFs and other files, get cited answers, review the source, and see when evidence is weak.
```
