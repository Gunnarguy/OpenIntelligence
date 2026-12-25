# Comparison baselines

This page says how to run the 4.9 build against a later one on the same questions, and what to back up first. The recipe is from 2026-08-21. The two statements about the current app were read at v5.9.0 on 2026-12-24.

## Why this exists

Until 2026-08-21 I had no way to answer "is this release better than the last one." There were benchmark runs from before 4.9 shipped, but none carried a `run_config.json`, and `--seed`, `--sampling` and `--temperature` didn't exist yet. Those runs drew an unseeded sample, so they couldn't be compared with anything. `qasper-overnight` (2026-08-12, 83 cases) is the clearest example: the data is real and it can't be compared.

## `v4.9.0-measurement-backport.patch`

It applies to a **detached worktree at tag `v4.9.0`**, nothing else. It changes two files, and only which sample is drawn:

- `DebugRAGValidationHarness.seedSamplingOverridesIfNeeded()` reads `--rag-validation-sampling`, `--rag-validation-seed` and `--rag-validation-temperature` into the same `UserDefaults` keys 5.0 uses.
- `LLMService` applies them where an `InferenceConfig` becomes `GenerationOptions`.

**Retrieval, ranking, evidence selection and prompt construction aren't touched**, so a difference between the arms comes from 4.9's pipeline and not from sampling noise.

## Recreating the 4.9 arm

`/private/tmp` is cleared on reboot, so the worktree and its build will disappear. Rebuilding took about ten minutes:

```bash
git worktree add --detach /private/tmp/oi-49 v4.9.0
git -C /private/tmp/oi-49 apply "$PWD/Benchmarks/baselines/v4.9.0-measurement-backport.patch"
cd /private/tmp/oi-49 && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -scheme OpenIntelligence -destination "platform=macOS" -configuration Debug \
  -derivedDataPath /private/tmp/oi-dd-49 -skipPackagePluginValidation \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

I recorded this recipe with the Xcode 27 beta. Building `v4.9.0` with the released Xcode 27.0 is unverified, because no such build is recorded.

If `git worktree add` refuses because a stale entry survived a reboot, run `git worktree prune`.

## Before you run anything, back up the real library

On a Mac the harness imports into `~/Library/Application Support/OpenIntelligence` whatever `--rag-validation-storage` says, because `WorkspaceSyncService` resolves its root through `applicationSupportRoot()`, which doesn't read the override. The runner's own reset (`--reset-shared-library`) is **partial**: it restores `documents_metadata.json` but not `containers.json`, and it deletes `vector_database_*` files that don't match a live container id.

On 2026-08-21 a 25-case run left the library holding **253 documents and 81 vector stores**, against the 15 documents and 3 stores it started with. Take a full copy first and restore it afterwards:

```bash
cp -a ~/Library/"Application Support"/OpenIntelligence /private/tmp/oi-library-backup
# ... run ...
rm -rf ~/Library/"Application Support"/OpenIntelligence
cp -a /private/tmp/oi-library-backup ~/Library/"Application Support"/OpenIntelligence
```

## Which flags to use

**To describe the product**, pass no `--temperature`. The app lowers `ragOptimized`'s 0.7 to 0.4 in Standard, and to 0.2 when the evidence is weak or the library is High Precision (`RAGService+QueryAnswer.swift`, the lines that set `genConfig.temperature`). In Deep Think and Maximum a step uses its own value, then the question's profile, then 0.5. Maximum's loop uses 0.7 for three sessions, 0.5 through the eighth, then 0.3. `--temperature` is applied after all of those, so passing 0.7 in Standard runs the model hotter than the app does.

**To compare two builds**, pin both arms to the same value and record which. `baseline-49` and the 5.0 runs it's compared against were all pinned to 0.7, so that difference comes from the code. None of those runs describes the shipped product.

Keep `--seed`. It doesn't change the distribution, it only makes the draws repeatable.

## Corrections

What this page used to say, word for word, newest first. The text above is the corrected version.

- **2026-12-24, the temperature clamp.** Maximum's is 0.3, not 0.4, and the code moved from `RAGService.queryInternal` to `RAGService+QueryAnswer.swift`.

  > **To describe the product**, pass no `--temperature`. The app clamps `ragOptimized`'s 0.7 down to
  > 0.4 via `min(config, qualityMode.temperature)` (in `RAGService.queryInternal`, the line
  > `genConfig.temperature = min(genConfig.temperature, qualityModeTemperature)`; the anchor
  > `RAGService+QueryPipeline.swift:2647` it cited drifted and was replaced on 2026-09-29), and to 0.2 on the
  > cautious and high-accuracy paths. `--temperature` is applied downstream of every clamp, so passing
  > 0.7 forces the model *hotter than the app ever runs it*.

- **2026-09-29, the Xcode path in the build command.**

  > 2026-09-29: this command named `/Applications/Xcode-beta.app`, which was removed from this Mac on
  > 2026-09-10; `/Applications/Xcode.app` is Xcode 27.0 (`27A266a`). Building `v4.9.0` with Xcode 27.0
  > is unverified: the recipe above was recorded with the beta toolchain, and no build of that tag on
  > the release toolchain is recorded. `[evidence_level: code_verified, confidence: high, evidence_source:
  > ls /Applications (no Xcode-beta.app); xcodebuild -version (Xcode 27.0, 27A266a); CLAUDE.md
  > "Commands"; RAGService.swift queryInternal; 2026-09-29]`
- **2026-12-24, the temperature by mode.** The page said 0.4 in Standard and Deep Think and 0.3 in Maximum, and so does the entry below. That holds for Standard only.
