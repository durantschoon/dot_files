# mr.zsh -- the myrepos (mr) wrapper functions: mr, mr-register, mr-all, mr-help,
# mr-push-ahead, mr-brief. Lifted out of .aliases (2026-12-17); sourced from
# there, from the checkout, because on Guix ~/.aliases is a read-only store copy
# that cannot find files beside itself. Needs zsh.
# myrepos (mr): the committed ~/.mrconfig lists the repos EVERY machine has.
# A repo that exists only on this host goes in ~/.mrconfig.local, which
# .mrconfig includes.  Plain `mr register' appends to ~/.mrconfig itself --
# a read-only store symlink under Guix Home, and the repo file on native
# hosts -- so registration is routed to the local file.  Run it inside the
# repo, or pass the repo's path.  See docs/MYREPOS.md.
# Extend a leading -d/--directory with additional directory arguments.
# Leave other invocation forms to mr, including action arguments and options.
# Use -- after the directory list if an action is also a directory name.
# `mr checkout' also reads the nearest .mrconfig at or above the current
# directory and resolves its section names relative to THAT file's directory.
# Inside ~/dot_files that is the repo's own .mrconfig, so every repo is cloned
# under ~/dot_files (~/dot_files/Repos/..., ~/dot_files/dot_files) instead of
# ~.  Refuse there; MR_CHECKOUT_ANYWHERE=1 overrides.
mr() {
    if [[ -z "${MR_CHECKOUT_ANYWHERE-}" ]]; then
        local mr_word mr_cfg_dir=$PWD
        for mr_word in "$@"; do
            [[ $mr_word == run ]] && break
            [[ $mr_word == checkout || $mr_word == co ]] || continue
            while [[ ! -f $mr_cfg_dir/.mrconfig && $mr_cfg_dir != / ]]; do
                mr_cfg_dir=${mr_cfg_dir:h}
            done
            if [[ -f $mr_cfg_dir/.mrconfig && $mr_cfg_dir != "${HOME:A}" && $mr_cfg_dir != "$HOME" ]]; then
                print -u2 "mr: refusing checkout here: $mr_cfg_dir/.mrconfig would be used, and its sections resolve under $mr_cfg_dir."
                print -u2 "    Run it from ~:  cd ~ && mr --force checkout   (MR_CHECKOUT_ANYWHERE=1 overrides)"
                return 2
            fi
            break
        done
    fi
    if [[ "${1-}" != -d && "${1-}" != --directory ]] || (( $# < 3 )); then
        command mr "$@"
        return $?
    fi
    local -a mr_dirs
    local mr_dir mr_result=0
    shift
    mr_dirs=("$1")
    shift
    while (( $# > 1 )); do
        case "$1" in
            -*) break ;;
        esac
        # Explicit paths also allow selecting repos not yet checked out.
        if [[ -d "$1" || "$1" == */* ]]; then
            mr_dirs+=("$1")
            shift
        else
            break
        fi
    done
    if (( ${#mr_dirs[@]} == 1 )); then
        command mr -d "${mr_dirs[1]}" "$@"
        return $?
    fi
    # -- belongs to mr too, so keep it in the forwarded argument list.
    for mr_dir in "${mr_dirs[@]}"; do
        if command mr -d "$mr_dir" "$@"; then
            :
        else
            mr_result=1
        fi
    done
    return "$mr_result"
}
# A linked worktree (an e<branch> directory under ~/Repos/enveloped) is
# registered by bin/mr-register-worktree, which writes the `git worktree add'
# line a new host needs; stock `mr register' would write a second full clone.
# Exit status 3 from it means "not a worktree": fall through to mr.
mr-register() {
    "$HOME/dot_files/bin/mr-register-worktree" "$@"
    local rc=$?
    [ "$rc" -eq 3 ] || return "$rc"
    mr -c "$HOME/.mrconfig.local" register "$@"
}
# mr only acts on repos at or below the current directory, AFTER resolving
# symlinks, so a repo reached through a symlink onto another volume is out
# of scope from ~.  Rooting the walk at / takes every listed repo wherever
# it really lives:  mr-all status, mr-all -j4 update, mr-all push.
mr-all() {
    mr -d / "$@"
}
# One line per repo with something to report (see `brief' in .mrconfig);
# -m drops clean repos.  The awk drops mr's per-repo header line and the
# blank line it prints after every repo, then colours the columns when
# stdout is a terminal (mr itself strips ANSI codes once it is piped, so the
# colour cannot come from the action).  Column positions are the fixed
# layout the brief action prints; see its comment in .mrconfig.
# mr-help: the cheat sheet for all of the above, colours matching mr-brief
# when stdout is a terminal.  Long form: docs/MYREPOS.md in dot_files.
mr-help() {
    local B= D= R= CY= GR= RD= YL= MG= BL=
    if [ -t 1 ]; then
        B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'; CY=$'\033[36m'
        GR=$'\033[32m'; RD=$'\033[31m'; YL=$'\033[33m'; MG=$'\033[35m'; BL=$'\033[34m'
    fi
    cat <<EOF
${B}myrepos (mr) -- one git command over every working repo${R}
config: ~/.mrconfig (dot_files, PUBLIC repos)  +  dot_files/private/mrconfig (private)
        +  ~/.mrconfig.local (this host only)

${B}COMMANDS${R}
  mr-brief             one line per repo with something to report; clean ones hidden
  mr-brief | grep si/  plain text when piped, so grep/sort work
  mr-agents            agents grouped by repo, with session state and task headlines
  mr-push-ahead        git push only where ^ is > 0   (--dry-run to preview)
  mr-hygiene           scan all repos for stashes/hygiene, update SQLite & reports
  homebase [on|off]    which machine runs mr-hygiene + autosave on a timer
  mr-all <action>      every repo wherever it resolves (mr alone = at or below cwd,
                       after following symlinks, so a symlink onto another volume is out)
  mr-all -j4 update    git pull everywhere, four at a time
  mr-all status        full git status per repo (the long form of mr-brief)
  mr-clone NAME [DIR]  clone a configured repo by name into ./NAME or DIR, no URL
                       hunting (--list names, --canonical its mr path, -n dry run)
  mr-register          add the repo you are in to ~/.mrconfig.local (never bare
                       \`mr register': it would edit the shared file / fail on Guix)
  mr --force checkout  new host: clone every listed repo that is missing
  mr -d PATH... ACT   one or several directories, followed by the action

${B}READING mr-brief${R}
  ${B}Repos/ds/embodied-tamp                     ${R}${CY}main                ${R} ^${D} 0${R} v${D} 0${R}  M${YL}10${R} ?${MG} 2${R} S${D} 0${R}
  ${B}repo${R}    path under ~; cut from the LEFT (~...) when long, keeping the name
  ${CY}branch${R}  cut to 19 chars + ~ when long
  ^${GR}N${R}      commits ahead of upstream  -> mr-push-ahead sends these
  v${RD}N${R}      commits behind upstream    -> mr-all update
  ^${YL}-${R} v${YL}-${R}   no upstream: cannot push/pull until \`git push -u origin <branch>'
  M${YL}N${R}      modified tracked files (uncommitted)
  ?${MG}N${R}      untracked files
  S${BL}N${R}      stashes
  sub p^${GR}N${R}  submodule p has N commits on no remote (push inside it)
  ${D}dimmed${R}  zero, nothing to see

${B}WHICH REPOS${R}
  listed + cloned here      acted on
  listed, not cloned here   skipped silently (skip = lazy); mr --force checkout clones
  no remote                 status/diff/log only; update/push skipped (local_only)
  on an external drive      skipped unless mounted AND readable here (offline_volume)
  worktree checkouts        one section per worktree; the one holding .git has order = 5

more: ~/dot_files/docs/MYREPOS.md   man mr
EOF
}
# Push only the repos that are ahead of upstream (the ^N column of
# mr-brief); everything else stays silent.  Arguments go to git push, so
# `mr-push-ahead --dry-run' previews.  See `pushahead' in .mrconfig.
# A rebase or merge that stopped is undone and recorded by the action; this
# then starts one agent job per such repo (bin/push-recovery; PUSH_RECOVERY=0
# turns that off).  Not on a dry run.
mr-push-ahead() {
    local failures="${XDG_STATE_HOME:-$HOME/.local/state}/mr-push-ahead/failures.tsv"
    local recorded=0 rc=0 arg
    [ -f "$failures" ] && recorded=$(wc -l < "$failures")
    mr -d / -m pushahead "$@" || rc=$?
    for arg in "$@"; do
        case $arg in --dry-run|-n) return $rc ;; esac
    done
    command -v push-recovery >/dev/null 2>&1 && push-recovery start --from-line "$((recorded + 1))"
    return $rc
}
mr-brief() {
    # decided here, not inside $(...), where fd 1 is the capture pipe
    local color=0; [ -t 1 ] && color=1
    mr -d / -m brief "$@" 2>&1 | awk -v color="$color" '
    BEGIN {
        if (color) {
            B = "\033[1m"; D = "\033[2m"; R = "\033[0m"; CY = "\033[36m"
            GR = "\033[32m"; RD = "\033[31m"; YL = "\033[33m"; MG = "\033[35m"; BL = "\033[34m"
        }
    }
    # a count: dim when zero, yellow when "-" (no upstream), else its own colour
    function num(v, on) { return (v ~ /-/) ? YL v R : (v + 0 == 0) ? D v R : on v R }
    /^mr brief: \// || /^$/ { next }
    !/ \^[ 0-9-]+ v[ 0-9-]+  M/ { print; next }
    {
        repo = substr($0, 1, 42); br = substr($0, 44, 20); rest = substr($0, 65)
        ah = substr(rest, 2, 2); be = substr(rest, 6, 2); mo = substr(rest, 11, 2)
        un = substr(rest, 15, 2); st = substr(rest, 19, 2); note = substr(rest, 21)
        # "  sub path^N ..." (unpushed submodule commits): the counts go green
        # like ^N; the jobs note, if any, follows after two more spaces
        if (note ~ /^  sub /) {
            s = note; n = ""
            if (match(s, /[^ ]  [^ ]/)) { n = substr(s, RSTART + 1); s = substr(s, 1, RSTART) }
            gsub(/\^[0-9]+/, GR "&" R, s); note = s n
        }
        printf "%s%s%s %s%s%s ^%s v%s  M%s ?%s S%s%s\n", B, repo, R, CY, br, R,
            num(ah, GR), num(be, RD), num(mo, YL), num(un, MG), num(st, BL), note
    }'
}
# Retired: agent headlines belong to mr-agents, independent of Git status.
# Clear an old definition when this file is re-sourced in an existing shell.
(( $+functions[mr-brief-deluxe] )) && unfunction mr-brief-deluxe
