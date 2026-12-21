#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/tasks/claude-smoke.zsh -- smoke test for .agent-tasks.zsh, covering the
# Claude, Codex and AGY wrappers on top of .tasks.zsh. Historical filename kept
# so existing make/CI invocations still run the suite.
#
#   zsh -f tests/tasks/claude-smoke.zsh
#
# Same discipline as smoke.zsh: -f (no rc files), the copies under test are the
# ones next to this file, $HOME is a scratch directory, tmux runs on a private
# server under a scratch TMUX_TMPDIR, `claude` is a fake on PATH that records
# its argv and sleeps, and _task_tmux_attach is shadowed with a printer so no
# assertion needs a tty. One REAL launchd agent is bootstrapped (label
# local.task.claude-smoke-<pid>.t1, in the scratch $HOME's LaunchAgents) and
# the EXIT trap boots it out again, on success and on the first failure alike.

emulate -L zsh
setopt no_nomatch

typeset -g WT=${${0:A:h}:h:h}

# --------------------------------------------------------------------------
# The launchd split
# --------------------------------------------------------------------------
# agent-run's second half used to be launchd and nothing else, so off darwin
# every claude-* verb returned before doing anything and this suite skipped
# itself whole. That is no longer true: the registry under
# ${XDG_DATA_HOME:-$HOME/.local/share}/agent-tasks carries the same definition
# on every platform, and agent-relaunch kickstarts from it with `sh -c'. So the
# suite now RUNS on Linux, Guix and WSL, and only the genuinely
# launchd-specific assertions are skipped one at a time.
#
# What stays launchd-only, and why each is a macOS fact rather than a gap:
#
#   * `launchctl print' liveness -- there is no user-level init to ask.
#     Registration is asserted against the registry conf instead.
#   * RunAtLoad -- relaunch-at-login is launchd's doing. Elsewhere recovery is
#     the agent-relaunch verb the user types, which IS exercised below.
#   * the per-task program-name symlink -- cosmetics for macOS's Login Items
#     list ("Allow in the Background"), which nothing else has.
#
# This is a feature probe paired with an $OSTYPE test, matching the condition
# the code itself branches on, so a Linux box that happens to ship a
# `launchctl' binary does not take the darwin path.
typeset -gi HAS_LAUNCHD=0
[[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )) && HAS_LAUNCHD=1
if (( HAS_LAUNCHD )); then
  print "claude-smoke: launchd host -- plist and RunAtLoad cases included"
else
  print "claude-smoke: no launchd ($OSTYPE) -- registry cases run, plist/RunAtLoad cases skipped"
fi

typeset -g TOKEN=claudesmoke-$$
typeset -g BASE=${${TMPDIR:-/tmp}%/}/$TOKEN
mkdir -p -- "$BASE" || exit 1
BASE=${BASE:A}
typeset -g HOME_LOCAL=$BASE/home
typeset -g REPO_REL=Repos/Claude_Smoke.$$
typeset -g REPO=$HOME_LOCAL/$REPO_REL
typeset -g SLUG=claude-smoke-$$
typeset -g ARGV_FILE=$BASE/claude-argv.txt
typeset -g FAKEBIN=$BASE/bin
mkdir -p -- "$REPO" "$FAKEBIN" "$BASE/tmux" "$HOME_LOCAL/Library/LaunchAgents" || exit 1
git init -q -- "$REPO" || { print -u2 "claude-smoke: git init failed"; exit 1 }

# --------------------------------------------------------------------------
# Containment (stage 15): tests/tasks/private-tmux is the only route to tmux
# --------------------------------------------------------------------------
# This suite calls `kill-server' in its cleanup, which is the command that
# destroyed seven of the user's live Claude sessions in stage 14 after an
# over-long TMUX_TMPDIR sent tmux to the default server. So every tmux call
# here goes through the helper that refuses an over-long socket path, and the
# run ends by proving the default server still lists what it listed.
#
# PT_DEFAULT_DIR is read before TMUX_TMPDIR is exported below; afterwards the
# variable names this run's private server.
typeset -g PT=${0:A:h}/private-tmux
[[ -x $PT ]] || { print -u2 "claude-smoke: cannot execute $PT"; exit 1 }
typeset -g PT_DEFAULT_DIR=${TMUX_TMPDIR:-/tmp}
ptmux() { PRIVATE_TMUX_DIR=$BASE/tmux "$PT" "$@" }
pt_default_sessions() { PRIVATE_TMUX_DEFAULT_DIR=$PT_DEFAULT_DIR "$PT" --default-ls }
typeset -g CS_DEFAULT_BEFORE="$(pt_default_sessions)"
typeset -g CS_STARTED="$(command date '+%Y-%m-%dT%H:%M:%S%z')"
typeset -g CS_SOCK="$(PRIVATE_TMUX_DIR=$BASE/tmux "$PT" --print-socket)"
[[ -n $CS_SOCK ]] || exit 1

# The launchd label of this suite is the one artefact that is NOT per-run: a
# label is a row in macOS's Login Items, and a fresh one per run means a fresh
# "can run in the background" notification per run plus a dead entry left
# behind. Everything else keeps its claudesmoke-<pid> token.
typeset -g TASK_LAUNCHD_SLUG=claudesmoke
typeset -g LD_LABEL=local.task.$TASK_LAUNCHD_SLUG.t1
typeset -g LD_PLIST=$HOME_LOCAL/Library/LaunchAgents/$LD_LABEL.plist

# The fake claude: append its argv, one per line, then wait to be killed.
#
# FAILMODE is report question 3 made runnable: a checkout where
# `claude --continue' finds no conversation to continue exits straight away
# (seen for real in ~/Repos/ds on 2026-09-20), and what the user sees then is
# a relaunch that reports a session which is not there. The mode is a file
# rather than a variable because this script is run by launchd, which hands
# an agent none of this shell's environment.
cat > "$FAKEBIN/claude" <<FAKE
#!/bin/sh
printf 'pwd=%s\n' "\$PWD" >> "$ARGV_FILE"
printf '%s\n' "\$@" >> "$ARGV_FILE"
printf -- '--\n' >> "$ARGV_FILE"
if [ "\$(cat "$BASE/claude-fail-mode" 2>/dev/null)" = exit-1 ]; then
  echo "No conversation found to continue." >&2
  exit 1
fi
# Exit on demand, per task: with claude-exit-on-NAME present, wait for
# claude-exit-now-NAME and exit with the status it holds (section 7).
if [ -n "\$TASK_NAME" ] && [ -e "$BASE/claude-exit-on-\$TASK_NAME" ]; then
  while [ ! -e "$BASE/claude-exit-now-\$TASK_NAME" ]; do sleep 0.2; done
  exit "\$(cat "$BASE/claude-exit-now-\$TASK_NAME")"
fi
exec sleep 300
FAKE
chmod +x "$FAKEBIN/claude"
ln -sfn -- "$WT/bin/task-tee" "$FAKEBIN/task-tee"

# A space and apostrophe in the executable path exercise BOTH quoting layers:
# the initial tmux pane command and the launchd -> tmux -> shell resume command.
mkdir -p "$BASE/agent tools"
typeset -g CODEX_FAKE="$BASE/agent tools/it's codex"
#
# The fake agy answers the bare word `continue' as agy 1.5.24 does: the
# complaint on stderr and exit 2. agy never had that subcommand; the flag is
# --continue (section 7(b)).
for fake_engine in codex agy; do
  fake_path=$FAKEBIN/$fake_engine
  [[ $fake_engine == codex ]] && fake_path=$CODEX_FAKE
  fake_reject=""
  [[ $fake_engine == agy ]] && fake_reject='for a in "$@"; do if [ "$a" = continue ]; then echo "Error: unexpected argument \"continue\"." >&2; exit 2; fi; done'
  cat > "$fake_path" <<FAKE
#!/bin/sh
printf 'pwd=%s\n' "\$PWD" >> "$BASE/$fake_engine-argv.txt"
printf '%s\n' "\$@" >> "$BASE/$fake_engine-argv.txt"
printf -- '--\n' >> "$BASE/$fake_engine-argv.txt"
$fake_reject
exec sleep 300
FAKE
  chmod +x "$fake_path"
done

# bin/shared-dirs, bin/git-worktree-prune-safe (and others) are forwarding stubs that run
# zefr's copy: find the real checkout before HOME becomes a scratch directory, and hand it over.
typeset -g REAL_ZEFR; REAL_ZEFR=$("${0:A:h:h:h}/bin/zefr" where home 2>/dev/null)
# Only the dispatcher is told (a config file in a scratch config dir): ZEFR_HOME in the
# environment would also redirect .tasks.zsh's own lookups away from the code under test.
if [[ -n $REAL_ZEFR ]]; then
  mkdir -p -- "$BASE/zefrconf" && print -r -- "ZEFR_HOME=$REAL_ZEFR" > "$BASE/zefrconf/config"
  export ZEFR_CONFIG_DIR=$BASE/zefrconf
fi
export HOME=$HOME_LOCAL
# The registry is ${XDG_DATA_HOME:-$HOME/.local/share}/agent-tasks (agent-jobs before 2026-12-06), so
# redirecting HOME alone does NOT contain it: on any host where XDG_DATA_HOME
# is set (Guix sets it), the agents this suite registers land in the USER'S
# real registry, where a later agent-relaunch would try to kickstart them --
# the stage-14 containment failure in a new costume. Measured: a run on the
# Guix host left local.job.claudesmoke.t3.conf in ~/.local/share/agent-jobs.
# So it is redirected explicitly, and asserted below.
export XDG_DATA_HOME=$HOME_LOCAL/.local/share
# The same for XDG_STATE_HOME, which Guix also sets: it holds the mr-agents
# pause table every agent-relaunch consults (so the suite was reading the
# USER'S table, and its result depended on it) and the session log the tmux
# hooks write.
export XDG_STATE_HOME=$HOME_LOCAL/.local/state
# Run from an agent's shell, the suite inherits that session's task variables.
# AGENT_JOB_CONFIRM=no (today AGENT_TASK_CONFIRM) is the one that mattered: it is the permission the
# "refuses without a terminal" cases assert is missing, and with it 27 of them
# failed (measured 2026-12-04 from a session on orb-guix, whose tmux server
# had it in its global environment).
unset AGENT_TASK_CONFIRM CLAUDE_TASK_CONFIRM TASK_NAME TASK_REPO TASK_AGENT_ENGINE \
      AGENT_JOB_CONFIRM CLAUDE_JOB_CONFIRM JOB_TASK JOB_REPO JOB_AGENT_ENGINE   # and their names before 2026-12-06, which are read as fallbacks
export TMUX_TMPDIR=$BASE/tmux
export PATH=$FAKEBIN:$PATH
export CLAUDE_TASK_BIN=$FAKEBIN/claude
export CODEX_TASK_BIN=$CODEX_FAKE
export AGY_TASK_BIN=$FAKEBIN/agy
unset TMUX

