# zefr extraction: how to pick it up again

Paused 2026-12-17 by the owner ("hardware month"). Written so a fresh session, with no
memory of the conversation, can resume safely. Read `docs/STATUS.md` ("PAUSED") for the
short version, `docs/ZEFR_INVENTORY.md` for the design, `docs/HERDR_CONTRACT.md` for the
Herdr calls, `docs/zefr-manifest.tsv` for what moved where (DONE rows).

## What zefr is, in four lines

A **private** repo, `github.com/durantschoon/zefr`, checked out at `~/Repos/ds/zefr`
(found through `ZEFR_HOME`, the `ZEFR_HOME=` line in `~/.config/zefr/config`, or a search
under the repos directory). It holds the zsh task runner, the `mr-*` helpers, the agent
commands and the Termux files, extracted from dot_files with history, so dot_files can
become a thin owner-data repo and other people could adopt the rest later. dot_files
reaches it through `bin/zefr` (a plain `sh` dispatcher: `zefr where ...`, `zefr link`,
`zefr set`, `zefr SCRIPT`), and `bin/zefr-owner-config` writes this owner's settings.

## State at the pause (dot_files `main` 66b7358, zefr `main` 8164f00 or later)

- **Forwarding stubs in `bin/` (14):** git-worktree-prune-safe, shared-dirs, mr-deregister,
  pushahead-private, launchd-login-ls, mr-register-worktree, mr-hygiene, tmux-hygiene,
  push-recovery, agent-repo-rename, agent-resume, prep-overnight, priority_roll.py,
  git-safe-to-delete. Each `exec`s `bin/zefr NAME`; with no zefr it prints a clone hint and
  exits 69. Their tests live in zefr; `make check-zefr-leaves` runs them from dot_files.
- **Real files again (moved back):** `mr-worktree-add` (every `mr update` of an envelope
  repo runs it).
- **Moved entirely to zefr:** the Termux files (`termux/`). `bin/termux-setup` is the way in.
- **Still the live copies in dot_files** (zefr holds converted copies; `make check-zefr-drift`
  prints how far they differ): `.tasks.zsh`, `.agent-tasks.zsh`, `.jobs.zsh`,
  `.agent-jobs.zsh`, `herdr.zsh`, `mr.zsh`, `bin/homebase`, `task-tee`, `session-ids`,
  `session-id-prefixes`, `job-ids`, `job-id-prefixes`, `job-tee`, `agent-login-check`,
  `agent-watchdog`, `mr-agents`, `claude-launch`, `check-claude-launcher`,
  `agent-state-probe`, `agent-state-write`, `agent-notify`, `agent-permissions`,
  `codex-defaults`, `prob-*`, `priority_roll.py` (stubbed), `worktree_hygiene.py`,
  `tmux-up`, `tmux-detach-log`, `.agents/hooks/`.
- **Settings and hooks (this Mac only so far):** `~/.config/zefr/config` (written by
  `bin/zefr-owner-config`, also run by the zefr `fixups` line in `private/mrconfig` on each
  `mr update` of zefr) and `~/.config/zefr/hooks -> ~/dot_files/zefr-hooks` (autosave,
  loose-end, `tick.d/20-loose-ends-drain`, `on.d`/`off.d`/`status.d`).
- **zefr's copies already converted:** the problem-stack scripts ask `zefr where stack`,
  `homebase`/`push-recovery`/`mr-hygiene`/`tmux-hibernate` run the owner's hooks, the mrconfig
  files are `ZEFR_MR_PUBLIC`/`ZEFR_MR_PRIVATE`. No script in zefr names `~/Repos/ds`.
- **Not touched on purpose:** `agent-repair`. 38 stored agent definitions have unrelated
  pending repairs (`agy continue`, exit notes); the 36 plists name
  `$HOME/dot_files/bin/agent-login-check`, which stays valid while it is a real file.

## Revert points

