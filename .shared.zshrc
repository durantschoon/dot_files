# -*- mode: shell-script; -*-

# Add in reverse order, most important at end will be at the front of $path

# add_to_end_of_path is defined in .zshenv

if ! typeset -f add_to_end_of_path > /dev/null; then
    echo .zshenv does not define function add_to_end_of_path
    exit 1
fi

# A `#' starts a comment at the prompt too, as it does in a script. Off by
# default in interactive zsh, so a pasted block's comment lines ran as
# commands: `# Remove ... & cache/database' put `#' in the background and then
# ran `cache/database' (remindme macos, 2026-11-24).
setopt interactive_comments

######
# rust
######

add_to_end_of_path $HOME/.cargo/bin
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

############
# rvm / ruby
############

add_to_end_of_path ~/.rvm/bin

####
# go
####

if [ -d "$HOME/Programming/go" ]; then
    export GOPATH=$HOME/Programming/go
    add_to_end_of_path $GOPATH/bin
fi

#####################
# nvm / node --> bun
#
# Use bun for npm
# `bun repl` for node
#
# bun completions, source if exists
[ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"
#
#####################

# if [ -d "$HOME/.nvm" ]; then
#     export NVM_DIR="$HOME/.nvm";
#     lazynvm() {
#         unset -f nvm node npm
#         export NVM_DIR=~/.nvm
#         [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"  # This loads nvm
#         # This loads nvm bash_completion
#         [ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"  bash_completion
#     }
#     nvm() {
#         lazynvm
#         nvm $@
#     }
#     node() {
#         lazynvm
#         node $@
#     }
#     npm() {
#         lazynvm
#         npm $@
#     }
# fi

########
# python
########

export LC_ALL=en_US.UTF-8
export LANG=en_US.UTF-8

# === VirtualEnvWrapper (VEW) Setup ===

# Paths
if [[ $- == *i* ]]; then
    # Only do this for interactive shells

    WSL_VEW_PYTHON="$HOME/.pyenv/versions/3.12.7/bin/python3"
    if [ -f /opt/homebrew/bin/virtualenv ]; then
        MAC_VENV="/opt/homebrew/bin/virtualenv"
        MAC_VEW_SCRIPT="/opt/homebrew/bin/virtualenvwrapper.sh"
    else
        MAC_VENV="/usr/local/bin/virtualenv"
        MAC_VEW_SCRIPT="/usr/local/bin/virtualenvwrapper.sh"
    fi

    # pyenv detection
    if command -v pyenv >/dev/null 2>&1; then
        if [[ -z "$PYENV_ROOT" ]]; then
            export PYENV_ROOT="$HOME/.pyenv"
        fi
        eval "$(pyenv init -)" # only in interactive shells

        # Only run VEW setup if not already set
        if command -v virtualenvwrapper.sh >/dev/null && [[ -z "$WORKON_HOME" ]]; then
            echo "Initializing virtualenvwrapper"

            export WORKON_HOME="$HOME/.virtualenvs"
            export PROJECT_HOME="$HOME/Repos"

            if [[ -f "$WSL_VEW_PYTHON" ]]; then
                export VIRTUALENVWRAPPER_PYTHON="$WSL_VEW_PYTHON"
            else
                export VIRTUALENVWRAPPER_PYTHON="python3"
            fi

            if [[ -f "$MAC_VENV" ]]; then
                export VIRTUALENVWRAPPER_VIRTUALENV="$MAC_VENV"
            fi

            if [[ -f "$MAC_VEW_SCRIPT" ]]; then
                export VIRTUALENVWRAPPER_SCRIPT="$MAC_VEW_SCRIPT"
            else
                export VIRTUALENVWRAPPER_SCRIPT="$(command -v virtualenvwrapper.sh)"
            fi

            # Safely source virtualenvwrapper to avoid mktemp issues
            source_virtualenvwrapper_safe() {
                (
                    function mktemp() {
                        echo "/tmp/virtualenvwrapper-hook-$$"
                    }
                    source "$VIRTUALENVWRAPPER_SCRIPT"
                )
            }

            source_virtualenvwrapper_safe
        fi
    fi


fi



# Ensure poetry completions
if type "poetry" > /dev/null; then
  if [[ ! -d ~/.zfunc ]]; then
      mkdir -p ~/.zfunc
      if [[ ! -d ~/.zfunc/_poetry ]]; then
          poetry completions zsh > ~/.zfunc/_poetry
          # ~/.zfunc added in .zshrc already
          autoload -Uz compinit && compinit
      fi
      if [[ ! -d $ZSH_CUSTOM/plugins/poetry ]]; then
          echo poetry plugin has not been added to Oh My Zsh plugins
          echo run 'poetry completions zsh > $ZSH_CUSTOM/plugins/poetry/_poetry'
          echo and ensure that poetry is added to plugins in ~/.zshrc
      fi
  fi
fi

###########
# Spacemacs
###########

export SPACEMACSDIR=$HOME/.spacemacs.d

#########
# Radicle
#########

# rad:// remotes (the GIPS submodule) need a running radicle-node to push,
# and git-remote-rad to fetch.  Nag once per new shell while either is
# missing, so a machine without `rad auth' does not go unnoticed until a
# fetch fails.  RADICLE_WARN=0 silences it; `make check-radicle' explains.
if [[ ${RADICLE_WARN:-1} != 0 ]] && (( $+commands[rad] )); then
    if ! (( $+commands[git-remote-rad] )); then
        print -u2 "radicle: git-remote-rad missing -- make -C ~/dot_files check-radicle"
    elif ! pgrep -x radicle-node >/dev/null 2>&1; then
        print -u2 "radicle: node not running -- make -C ~/dot_files check-radicle"
    fi
fi

######
# misc
######

# Terminal tab/window title: current directory basename (OSC 2; iTerm, GNOME Terminal, etc.)
function chpwd() {
    printf "\033]2;%s\007" "${PWD##*/}"
}
chpwd

# zsh cd command that learns.  Two install locations, one machine each:
# Homebrew's profile.d script (mac) and the Guix Home profile's zsh hook
# (Guix System -- the .zsh variant, for the j function plus completion).
[ -f /usr/local/etc/profile.d/autojump.sh ] && . /usr/local/etc/profile.d/autojump.sh
[ -f /opt/homebrew/etc/profile.d/autojump.sh ] && . /opt/homebrew/etc/profile.d/autojump.sh
[ -f ~/.guix-home/profile/share/autojump/autojump.zsh ] && . ~/.guix-home/profile/share/autojump/autojump.zsh

# Angular tests
if type "ng" > /dev/null; then
   # Load Angular CLI autocompletion.
   source <(ng completion script)  
fi

# glowtmux: render markdown via glow, using tmux pane width for wrapping
glowtmux() {
    glow -s dark -w $(( $(tmux display -p '#{pane_width}') - 4 )) "$1" | less -R
}

# remindme: render personal markdown reminder sheets from ~/dot_files/remindme/private via glow
remindme() {
    if [[ -x "$HOME/dot_files/bin/remindme" ]]; then
        "$HOME/dot_files/bin/remindme" "$@"
    else
        command remindme "$@"
    fi
}

_remindme() {
    local dir="${REMINDME_DIR:-$HOME/dot_files/remindme/private}"
    local -a topics
    topics=( "$dir"/*.md(N:t:r) )
    topics=( ${topics:#README} )
    _arguments \
        '(-p --pager)'{-p,--pager}'[Display with glow pager]' \
        '(-e --edit)'{-e,--edit}'[Create or edit topic in $EDITOR]:reminder topic:->topics' \
        '(-l --list)'{-l,--list}'[List available reminder topics]' \
        '(-s --search)'{-s,--search}'[Search inside reminder sheets]:search pattern:' \
        '--path[Print REMINDME_DIR or path to topic]:reminder topic:->topics' \
        '(-c --copy)'{-c,--copy}'[Copy a section'"'"'s code blocks to the clipboard]:reminder topic:->topics' \
        '(-r --raw)'{-r,--raw}'[Print a section'"'"'s code blocks verbatim]:reminder topic:->topics' \
        '(-h --help)'{-h,--help}'[Show help]' \
        '1:reminder topic:->topics'
    if [[ "$state" == topics ]]; then
        _describe 'reminder topic' topics
    fi
}
(( $+functions[compdef] )) && compdef _remindme remindme


# env-* commands
[[ -f "$ENVELOPE_MAIN_DIR/scripts/envelope-worktree.zsh" ]] && source "$ENVELOPE_MAIN_DIR/scripts/envelope-worktree.zsh"

env-cd() {
    if [[ -z "$1" ]]; then
        cd "$HOME/Repos/enveloped"
        return
    fi
    local target="$HOME/Repos/enveloped/$1"
    [[ "$1" == main || "$1" == ENVELOPE_MAIN ]] && target="$ENVELOPE_MAIN_DIR"
    if [[ -d "$target" ]]; then
        cd "$target"
    else
        echo "Directory not found: $target" >&2
        return 1
    fi
}

_env-cd() {
    local -a dirs
    dirs=("${ENVELOPE_MAIN_DIR:h}"/*(N/:t))
    _describe 'enveloped directories' dirs
}
compdef _env-cd env-cd

# Termux configuration & font sync: ensure ~/.termux is configured on shell start
if [[ -n "$TERMUX_VERSION" || -d /data/data/com.termux || "$PREFIX" == *com.termux* ]]; then
    _termux_reloaded=0
    # The Termux files live in zefr now; the copies in dot_files stay for one
    # release as the fallback. ZEFR_HOME, else what bin/zefr finds (once, here,
    # only on Termux).
    _termux_zefr=${ZEFR_HOME:-$("$HOME/dot_files/bin/zefr" where home 2>/dev/null)}
    _termux_props_src="$_termux_zefr/termux/termux.properties"
    [[ -f $_termux_props_src ]] || _termux_props_src="$HOME/dot_files/termux/termux.properties"
    _termux_props_dst="$HOME/.termux/termux.properties"
    if [[ -f "$_termux_props_src" ]] && { [[ ! -f "$_termux_props_dst" ]] || ! cmp -s "$_termux_props_src" "$_termux_props_dst" 2>/dev/null; }; then
        mkdir -p "$HOME/.termux"
        cp -f "$_termux_props_src" "$_termux_props_dst"
        _termux_reloaded=1
    fi
    _termux_font_src="$_termux_zefr/termux/CascadiaMonoNF-Regular-patched.ttf"
    [[ -f $_termux_font_src ]] || _termux_font_src="$HOME/dot_files/system/fonts/CascadiaMonoNF-Regular-patched.ttf"
    _termux_font_dst="$HOME/.termux/font.ttf"
    if [[ -f "$_termux_font_src" ]] && { [[ ! -f "$_termux_font_dst" ]] || ! cmp -s "$_termux_font_src" "$_termux_font_dst" 2>/dev/null; }; then
        mkdir -p "$HOME/.termux"
        cp -f "$_termux_font_src" "$_termux_font_dst"
        _termux_reloaded=1
    fi
    if (( _termux_reloaded )) && (( $+commands[termux-reload-settings] )); then
        termux-reload-settings
    fi
    if ! (( $+commands[python3] )); then
        print -u2 "Termux: python3 not found. Run 'pkg install python' or '~/dot_files/bin/zefr termux-setup' (bin/termux-setup also works) to enable make targets."
    fi
    unset _termux_props_src _termux_props_dst _termux_font_src _termux_font_dst _termux_reloaded _termux_zefr
fi
