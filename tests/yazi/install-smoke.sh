#!/usr/bin/env bash
# tests/yazi/install-smoke.sh -- smoke test for bin/install-yazi.sh.
#
#   bash tests/yazi/install-smoke.sh        (make check-yazi-install-tests)
#
# No network and nothing outside a scratch directory: $HOME is a temp dir and
# `curl' is a fake on PATH that serves release JSON and a zip of fake yazi/ya
# scripts out of that directory.  The target is pinned with
# YAZI_INSTALL_TARGET so the assertions are the same on every Linux host.
# Skipped on macOS, where the script takes the Homebrew path.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../../bin/install-yazi.sh"

if [ "$(uname -s)" != Linux ]; then
    echo "skip: install-yazi.sh downloads releases only on Linux"
    exit 0
fi
for tool in python3 sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || { echo "skip: $tool not found"; exit 0; }
done

BASE="$(mktemp -d "${TMPDIR:-/tmp}/yazi-install-smoke.XXXXXX")"
trap 'rm -rf "$BASE"' EXIT

FAILS=0; N=0
pass() { N=$((N + 1)); printf '  ok   %s\n' "$1"; }
fail() { N=$((N + 1)); FAILS=$((FAILS + 1)); printf '  FAIL %s\n' "$1"; }
assert() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$msg"; else fail "$msg"; fi; }
refute() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$msg"; else pass "$msg"; fi; }

TARGET=x86_64-unknown-linux-musl
SERVE="$BASE/serve"; FAKEBIN="$BASE/bin"; HOMEDIR="$BASE/home"
mkdir -p "$SERVE" "$FAKEBIN" "$HOMEDIR"

# publish VERSION [DIGEST]: a release zip and JSON naming it.  DIGEST
# defaults to the zip's real sha256; "none" leaves the digest out.
publish() {
    local version="$1" digest="${2:-}" d="$BASE/build/yazi-$TARGET"
    rm -rf "$BASE/build"; mkdir -p "$d"
    printf '#!/bin/sh\necho "Yazi %s (fake)"\n' "$version" > "$d/yazi"
    printf '#!/bin/sh\necho "Ya %s (fake)"\n' "$version" > "$d/ya"
    chmod +x "$d/yazi" "$d/ya"
    rm -f "$SERVE/yazi-$TARGET.zip"
    (cd "$BASE/build" && python3 -I -c '
import os, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    for root, _, files in os.walk("."):
        for f in files:
            p = os.path.join(root, f)
            info = zipfile.ZipInfo(os.path.relpath(p))
            info.external_attr = 0o755 << 16
            z.writestr(info, open(p, "rb").read())
' "$SERVE/yazi-$TARGET.zip")
    [ -n "$digest" ] || digest="$(sha256sum "$SERVE/yazi-$TARGET.zip" | cut -d' ' -f1)"
    local field="\"digest\": \"sha256:$digest\","
    [ "$digest" = none ] && field=""
    cat > "$SERVE/latest" <<JSON
{"tag_name": "v$version", "assets": [
  {"name": "yazi-other.zip", "digest": "sha256:00", "browser_download_url": "https://example.invalid/yazi-other.zip"},
  {"name": "yazi-$TARGET.zip", $field "browser_download_url": "https://example.invalid/dl/yazi-$TARGET.zip"}
]}
JSON
}

# The fake curl: `curl -fsSL URL' to stdout, `-o FILE' to FILE.
cat > "$FAKEBIN/curl" <<FAKE
#!/usr/bin/env bash
out=""; url=""
while [ \$# -gt 0 ]; do
    case "\$1" in -o) out="\$2"; shift ;; -*) ;; *) url="\$1" ;; esac
    shift
done
echo "\$url" >> "$BASE/requests"
file="$SERVE/\${url##*/}"
[ -f "\$file" ] || exit 22
if [ -n "\$out" ]; then cat "\$file" > "\$out"; else cat "\$file"; fi
FAKE
chmod +x "$FAKEBIN/curl"

run() {
    env -i HOME="$HOMEDIR" PATH="$FAKEBIN:/usr/bin:/bin:$(dirname "$(command -v python3)")" \
        YAZI_INSTALL_TARGET="$TARGET" YAZI_RELEASE_API="https://example.invalid/latest" \
        bash "$SCRIPT" "$@" > "$BASE/out" 2>&1
}

echo "install-yazi.sh"

publish 1.2.3
assert "fresh install succeeds" run
assert "yazi is in ~/.local/bin and runs" "$HOMEDIR/.local/bin/yazi" --version
assert "ya is in ~/.local/bin" test -x "$HOMEDIR/.local/bin/ya"
assert "the digest was checked" grep -q 'sha256 matches' "$BASE/out"
assert "the helper report ran" grep -q 'preview helpers' "$BASE/out"

: > "$BASE/requests"
assert "a second run succeeds" run
assert "a second run downloads nothing" test ! -s "$BASE/requests"

publish 1.2.4
assert "--force reinstalls" run --force
assert "--force installed the new version" sh -c "'$HOMEDIR/.local/bin/yazi' --version | grep -q 1.2.4"

publish 1.2.5 "$(printf '0%.0s' $(seq 64))"
refute "a digest mismatch fails" run --force
assert "the mismatch is reported" grep -q 'sha256 mismatch' "$BASE/out"
assert "the old binary is left in place" sh -c "'$HOMEDIR/.local/bin/yazi' --version | grep -q 1.2.4"

publish 1.2.6 none
assert "no digest still installs" run --force
assert "no digest warns" grep -q 'not verified' "$BASE/out"

rm -f "$SERVE/latest"
refute "unreachable metadata fails" run --force

echo "$((N - FAILS))/$N passed"
[ "$FAILS" -eq 0 ]
