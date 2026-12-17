#!/bin/sh
# tests/tasks/no-herdr-smoke.sh -- Herdr is optional: with none on PATH the
# tmux-side tools still work, and no skill calls Herdr without a guard.
#
#   ./tests/tasks/no-herdr-smoke.sh        (part of make check-tasks-tests)
#
#   1  agent-notify with no herdr: exit 0, log line written, nothing on stderr
#   2  agent-notify with a herdr that fails: still exit 0, log line written
#   3  agent-notify with a herdr that is running: the toast is requested
#   4  agent-watchdog --classify runs with no herdr on PATH
#   5  lint: skills and claude/skills mention `herdr <verb>' only behind a guard
#
# Containment: a scratch HOME and a scratch TMUX_TMPDIR (so the user's live
# tmux server is never reached) under one mktemp tree the EXIT trap removes.
REPO=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/no-herdr.XXXXXX") || exit 1
trap 'command rm -rf "$T"' EXIT
export HOME=$T/home TMUX_TMPDIR=$T/tmux AGENT_NOTIFY_LOG=$T/notify.log
mkdir -p "$HOME" "$TMUX_TMPDIR" "$T/bin"
unset TMUX HERDR_ENV HERDR_PANE_ID
fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

# A PATH with the basics and no herdr (and no real tmux server reachable).
base=$T/basepath; mkdir -p "$base"
for c in sh date mkdir dirname grep cat tmux zsh python3 env rm; do
    p=$(command -v "$c") && ln -sf "$p" "$base/$c"
done
NOHERDR=$base

err=$(PATH=$NOHERDR "$REPO/bin/agent-notify" "T1" "body one" 2>&1 >/dev/null); rc=$?
[ $rc -eq 0 ] && [ -z "$err" ] && grep -q 'T1 | body one' "$T/notify.log" \
    && ok "1 no herdr: exit 0, logged, quiet" || bad "1 no herdr (rc=$rc err=$err)"

printf '#!/bin/sh\nexit 1\n' > "$T/bin/herdr"; chmod +x "$T/bin/herdr"
PATH=$T/bin:$NOHERDR "$REPO/bin/agent-notify" "T2" "body two" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] && grep -q 'T2 | body two' "$T/notify.log" \
    && ok "2 failing herdr: exit 0, logged" || bad "2 failing herdr (rc=$rc)"

cat > "$T/bin/herdr" <<STUB
#!/bin/sh
case "\$1" in
  status) echo 'status: running' ;;
  notification) echo "\$*" > "$T/toast" ;;
esac
STUB
PATH=$T/bin:$NOHERDR "$REPO/bin/agent-notify" "T3" "body three" done >/dev/null 2>&1
grep -q 'notification show T3 --body body three --sound done' "$T/toast" 2>/dev/null \
    && ok "3 running herdr: toast requested" || bad "3 toast not requested"

if [ -x "$REPO/bin/agent-watchdog" ]; then
    out=$(printf 'idle\n' | PATH=$NOHERDR "$REPO/bin/agent-watchdog" --classify 2>&1); rc=$?
    [ $rc -eq 0 ] && ! printf '%s' "$out" | grep -qi herdr \
        && ok "4 watchdog --classify without herdr" || bad "4 watchdog --classify (rc=$rc)"
fi

# 5. Every `herdr <verb>' line in a skill must sit behind a guard, be prose
# about the guard, or be the documented agent-notify wrapper.
bad_lines=$(grep -rnE 'herdr +(agent|pane|workspace|tab|worktree|notification|terminal)' \
    "$REPO/skills" "$REPO/claude/skills" 2>/dev/null \
    | grep -vE 'command -v herdr|herdr status|Skip this step|Herdr is installed|HERDR_PANE_ID|--no-focus|process-info|^[^:]*:[0-9]+:[ >*-]*`?herdr (pane|tab|workspace) (move|close|get|list|layout)' || true)
[ -z "$bad_lines" ] && ok "5 skills: no unguarded herdr calls" \
    || { bad "5 unguarded herdr calls:"; printf '%s\n' "$bad_lines"; }

exit $fail
