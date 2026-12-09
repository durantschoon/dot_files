#!/usr/bin/env bash
# tests/brew/ensure-smoke.sh -- smoke test for bin/brew-ensure and for the
# install scripts and Makefile lines that go through it.
#
#   bash tests/brew/ensure-smoke.sh        (make check-brew-ensure-tests)
#
# What it is for: `make all' in a macOS account that does not own Homebrew (a
# second user on the same Mac).  Nothing real is touched: brew is a fake under
# a scratch directory (BREW_ENSURE_BREW names it, so a real /opt/homebrew is
# never asked anything), HOME is a scratch directory, and curl, uname and id
# are fakes on PATH.  "Another account owns Homebrew" is the fake id reporting
# a uid that does not own the fake Cellar; no second account is needed.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
ENSURE="$REPO/bin/brew-ensure"
BASE="$(mktemp -d "${TMPDIR:-/tmp}/brew-ensure-smoke.XXXXXX")"
trap 'command rm -rf -- "$BASE"' EXIT

FAILS=0; N=0
pass() { N=$((N + 1)); printf '  ok   %s\n' "$1"; }
fail() { N=$((N + 1)); FAILS=$((FAILS + 1)); printf '  FAIL %s\n' "$1"; }
assert() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$msg"; else fail "$msg"; fi; }
refute() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$msg"; else pass "$msg"; fi; }
has() { grep -qF -- "$1" <<<"$2"; }

PREFIX="$BASE/homebrew"; FAKEBIN="$BASE/fakebin"; H="$BASE/home"; CALLS="$BASE/calls"
mkdir -p "$PREFIX/bin" "$PREFIX/Cellar" "$PREFIX/opt" "$PREFIX/Caskroom" "$FAKEBIN" "$H"
REAL_ID="$(command -v id)"; REAL_UNAME="$(command -v uname)"
MY_NAME="$(ls -ld "$PREFIX/Cellar" | awk '{print $3}')"

# The fake brew: --prefix, and an install that records its arguments and
# leaves what a real one would (opt/NAME or Caskroom/NAME, and a bin/NAME that
# answers --version).  FAKE_BREW_FAIL makes install fail.
cat > "$PREFIX/bin/brew" <<FAKE
#!/bin/sh
case "\$1" in
    --prefix) echo "$PREFIX"; exit 0 ;;
    install)
        echo "\$*" >> "$CALLS"
        [ -z "\${FAKE_BREW_FAIL-}" ] || { echo "fake brew: install refused" >&2; exit 1; }
        shift; kind=formula
        for name in "\$@"; do
            case "\$name" in --cask) kind=cask; continue ;; esac
            if [ "\$kind" = cask ]; then mkdir -p "$PREFIX/Caskroom/\$name"; continue; fi
            mkdir -p "$PREFIX/opt/\$name"
            printf '#!/bin/sh\necho "%s 1.0 (fake brew)"\n' "\$name" > "$PREFIX/bin/\$name"
            chmod +x "$PREFIX/bin/\$name"
        done ;;
    *) echo "fake brew: unexpected \$*" >&2; exit 64 ;;
esac
FAKE
# id -u answers FAKE_UID when set; everything else is the real id.
cat > "$FAKEBIN/id" <<FAKE
#!/bin/sh
[ "\$1" = -u ] && [ -n "\${FAKE_UID-}" ] && { echo "\$FAKE_UID"; exit 0; }
exec "$REAL_ID" "\$@"
FAKE
# uname -s answers Darwin: the scripts take their macOS branch on any host.
cat > "$FAKEBIN/uname" <<FAKE
#!/bin/sh
[ "\$1" = -s ] && { echo Darwin; exit 0; }
exec "$REAL_UNAME" "\$@"
FAKE
# curl prints an "official installer": a script that puts a working NAME in
# ~/.local/bin, NAME being the tool whose install URL was asked for.
cat > "$FAKEBIN/curl" <<FAKE
#!/bin/sh
echo "\$*" >> "$BASE/curl-calls"
for arg in "\$@"; do
    case "\$arg" in
        *astral.sh/uv*) tool=uv ;;
        *herdr.dev*)    tool=herdr ;;
    esac
done
[ -n "\${tool-}" ] || { echo "fake curl: unexpected \$*" >&2; exit 22; }
cat <<INSTALLER
mkdir -p "\\\$HOME/.local/bin"
printf '#!/bin/sh\\necho "\$tool 1.0 (official installer)"\\n' > "\\\$HOME/.local/bin/\$tool"
chmod +x "\\\$HOME/.local/bin/\$tool"
INSTALLER
FAKE
chmod +x "$PREFIX/bin/brew" "$FAKEBIN/id" "$FAKEBIN/uname" "$FAKEBIN/curl"

