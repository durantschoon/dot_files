#!/usr/bin/env bash
# install-radicle.sh -- make sure rad, radicle-node, and git-remote-rad are installed.
#
# Per platform:
#   * macOS: Homebrew formula (`brew install radicle`)
#   * Guix (System or foreign distro): Guix Home layer 'radicle' (`make apply-guix-packages`)
#   * Native Linux: official installer https://radicle.xyz/install into ~/.local/bin
#
# Safe to re-run at any time: exits when all three Radicle tools are present.

set -euo pipefail

BIN_DIR="$HOME/.local/bin"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PATH="$BIN_DIR:/usr/local/bin:$PATH"

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

radicle_already_works() {
    command -v radicle-node >/dev/null 2>&1 || return 1
    command -v git-remote-rad >/dev/null 2>&1 || return 1
    local candidate
    for candidate in "$(command -v rad 2>/dev/null || true)" "$BIN_DIR/rad" /usr/local/bin/rad; do
        [ -n "$candidate" ] && [ -x "$candidate" ] || continue
        "$candidate" --version >/dev/null 2>&1 && return 0
    done
    return 1
}

if radicle_already_works; then
    log "radicle already installed: $(rad --version 2>&1 || true)"
    exit 0
fi

if command -v guix >/dev/null 2>&1 && [ -d "$HOME/.guix-home" ]; then
    log "radicle comes from Guix Home on this machine -- run 'make apply-guix-packages' (layer 'radicle')"
    exit 0
fi

# Homebrew only when this account owns it (bin/brew-ensure --mine): another
# account on the same Mac cannot install into it, and gets the official
# installer in its own ~/.local/bin instead, like a machine with no brew.
if [[ "$(uname -s)" == Darwin ]] && "$HERE/brew-ensure" --mine; then
    log "installing radicle with Homebrew"
    "$HERE/brew-ensure" radicle
else
    command -v curl >/dev/null 2>&1 || die "curl is required to install radicle"
    log "installing radicle via official installer into ~/.local/bin"
    mkdir -p "$HOME/.local/bin"
    curl -sSL https://radicle.xyz/install | sh -s -- --prefix="$HOME/.local" --no-modify-path
fi

PATH="$HOME/.local/bin:$PATH" rad --version >&2 \
    || die "radicle installed but does not run"