typeset -g FAILS=0 N=0 N_SKIP=0
pass() { (( N++ )); print "  ok   $1" }
fail() { (( N++, FAILS++ )); print "  FAIL $1"; (( $# > 1 )) && print "       $2" }
skip() { (( N_SKIP++ )); print "  SKIP $1  -- $2" }
assert() { local msg=$1; shift; if "$@" >/dev/null 2>&1; then pass "$msg"; else fail "$msg"; fi }
refute() { local msg=$1; shift; if "$@" >/dev/null 2>&1; then fail "$msg"; else pass "$msg"; fi }
# For assertions about launchd itself. Named and skipped one at a time off
# darwin, so the count says what was and was not measured.
ld_assert() { local msg=$1; shift; (( HAS_LAUNCHD )) || { skip "$msg" "launchd-only"; return 0 }; assert "$msg" "$@" }
ld_refute() { local msg=$1; shift; (( HAS_LAUNCHD )) || { skip "$msg" "launchd-only"; return 0 }; refute "$msg" "$@" }
# The other way round, for what only holds where recovery is a typed verb:
# reloading a launchd agent runs it once (RunAtLoad), so on darwin a rewritten
# definition has already brought its session back by the time anything asks.
reg_assert() { local msg=$1; shift; (( HAS_LAUNCHD )) && { skip "$msg" "registry-only: launchd reran the agent"; return 0 }; assert "$msg" "$@" }
reg_refute() { local msg=$1; shift; (( HAS_LAUNCHD )) && { skip "$msg" "registry-only: launchd reran the agent"; return 0 }; refute "$msg" "$@" }

# Where an agent's definition lives on this host, and what to call it. The
# registry conf and the plist carry the same relaunch command, so every
# assertion about the CONTENT of a definition runs on both.
typeset -g REG_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/agent-tasks"
typeset -g DEFKIND=plist
(( HAS_LAUNCHD )) || DEFKIND="registry conf"
def_file() { if (( HAS_LAUNCHD )); then print -r -- "$HOME_LOCAL/Library/LaunchAgents/$1.plist"; else print -r -- "$REG_DIR/$1.conf"; fi }

# "Is this agent registered?" -- launchctl liveness on darwin, the conf
# elsewhere. One assertion either way, worded for what it actually checked.
assert_registered() {
  local label=$1
  if (( HAS_LAUNCHD )); then
    assert "launchd agent $label is loaded" launchctl print "gui/$(id -u)/$label"
  else
    assert "agent $label is registered" test -f "$(def_file "$label")"
  fi
}
refute_registered() {
  local label=$1
  if (( HAS_LAUNCHD )); then
    refute "launchd agent unloaded" launchctl print "gui/$(id -u)/$label"
  else
    refute "agent deregistered" test -f "$(def_file "$label")"
  fi
}

# Simulate the login/relaunch pass: launchd kickstarts the agent, and off
# darwin agent-relaunch runs the definition's own command with `sh -c'. Doing
# the same here keeps the reboot scenario a measurement of the definition
# rather than of the platform.
kick_agent() {
  local label=$1
  if (( HAS_LAUNCHD )); then
    launchctl kickstart "gui/$(id -u)/$label"
  else
    local rcmd; rcmd=$(_agent_agent_relaunch_cmd "$label") || return 1
    [[ -n $rcmd ]] || return 1
    ${commands[sh]:-/bin/sh} -c "$rcmd" >/dev/null 2>&1
  fi
}
typeset -g LD_DEF="$(def_file "$LD_LABEL")"
# Pane shells take up to about a second to start, so the fake claude's argv
# record lands some time AFTER the tmux session exists. Poll for the line,
# bounded (10 s in 0.5 s steps); never a fixed sleep.
wait_for_argv() { local pat=$1 file=${2:-$ARGV_FILE} i; for i in {1..20}; do grep -qx -- "$pat" "$file" 2>/dev/null && return 0; sleep 0.5; done; return 1 }
# `launchctl bootstrap' returns before the RunAtLoad program has run, and that
# program's whole task is to recreate a missing session. A session killed in
# that window therefore comes straight back on its own, and a test that then
# asked claude-relaunch to bring it back would be measuring launchd (measured:
# section 3(b)'s t3 case failed exactly this way). So wait until the agent has
# actually exited -- `last exit code' stays "(never exited)" until it has --
# before taking a session away from it.
wait_agent_ran() {
  local label=$1 i
  # Off darwin there is no RunAtLoad pass to race: agent-run registers the
  # definition and starts nothing, so there is never a window in which a
  # killed session comes back on its own.
  (( HAS_LAUNCHD )) || return 0
  for i in {1..40}; do
    launchctl print "gui/$(id -u)/$label" 2>/dev/null \
      | grep -q 'last exit code = [0-9]' && return 0
    sleep 0.25
  done
  return 1
}

# The default server's sessions, compared by NAME: whether one of them is
# attached can change while this suite runs, because a human is at the
# keyboard. Sessions appearing or disappearing cannot, and is what this asks.
typeset -gi GUARD_RC=0
cs_default_guard() {
  local now; now=$(pt_default_sessions)
  if [[ $now == "$CS_DEFAULT_BEFORE" ]]; then
    print "  ok   the user's default tmux server is untouched"
    return 0
  fi
  print "  FAIL the user's default tmux server CHANGED across this suite"
  print "       before: [${CS_DEFAULT_BEFORE//$'\n'/, }]"
  print "       after:  [${now//$'\n'/, }]"
  # Which, and when this run was: the server is the user's live one, so a
  # session someone else started or closed meanwhile fails this too, and the
  # names with the window are what tell the two apart (2026-12-05: another
  # agent's self-test started `push-recovery-selftest' mid-run; its creation
  # time, from tmux list-sessions -F '#{t:session_created}', was inside the
  # window and its directory was not this suite's).
  local -a was is appeared vanished; was=("${(@f)CS_DEFAULT_BEFORE}"); is=("${(@f)now}")
  appeared=(${is:|was}); vanished=(${was:|is})     # not nested: ${(j..)${a:|b}} does not subtract
  print "       appeared: [${(j:, :)appeared}]  vanished: [${(j:, :)vanished}]"
  print "       this run: $CS_STARTED to $(command date '+%Y-%m-%dT%H:%M:%S%z')"
  return 1
}

typeset -gi CS_CLEANED=0
cleanup() {
  (( CS_CLEANED )) && return 0           # exactly once, whichever path got here
  CS_CLEANED=1
  cd "$REPO" 2>/dev/null && claude-rm t1 >/dev/null 2>&1
  cd "$REPO" 2>/dev/null && claude-rm t2 >/dev/null 2>&1
  cd "$REPO" 2>/dev/null && claude-rm t3 >/dev/null 2>&1
  [[ -n ${REPO2-} ]] && cd "$REPO2" 2>/dev/null && claude-rm t4 >/dev/null 2>&1
  # agent-prune fixtures, removed by label: p1's checkout is deleted on
  # purpose, so a cwd-based claude-rm could not find it.
  local pl; for pl in p1 p2 p3 p4 e1 e2 q1 u1; do
    ptmux kill-session -t "=${PRUNE_SLUG_OF[$pl]:-none}" >/dev/null 2>&1
    ptmux kill-session -t "=${ENDED_SLUG_OF[$pl]:-none}" >/dev/null 2>&1
    _agent_prune_remove "local.task.$TASK_LAUNCHD_SLUG.$pl" >/dev/null 2>&1
  done
  cd "$REPO" 2>/dev/null && codex-rm cx >/dev/null 2>&1
  cd "$REPO" 2>/dev/null && codex-rm sx >/dev/null 2>&1
  cd "$REPO" 2>/dev/null && agy-rm ax >/dev/null 2>&1
  [[ -n ${REPO5-} ]] && cd "$REPO5" 2>/dev/null && agy-rm rx >/dev/null 2>&1
  [[ -n ${REPO5-} ]] && cd "$REPO5" 2>/dev/null && claude-rm g2 >/dev/null 2>&1
  [[ -n ${REPO6-} ]] && cd "$REPO6" 2>/dev/null && claude-rm g0 >/dev/null 2>&1
  local l
  if (( HAS_LAUNCHD )); then
    for l in "$HOME_LOCAL"/Library/LaunchAgents/local.task.$TASK_LAUNCHD_SLUG.*.plist(N); do
      launchctl bootout "gui/$(id -u)/${${l:t}%.plist}" >/dev/null 2>&1
    done
    launchctl bootout "gui/$(id -u)/$LD_LABEL" >/dev/null 2>&1
  fi
  ptmux kill-server >/dev/null 2>&1
  # `command rm', not /bin/rm: there is no /bin/rm on Guix System (/bin holds
  # `sh' and nothing else), and an absolute path that does not exist leaks the
  # whole scratch tree on the way out.
  command rm -rf -- "$BASE"
  cs_default_guard || GUARD_RC=1
}
trap cleanup EXIT

source "$WT/.tasks.zsh" || exit 1
source "$WT/.agent-tasks.zsh" || exit 1
# No tty here: record the attach instead of doing it.
_task_tmux_attach() { print -r -- "attach $1 $2" >> "$BASE/attach.txt" }
# The reminder-and-Enter before a new session would block on a terminal
# stdin; shadow it, after checking the real one is a no-op off a terminal.
_agent_task_confirm </dev/null t0 claude-smoke-t0 claude; typeset -g RC=$?
assert "_agent_task_confirm is a no-op when stdin is not a terminal" test $RC -eq 0
_agent_task_confirm() { print -r -- "confirm $1 $2" >> "$BASE/confirm.txt" }

cd "$REPO" || exit 1
print "claude-smoke: $SLUG in $BASE"
print "claude-smoke: private tmux socket ${#CS_SOCK}B [$CS_SOCK]"
print "claude-smoke: default server before: [${CS_DEFAULT_BEFORE//$'\n'/, }]"
assert "the private socket path is under the 100-byte limit" test "${#CS_SOCK}" -lt 100
assert "\$TMUX_TMPDIR is this run's private server" test "$TMUX_TMPDIR" = "$BASE/tmux"
# The registry must be inside the scratch tree, for the same reason the socket
# must be: everything this suite registers has to die with it.
assert "the agent registry is inside this run's scratch tree" \
  test "${REG_DIR##$HOME_LOCAL/}" != "$REG_DIR"

# A pinned label can outlive a run that was killed between its bootstrap and
# its trap. Boot out anything still loaded under it, and say so.
#
# Only launchd can carry that across runs: the registry lives under the scratch
# $HOME, which is created fresh per run and removed by the trap.
typeset -g STALE STALE_OUT
if (( HAS_LAUNCHD )); then
  STALE_OUT=$(launchctl list 2>/dev/null \
    | awk -v p="local.task.$TASK_LAUNCHD_SLUG." 'NR > 1 && index($3, p) == 1 { print $3 }')
  for STALE in ${(f)STALE_OUT}; do
    [[ -n $STALE ]] || continue
    print "  note a stale agent $STALE was still loaded at start-up; booting it out"
    launchctl bootout "gui/$(id -u)/$STALE" >/dev/null 2>&1
  done
fi

# 1. claude-run NAME PROMPT: session, argv, agent, attach.
claude-run t1 "first prompt" 2>"$BASE/run1.err"; typeset -g RC=$?
assert "claude-run exits 0" test $RC -eq 0
assert "tmux session $SLUG-t1 exists" ptmux has-session -t "=$SLUG-t1"
assert "fake claude started (argv recorded)" wait_for_argv "pwd=$REPO"
assert "claude runs at the repo root" grep -qx -- "pwd=$REPO" "$ARGV_FILE"
assert "claude got --permission-mode auto" grep -qx -- '--permission-mode' "$ARGV_FILE"
assert "claude got the prompt as an argument" grep -qx -- 'first prompt' "$ARGV_FILE"
refute "claude did NOT get --continue on first start" grep -qx -- '--continue' "$ARGV_FILE"
assert_registered "$LD_LABEL"
assert "its label carries no per-run token" test "$(launchd-label t1)" = "$LD_LABEL"
assert "$DEFKIND lives in the scratch HOME" test -f "$LD_DEF"
assert "$DEFKIND relaunch carries --continue" grep -q -- '--continue' "$LD_DEF"
# Stage 16 item 5: the session knows which task it is, so that a recap skill
# running inside it can write logs/<task>.recap.md without being told. Asserted
# on the relaunch command too, because a session brought back after a reboot
# must know the same things the one it replaces knew.
assert "$DEFKIND relaunch carries the task identity too" grep -q -- 'TASK_NAME=t1' "$LD_DEF"
assert "the session carries TASK_NAME" \
  test "$(ptmux show-environment -t "=$SLUG-t1" TASK_NAME 2>/dev/null)" = "TASK_NAME=t1"
assert "… and TASK_REPO" \
  test "$(ptmux show-environment -t "=$SLUG-t1" TASK_REPO 2>/dev/null)" = "TASK_REPO=$SLUG"
# The agent's program is its own per-task name for task-tee, so Login Items can
# tell one Claude session from another (stage 15 item 3).
typeset -g CS_PROG="$HOME/Library/Application Support/local.task/$LD_LABEL/$SLUG-t1"
ld_assert "the agent's program is a per-task name, not task-tee" grep -q -- "$SLUG-t1</string>" "$LD_DEF"
ld_assert "… and that name is a symlink to task-tee" test "${CS_PROG:A}" = "$WT/bin/task-tee"
assert "attached once" test "$(wc -l < "$BASE/attach.txt")" -eq 1
# RunAtLoad ran the relaunch immediately: with the session present it must be a no-op.
assert "recovery did not start a second claude" test "$(grep -c -- '^--$' "$ARGV_FILE")" -eq 1

# 2. A second claude-run with a prompt is refused; without one it attaches.
claude-run t1 "second prompt" 2>"$BASE/run2.err"; RC=$?
assert "second claude-run with a prompt is refused" test $RC -ne 0
assert "…and says so" grep -q "refusing" "$BASE/run2.err"
claude-run t1 2>"$BASE/run3.err"; RC=$?
assert "claude-run without a prompt exits 0" test $RC -eq 0
assert "…and attaches again" test "$(wc -l < "$BASE/attach.txt")" -eq 2
assert "still exactly one session" test "$(ptmux list-sessions -F '#S' | grep -cx -- "$SLUG-t1")" -eq 1

# 3. Simulate the reboot: kill the session, run the agent's program, expect --continue.
ptmux kill-session -t "=$SLUG-t1"
refute "session gone before relaunch" ptmux has-session -t "=$SLUG-t1"
kick_agent "$LD_LABEL"
typeset -i i; for i in {1..20}; do ptmux has-session -t "=$SLUG-t1" 2>/dev/null && break; sleep 0.5; done
assert "relaunch recreated the session" ptmux has-session -t "=$SLUG-t1"
assert "relaunched claude got --continue" wait_for_argv '--continue'
assert "relaunched claude did not get the old prompt" test "$(grep -cx -- 'first prompt' "$ARGV_FILE")" -eq 1

# --------------------------------------------------------------------------
# 3(b). claude-relaunch  (stage 15 item 5)
# --------------------------------------------------------------------------
# The verb for "the tmux server went away". Two agents in ONE checkout is the
# case that makes it more than a loop: `claude --continue' resumes the most
# recent conversation whose cwd is the repo root, so relaunching both would
# point two Claudes at one transcript. Exactly one must be kicked, and the
# other must be named together with the reason -- a silent skip is a session
# the user will spend an evening looking for.
claude-run t2 "second task prompt" 2>"$BASE/run-t2.err" >/dev/null
assert "a second claude-run in the same checkout starts" ptmux has-session -t "=$SLUG-t2"
assert_registered "local.task.$TASK_LAUNCHD_SLUG.t2"

# claude-status with no argument lists every loaded claude-run agent.
typeset -g CS_ST="$(claude-status 2>&1)"
assert "claude-status with no argument lists t1" grep -q -- "$SLUG-t1" <<<"$CS_ST"
assert "… and t2"                                grep -q -- "$SLUG-t2" <<<"$CS_ST"
assert "… saying both sessions are up"           test "$(grep -c -- ' up ' <<<"$CS_ST")" -eq 2
assert "… and naming the checkout"               grep -q -- "$REPO" <<<"$CS_ST"

# agent-status all walks every engine: a heading for claude, which has rows,
# none for the engines without sessions, and the same rows as claude-status.
typeset -g AS_ALL; AS_ALL="$(agent-status all 2>&1)"; RC=$?
assert "agent-status all exits 0"                 test $RC -eq 0
assert "… heads the claude rows with == claude"   grep -qx -- "== claude" <<<"$AS_ALL"
assert "… lists t1 and t2 under it"               test "$(grep -c -- "$SLUG-t[12]" <<<"$AS_ALL")" -eq 2
assert "… prints no heading for an empty engine"  test "$(grep -c -- '^== ' <<<"$AS_ALL")" -eq 1
assert "… and no per-engine 'no agents' noise"    test "$(grep -c -- 'no .* agents are' <<<"$AS_ALL")" -eq 0
agent-status all t1 >/dev/null 2>&1; RC=$?
assert "agent-status all NAME is a usage error"   test $RC -eq 64

# agent-status any finds a session by task, session name or label, from any
# directory, and leaves the caller's cwd where it was.
cd "$BASE" || exit 1
typeset -g AS_ANY; AS_ANY="$(agent-status any t1 2>&1)"; RC=$?
assert "agent-status any NAME works from outside the repo" test $RC -eq 0
assert "… and reports that session"               grep -q -- "$SLUG-t1" <<<"$AS_ANY"
assert "… without moving the caller"              test "$PWD" = "$BASE"
assert "agent-status any SESSION works"           grep -q -- "$SLUG-t2" <<<"$(agent-status any "$SLUG-t2" 2>&1)"
agent-status any "local.task.$TASK_LAUNCHD_SLUG.t1" >/dev/null 2>&1; RC=$?
assert "agent-status any LABEL works"             test $RC -eq 0
typeset -g AS_NONE; AS_NONE="$(agent-status any no-such-task 2>&1)"; RC=$?
assert "agent-status any with no match fails"     test $RC -eq 1
assert "… and says nothing is named that"         grep -q -- "no agent session is named 'no-such-task'" <<<"$AS_NONE"

# Several matches without a terminal: listed, nothing chosen. Task names are
# unique per checkout only; this suite's two repos share a launchd slug, so
# the duplicate comes from a stubbed lookup rather than a real collision.
typeset -g AS_DUP="$(
  _agent_find_any() {
    print -r -- "local.task.a.dup"$'\t'"claude"$'\t'"dup"$'\t'"a-dup"$'\t'"/r/a"
    print -r -- "local.task.b.dup"$'\t'"agy"$'\t'"dup"$'\t'"b-dup"$'\t'"/r/b"
  }
  agent-status any dup </dev/null 2>&1; print "rc=$?")"
assert "several matches with no terminal fail"    grep -qx -- "rc=1" <<<"$AS_DUP"
assert "… saying several match"                   grep -q -- "several sessions match 'dup'" <<<"$AS_DUP"
assert "… and listing both sessions"              test "$(grep -c -- ' [ab]-dup ' <<<"$AS_DUP")" -eq 2

# agent-rm any never removes without a confirmation it cannot get here.
agent-rm any t1 </dev/null 2>"$BASE/rm-any-refused.err"; RC=$?
assert "agent-rm any with no terminal refuses"    test $RC -eq 1
assert "… saying why"                             grep -q -- "no terminal to confirm" "$BASE/rm-any-refused.err"
assert "… and t1 is untouched"                    ptmux has-session -t "=$SLUG-t1"
cd "$REPO" || exit 1

# The ranking rule under test is "whose task was started most recently, per
# that checkout's own record". _task_now writes whole seconds, and two
# claude-runs can easily land in the same one, which would leave the rule
# decided by a tie-break instead of by itself. So t2's record is given a stamp
# nothing can tie -- the fixture makes the INPUT unambiguous, it does not make
# the answer.
print -r -- "at=2099-01-01T00:00:00+0000" >> "$REPO/logs/t2.task"

# Both sessions gone: the server died, which is the whole scenario.
wait_agent_ran "local.task.$TASK_LAUNCHD_SLUG.t1" || fail "t1's agent never finished its RunAtLoad pass"
wait_agent_ran "local.task.$TASK_LAUNCHD_SLUG.t2" || fail "t2's agent never finished its RunAtLoad pass"
ptmux kill-session -t "=$SLUG-t1"
ptmux kill-session -t "=$SLUG-t2"
refute "t1's session is gone"  ptmux has-session -t "=$SLUG-t1"
refute "t2's session is gone"  ptmux has-session -t "=$SLUG-t2"
typeset -g RL_OUT; RL_OUT="$(claude-relaunch --all 2>&1)"; RC=$?
assert "claude-relaunch exits 0" test $RC -eq 0
assert "it kickstarted exactly one agent" test "$(grep -c 'kickstarting' <<<"$RL_OUT")" -eq 1
assert "… and SKIPPED exactly one"        test "$(grep -c 'SKIPPED' <<<"$RL_OUT")" -eq 1
assert "the skip names the shared checkout" grep -q -- "shares the checkout $REPO" <<<"$RL_OUT"
assert "… and gives the reason, by name"    grep -q -- "record is newer" <<<"$RL_OUT"
assert "… and it is t1 that was skipped"    grep -q -- "SKIPPED local.task.$TASK_LAUNCHD_SLUG.t1" <<<"$RL_OUT"
# The record decides, and t2's is the newer one, so t2 is what comes back.
assert "the winner is the task whose record is newest" grep -q -- "$SLUG-t2 is back" <<<"$RL_OUT"
assert "… its session really is back" ptmux has-session -t "=$SLUG-t2"
refute "… and the skipped one was left alone" ptmux has-session -t "=$SLUG-t1"
print "  note claude-relaunch, two agents in one checkout:"
print -r -- "$RL_OUT" | sed 's/^/       | /'

# One live, one missing, SAME checkout: nothing is kicked at all.
#
# This is the state the machine is actually in after a server dies and one
# session is brought back by hand -- `lim' and `ros2-classroom' each carry two
# claude-run agents on one checkout today. Kickstarting the missing neighbour
# would run `claude --continue' in a checkout whose one conversation is already
# open in the live session, producing a second tmux session showing the same
# transcript as the one the user is sitting in. The live agent holds the
# checkout; the missing one is skipped, and the holder is named.
RL_OUT="$(claude-relaunch --all 2>&1)"; RC=$?
assert "claude-relaunch exits 0 even when it decides to kick nothing" test $RC -eq 0
assert "a session that is up is left alone" grep -q -- "$SLUG-t2 is already up" <<<"$RL_OUT"
assert "… its missing neighbour in the same checkout is SKIPPED" \
  grep -q -- "SKIPPED local.task.$TASK_LAUNCHD_SLUG.t1" <<<"$RL_OUT"
assert "… naming the live agent as the holder of the checkout" \
  grep -q -- "local.task.$TASK_LAUNCHD_SLUG.t2 ($SLUG-t2) already holds this checkout $REPO" <<<"$RL_OUT"
refute "… and NOTHING was kickstarted" grep -q -- 'kickstarting' <<<"$RL_OUT"
refute "… so the missing neighbour is still missing" ptmux has-session -t "=$SLUG-t1"
assert "… and the live one is untouched" ptmux has-session -t "=$SLUG-t2"
# The rule is about the checkout, not about the argument: naming the task
# explicitly must not be a way around it.
RL_OUT="$(claude-relaunch t1 2>&1)"; RC=$?
assert "claude-relaunch NAME obeys the same rule" test $RC -eq 0
refute "… it kickstarts nothing either" grep -q -- 'kickstarting' <<<"$RL_OUT"
assert "… and says who holds the checkout" \
  grep -q -- "already holds this checkout $REPO" <<<"$RL_OUT"
refute "… the session is still not there" ptmux has-session -t "=$SLUG-t1"
print "  note claude-relaunch, one live and one missing in one checkout:"
print -r -- "$RL_OUT" | sed 's/^/       | /'

# A missing session in a checkout of its own IS recreated. t1's own checkout,
# so there is nothing to de-duplicate it against.
typeset -g REPO2=$HOME_LOCAL/Repos/Claude_Smoke2.$$
typeset -g SLUG2=claude-smoke2-$$
mkdir -p -- "$REPO2" && git init -q -- "$REPO2"
cd "$REPO2" || exit 1
claude-run t3 "third" 2>"$BASE/run-t3.err" >/dev/null
assert "a claude-run in a second checkout starts" ptmux has-session -t "=$SLUG2-t3"
wait_agent_ran "local.task.$TASK_LAUNCHD_SLUG.t3" || fail "t3's agent never finished its RunAtLoad pass"
ptmux kill-session -t "=$SLUG2-t3"
RL_OUT="$(claude-relaunch --all 2>&1)"
assert "the lone missing session is recreated" ptmux has-session -t "=$SLUG2-t3"
assert "… and it said so"                      grep -q -- "$SLUG2-t3 is back" <<<"$RL_OUT"
refute "… while nothing was skipped this time" grep -q -- "SKIPPED .*$SLUG2" <<<"$RL_OUT"
print "  note claude-relaunch, a lone missing session in its own checkout:"
print -r -- "$RL_OUT" | sed 's/^/       | /'

# agent-rm any with AGENT_TASK_CONFIRM=no removes a session in ANOTHER checkout:
# t4 lives in REPO2 and is removed from REPO. A throwaway, so t3 stays for the
# stash tests below.
claude-run t4 "fourth" 2>"$BASE/run-t4.err" >/dev/null
assert "t4 starts in the second checkout"         ptmux has-session -t "=$SLUG2-t4"
cd "$REPO" || exit 1
AGENT_TASK_CONFIRM=no agent-rm any "$SLUG2-t4" </dev/null 2>"$BASE/rm-any.err"; RC=$?
assert "agent-rm any SESSION removes it from another checkout" test $RC -eq 0
refute "… its session is gone"                    ptmux has-session -t "=$SLUG2-t4"
refute "… and it is no longer registered"         grep -q -- "$SLUG2-t4" <<<"$(agent-status all 2>&1)"
assert "… while t3 in the same checkout stays"    ptmux has-session -t "=$SLUG2-t3"

# 3(c). Codex uses the shared runner with its own resume syntax and ownership
# marker. A Codex task cannot take over a Claude task with the same name.
refute_codex_resume() { ! grep -qx -- 'resume' "$1" && ! grep -qx -- '--last' "$1"; }
refute_codex_session() { ! ptmux has-session -t "=$1"; }
codex-run t1 "conflicting engine" 2>"$BASE/codex-conflict.err"; RC=$?
assert "codex refuses a Claude-owned task" test $RC -ne 0
assert "… and identifies the ownership conflict" grep -q -- "conflicts" "$BASE/codex-conflict.err"
codex-run cx "codex prompt" 2>"$BASE/codex-run.err" >/dev/null; RC=$?
assert "codex-run exits 0" test $RC -eq 0
assert "Codex session exists" ptmux has-session -t "=$SLUG-cx"
assert "Codex engine marker is set" test "$(ptmux show-options -qv -t "$SLUG-cx" @agent-task-engine)" = codex
assert "fake Codex received its prompt" wait_for_argv "codex prompt" "$BASE/codex-argv.txt"
assert "Codex did not resume on first start" refute_codex_resume "$BASE/codex-argv.txt"
assert "Codex $DEFKIND uses resume" grep -q -- 'resume' "$(def_file "local.task.$TASK_LAUNCHD_SLUG.cx")"
assert "Codex $DEFKIND uses --last" grep -q -- --last "$(def_file "local.task.$TASK_LAUNCHD_SLUG.cx")"
typeset -g CODEX_DASH; CODEX_DASH="$(_tmux_pick_lines --all)"
assert "tmux-dash labels Codex tasks" grep -q -- "$SLUG-cx.*\[codex\]" <<<"$CODEX_DASH"
typeset -g CODEX_STATUS; CODEX_STATUS="$(codex-status 2>&1)"
assert "codex-status lists Codex only" grep -q -- "$SLUG-cx" <<<"$CODEX_STATUS"
refute "codex-status omits Claude tasks" grep -q -- "$SLUG-t2" <<<"$CODEX_STATUS"
codex-rm cx >/dev/null 2>&1
assert "codex-rm removes the Codex session" refute_codex_session "$SLUG-cx"

# Report question 3: a checkout whose `claude --continue' finds no
# conversation (seen in ~/Repos/ds on 2026-09-20). The fake claude exits 1, so
# the pane dies the moment tmux starts it and the session goes with it.
#
# What is asserted here is the STATE claude-relaunch leaves behind, not the
# sentence it printed: the pane exists for a fraction of a second, so whether
# the verb's own bounded poll happens to catch it is a race, and an assertion
# on the wording would be a flaky test pretending to be a measurement. The
# whole output is recorded below as a note instead -- that is what the report
# question asks for.
print -r -- "exit-1" > "$BASE/claude-fail-mode"
wait_agent_ran "local.task.$TASK_LAUNCHD_SLUG.t2" >/dev/null 2>&1
ptmux kill-session -t "=$SLUG-t2" >/dev/null 2>&1
RL_OUT="$(claude-relaunch t2 2>&1)"; RC=$?
assert "Q3 claude-relaunch still exits 0 -- it kicked what it was asked to" test $RC -eq 0
assert "Q3 … and says it kickstarted the agent" grep -q -- 'kickstarting' <<<"$RL_OUT"
# The fail-mode file must outlive the poll below, NOT be removed as soon as
# claude-relaunch returns. Off darwin the kickstart is a synchronous `sh -c',
# so the verb comes back while the pane's shell has still not exec'd the fake
# claude; removing the file here let that claude reach `exec sleep' and the
# session stayed up, which read as a product failure and was a race in the
# fixture. Nothing else starts a claude in this window.
typeset -i q3i
for q3i in {1..20}; do ptmux has-session -t "=$SLUG-t2" 2>/dev/null || break; sleep 0.5; done
command rm -f -- "$BASE/claude-fail-mode"
refute "Q3 … but the session is not there afterwards" ptmux has-session -t "=$SLUG-t2"
assert "Q3 … and claude-status then reports it MISSING" \
  grep -q -- "$SLUG-t2 *MISSING" <<<"$(claude-status 2>&1)"
print "  note Q3 what claude-relaunch printed when --continue found no conversation:"
print -r -- "$RL_OUT" | sed 's/^/       | /'
print "  note Q3 claude-status afterwards:"
claude-status 2>&1 | sed 's/^/       | /'

# 4. claude-status runs; claude-rm removes both halves.
claude-status t1 >"$BASE/status.txt" 2>&1; RC=$?
assert "claude-status NAME exits 0" test $RC -eq 0
claude-run t1 2>/dev/null >/dev/null      # bring t1 back so claude-rm has both halves
claude-rm t1 2>"$BASE/rm.err"; RC=$?
assert "claude-rm exits 0" test $RC -eq 0
refute "session removed" ptmux has-session -t "=$SLUG-t1"
refute_registered "$LD_LABEL"
assert "$DEFKIND deleted" test ! -f "$LD_DEF"
ld_assert "the agent's program-name directory went with it" \
  test ! -d "$HOME/Library/Application Support/local.task/$LD_LABEL"

# 5(b). agent-stash-all, then agent-stash-pop on a machine whose $HOME is
# somewhere else: the Mac -> container move (/Users/... -> /root/...) that
# these verbs exist for. A fake `herdr' that never answers keeps the user's
# real Herdr server out of it.
cd "$REPO" || exit 1
print '#!/bin/sh\nexit 1' > "$FAKEBIN/herdr"; chmod +x "$FAKEBIN/herdr"; rehash
typeset -g ST_CLAUDE=$HOME/.claude/projects/$(_agent_stash_key "$REPO")
mkdir -p -- "$ST_CLAUDE/memory"
print -r -- '{"type":"user"}' > "$ST_CLAUDE/claude-conv-1.jsonl"
print -r -- 'a memory' > "$ST_CLAUDE/memory/MEMORY.md"
typeset -g ST_CODEX_REL=2026/10/07/rollout-2026-10-07T00-00-00-codex-conv-1.jsonl
mkdir -p -- "$HOME/.codex/sessions/${ST_CODEX_REL:h}"
{
  print -r -- "{\"type\":\"session_meta\",\"payload\":{\"id\":\"codex-conv-1\",\"cwd\":\"$REPO\"}}"
  print -r -- "{\"type\":\"turn_context\",\"payload\":{\"cwd\":\"$REPO\"}}"
} > "$HOME/.codex/sessions/$ST_CODEX_REL"
typeset -g ST_AGY=$HOME/.gemini/antigravity-cli
mkdir -p -- "$ST_AGY/conversations" "$ST_AGY/brain/agy-conv-1" "$ST_AGY/annotations"
print db > "$ST_AGY/conversations/agy-conv-1.db"; print plan > "$ST_AGY/brain/agy-conv-1/plan.md"
print -r -- "{\"workspace\":\"$REPO\",\"conversationId\":\"agy-conv-1\"}" > "$ST_AGY/history.jsonl"
codex-run sx </dev/null >/dev/null 2>&1
agy-run ax </dev/null >/dev/null 2>&1

# The homebase moves with the agents.  A stub stands in for bin/homebase so
# the real timer, autosave and tmux-hygiene are never touched: it says this
# machine is homebase "minius" and records every call.
typeset -g HB_LOG=$BASE/homebase-calls.txt
print -r -- '#!/bin/sh
echo "$*" >> "'"$HB_LOG"'"
[ "$1" = active ] && echo minius
exit 0' > "$BASE/homebase-stub"
export AGENT_HOMEBASE_BIN=$BASE/homebase-stub
typeset -g ST_FILE=$BASE/stash.tgz
agent-stash-all "$ST_FILE" 2>"$BASE/stash.err"; RC=$?
assert "agent-stash-all exits 0" test $RC -eq 0
assert "the stash is mode 600" \
  test "$(stat -c %a "$ST_FILE" 2>/dev/null || stat -f %Lp "$ST_FILE")" = 600
typeset -g ST_MAN="$(tar -xzOf "$ST_FILE" ./manifest.tsv 2>/dev/null)"
assert "a --continue claude agent is pinned to its newest conversation" \
  grep -q "^claude	t2	$REPO_REL	claude-conv-1	" <<<"$ST_MAN"
assert "… a codex one to its newest session for the checkout" \
  grep -q "^codex	sx	$REPO_REL	codex-conv-1	" <<<"$ST_MAN"
assert "… an agy one to its newest conversation in history.jsonl" \
  grep -q "^agy	ax	$REPO_REL	agy-conv-1	" <<<"$ST_MAN"
assert "a checkout with no transcript is stashed as a fresh start" \
  grep -q "^claude	t3	Repos/Claude_Smoke2.$$	-	" <<<"$ST_MAN"
st_rows_name_home() { grep -v '^#' <<<"$ST_MAN" | grep -q -- "$HOME_LOCAL" }
refute "checkouts are stored relative to \$HOME" st_rows_name_home
typeset -g ST_LIST="$(tar -tzf "$ST_FILE" 2>/dev/null)"
assert "Claude's project memory travels with the transcript" grep -q 'memory/MEMORY.md' <<<"$ST_LIST"
assert "… and the codex rollout" grep -q "codex/$ST_CODEX_REL" <<<"$ST_LIST"
assert "… and the agy conversation" grep -q 'agy/conversations/agy-conv-1.db' <<<"$ST_LIST"
assert "the stash records that it came from the homebase" grep -qx '# homebase=minius' <<<"$ST_MAN"
assert "… and turns the homebase off on the machine it leaves" grep -qx off "$HB_LOG"
: > "$HB_LOG"

# The new machine: same repo, different $HOME, no tmux sessions, and the
# second checkout not cloned yet.
typeset -g HOME2=$BASE/home2
typeset -g REPO_NEW=$HOME2/$REPO_REL
mkdir -p -- "$REPO_NEW" "$HOME2/Library/LaunchAgents" && git init -q -- "$REPO_NEW"
for s in "$SLUG-t2" "$SLUG-sx" "$SLUG-ax" "$SLUG2-t3"; do ptmux kill-session -t "=$s" >/dev/null 2>&1; done
# On darwin both $HOMEs share one launchd domain, so the originals are still
# loaded under the labels the pop is about to register, with their plists in
# the OTHER $HOME -- and agent-* refuses a label "loaded without a readable
# plist".  On a real second machine they would not be loaded here at all, so
# boot them out.  Their plists stay in $HOME_LOCAL, which is where cleanup's
# bootout loop finds the labels, so the popped agents are unloaded with them.
if (( HAS_LAUNCHD )); then
  for t in t2 sx ax t3; do
    launchctl bootout "gui/$(id -u)/local.task.$TASK_LAUNCHD_SLUG.$t" >/dev/null 2>&1
  done
  # bootout returns while a login gate (agent-login-check, about a second) may
  # still be running; the label stays loaded until it exits, and the pop below
  # would refuse it as "loaded without a readable plist". Bounded wait.
  for t in t2 sx ax t3; do
    for i in {1..20}; do
      launchctl print "gui/$(id -u)/local.task.$TASK_LAUNCHD_SLUG.$t" >/dev/null 2>&1 || break
      sleep 0.5
    done
  done
fi
: > "$ARGV_FILE"; : > "$BASE/codex-argv.txt"; : > "$BASE/agy-argv.txt"
export HOME=$HOME2 XDG_DATA_HOME=$HOME2/.local/share XDG_STATE_HOME=$HOME2/.local/state
agent-stash-pop --dry-run "$ST_FILE" 2>"$BASE/pop-dry.err"
assert "a dry-run pop says it would take over the homebase" grep -q 'would make this machine the homebase' "$BASE/pop-dry.err"
refute "… without turning it on" grep -qx on "$HB_LOG"
agent-stash-pop "$ST_FILE" 2>"$BASE/pop.err"; RC=$?
assert "agent-stash-pop exits 0" test $RC -eq 0
typeset -g ST_NEWKEY=$(_agent_stash_key "$REPO_NEW")
assert "the Claude transcript lands under the NEW checkout's project dir" \
  test -f "$HOME2/.claude/projects/$ST_NEWKEY/claude-conv-1.jsonl"
assert "… with its memory" test -f "$HOME2/.claude/projects/$ST_NEWKEY/memory/MEMORY.md"
assert "the codex rollout is copied" test -f "$HOME2/.codex/sessions/$ST_CODEX_REL"
assert "… with every recorded cwd moved to the new checkout" \
  test "$(grep -c "\"cwd\":\"$REPO_NEW\"" "$HOME2/.codex/sessions/$ST_CODEX_REL")" -eq 2
assert "the agy conversation is copied" test -f "$HOME2/.gemini/antigravity-cli/conversations/agy-conv-1.db"
assert "t2 is registered here, pinned to its conversation" \
  grep -qx 'conversation=claude-conv-1' "$HOME2/.local/share/agent-tasks/local.task.$TASK_LAUNCHD_SLUG.t2.conf"
assert "t2's session is up" ptmux has-session -t "=$SLUG-t2"
assert "… resuming exactly that conversation" wait_for_argv 'claude-conv-1'
assert "… in the new checkout" grep -qx -- "pwd=$REPO_NEW" "$ARGV_FILE"
assert "codex sx resumes its session" wait_for_argv 'codex-conv-1' "$BASE/codex-argv.txt"
assert "agy ax resumes its conversation" wait_for_argv 'agy-conv-1' "$BASE/agy-argv.txt"
assert "the uncloned checkout is named, not silently dropped" grep -q "Claude_Smoke2.$$ is missing" "$BASE/pop.err"
refute "… and nothing was started for it" ptmux has-session -t "=$SLUG2-t3"
assert "pop says to agent-rm the originals on the other machine" grep -q 'agent-rm them there' "$BASE/pop.err"
assert "with no Herdr server it says how to open the tabs later" grep -q 'herdr-revive' "$BASE/pop.err"
assert "the pop makes the new machine the homebase" grep -qx on "$HB_LOG"
print "  note agent-stash-pop on a different \$HOME:"
sed 's/^/       | /' "$BASE/pop.err"
export HOME=$HOME_LOCAL XDG_DATA_HOME=$HOME_LOCAL/.local/share XDG_STATE_HOME=$HOME_LOCAL/.local/state
command rm -f -- "$FAKEBIN/herdr"; rehash
unset AGENT_HOMEBASE_BIN

# 5. make wiring.
assert "make check-tasks-tests runs this file" grep -q "claude-smoke.zsh" "$WT/Makefile" "$WT"/mk/*.mk

# 6. agent-prune. Fixtures, all claude, with labels pinned like the rest:
#   p1  missing, checkout deleted             -> orphaned
#   p2  missing, record and files backdated   -> stale
#   p3  missing, started just now             -> kept
#   p4  up                                    -> idle only under --days 0
typeset -gA PRUNE_SLUG_OF
typeset -g REPO3=$HOME_LOCAL/Repos/Claude_Smoke3.$$
mkdir -p -- "$REPO3" && git init -q -- "$REPO3"
cd "$REPO3" || exit 1
claude-run p1 "orphan" 2>/dev/null >/dev/null
PRUNE_SLUG_OF[p1]=$(task-name p1)
cd "$REPO2" || exit 1
for t in p2 p3 p4; do
  claude-run $t "prune fixture $t" 2>/dev/null >/dev/null
  PRUNE_SLUG_OF[$t]=$(task-name $t)
done
for t in p1 p2 p3; do
  wait_agent_ran "local.task.$TASK_LAUNCHD_SLUG.$t" || fail "$t's agent never finished its RunAtLoad pass"
  ptmux kill-session -t "=$PRUNE_SLUG_OF[$t]" >/dev/null 2>&1
done
command rm -rf -- "$REPO3"
print -r -- "at=2000-01-01T00:00:00+0000" >> "$REPO2/logs/p2.task"
# -c: backdate what exists, create nothing. Without it this made an empty
# p2.plist on hosts with no launchd, where agent-prune backs a plist up but
# does not remove one, so --restore found p2 "registered again" and left its
# conf out: one assertion failed on every Linux run since the fixture was
# written (2026-11-13).
touch -c -t 200001010000 -- "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.p2.conf" \
  "$HOME_LOCAL/Library/LaunchAgents/local.task.$TASK_LAUNCHD_SLUG.p2.plist" 2>/dev/null
cd "$REPO" || exit 1

# A fresh tmux server means relaunch may still be running: refuse.
typeset -g PR_OUT; PR_OUT="$(AGENT_PRUNE_MIN_UPTIME=999999 agent-prune 2>&1)"; RC=$?
assert "agent-prune refuses right after the tmux server started" test $RC -eq 1
assert "… saying when it started"                grep -q -- "tmux server started" <<<"$PR_OUT"

typeset -gx AGENT_PRUNE_MIN_UPTIME=0
PR_OUT="$(agent-prune 2>&1)"; RC=$?
assert "agent-prune dry run exits 0"             test $RC -eq 0
assert "… lists p1 as orphaned"                  grep -q -- "^orphaned .* $PRUNE_SLUG_OF[p1] " <<<"$PR_OUT"
assert "… lists p2 as stale"                     grep -q -- "^stale .* $PRUNE_SLUG_OF[p2] " <<<"$PR_OUT"
refute "… keeps p3, missing but recent"          grep -q -- " $PRUNE_SLUG_OF[p3] " <<<"$PR_OUT"
refute "… does not list the live p4"             grep -q -- " $PRUNE_SLUG_OF[p4] " <<<"$PR_OUT"
assert "… and removes nothing"                   test -f "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.p2.conf"
refute "… with no progress line in captured output" grep -q -- "checking [0-9]*/" <<<"$PR_OUT"
assert "--days 0 lists the live p4 as idle"      grep -q -- "^idle .* $PRUNE_SLUG_OF[p4] " <<<"$(agent-prune --days 0 2>&1)"

agent-prune --apply </dev/null >/dev/null 2>"$BASE/prune-refused.err"; RC=$?
assert "--apply with no terminal refuses"        test $RC -eq 1
assert "… saying why"                            grep -q -- "no terminal to confirm" "$BASE/prune-refused.err"
assert "… leaving p2 registered"                 test -f "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.p2.conf"

PR_OUT="$(AGENT_TASK_CONFIRM=no agent-prune --apply </dev/null 2>&1)"; RC=$?
assert "--apply with AGENT_TASK_CONFIRM=no exits 0" test $RC -eq 0
refute "… unregisters the orphan p1"             test -f "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.p1.conf"
refute "… unregisters the stale p2"              test -f "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.p2.conf"
assert "… keeps the recent p3"                   test -f "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.p3.conf"
assert "… never touches the live p4"             ptmux has-session -t "=$PRUNE_SLUG_OF[p4]"
typeset -g PR_STAMP; PR_STAMP=$(grep -o -- '--restore [0-9-]*' <<<"$PR_OUT" | awk '{print $2}')
assert "… and names the backup to restore"       test -n "$PR_STAMP"
# Other rows can be pruned too: by now an earlier section has left t3's
# conf behind with its launchd agent unloaded, which is the `unloaded' group.
assert "the backup manifest holds the orphan p1"  grep -q -- "^orphaned	local.task.$TASK_LAUNCHD_SLUG.p1	" "$REG_DIR/pruned/$PR_STAMP/manifest.tsv"
assert "… and the stale p2"                       grep -q -- "^stale	local.task.$TASK_LAUNCHD_SLUG.p2	" "$REG_DIR/pruned/$PR_STAMP/manifest.tsv"

assert "--restore lists the backup"              grep -q -- "$PR_STAMP" <<<"$(agent-prune --restore 2>&1)"
agent-prune --restore "$PR_STAMP" >/dev/null 2>"$BASE/prune-restore.err"; RC=$?
assert "--restore STAMP exits 0"                 test $RC -eq 0
assert "… puts p2's registration back"           test -f "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.p2.conf"
assert "… says how to start the sessions"        grep -q -- "agent-relaunch claude --all" "$BASE/prune-restore.err"
agent-prune --restore "$PR_STAMP" >/dev/null 2>"$BASE/prune-restore2.err"
assert "restoring twice leaves existing rows alone" grep -q -- "registered again" "$BASE/prune-restore2.err"
unset AGENT_PRUNE_MIN_UPTIME

# 7. Clean exits. In a checkout of their own, so the one-per-checkout rule
# does not decide the relaunch:
#   e1  the agent exits 0 (the user quit it)  -> ended
#   e2  the agent exits 3 (a crash)           -> MISSING, relaunched
typeset -gA ENDED_SLUG_OF
typeset -g REPO4=$HOME_LOCAL/Repos/Claude_Smoke4.$$
mkdir -p -- "$REPO4" && git init -q -- "$REPO4"
cd "$REPO4" || exit 1
for t in e1 e2; do
  : > "$BASE/claude-exit-on-$t"
  claude-run $t "exit fixture $t" 2>/dev/null >/dev/null
  ENDED_SLUG_OF[$t]=$(task-name $t)
  wait_agent_ran "local.task.$TASK_LAUNCHD_SLUG.$t" || fail "$t's agent never finished its RunAtLoad pass"
done
typeset -g E1_LABEL=local.task.$TASK_LAUNCHD_SLUG.e1 E2_LABEL=local.task.$TASK_LAUNCHD_SLUG.e2
print 0 > "$BASE/claude-exit-now-e1"; print 3 > "$BASE/claude-exit-now-e2"
wait_gone() { local i; for i in {1..40}; do ptmux has-session -t "=$1" 2>/dev/null || return 0; sleep 0.25; done; return 1 }
assert "e1's agent exits and its session closes" wait_gone "$ENDED_SLUG_OF[e1]"
assert "e2's agent exits and its session closes" wait_gone "$ENDED_SLUG_OF[e2]"
assert "a clean exit (status 0) marks e1 ended"   test -s "$REG_DIR/$E1_LABEL.ended"
refute "a crash (status 3) leaves e2 unmarked"     test -e "$REG_DIR/$E2_LABEL.ended"
typeset -g ST_E; ST_E="$(NO_COLOR=1 claude-status 2>&1)"
assert "claude-status shows e1 as ended"          grep -q -- "$ENDED_SLUG_OF[e1] *ended" <<<"$ST_E"
assert "… and e2 as MISSING"                      grep -q -- "$ENDED_SLUG_OF[e2] *MISSING" <<<"$ST_E"

# The login relaunch runs the stored command with no shell of ours: its guard
# must leave an ended agent alone.
/bin/sh -c "$(_agent_agent_relaunch_cmd "$E1_LABEL")" >/dev/null 2>&1
refute "the stored relaunch command does not restart an ended agent" ptmux has-session -t "=$ENDED_SLUG_OF[e1]"

command rm -f -- "$BASE/claude-exit-on-e2" "$BASE/claude-exit-now-e2"
typeset -g RL_E; RL_E="$(claude-relaunch --all 2>&1)"
assert "claude-relaunch skips the ended e1"       grep -q -- "SKIPPED.*$ENDED_SLUG_OF[e1].*ended cleanly" <<<"$RL_E"
refute "… which stays down"                       ptmux has-session -t "=$ENDED_SLUG_OF[e1]"
assert "… while the crashed e2 comes back"        ptmux has-session -t "=$ENDED_SLUG_OF[e2]"
print "  note claude-relaunch with one ended and one crashed agent:"
print -r -- "$RL_E" | sed 's/^/       | /'

typeset -gx AGENT_PRUNE_MIN_UPTIME=0
assert "agent-prune lists e1 as ended"            grep -q -- "^ended .* $ENDED_SLUG_OF[e1] " <<<"$(agent-prune 2>&1)"
unset AGENT_PRUNE_MIN_UPTIME

# Starting the task again clears the mark; a killed session is not a quit.
command rm -f -- "$BASE/claude-exit-on-e1" "$BASE/claude-exit-now-e1"
claude-run e1 2>/dev/null >/dev/null
assert "claude-run on an ended task starts it"    ptmux has-session -t "=$ENDED_SLUG_OF[e1]"
refute "… and clears the ended mark"              test -e "$REG_DIR/$E1_LABEL.ended"
wait_agent_ran "$E1_LABEL" >/dev/null
ptmux kill-session -t "=$ENDED_SLUG_OF[e1]"
sleep 0.5
refute "a killed session is not marked ended"     test -e "$REG_DIR/$E1_LABEL.ended"
claude-rm e2 >/dev/null 2>&1
refute "claude-rm removes the mark with the row"  test -e "$REG_DIR/$E2_LABEL.ended"

# 7(a). Quitting the NEWEST session in a checkout must NOT unblock an older
# superseded MISSING sibling in the same checkout to resurrect on relaunch.
typeset -g REPO4B=$HOME_LOCAL/Repos/Claude_Smoke4b.$$
mkdir -p -- "$REPO4B" && git init -q -- "$REPO4B"
cd "$REPO4B" || exit 1
claude-run eold "older superseded fixture" 2>/dev/null >/dev/null
typeset -g EOLD_SLUG=$(task-name eold) EOLD_LABEL=local.task.$TASK_LAUNCHD_SLUG.eold
wait_agent_ran "$EOLD_LABEL" || fail "eold's agent never finished its RunAtLoad pass"
ptmux kill-session -t "=$EOLD_SLUG"
sleep 1.1
: > "$BASE/claude-exit-on-enew"
claude-run enew "newer quit fixture" 2>/dev/null >/dev/null
typeset -g ENEW_SLUG=$(task-name enew) ENEW_LABEL=local.task.$TASK_LAUNCHD_SLUG.enew
wait_agent_ran "$ENEW_LABEL" || fail "enew's agent never finished its RunAtLoad pass"
print 0 > "$BASE/claude-exit-now-enew"
assert "enew exits cleanly and closes"            wait_gone "$ENEW_SLUG"
assert "enew is marked ended"                     test -s "$REG_DIR/$ENEW_LABEL.ended"
refute "eold has no ended mark"                   test -e "$REG_DIR/$EOLD_LABEL.ended"
typeset -g RL_EB; RL_EB="$(claude-relaunch --all 2>&1)"
assert "relaunch skips the ended newer enew"      grep -q -- "SKIPPED.*$ENEW_SLUG.*ended cleanly" <<<"$RL_EB"
assert "… and skips older sibling eold (newer enew)" grep -q -- "SKIPPED.*$EOLD_SLUG.*$ENEW_LABEL" <<<"$RL_EB"
refute "… so older eold does NOT resurrect"       ptmux has-session -t "=$EOLD_SLUG"
refute "… and newer enew stays down"              ptmux has-session -t "=$ENEW_SLUG"
refute "login gate also refuses older eold"       claude-relaunch --check eold 2>/dev/null
claude-rm eold >/dev/null 2>&1
claude-rm enew >/dev/null 2>&1
cd "$REPO" || exit 1

# 7(b). A stored relaunch command the engine's CLI no longer accepts
# (2026-12-04). agy-run used to store `agy continue'; agy has no such
# subcommand and exits 2 on it, so every relaunch died in its pane, and
# agent-relaunch -- which saw the session exist for a moment -- said it was
# back. Three things are measured, in a checkout of their own:
#   * a new definition resumes with --continue;
#   * relaunching an OLD definition says the agent exited, with its status
#     and its own words, and names the repair;
#   * agent-repair rewrites the old definition and nothing else in it, after
#     which the relaunch works.
typeset -g REPO5=$HOME_LOCAL/Repos/Claude_Smoke5.$$
mkdir -p -- "$REPO5" && git init -q -- "$REPO5"
cd "$REPO5" || exit 1
agy-run rx </dev/null >/dev/null 2>&1
typeset -g RX_LABEL=local.task.$TASK_LAUNCHD_SLUG.rx RX_NAME; RX_NAME=$(task-name rx)
typeset -g RX_CONF=$REG_DIR/$RX_LABEL.conf
assert "agy-run starts rx"                               ptmux has-session -t "=$RX_NAME"
assert "agy's stored relaunch resumes with --continue"   grep -qF -- "'--continue'" "$RX_CONF"
refute "… not with the bare word agy rejects"            grep -qF -- "'continue'" "$RX_CONF"
assert "agy-help names the same resume form"             grep -qx -- '  resume: agy --continue' <<<"$(agy-help 2>&1)"

# Make it the definition an older agy-run wrote, everywhere it is stored.
typeset -g RX_STALE; RX_STALE=$(_agent_agent_relaunch_cmd "$RX_LABEL")
RX_STALE=${RX_STALE//--continue/continue}
wait_agent_ran "$RX_LABEL" >/dev/null 2>&1
_agent_conf_save "$RX_LABEL" agy rx "$RX_NAME" "$REPO5" "$RX_STALE"
(( HAS_LAUNCHD )) && { launchd-run rx --restart no -- /bin/sh -c "$RX_STALE" >/dev/null 2>&1; wait_agent_ran "$RX_LABEL" >/dev/null 2>&1 }
command touch -t 202601010000 -- "$RX_CONF"
typeset -g RX_AT RX_MT; RX_AT=$(_agent_agent_at "$REPO5" rx); RX_MT=$(_agent_agent_mtime "$RX_LABEL")
assert "the fixture has a start time to preserve"        test -n "$RX_AT"

# The settle window is raised for the fixture's sake only: it ends as soon as
# the session is gone, so this costs nothing here, and a slow pane shell on a
# loaded machine cannot outlast it and turn the report into "is back".
ptmux kill-session -t "=$RX_NAME"
typeset -g RX_OUT; RX_OUT="$(AGENT_RELAUNCH_SETTLE=20 agy-relaunch rx 2>&1)"
refute "relaunching the old definition does not report rx back" grep -q -- "$RX_NAME is back" <<<"$RX_OUT"
assert "… it says the agent did not stay"                grep -Eq -- "$RX_NAME (started and exited at once|did NOT come back)" <<<"$RX_OUT"
assert "… with its exit status"                          grep -q -- 'exit 2 at ' <<<"$RX_OUT"
assert "… and its own words from the pane"               grep -q -- 'unexpected argument "continue"' <<<"$RX_OUT"
assert "… and names the repair"                          grep -q -- 'agent-repair --apply' <<<"$RX_OUT"
refute "… the session is not there"                      ptmux has-session -t "=$RX_NAME"
assert "the failed-exit note is private"                 grep -q -- '^-rw-------' <<<"$(command ls -l -- "$REG_DIR/$RX_LABEL.failed" 2>&1)"
print "  note agy-relaunch on a definition that still says \`agy continue':"
print -r -- "$RX_OUT" | sed 's/^/       | /'

rx_last_cmd() { grep -- '^cmd=' "$REPO5/logs/rx.task" | tail -n 1 }
typeset -g RP_DRY; RP_DRY="$(agent-repair 2>&1)"; RC=$?
assert "agent-repair exits 0"                            test $RC -eq 0
assert "… lists rx and what would change"                grep -q -- "would rewrite $RX_LABEL ($RX_NAME) -- agy continue -> agy --continue" <<<"$RP_DRY"
assert "… and changes nothing without --apply"           grep -qF -- "'continue'" "$RX_CONF"
typeset -g RP_OUT; RP_OUT="$(agent-repair --apply 2>&1)"; RC=$?
assert "agent-repair --apply exits 0"                    test $RC -eq 0
assert "… rewrites the stored command"                   grep -qF -- "'--continue'" "$RX_CONF"
refute "… leaving no bare continue"                      grep -qF -- "'continue'" "$RX_CONF"
typeset -ga RP_BK; RP_BK=("$REG_DIR"/.repair-backup-*/"$RX_LABEL.conf"(N))
assert "… backs the old definition up first"             grep -qF -- "'continue'" "${RP_BK[1]:-/nonexistent}"
assert "… and changes nothing else in it" \
  test "$(sed "s/'continue'/'--continue'/" "${RP_BK[1]:-/nonexistent}" 2>/dev/null)" = "$(<"$RX_CONF")"
assert "… the task record's newest command is the new one" grep -qF -- "--continue" <<<"$(rx_last_cmd)"
assert "… the task's start time is the one it had"       test "$(_agent_agent_at "$REPO5" rx)" = "$RX_AT"
assert "… and so is the definition's mtime"              test "$(_agent_agent_mtime "$RX_LABEL")" = "$RX_MT"
reg_refute "… and no session was started"                ptmux has-session -t "=$RX_NAME"
assert "a second agent-repair finds nothing"             grep -q -- 'nothing to repair' <<<"$(agent-repair 2>&1)"
refute "agent-repair takes no other argument"            agent-repair --all

: > "$BASE/agy-argv.txt"
typeset -g RX_OUT2; RX_OUT2="$(agy-relaunch rx 2>&1)"
reg_assert "after the repair agy-relaunch brings rx back" grep -q -- "$RX_NAME is back" <<<"$RX_OUT2"
assert "… the session stays"                             ptmux has-session -t "=$RX_NAME"
reg_assert "… the relaunched agy got --continue"         wait_for_argv '--continue' "$BASE/agy-argv.txt"
reg_refute "… and the old failed-exit note is gone"      test -e "$REG_DIR/$RX_LABEL.failed"
agy-rm rx >/dev/null 2>&1
refute "agy-rm removes rx"                               ptmux has-session -t "=$RX_NAME"
cd "$REPO" || exit 1

# 7(c). The tmux server agents live on: what it inherits and what it records
# (2026-12-05). A server keeps the environment of the command that started it
# and gives it to every pane, so a confirm override exported by one caller
# became every agent's; and nothing recorded when a session closed.
cd "$REPO5" || exit 1
typeset -g SESS_LOG=$XDG_STATE_HOME/agent-jobs/sessions.log
assert "the session log is inside the scratch home"      test "${SESS_LOG#$HOME_LOCAL/}" != "$SESS_LOG"
assert "the server logs each session's close"            grep -qF -- "session-closed[42]" <<<"$(ptmux show-hooks -g 2>&1)"
assert "… and its creation"                              grep -qF -- "session-created[42]" <<<"$(ptmux show-hooks -g 2>&1)"
assert "… into the session log"                          grep -qF -- "$SESS_LOG" <<<"$(ptmux show-hooks -g 2>&1)"
wait_log() { local i; for i in {1..40}; do grep -qx -- "[0-9T:+-]* $1" "$SESS_LOG" 2>/dev/null && return 0; sleep 0.25; done; return 1 }
ptmux new-session -d -s "$SLUG-logprobe" 'sleep 30'
assert "a new session is logged as created"              wait_log "created $SLUG-logprobe"
ptmux kill-session -t "=$SLUG-logprobe"
assert "a killed session is logged as closed"            wait_log "closed $SLUG-logprobe"

# The override never reaches a child that could start the server ...
typeset -g TN_OUT; TN_OUT="$(
  export AGENT_TASK_CONFIRM=no CLAUDE_TASK_CONFIRM=no
  tmux() { sh -c 'printf "%s %s" "${AGENT_TASK_CONFIRM-unset}" "${CLAUDE_TASK_CONFIRM-unset}"' }
  _agent_tmux_new -d -s x; print -r -- " / $AGENT_TASK_CONFIRM")"
assert "_agent_tmux_new hides the confirm override from tmux" test "${TN_OUT% / *}" = "unset unset"
assert "… and the caller's shell keeps it"               test "${TN_OUT#* / }" = no

# ... including the one agent-relaunch kicks. The fixture is a definition
# whose stored command writes down what it was handed, then starts a session.
typeset -g ENVP_LABEL=local.task.$TASK_LAUNCHD_SLUG.envp ENVP_NAME; ENVP_NAME=$(task-name envp)
_agent_conf_save "$ENVP_LABEL" claude envp "$ENVP_NAME" "$REPO5" \
  "printf '%s' \"\${AGENT_TASK_CONFIRM-unset}\" > '$BASE/envp.txt'; '${commands[tmux]}' new-session -d -s '$ENVP_NAME' 'sleep 30'"
if (( HAS_LAUNCHD )); then
  skip "agent-relaunch hides the confirm override from the command it kicks" "registry-only: launchd runs the plist, with its own environment"
else
  ( export AGENT_TASK_CONFIRM=no; claude-relaunch envp ) >/dev/null 2>&1
  assert "agent-relaunch hides the confirm override from the command it kicks" test "$(cat "$BASE/envp.txt" 2>/dev/null)" = unset
fi
ptmux kill-session -t "=$ENVP_NAME" >/dev/null 2>&1
command rm -f -- "$REG_DIR/$ENVP_LABEL.conf"

# A server that already carries the leak is cleaned by the next agent verb.
ptmux set-environment -g AGENT_TASK_CONFIRM no
ptmux set-environment -g JOB_AGENT_ENGINE claude
agy-run rx </dev/null >/dev/null 2>&1
refute "a leaked confirm override is removed from the server" grep -q -- '^AGENT_TASK_CONFIRM=' <<<"$(ptmux show-environment -g 2>&1)"
refute "… and so is another session's engine marker"     grep -q -- '^JOB_AGENT_ENGINE=' <<<"$(ptmux show-environment -g 2>&1)"
agy-rm rx >/dev/null 2>&1
assert "the removed session's close is in the log too"   wait_log "closed $RX_NAME"
cd "$REPO" || exit 1

# 7(d). Exit notes for definitions written before them (2026-12-05).
# agent-repair's second rule. A definition keeps the session command it was
# registered with, so one older than the exit wrapper never records how its
# agent went: obsidian-drift-fable closed on 2026-12-04 and whether it quit or
# was killed could not be told. Three old forms are rebuilt from definitions
# agent-run writes today:
#   g0  bare: no wrapper, no ended check, no login gate
#   g2  the wrapper that marks a clean exit only
#   g3  a wrapper nothing here ever wrote (conf only)
# and measured: the first two become today's form with nothing else changed
# (g0 without the login gate, which a repair does not add), g3 is named and
# left alone, and a session started from the repaired g0 leaves the notes.
typeset -g REPO6=$HOME_LOCAL/Repos/Claude_Smoke6.$$
mkdir -p -- "$REPO6" && git init -q -- "$REPO6"
login_gate() { print -r -- "${(qq):-${_AGENT_TASKS_FILE:h}/bin/agent-login-check} 'claude' ${(qq)1} || exit 0; " }
# old_generation KIND LABEL NAME CMD: CMD, as an older agent-run stored it.
old_generation() {
  local kind=$1 label=$2 task=$3 cmd=$4 token argv pane
  _agent_pane_token "$cmd" || return 1
  token=$REPLY; argv=${${(Q)token}%%'; rc=$?; '*}
  case $kind in
    bare)    pane=$argv; cmd=${cmd/"$(_agent_ended_guard "$label")$(login_gate "$task")"/} ;;
    marker)  pane="$argv; rc=\$?; [ \"\$rc\" -eq 0 ] && [ ! -e ${(qq):-$REG_DIR/.hibernating} ] && date '+%Y-%m-%dT%H:%M:%S%z' > ${(qq):-$REG_DIR/$label.ended}; exit \"\$rc\"" ;;
    unknown) pane="$argv; rc=\$?; echo \"\$rc\" >/dev/null; exit \"\$rc\"" ;;
  esac
  print -r -- "${cmd/"$token"/${(qq)pane}}"
}
wait_file() { local i; for i in {1..40}; do [[ -s $1 ]] && return 0; sleep 0.25; done; return 1 }

