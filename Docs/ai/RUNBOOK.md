# Runbook

**Read this file by section, never whole** (it is large): `grep -n '^## ' Docs/ai/RUNBOOK.md` lists
the sections; read the one your task needs. Build and test are `## Build` and `## Test`.

Every command below is labeled. **Verified** means it was run in this repository and its output
read, with the date. **Recorded** means it comes from repository evidence but has not been re-run
recently. Do not promote a recorded command to verified without running it.

## Before anything else: the iCloud check

The repository lives in iCloud-synced `~/Documents`. When a build fails in a way that makes no sense
(duplicate symbols, invalid redeclaration, a type declared twice, a codesign "resource fork, Finder
information, or similar detritus not allowed" error, or git reporting a broken ref name), run this
**before** debugging code:

```bash
scripts/check_icloud_conflicts.sh --fix
```

*Recorded.* Read the script's header for what it repairs. `--quiet` reports only on damage and is
what `build_simulator_smoke.sh` calls; plain invocation reports and exits 1 if damaged.

`.git` is a file containing `gitdir: .git.nosync`. That is deliberate. Do not convert it back.

## Setup, from a fresh clone

*Recorded, not run from a clean machine.* The steps that are not obvious:

1. **Clone outside `~/Documents`.** The existing checkout is inside it, which is the source of most
   failures on this list, and `DECISIONS.md` records that as a live problem rather than a choice.
   A new clone should not repeat it.
2. **Xcode 27.** Since 2026-09-10 the release is installed at `/Applications/Xcode.app`
   (27.0, build `27A266a`, Swift 6.4) and `xcode-select` points at it. `/Applications/Xcode-beta.app`
   is **gone**; commands in this file used to name it and would now fail. The iOS deployment target
   is 26.0 and the tests need an iOS 27 simulator runtime, a separate download in Xcode's Platforms
   pane; `iPhone 18 Pro` and `iPhone 18 Pro Max` on iOS 27.0 are installed.
   `[evidence_level: measured, confidence: exact, evidence_source: PlistBuddy on Xcode.app version.plist, xcrun simctl list, 2026-09-10]`
3. **SwiftPM does fetch from the network.** The in-tree package at
   `OpenIntelligence/swift-transformers` is a **shim**, not the dependency: its only source file is
   `@_exported import Tokenizers`, and it depends on
   `https://github.com/DePasqualeOrg/swift-tokenizers.git`, pinned at 0.7.1 in `Package.resolved`.
   A clone with no network cannot resolve. This file previously said the opposite.
   `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/swift-transformers/Package.swift, Package.resolved]`
4. **Fastlane needs Ruby.** `Gemfile` and `Gemfile.lock` are tracked; `bundle install` if you are
   doing release work. Credentials come from the three `APP_STORE_CONNECT_` variables in the App Store Connect
   credentials section, not from `.env.appstore`, which no lane reads (corrected 2026-12-24).

## Route the task

```bash
python3 .codex/skills/route-openintelligence-work/scripts/repoos_router.py preflight --task "<request>" --path <path>
```

*Verified 2026-08-07.* Prints the matched route, risk, approval mode, allowed and forbidden edit
paths, required tests, and required doc updates. All binding.

It reports the release as three facts, not one: `version` (what new work targets), `state`
(`shipped` or `in_development`), and `last_shipped`. When `[Unreleased]` holds entries the state is
`in_development` and `version` comes from the `<!-- next-version: X -->` marker beside the
`[Unreleased]` heading in `CHANGELOG.md`. Move that marker when the target changes. If it reports
`unreleased`, the next version has not been named: name it rather than guessing.

## Build

```bash
bash scripts/build_simulator_smoke.sh
```

*Recorded; re-verified 2026-12-03: BUILD SUCCEEDED. "No warnings" (2026-12-02, 174 s) was an incremental build that recompiled little: a build from scratch of 9c50ff59 (5.9's source) reports 129 warning sites in app code, mostly main-actor isolation, and the bar is no warning that the base build lacks (compare the two logs by file and message).* The reliable path, and what the RepoOS
routes require before ending a code-modifying turn. It runs the iCloud conflict check first, builds the
`OpenIntelligence` scheme against `generic/platform=iOS Simulator` (since 2026-12-02; the named `iPhone 17 Pro`
default failed once that simulator was deleted), writes DerivedData to `.simulator-smoke.nosync/`, then
copies the `.app` to `/tmp`, strips extended attributes with `xattr -cr`, ad-hoc signs it there, and
copies it back. Override the destination with `OPENINTELLIGENCE_SIMULATOR_DESTINATION`.

Full log lands in `.simulator-smoke.nosync/xcodebuild.log`.

## Run the app

`build_simulator_smoke.sh` builds, strips, and codesigns, and then stops. It never installs or
launches, so it proves the tree compiles and signs and nothing about runtime behavior.

**Xcode is the supported path:** open `OpenIntelligence.xcodeproj`, pick an iOS 27 simulator, Run.

To drive it headlessly from the built product, *unverified*, after a smoke build:

```bash
xcrun simctl install booted .simulator-smoke.nosync/DerivedData/Build/Products/Debug-iphonesimulator/OpenIntelligence.app
```

The app switches Apple's model off in the Simulator, so the app as built writes no answers there.
`scripts/sim_model_copy.py` makes a copy that does, on the iOS 27 Simulator (corrected 2026-12-24: this said
on-device generation could not run there at all). Private Cloud Compute still needs a device, so anything claiming to
verify that routing from a simulator run is wrong.

## Reading the route from Console.app

Since 2026-09-14 every generation writes two lines to the unified log, one when the session is
resolved and one when the receipt is written, from a Release build with no debugger attached.
That is the only way to see from outside the app whether an answer was written on the device or on
Private Cloud Compute; `Response` carries nothing naming the backend, so the app's own record is
the only source.

1. Connect the iPhone, open Console.app, select the device, and click Start.
2. Filter with this predicate (paste it into the search field as a raw filter, or set Subsystem
   and Category from the search token menu):

   ```text
   subsystem == "Gunndamental.OpenIntelligence" AND category == "routing"
   ```

3. Ask a question in the app. Expect a pair like:

   ```text
   route started actual=onDevice intended=onDevice reasoning=none plan=1A2B3C4D policy=pcc-dynamic-router-v2
   route completed actual=onDevice intended=onDevice fallback=none attempts=1 plan=1A2B3C4D policy=pcc-dynamic-router-v2
   ```

   `actual=privateCloudCompute` with a `reasoning=` level is a Private Cloud Compute answer.
   `intended` differing from `actual` with a `fallback=` code is a planner or runtime fallback;
   the codes are `ModelRouteReason` raw values. `plan=direct` is a generation with no execution
   plan behind it (title generation, the benchmark harness).

The same lines can be read after the fact with `log show --predicate '...' --last 1h` on a Mac
running the macOS app, or from a sysdiagnose. They are `notice` level on purpose: `info` is held in
memory and only written out when a fault occurs nearby, so a healthy app would show nothing.

**Corrected 2026-12-24:** Apple's model does answer in the iOS 27 Simulator. The app switches its own service off there, and `scripts/sim_model_copy.py` makes a copy that uses it.

**What this cannot do:** run in the simulator with the app as built. Its Foundation Models service is device-only, so the generation
paths that emit these lines never execute there; `RouteLogLineTests` pins the line's shape and the
device pins its arrival. *Unverified on a device as of the day it was written; the roadmap row
closes when a TestFlight build shows the pair under that predicate.*

## A long build can take this Mac down: guard memory

Measured 2026-09-20: this Mac has 18 GB. A cold full `xcodebuild test` ran two `swift-frontend`
processes to 15.5 GB and 15.4 GB, macOS killed 340 and then 888 processes, and the machine rebooted
with nobody present. Incremental builds reusing `/private/tmp/oi-build` peak near 2 GB per compiler
and are safe. Run any long build with a guard beside it, which ends that build and nothing else (until 2026-12-24 it
ended every `xcodebuild` and compiler on the Mac, another session's included):

```bash
~/.agents/bin/buildlock --name "guarded build" -- bash -c '
  kt() { for c in $(pgrep -P "$1"); do kt "$c"; done; kill "$1" 2>/dev/null; }
  xcodebuild "$@" & B=$!
  ( while kill -0 "$B" 2>/dev/null; do sleep 5
      free=$(memory_pressure | awk "/free percentage/ {print \$NF + 0}")
      [ -n "$free" ] && [ "$free" -lt 15 ] && { kt "$B"; break; }
    done ) &
  wait "$B"
' guarded <arguments>
```

The guard starts inside the lock, with the build. The memory it reads is the whole Mac's, so a guard started outside
would end a build still waiting in line for memory another session's build is using. `guarded` is only the script's name.

`kt` ends the children first, because the compilers run under Xcode's build service and outlive an `xcodebuild` that is
killed alone.

The simulators on this Mac are deleted between sessions (2026-09-28, 10-02, 10-07, 10-10 and again
before 10-12), so do not trust an id written here, the old `25E29FA1-6A22-4A86-AE9F-A6F48411E6D0`
included. Look first, and make one when the list is empty:

```bash
xcrun simctl list devices | grep 'OI 5.7 tests'
```

```bash
xcrun simctl create "OI 5.7 tests" "iPhone 18 Pro" com.apple.CoreSimulator.SimRuntime.iOS-27-0
```

The second command prints the new id (`DE0883DB-2849-47F9-93AE-23C4E880FDED` on 2026-10-12). Use it as
the destination, boot it, and wait for `(Booted)` in `xcrun simctl list devices` before starting
`xcodebuild`. `[evidence_level: measured, confidence: exact for 2026-10-12, evidence_source: xcrun simctl list devices returned no devices at about 20:24 PT; the create command returned the id above at 20:26]`

## Test

Scheme `OpenIntelligence`, test target `OpenIntelligenceTests`, Xcode 27 at
`/Applications/Xcode.app`.

> **Was blocked 2026-09-10, fixed 2026-09-11 in `33a3779`. The suite runs.** For a day
> `xcodebuild test` could not link `OpenIntelligenceEngine.framework`: every `Tokenizers.*` symbol
> was undefined. The Engine's sources `import Tokenizers` directly, but the target declared only the
> `TransformersTokenizers` shim that re-exports it, and Xcode links a product's transitive package
> dependencies into an **application** target and not into a **framework** target.
> `Tokenizers_<hash>_PackageProduct.framework` was built and sat unused in the same
> `PackageFrameworks` directory. The app, the simulator smoke build and Xcode Cloud were never
> affected, because only the test bundle links the Engine as a standalone unit. The fix added the
> `Tokenizers` product to `packageProductDependencies` on **both** targets, which is the part worth
> remembering: wiring only the Engine moved the identical failure to the app.
> `[evidence_level: measured, confidence: exact, evidence_source: full Ld command line before the fix; green suite after it, Xcode 27.0, iOS 27 simulator]`

```bash
xcodebuild test -scheme OpenIntelligence -destination "platform=iOS Simulator,id=<UDID>" -derivedDataPath /private/tmp/oi-build -test-timeouts-enabled YES
```

*Recorded.* Two things are required and neither is the default:

1. **Target an iOS 27 simulator explicitly, by UDID.** The current one is named above, under the
   memory guard (the iPhone 18 Pro; the iOS 18.x and 26.5 runtimes were removed on 2026-09-21).
   UDIDs change when runtimes are reinstalled, so query for a current one:

   ```bash
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl list devices available
   ```

   Plain `xcrun simctl` uses the wrong Xcode and hides the iOS 27 runtime.

2. **Keep DerivedData outside `~/Documents`,** or `codesign` fails on the swift-tokenizers and
   swift-transformers bundles.

Single suites:

```bash
xcodebuild test -scheme OpenIntelligence -only-testing:OpenIntelligenceTests/HybridSearchServiceTests -derivedDataPath /private/tmp/oi-build -destination "platform=iOS Simulator,id=<UDID>" -test-timeouts-enabled YES
```

**Unit tests on the Mac: single library-free classes only (2026-11-03).** The test target builds for macOS only
with `SDKROOT=macosx` on the command line (without it the target compiles for iOS and fails with "Unable to resolve
module dependency: 'OpenIntelligence'"), and `SourceTextViewTests.swift` guards its UIKit code with
`#if canImport(UIKit)`:

```bash
xcodebuild test -project OpenIntelligence.xcodeproj -scheme OpenIntelligence -destination 'platform=macOS' -derivedDataPath /private/tmp/oi58-mactest-dd SDKROOT=macosx -only-testing:OpenIntelligenceTests/SpeechTranscriptionTests MARKETING_VERSION=5.8
```

**Never run the whole suite there.** The Mac test host is the real app with the real bundle id, so it runs in
`~/Library/Containers/Gunndamental.OpenIntelligence`, the owner's own libraries, and iCloud syncs what it does. On
2026-11-03 the whole suite imported and removed about 40 test notes in his Library 6, ran the Set Answer Mode, Set
Active Library and Create Library actions against his settings, self-healed his documents in the middle of the tests,
and crashed once in `BNNSVectorDatabase.writeMetadataFile`; two test notes were left behind. It ran 1,415 cases with 6
failures across two launches, none of which can be read as the code's fault in that state. Until the tests point
storage at a temporary folder, run on the Mac only classes that touch no library (the speech tests passed that way,
2 tests, 1 skipped for Speech Recognition permission). *Recorded.* `[evidence_level: measured, confidence: high]`

**The smoke build on this Mac (2026-10-14; since 2026-12-02 the script's default is `generic/platform=iOS Simulator`,
so it needs no named simulator).** `scripts/build_simulator_smoke.sh` defaulted to a simulator named
"iPhone 17 Pro", which no longer exists here, and still defaults to DerivedData inside the repository. Run it from the tested copy
in `/private/tmp/oi-src`, with the test simulator and the shared DerivedData, so it builds incrementally:
`cd /private/tmp/oi-src && OPENINTELLIGENCE_SIMULATOR_DESTINATION="platform=iOS Simulator,id=<UDID>"
OPENINTELLIGENCE_SIMULATOR_DERIVED_DATA=/private/tmp/oi-build OPENINTELLIGENCE_SIMULATOR_ARTIFACT_DIR=/private/tmp/oi-smoke
bash scripts/build_simulator_smoke.sh`. *Recorded:* `BUILD SUCCEEDED` on `b4618e0`'s tree, nothing recompiled.

**"The test runner hung before establishing connection" (2026-10-14).** Twice in a row on one build the test host
started and no test ran, after 398 s each time; the third run of the same build ran all 1,003 tests. Run it again
before reading a code change into it, and look at the app's own trace (below) for where the launch stopped.
*Cause, measured 2026-10-15:* the two crash reports from that day's hung runs
(`~/Library/Logs/DiagnosticReports/OpenIntelligence-2026-10-15-075946.ips` and `-081157.ips`, process path in the test
simulator) are a `0x8BADF00D` process-launch watchdog kill: the test host used its 30 s of wall-clock time inside
`dyld_sim` loading libraries, with 1.9 s and 2.5 s of its own CPU, while the Mac's total CPU over those 30 s was 330 s,
another session's build saturating every core. So it is the machine, not the app's launch code. On 2026-10-15 a second
attempt, after shutting the simulator down, booting it and waiting for `xcrun simctl bootstatus <UDID> -b`, ran the
whole suite each of the three times the first attempt failed this way.

**Import tests refused with "Document quota reached" (2026-10-20).** The hosted tests run in the test simulator's copy of the app, on its free plan of five documents, and documents an earlier run left there count. That evening a library the opt-in `AnswerQualityEvaluationTests` had made held five, so the four tests that had imported a note by the time the run was stopped (the Add to Library test in `ImportTargetLibraryTests` and three in `ShortcutsActionTests`) each waited out their minute and failed. Before reading an import test's failure into a code change, run `grep -c 'Document quota reached' <log>`. `xcrun simctl uninstall <test UDID> Gunndamental.OpenIntelligence` removes the app's copy and everything in it, and the next run installs it again; the rerun that evening ran 1,324 tests with 7 skipped and 0 failures (the seventh skip is the silent-audio test, which skips on a freshly installed app). *Recorded.*

**Answers graded by a model judge (opt-in, added 2026-10-21).** `AnswerQualityEvaluationTests` imports the benchmark's
fixtures into a library of its own, answers each case with Apple's on-device model through the Ask My Documents runner
and grades it with `ModelJudgeEvaluator`. It is skipped unless `OI_MODEL_EVALS=1` reaches the runner:

```bash
TEST_RUNNER_OI_MODEL_EVALS=1 GUARD_DISK_MB=1500 OI_SCRATCH=/private/tmp bash ~/.agents/oi-robot/scripts/build57.sh test-without-building <log> -only-testing:OpenIntelligenceTests/AnswerQualityEvaluationTests
```

About 7 minutes in the iOS 27.0 Simulator, where Apple's model generates; `TEST_RUNNER_OI_EVAL_TOPK=<1..12>` sets the
passages per question (default 3, the action's own). The run prints `correct: <mean> over 20 cases`, and the report is
an `.xcevalresult` attached to the test inside the run's `.xcresult`
(`xcrun xcresulttool export attachments --path <xcresult> --output-path <dir>` writes it out; it is JSON). Measured
2026-10-21: 0.3, mostly the dataset's misses (`CHANGELOG.md` 5.7). It removes its library at the end and any an earlier
run left at the start. `[evidence_level: test_verified (three runs), confidence: high]`

### The actions through the system: the UI-testing target *(added 2026-10-14)*

`OpenIntelligenceUITests` has its own scheme, so the commands above are unchanged. It runs actions the
way Siri and Shortcuts run them, with Apple's AppIntentsTesting (iOS 27 only), on the iOS 27 simulator:

```bash
xcodebuild build-for-testing -scheme OpenIntelligenceUITests -destination "platform=iOS Simulator,id=<UDID>" -derivedDataPath /private/tmp/oi-build
```

```bash
xcodebuild test-without-building -scheme OpenIntelligenceUITests -destination "platform=iOS Simulator,id=<UDID>" -derivedDataPath /private/tmp/oi-build
```

*Recorded 2026-10-14:* 2 tests, 0 failures, 101.8 s. Each test launches the Debug app with
`--uitest-stand-in-model`, a fixed answer in place of the model the Simulator lacks
(`OpenIntelligence/App/UITestSupport.swift`), and adds and removes notes whose names start with
"UITest quillberry" in the simulator's copy of the app, the same copy the unit suite is hosted in.
Two traps. A library made in the Simulator holds all-zero vectors, so a test that waits on "Find
Passages" or "Check a Claim" waits forever: their similarity floor drops everything. (Recorded before
`67977e4`, later that night, which gives a Simulator library real vectors from the CPU embedder; whether
the two find the note in the Simulator since then has not been tried, 2026-10-19.) Wait on the
document lookup instead (`definitions.entities["OIDocumentEntity"].entities(matching:)`), as
`ShortcutsSystemTests` does. And what went wrong inside the app shows only in the app's own trace,
`Documents/pipeline_trace.log` in its simulator data folder
(`xcrun simctl get_app_container <UDID> Gunndamental.OpenIntelligence data`), not in the xcodebuild log.

## Answer quality by mode, overnight (added 2026-11-11)

```bash
bash scripts/bench_answer_modes.sh            # Standard, Deep Think, Maximum, then Standard with the test's model
```

Grades 20 answers per mode with Apple's Evaluations model judge (`AnswerQualityEvaluationTests`) in the iOS 27
Simulator, through the app's own model service on a patched scratch copy (`scripts/sim_model_copy.py`). It waits
while a game runs, keeps the Mac awake, builds at two jobs into `/private/tmp/oi-eval-dd` (incremental after the
first night), and writes `BenchmarkRuns/<date>-answer-modes/SUMMARY.md`. Where each kind of run can go and why: the
`testing-routes` skill. `[evidence_level: code_verified, confidence: medium, not yet run end to end]`

## Retrieval benchmark

The 20-case quality matrix runs the **macOS** app headlessly, once per case, against fixtures in
`Benchmarks/ResearchFixtures/tiny_research_suite/`. Two things about it are not obvious and cost a
full session each when rediscovered.

**1. The benchmark app must be built with code signing disabled.** The normal macOS Debug build is
sandboxed: `OpenIntelligence.entitlements` has carried `com.apple.security.app-sandbox` since
`98dfa14` on 2026-07-14, with only `files.user-selected.read-only` through 5.9 and
`files.user-selected.read-write` from 5.9.1 (2026-12-24). Either one covers only the files a person picks in a panel,
so a sandboxed app still cannot write to the per-case storage directory the harness creates under `$TMPDIR`, so ingestion never lands, the run
falls through to `No documents loaded - using direct LLM chat mode`, and every case answers from
model priors with `Chunks: 0`. The harness reports this as
`no answer produced (agentic path did not complete headlessly)`, which points away from the cause.
The real signal is in each report: `Failed to persist ingestion queue: You don't have permission to
save the file "ingestion_queue.json"` (curly apostrophe, so grep for `have permission to save`).

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme OpenIntelligence -destination "platform=macOS" -configuration Debug -derivedDataPath /private/tmp/oi-mac-nosbx -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

*Recorded 2026-08-09.* These are the same flags `scripts/build_simulator_smoke.sh` already uses, and
they do not touch the hard-boundary `.entitlements` file. Confirm the result before benchmarking:
`codesign -d --entitlements - <app>` must print no entitlements.

**Corrected 2026-08-12.** This paragraph used to say an agent could not run the command because the
permission classifier refuses anything altering code signing. That is wrong on both counts: the
command runs fine, and what actually blocks it is the repository's iCloud location, not signing. See
the next item.

**1b. `xcodebuild` deadlocks on this repository's path, and the fix is to build from a copy.**
Anything that opens the project (`build`, `test`, even `-showBuildSettings`) can hang forever at the
"Command line invocation" header, spawning no `XCBBuildService` and creating no DerivedData, while
`xcodebuild -version` and `-list` still work. Sampling the hung process shows the blocked thread in
`-[DVTFilePath performCoordinatedReadRecursively:]` under `Xcode3Project initWithFilePath:`, parked
in `semaphore_wait_trap`. That is **NSFileCoordinator**: a coordinated recursive read against
iCloud-synced `~/Documents` never returns, even though plain `ls -R` on the same path is instant and
no file is dataless.

```bash
rsync -a --exclude 'BenchmarkRuns/' --exclude '.simulator-smoke.nosync/' --exclude 'Benchmarks/run/' ./ /private/tmp/oi-src/
```

Then run the build above from `/private/tmp/oi-src`. Verified 2026-08-12 by direct A/B: the same
`-showBuildSettings` invocation hangs indefinitely in `~/Documents/GitHub/OpenIntelligence` and
returns instantly from the copy. Keep `.git.nosync` in the copy so build phases that shell out to
git resolve the right commit.

**Diagnose by sampling, not by guessing.** `sample <pid> 3 -mayDie` answered this in one shot.
Clearing `com.apple.DeveloperTools`, quitting Xcode, `DVTEnableCoreDevice=disabled`,
`-destination-timeout`, `-target` instead of `-scheme`, and restarting the CoreDevice XPC services
all failed, and clearing the cache is actively misleading because it makes `-list` succeed while the
next build still hangs.
`[evidence_level: measured, confidence: exact, evidence_source: sample(1) of the hung xcodebuild; A/B of identical invocations in ~/Documents vs /private/tmp/oi-src]`

**2. The first launch of a freshly built binary pays model warm-up, and it is minutes.** Do not lower
`--timeout` to "fail fast". A cold first case exceeded 240s and was killed; warm cases on the same
binary run 12 to 22 s, and the harness discards all output on timeout, so a too-short timeout destroys
the evidence that would explain it. Leave the 600s default.

```bash
python3 scripts/run_quality_matrix.py --app /private/tmp/oi-mac-nosbx/Build/Products/Debug/OpenIntelligence.app --modes standard --pcc deny
```

*Verified 2026-08-09, re-run twice on 2026-08-11.* Writes `BenchmarkRuns/<timestamp>-matrix/` with
`report.md`, `results.json`, and a per-case report under `reports/`. `BenchmarkRuns/` is gitignored
in full, so no run survives a fresh clone. Running the instrumented binary from the repository root
drops a `default.profraw`, now gitignored.

**3. Stage figures from before 2026-08-11 are not comparable to anything after it.** The ground
truth changed, not the pipeline. Every `multi_hop_project_m*` case credited one of the two documents
its question requires, because `build_eval_dataset.py` read the manifest's singular `expected_source`
and `run_quality_matrix.py` passed that one filename to the harness. Ranking the *other* required
document first therefore scored as a demotion, which is where `rerank` MRR@10 0.972 and `final` 0.917
came from against a `vector` stage at 1.000. Both scripts now prefer a plural `expected_sources`.
With the correct ground truth every stage reads 1.000. **Do not read that as a pipeline improvement,
and do not diff a pre-08-11 run against a post-08-11 one at the stage level.** Accuracy, abstention
and hallucination counts are unaffected and remain comparable.

**4. The synthetic fixture cannot score a model change, and the reason is the corpus, not the
sample size.** `run_quality_matrix.py` creates a fresh store per (case, mode) and ingests only that
case's `input_files`, so each case is scored against an index holding nothing but its own expected
documents. On the 2026-08-11 run the vector stage saw two to five candidates per case, every one of
them correct. `R@5` asks whether the right document is in the top five when there are at most five
candidates and all are relevant, so the 1.000s were arithmetic. External data and a larger `n` do
not move that on their own. Treat a green run on this pack as "no regression detected", never as
evidence that a change helped.
`[evidence_level: run_artifact_verified, confidence: exact, evidence_source: BenchmarkRuns/20260811-150328-matrix/reports/*.txt STAGE METRICS; run_quality_matrix.py:391, :720]`

**5. Use the QASPER pack to measure anything.** `Benchmarks/ResearchFixtures/qasper_external_v1/`
carries 83 cases whose questions, answers and evidence come from QASPER (CC BY 4.0), and declares a
shared 40-paper `pool` that is ingested for every case, so each question is asked against 39
distractor papers.

```bash
python3 scripts/run_quality_matrix.py --app /private/tmp/oi-mac-nosbx/Build/Products/Debug/OpenIntelligence.app --manifest Benchmarks/ResearchFixtures/qasper_external_v1/manifest.json --modes standard --pcc deny
```

Ingestion is much heavier than the synthetic pack: every case ingests the whole pool, roughly
135,000 words, because the harness cannot share one index across cases without losing the
document-name mapping (see the note in `run_one`). Budget accordingly and do not lower `--timeout`.

Rebuild or verify the corpus with `scripts/build_external_fixtures.py`; `--check` is offline and
compares against `fixtures.lock.json`.

> **Superseded, 2026-11-11.** Apple's model generates in the iOS 27.0 Simulator on this Mac after about a minute
> of `modelNotReady` (measured 2026-10, auto memory `simulator-demo-copy-pipeline`). The app's own guards still
> switch its model off there, so a run through the app needs the demo copy, and tests that bring their own model
> (Evaluations, `ModelEnvironmentProbeTests`) work as they are. Where each kind of run can go, and what it costs
> the owner: the `testing-routes` skill. The August text below is kept as the record.
> `[evidence_level: measured, confidence: high]`

**5b. Do not run the benchmark on the iOS Simulator. Measured 2026-08-12.** It is the obviously
right destination on paper: a simulator has its own filesystem container, so it cannot pollute the
real app library, and it is the platform this app ships on. It does not work, because **Apple
Intelligence cannot generate in the Simulator on this machine**. One case at `--pool-limit 10`
exceeded ten minutes and then failed, against 170s on macOS:

```
[ReasoningChain] All 8 sessions failed to produce an insight
[Agentic] Failed: The on-device model did not return a usable response across 8 reasoning sessions
```

Ingestion and retrieval are fine; the agentic path retries eight reasoning sessions before giving
up, and that loop is the ten minutes. At 83 cases: 14+ hours in which every case fails.

**The trap:** with one document and a simple query it falls back to extractive quickly and looks
healthy. The escalation only appears at a realistic pool size, so a small smoke test will tell you
it works.

The framework itself loads and reports `availability: available`; generation dies in
`ModelManagerError 1026`. A bare probe with no app code involved reproduces it, and the same probe
on the host Mac generates real text, so the machine is capable. Locale is `en_US` on both sides and
erasing the simulator cleared the unrelated `com.apple.modelcatalog` errors. Apple's forums document
this error pair; the remedy is toggling Apple Intelligence off, restarting the Mac, and turning it
back on, which the owner has declined. **Re-check after any Xcode or macOS update**: if the probe
generates, move the benchmark to the Simulator, and remove the three `#if targetEnvironment(simulator)`
guards in `LLMService` and `RAGService` at the same time.
`[evidence_level: measured, confidence: exact, evidence_source: bare FoundationModels probe host vs simulator; one full case per target]`

**7. Watch a run for defect shapes, and run six cases before eighty three. Added 2026-08-16.**
Attach the watcher to any run and it reports per case, the moment a case lands, rather than at the
end:

```bash
scripts/watch_benchmark_defects.sh BenchmarkRuns/<run>/results.jsonl <harness-log> 6
```

It prints a line only for a case carrying a known failure signature, a heartbeat every ten clean
cases, and every terminal state including a crash or a stall. Silence means healthy. That last part
is deliberate: a filter matching only the happy path is silent through a crash, and silence then
looks exactly like progress.

### Tests on a physical device

*Verified 2026-08-18.* Nothing in this project had ever run on real hardware before that date, and
the reason was not effort:

```
Library not loaded: /Library/Frameworks/OpenIntelligenceEngine.framework/OpenIntelligenceEngine
```

`OpenIntelligenceEngine.framework` is built with an absolute macOS install name and is embedded
nowhere. The app does not link it so the app runs fine; the test bundle links it and cannot load. In
the simulator that path resolves, which is why 238 tests pass there and **zero** ran on device.

```bash
scripts/run_device_tests.sh
```

`ONLY=OpenIntelligenceTests/EmbeddingProviderAgreementTests scripts/run_device_tests.sh` for one
suite. The script embeds the framework into `OpenIntelligenceTests.xctest/Frameworks`, where the
bundle's rpath already points, rewrites both install names to `@rpath`, and re-signs. No project
change, so it needs no hard-boundary approval. The real fix is `DYLIB_INSTALL_NAME_BASE` in
`project.pbxproj` and is tracked in Notion.

Three things that will waste time otherwise:

- **USB only.** Wireless fails with `Failed to allocate RSD device` during `enablePersonalizedDDI`.
  Confirm `Transport Type: wired` in `xcrun devicectl device info details --device <uuid>`.
- **Two different identifiers for one phone.** `xcodebuild` takes the CoreDevice UUID
  (`B1483F12-…`), `xctrace` takes the hardware UDID (`00008140-…`). The wrong one gives
  "No devices found matching".
- **Never re-sign the `.app` without `--entitlements`.** It strips `application-identifier` and
  install fails with `_validateApplicationIdentifierForNewBundleSigningInfo` and the message
  "Please try again later", which describes nothing. Capture them first with
  `codesign -d --entitlements :- <app>`.

### Profiling with Instruments, headlessly

*Verified 2026-08-18.* `xctrace` drives every Instruments template from the command line, against
the Mac build or a wired phone, with no GUI. Xcode 27 ships **Core AI**, **Core ML** and
**Foundation Models** templates; `xcrun xctrace list templates` prints all 30.

```bash
xcrun xctrace record --template "Foundation Models" --output /private/tmp/x.trace \
  --time-limit 8m --no-prompt --launch -- <binary> <args>

xcrun xctrace export --input /private/tmp/x.trace \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost"]' --output /private/tmp/x.xml
```

The XML interns repeated values: a `<row>` child carries either a literal with `id=` or a `ref=`
pointing at an earlier `id`. Resolve the refs or every field reads empty. Useful schemas are
`os-signpost` for framework intervals and `life-cycle-period` for launch phases.

Measured this way on 2026-08-18: a Deep Think query is **90% generation** (48.7s of 54.2s across 8
generations), and app launch to first frame on device is **0.69s**, of which 0.547s is initial frame
rendering. The `Hang detected: 4.5s` lines in console captures are therefore **not** launch cost.

### Deep Think has never been benchmarked

> **Out of date, 2026-11-11.** Deep Think was graded after this was written: `paired-retry` 2/8 and
> `postfix-citations` 3/8 against Standard's 4/7 and 5/8 (QASPER, pool 10, `BenchmarkRuns/LEDGER.md`). Since then
> every mode has been graded: on 5.9's final code the 20-question answer test, each question asked twice, scored
> Standard 39 of 40, Deep Think 40 and Maximum 38 (5.8: 38, 35, 40), and the 158 table questions scored Standard 138
> and Deep Think 139 (5.8: 135, 139); ledger entries of 2026-12-01 and 12-02.
> `[evidence_level: measured, confidence: high, evidence_source: LEDGER.md rows paired-retry, postfix-citations]`

Every run in `BenchmarkRuns/` is `modes: ["standard"]`. There is no baseline and no timing
history for `deep-think` or `maximum`, which means the mode the 2026-08-18 reasoning-chain
session cap changes is the one mode nothing has measured.

Standard mode, 25 cases, measured twice: **1h52m** (`tokfix`) and **2h52m** (`coreml-provider`).
That is roughly 4.5 minutes per case for the *fast* mode, and a large part of it is ingesting the
document pool rather than answering. Deep Think does 5-8 generations per query where Standard does
one, so the full-run cost is somewhere between "modestly worse" and "5x worse" depending on whether
ingestion or generation dominates. Nobody knows which, so get a rate before committing a machine
to it:

```bash
scripts/run_deepthink_pilot.sh
```

*Recorded 2026-08-18, not yet executed.* Three cases, ten pool documents, `deep-think` only. It
prints a per-case rate and extrapolates both the 25-case and the paired 50-case figures. Override
with `LIMIT=`, `MODES=`, `POOL=`, `TIMEOUT=`.

The per-run timeout is raised to 1800s. The harness default is 600s, and a single Deep Think query
took **279s on device**, so the default risks truncating a slow case and under-reporting the very
number the pilot exists to produce.

To then measure the session cap specifically, run the pilot's full-size equivalent at `e16a2d3`
and at `e16a2d3~1` and pair them with `compare_benchmark_runs.py`. Retrieval is ~21% reproducible,
so a single run cannot separate the change from noise; the sign test over paired cases is the only
readout worth acting on.

### Comparing two runs

Never compare two runs by their own averages. Verified 2026-08-17:

```bash
python3 scripts/compare_benchmark_runs.py BenchmarkRuns/<baseline> BenchmarkRuns/<candidate>
```

It intersects on `case_id`, keeps only cases that produced stage metrics in **both** runs, names the
ones it excluded, prints per-case flips so a mean cannot hide offsetting gains and regressions, and
states explicitly whether the `lexical` control moved.

The control line is the first thing to read. `lexical` goes through FTS5 over full text, so an
embedding-provider change must leave it identical case for case. If it moved, the runs are not
comparable and nothing else in the output means anything.

It also prints an **exact two-sided sign test** over the discordant pairs, and when the result falls
short it says how many one-directional pairs would clear the threshold. Read that before claiming a
result. Only cases that changed carry information, so the count that matters is discordant pairs and
not the number of cases run: **4 better and 0 worse is p = 0.125**, which looks overwhelming and is
not significant. **Six** one-directional pairs is the first point a two-sided test clears 0.05, which
is where the `6/n` minimum-detectable-effect rule of thumb comes from.

Runs disagree about which cases finish, because timeouts and hangs differ between them, so a mean
over each run's own case set compares two different corpora. On 2026-08-17 that made the control
appear to drop 0.714 to 0.625 when it had not moved at all: two cases present in the candidate and
absent from the baseline were pulling the candidate's average down. Add `--stage`/`--metric` to
change which stage the per-case breakdown covers; it defaults to `vector r1`.

Pair it with `--limit 6`. This is measured, not a preference. On 2026-08-15 a watcher reporting only
completion left a defect visible in case 1 at minute 4 unread until three cases had burned, and the
correction cycle was a full run, about three hours, per fix. Watching shapes against a six-case run
cut that to roughly twenty five minutes and surfaced four separate defects the same afternoon: the
model echoing the prompt's own `[SEARCH: query]` placeholder, the verification loop replacing a
cited answer with an uncited one, a guard applied to only one of two call sites, and recursive
research having no wall-clock bound. Run the full set once the smoke is clean, not before.

Replay it over a finished run to sanity check a signature list before trusting it. Against
`qasper-deepthink-20260815` it flags the placeholder defect on case 1.

**6. The harness overstated its own sensitivity until 2026-08-12.**
`minimum_detectable_effect(n)` interpolated the sample size into a sentence whose threshold was a
hardcoded constant, so it printed "differences below about 25 points are not resolvable" at every
`n`. Under the exact two-sided sign test the function describes, `2 * 0.5**d < 0.05` first holds at
d=6, and the smallest difference that reaches it is `6/n`. That is **33 points at n=18, not 25**.
Every report in `BenchmarkRuns/` dated before 2026-08-12 carries the constant; read those power
statements as `6/n` instead. At n=83 the current figure is about 7 points.
`[evidence_level: computed_verified, confidence: exact, evidence_source: exact binomial sign test; scripts/run_quality_matrix.py minimum_detectable_effect]`

## Proving a retrieval change changes nothing (golden harness, added 2026-11-05)

`DeepThinkRetrievalGoldenTests` records what Deep Think's and Maximum's retrieval returns (`executeFullRetrievalPipeline`
and `executeMultiQuerySearch`) for 99 committed questions over 71 committed fixtures, under the Simulator's window and
4,096 and 8,192 tokens (the Debug-only `FoundationModelTokenBudget.onDeviceContextSizeOverrideForTesting`): 760 searches,
every passage in order with its score's bit pattern. It searches everything twice and fails if the passes differ, and
fails if the library's passage count changed during the run. It skips unless `TEST_RUNNER_OI_GOLDEN_DIR` is set.

```bash
python3 scripts/golden_retrieval.py prepare /private/tmp/oi-golden
```

Then, from a build copy (`build-for-testing` as in `## Test`), once per label:

```bash
TEST_RUNNER_OI_GOLDEN_DIR=/private/tmp/oi-golden TEST_RUNNER_OI_GOLDEN_LABEL=before xcodebuild test-without-building -project OpenIntelligence.xcodeproj -scheme OpenIntelligence -destination "platform=iOS Simulator,id=<UDID>" -derivedDataPath <dd> -only-testing:OpenIntelligenceTests/DeepThinkRetrievalGoldenTests -test-timeouts-enabled YES -default-test-execution-time-allowance 7200 -maximum-test-execution-time-allowance 7200
```

```bash
python3 scripts/golden_retrieval.py compare /private/tmp/oi-golden/results-before.json /private/tmp/oi-golden/results-after.json
```

Exit 0 means every search matched. *Recorded 2026-11-05:* the first run imports the fixtures into a library named
"Golden retrieval" in the test simulator and waits for their overviews (about 20 minutes); a run is then about 25
minutes (two passes of about 690 s each in a Debug build). Three traps found that day: use the app's own engine
(`IntentSupport.engine()`), not a second `RAGService`, or the two share one import queue; set the Pro plan on the app's
store (`setDebugTier`) after the launch's StoreKit check, which writes the free plan back; and wait for
`RAGService.deferredEnrichments()` to empty, because the overviews are stored as passages and 69 of them landed during
the searches the first time.

## Proving a Standard, import or parsing change changes nothing (added 2026-11-06)

Three recorders, built like the golden harness above: `StandardPipelineGoldenTests` (Standard answers end to end, with a
stand-in model), `ImportGoldenTests` (what an import stores) and `StructuredParsingGoldenTests` (what the PDF parser
produces). Each runs its work twice and fails if the passes differ, and writes `<kind>-<label>.json`; two recordings
are compared with `scripts/golden_compare.py`. They skip unless `TEST_RUNNER_OI_GOLDEN_DIR` is set.

```bash
python3 scripts/golden_compare.py prepare ~/Library/Developer/oi-decomp-golden
```

Then, from a build copy synced with `rsync --delete` (a copy synced without it keeps deleted files and builds green),
once per recorder and label, with the hash seed fixed:

```bash
TEST_RUNNER_SWIFT_DETERMINISTIC_HASHING=1 TEST_RUNNER_OI_GOLDEN_DIR=~/Library/Developer/oi-decomp-golden TEST_RUNNER_OI_GOLDEN_LABEL=before xcodebuild test-without-building -project OpenIntelligence.xcodeproj -scheme OpenIntelligence -destination "platform=iOS Simulator,id=<UDID>" -derivedDataPath <dd> -only-testing:OpenIntelligenceTests/StandardPipelineGoldenTests
```

```bash
python3 scripts/golden_compare.py compare ~/Library/Developer/oi-decomp-golden/standard-before.json ~/Library/Developer/oi-decomp-golden/standard-after.json
```

`TEST_RUNNER_OI_GOLDEN_PASSES=1` records one pass (for runs after a baseline has shown the passes agree);
`TEST_RUNNER_OI_GOLDEN_REBUILD=1` rebuilds the Standard library. *Recorded 2026-11-06:* Standard about 5 minutes a
pass, import about 4, parsing about 6. What each one had to hold still, every item found by a failed comparison: the
hash seed (`SWIFT_DETERMINISTIC_HASHING`; the app turns sets into ordered lists), the on-device window (4,096), the
network (held disconnected: connected sends a question to the Private Cloud Compute window, which the Simulator reports
as 0), the services that call Apple's model directly (`DirectModelCallsForTesting`), the overviews left for later, the
keyword index the app rebuilds at every launch, the conversation-memory turn saved after an answer, and ids and clock
fields in the recording. The scripts the decomposition uses are in `BenchmarkRuns/2026-11-06-decomposition/`
(`build.sh`, `record.sh`, `baseline.sh`).

## Measuring the wait after an answer's last word

*Verified 2026-09-23.* `--rag-validation-stream-probe` gives the harness a stream handler and logs
what a chat view would see: `[StreamProbe] firstText lastText firstFinal done afterLastText textEvents
finals streamedChars answerChars sharedPrefix`. `afterLastText` is the blinking-cursor interval.
`finals` counts end markers, two per streamed model call, so an agentic run that leaks intermediate
text shows more than two.

Build the unsigned macOS Debug app (item 1 above; `codesign -d --entitlements -` must print none),
ingest once, then run each question against the same store:

```bash
APP=/private/tmp/oi-build-mac/Build/Products/Debug/OpenIntelligence.app/Contents/MacOS/OpenIntelligence
"$APP" --rag-validation --rag-validation-query "What file types does OpenIntelligence handle?" \
  --rag-validation-file /private/tmp/oi-timing/HOW_IT_WORKS.md --rag-validation-storage /private/tmp/oi-timing/mac-store \
  --rag-validation-quality standard --rag-validation-pcc-consent deny --rag-validation-stream-probe
```

Add `--rag-validation-skip-ingest` after the first run, and `--rag-validation-quality deep-think` or
`maximum` for the agentic modes. Run nothing else on the model while timing: a benchmark or a second
app instance shares it. Lookup questions are the ones that ran the source-only check; an "explain"
question is the control.

The unsigned build is not sandboxed, so it writes `~/Library/Application Support/OpenIntelligence`
and `~/Documents/pipeline_trace.log`. `WorkspaceSyncService` resolves that folder through
`applicationSupportRoot()`, which ignores the harness's storage override, so a UI session's library
left there may reach a benchmark run (read in code, not observed). Move it aside while a benchmark runs.

## Lint

There is no lint gate, and this matters mainly so you do not mistake one for existing.

`.swift-format` is tracked at the repository root. The binary resolves inside the Xcode 27
toolchain at
`/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-format`.
Nothing in `.github/workflows/` or `scripts/` invokes it.

*Verified 2026-08-07:* the tree does not currently pass. 20 of 25 sampled files under
`OpenIntelligence/` emit warnings, mostly `[Indentation]`.

```bash
/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-format lint --configuration .swift-format <file>
```

So do not run `swift-format --in-place` across the tree as a tidy-up. It would reformat hundreds of
files, bury the actual change in the diff, and touch hard-boundary files.

## Migrations

There is no operator-invoked migration command. Migrations run inside the app at startup:
`SQLiteFullTextService` tracks `PRAGMA user_version`, adds columns through `ensureColumnExists`, and
carries `migrateFromFileStorage` and `migrateRowToContentTable` for older stores.
`[evidence_level: code_verified, confidence: high, evidence_source: SQLiteFullTextService.swift:359, SQLiteFullTextService+Statistics.swift:418, SQLiteFullTextService+ContentReader.swift:139, SQLiteFullTextService.swift:470]`

The operational consequence is the constraint, not a command: a change to the FTS5 schema, the
`BNNSVectorDatabase` on-disk format, or the embedding dimensionality forces every existing user to
reindex their entire library. Those files are hard-boundary for exactly this reason. Any such change
lands additively first, then swaps, never in place.

## Parallel work

*Verified 2026-08-07 against this repository's `.git.nosync` layout.*

```bash
git worktree add --detach /private/tmp/oi-wt <ref>
```

```bash
git worktree remove --force /private/tmp/oi-wt
```

`git worktree list` reports the main worktree as `.git.nosync`, which is correct and not damage.

Three things to get right:

- **Create the worktree outside `~/Documents`.** A worktree inside it inherits every iCloud failure
  mode in this runbook, which is the entire reason the git directory was moved in the first place.
- **One writer per checkout.** Two write-capable sessions in the same working tree will overwrite
  each other. Use a worktree per writer, or one writer.
- Claude Code 2.1.220 has `claude --worktree [name]` (`-w`), plus `--tmux`, which does this for you.
  Note it inherits the same location caveat.

Until `.claude/` and `CLAUDE.md` are committed, a fresh worktree will not contain them, so a session
started there gets no rules, skills, or hooks.

### Delegated agents *(added 2026-10-12)*

For work handed to another tool's agent (Antigravity through `~/.claude/skills/delegate/scripts/agy-job.sh`):

1. `git worktree add --detach /private/tmp/oi-wt/<name> HEAD`, and start the agent with that folder as its
   working directory. One worktree per writing agent.
2. The brief says: edit and create files only; no `git add`, commit or stash; no `xcodebuild`; nothing in
   `project.pbxproj`, entitlements, `Info.plist`, `Package.swift`, store files, `CHANGELOG.md` or `Docs/`; read
   an iOS 26 or 27 API's declaration in the SDK before using it. It also says that the final structured answer
   is the only thing kept, and to put the whole table in its `summary` field: twice a job's table was left in
   an earlier message and lost.
3. `git -C /private/tmp/oi-wt/<name> diff > <patch>`; read the diff; `git apply` it in the main checkout
   (without `--3way` when the main checkout has its own uncommitted change to the same file); copy new files.
4. Build for a device and the Mac and run the suite before committing. Then `git worktree remove --force`.

A read-only survey is checked by `grep` for a sample of its quoted lines before any of it is repeated. Checks a
worker returns are run directly, one line per item, never under `bash -c`.

## Governance checks

```bash
python3 .codex/skills/route-openintelligence-work/scripts/test_repoos_router.py
```

*Verified 2026-08-07: passes, 24 of 24.* This suite was red at 3 of 14 earlier the same day, on a
version-derivation defect and on three tests that asserted a literal version against the live
working tree. Both are fixed; see [DECISIONS.md](DECISIONS.md). If it goes red again, read the
failure before assuming it is the fixture: a permanently failing test here hid a real defect for
three releases.

```bash
python3 scripts/secret_scan.py
```

*Verified 2026-08-07: passes.* Prints `secret_scan: no sensitive tokens discovered`. Until 2026-12-24 it knew
five kinds of key (not GitHub's, App Store Connect's or Google's sign-in secrets), printed the start of what it found, and
ran only by hand. It now knows nine, reads every file git tracks or would add, prints the file, line and kind but never the
key, and the pre-commit hook runs it on what is staged. Its test: `python3 scripts/test_secret_scan.py`.

```bash
python3 scripts/verify_doc_claims.py
bash scripts/test_verify_doc_claims.sh
bash scripts/test_enforce_docs_hook.sh
bash scripts/test_stop_handoff.sh
```

*Verified 2026-09-25, on Linux:*
- `verify_doc_claims.py`: 717 claims, all match, exit 0. It had failed on every clean clone until
  2026-09-24.
- `test_verify_doc_claims.sh`: 8 passed.
- `test_enforce_docs_hook.sh`: 18 passed.
- `test_stop_handoff.sh`: 11 passed.
- The router suite (above): 31 tests, OK.

Before 2026-09-24, the two hook suites could not run on Linux (BSD-only `mktemp -t`). On macOS, set
`TMPDIR` if `/tmp` is inside iCloud.

The `repoos_workspace_automation` route also names
`python3 ~/.codex/skills/.system/skill-creator/scripts/quick_validate.py .codex/skills/route-openintelligence-work`.
*Unverified:* that path is outside the repository and may not exist on a given machine.

## Regenerating App Store screenshots, with no device and no screen permission

Done on 2026-09-18 for every iOS and iPadOS set. It needs no phone, no Screen Recording grant and
no computer-use approval, because `xcrun simctl io <udid> screenshot` captures a simulator without
any permission at all. (`screencapture` on the Mac is the opposite: it needs Screen Recording, and
without it returns "could not create image from window".)

**The app stages the scenes itself.** `ContentView.ScreenshotMode` reads these launch arguments,
DEBUG builds only, so use the smoke build's `.app`:

- `--screenshot` turns the mode on
- `--screenshot-tab chat | documents | visualizations | database | settings`
- `--screenshot-import-samples` imports the three sample documents
- `--screenshot-store answer|refusal|sources|consent|page` stages the listing scenes (added 2026-09-22; `page`, which
  opens the first claim's passage on its page of a lease PDF drawn for the scene, added 2026-10-17 for 5.7's header):
  a lease question answered with three page-cited claims, a question the documents cannot answer
  with its Information Gaps panel, the sources sheet, and the Private Cloud Compute consent sheet.
  Import the samples first so the library chips read 3 documents, and wait about 18 seconds after
  launch before capturing, or the chips still read 0. Hide the HUD with
  `xcrun simctl spawn <udid> defaults write Gunndamental.OpenIntelligence showSiliconHUD -bool false`
  (from 5.7 a fresh install starts with it off, so this matters only on an install that has turned it on),
  and pin a clean status bar with `xcrun simctl status_bar <udid> override --time 9:41 ...`. From 5.7 a fresh
  install also starts with the plain chat (Technical Details off: no stats bar, progress in words, Fact Check
  without confidence scores); add the launch argument `-showTechnicalDetails YES` for a scene that should show the
  console. The X-Ray's setting no longer decides it (added 2026-10-17). In `--screenshot-store` scenes the routing
  pill shows the ready state an iPhone with Apple Intelligence shows; the Simulator reports the model unavailable, and
  the pill read "Unavailable" in red (`ModelStatusIndicator.shownStatus`, DEBUG only, added 2026-10-17).
  Then `python3 scripts/compose_store_screenshots.py <raw> <out>` captions them, and
  `zsh -ic 'ruby scripts/asc_upload_screenshots.rb <version> <out> --apply'` replaces the sets,
  uploading every new image before deleting any old one.

**Retire the HUD hint first, or every capture is spoiled.** The Silicon HUD's one-time
"Drag me - This is your Device's hardware X-Ray." tip renders over the library chip on a fresh
install. Seed the app container's preferences before first launch:

```bash
CONT=$(xcrun simctl get_app_container "$UD" Gunndamental.OpenIntelligence data)
P="$CONT/Library/Preferences/Gunndamental.OpenIntelligence.plist"
/usr/libexec/PlistBuddy -c "Add :hudHasBeenDragged bool true" "$P"
/usr/libexec/PlistBuddy -c "Add :hudLegendPosX real 120" "$P"
/usr/libexec/PlistBuddy -c "Add :hudLegendPosY real 2700" "$P"
```

**Import once and let it finish.** Sample ingestion takes about three minutes in a simulator.
Terminating the app to switch tabs mid-import leaves a "N interrupted uploads paused" panel over
the whole UI on the next launch, and duplicate queue entries. Launch once with
`--screenshot-import-samples`, wait, capture; only then relaunch per tab **without** that flag.
A finished import reads 3 documents and 41 chunks.

**Devices and sizes.** Capture at a native size, then `sips -z <h> <w>` for the rest:

| Set | Pixels | Source |
|---|---|---|
| `APP_IPHONE_67` | 1320x2868 | iPhone 18 Pro Max, native |
| `APP_IPHONE_65` | 1284x2778 | resized |
| `APP_IPHONE_61` | 1206x2622 | resized |
| `APP_IPAD_PRO_3GEN_129` | 2048x2732 | iPad Pro 13-inch (M4) captures 2064x2752; resize |

**Upload** to a version in `PREPARE_FOR_SUBMISSION`; a live version's screenshots are locked. Per
image: `POST appScreenshots` with `fileName` and `fileSize` returns `uploadOperations`; PUT each
byte range with the headers it gives; `PATCH appScreenshots/<id>` with `uploaded: true` and the
file's MD5 as `sourceFileChecksum`; then poll `assetDeliveryState.state` until `COMPLETE`. iPad
screenshots belong to the **iOS** record, not a separate one.

**macOS cannot be done this way.** There is no macOS simulator, and capturing the Mac app's window
needs a Screen Recording grant this process does not have. Superseded 2026-09-23: the Mac set was
redone (6 images) with `scripts/screenshots/mac_capture.sh`; see the second pass below.

*Verified 2026-09-18: five scenes captured on an erased iPad Pro 13-inch (M4) and an erased iPhone
18 Pro Max, both iOS 27.0, uploaded to the 5.4 records, all sets reading `COMPLETE`.*

### Second pass, 2026-09-23: device frames, callouts, the Atlas, and the Mac

The owner called the first 5.4 set "a meme": the screen sat shrunk in a flat white card and half
the chat shot was empty. `scripts/compose_store_screenshots.py` now draws the device (bezel, side
buttons, Dynamic Island), sizes it to bleed off the bottom, lifts one element per scene into an
enlarged callout, and lights the blue panel with soft glows. Listing on 2026-09-23: 9 iPhone scenes
(answer, refusal, sources, "No server. No account.", consent, Atlas, Database, Settings,
onboarding), 7 iPad, 6 Mac. `[evidence_level: measured, confidence: exact, evidence_source: asc_upload_screenshots.rb output, sets COMPLETE]`

- **Keep off the listing:** the Database tab's "Performance Advantage" multipliers (100x, 10x), which
  no benchmark backs (the iPad and Mac callouts sit over them); the Atlas library card's "0 Docs"
  beside 41 chunks (a display bug; the callout covers it); the iPad How This Works page, which in
  the simulator says Private Cloud Compute is not enabled because unsigned builds lack the entitlement.
- **The Atlas has to come from a device.** The simulator draws the axes and none of the 41 points.
  On a phone with the Debug build: `xcrun devicectl device process launch --device <id>
  --terminate-existing Gunndamental.OpenIntelligence --screenshot-tab atlas` (the tab argument alone,
  no `--screenshot`, so nothing is seeded into the real library), then `xcrun devicectl device
  capture screenshot --device <id> --destination <png>`; paste a dark-mode simulator's 9:41 status bar
  over the phone's.
- **The Mac set** (`APP_DESKTOP`, 2880x1800) is `scripts/screenshots/mac_capture.sh`, run from the
  desktop app's Terminal panel: screen recording belongs to Claude.app, and the agent's Bash tool runs
  under the disclaimed claude-code helper, where `screencapture` fails. The script places the window on
  the built-in 2x display through System Events (macOS asks once), and `screencapture -R`/`-D` see only
  one display from there, so it captures windows (`-l`). Sheets are separate windows and did not
  present with the app in the background, so the Mac set has no sources or What's New scene.
- **The unsigned Mac Debug build freezes on sample import when iCloud has evicted its sample copies.**
  It keeps them in `~/Documents/SampleDocuments`, which iCloud syncs, and
  `SampleDocumentManager.writeSamplesToDocumentsDirectory()` reads each one with `String(contentsOf:)` on
  the main thread (`SampleDocumentManager.swift:589`); a `compressed,dataless` file blocks that read
  indefinitely. Rename the folder (2026-09-23: `SampleDocuments.evicted-2026-09-23`) and import again.
  The sandboxed store build keeps its copies in its container, which iCloud does not evict.
  `[evidence_level: measured, confidence: high, evidence_source: sample(1) main-thread stack; ls -lO flags]`
- **Uploading:** `asc_upload_screenshots.rb` accepts `DEVELOPER_REJECTED` (a version pulled from
  review), respects the 10-per-set limit by uploading up to 10 before deleting the old ones, and sends
  `mac-*` files to `APP_DESKTOP` on the macOS record.

### 5.8 pass, 2026-11-18: the redesigned Settings, from a demo copy

Ten iPhone scenes (answer, refusal, sources, How This Works, consent, Intelligence Mode, Model & Privacy, the Settings
list, Plain English, Database) and eight iPad (no How This Works, no Plain English), composed with
`scripts/compose_store_screenshots.py`, whose `SCENES` and `IPAD_BOXES` hold the 5.8 headlines and callout boxes. Not
uploaded on that date. `[evidence_level: measured, confidence: high, evidence_source: simctl captures on fresh
iPhone 18 Pro Max and iPad Pro 13-inch (M4) simulators, iOS 27.0, contact sheet reviewed]`

- **`--screenshot-settings-page <id>`** (DEBUG, with `--screenshot --screenshot-tab settings`) shows that Settings page
  in place of the list at launch; the id is a `SettingsEntryID` (`intelligenceMode`, `modelPrivacy`, `howItWorks`,
  `glossary`, `devicePerformance`, ...). A `navigationDestination(isPresented: .constant(true))` hung the app at 100%
  CPU with a blank screen, so the page stands in for the list rather than being pushed.
- **Tips cover the chat scenes** ("Standard or Deep Think" over the consent and page scenes). `-tourShowOnly redeemCode`
  closes every other tour tip for the launch.
- **Import can fail on a fresh simulator** with "Embedding model is not available on this device": the first launch
  imports before Core ML has compiled the model. Launch again with `--screenshot-import-samples` once the model has
  loaded; the second import reads 3 documents in the OpenIntelligence Guide library.
- **The Settings pages need the demo copy.** The repo build reports Apple Intelligence unavailable in the Simulator
  ("Apple Intelligence unavailable" under the Settings panel, "PCC is unavailable in Simulator" on Model & Privacy).
  The copy (`git archive HEAD` into `/private/tmp`, never the repo) switches off the three
  `targetEnvironment(simulator)` guards PostDesk's `Tools/demos/oi/patch_sim_switches.py` names (the first now lives in
  `AppleFoundationLLMService.swift`, the second in `RAGService+Device.swift`), returns the Private Cloud Compute snapshot
  an iPhone with the signed entitlement reports from `FoundationModelCapabilityProvider` (available, below limit, the
  cloud window left to the app's fallback), and leaves Developer & Diagnostics out of the list. Container prefs
  `entitlement.activeTier pro` and `entitlement.legacyProtectionState historicalPaidPurchase` show the plan as Lifetime
  with 1 of 20 libraries instead of Free with "0 left".
- **The page scene** (`--screenshot-store page`) now opens with "Found word for word in this document." (since 2026-11-18 "Passage found word for word in this document.") (DEBUG override
  in `SourcePageView`: the drawn lease is in no library, so the lookup found no text and the banner said the text was
  not on the device). It was left out of the 5.8 set: the page is drawn at full width and its highlighted lines read
  too small in a callout.
- The iPad How This Works still ends with "Private Cloud Compute needs iOS or macOS 27 ... nothing is sent anywhere" in
  the Simulator, so it stays off the iPad set. The Atlas still has to come from a device; no capture was on disk.

## Release

Version is derived, not set by hand. `ci_scripts/ci_post_clone.sh` stamps `MARKETING_VERSION` for
both iOS and macOS from the first `## <number>` heading in `CHANGELOG.md` during the Xcode Cloud
build. Editing that heading changes what ships. The project file's own `MARKETING_VERSION` is what a build from
Xcode on the Mac shows; it said 5.3 until 2026-10-20, when the owner, having built from Xcode and seen 5.3, had it
set to 5.7 in all 14 places. Set it to the version in development when a new one opens. It has read 5.9.1 in all 14
places since 2026-12-24, and `Night591ProjectFileTests.testEveryTargetHasTheSameVersion` fails when one of them
differs. `[evidence_level: code_verified, confidence: exact, evidence_source: project.pbxproj, counted 2026-12-25]`

**The Xcode Cloud workflow, as recorded 2026-09-22.** One workflow, `Default`, pinned to Xcode 27
(`27A266a`) on macOS `Latest Release`. It has two actions, `Archive - iOS` and `Archive - macOS`, and
**no test action**, so the suite runs on the owner's Mac or nowhere. It starts on branch `main` only.
A `DO_NOT_START_IF_ALL_FILES_MATCH` filter covers `*.md`, `Docs/`, `.claude/`, `.agents/`, `.codex/`,
`fastlane/metadata/` and `.github/`, so a documentation-only push spends no build compute; this
account hit its compute cap on 2026-08-25. There is no `.github/workflows/`. Check the pin with
`zsh -ic 'ruby scripts/xcode_cloud_toolchain.rb'`. Paragraphs below that name Xcode 26.6 or 27 beta 6
as the pin are history. `[evidence_level: doc_claim_only, confidence: medium, evidence_source: HANDOFF.md at d5cc916 and git show 4cc9765:Docs/ai/STATE.md, moved here 2026-09-24; .github/workflows absence re-checked 2026-09-24]`

Fastlane lanes in `fastlane/Fastfile`, all *recorded*, none run from here:

| Lane | Does |
|---|---|
| `push_metadata` | Metadata only, to a version already in App Store Connect. Editable while Waiting for Review. |
| (before any of these) | Read the two newest entries in `Docs/Release/APP_STORE_METADATA_HISTORY.md` for the copy's shape, then append the new version there; pre-commit requires it for any change under `fastlane/metadata*`. |
| `upload_release_metadata` | Upload release metadata for the App Store version. |
| `upload_release_build` | Build and upload to App Store Connect. |
| `submit_latest` | Push metadata and submit using the newest build ASC has already processed. Xcode Cloud is the builder. |
| `release_to_review` | Metadata, upload, and submit. `release` is an alias. |

**What the lanes send, since 2026-12-24.** Each lane reads the text folder of the platform it runs for:
`fastlane/metadata-ios/` for iPhone and iPad, `fastlane/metadata/` for the Mac (`metadata_folder` in the Fastfile).
`push_metadata` and `submit_latest` take `platform: ios` (the default) or `osx`, and the other lanes run for iOS only.
`upload_release_metadata` and `submit_latest` set the version to release automatically after approval, which is the
owner's word of 2026-10-22, and so does `release_to_review`, which runs `upload_release_metadata` first. `submit_release`
alone doesn't: it skips the text, and fastlane sends the release type with the text. `push_metadata` leaves the release
type as it is. The lanes send en-US only. The other languages are in
`fastlane/metadata-locales-draft/`, and `scripts/asc_push_copy.rb` sends those.

No lane has run since that change. Releases since 5.5 went through the API, and that's still the tested way: send the
text with `scripts/asc_push_copy.rb`, then follow "Submitting for review through the API" below.
`[evidence_level: code_verified, confidence: exact, evidence_source: fastlane/Fastfile metadata_folder, push_metadata, submit_latest, submit_release, upload_release_metadata, upload_release_build, read 2026-12-25]`

*Until 2026-12-24* every lane that sends text sent `fastlane/metadata/`, the Mac's notes, to whichever platform it ran
for, and `upload_release_build` gave them to TestFlight too. `submit_latest` turned automatic release off, and the other
submitting lanes left it as it was in App Store Connect. That's why this page said not to submit with them.

### Do not build a release on this Mac. It cannot be submitted.

> **Corrected 2026-12-24:** this was true on 2026-08-25. This Mac now runs a release macOS (27.2.1, `26B131`, no
> trailing lowercase letter), so its stamp is no longer what stops a local archive. Read the stamp with the command
> below instead of assuming either way. Xcode Cloud stays the route for releases.

**This machine runs a beta macOS, and that alone makes every archive it produces
unsubmittable.** Xcode stamps `BuildMachineOSBuild` into `Info.plist` from the host OS, and App
Store ingestion rejects a prerelease stamp with `ITMS-90111` **regardless of which Xcode built it**.
Builds 376 and 377 were archived here on the release Xcode 26.6 and both carry `26A5406e`, whose
trailing lowercase letter marks it prerelease.

**`altool --validate-app` does not catch this.** It returned `VERIFY SUCCEEDED with no errors` for
both. Validation is not ingestion, and treating a green validate as proof a build can ship is the
mistake this section exists to stop.

Check any archive before trusting it:

```bash
/usr/libexec/PlistBuddy -c "Print :BuildMachineOSBuild" <archive>/Products/Applications/OpenIntelligence.app/Info.plist
```

A trailing lowercase letter means prerelease. Discard the archive.

**Use Xcode Cloud instead. Do not archive releases on this machine.** Its builders run released
OS images, so the stamp comes out clean, and `ci_scripts/ci_post_clone.sh` stamps the version while
`ci_scripts/ci_post_xcodebuild.sh` gates the binary before it can be uploaded.

**Corrected 2026-08-28.** This paragraph previously said to use
`.github/workflows/app-store-upload.yml`. That workflow was retired in `546df1f` and
`.github/workflows/` no longer exists, so following this section as written led nowhere. Actions ran
releases for one stretch in August 2026, as a fallback after the free Xcode Cloud allowance was
exhausted; paid Xcode Cloud capacity replaced it. The reason for not building locally is unchanged
and is the paragraph above. The OpenManual repository hit this first and its release
workflow exists for the same reason.

Everything below describes the local archive mechanics. They are correct and were verified end to
end, and they are still the right reference for what the workflow does, but the resulting binary
cannot be submitted from this machine.

#### Local archive mechanics, for reference


**Why this exists.** On 2026-08-25 Xcode Cloud hit its compute cap mid-release. Runs #376 through
#385 were each created and cancelled 5-9 seconds later with `startedDate: null`, so they were never scheduled.
That is not the workflow's `autoCancel`, because #385 had no successor push to cancel it. The last
run to produce a build was #375.
`[evidence_level: measured, confidence: exact, evidence_source: GET /v1/ciProducts/c6efe188/buildRuns?sort=-number]`

**History, through 5.1 (noted 2026-12-24):** from 5.2 every release is built with Xcode 27 and contains Private Cloud
Compute, so the next paragraph is a record of August and not a rule.

**The toolchain is not optional, and the wrong one ships PCC.** The `Default` workflow builds with
Xcode Version "Latest Release" = **Xcode 26.6 (17F113)** on macOS 26.6 (25G83). Every PCC path sits
behind `#if compiler(>=6.4)` at **12 sites**. Xcode 26.6 ships Swift 6.3 and compiles them out;
**Xcode 27 beta ships Swift 6.4 exactly and compiles them in.** A local Xcode 27 archive of
`cbae053` linked **18** `FoundationModels.PrivateCloudComputeLanguageModel` symbols, including
`__allocating_init()`, `isAvailable` and the `LanguageModel` conformance descriptor. Shipping that
binary would contradict the v5.0 release notes and the in-app copy corrected in `8f76398`.
`[evidence_level: measured, confidence: exact, evidence_source: nm -u + swift-demangle on the 2026-08-25 beta archive]`

**Repointed 2026-09-05.** The `Default` workflow now builds with **Xcode 27 beta 6 (27A5252f)**,
set with `ruby scripts/xcode_cloud_toolchain.rb --set 'Xcode 27'` and confirmed by the script's
read-back. The reason: once `CHANGELOG.md` gained the `## 5.2` heading, `ci_post_clone.sh` refused
every Swift 6.3 runner by design, so each Xcode Cloud run from 2026-09-02 to 2026-09-05 stopped at
the guard and reported `action_required` on GitHub. The pin is TestFlight-only until Xcode Cloud
offers the Xcode 27 release; run the same command again then, before any App Store submission.
`[evidence_level: measured, confidence: exact, evidence_source: xcode_cloud_toolchain.rb listing and PATCH read-back, 2026-09-05]`

**A docs-only push does not start the workflow.** Pushes whose head touched only `Docs/` (`a70fab8`,
`05cb939`, `06b5219`) produced no Xcode Cloud run and no GitHub check, while every push carrying a source
change did within twenty seconds. To build after a pin change, push a source change or press Start Build
in App Store Connect.
`[evidence_level: measured, confidence: high, evidence_source: GitHub check-runs per head commit, 2026-09-05]`

**`[ci skip]` stops a push that touches built paths.** Xcode Cloud skips the build when the title or
message of the latest commit in the push contains `[ci skip]`. It is the latest commit that counts, so a
push whose last commit lacks it builds even if an earlier one has it. Use it for pushes that touch
`scripts/` or other paths outside the filter when no build is wanted, and confirm afterwards that the
head commit has no GitHub check.
`[evidence_level: documented, confidence: exact, evidence_source: developer.apple.com/documentation/xcode/configuring-start-conditions, section "Skip a build", read 2026-09-29]`

**Xcode 27 cannot be submitted regardless** (history, through 5.1; noted 2026-12-24: 5.2 to 5.9 were submitted and
released with the release Xcode 27). As of 2026-08-25 Xcode 27 is at beta 6 (27A5252f) with no Release Candidate. Beta Xcode and beta SDKs are accepted for **TestFlight only**; App Store
submission requires a release or RC toolchain and otherwise fails `ITMS-90111`.

**Build number.** The next build must be higher than the live one: read that from App Store Connect or
`python3 scripts/release_status.py` (it was 387 on 2026-08-26 and 519 on 2026-12-17). `CURRENT_PROJECT_VERSION` in `project.pbxproj` reads 150 and is vestigial, because CI
stamps its own. Override it on the command line; do not edit that file, which is hard-boundary.

**A shipped version closes its train on that platform, and nothing local warns you.** macOS 5.0 went
live on 2026-08-26 as build 379. The very next macOS archive, build 386, was still stamped 5.0 and
App Store Connect refused it at the validate step with two errors that say the same thing:

```text
Invalid Pre-Release Train. The train version '5.0' is closed for new build submissions (90186)
CFBundleShortVersionString [5.0] must contain a higher version than the previously approved
version [5.0] (90062)
```

Nothing catches this before the runner. `ci_scripts/ci_post_clone.sh` has a guard against stamping
an already-shipped version, but it infers "already shipped" from whether `[Unreleased]` holds
entries, and has no way to ask App Store Connect what is actually released. `[Unreleased]` was empty
while 5.0 was live, so it stamped 5.0 and the guard stayed silent. Its own error text names the
failure it cannot see.

**One CHANGELOG heading stamps both platforms.** `ci_post_clone.sh` derives `MARKETING_VERSION` from
the first `## <number>` heading and applies it to all 8 targets; the
`MARKETING_VERSION[sdk=macosx*]` override was removed on 2026-07-30. A single commit therefore
**cannot** produce iOS at one marketing version and macOS at another. If one platform's train closes,
either both move up, or you ship the other platform from a build you already uploaded before the
bump. On 2026-08-26 that meant iOS shipped 5.0 from build 386 while macOS shipped 5.0.1 from 387.
`[evidence_level: measured, confidence: exact, evidence_source: Actions run 33023093330 validate step]`

**Installing the release toolchain needs your password**, so no agent can do it. The Mac App Store
offers Xcode 26.6 (`mas info 497799835`). `mas install 497799835` invokes `sudo` and fails without a
terminal. Install from the App Store app, or:

```bash
sudo mas install 497799835
```

Do not `xcode-select` afterwards. Point one command at the release toolchain with `DEVELOPER_DIR`
and leave the beta as the default for device work.

**The procedure.** Steps 1-5 were run end to end on 2026-08-25 against the Xcode 27 beta and all
succeeded, so everything except the toolchain swap is verified: archive, distribution signing,
`app-store-connect` export and a 201 MB `.ipa`. The exported profile was
`iOS Team Store Provisioning Profile: Gunndamental.OpenIntelligence`, with no `ProvisionedDevices`
and `get-task-allow: false`.
`[evidence_level: measured, confidence: exact, not_verified_on_26.6, evidence_source: ARCHIVE SUCCEEDED + EXPORT SUCCEEDED, 2026-08-25]`

**`--exclude '.build'` is not optional, and leaving it out is how a local release fails at the
very last step.** `OpenIntelligence/swift-transformers/` is bundled into the app as resources, and
locally that directory contains a gitignored 150 MB `.build` of SwiftPM artifacts. Xcode Cloud
clones fresh so it never has one; a local `rsync` without this exclusion copies it in, Xcode bundles
it, and App Store Connect rejects the upload after the full build and a 202 MB transfer:

> `Invalid bundle structure. The "OpenIntelligence.app/swift-transformers/.build/out/ModuleCache.noindex/MachO-….pcm"
> binary file is not permitted. (90171)`

Proven on 2026-08-25: 2,510 of the 2,536 `swift-transformers` entries in the rejected `.ipa` were
`.build` artifacts. Excluding it drops the working copy from 3.6 GB to 525 MB.
`[evidence_level: measured, confidence: exact, evidence_source: altool 90171 rejection; unzip -l of the rejected ipa]`

```bash
rsync -a --delete --exclude '.build' --exclude '.build.nosync/' --exclude '.attic.nosync/' --exclude '.device-smoke.nosync/' --exclude '.simulator-smoke.nosync/' --exclude '.git.nosync/' --exclude 'BenchmarkRuns/' --exclude 'Benchmarks/run/' ./ /private/tmp/oi-src/
```

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild archive -project /private/tmp/oi-src/OpenIntelligence.xcodeproj -scheme OpenIntelligence -configuration Release -destination 'generic/platform=iOS' -archivePath /private/tmp/oi-rel/OpenIntelligence.xcarchive -derivedDataPath /private/tmp/oi-rel-dd -skipPackagePluginValidation CURRENT_PROJECT_VERSION=376
```

**Do not use this gate for 5.2 or later (corrected 2026-12-24).** From 5.2 every release contains Private Cloud Compute and is built by Xcode 27, and `ci_scripts/ci_post_xcodebuild.sh` fails an archive whose count is `0`. What follows is the rule for 5.1 and earlier.

**Gate before exporting. This is the check that prevents shipping PCC.** It must print `0`. If it
prints anything else the archive was built by Xcode 27 and must be discarded, not uploaded:

```bash
nm -u /private/tmp/oi-rel/OpenIntelligence.xcarchive/Products/Applications/OpenIntelligence.app/OpenIntelligence | grep -c PrivateCloudCompute
```

Then export, using an `ExportOptions.plist` with `method = app-store-connect`, `teamID =
Z3E334EXZD`, `signingStyle = automatic` and `destination = export`. `destination = export` is what
keeps the export local; `upload` would send it:

```bash
xcodebuild -exportArchive -archivePath /private/tmp/oi-rel/OpenIntelligence.xcarchive -exportPath /private/tmp/oi-rel-export -exportOptionsPlist /private/tmp/oi-rel/ExportOptions.plist
```

Upload through the existing lane rather than `altool`, by placing the `.ipa` where the lane expects
it. The lane defaults to **version 4.5 and build 150** and will do the wrong thing silently if the
arguments are omitted. It also gives TestFlight the Mac's notes for this iPhone build (noted 2026-12-24; see "Do not
submit with these lanes" under the lanes table), so correct the build's test notes in App Store Connect afterwards:

```bash
mkdir -p build && cp /private/tmp/oi-rel-export/OpenIntelligence.ipa build/OpenIntelligence-5.0-376.ipa && LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 fastlane upload_release_build version:5.0 build:376 skip_build:true
```

**macOS 5.0 is a second, unscoped build.** It sits in `PREPARE_FOR_SUBMISSION` at build 375 like
iOS, and the Xcode Cloud workflow archives both platforms (`ARCHIVE/ANY_MAC` and `ARCHIVE/IOS`).
`upload_release_build` is iOS-only, so a local macOS release needs its own archive with
`-destination 'generic/platform=macOS'`, a Mac App Store export, and an upload path that does not
exist in the Fastfile yet.
`[evidence_level: code_verified, confidence: exact, evidence_source: fastlane/Fastfile upload_release_build; workflow actions]`

### App Store Connect credentials

Check first. Do not diagnose from an error message.

```bash
ruby scripts/asc_healthcheck.rb
```

It reports the configured key, validates the file, authenticates against the live API and confirms
OpenIntelligence is reachable. Green means `push_metadata` will authenticate. It never prints key
material, the issuer UUID or the signed token.

Fastlane reads three variables from the shell, exported in `~/.zshrc`:

| Variable | Value |
|---|---|
| `APP_STORE_CONNECT_API_KEY_ID` | Exactly 10 characters. Any other length is not an ASC API key. |
| `APP_STORE_CONNECT_ISSUER_ID` | Team UUID, top of Users and Access > Integrations. |
| `APP_STORE_CONNECT_API_KEY_PATH` | `~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8` |

The key lives in `~/.appstoreconnect/private_keys/` because `notarytool`, `altool` and Transporter
auto-discover keys there given only `--apiKey` and `--apiIssuer`.

`.env.appstore` is **not** what fastlane reads. It defines `ASC_KEY_ID`, `ASC_ISSUER_ID` and
`ASC_KEY_BASE64`, which no lane references, and it loads only under `fastlane --env appstore`. Treat
it as unused until something is changed to consume it.
`[evidence_level: code_verified, confidence: exact, evidence_source: fastlane/Fastfile:36-47 reads APP_STORE_CONNECT_*, .env.appstore defines ASC_*]`

Apple returns a byte-identical bare 401 for a revoked key, a wrong issuer, a malformed token and a
file that was never an ASC key. On 2026-08-24 the push had been failing for days across two
sessions, both of which diagnosed it from the error text and both of which were wrong: the path
pointed at `ApiKey_5UNPFIPXPPRC.p8`, a 12-character ID Apple does not issue, while a working key sat
unused in `~/Downloads`. That is what the healthcheck exists to prevent.
`[evidence_level: measured, confidence: exact, evidence_source: 2026-08-24, five keys probed against GET /v1/apps]`

`deliver` needs a UTF-8 locale. The release notes contain non-ASCII characters, and without `LANG`
and `LC_ALL` set it raises `invalid byte sequence in US-ASCII` partway through the metadata upload:

```bash
LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 fastlane push_metadata version:5.0
```

**Corrected 2026-12-24:** that workflow no longer exists. Builds and the manual test workflow run in Xcode Cloud (the Xcode Cloud section above). Before, CI was `.github/workflows/ci.yml`, building on `macos-26` on push and PR to `main`, selecting the
highest installed Xcode.


## Building to the owner's iPhone

**Use the script** *(added 2026-11-20)*. It does the three steps below and gives the build a number that names the
commit, so the phone itself says which build it runs:

```bash
python3 scripts/install_to_phone.py
```

It mirrors the repository out of iCloud, builds with `MARKETING_VERSION` from the first numbered `CHANGELOG.md` heading
and `CURRENT_PROJECT_VERSION=<commits>.<DDHHMM>` (`git rev-list --count HEAD`, then the day of the month and the local
time), checks that the app and both extensions carry that number, installs, and prints one line:
`installed 5.8 (1876.200935) = 19c36f86, not launched: open it on the phone`. Settings, About, the feedback mail and
every journal line then read `5.8 (1876.200935)`; the commit is `git rev-list --reverse HEAD | sed -n '1876p'`. No file
in the repository changes, and Xcode Cloud builds keep their run number. Each run appends a line to
`~/Library/Developer/OpenIntelligence-evidence/installs.jsonl` (build number, commit, whether app files had
uncommitted changes and a hash of them, installed or why not), which `scripts/phone_watch.py` reads to name the commit
when the app launches and to say when the phone runs an older build than the newest install.

Its rules: it refuses to start while another `xcodebuild` runs or under 12 GiB free; it stops its own build (never
another session's) if free memory falls under 15% or the disk under 6 GiB; it installs only when the app is not
running on the phone, or is running and has written nothing to its journal for ten minutes (an install ends the app,
and with it an answer or an import; `--force` overrides); it does not launch the app unless `--launch` is given, so it
never takes the phone's screen from the owner. `--no-install` builds only, `--dry-run` prints the number and the
commands, `--provisioning` adds `-allowProvisioningUpdates` after an entitlement change.
Tests: `python3 scripts/test_install_to_phone.py` (6, no build and no phone).

`[evidence_level: measured, confidence: exact, evidence_source: 2026-11-20 09:35 PT: build with an empty build folder and install in 163 s, free memory 42% or more, disk 22 to 21 GiB free; app, OpenIntelligenceShare.appex and OpenIntelligenceLiveActivities.appex all read 5.8 / 1876.200935; devicectl device info apps on the iPhone read 5.8 | 1876.200935, installed over build 150 with the app suspended 603 minutes. A second build with a new number took 13 s. Not yet seen: the number in Settings and on a journal line, which need the owner to open the app.]`

The same steps by hand, kept as the record:

*Verified 2026-09-23, and again 2026-09-24 and 2026-09-28.* A Debug build installs over Wi-Fi with no cable;
the "USB only" note elsewhere applies to tests, which need the developer disk image.

```bash
# 1. Mirror the repo out of iCloud (the unanchored '.build' exclude keeps the 150 MB
#    swift-transformers/.build out of the bundle)
rsync -a --delete --exclude 'BenchmarkRuns/' --exclude '.build' --exclude '/build/' \
  ~/Documents/GitHub/OpenIntelligence/ /private/tmp/oi-src/
# 2. Build for any iOS device, with the version the first numbered CHANGELOG heading names
#    (the project file names the version in development, 5.7 from 2026-10-20, and Xcode Cloud stamps the real one;
#    the override edits no file)
cd /private/tmp/oi-src && xcodebuild build -project OpenIntelligence.xcodeproj -scheme OpenIntelligence \
  -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/oi-build \
  -jobs 2 -allowProvisioningUpdates MARKETING_VERSION=<X.Y>
# 3. Install and launch; take the CoreDevice identifier from
#    `xcrun devicectl list devices --json-output <file>` (result.devices[].identifier)
xcrun devicectl device install app --device <CoreDevice id> \
  /private/tmp/oi-build/Build/Products/Debug-iphoneos/OpenIntelligence.app
xcrun devicectl device process launch --device <CoreDevice id> --terminate-existing Gunndamental.OpenIntelligence
```

A launch that fails with `BSErrorCodeDescription = Locked` after a clean install means installed but not
launched: the phone was locked. Guard memory as the Test section says; a build reusing the simulator's DerivedData took 175 s and an
incremental one 15 s. A development build replaces the App Store or TestFlight copy until the next store
update and leaves the libraries alone.

`[evidence_level: measured, confidence: exact, evidence_source: devicectl install and launch output on 2026-09-23, 2026-09-24 and 2026-09-28]`

### The provisioning flag, and when to install *(added 2026-10-12)*

Build without `-allowProvisioningUpdates` unless an entitlement changed: the profile already on this Mac signs
the app, and the flag is what lets Xcode change the App ID on the developer account. On 2026-10-10 the flag was
used once, after `com.apple.developer.background-tasks.continued-processing.gpu` was added, and
`codesign -d --entitlements - --xml <app> | plutil -p -` showed the key in the signed app.

Install only when the app is not running on the phone: an install ends the app, and with it an import or a
question. `xcrun devicectl device info processes --device <UDID>` has to succeed, list system processes, and
not list `OpenIntelligence.app/OpenIntelligence`. A call that times out also prints nothing, so an empty
listing proves nothing. Do not launch the app on his phone from the Mac while he may be holding it.

### Reading a device check off the phone instead of asking for it *(added 2026-11-03, 5.8)*

A Debug build records what it did in two files in its Documents folder, and the Mac reads both over Wi-Fi:

- `verification_events.jsonl`: one JSON line per event (`VerificationJournal.swift`): every App Intent's start, end,
  error type and duration (`intent.<Type>`), every navigation request (`nav.post`, the destination's case only), links,
  files, Handoff and Spotlight opens, app phase changes, Share Sheet and Lock Screen scan arrivals, Live Activity
  starts, stage changes, ends and Stop taps, background task phases, system state changes and memory warnings,
  MetricKit deliveries, where each answer was written (`model.generate`) and its badge (`answer.done`), the consent
  sheet and its answer, each import stage, the rating request, the plans ask, speech transcription, widget snapshots,
  watched-folder checks and the crash report offer. No document text, question, answer or file name; ids are their
  first 8 characters. 10 MB, rotated once.
- `pipeline_trace.log`: every log line from 5.8 (it had six categories), 10 MB, rotated once, with the date.

What the owner does on each device is one short pass, at most five steps on the iPhone and seven on the Mac, kept in
the `device-pass` skill (`.claude/skills/device-pass/SKILL.md`, 2026-11-04). Hand him that pass, never a list of rows.

```bash
python3 scripts/phone_evidence.py --since 2026-11-03T09:41   # this Mac's local time
```

copies them, MetricKit's reports and the crash list into `~/Library/Developer/OpenIntelligence-evidence/<time>`
(outside the repository: the trace holds file names and questions), and prints each rule in
`scripts/phone_evidence_rules.json` as PASS with its proof lines, FAIL with what was seen, or NOT SEEN with what to do.
`--json` gives the same for closing rows. A rule proves a mechanism ran; a row whose closing condition is a look
(Atlas names, text sizes, VoiceOver) still needs the owner's eye. **Not covered:** the widget, Live Activity and Share extensions, which
can't write the app's Documents folder (their effect is recorded when the app picks it up).
`[evidence_level: test_verified (VerificationJournalTests), confidence: high for the format; the pull is not yet run against the phone]`

**The Mac's journal** *(added 2026-11-03)*. The Mac app is sandboxed, so its Documents folder is
`~/Library/Containers/Gunndamental.OpenIntelligence/Data/Documents` (it held `verification_events.jsonl`,
`pipeline_trace.log` and `pipeline_trace.prev.log` on 2026-11-03, measured with `ls`), and MetricKit's file is under
that folder's `Library/Application Support/OpenIntelligence/LocalCache/`.

```bash
python3 scripts/phone_evidence.py --mac --since 2026-11-04T08:00   # local time; or 2026-11-04T16:00Z
```

copies those files into `~/Library/Developer/OpenIntelligence-evidence/<time>-mac` and lists the Mac's
`OpenIntelligence*` reports in `~/Library/Logs/DiagnosticReports`, then checks the same rules. Every line names its
platform as `os` (`iOS` or `macOS`; an iPad reads `iOS`), so a rule can ask for one: `"f": {"os": "macOS"}`.

**Rule conditions** (`scripts/phone_evidence.py`'s docstring is the reference). A field value is matched as text,
or compared: `">=N"`, `"<=N"` (numbers), `"!=X"` (any other value). A field the line's `f` lacks is read from the
line itself, so `"os"` and `"ms"` (the measured duration) work as fields. `"absent": [ {condition}, ... ]` on a rule
lists events that must not appear: one that does FAILs the rule, like `absent_trace` for the trace. The checker
still can't order events or tie two events to one library, so read the proof lines' times, and use `--since` at the
build's install so an older line can't pass or fail a rule. `--since` without a zone is this Mac's local time and is
converted to UTC, which the journal writes (`2026-11-04T16:00:00.000Z`); a value with `Z` or an offset is taken as
given. Lines with a `host` field (a UI-test or screenshot launch, `"host": "uitest"`) are dropped, and a unit-test
host writes nothing unless a test points `VerificationJournal.fileURL` at its own file. `python3
scripts/test_phone_evidence.py` tests the operators, `absent`, `--since`, the `host` filter, the `--mac` copy, that
every rule parses and that every rule's event is recorded somewhere in the app (rules whose `needs` says the owner has
to name a file are exempt). `[evidence_level: test_verified (scripts/test_phone_evidence.py, 16 tests), confidence:
high]`

**The main-thread watchdog** *(added 2026-11-03)*. A Debug build starts `MainThreadWatchdog` when `AppServices` is built (its private `init`, `OpenIntelligence/App/AppServices.swift`)
(not in a test host): a background timer sends the main queue a ping every 100 ms and records each ping that comes
back 250 ms or more late as `mainThread.stall` with its `phase` (`launch` until the chat first shows, then `chatOpen`,
`firstQuestion`, `other`). `launch.chatUsable`, `answer.done` (`stallFree`) and `import.mainThreadLag`
(`responsive`) read it for their window; `answer.done` and `launch.chatUsable` also say whether it was running
(`watchdog`), and the rules that read `stallFree` require it. It stands in for Time Profiler and `sample` on rows that close on "stayed
responsive"; the owner accepts or rejects that per row.

### Reading a device's window history *(added 2026-11-17, 5.8)*

The on-device window is whatever the device reports, and it can change under the app: the owner's iPhone 16 Pro Max
(AFM 3 Core) read 4,096 on iOS 27.0.1 (24A446) through 2026-11-16 17:08 and 8,192 on iOS 27.2.1 (24B156) from
2026-11-17 08:10 (`Docs/ai/DECISIONS.md`, 2026-11-17). To date such a change, read two files side by side, both pulled
by `scripts/phone_evidence.py` (above; `xcrun devicectl device copy from --domain-type appDataContainer
--domain-identifier Gunndamental.OpenIntelligence` per file on the phone, a plain copy from the container with `--mac`):

- `pipeline_trace.log` and `pipeline_trace.prev.log` (`Documents/`): Standard's budget line,
  `Context budget: base=<window>, ...` (`RAGService+QueryContext.swift`), once per answer, stamped in the device's
  local time. `base=32768` is a pass sized for Private Cloud Compute and `base=0` a device whose model was
  unavailable; neither is the on-device window.
- `metric_reports.jsonl` (`Library/Application Support/OpenIntelligence/LocalCache/`, `MetricDiagnostics.reportsFileURL`,
  the last 200 reports): each MetricKit payload's `environment.osVersion` (`number`, `buildNumber`) and `timeRange.end`
  in UTC. This is the only record on the device of which system version it ran when.

```bash
python3 scripts/phone_evidence.py --since 2026-11-16T00:00     # or --mac; prints the folder it copied into
d=~/Library/Developer/OpenIntelligence-evidence/<that folder>
grep -ho '^\[[^]]*\].*Context budget: base=[0-9]*' "$d"/pipeline_trace*.log \
  | sed -E 's/^\[([^ ]*) ([^.]*)\..*base=/\1 \2 base=/' | sort | awk '{k=$3} k!=p{print; p=k} END{print "last:", $0}'
python3 -c '
import json,sys
for l in open(sys.argv[1]):
    o=json.loads(l); v=o.get("environment",{}).get("osVersion",{}); r=o.get("timeRange",{})
    print(r.get("end","?"), v.get("number","?"), v.get("buildNumber","?"))
' "$d/metric_reports.jsonl" | sort | awk '{k=$2" "$3} k!=p{print; p=k} END{print "last:", $0}'
```

Each prints the first line of every change and the last line seen. When the last reading of the old window falls on
the old version and the first reading of the new one on the new version, the change falls across that update; it does
not say whether the update or a model download in the same span changed it. On the owner's iPhone the change falls
between a 4,096 reading on iOS 27.0.1 (2026-11-16 17:08) and an 8,192 reading on 27.2.1 (2026-11-17 08:10), and
which of the two changed it is not known `[evidence_level: inferred, confidence: medium]`. MetricKit delivers about
once a day, so this bounds the change to an update, not to a release between two versions. For the window now, on
either device, Settings, Model & Privacy shows the on-device window in its panel and Apple's model name in its fold
(`SystemLanguageModel.variant`); only the history needs the two files. `[evidence_level: measured (both commands run 2026-11-17), confidence: high, evidence_source: the 2026-11-16 21:55
pull, ~/Library/Developer/OpenIntelligence-evidence/2026-11-16_215501, for the 4,096 budget lines through
2026-11-16 10:10 and iOS 27.0.1 in MetricKit through 2026-11-16 17:13 UTC; the 2026-11-17 15:43 pull,
~/Library/Developer/OpenIntelligence-evidence/2026-11-17_154300 (pipeline_trace.log and metric_reports.jsonl), for the 4,096 reading at 2026-11-16 17:08,
the 8,192 reading at 2026-11-17 08:10 and iOS 27.2.1 from 2026-11-17 08:00 UTC]`

### Timing the embedding model on a device *(added 2026-10-12)*

A Debug build carries `DebugEmbeddingBench` (`OpenIntelligence/App/`). It runs when the app is launched with
`-embeddingBench`, or finds an empty file named `run_embedding_bench` in its Documents folder (removed first, so
it runs once), and writes `Documents/embedding_bench.json`: the bundled model alone under each Core AI and Core
ML compute option with 1, 2 and 4 calls in flight. A second part (`-embeddingBenchProviders`, or a file
`run_embedding_bench_providers`) times the two providers as an import calls them and compares their vectors,
into `Documents/embedding_bench_providers.json`; as of 2026-10-12 it has not finished a run.

```bash
# place the flag (no launch needed: it runs the next time the app is opened and left in front)
xcrun devicectl device copy to --device <UDID> --domain-type appDataContainer \
  --domain-identifier Gunndamental.OpenIntelligence --source <empty file> --destination Documents/run_embedding_bench
# fetch the result
xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer \
  --domain-identifier Gunndamental.OpenIntelligence --source Documents/embedding_bench.json --destination <file>
```

The 2026-10-10 result on an iPhone 16 Pro Max is in `Docs/ai/DECISIONS.md` (the embedder entry of that date).
To see which unit a Core AI model can use, load it in a `swiftc` probe and read stderr: a model the Neural
Engine cannot take prints `ane_validation_message`, and output identical to CPU-only output means no
half-precision unit ran.

### The same question on the Mac (added 2026-10-12)

A command-line probe answers "which unit runs the Core AI copy" without the app: load
`EmbeddingModel.aimodel` with `AIModel` under `.default`, `.cpuOnly` and
`SpecializationOptions(preferredComputeUnitKind:)` for the GPU and the Neural Engine, run the same
512-token input through each, and print the time per call. On the M3 Pro Mac on 2026-10-12: 4.71 ms
by default, 4.70 ms preferring the GPU, 5.30 ms preferring the Neural Engine, 112.26 ms CPU-only.
The default is 24 times faster than the CPU alone and the same as the GPU preference, and loading
the model prints a Neural Engine validation failure, so it runs on the GPU. Matching vectors
between two options prove nothing about the unit: on 2026-10-10 the vectors under every option
matched CPU-only output to nine decimal places, which only rules out a half-precision unit.
`[evidence_level: measured, confidence: high for this Mac, evidence_source: the probe's output of 2026-10-12, kept in the session scratchpad and not in the repository; the probe source was a scratch file]`

## Watching the phone while the owner tests (added 2026-11-20)

```bash
python3 scripts/phone_watch.py
```

Polls the development build's journal and the phone's crash reports over Wi-Fi and prints one line per new question,
answer, failure, restart, long stall or crash, so the owner does not have to say "check trace". Run it under the
Monitor tool (30 minutes at most per watch; arm it again, the cursor is on disk and nothing is reported twice). The
`phone-watch` skill has the command, what each line means and what to do with it. `--since <local time>` reports what
happened before the watch started; `--once` runs one pass.

A line carries only numbers, true or false and single enumerated words from a fixed list of fields; any other value
prints as `<text>`, so no document name, library name or question reaches a line. The pulled journal stays in
`~/Library/Developer/OpenIntelligence-evidence/watch`. Tests: `python3 scripts/test_phone_watch.py` (8, on an invented
journal). It reads the same journal `scripts/phone_evidence.py` checks roadmap rows against, and Debug builds only:
a store build writes none.

`[evidence_level: measured, confidence: high, evidence_source: 2026-11-20 on the iPhone 16 Pro Max over Wi-Fi: file listing 0.9 s, journal copy of 7.2 MB 4.2 s, one full pass 6.6 s; replay of the 2026-11-19 journal printed 39 lines for 1,991 events; 90 s under Monitor with the phone idle printed nothing. Not yet run while the owner tested.]`

## Release status in one command (added 2026-11-20)

```bash
python3 scripts/release_status.py
```

A dozen lines, under a second, every one read from a record a tool already writes: the version live and in review, app
files changed since the last tag, the last build installed on the phone and whether main has moved past it, how
answers on the phone fared in the last 7 days, the last lifecycle run, UI shots and release health report, and the
store copy's figures. `zsh -ic 'python3 scripts/release_status.py --asc'` adds the submit gate's first line. Nothing in
it is typed by hand. Use it to answer "where are we" and at the start of a session on a release.

`[evidence_level: measured, confidence: exact, evidence_source: run 2026-11-20, 0.7 s]`

## Answer quality before and after a change (added 2026-11-20)

```bash
python3 scripts/paired_run.py pair --before HEAD --after worktree --repeats 2
```

Stages both builds outside the repository, runs `scripts/bench_answer_modes.sh` for each in turn, and prints percent
right for each, the questions that flipped, the net change, and whether it is larger than the variation between two
runs of one build. `pair --before HEAD --after HEAD` measures that variation by itself; `compare <runA> <runB>` reads
run folders that exist. The `measure-answers` skill has the order of work. It prints the `BenchmarkRuns/LEDGER.md` lines
and never edits that file. Tests: `python3 scripts/test_paired_run.py` (56).

`[evidence_level: test_verified for the tool; measured for compare, which reproduces the ledger's reading of the two pairs of 2026-11-19 (bind-base-ans against bind-fix-ans: 90% (18 of 20) both, one fixed, one broken). First real run through the script, 2026-11-20, the same build twice (29a406bd): Standard 80% (16 of 20) then 90% (18 of 20), 2 of 20 flipped, 12 and 9 minutes a run plus a 3-minute build each; ledger entry "noise".]`

## How much answers vary between identical runs (added 2026-11-20)

```bash
python3 scripts/stability_battery.py --dry-run
```

```bash
python3 scripts/stability_battery.py
```

The second command makes the runs that do not exist yet: the answer test's 20 questions in Standard, 3 times as shipped,
2 with no randomness (`greedy`), 2 with a fixed seed, 2 at temperature 0.1 and 3 with the app's adaptive-profiles
switch on, about 10 minutes each in the iOS 27 Simulator, one at a time, from one scratch copy of `HEAD` (so commit
first). A stopped battery picks up where it was; `--report` prints the table from the runs that exist. `--max-runs 1` makes
the next run only, for a queue that takes the build lock for one run at a time. Two greedy runs
that still differ mean something before the writing varies: `--arms hashed` repeats them with Swift's hashing held
fixed, and the golden harnesses compare the passages. `--mode deepThink --arms shipped greedy adaptive` is the same
for Deep Think and takes hours (use the `overnight` skill). It prints the `BenchmarkRuns/LEDGER.md` lines and never
edits that file. The questions it answers and what each result leads to are in `Docs/ai/plans/consistent-answers.md`.
The settings reach the app through `EvaluationSampling` in `AnswerQualityEvaluationTests.swift`. Tests:
`python3 scripts/test_stability_battery.py` (8).

`[evidence_level: test_verified for the script's arithmetic and wording; build_verified for the test hook; --report reproduces the two as-shipped runs of 2026-11-20 (80% and 90%, 1 of 18 answers the same); no battery run made yet, so the settings reaching the model is unobserved, confidence: medium]`

## Does an answer repeat when nothing is imported in between (added 2026-11-22)

```bash
python3 scripts/ask_twice.py run --mode standard --sampling shipped --repeat 3
```

```bash
python3 scripts/ask_twice.py report
```

One run imports the answer test's fixtures once and asks each of the 20 questions `--repeat` times in the same process
(`OI_EVAL_REPEAT` in `AnswerQualityEvaluationTests.swift`; the first answer is the graded one, each later one is
printed whole beside it). `--sampling greedy` takes the randomness out of the writing. The report gives, per ask, how
many answers are right by rule and how many are word for word the first answer, and which questions changed sides. It
exists because the stability battery's runs each import the documents again, and the import's model-made summaries
differ, so they never asked the same library twice. A run that exists and is complete is not made again. Tests:
`python3 scripts/test_ask_twice.py` (6).

`[evidence_level: test_verified for the script's reading and counting; measured: six runs made 2026-11-22 and 11-23, BenchmarkRuns/LEDGER.md]`

Since 2026-11-23 (item 8 of the 5.9 proposal) the answer test empties the library's conversation memory before every
ask; `TEST_RUNNER_OI_EVAL_MEMORY=keep` asks the old way, each question after the earlier answers, which is how the
memory defect (item 1) is measured. The five exact-value fixtures label their values, and `scripts/score_answer_eval.py`
counts a refusal that goes on to list other values as right and a value named after "not specified" as wrong (tests:
`python3 scripts/test_score_answer_eval.py`, 11). Runs under these rules carry a tag, so the older folders do not count
as done:

```bash
python3 scripts/ask_twice.py run --mode standard --sampling shipped --repeat 2 --tag item8
```

```bash
python3 scripts/ask_twice.py report --tag item8
```

When other sessions hold the disk, `OI_TWICE_MIN_FREE_GIB=12 OI_BENCH_MIN_FREE_GB=12` lowers the start floor from 15 GiB;
a run took about 6 GiB at its peak (17 GiB free fell to 11, 2026-11-23), so watch for under 3 GiB and stop it there.

**Unattended, several runs (2026-11-23).** `scripts/ask_twice_queue.sh REF TAG "ENV=VAL ..." mode:sampling:repeat ...`
runs each step under the build lock, skips a step already complete, waits while a game is open or under 10 GiB is free,
tries each step three times, and logs to `~/Library/Developer/OpenIntelligence-evidence/ask-twice-queue/queue.log`
(`OI_QUEUE_DIR` moves it). `FIXTURES_FROM=a67ae343^` in its environment runs on 5.8's unlabeled exact-value tables
(`ask_twice.py run --fixtures-from`). Start it in a Terminal tab, not with `nohup`. Unit test classes run the same way on a
copy outside iCloud: `scripts/unit_on_copy.sh LABEL Class ...` (summary in `unit-LABEL/summary.txt` there). Never edit
either script while it runs; bash reads a script as it goes.

```bash
bash scripts/ask_twice_queue.sh HEAD mytag "TEST_RUNNER_OI_EVAL_MEMORY=keep" standard:shipped:2
```

## UI before and after, side by side (added 2026-11-20)

```bash
python3 scripts/ui_shots.py pair --before HEAD
```

Runs the screenshot tests (`FiveChecksUITests`, every `testShotsOf...`) on the last commit and on the working tree,
each on a new iPhone simulator with the clock fixed, and writes each changed screen as one image with before on the
left and after on the right (`sheet.png` stacks them). Read `Docs/ai/DESIGN.md` first and send the owner the sheet
before installing a UI change; the `ui-change` skill has the steps. A screen is "changed" when its words changed (the
element list the tests save beside each shot, compared a page at a time, with tips, file paths and "3 seconds ago" left
out) or when more than 3% of it differs after the two shots are slid to their best vertical fit. Still iPhone screens
only: no motion, Mac, iPad, Dark Mode or larger text. Tests: `python3 scripts/test_ui_shots.py` (6, on drawn images
and invented element lists).

`[evidence_level: measured, confidence: high for false alarms, medium for misses, evidence_source: three captures of the same code on 2026-11-20 (145 shots each, 9 tests, 0 failures, about 20 minutes a capture; folders 2026-11-20_113335 and 2026-11-20_122248-noise-check under ~/Library/Developer/OpenIntelligence-evidence/ui-shots): 0 of 145 changed in both comparisons, with 41 and 48 shots scrolled to a different place; before the scroll fit and the page-level word comparison the same captures read 41 of 145 changed. On an altered copy: one renamed label caught, an 11% block caught, a 0.6% recolour with unchanged words not caught (identical builds differ by up to 1.9% at the best fit). No real before-and-after of a UI change has been run yet.]`

## The claims register for the store copy (added 2026-11-20)

```bash
python3 scripts/check_claims.py
```

`Docs/ai/CLAIMS.json` holds one entry per figure in the App Store description, promotional text and release notes,
with the file and exact string that prove it and the arithmetic where the copy shows a percentage. The check fails on a
number in the copy with no entry and on an entry whose evidence is gone; `scripts/asc_submit_gate.py` runs it and also
warns when the repository's release notes are not what App Store Connect holds. Tests:
`python3 scripts/test_check_claims.py` (25). Not covered: Settings text, the in-app guides, the websites, and claims
with no digit.

`[evidence_level: measured, confidence: exact for the figures, evidence_source: 2026-11-20: 39 entries, 113 evidence items confirmed, 149 numbers in the copy, 0 uncovered; the check does not read sentences (four sentences around right figures were found imprecise by reading, see the 5.8 entry of Docs/Release/APP_STORE_METADATA_HISTORY.md)]`

## Release health, weekly (added 2026-11-20)

```bash
zsh -ic 'python3 scripts/release_health.py'
```

Reads the live version on each platform, written reviews, the US rating, Apple's performance figures and regressions
for iPhone and iPad, and hang, launch and disk-write signatures for the live builds, and prints what is new since the
last run. `--install` runs a copy every Monday at 09:15 from launchd (`com.gunnarguy.oi-release-health`) and posts a
notification only when something changed; `--uninstall` stops it; `--show` prints the last report. Reports are in
`~/.agents/data/oi-release-health/`. Run `--install` again after changing the script. Crash reports are not in this
API: Xcode's Organizer (`GetTopCrashIssues`) and the phone watch have them. Tests:
`python3 scripts/test_release_health.py` (3).

`[evidence_level: measured, confidence: exact, evidence_source: 2026-11-20: live 5.7 (build 487) on both platforms, 2 written reviews, US rating 4 from 5, no performance figures and no signatures reported by Apple at this number of users; second run printed "Nothing new"; installed and listed by launchctl]`

## Lifecycle scenarios: leaving, locking and ending the app (added 2026-11-20)

```bash
python3 scripts/lifecycle_scenarios.py
```

Six scenarios in the iOS 27 Simulator, about 11 minutes: a new install opened twice, leaving during an import, an
answer with the app in front, leaving during an answer, locking during an answer, and ending the app during an answer
and opening it again. `OpenIntelligenceUITests/LifecycleScenarioUITests.swift` drives the app; the verdict is read
from the journal the Debug build writes, never from the screen. The script copies the working tree out of iCloud,
patches the copy with `scripts/sim_model_copy.py` so Apple's model answers in the Simulator, builds the
`OpenIntelligenceUITests` scheme, makes a simulator of its own ("OI lifecycle") and deletes it at the end. It waits
while a game is open and refuses while another `xcodebuild` runs. The `lifecycle-check` skill has the flags, how to
read PASS, FAIL and NOT TESTED, and how to add a scenario. Run it before a build goes to the owner's phone after any
change to answers, the import queue, background tasks, launch or app state, and before every submission.

A pass means the app's own logic held, not that a phone behaves: the Simulator refuses the continued-processing task
(`bgtask.* submissionFailed`, so the app runs its fallback), does not withhold the Neural Engine in the background,
and has no heat, memory pressure or Private Cloud Compute. The scenarios ask in Standard only.

`--real-use <journal> [--since <local time>]` needs no simulator: it reads a journal of the owner's own use (the copy
`scripts/phone_watch.py` pulls) and prints every answer by whether the app stayed in front, left or restarted, with
the share that finished.

Tests: `python3 scripts/test_lifecycle_scenarios.py` (13, the judges on invented journals).

`[evidence_level: measured, confidence: high, evidence_source: two full runs on 2026-11-20 (run folders 2026-11-20_103956 and 2026-11-20_105206 under ~/Library/Developer/OpenIntelligence-evidence/lifecycle), commit fdea5f00's app code: 6 of 6 passed both times, 10.5 minutes; second run: import of a 601 KB note in 68 s finishing after coming back, answers in 67 to 68 s from the imported note, the ended app asked again on reopening and answered; longest main-thread stall 3.9 s (8.7 s on the first run's first launch). Real use on the iPhone, 2026-11-19 00:00 to 2026-11-20 09:44: in front 100% (11 of 11), left 100% (11 of 11), restarted 71% (10 of 14).]`

## Timing the vector store at the size of a very large library (added 2026-10-12)

`VectorStoreScaleBenchmarkTests` builds a store of as many passages as it is told, times a load, a search,
a full decode, a save and a delete, and prints each figure on a line that starts `[StoreBench]`. It is
skipped unless the passage count is given, because it writes about 430 MB and takes a minute or two:

```bash
TEST_RUNNER_OI_STORE_BENCH=144247 TEST_RUNNER_OI_STORE_BENCH_DIR=/private/tmp/oi-store-bench xcodebuild test-without-building -scheme OpenIntelligence -destination "platform=iOS Simulator,id=<simulator id>" -derivedDataPath <a path outside ~/Documents> -only-testing:OpenIntelligenceTests/VectorStoreScaleBenchmarkTests
```

The store's files stay in that folder, so the next run times a load of files an earlier run wrote. That is
how the 5.7 store was shown to open files the 5.6 code had written. Run it with nothing else building, and
not just after the Mac has woken: two of eight runs on 2026-10-12 showed a 1.5 s load beside six at 0.61 to
0.73 s with another process busy, and on 2026-10-13 the Mac slept for five and a half hours in the middle of
a set of runs and the first runs after it woke read 0.24 to 0.38 s for a search that takes 0.14 s. Check the
`second_search_s` line of a run before using its other figures.
`[evidence_level: measured, confidence: high for this Mac, evidence_source: the runs of 2026-10-12 and 2026-10-13]`

`LibraryAnalysisScaleBenchmarkTests` times the library analysis on the same store files, the way 5.6 ran it
(every passage, or the first `OI_ANALYSIS_BENCH_LIMIT` of them) and the way 5.7 picks its sample, and the
first question's vocabulary build. It prints lines that start `[AnalysisBench]`. It repeats the sample-picking
steps of `RAGService.libraryAnalysisInput` and gives the analysis no documents, so it times the analysis and
not the per-document profiles. Analyzing all 144,247 passages takes over three minutes and more than a gigabyte:

```bash
TEST_RUNNER_OI_ANALYSIS_BENCH=144247 TEST_RUNNER_OI_ANALYSIS_BENCH_LIMIT=6000 TEST_RUNNER_OI_STORE_BENCH_DIR=/private/tmp/oi-store-bench xcodebuild test-without-building -scheme OpenIntelligence -destination "platform=iOS Simulator,id=<simulator id>" -derivedDataPath <a path outside ~/Documents> -only-testing:OpenIntelligenceTests/LibraryAnalysisScaleBenchmarkTests
```

`[evidence_level: measured, confidence: high for this Mac, evidence_source: the runs of 2026-10-13, kept in BenchmarkRuns/2026-10-13-launch-analysis (local)]`

What a save or a delete leaves when it is ended part-way is tested without ending anything. In a debug build
the store has `interruptMetadataWrites`, which a test sets to throw before the first or the second write of
the metadata file; the test then opens a second store on the same files, which is what the next launch does
(`BNNSVectorDatabasePersistenceTests`). The rule those tests hold: a cut-off save leaves more vectors than the
metadata lists, and a cut-off delete leaves fewer.
`[evidence_level: test_verified, confidence: high, evidence_source: BNNSVectorDatabasePersistenceTests.swift]`

## Staging a release without submitting it

*Verified 2026-09-02, both platforms.*

Xcode Cloud uploads a build on every push to `main`, so the binary usually exists before anyone
decides to ship. Attaching it to the version record is one API call per platform and does not
submit anything; the record stays `PREPARE_FOR_SUBMISSION` and the owner can still change
screenshots or copy in App Store Connect before review.

```bash
# JWT as in scripts/asc_healthcheck.rb, then:
# PATCH /v1/appStoreVersions/<versionId>/relationships/build  {"data":{"type":"builds","id":"<buildId>"}}
# -> HTTP 204. Read it back with GET /v1/appStoreVersions/<versionId>/build.
```

Find the build ids with `GET /v1/builds?filter[app]=6756559175&filter[version]=<n>&include=preReleaseVersion`;
the included `preReleaseVersion.attributes.platform` is the only field that says which of the two
same-numbered builds is iOS and which is macOS. Both must be `processingState: VALID`.

The attach step also lets the App Store Connect UI show the release complete while it waits. The submission itself goes
through the API, as described below. The `submit_latest` lane sends the right text since 2026-12-24 and hasn't run since
(see the note under the lanes table).

The two scripts that do this now, on both platforms, and never submit anything:
`zsh -ic 'ruby scripts/asc_prepare_release.rb <X.Y> <build>'` attaches the build and writes What's New,
the description and the keywords from `fastlane/metadata/en-US/` (a dry run until `--apply`), and
`zsh -ic 'ruby scripts/asc_listing_extras.rb <X.Y> --apply'` (a dry run without `--apply`) appends `fastlane/review_notes/<X.Y>.txt` to the App
Review notes and handles the rest of the listing (its sale step stops applying after `SALE_LAST_DAY`,
2026-09-29). Promotional text is a separate PATCH on the version's `appStoreVersionLocalizations`.
`[evidence_level: code_verified, confidence: high, evidence_source: usage headers and APPLY flags of scripts/asc_prepare_release.rb and scripts/asc_listing_extras.rb, read 2026-09-29; asc_prepare_release.rb 5.5 481 --apply run on 2026-09-28]`

`[evidence_level: measured, confidence: exact, evidence_source: PATCH returned 204 for both 5.1 records on 2026-09-02; GET read back the attached ids]`

`zsh -ic 'ruby scripts/asc_push_copy.rb <X.Y>'` (2026-12-01; `--apply` writes) puts each platform's own What's New and promotional text, the
description, the keywords and the languages in `fastlane/metadata-locales-draft/` on both records and reads every field back. Run it after
`asc_prepare_release.rb`, which writes the Mac's text to both platforms. `[evidence_level: measured (dry run on 5.9), confidence: high]`

## The submit gate: run it before every submission (added 2026-11-20)

```bash
zsh -ic 'python3 scripts/asc_submit_gate.py <X.Y>'
```

Read-only: GET requests to App Store Connect and to the URLs the listing names. It prints one line per check for both
platforms and exits 1 on any FAIL. A FAIL means do not submit. It exists because 5.8 was rejected on 2026-11-20 by an
automated check (Guideline 3.1.2: the app sells auto-renewable subscriptions and the description had no Terms of Use
link), about 15 hours after submission; `scripts/asc_prepare_release.rb` checks text lengths only.

| It fails on | |
|---|---|
| Terms of Use | subscriptions exist, no custom EULA is set, and a localization's description has no link on a line naming the Terms of Use or EULA, or the link does not answer 200 |
| Links | privacy policy, support or marketing URL missing or not answering 200 |
| Text | description, What's New or keywords empty or over their limit (4,000, 4,000, 100); promotional text over 170; review notes over 4,000 |
| Build | none attached, not `VALID`, expired, export compliance unanswered, a different build number per platform, or built from a commit other than the tag `v<X.Y>.0` |
| Screenshots | no iPhone set, no 13-inch iPad set, no Mac set, a set over 10, or an upload that is not `COMPLETE` |
| Age rating | a content question left unanswered. Apple's notice of 2026-11-02: from 2026-11-16 the Shared Location and Dating and Relationships declarations must be provided when submitting an app update, and by 2027-01-12 for every app. 5.8 was submitted on 2026-11-19 and 11-20 with both empty, found on 2026-11-20 when the gate was first run |
| Records | a platform has no version record, no review contact, a product in `MISSING_METADATA`, `DEVELOPER_ACTION_NEEDED` or `REJECTED`, or a submission already open or with unresolved issues |

It warns, without blocking, on the owner's copy rules (an em dash; a What's New line that gives "N of M" with no
percentage), on copy in App Store Connect that differs from `fastlane/metadata/en-US/`, on review notes that do not
hold `fastlane/review_notes/<X.Y>.txt`, on a version set to be released by hand, and when the tag does not exist yet.
A version with no `fastlane/review_notes/<X.Y>.txt` gets an INFO line, since that file is optional (2026-12-24). It
ends with what the API cannot show (the App Privacy answers, the text of a rejection).

`--save FILE` writes what it read (no contact details or notes, only lengths and yes or no), and `--snapshot FILE`
checks such a file with no network. Tests: `python3 scripts/test_asc_submit_gate.py` (no network).

Two facts about the API it relies on, both measured 2026-11-20: `GET /v1/ciBuildRuns` as a collection answers 403
("does not allow GET_COLLECTION"), and `filter[builds]` on `/v1/ciProducts/{id}/buildRuns` is ignored, so the build's
commit is found by listing that product's runs newest first (`sort=-number`), taking the run whose number equals the
build number, and confirming the build is in `/v1/ciBuildRuns/{id}/builds`.

`[evidence_level: measured, confidence: exact, evidence_source: run against live 5.8 on 2026-11-20 09:23 PT (0 FAIL, 3 WARN, 24 PASS, 22 s; tag v5.8.0 and build 509 both 8e148387); the same snapshot with the description of 2026-11-19 (git show 3b35cb50^) gave FAIL terms-link on both platforms and exit 1]`

## Submitting for review through the API

Only at the owner's word; `scripts/asc_prepare_release.rb` stages a version and never submits. The order that worked
on 2026-09-29 for 5.5, one pass per platform (`IOS`, `MAC_OS`):

0. `zsh -ic 'python3 scripts/asc_submit_gate.py <X.Y>'` after step 2 and before step 3: no FAIL, and every WARN read. Run it
   again after any change to the copy.

1. `scripts/asc_prepare_release.rb <X.Y> <build> --apply` attaches the build and writes What's New, the description
   and keywords. Read back each record: `appStoreState` `PREPARE_FOR_SUBMISSION` and the expected build.
2. App Review notes: GET `/v1/appStoreVersions/{id}/appStoreReviewDetail`, append `fastlane/review_notes/<X.Y>.txt`
   unless the notes already hold it, PATCH `/v1/appStoreReviewDetails/{id}`. `scripts/asc_listing_extras.rb` does
   this as its step 1, but through `SALE_LAST_DAY` its step 2 also copies the live sale line onto the new version's
   promotional text, which would outlive the sale; run only the notes step on or before that day.
3. POST `/v1/reviewSubmissions` with `platform` and the `app` relationship (or reuse one already in
   `READY_FOR_REVIEW`), POST `/v1/reviewSubmissionItems` linking that submission to the `appStoreVersion`, then PATCH
   `/v1/reviewSubmissions/{id}` with `submitted: true`. Refuse to start if a submission for the platform is already
   `WAITING_FOR_REVIEW`, `IN_REVIEW` or `UNRESOLVED_ISSUES`.

Each PATCH returned 200 with state `WAITING_FOR_REVIEW`, and both version records then read `WAITING_FOR_REVIEW` with
the build attached. Record it in `Docs/SHIPPED_VERSION.json` `in_review` and the version's entry in
`Docs/Release/APP_STORE_METADATA_HISTORY.md`.

`[evidence_level: measured, confidence: exact, evidence_source: 5.5 submissions 409aead4-0890-4184-9b2d-95f65d29a33a (iOS) and 6d81ae2c-2408-45f6-9c95-99544f147aa6 (macOS), 2026-09-29 11:31 PT, read back with GET appStoreVersions]`

**Pulling a submission back** (the owner's call, as on 2026-09-29): PATCH `/v1/reviewSubmissions/{id}` with
`{"data": {"type": "reviewSubmissions", "id": "<id>", "attributes": {"canceled": true}}}`. It answers 200 with state
`CANCELING`, and within a minute the submission reads `COMPLETE` and each version it held reads `DEVELOPER_REJECTED`.
A developer-rejected version takes a new build and new copy like one in preparation, so the three steps above apply
unchanged, except that a script checking for `PREPARE_FOR_SUBMISSION` must also accept `DEVELOPER_REJECTED`. Canceling
a product submission returns its subscription and in-app purchase localizations to `PREPARE_FOR_SUBMISSION`, where the
API can edit them; the subscription images stayed `WAITING_FOR_REVIEW`. Put the products back as items in the iOS
version's submission so they are reviewed with it.
After approval the product versions read `ACCEPTED`, not `APPROVED`, even once the app version is released (5.5 on
iOS, 2026-09-30). Apple's article "Working with In-App Purchase versions" defines `ACCEPTED` or `APPROVED` as "The
version passed review", and neither product versions nor subscription versions have a release endpoint, so there is
nothing to trigger.
`[evidence_level: measured, confidence: exact, evidence_source: cancellation of 409aead4, 6d81ae2c and 00242f20 on 2026-09-29, each read back COMPLETE; the 5.5 records read DEVELOPER_REJECTED; localizations read PREPARE_FOR_SUBMISSION the same afternoon. The attributes are documented in ReviewSubmissionUpdateRequest.Data.Attributes (canceled, platform, submitted), fetched from developer.apple.com 2026-09-29]`

## Releasing an approved version through the API

*Verified 2026-09-24, both platforms.*

With release MANUAL, an approved version waits in `PENDING_DEVELOPER_RELEASE`. On 2026-09-24 the
Release button in App Store Connect would not work for the owner, and the API released both
platforms:

```bash
# JWT as in scripts/asc_healthcheck.rb. Read the record first, and release only PENDING_DEVELOPER_RELEASE:
# GET  /v1/apps/6756559175/appStoreVersions?filter[versionString]=<X.Y>   -> id, platform, appVersionState
# POST /v1/appStoreVersionReleaseRequests
#   {"data":{"type":"appStoreVersionReleaseRequests","relationships":{"appStoreVersion":{"data":{"type":"appStoreVersions","id":"<id>"}}}}}
# -> HTTP 201, and the record reads READY_FOR_SALE (appVersionState READY_FOR_DISTRIBUTION) within seconds.
```

Apple's public lookup (`itunes.apple.com/lookup?id=6756559175`) lags by hours. It still read 5.3
two and a half hours after the iOS release. The site jobs that read it catch up on their next daily
run: Gunzino's App Store Versions check and gunnarguy.me's `update-stats`. The other route is to set
`releaseType` to `AFTER_APPROVAL` on a record still in review (`PATCH /v1/appStoreVersions/<id>`).
Auto mode refused that as a production deploy on 2026-09-24, so ask the owner to leave auto mode
first.

`[evidence_level: measured, confidence: exact, evidence_source: POST returned 201 for iOS 5.4 at 14:32 PT and macOS 5.4 at 17:00 PT on 2026-09-24; GET read back READY_FOR_SALE]`

## Replacing App Store screenshots through the API

*Verified 2026-09-02 on the iOS 5.1 record.*

`push_metadata` hardcodes `skip_screenshots: true`, and changing that means editing `fastlane/Fastfile`,
which needs the owner to name it. The API route needs nothing in the repo:

1. **Find the display type from the pixel size, not the device.** fastlane's table in
   `deliver/lib/deliver/app_screenshot.rb` (`DEVICE_RESOLUTIONS`) is the local source; a 6.9-inch
   iPhone capture at 1320x2868 belongs to `APP_IPHONE_67`, which also covers 1290x2796. There is no
   `APP_IPHONE_69`. iPad 13-inch captures at 2048x2732 are `APP_IPAD_PRO_3GEN_129`.
2. `POST appScreenshotSets` with that `screenshotDisplayType` under the localization
   (`GET appStoreVersions/<id>/appStoreVersionLocalizations` gives the id), or reuse an existing set.
3. Per image: `POST appScreenshots` (`fileName`, `fileSize`) returns `uploadOperations`; `PUT` each
   byte range to its URL with the headers given; then `PATCH appScreenshots/<id>` with
   `uploaded: true` and the file's MD5 as `sourceFileChecksum`.
4. Poll `assetDeliveryState.state` until every image is `COMPLETE`. Only then delete the superseded
   set with `DELETE appScreenshotSets/<id>`.

**`.jpeg` is rejected after upload, not before.** Every step above succeeds and the asset then
lands in `FAILED` with `IMAGE_BAD_FILE_EXTENSION`. Only `.jpg` and `.png` are accepted. iPhone
captures arrive as `IMG_nnnn.jpeg`; convert with `sips -s format png` and upload the PNGs. Eight
images lost one round trip to this on 2026-09-02.

**Every iPhone size is its own set, and previews are separate from screenshots.** Apple requires
only 6.9-inch (or 6.5-inch when 6.9 is absent) and scales the rest down from it, so an empty 6.5 or
6.3 slot is not a defect. Replacing the 6.5-inch set alone, as happened first on 2026-09-02, leaves
the 6.9-inch tab empty and looks like nothing was uploaded. App preview videos live in
`appPreviewSets` (`previewType`, e.g. `IPHONE_65`), untouched by screenshot work; the 6.9-inch
preview uses the same 886x1920 file as 6.5-inch and is scaled from it when absent. **Apple's hosted
preview (`videoUrl`, an HLS playlist) tops out at 332x720 and is not a recovery source for the
original.** Keep preview masters somewhere findable; the 5.1 one was on no indexed volume.

Order within a set is creation order, so upload in the order the store should show them. The
scripts used (`asc_upload_shots.rb`, `asc_delete_old_set.rb`, on top of the JWT helper from
`scripts/asc_healthcheck.rb`) lived in the session scratchpad; they are about 60 lines to recreate.

`[evidence_level: measured, confidence: exact, evidence_source: eight FAILED assets with IMAGE_BAD_FILE_EXTENSION, then eight COMPLETE after PNG conversion, iOS 5.1 localization 3b8a2fff, 2026-09-02]`

## Uploading the product page header and search result image (added 2026-10-17)

From iOS 27 the App Store shows a product page header and a search result image, set per version localization through
the App Asset Library (App Store Connect API reference, "Uploading and managing image assets" and "Placing assets on
your App Store surfaces", read 2026-10-17). `scripts/asc_upload_listing_art.rb` does it for a version's iOS en-US
localization:

```bash
zsh -ic 'ruby scripts/asc_upload_listing_art.rb 5.7 <header.png> <search.png>'
```

A dry run reads the localization's placements and says what it would upload; `--apply` reserves each image
(`POST /v1/appAssetLibraryImages`, category `CREATIVE_ASSETS`), sends the bytes to the upload operations, commits with
`uploaded: true`, waits for `PREPARE_FOR_SUBMISSION`, checks that App Store Connect matched the intended specification,
and places it (`POST /v1/appAssetLibraryPlacements`, group `DEFAULT_PROFILE`, one of each type per localization). A
type already placed is left alone; to replace one, delete its placement and run again. The version must be editable.

- **Sizes** (the reference data, `GET /v1/appAssetLibraryRefData`, read 2026-10-17): the header is exactly 3840x1646
  PNG (21:9); the search image is 3:2, 1920 to 3840 wide, PNG or JPEG; neither may have an alpha channel. A 5244x2950
  PNG (16:9) fits either.
- **The images** come from the listing scenes (`--screenshot-store`, "Regenerating App Store screenshots" above) and
  the compositor in the local, gitignored `Growth/store-assets-<version>/compose_wide.py`; show the owner a contact
  sheet before uploading.
- **5.7**, 2026-10-17, at the owner's word after the contact sheet ("A"): header image
  `cfc00019-2b8e-8947-8028-fea29781e211` (3840x1646) and search image `c6c00019-2b8e-8947-8024-acf51b254f64`
  (3840x2560), placed on the iOS en-US localization `31bac9d6-082a-4519-9217-1b261b92a1b6`, both placements ACTIVE.
`[evidence_level: measured (the upload's output and the localization's placements read back), confidence: high]`

## Nominating a release to Apple's editors (added 2026-10-17)

A featuring nomination tells Apple's editorial team what a release brings and when (App Store Connect, the app's
Featuring Nominations page). `scripts/asc_nominate_release.rb` sends one from `fastlane/nominations/<version>.json`
(name, description, notes for the editors, device families, locales, the publish window, supplemental links):

```bash
zsh -ic 'ruby scripts/asc_nominate_release.rb 5.7'
```

A dry run lists the app's nominations in Drafts and Submitted and prints what it would send. `--apply` saves it as a
draft; `--apply --submit` sends it. A nomination of the same name already there is updated in place, so the window can
move when the release date does; a submitted one keeps its type and related apps (App Store Connect Help). An App Store
Connect write happens only at the owner's word.

- **Lengths.** App Store Connect refuses a description over 1,000 characters and notes over 500 ("The maximum
  allowable limit is '1000'", then "'500'", on 2026-10-17, for 1,542 and 585). The script checks both before it
  sends anything.
- **Lead time.** App Store Connect Help asks for at least 3 weeks ("Nominate your app for featuring"), and
  developer.apple.com/app-store/getting-featured asks for at least two weeks and suggests up to three months. The
  script prints the days from now to the start. The API takes a start date and an optional end date
  (`POST /v1/nominations`, `publishStartDate`, `publishEndDate`), which is the "custom range" the form offers.
- **Read the whole output.** Ruby holds back what it prints to stdout and not what it prints to stderr, so a refusal
  appears above the listing; a `tail` of the output hides it.
- **5.7** was submitted on 2026-10-17 (`659dc182-131c-454e-a191-e9f93b96e64b`): App Enhancements, iPhone, iPad and
  Mac, en-US, published 2026-11-09 to 2026-11-30, from `fastlane/nominations/5.7.json`. The 5.2 draft from
  September ("Every Answer Says Where It Ran") was never sent and is still in Drafts.
`[evidence_level: measured (the refusals and the submission, 2026-10-17); code_verified for the script against the API
reference read that day; confidence: high]`

## iOS and macOS need different App Store release notes

*Added 2026-08-31. Rewritten 2026-12-24, when the lanes began to read each platform's own folder.*

- `fastlane/metadata/en-US/` holds the Mac's text. It's also the shared copy of the name and the description.
- `fastlane/metadata-ios/en-US/` holds the iPhone and iPad text: `release_notes.txt`, `promotional_text.txt`,
  `keywords.txt` and `subtitle.txt`. `name.txt` and `description.txt` there are **symlinks** into
  `fastlane/metadata/en-US/`, so those two can't drift apart.
- `push_metadata` picks the folder from the platform. Nothing has to be moved or swapped first:

```bash
LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 fastlane push_metadata version:<v> platform:ios
LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 fastlane push_metadata version:<v> platform:osx
```

**Don't swap the two folders by hand anymore.** Until 2026-12-24 `push_metadata` read `fastlane/metadata/` for both
platforms, and this section told you to copy the iPhone files over the Mac's before a run for iOS and put them back
after. Following those steps now does nothing for iPhone and iPad, and a Mac run during the swap would send the Mac the
iPhone's notes. `scripts/asc_push_copy.rb` sends each platform its own text too.
`[evidence_level: code_verified, confidence: exact, evidence_source: fastlane/Fastfile metadata_folder and push_metadata; ls of fastlane/metadata-ios/en-US; scripts/asc_push_copy.rb:39-42; read 2026-12-25]`

*2026-09-14:* every version of the store copy this repo ever pushed, per platform, is in
`Docs/Release/APP_STORE_METADATA_HISTORY.md`. It records the divergence this section is about: on 2026-09-10 the 5.2 notes were
rewritten in `fastlane/metadata/` only, and `fastlane/metadata-ios/` still held the 2026-09-02
text. Write the next release's copy against the two newest entries there, and append the new one;
`scripts/required_docs.sh` fails the commit otherwise.

The two platforms don't always come from the same version, so one set of notes can be wrong for one of them. On
2026-08-31, macOS was coming from 5.0.2 and iOS from **5.0**, meaning iPhone and iPad had never received 5.0.1
(17 entries) or 5.0.2 (5 entries), most of which are cross-platform UI and infrastructure fixes that
only reached the Mac. An iPhone user installing 5.1 gets roughly twenty fixes that a Mac user
already had, and none of the macOS-only render work matters to them.

**App Review's notes are nearly full (2026-10-12).** `scripts/asc_listing_extras.rb <version>` appends
`fastlane/review_notes/<version>.txt` to the notes already on the record and refuses when the total
passes Apple's 4,000 characters. For 5.7 the notes went from 3,042 to 3,990, and the first draft of
the addition (1,431 characters) was refused in the dry run, so it was cut to 946. The next version's
addition will be refused until the additions for versions already reviewed are taken out of the
notes on the record, which the script does not do. Run the dry run before writing the addition, not
after. `[evidence_level: measured, confidence: exact, evidence_source: the script's dry-run and --apply output of 2026-10-12]`

**Do not reach for `fastlane run deliver` with `api_key_path`.** That option expects a JSON wrapper;
`APP_STORE_CONNECT_API_KEY_PATH` points at the raw `.p8`, and the run dies with
`JSON::ParserError: invalid number: '-----BEGIN'` before contacting Apple. The lane's
`app_store_connect_api_key(key_id:issuer_id:key_filepath:)` is what handles the `.p8` correctly.

`[evidence_level: measured, confidence: exact, evidence_source: both platform pushes run 2026-08-31 with the old lane and the swap; deliver logs confirming platform=ios and platform=osx against app_version 5.1]`

## A local device build on Xcode 27 already enables PCC, and nothing local warns you

*Found 2026-08-29, while installing a debug build on a physical iPhone to test ingestion changes.*

`DEVELOPER_DIR=/Applications/Xcode.app` is Xcode 27 / **Swift 6.4**, so `#if compiler(>=6.4)`
is **true** and every PCC path compiles in. The development provisioning profile also carries
`com.apple.developer.private-cloud-compute`, so `EntitlementChecker.hasEntitlement` returns true and
the routing is reachable, not dead code.

**The guards in the section below do not catch this.** `ci_post_clone.sh` and
`ci_post_xcodebuild.sh` run in Xcode Cloud. A local `xcodebuild` for a device runs neither, so a
routine "put it on my phone to test something else" install quietly changes where queries can
execute, on a real library.

Check any bundle before installing it. Note that a **Debug** build puts the code in
`<App>.debug.dylib`, not in the app binary, so checking only the executable reports a clean zero:

```bash
APP=/path/to/OpenIntelligence.app
find "$APP" -type f -perm +111 -exec sh -c \
  'file "$1" | grep -q Mach-O && echo "$(nm -u "$1" 2>/dev/null | grep -ci PrivateCloudCompute) $1"' _ {} \;
```

On 2026-08-29 that reported **19** for `OpenIntelligence.debug.dylib` and **0** for
`OpenIntelligence`, which is why checking only the executable is not enough.

**Through 5.1 only (corrected 2026-12-24: from 5.2 the shipping toolchain is Xcode 27, `27A266a`, and the count must be above 0).** **To match the shipped PCC posture, build with `/Applications/Xcode.app`**, Xcode 26.6 / Swift
6.3.3, the toolchain every released binary uses. `#if compiler(>=6.4)` is false there and the count
is zero across the whole bundle. Use it for any device build whose purpose is to test something
other than PCC, so one install does not change two variables at once.

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project /private/tmp/oi-src/OpenIntelligence.xcodeproj -scheme OpenIntelligence \
  -configuration Debug -destination "generic/platform=iOS" \
  -derivedDataPath /private/tmp/oi-device-dd -skipPackagePluginValidation -allowProvisioningUpdates build
```

`[evidence_level: measured, confidence: exact, evidence_source: nm -u across every Mach-O in both bundles, 2026-08-29; xcrun swift --version for both Xcode installs]`

## Enabling Private Cloud Compute (the iOS/macOS 27 release)

Rewritten 2026-09-02, the day 5.2 was staged. Everything below the day-of list is already done
and sits in `main`; the list is what remains, and it is designed to be run by whoever is at the
keyboard, including the scheduled routine `openintelligence-52-pcc-release`.

**iOS 27 shipping does not enable PCC by itself.** The gate is `#if compiler(>=6.4)`, resolved by
the *compiler*. Every binary through 5.1 was built on Xcode 26.6 / Swift 6.3.3, so PCC is not in
it. 5.2 is the first build on Xcode 27 / Swift 6.4, and its only job is to turn PCC on.

### Release day, in order

1. **Is the release Xcode 27 on Xcode Cloud yet?**

   ```bash
   ruby scripts/xcode_cloud_toolchain.rb
   ```

   Look for an entry named `Xcode 27` whose version has no lowercase letter (a beta reads like
   `27A5252f`). If only betas are listed, stop; Apple has not published the release toolchain.
   Beta-built binaries reach TestFlight but cannot be submitted.

2. **Repoint the workflow.**

   ```bash
   ruby scripts/xcode_cloud_toolchain.rb --set 'Xcode 27'
   ```

2b. **If you want the launch sale, set its window now, before the build.**
   `LaunchSale.window` is compiled into the binary, so it cannot be changed at step 5b without
   rebuilding. Pick the dates first:

   ```bash
   zsh -ic 'python3 scripts/schedule_sale.py --start YYYY-MM-DD --end YYYY-MM-DD --write-window'
   ```

   Without `--confirm` no pricing is written; it sets the Swift dates only. It still reads from
   App Store Connect to resolve price points, so it needs credentials, hence `zsh -ic`.
   Commit that, then build. The end date is the one that must be exact, because the paywall prints
   it as a deadline. The start may sit a few days early with no harm: the banner also requires the
   live price to be below the regular price, so it stays silent until the price change actually
   begins. That is the slack that absorbs a slow review.

3. **Build.** Push any commit to `main`, or start the `Default` workflow from App Store Connect.
   `ci_post_clone.sh` confirms Swift 6.4, `ci_post_xcodebuild.sh` Gate 1 confirms the archive
   carries `PrivateCloudCompute` symbols. Both fail loudly otherwise; a green run is the proof.

4. **Attach the processed build to both 5.2 records.** The records already exist (created by the
   owner 2026-09-02; macOS `b5d4f680…`, iOS `b724cdfc…`) with the 5.2 copy pushed and verified
   exact the same evening, and release type `AFTER_APPROVAL`. Attach per "Staging a release
   without submitting it". If any metadata file changes after 2026-09-02, re-run
   `push_metadata version:5.2` for both platforms first. (Each run sends its own platform's folder since
   2026-12-24, so no version needs a swap.) **Run fastlane with `LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8`**: under the
   agent shell's default US-ASCII locale, `deliver` dies on the bullet characters in the notes with
   `invalid byte sequence in US-ASCII` before contacting Apple.

5. **Submit.** Follow "Submitting for review through the API" above, only at the owner's word. The two
   commands below were the plan written for 5.2. They're kept as the record and aren't steps to run: the script was a
   temporary file, and the swap block it needed was removed on 2026-12-24, when the lanes began to send each platform its
   own text:

   ```bash
   fastlane submit_latest version:5.2 platform:osx
   ```

   ```bash
   bash /private/tmp/submit_ios_5_1.sh   # edit version:5.2 first, or use the swap block
   ```

5b. **Optional: the launch sale.** Lifetime only, `$59.99` to `$39.99`, scheduled as a temporary
   price change that reverts itself. First check the price table compiled into the app still
   matches App Store Connect, because a stale entry makes the paywall misstate a saving:

   ```bash
   zsh -ic 'python3 scripts/verify_sale_prices.py'
   ```

   Then schedule it. Without `--confirm` this only prints what it would do:

   ```bash
   zsh -ic 'python3 scripts/schedule_sale.py --start YYYY-MM-DD --end YYYY-MM-DD --confirm --write-window'
   ```

   That writes the price schedule **and** sets `LaunchSale.window` to the same dates, which is
   the pair that must agree. It snapshots the old schedule to `.sale-snapshots/` first and prints
   the `--restore` command that undoes it. Note the POST replaces the whole schedule, so the
   regular price is resubmitted alongside the sale price; omitting it would delete it. Full
   procedure and the reasoning, including why the subscriptions are deliberately excluded, in
   `Docs/Release/5.2/launch-sale.md`.

6. **After approval, and only then, flip the claim.** `Docs/SHIPPED_CAPABILITIES.json`
   `private_cloud_compute.status` to `shipping`; `Docs/SHIPPED_VERSION.json`; README's toolchain and
   PCC paragraphs; the three site patches in `Docs/Release/5.2/sites/` (`git apply` each in its repo,
   then push; Fascinaiting's index.html needs no asset-token bump); Notion `Shipped On`
   on the v5.2 rows; remove the `unreleased` marker from `## 5.2`.

### What is already in place (staged 2026-09-02)

- `ci_scripts/ci_post_xcodebuild.sh` Gate 1 is version-aware: below 5.2 it fails on any PCC
  symbol, from 5.2 it fails on zero, against a live `SystemLanguageModel` control.
- `ci_scripts/ci_post_clone.sh` fails in seconds when a 5.2+ version meets a Swift < 6.4 runner,
  naming the fix. **Every push to `main` fails this way until step 2 is done.** That is intended:
  no 5.2 binary without PCC can exist.
- In-app copy chooses its tense on the same `#if compiler(>=6.4)` the code uses: the sample
  guides, the glossary, the metrics bar, the Settings capability list and How It Works. One
  binary cannot say two things. `DeviceCapabilities.supportsPrivateCloudCompute` now means "this
  build can route to PCC" (compiled in and OS 27), not "the OS has Apple Intelligence".
- 5.2 release copy is written: `CHANGELOG.md`, `Docs/USER_CHANGELOG.md`, `WHATS_NEW.md`,
  `WhatsNewStore`, and both fastlane metadata folders.

**Hotfixing 5.1 while 5.2 is staged:** the first numbered heading decides the version, so a 5.1.1
would need its heading placed above `## 5.2` for one build and moved back. Prefer folding the fix
into 5.2 unless it loses data.

## Changing the privacy policy (added 2026-10-15)

The policy at gunndamental.com/openintelligence/privacy/ and the app's (`PrivacyPolicyView`, opened from Settings, About,
Privacy Policy) are one text, kept in `scripts/privacy_policy.py`. Change the text there, check every changed
statement against the code (`Docs/BILLING_AND_LIMITS.md`, section 6, lists the checks behind the current text), and
make each statement true of the version on the App Store as well as the next one, saying which version a line is
about when they differ (the search-cache line is the example). Then:

```bash
python3 scripts/privacy_policy.py "$PWD" ~/Documents/GitHub/Gunzino
```

It writes Gunzino's markdown, Gunzino's hand-written `openintelligence/privacy/index.html` (Gunzino's deploy compares
the built page with it and stops with `LOST` when a paragraph is missing; that stopped `631e537`), and the app's
view, starting from the committed view. iCloud duplicates such as `Header 2.astro` in the Gunzino folder break a build
there, so run Gunzino's deploy check in a copy of its tracked files before pushing (a public change, at the owner's
word):

```bash
D=$(mktemp -d); (cd ~/Documents/GitHub/Gunzino && git ls-files > "$D/.files" && rsync -a --files-from="$D/.files" ./ "$D/" && rsync -a node_modules "$D/") && (cd "$D" && npm run build && ./scripts/verify-site.sh source)
```

After the push, read the Deploy run (`GH_PAGER=cat gh run list --workflow Deploy --limit 1` in the Gunzino folder) and
the live page. `[evidence_level: test_verified (Gunzino Deploy runs 38775401964 and 38785077646, both success),
confidence: high]`

## Apple's accessibility audit, with the X-Ray off (added 2026-10-16)

`OpenIntelligenceUITests/AccessibilityAuditTests` runs Apple's audit for the VoiceOver checks (descriptions, tap areas,
traits, text it cannot find) on the first-run screen, Chat, Documents and Settings. Contrast, Dynamic Type and clipped
text are measured separately, for two reasons found on 2026-10-15 and 16:

- **The hardware X-Ray hides the screens from the audit.** While its floating window is up, the audit reports mostly
  that window: Chat, Documents and Settings read 21 to 35 issues with it on and 31 to 54 of their own with it off. Audit
  with it off. A UI test passes `-showSiliconHUD NO` at launch (SettingsStore reads the setting with `bool(forKey:)`,
  which takes that argument). SettingsStore saves every setting at launch, so the argument's NO is saved too and the
  X-Ray stays off in that simulator afterwards; switch it back on in Settings if that simulator is used for anything
  else. For the app as installed in a simulator, write the preference into its container while the simulator is shut
  down, because a sandboxed app does not read what `simctl spawn defaults write` writes. The key exists after any
  launch, so set it, and add it only if it is missing:
  ```bash
  C=$(xcrun simctl get_app_container <sim> Gunndamental.OpenIntelligence data); P="$C/Library/Preferences/Gunndamental.OpenIntelligence.plist"; /usr/libexec/PlistBuddy -c "Set :showSiliconHUD false" "$P" || /usr/libexec/PlistBuddy -c "Add :showSiliconHUD bool false" "$P"
  ```
  The container moves between test runs, so look it up again before each run, and delete the key afterwards.
- **Its contrast verdicts do not always follow the pixels.** "Import documents from the Documents tab..." drew at 5.20
  to 1 and "Import Sample Workspace" at 20 to 1, and both still "failed"; text behind the floating tab bar is judged
  where it sits. So every contrast item is measured on a screenshot of the same screen before it counts: the
  0.5th and 99.5th luminance percentiles inside the element's frame (WCAG relative luminance), the method in
  `BenchmarkRuns/2026-10-16-accessibility-pass-1/pixel_contrast.py` on this Mac.
- **It misses some of what Larger Text asks.** At the largest size it reported neither Settings' two status pills
  breaking "PCC" and "Available" in the middle of the word nor the Documents header, taller than the screen there and
  outside any scroll view, centered up under the status and navigation bars (2026-10-16). Look at every screenshot
  taken at that size as well.
- **It reads text in views that `ViewThatFits` swaps as not growing.** With Chat's row built from `ViewThatFits`, a
  larger size showed a different set of views, and the audit called the row's text "Dynamic Type font sizes are
  unsupported" at the default size, although the screenshots showed it growing (2026-10-16). A `Layout` that keeps the
  same views at every size (`WrappingRowLayout`) does not trigger it.
- **Its frames can be taken mid-scroll.** It scrolls a list during its checks, so an element's frame can lie away from
  where the screenshot shows it: "PCC Available" at the largest size was reported about 90 points below the pill and
  "measured" 1.13 to 1 on empty card background; where it is drawn it is 14.5 to 16.8 to 1. Measure a reported item
  where the screenshot shows it.
- **It names no element on a view that changes while it reads** (added 2026-10-16, pass 3). On the import panel while
  the sample documents imported, all 101 issues at the default size in light came with no element: the rows and the
  console change faster than its checks. Paused, the panel holds still and most issues name their element (31 of 46 in
  dark at the default size; scratch run t3, 2026-10-16, `BenchmarkRuns/2026-10-16-accessibility-pass-3/audit-t3-*`). Judge a running panel from its screenshots. At the largest sizes they showed what the
  audit never named: words broken in the middle ("Pause / d", "Com / plete"), buttons cut to "Conti..." and
  "Disc...", and files out of reach under a panel that did not scroll.
- **It audits what an overlay covers.** On the first-run screen it reported Chat's pills, which sit fully behind the
  welcome screen, as failing contrast at 1.01 to 1, the welcome screen's own pixels (runs t3 and t4).
  `accessibilityAddTraits(.isModal)` on the welcome screen does not change that; what it does for VoiceOver is not
  checked on a device. Items whose frame on the screenshot shows only the covering view are not
  the covered view's defects.
- **Text hidden from VoiceOver while it shows is an element-check failure.** A "•" separator with
  `accessibilityHidden(true)` was reported as "Potentially inaccessible text" (`.elementDetection`, which
  `AccessibilityAuditTests` runs) on a filled library's footer (2026-10-16). Draw separators as shapes, or keep the
  text readable inside one element.
- **Tiny text gets offset frames.** A Fact Check line's "•" separators and its "FACT CHECK" heading measured 1.10 to
  1.17 inside the frames the audit gave them, which fell beside the drawn text. A separate text for each "•" was also
  what the audit counted one issue each for; one text per line gives it one element.

The four settings are `xcrun simctl ui <sim> appearance light|dark` and `xcrun simctl ui <sim> content_size
large|accessibility-extra-extra-extra-large`, set after the simulator boots. `.caption2` text is always reported as
"Dynamic Type partially unsupported" (it never goes below 11 points) although it grows past 200%, which is what Apple's
Larger Text label asks. Text drawn with `scaledFont(size:...)` (`Theme.swift`, a fixed design size scaled by
`@ScaledMetric` relative to Body) gets the same verdict on the question bubble and the answer text (2026-10-16, run
t4), and grows with Body: Body is 17 points at the default size and 53 at the largest accessibility size, so 14 points
become about 44. Apple's criteria for the labels: developer.apple.com, "Sufficient Contrast evaluation criteria"
and "Larger Text evaluation criteria" (read 2026-10-16): 4.5 to 1 for most text, light and dark, by default; text that
grows to 200% or the system maximum without overlapping or severe truncation. The runs and their numbers are in
`BenchmarkRuns/2026-10-15-accessibility-audit-xray-off/`, `BenchmarkRuns/2026-10-16-accessibility-pass-1/`,
`BenchmarkRuns/2026-10-16-accessibility-pass-2/` and, for the rest of the common tasks (the first-run screen, an
answer with its sources and a refusal, the import panel, the library, a document's page and the plans screen),
`BenchmarkRuns/2026-10-16-accessibility-pass-3/`, whose `run_common_tasks.sh` and `AccessibilityLabelMeasurement.swift`
run them. Rows that wrap by what fits (`WrappingRowLayout` in Chat's header and
Settings' identity row) also want a run at `extra-extra-extra-large`, the largest size below the accessibility
sizes, and a look at a screen narrower than the test simulator's 402 points. `[evidence_level: measured (iOS 27.0
Simulator, 2026-10-15 and 16), confidence: high for the behavior described, medium for why the audit sees only the
X-Ray's window, which is not established]`

## Claude context system

```bash
.claude/hooks/session-start.sh < /dev/null
```

*Verified 2026-08-07.* Prints the startup brief. The hooks read a JSON object on stdin and
exit 0 on every failure path, so an empty stdin is a safe smoke test. Runtime state lives in
`.claude/.state/`, which is gitignored and safe to delete.

Registered in `.claude/settings.json`, which is the current list of events: `session-start.sh` on SessionStart
(`startup|resume|clear|compact|fork`), `pre-compact.sh` on PreCompact, `stop-handoff.sh` on Stop, and since August also
`notion-receipt.sh` on PostToolUse, `instructions-loaded.sh` on InstructionsLoaded and the codemap hook on
UserPromptSubmit (added here 2026-12-24).
`.claude/settings.local.json` holds the machine-local permission allowlist and is separate.

### What this system uses, and what it deliberately does not

Detected against Claude Code **2.1.220** on 2026-08-07. Anything marked unused is a choice, not an
oversight; a future session should read this before "adding the missing piece".

| Capability | Status |
|---|---|
| Project `CLAUDE.md` | Used. Root, always loaded. |
| `.claude/rules/` with `paths` frontmatter | Used, six rules, all scoped so none costs startup context. |
| `CLAUDE.local.md` | Available, gitignored, not created. Yours to add. |
| Skills | Used. The current list is the folders in `.claude/skills/`; there were five on 2026-08-07. |
| Hooks | Used. The current list is in `.claude/settings.json`; there were three on 2026-08-07. |
| Hook: PostCompact | Unused. SessionStart fires with `source: compact` and replays the checkpoint, so a second event adds nothing. |
| Hook: PreToolUse | Unused deliberately, see `DECISIONS.md`. |
| Auto memory | On by default, in use, machine-local at `~/.claude/projects/<project>/memory/`. |
| Subagents and Explore | Available. |
| Agent Teams | Not used, see `DECISIONS.md`. |
| `claude --worktree` / `-w` / `--tmux` | Available. See Parallel work above. |
| `/init`, `/import` | Available, not used. `/init` is interactive and `/import` would have bulk-appended the whole of `AGENTS.md`, which is the thing `DECISIONS.md` records declining. |
| MCP servers | Notion is in use, through the `notion-roadmap` skill. Supabase and Docusign are denied in `.claude/settings.local.json`, so only on this Mac (see below); a fresh clone does not deny them. `MCP_DOCKER` is configured in `~/.claude.json` and was failing `-32000: Connection closed` on 2026-08-07; unused here either way. |

**Denied connectors.** `.claude/settings.local.json`, which is machine-local and gitignored, denies
two whole servers by id. Connector tools carry no human-readable server name, so the rules name
opaque per-install ids; keeping them out of the tracked file avoids publishing which connectors are
installed on a given machine, and the ids would be meaningless to anyone else anyway.

| Denied id | Connector |
|---|---|
| `mcp__b31b8875-1712-42eb-9c02-1cc478fa694e` | Supabase, including `execute_sql` and `apply_migration` |
| `mcp__9ee579cb-760f-4a83-b619-acd1c29dd6e9` | Docusign, including `createEnvelope` |

These ids are per-install and will rot if a connector is removed and re-added. A deny rule matching
no known tool is inert and, because these contain `_`, produces no startup warning either, so the
failure mode is silent: the connector comes back with a new id and the deny stops applying. If you
re-add either connector, re-derive the id from a tool name in the session's tool list and update the
table above with it. Notion is deliberately not denied.

## Recovery

| Symptom | First move |
|---|---|
| Nonsensical build failure, duplicate symbols | `scripts/check_icloud_conflicts.sh --fix` |
| `codesign` rejects "resource fork / Finder information" | DerivedData is inside `~/Documents`; move it |
| `git fsck` fails, broken ref name | iCloud damage; run the conflict check, do not rebuild `.git` |
| Destination resolution failure | Wrong simulator; target iOS 27 explicitly |
| Preflight reports a version that looks wrong | It is. Read `CHANGELOG.md`. |
| Stop hook keeps asking for a handoff | It fires at most once per session; check `.claude/.state/handoff-<id>.done` |
