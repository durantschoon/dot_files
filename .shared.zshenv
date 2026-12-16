# -*- mode: shell-script; -*-

###############################################################################
# Colors and prompt

# On Termux, Android defaults hostname to localhost; override to android_termux
if [[ -n "$TERMUX_VERSION" || -d /data/data/com.termux || "$PREFIX" == *com.termux* ]]; then
    export HOST="android_termux"
    export HOSTNAME="android_termux"
fi

autoload -U colors && colors
# PS1="%{$fg[red]%}%n%{$reset_color%}@%{$fg[blue]%}%m %{$fg[yellow]%}%2~ %{$reset_color%}%% "
# PS1="%{$fg[red]%}%n%{$reset_color%} %{$fg[yellow]%}%2~ %{$fg[blue]%}[%h] %{$reset_color%}%% "

# prompt for right side of screen
if [[ -n "$INSIDE_EMACS" ]]; then
    RPROMPT="%(?..%F{red}✗%?%f) %(1j.%F{yellow}%j jobs%f.)"
else
    RPROMPT="%{$fg[green]%}[(!%h) %* on %D]%{$reset_color%}"
fi
###############################################################################
# Secrets (untracked) + required-variable check
#
# This repo is PUBLIC, so credentials never live in it.  Real values live in
# ~/.secrets.env, which is not tracked (see .secrets.env.example for the
# template and .gitignore for the exclusion).  Sourced here, before anything
# that might need a secret, for every shell.
[[ -f ~/.secrets.env ]] && source ~/.secrets.env