cd "$REPO6" || exit 1
: > "$BASE/claude-exit-on-g0"
claude-run g0 "exit-notes fixture" >/dev/null 2>&1
typeset -g G0_LABEL=local.task.$TASK_LAUNCHD_SLUG.g0 G0_NAME; G0_NAME=$(task-name g0)
wait_agent_ran "$G0_LABEL" >/dev/null 2>&1
typeset -g G0_NOW G0_BARE G0_GATE; G0_NOW=$(_agent_agent_relaunch_cmd "$G0_LABEL"); G0_GATE=$(login_gate g0)
G0_BARE=$(old_generation bare "$G0_LABEL" g0 "$G0_NOW")
assert "today's definition has the notes wrapper"        grep -qF -- "$G0_LABEL.failed" <<<"$G0_NOW"
assert "… and the login gate"                            grep -qF -- "$G0_GATE" <<<"$G0_NOW"
refute "the bare fixture has no wrapper"                 grep -qF -- 'rc=$?' <<<"$G0_BARE"
refute "… no ended check"                                grep -qF -- '.ended' <<<"$G0_BARE"
refute "… and no login gate"                             grep -qF -- 'agent-login-check' <<<"$G0_BARE"
_agent_conf_save "$G0_LABEL" claude g0 "$G0_NAME" "$REPO6" "$G0_BARE"
(( HAS_LAUNCHD )) && { launchd-run g0 --restart no -- /bin/sh -c "$G0_BARE" >/dev/null 2>&1; wait_agent_ran "$G0_LABEL" >/dev/null 2>&1 }
command touch -t 202601010000 -- "$REG_DIR/$G0_LABEL.conf"
typeset -g G0_AT G0_MT; G0_AT=$(_agent_agent_at "$REPO6" g0); G0_MT=$(_agent_agent_mtime "$G0_LABEL")

