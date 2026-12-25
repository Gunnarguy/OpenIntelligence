# Demo

How to show OpenIntelligence 5.9 to someone in a few minutes, and what to keep out of a demo or a screenshot.

## Suggested Flow

1. Open the app on an iPhone, iPad or Mac that can run Apple Intelligence. In the iOS Simulator the app switches Apple's model off, so it can't write an answer there. `scripts/sim_model_copy.py` makes a copy of the source that can.
2. Import a few small, generic documents.
3. Ask a factual question that can be answered from the imported material.
4. Tap a citation to open its passage, and look at the label under the answer (Verified, Partially Verified, Unverified or Not Checked).
5. Ask a question the documents don't answer.
6. Show what the app says when it doesn't find an answer. It sometimes guesses instead, and [Limitations](LIMITATIONS.md) says how often.
7. Open the answer's details to see its passages, their scores and, for a Standard answer, where it was written. It's the Details button under the answer, or Show Details in the right-click menu on a Mac.

## Good Demo Documents

- generic project briefs
- public technical notes
- synthetic manuals
- small Markdown or text files
- non-sensitive screenshots or images

## Do Not Use

- private credentials
- personal, work or medical documents
- regulated workflow examples
- private business or go-to-market documents

## Screenshots

Screenshots should show the real app with generic documents. Leave out private files, personal data, account details and proprietary material.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the opening. The app is a finished product on the App Store, and the steps below are the current ones.** **Documentation status:** Historical reference. This document may describe earlier implementation plans or deprecated architecture. Do not use it as the source of truth for any version; `Docs/SHIPPED_VERSION.json` records which version is live on each platform. Use the demo to show the prototype's engineering behavior, not to imply a finished commercial product.
- **2026-12-24, step 1.** 1. Open the app in a simulator or supported device build.
- **2026-12-24, step 7. The Developer & Diagnostics page is in Debug builds only since 5.8 (`SettingsView+List.swift:92-98`).** 7. Open diagnostics to inspect chunks, retrieval, and answer details.
