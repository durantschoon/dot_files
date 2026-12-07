#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/tasks/podman-live.zsh -- the container half of .tasks.zsh against a REAL
# engine.
#
#   ./tests/tasks/podman-live.zsh          (also: make check-tasks-live-tests)
#
# tests/tasks/smoke.zsh next door covers the same verbs, but its `docker' and
# `podman' are scratch-dir scripts that record their argv: it can prove what
# .tasks.zsh ASKS an engine for and nothing about what an engine ANSWERS.  Every
# Podman-shaped decision in the container layer -- the reachability probe, the
# fully-qualified default image, --init, the `always' -> `unless-stopped'
# rewrite, and the premise that a rootless container writing into the
# bind-mounted /work/logs leaves files this user owns -- was designed against
# that fake.  This file is the other half: no fakes at all, one real engine,
# real containers, real files on the host.
#
# Run with -f (no rc files): it must pass with nothing from the developer's
# interactive shell in scope.  The copy under test is the one next to this file
# (${0:A:h}/../..), never ~/dot_files -- $WT/bin goes on the front of PATH so
# the task-tee that gets bind-mounted into the container is the WORKTREE's and
# not the fallback in _task_tee (.tasks.zsh:101).
#
# Preflight: without a reachable podman this prints one SKIP line and exits 0,
# so it is safe to invoke anywhere, including a Mac that has no podman at all.
# A skipped run proves nothing and says so.
#
# It must leave the machine as it found it.  Everything it creates carries the
# per-run token taskpodman-<pid>: a scratch git repo under $TMPDIR whose slug is
# task-podman-<pid>, and hence containers named task-podman-<pid>-t<N> carrying
# the label task.repo=task-podman-<pid>.  The cleanup removes every container
# matching that label filter and then the scratch tree -- on success, on the
# first failing assertion, and on INT/TERM/HUP/PIPE alike.  It never runs
# `rmi': the debian image predates this test and outlives it.
#
# The shebang is `env -S zsh -f' rather than the `/bin/zsh -f' the other tests
# in this directory use: this file's whole point is to run on the host that has
# a live engine, and on that host (Guix) there is no /bin/zsh --
#   $ ls -l /bin/zsh
#   ls: cannot access '/bin/zsh': No such file or directory
# -- so a hardcoded interpreter path would make the script unrunnable exactly
# where it is needed.  `-f' still reaches zsh, which is what matters.

emulate -L zsh
setopt no_nomatch
zmodload zsh/datetime 2>/dev/null

typeset -g WT=${${0:A:h}:h:h}            # worktree root: tests/tasks/.. /..
typeset -g TASKS_ZSH=$WT/.tasks.zsh
[[ -r $TASKS_ZSH ]] || { print -u2 "podman-live: cannot read $TASKS_ZSH"; exit 1 }

# --------------------------------------------------------------------------
# Preflight, and the first half of question 1
# --------------------------------------------------------------------------
# The probe in _docker_guard costs one `<cli> info' per shell, and stage 06
# judged that cheap from a ~90 ms measurement on a Mac.  The three runs below
# follow only the engine probe's one `info', so they carry close to whatever
# this machine charges for an `info' that this process has barely warmed.
# The probe is the preflight: without an engine there is nothing to test.
#
# "Cold" has a floor: the page cache and any already-running podman machinery
# belong to the machine, not to this script, and evicting them needs root --
# which this test is not allowed to ask for.  So these are honestly "first in
# this process", not "first since boot", and the warm trio at the end is the
# number the once-per-shell judgment actually turns on.

typeset -g SKIP_LINE="SKIP: no reachable docker or podman -- nothing tested"

