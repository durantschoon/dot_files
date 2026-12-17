# -*- mode: sh; -*-
#
# .tasks.zsh -- one convention for long-running local work, three runners.
#
#   runner    lifetime                          reach for it when
#   tmux      an interactive session            you want to watch or poke at it
#   launchd   survives logout, macOS restarts   it should just keep running
#   Docker    isolated env, restart policies    it needs a pinned environment
#
# A task is a named unit of work inside the current git repo, run by one of
# three runners. The same NAME yields the same runner name and the same log
# files whichever runner is used, so `task-promote NAME` can move a task (say
# tmux -> Docker) with nothing renamed and no logs relocated. (Until 2026-12-06
# a task was called a "job" and its name a "task"; the old command names still
# work -- see "Old names" at the end of this file.)
#
#   repo slug       basename of the git toplevel, lowercased, [^a-z0-9] -> "-"
#   name            [A-Za-z0-9_-]+, default "main"
#   runner name     <repo>-<name>   tmux session / Docker container
#                   <repo>          for the default name "main"
#   launchd label   local.task.<repo>.<name>  -> ~/Library/LaunchAgents/<label>.plist
#                   (labels from before the rename, local.job.*, are still read)
#   logs            ./logs/<name>.<YYYYmmdd-HHMMSS>.log  (+ <name>.latest.log symlink)
#                   written by bin/task-tee, which every runner wraps around CMD
#   record          ./logs/<name>.task   append-only key=value, latest key wins
#                   one block per start; what task-promote re-runs (see below);
#                   an existing ./logs/<name>.job is kept and appended to instead
#   notes           ./logs/<name>.notes.md   YOURS; nothing else ever writes it
#   recap           ./logs/<name>.recap.md   the latest session recap, replaced
#
# Verbs are the same across runners (prefixes tmux- / launchd- / docker-):
#
#   run NAME [--restart no|on-failure|always] [--image IMG] [--] CMD...
#                        start CMD as NAME, logging to ./logs/
#   ls                   this repo's tasks on that runner
#   status [NAME]        running? since when? last exit?
#   logs [NAME] [-n N]   tail the latest log (same file whatever the runner)
#   stop [NAME]          stop it, keep its definition
#   start [NAME]         start a stopped definition again (launchd, Docker)
#   rm [NAME|--all]      stop it and remove the definition
#
# plus tmux-new / tmux-go (alias tmux-take) for plain interactive sessions, tmux-pick /
# tmux-dash to choose one interactively (live: ctrl-l or `r' refreshes, and a
# TASK_PICK_POLL timer refreshes by itself), docker-clean for exited containers,
# and task-* for the runner-independent pieces:
#
#   task-record [NAME]   the latest value of every key in ./logs/<name>.task
#   task-recap [NAME] [--writer WHO]
#                        replace ./logs/<name>.recap.md with the recap on stdin
#   task-note [NAME]     open ./logs/<name>.notes.md in $VISUAL/$EDITOR
#   task-note-context [NAME]
#                        the generated context block: state, stage, recap, notes
#   herdr-notes-sync [-q]
#                        push each Herdr workspace's notes headline into its
#                        sidebar row (task-note does this for you on save)
#   task-promote NAME [--to tmux|launchd|docker] [--image IMG]
#                        [--restart POLICY] [--now]
#                        stop NAME where it is and start the SAME command
#                        under another runner, same name, same logs
#
# tmux sessions form ONE namespace across machines: see "Hosts" below.
#
# <TAB> after any verb completes this repo's task names (never the <repo>-
# session names `tmux ls' shows): see "Completion" at the end.
#
# Sourced from ~/.aliases. Needs zsh; launchd-* need macOS.

# ---------------------------------------------------------------------------
# Where this file is, and how a child shell gets a shell's settings
# ---------------------------------------------------------------------------
# tmux-pick's list is rebuilt by fzf, and fzf rebuilds it by running a SHELL
# COMMAND in a fresh, non-interactive shell -- one that has never sourced this
# file and cannot be handed a zsh function.  So the reload command re-sources
# this file, which means this file has to know where it is: `%x' is the name of
# the file whose source is being executed, read here, once, while that is still
# true (inside a function it would name the function's file, and after sourcing
# it is gone).  `:A' resolves the ~/.aliases -> ~/dot_files symlink chain, so
# the path still works from a shell started anywhere.
typeset -g _TASK_ZSH_FILE=${${(%):-%x}:A}
# The checkout this code runs from, for every lookup of a helper beside it
# (bin/task-tee, bin/agent-login-check, ...). ZEFR_HOME wins when it names a
# checkout that has a bin/; otherwise the directory of this file, which is what
# the lookups used before ZEFR_HOME existed, so nothing changes while it is
# unset or wrong. (A bare $ZEFR_HOME would leave every login agent down.)
typeset -g _ZEFR_HOME=${_TASK_ZSH_FILE:h}
[[ -n ${ZEFR_HOME-} && -d $ZEFR_HOME/bin ]] && _ZEFR_HOME=${ZEFR_HOME:A}
# The zsh to re-source it with.  fzf runs its commands through `$SHELL -c',
# which is not necessarily zsh (the smoke suite pins /bin/sh), so the reload
# command names its interpreter instead of assuming one.
typeset -g _TASK_ZSH_BIN=${commands[zsh]:-zsh}
#
# What that child cannot inherit is an ARRAY: only the environment crosses an
# exec, and the environment holds scalars.  TASK_HOST and TASK_CONTAINER_CLI are
# scalars and travel as themselves; TASK_HOSTS does not, so tmux-pick exports
# TASK_HOSTS_EXPORT -- the same names, space separated -- for the duration of
# the call, and the host block further down fills an unset TASK_HOSTS from it.
# Set-but-empty ("no other hosts") and unset ("nobody said") are different
# answers, so `${+...}' decides which, never emptiness.

