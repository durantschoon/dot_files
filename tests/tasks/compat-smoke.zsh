#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/tasks/compat-smoke.zsh -- the names from before 2026-12-06 still work.
#
#   ./tests/tasks/compat-smoke.zsh        (part of make check-tasks-tests)
#
# On 2026-12-06 "job" became "task" (and, for a running agent, "session"):
# .jobs.zsh became .tasks.zsh, job-* became task-*, JOB_* became TASK_*, and
# the live state the code writes got new names (local.task.* labels,
# ~/.local/share/agent-tasks, logs/<name>.task, @session-id). Live state on a
# machine keeps its old names until a later stage migrates it, and callers
# nobody will edit soon (plists, stored relaunch commands, other machines'
# checkouts, people's fingers) keep using the old ones. This suite proves the
# code reads both and writes the new ones:
#
#   1  every renamed command runs under both names, with identical output
#   2  a shell that sources only the old .jobs.zsh stub has every new command
#   4  logs/<name>.job is kept and appended to; .task is new; both: .task wins
#   5  _agent_tasks_dir: neither, only old, only new, both
#   6  launchd labels: local.job.* and local.task.* are both found; a new one
#      is local.task.*; scratch LaunchAgents only, nothing is bootstrapped
#   7  tmux options: @job-id / @agent-job-engine are read; a new session
#      carries only @session-id / @agent-task-engine (private tmux server)
#   8  JOB_TASK in an old session still names the task; TASK_NAME wins
#  12  docker-run mounts the real task-tee; docker-ls lists job.* and task.*
#      containers (a stub container CLI)
#
# (3 is tee-smoke.zsh run against both names, 9 is no-job-word.zsh, 10 is
# `make -n', 11 is the coordinator's live-state count, 13 is `make check'.)
#
# Containment, as in the neighbouring suites: `-f', a scratch HOME and XDG_*
# under one `mktemp -d' tree the EXIT trap removes, a private tmux server
# reached only through a short TMUX_TMPDIR (checked against the socket-path
# limit, see private-tmux), OSTYPE pinned to linux-gnu so that no code path
# reaches launchctl, and a stub container CLI. The user's default tmux server
# is listed before and after and must not change.

emulate -L zsh
setopt no_nomatch

typeset -g WT=${${0:A:h}:h:h}
typeset -g BASE; BASE=$(mktemp -d /tmp/cs.XXXXXX) || exit 1
BASE=${BASE:A}
typeset -g PT=${0:A:h}/private-tmux
typeset -g PT_DEFAULT_DIR=${TMUX_TMPDIR:-/tmp}
pt_default_sessions() { PRIVATE_TMUX_DEFAULT_DIR=$PT_DEFAULT_DIR "$PT" --default-ls }
typeset -g DEFAULT_BEFORE="$(pt_default_sessions)"

typeset -gi N=0 FAILS=0
pass() { (( N++ )); print -r -- "  ok   $1" }
fail() { (( N++, FAILS++ )); print -r -- "  FAIL $1"; (( $# > 1 )) && print -r -- "       $2" }
assert() { local msg=$1; shift; if "$@" >/dev/null 2>&1; then pass "$msg"; else fail "$msg"; fi }
refute() { local msg=$1; shift; if "$@" >/dev/null 2>&1; then fail "$msg"; else pass "$msg"; fi }
eq() { if [[ $2 == "$3" ]]; then pass "$1"; else fail "$1" "expected [$3], got [$2]"; fi }
section() { print -r -- "==> $1" }

cleanup() {
  TMUX_TMPDIR=$BASE/t tmux kill-server >/dev/null 2>&1
  cd /
  command rm -rf -- "$BASE"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# The scratch world. HOME, XDG_* and the tmux socket all live under BASE.
export HOME=$BASE/home XDG_DATA_HOME=$BASE/home/.local/share XDG_STATE_HOME=$BASE/home/.local/state
export XDG_CONFIG_HOME=$BASE/home/.config TMUX_TMPDIR=$BASE/t
mkdir -p -- "$HOME/Library/LaunchAgents" "$XDG_STATE_HOME" "$TMUX_TMPDIR" "$BASE/bin" || exit 1
typeset -g SOCK; SOCK=$(PRIVATE_TMUX_DIR=$TMUX_TMPDIR "$PT" --print-socket) || exit 1
unset TMUX TASK_NAME TASK_REPO JOB_TASK JOB_REPO TASK_LAUNCHD_PREFIX JOB_LAUNCHD_PREFIX \
      TASK_LAUNCHD_SLUG JOB_LAUNCHD_SLUG TASK_HOSTS JOB_HOSTS TASK_HOSTS_EXPORT JOB_HOSTS_EXPORT \
      AGENT_TASK_CONFIRM AGENT_JOB_CONFIRM CLAUDE_TASK_CONFIRM CLAUDE_JOB_CONFIRM
export TASK_HOSTS_EXPORT=""                # no other hosts: nothing leaves this machine
OSTYPE=linux-gnu                           # no launchctl anywhere below

# A stub container CLI: answers `info', records `run', and lists two
# containers for `ps', one per label set, as the filter asks.
cat > "$BASE/bin/docker" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> "$BASE/docker-argv.txt"
case \$1 in
  info) exit 0 ;;
  run)  echo deadbeef; exit 0 ;;
  ps)   case "\$*" in
          *label=task.repo=*) printf 'compat-repo-new\tExited (0)\timg\n' ;;
          *label=job.repo=*)  printf 'compat-repo-old\tExited (0)\timg\n' ;;
        esac; exit 0 ;;
  container) exit 1 ;;