# Which engine SHOULD win the probe, worked out here rather than asked of the
# code under test: the first candidate, in _task_ctr's order, that is both on
# PATH and answers `info'.  On the Linux host this test was written for that is
# podman, because docker is not installed at all -- so assertion 1 watches the
# first candidate fall through for real instead of through a fake with a
# flipped exit status.  On minius it is OrbStack's docker.  Chosen before the
# timing below, which used to run `podman info' unconditionally and so skipped
# a Mac with a working docker and no podman.
typeset -g ENGINE="" DOCKER_WHERE
DOCKER_WHERE=$(command -v docker 2>/dev/null) || DOCKER_WHERE=""
local c
for c in docker podman; do
  command -v -- "$c" >/dev/null 2>&1 && command "$c" info >/dev/null 2>&1 && { ENGINE=$c; break }
done
[[ -n $ENGINE ]] || { print -r -- "$SKIP_LINE"; exit 0 }

# One timed `$ENGINE info'; prints whole milliseconds, returns the engine's status.
live_info_ms() {
  local t0 t1 rc
  t0=$EPOCHREALTIME
  command "$ENGINE" info >/dev/null 2>&1; rc=$?
  t1=$EPOCHREALTIME
  printf '%.0f' $(( (t1 - t0) * 1000 ))
  return $rc
}

typeset -ga COLD_MS=()
typeset -g INFO_RC=1 _ms
integer i
for i in 1 2 3; do
  _ms=$(live_info_ms); local rc=$?
  (( i == 1 )) && INFO_RC=$rc
  COLD_MS+=("$_ms")
done
(( INFO_RC == 0 )) || { print -r -- "$SKIP_LINE"; exit 0 }

# --------------------------------------------------------------------------
# Paths, identity, environment
# --------------------------------------------------------------------------

typeset -g TOKEN=taskpodman-$$
typeset -g BASE=${${TMPDIR:-/tmp}%/}/$TOKEN
mkdir -p -- "$BASE" || exit 1
BASE=${BASE:A}                            # physical path: git reports physical
typeset -g REPO=$BASE/Task_Podman.$$
typeset -g SLUG=task-podman-$$             # what _task_slugify makes of the above
mkdir -p -- "$REPO" || exit 1
git init -q -- "$REPO" 2>/dev/null || { print -u2 "podman-live: git init failed"; exit 1 }

# $WT/bin first so the bind-mounted task-tee is the worktree's copy, not the
# ~/dot_files fallback in _task_tee.  Nothing else about the environment is
# faked: this test wants the real engine and the real filesystem.
export PATH=$WT/bin:$PATH
unset TASK_CONTAINER_CLI TASK_DOCKER_IMAGE JOB_CONTAINER_CLI JOB_DOCKER_IMAGE   # (old names are read as fallbacks)
typeset -ga TASK_DOCKER_ARGS=()
# No host in TASK_HOSTS: task-promote's source survey asks tmux "where is this
# session" on every host in it, and the default (minius) would put a real ssh
# with a 3 s connect timeout in the middle of an offline test.  The only network
# this file may touch is podman's own registry access.
typeset -ga TASK_HOSTS=()
typeset -g  TASK_HOST=local

# Independent verification goes straight to the engine, never through _task_ctr.
xctr() { command "$ENGINE" "$@" }
# The default image _docker_image should land on for the engine that won.
typeset -g WANT_IMAGE=debian:stable-slim
[[ ${ENGINE:t} == podman* ]] && WANT_IMAGE=docker.io/library/debian:stable-slim

# --------------------------------------------------------------------------
# Cleanup: every container of this run, then the scratch tree
# --------------------------------------------------------------------------
# The label filter is the contract: docker-run stamps task.repo=<slug> on every
# container it starts (.tasks.zsh:962), so asking the engine for that label is
# asking for exactly this run's containers and nothing else.  Names are NOT
# enumerated here -- a promotion can start a container for any task, so the set
# is not known in advance, which is the same lesson stage 07 taught the smoke
# test about launchd labels.

