#!/bin/sh
# zpdev starts ZPlane with the edit-state hooks only when it is told where
# they are (FP_EDIT_STATE_DIR, usually from private/zpdev.rc), and puts the
# adopt script into the profile.  freeplane.sh is a stub that records its
# arguments and JAVA_OPTS.
set -eu
here=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home" FP_HOME="$scratch/fp" ZPDEV_LOG="$scratch/fp.log" XDG_CONFIG_HOME="$scratch/config"
unset JAVA_OPTS FP_EDIT_STATE FP_EDIT_STATE_DIR ZPDEV_RC FPDEV_RC FPDEV_LOG ZPDEV_ICON_STYLE || true
mkdir -p "$HOME" "$FP_HOME/BIN" "$scratch/ext"
cat > "$FP_HOME/BIN/freeplane.sh" <<'STUB'
#!/bin/sh
{ printf 'arg=%s\n' "$@"; printf 'opts=%s\n' "${JAVA_OPTS:-}"; } > "$FP_HOME/call"
STUB
chmod +x "$FP_HOME/BIN/freeplane.sh"
fail() { echo "FAIL: $*" >&2; cat "$FP_HOME/call" >&2 2>/dev/null || true; exit 1; }
# run [zpdev args]: start zpdev and wait for the stub's record.
run() {
    rm -f "$FP_HOME/call"
    sh "$here/bin/zpdev" "$@"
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
# The rc file: private/zpdev.rc, else the old private/fpdev.rc, else
# ZPDEV_RC (or its old name FPDEV_RC) when set.
mkdir -p "$HOME/dot_files/private"
echo "FP_EDIT_STATE_DIR=$scratch/ext" > "$HOME/dot_files/private/fpdev.rc"
run
grep -q -- "^arg=-R$scratch/ext/" "$FP_HOME/call" || fail "private/fpdev.rc was not read as the fallback"
echo "FP_EDIT_STATE_DIR=$scratch/nowhere" > "$HOME/dot_files/private/zpdev.rc"
run
grep -q -- '-R' "$FP_HOME/call" && fail "private/zpdev.rc did not win over private/fpdev.rc"
rm "$HOME/dot_files/private/zpdev.rc" "$HOME/dot_files/private/fpdev.rc"
echo "FP_EDIT_STATE_DIR=$scratch/ext" > "$scratch/old.rc"
# (export and unset, not VAR=x run: whether that assignment outlives a
# function call is unspecified in POSIX sh.)
FPDEV_RC="$scratch/old.rc"; export FPDEV_RC
run
grep -q -- "^arg=-R$scratch/ext/" "$FP_HOME/call" || fail "FPDEV_RC (old name) was not read"
unset FPDEV_RC
export ZPDEV_RC="$scratch/zpdev.rc"
echo "FP_EDIT_STATE_DIR=$scratch/ext" > "$ZPDEV_RC"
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

# The ZPlane icon: made from the fork's icon into ~/.cache/zpdev (and copied
# to the old fpdev path that the product's bb.edn still reads) and passed to
# Java; remade when ZPDEV_ICON_STYLE changes; with a source that is not a
# usable PNG, the plain icon is passed instead.
icon_dir="$FP_HOME/freeplane/src/editor/resources/images"
mkdir -p "$icon_dir"
python3 - "$icon_dir/Freeplane_frame_icon_512x512.png" <<'PY'
import struct, sys, zlib
def chunk(kind, payload):
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))
size = 64
raw = b"".join(b"\x00" + bytes((40, 120, 200, 255)) * size for _ in range(size))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
                              + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
PY
run
zp_icon="$HOME/.cache/zpdev/zplane-512.png"
legacy_icon="$HOME/.cache/fpdev/freeplane-dev-512.png"
[ -s "$zp_icon" ] || fail "the ZPlane icon was not made"
cmp -s "$zp_icon" "$icon_dir/Freeplane_frame_icon_512x512.png" && fail "the ZPlane icon is the plain icon"
cmp -s "$zp_icon" "$legacy_icon" || fail "the legacy copy for bb.edn was not written"
grep -q "^opts=.*-Xdock:icon=$zp_icon " "$FP_HOME/call" || fail "the ZPlane icon was not passed to Java"
cp "$zp_icon" "$scratch/default-icon.png"
ZPDEV_ICON_STYLE=badge; export ZPDEV_ICON_STYLE
run
cmp -s "$zp_icon" "$scratch/default-icon.png" && fail "ZPDEV_ICON_STYLE=badge did not remake the icon"
unset ZPDEV_ICON_STYLE
run
cmp -s "$zp_icon" "$scratch/default-icon.png" || fail "unsetting ZPDEV_ICON_STYLE did not bring the default back"
echo "not a png" > "$icon_dir/Freeplane_frame_icon_512x512.png"
sleep 1; touch "$icon_dir/Freeplane_frame_icon_512x512.png"
run
[ -e "$zp_icon" ] && fail "a ZPlane icon was kept although its source cannot be read"
[ -e "$legacy_icon" ] && fail "the legacy icon copy was kept although its source cannot be read"
grep -q "^opts=.*-Xdock:icon=$icon_dir/Freeplane_frame_icon_512x512.png " "$FP_HOME/call" || fail "no fallback to the plain icon"

# FP_ALLOW_SCRIPT_EXEC: off by default; on, it sets the key in the profile's
# auto.properties, keeps the other lines, and says so every time.
props="$XDG_CONFIG_HOME/freeplane/1.12.x/auto.properties"
mkdir -p "$scratch/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/notices"\n' "$scratch" > "$scratch/bin/osascript"
chmod +x "$scratch/bin/osascript"
PATH="$scratch/bin:$PATH"; export PATH
printf 'language=en\nexecute_scripts_without_exec_restriction=false\n' > "$props"
run
grep -qx 'execute_scripts_without_exec_restriction=false' "$props" || fail "the switch was changed without FP_ALLOW_SCRIPT_EXEC"
[ ! -e "$scratch/notices" ] || fail "a notice was shown without FP_ALLOW_SCRIPT_EXEC"
FP_ALLOW_SCRIPT_EXEC=1 run 2>"$scratch/stderr"
grep -qx 'execute_scripts_without_exec_restriction=true' "$props" || fail "the switch was not turned on"
grep -qx 'language=en' "$props" || fail "another line of auto.properties was lost"
[ "$(grep -c 'execute_scripts_without_exec_restriction' "$props")" = 1 ] || fail "the key is there twice"
grep -q 'was just turned on by zpdev' "$scratch/notices" || fail "no notification when the switch was turned on"
grep -q 'may run other programs' "$scratch/stderr" || fail "nothing on stderr when the switch was turned on"
FP_ALLOW_SCRIPT_EXEC=1 run 2>/dev/null
[ "$(grep -c 'is on' "$scratch/notices")" = 1 ] || fail "no notification on a later start"
echo "zpdev hooks: ok"