esac
exit 0
STUB
chmod +x "$BASE/bin/docker"

# A stub engine for agent-run: sleeps, so the session stays up. And a herdr
# that is not there: task-note and the agent verbs report to a running Herdr
# server when they find one, and the user's is live state.
printf '#!/bin/sh\nexec sleep 300\n' > "$BASE/bin/claude"; chmod +x "$BASE/bin/claude"
printf '#!/bin/sh\nexit 1\n' > "$BASE/bin/herdr"; chmod +x "$BASE/bin/herdr"
export PATH=$BASE/bin:$PATH

typeset -g REPO=$HOME/compat-repo
mkdir -p -- "$REPO" && git init -q -- "$REPO" || exit 1
cd -- "$REPO" || exit 1

# --------------------------------------------------------------------------
section "1, 2: the old file names are one-line stubs that load everything"
# --------------------------------------------------------------------------
eq "1  .jobs.zsh is one line" "$(wc -l < "$WT/.jobs.zsh" | tr -d ' ')" "1"
eq "1  .agent-jobs.zsh is one line" "$(wc -l < "$WT/.agent-jobs.zsh" | tr -d ' ')" "1"
# The set of functions each way of loading defines; the stub must give the
# same set as the new file itself.
typeset -g FN_NEW FN_OLD
FN_NEW=$(zsh -f -c 'source "$1/.tasks.zsh" >/dev/null 2>&1; print -rl -- ${(ko)functions}' _ "$WT")
FN_OLD=$(zsh -f -c 'source "$1/.jobs.zsh" >/dev/null 2>&1; print -rl -- ${(ko)functions}' _ "$WT")
eq "2  sourcing only the .jobs.zsh stub defines exactly what .tasks.zsh does" "$FN_OLD" "$FN_NEW"
for f in task-{record,recap,note,note-context,logs,logfile,promote,name,init,help,ls,status,repo,root}; do
  assert "2  ... among them $f" eval 'print -r -- "$FN_OLD" | command grep -qx -- $f'
done
typeset -g FN_AGENT
FN_AGENT=$(zsh -f -c 'source "$1/.jobs.zsh" && source "$1/.agent-jobs.zsh" >/dev/null 2>&1; print -rl -- ${(ko)functions}' _ "$WT")
for f in task-rename task-hibernate task-revive _agent_tasks_dir; do
  assert "2  ... and the .agent-jobs.zsh stub defines $f" eval 'print -r -- "$FN_AGENT" | command grep -qx -- $f'
done

source "$WT/.jobs.zsh" || exit 1
source "$WT/.agent-jobs.zsh" || exit 1
_task_tmux_attach() { print -r -- "attach $1 $2" >> "$BASE/attach.txt" }

# --------------------------------------------------------------------------
section "1: every renamed command answers under both names, identically"
# --------------------------------------------------------------------------
typeset -ga PAIRS=(record recap note note-context logs logfile promote rename name
                   init help ls status repo root hibernate revive)
for s in "${PAIRS[@]}"; do
  assert "1  type task-$s" type "task-$s"
  assert "1  type job-$s" type "job-$s"
