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

# With the owner's zefr hooks linked, the hook does the drain and its lines are logged.
mkdir -p "$scratch/.config/zefr/hooks/tick.d"
hook="$scratch/.config/zefr/hooks/tick.d/20-loose-ends-drain"
printf '#!/bin/sh\necho "drain: from the hook"\necho "central: pushed 1 commit(s) state=$HOMEBASE_STATE"\n' >"$hook"; chmod +x "$hook"
STUB_OUTPUT="applied 5, rejected 0" tick || fail "tick failed with the hook"
grep -q "drain: from the hook central: pushed 1 commit(s) state=$scratch/state" "$scratch/state/tick.log" || fail "hook output not logged"
grep -q 'applied 5' "$scratch/state/tick.log" && fail "the built-in drain ran as well"
printf '#!/bin/sh\necho "drain: FAILED: x"\nexit 1\n' >"$hook"
if STUB_OUTPUT="applied 0, rejected 0" tick; then fail "a failing hook must fail the tick"; fi
grep -q 'drain: FAILED: x' "$scratch/state/tick.log" || fail "failing hook not logged"
chmod -x "$hook"
STUB_OUTPUT="applied 3, rejected 0" tick || fail "tick failed with a non-executable hook"
grep -q 'drain: .*priorities_server.py missing; skipped' "$scratch/state/tick.log" || fail "a non-executable hook must fall back to the built-in drain"

echo "homebase drain: ok"
