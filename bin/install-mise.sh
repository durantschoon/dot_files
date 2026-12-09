#!/usr/bin/env bash
# install-mise.sh -- make sure mise (per-directory tool versions: node,
# python, ...) is on PATH, on whatever this machine is.  .zshrc.starship
# activates it when present; it replaced nvm + avn (2026-12-04).
#
# Per platform:
#
#   * macOS: Homebrew's formula, so upgrades ride along with `brew upgrade',
#     when this account owns Homebrew; otherwise the official installer.
#   * Termux: pkg's build (mise's own Linux binaries are not Android builds).
#   * Guix System (no /lib64 FHS loader): SKIPPED.  mise itself would run (its
#     musl build is static), but the node/python builds it downloads are
#     glibc-dynamic and would not.  There, per-project versions are
#     `use guix node@20' in an .envrc -- see direnv/direnvrc.
#   * Other Linux (Debian derivatives, WSL, Guix on a foreign distro): the
#     official installer (https://mise.run), into ~/.local/bin/mise (already
#     on PATH via .zshrc.starship).  It never edits shell rc files;
#     MISE_INSTALL_HELP=0 just silences its "now add this to your rc" text.
#
# Safe to re-run at any time: if `mise' already runs, it exits without
# touching anything.

set -euo pipefail

INSTALLER_URL="https://mise.run"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if command -v mise >/dev/null 2>&1 && mise --version >/dev/null 2>&1; then
    log "mise already installed: $(mise --version)"
    exit 0
fi

# Homebrew only when this account owns it (bin/brew-ensure --mine): another
# account on the same Mac cannot install into it, and gets the official
# installer in its own ~/.local/bin instead, like a machine with no brew.
if [[ "$(uname -s)" == Darwin ]] && "$HERE/brew-ensure" --mine; then
    log "installing mise with Homebrew"
    "$HERE/brew-ensure" mise
elif [[ -n "${TERMUX_VERSION:-}" || -d /data/data/com.termux ]]; then
    log "installing mise with pkg"
    pkg install -y mise
elif [[ -d /run/current-system && ! -e /lib64/ld-linux-x86-64.so.2 ]]; then
    log "Guix System: skipping mise (its node builds need the FHS loader);"
    log "use 'use guix node@<version>' in a project's .envrc instead"
    exit 0
else
    command -v curl >/dev/null 2>&1 || die "curl is required (apt/yum/pacman install curl)"
    log "running the official installer ($INSTALLER_URL)"
    curl -fsSL "$INSTALLER_URL" | env MISE_INSTALL_HELP=0 sh
fi

# The installer's target may not be on this shell's PATH yet.
PATH="$HOME/.local/bin:$PATH" mise --version >&2 \
    || die "mise installed but does not run"