# Warn -- interactively only, so scripts are not spammed -- about any required
# secret that is unset.  The required set is exactly the `export VAR=' names in
# the tracked template, so adding a line there automatically arms the check.
if [[ -o interactive ]]; then
    _secrets_template="${HOME}/dot_files/.secrets.env.example"
    if [[ -r "$_secrets_template" ]]; then
        _missing_secrets=()
        for _var in ${(f)"$(sed -nE 's/^[[:space:]]*export[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)=.*/\1/p' "$_secrets_template")"}; do
            [[ -z "${(P)_var}" ]] && _missing_secrets+=("$_var")
        done
        (( ${#_missing_secrets} )) && print -P "%F{yellow}⚠ unset secrets:%f ${_missing_secrets[*]} %F{yellow}— set them in ~/.secrets.env (see .secrets.env.example)%f" >&2
        unset _secrets_template _missing_secrets _var
    fi
fi

###############################################################################
# Paths

# unique paths. -g is load-bearing: this file is also sourced from inside a
# function (`s.zall` goes through `_source_if`), and a bare `typeset -U path`
# there declares a function-LOCAL path that shadows the real one until the
# function returns -- every external command sourced after it (grep in
# virtualenvwrapper, find in sdkman-init) was "not found" for exactly that reason.
typeset -gU path

# Takes ONE directory, not a colon-joined PATH string.
#
# ${~1} forces tilde expansion, so quoted "~/foo" args work too.  It is captured
# into a local first because ${~1} left bare in a command is also subject to
# filename generation: under WSL, Windows PATH interop puts a literal
# "/mnt/c/Program Files (x86)/..." in $PATH, zsh reads the (x86) as a glob
# group, matches nothing, and NOMATCH aborts the line with "no matches found"
# before [ -d ] ever runs.  A scalar assignment does not glob, and $d inside
# [[ ]] is neither split nor globbed, so the parens survive as ordinary
# characters.  Note "${~1}" is NOT a fix: double quotes suppress the ~ flag and
# tilde expansion would silently stop working.
add_to_front_of_path () {
    local d=${~1}
    [[ -d $d ]] && export path=("$d" "$path[@]")
}

add_to_end_of_path () {
    local d=${~1}
    [[ -d $d ]] && export path=("$path[@]" "$d")
}

# to add kubectl context name to prompt, it's set across shells so use a file

set_context_name() {
    if [[ -f $HOME/.CONTEXT_NAME ]]; then
        echo $1 >! $HOME/.CONTEXT_NAME
    fi
}

get_context_name() {
    if [[ -f $HOME/.CONTEXT_NAME ]]; then
        cat $HOME/.CONTEXT_NAME
    fi
}

# Specific Paths that might be the same on all machines

# VS Code related
add_to_front_of_path "$HOME/.console-ninja/.bin"
mkdir -p "$HOME/.local/bin" 2>/dev/null || true
add_to_front_of_path "$HOME/.local/bin"
add_to_front_of_path "$HOME/bin"

# codeium windsurf
add_to_front_of_path "$HOME/.codeium/windsurf/bin"

# opencode
add_to_front_of_path "$HOME/.opencode/bin"

# juliaup (Julia version multiplexer; bin/install-julia.sh also links into ~/.local/bin)
add_to_front_of_path "$HOME/.juliaup/bin"

# pnpm
export PNPM_HOME="$HOME/Library/pnpm"
add_to_front_of_path "$PNPM_HOME"

# radicle
add_to_front_of_path "$HOME/.radicle/bin"

# command-line fuzzy finder ... should get this on all systems.
# `fzf --zsh` requires fzf >= 0.48.0; older Debian/Ubuntu packages ship
# key-bindings.zsh and completion.zsh under /usr/share/doc/fzf/examples/.
if command -v fzf >/dev/null 2>&1; then
    _fzf_zsh="$(fzf --zsh 2>/dev/null)" && eval "$_fzf_zsh" || {
        [[ -o interactive ]] && {
            [ -r /usr/share/doc/fzf/examples/key-bindings.zsh ] && source /usr/share/doc/fzf/examples/key-bindings.zsh
            [ -r /usr/share/doc/fzf/examples/completion.zsh ] && source /usr/share/doc/fzf/examples/completion.zsh
        }
    }
    unset _fzf_zsh
fi

# Set PAGER for all platforms
export PAGER='less -R'

# for my obsidian-drift repo
export DRIFT_HOME="$HOME/Repos/enveloped/eobsidian-drift/obsidian-drift"
export DRIFT_CONFIG="$DRIFT_HOME/test.toml"

# envelope vault
export ENVELOPE_VAULT_DIR=~/.envelope_vault

# Primary envelope tooling checkout (independent of the branch checked out).
# Keep existing hosts working until each host has moved its checkout.
if [[ -z "${ENVELOPE_MAIN_DIR:-}" ]]; then
    if [[ -d "$HOME/Repos/enveloped/ENVELOPE_MAIN" ]]; then
        export ENVELOPE_MAIN_DIR="$HOME/Repos/enveloped/ENVELOPE_MAIN"
    else
        export ENVELOPE_MAIN_DIR="$HOME/Repos/enveloped/main"
    fi
fi

# Default 'home base' host across all tailscale machines
export HOMEBASE="${HOMEBASE:-orb-guix}"

# Default timezone across all environments (America/New_York follows EDT/EST)
export TZ="${TZ:-America/New_York}"

# Cap JVM heap for background test runners and Clojure / Java builds so they
# do not starve the host / container memory pool (default 1200m).
export _JAVA_OPTIONS="${_JAVA_OPTIONS:--Xmx1200m}"

# GPG-Agent as SSH agent (when not already set by session manager).
# macOS launchd always presets SSH_AUTH_SOCK to its own ssh-agent socket
# (/var/run/com.apple.launchd.*/Listeners), which does not hold our keys, so
# treat that value as unset; otherwise sessions started outside a login shell
# (tmux/launchd jobs) fall back to ssh-askpass and fail to push.
if (( $+commands[gpgconf] )) && \
   [[ -z "$SSH_AUTH_SOCK" || "$SSH_AUTH_SOCK" == */com.apple.launchd.*/Listeners ]]; then
    export SSH_AUTH_SOCK="$(gpgconf --list-dirs agent-ssh-socket 2>/dev/null)"
    unset SSH_AGENT_PID
fi


# Radicle (ps-q0um, durant 2026-11-28): geeeks and framepop are two OSes on
# one Framework that never run at once, so they share ONE Radicle home (one
# key, one node ID, one storage) on the shared /data partition.  Used only
# where that directory exists, so no other machine is touched.  A RAD_HOME
# already in the environment wins.
if [[ -z "$RAD_HOME" && -d /data/durant/.radicle ]]; then
    export RAD_HOME=/data/durant/.radicle
fi

# mise (2026-12-04, replaced nvm + avn): read the .nvmrc / .node-version files
# projects already pin node with -- mise ignores them unless told.  An env var,
# not ~/.config/mise/config.toml, because mise refuses a global config that is
# a symlink into this repo (or a Guix store path) until `mise trust'ed.
# .python-version stays uv's.  Harmless where mise is absent (Guix System).
export MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS=node

# mise's official Linux build is glibc-dynamic and needs libgcc_s.so.1, which
# lives in gcc's own lib output, not glibc -- so it falls outside the one store
# path Guix's patched ld.so searches by default (see geeeks.scm's ld-linux
# symlink comment).  ~/.local/bin/mise is a wrapper that sets this, but
# `mise activate' bakes the resolved path of mise-bin straight into the emitted
# mise() function and the _mise_hook precmd, so every later call reaches the
# binary directly and misses the wrapper.
#
# Here rather than in .zshrc.starship (2026-12-16): those baked-in hooks travel
# to shells that never read .zshrc -- `zsh -c' launchers (agent-jobs starts
# claude that way), tmux panes and Claude Code's shell snapshots -- and such a
# shell would call mise-bin with no LD_LIBRARY_PATH.  .zshenv runs for every
# zsh, so the variable goes wherever the hooks go.
#
# Guarded on both halves of the split install, so only a machine that actually
# has the glibc-dynamic mise gets an LD_LIBRARY_PATH: on Guix it takes
# precedence over a store binary's DT_RUNPATH, which is why no machine here
# sets one globally.  The path test keeps nested shells from prepending the
# same directory once per level.
if [[ -e $HOME/.local/bin/mise-bin && -e $HOME/.guix-profile/lib/libgcc_s.so.1 \
      && ":$LD_LIBRARY_PATH:" != *":$HOME/.guix-profile/lib:"* ]]; then
    export LD_LIBRARY_PATH="$HOME/.guix-profile/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

# Branching-stages calibration ledger (2026-12-05): ONE file shared by every
# agent (claude, codex, agy, grok-build/cursor) so predictions accumulate in a
# single place.  horizons.csv is always read/written beside it.  Read by every
# zsh, interactive or not, so agent sessions inherit it.  A value already in
# the environment wins.
export BRANCHING_STAGES_LEDGER="${BRANCHING_STAGES_LEDGER:-$HOME/Repos/AGENTS/branching-stages/ledger.csv}"
