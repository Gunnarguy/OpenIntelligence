#!/bin/zsh
# Records the extraction-fidelity set and the olmOCR-Bench sample once per compute profile on one build (2026-11-11).
# Usage: SIM=<simulator id> scripts/bench_compute_profiles.sh [all|fidelity|olmocr|reverse]
# It erases nothing: for a cold start, make a simulator of your own and pass its id. Until 2026-12-24 it named one
# fixed simulator and erased it on every run.
SIM=${SIM:?set SIM to the id of a simulator you created}
OUT=/private/tmp/oi-bench-profiles; mkdir -p $OUT
XCTESTRUN=$(ls -t /private/tmp/oi-test-build/Build/Products/*.xctestrun | head -1)
xcrun simctl boot $SIM 2>/dev/null
gtimeout 300 xcrun simctl bootstatus $SIM -b > /dev/null 2>&1
run() { # set dir list label profile
  local dir=$1 list=$2 label=$3 profile=$4
  echo "== $label $(date +%H:%M)"
  local extra=""; [ -n "$list" ] && extra="TEST_RUNNER_OI_FIDELITY_LIST=$list"
  env TEST_RUNNER_OI_FIDELITY_DIR=$dir TEST_RUNNER_OI_FIDELITY_LABEL=$label TEST_RUNNER_OI_COMPUTE_PROFILE=$profile $extra \
    gtimeout 5400 xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "id=$SIM" \
    -only-testing:OpenIntelligenceTests/ExtractionFidelityRecorder > $OUT/$label.log 2>&1
  echo "exit $? $(grep -E 'Executed [0-9]+ test' $OUT/$label.log | tail -1)"
}
# Pass 1 in ladder order, pass 2 reversed, so a time difference can be told apart from a warm first run.
PASS=${1:-all}
if [ "$PASS" = all ] || [ "$PASS" = fidelity ]; then
  for p in balanced performance maximum; do run /private/tmp/oi-fidelity/pdfs "" prof-$p $p; done
fi
if [ "$PASS" = all ] || [ "$PASS" = olmocr ]; then
  for p in balanced performance maximum; do run /private/tmp/olmocr-bench/pdfs "/private/tmp/olmocr-bench/run160.txt" prof160-$p $p; done
fi
if [ "$PASS" = all ] || [ "$PASS" = reverse ] || [ "$PASS" = olmocr ]; then
  for p in maximum performance balanced; do run /private/tmp/oi-fidelity/pdfs "" prof-$p-r2 $p; done
fi
xcrun simctl shutdown $SIM
echo done $(date +%H:%M)
