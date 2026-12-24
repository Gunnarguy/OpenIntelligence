#!/bin/bash
#
# Tests for scripts/enforce_docs_hook.sh.
#
# Runs the real hook against synthetic staging sets, without touching the working tree, the real
# index, or making a commit. GIT_INDEX_FILE points git at a scratch index; blobs are written with
# `git hash-object -w` and placed with `git update-index --cacheinfo`, so `git diff --cached` and
# `git show :path` inside the hook see exactly what a real commit would present.
#
# Run: bash scripts/test_enforce_docs_hook.sh

set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)" || exit 1
cd "$REPO_ROOT" || exit 1
HOOK="$REPO_ROOT/scripts/enforce_docs_hook.sh"

PASS=0
FAIL=0
# Explicit template and a hard stop: BSD `mktemp -d -t prefix` fails on GNU, and without the
# exit the tests ran on with an empty SCRATCH. Fixed 2026-09-24.
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/oi_hook_tests.XXXXXX")" || exit 1
trap 'rm -rf "$SCRATCH"' EXIT

# stage <path> <content>  -- put a synthetic blob at <path> in the scratch index.
#
# The content is written through a file with a trailing newline rather than piped with
# `printf %s`. Command substitution strips trailing newlines, so the piped version produced a blob
# whose last line differed from HEAD's, and git rendered that as an ADDED line at end of file. The
# changelog's last line happens to carry a "[UI]" tag, so every architecture-tag test passed on an
# artefact of the harness rather than on the fixture under test.
stage() {
  local path="$1" content="$2" blob tmp
  tmp="$SCRATCH/blob.$RANDOM"
  printf '%s\n' "$content" > "$tmp" || return 1
  blob="$(git hash-object -w -- "$tmp")" || return 1
  git update-index --add --cacheinfo "100644,$blob,$path" || return 1
}

# stage_real <path> -- stage the working-tree copy, marked changed so it appears in diff --cached.
stage_real() {
  local path="$1"
  stage "$path" "$(cat "$path")
<!-- test marker -->"
}

new_index() {
  GIT_INDEX_FILE="$SCRATCH/index.$RANDOM"
  export GIT_INDEX_FILE
  rm -f "$GIT_INDEX_FILE"
  git read-tree HEAD
}

# check <expected exit: pass|fail> <name> [<substring that must appear in output>]
check() {
  local expect="$1" name="$2" must="${3:-}" out status
  out="$(bash "$HOOK" 2>&1)"
  status=$?
  local ok=1
  if [ "$expect" = "pass" ] && [ "$status" -ne 0 ]; then ok=0; fi
  if [ "$expect" = "fail" ] && [ "$status" -eq 0 ]; then ok=0; fi
  if [ -n "$must" ] && ! printf '%s' "$out" | grep -qF "$must"; then ok=0; fi
  if [ "$ok" -eq 1 ]; then
    PASS=$((PASS + 1))
    printf '  ok    %s\n' "$name"
  else
    FAIL=$((FAIL + 1))
    printf '  FAIL  %s (expected %s, exit %s)\n' "$name" "$expect" "$status"
    printf '%s\n' "$out" | sed 's/^/          /'
  fi
}

# CHANGELOG fixtures.
#
# Fully synthetic, not derived from the real CHANGELOG.md. Two reasons, both learned here:
#
#   1. A fixture built by ${var/pat/rep} silently matched nothing when the pattern contained `<!--`,
#      so the first version of these tests staged an IDENTICAL changelog and two guards appeared to
#      pass while never running.
#   2. A fixture built from the working tree carries every other pending changelog edit into the
#      diff. The moment this session added its own tagged entries, the untagged-bullet test started
#      passing on those, because the hook's policy is "at least one added bullet carries a tag" and
#      any tagged line anywhere in the diff satisfies it. A test whose result depends on unrelated
#      pending edits is not a test.
#
# The synthetic file mirrors the real structure: an empty [Unreleased], then an open numbered
# heading carrying the marker, then a shipped section.
RN_GOOD="This release is about one thing, said plainly.


ONE SECTION IN CAPS

• A full sentence a user could act on.

• Another one.


Everything still runs on your device."
RN_DASHES="This release is about one thing.


A SECTION

- A dash bullet, which is the old shape."
RN_JA="9.9は小さめのアップデートです。


【要点】

• 正しい回答が増えました。"
RN_NO_INTRO="A SECTION FIRST

• A bullet with no intro above it."

CL_GOOD='## [Unreleased]

<!-- next-version: 9.10 -->

## 9.9 <!-- unreleased -->

### Fixed
- **[Retrieval]** synthetic test entry.

## 9.8 - 2026-01-01