# The gap, measured: a session started from the bare definition fails and
# nothing is written.
ptmux kill-session -t "=$G0_NAME"; wait_gone "$G0_NAME"
claude-relaunch g0 >/dev/null 2>&1
reg_assert "a session starts from the bare definition"   ptmux has-session -t "=$G0_NAME"
print 3 > "$BASE/claude-exit-now-g0"
assert "… its agent fails and the session closes"        wait_gone "$G0_NAME"
sleep 0.5
reg_refute "… and no failed-exit note is left: the gap"  test -e "$REG_DIR/$G0_LABEL.failed"
command rm -f -- "$BASE/claude-exit-now-g0"

cd "$REPO5" || exit 1
claude-run g2 >/dev/null 2>&1
typeset -g G2_LABEL=local.task.$TASK_LAUNCHD_SLUG.g2 G2_NAME; G2_NAME=$(task-name g2)
wait_agent_ran "$G2_LABEL" >/dev/null 2>&1
typeset -g G2_NOW G2_OLD; G2_NOW=$(_agent_agent_relaunch_cmd "$G2_LABEL")
G2_OLD=$(old_generation marker "$G2_LABEL" g2 "$G2_NOW")
assert "the marker fixture marks a clean exit"           grep -qF -- "&& [ ! -e " <<<"$G2_OLD"
refute "… and records no failed one"                     grep -qF -- '.failed' <<<"$G2_OLD"
_agent_conf_save "$G2_LABEL" claude g2 "$G2_NAME" "$REPO5" "$G2_OLD"
(( HAS_LAUNCHD )) && { launchd-run g2 --restart no -- /bin/sh -c "$G2_OLD" >/dev/null 2>&1; wait_agent_ran "$G2_LABEL" >/dev/null 2>&1 }
typeset -g G3_LABEL=local.task.$TASK_LAUNCHD_SLUG.g3 G3_CMD; G3_CMD=$(old_generation unknown "$G2_LABEL" g2 "$G2_NOW")
_agent_conf_save "$G3_LABEL" claude g3 "$(task-name g3)" "$REPO5" "$G3_CMD"

