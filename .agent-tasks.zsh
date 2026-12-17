# -*- mode: sh; -*-
# .agent-tasks.zsh -- interactive agent tasks, built on .tasks.zsh (source first).
#
# agent-run ENGINE NAME [PROMPT ...]
#     Start at the repo root in tmux session <repo>-<NAME>, register the
#     agent under ~/.local/share/agent-tasks (agent-jobs on a machine that
#     still has it; see _agent_tasks_dir) and, on macOS, install a launchd
#     agent local.task.<repo>.<NAME> to resume at login, then attach. For a
#     running task, refresh the relaunch definition and attach; a new prompt is refused.
#     Task names are shared by all engines: use distinct names in one checkout.
#     No NAME: the placeholder TBD-<ENGINE>, numbered when taken. WORD+ as the
#     NAME: the first free of WORD, WORD2, WORD3 (`claude-run TBD-sonnet+').
#     Every task gets a fixed id (t-xxxx; legacy jb-xxxx ids are still read;
#     bin/session-id-prefixes lists the prefixes, bin/session-ids lists and resolves ids).
#
# agent-status ENGINE [NAME]       list this engine's active agents, or inspect
#                                 one task's tmux and agent registry/launchd status.
# agent-status all                 the same list for every engine, one heading each.
# agent-status any NAME            inspect one session from anywhere: NAME is a task
#                                 (agy3), a session (dot-files-agy3) or a label.
#                                 Several matches: pick one (fzf, else a numbered list).
# agent-relaunch ENGINE [--all|NAME]
#                                 recover missing sessions for this engine;
#                                 at most one per checkout, with live sessions
#                                 taking precedence over missing siblings;
#                                 honors PAUSED in the mr-agents Org table.
# agent-unattended ENGINE NAME [--hours N] [--nudges N] [--relaunches N]
#                                 opt this agent in to the watchdog for N hours
#                                 (default 12). `homebase tick' (every 10 min)
#                                 then relaunches it when its session is missing
#                                 and types `continue' when it halted on a quota
#                                 or API error and sits idle at its prompt. Never
#                                 when PAUSED, after a clean quit, at a question
#                                 or permission dialog, or with text typed.
# agent-unattended ENGINE --off NAME
#                                 opt it out again.
# agent-unattended [ENGINE]        who is opted in, and what the watchdog last
#                                 decided for each (bin/agent-watchdog).
# agent-adopt ENGINE [--no-attach] NAME CONVERSATION_ID
#                                 wrap an EXISTING conversation in a tracked
#                                 session, pinned by id so recovery returns to
#                                 that conversation and not merely the newest.
#                                 This is how several agents share a checkout.
# agent-conversations ENGINE      this checkout's conversation ids, newest
#                                 first, with the first user message as a hint.
# agent-herdr ENGINE [--all|NAME]  open each detached session of this engine as
#                                 a Herdr tab named after its task, in one
#                                 workspace per checkout; attached ones are left alone.
# herdr-revive [ENGINE ...]        agent-relaunch --all, then agent-herdr --all,
#                                 for each engine (default: all of them).
# agent-rm ENGINE NAME             remove the session and registered agent; keep
#                                 the transcript, including unloaded plists.
# agent-rm any NAME                the same, found by task, session or label from
#                                 anywhere; always asks first (AGENT_TASK_CONFIRM=no
#                                 lets a script through, one match only).
# task-rename [--dry-run] ID|SESSION|NAME NEWWORD[+]
#                                 give a task another word (`task-rename TBD-sonnet
#                                 icons'): the session, its record and relaunch
#                                 command, exit notes and logs/ files follow, the
#                                 id stays. Refused when the new name is in use.
# agent-prune [--apply] [--days N] sort registered agents into orphaned (checkout
#                                 gone), ended (quit cleanly), unloaded (macOS: not
#                                 loaded), stale (missing, untouched N days) and idle
#                                 (up, quiet); --apply removes all but idle after
#                                 backing them up. Refuses right after a restart.
# agent-prune --restore [STAMP]    list prune backups, or put one back.
# agent-repair [--apply]           list the stored relaunch commands that are out of
#                                 date: an argument the engine's CLI no longer
#                                 accepts (agy `continue', now `--continue'), or a
#                                 session command from before the exit notes, which
#                                 records neither a quit nor a failure. --apply
#                                 rewrites them in place after backing them up.
#                                 Changes nothing else and starts no session; a
#                                 running one gains the notes at its next relaunch.
# agent-assign-ids [--apply]       list the registered agents that have no id yet;
#                                 --apply gives each one, in its record, its
#                                 relaunch command and its running session.
# task-hibernate                    before a reboot, on this machine and its container
#                                 hosts: snapshot work, save and stop plain tasks,
#                                 record which agents are up. task-revive after it.
# agent-stash-all [--keep-homebase] [FILE]
#                                 pack every registered agent -- registry
#                                 entry, exact conversation id, its transcripts,
#                                 the checkout's remote and commit -- into a
#                                 private .tar.gz (default ~/dot_files/logs/);
#                                 when this machine is the homebase, record that
#                                 and `homebase off' here (bin/homebase).
# agent-stash-pop [--dry-run] FILE  restore a stash here (another machine is
#                                 fine): copy transcripts, adopt each agent by
#                                 its conversation, open the Herdr tabs, and
#                                 `homebase on' when the stash came from one.
# agent-help [ENGINE]              show help, including startup/resume syntax.
#
# Wrappers: claude-*, agy-*, codex-* supply ENGINE for every verb.
# Engines: claude, agy, codex, grok (grok uses the generic verbs).
# NAME is skill-agnostic: each repository can use its own vocabulary.
#
# Recovery resumes the MOST RECENT conversation for that engine at the repo
# root. Keep one task per engine per checkout when relying on login recovery;
# separate engines can share a checkout. On macOS, LaunchAgents run after login;
# on Linux, agent-relaunch recovers sessions. NAME names your unit of work and
# PROMPT starts it. Use tmux-go NAME to attach, C-b d to detach.
#
# Every tmux session's creation and close is logged, one line each, in
# ~/.local/state/agent-jobs/sessions.log (see _agent_sessions_log; that path
# keeps its old name until the live-state migration).
#
# AGENT_TASK_CONFIRM=no skips the reminder-and-Enter before a new session
# (CLAUDE_TASK_CONFIRM, and the pre-2026-12-06 AGENT_JOB_CONFIRM and
# CLAUDE_JOB_CONFIRM, are read when it is unset: _task_env_compat).
# It is also skipped when stdin is not a terminal. Other knobs and commands
# are shown below for the selected engine; default is each CLI's own config.

typeset -g _AGENT_TASKS_FILE=${${(%):-%x}:A}

# Is the confirmation switched off (AGENT_TASK_CONFIRM=no, or an old name)?
# Asked at each use, not once at source time, so that a per-call
# `AGENT_JOB_CONFIRM=no agent-rm ...' from an old script still counts.
_agent_confirm_off() { _task_env_compat AGENT_TASK_CONFIRM && [[ $REPLY == no ]] }
# Claude's --permission-mode: AGENT_TASK_MODE, else CLAUDE_TASK_MODE (or their
# pre-2026-12-06 names), else auto. An empty value counts as unset.
_agent_mode() { _task_env_compat AGENT_TASK_MODE; print -r -- "${REPLY:-auto}" }

# Read the editable Org recovery intent without refreshing it. A bad control
# file must block recovery rather than make a PAUSED row disappear.
_agent_pause_check() {
  local helper="$_ZEFR_HOME/bin/mr-agents"
  [[ -f $helper ]] || helper="${ZEFR_HOME:-$HOME/dot_files}/bin/mr-agents"
  [[ -f $helper ]] || { print -u2 "agent-relaunch: mr-agents pause guard is missing"; return 2 }
  python3 "$helper" --is-paused "$1"
}

# The directory of the file-based, cross-platform agent registry.
#
# ~/.local/share/agent-tasks (under $XDG_DATA_HOME); until 2026-12-06 it was
# agent-jobs, and a machine that has not been migrated still keeps every
# record there. So: agent-tasks when it exists, else agent-jobs when IT
# exists, else agent-tasks, created -- a fresh machine still needs a registry.
# Nothing here moves or merges the two; a later stage migrates. (bin/mr-agents
# reads agent-jobs only until 40b teaches it the same rule.)
_agent_tasks_dir() {
  local base="${XDG_DATA_HOME:-$HOME/.local/share}"
  if [[ -d $base/agent-tasks ]]; then print -r -- "$base/agent-tasks"
  elif [[ -d $base/agent-jobs ]]; then print -r -- "$base/agent-jobs"
  else
    mkdir -p -- "$base/agent-tasks" 2>/dev/null
    print -r -- "$base/agent-tasks"
  fi
}

_agent_conf_file() {
  print -r -- "$(_agent_tasks_dir)/$1.conf"
}

# Clean exits. An agent session runs its CLI through _agent_wrap_cmd, which
# writes LABEL.ended (one ISO-8601 stamp) beside the registry conf when the
# agent exits with status 0 -- the user quit it. Nothing is written when the
# session is killed (agent-rm, tmux-rm), when the tmux server dies or the
# machine reboots (the wrapper shell gets the same SIGHUP/SIGTERM and dies
# first), or when the agent crashes or is OOM-killed (non-zero status). So
# "ended" means "the user finished it", and every other MISSING row is still
# one to bring back. agent-status shows it, agent-relaunch and the login
# relaunch skip it, agent-prune removes it; agent-run and agent-adopt clear it.
#
# Measured first (2026-11-24, tmux 3.7c) as the alternative: a pane-exited
# hook fires only on a program's own exit -- not on kill-session,
# kill-server, SIGTERM or SIGKILL to the server -- but cannot see the exit
# status (#{pane_dead_status} is empty there), so a crash would read as a
# clean quit. The wrapper can tell them apart.
_agent_ended_file() { print -r -- "$(_agent_tasks_dir)/$1.ended" }
# Present while task-hibernate has the machine shutting down: see task-hibernate.
_agent_hibernating_file() { print -r -- "$(_agent_tasks_dir)/.hibernating" }

# _agent_ended_at LABEL: the stamp, if LABEL ended cleanly.
_agent_ended_at() {
  local f; f=$(_agent_ended_file "$1")
  [[ -f $f ]] || return 1
  local stamp; stamp=$(<"$f"); print -r -- "${stamp:-unknown}"
}

# Failed exits. The same wrapper writes LABEL.failed when the agent exits with
# any other status: the stamp, `exit N', and the last lines the pane showed.
# The pane is where an agent's own complaint goes -- agy's `unexpected argument
# "continue"', claude's `No conversation found to continue' -- and tmux closes
# it with the session the moment the agent is gone, so without this file a
# relaunch that died at once left nothing to read (2026-12-04: five agy agents
# lost that way, silently). agent-relaunch removes the file before a kick and
# prints it when the session does not stay; agent-run, agent-adopt, agent-rm
# and agent-prune remove it. Mode 600: the lines can be conversation text.
_agent_failed_file() { print -r -- "$(_agent_tasks_dir)/$1.failed" }

# _agent_wrap_cmd LABEL QUOTED_CMD: QUOTED_CMD (already sh-quoted) followed by
# the clean-exit marker and the failed-exit note, as one sh command string for
# tmux new-session. tmux is named by its full path because the note is written
# from inside the pane, whose PATH is the tmux server's.
_agent_wrap_cmd() {
  local marker flag failed tmuxq
  marker=$(_agent_ended_file "$1"); flag=$(_agent_hibernating_file)
  failed=$(_agent_failed_file "$1"); tmuxq=${(qq)${commands[tmux]:-tmux}}
  local stamp="date '+%Y-%m-%dT%H:%M:%S%z'"
  local ok="[ -e ${(qq)flag} ] || $stamp > ${(qq)marker}"
  local tail="$tmuxq capture-pane -p -t \"\$TMUX_PANE\" 2>/dev/null | sed '/^[[:space:]]*\$/d' | tail -n 6"
  local bad="( umask 077; { $stamp; echo \"exit \$rc\"; $tail; } > ${(qq)failed} ) 2>/dev/null"
  print -r -- "$2; rc=\$?; if [ \"\$rc\" -eq 0 ]; then $ok; else $bad; fi; exit \"\$rc\""
}

# _agent_failed_note LABEL: what LABEL.failed says, as `exit N at STAMP' in
# REPLY and the pane lines in reply. Failure when there is no such file.
_agent_failed_note() {
  local f; f=$(_agent_failed_file "$1")
  typeset -g REPLY=""; typeset -ga reply; reply=()
  [[ -s $f ]] || return 1
  local -a lines; lines=("${(@f)$(<"$f")}")
  REPLY="${lines[2]:-exit ?} at ${lines[1]:-unknown}"
  reply=("${(@)lines[3,-1]}")
}

# _agent_relaunch_guard LABEL ENGINE NAME: the prefix every stored relaunch
# command starts with. The login relaunch runs with no shell of ours, so the
# prefix makes it (1) reach the same tmux server, (2) leave an agent the user
# ended alone, and (3) ask agent-login-check, which applies PAUSED and the
# one-conversation-per-checkout rule that agent-relaunch applies.
_agent_relaunch_guard() {
  local tmpdir="" checker="$_ZEFR_HOME/bin/agent-login-check"
  [[ -n $TMUX_TMPDIR ]] && tmpdir="export TMUX_TMPDIR=${(qq)TMUX_TMPDIR}; "
  print -r -- "${tmpdir}$(_agent_ended_guard "$1")${(qq)checker} ${(qq)2} ${(qq)3} || exit 0; "
}

# _agent_ended_guard LABEL: part (2) of that prefix by itself. It is the other
# half of the clean-exit marker _agent_wrap_cmd writes, so agent-repair adds it
# to a definition that gains the wrapper.
_agent_ended_guard() {
  print -r -- "[ -e ${(qq)$(_agent_ended_file "$1")} ] && exit 0; "
}

# ---------------------------------------------------------------------------
# Unattended agents: the opt-in the watchdog reads
# ---------------------------------------------------------------------------
# An agent left to run overnight stops for reasons nobody is there to see: its
# session goes away, or its turn halts on a quota (2026-12-06: three agy agents
# on `Individual quota reached ... Resets in 4h16m13s', idle at the prompt
# until morning). bin/agent-watchdog, run by `homebase tick', recovers from
# both -- but only for agents that were opted in, one at a time and for a
# limited time, because typing into a session is not something to do to an
# agent whose owner did not ask for it.
#
# The opt-in is LABEL.unattended beside the registry conf: key=value lines.
#   since, until        when it was given (ISO-8601) and when it lapses (epoch)
#   max_nudges, max_relaunches, nudges, relaunches
#                       the two budgets and what is spent of them
#   streak              nudges since the agent was last seen working; each one
#                       doubles the wait before the next
#   seen_hash, seen_at  the screen the watchdog last saw and since when
#   last                its last decision, in words
# agent-unattended writes the first two rows; the watchdog keeps the rest.
# agent-rm and agent-prune remove the file, task-rename carries it along.
_agent_unattended_file() { print -r -- "$(_agent_tasks_dir)/$1.unattended" }
_agent_watchdog_log() { print -r -- "${$(_agent_sessions_log):h}/watchdog.log" }

# _agent_unattended_set FILE KEY VALUE [KEY VALUE ...]: FILE with these keys
# set and its other lines kept, replaced whole. A value is one line.
_agent_unattended_set() {
  local file=$1 tmp="$1.tmp.$$" line key; shift
  local -A changes; changes=("$@")
  local -a lines
  [[ -f $file ]] && lines=("${(@f)$(<"$file")}")
  {
    for line in "${lines[@]}"; do
      [[ -n $line ]] && (( ! ${+changes[${line%%=*}]} )) && print -r -- "$line"
    done
    for key in "${(@ko)changes}"; do print -r -- "$key=${changes[$key]//$'\n'/ }"; done
  } > "$tmp" && command mv -f -- "$tmp" "$file"
}

# _agent_clock EPOCH: a time as a person reads it; _agent_span SECONDS: a
# duration, to its two largest units.
_agent_clock() {
  zmodload zsh/datetime 2>/dev/null || { print -r -- "$1"; return }
  local out; strftime -s out '%Y-%m-%d %H:%M' "$1"; print -r -- "$out"
}
_agent_span() {
  integer s=$1; (( s < 0 )) && s=0
  if   (( s >= 3600 )); then print -r -- "$(( s / 3600 ))h$(( s % 3600 / 60 ))m"
  elif (( s >= 60 ));   then print -r -- "$(( s / 60 ))m"
  else print -r -- "${s}s"; fi
}

# _agent_unattended_line LABEL: LABEL's opt-in as one line in REPLY, and the
# watchdog's last decision in reply[1]. Failure when it is not opted in.
_agent_unattended_line() {
  local file; file=$(_agent_unattended_file "$1")
  typeset -g REPLY=""; typeset -ga reply; reply=()
  [[ -f $file ]] || return 1
  zmodload zsh/datetime 2>/dev/null
  integer until=$(_agent_conf_get "$file" until 2>/dev/null) left
  left=$(( until - EPOCHSECONDS ))
  local when="until $(_agent_clock $until) ($(_agent_span $left) left)"
  (( left <= 0 )) && when="LAPSED at $(_agent_clock $until)"
  REPLY="$when, nudged $(_agent_conf_get "$file" nudges)/$(_agent_conf_get "$file" max_nudges), relaunched $(_agent_conf_get "$file" relaunches)/$(_agent_conf_get "$file" max_relaunches)"
  reply=("$(_agent_conf_get "$file" last 2>/dev/null)")
  return 0    # not the status of that read: an opt-in has no `last' at first
}

