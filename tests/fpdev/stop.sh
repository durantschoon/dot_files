#!/bin/sh
# fpdev-stop ends a whole chain (wrapper and child) that matches, reports a
# survivor of SIGTERM, and does nothing when nothing matches.  The chain is a
# stub freeplane.sh that ignores SIGTERM or not, as a test needs.
set -eu
here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"; kill $(pgrep -f "$scratch/stub") 2>/dev/null || true' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
export FPDEV_STOP_MATCH="$scratch/stub"

cat > "$scratch/stub-plain" <<STUB
#!/bin/sh
$scratch/stub-child &
wait
STUB
printf '#!/bin/sh\nsleep 300\n' > "$scratch/stub-child"
printf '#!/bin/sh\ntrap "" TERM\nwhile :; do sleep 1; done\n' > "$scratch/stub-stubborn"
chmod +x "$scratch"/stub-*

sh "$here/bin/fpdev-stop" | grep -q 'no dev Freeplane' || fail "idle case"

"$scratch/stub-plain" & sleep 0.5
[ -n "$(pgrep -f "$scratch/stub")" ] || fail "stub did not start"
sh "$here/bin/fpdev-stop" -n | grep -q stub || fail "-n listed nothing"
[ -n "$(pgrep -f "$scratch/stub")" ] || fail "-n stopped the chain"
sh "$here/bin/fpdev-stop" | grep -q stopped || fail "SIGTERM did not stop the chain"
[ -z "$(pgrep -f "$scratch/stub")" ] || fail "chain left behind"

"$scratch/stub-stubborn" & sleep 0.5
if FPDEV_STOP_TRIES=1 sh "$here/bin/fpdev-stop" >/dev/null 2>&1; then fail "stubborn survivor not reported"; fi
sh "$here/bin/fpdev-stop" -f | grep -q stopped || fail "-f did not stop it"
[ -z "$(pgrep -f "$scratch/stub")" ] || fail "stubborn left behind"
echo "fpdev-stop: ok"
