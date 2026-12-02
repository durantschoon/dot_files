#!/bin/sh
# Smoke test for bin/agent-repo-rename.
#
# Runs against a fixture registry and fixture checkouts inside a mktemp -d, with
# the live-session lookup replaced through the script's test hook.  Nothing
# outside the temp dir is read or written, and no tmux session is touched.

repo=$(cd "$(dirname "$0")/../.." && pwd)
script=$repo/bin/agent-repo-rename
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fail=0
pass=0

reg=$tmp/reg
mkdir -p "$reg" "$tmp/ds/newrepo" "$tmp/ds/oldrepo"

# conf <task> <root>: one registry entry in the shape agent-run writes.
conf() {
    cat > "$reg/local.job.oldrepo.$1.conf" <<CONF
engine=claude
task=$1
name=oldrepo-$1
root=$2
relaunch=[ -e '$reg/local.job.oldrepo.$1.ended' ] && exit 0; tmux has-session -t '=oldrepo-$1' || tmux new-session -d -s 'oldrepo-$1' -c '$2' '-e' 'JOB_REPO=oldrepo'
CONF
}
conf quiet "$tmp/ds/oldrepo"
conf busy  "$tmp/ds/oldrepo"
conf stray "$tmp/elsewhere/oldrepo-x"
conf dup   "$tmp/ds/oldrepo"
: > "$reg/local.job.oldrepo.quiet.ended"
: > "$reg/local.job.newrepo.dup.conf"
before=$(cd "$reg" && ls -a | tr '\n' ' ')

run() {  # run <args...>; sets out and rc
    out=$(AGENT_REPO_RENAME_LIVE="oldrepo-busy" "$script" --registry "$reg" "$@" 2>&1 </dev/null)
    rc=$?
}
check() {  # check <name> <pattern>
    if printf '%s\n' "$out" | grep -Eq -- "$2"; then pass=$((pass + 1)); printf 'ok   %s\n' "$1"
    else fail=$((fail + 1)); printf 'FAIL %s\n     want /%s/ in:\n%s\n' "$1" "$2" "$out"; fi
}
is() {  # is <name> <test args...>
    name=$1; shift
    if test "$@"; then pass=$((pass + 1)); printf 'ok   %s\n' "$name"; else fail=$((fail + 1)); printf 'FAIL %s\n' "$name"; fi
}

run oldrepo newrepo
check "dry run says so"                      "DRY RUN"
check "dry run shows the new root"           "\+root=$tmp/ds/newrepo"
check "dry run shows the new session name"   "\+name=newrepo-quiet"
check "a live session is skipped"            "tmux session oldrepo-busy is live"
check "a root not ending in OLD is refused"  "does not end in oldrepo"
check "an existing target is not overwritten" "newrepo.dup.conf already exists"
is    "dry run changed nothing"              "$(cd "$reg" && ls -a | tr '\n' ' ')" = "$before"
is    "dry run exits nonzero when it refused" "$rc" -eq 1

run oldrepo newrepo --apply
is    "apply writes the new conf"            -f "$reg/local.job.newrepo.quiet.conf"
check "apply rewrote label, root, session and repo" "applied: 1 renamed, 1 skipped \(live\), 2 refused"
is    "the new conf has no old checkout"     "$(grep -c "$tmp/ds/oldrepo" "$reg/local.job.newrepo.quiet.conf")" -eq 0
is    "the new conf names the new session"   "$(grep -c "newrepo-quiet" "$reg/local.job.newrepo.quiet.conf")" -ge 2
is    "the .ended marker moved"              -f "$reg/local.job.newrepo.quiet.ended" -a ! -e "$reg/local.job.oldrepo.quiet.ended"
is    "the old conf is backed up, not deleted" "$(ls "$reg"/.rename-backup-*/local.job.oldrepo.quiet.conf 2>/dev/null | wc -l | tr -d ' ')" -eq 1
is    "the live job's conf is untouched"     -f "$reg/local.job.oldrepo.busy.conf"

run oldrepo newrepo --include-live
check "--include-live renames the live one"  "write local.job.newrepo.busy.conf"

run oldrepo newrepo --new-root "$tmp/missing"
check "a missing new checkout is refused"    "does not exist"

printf 'agent-repo-rename smoke: %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
