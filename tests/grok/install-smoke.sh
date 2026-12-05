#!/usr/bin/env bash
# tests/grok/install-smoke.sh -- smoke test for bin/install-grok.sh.
#
#   bash tests/grok/install-smoke.sh        (make check-grok-install-tests)
#
# No network and nothing outside a scratch directory: $HOME is a temp dir and
# `curl' is a fake on PATH that serves a fake grok (a shell script that
# answers --version and `completions') out of that directory, with the
# x-goog-hash header the release bucket sends.  The platform is pinned with
# GROK_INSTALL_PLATFORM, so the same assertions run on every host.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../../bin/install-grok.sh"
BASE="$(mktemp -d "${TMPDIR:-/tmp}/grok-install-smoke.XXXXXX")"
trap 'rm -rf "$BASE"' EXIT

FAILS=0; N=0
pass() { N=$((N + 1)); printf '  ok   %s\n' "$1"; }
fail() { N=$((N + 1)); FAILS=$((FAILS + 1)); printf '  FAIL %s\n' "$1"; }
assert() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$msg"; else fail "$msg"; fi; }
refute() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$msg"; else pass "$msg"; fi; }

SERVE="$BASE/serve"; FAKEBIN="$BASE/bin"
mkdir -p "$SERVE" "$FAKEBIN" "$BASE/home"

# The header carries base64 of the 16 raw bytes, not the hex digits.
hex_to_b64() {
    local hex="$1" i bytes=""
    for ((i = 0; i < ${#hex}; i += 2)); do bytes+="\\x${hex:i:2}"; done
    printf '%b' "$bytes" | base64
}

# What the fake server holds: the stable pointer and one gzipped release per
# platform.  The md5 it advertises is computed here, unless a test replaces it.
publish() {
    local version="$1" platform="$2"
    printf '%s\n' "$version" > "$SERVE/stable"
    cat > "$SERVE/grok-$version-$platform" <<FAKE
#!/bin/sh
case "\$1" in
    --version)   echo "grok $version (fake $platform)" ;;
    completions) echo "# fake \$2 completions" ;;
    *)           exit 0 ;;
esac
FAKE
    gzip -c "$SERVE/grok-$version-$platform" > "$SERVE/grok-$version-$platform.gz"
    local hex
    if command -v md5sum >/dev/null 2>&1; then
        hex="$(md5sum "$SERVE/grok-$version-$platform.gz" | cut -d' ' -f1)"
    else
        hex="$(md5 -q "$SERVE/grok-$version-$platform.gz")"
    fi
    hex_to_b64 "$hex" > "$SERVE/grok-$version-$platform.gz.md5b64"
}

# The fake curl understands the three shapes install-grok.sh uses:
#   curl -fsSL URL            body to stdout
#   curl -fsSL -o FILE URL    body to FILE
#   curl -fsSL --head URL     headers to stdout, with x-goog-hash
# Every request is appended to $BASE/requests.
cat > "$FAKEBIN/curl" <<FAKE
#!/usr/bin/env bash
out=""; head=0; url=""
while [ \$# -gt 0 ]; do
    case "\$1" in
        -o)     out="\$2"; shift ;;
        --head) head=1 ;;
        -*)     ;;
        *)      url="\$1" ;;
    esac
    shift
done
echo "\$head \$url" >> "$BASE/requests"
file="$SERVE/\${url##*/}"
[ -f "\$file" ] || exit 22
if [ "\$head" = 1 ]; then
    printf 'HTTP/2 200 \r\n'
    if [ -f "\$file.md5b64" ]; then
        printf 'x-goog-hash: crc32c=AAAAAA==\r\n'
        printf 'x-goog-hash: md5=%s\r\n' "\$(cat "\$file.md5b64")"
    fi
    printf '\r\n'
elif [ -n "\$out" ]; then
    cp "\$file" "\$out"
else
    cat "\$file"
fi
FAKE
chmod +x "$FAKEBIN/curl"

run_install() {
    HOME="$BASE/home" XDG_CONFIG_HOME="" CURSOR_CONFIG_DIR="" PATH="$FAKEBIN:$PATH" \
        GROK_INSTALL_PLATFORM="${PLATFORM:-linux-aarch64}" bash "$SCRIPT" "$@"
}
H="$BASE/home"

# The shell profile the official installer would edit.  It must come out of
# every run below exactly as it went in.
printf '# owned by dot_files\n' > "$H/.zshrc"

# 1. A fresh install.
publish 1.0.104 linux-aarch64
OUT="$(run_install 2>&1)"; RC=$?
assert "a fresh install exits 0"                         test $RC -eq 0
assert "… the binary is in the official place"           test -x "$H/.grok/downloads/grok-linux-aarch64"
assert "… ~/.grok/bin/grok is a relative link to it"     test "$(readlink "$H/.grok/bin/grok")" = ../downloads/grok-linux-aarch64
assert "… and so is ~/.grok/bin/agent"                   test "$(readlink "$H/.grok/bin/agent")" = ../downloads/grok-linux-aarch64
assert "… ~/.local/bin/grok runs it"                     grep -q 'grok 1.0.104' <<<"$("$H/.local/bin/grok" --version 2>&1)"
refute "… agent is not put on PATH"                      test -e "$H/.local/bin/agent"
assert "… zsh completions are generated"                 grep -q 'fake zsh completions' "$H/.grok/completions/zsh/_grok"
assert "… the installer is recorded for grok update"     grep -qx 'installer = "internal"' "$H/.grok/config.toml"
assert "… the checksum was verified, and said so"        grep -q 'checksum verified' <<<"$OUT"
assert "… against the bucket, not the download host"     grep -q '^1 https://storage.googleapis.com/.*grok-1.0.104-linux-aarch64.gz$' "$BASE/requests"
assert "… the shell profile is untouched"                test "$(cat "$H/.zshrc")" = '# owned by dot_files'
refute "… and has no backup beside it"                   compgen -G "$H/.zshrc.bak.*"

