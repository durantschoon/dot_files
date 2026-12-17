#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/tasks/engine-wrappers-smoke.zsh -- every engine has the same verbs.
#
#   ./tests/tasks/engine-wrappers-smoke.zsh        (part of make check-tasks-tests)
#
# <engine>-{run,status,relaunch,unattended,herdr,rm,adopt,conversations,help}
# for claude, agy, codex and grok exist, and each forwards to agent-<verb> with
# its engine as the first word and the caller's arguments after it.
#
# Containment: -f, a scratch HOME; agent-<verb> are replaced by recorders, so
# nothing starts tmux, launchd or an agent.

emulate -L zsh
REPO=${0:A:h:h:h}
T=$(mktemp -d "${TMPDIR:-/tmp}/engwrap.XXXXXX") || exit 1
trap 'command rm -rf "$T"' EXIT
export HOME=$T/home; mkdir -p $HOME
source "${0:A:h}/lib.zsh"
source $REPO/.tasks.zsh 2>/dev/null; source $REPO/.agent-tasks.zsh 2>/dev/null

typeset -g CALL
local e v
for v in run status relaunch unattended herdr rm adopt conversations help; do
  eval "agent-$v() { CALL=\"agent-$v \$*\" }"
done
for e in claude agy codex grok; do
  for v in run status relaunch unattended herdr rm adopt conversations help; do
    CALL=""; $e-$v one "two words" 2>/dev/null
    [[ $CALL == "agent-$v $e one two words" ]] && ok "$e-$v -> agent-$v $e" \
      || { print -r -- "FAIL $e-$v: called [$CALL]"; exit 1 }
  done
done
print -r -- "engine-wrappers-smoke: $N_OK passed"
