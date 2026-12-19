# central.sh -- sourced by the owner's zefr hooks: where the central repository is.
# The owner's central repo is ~/Repos/ds/central-command, or media-announce while
# the rename is open. zefr itself does not know about it; only these hooks do.
central_repo() {
    for d in central-command media-announce; do
        if [ -d "$HOME/Repos/ds/$d/.git" ]; then printf '%s\n' "$HOME/Repos/ds/$d"; return 0; fi
    done
    return 1
}
