#!/usr/bin/env bash
# homebase tick runs the agent watchdog only when an agent was opted in, and
# logs what it did.  The tick runs against a scratch state dir and stubs.
set -euo pipefail

here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

registry=$scratch/data/agent-tasks
mkdir -p "$scratch/bin" "$scratch/state" "$scratch/repo/scripts" "$registry"
cp "$here/bin/homebase" "$scratch/bin/"
# Stand-ins for the tick's other steps, so nothing real runs.
printf '#!/bin/sh\nexit 0\n' >"$scratch/bin/mr-agents"
cp "$scratch/bin/mr-agents" "$scratch/bin/mr-hygiene"
cp "$scratch/bin/mr-agents" "$scratch/bin/mr"
# The watchdog stand-in records that it ran, and answers as told.
cat >"$scratch/bin/agent-watchdog" <<'STUB'
#!/bin/sh
echo ran >>"$STUB_CALLS"
[ -z "${STUB_OUTPUT-}" ] || printf '%s\n' "$STUB_OUTPUT"
exit "${STUB_STATUS:-0}"
STUB
chmod +x "$scratch/bin/"*
printf 'name=test\nsince=now\n' >"$scratch/state/active"
export STUB_CALLS=$scratch/calls

tick() {
  : >"$scratch/state/tick.log"; : >"$STUB_CALLS"
  HOME="$scratch" HOMEBASE_STATE="$scratch/state" HOMEBASE_AUTOSAVE_REPO="$scratch/repo" \
    XDG_DATA_HOME="$scratch/data" HOMEBASE_PUSH_PRIVATE=0 bash "$scratch/bin/homebase" tick
}
fail() { echo "FAIL: $*" >&2; cat "$scratch/state/tick.log" >&2; exit 1; }

tick || fail "tick failed with nobody opted in"
[ ! -s "$STUB_CALLS" ] || fail "the watchdog ran with nobody opted in"
if grep -q 'agent-watchdog' "$scratch/state/tick.log"; then fail "nobody opted in should log nothing"; fi

: >"$registry/local.task.repo.name.unattended"
tick || fail "tick failed on a quiet pass"
[ -s "$STUB_CALLS" ] || fail "the watchdog did not run for an opted-in agent"
if grep -q 'agent-watchdog' "$scratch/state/tick.log"; then fail "a pass that did nothing should log nothing"; fi

STUB_OUTPUT='repo-task: session was missing: relaunched (1 of 3)
repo-two: halted (quota), idle 31m: typed "continue" (1 of 5)' tick || fail "tick failed on a pass that acted"
grep -q 'agent-watchdog: repo-task: session was missing: relaunched (1 of 3)' "$scratch/state/tick.log" \
  || fail "the relaunch is not in the log"
grep -q 'agent-watchdog: repo-two: halted (quota), idle 31m: typed "continue" (1 of 5)' "$scratch/state/tick.log" \
  || fail "the nudge is not in the log"

if STUB_OUTPUT="cannot load the task functions" STUB_STATUS=2 tick; then fail "a failed pass must fail the tick"; fi
grep -q 'agent-watchdog: FAILED: cannot load the task functions' "$scratch/state/tick.log" || fail "failure not logged"
grep -q 'mr-agents: ok' "$scratch/state/tick.log" || fail "a failed pass must not stop the census"

rm "$scratch/bin/agent-watchdog"
tick || fail "a missing watchdog must not fail the tick"
grep -q 'agent-watchdog: .*missing; skipped' "$scratch/state/tick.log" || fail "missing watchdog not logged"

echo "homebase watchdog: ok"