# ---------------------------------------------------------------------------
# Old variable names (2026-12-06: "job" became "task" or "session")
# ---------------------------------------------------------------------------
# Every variable these files read was renamed from JOB_* (and AGENT_JOB_*,
# CLAUDE_JOB_*, ...) to TASK_* (AGENT_TASK_*, CLAUDE_TASK_*, ...). Callers
# outside this repo still set the old names: a machine's own shell setup, a
# stored relaunch command or plist, a tmux session created before the rename
# (TASK_NAME and TASK_REPO arrive there as JOB_TASK and JOB_REPO), a script
# that says `AGENT_JOB_CONFIRM=no agent-rm ...'. So the old name is read as a
# fallback, and the NEW name always wins when both are set.
#
# This function is the one place that knows the pairs, so the stage that
# retires the old names deletes it and its callers. Three forms:
#
#   _task_env_compat              at source time: every knob that is set
#                                 once per shell (TASK_HOSTS, TASK_HOST, ...)
#                                 and is unset under its new name is copied
#                                 from its old one, arrays as arrays, exported
#                                 when the old one was.
#   _task_env_compat NAME         REPLY = $NAME, else the first old name that
#                                 is set; status 1 when none is. For the
#                                 variables that are given per call
#                                 (`AGENT_JOB_CONFIRM=no agent-rm ...'), which
#                                 a copy at source time would miss.
#   _task_env_compat --names NAME reply = (NAME OLD...), for the places that
#                                 look a variable up somewhere else (a tmux
#                                 session's environment) or clear it there.
_task_env_compat() {
  # NEW -> its old names, the first set one winning.
  local -A per_call=(
    TASK_NAME           'JOB_TASK'
    TASK_REPO           'JOB_REPO'
    TASK_CONFIRM        'JOB_CONFIRM'
    AGENT_TASK_CONFIRM  'AGENT_JOB_CONFIRM CLAUDE_TASK_CONFIRM CLAUDE_JOB_CONFIRM'
    AGENT_TASK_MODE     'AGENT_JOB_MODE CLAUDE_TASK_MODE CLAUDE_JOB_MODE'
    TASK_CONTAINER_SELF 'JOB_CONTAINER_SELF'
    TASK_HOSTS_EXPORT   'JOB_HOSTS_EXPORT'
    TASK_HIB_DOTFILES   'JOB_HIB_DOTFILES'
    TASK_AGENT_ENGINE   'JOB_AGENT_ENGINE'
    TASK_RUNNER         'JOB_RUNNER'
    TASK_AUTOSAVE       'JOB_AUTOSAVE'
    TASK_REVIVE_WAIT    'JOB_REVIVE_WAIT'
    TASK_REVIVE_SETTLE  'JOB_REVIVE_SETTLE'
  )
  local -A at_source=(
    TASK_HOSTS          JOB_HOSTS
    TASK_HOST           JOB_HOST
    TASK_PICK_POLL      JOB_PICK_POLL
    TASK_CONTAINER_CLI  JOB_CONTAINER_CLI
    TASK_DOCKER_IMAGE   JOB_DOCKER_IMAGE
    TASK_DOCKER_ARGS    JOB_DOCKER_ARGS
    TASK_LAUNCHD_PREFIX JOB_LAUNCHD_PREFIX
    TASK_LAUNCHD_SLUG   JOB_LAUNCHD_SLUG
    AGENT_TASK_BIN      AGENT_JOB_BIN
    CLAUDE_TASK_BIN     CLAUDE_JOB_BIN
    AGY_TASK_BIN        AGY_JOB_BIN
    CODEX_TASK_BIN      CODEX_JOB_BIN
    GROK_TASK_BIN       GROK_JOB_BIN
  )
  local new old
  if [[ ${1-} == --names ]]; then
    typeset -ga reply; reply=("$2" ${=per_call[$2]-} ${=at_source[$2]-})
    return 0
  fi
  if (( $# )); then
    typeset -g REPLY=""
    for new in "$1" ${=per_call[$1]-} ${=at_source[$1]-}; do
      (( ${(P)+new} )) && { REPLY=${(P)new}; return 0 }
    done
    return 1
  fi
  for new old in "${(@kv)at_source}"; do
    (( ${(P)+new} )) && continue
    (( ${(P)+old} )) || continue
    if [[ ${(Pt)old} == array* ]]; then
      typeset -ga "$new"; set -A "$new" "${(@P)old}"
    else
      typeset -g "$new=${(P)old}"
    fi
    [[ ${(Pt)old} == *export* ]] && export "$new"
  done
  return 0
}
_task_env_compat

# ---------------------------------------------------------------------------
# Shared: names, roots, logs
# ---------------------------------------------------------------------------

# Repo root: the git toplevel, else $PWD so the helpers still work in a scratch dir.
task-root() { git rev-parse --show-toplevel 2>/dev/null || pwd; }

# Slug of a directory path: basename, lowercased, [^a-z0-9] -> "-".
_task_slugify() {
  local slug=${1:t:l}
  slug=${slug//[^a-z0-9]/-}
  while [[ $slug == *--* ]]; do slug=${slug//--/-}; done
  print -r -- "${${slug#-}%-}"
}
# Repo slug, safe for tmux session names, Docker container names and launchd labels.
task-repo() { _task_slugify "$(task-root)"; }

# Validate and print a task name (default "main").
_task_name() {
  local task=${1:-main}
  if [[ ! $task =~ '^[A-Za-z0-9_-]+$' ]]; then
    print -u2 "task: task must match [A-Za-z0-9_-]+, got '$task'"
    return 64
  fi
  print -r -- "$task"
}

# Runner name for a task: <repo>-<task>, or the bare <repo> for the default task.
task-name() {
  local task repo
  task=$(_task_name "$1") || return
  repo=$(task-repo)
  if [[ $task == main ]]; then print -r -- "$repo"; else print -r -- "$repo-$task"; fi
}

# Every verb takes a NAME and derives the runner name from it, so typing what
# `tmux ls' shows doubles the prefix: `tmux-rm lim-LIM-claude' looks for
# session lim-lim-LIM-claude.  Called where a lookup came up empty, to say
# what was probably meant.  Silent unless NAME starts with this repo's slug.
_task_prefix_hint() {
  local repo; repo=$(task-repo)
  if [[ $1 == $repo-?* ]]; then
    print -u2 "  (a NAME has no '$repo-' prefix -- did you mean '${1#$repo-}'? <TAB> completes tasks)"
  elif [[ -n $1 && $1 == $repo ]]; then
    print -u2 "  (session '$repo' is the default task: leave NAME out, or say 'main')"
  fi
}

# Prepare the repo for tasks: create ./logs and make sure git ignores it.
# Idempotent -- only appends to .gitignore when `git check-ignore` says logs/
# is not already covered (by any pattern, in any ignore file).  --no-index
# asks about the patterns alone: without it, a file tracked under logs/ (say a
# README kept on purpose) makes git answer "not ignored", and every run
# appended another logs/ line.
task-init() {
  local root; root=$(task-root)
  mkdir -p "$root/logs" || return
  git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  git -C "$root" check-ignore -q --no-index logs && return 0
  # Keep the new entry on its own line even if the file lacks a trailing newline.
  [[ -s "$root/.gitignore" && -n "$(tail -c1 "$root/.gitignore")" ]] && print >> "$root/.gitignore"
  print -r -- 'logs/' >> "$root/.gitignore"
  print -u2 "task-init: appended 'logs/' to $root/.gitignore"
}

# Path of bin/task-tee, the log writer every runner wraps around CMD (on PATH
# through ~/bin -> ~/dot_files/bin). Never bin/job-tee: that is the old name,
# kept as an `exec' of this file for plists written before 2026-12-06. When
# PATH has none -- a machine whose ~/bin still holds only the copies the last
# `make apply-guix-packages' installed, from before the rename -- the bin/task-tee beside
# this file, then ~/dot_files/bin/task-tee.
_task_tee() {
  local p; p=$(command -v task-tee) || p=$_ZEFR_HOME/bin/task-tee
  [[ -x $p ]] || p=${ZEFR_HOME:-$HOME/dot_files}/bin/task-tee
  [[ -x $p ]] || { print -u2 "task: bin/task-tee not found or not executable (expected at ~/bin/task-tee)"; return 1; }
  print -r -- "$p"
}

# Newest log file for a task, or nothing. Follows the .latest.log symlink and
# falls back to the newest timestamped file if the symlink is missing.
task-logfile() {
  local task root; task=$(_task_name "$1") || return; root=$(task-root)
  local latest="$root/logs/$task.latest.log"
  if [[ -e $latest ]]; then print -r -- "$latest"; return; fi
  local -a files; files=("$root"/logs/"$task".[0-9]*.log(N.om))
  (( $#files )) && print -r -- "$files[1]"
}

# task-logs [NAME] [-n N] [--no-follow] [-l]
# Tail the latest log for NAME (follows by default: this is for long-running
# work). -l lists every log file for the task instead, newest first.
task-logs() {
  local task=main lines=40 follow=1 list=0
  while (( $# )); do
    case $1 in
      -n) lines=$2; shift 2 ;;
      --no-follow) follow=0; shift ;;
      -l|--list) list=1; shift ;;
      -*) print -u2 "usage: task-logs [NAME] [-n N] [--no-follow] [-l]"; return 64 ;;
      *) task=$1; shift ;;
    esac
  done
  task=$(_task_name "$task") || return
  if (( list )); then
    local -a files; files=("$(task-root)"/logs/"$task".[0-9]*.log(N.om))
    (( $#files )) || { print -u2 "task-logs: no logs for task '$task'"; return 1; }
    ls -lh "${files[@]}"; return
  fi
  local file; file=$(task-logfile "$task") || return
  [[ -n $file ]] || { print -u2 "task-logs: no logs for task '$task' in $(task-root)/logs"; return 1; }
  print -u2 "==> $file"
  if (( follow )); then tail -n "$lines" -f "$file"; else tail -n "$lines" "$file"; fi
}

# ---------------------------------------------------------------------------
# The per-task record: ./logs/<name>.task (or, from before the rename, .job)
# ---------------------------------------------------------------------------
# What a runner was ASKED to do, kept next to what it produced.  task-tee's
# `== cmd' header line is a display of the argv, not a record of it: it prints
# "$*", so `sh -c 'echo "a b"; exit 0'` comes back as three words that no
# longer mean what they meant.  A promoter reading that would re-run something
# else, so the argv is recorded separately, quoted, and read back mechanically.
#
# Format: append-only `key=value' lines, one block per start, the latest value
# of a key winning.  Append-only because a record is history -- a promotion
# adds a `note=' line rather than editing the block that is no longer true.
# A block is opened by its `at=' line, which is what task-record counts.
#
#   at       ISO-8601 local time of the start
#   runner   tmux | launchd | docker
#   root     absolute repo root the runner was given
#   cmd      the argv, zsh-quoted, one line (see _task_quote_argv)
#   image    docker only: the image that was actually resolved
#   restart  docker and launchd only: the policy as the USER spells it
#   note     free text, written between blocks (task-promote's trail)
#
# The file was logs/<name>.job until 2026-12-06. One task's history is never
# split over two files: a task whose record is still logs/<name>.job keeps
# being read from and appended to there, and only a task with neither file
# starts a logs/<name>.task. When BOTH exist (a later stage merges them),
# .task is the one read and written, both are kept, and one line on stderr
# says so -- once per shell and file, from the writer (_task_record) and from
# task-record, which are called directly; the many quiet readers stay quiet.

# _task_record_path [--warn] ROOT NAME: REPLY = the record file of NAME in the
# checkout ROOT, by the rule above. Does not validate NAME; callers do. Sets
# REPLY instead of printing so that --warn's once-per-shell mark survives.
typeset -gA _TASK_RECORD_BOTH_WARNED
_task_record_path() {
  local warn=0; [[ $1 == --warn ]] && { warn=1; shift }
  local old=$1/logs/$2.job new=$1/logs/$2.task
  typeset -g REPLY=$new
  if [[ -f $new ]]; then
    if (( warn )) && [[ -f $old && -z ${_TASK_RECORD_BOTH_WARNED[$new]-} ]]; then
      _TASK_RECORD_BOTH_WARNED[$new]=1
      print -u2 "task: both $old and $new exist; reading and writing ${new:t} (a later stage merges them; neither is deleted)"
    fi
  elif [[ -f $old ]]; then
    REPLY=$old
  fi
  return 0
}

_task_record_file() {
  local task; task=$(_task_name "$1") || return
  _task_record_path "$(task-root)" "$task"; print -r -- "$REPLY"
}

# ISO-8601 local time. `date', not strftime: zsh/datetime is loaded with its
# failure swallowed above, and a missing module must not cost a record.
_task_now() { command date '+%Y-%m-%dT%H:%M:%S%z' }

# The argv as one line of zsh-quoted words.
#
# (qq) alone is not enough.  It quotes with SINGLE quotes, so an argument
# containing a newline keeps that newline literal and the one `cmd=' line
# silently becomes two -- the same class of loss this record exists to end.
# Each literal newline is therefore closed out of the quotes and spliced back
# in as $'\n', which `(z)' still reads as one word and `(Q)' still unquotes to
# the same bytes.  Measured in stage 07 (question 1): lossless for a newline,
# a tab, a backslash, an embedded single quote and the empty string.
_task_quote_argv() {
  local -a words; words=("$@")
  local line=${(j: :)${(qq)words}}
  # The replacement is the seven characters  ' $ ' \ n ' '  -- close the single
  # quote (qq) opened, splice in $'\n', reopen it. Built from a variable
  # holding the quote character rather than written inline: the backslash
  # rules differ inside and outside double quotes, and getting that wrong
  # silently emits literal backslashes instead of an escape (measured).
  local sq=\'
  local esc=$sq'$'$sq'\n'$sq$sq
  line=${line//$'\n'/$esc}
  print -r -- "$line"
}

# _task_record NAME key=value... -- append lines to the task's record.
# The single writer: every runner that starts a task goes through it, so the
# format has exactly one place that can drift.
_task_record() {
  local task; task=$(_task_name "$1") || return; shift
  local root file kv; root=$(task-root); _task_record_path --warn "$root" "$task"; file=$REPLY
  mkdir -p -- "$root/logs" || return
  for kv in "$@"; do
    [[ $kv == [A-Za-z]*=* ]] || { print -u2 "_task_record: not a key=value: '$kv'"; return 64; }
    print -r -- "$kv" >> "$file" || return
  done
}

# _task_record_get NAME KEY -- the LAST value of KEY on stdout, or failure.
# Found-but-empty and absent are different answers, so awk reports which
# through its exit status rather than through an empty string.
_task_record_get() {
  local file out; file=$(_task_record_file "$1") || return
  [[ -f $file ]] || return 1
  out=$(command awk -v k="$2" '
      index($0, k "=") == 1 { v = substr($0, length(k) + 2); found = 1 }
      END { if (!found) exit 1; print v }' "$file") || return 1
  print -r -- "$out"
}

# _task_record_cmd NAME -- the recorded argv in `reply', as it was given.
# No eval anywhere: (z) splits the line into words the way the shell would,
# (Q) strips one level of quoting from each. The @ matters -- without it an
# empty argument would be dropped instead of round-tripping.
_task_record_cmd() {
  local line; line=$(_task_record_get "$1" cmd) || return 1
  [[ -n $line ]] || return 1
  typeset -ga reply; reply=("${(Q@)${(z)line}}")
  (( $#reply ))
}

# task-record [NAME]: the latest value of every key, in the order the keys were
# first seen, plus how many starts the file has recorded.
task-record() {
  local task file; task=$(_task_name "$1") || return
  _task_record_path --warn "$(task-root)" "$task"; file=$REPLY
  [[ -f $file ]] || {
    print -u2 "task-record: no record for task '$task' -- expected $file (written by the first tmux-run/launchd-run/docker-run of the task)"
    return 1
  }
  command awk '
    { eq = index($0, "="); if (eq < 2) next
      k = substr($0, 1, eq - 1)
      if (!(k in seen)) { seen[k] = 1; order[++n] = k }
      val[k] = substr($0, eq + 1)
      if (k == "at") blocks++ }
    END { for (i = 1; i <= n; i++) printf "%s=%s\n", order[i], val[order[i]]
          printf "blocks=%d\n", blocks + 0 }' "$file"
}

# Parse "NAME [--restart ...] [--image IMG] [--on HOST] [--] CMD..." into
# _task_run_task / _task_run_restart / _task_run_image / _task_run_on /
# _task_run_cmd (zsh functions cannot return arrays). The first argument not
# starting with "--" begins the command; use "--" if the command itself does.
#
# _task_run_image stays EMPTY unless --image said otherwise: the default image
# depends on which container CLI was resolved, which is not known until the
# guard has run, so docker-run decides it (see _docker_image).
_task_parse_run() {
  local caller=$1; shift
  local usage="usage: $caller NAME [--restart no|on-failure|always] [--image IMG] [--on HOST] [--] CMD..."
  typeset -g _task_run_task _task_run_restart=on-failure _task_run_image="" _task_run_on=""
  typeset -ga _task_run_cmd; _task_run_cmd=()
  [[ $# -gt 0 && $1 != -* ]] || { print -u2 "$usage"; return 64; }
  _task_run_task=$(_task_name "$1") || return; shift
  while (( $# )); do
    case $1 in
      --restart) _task_run_restart=$2; shift 2 ;;
      --image)   _task_run_image=$2; shift 2 ;;
      --on)      _task_run_on=$2; shift 2 ;;
      --)        shift; _task_run_cmd=("$@"); break ;;
      --*)       print -u2 "$caller: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
      *)         _task_run_cmd=("$@"); break ;;
    esac
  done
  case $_task_run_restart in
    no|on-failure|always) ;;
    *) print -u2 "$caller: --restart must be no, on-failure or always"; return 64 ;;
  esac
  (( $#_task_run_cmd )) || { print -u2 "$caller: no command given"; print -u2 "$usage"; return 64; }
}

# Everything this repo has on every runner.  Only tmux is surveyed across
# hosts; the other two headers say "this machine" so the output cannot be read
# as a claim about the whole tailnet.
task-ls() {
  _task_hosts
  print -P "%B# tmux%b  (hosts: ${(j:, :)reply})"; tmux-ls
  print -P "\n%B# launchd (this machine)%b"; launchd-ls
  print -P "\n%B# docker (this machine)%b";  docker-ls
}

# Where does NAME currently live? One line per runner.
task-status() {
  local task; task=$(_task_name "$1") || return
  tmux-status "$task"; launchd-status "$task"; docker-status "$task"
  return 0
}

# ---------------------------------------------------------------------------
# Notes and recaps: what a session is DOING, kept beside its logs
# ---------------------------------------------------------------------------
# tmux-dash says a session's name and its age. It has never said what the
# session is doing or waiting on, so seven live sessions were reconstructed by
# attaching to each of them in turn (measured 2026-09-20). Three sources of
# that answer already existed and none of them reached the picker: the stage
# prompt behind a `stage-NN' task, the session recap a /recap skill prints into
# the conversation and then loses, and the user's own running notes, which
# lived nowhere at all.
#
# Two files per task, beside that task's logs, on the host that runs it:
#
#   logs/<task>.notes.md   THE USER'S. `task-note' creates it on first edit
#                          with a two-line hint and nothing else; no function
#                          here, and no skill, ever writes it again.
#   logs/<task>.recap.md   the latest recap, written by `task-recap' and by the
#                          recap skills. Latest write wins: the file is
#                          REPLACED, never appended to, because a recap is a
#                          snapshot and a pile of stale snapshots is not one.
#
# The recap FORMAT CONTRACT, so that a picker on one machine can read a recap
# a skill wrote on another:
#
#   line 1    # recap <ISO-8601 local time> <writer>
#             writer is `claude', `gemini', or free text naming who wrote it
#   line 2+   the recap body, exactly as the skill produced it
#
# and the STATUS CONTRACT, which is what a picker shows in the row itself:
# the first non-empty notes line beginning `#' (a heading) or `> ' (a status)
# is that session's one-line status, shown with a `> ' MARKER; with no such line, the recap body's `Current Subtask' value is used
# instead, without one. A leading `> ' in a row therefore means exactly "a
# human wrote this", and its absence "this was derived from the recap".

# Epoch seconds of an ISO-8601 local stamp as _task_now writes it, or nothing.
# `strftime -r' is strptime(3), and %z is not in POSIX strptime -- it works on
# this Mac and on glibc, but a libc without it must not cost the whole recap
# header, so the zone is dropped and the age is off by the offset instead.
# When even that fails the caller prints the stamp itself, unconverted.
_task_stamp_epoch() {
  local s=$1 e
  zmodload zsh/datetime 2>/dev/null || return 1
  strftime -r -s e '%Y-%m-%dT%H:%M:%S%z' "$s" 2>/dev/null && { print -r -- "$e"; return 0 }
  strftime -r -s e '%Y-%m-%dT%H:%M:%S' "${s%[-+]*}" 2>/dev/null && { print -r -- "$e"; return 0 }
  return 1
}

# task-recap [NAME] [--writer WHO]: replace logs/<task>.recap.md with the
# recap body on stdin, and print the path.
#
# NAME defaults to $TASK_NAME -- which every session this file creates carries
# in its environment, see _task_tmux_env_flags -- and then to `main', so a skill
# running INSIDE a session does not have to be told the session's own name.
#
# Local host only, on purpose: the skill that calls this runs in the session,
# and the session is already on the host whose logs/ the file belongs beside.
#
# Temp file plus rename, because the reader is a picker preview that can fire
# at any moment: it sees the whole previous recap or the whole new one, never
# half of either.
task-recap() {
  local usage="usage: task-recap [NAME] [--writer WHO]   (the recap body is read from stdin)"
  local task="" writer=claude
  while (( $# )); do
    case $1 in
      --writer) writer=$2; shift 2 ;;
      --)       shift ;;
      -*)       print -u2 "task-recap: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
      *)        task=$1; shift ;;
    esac
  done
  [[ -n $writer ]] || { print -u2 "task-recap: --writer wants a name"; print -u2 "$usage"; return 64 }
  [[ -n $task ]] || { _task_env_compat TASK_NAME; task=$REPLY }
  task=$(_task_name "${task:-main}") || return
  local root file tmp; root=$(task-root); file=$root/logs/$task.recap.md
  mkdir -p -- "$root/logs" || return
  tmp=$file.$$.tmp
  { print -r -- "# recap $(_task_now) $writer"; command cat } > "$tmp" \
    || { command rm -f -- "$tmp"; return 1 }
  command mv -f -- "$tmp" "$file" || { command rm -f -- "$tmp"; return 1 }
  print -r -- "$file"
}

# What a brand-new notes file says. Two hint lines and one empty `> ' status
# line, ready to be filled in -- deliberately EMPTY rather than a worked
# example, because a template that shipped a live status would have every
# freshly created note claim something on the user's dashboard that its owner
# had not written. The worked example lives inside the hint, where it is inert.
_task_notes_template() {
  local task=$1
  print -r -- "# "
}

# task-note [NAME]: open the task's notes in $VISUAL, else $EDITOR, else
# `emacsclient -t' (or mg where emacsclient is missing), creating the file
# with its hint the first time. Returns the EDITOR's status,
# so a picker that ran this knows whether to believe the file changed.
#
# The variable is split into words, so an EDITOR of `emacsclient -t' works as
# written rather than being looked up as one impossible file name.
task-note() {
  local task; task=$(_task_name "$1") || return
  local root file; root=$(task-root); file=$root/logs/$task.notes.md
  mkdir -p -- "$root/logs" || return
  [[ -e $file ]] || _task_notes_template "$task" > "$file" || return
  local default_ed="mg"
  if command -v emacsclient >/dev/null 2>&1; then
    default_ed="emacsclient -t"
  fi
  local -a ed; ed=(${(z)${VISUAL:-${EDITOR:-$default_ed}}})
  (( $#ed )) || ed=(${(z)default_ed})
  # emacsclient -t needs a pty of its own when called from the picker, so it
  # runs under script(1).  The two scripts disagree on the syntax:
  #   BSD/macOS:  script -q /dev/null CMD ARGS...   (the command is argv)
  #   util-linux: script -q -e -c 'CMD ARGS' /dev/null   (one string; -e passes
  #               the child's exit status through)
  # util-linux rejects the BSD form with "unexpected number of arguments", so
  # the file name has to ride inside the -c string there.
  local -a run tail; run=("${ed[@]}"); tail=("$file")
  if [[ ${ed[1]:t} == emacsclient ]]; then
    if script --version 2>/dev/null | command grep -q util-linux; then
      run=(script -q -e -c "${(j: :)${(@q)ed}} ${(q)file}" /dev/null); tail=()
    else
      run=(script -q /dev/null "${ed[@]}")
    fi
  fi
  # The picker calls this with stdin/stdout on its own pipes, so the editor is
  # pointed at the terminal -- when there is one.  With no controlling
  # terminal (a script, a test, a task) /dev/tty cannot even be opened, and
  # redirecting to it failed before the editor ran; then the editor gets the
  # stdin/stdout it was given.
  local rc
  if { : </dev/tty } 2>/dev/null; then
    "${run[@]}" "${tail[@]}" </dev/tty >/dev/tty; rc=$?
  else
    "${run[@]}" "${tail[@]}"; rc=$?
  fi
  (( rc == 0 )) || {
    print -u2 -r -- "task-note: editor '${ed[*]}' failed. (sleeping 3s to show this error)"
    sleep 3
    return 1
  }
  # The sidebar follows the file: see "Herdr" below. Backgrounded and
  # disowned so the picker that called this is not held up by the socket.
  (( $+commands[herdr] )) && { herdr-notes-sync -q >/dev/null 2>&1 &! }
  return 0
}

# ---------------------------------------------------------------------------
# Herdr: the notes headline in the sidebar
# ---------------------------------------------------------------------------
# Herdr's sidebar lists one workspace per repo and, like the old tmux-dash,
# says only its name. Herdr has no notes of its own, but a workspace accepts
# custom metadata tokens (`herdr workspace report-metadata --token NAME=VALUE`)
# and `[ui.sidebar.spaces] rows` in its config.toml renders any token as a row
# (`$note`). So the headline of the notes file goes in as the token `note',
# under the source `jobs-notes' (a source is Herdr's way of keeping one
# writer's tokens apart from another's).
#
# Which repo a workspace IS: the git toplevel of its panes' cwds, read from
# `herdr api snapshot', not its label -- a label is renamed freely and need not
# be a repo name at all. The first pane that sits inside a repo decides.
#
# Which notes file: logs/*.notes.md newest-first by mtime, and the first one
# with a non-empty headline wins, so a repo with several tasks shows the note
# most recently written and a fresh template (`# ' and nothing after it) does
# not mask a real headline under it. The headline is the first non-empty `#'
# heading or `> ' status line, the same rule the picker's _TASK_STATUS_SH
# applies to a row.
#
# Tokens live in the Herdr server: they outlive this shell but not `herdr
# server stop', so a restarted server shows nothing until the next sync. A
# workspace whose repo has no headline gets its token CLEARED, so a deleted or
# emptied note leaves no ghost in the sidebar.
#
#   herdr-notes-sync [-q]    push every workspace's headline; -q says nothing
#
# task-note runs it after the editor returns, in the background and quietly, so
# saving a note updates the sidebar and a Mac without Herdr notices nothing.
typeset -g _HERDR_NOTES_SOURCE=jobs-notes

# The first `#' heading or `> ' status line of a notes file, stripped of its
# marker; nothing when the file is unreadable or has neither. Same sed as
# _TASK_STATUS_SH, kept in step by hand: that one is POSIX sh text shipped to
# other hosts, this one runs here.
_task_notes_headline() {
  [[ -r $1 ]] || return 1
  sed -E -n 's/^(#+|>)[[:space:]]*//p' "$1" | sed -E -n '/./{s/[[:space:]]+$//;p;q;}'
}

herdr-notes-sync() {
  local quiet=0
  case $1 in
    -q|--quiet) quiet=1 ;;
    "") ;;
    *) print -u2 "usage: herdr-notes-sync [-q]"; return 64 ;;
  esac
  (( $+commands[herdr] )) || rehash
  (( $+commands[herdr] )) || { (( quiet )) || print -u2 "herdr-notes-sync: no herdr on PATH"; return 1 }
  (( $+commands[jq] ))    || { (( quiet )) || print -u2 "herdr-notes-sync: needs jq"; return 1 }
  local snap
  snap=$(herdr api snapshot 2>/dev/null) \
    || { (( quiet )) || print -u2 "herdr-notes-sync: no Herdr server answered (is it running?)"; return 1 }

  # workspace -> git toplevel, from the first pane whose cwd is in a repo.
  local -A roots
  local ws cwd root
  while IFS=$'\t' read -r ws cwd; do
    [[ -n ${roots[$ws]} ]] && continue
    root=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || continue
    roots[$ws]=$root
  done < <(print -r -- "$snap" | jq -r '.result.snapshot.panes[] | [.workspace_id, .cwd] | @tsv')

  local file headline
  for ws in ${(ko)roots}; do
    headline=""
    for file in "${roots[$ws]}"/logs/*.notes.md(N.om); do
      headline=$(_task_notes_headline "$file") && [[ -n $headline ]] && break
    done
    if [[ -n $headline ]]; then
      herdr workspace report-metadata "$ws" --source "$_HERDR_NOTES_SOURCE" \
        --token note="$headline" >/dev/null || continue
      (( quiet )) || print -r -- "$ws  ${roots[$ws]:t}  $headline"
    else
      herdr workspace report-metadata "$ws" --source "$_HERDR_NOTES_SOURCE" \
        --clear-token note >/dev/null 2>&1
    fi
  done
}

# (b) of the context block: the per-repo override, else this repo's own
# stage-prompt convention.
#
# `.tasks/note-context' (`.jobs/note-context' before 2026-12-06, still run) is
# how a repo whose unit of work is NOT a numbered stage
# says what a task is about -- an executable handed NAME as $1, whose stdout is
# this section. A repo with a goal stack prints its current sub-goal there. The
# stage-prompt reader below is only what this repo happens to need.
_task_note_stage() {
  local task=$1 root=$2
  # .tasks/note-context, else the name it had before 2026-12-06.
  local hook
  for hook in "$root/.tasks/note-context" "$root/.jobs/note-context"; do
    [[ -x $hook ]] && { "$hook" "$task"; return 0 }
  done
  [[ $task == stage-<-> ]] || return 0
  local pfile=$root/docs/stages/$task-PROMPT.md
  [[ -r $pfile ]] || return 0
  local title para
  # No `--' on any sed here: BSD sed has no end-of-options marker and takes it
  # as a FILE NAME, so `sed -n 1p -- f' prints "sed: --: No such file or
  # directory" on stderr before reading f (measured, macOS 27). Every path
  # these are given is absolute, so there is nothing for `--' to protect.
  title=$(command sed -n '/^# /{s/^# //p;q;}' "$pfile")
  # The first paragraph under the first `## Motivation' heading: leading blank
  # lines skipped, then lines until the next blank one. A prompt heading may
  # carry a suffix (`## Motivation (measured)'), so the match is a prefix.
  para=$(command awk '
    !inmot && /^## Motivation/ { inmot = 1; next }
    inmot && !started && /^[[:space:]]*$/ { next }
    inmot && started && /^[[:space:]]*$/ { exit }
    inmot { started = 1; print }' "$pfile")
  print -r -- "stage: ${title:-$task}"
  [[ -n $para ]] && print -r -- "$para"
  if [[ -r $root/docs/stages/$task-REPORT.md ]]; then print -r -- "report: present"
  else                                                print -r -- "report: absent"
  fi
}

# (c) of the context block: the recap, its header line rewritten as an age.
_task_note_recap() {
  local task=$1 root=$2 file=$root/logs/$task.recap.md
  [[ -r $file ]] || return 0
  local head rest stamp writer e
  head=$(command sed -n 1p "$file")
  if [[ $head == '# recap '* ]]; then
    rest=${head#'# recap '}
    stamp=${rest%% *}; writer=${rest#* }
    [[ $writer == $stamp ]] && writer=""
    e=$(_task_stamp_epoch "$stamp")
    if [[ -n $e ]]; then print -r -- "recap · $(_task_ago "$e") · ${writer:-unknown}"
    else                 print -r -- "recap · $stamp · ${writer:-unknown}"
    fi
    command sed -n '2,$p' "$file"
  else
    # Not in the documented format: show it anyway rather than drop it, and do
    # not pretend to know when it was written or by whom.
    print -r -- "recap · (no header line)"
    command cat -- "$file"
  fi
}

# The user's notes file as the context view shows it: verbatim, except that a
# heading or status line keeps exactly one space after its marker (`#  x' and
# `>\tx' print as `# x' and `> x') and loses trailing whitespace -- the same
# tidying the row status and the Herdr headline already do. It matters when the
# view is printed raw, which is every remote row: the preview runs there under
# `zsh -f', whose PATH has no glow. Lines inside ``` fences are left alone, so
# a shell comment in a code block keeps its spacing.
_task_notes_tidy() {
  command awk '
    /^```/ { fence = !fence; print; next }
    fence  { print; next }
    /^(#+|>)[ \t]/ {
      match($0, /^(#+|>)/); marker = substr($0, 1, RLENGTH)
      text = substr($0, RLENGTH + 1); sub(/^[ \t]+/, "", text); sub(/[ \t]+$/, "", text)
      print (text == "" ? marker : marker " " text); next
    }
    { print }
  ' "$1"
}

# task-note-context [NAME]: the GENERATED half of the context view.
#
# Regenerated on every render and stored nowhere, so the top of the view is
# always now; the bottom is the user's own file, printed verbatim. A section
# with nothing to say is left out rather than printed empty.
task-note-context() {
  {
    local task; task=$(_task_name "$1") || return
    local root repo name; root=$(task-root); repo=$(task-repo)
    name=$(task-name "$task") || return

    # (a) what, where, and which runner holds it -- the same live lookups
    #     task-status makes, plus the session's own last activity.
    print -r -- "## $repo · $task · $root"
    print -r -- "\`\`\`"
    task-status "$task" 2>/dev/null
    local act=""
    if _tmux_where "$name" 2>/dev/null; then
      act=$(_task_tmux "$reply[1]" list-sessions -F '#{session_name}|#{session_activity}' 2>/dev/null \
            | command awk -F'|' -v n="$name" '$1 == n { print $2; exit }')
    fi
    [[ -n $act ]] && print -r -- "last activity: $(_task_ago "$act")"
    print -r -- "\`\`\`"

    print                                             # (b)
    print -r -- "### Notes"
    local notes=$root/logs/$task.notes.md
    if [[ -r $notes ]]; then _task_notes_tidy "$notes"
    else print -r -- "*(none — ctrl-e to start one)*"
    fi

    local block
    block=$(_task_note_stage "$task" "$root")          # (c)
    [[ -n $block ]] && { print; print -r -- "### Stage"; print -r -- "$block" }
    block=$(_task_note_recap "$task" "$root")          # (d)
    [[ -n $block ]] && { print; print -r -- "### Recap"; print -r -- "$block" }
  } | if command -v glow >/dev/null 2>&1 && [[ -z ${NO_COLOR-} ]]; then
        if [[ -t 1 ]]; then glow -p -s dark -; else glow -s dark -; fi
      else command cat; fi

  return 0
}

# ---------------------------------------------------------------------------
# Hosts: one tmux namespace across machines
# ---------------------------------------------------------------------------
# tmux sessions are looked up on this machine ("local") and on every host in
# TASK_HOSTS -- an ssh name, or `ctr:<container>' for a container dialed with
# the container CLI (see "Container hosts" below). A host that is this machine,
# or that Tailscale reports offline (for a container: whose engine is absent or
# whose container is not running), is skipped, so the same TASK_HOSTS can be
# checked in and used from every device. Names derive from the repo directory, so the same checkout on a
# phone and on the Mac agree on them, and a name therefore identifies ONE
# session wherever it runs: tmux-go attaches to it there instead of creating a
# twin. A new session goes to --on HOST, else $TASK_HOST, else local.
#
# Only tmux is host-aware for now; launchd-* and docker-* act on this machine.
#
# An unset TASK_HOSTS is filled from TASK_HOSTS_EXPORT when that scalar is set
# (tmux-pick's reload command; see the header), else from the built-in default.
# (_task_env_compat above has already filled TASK_HOSTS from an old JOB_HOSTS.)
if (( ! ${+TASK_HOSTS} )); then
  if _task_env_compat TASK_HOSTS_EXPORT; then
    typeset -ga TASK_HOSTS=(${=REPLY})
  else
    # The homebase: the one host checked alongside `local' by default.
    # It is the Guix container, not the Mac -- that is where the work lives,
    # and from inside the container this entry is self and costs nothing.
    # The Mac's own sessions are still reachable with tmux-dash-universal.
    # Add `minius' back here to have both checked by default.
    typeset -ga TASK_HOSTS=(ctr:orb-guix)
  fi
fi
: ${TASK_HOST:=local}
typeset -g _TASK_SSH_CONNECT_TIMEOUT=3
# Connection reuse, shared by every ssh this file runs: one master per
# (local host, remote host, port, user), so `tmux-ls` followed by `tmux-go`
# costs ONE handshake instead of two or three.  Kept in its own array because
# the interactive attach wants these options but NOT BatchMode/ConnectTimeout.
#
#   %C  a hash of those four fields.  Deliberately not `%r@%h:%p': a Unix
#       socket path is capped at 104 bytes on macOS, and Termux's $HOME
#       (/data/data/com.termux/files/home) spends 32 of them before ~/.ssh.
#
# Computed once, at source time.  When ~/.ssh does not exist all three options
# are omitted: ssh does not create ControlPath's parent directory, and a
# ControlPath that cannot be opened fails the connection outright.
typeset -g  _TASK_SSH_CONTROL_PATH=""
typeset -ga _TASK_SSH_CONTROL_OPTS=()
if [[ -d $HOME/.ssh ]]; then
  _TASK_SSH_CONTROL_PATH=$HOME/.ssh/job-cm-%C
  _TASK_SSH_CONTROL_OPTS=(-o ControlMaster=auto -o ControlPath="$_TASK_SSH_CONTROL_PATH" -o ControlPersist=10m)
fi
typeset -ga _TASK_SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=$_TASK_SSH_CONNECT_TIMEOUT
                           -o LogLevel=ERROR "${_TASK_SSH_CONTROL_OPTS[@]}")
zmodload zsh/datetime 2>/dev/null

# `tailscale status` output, cached for 10s (several helpers ask per command).
#
# Without the CLI nothing can say which of TASK_HOSTS are asleep, so every one
# of them is probed over ssh and each unreachable one costs the connect
# timeout.  That is a real cost on a phone, and it used to be paid in silence:
# say so once per shell rather than swallowing a command-not-found.
_task_ts_status() {
  if ! command -v tailscale >/dev/null 2>&1; then
    if (( ! ${_task_ts_warned:-0} )); then
      typeset -g _task_ts_warned=1
      print -u2 "task: tailscale is not on PATH -- offline-host filtering is disabled;" \
                "each unreachable host in TASK_HOSTS now costs the ssh connect timeout" \
                "(${_TASK_SSH_CONNECT_TIMEOUT}s) on every lookup. (warned once per shell)"
    fi
    return 0
  fi
  if (( EPOCHSECONDS - ${_task_ts_at:-0} > 10 )); then
    typeset -g _task_ts_out=$(tailscale status 2>/dev/null) _task_ts_at=$EPOCHSECONDS
  fi
  print -r -- "$_task_ts_out"
}
# Is HOST this machine? Compares with $HOST and the Tailscale self line.
_task_is_self() {
  local h=${1:l}
  # A container host is self when we are INSIDE that container, where `local'
  # already covers its sessions. There is no way to learn one's own container
  # NAME from inside it -- $HOST is the container id -- so the name is
  # declared: compose.guix.yaml sets TASK_CONTAINER_SELF=orb-guix. Without it
  # the entry is not self, and _task_host_offline then reports it unreachable
  # (no container CLI inside the container), which skips it just as quietly.
  if _task_host_is_ctr "$h"; then
    _task_env_compat TASK_CONTAINER_SELF
    [[ -n $REPLY && ${h#ctr:} == ${(L)REPLY} ]]
    return
  fi
  [[ $h == local || $h == ${(L)HOST%%.*} ]] && return 0
  [[ -n $h && $h == $(_task_ts_status | awk 'NR==1 {print tolower($2)}') ]]
}
# Does Tailscale know HOST and say it is offline?
_task_host_offline() {
  # Tailscale answers for ssh hosts; for a container the equivalent questions
  # are "is there an engine to ask" and "is the container running". Both are
  # reachability, so both mean offline -- which is what keeps a stopped
  # container, or a shell with no docker CLI at all (inside the container
  # itself), from costing an error on every lookup.
  if _task_host_is_ctr "$1"; then
    _task_ctr_ready || return 0
    _docker_running "$(_task_ctr_name "$1")" && return 1
    return 0
  fi
  _task_ts_status | awk -v h="${1:l}" 'NR > 1 && tolower($2) == h && /offline/ { f = 1 } END { exit !f }'
}
# Hosts worth asking: local first, then reachable TASK_HOSTS.
#
# The answer comes back in the zsh `reply' array, NOT on stdout, and every
# caller invokes this function directly rather than through `$( )'. That is
# what makes "warned once per shell" true: the priming call below is the only
# place _task_ts_status runs outside a subshell, and a `$(_task_hosts)' caller
# would put even that one in a subshell, so the cache and the warned-once
# guard it sets would be discarded on return -- which is exactly how the
# warning used to fire on every single lookup.
#
# The first line primes the cache -- and, with no tailscale, emits the warning
# -- in THIS shell. The checks below still reach _task_ts_status only through
# `$( )' and pipelines, so they can set neither.
_task_hosts() {
  _task_ts_status >/dev/null
  typeset -ga reply; reply=(local)
  if (( ${_TASK_HOSTS_UNIVERSAL:-0} )); then
    if command -v tailscale >/dev/null 2>&1; then
      local -a ts_hosts
      ts_hosts=(${(f)"$(_task_ts_status | awk 'NR > 1 && !/offline/ { print tolower($2) }')"})
      local h
      for h in "${ts_hosts[@]}"; do
        _task_is_self "$h" || (( ${reply[(I)$h]} )) || reply+=("$h")
      done
      # Container hosts are not Tailscale nodes, so the tailnet walk above
      # cannot see them -- and "every session on every compute platform" has
      # to include the Guix container, which is where half the work lives.
      # Taken from TASK_HOSTS, reachability-checked like any other host.
      for h in "${TASK_HOSTS[@]}"; do
        _task_host_is_ctr "$h" || continue
        _task_is_self "$h" || _task_host_offline "$h" || (( ${reply[(I)$h]} )) || reply+=("$h")
      done
    else
      local h; for h in "${TASK_HOSTS[@]}"; do _task_is_self "$h" || _task_host_offline "$h" || (( ${reply[(I)$h]} )) || reply+=("$h"); done
    fi
  else
    local h; for h in "${TASK_HOSTS[@]}"; do _task_is_self "$h" || _task_host_offline "$h" || reply+=("$h"); done
  fi
}
# ---------------------------------------------------------------------------
# Container hosts: `ctr:<container>' in TASK_HOSTS
# ---------------------------------------------------------------------------
# A TASK_HOSTS entry is normally an ssh name. The Guix container this repo runs
# under OrbStack cannot be one: it has no sshd, no tailscale, and its hostname
# is the container id, so `orb-guix' is an alias for a `docker exec' and
# nothing else. Making it the homebase therefore belongs HERE, at the one
# chokepoint every host lookup already goes through, rather than in each caller.
#
# `ctr:orb-guix' is dialed with the container CLI. Two things fall out for free:
# argv needs no remote-shell quoting (exec takes it directly, unlike ssh), and
# `docker exec' carries no ControlMaster, BatchMode or connect timeout, so none
# of the ssh option sets apply.
_task_host_is_ctr() { [[ $1 == ctr:* ]] }
_task_ctr_name()    { print -r -- "${1#ctr:}" }
# The CLI probe, silenced. Host enumeration walks every TASK_HOSTS entry on
# every lookup, and _docker_guard's "no working container engine" advice is
# right for a `docker-*' verb the user typed and wrong as a per-lookup warning.
# A host whose engine is absent is reported offline instead (_task_host_offline).
_task_ctr_ready() { _docker_guard >/dev/null 2>&1 }

# Run tmux on HOST, arguments quoted for the remote shell.
_task_tmux() {
  local host=$1; shift
  if [[ $host == local ]]; then tmux "$@"
  elif _task_host_is_ctr "$host"; then
    _task_ctr_ready || return 1
    _task_ctr exec "$(_task_ctr_name "$host")" tmux "$@"
  else ssh "${_TASK_SSH_OPTS[@]}" "$host" "tmux ${(j: :)${(qq)@}}"; fi
}
# Run a shell snippet on HOST (for things that need the remote's $HOME).
_task_sh() {
  local host=$1; shift
  if [[ $host == local ]]; then sh -c "$*"
  elif _task_host_is_ctr "$host"; then
    _task_ctr_ready || return 1
    _task_ctr exec "$(_task_ctr_name "$host")" sh -c "$*"
  else ssh "${_TASK_SSH_OPTS[@]}" "$host" "$*"; fi
}
# The same, but with a terminal: for a remote command that IS an interactive
# program -- today, the notes editor behind the picker's ctrl-e. Carries the
# attach's option set (the shared ControlPath, no BatchMode and no
# ConnectTimeout), because those two are exactly wrong for a connection a human
# is about to type into.
_task_sh_tty() {
  local host=$1; shift
  if [[ $host == local ]]; then sh -c "$*"
  elif _task_host_is_ctr "$host"; then
    _task_ctr_ready || return 1
    _task_ctr exec -it "$(_task_ctr_name "$host")" sh -c "$*"
  else ssh -t "${_TASK_SSH_CONTROL_OPTS[@]}" -o LogLevel=ERROR "$host" "$*"
  fi
}
# tmux >= 3.2: `new-session -e VAR=VALUE'. Every session this file creates
# carries TASK_NAME and TASK_REPO, so that a skill running INSIDE one (task-recap,
# the recap skills) knows which task it is without being told.
#
# Probed from `tmux -V' per host, once per shell, never assumed: this Mac has
# 3.7c, but the phone and the Guix host ship whatever their package trees ship.
# On anything older the flags are simply OMITTED and one line says so, because
# an old tmux must degrade to a session without TASK_NAME, not to no session at
# all -- measured with tmux 3.7c, `new-session' handed a flag it does not know
# prints `command new-session: unknown flag -Z', exits 1 and creates nothing,
# which is what passing -e blind would cost on a 3.1.
typeset -gi _TASK_TMUX_ENV_MAJOR=3 _TASK_TMUX_ENV_MINOR=2
typeset -gA _TASK_TMUX_ENV_OK _TASK_TMUX_ENV_WARNED
_task_tmux_env_ok() {
  local host=$1
  if [[ -z ${_TASK_TMUX_ENV_OK[$host]-} ]]; then
    local v=${${(s: :)"$(_task_tmux "$host" -V 2>/dev/null)"}[2]}
    local -a p; p=(${(s:.:)v})
    local major=${p[1]//[^0-9]/} minor=${p[2]//[^0-9]/}
    if (( ${major:-0} > _TASK_TMUX_ENV_MAJOR
          || ( ${major:-0} == _TASK_TMUX_ENV_MAJOR && ${minor:-0} >= _TASK_TMUX_ENV_MINOR ) ))
    then _TASK_TMUX_ENV_OK[$host]=1
    else _TASK_TMUX_ENV_OK[$host]=0
    fi
  fi
  (( _TASK_TMUX_ENV_OK[$host] ))
}
# reply = the -e flags for NAME on HOST, empty when tmux there is too old.
_task_tmux_env_flags() {
  local host=$1 task=$2 repo=${3:-$(task-repo)}
  typeset -ga reply; reply=()
  if ! _task_tmux_env_ok "$host"; then
    if [[ -z ${_TASK_TMUX_ENV_WARNED[$host]-} ]]; then
      _TASK_TMUX_ENV_WARNED[$host]=1
      print -u2 "task: tmux on $host is older than ${_TASK_TMUX_ENV_MAJOR}.${_TASK_TMUX_ENV_MINOR} and has no \`new-session -e', so its sessions carry no TASK_NAME/TASK_REPO -- name the task explicitly there (task-recap NAME). (warned once per host per shell)"
    fi
    return 0
  fi
  reply=(-e "TASK_NAME=$task" -e "TASK_REPO=$repo")
}
# Repo root relative to $HOME, the path assumed for the same checkout elsewhere.
# A root outside $HOME has no such relative form: `${root#$HOME/}' would leave
# the path absolute, the remote `cd "$HOME/<that>"' would fail, and the session
# would quietly start somewhere else.  Refuse instead of guessing.
_task_rel_root() {
  local root; root=$(task-root)
  if [[ $root != $HOME/* ]]; then
    print -u2 "task: repo root '$root' is not under \$HOME ($HOME), so the path of the same checkout on another host cannot be derived"
    return 1
  fi
  print -r -- "${root#$HOME/}"
}
# Does HOST hold this checkout at $HOME/REL?  Asked BEFORE anything is created:
# tmux 3.7c does not fail `new-session -c <missing dir>' (measured in stage 04,
# rc=0 with the pane in $HOME), so a missing remote root is otherwise invisible.
# The remote expands $HOME itself, so the message can name the real path.
_task_remote_root_ok() {
  local host=$1 rel=$2 rpath caller=${funcstack[2]:-task}
  rpath=$(_task_sh "$host" "printf '%s\n' \"\$HOME/$rel\"; test -d \"\$HOME/$rel\"") && return 0
  print -u2 "$caller: $host has no directory '${rpath:-\$HOME/$rel}' -- the same checkout must exist there; creating nothing"
  return 1
}
# Interactive attach on HOST, in one of two modes:
#   take (default)  -d: detaches other clients so the window fits this screen
#   ro              -r: read-only, and the other clients KEEP the session -- for
#                   glancing at a running task from a phone without kicking the
#                   desk off it or feeding it a stray keystroke
# Carries the same ControlPath as _TASK_SSH_OPTS, so the list that found the
# session and this attach share one connection.
_task_tmux_attach() {
  local host=$1 name=$2 mode=${3:-take} flag=-d
  [[ $mode == ro ]] && flag=-r
  local engine=""
  # `=name:' with the colon: tmux 3.8 answers `-t =name' (exact match, no colon)
  # for show-options with nothing, which left engine empty, so no Herdr report
  # and no `exec -a ENGINE' (found on minius 2026-12-05).
  # @agent-task-engine, else @agent-job-engine: a session created before the
  # rename, or by a stored relaunch command written before it, carries only that.
  engine=$(_task_tmux "$host" show-options -qv -t "=$name:" @agent-task-engine 2>/dev/null)
  [[ -n $engine ]] || engine=$(_task_tmux "$host" show-options -qv -t "=$name:" @agent-job-engine 2>/dev/null)
  if [[ -n $HERDR_ENV && -n $HERDR_PANE_ID && -n $engine ]] && (( $+commands[herdr] )); then
    herdr pane report-agent "$HERDR_PANE_ID" --source "agent-jobs:$engine" --agent "$engine" --state idle >/dev/null 2>&1
  fi
  if [[ $host == local ]]; then
    if [[ -n $TMUX ]]; then
      tmux switch-client -t "=$name"
    elif [[ -n $engine ]]; then
      (exec -a "$engine" tmux attach-session $flag -t "=$name")
    else
      tmux attach-session $flag -t "=$name"
    fi
  elif _task_host_is_ctr "$host"; then
    [[ -n $TMUX ]] && print -u2 "(nested tmux: press the prefix twice to reach the container's one)"
    _task_ctr_ready || return 1
    # -it, because this one IS the interactive attach.
    if [[ -z $TMUX && -n $engine ]]; then
      (exec -a "$engine" "$(_task_ctr_bin "$host")" exec -it "$(_task_ctr_name "$host")" tmux attach-session $flag -t "=$name")
    else
      _task_ctr exec -it "$(_task_ctr_name "$host")" tmux attach-session $flag -t "=$name"
    fi
  else
    [[ -n $TMUX ]] && print -u2 "(nested tmux: press the prefix twice to reach the remote one)"
    if [[ -z $TMUX && -n $engine ]]; then
      (exec -a "$engine" ssh -t "${_TASK_SSH_CONTROL_OPTS[@]}" -o LogLevel=ERROR "$host" "tmux attach-session $flag -t ${(qq):-=$name}")
    else
      ssh -t "${_TASK_SSH_CONTROL_OPTS[@]}" -o LogLevel=ERROR "$host" "tmux attach-session $flag -t ${(qq):-=$name}"
    fi
  fi
  local rc=$?
  if [[ -n $HERDR_ENV && -n $HERDR_PANE_ID && -n $engine ]] && (( $+commands[herdr] )); then
    herdr pane release-agent "$HERDR_PANE_ID" --source "agent-jobs:$engine" --agent "$engine" >/dev/null 2>&1
  fi
  return $rc
}
# The polite attach: read-only if another client already holds the session
# (it keeps it, and says how to take over), a normal take-over if it is
# detached (nobody to disturb). tmux-pick, tmux-dash and tmux-peek use this;
# tmux-go stays the explicit take-over.
_task_tmux_attach_polite() {
  local host=$1 name=$2 n
  n=$(_task_tmux "$host" display-message -p -t "=$name" '#{session_attached}' 2>/dev/null)
  if (( ${n:-0} > 0 )); then
    print -u2 "$name is attached elsewhere ($n client(s)) -- attaching READ-ONLY; that screen keeps it."
    print -u2 "(to take it over instead: tmux-take <task> from the repo, or: tmux attach -d -t $name on $host)"
    _task_tmux_attach "$host" "$name" ro
  else
    _task_tmux_attach "$host" "$name"
  fi
}
# Relative time from an epoch.
_task_ago() {
  local s=$(( EPOCHSECONDS - ${1:-0} )); (( s < 0 )) && s=0
  if (( s < 60 )); then print "${s}s ago"; elif (( s < 3600 )); then print "$(( s / 60 ))m ago"
  elif (( s < 86400 )); then print "$(( s / 3600 ))h ago"; else print "$(( s / 86400 ))d ago"; fi
}

# ---------------------------------------------------------------------------
# tmux: interactive sessions, one per repo (+ one per task), on any host
# ---------------------------------------------------------------------------

# Session rows "host|name|windows|attached|activity|path|agent" from one host,
# optionally filtered by a name regex. `agent` is the optional tmux session
# user option set by .agent-tasks.zsh (claude, agy, codex, ...): @agent-task-engine,
# else the @agent-job-engine of a session from before the rename (both are
# listed, and the seventh field is the first that is set).
_tmux_rows() {
  local host=$1 re=${2:-.}
  _task_tmux "$host" list-sessions -F '#{session_name}|#{session_windows}|#{session_attached}|#{session_activity}|#{session_path}|#{@agent-task-engine}|#{@agent-job-engine}' 2>/dev/null \
    | awk -F'|' -v h="$host" -v re="$re" -v OFS='|' '$1 ~ re { print h, $1, $2, $3, $4, $5, ($6 != "" ? $6 : $7) }'
}
# This repo's sessions (<repo> and <repo>-*) on every host, most recent first.
#
# Like _task_hosts, the rows come back in `reply' rather than on stdout: a
# `$(_tmux_repo_rows)' caller would run the _task_hosts call inside it in a
# subshell, and the warned-once guard would not stick. The host walk itself
# still runs in a `$( )' -- by then _task_ts_status has already been primed in
# the caller's shell, so there is nothing left for a subshell to lose.
# Query session rows from HOSTS, sorting by recency. When _TASK_HOSTS_UNIVERSAL
# is set (tmux-dash-universal), queries remote hosts in parallel to avoid
# accumulating sequential SSH connect timeouts across the tailnet.
_tmux_collect_rows() {
  local re=${1:-.}
  shift
  local -a hosts=("$@")
  if (( ! ${_TASK_HOSTS_UNIVERSAL:-0} )) || (( $#hosts <= 1 )); then
    reply=(${(f)"$(for h in "${hosts[@]}"; do _tmux_rows "$h" "$re"; done | sort -t'|' -k5,5nr)"})
    return
  fi
  setopt localoptions nomonitor
  local tmpdir
  tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/task-rows.XXXXXX" 2>/dev/null || mktemp -d "/tmp/task-rows.XXXXXX") || return 1
  local h i=0
  for h in "${hosts[@]}"; do
    (( i++ ))
    (
      _tmux_rows "$h" "$re" > "$tmpdir/$i" 2>/dev/null
    ) &
  done
  wait
  reply=(${(f)"$(cat "$tmpdir"/* 2>/dev/null | sort -t'|' -k5,5nr)"})
  command rm -rf "$tmpdir"
}
_tmux_repo_rows() {
  local re="^$(task-repo)(-|$)"
  _task_hosts; local -a hosts=("${reply[@]}")
  _tmux_collect_rows "$re" "${hosts[@]}"
}
# Every session on every host, most recent first. Also answers in `reply'.
_tmux_all_rows() {
  _task_hosts; local -a hosts=("${reply[@]}")
  _tmux_collect_rows "." "${hosts[@]}"
}
# ---------------------------------------------------------------------------
# One display line per row, in columns that fit what is actually in them
# ---------------------------------------------------------------------------
# The repo and session columns used to be nailed to 18 and 28 characters.
# Measured on 2026-09-20: `guix-platform-install' is 21 characters, so its row
# in tmux-dash pushed every column after it out of line, and the dashboard
# printed the slug twice per row (`guix-platform-install
# guix-platform-install-jobs'), which is 43 characters spent saying one thing.
#
# So the two columns are sized from the rows about to be DISPLAYED, and in
# --all mode the session column carries the task rather than repeating the
# slug that is already in the column beside it.
#
# Capped, never truncated. A value wider than its column overflows and makes
# that row longer; the alternative is to drop characters off a session name,
# and a name that has lost its end is not a name you can hand to tmux-go.

# The width every label aims to fit inside, and what it spends before the two
# sized columns get any: host 8, four literal spaces, the 2-column window
# count, " win  ", the 8-character attached/detached word, and 7 for the
# longest ordinary "12d ago" / "59m ago". 8 + 1 + 1 + 2 + 6 + 8 + 1 + 7 = 34.
typeset -gi _TASK_LABEL_COLS=80
typeset -gi _TASK_LABEL_FIXED=34
# The current widths. Defaults are the historical ones, so a bare _tmux_label
# call that never went through _tmux_label_widths still lines up with itself.
typeset -gi _TASK_W_REPO=18 _TASK_W_SESS=28

# The repo slug a row belongs to, from its #{session_path}.
_tmux_row_repo() { _task_slugify "${${(@s:|:)1}[6]}" }
# The task a row's session name carries: the naming contract task-name writes is
# `<repo>-<task>', or a bare `<repo>' for the default task. A session this file
# did not name keeps its whole name -- splitting it somewhere would invent a
# task that nobody chose.
_tmux_row_task() {
  local -a f; f=("${(@s:|:)1}")
  local repo; repo=$(_tmux_row_repo "$1")
  if   [[ $f[2] == $repo ]];   then print -r -- main
  elif [[ $f[2] == $repo-* ]]; then print -r -- "${f[2]#$repo-}"
  else                              print -r -- "$f[2]"
  fi
}
_tmux_row_agent() {
  local -a f; f=("${(@s:|:)1}")
  print -r -- "${f[7]-}"
}

# _tmux_label_widths [--all] ROW... -- size the columns for this row set.
# Callers run it once over the rows they are about to print, then _tmux_label
# per row; the widths are globals because printf cannot be told a width the
# caller has not measured yet.
_tmux_label_widths() {
  local all=0; [[ $1 == --all ]] && { all=1; shift }
  local r v
  integer wr=0 ws=0 budget
  for r in "$@"; do
    if (( all )); then
      v=$(_tmux_row_repo "$r"); (( ${#v} > wr )) && wr=${#v}
      v=$(_tmux_row_task "$r"); (( ${#v} > ws )) && ws=${#v}
      v=$(_tmux_row_agent "$r")
      [[ -n $v ]] && v="$(_tmux_row_task "$r") [$v]"
      (( ${#v} > ws )) && ws=${#v}
    else
      v=${${(@s:|:)r}[2]};      (( ${#v} > ws )) && ws=${#v}
    fi
  done
  budget=$(( _TASK_LABEL_COLS - _TASK_LABEL_FIXED ))
  (( all )) && (( budget-- ))            # the space that follows the repo column
  # Over budget: take from the wider of the two until it fits, so one long
  # slug cannot starve the session names next to it.
  while (( ws + (all ? wr : 0) > budget )); do
    if (( all && wr > ws )); then (( wr-- )); else (( ws-- )); fi
    (( ws < 1 )) && { ws=1; break }
  done
  typeset -gi _TASK_W_REPO=$wr _TASK_W_SESS=$ws
}

# The one-line status of each row, in `reply', one entry per row in order.
#
# Where a session lives is where its notes and its recap are: both files sit in
# the checkout the session is rooted at (#{session_path}), on the host that
# runs it. So the read goes through the same _task_sh the rest of the host layer
# uses -- and ONE call per host rather than one per row, because a dashboard of
# six remote sessions must not cost six ssh round trips on every refresh.
#
# The reader is POSIX sh, not a zsh function, for the same reason tmux-run's
# remote command is: it is the same text on both sides of the hop, and the far
# side is somebody else's machine. It reads path/task pairs as positional
# parameters and prints one line per pair, empty when there is nothing to say.
#
# `/./{p;q;}' rather than `1p': the first NON-EMPTY `#' or `> ' line wins,
# whichever comes first -- a heading and a status line are the same thing
# written two ways, and both have been used. A notes file starts life with an
# empty marker line waiting to be filled in, and with
# `1p' that empty line would beat both a real status written under it and the
# recap -- a template silencing the row it exists to describe.
#
# A status that came from the NOTES keeps its `> '; one derived from the
# recap's `Current Subtask' does not. That difference is the point of having
# both: the marker is how a row says "I wrote this" as against "the recap said
# this", and a dashboard where those two look alike cannot be read at a glance.
# The marker is put back rather than left on, because the emptiness test is
# about the TEXT -- `> ' alone is a waiting template line, not a status.
typeset -g _TASK_STATUS_SH='
while [ $# -gt 0 ]; do
  d=$1; t=$2; shift 2
  s=
  if [ -r "$d/logs/$t.notes.md" ]; then
    s=$(sed -E -n "s/^(#+|>)[[:space:]]*//p" "$d/logs/$t.notes.md" | sed -E -n "/./{s/[[:space:]]+$//;p;q;}")
    [ -n "$s" ] && s="> $s"
  fi
  if [ -z "$s" ] && [ -r "$d/logs/$t.recap.md" ]; then
    s=$(sed -n "s/.*Current Subtask:[*]*[[:space:]]*//p" "$d/logs/$t.recap.md" | sed -n "/./{p;q;}")
  fi
  printf "%s\n" "$s"
done
'
_tmux_row_statuses() {
  local -a rows; rows=("$@")
  typeset -ga reply; reply=()
  (( $#rows )) || return 0
  integer i k
  repeat $#rows; do reply+=("") done
  local -aU hosts; hosts=(${rows%%|*})
  local host out qargs
  local -a idx args lines
  for host in "${hosts[@]}"; do
    idx=(); args=()
    for (( i = 1; i <= $#rows; i++ )); do
      [[ ${rows[i]%%|*} == $host ]] || continue
      idx+=($i)
      args+=("${${(@s:|:)rows[i]}[6]}" "$(_tmux_row_task "${rows[i]}")")
    done
    (( $#args )) || continue
    # Quoted OUTSIDE the double-quoted command string: inside one, zsh joins
    # the array into a single word before (qq) sees it, so every path/task
    # pair would reach the far end as ONE argument -- the same trap tmux-run
    # documents, found here as an sh loop whose `shift 2' never emptied $@.
    qargs=${(j: :)${(qq)args}}
    out=$(_task_sh "$host" "sh -c ${(qq)_TASK_STATUS_SH} taskstatus $qargs" 2>/dev/null)
    lines=("${(@f)out}")
    for (( k = 1; k <= $#idx; k++ )); do reply[$idx[k]]=${lines[k]-} done
  done
  return 0
}

# One display line for a row; $2=1 adds the repo column (dashboard); $3 is the
# row's one-line status, appended after two spaces when there is room for it.
#
# The status is the FIRST thing to go when a row would outgrow the 80-column
# budget. It is a courtesy; the session name is the thing you paste into
# tmux-go, so the name overflows and the status is cut, never the other way
# round -- and a status that was cut says so with an ellipsis rather than
# ending mid-word as if that were all there was.
# (`rowstat', not `status': $status is one of zsh's read-only specials, a
# synonym for $?, and a `local status=' inside a function is an error.)
_tmux_label() {
  local -a f; f=("${(@s:|:)1}")
  local all=${2:-0} rowstat=${3-} repo="" sess=$f[2] agent=${f[7]-}
  if (( all )); then
    repo=$(printf '%-*s ' "$_TASK_W_REPO" "$(_tmux_row_repo "$1")")
    sess=$(_tmux_row_task "$1")
    [[ -n $agent ]] && sess+=" [$agent]"
  fi
  local line
  line=$(printf '%-8s %s%-*s %2s win  %-8s %s' "$f[1]" "$repo" "$_TASK_W_SESS" "$sess" "$f[3]" \
    "$( (( f[4] )) && print attached || print detached )" "$(_task_ago "$f[5]")")
  if [[ -n $rowstat ]]; then
    rowstat=${${rowstat//$'\t'/ }//$'\n'/ }
    integer room=$(( _TASK_LABEL_COLS - ${#line} - 2 ))
    if (( room >= 4 )); then
      (( ${#rowstat} > room )) && rowstat="${rowstat[1,room-1]}…"
      line+="  $rowstat"
    fi
  fi
  printf '%s' "$line"
}
# Host holding session NAME (local preferred), in reply[1]; failure if none.
# Answers in `reply' for the same reason _task_hosts does: `host=$(_tmux_where
# ...)' would hide every host lookup a verb makes inside a subshell.
_tmux_where() {
  local name=$1 h
  _task_hosts; local -a hosts=("${reply[@]}")
  for h in "${hosts[@]}"; do
    _task_tmux "$h" has-session -t "=$name" 2>/dev/null && { reply=("$h"); return 0; }
  done
  reply=()
  return 1
}
_tmux_has_window() { _task_tmux "$1" list-windows -t "=$2" -F '#{window_name}' 2>/dev/null | grep -qx -- "$3"; }
# Parse "[NAME] [--on HOST]" into _tmux_arg_task / _tmux_arg_on.
_tmux_args() {
  typeset -g _tmux_arg_task="" _tmux_arg_on=""
  while (( $# )); do
    case $1 in
      --on) _tmux_arg_on=$2; shift 2 ;;
      -*) print -u2 "usage: ${funcstack[2]} [NAME] [--on HOST]"; return 64 ;;
      *) _tmux_arg_task=$1; shift ;;
    esac
  done
}

# An explicit --on that disagrees with where the session already lives is a
# contradiction, not a preference to be dropped: the caller named a host and
# would otherwise be sent elsewhere without being told.  Fails when they
# disagree; silent when --on was not given (following the session is the point).
_tmux_check_on() {
  local caller=$1 name=$2 want=$3 have=$4
  [[ -z $want || $want == $have ]] && return 0
  print -u2 "$caller: session '$name' lives on $have, but --on says $want; refusing (drop --on to follow the session, or use a different task name)"
  return 1
}

# tmux-new [NAME] [--on HOST]: create a detached session rooted at the repo.
# No-op if the name exists on any host (one namespace). Remotely, the repo must
# already exist at the same path relative to $HOME, and is checked before
# anything is created.
tmux-new() {
  _tmux_args "$@" || return
  local name host rel; name=$(task-name "$_tmux_arg_task") || return
  if _tmux_where "$name"; then
    host=$reply[1]
    _tmux_check_on tmux-new "$name" "$_tmux_arg_on" "$host" || return 1
    print -u2 "tmux-new: session '$name' already exists on $host"; return 0
  fi
  host=${_tmux_arg_on:-$TASK_HOST}
  local task; task=$(_task_name "$_tmux_arg_task") || return
  local -a env; _task_tmux_env_flags "$host" "$task"; env=("${reply[@]}")
  # Quoted outside the double quotes below, for the reason tmux-run gives: in
  # them zsh joins the array into one word before (qq) applies, and the two -e
  # flags would arrive at the remote tmux as a single unusable argument.
  local envq=${(j: :)${(qq)env}}
  if [[ $host == local ]]; then
    tmux new-session -d -s "$name" -c "$(task-root)" "${env[@]}"
  else
    rel=$(_task_rel_root) || return
    _task_remote_root_ok "$host" "$rel" || return
    _task_sh "$host" "cd \"\$HOME/$rel\" && tmux new-session -d -s ${(qq)name} $envq"
  fi && print -u2 "tmux-new: created session '$name' on $host"
}

# tmux-go [NAME] [--on HOST]: attach to the session wherever it lives (switch
# when already inside local tmux), creating it first if needed.
tmux-go() {
  _tmux_args "$@" || return
  local name host; name=$(task-name "$_tmux_arg_task") || return
  if _tmux_where "$name"; then
    host=$reply[1]
    _tmux_check_on tmux-go "$name" "$_tmux_arg_on" "$host" || return 1
  else
    tmux-new "$@" || return
    _tmux_where "$name" || { print -u2 "tmux-go: cannot find '$name' after creating it"; return 1; }
    host=$reply[1]
  fi
  _task_tmux_attach "$host" "$name"
}

# tmux-take: the same function under the name that says what tmux-go does when
# the session is held elsewhere. A mnemonic, not a fourth behaviour: like
# tmux-go it creates a missing session, attaches a detached one, and displaces
# the other client of an attached one (attach -d). The polite-attach hint
# names it so the take-over reads as deliberate.
tmux-take() { tmux-go "$@"; }

# tmux-remote-launch [NAME] [--on HOST]: tmux-go with --on defaulting to minius,
# so a new session lands on the machine you trust to stay up longer than this one.
# An explicit --on is passed through untouched. Like tmux-go, it refuses when the
# session already lives on a different host than the one --on names.
tmux-remote-launch() {
  local has_on=0
  local arg
  for arg in "$@"; do
    [[ $arg == --on ]] && has_on=1
  done
  if (( ! has_on )); then
    tmux-go "$@" --on minius
  else
    tmux-go "$@"
  fi
}

# ---------------------------------------------------------------------------
# tmux-pick / tmux-dash: the list, the refresh key, and the timer
# ---------------------------------------------------------------------------
# The invariant: while a picker is open, one key rebuilds its list and a timer
# rebuilds it unprompted, and a rebuilt list is exactly what a fresh invocation
# would show -- same rows, same order, same host filtering. A dashboard left
# open on a phone otherwise shows the world as it was when it was opened.
#
# That is why the list has exactly ONE producer, _tmux_pick_lines: it is built
# once here and again, in a fresh shell, on every reload, and two producers
# would be two chances to disagree.

# Seconds between automatic refreshes; 0 turns the timer off. --poll SECONDS
# overrides it for one call.
: ${TASK_PICK_POLL:=120}
# The fzf minor version that introduced the every(N) timer event: 0.73.0,
# "Timer-driven `every(N)` event for `--bind`" (fzf CHANGELOG.md). reload()
# has been there since 0.19.0, so ctrl-l needs no version test -- only the
# timer does, and an unknown event name makes fzf exit with a usage error
# instead of starting. --track/--id-nth hang off the SAME probe, deliberately
# conservatively: their own introducing version was not looked up, so an fzf
# too old for every(N) is simply given neither rather than guessed at.
typeset -g _TASK_FZF_EVERY_MINOR=73

# _tmux_pick_lines [--all] -- one "key<TAB>label<TAB>path" line per session,
# plus the trailing "new" row unless --all. key is "host|name".
#
# The third field is the row's #{session_path} and is HIDDEN from the list
# (fzf shows field 2 alone). It is there because a preview and an editor have
# to know which checkout the row is about, and a session name does not say:
# the same name identifies one session across machines, but its notes, its
# recap and its logs live in a directory only the row itself knows.
#
# Answers BOTH ways on purpose: the lines go to stdout, because this is the
# command fzf reloads with, and into `reply', because that is how tmux-pick
# reads them. `lines=$(_tmux_pick_lines)' would run the host walk inside a
# subshell and throw away _task_ts_status's warned-once guard -- the very bug
# _task_hosts answers in `reply' to avoid.
_tmux_pick_lines() {
  local all=0; [[ $1 == --all || $1 == -a ]] && all=1
  local r; local -a rows
  if (( all )); then _tmux_all_rows; else _tmux_repo_rows; fi
  rows=("${reply[@]}")
  # Size the columns over exactly the rows about to be rendered, so a reload
  # shows the same widths a fresh invocation would.
  local -a wflag; (( all )) && wflag=(--all)
  _tmux_label_widths "${wflag[@]}" "${rows[@]}"
  _tmux_row_statuses "${rows[@]}"
  local -a stats; stats=("${reply[@]}")
  typeset -ga reply; reply=()
  integer i
  for (( i = 1; i <= $#rows; i++ )); do
    r=$rows[i]
    reply+=("${${(s:|:)r}[1]}|${${(s:|:)r}[2]}"$'\t'"$(_tmux_label "$r" $all "${stats[i]-}")"$'\t'"${${(@s:|:)r}[6]}")
  done
  (( all )) || reply+=("new"$'\t'"new session '$(task-name)' on $TASK_HOST"$'\t'"$(task-root)")
  (( $#reply )) && print -l -- "${reply[@]}"
  return 0
}

# ---------------------------------------------------------------------------
# The context view of ONE row, and the editor for its notes
# ---------------------------------------------------------------------------
# Both are handed exactly what a row carries: its `host|name' key and its
# session path. A local row is answered in this shell; a REMOTE row is answered
# on its own host, through the same _task_sh the rest of the host layer uses, by
# a fresh zsh sourcing that host's ~/dot_files/.tasks.zsh -- the same "same
# checkout, same dotfiles, same path relative to $HOME" premise tmux-new and
# tmux-run already depend on.
#
# TASK_HOSTS_EXPORT is handed to the remote EMPTY on purpose. The remote is
# being asked about itself, and a host walk back across the tailnet from inside
# a preview that fires on every cursor move is not an answer worth waiting for.
# Set-but-empty is how the host block spells "no other hosts", which is exactly
# what is meant here, as against unset, which means "nobody said".
#
# `zsh -f' reads no startup file, so the far side starts with whatever PATH the
# transport hands it -- for a container, `docker exec's bare
# /usr/local/sbin:...:/bin. Neither glow (the context view's renderer) nor the
# user's editor lives there: on orb-guix both are in the Guix Home profile, on
# a Mac in Homebrew. So the user-profile directories that exist on that host
# go in front first. Without it every remote preview printed raw markdown.
#
# The far side is another machine's checkout, which may not have pulled the
# 2026-12-06 rename yet. So these snippets keep the names that exist on BOTH
# sides of it: they source ~/dot_files/.jobs.zsh (the real file there, a
# one-line stub that sources .tasks.zsh here) and call job-note-context and
# job-note (the real functions there, wrappers of task-note-context and
# task-note here), and the host walk is switched off under both spellings.
# The stage that retires the old names moves them to the new ones.
typeset -g _TASK_REMOTE_PATH_SH='local d; for d in /opt/homebrew/bin "$HOME/.guix-profile/bin" "$HOME/.guix-home/profile/bin" "$HOME/.local/bin"; do [[ -d $d ]] && path=("$d" $path); done; '
typeset -g _TASK_REMOTE_CTX_SH="${_TASK_REMOTE_PATH_SH}"'source "${ZEFR_HOME:-$HOME/dot_files}/.jobs.zsh" 2>/dev/null; job-note-context "$1"'
typeset -g _TASK_REMOTE_NOTE_SH="${_TASK_REMOTE_PATH_SH}"'source "${ZEFR_HOME:-$HOME/dot_files}/.jobs.zsh" 2>/dev/null; job-note "$1"'

# Host, session name and task of a row, into three globals. Fails for the
# "new" row, whose key is not a host|name pair.
#
# The session path is `spath' everywhere below and never `path': zsh's `path'
# is the array tied to $PATH, so a `local path=...' inside a function replaces
# the shell's whole command search path with that one directory for the length
# of the call. Measured here first as a preview that found neither tmux, nor
# sed, nor cat, and reported a session that was plainly running as missing.
_tmux_pick_row() {
  typeset -g _tmux_pick_host="" _tmux_pick_name="" _tmux_pick_task=""
  local key=$1 spath=$2
  [[ $key == *\|* ]] || return 1
  _tmux_pick_host=${key%%|*}
  _tmux_pick_name=${key#*|}
  _tmux_pick_task=$(_tmux_row_task "$_tmux_pick_host|$_tmux_pick_name||||$spath")
  return 0
}

_tmux_pick_preview() {
  local key=$1 spath=$2
  _tmux_pick_row "$key" "$spath" || {
    print -r -- "new session '$(task-name)' on $TASK_HOST"
    print -r -- "(nothing to show until it exists)"
    return 0
  }
  if [[ $_tmux_pick_host == local ]]; then
    ( cd -- "$spath" 2>/dev/null || { print -r -- "(the checkout $spath is not there any more)"; exit 0 }
      task-note-context "$_tmux_pick_task" )
  else
    _task_sh "$_tmux_pick_host" \
      "cd ${(qq)spath} && TASK_HOSTS_EXPORT= JOB_HOSTS_EXPORT= zsh -f -c ${(qq)_TASK_REMOTE_CTX_SH} task-note-context ${(qq)_tmux_pick_task}"
  fi
}

_tmux_pick_edit() {
  local key=$1 spath=$2
  _tmux_pick_row "$key" "$spath" || {
    print -u2 "tmux-pick: there is no session yet, so there is nothing to take notes on"
    return 1
  }
  if [[ $_tmux_pick_host == local ]]; then
    ( cd -- "$spath" 2>/dev/null || { print -u2 "tmux-pick: the checkout $spath is not there any more"; exit 1 }
      task-note "$_tmux_pick_task" )
  else
    # The remote's OWN $VISUAL/$EDITOR decides, because the editor has to run
    # where the file is, and -t because it is about to want a terminal.
    _task_sh_tty "$_tmux_pick_host" \
      "cd ${(qq)spath} && zsh -f -c ${(qq)_TASK_REMOTE_NOTE_SH} task-note ${(qq)_tmux_pick_task}"
  fi
}

# The shell command string fzf reloads with: a fresh zsh, no rc files, that
# re-sources this file and calls the function above. The cwd is fzf's, which
# is tmux-pick's, so task-repo resolves the same repo; TASK_HOSTS_EXPORT /
# TASK_HOST / TASK_CONTAINER_CLI come from the environment tmux-pick exports.
# stderr is dropped: the parent shell has already said whatever there was to
# say (the tailscale warning is once per shell), and a child writing over the
# fzf window would be noise, not information.
#
# The file path travels as a POSITIONAL PARAMETER rather than spliced into the
# script: one level of quoting instead of two, so a path with a space in it
# cannot come apart, and the script itself holds no quote that needs escaping.
# One limit worth naming: fzf scans reload(...) for the closing parenthesis, so
# a repo path containing one would need the reload:CMD form instead.
_tmux_pick_reload_cmd() {
  local script='source "$1" 2>/dev/null; _tmux_pick_lines'
  (( ${1:-0} )) && script+=' --all'
  script+=' 2>/dev/null'
  print -r -- "${(qq)_TASK_ZSH_BIN} -f -c ${(qq)script} tmux-pick ${(qq)_TASK_ZSH_FILE}"
}

# The preview and the ctrl-e editor, built exactly the way the reload command
# above is -- same fresh rc-less zsh, same re-source, same file path travelling
# as a positional parameter rather than spliced into the script. What is new is
# that fzf's own field placeholders travel the same way: {1} is the row's
# host|name key and {3} its session path, and fzf substitutes each of them
# shell-quoted, so they arrive as $2 and $3 whatever is in them.
_tmux_pick_preview_cmd() {
  local script='source "$1" 2>/dev/null; _tmux_pick_preview "$2" "$3" 2>/dev/null'
  print -r -- "${(qq)_TASK_ZSH_BIN} -f -c ${(qq)script} tmux-pick ${(qq)_TASK_ZSH_FILE} {1} {3}"
}
# The repo prefix a session name carries: <prefix> or <prefix>-<task>.
# `tmux-pick' lists a repo's sessions by this prefix (^<repo>(-|$)), so a rename
# that drops it makes the session vanish from the picker; and the task, and with
# it the notes file, is whatever follows the prefix. The prefix is the slug of
# the session's own directory, or of the main checkout when that directory is a
# linked worktree (a worktree session carries the MAIN repo's slug; decided
# 2026-11-25, media-announce docs/DECISIONS.md). Prints it, or fails when OLD
# carries neither (a hand-named session).
_tmux_rename_prefix() {
  local old=$1 spath=$2 cand common
  local -a cands; cands=("$(_task_slugify "$spath")")
  if [[ -d $spath ]]; then
    common=$(git -C "$spath" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
    [[ -n $common ]] && cands+=("$(_task_slugify "${common:h}")")
  fi
  for cand in "${cands[@]}"; do
    [[ -n $cand && ( $old == $cand || $old == $cand-* ) ]] && { print -r -- "$cand"; return 0 }
  done
  return 1
}

# _tmux_rename_check OLD NEW SPATH: 0 when NEW is an acceptable name for OLD,
# else 1 with the reason on stderr. Acceptable: only [A-Za-z0-9_-], and NEW keeps
# OLD's repo prefix. When OLD has no recognizable prefix nothing can be enforced,
# so NEW is accepted with a note.
_tmux_rename_check() {
  local old=$1 new=$2 spath=$3 prefix
  if [[ ! $new =~ '^[A-Za-z0-9_-]+$' ]]; then
    print -u2 "rename: a session name may only use [A-Za-z0-9_-], got '$new'"; return 1
  fi
  if prefix=$(_tmux_rename_prefix "$old" "$spath"); then
    if [[ $new != $prefix && $new != $prefix-* ]]; then
      print -u2 "rename: the name must start with '$prefix' (or '$prefix-...'), or tmux-pick stops listing it under this repo; got '$new'"
      return 1
    fi
  else
    print -u2 "rename: '$old' carries no repo prefix I can recognize, so none is enforced"
  fi
  return 0
}

# _tmux_session_herdr_tab NAME: print the id of the Herdr tab that hosts NAME,
# found through the tmux client attached to it: that client's parent chain
# reaches the shell of one Herdr pane, and the pane knows its tab. A tab's LABEL
# is not used, because labels are set by hand ("Sonnet for /prob-tree") and say
# nothing about the session. Fails when no client is attached or Herdr does not
# host it.
_tmux_session_herdr_tab() {
  local name=$1 snap pane pid cp p
  (( $+commands[herdr] && $+commands[jq] )) || return 1
  snap=$(herdr api snapshot 2>/dev/null) || return 1
  local -A shellpane
  for pane in ${(f)"$(jq -r '.result.snapshot.panes[].pane_id' <<< "$snap")"}; do
    pid=$(herdr pane process-info --pane "$pane" 2>/dev/null | jq -r '.result.process_info.shell_pid // empty')
    [[ -n $pid ]] && shellpane[$pid]=$pane
  done
  for cp in ${(f)"$(tmux list-clients -t "=$name" -F '#{client_pid}' 2>/dev/null)"}; do
    p=$cp
    while [[ -n $p ]] && (( p > 1 )); do
      if [[ -n ${shellpane[$p]-} ]]; then
        jq -r --arg p "${shellpane[$p]}" 'first(.result.snapshot.panes[] | select(.pane_id == $p) | .tab_id) // empty' <<< "$snap"
        return 0
      fi
      p=$(command ps -o ppid= -p "$p" 2>/dev/null | command tr -d ' ')
    done
  done
  return 1
}

# After a rename, keep what is keyed on the OLD name in step (local sessions
# only: Herdr and the session environment are per machine). The Herdr tab that
# hosts the session is relabelled with the new task (decided 2026-11-26: always,
# even over a hand-set label), and TASK_NAME, which agent-herdr reads, is reset
# (and JOB_TASK too, on a session from before the 2026-12-06 rename that
# carries it, so neither spelling is left naming the old task).
# Notes and task files are keyed on the task too, and are NOT moved here: they are
# only reported (the stable-id work, `ps-gjb3`, fixes that).
_tmux_rename_follow() {
  local old=$1 new=$2 spath=$3
  local ot nt tab v
  ot=$(_tmux_row_task "local|$old||||$spath"); nt=$(_tmux_row_task "local|$new||||$spath")
  tmux set-environment -t "=$new" TASK_NAME "$nt" 2>/dev/null
  _task_env_compat --names TASK_NAME
  for v in "${reply[@]:1}"; do
    tmux show-environment -t "=$new" "$v" >/dev/null 2>&1 \
      && tmux set-environment -t "=$new" "$v" "$nt" 2>/dev/null
  done
  if tab=$(_tmux_session_herdr_tab "$new") && [[ -n $tab ]]; then
    herdr tab rename "$tab" "$nt" >/dev/null && print -u2 "rename: Herdr tab $tab is now '$nt'"
  fi
  local f
  for f in "$spath/logs/$ot.notes.md" "$spath/logs/$ot.task" "$spath/logs/$ot.job"; do
    [[ -e $f ]] && print -u2 "rename: $f is keyed on the old task name '$ot' and was not moved"
  done
  return 0
}

_tmux_pick_rename() {
  local key=$1 spath=$2
  _tmux_pick_row "$key" "$spath" || {
    print -u2 "tmux-pick: there is no session yet to rename. (sleeping 3s)"; sleep 3
    return 1
  }
  # Ask until the name is usable, or the answer is empty (which cancels). A name
  # that lacks the repo prefix is not refused outright: the prefixed name is
  # offered, because what the user typed is almost always the task part.
  local new_name prefix yn
  prefix=$(_tmux_rename_prefix "$_tmux_pick_name" "$spath")
  while true; do
    printf "Rename session '%s' on %s to (empty cancels): " "$_tmux_pick_name" "$_tmux_pick_host"
    read -r new_name || return 0
    [[ -z $new_name ]] && return 0
    if [[ ! $new_name =~ '^[A-Za-z0-9_-]+$' ]]; then
      print -u2 "A session name may only use letters, digits, - and _. Try again."
      continue
    fi
    if [[ -n $prefix && $new_name != $prefix && $new_name != $prefix-* ]]; then
      printf "'%s' does not start with '%s', which tmux-pick lists this repo's sessions by. Use '%s-%s'? [Y/n] " \
        "$new_name" "$prefix" "$prefix" "$new_name"
      read -r yn || return 0
      case $yn in
        ""|[yY]*) new_name=$prefix-$new_name ;;
        *) continue ;;
      esac
    fi
    break
  done
  if [[ $new_name != "$_tmux_pick_name" ]]; then
    _tmux_rename_check "$_tmux_pick_name" "$new_name" "$spath" || { sleep 3; return 1 }
    if [[ $_tmux_pick_host == local ]]; then
      # task-rename moves everything keyed on the name (the agent's registry
      # record and relaunch command, exit notes, logs/ files). It lives in
      # .agent-tasks.zsh, which the picker's child shell has not sourced. A
      # hand-named session has no task for it to rename, and keeps the plain
      # tmux rename.
      (( $+functions[task-rename] )) || source "$_ZEFR_HOME/.agent-tasks.zsh" 2>/dev/null
      if [[ -n $prefix ]] && (( $+functions[task-rename] )); then
        local new_task=main; [[ $new_name == $prefix-* ]] && new_task=${new_name#$prefix-}
        task-rename "$_tmux_pick_name" "$new_task" || { sleep 3; return 1 }
      else
        tmux rename-session -t "=$_tmux_pick_name" "$new_name" \
          && _tmux_rename_follow "$_tmux_pick_name" "$new_name" "$spath"
      fi
    else
      _task_sh "$_tmux_pick_host" "tmux rename-session -t ${(qq):-=$_tmux_pick_name} ${(qq)new_name}"
    fi
  fi
}

_tmux_pick_kill() {
  local key=$1 spath=$2
  _tmux_pick_row "$key" "$spath" || {
    print -u2 "tmux-pick: there is no session yet to kill. (sleeping 3s)"; sleep 3
    return 1
  }
  local ans
  if ! read -q ans"?Kill session '$_tmux_pick_name' on $_tmux_pick_host? [y/N] "; then
    print -u2 ""
    return 0
  fi
  print -u2 ""
  if [[ $_tmux_pick_host == local ]]; then
    tmux kill-session -t "=$_tmux_pick_name"
  else
    _task_sh "$_tmux_pick_host" "tmux kill-session -t ${(qq):-=$_tmux_pick_name}"
  fi
}

# The picker's execute() commands want the terminal for their prompts and
# the editor -- but only when there is one: a redirect to an unopenable
# /dev/tty fails the whole command before it runs (a script, the smoke
# suite).  So the child points itself at /dev/tty when it can open it.
typeset -g _TMUX_PICK_TTY='{ : </dev/tty } 2>/dev/null && exec </dev/tty >/dev/tty; '

_tmux_pick_rename_cmd() {
  local script="$_TMUX_PICK_TTY"'source "$1" 2>/dev/null; _tmux_pick_rename "$2" "$3"'
  print -r -- "${(qq)_TASK_ZSH_BIN} -f -c ${(qq)script} tmux-pick ${(qq)_TASK_ZSH_FILE} {1} {3}"
}

_tmux_pick_kill_cmd() {
  local script="$_TMUX_PICK_TTY"'source "$1" 2>/dev/null; _tmux_pick_kill "$2" "$3"'
  print -r -- "${(qq)_TASK_ZSH_BIN} -f -c ${(qq)script} tmux-pick ${(qq)_TASK_ZSH_FILE} {1} {3}"
}

_tmux_pick_edit_cmd() {
  local script="$_TMUX_PICK_TTY"'source "$1" 2>/dev/null; _tmux_pick_edit "$2" "$3"'
  print -r -- "${(qq)_TASK_ZSH_BIN} -f -c ${(qq)script} tmux-pick ${(qq)_TASK_ZSH_FILE} {1} {3}"
}

# Does the fzf on PATH have every(N)? Probed once per shell from `fzf
# --version', never assumed: this Mac has 0.74.3, but the phone and the Guix
# host ship whatever their package trees ship. Non-digits are stripped before
# the comparison so a version like "0.74.3 (Homebrew)" or an rc suffix cannot
# turn the test into a math error.
_tmux_fzf_has_every() {
  if (( ! ${+_TASK_FZF_EVERY} )); then
    typeset -g _TASK_FZF_EVERY=0
    local v=${${(s: :)"$(command fzf --version 2>/dev/null)"}[1]}
    local -a p; p=(${(s:.:)v})
    local major=${p[1]//[^0-9]/} minor=${p[2]//[^0-9]/}
    (( ${major:-0} > 0 || ${minor:-0} >= _TASK_FZF_EVERY_MINOR )) && _TASK_FZF_EVERY=1
  fi
  (( _TASK_FZF_EVERY ))
}

# tmux-pick [--all] [--universal] [--poll SECONDS]: choose a session and attach. Lists this
# repo's sessions on every host (or every session everywhere with --all), plus
# a "new session" row. Uses fzf when installed, else a numbered menu.
#
# Live in both: ctrl-l (fzf) or `r' (menu) rebuilds the list, and it rebuilds
# itself every TASK_PICK_POLL seconds -- default 120, 0 for never, --poll
# SECONDS for this one call. How a chosen row is attached is unchanged: the
# polite attach, read-only when another client holds the session.
tmux-pick() {
  local all=0 poll=${TASK_PICK_POLL:-120} universal=0
  local usage="usage: tmux-pick [--all] [--universal] [--poll SECONDS]"
  while (( $# )); do
    case $1 in
      --all|-a)       all=1; shift ;;
      --universal|-u) universal=1; shift ;;
      --poll)         poll=$2; shift 2 ;;
      *) print -u2 "tmux-pick: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
    esac
  done
  [[ $poll == <-> ]] || {
    print -u2 "tmux-pick: --poll wants whole seconds, 0 to disable the timer; got '$poll'"
    print -u2 "$usage"; return 64
  }

  (( universal )) && { local -x _TASK_HOSTS_UNIVERSAL=1 }

  # The environment the reload command inherits, for the duration of this call
  # only (`local -x'). Captured into plain locals first: `local -x X=$X' reads
  # the name it is in the middle of shadowing.
  local hosts_now=${(j: :)TASK_HOSTS} host_now=$TASK_HOST cli_now=${TASK_CONTAINER_CLI-} univ_now=${_TASK_HOSTS_UNIVERSAL:-0}
  local -x TASK_HOSTS_EXPORT=$hosts_now TASK_HOST=$host_now TASK_CONTAINER_CLI=$cli_now _TASK_HOSTS_UNIVERSAL=$univ_now

  local -a allflag; (( all )) && allflag=(--all)
  _tmux_pick_lines "${allflag[@]}" >/dev/null
  local -a lines; lines=("${reply[@]}")
  (( $#lines )) || { _task_hosts; print -u2 "tmux-pick: no sessions on ${(j:, :)reply}"; return 1; }

  local choice
  if command -v fzf >/dev/null 2>&1; then
    local reload preview editcmd renamecmd killcmd timer=0
    reload=$(_tmux_pick_reload_cmd $all)
    preview=$(_tmux_pick_preview_cmd)
    editcmd=$(_tmux_pick_edit_cmd)
    renamecmd=$(_tmux_pick_rename_cmd)
    killcmd=$(_tmux_pick_kill_cmd)
    (( poll > 0 )) && _tmux_fzf_has_every && timer=1
    local hint="enter attach · ctrl-r rename · ctrl-l refresh · ? notes · ctrl-e edit · ctrl-k kill"
    if (( timer )); then                     hint+=" · auto every ${poll}s"
    elif (( poll > 0 )); then                hint+=" · no auto (fzf < 0.$_TASK_FZF_EVERY_MINOR)"
    else                                     hint+=" · auto off"
    fi
    hint+=" · esc quit"
    # The stamp is what proves a reload happened. `date' with the whole header
    # as its format string is ONE command with no nested substitution, which
    # is what makes it safe to hand to fzf inside a --bind.
    local stamp_fmt="+$hint · updated %H:%M:%S"
    local stamp_cmd="date ${(qq)stamp_fmt}"
    local -a binds
    # Refresh is ctrl-l -- the terminal's own "redraw" key, and fzf's default
    # for it is only clear-screen, which a reload repaints anyway. ctrl-r is
    # rename: R for rename, as k is kill and e is edit. (Rename was ctrl-n until
    # 2026-11-24; fzf's ctrl-n, next row, is its own again.)
    binds=(--bind "ctrl-l:reload($reload)+transform-header($stamp_cmd)")
    (( timer )) && binds+=(--bind "every($poll):reload($reload)+transform-header($stamp_cmd)")
    # The preview toggle is `?', not ctrl-/: ctrl-/ reaches an application only
    # on terminals that send 0x1f for it, which is not something a phone
    # keyboard can be relied upon for, while `?' is typeable everywhere. What
    # that costs is that `?' can no longer be typed into the query -- nil here,
    # because every session name this file makes has been through _task_slugify
    # and _task_name, which between them allow only [A-Za-z0-9_-].
    binds+=(--bind '?:toggle-preview')
    # ctrl-e edits the row's notes and then reloads, because the status in the
    # row comes out of the file that was just edited and a list still showing
    # the old one would be lying about work the user had done a second ago.
    binds+=(--bind "ctrl-e:execute($editcmd)+reload($reload)+transform-header($stamp_cmd)")
    binds+=(--bind "ctrl-r:execute($renamecmd)+reload($reload)+transform-header($stamp_cmd)")
    binds+=(--bind "ctrl-k:execute($killcmd)+reload($reload)+transform-header($stamp_cmd)")
    # A preview beside the list would squeeze a 60-column phone screen to
    # nothing, so on a narrow terminal it goes BELOW the list (and fzf gets
    # more height) and on a wide one beside it; `?' toggles it either way. COLUMNS is 0 in a non-interactive shell, so
    # `tput cols' answers instead, and 80 when even that cannot.
    integer cols=${COLUMNS:-0}
    (( cols > 0 )) || cols=${$(command tput cols 2>/dev/null):-80}
    local pwin fheight=50%
    if (( cols < 105 )); then
      pwin=bottom,60%,border-top
      fheight=80%
    else
      pwin=right,55%,border-left
    fi
    # --track --id-nth 1 keeps the cursor on the SAME session across a reload
    # (field 1 is the host|name key), instead of on whatever row now happens
    # to hold that index. Wanted for ctrl-l too, so it hangs off the version
    # probe rather than off the timer being on.
    local -a track; _tmux_fzf_has_every && track=(--track --id-nth 1)
    choice=$(print -l -- "${lines[@]}" \
      | fzf --delimiter=$'\t' --with-nth=2 --height=$fheight --reverse --no-sort \
            --prompt='attach> ' --header "$(command date "$stamp_fmt")" \
            --preview "$preview" --preview-window "$pwin" \
            "${track[@]}" "${binds[@]}" \
      | cut -f1)
    [[ -n $choice ]] || return 1
  else
    # No fzf, so the timer is zsh's. `read -t' cannot tell a timeout from
    # end-of-input -- both return 1 -- and a menu that redrew on EOF would
    # spin forever, so the wait is zselect's: it returns 0 when fd 0 is
    # READABLE, which at EOF it is, and 1 only when the interval ran out.
    # Without the module there is no timer, and the prompt does not claim one.
    local ticker=0
    (( poll > 0 )) && zmodload zsh/zselect 2>/dev/null && ticker=1
    local hint="attach> [number, n N=notes, e N=edit, m N=rename, k N=kill, r=refresh, q=quit"
    (( ticker )) && hint+="; auto-refresh ${poll}s"
    hint+="] "
    local ans i
    choice=""
    while :; do
      # ${...%%<TAB>*} on the label half: the hidden session path is field 3
      # and has no business on a screen that is already showing a whole row.
      for i in {1..$#lines}; do printf '%2d) %s\n' $i "${${lines[$i]#*$'\t'}%%$'\t'*}" >&2; done
      printf '%s' "$hint" >&2
      if (( ticker )) && ! zselect -t $(( poll * 100 )) -r 0 2>/dev/null; then
        print -u2 ""                          # the interval ran out: redraw
        _tmux_pick_lines "${allflag[@]}" >/dev/null; lines=("${reply[@]}")
        continue
      fi
      ans=""
      read -r ans || break                    # end of input: nothing chosen
      case $ans in
        [qQ]) return 0 ;;
        [rR]|"") _tmux_pick_lines "${allflag[@]}" >/dev/null; lines=("${reply[@]}") ;;
        <->) if (( ans >= 1 && ans <= $#lines )); then choice=${lines[$ans]%%$'\t'*}; break
             else print -u2 "tmux-pick: there is no row $ans"; fi ;;
        # `n N' and `e N' are what the fzf side spends a preview pane and a
        # ctrl-e on. Everything they print goes to stderr, like the menu
        # itself: this function's STDOUT is the caller's, and a context block
        # on it would be read as an answer.
        [nN]' '<->|[eE]' '<->|[mM]' '<->|[kK]' '<->)
          local -a w; w=(${=ans}); local num=$w[2] l k p
          if (( num >= 1 && num <= $#lines )); then
            l=$lines[num]; k=${l%%$'\t'*}; p=${l##*$'\t'}
            if [[ ${w[1]:l} == n ]]; then
              _tmux_pick_preview "$k" "$p" >&2
            elif [[ ${w[1]:l} == e ]]; then
              _tmux_pick_edit "$k" "$p" >&2
              _tmux_pick_lines "${allflag[@]}" >/dev/null; lines=("${reply[@]}")
            elif [[ ${w[1]:l} == k ]]; then
              _tmux_pick_kill "$k" "$p" >&2
              _tmux_pick_lines "${allflag[@]}" >/dev/null; lines=("${reply[@]}")
            else
              _tmux_pick_rename "$k" "$p" >&2
              _tmux_pick_lines "${allflag[@]}" >/dev/null; lines=("${reply[@]}")
            fi
          else
            print -u2 "tmux-pick: there is no row $num"
          fi ;;
        *) print -u2 "tmux-pick: enter a row number, \`n N' for that row's notes, \`e N' to edit them, \`m N' to rename, r to refresh, or q to quit" ;;
      esac
    done
    [[ -n $choice ]] || return 1
  fi
  if [[ $choice == new ]]; then tmux-go; else _task_tmux_attach_polite "${choice%%|*}" "${choice#*|}"; fi
}
# Look at NAME's session wherever it lives without disturbing whoever has it:
# read-only if attached elsewhere, a normal attach if detached. Never creates
# anything (tmux-go does that).
tmux-peek() {
  _tmux_args "$@" || return
  local name host; name=$(task-name "$_tmux_arg_task") || return
  _tmux_where "$name" || { _task_hosts; print -u2 "tmux-peek: no session '$name' on ${(j:, :)reply} (tmux-go $_tmux_arg_task creates one)"; _task_prefix_hint "$_tmux_arg_task"; return 1; }
  host=$reply[1]
  _task_tmux_attach_polite "$host" "$name"
}
# tmux-dash: every session on this host and homebase, grouped by recency; pick one to
# attach. tmux-pick --all under another name, and it takes the same flags.
tmux-dash() { tmux-pick --all "$@"; }

# tmux-dash-universal: every session on every compute platform in the
# Tailscale network, grouped by recency; pick one to attach.
tmux-dash-universal() { tmux-pick --all --universal "$@"; }
alias tdu=tmux-dash-universal

# tmux-run NAME [--on HOST] [--] CMD...: run CMD in a window named NAME of the
# task's session, teeing to ./logs/. Runs where the session already exists,
# else on --on/$TASK_HOST. The window is kept after CMD exits (remain-on-exit)
# so the screen can be read; re-running a finished task respawns its window,
# a running one is refused. --restart is accepted for symmetry but ignored:
# tmux does not supervise.
tmux-run() {
  _task_parse_run tmux-run "$@" || return
  local task=$_task_run_task name host rel
  name=$(task-name "$task") || return
  if _tmux_where "$name"; then
    host=$reply[1]
    _tmux_check_on tmux-run "$name" "$_task_run_on" "$host" || return 1
  else
    host=${_task_run_on:-$TASK_HOST}
  fi
  # Quote each argument for the sh -c tmux uses. Done outside double quotes:
  # inside them zsh would join the array into one word before (qq) applies.
  local quoted_cmd=${(j: :)${(qq)_task_run_cmd}} tmux_bin root tee
  local -a cflag
  if [[ $host == local ]]; then
    task-init || return
    tmux_bin=${(qq):-$(command -v tmux)}; tee=${(qq):-$(_task_tee)} || return; root=${(qq):-$(task-root)}
    cflag=(-c "$(task-root)")
  else
    # Remote: rely on PATH for tmux/task-tee and on the same path under $HOME,
    # which must already be there -- checked before any window is opened.
    rel=$(_task_rel_root) || return
    _task_remote_root_ok "$host" "$rel" || return
    tmux_bin=tmux; tee=task-tee; root="\"\$HOME/$rel\""
  fi
  # The pane pins remain-on-exit on itself first (targeting $TMUX_PANE, since
  # a -d window is not the session's current window), then runs the task.
  local shcmd="$tmux_bin set-option -w -t \"\$TMUX_PANE\" remain-on-exit on"
  shcmd+="; cd $root && TASK_RUNNER=tmux $tee ${(qq)task} $quoted_cmd; rc=\$?"
  shcmd+="; echo; echo \"[tmux-run] task '$task' exited with status \$rc -- log: logs/$task.latest.log (tmux-run again to restart, tmux-stop $task to close)\"; exit \$rc"
  if _task_tmux "$host" has-session -t "=$name" 2>/dev/null && _tmux_has_window "$host" "$name" "$task"; then
    if [[ $(_task_tmux "$host" display-message -p -t "=$name:$task" '#{pane_dead}') == 1 ]]; then
      _task_tmux "$host" respawn-window -t "=$name:$task" "${cflag[@]}" "$shcmd"
    else
      print -u2 "tmux-run: task '$task' is still running in session '$name' on $host (tmux-status $task); refusing to start a second copy"
      return 1
    fi
  elif _task_tmux "$host" has-session -t "=$name" 2>/dev/null; then
    _task_tmux "$host" new-window -d -t "=$name:" -n "$task" "${cflag[@]}" "$shcmd"
  else
    # Only a NEW session takes the -e flags: a window opened into a session
    # that already exists inherits that session's environment, and setting it
    # twice would be two places for the same fact to drift apart.
    local -a env; _task_tmux_env_flags "$host" "$task"; env=("${reply[@]}")
    _task_tmux "$host" new-session -d -s "$name" -n "$task" "${cflag[@]}" "${env[@]}" "$shcmd"
  fi || return
  # A remote run writes NO record. The record belongs beside the logs, and the
  # logs are in the OTHER host's checkout; writing it here would claim a task
  # this machine cannot promote (task-promote refuses a non-local tmux host for
  # the same reason). Reaching over ssh to write it there is a later stage.
  [[ $host == local ]] && _task_record "$task" "at=$(_task_now)" runner=tmux \
    "root=$(task-root)" "cmd=$(_task_quote_argv "${_task_run_cmd[@]}")"
  print -u2 "tmux-run: started '$task' in session '$name' on $host  (tmux-go $task to watch, tmux-logs $task to tail)"
}

# tmux-help: Print a quick reference guide to the tmux task runner and its keys.
# task-help [TOPIC]: how-tos by topic, for the things that are easy to do the
# wrong way. No topic lists them.
task-help() {
  case ${1-} in
    "")
      command cat << 'EOF'
task-help TOPIC -- topics:
  rename      how to change a session's name
  names       the words: task, name, session (and the old word "job")
See also: tmux-help (the verbs), claude-help, agy-help, codex-help.
EOF
      ;;
    rename)
      command cat << 'EOF'
How to change a session name

  task-rename ID|SESSION|NAME NEWWORD     (task-rename --dry-run ... shows it first)
  or tmux-pick (ctrl-r) or tmux-dash (m N, in the menu), which call it.

  NEWWORD is the name half only: `task-rename TBD-sonnet icons' turns
  central-command-TBD-sonnet into central-command-icons. NEWWORD+ takes the
  first free of NEWWORD, NEWWORD2, ... The session's id (session-ids) does not change.

  It is the only path that moves everything keyed on the name:
    - the tmux session and its TASK_NAME;
    - an agent's registry record and its relaunch command, so the session
      comes back after a reboot under the NEW name (on macOS the launchd
      agent is unloaded and loaded again under the new label);
    - the exit notes, so quitting a renamed agent still counts as a quit;
    - logs/<name>.task (or .job, from before the rename), .notes.md and
      .recap.md in the checkout;
    - the label of the Herdr tab that hosts the session.

  It refuses, and changes nothing, when the new name is in use: a session, an
  agent record, or one of those logs/ files, in any letter case.

  Not moved: logs/<name>.*.log. And a running agent keeps the old TASK_NAME
  inside its own process until it is restarted, so a recap it writes before
  then still goes to logs/<old name>.recap.md.

  Not this way: `tmux rename-session` and tmux's own `prefix $` skip all of
  the above, and the session comes back after a reboot under its old name.
  Local sessions only: a session on another host is renamed there.
EOF
      ;;
    names)
      command cat << 'EOF'
The words (decided 2026-12-06)

  task      a named unit of work in a repo, run by one of three runners
            (tmux, launchd, Docker): task-status NAME says where it lives.
  name      the short word that names a task (`claude-run NAME'); the runner
            name is <repo>-<name>.
  session   a running agent in a tmux session; its id is t-xxxx (session-ids).

  The old word for a task was "job", and the old word for its name was
  "task". The old commands (job-status, job-rename, bin/job-tee, ...) still
  run the new ones, the old variables (JOB_HOSTS, AGENT_JOB_CONFIRM, ...)
  are still read, and old live state (local.job.* launchd agents,
  ~/.local/share/agent-jobs, logs/<name>.job) is still found. A later
  stage moves the live state over and retires the old names.
EOF
      ;;
    *) print -u2 "task-help: no topic '$1'. Try: task-help"; return 64 ;;
  esac
}

tmux-help() {
  command cat << 'EOF'
Tmux Task Runner - Quick Reference

Commands:
  tmux-new [NAME]       Create a new background session (default task: main)
  tmux-run [NAME] cmd.. Run a command in a background session
  tmux-go [NAME]        Attach to a session (also: tmux-take)
  tmux-remote-launch    Attach/launch a session on a remote machine (minius by default)
  tmux-ls               List sessions in the current repo
  tmux-status [NAME]    Show status of a session
  tmux-logs [NAME]      Tail the logs of a session
  tmux-stop [NAME]      Stop a session (prompts for confirmation)
  tmux-rm [NAME|--all]  Kill the task's session(s)
  task-rename WHAT WORD  Give a task another word; WHAT is its id, session or task
                        (task-help rename; lives in .agent-tasks.zsh)
  task-help [TOPIC]      How-tos by topic (rename a session, ...)
  tmux-hibernate        Autosave, then save local tasks to ~/.tmux-hibernated-jobs and stop them
  tmux-revive           Restart all tasks previously saved by tmux-hibernate
  herdr-revive [ENGINE] Recover agent sessions (claude/agy/codex/grok) and
                        open each in its own Herdr workspace (.agent-tasks.zsh)

  Rebooting?  task-hibernate before and task-revive after do all of the below,
  on this machine and its container hosts, in numbered stages (.agent-tasks.zsh).

  Which revive?  They cover different sessions; after a reboot or a container
  restart, run both.
    tmux-revive    plain tasks (servers, builds, tmux-run commands). Only works
                   if you ran tmux-hibernate BEFORE shutting down: it replays
                   the saved list (tmux-hibernate leaves agents out).
    herdr-revive   agent sessions, needs no prior step. Uses the agent
                   registry: agent-relaunch --all (resumes each conversation),
                   then agent-herdr --all (a Herdr tab per detached session,
                   grouped into one workspace per checkout). Run it inside the
                   box where Herdr runs (orb-guix); the container already runs the
                   relaunch half when it starts.

  tmux-pick [--all]     Interactive fzf menu to pick a session in this repo
  tmux-dash             Interactive menu of sessions (this host + homebase)
  tmux-dash-universal   Interactive menu of ALL sessions across Tailscale (tdu)
  tmux-peek             Attach a detached session in take-over mode

Interactive Keys (tmux-pick / tmux-dash):
  enter    Attach to the selected session
  ctrl-r   Rename the selected session
  ctrl-l   Refresh the list of sessions
  ?        Toggle the notes preview window
  ctrl-e   Edit the notes for the selected session
  ctrl-k   Kill the selected session (prompts for confirmation)
  esc      Quit the menu
  
  (Without fzf, you can type the row number to attach, or 'e 1', 'n 1', 
   'm 1', or 'k 1' to edit, preview, rename, or kill row 1 respectively.)
EOF
}

# tmux-ls: this repo's sessions on every reachable host.
tmux-ls() {
  local r; local -a rows
  _tmux_repo_rows; rows=("${reply[@]}")
  _tmux_label_widths "${rows[@]}"
  for r in "${rows[@]}"; do _tmux_label "$r"; print; done
}

# tmux-status [NAME]: which host, and per-window state.
tmux-status() {
  local task name host; task=$(_task_name "$1") || return; name=$(task-name "$task") || return
  if ! _tmux_where "$name"; then
    _task_hosts; print "tmux:    no session '$name' on ${(j:, :)reply}"; _task_prefix_hint "$task"; return 1
  fi
  host=$reply[1]
  print "tmux:    session '$name' on $host"
  _task_tmux "$host" list-windows -t "=$name" -F '#{window_name}|#{pane_dead}|#{pane_dead_status}|#{pane_current_command}|#{pane_pid}' \
    | awk -F'|' '{ state = ($2 == 1) ? "exited " ($3 == "" ? "?" : $3) : "running " $4 " (pid " $5 ")"; printf "         window %-20s %s\n", $1, state }'
}

tmux-logs() { task-logs "$@"; }

# tmux-stop [NAME]: close the task's window (or the whole session when it has
# no window named NAME, i.e. a plain interactive session), wherever it lives.
tmux-stop() {
  local task name host; task=$(_task_name "$1") || return; name=$(task-name "$task") || return
  _tmux_where "$name" || { print -u2 "tmux-stop: no session '$name'"; _task_prefix_hint "$task"; return 0; }
  host=$reply[1]
  
  _task_env_compat TASK_CONFIRM
  if [[ -t 0 && $REPLY != no ]]; then
    tmux-ls
    local ans
    if ! read -q ans"?Stop tmux task '$task'? [y/N] "; then
      print
      return 1
    fi
    print
  fi

  if _tmux_has_window "$host" "$name" "$task"; then
    _task_tmux "$host" kill-window -t "=$name:$task" && print -u2 "tmux-stop: closed window '$task' in '$name' on $host"
  else
    _task_tmux "$host" kill-session -t "=$name" && print -u2 "tmux-stop: killed session '$name' on $host"
  fi
}

# tmux-rm [NAME|--all]: kill the task's session, or every session of this repo on every host.
tmux-rm() {
  local host name
  if [[ $1 == --all ]]; then
    local r; local -a rows; _tmux_repo_rows; rows=("${reply[@]}")
    for r in "${rows[@]}"; do
      host=${r%%|*}; name=${${(s:|:)r}[2]}
      _task_tmux "$host" kill-session -t "=$name" && print -u2 "tmux-rm: killed session '$name' on $host"
    done
    return 0
  fi
  name=$(task-name "$1") || return
  _tmux_where "$name" || { print -u2 "tmux-rm: no session '$name'"; _task_prefix_hint "$1"; return 0; }
  host=$reply[1]
  _task_tmux "$host" kill-session -t "=$name" && print -u2 "tmux-rm: killed session '$name' on $host"
}

# tmux-hibernate [-n|--dry-run]: save all local tmux tasks to
# ~/.tmux-hibernated-jobs and gracefully stop them.
# First snapshots uncommitted work with media-announce's scripts/autosave-worktrees.sh
# (every checkout and worktree it knows), so a shutdown never loses edits.
# A failed snapshot stops the hibernation; TASK_AUTOSAVE=no skips it.
#
# --dry-run prints the tasks it WOULD save, one `DIR<TAB>NAME' per line, and
# changes nothing (no snapshot either): task-hibernate's survey.
#
# The saved list is rewritten on every real run, even when there is nothing to
# save. It used to be left alone then, so tmux-revive after the next reboot
# replayed whatever an earlier hibernation had saved (seen 2026-11-24: a list
# from the day before).
tmux-hibernate() {
  local -i dry=0
  [[ ${1-} == (-n|--dry-run) ]] && dry=1
  local f=~/.tmux-hibernated-jobs
  local autosave=$HOME/Repos/ds/central-command/scripts/autosave-worktrees.sh
  # Renamed from autosave.sh 2026-11-24; a checkout not yet pulled has the old name.
  [[ -e $autosave ]] || autosave=$HOME/Repos/ds/central-command/scripts/autosave.sh
  _task_env_compat TASK_AUTOSAVE
  if (( ! dry )) && [[ $REPLY != no ]]; then
    if [[ -x $autosave ]]; then
      print -u2 "tmux-hibernate: snapshotting uncommitted work ($autosave)..."
      "$autosave" || {
        print -u2 "tmux-hibernate: autosave FAILED; nothing stopped. Fix it, or rerun with TASK_AUTOSAVE=no"
        return 1
      }
    else
      print -u2 "tmux-hibernate: no $autosave here; skipping the snapshot"
    fi
  fi
  local r host name spath task agent
  local -a rows
  _tmux_all_rows; rows=("${reply[@]}")
  
  local -a to_hibernate
  for r in "${rows[@]}"; do
    [[ -n $r ]] || continue
    host=${r%%|*}
    name=${${(@s:|:)r}[2]}
    spath=${${(@s:|:)r}[6]}
    agent=${${(@s:|:)r}[7]-}
    task=$(_tmux_row_task "$r")

    if [[ $host != local ]]; then
      print -u2 "tmux-hibernate: skipping remote session '$name' on $host"
      continue
    fi
    if [[ ! -d $spath ]]; then
      print -u2 "tmux-hibernate: skipping session '$name' (directory '$spath' does not exist)"
      continue
    fi
    if [[ -n $agent ]]; then
      print -u2 "tmux-hibernate: skipping $agent agent session '$name' (agent sessions are managed via agent-status / agent-relaunch)"
      continue
    fi
    if [[ $name == *-* ]]; then
      # Either label prefix, in either registry directory (agent-tasks, or
      # agent-jobs from before the 2026-12-06 rename).
      # (Assigned, not bare: a bare `local x' of a name already local prints it,
      # and this runs once per session.)
      local maybe_label="" reg_dir="" is_agent=0
      for maybe_label in "local.task.${name%%-*}.${name#*-}" "local.job.${name%%-*}.${name#*-}"; do
        [[ -f "$HOME/Library/LaunchAgents/$maybe_label.plist" ]] && is_agent=1
        for reg_dir in "${XDG_DATA_HOME:-$HOME/.local/share}"/{agent-tasks,agent-jobs}; do
          [[ -f "$reg_dir/$maybe_label.conf" ]] && is_agent=1
        done
      done
      if (( is_agent )); then
        print -u2 "tmux-hibernate: skipping agent session '$name' (agent sessions are managed via agent-status / agent-relaunch)"
        continue
      fi
    fi
    if [[ ! -d $spath/logs ]]; then
      print -u2 "tmux-hibernate: skipping session '$name' ($spath has no logs/ directory)"
      continue
    fi
    if ! ( cd "$spath" && _task_record_cmd "$task" >/dev/null 2>&1 ); then
      print -u2 "tmux-hibernate: skipping session '$name' in $spath (no logs/$task.task or .job command record to revive)"
      continue
    fi

    to_hibernate+=("$spath"$'\t'"$task")
  done
  
  if (( dry )); then
    (( ${#to_hibernate} )) && print -rl -- "${to_hibernate[@]}"
    return 0
  fi
  if (( ${#to_hibernate} == 0 )); then
    : > "$f" 2>/dev/null
    print -u2 "tmux-hibernate: no local tasks running."
    return 0
  fi
  
  local ans
  _task_env_compat TASK_CONFIRM
  if [[ -t 0 && $REPLY != no ]]; then
    print -u2 "The following tasks will be hibernated (saved and stopped):"
    local item
    for item in "${to_hibernate[@]}"; do
      print -u2 "  ${item#*$'\t'} (in ${item%%$'\t'*})"
    done
    if ! read -q ans"?Hibernate these ${#to_hibernate} tasks? [y/N] "; then
      print -u2 ""
      return 1
    fi
    print -u2 ""
  fi

  : > "$f" || return 1
  
  local count=0
  local -x TASK_CONFIRM=no
  for item in "${to_hibernate[@]}"; do
    spath=${item%%$'\t'*}
    task=${item#*$'\t'}
    
    print -r -- "$item" >> "$f"
    print -u2 "tmux-hibernate: stopping '$task' in $spath..."
    ( cd "$spath" && tmux-stop "$task" >/dev/null 2>&1 )
    print -u2 "tmux-hibernate: saved and stopped '$task' in $spath"
    (( count++ ))
  done
  
  print -u2 "tmux-hibernate: $count tasks saved to $f. Use 'tmux-revive' to restart them."
}

# tmux-revive: restart tasks saved by tmux-hibernate. The list is then moved
# to ~/.tmux-hibernated-jobs.revived, so a second run (or the next reboot)
# does not start the same tasks again.
tmux-revive() {
  local f=~/.tmux-hibernated-jobs
  if [[ ! -f $f ]]; then
    print -u2 "tmux-revive: no hibernation file found at $f"
    return 1
  fi
  
  local spath task count=0
  while IFS=$'\t' read -r spath task; do
    [[ -n $spath ]] || continue
    if [[ ! -d $spath ]]; then
      print -u2 "tmux-revive: repo $spath no longer exists, skipping '$task'"
      continue
    fi
    
    (
      cd "$spath" || exit 1
      local -a cmd
      _task_record_cmd "$task" || {
        print -u2 "tmux-revive: could not read command record for '$task' in $spath"
        exit 1
      }
      cmd=("${reply[@]}")
      
      print -u2 "tmux-revive: reviving '$task' in $spath"
      tmux-run "$task" -- "${cmd[@]}"
    ) && (( count++ ))
  done < "$f"
  
  command mv -f -- "$f" "$f.revived" 2>/dev/null
  print -u2 "tmux-revive: revived $count tasks."
}

# ---------------------------------------------------------------------------
# launchd: background tasks owned by macOS (per-user LaunchAgents)
# ---------------------------------------------------------------------------

_launchd_guard() { [[ $OSTYPE == darwin* ]] || { print -u2 "launchd-*: macOS only"; return 1; }; }
_launchd_domain() { print -r -- "gui/$(id -u)"; }
_launchd_plist() { print -r -- "$HOME/Library/LaunchAgents/$1.plist"; }
_launchd_loaded() { launchctl print "$(_launchd_domain)/$1" >/dev/null 2>&1; }
_xml_escape() { local s=$1; s=${s//&/&amp;}; s=${s//</&lt;}; s=${s//>/&gt;}; print -r -- "$s"; }

# The repo component of a launchd label. Normally the repo slug; pin it with
# TASK_LAUNCHD_SLUG when the label must be STABLE across runs of the same thing.
#
# Why that knob exists: a label is not just an identifier, it is a row in
# macOS's Login Items ("Allow in the Background"). A per-run label therefore
# costs a "task-tee can run in the background" notification on every run and
# leaves a dead entry behind afterwards -- measured in stage 15 against the
# Background Task Management store, which keeps the entry after the agent is
# booted out and the plist deleted. The smoke suites keep per-run tokens for
# every other artefact they create (scratch trees, sessions, containers) and
# pin only this, so macOS sees one background item per suite instead of one
# per run. Nothing else should need it.
_launchd_slug() { print -r -- "${TASK_LAUNCHD_SLUG:-$(task-repo)}" }

# The label prefixes, in `reply': local.task, then local.job -- the prefix of
# every agent created before 2026-12-06, which is still found, listed and
# reused (never renamed: moving a live agent to the new prefix is a later
# stage's migration). A TASK_LAUNCHD_PREFIX of the caller's own replaces both.
_launchd_prefixes() {
  typeset -ga reply
  if [[ -n ${TASK_LAUNCHD_PREFIX-} ]]; then reply=("$TASK_LAUNCHD_PREFIX")
  else reply=(local.task local.job)
  fi
}
# Is LABEL defined on this machine: a plist, or an agent record in either
# registry directory (see _agent_tasks_dir in .agent-tasks.zsh)? Creates nothing.
_launchd_label_defined() {
  [[ -f $HOME/Library/LaunchAgents/$1.plist ]] && return 0
  local d; for d in "${XDG_DATA_HOME:-$HOME/.local/share}"/{agent-tasks,agent-jobs}; do
    [[ -f $d/$1.conf ]] && return 0
  done
  return 1
}

# launchd-label [NAME]: local.task.<repo>.<name> (override the prefix with
# TASK_LAUNCHD_PREFIX, the repo component with TASK_LAUNCHD_SLUG). A task
# defined before 2026-12-06 under local.job.<repo>.<name>, and not under the
# new label, keeps its old label: it is the same task.
launchd-label() {
  local task slug p; task=$(_task_name "$1") || return; slug=$(_launchd_slug)
  _launchd_prefixes
  if (( $#reply > 1 )) && ! _launchd_label_defined "$reply[1].$slug.$task"; then
    for p in "${reply[@]:1}"; do
      _launchd_label_defined "$p.$slug.$task" && { print -r -- "$p.$slug.$task"; return 0 }
    done
  fi
  print -r -- "$reply[1].$slug.$task"
}
# Labels of this repo's plists, from the files on disk (loaded or not), under
# every prefix (_launchd_prefixes).
_launchd_repo_labels() {
  local slug=$(_launchd_slug) p f
  _launchd_prefixes
  for p in "${reply[@]}"; do
    for f in "$HOME"/Library/LaunchAgents/"$p.$slug."*.plist(N); do print -r -- "${${f:t}%.plist}"; done
  done
}
# Where an agent's own copy of its program name lives.
#
# macOS's Background Items list shows the FILE NAME of a LaunchAgent's program,
# so every agent that runs bin/task-tee displays as "task-tee" -- ten Claude
# sessions are ten indistinguishable rows, and there is no way to tell which
# one to switch off. Measured in stage 15 (report Q1) against
# /private/var/db/com.apple.backgroundtaskmanagement: the store records the
# item's name from the program path AS WRITTEN IN THE PLIST, symlink and all,
# and does not resolve it. So each agent gets a symlink of its own, named
# <repo>-<name>, pointing at the one real task-tee.
#
# The directory is .../local.task/<label>; an agent from before 2026-12-06
# has its directory under .../local.job/<label>, which is used while it exists.
_launchd_support_dir() {
  local base="$HOME/Library/Application Support"
  if [[ ! -d $base/local.task/$1 && -d $base/local.job/$1 ]]; then
    print -r -- "$base/local.job/$1"
  else
    print -r -- "$base/local.task/$1"
  fi
}
# Unload and wait until launchd agrees, so a following bootstrap cannot race it.
_launchd_bootout() {
  _launchd_loaded "$1" || return 0
  launchctl bootout "$(_launchd_domain)/$1" 2>/dev/null
  local i; for i in {1..20}; do _launchd_loaded "$1" || return 0; sleep 0.25; done
  print -u2 "launchd: '$1' is still loaded after bootout"; return 1
}
# One-line state from `launchctl print`: running pid / last exit / not loaded.
_launchd_state() {
  local out; out=$(launchctl print "$(_launchd_domain)/$1" 2>/dev/null) || { print -r -- "not loaded"; return; }
  local pid=$(print -r -- "$out" | awk '/^\tpid = /{print $3}')
  local last=$(print -r -- "$out" | awk '/last exit code = /{print $NF}')
  local state=$(print -r -- "$out" | sed -n 's/^\tstate = //p')
  if [[ -n $pid ]]; then print -r -- "running (pid $pid)"; else print -r -- "loaded, ${state:-idle}, last exit ${last:-n/a}"; fi
}

# launchd-run NAME [--restart no|on-failure|always] [--] CMD...
# Write ~/Library/LaunchAgents/<label>.plist and load it. CMD runs through
# task-tee in the repo root, with the current PATH. --restart maps to KeepAlive:
# no -> none, on-failure -> {SuccessfulExit=false}, always -> true. Re-running
# replaces an existing definition (unload, rewrite, reload).
launchd-run() {
  _launchd_guard || return
  _task_parse_run launchd-run "$@" || return
  local task=$_task_run_task label plist root tee
  label=$(launchd-label "$task") || return; plist=$(_launchd_plist "$label")
  root=$(task-root); tee=$(_task_tee) || return
  [[ -n $_task_run_on ]] && { print -u2 "launchd-run: --on is tmux-only for now"; return 64; }
  task-init || return
  local keepalive
  case $_task_run_restart in
    no)         keepalive="" ;;
    on-failure) keepalive=$'\t<key>KeepAlive</key>\n\t<dict><key>SuccessfulExit</key><false/></dict>\n' ;;
    always)     keepalive=$'\t<key>KeepAlive</key>\n\t<true/>\n' ;;
  esac
  # The per-task program name (see _launchd_support_dir). Best effort on
  # purpose: a nicer row in a system list is worth less than the agent itself,
  # so a host where the link cannot be made still gets a working plist, and
  # says which one it fell back to rather than quietly looking different.
  local support progname prog=$tee
  support=$(_launchd_support_dir "$label"); progname="$(task-repo)-$task"
  if mkdir -p -- "$support" 2>/dev/null && ln -sfn -- "$tee" "$support/$progname" 2>/dev/null; then
    prog=$support/$progname
  else
    print -u2 "launchd-run: could not create the per-task program name at $support/$progname -- using $tee, so Login Items will show it as 'task-tee'"
  fi
  local args="" a
  for a in "$prog" "$task" "${_task_run_cmd[@]}"; do args+=$'\t\t<string>'"$(_xml_escape "$a")"$'</string>\n'; done
  _launchd_bootout "$label" || return
  mkdir -p "${plist:h}"
  # StandardOut/ErrorPath catch anything launchd or task-tee emit before the
  # per-run log opens (e.g. task-tee not found); the per-run logs are task-tee's.
  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$label</string>
	<key>ProgramArguments</key>
	<array>
${args}	</array>
	<key>WorkingDirectory</key>
	<string>$(_xml_escape "$root")</string>
	<key>EnvironmentVariables</key>
	<dict>
		<key>PATH</key>
		<string>$(_xml_escape "$PATH")</string>
		<key>TASK_RUNNER</key>
		<string>launchd</string>
	</dict>
	<key>RunAtLoad</key>
	<true/>
${keepalive}	<key>StandardOutPath</key>
	<string>$(_xml_escape "$root")/logs/$task.launchd.log</string>
	<key>StandardErrorPath</key>
	<string>$(_xml_escape "$root")/logs/$task.launchd.log</string>
</dict>
</plist>
PLIST
  plutil -lint -s "$plist" || return
  launchctl bootstrap "$(_launchd_domain)" "$plist" || return
  _task_record "$task" "at=$(_task_now)" runner=launchd "root=$root" \
    "restart=$_task_run_restart" "cmd=$(_task_quote_argv "${_task_run_cmd[@]}")"
  print -u2 "launchd-run: loaded $label  (launchd-status $task, launchd-logs $task)"
}

# launchd-ls: this repo's agents (from the plist files) and their state.
launchd-ls() {
  _launchd_guard || return
  local l; for l in $(_launchd_repo_labels); do printf '%-48s %s\n' "$l" "$(_launchd_state "$l")"; done
}

# launchd-login-ls: what EVERY local.task.* agent (all repos) will start at login:
# engine, checkout, resume mode, up/down, PAUSED, and a SHARED flag where several
# `--continue` agents would resume one checkout's newest conversation. Read-only;
# the work is in bin/launchd-login-ls (next to this file, else ~/dot_files).
launchd-login-ls() {
  _launchd_guard || return
  local helper="${${(%):-%x}:A:h}/bin/launchd-login-ls"
  [[ -x $helper ]] || helper="${ZEFR_HOME:-$HOME/dot_files}/bin/launchd-login-ls"
  python3 "$helper" "$@"
}

# launchd-status [NAME]
launchd-status() {
  _launchd_guard || return
  local task label plist; task=$(_task_name "$1") || return; label=$(launchd-label "$task"); plist=$(_launchd_plist "$label")
  if [[ ! -f $plist ]]; then print "launchd: no agent '$label'"; return 1; fi
  print "launchd: $label -> $(_launchd_state "$label")"
  print "         plist $plist"
}

launchd-logs() { task-logs "$@"; }

# launchd-stop [NAME]: unload the agent (stops it; plist kept for launchd-start).
launchd-stop() {
  _launchd_guard || return
  local task label; task=$(_task_name "$1") || return; label=$(launchd-label "$task")
  _launchd_loaded "$label" || { print -u2 "launchd-stop: '$label' is not loaded"; return 0; }
  _launchd_bootout "$label" && print -u2 "launchd-stop: unloaded $label"
}

# launchd-start [NAME]: load an existing plist again.
launchd-start() {
  _launchd_guard || return
  local task label plist; task=$(_task_name "$1") || return; label=$(launchd-label "$task"); plist=$(_launchd_plist "$label")
  [[ -f $plist ]] || { print -u2 "launchd-start: no plist for '$label' (launchd-run first)"; return 1; }
  _launchd_loaded "$label" && { print -u2 "launchd-start: '$label' is already loaded"; return 0; }
  launchctl bootstrap "$(_launchd_domain)" "$plist" && print -u2 "launchd-start: loaded $label"
}

# launchd-rm [NAME|--all]: unload and delete the plist(s).
launchd-rm() {
  _launchd_guard || return
  local -a labels
  if [[ $1 == --all ]]; then labels=($(_launchd_repo_labels)); else labels=("$(launchd-label "$1")") || return; fi
  local l plist support
  for l in "${labels[@]}"; do
    plist=$(_launchd_plist "$l")
    _launchd_bootout "$l" || continue
    if [[ -f $plist ]]; then command rm -f -- "$plist" && print -u2 "launchd-rm: removed $l"; else print -u2 "launchd-rm: no plist for $l"; fi
    # The agent's own program-name directory goes with it. Guarded on a
    # non-empty label and on the directory really being the one this file
    # builds, because this is the only `rm -rf' in the file.
    # An `if', not `[[ ]] && rm': a plist from before per-task program names
    # has no such directory, and a false test as the loop's last command made
    # launchd-rm return 1 after a complete removal (agent-rm then stopped
    # before killing the tmux session).
    support=$(_launchd_support_dir "$l")
    if [[ -n $l && $support == "$HOME/Library/Application Support/local."(task|job)"/"?* && -d $support ]]; then
      command rm -rf -- "$support"
    fi
  done
}

# ---------------------------------------------------------------------------
# Docker: isolated tasks with restart policies (any docker-compatible CLI)
# ---------------------------------------------------------------------------
# Caveat for rootless Podman: it has no daemon, so `--restart' is honoured only
# while a container is supervised by a running podman process -- it does not
# survive a reboot unless podman-restart.service or a Quadlet unit is enabled.

# Which container CLI the docker-* verbs drive.  The verb names do NOT change
# with it: the naming contract is what lets a task move between runners, and
# `docker-run' means "the container runner" here, not the Docker product.
# Rootless Podman takes every flag used below with the same meaning.
#
# The candidates, in preference order, for the lazy probe below.
typeset -ga _TASK_CTR_CANDIDATES=(docker podman)
# The single reader of the knob: every container-CLI invocation goes through it.
_task_ctr() { command "$TASK_CONTAINER_CLI" "$@"; }

# Resolve TASK_CONTAINER_CLI by REACHABILITY, lazily, once per shell.
#
# A present binary is not a working engine: a laptop with the docker CLI and no
# daemon running fails every docker-* verb with an engine error while a perfectly
# good podman sits unused two lines away.  So the test is not `command -v' but
# `<cli> info', which is the cheapest question that only a live engine can
# answer (measured on this Mac: ~90ms warm with OrbStack up, ~70ms to fail
# against an unreachable DOCKER_HOST -- cheap enough to pay once per shell).
#
# Three properties this buys, in order of how easy they are to lose:
#   - Sourcing .tasks.zsh runs NEITHER engine.  Probing at source time would put
#     an engine round-trip in the start-up path of every interactive shell.
#   - An explicitly set TASK_CONTAINER_CLI is authority and is never probed: the
#     user who pinned it has already answered the question.
#   - A failed probe is NOT cached.  Starting the engine and re-running the verb
#     must work in the same shell, so only success is remembered.
_docker_guard() {
  if [[ -n ${TASK_CONTAINER_CLI-} ]]; then
    command -v -- "$TASK_CONTAINER_CLI" >/dev/null 2>&1 \
      || { print -u2 "docker-*: container CLI '$TASK_CONTAINER_CLI' is not executable (TASK_CONTAINER_CLI)"; return 1; }
    return 0
  fi
  local c; local -a why
  for c in "${_TASK_CTR_CANDIDATES[@]}"; do
    if ! command -v -- "$c" >/dev/null 2>&1; then
      why+=("$c: not on PATH"); continue
    fi
    if command "$c" info >/dev/null 2>&1; then
      typeset -g TASK_CONTAINER_CLI=$c; return 0
    fi
    why+=("$c: on PATH but its engine did not answer \`$c info'")
  done
  print -u2 "docker-*: no working container engine -- ${(j:; :)why}." \
            "Start one, then run this again (nothing is cached until a probe succeeds)," \
            "or set TASK_CONTAINER_CLI to the CLI to use."
  return 1
}
_docker_exists() { _task_ctr container inspect "$1" >/dev/null 2>&1; }
_docker_running() { [[ $(_task_ctr container inspect -f '{{.State.Running}}' "$1" 2>/dev/null) == true ]]; }
# `ps -a' of this repo's containers: those labelled task.repo=<repo>, and
# those labelled job.repo=<repo> by a docker-run from before 2026-12-06 -- a
# container keeps the labels it was created with, so without the second query
# it would vanish from every list. Two queries because repeated label filters
# are ANDed. ARGS are more `ps' flags; a line already printed (same first
# field) is not printed twice. Fails when either query fails.
_docker_repo_ps() {
  local repo out1 out2; repo=$(task-repo)
  out1=$(_task_ctr ps -a --filter "label=task.repo=$repo" "$@") || return
  out2=$(_task_ctr ps -a --filter "label=job.repo=$repo" "$@") || return
  print -r -- "$out1"$'\n'"$out2" | command awk -F'\t' 'NF && !seen[$1]++'
}

# The image docker-run should use, decided AFTER the guard, because the default
# depends on which engine won the probe.
#
#   --image IMG        a user-supplied image is never rewritten, not even to
#                      qualify it: the user named a reference, that is the
#                      reference.  Highest precedence for the same reason.
#   $TASK_DOCKER_IMAGE  the per-machine/per-repo default.
#   built-in default   debian:stable-slim under Docker, and the SAME image
#                      fully qualified under Podman.
#
# The qualification is not cosmetic.  Podman enforces short-name resolution: an
# unqualified `debian:stable-slim' asks which registry to pull from, and in the
# detached `run -d' below there is no TTY to answer on, so the task dies on its
# first line.  docker.io/library/... is what the prompt would have resolved to.
_docker_image() {
  if [[ -n $_task_run_image ]]; then print -r -- "$_task_run_image"; return 0; fi
  if [[ -n ${TASK_DOCKER_IMAGE-} ]]; then print -r -- "$TASK_DOCKER_IMAGE"; return 0; fi
  if [[ ${TASK_CONTAINER_CLI:t} == podman* ]]; then
    print -r -- docker.io/library/debian:stable-slim
  else
    print -r -- debian:stable-slim
  fi
}

# docker-run NAME [--image IMG] [--restart no|on-failure|always] [--] CMD...
# Run CMD in a detached container named <repo>-<name>: repo mounted at /work
# (so ./logs is the same directory on both sides), task-tee bind-mounted
# read-only -- the real file, resolved through every link, never the old
# bin/job-tee wrapper, whose `exec' of its sibling would find nothing inside
# the container -- --init so stop signals reach CMD. Labels task.repo,
# task.name and task.root (job.repo, job.task and job.root before 2026-12-06;
# a container keeps the ones it was created with). --restart always becomes
# unless-stopped so docker-stop sticks. Image: --image, else $TASK_DOCKER_IMAGE,
# else the engine-appropriate default (see _docker_image).
# Extra `docker run` flags: array TASK_DOCKER_ARGS.
# Idempotent: an exited container of the same name is replaced; a running one
# is left alone (stop it first).
docker-run() {
  _docker_guard || return
  _task_parse_run docker-run "$@" || return
  local image; image=$(_docker_image) || return
  local task=$_task_run_task name root tee policy=$_task_run_restart
  name=$(task-name "$task") || return; root=$(task-root); tee=$(_task_tee) || return
  [[ -n $_task_run_on ]] && { print -u2 "docker-run: --on is tmux-only for now"; return 64; }
  task-init || return
  [[ $policy == always ]] && policy=unless-stopped
  # Optional extra flags; copied so an unset TASK_DOCKER_ARGS expands to nothing.
  local -a extra; (( ${#TASK_DOCKER_ARGS} )) && extra=("${TASK_DOCKER_ARGS[@]}")
  if _docker_exists "$name"; then
    if _docker_running "$name"; then
      print -u2 "docker-run: container '$name' is running (docker-status $task); stop it first"; return 1
    fi
    print -u2 "docker-run: replacing exited container '$name'"
    _task_ctr rm "$name" >/dev/null || return
  fi
  _task_ctr run -d --init --name "$name" \
    --label "task.repo=$(task-repo)" --label "task.name=$task" --label "task.root=$root" \
    --restart "$policy" \
    -v "$root:/work" -w /work \
    -v "${tee:A}:/usr/local/bin/task-tee:ro" \
    -e TASK_RUNNER=docker \
    "${extra[@]}" \
    "$image" task-tee "$task" "${_task_run_cmd[@]}" >/dev/null || return
  # `restart' records the policy as the USER spells it, not $policy: `always'
  # becomes `unless-stopped' on the command line, and feeding that back to a
  # later docker-run would be rejected by _task_parse_run. `image' records what
  # was RESOLVED, so a promotion without --image reproduces this run exactly.
  _task_record "$task" "at=$(_task_now)" runner=docker "root=$root" \
    "image=$image" "restart=$_task_run_restart" \
    "cmd=$(_task_quote_argv "${_task_run_cmd[@]}")"
  print -u2 "docker-run: started '$name' from $image  (docker-status $task, docker-logs $task)"
}

# docker-ls: this repo's task containers, running or not.
#
# The task column is DERIVED from the container name rather than asked of the
# engine.  `{{.Label "task.name"}}' is a Docker-only template method; Podman's
# `ps' refuses a method with arguments outright (measured, podman 6.0.1, when
# the labels were still job.*):
#
#   $ podman ps -a --filter label=job.repo=X --format 'table {{.Names}}\t{{.Label "job.task"}}'
#   NAMESError: template: ps:1:24: executing "ps" at <.Label>: Label is not a
#   method but has arguments                                        [exit 125]
#
# and `{{index .Labels "k"}}' fares no better there, so the two engines share no
# spelling for "one label".  The old pipeline ended in `tail', which took that
# 125 and handed the caller a 0 with an empty listing -- under the very engine
# this file qualifies its default image for.  Both halves are fixed here: the
# engine's status is now the function's status, and the task comes from the
# naming contract (<repo>-<task>, bare <repo> for the default task), which both
# engines agree about because .tasks.zsh is the thing that wrote the name.
docker-ls() {
  _docker_guard || return
  local repo out; repo=$(task-repo)
  out=$(_docker_repo_ps --format '{{.Names}}\t{{.Status}}\t{{.Image}}') || return
  [[ -n $out ]] || return 0
  print -r -- "$out" | command awk -F'\t' -v repo="$repo" '
    { task = ($1 == repo) ? "main" : substr($1, length(repo) + 2)
      printf "%-30s  %-10s  %-24s  %s\n", $1, task, $2, $3 }'
}

# docker-status [NAME]
docker-status() {
  _docker_guard || return
  local task name; task=$(_task_name "$1") || return; name=$(task-name "$task") || return
  if ! _docker_exists "$name"; then print "docker:  no container '$name'"; return 1; fi
  _task_ctr container inspect -f \
    'docker:  container {{.Name}} {{.State.Status}}{{if .State.Running}} (pid {{.State.Pid}}) since {{.State.StartedAt}}{{else}}, exit {{.State.ExitCode}} at {{.State.FinishedAt}}{{end}}
         image {{.Config.Image}}, restart {{.HostConfig.RestartPolicy.Name}}, restarts {{.RestartCount}}' "$name" | sed 's#container /#container #'
}

# docker-logs [NAME] [-n N] [--raw]: tail the task-tee log; --raw uses `docker logs -f` instead.
docker-logs() {
  if [[ $1 == --raw || $2 == --raw ]]; then
    _docker_guard || return
    local task name; task=$(_task_name "${${@:#--raw}[1]}") || return; name=$(task-name "$task") || return
    _task_ctr logs -f --tail 40 "$name"
  else
    task-logs "$@"
  fi
}

# docker-stop [NAME]: stop the container, keep it for docker-start.
docker-stop() {
  _docker_guard || return
  local task name; task=$(_task_name "$1") || return; name=$(task-name "$task") || return
  _docker_exists "$name" || { print -u2 "docker-stop: no container '$name'"; return 0; }
  _docker_running "$name" || { print -u2 "docker-stop: '$name' is not running"; return 0; }
  _task_ctr stop "$name" >/dev/null && print -u2 "docker-stop: stopped '$name'"
}

# docker-start [NAME]: start a stopped container again (same command and mounts).
docker-start() {
  _docker_guard || return
  local task name; task=$(_task_name "$1") || return; name=$(task-name "$task") || return
  _docker_exists "$name" || { print -u2 "docker-start: no container '$name' (docker-run first)"; return 1; }
  _docker_running "$name" && { print -u2 "docker-start: '$name' is already running"; return 0; }
  _task_ctr start "$name" >/dev/null && print -u2 "docker-start: started '$name'"
}

# docker-rm [NAME|--all]: stop (gracefully) and remove the container(s).
docker-rm() {
  _docker_guard || return
  local -a names
  if [[ $1 == --all ]]; then
    names=($(_docker_repo_ps --format '{{.Names}}'))
  else
    names=("$(task-name "$1")") || return
  fi
  local n
  for n in "${names[@]}"; do
    _docker_exists "$n" || { print -u2 "docker-rm: no container '$n'"; continue; }
    _docker_running "$n" && _task_ctr stop "$n" >/dev/null
    _task_ctr rm "$n" >/dev/null && print -u2 "docker-rm: removed '$n'"
  done
}

# docker-clean: remove this repo's exited task containers (running ones untouched).
docker-clean() {
  _docker_guard || return
  local -a names; names=($(_docker_repo_ps --filter status=exited --format '{{.Names}}'))
  (( $#names )) || { print -u2 "docker-clean: nothing to clean"; return 0; }
  _task_ctr rm "${names[@]}" >/dev/null && print -u2 "docker-clean: removed ${(j:, :)names}"
}

# ---------------------------------------------------------------------------
# task-promote: the same task, a different runner
# ---------------------------------------------------------------------------
# A promotion is a RESTART, not a migration. A live process cannot be moved
# into a container on macOS, so "promote" means: stop the task where it is,
# start the SAME command under the target runner with the SAME task name, and
# keep appending to the same ./logs/. The naming contract is what makes that
# free -- nothing renamed, no log relocated -- and the per-task record above is
# what makes it possible at all, because it is the only place the argv
# survives verbatim.
#
# Where the task is NOW is read from live state, never from the record. The
# record says where the task was last STARTED; a user who stopped it by hand,
# or started it a second way, would otherwise have their real situation
# overruled by a stale line in a file.

# Which runners hold NAME right now, in `reply'; the tmux host, when tmux is
# one of them, in _task_promote_tmux_host.
_task_promote_sources() {
  local task=$1 name host label plist
  name=$(task-name "$task") || return
  typeset -g _task_promote_tmux_host=""
  typeset -ga reply; reply=()
  # tmux counts only when the session holds a WINDOW named NAME: a plain
  # interactive session that happens to share the name is not a task, and
  # promoting must not kill it.
  if _tmux_where "$name"; then
    host=$reply[1]
    _tmux_has_window "$host" "$name" "$task" && _task_promote_tmux_host=$host
  fi
  reply=()
  [[ -n $_task_promote_tmux_host ]] && reply+=(tmux)
  if [[ $OSTYPE == darwin* ]]; then
    label=$(launchd-label "$task") && plist=$(_launchd_plist "$label")
    { [[ -f $plist ]] || _launchd_loaded "$label" } && reply+=(launchd)
  fi
  # No engine is not the same as no container: stay quiet and report nothing
  # rather than failing a tmux->launchd promotion over an unrelated daemon.
  # When docker is the TARGET, docker-run raises the engine error itself.
  _docker_guard 2>/dev/null && _docker_exists "$name" && reply+=(docker)
  return 0
}

# Is NAME still running on RUNNER? This is what --now is the answer to.
_task_promote_running() {
  local runner=$1 task=$2 name; name=$(task-name "$task") || return 1
  case $runner in
    tmux)    [[ $(_task_tmux "$_task_promote_tmux_host" display-message -p \
                    -t "=$name:$task" '#{pane_dead}' 2>/dev/null) == 0 ]] ;;
    launchd) [[ -n $(launchctl print "$(_launchd_domain)/$(launchd-label "$task")" 2>/dev/null \
                    | awk '/^\tpid = /{print $3}') ]] ;;
    docker)  _docker_running "$name" ;;
    *)       return 1 ;;
  esac
}

# The source's last exit status, when its runner knows one; empty otherwise.
# Empty is reported as "unknown" rather than as a 0 nobody measured.
_task_promote_exit() {
  local runner=$1 task=$2 name s; name=$(task-name "$task") || return
  case $runner in
    tmux)    s=$(_task_tmux "$_task_promote_tmux_host" display-message -p \
                   -t "=$name:$task" '#{pane_dead_status}' 2>/dev/null) ;;
    launchd) s=$(launchctl print "$(_launchd_domain)/$(launchd-label "$task")" 2>/dev/null \
                   | awk '/last exit code = /{print $NF}') ;;
    docker)  s=$(_task_ctr container inspect -f '{{.State.ExitCode}}' "$name" 2>/dev/null) ;;
  esac
  [[ $s == <-> ]] && print -r -- "$s"
}

# task-promote NAME [--to tmux|launchd|docker] [--image IMG] [--restart POLICY] [--now]
task-promote() {
  local usage="usage: task-promote NAME [--to tmux|launchd|docker] [--image IMG] [--restart POLICY] [--now]"
  local task to=docker image="" restart="" now=0
  [[ $# -gt 0 && $1 != -* ]] || { print -u2 "$usage"; return 64; }
  task=$(_task_name "$1") || return; shift
  while (( $# )); do
    case $1 in
      --to)      to=$2; shift 2 ;;
      --image)   image=$2; shift 2 ;;
      --restart) restart=$2; shift 2 ;;
      --now)     now=1; shift ;;
      *) print -u2 "task-promote: unknown option '$1'"; print -u2 "$usage"; return 64 ;;
    esac
  done
  case $to in
    tmux|launchd|docker) ;;
    *) print -u2 "task-promote: --to must be tmux, launchd or docker, got '$to'"; return 64 ;;
  esac

  # 1. The record -- the only thing that knows what to re-run.
  local file; file=$(_task_record_file "$task") || return
  [[ -f $file ]] || {
    print -u2 "task-promote: no record for task '$task' -- expected $file; nothing here knows what command to re-run (start it once with tmux-run/launchd-run/docker-run first)"
    return 1
  }
  local -a cmd
  _task_record_cmd "$task" || {
    print -u2 "task-promote: $file has no usable cmd= line -- cannot reconstruct the command"
    return 1
  }
  cmd=("${reply[@]}")

  # 2. Where the task actually is.
  _task_promote_sources "$task" || return
  local -a srcs; srcs=("${reply[@]}")
  local src=${srcs[1]:-none}
  if (( $#srcs > 1 )); then
    print -u2 "task-promote: task '$task' is on more than one runner (${(j:, :)srcs}) -- ambiguous; stop or remove all but one first (task-status $task)"
    return 1
  fi
  if [[ $src == $to ]]; then
    print -u2 "task-promote: task '$task' is already on $to (task-status $task)"
    return 1
  fi
  if [[ $src == tmux && $_task_promote_tmux_host != local ]]; then
    print -u2 "task-promote: task '$task' runs in tmux on $_task_promote_tmux_host, not on this machine -- promote where the task's logs are (ssh $_task_promote_tmux_host, then task-promote there)"
    return 1
  fi

  # 3. Stop the source. Its last status is read BEFORE it is taken away.
  local last=""
  if [[ $src != none ]]; then
    last=$(_task_promote_exit "$src" "$task")
    if _task_promote_running "$src" "$task" && (( ! now )); then
      print -u2 "task-promote: task '$task' is still running on $src. Promotion restarts the command from scratch under $to -- whatever this copy has in flight is lost, not carried over. Re-run with --now to stop it first."
      return 1
    fi
    # Running or already finished, the definition goes the same way: the
    # target is about to claim the name, and two definitions for one task is
    # exactly the ambiguity refused above.
    case $src in
      tmux)    TASK_CONFIRM=no tmux-stop "$task" || return ;;
      launchd) launchd-rm "$task" || return ;;
      docker)  docker-rm  "$task" || return ;;
    esac
  fi

  # 4. Record the move, then start through the target's OWN verb, so a
  #    promotion has no second copy of the start logic to drift from.
  _task_record "$task" "note=promoted $src->$to" || return
  local -a start; start=("$task")
  if [[ $to == docker ]]; then
    # --image wins over the record, which wins over _docker_image's default.
    [[ -z $image ]] && image=$(_task_record_get "$task" image 2>/dev/null)
    [[ -n $image ]] && start+=(--image "$image")
  fi
  [[ -z $restart ]] && restart=$(_task_record_get "$task" restart 2>/dev/null)
  [[ -n $restart ]] && start+=(--restart "$restart")
  start+=(-- "${cmd[@]}")
  "$to-run" "${start[@]}" || return

  # 5. The trail: what was where, what it left behind, where to look now.
  print -u2 "task-promote: '$task' promoted $src -> $to (source last exit status ${last:-unknown})"
  print -u2 "             logs continue at logs/$task.latest.log"
}

# ---------------------------------------------------------------------------
# Completion: offer task names, never session names
# ---------------------------------------------------------------------------
# The prefix rule above (<repo>-<task>) is easy to forget at the prompt, so
# <TAB> offers this repo's tasks with the prefix already stripped.  A task is
# gathered from every place one leaves a trace: tmux sessions on every host
# (the same walk as tmux-ls, so --on hosts are included), this repo's launchd
# plists, and ./logs/<name>.task records (and .job, from before 2026-12-06) --
# which also cover Docker tasks without asking a container engine, and tasks
# that are not running now.

# This repo's tasks, in the assoc _task_task_where: task -> where it was seen.
_task_task_candidates() {
  typeset -gA _task_task_where; _task_task_where=()
  local repo r host name task l f
  local -a fields
  repo=$(task-repo)
  _tmux_repo_rows                       # host|name|windows|attached|activity|path|engine
  for r in "${reply[@]}"; do
    fields=("${(@s:|:)r}"); host=$fields[1]; name=$fields[2]
    if [[ $name == $repo ]]; then task=main; else task=${name#$repo-}; fi
    _task_task_add "$task" "tmux@$host${${fields[4]:#0}:+ attached}"
  done
  if [[ $OSTYPE == darwin* ]]; then
    for l in $(_launchd_repo_labels); do _task_task_add "${l##*.}" launchd; done
  fi
  for f in "$(task-root)"/logs/*.(task|job)(N); do _task_task_add "${${f:t}%.*}" log; done
}
_task_task_add() { _task_task_where[$1]+="${_task_task_where[$1]:+, }$2"; }

# The completion itself, shared by every verb registered below.
_task_complete() {
  local i opt_arg=0 npos=0 first_pos=0
  # An option that takes a value, per the verbs' own parsers.
  local -a valued=(--on --restart --image --to --writer -n)
  # The *-run verbs: everything after `--' (or after NAME) is a command line.
  for (( i = 2; i < CURRENT; i++ )); do
    if [[ ${words[i]} == -- ]]; then
      shift $i words; (( CURRENT -= i )); _normal; return
    fi
  done
  case ${words[CURRENT-1]} in
    --on)      _task_hosts; compadd -- "${reply[@]}"; return ;;
    --restart) compadd -- no on-failure always; return ;;
    --to)      compadd -- tmux launchd docker; return ;;
    --image|--writer|-n) return 1 ;;
  esac
  # How many positional words precede the cursor?
  for (( i = 2; i < CURRENT; i++ )); do
    if (( opt_arg )); then opt_arg=0; continue; fi
    if [[ ${words[i]} == -* ]]; then (( ${valued[(Ie)${words[i]}]} )) && opt_arg=1; continue; fi
    (( npos++ )); (( first_pos )) || first_pos=$i
  done
  local verb=$service want_task_at=0
  if [[ $verb == agent-* ]]; then
    # agent-VERB ENGINE NAME
    (( npos == 0 )) && [[ $PREFIX != -* ]] && { compadd -- claude agy codex grok; return }
    want_task_at=1
  fi
  if [[ $PREFIX == -* ]]; then
    local -a opts
    case $verb in
      *-rm)                     opts=(--all) ;;
      tmux-go|tmux-take|tmux-new|tmux-peek|tmux-remote-launch) opts=(--on) ;;
      *-run)                    opts=(--restart --image --on --) ;;
      (task|job)-promote)        opts=(--to --image --restart --now) ;;
      (task|job)-logs|tmux-logs|launchd-logs|docker-logs) opts=(-n --no-follow -l) ;;
      (task|job)-recap)          opts=(--writer) ;;
    esac
    (( $#opts )) && compadd -- "${opts[@]}"
    return
  fi
  if (( npos == want_task_at )); then
    _task_task_candidates
    local -a described; local t
    for t in ${(ok)_task_task_where}; do described+=("$t:${_task_task_where[$t]}"); done
    _describe -t task-tasks "task (no '$(task-repo)-' prefix)" described
    return
  fi
  # A *-run verb with its NAME given: the rest is the command.
  if [[ $verb == *-run && $verb != agent-run && $verb != (claude|agy|codex)-run ]]; then
    shift $(( first_pos + want_task_at )) words; (( CURRENT -= first_pos + want_task_at )); _normal
  fi
}

# Registered only when the completion system is up (compinit runs before
# ~/.aliases sources this file); a plain `zsh -f' source stays silent.
if (( $+functions[compdef] )); then
  compdef _task_complete \
    tmux-{run,status,logs,stop,rm,go,take,new,peek,remote-launch,hibernate,revive} \
    launchd-{run,status,logs,stop,start,rm,label} \
    docker-{run,status,logs,stop,start,rm} \
    task-{status,logs,record,recap,note,note-context,promote,name,logfile} \
    job-{status,logs,record,recap,note,note-context,promote,name,logfile} \
    {claude,agy,codex}-{run,status,relaunch,adopt,conversations,rm} \
    agent-{run,status,relaunch,adopt,conversations,rm}
fi

# ---------------------------------------------------------------------------
# Old names (until every machine has had its live state migrated)
# ---------------------------------------------------------------------------
# Until 2026-12-06 these commands were job-*. Launchd agents, stored relaunch
# commands, other machines' checkouts (see _TASK_REMOTE_CTX_SH) and fingers
# still use those names, so each one runs its successor with the same
# arguments and adds nothing of its own -- no warning either: the callers that
# matter are agents nobody is watching. The stage that migrates the live state
# deletes this block. job-rename, job-hibernate and job-revive are defined
# beside their successors in .agent-tasks.zsh.
job-record()       { task-record "$@" }
job-recap()        { task-recap "$@" }
job-note()         { task-note "$@" }
job-note-context() { task-note-context "$@" }
job-logs()         { task-logs "$@" }
job-logfile()      { task-logfile "$@" }
job-promote()      { task-promote "$@" }
job-name()         { task-name "$@" }
job-init()         { task-init "$@" }
job-help()         { task-help "$@" }
job-ls()           { task-ls "$@" }
job-status()       { task-status "$@" }
job-repo()         { task-repo "$@" }
job-root()         { task-root "$@" }
