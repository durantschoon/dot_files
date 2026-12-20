#!/usr/bin/env bash
# install-1password.sh -- ensure 1Password desktop app is installed via Flatpak
# on Linux, as the `1p` / `1pv` aliases in .wayland.zshenv run it.
#
# Per platform:
#   * Linux with flatpak: installs `com.onepassword.OnePassword` from Flathub
#     (adding the `flathub` user remote if no `flathub` remote exists yet).
#   * Linux without flatpak (containers, WSL, headless servers, Guix System
#     without flatpak) or Termux / non-Linux: logs and exits cleanly so
#     `make apply-guix-packages` and `make setup-non-guix` stay non-fatal.
#
# Safe to re-run at any time: if `com.onepassword.OnePassword` is already
# installed, it is not reinstalled (pass --force to update it anyway).
#
# Every run also sets the user Flatpak override that keeps 1Password on
# XWayland (no Wayland socket, X11 socket, XDG_SESSION_TYPE=x11, and
# ELECTRON_OZONE_PLATFORM_HINT=x11).  Under native Wayland, text copied in
# 1Password does not paste into other apps (seen on popowl: COSMIC,
# cosmic-term).  Electron 38+ / Chromium 140+ ignores
# ELECTRON_OZONE_PLATFORM_HINT and still tries Wayland when
# XDG_SESSION_TYPE=wayland leaks into the sandbox, crashing because the
# Wayland socket is disabled; setting XDG_SESSION_TYPE=x11 forces Ozone onto
# X11.  Putting it in the override instead of a shell alias means the app
# launcher, autostart and `flatpak run` all get it, not only the `1p` alias.
# On an X11 session it changes nothing.

set -euo pipefail

APP_ID="com.onepassword.OnePassword"
FLATHUB_URL="https://dl.flathub.org/repo/flathub.flatpakrepo"

log() { printf '==> %s\n' "$*" >&2; }

# Keep 1Password on XWayland for every launch path (see header).  Idempotent:
# `flatpak override` rewrites the same keys each time.
apply_xwayland_override() {
    flatpak override --user --nosocket=wayland --socket=x11 \
        --env=XDG_SESSION_TYPE=x11 \
        --env=ELECTRON_OZONE_PLATFORM_HINT=x11 "$APP_ID"
    log "1Password Flatpak override: XWayland only (restart 1Password to apply)"
}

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
        apply_xwayland_override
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
    apply_xwayland_override
}

main "$@"
