# Stage 42 — `make check` green on a Mac from any worktree: fix the removed `load_module` call and the worktree-relative Radicle service path

Host: mac (hostname `minius`). Branch `stage-42-check-green-on-mac`, based on `main` at
the SHA named in the launch message. Merges back into `main`; the coordinator merges and
does NOT push (dot_files is public).

Needs: `make --version`, `/opt/homebrew/bin/python3 --version` (the `python3` first on
`PATH` for `make`; measured 3.15.2), `launchctl print gui/$(id -u)/com.durantschoon.radicle-node >/dev/null && echo ok`,
`git rev-parse --path-format=absolute --git-common-dir`.

## Motivation (measured 2026-12-07 on minius at `3aed6aa`, stage 41's `make -k check`)

Stage 40a needs `make check` to exit 0 at its base on minius. After stage 41 fixed the
Radicle smoke test, `make -k check` still exits 2 with three failing targets. Two are
code defects and are this stage; the third (`check-shellcheck`: shellcheck is not
installed on minius) is an install, not code, and is out of scope.

1. **`check-tmux-hygiene`** runs `python3 tests/hygiene/session-task.py`. Line 21 is
   `SourceFileLoader(...).load_module()`. `load_module` was removed from the standard
   library; with the `python3` that `make` resolves on minius (`/opt/homebrew/bin/python3`,
   Python 3.15.2) the test dies with
   `AttributeError: 'SourceFileLoader' object has no attribute 'load_module'`. Under
   pyenv's 3.12.0 it still prints `OK`, which is why interactive runs and the orb-guix
   reports never saw it. `tests/hygiene/unlisted.py` lines 6–14 already use the
   supported `importlib.util` route for a `.py` file.
2. **`check-radicle`** from a worktree prints `[--] LaunchAgent : deployed plist differs
   from a fresh render`. `Makefile` line 2725 sets
   `RADICLE_SERVICE_BIN := $(CURDIR)/bin/radicle-node-service`, so a render from
   `.claude/worktrees/<x>` names the worktree's script while the deployed plist names
   `/Users/durant/dot_files/bin/radicle-node-service`. Measured: the same target with
   `RADICLE_SERVICE_BIN=/Users/durant/dot_files/bin/radicle-node-service` prints
   `[ok] LaunchAgent : com.durantschoon.radicle-node running`. Every stage executor
   works in a worktree, so every stage's `make check` on a Mac fails here.
   `git rev-parse --path-format=absolute --git-common-dir` prints
   `/Users/durant/dot_files/.git` from the main checkout and from a linked worktree.

## The change

1. `tests/hygiene/session-task.py`: replace the `load_module()` call with the supported
   route for a file that has no `.py` suffix:
   `spec = importlib.util.spec_from_loader("tmux_hygiene", SourceFileLoader("tmux_hygiene", path))`,
   `hygiene = importlib.util.module_from_spec(spec)`, `spec.loader.exec_module(hygiene)`.
   Nothing else in the file changes. The module name stays `tmux_hygiene`.
2. `Makefile` line 2725: `RADICLE_SERVICE_BIN` names the script in the repository's MAIN
   checkout, derived from `git rev-parse --path-format=absolute --git-common-dir` with
   its trailing `/.git` removed, falling back to `$(CURDIR)` when git prints nothing
   (a tarball, no git on PATH). Keep it a `:=` assignment. Add a two-line comment
   saying why (stage executors run `make check` from linked worktrees; the deployed
   plist must compare equal from all of them). Do not change `render-radicle-plist`,
   the recipes, or any other variable. Note `$(CURDIR)` is also used by targets at
   lines 486–891 (`link-dotfile`, `register-machine`); they are not yours.

Nothing else. If `make -k check` shows a fourth failing target, list it under Open
questions; do not fix it.

## Ground rules

- Never touch the live Radicle node: the only `launchctl` you run is the read-only
  `launchctl print gui/$(id -u)/com.durantschoon.radicle-node`. Never `make` with no goal,
  never `make apply`, `setup-radicle` or `install-*`.
- Do not edit `claude/`, `private/`, `remindme/`, `docs/stages/` other than the report, or
  anything under `~/Repos/ds/central-command`.
- No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `tests/hygiene/session-task.py` (the loader lines only)
- `Makefile` (the `RADICLE_SERVICE_BIN` assignment and its comment only)
- `docs/stages/stage-42-REPORT.md`

## Enumerated tests

1. Baseline at the base, from your worktree: `make check-tmux-hygiene` (record the
   AttributeError and exit 2) and `make check-radicle` (record the `differs from a fresh
   render` line and exit 2). Both are read-only.
2. After the change: `/opt/homebrew/bin/python3 tests/hygiene/session-task.py` prints `OK`;
   `/Users/durant/.pyenv/shims/python3 tests/hygiene/session-task.py` (3.12.0) prints `OK`;
   `/usr/bin/python3 tests/hygiene/session-task.py` (3.9.6): record the result, pass or
   fail, it is informational.
3. `make check-tmux-hygiene` exits 0.
4. `make check-radicle` from your worktree exits 0 and prints
   `[ok] LaunchAgent : com.durantschoon.radicle-node running`.
5. `make -pq help-text | grep '^RADICLE_SERVICE_BIN'` from your worktree prints
   `/Users/durant/dot_files/bin/radicle-node-service` (not the worktree path).
6. The fallback: copy the Makefile to a scratch directory that is NOT inside any git
   repository (e.g. under `/private/tmp`), run `make -f <copy> -pq help-text` with that
   directory as the working directory, and assert `RADICLE_SERVICE_BIN` equals
   `<that directory>/bin/radicle-node-service`. Record the command and output.
7. `sh tests/radicle-smoke.sh` still exits 0 (it passes `RADICLE_NODE_BIN` and a scratch
   `HOME`, and renders with the same `RADICLE_SERVICE_BIN`; its stub `check-radicle`
   compares the plist it just rendered, so it must be unaffected).
8. Live node before and after all of the above: `launchctl print ... | grep -E 'state =|pid ='`
   identical.

## Definition of Done

- Tests 1–8 recorded; 2 (first two interpreters), 3, 4, 5, 7, 8 pass.
- `make -k check` from your worktree: record exit status and every failing target. The
  only acceptable failure is `check-shellcheck` with `ShellCheck missing` (not installed
  on this host); say so explicitly. Anything else failing goes under Open questions.
- Commit message, exactly:
  `fix(check): session-task.py loads tmux-hygiene with exec_module; RADICLE_SERVICE_BIN names the main checkout from any worktree`

## Report (`docs/stages/stage-42-REPORT.md`)

Exact commands and output, interpreter versions, the before/after of tests 1, 4 and 8,
the `make -k check` target list, numbered deviations, open questions.

## Blocked protocol

If a case is unclear, if the live node changes state, or if the fix needs a file outside
the allow-list: stop, write the report with `Status: BLOCKED`, what you tried and what
you need. Commit only the report.