# _agent_unattended_list [ENGINE]: every opted-in agent on this machine.
_agent_unattended_list() {
  local engine=${1-} dir file label name row_engine; dir=$(_agent_tasks_dir)
  integer any=0
  for file in "$dir"/*.unattended(N); do
    label=${file:t:r}
    name=$(_agent_agent_session "$label" 2>/dev/null) || name="(no longer registered)"
    row_engine=$(_agent_agent_engine "$label" 2>/dev/null)
    [[ -z $engine || $row_engine == "$engine" ]] || continue
    _agent_unattended_line "$label" || continue
    any=1
    print -r -- "$name [${row_engine:-?}]  $REPLY"
    [[ -n $reply[1] ]] && print -r -- "    last: $reply[1]"
  done
  if (( ! any )); then
    print -u2 "agent-unattended: no ${engine:+$engine }agent is opted in (agent-unattended ENGINE NAME, in its checkout)"
    return 0
  fi
  print -r -- "log: $(_agent_watchdog_log)"
  _agent_homebase active >/dev/null 2>&1 \
    || print -r -- "note: this machine is not the homebase, so no timer runs the watchdog here (homebase on, or bin/agent-watchdog by hand)"
}

agent-unattended() {
  _agent_task_guard || return
  local usage="usage: agent-unattended [ENGINE] | ENGINE NAME [--hours N] [--nudges N] [--relaunches N] | ENGINE --off NAME"
  local engine="" task="" off=""
  integer hours=12 nudges=5 relaunches=3
  if [[ -n ${1-} ]]; then
    _agent_engine_check "$1" || { print -u2 "$usage"; return 64 }
    engine=$1; shift
  fi
  while (( $# )); do
    case $1 in
      --off) off=1 ;;
      --hours|--nudges|--relaunches)
        [[ ${2-} == <-> ]] || { print -u2 "agent-unattended: $1 takes a whole number"; return 64 }
        case $1 in
          --hours) hours=$2 ;;
          --nudges) nudges=$2 ;;
          --relaunches) relaunches=$2 ;;
        esac
        shift ;;
      -*) print -u2 "agent-unattended: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
      *)  [[ -z $task ]] || { print -u2 "$usage"; return 64 }
          task=$1 ;;
    esac
    shift
  done
  if [[ -z $task ]]; then
    [[ -z $off ]] || { print -u2 "$usage"; return 64 }
    _agent_unattended_list "$engine"
    return
  fi
  local label name file
  _agent_task_check_owner "$engine" "$task" || return
  label=$(launchd-label "$task") || return
  name=$(_agent_agent_session "$label") || {
    print -u2 "agent-unattended: no registered $engine agent '$task' in this checkout (agent-status $engine)"
    return 1
  }
  file=$(_agent_unattended_file "$label")
  if [[ -n $off ]]; then
    if [[ -f $file ]]; then
      command rm -f -- "$file"
      print -r -- "agent-unattended: $name is attended again; the watchdog leaves it alone"
    else
      print -r -- "agent-unattended: $name was not opted in"
    fi
    return 0
  fi
  (( hours >= 1 )) || { print -u2 "agent-unattended: --hours must be at least 1"; return 64 }
  zmodload zsh/datetime 2>/dev/null || { print -u2 "agent-unattended: zsh/datetime is not available"; return 1 }
  integer until=$(( EPOCHSECONDS + hours * 3600 ))
  # Written whole: opting in again starts both budgets afresh.
  command rm -f -- "$file"
  _agent_unattended_set "$file" since "$(date '+%Y-%m-%dT%H:%M:%S%z')" until $until \
    max_nudges $nudges max_relaunches $relaunches nudges 0 relaunches 0 streak 0 \
    || { print -u2 "agent-unattended: cannot write $file"; return 1 }
  print -r -- "agent-unattended: $name is unattended until $(_agent_clock $until) (${hours}h)"
  print -r -- "  session missing: agent-relaunch $engine $task, at most $relaunches times"
  print -r -- "  halted on a quota or API error and idle at the prompt: types \"${AGENT_WATCHDOG_NUDGE:-continue}\", at most $nudges times"
  print -r -- "  never: PAUSED in the mr-agents table, after a clean quit, at a question or dialog, with text typed"
  print -r -- "  stop: agent-unattended $engine --off $task    see: agent-unattended    log: $(_agent_watchdog_log)"
  _agent_homebase active >/dev/null 2>&1 \
    || print -r -- "  note: this machine is not the homebase, so no timer runs the watchdog here (homebase on, or bin/agent-watchdog by hand)"
  return 0
}

# ---------------------------------------------------------------------------
# The tmux server agents live on: what it inherits, and what it records
# ---------------------------------------------------------------------------
# A tmux server keeps the environment of whichever command started it, and
# hands that to every pane of every session afterwards. Whatever the first
# `tmux new-session' after a boot had exported is therefore in every agent and
# every shell on that server until it dies.
#
# Measured 2026-12-05 on orb-guix: the container's start-up revive ran
# `AGENT_JOB_CONFIRM=no zsh -l -c "... agent-relaunch ..."', its first kick
# started the server, and `tmux show-environment -g' held AGENT_JOB_CONFIRM=no
# and JOB_AGENT_ENGINE=claude from then on. In every pane, with no terminal --
# which is every agent -- `agent-rm any' and agent-prune's worktree step took
# that as the permission they are written to refuse without. (It also failed
# 27 assertions of tests/jobs/claude-smoke.zsh run from an agent's shell.)
# (Those are the names from before 2026-12-06; today's are AGENT_TASK_CONFIRM,
# TASK_AGENT_ENGINE and tests/tasks/claude-smoke.zsh, and both spellings are
# kept out of the server.)
#
# Two controls, because either alone leaves a gap. _agent_tmux_new and the
# shadow in agent-relaunch keep the confirm override out of the environment a
# new server would be born with. _agent_tmux_tend removes it, and the
# per-session task variables, from a server that already has them -- including
# TASK_AGENT_ENGINE (JOB_AGENT_ENGINE in a command stored before the rename),
# which a stored relaunch command exports itself.

# _agent_tmux_new ARGS...: `tmux new-session ARGS', without this shell's
# confirm override in the environment. The locals shadow the globals for this
# call only (zsh takes a shadowed parameter out of the environment too).
_agent_tmux_new() {
  local AGENT_TASK_CONFIRM CLAUDE_TASK_CONFIRM AGENT_JOB_CONFIRM CLAUDE_JOB_CONFIRM
  unset AGENT_TASK_CONFIRM CLAUDE_TASK_CONFIRM AGENT_JOB_CONFIRM CLAUDE_JOB_CONFIRM
  tmux new-session "$@"
}

# Every session's creation and close, one line each: `STAMP created NAME',
# `STAMP closed NAME'. tmux writes it (see _agent_tmux_tend), so it covers
# sessions of every kind and every way of ending: the agent quit, it failed,
# or the session was killed. Read with the exit notes it says how an agent
# went: closed and LABEL.ended is a quit, closed and LABEL.failed a failure,
# closed and neither a kill -- or a definition from before the notes existed.
# A session with no `closed' line that is not running went down with the
# server: the hook runs in the server and cannot outlive it.
#
# Why it exists: on 2026-12-04 obsidian-drift-fable was up at 18:22 and gone
# by 19:12, and nothing of ours said when or how. The answer (18:33:03, its
# Herdr pane exiting 0) had to be pieced together from Herdr's log, its layout
# snapshots and a transcript's mtime.
_agent_sessions_log() {
  local dir="${XDG_STATE_HOME:-$HOME/.local/state}/agent-jobs"
  [[ -d $dir ]] || mkdir -p -- "$dir" 2>/dev/null
  print -r -- "$dir/sessions.log"
}

# _agent_tmux_tend: bring the running server in line. Safe to repeat and
# silent when there is no server. The hooks use slot 42 of each hook array, so
# a session-created or session-closed hook of the user's own is left alone.
_agent_tmux_tend() {
  tmux has-session 2>/dev/null || return 0
  local v
  local -a vars; local w
  for w in AGENT_TASK_CONFIRM TASK_AGENT_ENGINE TASK_NAME TASK_REPO; do
    _task_env_compat --names "$w"; vars+=("${reply[@]}")   # and their old names
  done
  for v in "${vars[@]}"; do
    tmux set-environment -gu "$v" 2>/dev/null
  done
  local log event; log=$(_agent_sessions_log)
  for event in created closed; do
    # ${event}, braced: zsh reads a bare $event[42] as a subscript.
    tmux set-hook -g "session-${event}[42]" \
      "run-shell \"date '+%Y-%m-%dT%H:%M:%S%z $event #{hook_session_name}' >> ${(qq)log}\"" 2>/dev/null
  done
  return 0
}

_agent_conf_get() {
  local conf=$1 key=$2 line
  [[ -f $conf ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line == "$key="* ]]; then
      print -r -- "${line#$key=}"
      return 0
    fi
  done < "$conf"
  return 1
}

# Write a label's definition. CONVERSATION is optional and set only by
# agent-adopt: it records which conversation the relaunch command pins, so the
# registry can be read back and audited without parsing that command.
# ID is the task's id (see "Task ids" below), also optional: when it is not
# given, the id the definition already holds is kept, so a rewrite that knows
# nothing of ids (agent-repair) does not drop it.
_agent_conf_save() {
  local label=$1 engine=$2 task=$3 name=$4 root=$5 relaunch=$6 conversation=${7-} id=${8-}
  local conf=$(_agent_conf_file "$label")
  local tmp="${conf}.tmp.$$"
  [[ -n $id ]] || id=$(_agent_conf_get "$conf" id 2>/dev/null)
  {
    print -r -- "engine=$engine"
    print -r -- "task=$task"
    print -r -- "name=$name"
    print -r -- "root=$root"
    [[ -n $id ]] && print -r -- "id=$id"
    [[ -n $conversation ]] && print -r -- "conversation=$conversation"
    print -r -- "relaunch=$relaunch"
  } > "$tmp" && mv -f "$tmp" "$conf"
}

# ---------------------------------------------------------------------------
# Task ids: a fixed id per task, beside the name
# ---------------------------------------------------------------------------
# A task's tmux session name is what a person reads and types, and it is going
# to become changeable (a meaningful word instead of `sonnet2'; decided
# 2026-12-05). The id is the part that does not change: the current prefix of
# bin/session-id-prefixes (`t-'; `jb-' before 2026-12-06, still read) and four
# characters, minted once when the task is first
# registered, written as `id=' in the registry record and as the session
# option @session-id, and set again by the stored relaunch command when the
# session is recreated. bin/session-ids lists and resolves them. The option was
# @job-id until 2026-12-06: a session from before, or one recreated by a
# relaunch command stored before, carries only that, so both are read and
# only @session-id is set.
#
# So far the id is only RECORDED. Every lookup in this file is still by name
# or label, exactly as before; a task registered before ids existed gets one
# the next time agent-run or agent-adopt touches it.

# _agent_task_id_taken ID: is ID already a registered task's, or a live
# session's, on this machine?
_agent_task_id_taken() {
  local id=$1 f
  for f in "$(_agent_tasks_dir)"/*.conf(N); do
    [[ $(_agent_conf_get "$f" id 2>/dev/null) == "$id" ]] && return 0
  done
  # Both options, `|'-separated (tmux prints a tab or newline in -F as `_').
  tmux list-sessions -F '#{@session-id}|#{@job-id}' 2>/dev/null | command tr '|' '\n' | command grep -qxF -- "$id"
}

# _agent_task_id_prefixes: reply=(CURRENT LEGACY...), the id prefixes of
# bin/session-id-prefixes (PREFIX<TAB>VERSION<TAB>NOTE, `#' comments), current
# (highest VERSION) first. The one list of prefixes: nothing here keeps a copy.
# Read once per call of the mint or resolve function that needs it. A line it
# cannot parse, a missing file or a tie for the highest version is reported
# and fails; no prefix is guessed.
_agent_task_id_prefixes() {
  local file=$_ZEFR_HOME/bin/session-id-prefixes line current=
  [[ -r $file ]] || file=${ZEFR_HOME:-$HOME/dot_files}/bin/session-id-prefixes
  local -i best=-1 ties=0
  local -a fields others
  typeset -ga reply; reply=()
  [[ -r $file ]] || { print -u2 "agent-*: cannot read the id prefixes ($file)"; return 1 }
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == '#'* || -z ${line//[[:space:]]/} ]] && continue
    fields=("${(@ps:\t:)line}")
    if ! [[ $fields[1] == [a-z]*- && $fields[1] != *[^a-z-]* && $fields[2] == <-> ]]; then
      print -u2 -r -- "agent-*: $file: cannot parse the line '$line'"
      return 1
    fi
    if (( fields[2] > best )); then
      [[ -n $current ]] && others+=("$current")
      current=$fields[1] best=$fields[2] ties=0
    else
      (( fields[2] == best )) && ties=1
      others+=("$fields[1]")
    fi
  done < "$file"
  [[ -n $current ]] || { print -u2 "agent-*: $file lists no id prefix"; return 1 }
  (( ties )) && { print -u2 "agent-*: $file: two prefixes share the highest version $best"; return 1 }
  reply=("$current" "${others[@]}")
}

# _agent_task_id_mint: print an id nothing on this machine uses yet: the
# current prefix of bin/session-id-prefixes and four characters.
_agent_task_id_mint() {
  local chars=abcdefghijklmnopqrstuvwxyz0123456789 id prefix
  local -i i try
  local -a bytes
  _agent_task_id_prefixes || return 1
  prefix=$reply[1]
  for (( try = 0; try < 100; try++ )); do
    # From /dev/urandom, not $RANDOM: callers run this in $(...), and zsh
    # hands every such subshell the same $RANDOM sequence until the parent
    # reads it, so a removed task's id would be minted again for the next one.
    bytes=( $(command od -An -N4 -tu1 /dev/urandom 2>/dev/null) )
    (( $#bytes == 4 )) || bytes=( $RANDOM $RANDOM $RANDOM $RANDOM )
    id=$prefix
    for (( i = 1; i <= 4; i++ )); do id+=${chars[bytes[i] % $#chars + 1]}; done
    _agent_task_id_taken "$id" || { print -r -- "$id"; return 0 }
  done
  print -u2 "agent-*: could not mint a free task id"
  return 1
}

# _agent_task_id_for LABEL NAME: the id of the task registered as LABEL with
# session NAME: the one its record holds, else the one its live session
# carries, else a new one.
_agent_task_id_for() {
  local id
  id=$(_agent_conf_get "$(_agent_conf_file "$1")" id 2>/dev/null)
  # `=NAME:' and not `=NAME': without the colon set-option and show-options
  # read the target as a window and find nothing (measured, tmux 3.6b).
  [[ -n $id ]] || id=$(tmux show-options -qv -t "=$2:" @session-id 2>/dev/null)
  [[ -n $id ]] || id=$(tmux show-options -qv -t "=$2:" @job-id 2>/dev/null)
  [[ -n $id ]] || id=$(_agent_task_id_mint) || return
  print -r -- "$id"
}

# ---------------------------------------------------------------------------
# A task that is not named yet: the TBD placeholder, and `WORD+'
# ---------------------------------------------------------------------------
# agent-run used to refuse a missing NAME. It now starts the task under a
# placeholder, TBD-<engine>, so a session whose purpose is not known yet does
# not have to be called `sonnet2'. A NAME that ends in `+' asks for the first
# free name of that word: `claude-run TBD-sonnet+' gives TBD-sonnet, then
# TBD-sonnet2, TBD-sonnet3. Without the `+' a task name is taken literally,
# as before, so `claude-run fix-login' twice still returns to the one session.

# _agent_task_free NAME: is nothing in this checkout or this machine's
# registry using NAME? Checked without regard to letter case for the files
# under logs/, because on a case-insensitive disk Sol2 and sol2 are one file.
_agent_task_free() {
  local task=$1 name label f root
  name=$(task-name "$task") || return 1
  label=$(launchd-label "$task") || return 1
  tmux has-session -t "=$name" 2>/dev/null && return 1
  _agent_find_meta "$label" >/dev/null 2>&1 && return 1
  _agent_marker_link_live "$label" && return 1
  root=$(task-root)
  for f in "$root"/logs/*(N); do
    case ${f:t:l} in
      ${task:l}.task|${task:l}.job|${task:l}.notes.md|${task:l}.recap.md) return 1 ;;
    esac
  done
  return 0
}

# _agent_task_next WORD: print the first free of WORD, WORD2, WORD3, ...
_agent_task_next() {
  local word=$1 cand
  local -i n
  word=$(_task_name "$word") || return
  for (( n = 1; n <= 99; n++ )); do
    cand=$word; (( n > 1 )) && cand+=$n
    _agent_task_free "$cand" && { print -r -- "$cand"; return 0 }
  done
  print -u2 "agent-run: no free name for '$word' up to ${word}99"
  return 1
}

_agent_find_meta() {
  local target=$1 label conf plist
  if [[ $target == *.conf ]]; then
    [[ -f $target ]] && { print -r -- "conf $target"; return 0; }
    label=${${target:t}%.conf}
  elif [[ $target == *.plist ]]; then
    label=${${target:t}%.plist}
    conf=$(_agent_conf_file "$label")
    [[ -f $conf ]] && { print -r -- "conf $conf"; return 0; }
    [[ -f $target ]] && { print -r -- "plist $target"; return 0; }
    return 1
  else
    label=$target
  fi
  conf=$(_agent_conf_file "$label")
  [[ -f $conf ]] && { print -r -- "conf $conf"; return 0; }
  plist=$(_launchd_plist "$label")
  [[ -f $plist ]] && { print -r -- "plist $plist"; return 0; }
  return 1
}

# The reminder-and-Enter before a new session. A function of its own so the
# smoke test can shadow it, and a no-op off a terminal so nothing scripted can
# block on it.
_agent_task_confirm() {
  local task=$1 name=$2 engine=$3
  [[ -t 0 ]] && ! _agent_confirm_off || return 0
  print -u2 -- "agent-run: about to start '$name' in tmux. To leave and come back:"
  print -u2 -- "  C-b d               detach; the session keeps running"
  print -u2 -- "  tmux-go $task       attach again"
  print -u2 -- "  tmux-logs $task     watch logs/$task.latest.log from outside"
  print -u2 -- "  agent-rm $engine $task  when it is done (session + agent; transcript kept)"
  local reply
  read -r "reply?agent-run: press Enter to launch, Ctrl-C to abort: " || { print -u2; return 130 }
}

_agent_task_guard() {
  (( $+functions[task-name] && $+functions[task-root] )) \
    || { print -u2 "agent-*: .tasks.zsh is not sourced"; return 1 }
}

_agent_engine_check() {
  case $1 in
    claude|agy|grok|codex) return 0 ;;
    *) print -u2 "agent-*: expected ENGINE claude, agy, codex or grok; got '$1'"; return 64 ;;
  esac
}

agent-run() {
  _agent_task_guard || return
  local engine=${1-} task=${2-}
  [[ -n $engine ]] || { print -u2 "usage: agent-run ENGINE [NAME|WORD+] [PROMPT ...]"; return 64 }
  _agent_engine_check "$engine" || return
  shift; (( $# )) && shift
  # No NAME: the placeholder, numbered when it is taken. WORD+: the first
  # free name of WORD. See "A task that is not named yet" above.
  [[ -n $task ]] || task="TBD-$engine+"
  if [[ $task == *+ ]]; then
    task=$(_agent_task_next "${task%+}") || return
    print -u2 "agent-run: using the free task name '$task'"
  fi
  local name root bin tmux_bin
  name=$(task-name "$task") || return
  root=$(task-root); bin=$(_agent_bin "$engine") || return; tmux_bin=${commands[tmux]:?tmux not on PATH}
  _agent_task_check_owner "$engine" "$task" || return
  local label; label=$(launchd-label "$task") || return
  local id; id=$(_agent_task_id_for "$label" "$name") || return
  # Starting or refreshing a task means it is wanted again.
  command rm -f -- "$(_agent_ended_file "$label")" "$(_agent_failed_file "$label")"
  # TASK_NAME / TASK_REPO in the session's environment, so that a recap skill
  # running inside this session can write logs/<task>.recap.md without
  # being told which task it is (.tasks.zsh, _task_tmux_env_flags; empty on a
  # tmux older than 3.2). Computed once and used for BOTH the session started
  # here and the one the relaunch agent recreates at login, because a session
  # that came back after a reboot must know the same things it knew before.
  local -a cenv; _task_tmux_env_flags local "$task"; cenv=("${reply[@]}")
  # Joined and quoted OUTSIDE double quotes, the trap tmux-run documents: in
  # them zsh joins the array before (qq) applies and both -e flags arrive as
  # one word.
  local cenvq=${(j: :)${(qq)cenv}}; [[ -n $cenvq ]] && cenvq+=" "

  if tmux has-session -t "=$name" 2>/dev/null; then
    if (( $# )); then
      print -u2 "agent-run: '$name' is already running -- a prompt would start a second $engine in the same checkout; refusing. Attach with: tmux-go $task"
      return 1
    fi
    print -u2 "agent-run: '$name' already running; refreshing its relaunch agent and attaching"
    [[ $engine == agy ]] && tmux set-option -t "=$name" mouse on 2>/dev/null
  else
    _agent_task_confirm "$task" "$name" "$engine" || return
    task-init || return
    local start_args=$(_agent_start_args "$engine")
    local -a cmd; cmd=("$bin" ${(z)start_args})
    if (( $# > 0 )); then
      if [[ $engine == agy ]]; then
        cmd+=("-i" "$*")
      else
        cmd+=("$@")
      fi
    fi
    # Quote each argument for the sh -c tmux uses. Done OUTSIDE double quotes:
    # inside them zsh would join the array into one word before (qq) applies
    # (the same trap tmux-run documents).
    local quoted_cmd=${(j: :)${(qq)cmd}}
    # Before, so a server that already carries a leak does not hand it to this
    # session; after, for the server this call may just have started.
    _agent_tmux_tend
    _agent_tmux_new -d -s "$name" -n "$engine" -c "$root" "${cenv[@]}" "$(_agent_wrap_cmd "$label" "$quoted_cmd")" || return
    _agent_tmux_tend
    tmux set-option -t "$name" @agent-task-engine "$engine" || return
    [[ $engine == agy ]] && tmux set-option -t "$name" mouse on 2>/dev/null
    print -u2 "agent-run: started '$name' at $root  ($bin $start_args${@:+ + prompt})"
  fi
  # On the session whichever branch ran: one that was already running may
  # predate ids.
  tmux set-option -t "=$name:" @session-id "$id" 2>/dev/null

  # The relaunch: at login, recreate the session with --continue unless it is
  # already there. `tmux new-session -A -d` is NOT used: with no tty (launchd)
  # the -A branch tries to attach and fails, and task-tee would log an exit 1.
  # launchd hands the agent a bare environment, so a non-default tmux socket
  # directory (TMUX_TMPDIR, as the smoke test uses) is carried explicitly;
  # otherwise the relaunch would land on a different tmux server than the one
  # `has-session` is about to be asked on.
  local resume_args=$(_agent_resume_args "$engine")
  local -a resume_cmd; resume_cmd=("$bin" ${(z)resume_args})
  local resume=${(j: :)${(qq)resume_cmd}}
  resume=$(_agent_wrap_cmd "$label" "$resume")
  # Persist ownership in the registry as well as the live tmux session.
  # The fixed marker also works on tmux versions without new-session -e.
  local envp="export TASK_AGENT_ENGINE=$engine; $(_agent_relaunch_guard "$label" "$engine" "$task")"
  local tmuxq=${(qq)tmux_bin}
  local relaunch="${envp}${tmuxq} has-session -t ${(qq):-=$name} 2>/dev/null || $tmuxq new-session -d -s ${(qq)name} -n ${(qq)engine} -c ${(qq)root} ${cenvq}${(qq)resume}; $tmuxq set-option -t ${(qq)name} @agent-task-engine ${(qq)engine}"
  [[ $engine == agy ]] && relaunch+="; $tmuxq set-option -t ${(qq)name} mouse on"
  relaunch+="; $tmuxq set-option -t ${(qq)name} @session-id ${(qq)id}"

  # Persist definition in the cross-platform registry
  _agent_conf_save "$label" "$engine" "$task" "$name" "$root" "$relaunch" "" "$id"

  if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
    launchd-run "$task" --restart no -- /bin/sh -c "$relaunch" 2>/dev/null \
      || { print -u2 "agent-run: session is up but the relaunch agent failed to load (launchd-status $task)"; return 1 }
    print -u2 "agent-run: relaunch-at-login agent $label loaded"
  else
    # The record every other runner writes (tmux-run, launchd-run, docker-run
    # all call _task_record). launchd-run wrote it for us on darwin and nothing
    # did here, so this checkout had no account of WHEN the task was started --
    # and agent-relaunch's documented "newest record wins" rule silently
    # degraded to comparing definition mtimes on every non-darwin host.
    _task_record "$task" "at=$(_task_now)" runner=registry "root=$root" \
      restart=no "cmd=$(_task_quote_argv /bin/sh -c "$relaunch")"
    print -u2 "agent-run: registered agent $label"
  fi
  _task_tmux_attach local "$name"
}

# ---------------------------------------------------------------------------
# Finding the agent-run agents: from the plists, not from the label
# ---------------------------------------------------------------------------
# A label says local.task.<repo>.<task>, and for a long time that was enough to
# reconstruct the session name. It is not, and must not be relied on: the repo
# component is pinnable (TASK_LAUNCHD_SLUG), so the label and the session name
# can legitimately disagree. The authority is the agent's own relaunch command,
# which contains the name verbatim -- `new-session -d -s '<name>'' as agent-run
# wrote it. Reading it back from there also answers the other question these
# verbs must not get wrong: whether an agent is a agent-run agent at all.
#
# That distinction is the whole safety of agent-relaunch. A plain launchd-run
# task has no tmux session, so "its session is missing" is true of it always, and
# kickstarting it would restart somebody's build. Only an agent whose program
# recreates a tmux session is ever kicked.

# The loaded agent-run agents under the launchd prefix, one label per line.
#
# Enumerated from the PLISTS on disk and then confirmed one label at a time with
# `launchctl print' (_launchd_loaded) -- deliberately NOT by parsing one big
# `launchctl list'. Measured while writing the live-holder rule below: under the
# load of a suite that is kickstarting agents, `launchctl list' intermittently
# came back WITHOUT agents that `launchctl print' found a moment later, and the
# tests failed in a way that took a diagnostic run to explain.
#
# A short survey here is not merely incomplete, it is dangerous. agent-relaunch
# decides what to kickstart from it: an agent missing from the list is an agent
# whose live session does not hold its checkout, and the neighbour gets kicked
# — the exact double-`--continue' this rule exists to prevent. The filesystem
# does not flicker, and `launchctl print' answers about one label at a time.
#
# It also narrows the survey to agents whose plist is in THIS $HOME, which is
# what keeps the smoke suite's scratch $HOME from ever surveying the user's real
# agents.
_agent_task_labels() {
  local prefix f label
  local -A seen
  # local.task.* and the local.job.* of agents from before 2026-12-06.
  _launchd_prefixes; local -a prefixes; prefixes=("${reply[@]}")
  if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
    for prefix in "${prefixes[@]}"; do
      for f in "$HOME"/Library/LaunchAgents/"$prefix."*.plist(N); do
        label=${${f:t}%.plist}
        if _launchd_loaded "$label"; then
          seen[$label]=1
          print -r -- "$label"
        fi
      done
    done
  fi
  local reg_dir
  reg_dir=$(_agent_tasks_dir)
  local -a confs; for prefix in "${prefixes[@]}"; do confs+=("$reg_dir/$prefix."*.conf(N)); done
  for f in "${confs[@]}"; do
    label=${${f:t}%.conf}
    if [[ -z ${seen[$label]-} ]]; then
      if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
        _launchd_loaded "$label" && print -r -- "$label"
      else
        print -r -- "$label"
      fi
    fi
  done
}
# The session name an agent's relaunch command recreates; failure when
# it is not an agent-run agent.
# The registry readers below name the meta file's path `mpath', never `path':
# zsh's `path' is the array tied to $PATH, so `local path=...' replaced the
# whole command search path and the next `command cat' / `command plutil'
# failed. That silently hid every agent defined only by a launchd plist (no
# registry conf) from agent-status, -relaunch, -rm and -prune -- 24 of 55
# rows on minius (2026-11-24). .tasks.zsh learned the same lesson as `spath'.
_agent_agent_session() {
  local -a meta; meta=(${(f)"$(_agent_find_meta "$1")"})
  [[ -n $meta[1] ]] || return 1
  local type=${meta[1]%% *} mpath=${meta[1]#* }
  if [[ $type == conf ]]; then
    local name; name=$(_agent_conf_get "$mpath" "name") || return 1
    print -r -- "$name"
    return 0
  fi
  local plist=$mpath xml rest
  [[ -f $plist ]] || return 1
  xml=$(command cat -- "$plist" 2>/dev/null) || return 1
  rest=${xml#*new-session -d -s }
  [[ $rest == "$xml" ]] && return 1
  [[ $rest == \'* ]] || return 1
  rest=${rest#\'}; rest=${rest%%\'*}
  [[ -n $rest ]] || return 1
  print -r -- "$rest"
}
_agent_agent_wd() {
  local -a meta; meta=(${(f)"$(_agent_find_meta "$1")"})
  [[ -n $meta[1] ]] || return 1
  local type=${meta[1]%% *} mpath=${meta[1]#* }
  if [[ $type == conf ]]; then
    local wd; wd=$(_agent_conf_get "$mpath" "root") || return 1
    print -r -- "$wd"
    return 0
  fi
  command plutil -extract WorkingDirectory raw -o - -- "$mpath" 2>/dev/null
}

# Engine marker from conf or plist. For pre-marker plists, read the
# executable in the nested resume command, never the old hardcoded window name.
_agent_agent_engine() {
  local -a meta; meta=(${(f)"$(_agent_find_meta "$1")"})
  [[ -n $meta[1] ]] || return 1
  local type=${meta[1]%% *} mpath=${meta[1]#* }
  if [[ $type == conf ]]; then
    local engine; engine=$(_agent_conf_get "$mpath" "engine") || return 1
    _agent_engine_check "$engine" 2>/dev/null || return 1
    print -r -- "$engine"
    return 0
  fi
  local cmd rest engine
  _agent_agent_session "$mpath" >/dev/null || return 1
  cmd=$(command plutil -extract ProgramArguments.4 raw -o - -- "$mpath" 2>/dev/null) || return 1
  # TASK_AGENT_ENGINE, or JOB_AGENT_ENGINE in a command stored before 2026-12-06.
  if [[ $cmd == 'export '(TASK|JOB)'_AGENT_ENGINE='* ]]; then
    rest=${cmd#export *_AGENT_ENGINE=}; engine=${rest%%;*}
    _agent_engine_check "$engine" 2>/dev/null || return 1
    print -r -- "$engine"
    return 0
  fi
  local -a words resume
  words=(${(z)cmd}); rest=${(Q)words[-1]}
  resume=(${(z)rest}); engine=${${(Q)resume[1]}:t}
  case $engine in
    claude|agy|codex|grok) print -r -- "$engine" ;;
    *)
      if [[ $rest == *' --permission-mode '*' --continue' ]]; then
        print -r -- claude
      else
        return 1
      fi ;;
  esac
}

_agent_agent_relaunch_cmd() {
  local -a meta; meta=(${(f)"$(_agent_find_meta "$1")"})
  [[ -n $meta[1] ]] || return 1
  local type=${meta[1]%% *} mpath=${meta[1]#* }
  if [[ $type == conf ]]; then
    local cmd; cmd=$(_agent_conf_get "$mpath" "relaunch") || return 1
    print -r -- "$cmd"
    return 0
  fi
  command plutil -extract ProgramArguments.4 raw -o - -- "$mpath" 2>/dev/null
}

# The conversation an adopted agent is pinned to, and failure for an ordinary
# --continue agent. Only the registry records it: a legacy plist predates
# agent-adopt, so a plist-only agent is never pinned.
_agent_agent_conversation() {
  local -a meta; meta=(${(f)"$(_agent_find_meta "$1")"})
  [[ -n $meta[1] ]] || return 1
  local type=${meta[1]%% *} mpath=${meta[1]#* }
  [[ $type == conf ]] || return 1
  local conv; conv=$(_agent_conf_get "$mpath" "conversation") || return 1
  [[ -n $conv ]] || return 1
  print -r -- "$conv"
}

# Names are shared with plain tmux/launchd tasks. Check BOTH resources before
# attaching, replacing a definition or removing anything. An unloaded definition still
# owns its name. Matching legacy plists can identify sessions without a tag.
_agent_task_check_owner() {
  local engine=$1 task=$2 label meta_path name root owner="" wd saved_name live_owner
  label=$(launchd-label "$task") || return
  name=$(task-name "$task") || return
  root=$(task-root)
  local -a meta; meta=(${(f)"$(_agent_find_meta "$label")"})
  if [[ -n $meta[1] ]]; then
    meta_path=${meta[1]#* }
    owner=$(_agent_agent_engine "$meta_path")
    wd=$(_agent_agent_wd "$meta_path"); saved_name=$(_agent_agent_session "$meta_path")
    if [[ $owner != "$engine" || $wd != "$root" || $saved_name != "$name" ]]; then
      print -u2 "agent-*: '$task' conflicts with $label (${owner:-unrecognized task}, checkout $wd); refusing"
      return 1
    fi
  elif [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )) && _launchd_loaded "$label"; then
    print -u2 "agent-*: '$label' is loaded without a readable plist; refusing"
    return 1
  fi
  if tmux has-session -t "=$name" 2>/dev/null; then
    live_owner=$(tmux show-options -qv -t "$name" @agent-task-engine 2>/dev/null)
    [[ -n $live_owner ]] || live_owner=$(tmux show-options -qv -t "$name" @agent-job-engine 2>/dev/null)
    if [[ ${live_owner:-$owner} != "$engine" ]]; then
      print -u2 "agent-*: session '$name' belongs to ${live_owner:-${owner:-an unrecognized task}}; refusing"
      return 1
    fi
  fi
  return 0
}
# The last `at=' of a checkout's per-task record: when that task was last
# STARTED. Compared as a string, which is right for ISO-8601 stamps written by
# one machine in one zone -- and the tie-break below falls through to the definition
# mtime whenever it is missing rather than inventing an order.
_agent_agent_at() {
  local f; _task_record_path "$1" "$2"; f=$REPLY    # .task, else a pre-rename .job
  [[ -f $f ]] || return 1
  command awk 'index($0, "at=") == 1 { v = substr($0, 4) }
               END { if (v == "") exit 1; print v }' "$f"
}
_agent_agent_mtime() {
  local -a meta; meta=(${(f)"$(_agent_find_meta "$1")"})
  local mpath
  if [[ -n $meta[1] ]]; then
    mpath=${meta[1]#* }
  else
    mpath=$1
  fi
  local -a s
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  zstat -A s +mtime -- "$mpath" 2>/dev/null || return 1
  print -r -- "$s[1]"
}

# _agent_find_any NAME: every registered agent NAME refers to, one row each,
# tab-separated: LABEL ENGINE NAME SESSION DIR. NAME matches a row when it is
# the row's task (the label's last segment: _task_name forbids dots, so that
# split is exact), its tmux session name, or its full label. Task names are
# only unique per checkout -- agy1 can exist in three repos -- which is why a
# match can be several rows and why callers go through _agent_pick_any.
_agent_find_any() {
  local want=$1 label engine task name wd
  local -a labels; labels=(${(f)"$(_agent_task_labels)"})
  for label in "${labels[@]}"; do
    [[ -n $label ]] || continue
    task=${label##*.}
    name=$(_agent_agent_session "$label") || continue
    [[ $want == "$task" || $want == "$name" || $want == "$label" ]] || continue
    engine=$(_agent_agent_engine "$label") || continue
    wd=$(_agent_agent_wd "$label") || continue
    print -r -- "$label"$'\t'"$engine"$'\t'"$task"$'\t'"$name"$'\t'"$wd"
  done
}

# _agent_pick_any CALLER NAME: resolve NAME to exactly one row of
# _agent_find_any, set reply=(LABEL ENGINE NAME SESSION DIR), return 0.
# One match is taken as is. Several are offered as a choice when a person is
# at the terminal -- fzf when installed, else a numbered list -- and are
# listed with a non-zero return otherwise, since a prompt nobody can answer
# would hang an agent or a script.
_agent_pick_any() {
  local caller=$1 want=$2 row
  local -a rows; rows=(${(f)"$(_agent_find_any "$want")"})
  reply=()
  if (( ! $#rows )); then
    print -u2 "$caller: no agent session is named '$want' (try: agent-status all)"
    return 1
  fi
  if (( $#rows == 1 )); then
    row=$rows[1]
  elif [[ -t 0 && -t 2 ]]; then
    local -a shown; local r
    for r in "${rows[@]}"; do
      shown+=("$(printf '%-7s %-34s %s' "${${(ps:\t:)r}[2]}" "${${(ps:\t:)r}[4]}" "${${(ps:\t:)r}[5]}")")
    done
    local choice="" i
    if (( $+commands[fzf] )); then
      choice=$(print -rl -- "${shown[@]}" | fzf --height=~40% --reverse \
        --prompt="$caller $want> " --header="several sessions match '$want'") || return 1
    else
      print -u2 "$caller: several sessions match '$want':"
      for (( i = 1; i <= $#shown; i++ )); do print -u2 -- "  $i) $shown[i]"; done
      local n; read "n?Which one? [1-$#shown, Enter to cancel] " || return 1
      [[ $n == <1-> ]] && (( n <= $#shown )) || return 1
      choice=$shown[n]
    fi
    for (( i = 1; i <= $#shown; i++ )); do
      [[ $shown[i] == "$choice" ]] && { row=$rows[i]; break }
    done
    [[ -n $row ]] || return 1
  else
    print -u2 "$caller: several sessions match '$want'; name one by its session:"
    for row in "${rows[@]}"; do
      print -u2 -- "  $(printf '%-7s %-34s %s' "${${(ps:\t:)row}[2]}" "${${(ps:\t:)row}[4]}" "${${(ps:\t:)row}[5]}")"
    done
    return 1
  fi
  reply=("${(@ps:\t:)row}")
}

# agent-status ENGINE [NAME]: with a task, tmux-status + launchd-status for it;
# with none, every loaded agent for this engine, whether it is up, and where.
#
# agent-status all: that list for every engine. Each engine gets a `== ENGINE'
# heading, printed only once it has a row, so engines with no sessions stay
# out of the way; a single line says so when no engine has any.
agent-status() {
  _agent_task_guard || return
  local engine=$1
  if [[ $engine == any ]]; then
    (( $# == 2 )) || { print -u2 "usage: agent-status any NAME|SESSION|LABEL"; return 64 }
    _agent_pick_any agent-status "$2" || return
    # The NAME form reads the checkout from the cwd, so run it from the
    # session's own directory, in a subshell to leave the caller's cwd alone.
    ( cd -- "$reply[5]" && agent-status "$reply[2]" "$reply[3]" )
    return
  fi
  if [[ $engine == all ]]; then
    (( $# == 1 )) || { print -u2 "usage: agent-status all   (takes no NAME)"; return 64 }
    local e
    local -i _agent_status_found=0
    for e in claude agy codex grok; do
      _agent_status_heading=$e agent-status "$e" || return
    done
    (( _agent_status_found )) || print -u2 "agent-status: no agents are registered for any engine"
    return 0
  fi
  _agent_engine_check "$engine" || return
  (( $# <= 2 )) || { print -u2 "usage: agent-status ENGINE [NAME]"; return 64 }
  shift
  if (( $# == 0 )); then
    local -a labels; labels=(${(f)"$(_agent_task_labels)"})
    local label name wd state
    integer any=0

    local c_label="" c_name="" c_wd="" c_up="" c_missing="" c_reset=""
    if [[ -t 1 && -z ${NO_COLOR-} ]]; then
      c_label=$'\e[36m'; c_name=$'\e[33m'; c_wd=$'\e[90m'
      c_up=$'\e[32m'; c_missing=$'\e[31m'; c_reset=$'\e[0m'
    fi

    for label in "${labels[@]}"; do
      [[ -n $label ]] || continue
      name=$(_agent_agent_session "$label") || continue
      [[ $(_agent_agent_engine "$label") == "$engine" ]] || continue
      wd=$(_agent_agent_wd "$label")
      # Under `agent-status all': this engine's heading, before its first row.
      if (( ! any )) && [[ -n ${_agent_status_heading-} ]]; then
        print "== $engine"
        (( ${+_agent_status_found} )) && _agent_status_found=1
      fi
      any=1
      if tmux has-session -t "=$name" 2>/dev/null; then
        state="${c_up}up      ${c_reset}"
      elif _agent_ended_at "$label" >/dev/null; then
        state="${c_wd}ended   ${c_reset}"   # quit cleanly; agent-prune removes it
      else
        state="${c_missing}MISSING ${c_reset}"
      fi
      printf "${c_label}%-38s${c_reset} ${c_name}%-28s${c_reset} %s ${c_wd}%s${c_reset}\n" "$label" "$name" "$state" "$wd"
    done
    if (( ! any )) && [[ -z ${_agent_status_heading-} ]]; then
      if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
        print -u2 "agent-status: no $engine agents are loaded (agent-run $engine NAME loads one)"
      else
        print -u2 "agent-status: no $engine agents are registered (agent-run $engine NAME registers one)"
      fi
    fi
    return 0
  fi
  local task=$1
  _agent_task_check_owner "$engine" "$task" || return
  tmux-status "$task"
  if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
    launchd-status "$task"
  else
    local label conf
    label=$(launchd-label "$task") || return
    conf=$(_agent_conf_file "$label")
    if [[ -f $conf ]]; then
      print "agent: $label (registered)"
      print "       conf $conf"
    else
      print "agent: no agent '$label'"
    fi
  fi
  if _agent_unattended_line "$(launchd-label "$task")"; then
    print -r -- "unattended: $REPLY"
    [[ -n $reply[1] ]] && print -r -- "       last: $reply[1]"
  fi
  return 0
}

# agent-relaunch ENGINE [--all|NAME]
#
# The verb for "the tmux server went away and my Claude sessions did with it".
# Recovery used to be a `launchctl kickstart gui/$UID/local.task.<repo>.<task>'
# typed once per checkout, skipping by hand the ones that share a checkout
# (2026-09-20, after the server died).
#
# For every loaded agent of this engine whose session is missing: kickstart it
# at most once per checkout, and never beside a live session of this engine.
#
# Both halves of that are the same fact. `agent --continue' resumes the most
# recent conversation whose cwd is the repo root, so a checkout has room for
# exactly one resumed Claude:
#
#   * two MISSING agents in one checkout -- they are ranked (below), the better
#     one is kicked, the other is named with the reason;
#   * one LIVE and one missing -- nothing is kicked. Relaunching the missing
#     neighbour would open the conversation the live session is already showing,
#     a second time, in a second tmux session, beside the one the user is
#     sitting in. The live agent HOLDS the checkout and the missing one is
#     reported as skipped, naming the holder.
#
# The second case is not hypothetical: on this machine `lim' and
# `ros2-classroom' each carry two agent-run agents on one checkout
# (local.task.lim.tasks + local.task.lim.stage-27, and the ros2-classroom pair),
# so "one live, one missing" is the ordinary state after a server dies and one
# session is brought back by hand.
#
# Liveness is therefore surveyed across EVERY loaded agent-run agent, before
# any NAME filter is applied: `agent-relaunch stage-27' must still see that
# `lim-tasks' is live in the same checkout, or the argument form would be a way
# around the rule.
agent-relaunch() {
  _agent_task_guard || return
  local engine=$1
  _agent_engine_check "$engine" || return
  shift
  local usage="usage: agent-relaunch ENGINE [--all|NAME|--check NAME]"
  local want="" check=""
  case ${1-} in
    ""|--all|-a) ;;
    --check) check=1; shift
             [[ -n ${1-} ]] || { print -u2 "$usage"; return 64 }
             want=$(launchd-label "$1") || return
             _agent_task_check_owner "$engine" "$1" || return
             set -- "$1" ;;
    -*) print -u2 "agent-relaunch: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
    *)  want=$(launchd-label "$1") || return
        _agent_task_check_owner "$engine" "$1" || return ;;
  esac
  (( $# > 1 )) && { print -u2 "$usage"; return 64 }

  # Survey all tasks of this ENGINE before filtering by NAME: a live sibling
  # of the same engine holds the checkout; another engine does not.
  local -a labels; labels=(${(f)"$(_agent_task_labels)"})
  local -A nameof wdof taskof holder pinned
  local -a missing live
  local label name wd
  for label in "${labels[@]}"; do
    [[ -n $label ]] || continue
    name=$(_agent_agent_session "$label") || continue    # not a agent-run agent
    [[ $(_agent_agent_engine "$label") == "$engine" ]] || continue
    wd=$(_agent_agent_wd "$label")
    nameof[$label]=$name; wdof[$label]=$wd; taskof[$label]=${label##*.}
    # An adopted agent resumes a conversation BY ID (agent-adopt), so it does
    # not compete for the checkout's single "most recent conversation": it
    # neither holds the checkout against its siblings nor can be outranked by
    # them. Only --continue agents are subject to the one-per-checkout rule.
    _agent_agent_conversation "$label" >/dev/null 2>&1 && pinned[$label]=1
    if tmux has-session -t "=$name" 2>/dev/null; then
      live+=("$label")
      # First live --continue agent seen in a checkout is named as its holder.
      [[ -n $wd && -z ${pinned[$label]-} && -z ${holder[$wd]-} ]] && holder[$wd]=$label
    else
      missing+=("$label")
    fi
  done

  # Only now does a named NAME narrow things down.
  if [[ -n $want && -z $check ]]; then
    live=(${(M)live:#$want})
    missing=(${(M)missing:#$want})
  fi
  # --check is the login gate: the stored relaunch command asks it whether this
  # one agent may start, and it must see its siblings to answer. A session that
  # is already up needs no answer.
  if [[ -n $check ]]; then
    (( ${live[(Ie)$want]} )) && return 0
    (( ${missing[(Ie)$want]} )) || return 0   # not an agent-run agent
  fi

  if (( ! $#live && ! $#missing )); then
    [[ -n $check ]] && return 0   # not a registered agent: nothing to gate
    if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
      print -u2 "agent-relaunch: no loaded $engine agents${want:+ for $want}"
    else
      print -u2 "agent-relaunch: no registered $engine agents${want:+ for $want}"
    fi
    return 1
  fi
  if [[ -z $check ]]; then
    for label in "${live[@]}"; do
      print -u2 "agent-relaunch: $nameof[$label] is already up -- leaving it alone"
    done
    if (( ! $#missing )); then
      print -u2 "agent-relaunch: nothing to relaunch"
      return 0
    fi
  fi

  # One per checkout, and none where a live session already holds it. The
  # winner between two missing agents is the one whose task was STARTED most
  # recently according to that checkout's own record; with no usable record on
  # either side, the newer plist. Every branch says which rule decided.
  local -A chosen
  local -a skip_label skip_why
  local cur a_at b_at a_mt b_mt why
  integer pause_rc
  local ended_at
  for label in "${missing[@]}"; do
    # Ended cleanly: the user quit it. Naming the task overrides that.
    if ended_at=$(_agent_ended_at "$label"); then
      if [[ -n $want && -z $check ]]; then
        command rm -f -- "$(_agent_ended_file "$label")"
      else
        skip_label+=("$label")
        skip_why+=("ended cleanly at $ended_at (agent-relaunch $engine $taskof[$label] brings it back)")
        continue
      fi
    fi
    _agent_pause_check "$nameof[$label]"
    pause_rc=$?
    if (( pause_rc != 1 )); then
      skip_label+=("$label")
      if (( pause_rc == 0 )); then
        skip_why+=("PAUSED in the mr-agents Org table")
      else
        skip_why+=("cannot read the mr-agents Org controls; recovery blocked")
      fi
      continue
    fi
    wd=$wdof[$label]
    # Pinned by id: its conversation is its own, so there is nothing to
    # de-duplicate it against and it is always recovered. Keyed by label
    # rather than by checkout, which is what lets several share one.
    if [[ -n ${pinned[$label]-} ]]; then
      chosen[$label]=$label
      continue
    fi
    # A live session in this checkout beats every ranking below it: there is
    # nothing to rank, because the one conversation is already open.
    if [[ -n $wd && -n ${holder[$wd]-} ]]; then
      skip_label+=("$label")
      skip_why+=("${holder[$wd]} ($nameof[${holder[$wd]}]) already holds this checkout $wd")
      continue
    fi
    if [[ -z $wd || -z ${chosen[$wd]-} ]]; then
      # An agent with no readable WorkingDirectory cannot be de-duplicated
      # against anything, so it is kept rather than silently dropped.
      [[ -n $wd ]] && chosen[$wd]=$label || chosen[$label]=$label
      continue
    fi
    cur=${chosen[$wd]}
    a_at=$(_agent_agent_at "$wd" "$taskof[$label]" 2>/dev/null)
    b_at=$(_agent_agent_at "$wd" "$taskof[$cur]" 2>/dev/null)
    if [[ -n $a_at && -n $b_at && $a_at != $b_at ]]; then
      if [[ $a_at > $b_at ]]; then
        why="it shares the checkout $wd with $label, whose record is newer (at=$a_at vs at=$b_at)"
        chosen[$wd]=$label
        skip_label+=("$cur"); skip_why+=("$why")
      else
        why="it shares the checkout $wd with $cur, whose record is newer (at=$b_at vs at=$a_at)"
        skip_label+=("$label"); skip_why+=("$why")
      fi
    else
      a_mt=$(_agent_agent_mtime "$label"); b_mt=$(_agent_agent_mtime "$cur")
      local kind="definition"
      [[ $OSTYPE == darwin* ]] && kind="plist"
      if (( ${a_mt:-0} > ${b_mt:-0} )); then
        why="it shares the checkout $wd with $label; no record told them apart, and $label's $kind is newer"
        chosen[$wd]=$label
        skip_label+=("$cur"); skip_why+=("$why")
      else
        why="it shares the checkout $wd with $cur; no record told them apart, and $cur's $kind is newer"
        skip_label+=("$label"); skip_why+=("$why")
      fi
    fi
  done

  # Each reason is already a whole clause, because the two kinds of skip -- a
  # live holder, and the loser of a ranking -- have nothing in common but the
  # rule they both serve, which is the sentence at the end.
  # The per-checkout sentence explains only the checkout skips; an ended,
  # PAUSED or unreadable-controls skip has a reason of its own.
  integer i
  local tail
  for (( i = 1; i <= $#skip_label; i++ )); do
    label=$skip_label[i]
    case $skip_why[i] in
      "ended cleanly"*|PAUSED*|"cannot read"*) tail="" ;;
      *) tail="; $engine recovery resumes one conversation per checkout" ;;
    esac
    print -u2 "agent-relaunch: SKIPPED $label ($nameof[$label]) -- $skip_why[i]$tail"
  done

  if [[ -n $check ]]; then
    local c
    for c in "${chosen[@]}"; do [[ $c == $want ]] && return 0; done
    return 1    # the reason was printed above, with the SKIPPED line
  fi
  local -a kicked
  if (( ! ${#chosen} )); then
    print -u2 "agent-relaunch: nothing kicked -- every missing session was skipped"
    agent-status "$engine"
    return 0
  fi
  # Declared OUTSIDE the loop on purpose: a bare `local name' re-declared in a
  # later iteration makes zsh print `name=<previous value>' on stdout (it reads
  # as a query, not a declaration). That leaked the whole relaunch command into
  # the output as soon as one call could kick more than one agent.
  local rcmd sh_bin=${commands[sh]:-/bin/sh}
  # A kick may be what starts the tmux server, which then keeps this
  # environment for good (see _agent_tmux_new). Nothing from here to the end
  # of this function asks for confirmation, so the override is shadowed for
  # the rest of it.
  local AGENT_TASK_CONFIRM CLAUDE_TASK_CONFIRM AGENT_JOB_CONFIRM CLAUDE_JOB_CONFIRM
  unset AGENT_TASK_CONFIRM CLAUDE_TASK_CONFIRM AGENT_JOB_CONFIRM CLAUDE_JOB_CONFIRM
  for wd in "${(k)chosen[@]}"; do
    label=$chosen[$wd]
    print -u2 "agent-relaunch: kickstarting $label ($nameof[$label]) in $wdof[$label]"
    # A note from an earlier failure would be read back as this kick's.
    command rm -f -- "$(_agent_failed_file "$label")"
    # Before each kick as well as after the last: the stored command exports
    # TASK_AGENT_ENGINE itself, so the kick that started the server left it in
    # the global environment for the next session to inherit.
    _agent_tmux_tend
    if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )) && _launchd_loaded "$label"; then
      if launchctl kickstart "$(_launchd_domain)/$label" >/dev/null 2>&1; then
        kicked+=("$label")
      else
        print -u2 "agent-relaunch: kickstart of $label failed (launchd-status ${taskof[$label]})"
      fi
    else
      rcmd=$(_agent_agent_relaunch_cmd "$label")
      # Run it from the agent's own checkout, as launchd does on darwin. The
      # command asks agent-login-check about ENGINE and NAME, and the checker
      # names the agent by directory: run from the caller's, a task name shared
      # between checkouts is judged as the caller's agent instead.
      if [[ -n $rcmd ]] && ( [[ -z $wdof[$label] ]] || cd -q -- "$wdof[$label]" || exit 1
                             $sh_bin -c "$rcmd" ) >/dev/null 2>&1; then
        kicked+=("$label")
      else
        print -u2 "agent-relaunch: kickstart of $label failed"
      fi
    fi
  done

  _agent_tmux_tend
  # What came back. Bounded poll, never a fixed sleep: a pane shell takes about
  # a second, and an agent that never comes back must be reported as such
  # rather than waited on forever. A failed-exit note ends the wait early: the
  # session was there and is already gone.
  integer j
  local -a back
  for label in "${kicked[@]}"; do
    name=$nameof[$label]
    for (( j = 1; j <= 20; j++ )); do
      tmux has-session -t "=$name" 2>/dev/null && break
      [[ -e $(_agent_failed_file "$label") ]] && break
      sleep 0.5
    done
    if tmux has-session -t "=$name" 2>/dev/null; then
      back+=("$label")
    else
      local log_hint="logs/${taskof[$label]}.latest.log"
      [[ $OSTYPE == darwin* ]] && log_hint="logs/${taskof[$label]}.launchd.log"
      print -u2 "agent-relaunch: $name did NOT come back -- agent-status $engine, then $log_hint in $wdof[$label]"
      _agent_relaunch_why "$label" "$engine"
    fi
  done
  # A session that exists is not yet an agent that stayed. tmux has the session
  # the instant the kick returns, and an agent that rejects its arguments
  # (`agy continue', 2026-12-04) or finds no conversation exits a moment later,
  # taking the session with it: reported straight away, every one of those read
  # "is back". So each is watched for AGENT_RELAUNCH_SETTLE seconds (default 3)
  # first, in one shared window that ends early once none is left to watch.
  # A bound, not a proof: an agent that dies later shows as MISSING in the
  # status below and has its reason in the failed-exit note.
  integer alive ticks=$(( ${AGENT_RELAUNCH_SETTLE:-3} * 2 ))
  if (( $#back )); then
    for (( j = 1; j <= ticks; j++ )); do
      alive=0
      for label in "${back[@]}"; do
        tmux has-session -t "=$nameof[$label]" 2>/dev/null && (( alive++ ))
      done
      (( alive )) || break
      sleep 0.5
    done
  fi
  for label in "${back[@]}"; do
    name=$nameof[$label]
    if tmux has-session -t "=$name" 2>/dev/null; then
      print -u2 "agent-relaunch: $name is back (tmux-go ${taskof[$label]} to attach)"
    else
      print -u2 "agent-relaunch: $name started and exited at once -- it is NOT back"
      _agent_relaunch_why "$label" "$engine"
    fi
  done
  agent-status "$engine"
}

# _agent_relaunch_why LABEL ENGINE: after a kick that left no session, print
# what is known about why -- the failed-exit note the session's wrapper wrote
# (status and the pane's last lines), and whether the stored command is one
# agent-repair would rewrite.
_agent_relaunch_why() {
  local label=$1 engine=$2 line
  if _agent_failed_note "$label"; then
    print -u2 "agent-relaunch:   $REPLY; the pane's last lines:"
    for line in "${reply[@]}"; do print -u2 -r -- "agent-relaunch:   | $line"; done
  fi
  _agent_repair_cmd "$label" "$engine" "$(_agent_agent_relaunch_cmd "$label")"
  [[ -n $REPLY ]] && print -u2 "agent-relaunch:   its stored command is out of date ($REPLY): agent-repair --apply rewrites it"
  return 0
}

# ---------------------------------------------------------------------------
# agent-repair: stored relaunch commands an engine's CLI no longer accepts
# ---------------------------------------------------------------------------
# agent-run bakes the whole relaunch command into the agent's definition (the
# registry conf, on macOS the launchd plist too, and the checkout's
# logs/<task>.task record). A fix to how an engine is resumed therefore reaches
# only agents registered after it: every older definition keeps failing the
# way it did. This is the verb that carries such a fix to them.
#
# It is a rewrite of known-bad fragments, NOT a regeneration from the current
# code. Regenerating would be simpler and would lose what each definition
# baked in when it was made -- the permission mode, an executable override,
# the tmux socket directory, the pinned conversation. So everything a repair
# does not name stays byte for byte.
#
# Two repairs so far, both applied by _agent_repair_cmd; add the next one
# beside them:
#   1. agy's resume flag (in _agent_repair_cmd itself);
#   2. the exit notes (_agent_repair_exit_notes).
#
# NOT repaired, on purpose: the login gate (agent-login-check, 2026-12-02). A
# definition older than it starts at login whatever PAUSED says. Adding it is
# not a rewrite of something broken but a change to what starts, and the gate
# answers from the directory the command is run in -- so it waits until every
# caller of a stored command runs it from the agent's checkout.

# _agent_pane_token CMD: REPLY=the word of stored command CMD that tmux
# new-session is given as the session's command -- the last word before the
# `;' that ends the new-session clause -- exactly as it is written in CMD.
# Failure when CMD has no such clause.
_agent_pane_token() {
  local -a words; words=("${(@z)1}")
  typeset -g REPLY=""
  local -i start=${words[(i)new-session]} i
  for (( i = start + 2; i <= $#words; i++ )); do
    [[ $words[i] == ";" ]] || continue
    REPLY=$words[i-1]; return 0
  done
  return 1
}

# _agent_all_quoted TEXT: success when TEXT is nothing but words written by
# zsh's (qq) -- what an agent's argv is in a session command. A `;', a
# redirection or an unbalanced quote fails it.
_agent_all_quoted() {
  local word; local -a words; words=("${(@z)1}")
  (( $#words )) || return 1
  for word in "${words[@]}"; do
    [[ $word == \'*\' && ${(qq)${(Q)word}} == "$word" ]] || return 1
  done
  return 0
}

# _agent_repair_exit_notes LABEL CMD: the second repair. The session command
# inside CMD gets the wrapper _agent_wrap_cmd writes today, so that the next
# session started from CMD leaves LABEL.ended on a quit and LABEL.failed (the
# status and the pane's last lines) on a failure. reply=(new CMD), REPLY=what
# changed, and reply[2]=why the session command could not be read, if so.
#
# Three generations are in the registries (orb-guix, 2026-12-05: 12, 12 and 6
# of 30 definitions):
#   bare     AGENT ARGV                         (before 0dd7fa8, 2026-11-24)
#   marker   AGENT ARGV; rc=$?; [ "$rc" -eq 0 ] && ... > LABEL.ended; exit "$rc"
#   notes    AGENT ARGV; rc=$?; if [ "$rc" -eq 0 ]; then ...; fi; exit "$rc"
# The first two are rewritten to the third; the agent's own argv is carried
# over untouched. A bare definition also gains the `already ended' check in
# front, without which launchd would restart at login an agent whose marker
# says it was quit. Why it matters: obsidian-drift-fable closed on 2026-12-04
# and whether it quit or was killed could not be told -- its definition was
# bare, so no marker was ever going to be written.
#
# Anything else is left alone and reported: a session command this does not
# recognise is not one it can rewrite without guessing.
_agent_repair_exit_notes() {
  local label=$1 cmd=$2 token pane argv tail what sep='; rc=$?; '
  typeset -g REPLY=""; typeset -ga reply; reply=("$cmd")
  local unread="its session command is not in a form agent-repair knows; no exit notes added"
  _agent_pane_token "$cmd" || { reply=("$cmd" "$unread"); return 0 }
  token=$REPLY; REPLY=""; pane=${(Q)token}
  # Written by (qq) and present once: otherwise replacing it is a guess.
  [[ ${(qq)pane} == "$token" && ${cmd/"$token"/} != *"$token"* ]] \
    || { reply=("$cmd" "$unread"); return 0 }

  if [[ $pane == *"$sep"* ]]; then
    argv=${pane%%"$sep"*}; tail=${pane#*"$sep"}
    case $tail in
      'if [ "$rc" -eq 0 ]; then '*'.failed'*'fi; exit "$rc"') return 0 ;;      # notes: current
      '[ "$rc" -eq 0 ] && '*' > '*'; exit "$rc"') what="exit notes updated (a failed exit is recorded too)" ;;
      *) reply=("$cmd" "$unread"); return 0 ;;
    esac
  else
    argv=$pane; what="exit notes added"
  fi
  _agent_all_quoted "$argv" || { reply=("$cmd" "$unread"); return 0 }

  cmd=${cmd/"$token"/${(qq)$(_agent_wrap_cmd "$label" "$argv")}}
  if [[ $cmd != *"[ -e '"*".ended' ] && exit 0; "* ]]; then
    # In front of the has-session clause, where _agent_relaunch_guard puts it.
    local -a words; words=("${(@z)cmd}")
    local -i at=${words[(i)has-session]}
    if (( at > 1 && at <= $#words )); then
      local clause="$words[at-1] has-session "
      cmd=${cmd/"$clause"/$(_agent_ended_guard "$label")$clause}
      what+=", with the check that leaves a quit agent down"
    fi
  fi
  reply=("$cmd"); REPLY=$what
}

# _agent_repair_cmd LABEL ENGINE CMD: reply=(CMD with every repair applied),
# REPLY=what was changed (empty when CMD needs nothing), and reply[2]=what
# could not be read, if anything. Sets rather than prints, so the caller gets
# them without a subshell.
_agent_repair_cmd() {
  local label=$1 engine=$2 cmd=$3 sq=\'
  local -a did
  typeset -g REPLY=""; typeset -ga reply
  # One level of sh quoting deep, which is where the agent's own argv sits in
  # a stored command: the word W is written  '\''W'\''.
  local q="$sq\\$sq$sq"
  case $engine in
    agy)
      # The bare word `continue' as an argument (see _agent_resume_args).
      local old=" ${q}continue${q}" new=" ${q}--continue${q}"
      if [[ $cmd == *"$old"* ]]; then
        cmd=${cmd//"$old"/$new}
        did+=("agy continue -> agy --continue")
      fi ;;
  esac
  # A checkout that moved (dot_files -> zefr): `agent-repair --rewrite-path
  # OLD=NEW' replaces the path prefix OLD/ with NEW/ wherever a stored command
  # names it. Nothing is rewritten unless a pair was given.
  local pair oldp newp
  for pair in "${_AGENT_REPAIR_PATHS[@]}"; do
    oldp=${pair%%=*}; newp=${pair#*=}
    if [[ -n $oldp && $cmd == *"$oldp/"* ]]; then
      # A loop, not ${cmd//OLD//NEW}: a `/' inside the pattern ends it even in
      # quotes. NEW is not scanned again, so NEW may contain OLD.
      local rest=$cmd out=""
      while [[ $rest == *"$oldp/"* ]]; do
        out+=${rest%%"$oldp/"*}$newp/
        rest=${rest#*"$oldp/"}
      done
      cmd=$out$rest
      did+=("path $oldp -> $newp")
    fi
  done
  _agent_repair_exit_notes "$label" "$cmd"
  [[ -n $REPLY ]] && did+=("$REPLY")
  reply=("$reply[1]" ${reply[2]:+"$reply[2]"})
  REPLY=${(j:; :)did}
}

# _agent_repair_write LABEL ENGINE NAME NEWCMD BACKUPDIR [ID]: store NEWCMD as
# LABEL's relaunch command, wherever the old one is stored. On failure REPLY
# says why. A repair is not a start, so neither thing agent-relaunch ranks a
# checkout's agents by moves: the record's `at=' is carried over and the
# definition keeps its mtime. ID, when given, is written as the task's id
# (agent-assign-ids); without it the id the record holds is kept.
_agent_repair_write() {
  local label=$1 engine=$2 name=$3 new=$4 dir=$5 id=${6-}
  local task=${label##*.} wd conv conf plist at here
  typeset -g REPLY=""
  local -i darwin=0
  [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )) && darwin=1
  wd=$(_agent_agent_wd "$label")
  [[ -n $wd && -d $wd ]] || { REPLY="its checkout ${wd:-(unknown)} is gone (agent-prune lists such rows)"; return 1 }
  conv=$(_agent_agent_conversation "$label" 2>/dev/null)
  conf=$(_agent_conf_file "$label"); plist=$(_launchd_plist "$label")
  at=$(_agent_agent_at "$wd" "$task" 2>/dev/null)
  if (( darwin )); then
    # launchd-run names the plist from the directory it runs in, so the
    # checkout must still name this agent as its definition does.
    here=$(cd -q -- "$wd" && launchd-label "$task" 2>/dev/null)
    [[ $here == "$label" ]] || { REPLY="its checkout $wd now names it ${here:-nothing} (agent-repo-rename moves a renamed repo's agents)"; return 1 }
  fi

  mkdir -p -- "$dir" || { REPLY="cannot create the backup directory $dir"; return 1 }
  if [[ -f $conf ]]; then
    command cp -p -- "$conf" "$dir/" || { REPLY="cannot back up $conf"; return 1 }
  fi
  if (( darwin )) && [[ -f $plist ]]; then
    command cp -p -- "$plist" "$dir/" || { REPLY="cannot back up $plist"; return 1 }
  fi

  if [[ -f $conf ]]; then
    _agent_conf_save "$label" "$engine" "$task" "$name" "$wd" "$new" "$conv" "$id" \
      || { REPLY="cannot write $conf"; return 1 }
    command touch -r "$dir/${conf:t}" -- "$conf" 2>/dev/null
  fi
  if (( darwin )); then
    ( cd -q -- "$wd" && launchd-run "$task" --restart no -- /bin/sh -c "$new" ) 2>/dev/null \
      || { REPLY="launchd would not reload it (launchd-status $task in $wd); the old plist is in $dir"; return 1 }
    [[ -f $dir/${plist:t} ]] && command touch -r "$dir/${plist:t}" -- "$plist" 2>/dev/null
    # launchd-run recorded at=now; the last at= is the one that counts.
    [[ -n $at ]] && ( cd -q -- "$wd" && _task_record "$task" "at=$at" )
  else
    ( cd -q -- "$wd" && _task_record "$task" ${at:+"at=$at"} runner=registry "root=$wd" \
        restart=no "cmd=$(_task_quote_argv /bin/sh -c "$new")" ) \
      || { REPLY="rewrote $conf but could not append to the record of $task in $wd/logs"; return 1 }
  fi
  return 0
}

# agent-repair [--apply] [--rewrite-path OLD=NEW]...
#
# Every registered agent of every engine, in every checkout. With no argument
# it lists the definitions that would change and changes nothing. --apply
# copies each old definition into .repair-backup-<stamp>/ in the registry,
# then rewrites the conf (and reloads the launchd agent on macOS) and appends
# the new command to the checkout's task record.
#
# A session that is running keeps the command it was started with: what a
# repair changes is what the NEXT relaunch runs. So an agent gains its exit
# notes at its next relaunch, not now. A definition whose session command is
# in no form this knows is named on stderr and left alone.
#
# No session is started or stopped off macOS: agent-relaunch ENGINE or
# herdr-revive brings the missing ones back afterwards. On macOS reloading a
# launchd agent runs it once, as a login would, so a missing session that the
# login rules allow comes back by itself. Agents that are not loaded there
# are not listed by any agent-* verb and are not repaired either.
agent-repair() {
  _agent_task_guard || return
  local usage="usage: agent-repair [--apply] [--rewrite-path OLD=NEW]..."
  local -i apply=0
  typeset -ga _AGENT_REPAIR_PATHS; _AGENT_REPAIR_PATHS=()
  while (( $# )); do
    case $1 in
      --apply) apply=1; shift ;;
      --rewrite-path)
        [[ ${2-} == /*=/* ]] || { print -u2 "agent-repair: --rewrite-path wants OLD=NEW, two absolute paths"; print -u2 "$usage"; return 64 }
        _AGENT_REPAIR_PATHS+=("${2%/}"); shift 2 ;;
      *) print -u2 "agent-repair: unknown argument '$1'"; print -u2 "$usage"; return 64 ;;
    esac
  done

  local -a labels; labels=(${(f)"$(_agent_task_labels)"})
  local label name engine old new what dir
  local -i found=0 rewrote=0 skipped=0 unread=0
  dir="$(_agent_tasks_dir)/.repair-backup-$(command date '+%Y%m%d-%H%M%S')"
  for label in "${labels[@]}"; do
    [[ -n $label ]] || continue
    name=$(_agent_agent_session "$label") || continue      # not an agent-run agent
    engine=$(_agent_agent_engine "$label") || continue
    old=$(_agent_agent_relaunch_cmd "$label") || continue
    _agent_repair_cmd "$label" "$engine" "$old"; what=$REPLY; new=$reply[1]
    if [[ -n ${reply[2]-} ]]; then
      (( unread++ ))
      print -u2 -r -- "agent-repair: LEFT ALONE $label ($name) -- $reply[2]"
    fi
    [[ -n $what ]] || continue
    (( found++ ))
    if (( ! apply )); then
      print -r -- "agent-repair: would rewrite $label ($name) -- $what"
    elif _agent_repair_write "$label" "$engine" "$name" "$new" "$dir"; then
      (( rewrote++ ))
      print -r -- "agent-repair: rewrote $label ($name) -- $what"
    else
      (( skipped++ ))
      print -u2 -r -- "agent-repair: SKIPPED $label ($name) -- $REPLY"
    fi
  done

  if (( ! found )); then
    if (( unread )); then
      print -r -- "agent-repair: nothing to repair in the definitions it could read ($unread left alone, above)"
    else
      print -r -- "agent-repair: nothing to repair -- every stored relaunch command is current"
    fi
    return 0
  fi
  if (( ! apply )); then
    print -r -- "agent-repair: $found definition(s) would be rewritten; nothing was changed (agent-repair --apply)"
    return 0
  fi
  local tail=""; (( skipped )) && tail=", $skipped skipped"
  print -r -- "agent-repair: $rewrote rewritten$tail"
  (( rewrote )) && print -r -- "agent-repair: the old definitions are in $dir"
  (( rewrote )) && print -r -- "agent-repair: no session was started -- agent-relaunch ENGINE or herdr-revive brings the missing ones back"
  (( rewrote )) && print -r -- "agent-repair: a running session keeps the command it was started with -- a rewrite takes effect at its next relaunch"
  (( skipped )) && return 1
  return 0
}

# agent-assign-ids [--apply]
#
# Give every registered agent that has no id one (see "Task ids"). agent-run
# and agent-adopt do this for the task they touch; this is the same for all the
# tasks registered before ids existed, without attaching to each. With no
# argument it lists them and changes nothing. --apply copies each old
# definition into .ids-backup-<stamp>/ in the registry, then writes `id=' into
# the record, appends the `set-option @session-id' step to its relaunch command
# (so a session recreated after a reboot carries the id), and sets @session-id on
# the session when it is running. Stored the way agent-repair stores a
# rewrite: nothing else in the command changes, no session is started or
# stopped, and the definition keeps its place in agent-relaunch's ranking.
#
# An agent defined only by a launchd plist (macOS, from before the registry)
# has no record to hold an id: `ENGINE-run NAME' in its checkout writes one.
agent-assign-ids() {
  _agent_task_guard || return
  local usage="usage: agent-assign-ids [--apply]"
  local -i apply=0
  case ${1-} in
    "") ;;
    --apply) apply=1; shift ;;
    *) print -u2 "agent-assign-ids: unknown argument '$1'"; print -u2 "$usage"; return 64 ;;
  esac
  (( $# )) && { print -u2 "$usage"; return 64 }

  local -a labels; labels=(${(f)"$(_agent_task_labels)"})
  local label name engine conf old new id dir pre tmuxq sq=\'
  local -i found=0 given=0 skipped=0
  dir="$(_agent_tasks_dir)/.ids-backup-$(command date '+%Y%m%d-%H%M%S')"
  for label in "${labels[@]}"; do
    [[ -n $label ]] || continue
    name=$(_agent_agent_session "$label") || continue      # not an agent-run agent
    engine=$(_agent_agent_engine "$label") || continue
    conf=$(_agent_conf_file "$label")
    if [[ ! -f $conf ]]; then
      (( skipped++ ))
      print -u2 -r -- "agent-assign-ids: SKIPPED $label ($name) -- defined only by a launchd plist; '$engine-run ${label##*.}' in its checkout writes its record, with an id"
      continue
    fi
    [[ -n $(_agent_conf_get "$conf" id 2>/dev/null) ]] && continue
    (( found++ ))
    if (( ! apply )); then
      print -r -- "agent-assign-ids: would give $label ($name) an id"
      continue
    fi
    old=$(_agent_agent_relaunch_cmd "$label") \
      || { (( skipped++ )); print -u2 -r -- "agent-assign-ids: SKIPPED $label ($name) -- it holds no relaunch command"; continue }
    id=$(_agent_task_id_for "$label" "$name") \
      || { (( skipped++ )); print -u2 -r -- "agent-assign-ids: SKIPPED $label ($name) -- no id could be minted"; continue }
    new=$old
    if [[ $old != *" @session-id "* && $old != *" @job-id "* ]]; then
      # tmux as the command itself names it: the word before its has-session.
      pre=${old%%" has-session -t ${sq}=${name}${sq}"*}
      if [[ $pre == "$old" ]]; then
        (( skipped++ ))
        print -u2 -r -- "agent-assign-ids: SKIPPED $label ($name) -- its stored command does not look for a session named '$name'"
        continue
      fi
      tmuxq=${pre##*; }
      new="$old; $tmuxq set-option -t ${(qq)name} @session-id ${(qq)id}"
    fi
    if _agent_repair_write "$label" "$engine" "$name" "$new" "$dir" "$id"; then
      (( given++ ))
      tmux has-session -t "=$name" 2>/dev/null && tmux set-option -t "=$name:" @session-id "$id" 2>/dev/null
      print -r -- "agent-assign-ids: $label ($name) is $id"
    else
      (( skipped++ ))
      print -u2 -r -- "agent-assign-ids: SKIPPED $label ($name) -- $REPLY"
    fi
  done

  if (( ! found )); then
    print -r -- "agent-assign-ids: nothing to do -- every registered agent has an id"
    (( skipped )) && return 1
    return 0
  fi
  if (( ! apply )); then
    print -r -- "agent-assign-ids: $found agent(s) would get an id; nothing was changed (agent-assign-ids --apply)"
    return 0
  fi
  local tail=""; (( skipped )) && tail=", $skipped skipped"
  print -r -- "agent-assign-ids: $given given an id$tail"
  (( given )) && print -r -- "agent-assign-ids: the old definitions are in $dir"
  (( skipped )) && return 1
  return 0
}

# _agent_herdr_tab WD NAME: find or make the Herdr tab for NAME in the
# workspace named after WD's directory; reply=(workspace pane). On failure
# REPLY says what went wrong. Reads one `herdr api snapshot' for the lookup.
_agent_herdr_tab() {
  local wd=$1 task=$2 repo=${1:t} snap ws tab pane out
  typeset -ga reply; reply=(); typeset -g REPLY=""
  snap=$(herdr api snapshot 2>/dev/null) || { REPLY="no Herdr server answered"; return 1 }
  ws=$(jq -r --arg l "$repo" \
    'first(.result.snapshot.workspaces[] | select(.label == $l) | .workspace_id) // empty' <<< "$snap")
  if [[ -z $ws ]]; then
    # A linked worktree nests under its main checkout in the sidebar through
    # `worktree open'; if that is refused, a plain workspace still works.
    local gc main=""
    gc=$(git -C "$wd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
    [[ -n $gc && $gc != "$(git -C "$wd" rev-parse --path-format=absolute --git-dir 2>/dev/null)" ]] && main=${gc:h}
    out=""
    [[ -n $main ]] && out=$(herdr worktree open --cwd "$main" --path "$wd" --label "$repo" --no-focus 2>/dev/null)
    [[ -n $out ]] || out=$(herdr workspace create --cwd "$wd" --label "$repo" --no-focus) \
      || { REPLY="could not create a workspace for $repo"; return 1 }
    ws=$(jq -r '.result.workspace.workspace_id // empty' <<< "$out")
    tab=$(jq -r '.result.root_pane.tab_id // empty' <<< "$out")
    pane=$(jq -r '.result.root_pane.pane_id // empty' <<< "$out")
    [[ -n $tab ]] && herdr tab rename "$tab" "$task" >/dev/null
  else
    # A tab already labelled NAME: Herdr restored it from its saved layout.
    tab=$(jq -r --arg w "$ws" --arg l "$task" \
      'first(.result.snapshot.tabs[] | select(.workspace_id == $w and .label == $l) | .tab_id) // empty' <<< "$snap")
    if [[ -n $tab ]]; then
      pane=$(jq -r --arg t "$tab" \
        'first(.result.snapshot.panes[] | select(.tab_id == $t) | .pane_id) // empty' <<< "$snap")
    else
      out=$(herdr tab create --workspace "$ws" --cwd "$wd" --label "$task" --no-focus) \
        || { REPLY="could not create a tab $task in $repo ($ws)"; return 1 }
      pane=$(jq -r '.result.root_pane.pane_id // empty' <<< "$out")
    fi
  fi
  [[ -n $ws && -n $pane ]] || { REPLY="no pane id for $repo / $task"; return 1 }
  reply=("$ws" "$pane")
}

# agent-herdr ENGINE [--all|NAME]
#
# The second half of "bring them all back": after agent-relaunch the sessions
# exist but nothing shows them. This opens each DETACHED local session of
# ENGINE (the @agent-task-engine option agent-run and the relaunch command set)
# as a Herdr TAB labelled with its task, inside one workspace per checkout
# labelled with the checkout's directory name (dot_files, GA-Mech, ...), and
# types `tmux attach' into the tab's root pane. Several agents in one checkout
# are therefore tabs side by side, not a workspace each.
#
# An existing workspace with that label is reused, and so is a tab already
# labelled with the task: after a reboot Herdr restores its saved layout with
# plain shells in the panes, and attaching in the restored tab is what puts
# the layout back instead of opening a duplicate next to it.
#
# A session with a client already attached is skipped, so a second run opens
# nothing twice -- it is either in a Herdr pane already or someone is looking
# at it elsewhere (tmux-take moves it). Workspace, tab and pane ids come from
# the JSON Herdr prints, never predicted.
#
# No argument or --all: every repo's sessions of ENGINE. NAME: this repo's one.
agent-herdr() {
  _agent_task_guard || return
  local engine=$1
  _agent_engine_check "$engine" || return
  shift
  local usage="usage: agent-herdr ENGINE [--all|NAME]"
  local want=""
  case ${1-} in
    ""|--all|-a) ;;
    -*) print -u2 "agent-herdr: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
    *)  want=$(task-name "$1") || return ;;
  esac
  (( $# > 1 )) && { print -u2 "$usage"; return 64 }
  (( $+commands[herdr] )) || rehash
  (( $+commands[herdr] )) || { print -u2 "agent-herdr: no herdr on PATH"; return 1 }
  (( $+commands[jq] ))    || { print -u2 "agent-herdr: needs jq"; return 1 }

  local -a rows
  rows=(${(f)"$(tmux list-sessions -F '#{session_name}|#{session_attached}|#{session_path}|#{@agent-task-engine}|#{@agent-job-engine}' 2>/dev/null)"})
  local row name attached wd owner oldowner pane task v
  local -i opened=0 seen=0
  for row in "${rows[@]}"; do
    IFS='|' read -r name attached wd owner oldowner <<< "$row"
    [[ -n $owner ]] || owner=$oldowner     # a session from before the rename
    [[ $owner == "$engine" ]] || continue
    [[ -z $want || $name == "$want" ]] || continue
    (( seen++ ))
    [[ $owner == agy ]] && tmux set-option -t "=$name" mouse on 2>/dev/null
    if (( ${attached:-0} > 0 )); then
      print -u2 "agent-herdr: $name already has a client attached -- leaving it"
      continue
    fi
    # TASK_NAME, else the JOB_TASK of a session from before the rename.
    task=""; _task_env_compat --names TASK_NAME
    for v in "${reply[@]}"; do
      task=$(tmux show-environment -t "=$name:" "$v" 2>/dev/null)
      task=${task#$v=}; [[ -n $task && $task != -$v ]] && break
      task=""
    done
    [[ -n $task ]] || task=$name
    _agent_herdr_tab "$wd" "$task" || { print -u2 "agent-herdr: $REPLY (is the Herdr server up?)"; continue }
    pane=$reply[2]
    herdr pane run "$pane" "(exec -a ${(qq)owner} tmux attach-session -t ${(qq):-=$name})" >/dev/null \
      || { print -u2 "agent-herdr: could not run tmux attach in $pane for $name"; continue }
    herdr pane report-agent "$pane" --source "agent-jobs:$owner" --agent "$owner" --state idle >/dev/null 2>&1
    # A Herdr name for the agent, derived from the tmux name (never stored, so
    # dropping Herdr loses nothing). Best effort: names must match
    # [a-z][a-z0-9_-]{0,31} and be unique among live agents.
    local hname=${${(L)name}//[^a-z0-9_-]/-}
    [[ $hname == [a-z]* ]] || hname=s-$hname      # a Herdr name starts with a letter
    herdr agent rename "$pane" "${hname[1,32]}" >/dev/null 2>&1
    print -u2 "agent-herdr: $name -> Herdr ${wd:t} / $task ($pane)"
    (( opened++ ))
  done
  if (( ! seen )); then
    print -u2 "agent-herdr: no live $engine sessions${want:+ named $want} (agent-relaunch $engine first?)"
    return 1
  fi
  (( opened )) && { herdr-notes-sync -q >/dev/null 2>&1 &! }
  return 0
}

# herdr-revive [ENGINE ...]
#
# After a reboot or a dead tmux server: agent-relaunch --all, then
# agent-herdr --all, for each ENGINE (default: every engine). An engine with
# nothing registered just says so. Plain tasks saved by tmux-hibernate are not
# agents and are not touched: tmux-revive brings those back.
herdr-revive() {
  _agent_task_guard || return
  local -a engines; engines=("$@")
  (( $#engines )) || engines=(claude agy codex grok)
  local e; for e in "${engines[@]}"; do _agent_engine_check "$e" || return; done
  (( $+commands[herdr] )) || rehash
  (( $+commands[herdr] )) || { print -u2 "herdr-revive: no herdr on PATH"; return 1 }
  local -i opened=0
  for e in "${engines[@]}"; do
    print -u2 "== $e"
    agent-relaunch "$e" --all
    agent-herdr "$e" --all && (( opened++ ))
  done
  (( opened )) || { print -u2 "herdr-revive: no agent sessions to open"; return 1 }
}

# ---------------------------------------------------------------------------
# task-hibernate / task-revive: a whole-machine reboot in two commands
# ---------------------------------------------------------------------------
# task-hibernate   before a reboot: on this machine and every container host
#                 that goes down with it (ctr:* in TASK_HOSTS -- orb-guix on
#                 the Mac), snapshot uncommitted work, save and stop the plain
#                 tmux tasks (tmux-hibernate), and record which agents were up.
#                 Agents are left running: they come back by themselves (the
#                 login LaunchAgents on a Mac, the container's start script in
#                 orb-guix), and stopping them here would only lose a turn.
# task-revive      after it: wait for the container hosts and the login
#                 relaunch, restart the saved tasks (tmux-revive), relaunch
#                 stragglers (agent-relaunch ENGINE --all), check every agent
#                 recorded at hibernation is back and say how to restart any
#                 that are not, then reopen Herdr tabs where a Herdr server runs.
#
# ssh hosts are left alone: they do not reboot with this machine. Run both from
# the machine that reboots (the Mac); inside orb-guix they cover orb-guix only.
#
# While hibernated, every host carries a flag beside its agent registry
# (_agent_hibernating_file). The clean-exit wrapper (_agent_wrap_cmd) does not
# mark an agent ended while it is there, so an agent that exits 0 as the
# machine shuts down is relaunched after it like any other. task-revive removes
# the flags -- run it even if the reboot never happened.
#
# Each stage prints `=== stage X of Y: WHAT ==='. TASK_CONFIRM=no skips the one
# question task-hibernate asks; TASK_REVIVE_WAIT (default 300 s) bounds the wait
# for container hosts, TASK_REVIVE_SETTLE (90 s) the wait for the login relaunch.

typeset -g _TASK_HIB_ENGINES="claude agy codex grok"

_task_state_dir() {
  local d="${XDG_STATE_HOME:-$HOME/.local/state}/job-hibernate"
  mkdir -p -- "$d" 2>/dev/null; print -r -- "$d"
}

_task_stage() { print -r -- "=== stage $1 of $2: $3 ===" }

# The hosts that go down with this one: local, then every reachable ctr: host.
_task_hib_hosts() {
  typeset -ga reply; reply=(local)
  local h
  for h in "${TASK_HOSTS[@]}"; do
    _task_host_is_ctr "$h" || continue
    _task_is_self "$h" && continue
    _task_host_offline "$h" && continue
    reply+=("$h")
  done
}

# What task-hibernate and task-revive ask each host. Runs ON that host: here in
# a subshell, on a container host through _task_hib_on.
_task_hib_host() {
  local cmd=$1; shift
  case $cmd in
    ping) print -r -- ok ;;
    survey)
      # agent<TAB>ENGINE<TAB>SESSION<TAB>DIR for each registered agent that is
      # up, then task<TAB>-<TAB>NAME<TAB>DIR for each task tmux-hibernate saves.
      local -A live; local s
      for s in ${(f)"$(tmux list-sessions -F '#{session_name}' 2>/dev/null)"}; do live[$s]=1; done
      local l name eng wd row
      for l in ${(f)"$(_agent_task_labels)"}; do
        [[ -n $l ]] || continue
        name=$(_agent_agent_session "$l") || continue
        [[ -n ${live[$name]-} ]] || continue
        eng=$(_agent_agent_engine "$l") || continue
        wd=$(_agent_agent_wd "$l")
        print -r -- "agent"$'\t'"$eng"$'\t'"$name"$'\t'"$wd"
      done
      for row in ${(f)"$(tmux-hibernate --dry-run 2>/dev/null)"}; do
        print -r -- "task"$'\t'"-"$'\t'"${row#*$'\t'}"$'\t'"${row%%$'\t'*}"
      done ;;
    up)  tmux list-sessions -F '#{session_name}' 2>/dev/null ;;
    flag-on)  _task_now > "$(_agent_hibernating_file)" ;;
    flag-off) command rm -f -- "$(_agent_hibernating_file)" ;;
    hibernate) TASK_CONFIRM=no tmux-hibernate ;;
    revive-tasks)
      if [[ -s ~/.tmux-hibernated-jobs ]]; then tmux-revive
      else print -u2 "tmux-revive: no saved tasks"; fi ;;
    relaunch)
      local e
      for e in "$@"; do AGENT_TASK_CONFIRM=no agent-relaunch "$e" --all </dev/null 2>&1 | sed "s/^/  [$e] /"; done ;;
    herdr)
      (( $+commands[herdr] )) && herdr status 2>/dev/null | command grep -q 'status: running' \
        || return 3
      herdr-revive ;;
    *) print -u2 "_task_hib_host: unknown '$cmd'"; return 64 ;;
  esac
}

# The command a container host runs: the profile PATH first (zsh -f reads no
# startup file and docker exec's PATH has neither tmux nor the agents), then
# both task files, then the entry point above.
# TASK_HIB_DOTFILES points it at another checkout of these files (a worktree
# under test, or the smoke test's fake container); default ~/dot_files.
# That checkout may predate the 2026-12-06 rename, so the snippet uses the
# names both sides have: it sources .jobs.zsh and .agent-jobs.zsh (the real
# files there, one-line stubs here), reads TASK_HIB_DOTFILES or JOB_HIB_DOTFILES
# (both are passed), and runs _task_hib_host, else the _job_hib_host it was.
typeset -g _TASK_HIB_REMOTE_SH="${_TASK_REMOTE_PATH_SH}"'df=${TASK_HIB_DOTFILES:-${JOB_HIB_DOTFILES:-${ZEFR_HOME:-$HOME/dot_files}}}; source "$df/.jobs.zsh" 2>/dev/null; source "$df/.agent-jobs.zsh" 2>/dev/null; if (( $+functions[_task_hib_host] )); then _task_hib_host "$@"; else _job_hib_host "$@"; fi'

# _task_hib_on HOST CMD [ARGS...]: run _task_hib_host CMD on HOST.
_task_hib_on() {
  local host=$1; shift
  if [[ $host == local ]]; then
    ( _task_hib_host "$@" )
  else
    local q=${(j: :)${(qq)@}} df=""
    _task_env_compat TASK_HIB_DOTFILES \
      && [[ -n $REPLY ]] && df="TASK_HIB_DOTFILES=${(qq)REPLY} JOB_HIB_DOTFILES=${(qq)REPLY} "
    _task_sh "$host" "cd \"\$HOME\" && ${df}TASK_HOSTS_EXPORT= JOB_HOSTS_EXPORT= zsh -f -c ${(qq)_TASK_HIB_REMOTE_SH} task-hib $q"
  fi
}

_task_hib_label() { [[ $1 == local ]] && print -r -- "this machine (${HOST%%.*})" || print -r -- "$1" }

task-hibernate() {
  _agent_task_guard || return
  _task_env_compat TASK_CONTAINER_SELF && [[ -n $REPLY ]] \
    && print -u2 "task-hibernate: inside $REPLY -- this covers it alone; run task-hibernate on the Mac to cover both"
  _task_hib_hosts; local -a hosts; hosts=("${reply[@]}")
  integer total=$(( 3 + $#hosts )) n=0
  local h out row

  _task_stage $((++n)) $total "survey: what is running where"
  local -A survey; integer agents=0 tasks=0
  for h in "${hosts[@]}"; do
    out=$(_task_hib_on "$h" survey 2>/dev/null) || { print -u2 "task-hibernate: $h did not answer; stopping before anything changed"; return 1 }
    survey[$h]=$out
    # A `job' row is a `task' row from a host whose checkout predates 2026-12-06.
    local -a arows jrows; arows=(${(M)${(f)out}:#agent*}); jrows=(${(M)${(f)out}:#(task|job)$'\t'*})
    (( agents += $#arows, tasks += $#jrows ))
    print -r -- "  $(_task_hib_label "$h"): $#arows agent(s) up, $#jrows task(s) to save and stop"
    for row in "${jrows[@]}"; do print -r -- "    task ${${(ps:\t:)row}[3]}  (${${(ps:\t:)row}[4]})"; done
  done
  print -r -- "  Agents keep running and come back by themselves; task-revive checks that they did."
  if [[ -t 0 && $TASK_CONFIRM != no ]]; then
    local ans
    read -q "ans?Hibernate: snapshot work, save and stop $tasks task(s) on $#hosts host(s)? [y/N] " || { print; return 1 }
    print
  fi

  _task_stage $((++n)) $total "flag every host as shutting down, record the manifest"
  local man; man="$(_task_state_dir)/manifest.tsv"
  {
    print -r -- "# task-hibernate at=$(_task_now)"
    print -r -- "# host"$'\t'"kind"$'\t'"engine"$'\t'"session"$'\t'"dir"
    for h in "${hosts[@]}"; do
      for row in ${(f)survey[$h]}; do print -r -- "$h"$'\t'"$row"; done
    done
  } > "$man" || return 1
  for h in "${hosts[@]}"; do
    _task_hib_on "$h" flag-on || print -u2 "task-hibernate: could not flag $h (a clean exit there during shutdown would be marked ended)"
  done
  print -r -- "  manifest: $man ($agents agent(s), $tasks task(s))"

  # Container hosts first: they are reached through this machine.
  local -a order; order=("${(@)hosts:#local}" local)
  for h in "${order[@]}"; do
    _task_stage $((++n)) $total "snapshot and hibernate on $(_task_hib_label "$h")"
    _task_hib_on "$h" hibernate 2>&1 | sed 's/^/  /'
    (( ${pipestatus[1]} )) && { print -u2 "task-hibernate: hibernation on $h FAILED (see above); nothing after it was run"; return 1 }
  done

  _task_stage $((++n)) $total "ready"
  print -r -- "  Safe to reboot. Afterwards run: task-revive"
  print -r -- "  Reminder (not built yet): a login LaunchAgent that runs task-revive automatically"
  print -r -- "  whenever the flag from hibernate exists, so a reboot needs nothing afterwards."
}

task-revive() {
  _agent_task_guard || return
  local T=$'\t'   # the manifest separator, named so no literal tab sits in a pattern
  local man; man="$(_task_state_dir)/manifest.tsv"
  local -a hosts rows
  if [[ -s $man ]]; then
    rows=(${(f)"$(command grep -v '^#' "$man")"})
    hosts=(local ${(u)${(@)${rows%%$'\t'*}:#local}})
  else
    print -u2 "task-revive: no manifest at $man (no task-hibernate since the last revive); reviving what can be found"
    _task_hib_hosts; hosts=("${reply[@]}")
  fi
  integer total=7 n=0
  local h row

  _task_stage $((++n)) $total "wait for every host to answer"
  _task_env_compat TASK_REVIVE_WAIT
  integer waited wait_max=${REPLY:-300}
  for h in "${hosts[@]}"; do
    waited=0
    until _task_hib_on "$h" ping >/dev/null 2>&1; do
      (( waited >= wait_max )) && { print -r -- "  $h: no answer after ${wait_max}s; carrying on without it"; hosts=("${(@)hosts:#$h}"); break }
      (( waited % 30 == 0 )) && print -r -- "  waiting for $h ..."
      sleep 5; (( waited += 5 ))
    done
    (( ${hosts[(Ie)$h]} )) && print -r -- "  $(_task_hib_label "$h"): up"
  done

  _task_stage $((++n)) $total "let the login relaunch finish"
  _task_env_compat TASK_REVIVE_SETTLE
  integer settle=${REPLY:-90}
  local -A upset; local -a want missing
  waited=0
  while :; do
    missing=()
    for h in "${hosts[@]}"; do
      upset[$h]=" ${(j: :)${(f)"$(_task_hib_on "$h" up 2>/dev/null)"}} "
      for row in "${(@M)rows:#$h${T}agent${T}*}"; do
        [[ ${upset[$h]} == *" ${${(ps:\t:)row}[4]} "* ]] || missing+=("$row")
      done
    done
    (( ! $#missing || waited >= settle )) && break
    (( waited % 30 == 0 )) && print -r -- "  $#missing agent(s) not back yet ..."
    sleep 5; (( waited += 5 ))
  done
  # Counted through an array: nested inside quotes, ${#...} gives the length
  # of the joined rows in characters.
  local -a recorded; recorded=(${(M)rows:#*${T}agent${T}*})
  print -r -- "  $(( $#recorded - $#missing )) of $#recorded recorded agent(s) back on their own"

  _task_stage $((++n)) $total "restart the saved tasks (tmux-revive)"
  for h in "${hosts[@]}"; do
    print -r -- "  $(_task_hib_label "$h"):"
    _task_hib_on "$h" revive-tasks 2>&1 | sed 's/^/    /'
  done

  _task_stage $((++n)) $total "relaunch stragglers (agent-relaunch ENGINE --all)"
  local -a engs
  for h in "${hosts[@]}"; do
    engs=(${(u)${(@)${(@M)rows:#$h${T}agent${T}*}#$h${T}agent${T}}%%$'\t'*})
    (( $#engs )) || engs=(${=_TASK_HIB_ENGINES})
    print -r -- "  $(_task_hib_label "$h"):"
    _task_hib_on "$h" relaunch "${engs[@]}" 2>&1 | command grep -E 'kickstarting|is back|did NOT|SKIPPED|nothing to relaunch' | sed 's/^/  /'
  done

  _task_stage $((++n)) $total "check against the manifest"
  integer bad=0
  local sess wd eng
  for h in "${hosts[@]}"; do
    upset[$h]=" ${(j: :)${(f)"$(_task_hib_on "$h" up 2>/dev/null)"}} "
  done
  for row in "${rows[@]}"; do
    h=${row%%$'\t'*}; eng=${${(ps:\t:)row}[3]}; sess=${${(ps:\t:)row}[4]}; wd=${${(ps:\t:)row}[5]}
    [[ ${${(ps:\t:)row}[2]} == agent ]] || continue
    if (( ! ${hosts[(Ie)$h]} )); then print -r -- "  NOT CHECKED $sess on $h (host did not answer)"; (( bad++ )); continue; fi
    [[ ${upset[$h]} == *" $sess "* ]] && continue
    (( bad++ ))
    print -r -- "  MISSING $eng $sess on $(_task_hib_label "$h")  ->  cd ${(q)wd} && agent-relaunch $eng ${sess##*-}"
  done
  (( bad )) || print -r -- "  every recorded agent is back"

  _task_stage $((++n)) $total "clear the shutdown flags"
  for h in "${hosts[@]}"; do _task_hib_on "$h" flag-off; done
  # A host that never answered still carries its flag, so the manifest stays
  # until a later task-revive reaches it.
  local -a unreached; unreached=(${${${(u)rows%%${T}*}:|hosts}})
  if (( $#unreached )); then
    print -r -- "  flags cleared where reachable; ${unreached[*]} did not answer -- run task-revive again once it is up"
  else
    [[ -s $man ]] && command mv -f -- "$man" "$man.revived"
    print -r -- "  done (manifest kept as ${man:t}.revived)"
  fi

  _task_stage $((++n)) $total "reopen Herdr tabs (herdr-revive)"
  integer opened=0 hrc
  for h in "${hosts[@]}"; do
    _task_hib_on "$h" herdr 2>&1 | sed 's/^/  /'; hrc=${pipestatus[1]}
    (( hrc == 3 )) && continue
    (( opened++ ))
  done
  (( opened )) || print -r -- "  no Herdr server is running: start herdr (in orb-guix), then run herdr-revive there"
  (( bad )) && return 1
  return 0
}

agent-rm() {
  _agent_task_guard || return
  local engine=$1
  if [[ $engine == any ]]; then
    (( $# == 2 )) || { print -u2 "usage: agent-rm any NAME|SESSION|LABEL"; return 64 }
    _agent_pick_any agent-rm "$2" || return
    local -a hit; hit=("${reply[@]}")
    # Always confirmed: the name was looked up, not typed in full. Without a
    # terminal only AGENT_TASK_CONFIRM=no lets it through.
    if [[ -t 0 ]]; then
      local ans
      read -q "ans?Remove $hit[2] session $hit[4] in $hit[5]? [y/N] " || { print; return 1 }
      print
    elif ! _agent_confirm_off; then
      print -u2 "agent-rm: no terminal to confirm removing $hit[4]; set AGENT_TASK_CONFIRM=no to allow it"
      return 1
    fi
    ( cd -- "$hit[5]" && agent-rm "$hit[2]" "$hit[3]" )
    return
  fi
  _agent_engine_check "$engine" || return
  (( $# == 2 )) || { print -u2 "usage: agent-rm ENGINE NAME"; return 64 }
  shift
  local task=$1 label name conf
  _agent_task_check_owner "$engine" "$task" || return
  label=$(launchd-label "$task") || return; name=$(task-name "$task") || return
  conf=$(_agent_conf_file "$label")
  [[ -f $conf ]] && command rm -f "$conf"
  command rm -f -- "$(_agent_ended_file "$label")" "$(_agent_failed_file "$label")" "$(_agent_unattended_file "$label")"
  _agent_marker_links_rm "$label"
  if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
    [[ -f $(_launchd_plist "$label") ]] && { launchd-rm "$task" || return }
  fi
  tmux has-session -t "=$name" 2>/dev/null && { tmux kill-session -t "=$name" || return }
  print -u2 "agent-rm: '$task' removed (transcript kept; $engine $(_agent_resume_args "$engine") in the repo still resumes it)"
}

# ---------------------------------------------------------------------------
# task-rename: give a task another word, and take along what is keyed on the old
# ---------------------------------------------------------------------------
# A task's name is `<repo>-<task>', and the task is the word a person chose (or
# TBD-<engine> when there was none yet). The id (see "Task ids") is what stays;
# the word may change, and this is the one verb that changes it.
#
# The name is a key in more places than the tmux session: the registry record
# and its exit notes are files named for the label (`...<repo>.<task>'), the
# stored relaunch command names the session, the task and both note files, on
# macOS a launchd agent carries the label, and logs/<task>.* in the checkout
# carry the task. A rename that moves only some of them is how a session came
# back after a reboot under its old name. So: check everything first, change
# nothing when a check fails, and never leave two definitions of one task.
#
# What it cannot reach: TASK_NAME inside the agent PROCESS, which that process
# was started with. Until the agent is restarted, a recap it writes still goes
# to logs/<old task>.recap.md. The session's own TASK_NAME is updated, so the
# next start is right.

# _agent_rename_cmd CMD OLDNAME NEWNAME OLDTASK NEWTASK OLDLABEL NEWLABEL
#
# CMD, a stored relaunch command, with the session name, the task and the two
# note-file paths replaced; reply=(NEWCMD). On failure REPLY says why.
#
# A rewrite of the fragments that hold the name, not a regeneration, for the
# reason agent-repair gives: the rest of the command (permission mode, tmux
# socket directory, a pinned conversation) was decided when it was written and
# must stay byte for byte. Each fragment is matched whole, quotes included, so
# a task that is also a substring of something else is not touched.
_agent_rename_cmd() {
  local cmd=$1 oname=$2 nname=$3 otask=$4 ntask=$5 olabel=$6 nlabel=$7 sq=\'
  typeset -g REPLY=""; typeset -ga reply; reply=()
  [[ $cmd == *"new-session -d -s ${sq}${oname}${sq} "* ]] \
    || { REPLY="its stored command does not start a session named '$oname'"; return 1 }
  # Each pair is OLD then NEW. Held in parameters and substituted from them:
  # a parameter's value is matched literally, and a `/' inside it is not the
  # delimiter of ${cmd//OLD/NEW} (written inline, a pattern that starts with
  # a slash is cut short at it).
  local -a pairs; local old new
  pairs=(
    "has-session -t ${sq}=${oname}${sq} "   "has-session -t ${sq}=${nname}${sq} "
    "new-session -d -s ${sq}${oname}${sq} " "new-session -d -s ${sq}${nname}${sq} "
    "set-option -t ${sq}${oname}${sq} "     "set-option -t ${sq}${nname}${sq} "
    # The session environment (_task_tmux_env_flags) and the login gate's NAME
    # argument (_agent_relaunch_guard).
    "${sq}TASK_NAME=${otask}${sq} "          "${sq}TASK_NAME=${ntask}${sq} "
    # ... spelled JOB_TASK in a command stored before 2026-12-06.
    "${sq}JOB_TASK=${otask}${sq} "           "${sq}JOB_TASK=${ntask}${sq} "
    "${sq} ${sq}${otask}${sq} || exit 0; "  "${sq} ${sq}${ntask}${sq} || exit 0; "
    # The exit notes sit one quoting level deeper; the path itself is the
    # same text at any depth.
    "/${olabel}.ended"                      "/${nlabel}.ended"
    "/${olabel}.failed"                     "/${nlabel}.failed"
  )
  for old new in "${pairs[@]}"; do cmd=${cmd//$old/$new}; done
  local left
  for left in "-t ${sq}${oname}${sq}" "-t ${sq}=${oname}${sq}" "-s ${sq}${oname}${sq}"; do
    [[ $cmd == *"$left"* ]] \
      && { REPLY="its stored command still names '$oname' in a form this verb does not know ($left)"; return 1 }
  done
  reply=("$cmd")
}

# _agent_marker_links_rm LABEL: remove the links _agent_marker_follow left in
# the registry that point at LABEL's exit notes. For a task that is going away.
_agent_marker_links_rm() {
  local label=$1 dir f kind; dir=$(_agent_tasks_dir)
  for kind in ended failed; do
    for f in "$dir"/*.$kind(N@); do
      [[ $(command readlink -- "$f") == "$label.$kind" ]] && command rm -f -- "$f"
    done
  done
  return 0
}

# _agent_marker_follow OLDLABEL NEWLABEL LIVE: move a task's exit notes to its
# new label. When its session is running (LIVE=1) the shell around the agent
# was started with the OLD paths and will write its note there when the agent
# exits, so the old paths become links to the new ones: a clean quit after a
# rename must still read as a quit, or the next login brings the agent back.
# Links an earlier rename left pointing at OLDLABEL follow it.
_agent_marker_follow() {
  local olabel=$1 nlabel=$2 live=$3 dir kind old new f; dir=$(_agent_tasks_dir)
  for kind in ended failed; do
    old=$dir/$olabel.$kind; new=$dir/$nlabel.$kind
    [[ -L $new ]] && command rm -f -- "$new"
    [[ -f $old && ! -L $old ]] && command mv -f -- "$old" "$new"
    for f in "$dir"/*.$kind(N@); do
      [[ $(command readlink -- "$f") == "$olabel.$kind" ]] && command ln -sfn -- "$nlabel.$kind" "$f"
    done
    if (( live )); then
      command ln -sfn -- "$nlabel.$kind" "$old"
    else
      [[ -L $old ]] && command rm -f -- "$old"
    fi
  done
  # The watchdog's opt-in is read by label and written by nothing in the
  # session, so it simply moves.
  [[ -f $dir/$olabel.unattended ]] && command mv -f -- "$dir/$olabel.unattended" "$dir/$nlabel.unattended"
  return 0
}

# _agent_marker_link_live LABEL [EXCEPT]: is one of LABEL's exit-note paths a
# link to another task whose session is running? Then a session that was renamed
# away from LABEL still writes there, and LABEL is not free. EXCEPT is a label
# whose links do not count (a task being renamed back to a name it had).
_agent_marker_link_live() {
  local label=$1 except=${2-} dir kind target name; dir=$(_agent_tasks_dir)
  for kind in ended failed; do
    [[ -L $dir/$label.$kind ]] || continue
    target=$(command readlink -- "$dir/$label.$kind"); target=${target%.$kind}
    [[ -n $except && $target == "$except" ]] && continue
    name=$(_agent_conf_get "$(_agent_conf_file "$target")" name 2>/dev/null) || continue
    tmux has-session -t "=$name" 2>/dev/null && return 0
  done
  return 1
}

# _task_rename_label OLDLABEL NEWNAME: the label a task renamed to NEWNAME
# gets. The repo half is kept from OLDLABEL (it may be pinned); the prefix is
# today's, so renaming a task from before 2026-12-06 also moves it from
# local.job.* to local.task.* -- the label launchd-label gives NEWNAME, which
# is what launchd-run will load it under.
_task_rename_label() {
  local base=${1%.*}
  [[ -z ${TASK_LAUNCHD_PREFIX-} && $base == local.job.* ]] && base=local.task.${base#local.job.}
  print -r -- "$base.$2"
}

# _task_rename_taken ROOT NAME SESSION [LABEL OWNLABEL]: is the new name in use?
# REPLY says by what. Letter case is ignored for the files under logs/ and for
# registry records, because on a case-insensitive disk they are one file. LABEL
# is checked under both prefixes (local.task and the pre-rename local.job).
_task_rename_taken() {
  local root=$1 task=$2 name=$3 label=${4-} own=${5-} f l
  typeset -g REPLY=""
  tmux has-session -t "=$name" 2>/dev/null && { REPLY="a session named '$name' is running"; return 0 }
  local -a labels
  if [[ -n $label ]]; then
    labels=("$label")
    [[ $label == local.task.* ]] && labels+=("local.job.${label#local.task.}")
    [[ $label == local.job.* ]] && labels+=("local.task.${label#local.job.}")
  fi
  for l in "${labels[@]}"; do
    for f in "$(_agent_tasks_dir)"/*.conf(N); do
      [[ ${${f:t:r}:l} == ${l:l} ]] && { REPLY="the agent record ${f:t} exists"; return 0 }
    done
    _agent_find_meta "$l" >/dev/null 2>&1 && { REPLY="a task is defined as $l"; return 0 }
    _agent_marker_link_live "$l" "$own" \
      && { REPLY="a running session that was renamed away from '$task' still writes its exit note there"; return 0 }
  done
  for f in "$root"/logs/*(N); do
    case ${f:t:l} in
      ${task:l}.task|${task:l}.job|${task:l}.notes.md|${task:l}.recap.md) REPLY="$f exists"; return 0 ;;
    esac
  done
  return 1
}

# _task_rename_resolve CALLER WHAT: the one task WHAT means, as
# reply=(LABEL ENGINE NAME SESSION DIR ID). WHAT is an id (t-xxxx, or
# HOST/t-xxxx for this host; every prefix in bin/session-id-prefixes, so legacy
# jb-xxxx too), a session name, a registry label or a task.
# LABEL and ENGINE are empty for a session that is not a registered agent
# (tmux-new, tmux-run): it has a name and files under logs/, and no record.
_task_rename_resolve() {
  local caller=$1 want=$2 f id row host=${HOST%%.*} prefix
  local -i is_id=0
  local -a prefixes
  _agent_task_id_prefixes || return 1
  prefixes=("${reply[@]}")
  typeset -ga reply; reply=()
  for prefix in "${prefixes[@]}"; do
    if [[ $want == */${prefix}* ]]; then
      [[ ${want%%/*} == "$host" ]] \
        || { print -u2 "$caller: '$want' is a task on ${want%%/*}; this is $host. Rename it there."; return 1 }
      want=${want#*/}
      break
    fi
  done
  for prefix in "${prefixes[@]}"; do
    [[ $want == ${prefix}???? ]] && { is_id=1; break }
  done
  if (( is_id )); then
    local -a hits
    for f in "$(_agent_tasks_dir)"/*.conf(N); do
      [[ $(_agent_conf_get "$f" id 2>/dev/null) == "$want" ]] && hits+=("$f")
    done
    if (( $#hits > 1 )); then
      print -u2 "$caller: $#hits records hold $want; one of them is left over and must go before anything else:"
      for f in "${hits[@]}"; do print -u2 -- "  $f  (name=$(_agent_conf_get "$f" name))"; done
      return 1
    fi
    (( $#hits )) || { print -u2 "$caller: no registered task has the id $want (session-ids --all lists them)"; return 1 }
    f=$hits[1]
    reply=("${${f:t}%.conf}" "$(_agent_conf_get "$f" engine)" "$(_agent_conf_get "$f" task)"
           "$(_agent_conf_get "$f" name)" "$(_agent_conf_get "$f" root)" "$want")
    return 0
  fi
  local -a rows; rows=(${(f)"$(_agent_find_any "$want")"})
  if (( $#rows > 1 )); then
    # A task name is unique per checkout only: prefer the one in this checkout.
    local here; here=$(task-root)
    local -a mine; mine=(${(M)rows:#*$'\t'$here})
    (( $#mine == 1 )) && rows=("${mine[@]}")
  fi
  if (( $#rows > 1 )); then
    print -u2 "$caller: several tasks match '$want'; name one by its session or its id:"
    for row in "${rows[@]}"; do
      print -u2 -- "  $(printf '%-7s %-34s %s' "${${(ps:\t:)row}[2]}" "${${(ps:\t:)row}[4]}" "${${(ps:\t:)row}[5]}")"
    done
    return 1
  fi
  if (( $#rows == 1 )); then
    reply=("${(@ps:\t:)rows[1]}")
    f=$(_agent_conf_file "$reply[1]")
    [[ -f $f ]] && reply[3]=$(_agent_conf_get "$f" task 2>/dev/null || print -r -- "$reply[3]")
    reply[6]=$(_agent_conf_get "$f" id 2>/dev/null)
    return 0
  fi
  # No agent record: a plain session, by its name or by this checkout's task.
  local name=$want spath prefix task
  tmux has-session -t "=$name" 2>/dev/null || name=$(task-name "$want" 2>/dev/null)
  [[ -n $name ]] && tmux has-session -t "=$name" 2>/dev/null \
    || { print -u2 "$caller: nothing is named '$want': no agent task, no session (session-ids --all, tmux-ls)"; return 1 }
  spath=$(tmux display-message -p -t "=$name:" '#{session_path}' 2>/dev/null)
  prefix=$(_tmux_rename_prefix "$name" "$spath") \
    || { print -u2 "$caller: session '$name' does not start with its repo's name, so it has no task to rename (tmux rename-session renames a hand-named session)"; return 1 }
  [[ $name == "$prefix" ]] && task=main || task=${name#$prefix-}
  reply=("" "" "$task" "$name" "$(git -C "$spath" rev-parse --show-toplevel 2>/dev/null || print -r -- "$spath")" "")
}

# _task_rename_logs ROOT OLDTASK NEWTASK: move the files a person opens. The
# stamped logs and `.latest.log' stay: task-tee holds the current one open.
_task_rename_logs() {
  local root=$1 otask=$2 ntask=$3 ext
  # A record keeps its extension: .task, or .job from before 2026-12-06 (both
  # when both exist), so one task's history is never split over two files.
  for ext in task job notes.md recap.md; do
    [[ -e $root/logs/$otask.$ext ]] || continue
    command mv -- "$root/logs/$otask.$ext" "$root/logs/$ntask.$ext" \
      || print -u2 "task-rename: could not move logs/$otask.$ext to logs/$ntask.$ext in $root"
  done
  return 0
}

# task-rename [--dry-run] ID|SESSION|NAME NEWWORD[+]
#
# Rename one task on this machine. NEWWORD is the task half only (`icons', not
# `central-command-icons'); NEWWORD+ takes the first free of NEWWORD,
# NEWWORD2, ... Refused, with nothing changed, when the new name is in use: a
# session, an agent record, or logs/<NEWWORD>.task, .notes.md or .recap.md in
# the task's checkout, in any letter case.
#
# In order: the session, the registry record (its relaunch command rewritten,
# the old definition copied to .rename-backup-<stamp>/ first), the exit notes,
# the session's TASK_NAME, the files under logs/, on macOS the launchd agent
# (the old one unloaded BEFORE the record changes, the new one loaded after),
# and the Herdr tab. The id does not change.
task-rename() {
  _agent_task_guard || return
  local usage="usage: task-rename [--dry-run] ID|SESSION|NAME NEWWORD[+]"
  local -i dry=0
  [[ ${1-} == (--dry-run|-n) ]] && { dry=1; shift }
  (( $# == 2 )) || { print -u2 "$usage"; return 64 }
  local want=$1 word=$2
  _task_rename_resolve task-rename "$want" || return
  local olabel=$reply[1] engine=$reply[2] otask=$reply[3] oname=$reply[4] root=$reply[5] id=$reply[6]
  [[ -d $root ]] || { print -u2 "task-rename: the checkout of '$oname', $root, is gone (agent-prune lists such tasks)"; return 1 }

  local prefix ntask nname nlabel=""
  if [[ $otask == main && $oname != *-main ]]; then prefix=$oname
  elif [[ $oname == *-$otask ]]; then prefix=${oname%-$otask}
  else print -u2 "task-rename: session '$oname' does not end in its task '$otask'; refusing to guess its new name"; return 1
  fi
  if [[ $word == *+ ]]; then
    local cand; local -i n
    word=$(_task_name "${word%+}") || return
    for (( n = 1; n <= 99; n++ )); do
      cand=$word; (( n > 1 )) && cand+=$n
      [[ $cand == main ]] && nname=$prefix || nname=$prefix-$cand
      _task_rename_taken "$root" "$cand" "$nname" "${olabel:+$(_task_rename_label "$olabel" "$cand")}" "$olabel" || { ntask=$cand; break }
    done
    [[ -n $ntask ]] || { print -u2 "task-rename: no free name for '$word' up to ${word}99"; return 1 }
  else
    ntask=$(_task_name "$word") || return
  fi
  [[ $ntask == main ]] && nname=$prefix || nname=$prefix-$ntask
  [[ -n $olabel ]] && nlabel=$(_task_rename_label "$olabel" "$ntask")
  [[ $ntask != "$otask" ]] || { print -u2 "task-rename: '$oname' is already named for '$otask'"; return 1 }
  if _task_rename_taken "$root" "$ntask" "$nname" "$nlabel" "$olabel"; then
    print -u2 "task-rename: '$nname' is taken: $REPLY. Nothing was changed."
    return 1
  fi

  local -i live=0 darwin=0
  tmux has-session -t "=$oname" 2>/dev/null && live=1
  [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )) && darwin=1
  local conf newconf old new conv at here plist
  if [[ -n $olabel ]]; then
    conf=$(_agent_conf_file "$olabel"); newconf=$(_agent_conf_file "$nlabel"); plist=$(_launchd_plist "$olabel")
    [[ -f $conf ]] || { print -u2 "task-rename: $olabel is defined only by a launchd plist from before the registry. '$engine-run $otask' in $root writes its record; rename it after that."; return 1 }
    old=$(_agent_conf_get "$conf" relaunch) || { print -u2 "task-rename: $conf holds no relaunch command"; return 1 }
    _agent_rename_cmd "$old" "$oname" "$nname" "$otask" "$ntask" "$olabel" "$nlabel" \
      || { print -u2 "task-rename: cannot rename $olabel -- $REPLY. Nothing was changed."; return 1 }
    new=$reply[1]
    conv=$(_agent_conf_get "$conf" conversation 2>/dev/null)
    at=$(_agent_agent_at "$root" "$otask" 2>/dev/null)
    if (( darwin )); then
      # launchd-run names the plist from the directory it runs in (the check
      # agent-repair makes): the checkout must name this task as its record does.
      here=$(cd -q -- "$root" && launchd-label "$otask" 2>/dev/null)
      [[ $here == "$olabel" ]] || { print -u2 "task-rename: the checkout $root now names this task ${here:-nothing}, not $olabel (agent-repo-rename moves a renamed repo's agents). Nothing was changed."; return 1 }
    fi
  fi

  if (( dry )); then
    print -r -- "task-rename: would rename '$oname' to '$nname'${id:+ ($id)}"
    [[ -n $olabel ]] && print -r -- "task-rename:   record $olabel -> $nlabel, relaunch command rewritten"
    (( live )) || print -r -- "task-rename:   no session is running; only the definition and files move"
    local ext; for ext in task job notes.md recap.md; do
      [[ -e $root/logs/$otask.$ext ]] && print -r -- "task-rename:   logs/$otask.$ext -> logs/$ntask.$ext"
    done
    print -r -- "task-rename: nothing was changed (--dry-run)"
    return 0
  fi

  # From here on things change. Each step that can fail before the record is
  # swapped undoes what came before it.
  local dir tmp
  if [[ -n $olabel ]]; then
    dir="$(_agent_tasks_dir)/.rename-backup-$(command date '+%Y%m%d-%H%M%S')"
    mkdir -p -- "$dir" && command cp -p -- "$conf" "$dir/" \
      || { print -u2 "task-rename: cannot back up $conf to $dir. Nothing was changed."; return 1 }
    (( darwin )) && [[ -f $plist ]] && command cp -p -- "$plist" "$dir/" 2>/dev/null
    tmp="$newconf.tmp.$$"
    {
      print -r -- "engine=$engine"; print -r -- "task=$ntask"; print -r -- "name=$nname"
      print -r -- "root=$root"
      [[ -n $id ]] && print -r -- "id=$id"
      [[ -n $conv ]] && print -r -- "conversation=$conv"
      print -r -- "relaunch=$new"
    } > "$tmp" || { command rm -f -- "$tmp"; print -u2 "task-rename: cannot write $tmp. Nothing was changed."; return 1 }
  fi
  if (( live )); then
    tmux rename-session -t "=$oname" "$nname" \
      || { [[ -n $tmp ]] && command rm -f -- "$tmp"; print -u2 "task-rename: tmux would not rename '$oname'. Nothing was changed."; return 1 }
  fi
  if [[ -n $olabel ]]; then
    if (( darwin )) && { [[ -f $plist ]] || _launchd_loaded "$olabel" }; then
      ( cd -q -- "$root" && launchd-rm "$otask" ) >/dev/null 2>&1
      if _launchd_loaded "$olabel" || [[ -f $plist ]]; then
        (( live )) && tmux rename-session -t "=$nname" "$oname" 2>/dev/null
        command rm -f -- "$tmp"
        print -u2 "task-rename: launchd would not unload $olabel (launchd-status $otask in $root). Nothing was changed."
        return 1
      fi
    fi
    # The new definition appears whole and the old one goes in the next breath:
    # at login two definitions of one task would both start it.
    if ! { command mv -f -- "$tmp" "$newconf" && command rm -f -- "$conf" }; then
      command rm -f -- "$tmp"
      (( live )) && tmux rename-session -t "=$nname" "$oname" 2>/dev/null
      print -u2 "task-rename: could not replace $conf with $newconf; the session name was put back. The old definition is in $dir."
      return 1
    fi
    _agent_marker_follow "$olabel" "$nlabel" "$live"
  fi
  if (( live )); then
    tmux set-environment -t "=$nname" TASK_NAME "$ntask" 2>/dev/null
    # A session from before 2026-12-06 carries JOB_TASK: set it too, where present.
    local v; _task_env_compat --names TASK_NAME
    for v in "${reply[@]:1}"; do
      tmux show-environment -t "=$nname" "$v" >/dev/null 2>&1 \
        && tmux set-environment -t "=$nname" "$v" "$ntask" 2>/dev/null
    done
  fi
  _task_rename_logs "$root" "$otask" "$ntask"

  local -i rc=0
  if [[ -n $olabel ]]; then
    if (( darwin )); then
      if ( cd -q -- "$root" && launchd-run "$ntask" --restart no -- /bin/sh -c "$new" ) 2>/dev/null; then
        # launchd-run recorded at=now; a rename is not a start, and the last
        # at= is the one agent-relaunch ranks a checkout's agents by.
        [[ -n $at ]] && ( cd -q -- "$root" && _task_record "$ntask" "at=$at" )
      else
        rc=1
        print -u2 "task-rename: '$nname' is renamed, but launchd would not load its restart-at-login agent (launchd-status $ntask in $root). Until that is fixed it does not come back after a reboot; the old plist is in $dir."
      fi
    else
      ( cd -q -- "$root" && _task_record "$ntask" ${at:+"at=$at"} runner=registry "root=$root" \
          restart=no "was=$otask" "cmd=$(_task_quote_argv /bin/sh -c "$new")" ) \
        || { rc=1; print -u2 "task-rename: renamed, but could not append to the record of $ntask in $root/logs" }
    fi
  fi
  local tab
  if (( live )) && tab=$(_tmux_session_herdr_tab "$nname" 2>/dev/null) && [[ -n $tab ]]; then
    herdr tab rename "$tab" "$ntask" >/dev/null 2>&1 && print -u2 "task-rename: Herdr tab $tab is now '$ntask'"
  fi
  print -u2 "task-rename: '$oname' is now '$nname'${id:+ ($id)}"
  (( live )) && [[ -n $engine ]] \
    && print -u2 "task-rename: the running $engine still has TASK_NAME=$otask inside it until it is restarted; a recap it writes goes to logs/$otask.recap.md"
  return $rc
}

# ---------------------------------------------------------------------------
# Adopting a conversation that predates the registry
# ---------------------------------------------------------------------------
# agent-run's recovery command resumes with `--continue', which is keyed on the
# CHECKOUT: it reopens the most recent conversation whose cwd is the repo root.
# That is why agent-relaunch kicks at most one agent per checkout -- there is
# only one "most recent", and two --continue sessions in one tree would both
# land on it.
#
# agent-adopt pins a conversation by ID instead. A session started that way
# comes back as ITSELF, so several of them can share a checkout and each be
# recovered independently. Two uses:
#
#   * sessions started by hand before the registry existed, which no verb knows
#     about and which --continue can only reach one of;
#   * deliberately keeping more than one conversation per repo.
#
# The ID is the engine's own conversation id; agent-conversations lists them.

# Resume-by-id argv for ENGINE, in `reply'. An array rather than a string
# because the id is substituted into it, and ${(z)} splitting a built string
# would be one more quoting hazard for no gain.
_agent_adopt_args() {
  local engine=$1 conv=$2
  typeset -ga reply; reply=()
  case $engine in
    claude) reply=(--permission-mode $(_agent_mode) --resume "$conv") ;;
    agy)    reply=(--conversation "$conv") ;;
    codex)  reply=(resume "$conv") ;;
    grok)   reply=(--resume "$conv") ;;
    *) print -u2 "agent-adopt: no resume-by-id form for '$engine'"; return 1 ;;
  esac
}

# Where ENGINE keeps this checkout's transcripts. Claude Code's directory name
# is the absolute path with every non-alphanumeric byte replaced by a dash
# (/root/dot_files -> -root-dot-files), so it is derived, never guessed.
_agent_conv_dir() {
  local engine=$1 root=${2:-$(task-root)}
  case $engine in
    claude) print -r -- "$HOME/.claude/projects/${root//[^a-zA-Z0-9]/-}" ;;
    codex)  print -r -- "$HOME/.codex/sessions" ;;
    *) return 1 ;;
  esac
}

# agent-prune [--apply] [--days N] / agent-prune --restore [STAMP]
#
# Clears out registered agents nobody is coming back to. MISSING alone is not
# that test: right after a reboot, a container restart or a dead tmux server
# EVERY agent is MISSING until agent-relaunch brings it back, and agents
# PAUSED in the mr-agents Org table are missing on purpose. So each row is
# sorted into one of three groups, and only the first two are ever removed:
#
#   orphaned  no tmux session, and its checkout directory is gone (a removed
#             worktree, a deleted clone). Nothing could resume it there.
#   ended     no tmux session, and the agent exited with status 0: the user
#             quit it (see _agent_wrap_cmd). Removed at any age.
#   unloaded  macOS only: a registry conf or plist whose launchd agent is not
#             loaded, so nothing would ever relaunch it and agent-status does
#             not list it (a hand-made or half-removed definition).
#   stale     no tmux session, not PAUSED, and nothing has touched it for
#             --days (default AGENT_PRUNE_DAYS, 14): not the last start in
#             logs/<task>.task, not its registry conf, not its plist.
#   idle      the session is up but tmux has seen no activity in it for
#             --days, or it is up in a checkout that is gone. Listed so you
#             can look; never removed here, since a live agent may hold work.
#
# Without --apply it only prints the groups. With --apply it removes the
# orphaned and stale rows after one confirmation (no terminal: only
# AGENT_TASK_CONFIRM=no lets it through), never killing a session.
#
# It refuses outright while recovery may still be running: when no tmux
# server is up, or the server started under AGENT_PRUNE_MIN_UPTIME seconds
# ago (default 600). Then everything looks MISSING and nothing should be
# judged.
#
# Every removed row is first copied -- registry conf, launchd plist and its
# per-agent support directory -- into pruned/<STAMP>/ under the registry, with
# a manifest. `agent-prune --restore' lists those backups; `--restore STAMP'
# puts the rows back (skipping any that exist again) and reloads the launchd
# agents; agent-relaunch ENGINE --all then starts the sessions. Transcripts
# are never touched, so the conversations themselves survive either way.
#
# The registry is per machine: run it on the Mac and inside orb-guix
# separately. It judges only the rows agent-status lists.
#
# Then, on a machine that shares files with another (minius and orb-guix;
# geeeks and framepop -- the [shared] table in machines.toml), it lists the
# stale worktree records in the shared repos behind those rows, and --apply
# offers to clear them with bin/git-worktree-prune-safe, which keeps the other
# machine's records. A raw `git worktree prune' there would delete them.
typeset -g AGENT_PRUNE_DAYS=${AGENT_PRUNE_DAYS:-14}
typeset -g AGENT_PRUNE_MIN_UPTIME=${AGENT_PRUNE_MIN_UPTIME:-600}

# _agent_prune_last_seen LABEL DIR NAME: epoch seconds of the newest sign of
# use -- the task's last recorded start, the conf's mtime, the plist's mtime.
_agent_prune_last_seen() {
  local label=$1 wd=$2 task=$3 at f
  local -i best=0 t
  zmodload zsh/datetime 2>/dev/null
  zmodload -F zsh/stat b:zstat 2>/dev/null
  if at=$(_agent_agent_at "$wd" "$task" 2>/dev/null) && t=$(strftime -r '%Y-%m-%dT%H:%M:%S%z' "$at" 2>/dev/null); then
    (( t > best )) && best=t
  fi
  local -a s
  for f in "$(_agent_conf_file "$label")" "$(_launchd_plist "$label")"; do
    [[ -f $f ]] && zstat -A s +mtime -- "$f" 2>/dev/null && (( s[1] > best )) && best=$s[1]
  done
  print -r -- $best
}

# _agent_prune_backup LABEL DIR: copy what restoring LABEL needs into DIR.
_agent_prune_backup() {
  local label=$1 dir=$2 conf plist support
  conf=$(_agent_conf_file "$label"); plist=$(_launchd_plist "$label")
  support=$(_launchd_support_dir "$label")
  mkdir -p -- "$dir" || return
  [[ -f $conf ]]  && { command cp -p -- "$conf" "$dir/" || return }
  [[ -f $plist ]] && { command cp -p -- "$plist" "$dir/" || return }
  [[ -d $support ]] && { mkdir -p -- "$dir/support" && command cp -R -- "$support" "$dir/support/" || return }
  local ended; ended=$(_agent_ended_file "$label")
  [[ -f $ended ]] && { command cp -p -- "$ended" "$dir/" || return }
  return 0
}

# _agent_prune_remove LABEL: unregister LABEL without needing its checkout --
# an orphan's directory is gone, so agent-rm's cwd-based lookup cannot run.
# Never touches a tmux session: only rows without one are removed.
_agent_prune_remove() {
  local label=$1 conf plist support
  conf=$(_agent_conf_file "$label"); plist=$(_launchd_plist "$label")
  support=$(_launchd_support_dir "$label")
  if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
    _launchd_bootout "$label" || return
    [[ -f $plist ]] && command rm -f -- "$plist"
    # Same guard as launchd-rm: this is an rm -rf.
    [[ -n $label && $support == "$HOME/Library/Application Support/local."(task|job)"/"?* && -d $support ]] \
      && command rm -rf -- "$support"
  fi
  [[ -f $conf ]] && command rm -f -- "$conf"
  command rm -f -- "$(_agent_ended_file "$label")" "$(_agent_failed_file "$label")" "$(_agent_unattended_file "$label")"
  _agent_marker_links_rm "$label"
  return 0
}

_agent_prune_restore() {
  local root; root="$(_agent_tasks_dir)/pruned"
  if (( ! $# )); then
    local -a stamps; stamps=("$root"/*(N/:t))
    if (( ! $#stamps )); then print -u2 "agent-prune: no pruned backups in $root"; return 0; fi
    print "Backups in $root (restore one with: agent-prune --restore STAMP):"
    local st; for st in "${stamps[@]}"; do
      print "  $st  $(( $(grep -vc '^#' "$root/$st/manifest.tsv" 2>/dev/null) )) agents"
    done
    return 0
  fi
  local dir=$root/$1 man=$root/$1/manifest.tsv
  [[ -r $man ]] || { print -u2 "agent-prune: no backup '$1' in $root"; return 1 }
  local group label engine task name wd conf plist src
  local -a engines
  while IFS=$'\t' read -r group label engine task name wd; do
    [[ $group == \#* || -z $label ]] && continue
    conf=$(_agent_conf_file "$label"); plist=$(_launchd_plist "$label")
    if [[ -e $conf || -e $plist ]]; then
      print -u2 "agent-prune: $name is registered again; leaving it as it is"
      continue
    fi
    src=$dir/$label
    [[ -f $src/$label.conf ]] && command cp -p -- "$src/$label.conf" "$conf"
    [[ -f $src/$label.ended ]] && command cp -p -- "$src/$label.ended" "$(_agent_ended_file "$label")"
    if [[ -f $src/$label.plist ]]; then
      mkdir -p -- "${plist:h}" && command cp -p -- "$src/$label.plist" "$plist"
      [[ -d $src/support/$label ]] && mkdir -p -- "${$(_launchd_support_dir "$label"):h}" \
        && command cp -R -- "$src/support/$label" "$(_launchd_support_dir "$label")"
      if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
        launchctl bootstrap "$(_launchd_domain)" "$plist" 2>/dev/null \
          || print -u2 "agent-prune: restored $plist but launchctl would not load it"
      fi
    fi
    print -u2 "agent-prune: restored $name ($engine, $wd)"
    (( ${engines[(Ie)$engine]} )) || engines+=("$engine")
  done < "$man"
  local e; for e in "${engines[@]}"; do
    print -u2 "agent-prune: start the restored $e sessions with: agent-relaunch $e --all"
  done
}

# _agent_prune_progress I N TEXT: one self-overwriting status line on stderr,
# with a spinner, while agent-prune walks the registry. Only on a terminal, so
# captured or logged output stays clean; `_agent_prune_progress' alone clears it.
_agent_prune_progress() {
  [[ -t 2 ]] || return 0
  if (( ! $# )); then print -nu2 $'\r\e[K'; return 0; fi
  local -a frames; frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  print -nu2 -- $'\r\e[K'"$frames[$(( $1 % $#frames + 1 ))] agent-prune: $3 $1/$2"
}

# _agent_prune_paused: this host's PAUSED session names, one per line, read in
# one mr-agents call (one Python start per session cost ~0.3 s each inside
# orb-guix). Returns non-zero when the Org control file cannot be read.
_agent_prune_paused() {
  local helper="$_ZEFR_HOME/bin/mr-agents"
  [[ -f $helper ]] || helper="${ZEFR_HOME:-$HOME/dot_files}/bin/mr-agents"
  [[ -f $helper ]] || return 2
  python3 "$helper" --paused
}

# _agent_prune_worktrees MODE DIR...: after agent-prune, the worktree half.
# On a machine that shares files with another (bin/shared-dirs, the [shared]
# table in machines.toml) a raw `git worktree prune' deletes the other side's
# records, so stale ones pile up. For every repo behind DIR... that lies in a
# shared directory, dry-run bin/git-worktree-prune-safe and report what it
# would remove; MODE apply then offers to run it (once, for all of them).
# Silent on a machine in no pair, and when nothing is stale.
_agent_prune_worktrees() {
  local mode=$1; shift
  local bin=$_ZEFR_HOME/bin
  [[ -x $bin/shared-dirs && -x $bin/git-worktree-prune-safe ]] || return 0
  local -a shared; shared=(${(f)"$("$bin/shared-dirs" 2>/dev/null)"})
  (( $#shared )) || return 0
  local -aU roots; local d c root sd
  for d in "$@"; do
    [[ -n $d ]] || continue
    while [[ ! -d $d ]]; do d=${d:h}; done          # a removed worktree: its parent
    c=$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || continue
    [[ $c == */.git ]] || continue                  # a submodule's or bare repo's: skip
    root=${c:h:A}
    for sd in "${shared[@]}"; do
      [[ $root == "$sd" || $root == "$sd"/* ]] && { roots+=("$root"); break }
    done
  done
  (( $#roots )) || return 0
  local -a stale; local out line
  integer total=0
  for root in "${roots[@]}"; do
    # git prints its "Removing worktrees/<id>: ..." lines on stderr.
    out=$("$bin/git-worktree-prune-safe" -C "$root" -n -v 2>&1)
    line=(${(M)${(f)out}:#Removing *})
    (( $#line )) || continue
    stale+=("$root"); (( total += $#line ))
    print -r -- "  ${root/#$HOME/~}: $#line stale worktree record(s)"
    print -rl -- "${(@)line/#/      }"
  done
  (( total )) || return 0
  print -r -- "This machine shares ${(j:, :)${shared/#$HOME/~}} with $("$bin/shared-dirs" --with | paste -sd, -); a raw \`git worktree prune' there would also delete the other side's records."
  if [[ $mode != apply ]]; then
    print -r -- "agent-prune --apply offers to clear the $total record(s) above with git-worktree-prune-safe."
    return 0
  fi
  if [[ -t 0 ]]; then
    local ans
    read -q "ans?Prune these $total record(s) with git-worktree-prune-safe (other machines' records are kept)? [y/N] " \
      || { print; return 0 }
    print
  elif ! _agent_confirm_off; then
    print -r -- "agent-prune: no terminal to confirm the worktree prune; run: ${bin/#$HOME/~}/git-worktree-prune-safe -C <repo> for each repo above"
    return 0
  fi
  for root in "${stale[@]}"; do
    "$bin/git-worktree-prune-safe" -C "$root" -v 2>&1 | sed 's/^/  /'
  done
}

agent-prune() {
  _agent_task_guard || return
  local -i apply=0 days=$AGENT_PRUNE_DAYS
  while (( $# )); do
    case $1 in
      --apply) apply=1 ;;
      --days)  [[ ${2-} == <-> ]] || { print -u2 "usage: agent-prune [--apply] [--days N]"; return 64 }
               days=$2; shift ;;
      --restore) shift; _agent_prune_restore "$@"; return ;;
      *) print -u2 "usage: agent-prune [--apply] [--days N] | --restore [STAMP]"; return 64 ;;
    esac
    shift
  done

  # Recovery guard: judge nothing while sessions may still be coming back.
  zmodload zsh/datetime 2>/dev/null
  local started; started=$(tmux list-sessions -F '#{start_time}' 2>/dev/null | head -n 1)
  if [[ -z $started ]]; then
    print -u2 "agent-prune: no tmux server is running, so every agent looks MISSING; run agent-relaunch first"
    return 1
  fi
  if (( EPOCHSECONDS - started < AGENT_PRUNE_MIN_UPTIME )); then
    print -u2 "agent-prune: the tmux server started $(( (EPOCHSECONDS - started) / 60 )) min ago; wait until relaunch has settled (AGENT_PRUNE_MIN_UPTIME=$AGENT_PRUNE_MIN_UPTIME s)"
    return 1
  fi

  local -i cutoff=$(( EPOCHSECONDS - days * 86400 ))
  # Last activity of every live session, read once: NAME -> epoch seconds.
  local -A activity; local sname sact
  while read -r sname sact; do activity[$sname]=$sact; done \
    < <(tmux list-sessions -F '#{session_name} #{session_activity}' 2>/dev/null)
  local -a labels rows; labels=(${(f)"$(_agent_task_labels)"})
  # On macOS _agent_task_labels lists only LOADED agents. Definitions that
  # exist but are not loaded are invisible everywhere else, so walk them here.
  local -A unloaded
  if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
    local -A listed; local ul uf
    for ul in "${labels[@]}"; do listed[$ul]=1; done
    local -a ufs; local up ureg; ureg=$(_agent_tasks_dir); _launchd_prefixes
    for up in "${reply[@]}"; do ufs+=("$ureg/$up."*.conf(N) "$HOME/Library/LaunchAgents/$up."*.plist(N)); done
    for uf in "${ufs[@]}"; do
      ul=${${uf:t}%.(conf|plist)}
      [[ -n ${listed[$ul]-} || -n ${unloaded[$ul]-} ]] && continue
      unloaded[$ul]=1; labels+=("$ul")
    done
  fi
  local label engine name wd task group why ended_at
  local -aU alldirs                 # every row's checkout, for the worktree step
  local -i seen kept=0 i=0
  # PAUSED rows are kept. An unreadable control file protects every row,
  # as agent-relaunch blocks recovery on it rather than guess.
  local -A paused; local -i pause_ok=1 ; local pname
  _agent_prune_progress 0 $#labels "reading the mr-agents pause table"
  local pause_out; pause_out=$(_agent_prune_paused 2>/dev/null) || pause_ok=0
  for pname in ${(f)pause_out}; do paused[$pname]=1; done
  for label in "${labels[@]}"; do
    (( i++ ))
    [[ -n $label ]] || continue
    _agent_prune_progress $i $#labels "checking"
    name=$(_agent_agent_session "$label") || continue
    engine=$(_agent_agent_engine "$label") || continue
    wd=$(_agent_agent_wd "$label") || continue
    alldirs+=("$wd")
    task=${label##*.}
    group="" why=""
    if [[ -n ${activity[$name]-} ]]; then
      seen=$activity[$name]
      if [[ ! -d $wd ]]; then group=idle why="up, but its checkout is gone"
      elif (( seen <= cutoff )); then group=idle why="up, no activity"
      fi
    else
      seen=$(_agent_prune_last_seen "$label" "$wd" "$task")
      ended_at=""
      if [[ ! -d $wd ]]; then group=orphaned why="checkout is gone"
      elif ended_at=$(_agent_ended_at "$label"); then group=ended why="quit cleanly at $ended_at"
      elif [[ -n ${unloaded[$label]-} ]]; then group=unloaded why="definition not loaded in launchd"
      elif (( seen <= cutoff )); then group=stale why="missing, untouched"
      fi
      if [[ -n $group ]] && { (( ! pause_ok )) || [[ -n ${paused[$name]-} ]] }; then
        (( kept++ )); continue
      fi
    fi
    [[ -n $group ]] || { (( kept++ )); continue }
    rows+=("$group"$'\t'"$label"$'\t'"$engine"$'\t'"$task"$'\t'"$name"$'\t'"$wd"$'\t'"$(( seen ? (EPOCHSECONDS - seen) / 86400 : -1 ))"$'\t'"$why")
  done

  _agent_prune_progress
  (( pause_ok )) || print -u2 "agent-prune: cannot read the mr-agents pause table; every missing agent is kept"
  local -a removable; local r
  local -A order; order=(orphaned 1 ended 2 unloaded 3 stale 4 idle 5)
  rows=(${(f)"$(for r in "${rows[@]}"; do print -r -- "$order[${r%%$'\t'*}]"$'\t'"$r"; done | sort -t $'\t' -k1,1n -k8,8nr | cut -f2-)"})
  if (( ! $#rows )); then
    print "agent-prune: nothing to prune ($kept agents active within $days days, PAUSED or protected)"
    _agent_prune_worktrees "${${apply/1/apply}/0/dry}" "${alldirs[@]}"
    return 0
  fi
  local -a f
  printf '%-9s %-6s %-34s %6s  %s\n' GROUP ENGINE SESSION AGE "WHY / DIR"
  for r in "${rows[@]}"; do
    f=("${(@ps:\t:)r}")
    printf '%-9s %-6s %-34s %5sd  %s  %s\n' "$f[1]" "$f[3]" "$f[5]" "${f[7]/-1/?}" "$f[8]" "$f[6]"
    [[ $f[1] == idle ]] || removable+=("$r")
  done
  print "kept: $kept (active within $days days, PAUSED, or the pause table was unreadable)"
  if (( ! apply )); then
    (( $#removable )) && print "dry run: agent-prune --apply removes the ${#removable} orphaned, ended, unloaded and stale rows; idle ones are never removed here"
    _agent_prune_worktrees dry "${alldirs[@]}"
    return 0
  fi
  (( $#removable )) || { print "agent-prune: only idle sessions; nothing to remove"; _agent_prune_worktrees apply "${alldirs[@]}"; return 0 }
  if [[ -t 0 ]]; then
    local ans
    read -q "ans?Remove ${#removable} agents (backed up first)? [y/N] " || { print; return 1 }
    print
  elif ! _agent_confirm_off; then
    print -u2 "agent-prune: no terminal to confirm; set AGENT_TASK_CONFIRM=no to allow it"
    return 1
  fi
  local stamp bk; stamp=$(command date +%Y%m%d-%H%M%S)
  bk="$(_agent_tasks_dir)/pruned/$stamp"
  mkdir -p -- "$bk" || return
  print -r -- "# group"$'\t'"label"$'\t'"engine"$'\t'"task"$'\t'"session"$'\t'"dir" > "$bk/manifest.tsv"
  local -i removed=0
  i=0
  for r in "${removable[@]}"; do
    f=("${(@ps:\t:)r}")
    _agent_prune_progress $(( ++i )) $#removable "backing up and removing $f[5]"
    _agent_prune_backup "$f[2]" "$bk/$f[2]" || { _agent_prune_progress; print -u2 "agent-prune: could not back up $f[5]; left it registered"; continue }
    if _agent_prune_remove "$f[2]"; then
      print -r -- "${(pj:\t:)f[1,6]}" >> "$bk/manifest.tsv"
      (( removed++ ))
    else
      _agent_prune_progress; print -u2 "agent-prune: could not remove $f[5]"
    fi
  done
  _agent_prune_progress
  print "agent-prune: removed $removed agents; undo with: agent-prune --restore $stamp"
  _agent_prune_worktrees apply "${alldirs[@]}"
}

# agent-conversations ENGINE: this checkout's conversation ids, newest first,
# with the first user message as a hint for which is which.
#
# Only engines that keep transcripts in a readable per-checkout directory can
# be enumerated. For the others the id has to come from the engine's own
# picker; saying so is better than printing an empty list that reads as "none".
agent-conversations() {
  _agent_task_guard || return
  local engine=$1
  [[ -n $engine ]] || { print -u2 "usage: agent-conversations ENGINE"; return 64 }
  _agent_engine_check "$engine" || return
  local root dir
  root=$(task-root)
  dir=$(_agent_conv_dir "$engine" "$root") || {
    print -u2 "agent-conversations: $engine keeps no per-checkout transcript directory; get the id from \`$engine\` itself, then: agent-adopt $engine NAME ID"
    return 1
  }
  [[ -d $dir ]] || { print -u2 "agent-conversations: no $engine transcripts for $root (looked in $dir)"; return 1 }
  local -a files; files=(${(f)"$(command ls -t -- "$dir"/*.jsonl 2>/dev/null)"})
  (( $#files )) || { print -u2 "agent-conversations: no $engine transcripts for $root"; return 1 }
  local f id when first
  for f in "${files[@]}"; do
    [[ -n $f ]] || continue
    id=${${f:t}%.jsonl}
    when=$(command date -r "$f" "+%Y-%m-%d %H:%M" 2>/dev/null)
    # First user line of the transcript, truncated. Read with sed so a large
    # transcript is not slurped just to describe it.
    first=$(command sed -n 's/.*"role":"user".*"content":"\([^"]\{1,70\}\).*/\1/p' "$f" 2>/dev/null | command head -1)
    printf '%s  %-38s %s\n' "${when:-?}" "$id" "${first:-(no user text)}"
  done
}

# agent-adopt ENGINE [--no-attach] NAME CONVERSATION_ID
#
# Wrap an existing conversation in a tracked tmux session named for NAME, and
# register it so agent-relaunch brings back THAT conversation.
#
# --no-attach registers and leaves the session detached, which is what adopting
# a batch of tasks in one go needs: the default attach would block on the first.
agent-adopt() {
  _agent_task_guard || return
  local engine=$1
  [[ -n $engine ]] || { print -u2 "usage: agent-adopt ENGINE [--no-attach] NAME CONVERSATION_ID"; return 64 }
  _agent_engine_check "$engine" || return
  shift
  local usage="usage: agent-adopt $engine [--no-attach] NAME CONVERSATION_ID"
  local attach=1
  while [[ ${1-} == -* ]]; do
    case $1 in
      --no-attach|-n) attach=0; shift ;;
      *) print -u2 "agent-adopt: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
    esac
  done
  (( $# == 2 )) || { print -u2 "$usage"; return 64 }
  local task=$1 conv=$2
  [[ -n $task && -n $conv ]] || { print -u2 "$usage"; return 64 }

  local name root bin tmux_bin
  name=$(task-name "$task") || return
  root=$(task-root); bin=$(_agent_bin "$engine") || return; tmux_bin=${commands[tmux]:?tmux not on PATH}
  _agent_task_check_owner "$engine" "$task" || return
  local label; label=$(launchd-label "$task") || return
  local id; id=$(_agent_task_id_for "$label" "$name") || return
  command rm -f -- "$(_agent_ended_file "$label")" "$(_agent_failed_file "$label")"

  _agent_adopt_args "$engine" "$conv" || return
  local -a adopt; adopt=("${reply[@]}")
  local -a cmd; cmd=("$bin" "${adopt[@]}")
  # Quoted OUTSIDE double quotes: inside them zsh joins the array before (qq)
  # applies and the whole command arrives as one word (the trap tmux-run
  # documents).
  local quoted_cmd=${(j: :)${(qq)cmd}}
  quoted_cmd=$(_agent_wrap_cmd "$label" "$quoted_cmd")

  local -a cenv; _task_tmux_env_flags local "$task"; cenv=("${reply[@]}")
  local cenvq=${(j: :)${(qq)cenv}}; [[ -n $cenvq ]] && cenvq+=" "

  if tmux has-session -t "=$name" 2>/dev/null; then
    print -u2 "agent-adopt: '$name' is already running; refreshing its relaunch definition only"
    [[ $engine == agy ]] && tmux set-option -t "=$name" mouse on 2>/dev/null
  else
    task-init || return
    # Before, so a server that already carries a leak does not hand it to this
    # session; after, for the server this call may just have started.
    _agent_tmux_tend
    _agent_tmux_new -d -s "$name" -n "$engine" -c "$root" "${cenv[@]}" "$quoted_cmd" || return
    _agent_tmux_tend
    tmux set-option -t "$name" @agent-task-engine "$engine" || return
    [[ $engine == agy ]] && tmux set-option -t "$name" mouse on 2>/dev/null
    print -u2 "agent-adopt: adopted $engine conversation $conv as '$name' at $root"
  fi
  tmux set-option -t "=$name:" @session-id "$id" 2>/dev/null

  # The same resume-by-id command is what recovery runs, so a relaunch returns
  # to this conversation rather than to whichever one is newest.
  local envp="export TASK_AGENT_ENGINE=$engine; $(_agent_relaunch_guard "$label" "$engine" "$task")"
  local tmuxq=${(qq)tmux_bin}
  local relaunch="${envp}${tmuxq} has-session -t ${(qq):-=$name} 2>/dev/null || $tmuxq new-session -d -s ${(qq)name} -n ${(qq)engine} -c ${(qq)root} ${cenvq}${(qq)quoted_cmd}; $tmuxq set-option -t ${(qq)name} @agent-task-engine ${(qq)engine}"
  [[ $engine == agy ]] && relaunch+="; $tmuxq set-option -t ${(qq)name} mouse on"
  relaunch+="; $tmuxq set-option -t ${(qq)name} @session-id ${(qq)id}"

  _agent_conf_save "$label" "$engine" "$task" "$name" "$root" "$relaunch" "$conv" "$id"

  if [[ $OSTYPE == darwin* ]] && (( $+commands[launchctl] )); then
    launchd-run "$task" --restart no -- /bin/sh -c "$relaunch" 2>/dev/null \
      || { print -u2 "agent-adopt: session is up but the relaunch agent failed to load (launchd-status $task)"; return 1 }
    print -u2 "agent-adopt: relaunch-at-login agent $label loaded"
  else
    _task_record "$task" "at=$(_task_now)" runner=registry "root=$root" \
      restart=no "cmd=$(_task_quote_argv /bin/sh -c "$relaunch")"
    print -u2 "agent-adopt: registered agent $label"
  fi
  (( attach )) || { print -u2 "agent-adopt: left '$name' detached (tmux-go $task to attach)"; return 0 }
  _task_tmux_attach local "$name"
}

# ---------------------------------------------------------------------------
# agent-stash-all / agent-stash-pop: carry every agent to a restart or a new
# machine in one file
# ---------------------------------------------------------------------------
# The stash is a .tar.gz, mode 600 (transcripts hold code, paths and whatever
# was pasted into them), laid out as:
#
#   manifest.tsv   `#' header lines (format, source $HOME, host, time), then one
#                  row per agent: engine task checkout conversation remote commit
#                  -- checkout relative to the source $HOME when it is under
#                  it, so /Users/durant/dot_files and /root/dot_files are one
#                  place; conversation `-' when none could be pinned.
#   claude/<key>/  the checkout's Claude project directory (transcripts and
#                  memory/), key = checkout with non-alphanumerics as dashes
#   codex/<path>   each pinned rollout file, at its path under ~/.codex/sessions
#   agy/           conversations/<id>.db, brain/<id>/, annotations/<id>.pbtxt
#
# The conversation is PINNED at stash time, never left as "the newest": an
# adopted agent keeps its id; a --continue agent gets the newest conversation
# of its engine in its checkout, resolved now, while the machine that knows
# still has the answer. Two --continue agents of one engine in one checkout
# cannot both be pinned -- they were resuming the same conversation anyway --
# so only the first gets it and the rest are stashed fresh, with a warning.
#
# Logins, repositories and the source machine's own agents are left alone:
# pop prints the clone command for a missing checkout, and reminds you to
# agent-rm the originals so one checkout does not end up with two agents.
typeset -g _AGENT_STASH_FORMAT=agent-stash-1

# The homebase (bin/homebase: the one machine whose timer runs the hygiene
# tasks) moves with the agents: stash-all records `# homebase=NAME' and turns
# it off here, pop turns it on wherever the stash lands.  A restart on one
# machine is the same off-then-on.  --keep-homebase leaves it running, for a
# stash that is only a backup.  AGENT_HOMEBASE_BIN overrides the script.
typeset -g _AGENT_HOMEBASE_BIN=${${(%):-%x}:A:h}/bin/homebase

# _agent_homebase ARGS: run bin/homebase; failure when it is not there.
_agent_homebase() {
  local bin=${AGENT_HOMEBASE_BIN:-$_AGENT_HOMEBASE_BIN}
  [[ -f $bin ]] || return 1
  bash "$bin" "$@"
}

# _agent_stash_key PATH: the directory-name form Claude Code uses for a path.
_agent_stash_key() { print -r -- "${1//[^a-zA-Z0-9]/-}" }

# _agent_stash_newest ENGINE ROOT: the id of ENGINE's newest conversation whose
# working directory is ROOT; failure when there is none (or for grok, which
# keeps no transcript this can read).
_agent_stash_newest() {
  local engine=$1 root=$2 f id
  case $engine in
    claude)
      f=( "$HOME/.claude/projects/$(_agent_stash_key "$root")"/*.jsonl(N.om[1]) )
      (( $#f )) || return 1
      print -r -- "${${f[1]:t}%.jsonl}" ;;
    codex)
      for f in "$HOME"/.codex/sessions/**/*.jsonl(N.om); do
        id=$(head -n 1 -- "$f" | jq -r --arg r "$root" \
          'select(.payload.cwd == $r) | .payload.id // empty' 2>/dev/null)
        [[ -n $id ]] && { print -r -- "$id"; return 0 }
      done
      return 1 ;;
    agy)
      f=$HOME/.gemini/antigravity-cli/history.jsonl
      [[ -r $f ]] || return 1
      id=$(jq -r --arg r "$root" \
        'select(.workspace == $r and .conversationId) | .conversationId' "$f" 2>/dev/null | tail -n 1)
      [[ -n $id ]] || return 1
      print -r -- "$id" ;;
    *) return 1 ;;
  esac
}

