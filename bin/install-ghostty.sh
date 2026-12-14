#!/usr/bin/env bash
# install-ghostty.sh -- ensure Ghostty terminal emulator is installed on
# macOS or Linux.
#
# Per platform:
#   * macOS: Homebrew cask (`brew install --cask ghostty`)
#   * Linux (Debian/Ubuntu/Pop!_OS): `apt install ghostty` when the distro
#     packages it, else the Snap Store's `ghostty` (classic confinement; the
#     snap Ghostty's install page lists for Ubuntu -- Pop!_OS 24.04 has no apt
#     package and Flathub has none either).
#   * Linux (Arch): `pacman -S ghostty`
#   * Linux (Guix): Ghostty is a graphical terminal requiring Zig, GTK4 and
#     libadwaita; install via native host package, AppImage, or Flatpak.
#   * A Linux machine with no desktop (orb-guix, a server, WSL, where Windows
#     draws the terminal) is skipped: there is nothing to run Ghostty on.
#
# Safe to re-run at any time: if Ghostty is already installed, exits cleanly.

set -euo pipefail

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

ghostty_already_works() {
    if command -v ghostty >/dev/null 2>&1; then
        return 0
    fi
    if [[ "$(uname -s)" == Darwin ]] && ([ -d "/Applications/Ghostty.app" ] || [ -d "$HOME/Applications/Ghostty.app" ]); then
        return 0
    fi
    return 1
}

# has_linux_desktop: a graphical session runs now, or one is installed to log
# into (an `apply' may run from ssh or a text console).
has_linux_desktop() {
    [[ -n ${WAYLAND_DISPLAY:-}${DISPLAY:-}${XDG_CURRENT_DESKTOP:-} ]] && return 0
    local dir
    for dir in /usr/share/wayland-sessions /usr/share/xsessions; do
        [[ -n $(ls -A "$dir" 2>/dev/null) ]] && return 0
    done
    return 1
}

apt_has_ghostty() {
    [[ -n $(apt-cache policy ghostty 2>/dev/null | awk '/Candidate:/ && $2 != "(none)"') ]]
}

main() {
    if ghostty_already_works; then
        log "Ghostty already installed"
        exit 0
    fi

    if [[ "$(uname -s)" == Darwin ]]; then
        log "installing Ghostty with Homebrew cask"
        # Installs for Homebrew's owner; records it for any other account.
        "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/brew-ensure" --cask ghostty
    elif [[ "$(uname -s)" == Linux ]]; then
        if grep -qi microsoft /proc/version 2>/dev/null || ! has_linux_desktop; then
            log "no Linux desktop here (server, container or WSL); skipping Ghostty"
            exit 0
        fi
        if command -v apt-get >/dev/null 2>&1 && apt_has_ghostty; then
            log "installing Ghostty via apt"
            sudo apt-get install -y ghostty
        elif command -v snap >/dev/null 2>&1; then
            log "Ghostty is not in apt here; installing the snap (sudo)"
            sudo snap install ghostty --classic
        elif command -v apt-get >/dev/null 2>&1; then
            log "Ghostty is in neither apt nor snap on this machine."
            log "See https://ghostty.org/docs/install for Linux packages (AppImage, deb, or source build)."
        elif command -v pacman >/dev/null 2>&1; then
            log "installing Ghostty via pacman"
            sudo pacman -S --noconfirm ghostty
        else
            log "Linux: install Ghostty via your distribution package manager or https://ghostty.org/docs/install"
        fi
    fi
}

main "$@"
