---
name: testing-routes
description: Where each OpenIntelligence test, benchmark or answer-quality run can actually run (the Mac's iOS Simulator, a native Mac test, Xcode Cloud simulators and Macs, the owner's iPhone over devicectl or TestFlight), which of them have Apple's language model, what each costs the owner (his Mac's CPU, his phone, Xcode Cloud compute hours), and the commands. Use before starting any test or benchmark run longer than a few minutes, before saying a test "can't run" somewhere or "needs the phone", before spending Xcode Cloud hours, and when the owner asks "can you run this in the cloud", "can you do it without my phone", "do my Xcode Cloud hours count", "why is my CPU at 100%", or "how can we put this to rest".
---

# Testing routes

The owner's question, 2026-11-11: run the benchmarks without tying up his Mac (he games on it) or his iPhone,
using the 100 Xcode Cloud compute hours he pays for. This file is the settled answer. Re-check a row when Xcode,
macOS or iOS changes, and re-date it.

## The table

| Route | Apple's model | Costs him | Use for |
|---|---|---|---|
| iOS 27 Simulator on his Mac | **Yes**, after about a minute of `modelNotReady` [measured 2026-10, iOS 27.0]. The app turns its own model off there (`AppleFoundationLLMService.swift:110`, `LLMService.swift:380` and the `RAGService*` guards); tests that bring their own model (Evaluations, `ModelEnvironmentProbeTests`) are not affected | His Mac's CPU and about 3 GB of memory for the whole run | Answer-quality runs (all modes), UI robots, the demo copy |
| Native macOS tests on his Mac | Yes | His CPU, **and his real library**: the hosted suite imports and deletes in it (auto memory `mac-unit-tests-run-in-his-real-library`) | Single library-free classes only |
| Xcode Cloud, iOS simulators | **No, the model is not installed there.** Probe v2, 2026-11-25 (run 511, b4e50897): `availability` stays `available` for 9 minutes while 36 `respond()` attempts, 15 s apart and prewarmed, all fail with `ModelManagerError 1019`; the system log beside each says `UnifiedAssetFramework Code=5000 "There are no underlying assets"` and `Asset com.apple.gm.safety_deny.input.foundation_models_framework.api not found in Model Catalog`; the Private Cloud Compute model reports available and fails the same way. Earlier: The framework reports `available`, then every `respond()` fails at once with `ModelManagerError 1019`, and the runner's `intelligencetasksd` daemon crashed (SIGTRAP) during the run [measured, run 496, commit ef305172, 2026-11-11: `[ModelProbe] place=xcode-cloud model=iPhone16,1 availability=available waited=0s respond=error`; run 495 failed the same way] | Compute hours only; his Mac is untouched | The whole unit suite (about 1,706 tests a device) on three devices; anything that needs no model |
| Xcode Cloud, cloud Mac | **No.** Measured 2026-11-25 (run 512, `ci_scripts/cloud_mac_model_probe.sh` run on the cloud Mac itself): `VirtualMac2,1`, an Apple M2 Ultra (Virtual), macOS 27.2.1; `SystemLanguageModel` reports `unavailable(deviceNotEligible)` and 20 `respond()` attempts over 5 minutes all fail with `ModelManagerError 1046`; `fm` will not run without `sudo fm license`. It agrees with Apple DTS: Apple Intelligence "isn't available on macOS running on a VM" [documented, developer forums, read 2026-11-11] | Compute hours | Mac unit tests that need no model and no real library |
| His iPhone, `devicectl` launch | Yes, and Private Cloud Compute | The phone must stay unlocked with the app in front for the run | One-off device truth (speed, memory, thermal) |
| His iPhone, TestFlight build | Yes, and PCC; Apple's named route for testing PCC | The phone, while it runs | Release candidates |

**Recommended route for the answer benchmark** (Standard, Deep Think, Maximum): the iOS 27 Simulator on his Mac,
overnight, with one command he starts (it waits while a game is open):

```bash
bash scripts/bench_answer_modes.sh
```

It runs `AnswerQualityEvaluationTests` per mode on a patched copy (`scripts/sim_model_copy.py`), so the engine runs
the app's own `AppleFoundationLLMService` as on a phone (`OI_EVAL_MODEL=app`); a test-supplied model takes other
paths, since 17 places branch on that type. Results: `BenchmarkRuns/<date>-answer-modes/SUMMARY.md`. Xcode Cloud
cannot generate (run 496), so it carries the unit suite and every model-free check.

## Make a long run fast, giving nothing up (measured 2026-12-01)

