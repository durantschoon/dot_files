#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/agent-state/reader-smoke.zsh -- bin/agent-state-probe reads the state
# records (stage 45): the `record' field, the `blocked' verdict, stale and
# stranded records, --stuck-after, the file key, the engine from a record,
# and the harness rule.
#
#   ./tests/agent-state/reader-smoke.zsh     (also: make check-agent-state-tests)
#
# Every tmux call goes through tests/tasks/private-tmux (a private server in a
# short mktemp dir; this file never sets TMUX_TMPDIR, and unsets its own TMUX
# and TMUX_PANE first).  The agents are tests/agent-state/reader-agent/claude,
# a script run as `sh DIR/claude': no real agent is started.  Records are
# written by this file (invented names) or by the real writer run INSIDE a
# pane of the private server (tests 11, 14), always into a scratch state
# directory under this run's mktemp dir, passed with --state-dir.
# AGENT_STATE_PROBE_HARNESS is exported and AGENT_STATE_DIR unset, so a probe
# run without --state-dir reads no records at all (test 18).
#
# AGENT_STATE_PROBE=PATH runs the suite against another probe (used once to
# watch the new assertions fail on the probe of the base commit).  A probe
# that rejects --state-dir or --stuck-after (exit 2) is re-run without them,
# so the assertions the base signals alone satisfy can be seen green there.

emulate -L zsh
setopt no_nomatch
zmodload zsh/datetime
typeset -g WT=${0:A:h:h:h}
typeset -g FIX=${0:A:h}
typeset -g PROBE=${AGENT_STATE_PROBE:-$WT/bin/agent-state-probe}
typeset -g WRITER=$WT/.agents/hooks/agent-state-write
typeset -g PAY=$FIX/payloads
typeset -g AG=$FIX/reader-agent/claude
typeset -g PT=$WT/tests/tasks/private-tmux
typeset -g REAL_HOME=$HOME
typeset -gi N=0 FAILS=0
export AGENT_STATE_PROBE_HARNESS=1
unset TMUX TMUX_PANE AGENT_STATE_DIR