- **`af0fa02`:** the last commit where every script in `bin/` was a real file. Each flip is
  its own merge commit; undo one with `git revert -m 1 <merge>`. The earliest tag is
  `pre-zefr` (9d9fbef, local only).
- zefr, the config file and the hooks are harmless if left in place.

## Before anything else, on every machine

A machine that pulls dot_files without zefr gets exit 69 and a hint from the 14 stubs. For each
machine (geeeks, framepop, barnowl, popowl, razrfold, orb-guix, the Termux phone):

```
cd ~/dot_files && git pull
mr-clone --canonical zefr  # if <repos>/ds/zefr is missing (private; needs a GitHub key)
bin/zefr link <path>     # or let the zefr fixups line do it on the next mr update
bin/zefr where --all     # ZEFR_HOME ... (config), and the settings
make check-zefr          # "ok -- zefr at ..., as tested"
```

**orb-guix is the homebase** (marker since 2026-10-07, ticks every 10 minutes), and:
- its `~/bin` is a **Guix store copy from 2026-12-11**, so its `homebase` and scripts are still
  the old real files; it is unaffected until `make apply-guix-packages` runs there;
- but its `~/.aliases` is also a store copy that sources `~/dot_files/.jobs.zsh` from
  minius's live checkout over virtiofs (`compose.guix.yaml:46`), so changes to the loader files
  hit its shells at once; zefr is visible there at `/root/Repos/ds/zefr`;
- the container has **no `~/.config/zefr`** yet. Before it uses zefr's copies, run
  `docker exec orb-guix /root/dot_files/bin/zefr-owner-config` (ask first: it writes inside a
  live container).

The four Linux machines timed out over ssh on 2026-12-17, so their state is unverified.

## The plan to finish: the runner closure, in ONE step on a branch

Fable's advice (2026-12-17): stop flipping leaves while the trunk stays live; move everything
that calls everything else together. Do not do it piecemeal.

1. **Safety net (about 20 min).** `git tag pre-closure`; record baselines in both repos:
   `make check`, `make check-tasks-tests` pieces run one by one (it stops at `no-job-word`,
   baseline: 1 hit at `.shared.zshenv:195`; hibernate-smoke 43/45; watchdog-smoke 47/94).
2. **Bring zefr's copies to the final state (about half a day).** Mirror the drifted files
   (`make check-zefr-drift`); run zefr's full suites: smoke 466, claude-smoke 364,
   compat 146, agent-state 123/41/148, prob, hygiene, homebase hooks, push-recovery, mr.
3. **Build the flip on a branch `runner-closure` in dot_files:**
   a. loaders: `.jobs.zsh` and `.agent-jobs.zsh` (sourced by `.aliases`, `bin/agent-login-check`,
      `build-aux/guix-container-agent-revive.sh`) find zefr through `bin/zefr`; if it is
      missing they print one line and the shell still opens;
   b. stubs: `task-tee`, `agent-watchdog`, `mr-agents`, the `prob-*` scripts and
      `worktree_hygiene.py` (it is imported by `mr-hygiene` and run by `prob-tree`, so it goes
      with them), `session-*`/`job-*` data files, `agent-login-check` (a stub exits 69 and the
      baked `|| exit 0` means no relaunch: acceptable only on machines that have zefr);
   c. `claude-launch` last-but-one, with a fallback in `~/.claude/local/claude` (written by
      `bin/install-claude.sh`) so Claude still starts without zefr;
   d. `homebase` last (Shepherd timer `home/common.scm:1923`, launchd plist written by
      `homebase on`).
4. **Test before merging:** a fresh interactive shell; every suite in a scratch HOME; by hand
   `agent-login-check claude <task>` and `agent-relaunch --check`; `claude-launch --help`; on
   orb-guix a new shell after writing its config.