done
assert "1  type _agent_task_id_mint and its old name _agent_job_id_mint" eval 'type _agent_task_id_mint && type _agent_job_id_mint'
assert "1  type _task_rename_resolve and its old name _job_rename_resolve" eval 'type _task_rename_resolve && type _job_rename_resolve'
# Harmless, read-only calls (or ones confined to the scratch repo), each made
# under both names; stdout and stderr together must be byte-identical.
same() {
  local desc=$1; shift
  local a b; a=$("task-$@" 2>&1; print "rc=$?"); b=$("job-$@" 2>&1; print "rc=$?")
  eq "1  job-$desc and task-$desc print the same" "$b" "$a"
}
export TASK_CONTAINER_CLI=$BASE/bin/docker VISUAL=true
same "name x" name x
same "name (default)" name
same "root" root
same "repo" repo
task-init >/dev/null 2>&1                  # the first run appends to .gitignore; then both are no-ops
same "init" init
same "help" help
same "help rename" help rename
same "help names" help names
same "record (no record)" record nosuch
same "logfile (no logs)" logfile nosuch
same "logs --no-follow (no logs)" logs nosuch --no-follow
same "recap (stdin)" recap rx </dev/null
same "note (VISUAL=true, no Herdr)" note nx
same "promote (no arguments)" promote
same "rename (no arguments)" rename
same "ls" ls
same "status x" status nosuch
# The two bin/ scripts and the data file under their old names.
same_bin() {
  local desc=$1 new=$2 old=$3; shift 3
  local a b; a=$("$WT/bin/$new" "$@" 2>&1; print "rc=$?"); b=$("$WT/bin/$old" "$@" 2>&1; print "rc=$?")
  eq "1  bin/$old $desc prints what bin/$new does" "$b" "$a"
}
same_bin "(no arguments)" task-tee job-tee
same_bin "--tsv" session-ids job-ids --tsv
same_bin "resolve nosuch" session-ids job-ids resolve nosuch
same_bin "resolve (no argument)" session-ids job-ids resolve
eq "1  bin/job-id-prefixes reads as bin/session-id-prefixes" \
   "$(command cat "$WT/bin/job-id-prefixes")" "$(command cat "$WT/bin/session-id-prefixes")"

# --------------------------------------------------------------------------
section "4: the record, logs/<name>.task, and the old logs/<name>.job"
# --------------------------------------------------------------------------
mkdir -p logs
print -r -- "at=2000-01-01T00:00:00+0000" > logs/old.job
eq "4  an existing logs/old.job is read" "$(task-record old 2>&1 | command grep '^at=')" "at=2000-01-01T00:00:00+0000"
_task_record old note=appended
eq "4  ... a new key is appended to the .job file" "$(command tail -n 1 logs/old.job)" "note=appended"
refute "4  ... and no logs/old.task appears" test -e logs/old.task
_task_record fresh at=now
assert "4  a task with neither file writes logs/fresh.task" test -f logs/fresh.task
refute "4  ... and no .job" test -e logs/fresh.job
print -r -- "at=2000-01-01T00:00:00+0000" > logs/both.job
print -r -- "at=2099-01-01T00:00:00+0000" > logs/both.task
typeset -g BOTH_OUT; BOTH_OUT=$(task-record both 2>&1)
eq "4  with both, .task is read" "$(print -r -- "$BOTH_OUT" | command grep '^at=')" "at=2099-01-01T00:00:00+0000"
assert "4  ... with one line on stderr saying both exist" eval '[[ $BOTH_OUT == *"both "*"/logs/both.job and "*"/logs/both.task exist"* ]]'
typeset -g WARN2; WARN2=$( { task-record both; task-record both } 2>&1 >/dev/null | command grep -c 'exist')
eq "4  ... said once per shell, not on every call" "$WARN2" "1"
_task_record both note=n2 2>/dev/null
eq "4  ... a new key goes to .task" "$(command tail -n 1 logs/both.task)" "note=n2"
eq "4  ... .job is left as it was" "$(command cat logs/both.job)" "at=2000-01-01T00:00:00+0000"
eq "4  _agent_agent_at reads an old .job" "$(_agent_agent_at "$REPO" old)" "2000-01-01T00:00:00+0000"
refute "4  _agent_task_free: a name with only a .job is taken" _agent_task_free old
refute "4  _agent_task_free: a name with only a .task is taken" _agent_task_free fresh
_task_rename_logs "$REPO" old renamed
assert "4  _task_rename_logs moves a .job as a .job (one history, one file)" eval '[[ -f logs/renamed.job && ! -e logs/old.job && ! -e logs/renamed.task ]]'
eq "4  completion offers names from both kinds of record" \
   "$(_task_task_candidates; print -rl -- ${(ko)_task_task_where} | command grep -E '^(renamed|fresh|both)$' | tr '\n' ' ')" "both fresh renamed "

