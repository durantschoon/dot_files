#!/usr/bin/env bash
# homebase tick drains the loose-ends queue, and says so only when it matters.
# The tick runs against a scratch state dir and a stub applier.
set -euo pipefail

here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

mkdir -p "$scratch/bin" "$scratch/state" "$scratch/repo/scripts"
cp "$here/bin/homebase" "$scratch/bin/"
# Stand-ins for the tick's other jobs, so nothing real runs.
printf '#!/bin/sh\nexit 0\n' >"$scratch/bin/mr-agents"
cp "$scratch/bin/mr-agents" "$scratch/bin/mr-hygiene"
cp "$scratch/bin/mr-agents" "$scratch/bin/mr"
chmod +x "$scratch/bin/"*
cat >"$scratch/repo/scripts/priorities_server.py" <<'PY'
import os, sys
assert sys.argv[1:] == ["--drain"], sys.argv
print(os.environ["STUB_OUTPUT"])
sys.exit(int(os.environ.get("STUB_STATUS", "0")))
PY
printf 'name=test\nsince=now\n' >"$scratch/state/active"

tick() {
  : >"$scratch/state/tick.log"
  HOME="$scratch" HOMEBASE_STATE="$scratch/state" HOMEBASE_AUTOSAVE_REPO="$scratch/repo" \
    bash "$scratch/bin/homebase" tick
}
fail() { echo "FAIL: $*" >&2; cat "$scratch/state/tick.log" >&2; exit 1; }

STUB_OUTPUT="applied 2, rejected 0" tick || fail "tick failed on a good drain"
grep -q 'drain: applied 2, rejected 0' "$scratch/state/tick.log" || fail "applied drain not logged"

STUB_OUTPUT="applied 1, rejected 0
commit failed: no signature" tick || fail "tick failed on a drain with a warning"
grep -q 'drain: applied 1, rejected 0 commit failed: no signature' "$scratch/state/tick.log" \
  || fail "warning after applying not logged"

STUB_OUTPUT="applied 0, rejected 0
rejected pile: 3 file(s)" tick || fail "tick failed on an empty queue"
if grep -q 'drain:' "$scratch/state/tick.log"; then fail "empty queue should log nothing"; fi

if STUB_OUTPUT="busy: locked" STUB_STATUS=1 tick; then fail "failed drain must fail the tick"; fi
grep -q 'drain: FAILED: busy: locked' "$scratch/state/tick.log" || fail "failure not logged"

rm "$scratch/repo/scripts/priorities_server.py"
tick || fail "missing applier must not fail the tick"
grep -q 'drain: .*missing; skipped' "$scratch/state/tick.log" || fail "missing applier not logged"

echo "homebase drain: ok"
