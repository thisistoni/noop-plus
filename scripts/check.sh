#!/bin/bash
# Everything that has to pass before code work here counts as done.
set -uo pipefail
cd "$(dirname "$0")/.."
logs=$(mktemp -d "${TMPDIR:-/tmp}/check.XXXXXX")
trap 'rm -rf "$logs"' EXIT
failed=0

# step NAME COMMAND...: run one check and show its output only when it fails.
step() {
  local name="$1" start=$SECONDS
  shift
  if "$@" >"$logs/$name" 2>&1; then
    echo "ok    $name ($((SECONDS - start))s)"
  else
    echo "FAIL  $name ($((SECONDS - start))s)"
    grep "error:" "$logs/$name" | sort -u | head -20
    tail -15 "$logs/$name"
    return 1
  fi
}

server() ( cd server && npm test )
step server server || failed=1

# These came with the engine and read files that only the original Noop repository has:
# its folder layout, a spreadsheet template and the fixtures it shares with Android.
missing='QuietMotionCoverageTests|testTheShippedTemplate|testSwiftTestReadsTheSameCommittedFile|testSwiftProjectorAssertsTheSharedAndroidFixture'

# The packages in project.yml. One after another in one build folder, to spare memory and disk.
for package in OuraProtocol PolarProtocol WhoopProtocol WhoopStore StrandDesign StrandImport StrandAnalytics; do
  step "$package" swift test --package-path "Engine/Packages/$package" \
    --scratch-path DerivedData/Packages --jobs 4 --parallel --num-workers 4 --skip "$missing" || failed=1
done

step app scripts/build.sh || failed=1
exit $failed
