#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/agent-state/state-smoke.zsh -- the state files: bin/agent-state-write,
# bin/claude-launch, .agents/hooks/claude-hooks.json, bin/check-claude-launcher.
#
#   ./tests/agent-state/state-smoke.zsh      (also: make check-agent-state-tests)
#
# Every tmux call goes through tests/tasks/private-tmux (a private server in a
# short mktemp dir; this file never sets TMUX_TMPDIR).  The writer is run
# INSIDE panes of that private server, so TMUX and TMUX_PANE come from tmux
# itself; each pane script first checks that its TMUX names the private
# socket, and refuses to run otherwise.  This file unsets its own TMUX and
# TMUX_PANE before anything else.  No real agent runs: the launcher's real
# binary is always a stub (CLAUDE_REAL_BIN, with HOME pointed at a scratch
# directory as well), and the `claude' of test 6 is a two-line script.
# Payloads in payloads/ follow the examples of
# https://code.claude.com/docs/en/hooks (fetched 2026-12-09).
#
# Overrides, used once each to watch the assertions fail before the change:
#   AGENT_STATE_WRITE=PATH  CLAUDE_LAUNCH=PATH  CHECK_CLAUDE_LAUNCHER=PATH
#   AGENT_STATE_HOOKS=PATH  AGENT_STATE_GREP_DIR=DIR (test 11's grep)

emulate -L zsh
setopt no_nomatch
zmodload zsh/datetime
typeset -g WT=${0:A:h:h:h}
typeset -g FIX=${0:A:h}
typeset -g PAY=$FIX/payloads
typeset -g WRITER=${AGENT_STATE_WRITE:-$WT/bin/agent-state-write}
typeset -g LAUNCH=${CLAUDE_LAUNCH:-$WT/bin/claude-launch}
typeset -g CHECKER=${CHECK_CLAUDE_LAUNCHER:-$WT/bin/check-claude-launcher}
typeset -g HOOKS=${AGENT_STATE_HOOKS:-$WT/.agents/hooks/claude-hooks.json}
typeset -g PT=$WT/tests/tasks/private-tmux
typeset -g REAL_HOME=$HOME
typeset -gi N=0 FAILS=0
unset TMUX TMUX_PANE