# Containment (stage 15), in the same shape as the other three suites: this
# one drives a container engine and never tmux, so there is nothing here to
# contain -- which is the reason to check rather than the reason not to. A
# suite that is sure it never talks to tmux is precisely the one that would
# not notice if something it ran did. tests/tasks/private-tmux's --default-ls
# is the only thing any test here can express against the user's own server,
# and reading is all it does.
typeset -g PT=${0:A:h}/private-tmux
[[ -x $PT ]] || { print -u2 "podman-live: cannot execute $PT"; exit 1 }
typeset -g PT_DEFAULT_DIR=${TMUX_TMPDIR:-/tmp}
pt_default_sessions() { PRIVATE_TMUX_DEFAULT_DIR=$PT_DEFAULT_DIR "$PT" --default-ls }
typeset -g LIVE_DEFAULT_BEFORE="$(pt_default_sessions)"

typeset -g LIVE_CLEANED=0

live_cleanup() {
  local rc=$?
  (( LIVE_CLEANED )) && return $rc        # exactly once, whichever path got here
  LIVE_CLEANED=1
  cd / 2>/dev/null                        # so $BASE can be removed from under us
  local n
  for n in ${(f)"$(xctr ps -a --filter "label=task.repo=$SLUG" --format '{{.Names}}' 2>/dev/null)"}; do
    [[ -n $n ]] && xctr rm -f -- "$n" >/dev/null 2>&1
  done
  command rm -rf -- "$BASE"
  return $rc
}

# An EXIT trap alone does not cover a signalled script in zsh 5.9 (measured in
# stage 06, and the reason stage 05 leaked a scratch tree): each signal is
# trapped by name, routed through the same guarded cleanup, and then re-raised
# with its default disposition so the exit status is the kernel's account of
# what happened rather than a number this script made up.
live_on_signal() {
  local sig=$1
  live_cleanup
  trap - INT TERM HUP PIPE EXIT
  kill -s "$sig" $$
}
trap live_cleanup EXIT
trap 'live_on_signal INT'  INT
trap 'live_on_signal TERM' TERM
trap 'live_on_signal HUP'  HUP
trap 'live_on_signal PIPE' PIPE

# --------------------------------------------------------------------------
# Assertion plumbing: one ok/FAIL line each, stop at the first failure
# --------------------------------------------------------------------------

# ok skip note fail eq eqlit has rc0 rceq (and more) live in lib.zsh, next to
# this file; this suite uses the glob-shaped eq beside the literal eqlit.
source "${0:A:h}/lib.zsh" || { print -u2 "podman-live: sourcing ${0:A:h}/lib.zsh failed"; exit 1 }

# Every wait here is bounded and every bound is stated: a live engine is slower
# than a fake but it is not slow, and a test that hangs is a test nobody runs.
waitfor() { local i; for i in {1..60}; do "$@" >/dev/null 2>&1 && return 0; sleep 0.5; done; return 1 }
ctr_exists()  { xctr container inspect "$1" >/dev/null 2>&1 }
ctr_gone()    { ! xctr container inspect "$1" >/dev/null 2>&1 }
ctr_state()   { xctr container inspect -f '{{.State.Running}}' "$1" 2>/dev/null }
ctr_running() { [[ $(ctr_state "$1") == true  ]] }
ctr_stopped() { [[ $(ctr_state "$1") == false ]] }
# The opposite of waitfor: re-check for 5 s that something has NOT come back.
stays_stopped() { local i; for i in {1..10}; do ctr_running "$1" && return 1; sleep 0.5; done; return 0 }
# Owner UID of a file, following symlinks. GNU stat first, BSD stat second.
owner_uid() { command stat -L -c '%u' -- "$1" 2>/dev/null || command stat -L -f '%u' -- "$1" 2>/dev/null }
# A log line collapsed to one line, for a note.
oneline() { print -r -- "${${1//$'\n'/ | }//  / }" }

source "$TASKS_ZSH" || { print -u2 "podman-live: sourcing $TASKS_ZSH failed"; exit 1 }

