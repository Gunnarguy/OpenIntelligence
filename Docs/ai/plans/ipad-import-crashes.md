# iPad scanned-PDF import crashes (reported by email on 5.8 build 509): plan for 5.9 build 518

This is the plan for three crashes that happened while an iPad imported a long scanned PDF on 5.8. It was written and built on
2026-12-10, and the fix shipped in 5.9. What was built and what wasn't is at the end. As of 2026-12-24 the fix has not run
on an 8 GB iPad, which is where the crashes were reported.

Approved 2026-12-10 by the owner, in his words: "Proceed: implement, all 5.9". The approval covers parts A and B below,
in 5.9 (build 518, replacing 517 on both 5.9 records). It names no hard-boundary file; none is needed. Submitting stays his.

Notion row (Future Backlog until moved): 43149a74d54f81c39726ccaba8566859. Release test it passes: 2, an advertised
capability does not work (importing a long scanned PDF crashes the app on an iPad). Move it to v5.9, In Progress, when
work starts.

## The three crashes, all 5.8 (509), iPad Air M1 (iPad13,17, 8 GB), iPadOS 27.3 beta (24C5058a), same scanned document

| UTC | Ending | Evidence |
|---|---|---|
| 2026-12-09 19:35 | SIGABRT, frames in TextRecognition inside a Swift Task Vision started | mailto summary only (5.8 listed frames from the root) |
| 2026-12-09 20:17 | SIGBUS (EXC_BAD_ACCESS code 0xa), same shape | mailto summary only |
| 2026-12-10 19:36 | watchdog 0x8BADF00D, scene-update, 10.00 s, ProcessVisibility Background, state Importing | full JSON `crash-20261210-193618-ae4d8515.json` (private: scratch copy only, never commit) |

Watchdog report [measured]: in the 10 s the iPad used 58.35 CPU-s (73% of 8 cores), the app 8.24 (about one core); the
only running thread was main, sampled in SwiftUI laying out a LazyVStack ForEach row (two paddings, AnyLayout HStack,
fixed-width frame, Text attributed-string resolve). The shape matches `IngestionConsoleLogRow` [inferred: one sample].

## Part A: main-thread load during an import (crash 3) [code_verified 2026-12-10; costs inferred]

Line numbers are HEAD (unchanged since v5.8.0 for these files).

1. `RAGService+ImportQueue.swift:669-779` `updateIngestionItem`: every progress update sets `@Published processingStatus`,
   replaces `ingestionItems[index]`, and calls `savePersistedIngestionQueueState` (pretty-printed, key-sorted JSON of every
   item with up to 100 events, written through `NSFileCoordinator` on main; `RAGService+ChatHistory.swift:679-711`,
   `+FileCoordination.swift:398`). About 2 to 6 updates per scanned page (`emitProgress` legacy path fires both handlers,
   `DocumentProcessor.swift:627-651`).
   **Fix:** coalesce queue saves (at most one every 2 s, encoded and written off main), and always save immediately on a
   stage change, on completion, failure or cancel, and when the scene leaves active. Resume must still find its checkpoint.
2. `IngestionQueueOverlay.swift`: always in the hierarchy (`ChatScreen+Body.swift:206`, `DocumentLibraryView+Body.swift:602`),
   no scenePhase gate; console is a LazyVStack in `ScrollView([.vertical, .horizontal])` with `.fixedSize(horizontal:)`
   detail text (:73-74, :254) and `withAnimation` + `scrollTo` on every new event (:82-87).
   **Fix:** draw nothing that updates per event while `scenePhase != .active`; no animation on the per-event scroll.
   UI rulings in `Docs/ai/DESIGN.md` apply (the console scrolls sideways: keep that).
3. Page rendering on main: `DocumentProcessor` is unmarked (main actor by module default); `renderPageForParsing`
   (`+StructuredParsing.swift:1146`) -> `renderPDFPageAsImage` (`+TokenLimits.swift:588-655`) draws each scanned page at
   scale 5-6 on main; checkpoints JSON-encoded on main (`+StructuredParsing.swift:1325-1350`). Streaming import counts
   tokens per passage on main (`RAGService+Streaming.swift:152-160`) and writes its state file there (:241-243).
   **Fix:** move rendering and token counting off main (`@concurrent` / nonisolated), output identical.

No change in A alters what is read or answered.

## Part B: Vision text recognition (crashes 1 and 2) [settings code_verified; cause inferred]

Scanned pages go through the Swift Vision API: `StructuredDocumentParser.parsePageImage` runs `RecognizeTextRequest` on four
quarters (:2254-2277), `RecognizeDocumentsRequest` on the page at half scale (:740-741), and a full-size
`RecognizeTextRequest` fallback (:756, :799, :2333-2346). Settings: `.accurate`, language correction, automatic detection,
13 languages, custom words, `minimumTextHeightFraction` 0.0 on the full-size requests.

1. Concurrency: 4 pages at once on an 8 GB M1 iPad (`DeviceCapabilityService.swift:813-831`), and `VisionOCRThrottle`
   allows 4 Vision operations at once on M1 (`:535-536`). **Fix:** 2 concurrent Vision operations on devices under 12 GB.
2. Memory: scans render at 432 DPI (letter = 3672x4752, about 70 MB per copy); `fullResImageCG()` renders a fresh full-size
   copy up to 3 times per page (`StructuredDocumentParser.swift:696-702, 736, 756, 799`); page images live until the group
   of 4 finishes; no pixel cap (`+TokenLimits.swift:597-600`). **Fix:** render the full-size image once per page and reuse
   it; release each page's images when that page is done; cap pages over about 25 MP only (a normal page is 17 MP);
   wait for free memory (`os_proc_available_memory`) before starting a page.
3. `VisionOCRThrottle.synchronizeGPU` (:84-99) waits only on an empty command buffer of the app's own queue: it does not
   order anything against Vision. Fix the comment's claim or remove the call; do not invent a sync it cannot do.

Not changed: recognition level, languages, language correction, `minimumTextHeightFraction` (accuracy first, rule 3).

## Proof required before build 518

- A: main-thread busy time during a long scanned-PDF import in the iPad Air (5th generation) iOS 27 Simulator, before and
  after (Time Profiler or signposts), and the app sent to the background mid-import. Queue resume after a kill still works.
- B: peak memory (phys_footprint) per import before and after; every benchmark set before and after (B touches the OCR
  path: rule 6), with each set's run-to-run spread in mind (`measure-the-spread-before-chasing-a-drop` memory). Check disk
  first (10 GiB free on 2026-12-10).
- Build: `~/.agents/bin/buildlock -- bash scripts/build_simulator_smoke.sh`, no new warnings.
- On a device: his iPhone, a long scanned PDF, app sent to the background halfway. The real close is the iPad it was reported from.

## Not in scope

The `mailto` summary and frame order are already fixed in 517 (1c80961e). Recognition settings stay as they are.

## What was built (2026-12-10)

Commit f7a2125a, then the same day: the fixed cap of two Vision jobs under 10 GB was replaced by `VisionMemoryGate`
(each device keeps its width; a job beside others waits while the app has under 768 MB left, at most 10 s), at the
owner's word after he saw it made 8 GB devices slower. The queue-save coalescer is one per engine. Not built: page
drawing and token counting off main (a yield after each page instead), the pixel cap, a change to `synchronizeGPU`.
