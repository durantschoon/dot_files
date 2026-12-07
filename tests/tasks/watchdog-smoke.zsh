#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/tasks/watchdog-smoke.zsh -- agent-unattended and bin/agent-watchdog.
#
#   ./tests/tasks/watchdog-smoke.zsh        (also: make check-tasks-tests)
#
# Three parts. (1) The detector, on screens copied from real panes
# (2026-12-07: agy, Claude Code, Codex), with no tmux at all. (2) The opt-in
# verb. (3) Passes of the watchdog over fake agents on a private tmux server:
# a fake agent shows a screen from a file and appends every line typed at it
# to another, so "was it nudged" is "is there a line in that file". Time is
# AGENT_WATCHDOG_NOW, so a night of ticks takes a second.
#
# The Linux code paths run everywhere (OSTYPE is set here, as in
# hibernate-smoke.zsh). The one run of the executable itself is a separate
# process and reads the real OSTYPE; on macOS it is skipped, by name.
# The user's default tmux server is compared before and after.

emulate -L zsh
setopt no_nomatch
typeset -g WT=${0:A:h:h:h}
typeset -gi N=0 FAILS=0 SKIPS=0
pass() { (( N++ )); print "  ok   $1" }
fail() { (( N++, FAILS++ )); print "  FAIL $1"; (( $# > 1 )) && print -r -- "       $2" }
skip() { (( SKIPS++ )); print "  SKIP $1  -- $2" }
assert() { local m=$1; shift; if "$@" >/dev/null 2>&1; then pass "$m"; else fail "$m"; fi }
refute() { local m=$1; shift; if "$@" >/dev/null 2>&1; then fail "$m"; else pass "$m"; fi }
has() { [[ $2 == *"$3"* ]] && pass "$1" || fail "$1" "no [$3] in: ${2[1,600]}" }
hasnt() { [[ $2 != *"$3"* ]] && pass "$1" || fail "$1" "[$3] is in: ${2[1,600]}" }
is() { [[ $2 == "$3" ]] && pass "$1" || fail "$1" "expected [$3], got [$2]" }

typeset -g REAL_OSTYPE=$OSTYPE
typeset -g DEFAULT_BEFORE; DEFAULT_BEFORE=$(env -u TMUX_TMPDIR -u TMUX tmux list-sessions -F '#{session_name}' 2>/dev/null | sort)
typeset -g BASE; BASE=$(mktemp -d /tmp/wd.XXXX) || exit 1      # short: tmux socket paths
cleanup() {
  TMUX_TMPDIR=$BASE/t tmux kill-server 2>/dev/null
  command rm -rf -- "$BASE"
}
trap cleanup EXIT INT TERM

mkdir -p "$BASE"/{t,bin,home} "$BASE/home/.local/share" "$BASE/home/.local/state"
# ZDOTDIR too: the executable is a login zsh, and must not read the user's own
# zsh files (measured: with only HOME moved it sourced ~/.config/zsh/.zprofile).
export ZDOTDIR=$BASE/home
export HOME=$BASE/home XDG_DATA_HOME=$BASE/home/.local/share XDG_STATE_HOME=$BASE/home/.local/state
export TMUX_TMPDIR=$BASE/t TASK_AUTOSAVE=no NO_COLOR=1 AGENT_RELAUNCH_SETTLE=1
export MR_AGENTS_FILE=$BASE/agents.org MR_AGENTS_HOST=testhost
unset TMUX TMUX_PANE AGENT_WATCHDOG_NOW AGENT_WATCHDOG_IDLE_MINUTES AGENT_WATCHDOG_NUDGE
typeset -g OSTYPE=linux-gnu

# The fake agent: show SCREEN, then record what is typed, a line at a time.
print -r -- '#!/bin/sh
cat "$1"
while IFS= read -r line; do printf "%s\n" "$line" >> "$2"; done' > "$BASE/bin/fake-agent"
chmod +x "$BASE/bin/fake-agent"

source "$WT/.tasks.zsh" || exit 1
source "$WT/.agent-tasks.zsh" || exit 1
source "$WT/bin/agent-watchdog" || exit 1
typeset -g REG; REG=$(_agent_tasks_dir); typeset -g LOG=$(_agent_watchdog_log)

# ---------------------------------------------------------------------------
print "==> 1. the detector, on real screens"
# ---------------------------------------------------------------------------
typeset -g RULE='──────────────────────────────────────────────────'
typeset -g AGY_HALT="● Explored 1 file (PROMPT-TEMPLATE.md)
● Ran 3 commands (python3 -c ' import ... ×3) (ctrl+o to expand)

⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 4h22m55s.
Error ID: 7f3829d7-9e6e-44d5-a21b-91cd35c5a135-248

$RULE
>
$RULE
? for shortcuts                                  auto · Gemini 4 Carbon · medium"
typeset -g AGY_HALT_WRAPPED="● Explored 1 file (SKILL.md)

⚠ Individual quota reached. Please upgrade your subscription to increase your
limits. Resets in 4h15m17s.
Error ID: 4e2c13f9-af4a-4866-aa92-3f762c618dd4-132

$RULE
>
$RULE
? for shortcuts"
typeset -g AGY_BUSY="● Edited 1 file (STRUCTURE.md) (ctrl+o to expand)
⢿  1/5 steps · Editing files...
  ⎿  ✓ Check overnight commits and sibling sessions
     ● Update medium-priority protocol and index docs
$RULE
>
$RULE
esc to cancel"
typeset -g AGY_DIALOG="git -C /root/Repos/x commit -m \"chore(inbox): rotate\" -- inbox/allowed_signers
Run this command?
> 1. Yes, run command
  2. Yes, and always allow in this conversation
  4. No, cancel
  ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command
esc to cancel                                     auto · Gemini 4 Carbon · medium"
typeset -g CLAUDE_DONE="● All 41 checks pass and the branch is merged.

✻ Sautéed for 13m 26s · done Saturday 2:37 PM
$RULE
❯
$RULE
  ⏵⏵ auto mode on (shift+tab to cycle)"
typeset -g CLAUDE_LIMIT="● Bash(make check)
  ⎿  ok
  ⎿  You've hit your 5-hour limit · resets 8:40pm (America/New_York)

$RULE
❯
$RULE
  ⏵⏵ auto mode on (shift+tab to cycle)"
typeset -g CLAUDE_AUTO="  ⎿  You've hit your 5-hour limit · resets 12:50am (America/New_York)
  Usage limit reached · continuing automatically at 12:50am · esc to cancel
$RULE
❯
$RULE
  ⏵⏵ auto mode on (shift+tab to cycle)"
typeset -g CLAUDE_API="● Read(bin/homebase)
  ⎿  API Error: 529 {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}

$RULE
❯
$RULE
  ⏵⏵ auto mode on (shift+tab to cycle)"
typeset -g CLAUDE_BUSY="● Bash(make check)
✻ Thinking… (2m 13s · ↓ 1.2k tokens · esc to interrupt)
$RULE
❯
$RULE
  ⏵⏵ auto mode on (shift+tab to cycle)"
typeset -g CODEX_DIALOG="⚠ Heads up, you have less than 25% of your 5h limit left. Run /status for a
  breakdown.
  Would you like to run the following command?
  \$ git worktree remove /tmp/x && git branch -d clarify
› 1. Yes, proceed (y)
  2. Yes, and don't ask again for commands that start with \`git branch -d\` (p)
  3. No, and tell Codex what to do differently (esc)
  Press enter to confirm or esc to cancel"
typeset -g CODEX_HEADS_UP="• Merged, and the autosave ran.
⚠ Heads up, you have less than 25% of your 5h limit left. Run /status for a
  breakdown.
› Ask Codex to do anything
  GPT-6.1 Terra medium · ~/Repos/x · Ask what comes next
  ← for agents · ? for shortcuts"
typeset -g CODEX_LIMIT="• Running the gates now.
■ You've hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro) or try again in 3 days 2 hours 5 minutes.
› Ask Codex to do anything
  GPT-6.1 Terra medium · ~/Repos/x
  ← for agents · ? for shortcuts"
typeset -g PROSE="● The first run hit a rate limit and an API timeout; I retried and the
  suite passed. Nothing is left to do.
$RULE
❯
$RULE
  ⏵⏵ auto mode on (shift+tab to cycle)"
typeset -g STALE="⚠ Individual quota reached. Please upgrade your subscription. Resets in 5m0s.
> continue
● one
● two
● three
● four
● five
● six
● seven
● eight, and done.
$RULE
>
$RULE
? for shortcuts"
typeset -g GENERIC="● Fetching the index
✕ Request failed: the connection timed out
$RULE
>
$RULE
? for shortcuts"
typeset -g NO_PROMPT="Loading the session
please wait"

verdict() { _watchdog_verdict "$1" "${2:-2}"; print -r -- "$REPLY" }
is "agy at a quota notice is halted"                  "$(verdict "$AGY_HALT")" halted
_watchdog_verdict "$AGY_HALT" 2
has "… and the notice is the reason"                  "$reply[1]" "Individual quota reached"
is "… with the wait it states (4h22m55s)"             "$reply[2]" 15775
is "the same with text typed at the prompt is a draft" "$(verdict "$AGY_HALT" 9)" draft
_watchdog_verdict "$AGY_HALT_WRAPPED" 2
is "a notice the CLI wrapped is still halted"         "$REPLY" halted
is "… and its wait is read across the wrap"           "$reply[2]" 15317
is "agy working is busy"                              "$(verdict "$AGY_BUSY")" busy
is "agy asking to run a command is a dialog"          "$(verdict "$AGY_DIALOG" 0)" dialog
is "claude done is at its prompt, nothing wrong"      "$(verdict "$CLAUDE_DONE")" prompt
_watchdog_verdict "$CLAUDE_LIMIT" 2
is "claude at its limit notice is halted"             "$REPLY" halted
is "… a clock time is not a stated wait"              "$reply[2]" 0
is "claude that will continue by itself is auto"      "$(verdict "$CLAUDE_AUTO")" auto
is "claude at an API error is halted"                 "$(verdict "$CLAUDE_API")" halted
is "claude thinking is busy"                          "$(verdict "$CLAUDE_BUSY")" busy
is "codex asking for permission is a dialog"          "$(verdict "$CODEX_DIALOG" 12)" dialog
is "codex's low-limit heads-up is not a halt"         "$(verdict "$CODEX_HEADS_UP")" prompt
_watchdog_verdict "$CODEX_LIMIT" 2
is "codex at its usage limit is halted"               "$REPLY" halted
is "… with the wait it states, days included"         "$reply[2]" $(( 3 * 86400 + 2 * 3600 + 5 * 60 ))
is "a summary that mentions a rate limit is not a halt" "$(verdict "$PROSE")" prompt
is "a notice eight lines of work ago is history"      "$(verdict "$STALE")" prompt
is "a notice mark with a failure word is halted"      "$(verdict "$GENERIC")" halted
is "a screen with no prompt is unknown"               "$(verdict "$NO_PROMPT")" unknown
is "the executable agrees, in the C locale" \
  "$(print -r -- "$AGY_HALT" | LC_ALL=C zsh -f "$WT/bin/agent-watchdog" --classify 2 | head -n 1 | cut -c1-40)" \
  "halted: ⚠ Individual quota reached. Pl"
has "… and through its own first line" \
  "$(print -r -- "$CODEX_DIALOG" | "$WT/bin/agent-watchdog" --classify 12 2>&1)" "dialog: "

# ---------------------------------------------------------------------------
print "==> 2. agent-unattended"
# ---------------------------------------------------------------------------
# agent TASK SCREEN: a registered agent in a checkout of its own (recovery
# resumes one conversation per checkout), showing SCREEN, started.
typeset -gA LABEL NAME ROOT
agent() {
  local task=$1 root=$HOME/r$1
  mkdir -p "$root" && git -C "$root" init -q
  ROOT[$task]=$root
  LABEL[$task]=$(cd -q "$root" && launchd-label $task); NAME[$task]=$(cd -q "$root" && task-name $task)
  print -r -- "$2" > "$BASE/screen.$task"
  _agent_conf_save $LABEL[$task] claude $task $NAME[$task] "$root" \
    "export TMUX_TMPDIR=$BASE/t; tmux has-session -t '=$NAME[$task]' 2>/dev/null || tmux new-session -d -x 200 -y 50 -s '$NAME[$task]' '$BASE/bin/fake-agent $BASE/screen.$task $BASE/typed.$task'; tmux set-option -t '$NAME[$task]' @agent-task-engine claude"
  sh -c "$(_agent_agent_relaunch_cmd $LABEL[$task])" >/dev/null 2>&1
}
optin() { local task=$1; shift; ( cd -q "$ROOT[$task]" && claude-unattended $task "$@" ) }
marker() { print -r -- "$REG/$LABEL[$1].unattended" }
field() { _agent_conf_get "$(marker $1)" $2 }
typed() { [[ -f $BASE/typed.$1 ]] && print -r -- "$(<$BASE/typed.$1)" }
wait_typed() { local i; for i in {1..40}; do [[ -s $BASE/typed.$1 ]] && (( $(wc -l < $BASE/typed.$1) >= ${2:-1} )) && return 0; sleep 0.25; done; return 1 }
# tick [MINUTES]: one pass, MINUTES after the suite started.
typeset -gi T0=$EPOCHSECONDS
tick() { AGENT_WATCHDOG_NOW=$(( T0 + ${1:-0} * 60 )) _watchdog_pass 2>&1 }

mkdir -p "$HOME/rnone" && git -C "$HOME/rnone" init -q
typeset -g OUT; OUT=$(cd -q "$HOME/rnone" && claude-unattended ghost 2>&1); typeset -gi RC=$?
is "an agent that is not registered cannot be opted in" $RC 1
has "… and it says so"                                "$OUT" "no registered claude agent 'ghost'"

agent w1 "${AGY_HALT/4h22m55s/30m0s}"
assert "fixture: w1 is up"                            tmux has-session -t "=$NAME[w1]"
OUT=$(agent-unattended 2>&1)
has "with nobody opted in the list says so"           "$OUT" "no agent is opted in"
OUT=$(optin w1 --hours 2 --nudges 2 --relaunches 1 2>&1); RC=$?
is "claude-unattended w1 exits 0"                     $RC 0
has "… says until when"                               "$OUT" "$NAME[w1] is unattended until "
has "… and how to stop"                               "$OUT" "agent-unattended claude --off w1"
has "… and that no timer runs here (not the homebase)" "$OUT" "this machine is not the homebase"
assert "the opt-in is a file beside the definition"   test -f "$(marker w1)"
is "… with the budgets given"                         "$(field w1 max_nudges)/$(field w1 max_relaunches)" "2/1"
assert "… lapsing two hours on"                       test $(( $(field w1 until) - T0 )) -ge 7200 -a $(( $(field w1 until) - T0 )) -le 7260
OUT=$(agent-unattended 2>&1)
has "the list shows it"                               "$OUT" "$NAME[w1] [claude]  until "
has "… with what is spent"                            "$OUT" "nudged 0/2, relaunched 0/1"
has "agent-status shows it too"                       "$(cd -q "$ROOT[w1]" && agent-status claude w1 2>&1)" "unattended: until "
OUT=$(optin w1 --hours 0 2>&1); is "--hours 0 is refused"           $? 64
OUT=$(optin w1 --forever 2>&1); is "an unknown option is refused"   $? 64
OUT=$(cd -q "$ROOT[w1]" && claude-unattended --off w1 2>&1)
has "--off says the agent is attended again"          "$OUT" "is attended again"
refute "… and removes the file"                       test -e "$(marker w1)"

# ---------------------------------------------------------------------------
print "==> 3. passes"
# ---------------------------------------------------------------------------
print "  -- an agent that was not opted in"
OUT=$(tick 600)
is "a pass with nobody opted in says nothing"         "$OUT" ""
refute "… and types nothing at a halted agent"        test -e "$BASE/typed.w1"

print "  -- halted on a quota that states its wait (30m)"
optin w1 --hours 2 --nudges 2 --relaunches 1 >/dev/null 2>&1
OUT=$(tick 0)
is "the first pass does nothing yet"                  "$OUT" ""
has "… and records when a nudge is due"               "$(field w1 last)" "a nudge is due at "
tick 20 >/dev/null
refute "20 minutes idle is not enough: the notice said 30" test -e "$BASE/typed.w1"
is "… and the unchanged decision is logged once"      "$(command grep -c "$NAME[w1] halted" "$LOG")" 1
OUT=$(AGENT_WATCHDOG_NOW=$(( T0 + 32 * 60 )) _watchdog_pass --dry-run 2>&1)
has "a dry run says what it would type"               "$OUT" "would type \"continue\" (1 of 2)"
refute "… and types nothing"                          test -e "$BASE/typed.w1"
is "… and spends nothing"                             "$(field w1 nudges)" 0
OUT=$(tick 32)
has "past the stated wait the pass reports a nudge"   "$OUT" "$NAME[w1]: halted (⚠ Individual quota reached"
has "… as the first of two"                           "$OUT" "typed \"continue\" (1 of 2)"
assert "the agent received it"                        wait_typed w1
is "… as one line: continue"                          "$(typed w1)" "continue"
is "the nudge is counted"                             "$(field w1 nudges)/$(field w1 streak)" "1/1"
tick 33 >/dev/null     # sees the screen the nudge left; the wait starts again, doubled (40m)
tick 70 >/dev/null
is "37 minutes later the doubled wait is not over"    "$(typed w1)" "continue"
tick 75 >/dev/null
assert "42 minutes later it is nudged again"          wait_typed w1 2
is "… the second of two"                              "$(field w1 nudges)" 2
tick 76 >/dev/null; OUT=$(tick 119)
is "with the budget spent nothing more is typed"      "$(wc -l < $BASE/typed.w1 | tr -d ' ')" 2
has "… and it says it gave up"                        "$(field w1 last)" "nudged 2 times already: GAVE UP"
has "the log has each thing it did"                   "$(<$LOG)" "typed \"continue\" (2 of 2)"
OUT=$(tick 121)
has "after its two hours the opt-in is removed"       "$OUT" "its unattended time is up: opt-in removed"
refute "… the file is gone"                           test -e "$(marker w1)"

print "  -- the screens that are left alone"
agent w2 "$AGY_HALT";     optin w2 >/dev/null 2>&1
agent w3 "$CODEX_DIALOG"; optin w3 >/dev/null 2>&1
agent w4 "$CLAUDE_DONE";  optin w4 >/dev/null 2>&1
agent w5 "$CLAUDE_AUTO";  optin w5 >/dev/null 2>&1
agent w6 "$CLAUDE_BUSY";  optin w6 >/dev/null 2>&1
tmux send-keys -t "=$NAME[w2]:" -l "half a thought"       # typed, not sent
sleep 0.5
tick 0 >/dev/null; OUT=$(tick 660)                        # 11 hours idle
is "eleven idle hours later nothing was done"         "$OUT" ""
has "text typed at the prompt: left alone"            "$(field w2 last)" "something is typed at its prompt: left alone"
has "a permission dialog: left alone"                 "$(field w3 last)" "waiting at a question or permission dialog: left alone"
has "a finished agent: left alone"                    "$(field w4 last)" "idle at its prompt with no error above it"
has "a CLI that resumes by itself: left alone"        "$(field w5 last)" "its CLI will continue by itself: left alone"
has "a working agent: left alone"                     "$(field w6 last)" "working"
refute "none of them was typed at" eval 'test -e $BASE/typed.w2 -o -e $BASE/typed.w3 -o -e $BASE/typed.w4 -o -e $BASE/typed.w5 -o -e $BASE/typed.w6'

print "  -- PAUSED, hibernating, a table that cannot be read"
agent w7 "$CLAUDE_API"; optin w7 >/dev/null 2>&1
tick 0 >/dev/null
print -r -- "# BEGIN MR-AGENTS
| host | session | desired_state | notes |
|------+---------+---------------+-------|
| testhost | $NAME[w7] | PAUSED | |
# END MR-AGENTS" > "$MR_AGENTS_FILE"
tick 60 >/dev/null
refute "a PAUSED agent is not nudged"                 test -e "$BASE/typed.w7"
has "… and the reason is recorded"                    "$(field w7 last)" "PAUSED in the mr-agents table: left alone"
tmux kill-session -t "=$NAME[w7]"
tick 61 >/dev/null
refute "a PAUSED agent whose session is missing stays down" tmux has-session -t "=$NAME[w7]"
is "… and no relaunch is spent"                       "$(field w7 relaunches)" 0
print -r -- "not a table" > "$MR_AGENTS_FILE"
tick 62 >/dev/null
refute "an unreadable table blocks recovery"          tmux has-session -t "=$NAME[w7]"
has "… and the reason is recorded"                    "$(field w7 last)" "cannot read the mr-agents table: left alone"
command rm -f -- "$MR_AGENTS_FILE"
: > "$REG/.hibernating"
tick 63 >/dev/null
refute "a hibernating machine relaunches nothing"     tmux has-session -t "=$NAME[w7]"
has "… and the reason is recorded"                    "$(field w7 last)" "the machine is hibernating: left alone"
command rm -f -- "$REG/.hibernating"

print "  -- a missing session"
OUT=$(tick 64)
has "the pass reports the relaunch"                   "$OUT" "$NAME[w7]: session was missing: relaunched (1 of 3)"
assert "… and the session is back"                    tmux has-session -t "=$NAME[w7]"
is "… counted"                                        "$(field w7 relaunches)" 1
date '+%Y-%m-%dT%H:%M:%S%z' > "$REG/$LABEL[w7].ended"    # as the wrapper writes on a quit
tmux kill-session -t "=$NAME[w7]"
OUT=$(tick 65)
refute "an agent that quit cleanly is left down"      tmux has-session -t "=$NAME[w7]"
assert "… its quit note is still there"               test -e "$REG/$LABEL[w7].ended"
has "… and the reason is recorded"                    "$(field w7 last)" "quit cleanly at "
command rm -f -- "$REG/$LABEL[w7].ended"
OUT=$(tick 65)
has "without the note it is a missing session again"  "$OUT" "$NAME[w7]: session was missing: relaunched (2 of 3)"
# An agent that cannot come back: its relaunch command fails every time.
agent w8 "$CLAUDE_DONE"; optin w8 --relaunches 2 >/dev/null 2>&1
tmux kill-session -t "=$NAME[w8]"
_agent_conf_save $LABEL[w8] claude w8 $NAME[w8] "$ROOT[w8]" "exit 7"
OUT=$(tick 66)
has "a relaunch that fails is reported as such"       "$OUT" "relaunch 1 of 2 did not bring it back"
tick 67 >/dev/null; OUT=$(tick 68)
is "after its budget no third relaunch is tried"      "$(field w8 relaunches)" 2
has "… and it says it gave up"                        "$(field w8 last)" "relaunched 2 times already: GAVE UP"

print "  -- the opt-in follows the agent"
command rm -f -- "$REG/$LABEL[w8].conf"
OUT=$(tick 69)
has "an agent that is no longer registered loses its opt-in" "$OUT" "is no longer a registered agent: opt-in removed"
refute "… the file is gone"                           test -e "$(marker w8)"
_agent_marker_follow $LABEL[w6] local.task.rw6.renamed 0
assert "task-rename carries the opt-in to the new label" test -f "$REG/local.task.rw6.renamed.unattended"
command mv -f -- "$REG/local.task.rw6.renamed.unattended" "$(marker w6)"
( cd -q "$ROOT[w6]" && AGENT_TASK_CONFIRM=no claude-rm w6 ) >/dev/null 2>&1
refute "agent-rm removes it"                          test -e "$(marker w6)"

print "  -- the executable, as the tick runs it"
if [[ $REAL_OSTYPE == darwin* ]]; then
  skip "the executable relaunches a missing session" "a separate process reads the real OSTYPE, and on macOS agent-relaunch lists launchd agents, which this suite does not install"
else
  tmux kill-session -t "=$NAME[w7]"
  OUT=$(AGENT_WATCHDOG_NOW=$(( T0 + 70 * 60 )) "$WT/bin/agent-watchdog" 2>&1); RC=$?
  is "agent-watchdog exits 0"                         $RC 0
  has "… and reports the relaunch"                    "$OUT" "$NAME[w7]: session was missing: relaunched (3 of 3)"
  assert "… and the session is back"                  tmux has-session -t "=$NAME[w7]"
fi

cleanup; trap - EXIT
typeset -g DEFAULT_AFTER; DEFAULT_AFTER=$(env -u TMUX_TMPDIR -u TMUX tmux list-sessions -F '#{session_name}' 2>/dev/null | sort)
[[ $DEFAULT_BEFORE == $DEFAULT_AFTER ]] && pass "the user's default tmux server is untouched" \
  || fail "the user's default tmux server CHANGED" "$(diff <(print -r -- $DEFAULT_BEFORE) <(print -r -- $DEFAULT_AFTER))"
print "watchdog-smoke: $(( N - FAILS ))/$N passed, $SKIPS skipped"
(( FAILS == 0 ))