cd -- "$REPO" || exit 1
print -r -- "# podman-live $TOKEN  repo=$REPO  slug=$SLUG"
print -r -- "# zsh $ZSH_VERSION, $(command $ENGINE --version), host=$HOST, uid=$UID"

# --------------------------------------------------------------------------
# Preconditions (not among the ten, but every assertion below leans on them)
# --------------------------------------------------------------------------

eqlit "pre: task-root is the scratch repo"        "$(task-root)" "$REPO"
eqlit "pre: task-repo is this run's slug"         "$(task-repo)" "$SLUG"
eqlit "pre: task-tee resolves inside the worktree" "$(_task_tee)" "$WT/bin/task-tee"
eq    "pre: no container of this slug exists yet" \
      "$(xctr ps -a --filter "label=task.repo=$SLUG" --format '{{.Names}}' 2>&1)" ""

# --------------------------------------------------------------------------
# 1. The probe resolves a real engine, lazily
# --------------------------------------------------------------------------

eq   "1  sourcing .tasks.zsh picks no CLI" "${TASK_CONTAINER_CLI-unset}" "unset"
note "1  docker on PATH: [${DOCKER_WHERE:-absent}]"
docker-ls >/dev/null 2>&1                 # in THIS shell: the cache is the point
eqlit "1  the first docker-* verb resolves the engine by reachability" \
      "${TASK_CONTAINER_CLI-unset}" "$ENGINE"
note "1  ... and that engine is [$ENGINE], so the default image is [$WANT_IMAGE]"

# --------------------------------------------------------------------------
# 2. The qualified default image survives a detached run
# --------------------------------------------------------------------------
# The reason _docker_image qualifies the default under Podman is that a short
# name in `run -d' would stop to ask which registry to pull from with no TTY to
# answer on.  Nothing about that can be seen in a recorded argv: the engine has
# to be the one that either starts the container or does not.

out=$(docker-run t1 -- sh -c 'echo hi; exit 0' 2>&1); rc=$?
rc0   "2  docker-run t1 with no --image and no TASK_DOCKER_IMAGE exits 0" "$rc" "$out"
eqlit "2  the engine started it from the fully-qualified default" \
      "$(xctr container inspect -f '{{.Config.Image}}' "$SLUG-t1" 2>&1)" "$WANT_IMAGE"

# --------------------------------------------------------------------------
# 3. The log contract holds across the bind mount
# --------------------------------------------------------------------------

waitfor ctr_stopped "$SLUG-t1" \
  || fail "3  t1's container finished within 30 s" "state: [$(ctr_state "$SLUG-t1")]"
ok "3  t1's container finished (bounded poll, 30 s)"

typeset -g LOG; LOG=$(task-logfile t1)
eqlit "3  task-logfile resolves the latest-log symlink" "$LOG" "$REPO/logs/t1.latest.log"
eq    "3  ... and it is a real file on the host" "$([[ -f $LOG ]] && print yes)" "yes"
typeset -g LOGTXT; LOGTXT=$(command cat -- "$LOG" 2>&1)
has   "3  the container's stdout crossed the mount" "$LOGTXT" "hi"
has   "3  task-tee wrote its exit footer for status 0" "$LOGTXT" "== task-tee exit   0 at "
# The rootless mapping in practice: the container ran as its own root, and this
# user is what that root is on this side of the mount.
eqlit "3  the host user owns the file the container wrote" "$(owner_uid "$LOG")" "$UID"

# --------------------------------------------------------------------------
# 4. The record says what was actually run
# --------------------------------------------------------------------------

eqlit "4  logs/t1.task records runner=docker" "$(_task_record_get t1 runner)" "docker"
eqlit "4  ... and the image that was RESOLVED, not the one that was asked for" \
      "$(_task_record_get t1 image)" "$WANT_IMAGE"

# --------------------------------------------------------------------------
# 5. A second run replaces the exited container
# --------------------------------------------------------------------------

