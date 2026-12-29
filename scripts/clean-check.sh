#!/bin/bash
# Run before merging: every check and the release build, on a fresh copy of the last commit.
# A file that was never committed, or a leftover in DerivedData, can't hide a problem there.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
copy=$(mktemp -d "${TMPDIR:-/tmp}/noop-clean.XXXXXX") && [ -d "$copy" ] || exit 1
trap 'rm -rf "${copy:?}"' EXIT
git clone -q --shared . "$copy/noop" || exit 1
echo "commit $(git -C "$copy/noop" rev-parse HEAD)"
git status --short | sed 's/^/not in it: /'
"$copy/noop/scripts/check.sh" || exit 1
"$copy/noop/scripts/ipa.sh" >"$copy/ipa.log" 2>&1 && echo "ok    ipa" || { echo "FAIL  ipa"; grep "error:" "$copy/ipa.log" | sort -u | head -20; tail -15 "$copy/ipa.log"; exit 1; }
