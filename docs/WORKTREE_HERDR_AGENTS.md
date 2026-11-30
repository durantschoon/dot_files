# Worktree Herdr Pane Attachment (`worktree-start` + `agent-*` / `tmux-*`)

Status: **Research handoff (`origin=agy`)**, gathered from an `ENVELOPE_MAIN` session on 2026-11-22. No code has been edited here — implementation belongs to a `~/dot_files` session.

## Ownership and Problem-Stack Coordination

This work is already tracked on `orb-guix`'s problem stack (`~/Repos/ds/media-announce/docs/problem-stack/ccb908aa3032.md`) under active live owners:

- `claude-b0a99b5a` (`dot-files-fable:0.0`, cwd `/root/dot_files`):
  - **`ps-4j2n`** — *Clicking a worktree's Herdr sidebar entry should land in that worktree's running agent*
  - **`ps-gjb3`** — *Job task identity: stable ids, rename-proof labels, `sol+` numbering (R1/R2)* (touches `.jobs.zsh` and `.agent-jobs.zsh`)
- `claude-cb1d1b6f` (`media-announce`):
  - **`ps-hn8o`** — *One list of all worktrees, each with its sub-problem stack (`prob-tree` view)*; design doc at `~/Repos/ds/media-announce/docs/WORKTREE-STACK-DESIGN.md` (commit `d552d43`)

No duplicate `prob-push` entry was created from `~/dot_files` because:

1. `ps-4j2n` and `ps-hn8o` already track this task on `ccb908aa3032.md` (keeping single-agent ownership).
2. `prob-push` is under the central-command-only trial guard (`claude/skills/prob-push/SKILL.md:91-148`), which restricts stack writes outside `media-announce` unless explicitly pre-answered with `ma:`.

## Problem Statement and Root Cause (Verified Live)

Clicking linked worktree entries nested under a parent repo in Herdr's sidebar (for example `w10` `calibrate-stage-pipeline` and `w22` `inbox-outbox-messaging` under `ENVELOPE_MAIN` `wR`) currently opens an idle `zsh` shell (`w10:p1`, `w22:p1`).

Why:

- `claude/skills/worktree-start/SKILL.md` (`L104-L143`) only populates a worktree workspace by moving `$HERDR_PANE_ID` into it.
- Inside detached `tmux` sessions started by `agent-run` (for example `envelope-main-agy1` in `wR:p4`, or `dot-files-fable` in `%46`), `$HERDR_PANE_ID` is unset, so the move step is skipped and `worktree open` leaves its root pane as an empty shell.
- When a coordinator spawns sibling worktrees, leaving the coordinator on `main` and running a dedicated agent inside each worktree is often preferable to moving the coordinator's pane.

Live precedent already working:

- `w21:p1` (`robotics-job-search` under `media-announce`) runs `tmux attach-session -d -t =robotics-job-search-opus2` and is tracked in `agent-status all` as `local.job.robotics-job-search.opus2`.

## Verified Behavior of Existing `~/dot_files` Aliases

### 1. Automatic per-worktree session namespace (`.jobs.zsh:94-122`)

- `job-root` evaluates to `git rev-parse --show-toplevel` (`$WT`).
- `job-repo` is the slugified basename of `job-root` (`<NAME>`).
- Therefore, running `agent-run <engine> <task>` inside `$WT` automatically creates session `<NAME>-<task>` without colliding with the main repo's sessions.

### 2. Answer to `WORKTREE-STACK-DESIGN.md` on `tmux-pick` (`.jobs.zsh:1061-1065`, `L1375-L1409`)

The open question in `~/Repos/ds/media-announce/docs/WORKTREE-STACK-DESIGN.md` (`L219-L246`, "does the agent live in the worktree?") is resolved by reading `_tmux_repo_rows`:

- Repo-scoped `tmux-pick` filters sessions with the regex `^$(job-repo)(-|$)`.
- A worktree-scoped tmux session (`<NAME>-<task>`) **is** matched by `tmux-pick` when invoked inside `$WT`, and appears as its own row in `tmux-pick --all` / `tmux-dash` with field `{3}` = `$WT` (used for `ctrl-e` notes and `?` preview).
- Conversely, a session living in the main checkout (`envelope-main-agy1`) is **not** matched by `tmux-pick` inside `$WT`, and plain `tmux-pick` inside `ROOT` does **not** show linked-worktree sessions unless `_tmux_repo_rows` is extended to include linked worktrees.

### 3. Launch, register, attach, and Herdr status in one step

`herdr worktree open --cwd ROOT --path "$WT" --label NAME --no-focus` returns JSON with `.result.root_pane.pane_id` (`ROOT_PANE_ID`) and `.result.root_pane.tab_id` (`ROOT_TAB_ID`). That pane is already an interactive `zsh` sitting in `$WT` with `$HERDR_ENV`, `$HERDR_PANE_ID`, `.aliases`, `.jobs.zsh`, and `.agent-jobs.zsh` loaded, and **not** inside `$TMUX`.