### Fixed
- **[General]** an older synthetic entry.
'
CL_UNTAGGED='## [Unreleased]

<!-- next-version: 9.10 -->

## 9.9 <!-- unreleased -->

### Fixed
- synthetic test entry with no tag.

## 9.8 - 2026-01-01

### Fixed
- an older synthetic entry, also untagged.
'
CL_UNRELEASED='## [Unreleased]

### Fixed
- **[Retrieval]** synthetic entry in the wrong section.

## 9.9 <!-- unreleased -->

## 9.8 - 2026-01-01

### Fixed
- **[General]** an older synthetic entry.
'

echo "enforce_docs_hook.sh"

new_index
stage "Docs/ai/STATE.md" "docs only, no source"
check pass "docs-only commit is not blocked"

# The claims check reads the files on disk, not the staged blobs, so this case gives the hook a folder of its own to
# stand in, holding the real checker and a How It Works page with one dead reference (2026-12-24).
new_index
stage "Docs/HOW_IT_WORKS.md" "See \`Docs/A_PAGE_THAT_IS_GONE.md\`."
CLAIMS_ROOT="$SCRATCH/claims"
mkdir -p "$CLAIMS_ROOT/scripts" "$CLAIMS_ROOT/Docs"
cp scripts/verify_doc_claims.py "$CLAIMS_ROOT/scripts/"
printf 'See `Docs/A_PAGE_THAT_IS_GONE.md`.\n' > "$CLAIMS_ROOT/Docs/HOW_IT_WORKS.md"
GIT_DIR="$(git rev-parse --absolute-git-dir)" GIT_WORK_TREE="$CLAIMS_ROOT" \
  check fail "a dead reference in How It Works is refused in a docs-only commit" \
  'Docs/HOW_IT_WORKS.md:1: references missing path `Docs/A_PAGE_THAT_IS_GONE.md`'

new_index
stage "OpenIntelligence/Services/RAG/Retrieval/Synthetic.swift" "// changed"
check fail "retrieval source alone is blocked" "Docs/RETRIEVAL_PIPELINE.md"

new_index
stage "OpenIntelligence/Services/RAG/Retrieval/Synthetic.swift" "// changed"
stage "Docs/ai/STATE.md" "an unrelated doc"
check fail "REGRESSION: unrelated Docs/ file no longer satisfies a retrieval change" "Docs/RETRIEVAL_PIPELINE.md"

new_index
stage "OpenIntelligence/Services/RAG/Retrieval/Synthetic.swift" "// changed"
stage_real "Docs/RETRIEVAL_PIPELINE.md"
stage "CHANGELOG.md" "$CL_GOOD"
check pass "retrieval source with its pipeline doc and a tagged changelog passes"

new_index
stage "fastlane/metadata/en-US/release_notes.txt" "Version 9.9 notes"
check fail "App Store copy alone is blocked, and names the history file" "Docs/Release/APP_STORE_METADATA_HISTORY.md"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata-ios/en-US/release_notes.txt" "$RN_GOOD"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9 appended"
check pass "App Store copy with its history entry passes, no Swift staged"

# The translations are pushed from metadata-locales-draft/, and until 2026-12-24 nothing here looked at them.
new_index
stage "fastlane/metadata-locales-draft/mac/de-DE/release_notes.txt" "$RN_GOOD"
check fail "a translated listing alone is blocked, and names the history file" "Docs/Release/APP_STORE_METADATA_HISTORY.md"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata-locales-draft/ios/ja/release_notes.txt" "$RN_JA"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9"
check pass "Japanese release notes pass with headings in brackets, having no capitals"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata-locales-draft/ios/de-DE/release_notes.txt" "$RN_DASHES"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9"
check fail "translated release notes with '-' bullets are rejected" "use '-' or '*' bullets"

new_index
stage "fastlane/metadata-locales-draft/README.md" "a note for whoever edits the folder"
check pass "the README beside the translations is not store copy"

# A key is refused on any commit, docs-only ones included, and is not printed (2026-12-24). Joined here so that this
# file does not match.
FAKE_KEY="GOCSPX-""Ab3dEf6hIj9kLm2nOp5qRs8tUv1w"
new_index
stage "Docs/ai/NOTE.md" "client_secret: $FAKE_KEY"
check fail "a staged key is refused in a docs-only commit" "Docs/ai/NOTE.md:1: [google_oauth_secret]"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata/en-US/release_notes.txt" "$RN_GOOD"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.8 only, the shipped one"
check fail "history staged but with no entry for the version being prepared" "history entry for v9.9"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata/en-US/release_notes.txt" "$RN_DASHES"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9"
check fail "release notes with '-' bullets are rejected" "use '-' or '*' bullets"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata/en-US/release_notes.txt" "$RN_NO_INTRO"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9"
check fail "release notes that open with a heading are rejected" "do not open with an intro sentence"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata/en-US/promotional_text.txt" "$(printf 'x%.0s' $(seq 1 171))"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9"
check fail "promotional text over 170 characters is rejected" "limit is 170"