out=$(docker-run t1 -- sh -c true 2>&1); rc=$?
rc0 "5  a second docker-run against the exited t1 exits 0" "$rc" "$out"
has "5  ... and says it replaced it" "$out" "replacing exited container '$SLUG-t1'"

# --------------------------------------------------------------------------
# 6. status and ls answer about the real container
# --------------------------------------------------------------------------

out=$(docker-status t1 2>&1); rc=$?
rc0 "6  docker-status t1 exits 0" "$rc" "$out"
has "6  ... and names the container" "$out" "$SLUG-t1"
has "6  ... and its image" "$out" "$WANT_IMAGE"

typeset -g LSOUT; LSOUT=$(docker-ls 2>&1); rc=$?
rc0 "6  docker-ls exits 0" "$rc" "$LSOUT"
has "6  docker-ls lists this run's container" "$LSOUT" "$SLUG-t1"
# Not just "the string t1 appears somewhere" -- the container is NAMED
# <slug>-t1, so that would pass on an empty task column. The task has to be in
# its own field, on the row whose first field is the container's name.
eqlit "6  ... with the task in its own column" \
      "$(print -r -- "$LSOUT" | command awk -v n="$SLUG-t1" '$1 == n { print $2; exit }')" "t1"

# --------------------------------------------------------------------------
# 7. stop / start round trip
# --------------------------------------------------------------------------

out=$(docker-run t2 -- sleep 300 2>&1); rc=$?
rc0 "7  docker-run t2 (sleep 300) exits 0" "$rc" "$out"
waitfor ctr_running "$SLUG-t2" || fail "7  t2 is running within 30 s" "state: [$(ctr_state "$SLUG-t2")]"
ok "7  t2 is running"

typeset -g T2_T0=$EPOCHREALTIME
out=$(docker-stop t2 2>&1); rc=$?
typeset -g T2_STOP_MS; T2_STOP_MS=$(printf '%.0f' $(( ($EPOCHREALTIME - T2_T0) * 1000 )))
rc0   "7  docker-stop t2 exits 0" "$rc" "$out"
eqlit "7  ... and the engine says it is not running" "$(ctr_state "$SLUG-t2")" "false"

# ---- question 3, measured here while t2 is stopped but not yet restarted ----
# docker-stop is `stop', so the engine sends SIGTERM to pid 1 -- which is the
# --init process, not task-tee.  Stage 08 measured what that used to cost: the
# container exited 143 in 87 ms, and the log ended at `== cmd sleep 300' with
# no footer, so the task's own status existed nowhere but the engine's records.
# task-tee now traps the signal, forwards it to the command, waits, and writes
# the footer before it goes -- so there are two independent accounts of the
# same death here and the point of this block is that they agree.
typeset -g Q3_EXIT; Q3_EXIT=$(xctr container inspect -f '{{.State.ExitCode}}' "$SLUG-t2" 2>&1)
typeset -g Q3_LOG;  Q3_LOG=$(task-logfile t2)
typeset -g Q3_TXT;  Q3_TXT=$(command cat -- "$Q3_LOG" 2>/dev/null)
typeset -g Q3_FOOT
Q3_FOOT=$(print -r -- "$Q3_TXT" | command awk '/^== task-tee exit/ { print; f = 1 } END { if (!f) print "(no exit footer in the log)" }')
typeset -g Q3_LAST; Q3_LAST=$(print -r -- "$Q3_TXT" | command awk 'NF { l = $0 } END { print l }')
typeset -g Q3_PREFIX="== task-tee exit   143 at "

eqlit "Q3 the engine's account of the stopped container is 143" "$Q3_EXIT" "143"
has   "Q3 the host log now ends with a footer recording that same 143" "$Q3_TXT" "$Q3_PREFIX"
has   "Q3 ... naming the signal that ended it" "$Q3_TXT" "(SIGTERM)"
eqlit "Q3 ... and that footer is the log's last line, so the log has an end" \
      "${Q3_LAST[1,${#Q3_PREFIX}]}" "$Q3_PREFIX"