typeset -g GN_DRY; GN_DRY="$(agent-repair 2>&1)"
assert "agent-repair lists the bare definition" \
  grep -qF -- "would rewrite $G0_LABEL ($G0_NAME) -- exit notes added, with the check that leaves a quit agent down" <<<"$GN_DRY"
assert "… and the one with the old wrapper" \
  grep -qF -- "would rewrite $G2_LABEL ($G2_NAME) -- exit notes updated (a failed exit is recorded too)" <<<"$GN_DRY"
reg_assert "… and names the one it cannot read"          grep -qF -- "LEFT ALONE $G3_LABEL " <<<"$GN_DRY"
assert "… changing nothing without --apply"              test "$(_agent_agent_relaunch_cmd "$G0_LABEL")" = "$G0_BARE"
typeset -g GN_OUT; GN_OUT="$(agent-repair --apply 2>&1)"; RC=$?
assert "agent-repair --apply exits 0"                    test $RC -eq 0
assert "the old wrapper becomes exactly what agent-run writes today" \
  test "$(_agent_agent_relaunch_cmd "$G2_LABEL")" = "$G2_NOW"
assert "the bare definition becomes the same, less the login gate" \
  test "$(_agent_agent_relaunch_cmd "$G0_LABEL")" = "${G0_NOW/"$G0_GATE"/}"
