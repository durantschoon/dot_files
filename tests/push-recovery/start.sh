#!/usr/bin/env bash
# push-recovery starts one agent job per repo whose rebase or merge failed,
# once per commit, and raises attention through the loose-ends queue.
# Real git repos in a scratch HOME; tmux and herdr are stubs that record calls.
set -euo pipefail

here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export HOME=$scratch GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=$scratch/gitconfig
export XDG_STATE_HOME=$scratch/state PUSH_RECOVERY_DIR=$scratch/records PUSH_RECOVERY_QUEUE=$scratch/queue
export PUSH_RECOVERY_AGENT="stub-agent --flag"
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n' >"$GIT_CONFIG_GLOBAL"

mkdir -p "$scratch/bin" "$scratch/state/mr-push-ahead"
cp "$here/bin/push-recovery" "$scratch/bin/"
cat >"$scratch/bin/tmux" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"$HOME/tmux.calls"
[ "$1" = has-session ] && exit "${STUB_HAS_SESSION:-1}"
exit 0
STUB
cat >"$scratch/bin/herdr" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"$HOME/herdr.calls"
STUB
chmod +x "$scratch/bin/"*
recovery() { bash "$scratch/bin/push-recovery" "$@"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# new_repo NAME: a clone whose main and whose remote have both moved.
new_repo() {
  git init -q --bare "$scratch/$1.git"
  git clone -q "$scratch/$1.git" "$scratch/$1" 2>/dev/null
  git -C "$scratch/$1" checkout -q -B main
  echo base >"$scratch/$1/f"; git -C "$scratch/$1" add f; git -C "$scratch/$1" commit -q -m base
  git -C "$scratch/$1" push -q -u origin main
  git clone -q "$scratch/$1.git" "$scratch/$1-other"
  echo theirs >"$scratch/$1-other/f"; git -C "$scratch/$1-other" commit -q -am theirs; git -C "$scratch/$1-other" push -q
  echo ours >"$scratch/$1/f"; git -C "$scratch/$1" commit -q -am ours
  git -C "$scratch/$1" fetch -q
}
# row REPO STEP [COMMIT]: one line of the failure log.
row() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 2026-12-05T12:00:00-0500 "$scratch/$1" main "$2" "the $2 stopped" \
    "${3-$(git -C "$scratch/$1" rev-parse --short HEAD)}" >>"$XDG_STATE_HOME/mr-push-ahead/failures.tsv"
}

new_repo Alpha; new_repo beta; new_repo gamma
row Alpha rebase; row beta diverged; row gamma push; row Alpha rebase

# A dry run names the job and changes nothing.
out=$(recovery start --dry-run)
[ "$out" = "push-recovery: would start push-recovery-alpha for $scratch/Alpha (main at $(git -C "$scratch/Alpha" rev-parse --short main), remote at $(git -C "$scratch/Alpha" rev-parse --short origin/main))" ] \
  || fail "dry run said: $out"
[ ! -e "$scratch/records" ] || fail "a dry run must not write records"

