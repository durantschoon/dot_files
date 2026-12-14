#!/usr/bin/env bash
# install-glow.sh -- make sure `glow` (Markdown reader) is installed on PATH.
#
# Per platform:
#   * Guix (System or foreign distro): glow is in home/common.scm (and
#     manifests/base.scm), so `make apply-guix-packages' installs it.
#   * macOS: Homebrew formula (`brew install glow`).
#   * Termux: `pkg install glow`.
#   * Other Linux (Pop!_OS, Ubuntu, WSL, etc.): the pinned upstream static Go
#     release tarball, checked against its published sha256 in checksums.txt,
#     installed to ~/.local/bin/glow.
#
# Keep GLOW_VERSION in sync with home/common.scm and manifests/base.scm.
# Safe to re-run: if `glow` already runs, this exits without touching anything.
# Pass --force to reinstall (e.g. after bumping GLOW_VERSION).

set -euo pipefail

GLOW_VERSION="3.0.0"
RELEASE_URL="https://github.com/charmbracelet/glow/releases/download/v$GLOW_VERSION"
BIN_DIR="$HOME/.local/bin"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PATH="$BIN_DIR:/usr/local/bin:$PATH"

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

glow_already_works() {
    local candidate
    for candidate in "$(command -v glow 2>/dev/null || true)" "$BIN_DIR/glow" /usr/local/bin/glow; do
        if [ -n "$candidate" ] && [ -x "$candidate" ]; then
            "$candidate" --version >/dev/null 2>&1 && return 0
        fi
    done
    return 1
}

force=0
[ "${1:-}" = "--force" ] && force=1

if [ "$force" = 0 ] && glow_already_works; then
    local_version="$(glow --version 2>&1 | head -n 1 || true)"
    log "glow already installed: $local_version (pass --force to reinstall)"
    exit 0
fi

if command -v guix >/dev/null 2>&1 && [ -d "$HOME/.guix-home" ]; then
    log "glow comes from Guix Home on this machine -- run 'make apply-guix-packages'"
    exit 0
fi

if [[ "$(uname -s)" == Darwin ]]; then
    log "installing glow with Homebrew"
    "$HERE/brew-ensure" glow
    # Another account owns Homebrew: glow is recorded for it, nothing to verify.
    "$HERE/brew-ensure" --mine || exit 0
elif [ "$(uname -o 2>/dev/null || true)" = "Android" ] || [ -n "${TERMUX_VERSION:-}" ]; then
    log "installing glow with pkg"
    pkg install -y glow
elif [[ "$(uname -s)" == Linux ]]; then
    command -v curl >/dev/null 2>&1 || die "curl is required to install glow"
    case "$(uname -m)" in
        x86_64 | amd64) arch=x86_64 ;;
        aarch64 | arm64) arch=arm64 ;;
        *) die "no glow release for $(uname -m)" ;;
    esac

    asset="glow_${GLOW_VERSION}_Linux_${arch}.tar.gz"
    download_dir=$(mktemp -d)
    trap 'command rm -rf -- "$download_dir"' EXIT

    log "downloading $asset (v$GLOW_VERSION)"
    curl -fsSL --retry 3 -o "$download_dir/$asset" "$RELEASE_URL/$asset"
    curl -fsSL --retry 3 -o "$download_dir/checksums.txt" "$RELEASE_URL/checksums.txt"

    expected_hash=$(awk -v f="$asset" '$2 == f { print $1; exit }' "$download_dir/checksums.txt")
    actual_hash=$(sha256sum "$download_dir/$asset" | awk '{ print $1 }')
    if [ -z "$expected_hash" ] || [ "$expected_hash" != "$actual_hash" ]; then
        die "sha256 mismatch for $asset (expected $expected_hash, got $actual_hash)"
    fi

    tar -xzf "$download_dir/$asset" -C "$download_dir"
    bin_path="$download_dir/glow_${GLOW_VERSION}_Linux_${arch}/glow"
    [ -f "$bin_path" ] || die "expected binary 'glow' missing from $asset"

    mkdir -p "$BIN_DIR"
    install -m 0755 "$bin_path" "$BIN_DIR/glow"
    log "installed $BIN_DIR/glow (v$GLOW_VERSION)"
else
    die "unsupported OS $(uname -s)"
fi

PATH="$BIN_DIR:$PATH" glow --version >&2 \
    || die "glow installed but does not run"
