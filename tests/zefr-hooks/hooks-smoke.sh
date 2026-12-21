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

# tick.d/20-loose-ends-drain, the sync: a real central repo with a bare origin
# and a second clone standing in for another machine.  herdr is a stub.
printf '#!/bin/sh\necho "herdr $*" >> "%s/herdr.log"\n' "$scratch" > "$scratch/bin/herdr"; chmod +x "$scratch/bin/herdr"
git_q() { git -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false "$@"; }
real=$scratch/realhome; other=$scratch/other; origin=$scratch/origin.git
mkdir -p "$real/Repos/ds"
git init -q --bare -b main "$origin"
git_q clone -q "$origin" "$real/Repos/ds/central-command" 2>/dev/null
cc=$real/Repos/ds/central-command
mkdir -p "$cc/scripts"; cp "$central/scripts/priorities_server.py" "$cc/scripts/"
git_q -C "$cc" checkout -q -b main 2>/dev/null || true
echo a > "$cc/f"; git_q -C "$cc" add f; git_q -C "$cc" commit -q -m a; git_q -C "$cc" push -q -u origin main
git_q clone -q "$origin" "$other"
tick() { HOME=$real STUB_OUTPUT="applied 0, rejected 0" "$drain"; }
out=$(tick) || fail "level tick failed"
[ -z "$out" ] && ok "sync: a level main says nothing" || fail "level said: $out"
echo b >> "$other/f"; git_q -C "$other" commit -qam b; git_q -C "$other" push -q
out=$(tick) || fail "behind tick failed"
[ "$out" = "central: fast-forwarded main by 1" ] && ok "sync: main only behind is fast-forwarded" || fail "behind said: $out"
echo c >> "$cc/f"; git_q -C "$cc" commit -qam c
out=$(tick) || fail "ahead tick failed"
[ "$out" = "central: pushed 1 commit(s)" ] && [ "$(git -C "$origin" rev-parse main)" = "$(git -C "$cc" rev-parse HEAD)" ] \
    && ok "sync: main only ahead is pushed" || fail "ahead said: $out"
git_q -C "$other" pull -q --ff-only
echo d >> "$other/f"; git_q -C "$other" commit -qam d; git_q -C "$other" push -q
echo e >> "$cc/g"; git_q -C "$cc" add g; git_q -C "$cc" commit -qm e
before=$(git -C "$cc" rev-parse HEAD)
out=$(tick) || fail "diverged tick failed"
case $out in "central: DIVERGED main is 1 ahead and 1 behind origin"*) ok "sync: a diverged main is reported" ;; *) fail "diverged said: $out" ;; esac
[ "$(git -C "$cc" rev-parse HEAD)" = "$before" ] && [ ! -d "$cc/.git/rebase-merge" ] \
    && ok "sync: ... and left alone (no rebase, no merge)" || fail "diverged main was changed"
grep -q 'notification show central-command needs a hand' "$scratch/herdr.log" && ok "sync: ... with a Herdr notification" || fail "no notification"
echo f >> "$cc/g"; git_q -C "$cc" commit -qam f
out=$(tick) || fail "second diverged tick failed"
[ -z "$out" ] && [ "$(grep -c 'notification show' "$scratch/herdr.log")" = 1 ] \
    && ok "sync: the same state is not reported twice, even as the count grows" || fail "repeated: $out"
git_q -C "$cc" pull -q --rebase=false --no-edit 2>/dev/null
out=$(tick) || fail "after-merge tick failed"
[ "$out" = "central: pushed 3 commit(s)" ] && ok "sync: once merged by hand, the next tick pushes" || fail "after merge: $out"
[ ! -e "$HOMEBASE_STATE/central-sync.last" ] && ok "sync: ... and forgets the reported state" || fail "state kept"
echo h >> "$other/f"; git_q -C "$other" pull -q --no-rebase --no-edit; git_q -C "$other" commit -qam h; git_q -C "$other" push -q
echo i >> "$cc/f"; git_q -C "$cc" commit -qam i
git_q -C "$cc" fetch -q; git_q -C "$cc" rebase -q '@{upstream}' >/dev/null 2>&1 || true
[ -d "$cc/.git/rebase-merge" ] || fail "test setup: the rebase did not stop"
out=$(tick) || fail "mid-rebase tick failed"
case $out in "central: STUCK mid-rebase since "*) ok "sync: a checkout stopped mid-rebase is reported" ;; *) fail "mid-rebase said: $out" ;; esac
git_q -C "$cc" rebase --abort
out=$(HOME=$real HOMEBASE_CENTRAL_SYNC=0 STUB_OUTPUT="applied 0, rejected 0" "$drain")
[ -z "$out" ] && ok "sync: HOMEBASE_CENTRAL_SYNC=0 turns it off" || fail "off said: $out"
git_q -C "$cc" checkout -q -b side
out=$(tick); [ -z "$out" ] && ok "sync: a checkout not on main is left alone" || fail "side said: $out"
rm -f "$scratch/bin/herdr"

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
