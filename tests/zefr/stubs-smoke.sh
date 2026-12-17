#!/usr/bin/env sh
# tests/zefr/stubs-smoke.sh -- the forwarding stubs in bin/ for scripts that moved to zefr.
#
#   ./tests/zefr/stubs-smoke.sh        (make check-zefr-tests)
#
# For each stubbed script: with a zefr checkout it runs the checkout's copy with
# the caller's arguments; with none it says how to get zefr and exits 69. For
# shared-dirs it also hands over machines.toml's location. Scratch HOME; nothing
# outside the mktemp tree.
REPO=$(cd "$(dirname "$0")/../.." && pwd -P)
T=$(mktemp -d "${TMPDIR:-/tmp}/zefr-stubs.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P)
trap 'command rm -rf "$T"' EXIT
fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
STUBS="git-worktree-prune-safe mr-deregister pushahead-private launchd-login-ls shared-dirs mr-register-worktree mr-worktree-add mr-hygiene tmux-hygiene push-recovery agent-repo-rename agent-resume prep-overnight priority_roll.py git-safe-to-delete"

mkdir -p "$T/df/bin" "$T/home" "$T/zefr/bin"
cp "$REPO/bin/zefr" "$T/df/bin/"
for s in $STUBS; do
    cp "$REPO/bin/$s" "$T/df/bin/"
    printf '#!/bin/sh\necho "ZEFR-%s: $* [SDF=${SHARED_DIRS_FILE:-}]"\n' "$s" > "$T/zefr/bin/$s"
    chmod +x "$T/zefr/bin/$s"
done
run() { env -i PATH="$PATH" HOME="$T/home" "$@"; }

for s in $STUBS; do
    out=$(run env ZEFR_HOME="$T/zefr" sh "$T/df/bin/$s" -x "two words" 2>&1)
    case $out in "ZEFR-$s: -x two words [SDF="*"]") ok "$s forwards with its arguments" ;; *) bad "$s forward: $out" ;; esac
    out=$(run env ZEFR_REPOS_DIR="$T/nowhere" sh "$T/df/bin/$s" 2>&1); rc=$?
    [ $rc -eq 69 ] && printf '%s' "$out" | grep -q 'mr-clone zefr' && ok "$s with no zefr: the hint, exit 69" || bad "$s no-zefr rc=$rc: $out"
done
out=$(run env ZEFR_HOME="$T/zefr" sh "$T/df/bin/shared-dirs")
case $out in *"[SDF=$T/df/bin/../machines.toml]") ok "shared-dirs hands over machines.toml next to the stub's repo" ;; *) bad "shared-dirs SDF: $out" ;; esac
out=$(run env ZEFR_HOME="$T/zefr" SHARED_DIRS_FILE=/x/y.toml sh "$T/df/bin/shared-dirs")
case $out in *"[SDF=/x/y.toml]") ok "shared-dirs keeps a SHARED_DIRS_FILE already set" ;; *) bad "shared-dirs override: $out" ;; esac
# reached through a symlinked directory, as ~/bin is on a native host
ln -s "$T/df/bin" "$T/binlink"
out=$(run env ZEFR_HOME="$T/zefr" sh "$T/binlink/mr-deregister" a)
[ "$out" = "ZEFR-mr-deregister: a [SDF=]" ] && ok "a stub reached through a symlinked bin/ still finds bin/zefr" || bad "symlink: $out"
exit $fail
