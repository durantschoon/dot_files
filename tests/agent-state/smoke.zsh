#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/agent-state/smoke.zsh -- bin/agent-state-probe against fake agents.
#
#   ./tests/agent-state/smoke.zsh        (also: make check-agent-state-tests)
#
# Every tmux call goes through tests/tasks/private-tmux (a private server in a
# short mktemp dir; this file never sets TMUX_TMPDIR), every herdr call goes
# to tests/agent-state/herdr-stub, and the agents are
# tests/agent-state/fake-agent: no real agent is started, no live session is
# read.  AGENT_STATE_PROBE_HARNESS is exported, so a probe call that forgot
# --tmux or --herdr refuses instead of reaching the live server (test 9).
#
# AGENT_STATE_PROBE=PATH runs the suite against another probe (used once to
# watch every assertion fail with no probe at all).

emulate -L zsh
setopt no_nomatch
zmodload zsh/datetime   # EPOCHREALTIME, for test 6
typeset -g WT=${0:A:h:h:h}
typeset -g FIX=${0:A:h}
typeset -g PROBE=${AGENT_STATE_PROBE:-$WT/bin/agent-state-probe}
typeset -g PT=$WT/tests/tasks/private-tmux
typeset -g REAL_HOME=$HOME
typeset -gi N=0 FAILS=0
export AGENT_STATE_PROBE_HARNESS=1
unset TMUX TMUX_PANE

