#!/usr/bin/env bash
# tests/zefr-hooks/hooks-smoke.sh -- the owner's zefr hooks (zefr-hooks/): the
# autosave, the loose-end writer, the tick's queue drain, and the timer
# retirement. A scratch HOME with a fake central repo and stub scripts; a stub
# launchctl; nothing outside the mktemp tree.
set -euo pipefail
here=$(cd "$(dirname "$0")/../.." && pwd -P)
H=$here/zefr-hooks
scratch=$(mktemp -d); scratch=$(cd "$scratch" && pwd -P)
trap 'rm -rf "$scratch"' EXIT
export HOME=$scratch
fail() { echo "FAIL: $*" >&2; exit 1; }
ok()   { echo "ok   $*"; }

central=$HOME/Repos/ds/media-announce
mkdir -p "$central/.git" "$central/scripts" "$scratch/bin" "$scratch/state" "$HOME/Library/LaunchAgents"
export PATH="$scratch/bin:$PATH" HOMEBASE_STATE=$scratch/state
printf '#!/bin/sh\necho "launchctl $*" >> "%s/launchctl.log"\n' "$scratch" > "$scratch/bin/launchctl"; chmod +x "$scratch/bin/launchctl"
cat >"$central/scripts/priorities_server.py" <<'PY'
import os, sys
assert sys.argv[1:] == ["--drain"], sys.argv
print(os.environ["STUB_OUTPUT"])
sys.exit(int(os.environ.get("STUB_STATUS", "0")))
PY

# tick.d/20-loose-ends-drain: what the old homebase drain logged, now the hook's output
drain="$H/tick.d/20-loose-ends-drain"
out=$(STUB_OUTPUT="applied 2, rejected 0" "$drain") || fail "good drain failed"
[ "$out" = "drain: applied 2, rejected 0" ] && ok "a drain that applied something says so" || fail "applied drain: $out"
out=$(STUB_OUTPUT="applied 1, rejected 0
commit failed: no signature" "$drain") || fail "drain with a warning failed"
[ "$out" = "drain: applied 1, rejected 0 commit failed: no signature" ] && ok "a warning after applying is passed on" || fail "warning: $out"
out=$(STUB_OUTPUT="applied 0, rejected 0
rejected pile: 3 file(s)" "$drain") || fail "empty drain failed"
[ -z "$out" ] && ok "an empty queue prints nothing" || fail "empty queue said: $out"
if out=$(STUB_OUTPUT="busy: locked" STUB_STATUS=1 "$drain"); then fail "a failed drain must fail"; fi
[ "$out" = "drain: FAILED: busy: locked" ] && ok "a failed drain says FAILED and exits 1" || fail "failed: $out"
mv "$central/scripts/priorities_server.py" "$scratch/applier.bak"
out=$("$drain") || fail "a missing applier must not fail"
case $out in *"missing; skipped") ok "a missing applier is skipped" ;; *) fail "missing: $out" ;; esac
mv "$scratch/applier.bak" "$central/scripts/priorities_server.py"

# loose-end: JSON on stdin becomes a queue file, then one drain
q=$central/logs/loose-ends-queue
out=$(STUB_OUTPUT="applied 1, rejected 0" "$H/loose-end" <<<'{"op": "upsert_by_prefix", "writer": "push-recovery", "prefix": "P", "text": "T"}') || fail "loose-end failed"
f=$(ls "$q"/*push-recovery-1.json) || fail "no queue file for the writer"
grep -q '"op": "upsert_by_prefix"' "$f" && ok "loose-end writes the operation into the queue, named for its writer" || fail "queue content"
case $out in "enqueued and drained (applied 1, rejected 0)") ok "loose-end reports the drain" ;; *) fail "loose-end said: $out" ;; esac
if ls "$q"/*.tmp >/dev/null 2>&1; then fail "a .tmp file was left behind"; fi
if STUB_OUTPUT=x STUB_STATUS=1 "$H/loose-end" <<<'{"op": "x"}' 2>/dev/null; then fail "a failed drain must fail loose-end"; fi
ok "a failing drain fails loose-end (the file stays queued)"
rm -rf "$central"
if "$H/loose-end" <<<'{"op": "x"}' 2>/dev/null; then fail "no central repo must fail"; fi
ok "no central repo: loose-end exits non-zero"
out=$("$drain") && [ -z "$out" ] && ok "no central repo: the drain is silent" || fail "drain without central: $out"
git init -q "$central"; mkdir -p "$central/scripts"

# autosave
out=$("$H/autosave") || fail "autosave without a script failed"
case $out in *"missing; skipped") ok "autosave: no script, skipped" ;; *) fail "autosave: $out" ;; esac
printf '#!/bin/sh\necho "ran as $AUTOSAVE_HOST"\n' > "$central/scripts/autosave.sh"
out=$("$H/autosave") || fail "autosave failed"
case $out in *"not enabled"*) ok "autosave: not enabled until the central repo allows a remote" ;; *) fail "enabled: $out" ;; esac
git -C "$central" config autosave.allowedRemote origin
out=$(HOMEBASE_NAME=minius "$H/autosave") || fail "autosave failed"
[ "$out" = "ran as minius" ] && ok "autosave: runs the (old-named) script as the homebase's name" || fail "autosave: $out"
printf '#!/bin/sh\nexit 4\n' > "$central/scripts/autosave.sh"
if "$H/autosave" 2>/dev/null; then fail "a failing autosave must fail"; fi
ok "autosave: a failing script fails the hook"

# on.d / off.d / status.d retire or mention the script's own LaunchAgent
plist=$HOME/Library/LaunchAgents/com.durantschoon.autosave.media-announce.plist
: > "$plist"
if [ "$(uname -s)" = Darwin ]; then
    out=$("$H/status.d/10-autosave-timer")
    case $out in *"still installed on its own"*) ok "status.d mentions a stray autosave timer" ;; *) fail "status.d: $out" ;; esac
    "$H/on.d/10-retire-autosave-timer" >/dev/null
    if [ ! -e "$plist" ] && grep -q bootout "$scratch/launchctl.log"; then ok "on.d retires the stray timer"; else fail "on.d did not retire it"; fi
    : > "$plist"; "$H/off.d/10-retire-autosave-timer" >/dev/null
    [ ! -e "$plist" ] && ok "off.d removes it too" || fail "off.d did not remove it"
else
    ok "(timer hooks are macOS-only; skipped here)"
fi
echo "zefr-hooks: ok"