refute "… which a repair does not add"                   grep -qF -- 'agent-login-check' <<<"$(_agent_agent_relaunch_cmd "$G0_LABEL")"
assert "… the result is valid sh"                        /bin/sh -n -c "$(_agent_agent_relaunch_cmd "$G0_LABEL")"
reg_assert "the definition it cannot read is as it was"  test "$(_agent_agent_relaunch_cmd "$G3_LABEL")" = "$G3_CMD"
typeset -ga GN_BK; GN_BK=("$REG_DIR"/.repair-backup-*/"$G0_LABEL.conf"(N))
assert "… the bare definition is backed up first"        grep -qF -- "relaunch=$G0_BARE" "${GN_BK[-1]:-/nonexistent}"
assert "… the task's start time is the one it had"       test "$(_agent_agent_at "$REPO6" g0)" = "$G0_AT"
assert "… and so is the definition's mtime"              test "$(_agent_agent_mtime "$G0_LABEL")" = "$G0_MT"
assert "… it says when a rewrite takes effect"           grep -q -- 'takes effect at its next relaunch' <<<"$GN_OUT"
refute "a second agent-repair has nothing to rewrite"    grep -q -- 'would rewrite' <<<"$(agent-repair 2>&1)"
print "  note agent-repair over a bare, an old and an unreadable definition:"
print -r -- "$GN_DRY" | sed 's/^/       | /'

# What the repair is for: the next session started from g0 leaves the notes.
cd "$REPO6" || exit 1
claude-relaunch g0 >/dev/null 2>&1
reg_assert "after the repair g0 relaunches"              ptmux has-session -t "=$G0_NAME"
print 3 > "$BASE/claude-exit-now-g0"
assert "… its agent fails and the session closes"        wait_gone "$G0_NAME"
reg_assert "… and this time a failed-exit note is left"  wait_file "$REG_DIR/$G0_LABEL.failed"
reg_assert "… with the agent's status"                   grep -qx -- 'exit 3' "$REG_DIR/$G0_LABEL.failed"
command rm -f -- "$BASE/claude-exit-now-g0"
claude-relaunch g0 >/dev/null 2>&1
reg_assert "g0 relaunches again"                         ptmux has-session -t "=$G0_NAME"
print 0 > "$BASE/claude-exit-now-g0"
assert "… its agent quits and the session closes"        wait_gone "$G0_NAME"
reg_assert "… and the quit is marked"                    wait_file "$REG_DIR/$G0_LABEL.ended"
# The check the repair put in front: with no exit pending, a session started
# now would stay, so its absence is the check's doing.
command rm -f -- "$BASE/claude-exit-now-g0"
/bin/sh -c "$(_agent_agent_relaunch_cmd "$G0_LABEL")" >/dev/null 2>&1
reg_refute "the repaired command leaves a quit agent down" ptmux has-session -t "=$G0_NAME"

claude-rm g0 >/dev/null 2>&1
cd "$REPO5" || exit 1
claude-rm g2 >/dev/null 2>&1
command rm -f -- "$REG_DIR/$G3_LABEL.conf" "$BASE/claude-exit-on-g0" "$BASE/claude-exit-now-g0"
refute "claude-rm removes g0 and g2"                     grep -q -- "^$G0_NAME\$\|^$G2_NAME\$" <<<"$(ptmux list-sessions -F '#S' 2>&1)"
cd "$REPO" || exit 1