# The footer is only worth anything if it was written on the graceful path.
# Past 10 s podman stops asking and sends SIGKILL, which nothing can trap; a
# stop that took that long would have proved the opposite of the point.
(( T2_STOP_MS < 5000 )) \
  && ok   "Q3 ... written on the graceful path, well inside podman's 10 s grace" \
  || fail "Q3 ... written on the graceful path, well inside podman's 10 s grace" \
          "docker-stop took ${T2_STOP_MS} ms"
note "Q3 docker-stop t2 took ${T2_STOP_MS} ms (podman's default stop timeout is 10 s, then SIGKILL)"
note "Q3 footer in ${Q3_LOG:t}: [$(oneline "$Q3_FOOT")]"
note "Q3 stage 08 measured this same line as [(no exit footer in the log)], the log ending at [== cmd            sleep 300]"

out=$(docker-start t2 2>&1); rc=$?
rc0 "7  docker-start t2 exits 0" "$rc" "$out"
waitfor ctr_running "$SLUG-t2" || fail "7  t2 is running again within 30 s" "state: [$(ctr_state "$SLUG-t2")]"
ok "7  ... and the stopped definition is running again"
out=$(docker-rm t2 2>&1); rc=$?
rc0 "7  docker-rm t2 exits 0" "$rc" "$out"
eq  "7  ... and the container is gone" "$(ctr_gone "$SLUG-t2" && print gone)" "gone"

# --------------------------------------------------------------------------
# 8. The restart-policy rewrite reaches the engine
# --------------------------------------------------------------------------
# `always' would restart a container the user just stopped, so docker-run hands
# the engine `unless-stopped' instead -- and records `always', because that is
# the word the user said and the only spelling a later docker-run would accept.

out=$(docker-run t3 --restart always -- sleep 300 2>&1); rc=$?
rc0   "8  docker-run t3 --restart always exits 0" "$rc" "$out"
eqlit "8  the engine was given unless-stopped, not always" \
      "$(xctr container inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$SLUG-t3" 2>&1)" "unless-stopped"
eqlit "8  the record keeps the policy as the USER spelled it" \
      "$(_task_record_get t3 restart)" "always"
waitfor ctr_running "$SLUG-t3" || fail "8  t3 is running within 30 s" "state: [$(ctr_state "$SLUG-t3")]"
out=$(docker-stop t3 2>&1); rc=$?
rc0 "8  docker-stop t3 exits 0" "$rc" "$out"
eq  "8  ... and the stop STICKS (re-checked for 5 s)" \
    "$(stays_stopped "$SLUG-t3" && print stopped)" "stopped"
out=$(docker-rm t3 2>&1); rc=$?
rc0 "8  docker-rm t3 exits 0" "$rc" "$out"
eq  "8  ... and the container is gone" "$(ctr_gone "$SLUG-t3" && print gone)" "gone"

# --------------------------------------------------------------------------
# 9. task-promote reads LIVE state, not the record
# --------------------------------------------------------------------------

waitfor ctr_stopped "$SLUG-t1" \
  || fail "9  t1's replacement container has finished" "state: [$(ctr_state "$SLUG-t1")]"
out=$(task-promote t1 --to docker 2>&1); rc=$?
rceq "9  task-promote t1 --to docker is refused: it is already there" "$rc" "1" "$out"
has  "9  ... and says so" "$out" "already on docker"

docker-rm t1 >/dev/null 2>&1
eq "9  after docker-rm t1 the engine holds nothing for the task" \
   "$(ctr_gone "$SLUG-t1" && print gone)" "gone"
