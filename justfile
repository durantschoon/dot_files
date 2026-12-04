# dot_files recipes. `just` (or `just --list`) shows them. The long-running
# machine work (make apply, make check-gpg, ...) stays in the Makefile; this
# file is for small one-off maintenance steps that have a dry run.

set shell := ["sh", "-eu", "-c"]

# List the recipes.
default:
    @just --list

# xdg-unsplit undoes the XDG_CONFIG_HOME split: .aliases pointed interactive
# shells at ~/Library/Application Support while scripts and agent sessions used
# ~/.config, so gh, github-copilot and the Freeplane source build ended up with
# two configs each. Without an argument it prints the plan; `apply` copies the
# live Application Support copies over ~/.config (backing up the old ones) and
# drops the export from .aliases; `--force` copies even when ~/.config looks
# newer. Details: bin/xdg-unsplit --help.

# Plan or apply the undo of the XDG_CONFIG_HOME split (apply, --force; see bin/xdg-unsplit --help)
xdg-unsplit *args:
    @bin/xdg-unsplit {{args}}