pass() { (( N++ )); print "  ok   $1" }
fail() { (( N++, FAILS++ )); print "  FAIL $1"; (( $# > 1 )) && print -r -- "       ${2[1,600]}" }
check() { local m=$1; shift; if "$@" >/dev/null 2>&1; then pass "$m"; else fail "$m"; fi }
eq() { [[ $2 == "$3" ]] && pass "$1" || fail "$1" "got [$2], want [$3]" }
has() { [[ $2 == *"$3"* ]] && pass "$1" || fail "$1" "no [$3] in: $2" }
hasnt() { [[ $2 != *"$3"* ]] && pass "$1" || fail "$1" "unexpected [$3] in: $2" }

# Test 11's before-picture: checksums of live files, never contents; ~/.codex
# contributes its sorted file NAMES only.
sums() {
  local f
  for f in $REAL_HOME/.claude/settings.json $REAL_HOME/.claude/local/claude $REAL_HOME/.config/herdr/config.toml; do
    if [[ -e $f ]]; then print -r -- "${$(command shasum -a 256 < $f)%% *} ${f:t}"
    else print -r -- "missing ${f:t}"; fi
  done
  if [[ -d $REAL_HOME/.codex ]]; then
    print -r -- "${$( (cd $REAL_HOME/.codex && command find . -type f) | LC_ALL=C sort | command shasum -a 256)%% *} codex-names"
  else
    print -r -- "missing codex-names"
  fi
}
typeset -g SUMS_BEFORE; SUMS_BEFORE=$(sums)

typeset -g BASE; BASE=$(command mktemp -d /tmp/ss.XXXXXX) || exit 1
export PRIVATE_TMUX_DIR=$BASE/t
cleanup() {
  [[ -d $PRIVATE_TMUX_DIR ]] && "$PT" kill-server >/dev/null 2>&1   # the private server only
  command chmod -R u+w -- "$BASE" 2>/dev/null
  command rm -rf -- "$BASE"
}
trap cleanup EXIT INT TERM

print "agent-state state-file smoke (private tmux in $BASE)"
check "the writer exists and is executable" test -x $WRITER
check "the launcher exists and is executable" test -x $LAUNCH
check "the watcher exists and is executable" test -x $CHECKER

typeset -g HOSTSHORT; HOSTSHORT=$(uname -n); HOSTSHORT=${HOSTSHORT%%.*}

# ---------------------------------------------------------------------------
# The private server and the pane runner
# ---------------------------------------------------------------------------
# One long-lived session keeps the server up; each test's script runs in a new
# window of the session it is about, through /bin/sh (default-shell), so no
# user shell startup file is read in the pane.
"$PT" -f /dev/null new-session -d -s as-keep -x 80 -y 24 "sleep 900"
"$PT" set-option -g default-shell /bin/sh
"$PT" set-option -g remain-on-exit off
mk() {  # mk SESSION [OPTION VALUE]...
  local s=$1; shift
  "$PT" new-session -d -s $s -x 80 -y 24 "sleep 900"
  while (( $# >= 2 )); do "$PT" set-option -t "=$s:" $1 $2; shift 2; done
}
mk s-sid  @session-id sid-a  @job-id jid-a      # both: the new option wins
mk s-old  @job-id jid-b                          # the old option alone
mk s-name                                        # neither: the session name

typeset -gi RUNS=0
# inpane SESSION BODY: run BODY (sh) in a new window of SESSION and wait.
# Exported to the pane: W (the writer), PAY, B (scratch), XDG_STATE_HOME.
inpane() {
  local s=$1 body=$2 i
  (( RUNS++ ))
  local script=$BASE/c$RUNS.sh done=$BASE/c$RUNS.done
  {
    print -r -- '#!/bin/sh'
    print -r -- "case \"\${TMUX:-}\" in *'/${BASE:t}/t/'*) ;; *) echo \"refusing: TMUX is not the private server: \${TMUX:-unset}\" > '$BASE/abort'; touch '$done'; exit 1 ;; esac"
    print -r -- "W='$WRITER'; PAY='$PAY'; B='$BASE'; export XDG_STATE_HOME='$BASE/st'"
    print -r -- "$body"
    print -r -- "touch '$done'"
  } > $script
  "$PT" new-window -d -t "=$s:" "sh $script"
  for (( i = 0; i < 1200; i++ )); do [[ -e $done ]] && break; sleep 0.05; done
  [[ -e $done ]] || fail "pane script $RUNS in $s did not finish within 60 s"
}

# The steps format: one "EVENT FIXTURE" per line (FIXTURE relative to
# payloads/, or `-' for empty stdin), or "sleep N".  After each step the pane
# appends "state turn since reason" of FILE (or `none') to TRACE; every step's
# stdout is appended to $B/stdout.all and its exit status to $B/rc.all.
steps_body() {  # steps_body STEPSFILE TRACE STATEFILE
  print -r -- "while read -r ev fx; do
  case \$ev in sleep) sleep \"\$fx\"; continue ;; esac
  if [ \"\$fx\" = - ]; then in=/dev/null; else in=\"\$PAY/\$fx\"; fi
  \"\$W\" claude \"\$ev\" < \"\$in\" >> \"\$B/stdout.all\" 2>> \"\$B/stderr.all\"; echo \$? >> \"\$B/rc.all\"
  if [ -f '$3' ]; then jq -r '[.state, (.turn|tostring), (.since|tostring), (.reason // \"-\")] | join(\" \")' '$3' >> '$2'
  else echo none >> '$2'; fi
done < '$1'"
}
: > $BASE/stdout.all; : > $BASE/rc.all; : > $BASE/stderr.all
typeset -g ST=$BASE/st/agent-tasks/state

# trace_col TRACE N COL: column COL (1 state, 2 turn, 3 since, 4 reason) of line N.
trace_col() { local l; l=$(command sed -n "${2}p" $1); print -r -- ${${(s: :)l}[$3]} }

# ---------------------------------------------------------------------------
# 1, 2. The event mapping, in the order a real session fires them
# ---------------------------------------------------------------------------
print -r -- "SessionStart session-start-startup.json
UserPromptSubmit user-prompt-submit.json
sleep 1.1
PreToolUse pre-tool-use.json
PermissionRequest permission-request.json
PostToolUse post-tool-use.json
Stop stop.json
UserPromptSubmit user-prompt-submit.json
PreToolUse pre-tool-use.json
PostToolUseFailure post-tool-use-failure.json
StopFailure stop-failure.json
Notification notification-permission-prompt.json
PermissionRequest permission-request.json
Notification notification-idle-prompt.json
PreToolUse subagent-pre-tool-use.json
SessionStart session-start-compact.json
UserPromptSubmit user-prompt-submit.json
SessionStart session-start-compact.json
Stop subagent-stop.json
SessionStart session-start-fork.json
SubagentStop subagent-stop.json
SessionStart session-start-resume.json
UserPromptSubmit agent-flag-user-prompt-submit.json
SessionStart session-start-clear.json
SessionEnd session-end.json" > $BASE/steps1
inpane s-sid "$(steps_body $BASE/steps1 $BASE/trace1 $ST/sid-a.json)"
typeset -g T1=$BASE/trace1
typeset -ga S1; S1=(${(f)"$(command cut -d' ' -f1 $T1 2>/dev/null)"})
typeset -ga U1; U1=(${(f)"$(command cut -d' ' -f2 $T1 2>/dev/null)"})
# Step numbers (the sleep line writes no trace line): 1 SessionStart ... 24 SessionEnd.
eq "1  SessionStart startup: idle, turn 0" "$S1[1] $U1[1]" "idle 0"
eq "1  a permission: UserPromptSubmit, PreToolUse, PermissionRequest, PostToolUse = working, working, blocked, working" \
   "${(j:,:)S1[2,5]}" "working,working,blocked,working"
eq "1  ... then Stop: idle, turn 1" "$S1[6] $U1[6]" "idle 1"
eq "1  UserPromptSubmit counts the turn (2)" "$S1[7] $U1[7]" "working 2"
eq "1  PreToolUse, PostToolUseFailure: working" "${(j:,:)S1[8,9]}" "working,working"
eq "1  StopFailure: idle, reason failure, turn kept" "$(command sed -n 10p $T1 | command cut -d' ' -f1,2,4)" "idle 2 failure"
eq "2  Notification of another type (permission_prompt): no change" "$(command sed -n 11p $T1)" "$(command sed -n 10p $T1)"
eq "1  PermissionRequest: blocked, and the reason is gone" "$(command sed -n 12p $T1 | command cut -d' ' -f1,4)" "blocked -"
eq "2  Notification idle_prompt resets blocked to idle" "$S1[13]" idle
eq "2  a payload with agent_id (subagent PreToolUse): no change" "$(command sed -n 14p $T1)" "$(command sed -n 13p $T1)"
eq "2  SessionStart compact while idle: no change" "$(command sed -n 15p $T1)" "$(command sed -n 14p $T1)"
eq "1  UserPromptSubmit after that: working, turn 3" "$S1[16] $U1[16]" "working 3"
eq "2  SessionStart compact mid-turn: no change (still working, turn 3)" "$(command sed -n 17p $T1)" "$(command sed -n 16p $T1)"
eq "2  Stop with agent_id: no change" "$(command sed -n 18p $T1)" "$(command sed -n 17p $T1)"
eq "2  SessionStart fork (another source): no change" "$(command sed -n 19p $T1)" "$(command sed -n 18p $T1)"
eq "1  an event not in the table (SubagentStop): no change" "$(command sed -n 20p $T1)" "$(command sed -n 19p $T1)"
eq "2  SessionStart resume resets: idle, turn 0" "$S1[21] $U1[21]" "idle 0"
eq "1  agent_type without agent_id (claude --agent) still counts: working 1" "$S1[22] $U1[22]" "working 1"
eq "2  SessionStart clear resets: idle, turn 0" "$S1[23] $U1[23]" "idle 0"
eq "1  SessionEnd: ended" "$S1[24]" ended
# since: set by the rows that say so, kept by working -> working
typeset -g SINCE_UPS=$(trace_col $T1 2 3) SINCE_PRE=$(trace_col $T1 3 3) SINCE_BLK=$(trace_col $T1 4 3)
eq "1  PreToolUse while working keeps since (1.1 s later)" "$SINCE_PRE" "$SINCE_UPS"
check "1  PermissionRequest moves since (now, after the 1.1 s sleep)" test "$SINCE_BLK" -gt "$SINCE_UPS"
check "1  since is unix seconds" test "$SINCE_UPS" -gt 1700000000

# ---------------------------------------------------------------------------
# 3. The file name and the record
# ---------------------------------------------------------------------------
eq "3  @session-id names the file (both options set: the new one wins)" "$(cd $ST 2>/dev/null && print -l -- *.json)" "sid-a.json"
inpane s-old "\"\$W\" claude StopFailure < \"\$PAY/stop-failure.json\" >> \"\$B/stdout.all\"; echo \$? >> \"\$B/rc.all\""
check "3  @job-id alone names the file" test -f $ST/jid-b.json
inpane s-name "\"\$W\" claude UserPromptSubmit < \"\$PAY/user-prompt-submit.json\" >> \"\$B/stdout.all\"; echo \$? >> \"\$B/rc.all\""
check "3  no option: the session name names the file" test -f $ST/s-name.json
typeset -g R3; R3=$(command cat $ST/jid-b.json 2>/dev/null)
check "3  the record is one line of JSON" eval '[[ $(command wc -l < $ST/jid-b.json) -eq 1 ]] && jq -e . $ST/jid-b.json'
eq "3  record keys" "$(jq -r 'keys_unsorted | join(",")' <<< $R3 2>/dev/null)" "v,engine,state,since,turn,pid,source,name,host,reason"
eq "3  name, host, engine, v, source" "$(jq -r '[.name, .host, .engine, (.v|tostring), .source] | join(" ")' <<< $R3 2>/dev/null)" "s-old $HOSTSHORT claude 1 hook:claude"
eq "3  StopFailure carries reason failure" "$(jq -r .reason <<< $R3 2>/dev/null)" failure
eq "3  ... and a record without one has no reason key" "$(jq -r 'has("reason")' $ST/s-name.json 2>/dev/null)" false
eq "6  pid is null with no claude ancestor" "$(jq -r '.pid' <<< $R3 2>/dev/null)" null
# An empty session name, through a pane that does not exist.
inpane s-name "XDG_STATE_HOME=\"\$B/st3\" TMUX_PANE=%999 \"\$W\" claude Stop < \"\$PAY/stop.json\" >> \"\$B/stdout.all\"; echo \$? >> \"\$B/rc.all\""
check "3  TMUX_PANE=%999 (no such pane) writes nothing" test -z "$(command find $BASE/st3 -type f 2>/dev/null)"

# ---------------------------------------------------------------------------
# 4. Never stdout, always 0
# ---------------------------------------------------------------------------
# Restricted PATHs: everything the writer uses, minus jq or minus tmux.
mkpath() {  # mkpath DIR TOOL... : DIR holds links to each TOOL found on PATH
  local d=$1 t p; shift; command mkdir -p $d
  for t in "$@"; do p=$(whence -p $t) && command ln -sf $p $d/$t; done
}
typeset -ga TOOLS=(sh cat ps uname mkdir mv rm tr sed jq tmux env sleep touch)
mkpath $BASE/p-nojq   ${TOOLS:#jq}
mkpath $BASE/p-notmux ${TOOLS:#tmux}
# The logging tmux: records the subcommand, then goes to the private server
# through private-tmux (so it cannot reach any other server).
typeset -g TLOG=$BASE/tmux.log; : > $TLOG
command mkdir -p $BASE/p-logtmux
print -r -- "#!/bin/sh
printf '%s\n' \"\$*\" >> '$TLOG'
PATH='$PATH' PRIVATE_TMUX_DIR='$PRIVATE_TMUX_DIR' exec '$PT' \"\$@\"" > $BASE/p-logtmux/tmux
command chmod +x $BASE/p-logtmux/tmux
command mkdir -p $BASE/ro && command chmod 555 $BASE/ro
inpane s-name "
for ev in SessionStart UserPromptSubmit PreToolUse PermissionRequest PostToolUse PostToolUseFailure Notification Stop StopFailure SessionEnd; do
  \"\$W\" claude \$ev < /dev/null >> \"\$B/o4.empty\"; echo \$? >> \"\$B/r4\"
  \"\$W\" claude \$ev < \"\$PAY/invalid.json\" >> \"\$B/o4.invalid\"; echo \$? >> \"\$B/r4\"
  XDG_STATE_HOME=\"\$B/st4\" PATH=\"\$B/p-logtmux:\$PATH\" env -u TMUX_PANE \"\$W\" claude \$ev < \"\$PAY/stop.json\" >> \"\$B/o4.nopane\"; echo \$? >> \"\$B/r4\"
  XDG_STATE_HOME=\"\$B/ro\" \"\$W\" claude \$ev < \"\$PAY/stop.json\" >> \"\$B/o4.ro\"; echo \$? >> \"\$B/r4\"
  XDG_STATE_HOME=\"\$B/st4\" PATH=\"\$B/p-notmux\" \"\$W\" claude \$ev < \"\$PAY/stop.json\" >> \"\$B/o4.notmux\"; echo \$? >> \"\$B/r4\"
  XDG_STATE_HOME=\"\$B/st4\" PATH=\"\$B/p-nojq\" \"\$W\" claude \$ev < \"\$PAY/stop.json\" >> \"\$B/o4.nojq\"; echo \$? >> \"\$B/r4\"
  XDG_STATE_HOME=\"\$B/st4d\" AGENT_STATE_DEBUG=1 TMUX_PANE=%999 \"\$W\" claude \$ev < \"\$PAY/stop.json\" >> \"\$B/o4.debug\" 2>> \"\$B/e4.debug\"; echo \$? >> \"\$B/r4\"
done
\"\$W\" >> \"\$B/o4.noargs\" < /dev/null; echo \$? >> \"\$B/r4\"
\"\$W\" codex Stop >> \"\$B/o4.noargs\" < \"\$PAY/stop.json\"; echo \$? >> \"\$B/r4\""
for k in empty invalid nopane ro notmux nojq debug noargs; do
  check "4  stdout empty: $k" test -e $BASE/o4.$k -a ! -s $BASE/o4.$k
done
eq "4  exit 0 for all 72 calls (10 events x 7 cases, no args, an unknown engine)" "$(command sort -u $BASE/r4 2>/dev/null | command tr '\n' ' ')$(command wc -l < $BASE/r4 2>/dev/null | command tr -d ' ')" "0 72"
eq "4  no TMUX_PANE: the logging tmux stub saw zero calls" "$(command wc -l < $TLOG | command tr -d ' ')" 0
check "4  ... no file for no TMUX_PANE, a missing tmux, a missing jq" test -z "$(command find $BASE/st4 -type f 2>/dev/null)"
check "4  ... nothing written in the read-only directory" test -z "$(command find $BASE/ro -type f 2>/dev/null)"
check "4  AGENT_STATE_DEBUG=1 talks on stderr only" test -s $BASE/e4.debug
inpane s-name "XDG_STATE_HOME=\"\$B/st4i\" \"\$W\" claude Stop < \"\$PAY/invalid.json\" >> \"\$B/stdout.all\"; echo \$? >> \"\$B/rc.all\""
eq "4  invalid JSON on Stop still records idle (the event comes from argv)" "$(jq -r .state $BASE/st4i/agent-tasks/state/s-name.json 2>/dev/null)" idle
# The same logging stub WITH a pane: it is called, and only for display-message.
inpane s-name "PATH=\"\$B/p-logtmux:\$PATH\" XDG_STATE_HOME=\"\$B/st4l\" \"\$W\" claude Stop < \"\$PAY/stop.json\" >> \"\$B/stdout.all\"; echo \$? >> \"\$B/rc.all\""
eq "4  with a pane the writer's only tmux call is display-message" "$(command cut -d' ' -f1 $TLOG | command sort -u)" display-message
check "4  ... and the stub path wrote the file" test -f $BASE/st4l/agent-tasks/state/s-name.json

# ---------------------------------------------------------------------------
# 5. Atomic: a reader polling during 200 writes never sees a partial file
# ---------------------------------------------------------------------------
typeset -g F5=$BASE/st5/agent-tasks/state/s-name.json
(
  integer reads=0 bad=0 seen=0
  typeset c
  while [[ ! -e $BASE/stop5 ]]; do
    if [[ -e $F5 ]]; then
      seen=1
      c=$(<$F5) 2>/dev/null
      (( reads++ ))
      [[ $c == '{"v":1,'*'"state":"'(idle|working)'"'*'}' ]] || (( bad++ ))
    elif (( seen )); then
      (( bad++ ))   # it existed, then did not: not atomic
    fi
  done
  print -r -- "$reads $bad" > $BASE/r5
) &
typeset -g READER=$!
inpane s-name "i=0; while [ \$i -lt 100 ]; do
  XDG_STATE_HOME=\"\$B/st5\" \"\$W\" claude UserPromptSubmit < \"\$PAY/user-prompt-submit.json\"
  XDG_STATE_HOME=\"\$B/st5\" \"\$W\" claude Stop < \"\$PAY/stop.json\"
  i=\$((i + 1)); done"
: > $BASE/stop5; wait $READER
typeset -g R5=$(<$BASE/r5)
check "5  the reader read the file during the writes (reads: ${R5%% *})" test "${R5%% *}" -gt 0
eq "5  ... and never saw a partial, empty or vanished file" "${R5##* }" 0
eq "5  the 200 writes counted 100 turns" "$(jq -r '.turn' $F5 2>/dev/null)" 100
eq "5  no temporary file is left behind" "$(command find $BASE/st5 -name '.*' -type f | command wc -l | command tr -d ' ')" 0

# ---------------------------------------------------------------------------
# 6. pid: the nearest ancestor named claude
# ---------------------------------------------------------------------------
command mkdir -p $BASE/stub6
print -r -- "#!/bin/sh
echo \$\$ > '$BASE/stub6.pid'
XDG_STATE_HOME='$BASE/st6' '$WRITER' claude UserPromptSubmit < '$PAY/user-prompt-submit.json'
echo finished > /dev/null" > $BASE/stub6/claude
inpane s-name "sh \"\$B/stub6/claude\""
eq "6  a stub run as \`sh DIR/claude' that spawns the writer: pid is the stub's" \
   "$(jq -r .pid $BASE/st6/agent-tasks/state/s-name.json 2>/dev/null)" "$(<$BASE/stub6.pid)"

# ---------------------------------------------------------------------------
# 7. Time: median of 50 writes
# ---------------------------------------------------------------------------
print -r -- '#!/usr/bin/env -S zsh -f
zmodload zsh/datetime
local t0 i
integer us
for (( i = 0; i < 50; i++ )); do
  t0=$EPOCHREALTIME
  XDG_STATE_HOME=$B/st7 $W claude UserPromptSubmit < $PAY/user-prompt-submit.json
  us=$(( (EPOCHREALTIME - t0) * 1000000 ))
  print -r -- $us >> $B/t7
done' > $BASE/time7.zsh
inpane s-name "B=\"\$B\" W=\"\$W\" PAY=\"\$PAY\" zsh -f \"\$B/time7.zsh\""
typeset -ga T7; T7=(${(on)${(f)"$(<$BASE/t7)"}} ) 2>/dev/null
typeset -g MED=-
(( $#T7 == 50 )) && MED=$(( (T7[25] + T7[26]) / 2000.0 ))
eq "7  50 timed writes" $#T7 50
check "7  median write time is under 100 ms (median $(printf '%.1f' $MED 2>/dev/null) ms; min $(( ${T7[1]:-0} / 1000.0 )), max $(( ${T7[-1]:-0} / 1000.0 )))" \
  eval "(( $#T7 == 50 && MED < 100 ))"
print -r -- "       timing: median $(printf '%.1f' $MED 2>/dev/null) ms over $#T7 writes"

eq "4  stdout stayed empty across tests 1-7" "$(command wc -c < $BASE/stdout.all | command tr -d ' ')" 0
eq "4  every exit status in tests 1-7 was 0" "$(command sort -u $BASE/rc.all | command tr '\n' ' ')" "0 "
check "   no pane refused (all TMUX values named the private server)" test ! -e $BASE/abort

# ---------------------------------------------------------------------------
# 8. claude-launch against a stub binary (no tmux needed)
# ---------------------------------------------------------------------------
command mkdir -p $BASE/home8 $BASE/stub8
typeset -g STUB=$BASE/stub8/claude-real LOG8=$BASE/argv8
print -r -- "#!/bin/sh
{ printf 'ACTIVE=%s\n' \"\${CLAUDE_LAUNCH_ACTIVE:-}\"; printf 'PID=%s\n' \"\$\$\"
  for a in \"\$@\"; do printf 'ARG=%s\n' \"\$a\"; done; } > '$LOG8'
exit \"\${STUB_RC:-0}\"" > $STUB
command chmod +x $STUB
typeset -g HOOKS_REAL=${HOOKS:A}
# launch [VAR=VALUE...] -- ARGS: HOME is scratch and CLAUDE_REAL_BIN is the stub
# unless overridden, so the real binary can never be reached from here.
launch() {
  local -a vars; while [[ $1 != -- ]]; do vars+=($1); shift; done; shift
  command rm -f $LOG8
  env HOME=$BASE/home8 CLAUDE_REAL_BIN=$STUB "${vars[@]}" "$LAUNCH" "$@" 2> $BASE/err8
}
args8() { command sed -n 's/^ARG=//p' $LOG8 2>/dev/null | command paste -sd'|' - }
launch -- --resume ID-123 -p "hi there"; eq "8  exit 0 from the stub" $? 0
eq "8  argv: --settings HOOKS, then the caller's arguments in order" "$(args8)" "--settings|$HOOKS_REAL|--resume|ID-123|-p|hi there"
launch -- "explain this"
eq "8  a bare quoted prompt gets the flag" "$(args8)" "--settings|$HOOKS_REAL|explain this"
launch -- --settings /tmp/other.json -p x
eq "8  --settings FILE from the caller: not doubled" "$(args8)" "--settings|/tmp/other.json|-p|x"
has "8  ... and a warning on stderr" "$(<$BASE/err8)" "NOT injected"
launch -- -p x --settings=/tmp/other.json
eq "8  --settings=FILE from the caller: not doubled" "$(args8)" "-p|x|--settings=/tmp/other.json"
has "8  ... and a warning on stderr" "$(<$BASE/err8)" "NOT injected"
typeset -g sub
for sub in update mcp doctor auth agents attach auto-mode daemon gateway import install kill logs plugin plugins purge rc remote-control respawn rm self-hosted-runner setup-token stop ultrareview; do
  launch -- $sub list
  eq "8  subcommand \`$sub' reaches the stub without --settings" "$(args8)" "$sub|list"
done
launch -- --dangerously-skip-permissions daemon status
eq "8  --dangerously-skip-permissions daemon ...: untouched" "$(args8)" "--dangerously-skip-permissions|daemon|status"
launch CLAUDE_LAUNCH_ACTIVE=1 -- -p x
eq "8  CLAUDE_LAUNCH_ACTIVE inherited (a different pid): hooks still added" "$(args8)" "--settings|$HOOKS_REAL|-p|x"
typeset -g ACT=$(command sed -n 's/^ACTIVE=//p' $LOG8 2>/dev/null) SPID=$(command sed -n 's/^PID=//p' $LOG8 2>/dev/null)
check "8  ... and overwritten with the launcher's pid (= the stub's, every step execs)" test -n "$SPID" -a "$ACT" = "$SPID"
# A wrapper loop: the "real binary" is a wrapper that execs the launcher again.
print -r -- "#!/bin/sh
exec '$LAUNCH' \"\$@\"" > $BASE/stub8/loop-wrapper
command chmod +x $BASE/stub8/loop-wrapper
launch CLAUDE_REAL_BIN=$BASE/stub8/loop-wrapper -- -p x; eq "8  a wrapper loop re-enters with its own pid: exit 127" $? 127
has "8  ... saying so" "$(<$BASE/err8)" "re-entered"
command ln -sf $LAUNCH $BASE/stub8/link-to-launcher
launch CLAUDE_REAL_BIN=$BASE/stub8/link-to-launcher -- -p x; eq "8  CLAUDE_REAL_BIN resolving to the launcher: exit 127" $? 127
check "8  ... and the stub never ran" test ! -e $LOG8
command mkdir -p $BASE/copy8/bin && command cp $LAUNCH $BASE/copy8/bin/claude-launch 2>/dev/null
LAUNCH=$BASE/copy8/bin/claude-launch launch -- -p x
eq "8  a missing hooks file: the stub runs without the flag" "$(args8)" "-p|x"
has "8  ... and a warning on stderr" "$(<$BASE/err8)" "no hooks file"
launch CLAUDE_LAUNCH_SKIP=1 -- -p x
eq "8  CLAUDE_LAUNCH_SKIP=1 adds nothing" "$(args8)" "-p|x"
launch STUB_RC=42 -- -p x; eq "8  the exit status is the stub's (42)" $? 42
command mkdir -p $BASE/links8 && command ln -sf $LAUNCH $BASE/links8/claude
LAUNCH=$BASE/links8/claude launch -- -p x
eq "8  run through a symlink it still finds the hooks file" "$(args8)" "--settings|$HOOKS_REAL|-p|x"

# ---------------------------------------------------------------------------
# 9. claude-hooks.json
# ---------------------------------------------------------------------------
check "9  valid JSON" jq -e . $HOOKS
typeset -ga EVENTS=(SessionStart UserPromptSubmit PreToolUse PermissionRequest PostToolUse PostToolUseFailure Notification Stop StopFailure SessionEnd)
eq "9  registers exactly the events of the table" "$(jq -r '.hooks | keys[]' $HOOKS 2>/dev/null | LC_ALL=C command sort)" "$(print -l -- $EVENTS | LC_ALL=C command sort)"
typeset -g ev cmd
for ev in $EVENTS; do
  cmd=$(jq -r --arg e $ev '[.hooks[$e][]?.hooks[]?] | if length == 1 then .[0].command else "count \(length)" end' $HOOKS 2>/dev/null)
  eq "9  $ev: one command, \"\$HOME/dot_files/bin/agent-state-write\" claude $ev" "$cmd" "\"\$HOME/dot_files/bin/agent-state-write\" claude $ev"
  typeset -g exe=${${cmd#\"}%%\"*}; exe=${exe/\$HOME\/dot_files/$WT}
  check "9  ... which, with \$HOME/dot_files replaced by this checkout, is executable" test -n "$cmd" -a -x "$exe"
  eq "9  ... with a timeout" "$(jq -r --arg e $ev '[.hooks[$e][]?.hooks[]? | .timeout | numbers] | length' $HOOKS 2>/dev/null)" 1
done

# ---------------------------------------------------------------------------
# 10. check-claude-launcher against fixture wrappers
# ---------------------------------------------------------------------------
command mkdir -p $BASE/w10
print -r -- '#!/bin/sh
exec "$HOME/dot_files/bin/claude-launch" "$@"' > $BASE/w10/launcher
print -r -- '#!/bin/sh
exec "/opt/example/.claude/local/node_modules/.bin/claude" "$@"' > $BASE/w10/stock
print -r -- '#!/bin/sh
echo something else' > $BASE/w10/other
command ln -sf /opt/example/versions/9.9.9 $BASE/w10/second
fixsums() { (cd $BASE/w10 && command ls -lA && command shasum -a 256 launcher stock other) 2>&1 | command shasum -a 256 }
typeset -g SUM10=$(fixsums)
"$CHECKER" --wrapper $BASE/w10/launcher --second $BASE/w10/none > $BASE/o10 2>&1; eq "10 the launcher form: exit 0" $? 0
"$CHECKER" --wrapper $BASE/w10/stock --second $BASE/w10/none > $BASE/o10 2>&1; eq "10 the stock form: exit 1" $? 1
has "10 ... saying hooks are not injected" "$(<$BASE/o10)" "hooks are not injected"
"$CHECKER" --wrapper $BASE/w10/missing --second $BASE/w10/none > $BASE/o10 2>&1; eq "10 a missing wrapper: exit 2" $? 2
"$CHECKER" --wrapper $BASE/w10/other --second $BASE/w10/none > $BASE/o10 2>&1; eq "10 other text: exit 2" $? 2
"$CHECKER" --wrapper $BASE/w10/launcher --second $BASE/w10/second > $BASE/o10 2>&1; eq "10 a second install is a warning, not an error: exit 0" $? 0
has "10 ... and it is listed as a warning" "$(<$BASE/o10)" "warning: a second install"
eq "10 it modified nothing (checksums of the fixtures before and after)" "$(fixsums)" "$SUM10"

# ---------------------------------------------------------------------------
# 11. No live state touched; no test reaches a real agent binary
# ---------------------------------------------------------------------------
# Every line in tests/agent-state that names a real install path must be a
# checksum line (sums above) or a comment; and the launcher is only ever run
# through launch(), which sets CLAUDE_REAL_BIN and a scratch HOME.
typeset -g GDIR=${AGENT_STATE_GREP_DIR:-$FIX}
typeset -g HITS; HITS=$(command grep -rnE '(\.claude/local/(claude|node_modules)|\.local/bin/claude|\.local/share/claude|/bin/(codex|agy|grok)([^-a-z]|$))' $GDIR 2>/dev/null \
  | command grep -vE 'shasum|^[^:]+:[0-9]+:[[:space:]]*#|/opt/example/|for f in \$REAL_HOME/|HITS=')
eq "11 no test names a real agent binary path outside a checksum" "$HITS" ""
eq "11 every launcher run in this file goes through launch()" \
   "$(command grep -nE '"\$LAUNCH"' $GDIR/*.zsh 2>/dev/null | command grep -v 'CLAUDE_REAL_BIN=\$STUB' | command wc -l | command tr -d ' ')" 0
"$PT" kill-server >/dev/null 2>&1
eq "11 checksums of the live settings.json, the wrapper, the codex file names and the herdr config unchanged" \
   "$(sums)" "$SUMS_BEFORE"

print
if (( FAILS )); then print "agent-state state-file smoke: $FAILS of $N FAILED"; exit 1; fi
print "agent-state state-file smoke: all $N passed"
