# herdr.zsh -- the Herdr layer of the task runner and the agent commands.
# Optional: tmux is the durable layer, and everything here only reads or
# drives a running Herdr server. Sourced at the end of .tasks.zsh (from the
# checkout, ZEFR_HOME else the file's own directory). Delete this file and the
# runner still works; the callers ask `$+functions[...]' before using it.
#
# herdr-notes-sync, _task_notes_headline            the notes headline in the sidebar
# _tmux_session_herdr_tab                           which Herdr tab hosts a session
# _agent_herdr_tab, agent-herdr, herdr-revive       a Herdr tab per detached agent session
# Contract with Herdr: docs/HERDR_CONTRACT.md.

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

# herdr-revive [--no-start] [--no-attach] [ENGINE ...]
#
# After a reboot or a dead tmux server: agent-relaunch --all, then
# agent-herdr --all, for each ENGINE (default: every engine). An engine with
# nothing registered just says so. Plain tasks saved by tmux-hibernate are not
# agents and are not touched: tmux-revive brings those back.
#
# With no Herdr server running (the usual case after quitting herdr to
# hibernate), it starts one headless (`herdr server', detached, log in
# $TMPDIR/herdr-revive-server.log) and waits for it to answer. When it ends at
# a terminal and not inside Herdr, it then runs `herdr' to attach, so the tabs
# it just opened are in front of you. --no-start never starts a server (the
# old behaviour: fail without one); --no-attach stays in the shell.
herdr-revive() {
  _agent_task_guard || return
  local -i start=1 attach=1
  while [[ $1 == --* ]]; do
    case $1 in
      --no-start)  start=0 ;;
      --no-attach) attach=0 ;;
      *) print -u2 "usage: herdr-revive [--no-start] [--no-attach] [ENGINE ...]"; return 64 ;;
    esac
    shift
  done
  local -a engines; engines=("$@")
  (( $#engines )) || engines=(claude agy codex grok)
  local e; for e in "${engines[@]}"; do _agent_engine_check "$e" || return; done
  (( $+commands[herdr] )) || rehash
  (( $+commands[herdr] )) || { print -u2 "herdr-revive: no herdr on PATH"; return 1 }
  local -i started=0 i
  if ! herdr api snapshot >/dev/null 2>&1; then
    (( start )) || { print -u2 "herdr-revive: no Herdr server is running (start herdr first)"; return 1 }
    print -u2 "herdr-revive: no Herdr server; starting one (herdr server)"
    # nohup + &! so the server outlives this shell; the client attaches later.
    nohup herdr server >"${TMPDIR:-/tmp}/herdr-revive-server.log" 2>&1 </dev/null &!
    for (( i = 0; i < 20; i++ )); do
      herdr api snapshot >/dev/null 2>&1 && { started=1; break }
      sleep 0.5
    done
    (( started )) || { print -u2 "herdr-revive: the Herdr server did not answer in 10s (see ${TMPDIR:-/tmp}/herdr-revive-server.log)"; return 1 }
  fi
  local -i opened=0
  for e in "${engines[@]}"; do
    print -u2 "== $e"
    agent-relaunch "$e" --all
    agent-herdr "$e" --all && (( opened++ ))
  done
  (( opened )) || { print -u2 "herdr-revive: no agent sessions to open"; return 1 }
  # Attach only where a person is looking: a terminal, and not already in Herdr.
  if (( attach )) && [[ -t 0 && -t 1 && -z ${HERDR_PANE_ID-}${HERDR_ENV-} ]]; then
    print -u2 "herdr-revive: attaching (herdr)"
    herdr
  fi
}
