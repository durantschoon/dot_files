#!/usr/bin/env sh
# tests/zefr/dispatch-smoke.sh -- bin/zefr, bin/check-zefr and the Termux stubs.
#
#   ./tests/zefr/dispatch-smoke.sh        (make check-zefr-tests)
#
#   1  no zefr: `zefr where home` exits 1; running a command prints the clone
#      hint and exits 69
#   2  `zefr link`: writes ZEFR_HOME= into the config file; the environment
#      beats the config; a stale ZEFR_HOME falls through to a search
#   3  the config file is read, not executed; a ~ value is refused
#   4  repos: ZEFR_REPOS_DIR, a search two levels down, repo.NAME= in config
#   5  XDG: XDG_STATE_HOME / XDG_DATA_HOME / XDG_CONFIG_HOME and per-store
#      overrides; `where --all` names the source of each value
#   6  dispatch: bin/zefr-X, bin/X, termux/X; unknown command exits 127;
#      arguments pass through
#   7  bin/termux-setup forwards to the zefr copy when one is found and says
#      how to get one (exit 69) when not; `zefr termux-tailscale` reaches the
#      checkout's copy
#   8  bin/check-zefr: matching lock, mismatch warns (exit 0), no zefr SKIPs
#
# Containment: a scratch HOME and XDG_*; nothing outside the mktemp tree.
REPO=$(cd "$(dirname "$0")/../.." && pwd -P)
T=$(mktemp -d "${TMPDIR:-/tmp}/zefr-dispatch.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P)    # macOS: /tmp is /private/tmp, and `zefr link' stores the real path
trap 'command rm -rf "$T"' EXIT
Z="$REPO/bin/zefr"
fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
# run: a clean environment around HOME=$T/home.
run() { env -i PATH="$PATH" HOME="$T/home" "$@"; }
mkdir -p "$T/home"

# 1. nothing here
run sh "$Z" where home >/dev/null 2>&1; rc=$?
[ $rc -eq 1 ] && ok "1 no zefr: where home exits 1" || bad "1 where home rc=$rc"
out=$(run sh "$Z" anything 2>&1); rc=$?
[ $rc -eq 69 ] && printf '%s' "$out" | grep -q 'clone zefr: mr-clone zefr' \
  && ok "1 no zefr: the clone hint, exit 69" || bad "1 hint/rc=$rc: $out"

# A fake zefr checkout.
CO=$T/repos/area/zefr
mkdir -p "$CO/.git" "$CO/bin" "$CO/termux"
printf '#!/bin/sh\necho "hello from zefr-hello: $*"\n' > "$CO/bin/zefr-hello"
printf '#!/bin/sh\necho "plain bin: $*"\n' > "$CO/bin/plain"
printf '#!/bin/sh\necho "termux foo: $*"\n' > "$CO/termux/foo"
printf '#!/bin/sh\necho "FORWARDED termux-setup: DOTFILES_DIR=$DOTFILES_DIR $*"\n' > "$CO/termux/termux-setup"
printf '#!/bin/sh\necho "FORWARDED termux-tailscale: $*"\n' > "$CO/termux/termux-tailscale"
chmod +x "$CO"/bin/* "$CO"/termux/*

# 2. link, precedence
out=$(run sh "$Z" link "$CO" 2>&1); rc=$?
[ $rc -eq 0 ] && grep -q "^ZEFR_HOME=$CO\$" "$T/home/.config/zefr/config" \
  && ok "2 link writes ZEFR_HOME= into the config" || bad "2 link rc=$rc: $out"
[ "$(run sh "$Z" where home)" = "$CO" ] && ok "2 where home reads the config" || bad "2 where home"
mkdir -p "$T/other"
[ "$(run env ZEFR_HOME="$T/other" sh "$Z" where home)" = "$T/other" ] \
  && ok "2 the environment beats the config" || bad "2 env precedence"
[ "$(run env ZEFR_HOME="$T/gone" ZEFR_REPOS_DIR="$T/repos" sh "$Z" where home)" = "$CO" ] \
  && ok "2 a stale ZEFR_HOME falls through to the search" || bad "2 stale fallthrough"

# 3. config is data
cat > "$T/home/.config/zefr/config" <<CFG
ZEFR_HOME=$CO
ZEFR_STACK_DIR=~/oops
ZEFR_REPORT_DIR=\$HOME/reports
ZEFR_RECORDS_DIR=\$(touch $T/EXECUTED)
CFG
run sh "$Z" where --all >/dev/null 2>"$T/err"
[ ! -e "$T/EXECUTED" ] && ok "3 command substitution in config is never executed" || bad "3 config was executed"
grep -q 'starts with ~' "$T/err" && ok "3 a ~ value is refused with a message" || bad "3 no ~ message: $(cat "$T/err")"
[ "$(run sh "$Z" where reports)" = "$T/home/reports" ] && ok "3 \$HOME/ in config expands" || bad "3 HOME expansion"

# 4. repos
[ "$(run env ZEFR_REPOS_DIR="$T/repos" sh "$Z" where repo zefr)" = "$CO" ] \
  && ok "4 search two levels down finds repos/area/zefr" || bad "4 search"
run env ZEFR_REPOS_DIR="$T/repos" sh "$Z" where repo nothing-here >/dev/null 2>&1
[ $? -eq 1 ] && ok "4 an unknown repo exits 1" || bad "4 unknown repo"
mkdir -p "$T/elsewhere/proj/.git"
printf 'repo.proj=%s\n' "$T/elsewhere/proj" > "$T/home/.config/zefr/config"
[ "$(run sh "$Z" where repo proj)" = "$T/elsewhere/proj" ] \
  && ok "4 repo.NAME= in config wins" || bad "4 repo.NAME"

# 5. XDG and sources
command rm -f "$T/home/.config/zefr/config"
[ "$(run env XDG_STATE_HOME="$T/xs" sh "$Z" where state)" = "$T/xs/zefr" ] && ok "5 XDG_STATE_HOME" || bad "5 xdg state"
[ "$(run env XDG_DATA_HOME="$T/xd" sh "$Z" where stack)" = "$T/xd/zefr/problem-stack" ] && ok "5 stack follows XDG_DATA_HOME" || bad "5 stack"
[ "$(run env ZEFR_STACK_DIR="$T/stack" XDG_DATA_HOME="$T/xd" sh "$Z" where stack)" = "$T/stack" ] && ok "5 ZEFR_STACK_DIR overrides" || bad "5 stack override"
[ "$(run env XDG_CONFIG_HOME="$T/xc" sh "$Z" where config)" = "$T/xc/zefr" ] && ok "5 XDG_CONFIG_HOME" || bad "5 xdg config"
all=$(run env ZEFR_STATE_DIR="$T/st" sh "$Z" where --all)
printf '%s' "$all" | grep -q 'ZEFR_STATE_DIR .*(env)' && printf '%s' "$all" | grep -q 'ZEFR_DATA_DIR .*(default)' \
  && ok "5 where --all names the source" || bad "5 --all: $all"

# 6. dispatch
printf 'ZEFR_HOME=%s\n' "$CO" > "$T/home/.config/zefr/config"
[ "$(run sh "$Z" hello a "b c")" = "hello from zefr-hello: a b c" ] && ok "6 bin/zefr-X with arguments" || bad "6 zefr-X"
[ "$(run sh "$Z" plain 1)" = "plain bin: 1" ] && ok "6 bin/X" || bad "6 bin/X"
[ "$(run sh "$Z" foo 2)" = "termux foo: 2" ] && ok "6 termux/X" || bad "6 termux/X"
run sh "$Z" no-such >/dev/null 2>&1; [ $? -eq 127 ] && ok "6 unknown command exits 127" || bad "6 unknown"

# 7. bin/termux-setup is the way in: it forwards to the zefr copy when a
# checkout is found, and otherwise says how to get one (exit 69).
mkdir -p "$T/df/bin"
cp "$Z" "$REPO/bin/termux-setup" "$T/df/bin/"
out=$(run sh "$T/df/bin/termux-setup" --flag 2>&1)
case $out in "FORWARDED termux-setup: DOTFILES_DIR=$T/df --flag") ok "7 termux-setup forwards, DOTFILES_DIR = its own checkout" ;; *) bad "7 termux-setup: $out" ;; esac
command rm -f "$T/home/.config/zefr/config"
out=$(run env ZEFR_REPOS_DIR="$T/nowhere" sh "$T/df/bin/termux-setup" 2>&1); rc=$?
printf '%s' "$out" | grep -q 'mr-clone zefr' && [ $rc -eq 69 ] \
  && ok "7 with no zefr: how to get it, exit 69" || bad "7 no-zefr rc=$rc: $out"
# bin/zefr runs termux-tailscale from the checkout, arguments through.
printf 'ZEFR_HOME=%s\n' "$CO" > "$T/home/.config/zefr/config"
out=$(run sh "$Z" termux-tailscale check 2>&1)
[ "$out" = "FORWARDED termux-tailscale: check" ] && ok "7 zefr termux-tailscale reaches the checkout's copy" || bad "7 termux-tailscale: $out"
command rm -f "$T/home/.config/zefr/config"

# 8. check-zefr
git -C "$CO" init -q . 2>/dev/null
git -C "$CO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m one 2>/dev/null
c1=$(git -C "$CO" rev-parse HEAD)
git -C "$CO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m two 2>/dev/null
c2=$(git -C "$CO" rev-parse HEAD)
printf 'ZEFR_HOME=%s\n' "$CO" > "$T/home/.config/zefr/config"
mkdir -p "$T/c/bin"; cp "$Z" "$REPO/bin/check-zefr" "$T/c/bin/"
printf 'commit=%s\ndate=x\ntested-on=testbox\n' "$c2" > "$T/c/zefr.lock"
out=$(run sh "$T/c/bin/check-zefr"); case $out in *"ok -- zefr at"*) ok "8 matching lock: ok" ;; *) bad "8 match: $out" ;; esac
printf 'commit=%s\ndate=x\ntested-on=testbox\n' "$c1" > "$T/c/zefr.lock"
out=$(run sh "$T/c/bin/check-zefr"); rc=$?
case $out in *"ahead of the lock"*) [ $rc -eq 0 ] && ok "8 zefr ahead of the lock: a note, exit 0" || bad "8 ahead rc" ;; *) bad "8 ahead: $out" ;; esac
printf 'commit=%s\ndate=x\ntested-on=testbox\n' "0000000000000000000000000000000000000000" > "$T/c/zefr.lock"
out=$(run sh "$T/c/bin/check-zefr"); rc=$?
case $out in *"warning: zefr is at"*"tested on testbox"*) [ $rc -eq 0 ] && ok "8 a commit that is not an ancestor: a warning, exit 0" || bad "8 warn rc" ;; *) bad "8 warn: $out" ;; esac
command rm -f "$T/home/.config/zefr/config"
out=$(run env ZEFR_REPOS_DIR="$T/nowhere" sh "$T/c/bin/check-zefr"); rc=$?
case $out in *SKIP*) [ $rc -eq 0 ] && ok "8 no zefr: SKIP, exit 0" || bad "8 skip rc" ;; *) bad "8 skip: $out" ;; esac

# 9. zefr set, the queue and autosave settings, and the owner's config script
command rm -f "$T/home/.config/zefr/config"
out=$(run sh "$Z" set ZEFR_STACK_DIR='$HOME/s/stack' 2>&1); rc=$?
[ $rc -eq 0 ] && [ "$(run sh "$Z" where stack)" = "$T/home/s/stack" ] && ok "9 set writes a setting that where reads (\$HOME/ expands)" || bad "9 set rc=$rc: $out"
run sh "$Z" set ZEFR_STACK_DIR="$T/other/stack" >/dev/null 2>&1
[ "$(grep -c '^ZEFR_STACK_DIR=' "$T/home/.config/zefr/config")" = 1 ] && [ "$(run sh "$Z" where stack)" = "$T/other/stack" ] && ok "9 set replaces the same key, never duplicates it" || bad "9 set replace"
for bad_kv in 'ZEFR_STACK_DIR=relative/path' 'ZEFR_STACK_DIR=~/x' 'ZEFR_CONFIG_DIR=/x' 'PATH=/x' 'noequals'; do
    run sh "$Z" set "$bad_kv" >/dev/null 2>&1; [ $? -eq 64 ] && ok "9 set refuses $bad_kv" || bad "9 set accepted $bad_kv"
done
[ "$(run sh "$Z" where queue)" = "$T/home/.local/state/zefr/queue" ] && ok "9 queue defaults under the state dir" || bad "9 queue default"
[ "$(run sh "$Z" where notices)" = "$T/home/.local/state/zefr/prob-notices" ] && ok "9 notices default under the state dir" || bad "9 notices default"
run sh "$Z" where autosave >/dev/null 2>&1; [ $? -eq 1 ] && ok "9 autosave is unset until configured" || bad "9 autosave default"
run sh "$Z" set ZEFR_AUTOSAVE_CMD="$T/auto.sh" >/dev/null 2>&1
[ "$(run sh "$Z" where autosave)" = "$T/auto.sh" ] && ok "9 autosave reads back" || bad "9 autosave"
# the owner config: whichever central repo exists, and the records directory
command rm -f "$T/home/.config/zefr/config"
mkdir -p "$T/home/Repos/ds/media-announce/.git" "$T/home/Repos/ds/media-announce/scripts"
: > "$T/home/Repos/ds/media-announce/scripts/autosave.sh"
mkdir -p "$T/oc/bin"; cp "$Z" "$REPO/bin/zefr-owner-config" "$T/oc/bin/"
out=$(run sh "$T/oc/bin/zefr-owner-config" --show)
case $out in *'ZEFR_STACK_DIR=$HOME/Repos/ds/media-announce/docs/problem-stack'*'ZEFR_AUTOSAVE_CMD=$HOME/Repos/ds/media-announce/scripts/autosave.sh'*'ZEFR_RECORDS_DIR=$HOME/Repos/AGENTS/push-recovery'*) ok "9 owner config finds media-announce and the old autosave name" ;; *) bad "9 owner --show: $out" ;; esac
[ ! -e "$T/home/.config/zefr/config" ] && ok "9 --show writes nothing" || bad "9 --show wrote"
run sh "$T/oc/bin/zefr-owner-config" >/dev/null 2>&1
[ "$(run sh "$Z" where stack)" = "$T/home/Repos/ds/media-announce/docs/problem-stack" ] && [ "$(run sh "$Z" where records)" = "$T/home/Repos/AGENTS/push-recovery" ] \
  && ok "9 owner config writes, and where reads it back" || bad "9 owner write"
run sh "$T/oc/bin/zefr-owner-config" >/dev/null 2>&1
[ "$(grep -c '^ZEFR_STACK_DIR=' "$T/home/.config/zefr/config")" = 1 ] && ok "9 owner config is idempotent" || bad "9 owner idempotence"

exit $fail