Running inside `$ROOT_PANE_ID`:

```bash
herdr tab rename "$ROOT_TAB_ID" "$TASK"
herdr pane run "$ROOT_PANE_ID" \
  "AGENT_JOB_CONFIRM=no ${ENGINE}-run ${TASK}"
```

reuses the existing engine wrappers (`agy-run`, `codex-run`, `claude-run` in `.agent-jobs.zsh:1771-1818`):

- Picks up `agy-auto`, `codex-auto`, `AGENT_JOB_MODE`, and `mouse on` automatically.
- Creates the tracked tmux session `<NAME>-<TASK>` and registers it for `agent-status`, `agent-relaunch`, and `herdr-revive` (`.agent-jobs.zsh:171-260`).
- Calls `_job_tmux_attach` (`.jobs.zsh:944-982`), which calls `herdr pane report-agent`, attaches via `(exec -a "$engine" tmux attach-session -d -t "=$name")`, and calls `herdr pane release-agent` on detach.
- Renaming `$ROOT_TAB_ID` to `$TASK` keeps the tab name aligned with `agent-herdr` and `herdr-revive`.

## Concrete Gaps to Address in Implementation

1. **Worktree-aware `agent-herdr` / `herdr-revive`** (`.agent-jobs.zsh:846-944`, `_agent_herdr_tab`):
   - Currently creates missing workspaces with `herdr workspace create --cwd "$wd" --label "$repo"`, which does not nest linked worktrees under their parent repo after a reboot. Detect linked worktrees (`git-dir != git-common-dir`) and call `herdr worktree open --cwd "$main_root" --path "$wd" --label "$repo" --no-focus`.
   - When a worktree workspace already exists with a single idle root shell pane whose tab is not yet labelled `$task`, reuse and rename that tab instead of creating a second tab beside an idle shell.
   - Optional: add `--no-attach` to `agent-run` (matching `agent-adopt --no-attach` at `.agent-jobs.zsh:1352`) if starting detached before calling `<engine>-herdr <task>` / `tmux-go <task>`.

2. **Teardown on `worktree-ship` and `worktree-cleanup`** (`claude/skills/worktree-ship/SKILL.md:112-137`, `claude/skills/worktree-cleanup/SKILL.md`):
   - Run `AGENT_JOB_CONFIRM=no agent-rm <engine> <task>` from `$WT` **before** `git worktree remove "$WT"` so deleted worktrees do not accumulate orphaned `MISSING` rows in `agent-status all`.
   - Guard against self-kill: if the shipping agent is itself running inside that worktree's tmux session, unregister its `.conf`/plist (or report the final `agent-rm`) rather than running `tmux kill-session` on itself mid-ship.

3. **Avoid dirtying `.gitignore` via `job-init`** (`.jobs.zsh:140-149`):
   - `agent-run` calls `job-init`, which creates `$WT/logs/` and appends `logs/` to `$WT/.gitignore` whenever `git -C "$WT" check-ignore -q logs` fails. In repositories that do not already ignore `logs/`, that dirties the freshly created worktree before work begins. Prefer `$git_common_dir/info/exclude` or check before modifying `.gitignore` in linked worktrees.

4. **Submodule ownership and test isolation**:
   - `claude/skills/worktree-{start,ship,cleanup}/SKILL.md` live in the `claude` git submodule (`~/dot_files/.claude/worktrees/claude-<NAME>` + `bin/submodule-publish`).
   - `.jobs.zsh` and `.agent-jobs.zsh` live in `~/dot_files` itself; isolate all tmux tests with `TMUX_TMPDIR` and never touch the live default tmux socket.

## Open Owner Decisions (Await Durant's Call Before Coding)

- **Move caller vs spawn worktree agent:** When invoked from a main-repo agent (e.g. `dot-files-fable` or `envelope-main-agy1`), should `worktree-start` spawn a new dedicated agent in `$WT` (keeping the coordinator on `main`), move the caller's hosting Herdr pane into `$WT` (resolving it via `tmux list-clients` + `herdr pane process-info`), or support both modes (for example, default spawn when `$HERDR_PANE_ID` is unset or when spawning a sibling worktree, or an explicit flag)?
- **Default engine and task name:** Match the calling engine (`agy` -> `agy-run agy1`, `claude` -> `claude-run claude1`, `codex` -> `codex-run sol1`) vs a fixed default, and start idle vs pass a short bootstrap prompt?
- **`tmux-pick` scope from `ROOT`:** Keep plain `tmux-pick` scoped strictly to `^$(job-repo)(-|$)` (using `tmux-pick --all` / `tmux-dash` across worktrees) or include linked worktrees of `ROOT`?
- **Consolidating `ps-4j2n` and `ps-hn8o`:** Keep discovery/tree design in `ps-hn8o` (`WORKTREE-STACK-DESIGN.md`) and Herdr/`worktree-start` implementation in `ps-4j2n` (`claude-b0a99b5a`), and coordinate with `ps-gjb3` (`@job-id` and `.job-project` worktree suffixes).