out=$(task-promote t1 2>&1); rc=$?
rc0 "9  task-promote t1 (source none -> docker) exits 0" "$rc" "$out"
has "9  ... and the trail names the move" "$out" "promoted none -> docker"
waitfor ctr_exists "$SLUG-t1" || fail "9  the promotion started a real container" "$out"
ok    "9  ... and a real container exists again"
eqlit "9  ... running the image the record named" \
      "$(xctr container inspect -f '{{.Config.Image}}' "$SLUG-t1" 2>&1)" "$(_task_record_get t1 image)"

# --------------------------------------------------------------------------
# Question 2: who owns what the container writes, and what a non-root USER does
# --------------------------------------------------------------------------
# Rootless Podman maps the container's root to THIS user, which is why
# assertion 3 could read the log at all.  An image with a non-root USER lands
# somewhere else in the subuid range, and logs/ was created on the host side by
# task-init -- so the interesting question is not ownership of what it writes
# but whether it gets to write anything.  Measured with --user 1000:1000 on a
# throwaway task, removed by the same label filter as the rest.
#
# Stage 08 measured the whole chain reporting success over an empty logs/: ln
# and tee each said `Permission denied' into the engine's ring buffer, the
# command ran anyway, and docker-run, the container and task-tee's own footer
# all said 0.  A task promoted to a non-root USER would have looked perfect and
# kept no evidence of having run.  task-tee now proves it can write the log
# BEFORE running anything, so the same setup fails loudly instead -- which is
# what is asserted here.  The one thing that has NOT changed is docker-run's
# own status: it starts a detached container and reports on the start, not on
# what the container later decides.

note "Q2 logs/ on the host is owned by uid [$(owner_uid "$REPO/logs")]; this user is [$UID]"
note "Q2 t1's log file is owned by uid [$(owner_uid "$LOG")] (container ran as its own root)"
TASK_DOCKER_ARGS=(--user 1000:1000)
out=$(docker-run t4 --restart no -- sh -c 'echo from-a-non-root-user' 2>&1); rc=$?
TASK_DOCKER_ARGS=()
rc0 "Q2 docker-run t4 --user 1000:1000 still exits 0 -- it only reports the START" "$rc" "$out"
ctr_exists "$SLUG-t4" || fail "Q2 the engine created a container for t4" "$(oneline "$out")"
ok "Q2 ... and a container really was created"
waitfor ctr_stopped "$SLUG-t4" \
  || fail "Q2 t4's container finished within 30 s" "state: [$(ctr_state "$SLUG-t4")]"

typeset -g Q2_EXIT;   Q2_EXIT=$(xctr container inspect -f '{{.State.ExitCode}}' "$SLUG-t4" 2>&1)
typeset -g Q2_ENGLOG; Q2_ENGLOG=$(xctr logs "$SLUG-t4" 2>&1)

# Which half of the contract applies depends on the engine's bind mount, not
# on the code under test.  Rootless podman maps uid 1000 into the subuid
# range, where it cannot write the host's logs/, so task-tee must refuse.
# OrbStack's docker on macOS lets it write, so the task runs and must leave a
# real log.  The failure stage 08 found -- exit 0 with no log -- fails both.
if [[ $Q2_EXIT == 0 ]]; then
  note  "Q2 this engine's bind mount let uid 1000 write logs/ -- the recorded-run half applies"
  # The timestamped log itself: t4.*.log would also match t4.latest.log.
  typeset -g Q2_LOG; Q2_LOG=$(print -r -- $REPO/logs/t4.<->-<->.log(N))
  [[ -n $Q2_LOG && -f $Q2_LOG ]] \
    && ok   "Q2 the container exits 0 AND logs/ gains a log file for t4" \
    || fail "Q2 the container exits 0 AND logs/ gains a log file for t4" \
            "logs/: [$(print -r -- $REPO/logs/*(N:t))]"
  has   "Q2 ... which task-tee started properly" "$(command cat -- "$Q2_LOG" 2>/dev/null)" "== task-tee start"
  eq    "Q2 ... and which holds the command's own output line" \
        "$(command awk '{ sub(/\r$/, "") } $0 == "from-a-non-root-user" { print "it-ran"; exit }' "$Q2_LOG" 2>/dev/null)" "it-ran"