5. **Freeze:** retire `check-zefr-drift`, bump `zefr.lock`, update `docs/STATUS.md`, add
   `docs/language.md` rows for renamed settings (`PUSH_RECOVERY_DIR`, `PUSH_RECOVERY_QUEUE`,
   `HOMEBASE_AUTOSAVE_REPO`, `AGENT_RESUME_CENTRAL`, `MR_DEREGISTER_PUBLIC/PRIVATE`,
   `PUSHAHEAD_PRIVATE_LIST`; and `~/Repos/ds/central-command` as an assumption).
6. **Estimate:** 2 to 3 working days over several sessions, mostly testing; about three owner
   approvals (the Claude wrapper change, the orb-guix config write, anything run on another
   machine).

**Stop conditions before any further flip:** a machine still without zefr; a red suite in either
repo; `zefr.lock` not bumped; a regression in the pending test chain.

## Rules and traps learned the hard way

- **Edit dot_files first, mirror into zefr the same session** for any file still in the drift list.
- **Re-run the whole task suite after every flip**, not just the touched ones. The first leaf
  flip silently broke 4 `claude-smoke` checks for hours; the `mk/` move broke a Makefile grep
  (`claude-smoke` now reads `mk/*.mk`). Stubs in tests need the scratch-config trick: set
  `ZEFR_CONFIG_DIR` to a scratch dir whose config has `ZEFR_HOME=<real zefr>`; **never export
  `ZEFR_HOME`** in a test, it redirects `.tasks.zsh`'s own lookups.
- `bin/zefr-owner-config` refuses to run from a linked worktree (it would write the worktree's
  path into your config); run it from `~/dot_files`.
- Do not apply an `agent-repair --rewrite-path` to the zefr path: it would bake `~/Repos/ds/zefr`
  into 38 definitions (design rule 11.6: never bake). Leave `agent-repair` alone.
- A stub that turns a script into a Python module import cannot work (`worktree_hygiene.py` is
  imported by `mr-hygiene`); a stub for a file other code *reads* (`session-id-prefixes`,
  `job-id-prefixes`) cannot work either.
- `mr-clone` stays real in dot_files: it is how a bare machine gets zefr.
- gpg-agent died once during the session (socket gone, ssh auth failed on push):
  `gpgconf --launch gpg-agent` restores it. The `homebase` tick pushes private repos (zefr)
  every 10 minutes.
- Do not push public dot_files without being told; push a submodule before the parent.

## Open items that are not the closure flip

- Herdr: `herdr integration install claude|codex|cursor|antigravity-cli|grok` (update hook
  files under `~/.claude`, `~/.codex`, ...; ask first); the server still runs 0.9.1 (a restart
  ends every pane; `herdr-revive` reopens the tabs; check the patched `herdr-center` first).
- `claude/skills/worktree-ship/SKILL.md:119` still says `herdr-notify ... --sound request`; the
  fix is a one-line wording change in the `claude` submodule plus `make claude-publish`.
- `mr` must be optional like Herdr (owner decision): `agent-relaunch` still fails with "mr-agents
  pause guard is missing" when `mr-agents` is absent (`.agent-tasks.zsh:127-129`); add a no-mr
  test like `tests/tasks/no-herdr-smoke.sh`.
- Section 11 not yet built: `zefr setup`, `zefr migrate`, repos-by-name (`ZEFR_REPOS_DIR`,
  `zefr where repo`), the XDG state/data moves off `~/.local/state/agent-jobs`,
  `~/.local/share/agent-tasks` and `~/.tmux-hibernated-jobs`.
- `remindme/private/mobile.md` (private submodule) still names `~/dot_files/bin/termux-setup`
  and `termux/termux.properties`.
- Phone: Termux bootstrap was verified on 2026-12-17 (SSH key name differed: the key was linked
  as `~/.ssh/id_ed25519_ds`). `bin/setup-github-ssh` could take a key path.
- `docs/language.md` rows for the moved scripts exist for Termux only.

## Who to ask

Fable (the `fable` model, via the Agent tool) reviewed the plan at each stage; every rename and
each flip was run past it. Run the closure plan past it again before building.