# 8. Definitions only launchd knows about (macOS). An agent with a plist but
# no registry conf used to vanish from every agent-* command: the readers
# declared `local path', which replaced $PATH, so `command plutil' failed.
if (( HAS_LAUNCHD )); then
  cd "$REPO4" || exit 1
  claude-run q1 "plist only" 2>/dev/null >/dev/null
  ENDED_SLUG_OF[q1]=$(task-name q1)
  command rm -f -- "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.q1.conf"
  assert "an agent with only a plist is listed"   grep -q -- "$ENDED_SLUG_OF[q1] *up" <<<"$(NO_COLOR=1 claude-status 2>&1)"
  claude-rm q1 >/dev/null 2>"$BASE/rm-q1.err"; RC=$?
  assert "… and claude-rm removes it"             test $RC -eq 0
  refute "… plist and all"                        test -f "$HOME_LOCAL/Library/LaunchAgents/local.task.$TASK_LAUNCHD_SLUG.q1.plist"
  cd "$REPO" || exit 1

  # A registry conf whose launchd agent is not loaded: listed by agent-prune
  # (nothing else shows it) and removable.
  _agent_conf_save "local.task.$TASK_LAUNCHD_SLUG.u1" claude u1 "$SLUG-u1" "$REPO" "true"
  PR_OUT="$(AGENT_PRUNE_MIN_UPTIME=0 agent-prune 2>&1)"
  assert "agent-prune lists an unloaded definition" grep -q -- "^unloaded .* $SLUG-u1 " <<<"$PR_OUT"
  AGENT_PRUNE_MIN_UPTIME=0 AGENT_TASK_CONFIRM=no agent-prune --apply </dev/null >/dev/null 2>&1
  refute "… and --apply removes it"               test -f "$REG_DIR/local.task.$TASK_LAUNCHD_SLUG.u1.conf"
else
  skip "plist-only agents (no launchd here)"
  skip "unloaded definitions (no launchd here)"
fi

