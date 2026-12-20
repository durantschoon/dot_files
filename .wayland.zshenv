# -*- mode: shell-script -*-
# Wayland-only env and startup. Sourced from .linux.zshenv when XDG_SESSION_TYPE=wayland

# Add Wayland-specific env vars, aliases, or startup logic here.
# Example: espanso-wayland config, wl-copy/wl-paste paths, etc.

export _JAVA_AWT_WM_NONREPARENTING=1
export ELECTRON_OZONE_PLATFORM_HINT=auto

# 1Password Flatpak: copied text does not paste into other apps when it runs
# on native Wayland, so it is kept on XWayland by a user Flatpak override
# (no Wayland socket, X11 socket, XDG_SESSION_TYPE=x11,
# ELECTRON_OZONE_PLATFORM_HINT=x11) that bin/install-1password.sh
# (`make install-1password`) sets.  The override covers the app launcher too;
# these aliases used to carry the flags themselves, which left launcher starts
# on Wayland.  Check it with
# `flatpak override --user --show com.onepassword.OnePassword`.
alias 1p='flatpak run com.onepassword.OnePassword >/dev/null 2>&1'
alias 1pv='flatpak run com.onepassword.OnePassword'