# --------------------------------------------------------------------------
section "5: _agent_tasks_dir, the registry directory"
# --------------------------------------------------------------------------
reg_case() {      # NAME SETUP...: a fresh XDG_DATA_HOME with SETUP's dirs
  local name=$1; shift
  local d=$BASE/reg-$name; mkdir -p -- "$d"; local s
  for s in "$@"; do mkdir -p -- "$d/$s"; print -r -- x > "$d/$s/keep.conf"; done
  print -r -- "$d"
}
d=$(reg_case old agent-jobs)
eq "5  only agent-jobs: agent-jobs" "$(XDG_DATA_HOME=$d _agent_tasks_dir)" "$d/agent-jobs"
refute "5  ... and agent-tasks is not created" test -e "$d/agent-tasks"
d=$(reg_case new agent-tasks)
eq "5  only agent-tasks: agent-tasks" "$(XDG_DATA_HOME=$d _agent_tasks_dir)" "$d/agent-tasks"
refute "5  ... and agent-jobs is not created" test -e "$d/agent-jobs"
d=$(reg_case both agent-jobs agent-tasks)
eq "5  both: agent-tasks" "$(XDG_DATA_HOME=$d _agent_tasks_dir)" "$d/agent-tasks"
eq "5  ... and neither is moved or merged" "$(command ls "$d/agent-jobs" "$d/agent-tasks" | tr '\n' ' ')" \
   "$d/agent-jobs: keep.conf  $d/agent-tasks: keep.conf "
d=$(reg_case neither)
eq "5  neither: agent-tasks" "$(XDG_DATA_HOME=$d _agent_tasks_dir)" "$d/agent-tasks"
assert "5  ... created, so a fresh machine still has a registry" test -d "$d/agent-tasks"
refute "5  ... and agent-jobs is not" test -e "$d/agent-jobs"

# --------------------------------------------------------------------------
section "6: launchd labels under both prefixes (scratch LaunchAgents, no bootstrap)"
# --------------------------------------------------------------------------
typeset -g SLUG; SLUG=$(_launchd_slug)
for l in "local.job.$SLUG.oldagent" "local.task.$SLUG.newagent"; do
  print -r -- "<plist/>" > "$HOME/Library/LaunchAgents/$l.plist"
done
eq "6  _launchd_repo_labels finds local.task.* and local.job.*" \
   "$(_launchd_repo_labels | sort | tr '\n' ' ')" "local.job.$SLUG.oldagent local.task.$SLUG.newagent "
