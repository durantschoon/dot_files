#!/usr/bin/env bash
# homebase tick pushes private repos through pushahead's unattended mode, and
# writes a log line only when the outcome changed.  The tick runs against a
# scratch state dir and a stub mr that records how it was called.
set -euo pipefail

here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

mkdir -p "$scratch/bin" "$scratch/state" "$scratch/repo"
cp "$here/bin/homebase" "$scratch/bin/"
# Stand-ins for the tick's other jobs, so nothing real runs.
printf '#!/bin/sh\nexit 0\n' >"$scratch/bin/mr-agents"
cp "$scratch/bin/mr-agents" "$scratch/bin/mr-hygiene"
cat >"$scratch/bin/mr" <<'SH'
#!/bin/sh
printf '%s|%s|%s\n' "${MR_PUSHAHEAD_UNATTENDED:-unset}" "$PWD" "$*" >>"$HOME/mr.calls"
[ -z "${STUB_OUTPUT:-}" ] || printf '%s\n' "$STUB_OUTPUT"
exit "${STUB_STATUS:-0}"
SH
chmod +x "$scratch/bin/"*
printf 'name=test\nsince=now\n' >"$scratch/state/active"
cp "$here/.mrconfig" "$scratch/.mrconfig"

tick() {
  : >"$scratch/state/tick.log"
  HOME="$scratch" HOMEBASE_STATE="$scratch/state" HOMEBASE_AUTOSAVE_REPO="$scratch/repo" \
    bash "$scratch/bin/homebase" tick
}
fail() { echo "FAIL: $*" >&2; cat "$scratch/state/tick.log" >&2; exit 1; }
logged() { grep -q "push-private: $1" "$scratch/state/tick.log"; }

tick || fail "tick failed with nothing to push"
[ "$(cat "$scratch/mr.calls")" = "1|$scratch|-d / -m pushahead" ] \
  || fail "mr was not called unattended, from HOME, as 'mr -d / -m pushahead': $(cat "$scratch/mr.calls")"
if logged ''; then fail "nothing to push should log nothing"; fi

pushed='mr pushahead: /home/x/Repos/a
   1111111..2222222  main -> main'
STUB_OUTPUT=$pushed tick || fail "tick failed on a push"
logged '1 repo(s) tried, 0 not pushed' || fail "a push was not logged"

blocked='mr pushahead: /home/x/Repos/b
pushahead: /home/x/Repos/b: unattended: the remote has 2 new commit(s); not rebased or merged, not pushed; run mr-push-ahead
mr pushahead: failed (1 failed)'
STUB_OUTPUT=$blocked STUB_STATUS=1 tick || fail "a blocked repo must not fail the tick"
logged '1 repo(s) tried, 1 not pushed' || fail "a blocked repo was not logged"
STUB_OUTPUT=$blocked STUB_STATUS=1 tick || fail "tick failed on the second blocked run"
if logged ''; then fail "the same outcome should be logged once"; fi

tick || fail "tick failed after the block cleared"
logged 'nothing left to push' || fail "the block clearing was not logged"

: >"$scratch/mr.calls"
HOMEBASE_PUSH_PRIVATE=0 tick || fail "tick failed with the push turned off"
[ ! -s "$scratch/mr.calls" ] || fail "HOMEBASE_PUSH_PRIVATE=0 must not call mr"

# A deployed .mrconfig without the unattended mode would push everything.
printf 'pushahead =\n    git push\n' >"$scratch/.mrconfig"
STUB_OUTPUT=$pushed tick || fail "tick failed with an old .mrconfig"
[ ! -s "$scratch/mr.calls" ] || fail "mr must not be called when ~/.mrconfig lacks the unattended mode"
logged '.*no unattended pushahead' || fail "the old .mrconfig was not logged"

echo "homebase push-private: ok"