pass() { (( N++ )); print "  ok   $1" }
fail() { (( N++, FAILS++ )); print "  FAIL $1"; (( $# > 1 )) && print -r -- "       ${2[1,600]}" }
check() { local m=$1; shift; if "$@" >/dev/null 2>&1; then pass "$m"; else fail "$m"; fi }
eq() { [[ $2 == "$3" ]] && pass "$1" || fail "$1" "got [$2], want [$3]" }
has() { [[ $2 == *"$3"* ]] && pass "$1" || fail "$1" "no [$3] in: $2" }
hasnt() { [[ $2 != *"$3"* ]] && pass "$1" || fail "$1" "unexpected [$3] in: $2" }

# Test 8's before-picture: checksums of live config, never contents.  ~/.codex
# contributes its sorted file NAMES only.
sums() {
  local f
  for f in $REAL_HOME/.claude/settings.json $REAL_HOME/.config/herdr/config.toml; do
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

typeset -g BASE; BASE=$(command mktemp -d /tmp/as.XXXXXX) || exit 1
export PRIVATE_TMUX_DIR=$BASE/t
cleanup() {
  [[ -d $PRIVATE_TMUX_DIR ]] && "$PT" kill-server >/dev/null 2>&1   # the private server only
  command rm -rf -- "$BASE"
}
trap cleanup EXIT INT TERM

# The logging tmux of test 7: records the subcommand, then hands the call to
# private-tmux (so even this wrapper cannot reach the live server).
typeset -g TLOG=$BASE/tmux.log
print -r -- "#!/bin/sh
printf '%s\n' \"\$1\" >> '$TLOG'
exec '$PT' \"\$@\"" > $BASE/logtmux
chmod +x $BASE/logtmux
export FAKE_HERDR_LOG=$BASE/herdr.log
export FAKE_HERDR_PANES="p1=fake-idle:idle p2=fake-herdr-busy:working"
typeset -ga FLAGS=(--tmux $BASE/logtmux --herdr $FIX/herdr-stub --window 2 --idle-after 2)

# field FILE SESSION KEY: one field of one session from --json output.
field() {
  python3 - "$@" <<'PY'
import json, sys
path, session, key = sys.argv[1:4]
for line in open(path):
    row = json.loads(line)
    if row["session"] == session:
        value = row[key]
        print("-" if value is None else value)
PY
}

print "agent-state-probe smoke (private tmux in $BASE)"
check "the probe exists and is executable" test -x $PROBE

# --------------------------------------------------------------------------
# The fake agents, on the private server only
# --------------------------------------------------------------------------
mk() {  # mk NAME OPTION ENGINE MODE
  "$PT" -f /dev/null new-session -d -s $1 -x 80 -y 24 "$FIX/fake-agent $4"
  [[ -n $2 ]] && "$PT" set-option -t "=$1:" $2 $3
}
mk fake-work      @agent-task-engine claude working
mk fake-idle      @agent-task-engine claude idle
mk fake-burn      @agent-task-engine claude silent-burn
mk fake-redraw    @agent-task-engine claude redraw
mk fake-noengine  ''                 ''     idle
mk fake-herdr-busy @agent-task-engine claude idle
mk fake-old       @agent-job-engine  codex  idle
sleep 3   # past --idle-after 2 for the static panes

# --------------------------------------------------------------------------
# Text form, timed (tests 1-4 and 6)
# --------------------------------------------------------------------------
typeset -gF T0=$EPOCHREALTIME
"$PROBE" $FLAGS > $BASE/text.out 2> $BASE/text.err
typeset -gi RC=$?
typeset -gF ELAPSED=$(( EPOCHREALTIME - T0 ))
eq "text run exits 0" $RC 0
"$PROBE" $FLAGS --json > $BASE/json.out 2> $BASE/json.err
eq "--json run exits 0" $? 0
typeset -g J=$BASE/json.out

# 1. working vs idle
eq "1  a fake working agent (CPU + spinner) is working" "$(field $J fake-work verdict)" working
eq "1  a fake idle agent (sleeping, static pane) is idle" "$(field $J fake-idle verdict)" idle
eq "1  ... and its pane did not change" "$(field $J fake-idle activity_changed)" False
# 2. silent CPU
eq "2  CPU burn with a static pane is working" "$(field $J fake-burn verdict)" working
eq "2  ... its pane did not change" "$(field $J fake-burn activity_changed)" False
has "2  ... and the reason is the tree's CPU" "$(field $J fake-burn reason)" "tree cpu"
# 3. output without CPU: the rule says working (a redraw is not proof of idle)
eq "3  a redraw loop's pane changed" "$(field $J fake-redraw activity_changed)" True
has "3  ... the reason names the pane output" "$(field $J fake-redraw reason)" "pane output"
hasnt "3  ... and not the tree's CPU (it burns almost none)" "$(field $J fake-redraw reason)" "tree cpu"
eq "3  ... and the verdict follows the rule: working" "$(field $J fake-redraw verdict)" working
# 4. no engine option
eq "4  a session with no engine option is unknown" "$(field $J fake-noengine verdict)" unknown
eq "4  ... its engine is shown as -" "$(field $J fake-noengine engine)" -
# the older option name is the fallback
eq "   @agent-job-engine alone is read as the engine" "$(field $J fake-old engine)" codex
eq "   @agent-task-engine wins when set" "$(field $J fake-work engine)" claude
# Herdr, through the stub
eq "   herdr state matched through the attach target" "$(field $J fake-idle herdr)" idle
eq "   herdr working makes an otherwise idle session working" "$(field $J fake-herdr-busy verdict)" working
eq "   a session no Herdr pane attaches is no-match" "$(field $J fake-work herdr)" no-match
# 6. timing
check "6  --window 2 takes at least 2 s (took ${ELAPSED}s)" test ${ELAPSED%.*} -ge 2
check "6  ... and at most 2 s plus 3 s overhead (took ${ELAPSED}s)" python3 -c "import sys; sys.exit(0 if $ELAPSED <= 5.0 else 1)"

# --------------------------------------------------------------------------
# 5. --json: one object per line, the same fields as the text form
# --------------------------------------------------------------------------
check "5  --json parses one object per line, same fields as text, same sessions" python3 - $BASE/text.out $J <<'PY'
import json, shlex, sys
text = [dict(w.split("=", 1) for w in shlex.split(l)) for l in open(sys.argv[1]) if l.strip()]
objs = [json.loads(l) for l in open(sys.argv[2])]
assert text and len(text) == len(objs), (len(text), len(objs))
for t, o in zip(text, objs):
    assert isinstance(o, dict)
    assert list(t) == list(o), (list(t), list(o))
assert [t["session"] for t in text] == [o["session"] for o in objs]
PY

# --anon: labels, no names, and the map must live outside the repo
"$PROBE" $FLAGS --window 0 --anon --anon-map $BASE/map.json > $BASE/anon.out 2>&1
eq "   --anon exits 0" $? 0
hasnt "   --anon prints no session name" "$(<$BASE/anon.out)" "fake-"
has "   --anon labels sessions <engine>-N" "$(<$BASE/anon.out)" "session=claude-1 "
check "   --anon-map keeps the mapping in the scratch file" grep -q fake-work $BASE/map.json
"$PROBE" $FLAGS --window 0 --anon --anon-map $WT/anon-map.json > /dev/null 2>&1
eq "   --anon-map inside the repository is refused" $? 64
check "   ... and nothing was written there" test ! -e $WT/anon-map.json

# --------------------------------------------------------------------------
# 7. only list-sessions, list-panes, display-message
# --------------------------------------------------------------------------
if [[ -r $PROBE ]]; then
  eq "7  no capture-pane/send-keys/pipe-pane literal in the probe" \
     "$(command grep -cE '"(capture-pane|send-keys|pipe-pane)"' $PROBE)" 0
  typeset -g CALLS; CALLS=$(command grep -E 'tmux \+ \[' $PROBE)
  check "7  the probe has tmux calls to inspect" test -n "$CALLS"
  eq "7  every tmux call in the source is list-sessions/list-panes/display-message" \
     "$(print -r -- $CALLS | command grep -vcE 'tmux \+ \["(list-sessions|list-panes|display-message)"')" 0
else
  fail "7  no probe to grep"
fi
typeset -g VERBS; VERBS=$(command sort -u $TLOG 2>/dev/null)
check "7  the logging tmux stub saw calls" test -n "$VERBS"
eq "7  ... only list-sessions, list-panes, display-message" \
   "$(print -r -- $VERBS | command grep -vcE '^(list-sessions|list-panes|display-message)$')" 0
check "7  the herdr stub saw calls" test -s $FAKE_HERDR_LOG
eq "7  herdr was asked only agent list and pane process-info" \
   "$(command sort -u $FAKE_HERDR_LOG 2>/dev/null | command grep -vcE '^(agent list|pane process-info --pane [^ ]+)$')" 0

# --------------------------------------------------------------------------
# 9. the refusal under the harness
# --------------------------------------------------------------------------
typeset -g OUT
OUT=$("$PROBE" --window 0 2>&1); eq "9  no --tmux and no --herdr: refused (64)" $? 64
has "9  ... saying why" "$OUT" "refusing"
"$PROBE" --tmux $BASE/logtmux --window 0 >/dev/null 2>&1; eq "9  --tmux without --herdr: refused" $? 64
"$PROBE" --herdr $FIX/herdr-stub --window 0 >/dev/null 2>&1; eq "9  --herdr without --tmux: refused" $? 64

# --------------------------------------------------------------------------
# 8. no live state touched
# --------------------------------------------------------------------------
"$PT" kill-server >/dev/null 2>&1
eq "8  checksums of ~/.claude/settings.json, ~/.codex names, herdr config.toml unchanged" \
   "$(sums)" "$SUMS_BEFORE"

print
if (( FAILS )); then print "agent-state smoke: $FAILS of $N FAILED"; exit 1; fi
print "agent-state smoke: all $N passed"