# 9. Shared checkouts: the worktree step of agent-prune. A machine pair from a
# test inventory shares $HOME_LOCAL/Repos. R6 there holds two stale worktree
# records: w1 under R6 itself (this side's, prunable) and w2 at a path outside
# R6 and its parent (another machine's, as far as the safe prune can tell).
typeset -g SHARED_TOML=$BASE/machines.toml
print -r -- "[shared.test-pair]
machines = [\"testbox\", \"otherbox\"]
dirs = [\"$HOME_LOCAL/Repos\"]" > "$SHARED_TOML"
typeset -g R6=$HOME_LOCAL/Repos/Claude_Smoke6.$$
mkdir -p -- "$R6" "$BASE/elsewhere" && git -C "$R6" init -q \
  && git -C "$R6" -c commit.gpgsign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$R6" worktree add -q "$R6/.claude/worktrees/w1" -b w1 2>/dev/null
git -C "$R6" worktree add -q "$BASE/elsewhere/w2" -b w2 2>/dev/null
command rm -rf -- "$R6/.claude/worktrees/w1" "$BASE/elsewhere/w2"
_agent_conf_save "local.task.$TASK_LAUNCHD_SLUG.w6" claude w6 "$SLUG-w6" "$R6" "true"
assert "fixture: R6 has both worktree records" test -d "$R6/.git/worktrees/w1" -a -d "$R6/.git/worktrees/w2"

typeset -gx SHARED_DIRS_FILE=$SHARED_TOML SHARED_DIRS_SELF=testbox AGENT_PRUNE_MIN_UPTIME=0
PR_OUT="$(agent-prune 2>&1)"
assert "agent-prune finds the stale record in a shared repo" grep -q -- "Claude_Smoke6.$$: 1 stale worktree record(s)" <<<"$PR_OUT"
assert "… says who the repo is shared with"   grep -q -- "with otherbox" <<<"$PR_OUT"
assert "… and that --apply offers the safe prune" grep -q -- "agent-prune --apply offers to clear" <<<"$PR_OUT"
assert "… while the dry run removes nothing"  test -d "$R6/.git/worktrees/w1"
AGENT_TASK_CONFIRM=no agent-prune --apply </dev/null >"$BASE/prune-wt.out" 2>&1
refute "--apply clears this side's stale record" test -d "$R6/.git/worktrees/w1"
assert "… and keeps the other machine's"       test -d "$R6/.git/worktrees/w2"
_agent_conf_save "local.task.$TASK_LAUNCHD_SLUG.w7" claude w7 "$SLUG-w7" "$R6" "true"
git -C "$R6" worktree add -q "$R6/.claude/worktrees/w3" -b w3 2>/dev/null; command rm -rf -- "$R6/.claude/worktrees/w3"
PR_OUT="$(SHARED_DIRS_SELF=lonebox agent-prune 2>&1)"
refute "on a machine in no pair the worktree step is silent" grep -q -- "stale worktree record" <<<"$PR_OUT"
unset SHARED_DIRS_FILE SHARED_DIRS_SELF AGENT_PRUNE_MIN_UPTIME
_agent_prune_remove "local.task.$TASK_LAUNCHD_SLUG.w7" >/dev/null 2>&1

# 13. Task ids, the TBD placeholder and WORD+.
# A checkout of its own, so the one-conversation-per-checkout rule of the
# earlier sections has nothing to say about the kick below.
typeset -g REPO7=$HOME_LOCAL/Repos/Claude_Smoke7.$$ SLUG7=claude-smoke7-$$
mkdir -p -- "$REPO7" && git init -q -- "$REPO7" && cd "$REPO7" || exit 1
typeset -g I1_LABEL=local.task.$TASK_LAUNCHD_SLUG.i1
typeset -g TASK_IDS="$WT/bin/session-ids"
task_opt() { ptmux show-options -qv -t "=$1:" @session-id 2>/dev/null }
conf_id() { _agent_conf_get "$REG_DIR/$1.conf" id }

claude-run i1 >/dev/null 2>&1
typeset -g I1_ID="$(conf_id "$I1_LABEL")"
assert "a new task's record holds an id"            test -n "$I1_ID"
assert "… of the form t-xxxx"                      eval '[[ $I1_ID == t-[a-z0-9][a-z0-9][a-z0-9][a-z0-9] ]]'
assert "… the session carries the same id"         test "$(task_opt "$SLUG7-i1")" = "$I1_ID"
assert "… and the relaunch command sets it again"  eval '[[ "$(_agent_agent_relaunch_cmd "$I1_LABEL")" == *"@session-id '\''$I1_ID'\''"* ]]'
claude-run i1 >/dev/null 2>&1
assert "refreshing a running task keeps its id"     test "$(conf_id "$I1_LABEL")" = "$I1_ID"

# The reboot: the recreated session must be the same task.
wait_agent_ran "$I1_LABEL" >/dev/null 2>&1
ptmux kill-session -t "=$SLUG7-i1"
kick_agent "$I1_LABEL"
for i in {1..20}; do [[ -n "$(task_opt "$SLUG7-i1")" ]] && break; sleep 0.5; done
assert "a relaunched session comes back with its id" test "$(task_opt "$SLUG7-i1")" = "$I1_ID"

claude-run i2 >/dev/null 2>&1
typeset -g I2_ID="$(conf_id "local.task.$TASK_LAUNCHD_SLUG.i2")"
assert "a second task gets an id of its own"        eval '[[ -n $I2_ID && $I2_ID != $I1_ID ]]'

# session-ids reads the same private server and scratch registry through the
# environment this suite exports.
typeset -g IDS_OUT="$("$TASK_IDS" --all --tsv 2>&1)"
assert "session-ids lists the task by id and name"      grep -q -- "^$I1_ID	$SLUG7-i1	" <<<"$IDS_OUT"
assert "session-ids resolve takes the id"              test "$("$TASK_IDS" resolve "$I1_ID" 2>/dev/null)" = "$I1_ID	$SLUG7-i1	up"
assert "… and the session name"                    test "$("$TASK_IDS" resolve "$SLUG7-i2" 2>/dev/null | cut -f1)" = "$I2_ID"
assert "… and the task"                            test "$("$TASK_IDS" resolve i2 2>/dev/null | cut -f1)" = "$I2_ID"
"$TASK_IDS" resolve no-such-task >/dev/null 2>&1; RC=$?
assert "… and exits 1 for a name nothing has"      test $RC -eq 1

# A task from before ids existed: no id in the record, none on the session.
command sed -i.bak '/^id=/d' "$REG_DIR/$I1_LABEL.conf" && command rm -f "$REG_DIR/$I1_LABEL.conf.bak"
ptmux set-option -u -t "=$SLUG7-i1:" @session-id
refute "fixture: i1 has no id any more"            test -n "$(conf_id "$I1_LABEL")$(task_opt "$SLUG7-i1")"
claude-run i1 >/dev/null 2>&1
assert "an older task gets an id the next time agent-run touches it" test -n "$(conf_id "$I1_LABEL")"
assert "… on its running session too"              test "$(task_opt "$SLUG7-i1")" = "$(conf_id "$I1_LABEL")"
# A rewrite that knows nothing of ids (agent-repair's call shape) keeps it.
I1_ID="$(conf_id "$I1_LABEL")"
_agent_conf_save "$I1_LABEL" claude i1 "$SLUG7-i1" "$REPO7" "true"
assert "a rewrite without an id keeps the id"      test "$(conf_id "$I1_LABEL")" = "$I1_ID"

# No NAME: the placeholder, numbered only when it is taken.
claude-run >/dev/null 2>"$BASE/tbd1.err"; RC=$?
assert "claude-run with no task starts a task"      test $RC -eq 0
assert "… named TBD-claude"                        ptmux has-session -t "=$SLUG7-TBD-claude"
assert "… and says which name it took"             grep -q "TBD-claude" "$BASE/tbd1.err"
claude-run >/dev/null 2>&1
assert "a second one is TBD-claude2"               ptmux has-session -t "=$SLUG7-TBD-claude2"
refute "… and nothing was numbered before it had to be" ptmux has-session -t "=$SLUG7-TBD-claude1"

# WORD+: the first free name of WORD. Without the plus, as before.
claude-run TBD-sonnet+ >/dev/null 2>&1
assert "WORD+ takes WORD when it is free"          ptmux has-session -t "=$SLUG7-TBD-sonnet"
claude-run TBD-sonnet+ >/dev/null 2>&1
assert "… then WORD2"                              ptmux has-session -t "=$SLUG7-TBD-sonnet2"
typeset -g ATT_BEFORE="$(wc -l < "$BASE/attach.txt")"
claude-run TBD-sonnet >/dev/null 2>&1
refute "the same word without the plus starts nothing new" ptmux has-session -t "=$SLUG7-TBD-sonnet3"
assert "… it returns to the session of that name"  test "$(wc -l < "$BASE/attach.txt")" -eq $(( ATT_BEFORE + 1 ))
# Taken also means a notes or record file of that name, whatever its case.
mkdir -p "$REPO7/logs" && : > "$REPO7/logs/Zed.notes.md"
claude-run zed+ >/dev/null 2>&1
refute "a name whose notes file exists in another case is not free" ptmux has-session -t "=$SLUG7-zed"
assert "… the next one is taken instead"           ptmux has-session -t "=$SLUG7-zed2"
claude-run 'bad name+' >/dev/null 2>&1; RC=$?
assert "WORD+ still refuses a word that is not a task name" test $RC -ne 0

# 14. task-rename: the word changes, the id and everything keyed on the name follow.
# A checkout of its own again.
typeset -g REPO8=$HOME_LOCAL/Repos/Claude_Smoke8.$$ SLUG8=claude-smoke8-$$
mkdir -p -- "$REPO8/logs" && git init -q -- "$REPO8" && cd "$REPO8" || exit 1
typeset -g L8=local.task.$TASK_LAUNCHD_SLUG
sess_env() { ptmux show-environment -t "=$1" TASK_NAME 2>/dev/null }

claude-run ren >/dev/null 2>&1
typeset -g REN_ID="$(conf_id "$L8.ren")"
typeset -g REN_CMD0="$(_agent_conf_get "$REG_DIR/$L8.ren.conf" relaunch)"
print -r -- "# the ren headline" > "$REPO8/logs/ren.notes.md"
wait_agent_ran "$L8.ren" >/dev/null 2>&1

task-rename --dry-run ren icons >/dev/null 2>&1; RC=$?
assert "task-rename --dry-run succeeds"                test $RC -eq 0
assert "… and leaves the session alone"               ptmux has-session -t "=$SLUG8-ren"
assert "… and the record"                             test -f "$REG_DIR/$L8.ren.conf"

task-rename ren icons >/dev/null 2>"$BASE/rename1.err"; RC=$?
assert "task-rename renames a running agent task"       test $RC -eq 0
assert "… the session carries the new name"           ptmux has-session -t "=$SLUG8-icons"
refute "… and not the old one"                        ptmux has-session -t "=$SLUG8-ren"
assert "… the record moved to the new label"          test -f "$REG_DIR/$L8.icons.conf"
refute "… and the old record is gone"                 test -e "$REG_DIR/$L8.ren.conf"
assert_registered "$L8.icons"
ld_refute "… and the old launchd agent is unloaded"   launchctl print "gui/$(id -u)/$L8.ren"
assert "… the id did not change"                      test "$(conf_id "$L8.icons")" = "$REN_ID"
assert "… the session still carries it"               test "$(task_opt "$SLUG8-icons")" = "$REN_ID"
assert "… the record names the new session and task"  eval '[[ "$(_agent_conf_get "$REG_DIR/$L8.icons.conf" name)/$(_agent_conf_get "$REG_DIR/$L8.icons.conf" task)" == "$SLUG8-icons/icons" ]]'
assert "… the session's TASK_NAME is the new task"     test "$(sess_env "$SLUG8-icons")" = "TASK_NAME=icons"
typeset -g REN_CMD="$(_agent_conf_get "$REG_DIR/$L8.icons.conf" relaunch)"
assert "… the relaunch command starts the new name"   eval '[[ $REN_CMD == *"new-session -d -s '\''$SLUG8-icons'\'' "* ]]'
refute "… and names the old session nowhere"          eval '[[ $REN_CMD == *"$SLUG8-ren"* ]]'
assert "… it writes its exit notes to the new label"  eval '[[ $REN_CMD == *"/$L8.icons.ended"* && $REN_CMD != *"/$L8.ren.ended"* ]]'
typeset -g REN_WANT=$REN_CMD0 A B
for A B in "$SLUG8-ren" "$SLUG8-icons" "$L8.ren." "$L8.icons." "TASK_NAME=ren'" "TASK_NAME=icons'" "' 'ren' ||" "' 'icons' ||"; do
  REN_WANT=${REN_WANT//$A/$B}
done
assert "… and the rest of it is byte for byte what it was" test "$REN_CMD" = "$REN_WANT"
assert "… and it is still a command sh can read"      ${commands[sh]:-/bin/sh} -n -c "$REN_CMD"
assert "… it asks the login gate about the new task"  eval '[[ $REN_CMD == *"'\'' '\''icons'\'' || exit 0; "* ]]'
assert "… the notes file moved with it"               grep -q "the ren headline" "$REPO8/logs/icons.notes.md"
refute "… away from the old task"                     test -e "$REPO8/logs/ren.notes.md"
assert "… and the task record"                         test -f "$REPO8/logs/icons.task"
refute "… away from the old task too"                 test -e "$REPO8/logs/ren.task"
assert "… the old definition was backed up"           eval '[[ -n "$(print -l "$REG_DIR"/.rename-backup-*/"$L8.ren.conf"(N))" ]]'
assert "… and it says the running agent keeps the old TASK_NAME" grep -q "TASK_NAME=ren" "$BASE/rename1.err"

# The shell around the running agent was started with the OLD exit-note path.
assert "the old exit-note path is a link to the new one" test -L "$REG_DIR/$L8.ren.ended"
print -r -- "2026-12-06T00:00:00+0000" > "$REG_DIR/$L8.ren.ended"
assert "a quit written to the old path is read as a quit of the renamed task" _agent_ended_at "$L8.icons"
command rm -f -- "$REG_DIR/$L8.icons.ended"
# … and the old word is not free while that session runs.
claude-run ren+ >/dev/null 2>&1
refute "the old word is not reused while the renamed session runs" test -f "$REG_DIR/$L8.ren.conf"
assert "… WORD+ takes the next one"                   ptmux has-session -t "=$SLUG8-ren2"

# The reboot: one session, the new name, the same id.
wait_agent_ran "$L8.icons" >/dev/null 2>&1
ptmux kill-session -t "=$SLUG8-icons"
kick_agent "$L8.icons"
for i in {1..20}; do [[ -n "$(task_opt "$SLUG8-icons")" ]] && break; sleep 0.5; done
assert "after a rename the relaunch brings the task back under the new name" ptmux has-session -t "=$SLUG8-icons"
assert "… with the same id"                           test "$(task_opt "$SLUG8-icons")" = "$REN_ID"
refute "… and nothing comes back under the old name"  ptmux has-session -t "=$SLUG8-ren"

# A name that is in use: nothing changes.
task-rename ren2 icons >/dev/null 2>"$BASE/rename2.err"; RC=$?
assert "a taken name is refused"                      test $RC -ne 0
assert "… and says nothing was changed"               grep -q "Nothing was changed" "$BASE/rename2.err"
assert "… the task keeps its session"                  ptmux has-session -t "=$SLUG8-ren2"
assert "… and its record"                             test -f "$REG_DIR/$L8.ren2.conf"
: > "$REPO8/logs/Zed.notes.md"
task-rename ren2 zed >/dev/null 2>&1; RC=$?
assert "a notes file of that name in another case counts as taken" test $RC -ne 0
task-rename ren2 'bad name' >/dev/null 2>&1; RC=$?
assert "a word that is not a task name is refused"    test $RC -ne 0
task-rename ren2 ren2 >/dev/null 2>&1; RC=$?
assert "the name it already has is refused"           test $RC -ne 0
task-rename no-such-task x >/dev/null 2>&1; RC=$?
assert "a task nothing is named is refused"            test $RC -ne 0

# WORD+ and resolving by id.
task-rename ren2 icons+ >/dev/null 2>&1
assert "NEWWORD+ takes the first free name"           ptmux has-session -t "=$SLUG8-icons2"
typeset -g REN2_ID="$(conf_id "$L8.icons2")"
task-rename "$REN2_ID" byid >/dev/null 2>&1; RC=$?
assert "a task is renamed by its id"                   eval '(( RC == 0 )) && ptmux has-session -t "=$SLUG8-byid"'
task-rename "${HOST%%.*}/$REN2_ID" byhost >/dev/null 2>&1
assert "… and by HOST/id on this host"                ptmux has-session -t "=$SLUG8-byhost"
task-rename "elsewhere/$REN2_ID" nope >/dev/null 2>&1; RC=$?
assert "… and not by another host's id"               eval '(( RC != 0 )) && ptmux has-session -t "=$SLUG8-byhost"'
assert "session-ids shows the new name beside the old id" test "$("$TASK_IDS" resolve "$REN2_ID" 2>/dev/null)" = "$REN2_ID	$SLUG8-byhost	up"

# Back to a name it had: its own link does not block it.
task-rename icons ren >/dev/null 2>&1; RC=$?
assert "a task can be renamed back to a word it had"   eval '(( RC == 0 )) && ptmux has-session -t "=$SLUG8-ren"'
refute "… its own exit-note path is a file again, not a link" test -L "$REG_DIR/$L8.ren.ended"
assert "… and the name it left links to it"           test "$(command readlink "$REG_DIR/$L8.icons.ended")" = "$L8.ren.ended"

# A pinned conversation stays pinned.
_agent_conf_save "$L8.ren" claude ren "$SLUG8-ren" "$REPO8" "$(_agent_conf_get "$REG_DIR/$L8.ren.conf" relaunch)" conv-1234
task-rename ren pinned >/dev/null 2>&1
assert "a renamed task keeps its pinned conversation"  test "$(_agent_conf_get "$REG_DIR/$L8.pinned.conf" conversation)" = conv-1234

# A task whose session is not running: the definition and files move, nothing starts.
wait_agent_ran "$L8.byhost" >/dev/null 2>&1
ptmux kill-session -t "=$SLUG8-byhost"
task-rename byhost parked >/dev/null 2>&1; RC=$?
assert "a task that is not running is renamed"         eval '(( RC == 0 )) && [[ -f $REG_DIR/$L8.parked.conf && ! -e $REG_DIR/$L8.byhost.conf ]]'
reg_assert "… and no session is started for it"       eval '! ptmux has-session -t "=$SLUG8-parked" 2>/dev/null'
refute "… and no exit-note link is left for it"       test -L "$REG_DIR/$L8.byhost.ended"

# A record whose command this verb cannot read is left alone.
_agent_conf_save "$L8.odd" claude odd "$SLUG8-odd" "$REPO8" "true"
task-rename odd even >/dev/null 2>&1; RC=$?
assert "a record with an unreadable command is refused" test $RC -ne 0
assert "… and left as it was"                         test -f "$REG_DIR/$L8.odd.conf"
command rm -f -- "$REG_DIR/$L8.odd.conf"

# A session that is not an agent (tmux-new): the name, TASK_NAME and notes.
ptmux new-session -d -s "$SLUG8-plain" -c "$REPO8"
print -r -- "# plain headline" > "$REPO8/logs/plain.notes.md"
task-rename plain sorted >/dev/null 2>&1; RC=$?
assert "a plain session is renamed by its task"       eval '(( RC == 0 )) && ptmux has-session -t "=$SLUG8-sorted"'
assert "… its TASK_NAME set"                           test "$(sess_env "$SLUG8-sorted")" = "TASK_NAME=sorted"
assert "… its notes moved"                            test -f "$REPO8/logs/sorted.notes.md"
ptmux new-session -d -s "handmade-$$" -c "$REPO8"
task-rename "handmade-$$" other >/dev/null 2>&1; RC=$?
assert "a hand-named session is refused"              eval '(( RC != 0 )) && ptmux has-session -t "=handmade-$$"'
ptmux kill-session -t "=handmade-$$"; ptmux kill-session -t "=$SLUG8-sorted"

# Removing the task removes the links that pointed at its exit notes.
assert "fixture: links point at the renamed tasks' exit notes" eval '[[ -n "$(print -l "$REG_DIR"/*.ended(N@))" ]]'
claude-rm pinned >/dev/null 2>&1
refute "claude-rm removes the links to the task's exit notes" eval '[[ "$(command readlink "$REG_DIR"/*.ended(N@) "$REG_DIR"/*.failed(N@))" == *"$L8.pinned."* ]]'
claude-rm parked >/dev/null 2>&1
refute "… and once every renamed task is removed no link is left" eval '[[ -n "$(print -l "$REG_DIR"/*.ended(N@) "$REG_DIR"/*.failed(N@))" ]]'

# 15. agent-assign-ids: tasks registered before ids existed get one, in bulk.
# Two such tasks: the record without `id=', the relaunch command without the
# @session-id step, the session without the option.
typeset -g REPO9=$HOME_LOCAL/Repos/Claude_Smoke9.$$ SLUG9=claude-smoke9-$$
mkdir -p -- "$REPO9" && git init -q -- "$REPO9" && cd "$REPO9" || exit 1
pre_ids() {
  local label=$1 name=$2 task=${1##*.} cmd
  # On darwin claude-run bootstrapped the agent, and its RunAtLoad pass runs
  # the stored relaunch command asynchronously -- which ends by setting
  # @session-id on the session again. Stripping before that pass has finished
  # lets it put the id back afterwards (seen: 4 of 10 cold runs). Polling the
  # option would not do: claude-run itself set it already, so it is non-empty
  # from the start. Wait for the pass to have EXITED (the same bounded wait the
  # other RunAtLoad cases use; a no-op off darwin, where nothing runs at load).
  wait_agent_ran "$label" \
    || print -u2 "claude-smoke: $label's RunAtLoad pass did not finish in 10 s; the fixture below may race"
  cmd=$(_agent_conf_get "$REG_DIR/$label.conf" relaunch)
  cmd=${cmd%; * set-option -t * @session-id *}
  command sed -i.bak '/^id=/d' "$REG_DIR/$label.conf" && command rm -f "$REG_DIR/$label.conf.bak"
  _agent_conf_save "$label" claude "$task" "$name" "$REPO9" "$cmd"
  ptmux set-option -u -t "=$name:" @session-id
}
claude-run a1 >/dev/null 2>&1; claude-run a2 >/dev/null 2>&1; claude-run a3 >/dev/null 2>&1
typeset -g A3_ID="$(conf_id "$L8.a3")"
pre_ids "$L8.a1" "$SLUG9-a1"; pre_ids "$L8.a2" "$SLUG9-a2"
typeset -g A1_CMD0="$(_agent_conf_get "$REG_DIR/$L8.a1.conf" relaunch)"
refute "fixture: a1 and a2 have no id anywhere"       eval '[[ -n "$(conf_id "$L8.a1")$(conf_id "$L8.a2")$(task_opt "$SLUG9-a1")" || $A1_CMD0 == *@session-id* ]]'

# Section 9 leaves a fixture whose command is not an agent-run command; it is
# the subject of the SKIPPED case below, with a fixture of this section's own.
_agent_prune_remove "$L8.w6" >/dev/null 2>&1
typeset -g AI_DRY; AI_DRY="$(agent-assign-ids 2>&1)"; RC=$?
assert "agent-assign-ids exits 0"                     test $RC -eq 0
assert "… it lists the tasks without an id"            eval '[[ $AI_DRY == *"$L8.a1 "* && $AI_DRY == *"$L8.a2 "* ]]'
refute "… and not one that has an id"                 eval '[[ $AI_DRY == *"$L8.a3 "* ]]'
refute "… and changes nothing without --apply"        test -n "$(conf_id "$L8.a1")"
typeset -g AI_OUT; AI_OUT="$(agent-assign-ids --apply 2>&1)"; RC=$?
assert "agent-assign-ids --apply exits 0"             test $RC -eq 0
typeset -g A1_ID="$(conf_id "$L8.a1")" A2_ID="$(conf_id "$L8.a2")"
assert "… each record holds an id of the form t-xxxx" eval '[[ $A1_ID == t-[a-z0-9][a-z0-9][a-z0-9][a-z0-9] && $A2_ID == t-[a-z0-9][a-z0-9][a-z0-9][a-z0-9] ]]'
assert "… the ids differ"                             eval '[[ $A1_ID != $A2_ID ]]'
assert "… the running session carries it"             test "$(task_opt "$SLUG9-a1")" = "$A1_ID"
typeset -g A1_CMD="$(_agent_conf_get "$REG_DIR/$L8.a1.conf" relaunch)"
assert "… the relaunch command gained the id step and nothing else" eval '[[ $A1_CMD == "$A1_CMD0; "*" set-option -t '\''$SLUG9-a1'\'' @session-id '\''$A1_ID'\''" ]]'
assert "… and is still a command sh can read"         ${commands[sh]:-/bin/sh} -n -c "$A1_CMD"
assert "… the task that had an id kept it"             test "$(conf_id "$L8.a3")" = "$A3_ID"
assert "… the old definitions were backed up"         eval '[[ -n "$(print -l "$REG_DIR"/.ids-backup-*/"$L8.a1.conf"(N))" ]]'
assert "a second run finds nothing to do"             grep -q -- 'nothing to do' <<<"$(agent-assign-ids 2>&1)"
refute "agent-assign-ids takes no other argument"     agent-assign-ids --all
# A record whose command it cannot extend is skipped, said so, and left alone.
_agent_conf_save "$L8.oddid" claude oddid "$SLUG9-oddid" "$REPO9" "true"
typeset -g AI_ODD; AI_ODD="$(agent-assign-ids --apply 2>&1)"; RC=$?
# (On macOS only loaded launchd agents are listed, and this fixture is a bare record.)
reg_assert "a record with a command it cannot extend is skipped" eval '(( RC != 0 )) && [[ $AI_ODD == *"SKIPPED $L8.oddid "* ]]'
refute "… and gets no id"                             test -n "$(conf_id "$L8.oddid")"
command rm -f -- "$REG_DIR/$L8.oddid.conf"
wait_agent_ran "$L8.a1" >/dev/null 2>&1
ptmux kill-session -t "=$SLUG9-a1"
kick_agent "$L8.a1"
for i in {1..20}; do [[ -n "$(task_opt "$SLUG9-a1")" ]] && break; sleep 0.5; done
assert "a session relaunched afterwards comes back with the id" test "$(task_opt "$SLUG9-a1")" = "$A1_ID"
for RC in a1 a2 a3; do claude-rm $RC >/dev/null 2>&1; done
cd "$REPO" || exit 1

# The cleanup, and with it the default-server guard, run explicitly: zsh
# ignores what an EXIT trap returns (measured in stage 15), so a guard left to
# the trap alone could print FAIL and still let this suite exit 0.
cleanup
print "claude-smoke: $((N - FAILS))/$N passed, $N_SKIP skipped, $((N + N_SKIP)) total"
(( FAILS == 0 && GUARD_RC == 0 ))
