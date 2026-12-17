#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/tasks/zefr-home-smoke.zsh -- ZEFR_HOME is an override with a fallback,
# and agent-repair can move a stored path prefix.
#
#   ./tests/tasks/zefr-home-smoke.zsh        (part of make check-tasks-tests)
#
#   1  _ZEFR_HOME: unset, a checkout with bin/, a missing dir, a dir without bin/
#   2  bin/agent-login-check: a stale ZEFR_HOME falls back to its own checkout
#      (the login gate must never be left unable to load the functions)
#   3  _agent_repair_cmd: no pair = no change; OLD/ -> NEW/ with a pair; a longer
#      name that merely starts with OLD is left alone
#   4  agent-repair --rewrite-path: bad pairs are refused
#
# Containment: -f, a scratch HOME under one mktemp tree the EXIT trap removes;
# nothing here starts tmux, launchd or a container.

emulate -L zsh
setopt no_nomatch
REPO=${0:A:h:h:h}
T=$(mktemp -d "${TMPDIR:-/tmp}/zefr-home.XXXXXX") || exit 1
trap 'command rm -rf "$T"' EXIT
export HOME=$T/home; mkdir -p $HOME
source "${0:A:h}/lib.zsh"

# Load the code the way a shell does: one file at a time, in a child, so each
# case sees its own ZEFR_HOME.
home_of() {  # [ZEFR_HOME value or -]
  local zh=$1
  if [[ $zh == - ]]; then
    env -u ZEFR_HOME HOME=$HOME zsh -f -c "source $REPO/.tasks.zsh 2>/dev/null; print -r -- \$_ZEFR_HOME"
  else
    env ZEFR_HOME=$zh HOME=$HOME zsh -f -c "source $REPO/.tasks.zsh 2>/dev/null; print -r -- \$_ZEFR_HOME"
  fi
}
eq() { [[ $2 == "$3" ]] && ok "$1" || { print -r -- "FAIL $1"; print -r -- "     want: $3"; print -r -- "     got:  $2"; exit 1 } }

# 1. _ZEFR_HOME
eq "1 unset: the directory of .tasks.zsh" "$(home_of -)" "$REPO"
mkdir -p $T/co/bin
eq "1 a checkout with bin/: used" "$(home_of $T/co)" "${T:A}/co"
eq "1 a missing directory: ignored" "$(home_of $T/nope)" "$REPO"
mkdir -p $T/nobin
eq "1 a directory with no bin/: ignored" "$(home_of $T/nobin)" "$REPO"

# 2. the login gate loads from its own checkout when ZEFR_HOME is stale. It
# needs a session to check, so ask for a missing task: it must get as far as
# the checker (exit 64 usage is for a missing argument, 2 for "cannot load").
out=$(ZEFR_HOME=$T/nope "$REPO/bin/agent-login-check" claude no-such-task 2>&1); rc=$?
[[ $out != *"cannot load the "*" functions from"* ]] && ok "2 stale ZEFR_HOME: the functions still load (rc=$rc)" \
  || { print -r -- "FAIL 2 stale ZEFR_HOME broke the login gate: $out"; exit 1 }
out=$("$REPO/bin/agent-login-check" 2>&1); rc=$?
eq "2 no arguments: usage, exit 64" "$rc" 64

# 3. the path-rewrite fragment
run_repair() {  # CMD [PAIR...]
  local cmd=$1; shift
  zsh -f -c '
    source '"$REPO"'/.tasks.zsh 2>/dev/null; source '"$REPO"'/.agent-tasks.zsh 2>/dev/null
    typeset -ga _AGENT_REPAIR_PATHS; _AGENT_REPAIR_PATHS=("${@:2}")
    _agent_repair_cmd L.x claude "$1" 2>/dev/null; print -r -- "$reply[1]"' _ "$cmd" "$@"
}
c="/bin/sh -c '/Users/me/dot_files/bin/agent-login-check claude t || exit 0; /Users/me/dot_files_old/x'"
eq "3 no pair: the command is unchanged apart from exit notes" "$(run_repair "$c" | rg -c '/Users/me/dot_files/bin' )" 1
got=$(run_repair "$c" /Users/me/dot_files=/Users/me/Repos/ds/zefr)
[[ $got == *"/Users/me/Repos/ds/zefr/bin/agent-login-check"* ]] && ok "3 OLD/ becomes NEW/" || { print -r -- "FAIL 3 not rewritten: $got"; exit 1 }
[[ $got == *"/Users/me/dot_files_old/x"* ]] && ok "3 a longer name that only starts with OLD is left alone" || { print -r -- "FAIL 3 over-matched: $got"; exit 1 }

# 4. bad pairs
out=$(zsh -f -c "source $REPO/.tasks.zsh 2>/dev/null; source $REPO/.agent-tasks.zsh 2>/dev/null; agent-repair --rewrite-path relative=also" 2>&1); rc=$?
[[ $rc -eq 64 ]] && ok "4 a relative pair is refused (64)" || { print -r -- "FAIL 4 rc=$rc: $out"; exit 1 }

print -r -- "zefr-home-smoke: $N_OK passed"