| Do this | Why | Measured |
|---|---|---|
| Set `TEST_RUNNER_OI_RERANK_CACHE=<file>` (XCTest) or `SIMCTL_CHILD_OI_RERANK_CACHE=<file>` (headless), one file a lane, kept for the whole comparison | The Simulator runs the reranker on the CPU. `RerankScoreCache` returns the model's own score for exactly the same token ids, so a second arm or repeat does not score again | 8 table questions: 33.4 s to 9.4 s each, same sources 8 of 8. 4 research cases: 75 s to 45 s each, same retrieved list in all 12 comparisons |
| Build the copy with `scripts/sim_model_copy.py` of 2026-12-01 or later | It makes headless runs save the scores at both of their exits | without it a headless run kept none or half |
| Never `simctl uninstall` between table slices; give the research runs a Simulator of their own | `EvidenceReachBenchmarkTests` keeps its imported library and reuses it | 29 min an import of the 7 papers |
| Give up the test lock between slices, and queue the unit suite with a lower rank number | A 75-minute slice held the suite up | 49 min idle on 2026-12-01 |
| Keep a build's `Intermediates.noindex` until the smoke build has run; build the signed Mac app once, not signed and unsigned | Otherwise each compiles everything again | 3.5 min and 9 min |
| `-jobs 4` when nothing else runs, `-jobs 2` beside tests | | one full build 144 s against 390 s at `-jobs 2` (not the same load) |
| Write logs and results outside `~/Documents` and copy them in at the end | iCloud can evict them while the run writes, and a read then waits for a download | 2026-12-01: 508 of 1,604 tracked files evicted, reads of a minute |

Deep Think: in 10 of its table questions the model wrote for about 80 of 200 s; how much of the rest is the reranker is not measured.

## Xcode Cloud: what the hours buy

- Plan: 100 compute hours a month ($49.99) on top of the 25 the Developer Program includes [documented,
  developer.apple.com/xcode-cloud, read 2026-11-11].
- Hours are the **sum of every parallel action**, not wall time [documented, "Reviewing Xcode Cloud usage data"].
  Each test destination runs in parallel after one build-for-testing, so three simulators cost about three times
  the test time [inferred from the two statements].
- Measured: runs 489 to 495 of `Tests (manual)` took 26 to 30 minutes of wall time for the iOS action (three
  simulators) [measured 2026-11-11 from `/v1/ciBuildRuns/{id}/actions` dates], so a full run is roughly 1.5 compute
  hours, about 60 full runs a month. A run that dies in the first minute (493, 494) costs almost nothing.
- Workflow `Tests (manual)` (found by name; `scripts/xcloud.py` looks it up): Test - iOS on
  iPhone 15 Pro, iPhone 17 Pro Max and iPad mini (A17 Pro), iOS 27.0, scheme settings; manual or API start only, so
  release archives (`Default`) are untouched. Ask before changing it.

Commands: `scripts/xcloud.py`, from the repository root, always through `zsh -ic` because the App Store Connect
key's variables come from `~/.zshrc` (it never prints them). Push first: a run builds what `origin/main` holds.

```bash
zsh -ic 'python3 scripts/xcloud.py start'
```

```bash
zsh -ic 'python3 scripts/xcloud.py watch --against 496'
```

`watch` waits (it checks every 2 minutes, about 30 in all; run it in the background), then prints pass, fail and
skip per device, each failure's message, and with `--against` which tests are newly failing, fixed or still
failing. Lines a test printed are in the log bundle:

```bash
zsh -ic 'python3 scripts/xcloud.py logs 497 "SOURCE-MISS|ModelProbe" --after 8'
```

```bash
zsh -ic 'python3 scripts/xcloud.py list'
```

**To find out why a test fails in the cloud, make it print.** A test that prints what it saw (the passage, the
stored text, the model's error) turns one cloud run into a diagnosis; the log bundle keeps every printed line.
`SourceLookupImportTests` prints `SOURCE-MISS` and `SOURCE-STORED` blocks, and `ModelEnvironmentProbeTests` its
`[ModelProbe]` line.

Cloud traps:

- Only pushed commits run. Every commit here carries `[ci skip]`; that keeps `Default` from building and does not
  stop an API start of `Tests (manual)`.
- Custom environment variables can be set only in the workflow's Environment section (Xcode or the App Store
  Connect website) or in a committed test plan configuration; the API's workflow schema has no field for them
  [documented, read 2026-11-11]. They reach tests with the `TEST_RUNNER_` prefix, which `xcodebuild` strips.
