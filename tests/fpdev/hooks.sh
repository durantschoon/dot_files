#!/bin/sh
# fpdev starts Freeplane with the edit-state hooks only when it is told where
# they are (FP_EDIT_STATE_DIR, usually from private/fpdev.rc), and puts the
# adopt script into the profile.  freeplane.sh is a stub that records its
# arguments and JAVA_OPTS.
set -eu
here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home" FP_HOME="$scratch/fp" FPDEV_LOG="$scratch/fp.log" XDG_CONFIG_HOME="$scratch/config"
unset JAVA_OPTS FP_EDIT_STATE FP_EDIT_STATE_DIR FPDEV_RC || true
mkdir -p "$HOME" "$FP_HOME/BIN" "$scratch/ext"
cat > "$FP_HOME/BIN/freeplane.sh" <<'STUB'
#!/bin/sh
{ printf 'arg=%s\n' "$@"; printf 'opts=%s\n' "${JAVA_OPTS:-}"; } > "$FP_HOME/call"
STUB
chmod +x "$FP_HOME/BIN/freeplane.sh"
fail() { echo "FAIL: $*" >&2; cat "$FP_HOME/call" >&2 2>/dev/null || true; exit 1; }
# run [fpdev args]: start fpdev and wait for the stub's record.
run() {
    rm -f "$FP_HOME/call"
    sh "$here/bin/fpdev" "$@"
    tries=0
    until [ -s "$FP_HOME/call" ]; do
        tries=$((tries + 1)); [ "$tries" -lt 50 ] || fail "freeplane.sh was not started"
        sleep 0.1
    done
}
profile_copy="$XDG_CONFIG_HOME/freeplane/1.12.x/scripts/llm_edit_state_adopt.clj"

run
grep -qx "arg=$HOME/MindMaps/proton_era/ProtonMetaMap.mm" "$FP_HOME/call" || fail "default map missing"
grep -q -- '-R' "$FP_HOME/call" && fail "hooks loaded with no directory given"
grep -q 'llm.edit.state' "$FP_HOME/call" && fail "hook option set with no directory given"

echo '; hooks' > "$scratch/ext/llm_edit_state.clj"
echo '; adopt v1' > "$scratch/ext/llm_edit_state_adopt.clj"
export FPDEV_RC="$scratch/fpdev.rc"
echo "FP_EDIT_STATE_DIR=$scratch/ext" > "$FPDEV_RC"
run "$scratch/some.mm"
[ "$(sed -n 1p "$FP_HOME/call")" = "arg=-R$scratch/ext/llm_edit_state.clj" ] || fail "startup script is not the first argument"
[ "$(sed -n 2p "$FP_HOME/call")" = "arg=$scratch/some.mm" ] || fail "the map was not passed on"
grep -q "^opts=-Dllm.edit.state.dir=$scratch/ext " "$FP_HOME/call" || fail "hook directory option missing"
cmp -s "$scratch/ext/llm_edit_state_adopt.clj" "$profile_copy" || fail "adopt script not copied into the profile"

echo '; adopt v2' > "$scratch/ext/llm_edit_state_adopt.clj"
run
cmp -s "$scratch/ext/llm_edit_state_adopt.clj" "$profile_copy" || fail "changed adopt script not copied again"

FP_EDIT_STATE=0 run
grep -q -- '-R' "$FP_HOME/call" && fail "FP_EDIT_STATE=0 did not skip the hooks"

rm "$scratch/ext/llm_edit_state.clj"
run
grep -q -- '-R' "$FP_HOME/call" && fail "hooks loaded although llm_edit_state.clj is gone"
echo "fpdev hooks: ok"