# run_as mine|other COMMAND...: with the fakes first on a minimal PATH, the
# fake brew pinned, and Homebrew owned by this account or by another.
run_as() {
    local who="$1"; shift
    local uid=""; [ "$who" = other ] && uid=99999
    env -i HOME="$H" PATH="$FAKEBIN:$PREFIX/bin:/usr/bin:/bin" BREW_ENSURE_BREW="$PREFIX/bin/brew" \
        FAKE_UID="$uid" FAKE_BREW_FAIL="${FAKE_BREW_FAIL-}" "$@"
}
RECORD="$H/.local/state/dot_files/brew-missing"
installed() { mkdir -p "$PREFIX/opt/$1"; }
calls() { cat "$CALLS" 2>/dev/null; }

# 1. No brew anywhere it is told to look.
OUT="$(env -i HOME="$H" PATH="/usr/bin:/bin" BREW_ENSURE_BREW="$BASE/no-such-brew" "$ENSURE" jq 2>&1)"; RC=$?
assert "with no brew, naming a package exits 2"           test $RC -eq 2
assert "… and says to install Homebrew"                   has "install Homebrew first" "$OUT"
env -i HOME="$H" PATH="/usr/bin:/bin" BREW_ENSURE_BREW="$BASE/no-such-brew" "$ENSURE" --mine >/dev/null 2>&1; RC=$?
assert "… and --mine exits 2"                             test $RC -eq 2

# 2. Usage.
run_as mine "$ENSURE" >/dev/null 2>&1; RC=$?
assert "no package name is a usage error (2)"             test $RC -eq 2
run_as mine "$ENSURE" --frobnicate jq >/dev/null 2>&1; RC=$?
assert "an unknown option is a usage error (2)"           test $RC -eq 2
refute "… and neither reached brew install"               test -s "$CALLS"

# 3. This account owns Homebrew: only what is missing is installed.
installed jq; installed fd
run_as mine "$ENSURE" --mine; RC=$?
assert "--mine exits 0 for the owner"                     test $RC -eq 0
OUT="$(run_as mine "$ENSURE" jq fd 2>&1)"; RC=$?
assert "the owner, everything installed: exit 0"          test $RC -eq 0
refute "… and brew install is not run at all"             test -s "$CALLS"
OUT="$(run_as mine "$ENSURE" jq eza fd direnv 2>&1)"; RC=$?
assert "the owner, two missing: exit 0"                   test $RC -eq 0
assert "… one brew install, of exactly the missing two"   test "$(calls)" = "install eza direnv"
assert "… which are installed now"                        test -d "$PREFIX/opt/eza" -a -d "$PREFIX/opt/direnv"
refute "… and nothing is recorded as missing"             test -e "$RECORD"
: > "$CALLS"
run_as mine "$ENSURE" --cask ghostty >/dev/null 2>&1; RC=$?
assert "the owner, a missing cask: brew install --cask"   test "$(calls)" = "install --cask ghostty"
: > "$CALLS"
run_as mine "$ENSURE" --cask ghostty >/dev/null 2>&1
refute "… and not a second time"                          test -s "$CALLS"
OUT="$(FAKE_BREW_FAIL=1 run_as mine "$ENSURE" moreutils 2>&1)"; RC=$?
assert "the owner, brew install fails: exit 1"            test $RC -eq 1
assert "… naming what failed"                             has "brew install failed for: moreutils" "$OUT"
: > "$CALLS"

# 4. Another account owns Homebrew: nothing is installed, and the run goes on.
run_as other "$ENSURE" --mine; RC=$?
assert "--mine exits 1 in another account"                test $RC -eq 1
OUT="$(run_as other "$ENSURE" jq shellcheck fd bazelisk 2>&1)"; RC=$?
assert "another account, two missing: still exit 0"       test $RC -eq 0
refute "… brew install is never run"                      test -s "$CALLS"
assert "… the missing two are named"                      has "cannot install it: shellcheck bazelisk" "$OUT"
assert "… with the account Homebrew belongs to"           has "belongs to $MY_NAME" "$OUT"
assert "… and recorded"                                   test "$(cat "$RECORD")" = "formula shellcheck
formula bazelisk"
run_as other "$ENSURE" shellcheck >/dev/null 2>&1
assert "a repeat does not record a name twice"            test "$(grep -c shellcheck "$RECORD")" -eq 1
run_as other "$ENSURE" --cask font-cascadia-code-nf >/dev/null 2>&1
assert "a missing cask is recorded as a cask"             grep -qxF "cask font-cascadia-code-nf" "$RECORD"
run_as other "$ENSURE" durant/tap/widget >/dev/null 2>&1
assert "a tap-qualified name is recorded by its last part" grep -qxF "formula widget" "$RECORD"

OUT="$(run_as other "$ENSURE" --summary 2>&1)"; RC=$?
assert "--summary exits 0"                                test $RC -eq 0
assert "… gives the owner one command for the formulae"   has "brew install shellcheck bazelisk widget" "$OUT"
assert "… and one for the casks"                          has "brew install --cask font-cascadia-code-nf" "$OUT"
assert "… and names the owner"                            has "From $MY_NAME's account" "$OUT"
printf '  note what another account is told at the end of make:\n'
printf '%s\n' "$OUT" | sed 's/^/       | /'