else
  eqlit "Q2 the container exits 1 where stage 08 measured a silent 0" "$Q2_EXIT" "1"
  has   "Q2 ... and task-tee's refusal names the log path it could not write" "$Q2_ENGLOG" "logs/t4."
  has   "Q2 ... and the uid it ran as, which nothing outside the container could guess" \
        "$Q2_ENGLOG" "(uid 1000)"
  has   "Q2 ... and says plainly that it refused" "$Q2_ENGLOG" "refusing to run unrecorded"
  # The refusal is only worth anything if the command really did not run: its
  # output would be in the engine's ring buffer even with logs/ unwritable, which
  # is exactly how stage 08 saw `from-a-non-root-user' there over an empty logs/.
  # The test is a WHOLE-LINE match, not a substring: the refusal quotes the
  # command it is refusing, so `*from-a-non-root-user*' matches task-tee's own
  # diagnostic and proves nothing. (It did, on this block's first run.)
  eq    "Q2 ... and the command never ran at all" \
        "$(print -r -- "$Q2_ENGLOG" | command awk '{ sub(/\r$/, "") } $0 == "from-a-non-root-user" { print "it-ran"; exit }')" ""
  eq    "Q2 ... having stopped before it wrote even a log header" \
        "$([[ $Q2_ENGLOG == *"== task-tee start"* ]] && print started)" ""
  # Specifically no LOG. logs/t4.task is there and should be: the per-task record
  # is written on the HOST by docker-run before any container exists, so it says
  # what was asked for, while the missing t4.*.log says the container never got
  # to answer. Globbing logs/t4.* instead would conflate the two.
  eq    "Q2 ... while logs/ gains no log file for t4" "$(print -r -- $REPO/logs/t4.*.log(N))" ""
fi
eqlit "Q2 ... though the host-written task record is there, as it always is" \
      "$(print -r -- $REPO/logs/t4.task(N:t))" "t4.task"
note  "Q2 docker-run said: [$(oneline "$out")]"
note  "Q2 the engine's view of the container's output: [$(oneline "$Q2_ENGLOG")]"
note  "Q2 task-logfile t4: [$(task-logfile t4 2>/dev/null || print nothing)]"

# --------------------------------------------------------------------------
# Question 1, second half: `$ENGINE info' once everything above has warmed it
# --------------------------------------------------------------------------

typeset -ga WARM_MS=()
for i in 1 2 3; do WARM_MS+=("$(live_info_ms)"); done
note "Q1 $ENGINE info, first three in this process: ${(j:, :)COLD_MS} ms"
note "Q1 $ENGINE info, three more after all the container work: ${(j:, :)WARM_MS} ms"

# --------------------------------------------------------------------------
# 10. Clean exit
# --------------------------------------------------------------------------
# The cleanup is run HERE, explicitly, rather than left to the EXIT trap: a
# trap that fires on the way out cannot assert anything about its own result.
# It is the same function the trap calls and it is guarded to run exactly once,
# so the trap below is now a no-op and the machine is in its final state while
# there is still a test running to check it.

live_cleanup
eq "10 the cleanup removed every container of this run" \
   "$(xctr ps -a --filter "label=task.repo=$SLUG" --format '{{.Names}}' 2>&1)" ""
eq "10 ... and the scratch tree" "$([[ -e $BASE ]] && print left-behind)" ""
eq "10 ... and the image it borrowed is still in the store" \
   "$(xctr image inspect "$WANT_IMAGE" >/dev/null 2>&1 && print present)" "present"
eqlit "10 ... and the user's default tmux server is untouched" \
      "$(pt_default_sessions)" "$LIVE_DEFAULT_BEFORE"

print -r -- "# $N_OK assertions passed, $N_SKIP skipped, $(( N_OK + N_SKIP )) total"
exit 0