# Characters, not bytes (2026-10-17): 700 bullets are 3,500 characters and, with each "•" three bytes, 4,900 bytes.
# Under the hook's locale `wc -m` counted the bytes and refused notes App Store Connect had accepted.
RN_BULLETS="$(printf 'This release is about one thing, said plainly.\n\n\nONE SECTION IN CAPS\n'; for _ in $(seq 1 700); do printf '\n• A\n'; done)"
new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata/en-US/release_notes.txt" "$RN_BULLETS"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9"
check pass "REGRESSION: release notes under 4,000 characters pass though their bullets make them over 4,000 bytes"

new_index
stage "OpenIntelligence/Services/Storage/Synthetic.swift" "// changed"
stage "CHANGELOG.md" "$CL_GOOD"
check fail "storage change requires the Atlas, which the router alone does not cover" "Docs/OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md"

new_index
stage "OpenIntelligence/Services/AIPlatform/Synthetic.swift" "// changed"
stage "CHANGELOG.md" "$CL_GOOD"
check fail "AIPlatform change requires the privacy and routing doc" "Docs/PRIVACY_AND_ROUTING.md"

new_index
stage "OpenIntelligence/Features/Chat/Synthetic.swift" "// changed"
stage "CHANGELOG.md" "$CL_GOOD"
check pass "a Features change needs the changelog, and only advises WHATS_NEW" "WHATS_NEW.md"

new_index
stage "OpenIntelligence/Services/RAG/Retrieval/Synthetic.swift" "// changed"
stage_real "Docs/RETRIEVAL_PIPELINE.md"
stage "CHANGELOG.md" "$CL_UNRELEASED"
check fail "entries under [Unreleased] above an open heading are rejected" "[Unreleased] holds"

new_index
stage "OpenIntelligence/Services/RAG/Retrieval/Synthetic.swift" "// changed"
stage_real "Docs/RETRIEVAL_PIPELINE.md"
stage "CHANGELOG.md" "$CL_UNTAGGED"
check fail "a changelog bullet with no architecture tag is rejected" "no architecture tag"

new_index
git update-index --force-remove "OpenIntelligence/Services/RAG/Retrieval/HybridSearchService.swift"
check pass "a commit that only deletes source needs no documentation"


# Both inputs below outgrow a pipe buffer (64 KB on macOS). Under `set -o pipefail`,
# `printf "$big" | grep -q` fails when grep exits at its first match and printf dies of SIGPIPE, so
# a history that did carry the heading read as missing. Found 2026-09-23, when the metadata history
# reached 69,551 bytes and a correct store-copy commit was refused.
FILLER="$(head -c 90000 /dev/zero | tr '\0' 'x' | fold -w 100)"

new_index
stage "Docs/SHIPPED_VERSION.json" '{"app_store":"9.8","preparing":"9.9"}'
stage "fastlane/metadata/en-US/release_notes.txt" "$RN_GOOD"
stage "Docs/Release/APP_STORE_METADATA_HISTORY.md" "### 9.9
$FILLER"
check pass "REGRESSION: a history larger than a pipe buffer still counts its heading"

new_index
stage "OpenIntelligence/Services/RAG/Retrieval/Synthetic.swift" "// changed"
stage_real "Docs/RETRIEVAL_PIPELINE.md"
stage "CHANGELOG.md" "${CL_GOOD}
$(printf '%s\n' "$FILLER" | sed 's/^/- **[General]** /')"
check pass "REGRESSION: a tagged changelog addition larger than a pipe buffer passes"

# The purpose block (2026-11-09): a hand-edited copy is refused, the synced set passes.
new_index
stage_real "Docs/ai/PURPOSE.md"
stage_real "CLAUDE.md"
stage_real ".agents/rules/02-purpose.md"
stage "AGENTS.md" "$(sed 's/Commercial use only/Commercial use mostly/' AGENTS.md)"
check fail "a hand-edited copy of the purpose block is refused" "differs from Docs/ai/PURPOSE.md in: AGENTS.md"

new_index
stage_real "Docs/ai/PURPOSE.md"
stage_real "CLAUDE.md"
stage_real "AGENTS.md"
stage_real ".agents/rules/02-purpose.md"
stage "CHANGELOG.md" "$CL_GOOD"
check pass "the purpose block copied by sync_purpose.py passes"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