# The owner installs them; the next run here corrects the record.
installed shellcheck; installed widget; mkdir -p "$PREFIX/Caskroom/font-cascadia-code-nf"
run_as other "$ENSURE" shellcheck bazelisk durant/tap/widget >/dev/null 2>&1
run_as other "$ENSURE" --cask font-cascadia-code-nf >/dev/null 2>&1
assert "once installed, a name leaves the record"         test "$(cat "$RECORD")" = "formula bazelisk"
installed bazelisk
run_as other "$ENSURE" bazelisk >/dev/null 2>&1
refute "… and the record goes when it is empty"           test -e "$RECORD"
OUT="$(run_as other "$ENSURE" --summary 2>&1)"
assert "… after which --summary prints nothing"           test -z "$OUT"
refute "none of that ran brew install"                    test -s "$CALLS"

# 5. The install scripts.  uv and herdr have an official installer, so another
# account gets that, in its own ~/.local/bin, instead of a refused brew install.
: > "$CALLS"; : > "$BASE/curl-calls"
OUT="$(run_as other bash "$REPO/bin/install-uv.sh" 2>&1)"; RC=$?
assert "install-uv.sh in another account exits 0"         test $RC -eq 0
refute "… without brew install"                           test -s "$CALLS"
assert "… through the official installer"                 grep -q "astral.sh/uv" "$BASE/curl-calls"
assert "… into this account's ~/.local/bin"               test -x "$H/.local/bin/uv"
OUT="$(run_as other bash "$REPO/bin/install-herdr.sh" 2>&1)"; RC=$?
assert "install-herdr.sh in another account exits 0"      test $RC -eq 0
refute "… without brew install"                           test -s "$CALLS"
assert "… into this account's ~/.local/bin"               test -x "$H/.local/bin/herdr"
command rm -f -- "$H/.local/bin/uv" "$H/.local/bin/herdr"; : > "$BASE/curl-calls"
OUT="$(run_as mine bash "$REPO/bin/install-uv.sh" 2>&1)"; RC=$?
assert "install-uv.sh for the owner exits 0"              test $RC -eq 0
assert "… with brew install uv"                           test "$(calls)" = "install uv"
refute "… and no official installer"                      test -s "$BASE/curl-calls"
command rm -rf -- "$PREFIX/opt/uv" "$PREFIX/bin/uv"; : > "$CALLS"

# bazel has no installer to fall back on: another account records it and the
# script still exits 0, so make carries on.
command rm -rf -- "$PREFIX/opt/bazelisk"
OUT="$(run_as other bash "$REPO/bin/install-bazel.sh" 2>&1)"; RC=$?
assert "install-bazel.sh in another account exits 0"      test $RC -eq 0
refute "… without brew install"                           test -s "$CALLS"
assert "… and bazelisk is recorded for the owner"         grep -qxF "formula bazelisk" "$RECORD"
OUT="$(run_as mine bash "$REPO/bin/install-bazel.sh" 2>&1)"; RC=$?
assert "install-bazel.sh for the owner: brew install"     test "$(calls)" = "install bazelisk"
refute "… and the record is corrected"                    test -e "$RECORD"

# 6. The Makefile puts Homebrew's bin directory on PATH on macOS (a fresh
# account has none), ahead of whatever is there.  Read from make's own
# database: -n runs nothing.
if command -v make >/dev/null 2>&1; then
    DB="$(env PATH="/usr/bin:/bin:$(dirname "$(command -v make)")" make -C "$REPO" -pn os=mac \
          HOMEBREW_BIN_CANDIDATES="$BASE/absent/brew $PREFIX/bin/brew" brew-summary 2>/dev/null)"
    assert "make on macOS finds brew by itself"           grep -qx "HOMEBREW_BIN := $PREFIX/bin" <<<"$DB"
    assert "… and puts it first on PATH for every recipe" grep -q "^PATH := $PREFIX/bin:" <<<"$DB"
    DB="$(env PATH="$PREFIX/bin:/usr/bin:/bin:$(dirname "$(command -v make)")" make -C "$REPO" -pn os=mac \
          HOMEBREW_BIN_CANDIDATES="$PREFIX/bin/brew" brew-summary 2>/dev/null)"
    refute "… once only, when it is already there"        grep -q "^PATH := $PREFIX/bin:$PREFIX/bin:" <<<"$DB"
    DB="$(make -C "$REPO" -pn os=linux HOMEBREW_BIN_CANDIDATES="$PREFIX/bin/brew" brew-summary 2>/dev/null)"
    refute "… and never off macOS"                        grep -q "^PATH := $PREFIX/bin:" <<<"$DB"
else
    printf '  SKIP the Makefile PATH checks (no make on PATH)\n'
fi

printf 'brew-ensure-smoke: %d/%d passed\n' "$((N - FAILS))" "$N"
[ "$FAILS" -eq 0 ]
