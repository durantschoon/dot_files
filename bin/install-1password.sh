#!/usr/bin/env bash
# install-1password.sh -- ensure 1Password desktop app is installed via Flatpak
# on Linux, matching the `1p` / `1pv` aliases in .wayland.zshenv.
#
# Per platform:
#   * Linux with flatpak: installs `com.onepassword.OnePassword` from Flathub
#     (adding the `flathub` user remote if no `flathub` remote exists yet).
#   * Linux without flatpak (containers, WSL, headless servers, Guix System
#     without flatpak) or Termux / non-Linux: logs and exits cleanly so
#     `make apply-guix-packages` and `make setup-non-guix` stay non-fatal.
#
# Safe to re-run at any time: if `com.onepassword.OnePassword` is already
# installed, exits cleanly (pass --force to update it anyway).

set -euo pipefail

APP_ID="com.onepassword.OnePassword"
FLATHUB_URL="https://dl.flathub.org/repo/flathub.flatpakrepo"

log() { printf '==> %s\n' "$*" >&2; }

main() {
    if [[ "$(uname -s)" != Linux ]]; then
        log "1Password Flatpak is Linux-only; skipping on $(uname -s)"
        return 0
    fi

    if [ "$(uname -o 2>/dev/null || true)" = "Android" ] || [ -n "${TERMUX_VERSION:-}" ]; then
        log "Termux: Flatpak is not supported on Android; skipping"
        return 0
    fi

    if ! command -v flatpak >/dev/null 2>&1; then
        log "flatpak not found; skipping 1Password desktop install"
        return 0
    fi

    if [ "${1:-}" != --force ] && flatpak info "$APP_ID" >/dev/null 2>&1; then
        log "1Password ($APP_ID) already installed via Flatpak"
        return 0
    fi

    local scope_flag=""
    if flatpak remotes --user --columns=name 2>/dev/null | grep -qx flathub; then
        scope_flag="--user"
    elif flatpak remotes --system --columns=name 2>/dev/null | grep -qx flathub; then
        scope_flag="--system"
    else
        log "adding Flathub user remote"
        flatpak remote-add --user --if-not-exists flathub "$FLATHUB_URL"
        scope_flag="--user"
    fi

    if [ "${1:-}" = --force ] && flatpak info "$APP_ID" >/dev/null 2>&1; then
        log "updating 1Password ($APP_ID) via Flatpak"
        flatpak update -y "$scope_flag" "$APP_ID"
    else
        log "installing 1Password ($APP_ID) from Flathub"
        flatpak install -y "$scope_flag" flathub "$APP_ID"
    fi
}

main "$@"