eq "6  launchd-label keeps the old label of a task defined under it" "$(launchd-label oldagent)" "local.job.$SLUG.oldagent"
eq "6  launchd-label of a new task is local.task.*" "$(launchd-label brandnew)" "local.task.$SLUG.brandnew"
eq "6  TASK_LAUNCHD_PREFIX of the caller's own replaces both" "$(TASK_LAUNCHD_PREFIX=local.x launchd-label oldagent)" "local.x.$SLUG.oldagent"
command rm -f -- "$HOME"/Library/LaunchAgents/*.plist(N)
# The registry: OSTYPE is not darwin here, so every record is listed.
typeset -g REG; REG=$(_agent_tasks_dir)
for l in "local.job.$SLUG.r1" "local.task.$SLUG.r2"; do print -r -- "engine=claude" > "$REG/$l.conf"; done
eq "6  _agent_task_labels lists registry records under both prefixes" \
   "$(_agent_task_labels | sort | tr '\n' ' ')" "local.job.$SLUG.r1 local.task.$SLUG.r2 "
command rm -f -- "$REG"/*.conf(N)
eq "6  _launchd_support_dir: a new label's directory is under local.task" \
   "$(_launchd_support_dir local.task.x.y)" "$HOME/Library/Application Support/local.task/local.task.x.y"
mkdir -p -- "$HOME/Library/Application Support/local.job/local.job.x.z"
eq "6  ... an old agent's existing directory under local.job is still used" \
   "$(_launchd_support_dir local.job.x.z)" "$HOME/Library/Application Support/local.job/local.job.x.z"
eq "6  _task_rename_label moves a renamed old task to local.task.*" "$(_task_rename_label local.job.r.a b)" "local.task.r.b"

# --------------------------------------------------------------------------
section "7, 8: tmux options and session variables (a private tmux server)"
# --------------------------------------------------------------------------
# A session as a relaunch command stored before the rename recreates it.
[[ ${#SOCK} -le 100 ]] || { fail "7  the private socket path is too long: $SOCK"; exit 1 }
tmux new-session -d -s "$SLUG-legacy" -c "$REPO" -e JOB_TASK=legacy -e JOB_REPO="$SLUG" 'sleep 300' || fail "7  could not start a session on the private server"
tmux set-option -t "=$SLUG-legacy:" @job-id t-old1
tmux set-option -t "=$SLUG-legacy:" @agent-job-engine claude
eq "7  _agent_task_id_for reads @job-id" "$(_agent_task_id_for local.task.none.legacy "$SLUG-legacy")" "t-old1"
assert "7  _agent_task_id_taken sees @job-id" _agent_task_id_taken t-old1
eq "7  _tmux_rows reports @agent-job-engine" "$(_tmux_rows local "^$SLUG-legacy\$" | command awk -F'|' '{ print $7 }')" "claude"
eq "7  bin/session-ids reads @job-id and @agent-job-engine" \
   "$("$WT/bin/session-ids" --tsv | command awk -F'\t' -v n="$SLUG-legacy" '$2 == n { print $1, $5 }')" "t-old1 claude"
_task_env_compat --names TASK_NAME
eq "8  _task_env_compat --names TASK_NAME" "${(j: :)reply}" "TASK_NAME JOB_TASK"
# agent-herdr's lookup, without herdr: the same loop, read here directly.
typeset -g HT=""
for v in "${reply[@]}"; do HT=$(tmux show-environment -t "=$SLUG-legacy:" "$v" 2>/dev/null); HT=${HT#$v=}; [[ -n $HT && $HT != -$v ]] && break; HT=""; done
eq "8  JOB_TASK in an old session still names its task" "$HT" "legacy"
tmux set-environment -t "=$SLUG-legacy" JOB_TASK stale
_tmux_rename_follow "$SLUG-legacy" "$SLUG-legacy" "$REPO" 2>/dev/null
eq "8  a rename sets JOB_TASK too where the session has it" "$(tmux show-environment -t "=$SLUG-legacy:" JOB_TASK 2>/dev/null)" "JOB_TASK=legacy"
eq "8  ... and TASK_NAME" "$(tmux show-environment -t "=$SLUG-legacy:" TASK_NAME 2>/dev/null)" "TASK_NAME=legacy"
# A new agent session: agent-run with the stub engine, not attached.
export CLAUDE_TASK_BIN=$BASE/bin/claude
claude-run fresh </dev/null >/dev/null 2>"$BASE/run.err"
assert "6  agent-run registers the new agent as local.task.*" test -f "$REG/local.task.$SLUG.fresh.conf"
refute "6  ... and nothing as local.job.*" test -e "$REG/local.job.$SLUG.fresh.conf"
eq "7  a new session carries @session-id" "$(tmux show-options -qv -t "=$SLUG-fresh:" @session-id | command cut -c1-2)" "t-"
eq "7  ... and no @job-id" "$(tmux show-options -qv -t "=$SLUG-fresh:" @job-id)" ""
eq "7  a new session carries @agent-task-engine" "$(tmux show-options -qv -t "=$SLUG-fresh:" @agent-task-engine)" "claude"
eq "7  ... and no @agent-job-engine" "$(tmux show-options -qv -t "=$SLUG-fresh:" @agent-job-engine)" ""
eq "8  a new session carries TASK_NAME" "$(tmux show-environment -t "=$SLUG-fresh:" TASK_NAME)" "TASK_NAME=fresh"
eq "8  ... and no JOB_TASK" "$(tmux show-environment -t "=$SLUG-fresh:" JOB_TASK 2>&1)" "unknown variable: JOB_TASK"
assert "7  its stored relaunch command sets only the new options" eval '
  rel=$(command grep "^relaunch=" "$REG/local.task.$SLUG.fresh.conf")
  [[ $rel == *"@session-id "* && $rel == *"@agent-task-engine "* && $rel != *"@job-id"* && $rel != *"@agent-job-engine"* && $rel == *"export TASK_AGENT_ENGINE=claude"* ]]'
assert "8  ... and exports TASK_NAME, not JOB_TASK, into the session" eval '
  rel=$(command grep "^relaunch=" "$REG/local.task.$SLUG.fresh.conf"); [[ $rel == *"TASK_NAME=fresh"* && $rel != *JOB_TASK* ]]'
# The engine marker a relaunch command stored before the rename exports.
eq "7  _agent_agent_engine reads TASK_AGENT_ENGINE from a registry record" "$(_agent_agent_engine "$REG/local.task.$SLUG.fresh.conf")" "claude"
claude-rm fresh </dev/null >/dev/null 2>&1
# 8, the variables: TASK_NAME wins, JOB_TASK is the fallback.
eq "8  JOB_TASK alone names the task for task-recap" "$(JOB_TASK=jt task-recap </dev/null 2>&1)" "$REPO/logs/jt.recap.md"
eq "8  with TASK_NAME and JOB_TASK both set, TASK_NAME wins" "$(TASK_NAME=tn JOB_TASK=jt task-recap </dev/null 2>&1)" "$REPO/logs/tn.recap.md"
eq "8  AGENT_JOB_CONFIRM=no still switches the confirmation off" "$(AGENT_JOB_CONFIRM=no _agent_confirm_off && print off)" "off"
eq "8  ... AGENT_TASK_CONFIRM=yes wins over it" "$(AGENT_TASK_CONFIRM=yes AGENT_JOB_CONFIRM=no _agent_confirm_off || print on)" "on"
eq "8  CLAUDE_JOB_MODE is still read" "$(CLAUDE_JOB_MODE=plan _agent_mode)" "plan"
eq "8  JOB_HOSTS set before sourcing fills TASK_HOSTS" \
   "$(zsh -f -c 'JOB_HOSTS=(a b); unset TASK_HOSTS_EXPORT; source "$1/.tasks.zsh"; print -r -- ${(j:,:)TASK_HOSTS}' _ "$WT" 2>/dev/null)" "a,b"
eq "8  ... unless TASK_HOSTS is set too" \
   "$(zsh -f -c 'JOB_HOSTS=(a b); TASK_HOSTS=(c); unset TASK_HOSTS_EXPORT; source "$1/.tasks.zsh"; print -r -- ${(j:,:)TASK_HOSTS}' _ "$WT" 2>/dev/null)" "c"
eq "8  JOB_CONTAINER_SELF still marks the container as self" \
   "$(JOB_CONTAINER_SELF=orb-guix _task_is_self ctr:orb-guix && print self)" "self"
tmux kill-session -t "=$SLUG-legacy" 2>/dev/null

# --------------------------------------------------------------------------
section "12: docker-run mounts the real task-tee; docker-ls sees both label sets"
# --------------------------------------------------------------------------
# job-tee on PATH must not be picked: put the WRAPPER first under the old name.
ln -sfn -- "$WT/bin/job-tee" "$BASE/bin/job-tee"
ln -sfn -- "$WT/bin/task-tee" "$BASE/bin/task-tee"
PATH=$BASE/bin:$PATH docker-run dk -- true >/dev/null 2>&1
typeset -g RUNLINE; RUNLINE=$(command grep '^run ' "$BASE/docker-argv.txt" | command tail -n 1)
assert "12 docker-run mounts the resolved bin/task-tee as /usr/local/bin/task-tee" \
  eval '[[ $RUNLINE == *"-v $WT/bin/task-tee:/usr/local/bin/task-tee:ro"* ]]'
refute "12 ... never the job-tee wrapper" eval '[[ $RUNLINE == *job-tee* ]]'
assert "12 ... and runs task-tee" eval '[[ $RUNLINE == *" task-tee dk true"* ]]'
assert "12 ... with the task.* labels" eval '[[ $RUNLINE == *"--label task.repo="*"--label task.name=dk --label task.root="* ]]'
assert "12 ... and TASK_RUNNER=docker" eval '[[ $RUNLINE == *"-e TASK_RUNNER=docker"* ]]'
typeset -g LS; LS=$(docker-ls 2>&1)
assert "12 docker-ls lists a container labelled task.*" eval '[[ $LS == *compat-repo-new* ]]'
assert "12 docker-ls lists a container labelled job.* (created before the rename)" eval '[[ $LS == *compat-repo-old* ]]'

# --------------------------------------------------------------------------
cd /
typeset -g DEFAULT_AFTER="$(pt_default_sessions)"
eq "the user's default tmux server is untouched" "$DEFAULT_AFTER" "$DEFAULT_BEFORE"
print -r -- "compat-smoke: $(( N - FAILS ))/$N passed"
(( FAILS == 0 ))