# 2. Running it again does nothing.
: > "$BASE/requests"
OUT="$(run_install 2>&1)"; RC=$?
assert "a second run exits 0"                            test $RC -eq 0
assert "… says grok is already installed"                grep -q 'already installed' <<<"$OUT"
refute "… and downloads nothing"                         test -s "$BASE/requests"

# 3. --force installs the current stable release over it.
publish 1.0.105 linux-aarch64
OUT="$(run_install --force 2>&1)"; RC=$?
assert "--force exits 0"                                 test $RC -eq 0
assert "… and installs the new stable version"           grep -q 'grok 1.0.105' <<<"$("$H/.local/bin/grok" --version 2>&1)"

# 4. A download that does not match the published hash is refused, and the
# working install stays.
publish 1.0.106 linux-aarch64
hex_to_b64 00000000000000000000000000000000 > "$SERVE/grok-1.0.106-linux-aarch64.gz.md5b64"
OUT="$(run_install --force 2>&1)"; RC=$?
assert "a checksum mismatch exits non-zero"              test $RC -ne 0
assert "… saying so"                                     grep -q 'checksum mismatch' <<<"$OUT"
assert "… and keeps the install that worked"             grep -q 'grok 1.0.105' <<<"$("$H/.local/bin/grok" --version 2>&1)"

# 5. No published hash: installed, with a warning (what the official
# installer always does).
publish 1.0.107 linux-aarch64
rm -f "$SERVE/grok-1.0.107-linux-aarch64.gz.md5b64"
OUT="$(run_install --force 2>&1)"; RC=$?
assert "with no published hash it still installs"        test $RC -eq 0
assert "… and warns that nothing was verified"           grep -q 'installing unverified' <<<"$OUT"

# 6. A download that does not run is refused.
publish 1.0.108 linux-aarch64
: > "$SERVE/grok-1.0.108-linux-aarch64"
gzip -c "$SERVE/grok-1.0.108-linux-aarch64" > "$SERVE/grok-1.0.108-linux-aarch64.gz"
rm -f "$SERVE/grok-1.0.108-linux-aarch64.gz.md5b64"
OUT="$(run_install --force 2>&1)"; RC=$?
assert "an empty download exits non-zero"                test $RC -ne 0
assert "… and keeps the install that worked"             grep -q 'grok 1.0.107' <<<"$("$H/.local/bin/grok" --version 2>&1)"

# 7. The build on PATH is for another platform (the official installer's
# pick under Rosetta): it is not "already installed", and is replaced.
publish 1.0.107 linux-x86_64
OUT="$(PLATFORM=linux-x86_64 run_install 2>&1)"; RC=$?
assert "another platform's build is installed on request" test "$(readlink "$H/.grok/bin/grok")" = ../downloads/grok-linux-x86_64
publish 1.0.107 linux-aarch64
OUT="$(run_install 2>&1)"; RC=$?
assert "a grok that is the wrong build is not left alone" test $RC -eq 0
assert "… it says it is replacing it"                    grep -q 'not the linux-aarch64 build' <<<"$OUT"
assert "… and PATH leads to the right build again"       test "$H/.local/bin/grok" -ef "$H/.grok/downloads/grok-linux-aarch64"

# 8. An existing config: a [cli] table is left alone, a config without one
# gains it and keeps the rest.
printf '[cli]\ninstaller = "mine"\n' > "$H/.grok/config.toml"
run_install --force >/dev/null 2>&1
assert "an existing [cli] table is left alone"           grep -qx 'installer = "mine"' "$H/.grok/config.toml"
printf '[ui]\ntheme = "dark"\n' > "$H/.grok/config.toml"
run_install --force >/dev/null 2>&1
assert "a config without [cli] gains it"                 grep -qx 'installer = "internal"' "$H/.grok/config.toml"
assert "… and keeps what it had"                         grep -qx 'theme = "dark"' "$H/.grok/config.toml"

# 9. The Cursor CLI's switch record: stop rather than take the names.
rm -f "$H/.local/bin/grok"
mkdir -p "$H/.cursor"; printf '{"schema":1,"state":"active"}\n' > "$H/.cursor/grok-switch.json"
OUT="$(run_install 2>&1)"; RC=$?
assert "with a Cursor switch record it exits non-zero"   test $RC -ne 0
assert "… naming the record"                             grep -q 'grok-switch.json' <<<"$OUT"
refute "… and does not put grok back on PATH"            test -e "$H/.local/bin/grok"
rm -rf "$H/.cursor"

# 10. An unknown platform override is refused before anything is fetched.
: > "$BASE/requests"
OUT="$(PLATFORM=plan9-mips run_install --force 2>&1)"; RC=$?
assert "a bad GROK_INSTALL_PLATFORM exits non-zero"      test $RC -ne 0
refute "… without a single request"                      test -s "$BASE/requests"

assert "the shell profile is still untouched at the end" test "$(cat "$H/.zshrc")" = '# owned by dot_files'

printf 'grok-install-smoke: %d/%d passed\n' "$((N - FAILS))" "$N"
[ "$FAILS" -eq 0 ]