# Only the rebase row starts a job, once, in a locked worktree at the local tip.
out=$(recovery start)
case $out in *"started push-recovery-alpha for $scratch/Alpha"*) ;; *) fail "start said: $out" ;; esac
case $out in *beta*|*gamma*) fail "diverged and push rows must not start jobs: $out" ;; esac
record=$(ls "$scratch"/records/*-alpha.md)
worktree=$(sed -n 's/^- Worktree: //p' "$record")
[ "$(git -C "$worktree" rev-parse HEAD)" = "$(git -C "$scratch/Alpha" rev-parse main)" ] || fail "worktree is not at the local tip"
git -C "$scratch/Alpha" worktree list --porcelain | grep -q '^locked' || fail "worktree is not locked"
[ "$(git -C "$scratch/Alpha" rev-parse --abbrev-ref HEAD)" = main ] || fail "the checkout's branch changed"
grep -q "^new-session -d -s push-recovery-alpha -n agent -c $worktree .*push-recovery agent $record" "$scratch/tmux.calls" \
  || fail "agent window not started: $(cat "$scratch/tmux.calls")"
grep -q "PUSH_RECOVERY_AGENT=stub-agent" "$scratch/tmux.calls" || fail "the agent command was not handed to the window"
grep -q "^new-window -d -t =push-recovery-alpha -n watch .*push-recovery watch $record" "$scratch/tmux.calls" \
  || fail "watch window not started"

# The prompt names the rules that matter.
prompt=$(recovery prompt "$record")
for phrase in "Work only in this worktree" "Never force-push" "(push-recovery)\" origin/main" "git push origin HEAD:main" \
              "git branch -u origin/main push-recovery/" "never use -D" \
              "$scratch/bin/push-recovery blocked $record" "$scratch/bin/push-recovery fixed $record"; do
  case $prompt in *"$phrase"*) ;; *) fail "prompt lacks: $phrase" ;; esac
done

# The agent window runs the agent command with the prompt as its last argument.
printf '#!/bin/sh\nprintf "%%s\\n" "$#" "$1" >"$HOME/agent.args"; shift; printf "%%s" "$1" >"$HOME/agent.prompt"\n' >"$scratch/bin/stub-agent"
chmod +x "$scratch/bin/stub-agent"
PATH="$scratch/bin:$PATH" recovery agent "$record"
[ "$(cat "$scratch/agent.args")" = "2
--flag" ] || fail "agent arguments: $(cat "$scratch/agent.args")"
[ "$(cat "$scratch/agent.prompt")" = "$prompt" ] || fail "the agent did not get the prompt"

# The same commit is not tried twice; an open session blocks a second job.
out=$(recovery start)
case $out in *"already tried at"*) ;; *) fail "second start said: $out" ;; esac
echo more >"$scratch/Alpha/g"; git -C "$scratch/Alpha" add g; git -C "$scratch/Alpha" commit -q -m more
row Alpha merge
out=$(STUB_HAS_SESSION=0 recovery start --from-line 5)
case $out in *"session push-recovery-alpha is still open"*) ;; *) fail "open session: $out" ;; esac
# A row whose commit is no longer the branch tip is stale.
out=$(recovery start --from-line 1)
case $out in *"has moved since the failure"*) ;; *) fail "stale row: $out" ;; esac

# blocked: one loose end by prefix and a notification that asks; fixed removes it.
echo "Outcome: BLOCKED which side of f is right?" >>"$record"
recovery blocked "$record" >/dev/null
op=$(cat "$scratch"/queue/*.json)
python3 - "$op" "$record" <<'PY' || fail "blocked op is wrong: $op"
import json, sys
op = json.loads(sys.argv[1])
assert op["op"] == "upsert_by_prefix" and op["prefix"] == "**Push blocked (Alpha):**", op
assert op["text"].startswith(op["prefix"] + " BLOCKED which side of f is right?"), op
assert sys.argv[2] in op["text"] and "tmux attach -t push-recovery-alpha" in op["text"], op
PY
grep -q '^notification show Push blocked: Alpha .*--sound request' "$scratch/herdr.calls" || fail "no blocking notification"
rm "$scratch"/queue/*.json
recovery fixed "$record" >/dev/null
grep -q '"op": "remove_by_prefix".*Push blocked (Alpha)' "$scratch"/queue/*.json || fail "fixed did not remove the loose end"

# watch: past the limit with no Outcome line means blocked; with one, nothing.
rm "$scratch"/queue/*.json; : >"$scratch/herdr.calls"
PUSH_RECOVERY_LIMIT_MINUTES=0 recovery watch "$record"
[ -z "$(ls "$scratch/queue")" ] || fail "watch must stay quiet once there is an outcome"
sed -i.bak '/^Outcome: /d' "$record"
PUSH_RECOVERY_LIMIT_MINUTES=0 recovery watch "$record" >/dev/null
grep -q 'no outcome was written within 0 minutes' "$scratch"/queue/*.json || fail "watch did not raise a missing outcome"

recovery ls | grep -q 'alpha' || fail "ls does not list the record"
PUSH_RECOVERY=0 recovery start | grep -q . && fail "PUSH_RECOVERY=0 must start nothing"

echo "push-recovery: ok"