# _agent_stash_copy ENGINE ROOT CONV DIR: copy what resuming CONV needs into
# the staging directory DIR. Missing transcripts are not an error here; the
# row still restores the agent, as a fresh conversation if it has to.
_agent_stash_copy() {
  local engine=$1 root=$2 conv=$3 dir=$4 src f
  case $engine in
    claude)
      src=$HOME/.claude/projects/$(_agent_stash_key "$root")
      [[ -d $src && ! -d $dir/claude/${src:t} ]] || return 0
      mkdir -p -- "$dir/claude" && cp -R -- "$src" "$dir/claude/" ;;
    codex)
      for f in "$HOME"/.codex/sessions/**/*"$conv".jsonl(N.); do
        mkdir -p -- "$dir/codex/${${f#$HOME/.codex/sessions/}:h}"
        cp -p -- "$f" "$dir/codex/${f#$HOME/.codex/sessions/}"
      done ;;
    agy)
      src=$HOME/.gemini/antigravity-cli
      mkdir -p -- "$dir/agy/conversations" "$dir/agy/brain" "$dir/agy/annotations"
      [[ -f $src/conversations/$conv.db ]] && cp -p -- "$src/conversations/$conv.db" "$dir/agy/conversations/"
      [[ -d $src/brain/$conv ]] && cp -R -- "$src/brain/$conv" "$dir/agy/brain/"
      [[ -f $src/annotations/$conv.pbtxt ]] && cp -p -- "$src/annotations/$conv.pbtxt" "$dir/agy/annotations/"
      return 0 ;;
  esac
}