pass() { (( N++ )); print "  ok   $1" }
fail() { (( N++, FAILS++ )); print "  FAIL $1"; (( $# > 1 )) && print -r -- "       ${2[1,600]}" }
check() { local m=$1; shift; if "$@" >/dev/null 2>&1; then pass "$m"; else fail "$m"; fi }
eq() { [[ $2 == "$3" ]] && pass "$1" || fail "$1" "got [$2], want [$3]" }
has() { [[ $2 == *"$3"* ]] && pass "$1" || fail "$1" "no [$3] in: $2" }
hasnt() { [[ $2 != *"$3"* ]] && pass "$1" || fail "$1" "unexpected [$3] in: $2" }
like() { [[ $2 == ${~3} ]] && pass "$1" || fail "$1" "got [$2], want pattern [$3]" }

# Test 17's before-picture: checksums of live files, never contents; ~/.codex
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

typeset -g BASE; BASE=$(command mktemp -d /tmp/rs.XXXXXX) || exit 1
export PRIVATE_TMUX_DIR=$BASE/t
typeset -g OTHER_PID=
cleanup() {
  [[ -n $OTHER_PID ]] && kill $OTHER_PID 2>/dev/null
  [[ -d $PRIVATE_TMUX_DIR ]] && "$PT" kill-server >/dev/null 2>&1   # the private server only
  command rm -rf -- "$BASE"
}
trap cleanup EXIT INT TERM

print "agent-state reader smoke (private tmux in $BASE)"
check "the probe exists and is executable" test -x $PROBE
check "the writer exists and is executable" test -x $WRITER

# The logging tmux of test 15: records the subcommand, then hands the call to
# private-tmux (so even this wrapper cannot reach the live server).
typeset -g TLOG=$BASE/tmux.log
print -r -- "#!/bin/sh
printf '%s\n' \"\$1\" >> '$TLOG'
exec '$PT' \"\$@\"" > $BASE/logtmux
command chmod +x $BASE/logtmux

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
# dsum DIR: a checksum of DIR's listing (names, modes, sizes, mtimes) and of
# every file's contents.  Reading never changes it; any write would.
dsum() {
  [[ -d $1 ]] || { print -r -- absent; return }
  ( cd $1 && command ls -lAnR . && command find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort ) \
    | command shasum -a 256
}
# P STATEDIR OUT [ARGS...]: one probe run against the private server, Herdr
# off, a 1 s window, the records in STATEDIR (which must be under $BASE).
# Counts runs, state directories outside $BASE, and runs after which STATEDIR
# was not byte-identical (test 15).
typeset -gi RUNS=0 DIRTY=0 BAD_SD=0 RETRIED=0 RC_BAD=0
P() {
  local sd=$1 out=$2 before; shift 2
  [[ $sd == $BASE/* ]] || (( BAD_SD++ ))
  before=$(dsum $sd)
  "$PROBE" --tmux $BASE/logtmux --herdr none --window 1 --state-dir $sd "$@" > $out 2> $out.err
  local rc=$?
  if (( rc == 2 )); then   # a probe without the new flags: re-run without them
    (( RETRIED++ ))
    local -a rest=() ; local i
    for (( i = 1; i <= $#; i++ )); do
      if [[ ${@[i]} == --stuck-after ]]; then (( i++ )); continue; fi
      rest+=(${@[i]})
    done
    "$PROBE" --tmux $BASE/logtmux --herdr none --window 1 $rest > $out 2> $out.err
    rc=$?
  fi
  (( rc == 0 )) || (( RC_BAD++ ))
  [[ $(dsum $sd) == "$before" ]] || (( DIRTY++ ))
  (( RUNS++ ))
  return $rc
}
# J FILE SESSION KEY: one field of one session from --json output ("-" for null).
J() {
  command jq -r --arg s "$2" --arg k "$3" \
    'select(.session == $s) | .[$k] | if . == null then "-" else tostring end' $1 2>/dev/null
}
# rec DIR KEY STATE SINCE PID [ENGINE]: an invented record, as the writer
# would write it.
rec() {
  command mkdir -p $1
  print -r -- "{\"v\":1,\"engine\":\"${6:-claude}\",\"state\":\"$3\",\"since\":$4,\"turn\":1,\"pid\":$5,\"source\":\"hook:claude\",\"name\":\"$2\",\"host\":\"testhost\"}" > $1/$2.json
}
# agent SESSION MODE [ENGINE] [FIFO]: a fake agent in its own session; waits
# for its pid file.
agent() {
  "$PT" new-session -d -s $1 -x 80 -y 24 "sh '$AG' $2 '$BASE/pid.$1' ${4:-}"
  [[ -n ${3-} ]] && "$PT" set-option -t "=$1:" @agent-task-engine $3
  local i; for (( i = 0; i < 200; i++ )); do [[ -s $BASE/pid.$1 ]] && break; sleep 0.05; done
}
pidof() { print -r -- "$(<$BASE/pid.$1)" 2>/dev/null }

# inpane SESSION BODY: run BODY (sh) in a new window of SESSION and wait for
# it (as in state-smoke.zsh: the pane script refuses unless its TMUX names
# the private server).  Exported to the pane: W (the writer), PAY, B.
typeset -gi PANE_RUNS=0
inpane() {
  local s=$1 body=$2 i
  (( PANE_RUNS++ ))
  local script=$BASE/c$PANE_RUNS.sh done=$BASE/c$PANE_RUNS.done
  {
    print -r -- '#!/bin/sh'
    print -r -- "case \"\${TMUX:-}\" in *'/${BASE:t}/t/'*) ;; *) echo \"refusing: TMUX is not the private server: \${TMUX:-unset}\" > '$BASE/abort'; touch '$done'; exit 1 ;; esac"
    print -r -- "W='$WRITER'; PAY='$PAY'; B='$BASE'"
    print -r -- "$body"
    print -r -- "touch '$done'"
  } > $script
  "$PT" new-window -d -t "=$s:" "sh $script"
  for (( i = 0; i < 600; i++ )); do [[ -e $done ]] && break; sleep 0.05; done
  [[ -e $done ]] || fail "pane script $PANE_RUNS in $s did not finish within 30 s"
}

# py EXPR-SCRIPT ARGS: run a Python snippet with the probe loaded as module `p'.
py() {
  local code=$1; shift
  python3 - "$PROBE" "$@" <<PY
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("probe", sys.argv[1])
spec = importlib.util.spec_from_loader("probe", loader)
p = importlib.util.module_from_spec(spec)
loader.exec_module(p)
argv = sys.argv[2:]
$code
PY
}

# ---------------------------------------------------------------------------
# The private server and the fake agents
# ---------------------------------------------------------------------------
"$PT" -f /dev/null new-session -d -s rs-keep -x 80 -y 24 "sleep 900"
"$PT" set-option -g default-shell /bin/sh
"$PT" set-option -g remain-on-exit off

# Group A: one probe run over many sessions, default --stuck-after (180).
for s in rq-a1 rq-a2 rq-a3 rq-a6a rq-a6b rq-a7 rq-a8a rq-a8b rq-a8d rq-a8f \
         rq-a9json rq-a9v rq-a9state rq-a9since rq-a9big rq-a9link rq-a9ctl \
         rq-a12x rq-a12y; do
  agent $s quiet claude
done
for s in rq-a1b rq-a4c rq-a6c; do agent $s burn claude; done
agent rq-a5a child claude
agent rq-a8c quiet                    # no engine option
agent rq-a10a quiet                   # no engine option
agent rq-a10b quiet                   # no engine option
agent rq-a10d quiet codex             # an option that disagrees with the record
# Group B: test 5's grandchild and the helper started before `since'.
command mkfifo $BASE/fifo5
agent rq-b5b helper claude $BASE/fifo5
agent rq-b5c child claude
typeset -gF T0=$EPOCHREALTIME
# A process of another name, and a pid that is not running.
command sleep 600 & OTHER_PID=$!
command sleep 0 & typeset -g DEAD_PID=$!; wait $DEAD_PID 2>/dev/null

sleep 6   # past --idle-after 2 for every pane; test 5's helpers are now > 4 s old

# ---------------------------------------------------------------------------
# Records for group A
# ---------------------------------------------------------------------------
typeset -g SA=$BASE/sa
typeset -gi NOW=$EPOCHSECONDS
rec $SA rq-a1  idle    $(( NOW - 30 ))  $(pidof rq-a1)
rec $SA rq-a1b idle    $(( NOW - 30 ))  $(pidof rq-a1b)
rec $SA rq-a2  working $(( NOW - 10 ))  $(pidof rq-a2)
rec $SA rq-a3  working $(( NOW - 400 )) $(pidof rq-a3)
rec $SA rq-a4c working $(( NOW - 400 )) $(pidof rq-a4c)
rec $SA rq-a5a working $(( NOW - 400 )) $(pidof rq-a5a)
rec $SA rq-a6a blocked $(( NOW - 5 ))   $(pidof rq-a6a)
rec $SA rq-a6b blocked $(( NOW - 400 )) $(pidof rq-a6b)
rec $SA rq-a6c blocked $(( NOW - 5 ))   $(pidof rq-a6c)
rec $SA rq-a7  ended   $(( NOW - 30 ))  $(pidof rq-a7)
rec $SA rq-a8a working $(( NOW - 10 ))  $DEAD_PID
rec $SA rq-a8b blocked $(( NOW - 10 ))  $OTHER_PID
rec $SA rq-a8c working $(( NOW - 10 ))  $DEAD_PID
rec $SA rq-a8d blocked $(( NOW - 10 ))  null
rec $SA rq-a8f working $(( NOW + 1000 )) $(pidof rq-a8f)
rec $SA rq-a10a idle   $(( NOW - 30 ))  $(pidof rq-a10a)
rec $SA rq-a10b idle   $(( NOW - 30 ))  null
rec $SA rq-a10d idle   $(( NOW - 30 ))  $(pidof rq-a10d)
rec $SA rq-a12x working $(( NOW - 170 )) $(pidof rq-a12x)
rec $SA rq-a12y working $(( NOW - 190 )) $(pidof rq-a12y)
# Test 9: unreadable records, each beside a valid-looking session.
print -r -- '{"v":1,"engine":"claude","state":"blocked",' > $SA/rq-a9json.json
rec $SA rq-a9v      blocked $(( NOW - 5 )) $(pidof rq-a9v)
command sed -i.bak 's/"v":1/"v":2/' $SA/rq-a9v.json && command rm -f $SA/rq-a9v.json.bak
rec $SA rq-a9state  blocked $(( NOW - 5 )) $(pidof rq-a9state)
command sed -i.bak 's/"state":"blocked"/"state":"sleeping"/' $SA/rq-a9state.json && command rm -f $SA/rq-a9state.json.bak
print -r -- "{\"v\":1,\"engine\":\"claude\",\"state\":\"blocked\",\"turn\":1,\"pid\":$(pidof rq-a9since)}" > $SA/rq-a9since.json
print -r -- "{\"v\":1,\"engine\":\"claude\",\"state\":\"blocked\",\"since\":$(( NOW - 5 )),\"pid\":$(pidof rq-a9big),\"pad\":\"${(l:5000::x:)}\"}" > $SA/rq-a9big.json
command mkdir -p $BASE/elsewhere
rec $BASE/elsewhere target blocked $(( NOW - 5 )) $(pidof rq-a9link)
command ln -s $BASE/elsewhere/target.json $SA/rq-a9link.json

# Group B's records: `since' is now, so test 5's helper sessions started
# about 6 s BEFORE it; the grandchild is started now, after it.
typeset -g SB=$BASE/sb
rec $SB rq-b5b working $NOW $(pidof rq-b5b)
rec $SB rq-b5c working $NOW $(pidof rq-b5c)
print go > $BASE/fifo5 &
typeset -g FIFO_WRITER=$!

# ---------------------------------------------------------------------------
# Group A, default thresholds except --idle-after 2
# ---------------------------------------------------------------------------
typeset -g JA=$BASE/a.json
typeset -gi NSESS=$("$PT" list-sessions -F x | command grep -c .)
P $SA $JA --json --idle-after 2
eq "   the group A run exits 0" $? 0
eq "   the probe accepts --state-dir and --stuck-after (no re-run without them)" "$RETRIED" 0
# The CPU burners have done their part; stop them (private server only).
for s in rq-a1b rq-a4c rq-a6c; do "$PT" kill-session -t "=$s:" >/dev/null 2>&1; done

# 1. idle record
eq "1  idle record, quiet pane, no CPU: idle" "$(J $JA rq-a1 verdict)" idle
like "1  ... record field idle Ns" "$(J $JA rq-a1 record)" "idle 3<->s"
eq "1  idle record with a CPU burn: working (never overrides a busy signal)" "$(J $JA rq-a1b verdict)" working
# 2. fresh working
eq "2  fresh working record, all quiet: working" "$(J $JA rq-a2 verdict)" working
has "2  ... the reason names the record" "$(J $JA rq-a2 reason)" "state file: working"
like "2  ... record field working Ns" "$(J $JA rq-a2 record)" "working <->s"
# 3. stranded
eq "3  working record older than --stuck-after, quiet, no tool child: idle" "$(J $JA rq-a3 verdict)" idle
like "3  ... record field stranded working" "$(J $JA rq-a3 record)" "stranded working 4<->s"
has "3  ... reason says stranded" "$(J $JA rq-a3 reason)" "stranded working record: no pane output, no CPU, no tool child"
# 4. CPU corroborates
eq "4  the same old record with CPU at or above the threshold: working" "$(J $JA rq-a4c verdict)" working
like "4  ... and the record is not called stranded" "$(J $JA rq-a4c record)" "working <->s"
# 5. tool child
eq "5  the same old record with a tool child (sleep 300 after since): working" "$(J $JA rq-a5a verdict)" working
has "5  ... the reason names the tool child" "$(J $JA rq-a5a reason)" "a tool child"
# 6. blocked
eq "6  fresh blocked: blocked" "$(J $JA rq-a6a verdict)" blocked
like "6  ... record field blocked Ns" "$(J $JA rq-a6a record)" "blocked <->s"
eq "6  blocked older than --stuck-after, all quiet: still blocked" "$(J $JA rq-a6b verdict)" blocked
eq "6  blocked plus a CPU burn: working" "$(J $JA rq-a6c verdict)" working
has "6  ... and the reason still mentions the blocked record" "$(J $JA rq-a6c reason)" "blocked"
# 7. ended
eq "7  ended record: record field ended" "$(J $JA rq-a7 record)" ended
has "7  ... reason says ended" "$(J $JA rq-a7 reason)" "ended"
eq "7  ... quiet signals give idle" "$(J $JA rq-a7 verdict)" idle
# 8. stale
eq "8  pid not running: record field stale" "$(J $JA rq-a8a record)" "stale: process gone"
has "8  ... reason says process gone" "$(J $JA rq-a8a reason)" "process that is gone"
eq "8  ... the verdict follows the other signals (idle), not the working record" "$(J $JA rq-a8a verdict)" idle
eq "8  pid of a process of another name (sleep): stale" "$(J $JA rq-a8b record)" "stale: process gone"
eq "8  ... its blocked state is ignored: idle" "$(J $JA rq-a8b verdict)" idle
eq "8  a stale record supplies no engine" "$(J $JA rq-a8c engine)" -
eq "8  ... so that session stays unknown" "$(J $JA rq-a8c verdict)" unknown
eq "8  blocked with pid null is not stale: blocked" "$(J $JA rq-a8d verdict)" blocked
check "8  the fake agent's comm is not claude (it runs as sh DIR/claude)" \
  eval '[[ ${$(command ps -o comm= -p $(pidof rq-a2))##*/} != claude ]]'
like "8  ... and it is matched by args: its record is not stale" "$(J $JA rq-a2 record)" "working <->s"
eq "8  a since in the future counts as fresh: working" "$(J $JA rq-a8f verdict)" working
eq "8  ... at age 0" "$(J $JA rq-a8f record)" "working 0s"
# 9. unreadable
typeset -g k
for k in json v state since big link; do
  eq "9  unreadable ($k): record field unreadable" "$(J $JA rq-a9$k record)" unreadable
  has "9  ... ($k) reason says unreadable record" "$(J $JA rq-a9$k reason)" "unreadable record"
  eq "9  ... ($k) the rest is unaffected: idle like the control" "$(J $JA rq-a9$k verdict)" "$(J $JA rq-a9ctl verdict)"
done
eq "9  the control session (no record): record none" "$(J $JA rq-a9ctl record)" none
eq "9  ... and idle" "$(J $JA rq-a9ctl verdict)" idle
eq "9  every session came out despite the unreadable files" "$(command jq -s length $JA 2>/dev/null)" "$NSESS"
# 10. engine from the record
eq "10 no option, valid record, live matching pid: engine from the record" "$(J $JA rq-a10a engine)" claude
eq "10 ... and a verdict (idle)" "$(J $JA rq-a10a verdict)" idle
eq "10 no option, pid null: engine stays unknown" "$(J $JA rq-a10b engine)" -
eq "10 ... verdict unknown" "$(J $JA rq-a10b verdict)" unknown
eq "10 no option, stale record: unknown (as 8)" "$(J $JA rq-a8c verdict)" unknown
eq "10 an engine option present wins over the record" "$(J $JA rq-a10d engine)" codex
# 12. the default --stuck-after is 180
eq "12 default --stuck-after: a 170 s working record is fresh: working" "$(J $JA rq-a12x verdict)" working
eq "12 default --stuck-after: a 190 s working record, quiet: idle (stranded)" "$(J $JA rq-a12y verdict)" idle
like "12 ... record field stranded" "$(J $JA rq-a12y record)" "stranded working 19<->s"

# ---------------------------------------------------------------------------
# 4, 12. --idle-after and --stuck-after change tests 3 and 4
# ---------------------------------------------------------------------------
P $SA $BASE/a4.json --json --idle-after 1000 rq-a3
eq "4  the stranded record with pane output inside --idle-after 1000: working" "$(J $BASE/a4.json rq-a3 verdict)" working
like "4  ... and the record is corroborated, not stranded" "$(J $BASE/a4.json rq-a3 record)" "working 4<->s"
P $SA $BASE/a12.json --json --idle-after 2 --stuck-after 1000 rq-a3
eq "12 --stuck-after 1000 makes the 400 s record fresh: working" "$(J $BASE/a12.json rq-a3 verdict)" working
like "12 ... record field working" "$(J $BASE/a12.json rq-a3 record)" "working 4<->s"
P $SA $BASE/a12d.json --json rq-a1
has "12 the default --idle-after is 120 (the reason's threshold)" "$(J $BASE/a12d.json rq-a1 reason)" "< 120s"
check "12 the constants are named: STUCK_AFTER_SECONDS = 180" command grep -qE '^STUCK_AFTER_SECONDS = 180$' $PROBE
check "12 ... IDLE_AFTER_SECONDS = 120" command grep -qE '^IDLE_AFTER_SECONDS = 120$' $PROBE

# ---------------------------------------------------------------------------
# 5. the grandchild and the helper started before since (group B)
# ---------------------------------------------------------------------------
wait $FIFO_WRITER 2>/dev/null
sleep 4   # the group B records are now 4+ s old: past --stuck-after 3
P $SB $BASE/b.json --json --idle-after 2 --stuck-after 3 rq-b5b rq-b5c
eq "5  a tool child that is a grandchild (a shell that runs sleep): working" "$(J $BASE/b.json rq-b5b verdict)" working
has "5  ... the reason names the tool child" "$(J $BASE/b.json rq-b5b reason)" "a tool child"
eq "5  a child started BEFORE since (a fake MCP helper): idle" "$(J $BASE/b.json rq-b5c verdict)" idle
like "5  ... record field stranded" "$(J $BASE/b.json rq-b5c record)" "stranded working <->s"

# ---------------------------------------------------------------------------
# The ps table: the new columns parse into CPU and start time separately
# ---------------------------------------------------------------------------
typeset -g PSOUT
PSOUT=$(py '
sample = ("  123     1 01-02:03:04   1:02.50 /usr/bin/some thing\n"
          "   45   123       00:07   0:00.01 sh\n"
          "   46   123    01:00:00 12:00.00 /opt/x/claude\n")
t = p.parse_ps(sample)
for pid in sorted(t):
    ppid, cpu, name, elapsed = t[pid]
    print("%d %d %.2f %s %d" % (pid, ppid, cpu, name.replace(" ", "+"), elapsed))
' 2>&1)
eq "   ps sample: pid ppid cpu name elapsed, each column apart" "$PSOUT" \
   $'45 123 0.01 sh 7\n46 123 720.00 claude 3600\n123 1 62.50 some+thing 93784'

# ---------------------------------------------------------------------------
# 11. the file key: the probe's function and the writer agree
# ---------------------------------------------------------------------------
# name | @session-id | @job-id (tmux rewrites some characters in session
# names, so dots and odd characters go through the options, which it does not)
typeset -ga KT=(
  'k-plain||'
  'k with space||'
  'k3|.lead.dot|'
  'k4|a/b:c*d?e|'
  'k5||x y.z'
  'k6|S1|J1'
  'k7||.hid'
  'k8|..dd|'
  'k9|ok@a+b-c_d.e|'
  'k10|sp ace|ignored'
)
typeset -g row kname ksid kold
typeset -g S11=$BASE/x11/agent-tasks/state
for row in $KT; do
  kname=${row%%|*}; ksid=${${row#*|}%%|*}; kold=${row##*|}
  "$PT" new-session -d -s "$kname" -x 80 -y 24 "sleep 900"
  "$PT" set-option -t "=$kname:" @agent-task-engine claude
  [[ -n $ksid ]] && "$PT" set-option -t "=$kname:" @session-id "$ksid"
  [[ -n $kold ]] && "$PT" set-option -t "=$kname:" @job-id "$kold"
  command rm -rf $BASE/x11; command mkdir -p $BASE/x11
  inpane "$kname" "XDG_STATE_HOME='$BASE/x11' \"\$W\" claude UserPromptSubmit < \"\$PAY/user-prompt-submit.json\""
  typeset -g WFILE=$(cd $S11 2>/dev/null && print -l -- *.json(N))
  typeset -g PKEY=$(py 'print(p.state_key(argv[0], argv[1], argv[2]) + ".json")' "$ksid" "$kold" "$kname" 2>&1)
  eq "11 key [$kname|$ksid|$kold]: the probe's key is the writer's file" "$PKEY" "$WFILE"
  P $S11 $BASE/k.json --json --idle-after 2
  like "11 ... and the probe finds that record for the session" "$(J $BASE/k.json "$kname" record)" "working <->s"
done

# ---------------------------------------------------------------------------
# 13. --json and --anon
# ---------------------------------------------------------------------------
check "13 --json: one object per line, each with a record field" python3 -c '
import json, sys
lines = [l for l in open(sys.argv[1]) if l.strip()]
assert lines
for l in lines:
    o = json.loads(l)
    assert isinstance(o, dict) and "record" in o, l
' $JA
P $SA $BASE/text.out --idle-after 2
check "13 the text form carries record= on every line" eval \
  '[[ $(command grep -c . $BASE/text.out) -gt 0 && $(command grep -c . $BASE/text.out) == $(command grep -c " record=" $BASE/text.out) ]]'
P $SA $BASE/anon.txt --anon --idle-after 2
P $SA $BASE/anon.json --anon --json --idle-after 2
typeset -g ANON="$(<$BASE/anon.txt)$(<$BASE/anon.txt.err)$(<$BASE/anon.json)$(<$BASE/anon.json.err)"
hasnt "13 --anon (text and JSON) names no session" "$ANON" "rq-"
hasnt "13 ... and no path" "$ANON" "$BASE"
hasnt "13 ... nor /tmp" "$ANON" "/tmp"
has "13 ... while still showing a stale record" "$ANON" "stale: process gone"
has "13 ... and an unreadable one" "$ANON" "unreadable"

# ---------------------------------------------------------------------------
# 14. end to end: the real writer in a pane, then the probe
# ---------------------------------------------------------------------------
"$PT" new-session -d -s rq-e14 -x 80 -y 24 "sleep 900"
"$PT" set-option -t "=rq-e14:" @agent-task-engine claude
typeset -g S14=$BASE/x14/agent-tasks/state
inpane rq-e14 "XDG_STATE_HOME='$BASE/x14' \"\$W\" claude UserPromptSubmit < \"\$PAY/user-prompt-submit.json\""
sleep 3
P $S14 $BASE/e1.json --json --idle-after 2 rq-e14
eq "14 after the writer's UserPromptSubmit: working" "$(J $BASE/e1.json rq-e14 verdict)" working
like "14 ... from the record (working Ns)" "$(J $BASE/e1.json rq-e14 record)" "working <->s"
inpane rq-e14 "XDG_STATE_HOME='$BASE/x14' \"\$W\" claude Stop < \"\$PAY/stop.json\""
sleep 3
P $S14 $BASE/e2.json --json --idle-after 2 rq-e14
eq "14 after the writer's Stop: idle" "$(J $BASE/e2.json rq-e14 verdict)" idle
like "14 ... from the record (idle Ns)" "$(J $BASE/e2.json rq-e14 record)" "idle <->s"
check "   no pane refused (all TMUX values named the private server)" test ! -e $BASE/abort

# ---------------------------------------------------------------------------
# 18. the harness rule: no --state-dir, no records read
# ---------------------------------------------------------------------------
command mkdir -p $BASE/decoy/agent-tasks/state
rec $BASE/decoy/agent-tasks/state rq-a1 blocked $NOW $(pidof rq-a1)
XDG_STATE_HOME=$BASE/decoy "$PROBE" --tmux $BASE/logtmux --herdr none --window 1 --idle-after 2 --json rq-a1 \
  > $BASE/h18.json 2> $BASE/h18.err
eq "18 under the harness with no --state-dir: exit 0" $? 0
eq "18 ... the decoy record in XDG_STATE_HOME is ignored: record none" "$(J $BASE/h18.json rq-a1 record)" none
eq "18 ... and the verdict is the base signals' (idle), not blocked" "$(J $BASE/h18.json rq-a1 verdict)" idle

# ---------------------------------------------------------------------------
# 15. the probe never writes; it asks tmux only to list
# ---------------------------------------------------------------------------
check "15 the probe ran ($RUNS runs through P)" test $RUNS -gt 0
eq "15 every run exited 0" $RC_BAD 0
eq "15 the scratch state directory was byte-identical before and after every run" $DIRTY 0
typeset -g VERBS; VERBS=$(command sort -u $TLOG 2>/dev/null)
check "15 the logging tmux stub saw calls" test -n "$VERBS"
eq "15 ... only list-sessions, list-panes, display-message" \
   "$(print -r -- $VERBS | command grep -vcE '^(list-sessions|list-panes|display-message)$')" 0

# ---------------------------------------------------------------------------
# 16. the existing suites still pass
# ---------------------------------------------------------------------------
"$PT" kill-server >/dev/null 2>&1
typeset -g OUT16
OUT16=$(env -u PRIVATE_TMUX_DIR $FIX/smoke.zsh 2>&1 | command tail -1)
eq "16 smoke.zsh: all 41 passed" "$OUT16" "agent-state smoke: all 41 passed"
OUT16=$(env -u PRIVATE_TMUX_DIR $FIX/state-smoke.zsh 2>&1 | command tail -1)
eq "16 state-smoke.zsh: all 148 passed" "$OUT16" "agent-state state-file smoke: all 148 passed"

# ---------------------------------------------------------------------------
# 17. no live state touched
# ---------------------------------------------------------------------------
eq "17 every --state-dir passed was under this run's scratch dir" $BAD_SD 0
eq "17 checksums of the live settings.json, the wrapper, the codex file names and the herdr config unchanged" \
   "$(sums)" "$SUMS_BEFORE"

print
if (( FAILS )); then print "agent-state reader smoke: $FAILS of $N FAILED"; exit 1; fi
print "agent-state reader smoke: all $N passed"