- Tests run as `test-without-building`, with **no source checkout** [documented]. A test that reads fixtures
  through `#filePath` (`AnswerQualityEvaluationTests`, the golden harnesses) cannot find them in the cloud; its
  fixtures have to be in the test bundle's resources first.
- No physical devices: destinations are `SIMULATOR` and `MAC` only.
- **Run 498 (7774d508) is the baseline: all green, 1,683 passed and 24 skipped on each device.** Compare new runs
  with it (`watch --against 498`). The failures of runs 495 to 497 and their causes, fixed in 7774d508:
  - `TourTipTests.testEveryTipHasTextAndASymbol`: the X-Ray tip grew to 286 characters (9a1cd5ff); the limit is 220.
  - `StructuredKeywordOrderTests`: where the word tagger reads "ABC-101" as a noun (these simulators, not this Mac),
    its lowercase copy counts as a code and comes first, so the uppercase codes are deduplicated away (since f7c1b484).
  - `SourceLookupTests.testATablePassageIsFoundByItsCells`: the no-HEADERS column-name pattern in
    `PassageLocator.withoutImportLabels` (60c62e12) also eats a row's last cell and the next `ROW n:` label when rows
    run together on one line.
  - `WatchedFolderPathTests.testAFileThatCannotImportIsReportedOnceAndNotRetried`, flaky (3 of 3 in 495, 1 of 3 in
    496): `WatchedFolderService.check` holds back the "couldn't be imported" note while anything at all is importing,
    not just this folder's files; the shared test host always has something in flight.
  - `SourceLookupImportTests.testEveryKindOfFileFindsItsOwnPassages` (csv, since f7c1b484): the import now writes a
    table's named values as `1 notice: 31 days` (row key, then name and value); `PassageLocator.cellValues` strips all
    before the colon, so the row key is lost and the values no longer line up with the file (run 497's printout).
  - Flaky, 1 of 3 in run 497, no message, passed in 498: `ShortcutsActionTests.testAskAboutADocumentRestsOnlyOnThatDocument`.
    Watch for it again. Also flaky: `WatchedFolderPathTests.testADocumentTwoFilesShareStaysWhenOneChanges`, 1 of 3 in
    run 499 with no message, passed in 496 to 498 (it waits on imports in the shared test host; it reads no note).
- Flaky on the local iOS 27 Simulator under load: `SyncPassOffMainThreadTests.testASyncPassWaitingOnAHeldFileLeavesTheMainThreadFree`
  (counts main-actor turns during a held-file wait; needs more than 4). Failed once in the full suite on fc162189 (1 turn in 6 s)
  and 1 of 3 alone on 9c50ff59 (3 turns in 1.5 s), passed the other runs (2026-12-05, `BenchmarkRuns/2026-12-03-manual-fix`).
- A local "Simulator 240 run" covers only the classes it names. Compare a new red run with the last one
  (`watch --against`) before calling anything a regression.
- Printed lines come from the log bundle (about 0.5 MB). Some runs have none (497): `xcloud.py logs` then reads the
  iPhone 15 Pro result bundle (about 60 MB, one device's output, through `xcresulttool get log --type action`).

## His iPhone without tapping

`xcrun devicectl device process launch --terminate-existing --environment-variables '{"OI_...":"..."}' --console
--device <id> Gunndamental.OpenIntelligence` starts the app with settings and streams its output; `device copy from
--domain-type appDataContainer --domain-identifier <bundle id>` copies results out [measured, `devicectl --help`,
Xcode 27.0, 2026-11-11]. The phone must be unlocked. A test or benchmark launched this way runs in **his real app
container and library**, so a benchmark there needs a separate bundle-id copy ("Bench"), which needs a signing
change in hard-boundary files: ask first. `xcodebuild test` over Wi-Fi is unverified.

## Traps on his Mac

- He games on it. Before any local `xcodebuild`, Simulator boot or benchmark, check he is not playing; a run that
  pushes the CPU to 100% while he plays is the failure this skill exists to prevent (2026-11-11). Timers run about
  14 times slow with a game in front (`MACHINE-MAP.md`).
- One `xcodebuild` at a time; shut the simulator down when done; give each run its own simulator.
- A freshly erased simulator reports `modelNotReady` for about a minute: wait with a real `respond()`, not the
  availability flag (auto memory `fm-availability-flag-lies`).

## Settling a "can it run there" question

Write a one-test probe that always passes and prints what it found, push it, run it where you are unsure, and read
the printed line. `OpenIntelligenceTests/Services/AIPlatform/ModelEnvironmentProbeTests.swift` does this for the
model: it prints `[ModelProbe] place=... availability=... waited=...s respond=...`.
