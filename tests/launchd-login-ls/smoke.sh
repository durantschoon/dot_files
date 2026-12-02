#!/bin/sh
# Smoke test for bin/launchd-login-ls.
#
# Runs against fixture plists in a mktemp -d, with the PAUSED and loaded lookups
# replaced through the script's test hooks.  Nothing outside the temp dir is
# read or written, and no agent, launchd job or tmux session is touched.

repo=$(cd "$(dirname "$0")/../.." && pwd)
script=$repo/bin/launchd-login-ls
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fail=0
pass=0

mkdir -p "$tmp/agents" "$tmp/registry"
: > "$tmp/registry/local.job.proj.quit.ended"   # the user quit this one cleanly

# fixture <task> <engine|-> <cwd> <resume-words> [ended-file]: write one plist
# whose login command has the shape launchd-run and agent-run bake in.
fixture() {
    python3 - "$tmp/agents" "$@" <<'PY'
import plistlib, sys
out, task, engine, cwd, resume = sys.argv[1:6]
ended = sys.argv[6] if len(sys.argv) > 6 else ""
label = "local.job.proj." + task
guard = "[ -e '%s' ] && exit 0; " % ended if ended else ""
export = "export JOB_AGENT_ENGINE=%s; " % engine if engine != "-" else ""
command = (export + guard + "tmux has-session -t '=proj-%s' 2>/dev/null || tmux new-session -d -s 'proj-%s' "
           "-c '%s' ''\\''claude'\\'' %s'; rc=$?" % (task, task, cwd, resume))
with open("%s/%s.plist" % (out, label), "wb") as handle:
    plistlib.dump({"Label": label, "WorkingDirectory": cwd, "RunAtLoad": True,
                   "ProgramArguments": ["/bin/prog", task, "/bin/sh", "-c", command]}, handle)
PY
}

fixture one   claude "$tmp/shared"  "'\\''--continue'\\''"
fixture two   claude "$tmp/shared"  "'\\''--continue'\\''"
fixture alone claude "$tmp/solo"    "'\\''--continue'\\''"
fixture pin   claude "$tmp/shared"  "'\\''--resume'\\'' '\\''abcdef12-0000-0000-0000-000000000000'\\''"
fixture quit  claude "$tmp/quitdir" "'\\''--continue'\\''" "$tmp/registry/local.job.proj.quit.ended"
fixture quit2 claude "$tmp/quitdir" "'\\''--continue'\\''"
fixture plain -      "$tmp/plain"   "" 

out=$(LAUNCHD_LOGIN_LS_DIR="$tmp/agents" LAUNCHD_LOGIN_LS_PAUSED="proj-alone" \
      LAUNCHD_LOGIN_LS_LOADED="local.job.proj.one,local.job.proj.two" "$script" 2>&1 </dev/null)
rc=$?

check() {  # check <name> <pattern>: the output has a line matching the pattern
    if printf '%s\n' "$out" | grep -Eq -- "$2"; then pass=$((pass + 1)); printf 'ok   %s\n' "$1"
    else fail=$((fail + 1)); printf 'FAIL %s\n     want /%s/ in:\n%s\n' "$1" "$2" "$out"; fi
}
check_not() {  # check_not <name> <pattern>
    if printf '%s\n' "$out" | grep -Eq -- "$2"; then fail=$((fail + 1)); printf 'FAIL %s\n%s\n' "$1" "$out"
    else pass=$((pass + 1)); printf 'ok   %s\n' "$1"; fi
}

[ "$rc" -eq 0 ] && { pass=$((pass + 1)); echo "ok   exits 0"; } || { fail=$((fail + 1)); echo "FAIL exit code $rc"; }
check     "lists every plist"                 "^proj\.alone .*claude +continue"
check     "continue agents on one checkout are SHARED"  "^proj\.one .*SHARED"
check     "...and the footer names them"       "SHARED .*shared \(claude\): proj\.one, proj\.two"
check     "a lone checkout is not SHARED"      "^proj\.alone .* - +.*solo$"
check     "pinned resume shows the id prefix"  "^proj\.pin +claude +pinned abcdef12"
check_not "a pinned agent does not count as SHARED" "^proj\.pin .*SHARED"
check     "an ended agent does not start at login" "^proj\.quit +claude +continue +ended"
check_not "an ended agent is not SHARED with its sibling" "SHARED .*quitdir"
check     "a plain job has no engine"          "^proj\.plain +- +- "
check     "PAUSED comes from the lookup"       "^proj\.alone .*PAUSED"
check     "PAUSED agents that still log in are called out" "PAUSED agents that still start at login.*proj\.alone"
check     "loaded comes from the lookup"       "^proj\.one .* loaded "
check     "unloaded is shown"                  "^proj\.pin .*unloaded"
check     "the summary counts agents"          "7 agents, 6 start at login; 2 share"

printf 'launchd-login-ls smoke: %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