agent-stash-all() {
  _agent_task_guard || return
  (( $+commands[jq] )) || { print -u2 "agent-stash-all: needs jq"; return 1 }
  local keep_homebase=0
  [[ ${1-} == --keep-homebase ]] && { keep_homebase=1; shift }
  local file=${1-} homebase
  homebase=$(_agent_homebase active 2>/dev/null) || homebase=""
  if [[ -z $file ]]; then
    local sdir=${AGENT_STASH_DIR:-$HOME/dot_files/logs}
    [[ -d $sdir ]] || sdir=$PWD
    file=$sdir/agent-stash-$(date +%Y%m%d-%H%M%S).tgz
  fi
  [[ $file == /* ]] || file=$PWD/$file
  local stage; stage=$(mktemp -d "${TMPDIR:-/tmp}/agent-stash.XXXXXX") || return 1
  chmod 700 "$stage"

  local -a labels; labels=(${(f)"$(_agent_task_labels)"})
  local -A pinned_by
  local label engine task wd conv rel remote commit key
  local -i rows=0 fresh=0
  {
    print -r -- "# $_AGENT_STASH_FORMAT"
    print -r -- "# home=$HOME"
    print -r -- "# host=${HOST:-$(hostname)}"
    print -r -- "# created=$(_task_now)"
    [[ -n $homebase ]] && print -r -- "# homebase=$homebase"
  } > "$stage/manifest.tsv"
  for label in "${labels[@]}"; do
    [[ -n $label ]] || continue
    _agent_agent_session "$label" >/dev/null || continue     # not an agent
    engine=$(_agent_agent_engine "$label") || continue
    task=${label##*.}
    wd=$(_agent_agent_wd "$label")
    [[ -n $wd ]] || { print -u2 "agent-stash-all: $label has no checkout recorded; skipped"; continue }
    conv=$(_agent_agent_conversation "$label" 2>/dev/null) || conv=""
    if [[ -z $conv ]]; then
      key="$engine $wd"
      if [[ -n ${pinned_by[$key]-} ]]; then
        print -u2 "agent-stash-all: $label shares $wd with ${pinned_by[$key]}, which got its newest $engine conversation; stashed as a fresh start"
      else
        conv=$(_agent_stash_newest "$engine" "$wd") \
          || print -u2 "agent-stash-all: no $engine conversation found for $label in $wd; stashed as a fresh start"
        [[ -n $conv ]] && pinned_by[$key]=$label
      fi
    fi
    [[ -n $conv ]] && _agent_stash_copy "$engine" "$wd" "$conv" "$stage"
    [[ -n $conv ]] || (( fresh++ ))
    rel=$wd; [[ $wd == $HOME/* ]] && rel=${wd#$HOME/}
    remote=$(git -C "$wd" remote get-url origin 2>/dev/null)
    commit=$(git -C "$wd" rev-parse HEAD 2>/dev/null)
    print -r -- "$engine"$'\t'"$task"$'\t'"$rel"$'\t'"${conv:--}"$'\t'"${remote:--}"$'\t'"${commit:--}" \
      >> "$stage/manifest.tsv"
    print -u2 "agent-stash-all: $engine $task  ${rel}  ${conv:-(fresh)}"
    (( rows++ ))
  done
  if (( ! rows )); then
    command rm -rf -- "$stage"
    print -u2 "agent-stash-all: no registered agents to stash"
    return 1
  fi
  # umask in a subshell so the archive is never readable by others, not even
  # between its creation and a chmod. COPYFILE_DISABLE keeps macOS tar from
  # adding ._ resource-fork files.
  ( umask 077 && COPYFILE_DISABLE=1 tar -czf "$file" -C "$stage" . ) \
    || { command rm -rf -- "$stage"; print -u2 "agent-stash-all: could not write $file"; return 1 }
  chmod 600 "$file"
  command rm -rf -- "$stage"
  print -u2 "agent-stash-all: $rows agents${${fresh:#0}:+ ($fresh without a conversation)} -> $file"
  print -u2 "agent-stash-all: restore with: agent-stash-pop ${(q)file}"
  if [[ -n $homebase ]]; then
    if (( keep_homebase )); then
      print -u2 "agent-stash-all: this machine stays the homebase (--keep-homebase); the pop will make another one too -- \`homebase off' on one of them"
    else
      _agent_homebase off >&2
      print -u2 "agent-stash-all: the pop turns the hygiene tasks back on where it lands"
    fi
  fi
}

agent-stash-pop() {
  _agent_task_guard || return
  local dry=0
  [[ ${1-} == (-n|--dry-run) ]] && { dry=1; shift }
  (( $# == 1 )) || { print -u2 "usage: agent-stash-pop [--dry-run] FILE"; return 64 }
  local file=$1
  [[ -r $file ]] || { print -u2 "agent-stash-pop: cannot read $file"; return 1 }
  local stage; stage=$(mktemp -d "${TMPDIR:-/tmp}/agent-stash.XXXXXX") || return 1
  chmod 700 "$stage"
  tar -xzf "$file" -C "$stage" \
    || { command rm -rf -- "$stage"; print -u2 "agent-stash-pop: $file is not a readable .tar.gz"; return 1 }
  local man=$stage/manifest.tsv
  if [[ "$(head -n 1 -- "$man" 2>/dev/null)" != "# $_AGENT_STASH_FORMAT" ]]; then
    command rm -rf -- "$stage"
    print -u2 "agent-stash-pop: $file is not an $_AGENT_STASH_FORMAT stash"
    return 1
  fi
  local src_home src_host
  local src_homebase
  src_home=$(sed -n 's/^# home=//p' "$man"); src_host=$(sed -n 's/^# host=//p' "$man")
  src_homebase=$(sed -n 's/^# homebase=//p' "$man")
  print -u2 "agent-stash-pop: stash from $src_host ($src_home)${${dry:#0}:+ -- dry run, nothing changes}"

  # Transcripts first: never overwrite, so popping onto the machine that made
  # the stash (or popping twice) changes nothing that is already there.
  local engine task rel conv remote commit wd old f dst
  local -a missing
  if (( ! dry )); then
    local agy=$HOME/.gemini/antigravity-cli
    if [[ -d $stage/agy ]]; then
      mkdir -p -- "$agy/conversations" "$agy/brain" "$agy/annotations"
      cp -Rn -- "$stage/agy/conversations/." "$agy/conversations/" 2>/dev/null
      cp -Rn -- "$stage/agy/brain/." "$agy/brain/" 2>/dev/null
      cp -Rn -- "$stage/agy/annotations/." "$agy/annotations/" 2>/dev/null
    fi
  fi
  while IFS=$'\t' read -r engine task rel conv remote commit; do
    [[ -z $engine || $engine == \#* ]] && continue
    [[ $rel == /* ]] && wd=$rel || wd=$HOME/$rel
    [[ $rel == /* ]] && old=$rel || old=$src_home/$rel
    [[ $conv == - ]] && conv=""
    if [[ ! -d $wd ]]; then
      missing+=("$wd")
      if [[ $remote != - ]]; then
        print -u2 "agent-stash-pop: $engine $task: $wd is missing -- clone it, then pop again:"
        print -u2 "    git clone ${(q)remote} ${(q)wd}${${commit:#-}:+ && git -C ${(q)wd} checkout $commit}"
      else
        print -u2 "agent-stash-pop: $engine $task: $wd is missing and had no origin remote; skipped"
      fi
      continue
    fi
    if (( dry )); then
      print -u2 "agent-stash-pop: would restore $engine $task in $wd (${conv:-fresh})"
      continue
    fi
    case $engine in
      claude)
        f=$stage/claude/$(_agent_stash_key "$old")
        dst=$HOME/.claude/projects/$(_agent_stash_key "$wd")
        [[ -d $f ]] && { mkdir -p -- "$dst" && cp -Rn -- "$f/." "$dst/" }
        ;;
      codex)
        # codex resume asks which directory to use when the session's
        # recorded cwd is not the current one; on a new machine the recorded
        # one does not exist, so the copied rollout is told the new path.
        for f in "$stage"/codex/**/*"$conv".jsonl(N.); do
          [[ -n $conv ]] || break
          dst=$HOME/.codex/sessions/${f#$stage/codex/}
          [[ -e $dst ]] && continue
          mkdir -p -- "${dst:h}"
          if [[ $old != "$wd" ]]; then
            # Literal JSON-string match; a path holding `|', `&' or `\' would
            # need escaping that no checkout here has.
            sed "s|\"cwd\":\"$old\"|\"cwd\":\"$wd\"|g" "$f" > "$dst"
          else
            cp -p -- "$f" "$dst"
          fi
        done ;;
    esac
    if [[ -n $conv ]]; then
      ( cd "$wd" && agent-adopt "$engine" --no-attach "$task" "$conv" ) 2>&1 | grep -v -e "registered agent" -e "left .* detached" -e "relaunch-at-login agent" >&2
    else
      ( cd "$wd" && AGENT_TASK_CONFIRM=no agent-run "$engine" "$task" </dev/null ) 2>&1 | grep -v -e "registered agent" -e "relaunch-at-login agent" >&2
    fi
  done < "$man"
  command rm -rf -- "$stage"
  if (( dry )); then
    [[ -n $src_homebase ]] && print -u2 "agent-stash-pop: would make this machine the homebase (the stash came from homebase $src_homebase)"
    return 0
  fi

  # The Herdr half, when a Herdr server answers here; otherwise herdr-revive
  # later finds the sessions up and only opens them.
  if (( $+commands[herdr] )) && herdr api snapshot >/dev/null 2>&1; then
    local e; for e in claude agy codex grok; do agent-herdr "$e" --all 2>/dev/null; done
  else
    print -u2 "agent-stash-pop: no Herdr server here; start \`herdr', then herdr-revive to open the tabs"
  fi
  (( $#missing )) && print -u2 "agent-stash-pop: ${#missing} agents skipped for missing checkouts (above)"
  if [[ $src_home != "$HOME" || $src_host != "${HOST:-$(hostname)}" ]]; then
    print -u2 "agent-stash-pop: the originals still run on $src_host -- agent-rm them there, or each checkout has two agents"
  fi
  if [[ -n $src_homebase ]]; then
    print -u2 "agent-stash-pop: the stash came from homebase $src_homebase; making this machine the homebase"
    _agent_homebase on >&2 || print -u2 "agent-stash-pop: bin/homebase is missing here -- run \`homebase on' once it is"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Engine Definitions
# ---------------------------------------------------------------------------

_agent_bin() {
  local bin
  case $1 in
    claude)
      bin=${AGENT_TASK_BIN:-${CLAUDE_TASK_BIN:-}}
      [[ -z $bin && -x $HOME/.claude/local/claude ]] && bin=$HOME/.claude/local/claude ;;
    agy)    bin=${AGY_TASK_BIN:-} ;;
    grok)   bin=${GROK_TASK_BIN:-} ;;
    codex)  bin=${CODEX_TASK_BIN:-} ;;
    *) _agent_engine_check "$1"; return ;;
  esac
  [[ -n $bin ]] || bin=$1
  # Resolve to an executable path before the pane's working directory changes.
  # Respect explicit overrides; report a bad one instead of launching another CLI.
  if [[ $bin != */* ]]; then bin=${commands[$bin]-}; fi
  if [[ -n $bin && -f $bin && -x $bin ]]; then
    print -r -- "${bin:a}"
  else
    print -u2 "agent-run: no executable for $1 (check its TASK_BIN override or PATH)"
    return 1
  fi
}

_agent_resume_args() {
  case $1 in
    claude) print -r -- "--permission-mode $(_agent_mode) --continue" ;;
    # --continue, the flag. agy has no `continue' subcommand: 1.5.24 answers
    # the bare word with `unexpected argument "continue"' and exit 2, so every
    # relaunch that used it died in its pane (2026-12-04). agent-repair rewrites
    # definitions stored with the old form.
    agy)    print -r -- "--continue" ;;
    grok)   print -r -- "--continue" ;;
    codex)  print -r -- "resume --last" ;;
  esac
}

_agent_start_args() {
  case $1 in
    claude) print -r -- "--permission-mode $(_agent_mode)" ;;
    agy)
      if [[ -n $AGY_START_ARGS ]]; then
        print -r -- "$AGY_START_ARGS"
      else
        print -r -- ""
      fi
      ;;
    grok)   print -r -- "" ;;
    codex)
      if [[ -n $CODEX_START_ARGS ]]; then
        print -r -- "$CODEX_START_ARGS"
      else
        print -r -- ""
      fi
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Engine Wrappers
# ---------------------------------------------------------------------------

# agy wrappers
agy-run() {
  local -x AGY_START_ARGS=""
  if (( ${+aliases[agy-auto]} )); then
    echo $'\e[1;37;41m agy-auto alias detected, running with agy-auto... \e[0m'
    local val="$aliases[agy-auto]"
    local args="${val#* }"
    [[ "$args" == "$val" ]] && args=""
    AGY_START_ARGS="$args"
  fi
  agent-run agy "$@"
}
agy-status()   { agent-status agy "$@" }
agy-relaunch() { agent-relaunch agy "$@" }
agy-unattended() { agent-unattended agy "$@" }
agy-herdr()    { agent-herdr agy "$@" }
agy-rm()       { agent-rm agy "$@" }
agy-adopt()         { agent-adopt agy "$@" }
agy-conversations() { agent-conversations agy "$@" }
agy-help()     { agent-help agy "$@" }

# codex wrappers
codex-run() {
  local -x CODEX_START_ARGS=""
  if (( ${+aliases[codex-auto]} )); then
    echo $'\e[1;37;41m codex-auto alias detected, running with codex-auto... \e[0m'
    local val="$aliases[codex-auto]"
    local args="${val#* }"
    [[ "$args" == "$val" ]] && args=""
    CODEX_START_ARGS="$args"
  fi
  agent-run codex "$@"
}
codex-status()   { agent-status codex "$@" }
codex-relaunch() { agent-relaunch codex "$@" }
codex-unattended() { agent-unattended codex "$@" }
codex-herdr()    { agent-herdr codex "$@" }
codex-rm()       { agent-rm codex "$@" }
codex-adopt()         { agent-adopt codex "$@" }
codex-conversations() { agent-conversations codex "$@" }
codex-help()     { agent-help codex "$@" }

# claude wrappers (backwards compatibility)
claude-run()      { agent-run claude "$@" }
claude-status()   { agent-status claude "$@" }
claude-relaunch() { agent-relaunch claude "$@" }
claude-unattended() { agent-unattended claude "$@" }
claude-herdr()    { agent-herdr claude "$@" }
claude-rm()       { agent-rm claude "$@" }
claude-adopt()         { agent-adopt claude "$@" }
claude-conversations() { agent-conversations claude "$@" }
claude-help()     { agent-help claude "$@" }

agent-help() {
  local engine=${1:-agent}
  [[ $engine == agent ]] || _agent_engine_check "$engine" || return
  local script_path=${${(%):-%x}:-$HOME/dot_files/.agent-tasks.zsh}

  perl -e '
    $e = shift;
    $color = -t STDOUT && !$ENV{NO_COLOR};
    while (<>) {
      last if !/^#/;
      next if /^# -\*-/;
      s/^# ?//;
      # The all/any forms span engines, so a per-engine help (claude-help)
      # has no $e- spelling of them: drop each, with its indented lines.
      if ($e ne "agent") {
        if (/^agent-(status|rm) (all|any)\b|^agent-(prune|repair|assign-ids)\b|^task-(hibernate|revive)\b/) { $skip = 1; next }
        if ($skip && /^\s/) { next }
        $skip = 0;
        s/agent-(run|status|relaunch|unattended|herdr|adopt|conversations|rm|help)/$e-$1/g;
        s/ ENGINE\b//g;
        s/ \[ENGINE\]//g;
      }
      if ($color) {
        s/(\[.*?\])/\033[33m$1\033[0m/g;
        s/\b([A-Z_]{2,})\b/\033[32m$1\033[0m/g;
        s/^($e-[a-z]+)/\033[1;36m$1\033[0m/;
      }
      print;
    }
  ' "$engine" "$script_path"
  local e start knob
  local -a engines; engines=("$engine")
  [[ $engine == agent ]] && engines=(claude agy codex grok)
  for e in "${engines[@]}"; do
    start=$(_agent_start_args "$e")
    knob=${(U)e}_TASK_BIN
    [[ $e == claude ]] && knob="AGENT_TASK_BIN (CLAUDE_TASK_BIN fallback)"
    print -r -- "$e: start: $e${start:+ $start} [PROMPT ...]"
    print -r -- "  resume: $e $(_agent_resume_args "$e")"
    print -r -- "  executable override: $knob"
    [[ $e == claude ]] && print -r -- "  permission mode: AGENT_TASK_MODE (CLAUDE_TASK_MODE fallback, default auto)"
  done
  return 0
}

# ---------------------------------------------------------------------------
# Old names (until every machine has had its live state migrated)
# ---------------------------------------------------------------------------
# job-rename, job-hibernate and job-revive were these commands' names until
# 2026-12-06; each runs its successor and adds nothing (see "Old names" at the
# end of .tasks.zsh). The two private helpers are called by name from outside
# this file (tests/prob/format2-smoke.sh), so they keep their old names too.
job-rename()          { task-rename "$@" }
job-hibernate()       { task-hibernate "$@" }
job-revive()          { task-revive "$@" }
_agent_job_id_mint()  { _agent_task_id_mint "$@" }
_job_rename_resolve() { _task_rename_resolve "$@" }
