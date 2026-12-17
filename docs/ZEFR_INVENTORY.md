# zefr inventory and move plan

Status: **draft for review** (2026-12-17). Read-only inventory; nothing has
been moved, renamed or removed. Target repo: `github.com/durantschoon/zefr`
(private; checkout `~/Repos/ds/zefr`; registered in `private/mrconfig`).

Decisions already taken (2026-12-17): the bundle lives in a **private** repo,
redaction is out of scope for now, `dot_files` becomes a thin consumer and a
lot of code will move out of it, history moves with the code
(`git filter-repo` on the moved paths, in a disposable clone), renames are
allowed but **every rename is checked by Fable** (rule in section 7), and
hardcoded paths become environment variables with Unix/XDG conventions
(section 3).

Scope of the bundle: zsh core; `mr-*`; agent commands (`agent-*`, `claude-*`,
`agy-*`, `codex-*`, the tmux task runner, watchdog, problem stacks); Termux
conventions; Herdr as an optional layer. Agent config (`claude/`) stays a separate
submodule (decided, section 10).

Method: `git ls-files` on `main` at 9d9fbef, minus `docs/stages`,
`docs/archive`, `claude/`, `private`, `remindme/private`, `espanso`, `system`,
`home`, `manifests`; 295 files measured for line count and mentions of
`dot_files`, `/Users/durant`, `/root`, owner names, machine names, `herdr`,
`guix`. Classes: **moves** (to zefr), **seam** (moves, but needs a path or
identity seam first), **stays** (owner-, machine- or Guix-specific),
**delete** (stub or superseded).

## 1. The earlier two-module plan is disposed of

Decided 2026-12-17: **one repo** (`zefr`), directories for `tasks/` and
`agent/`. The earlier plan (`docs/MODULE_EXTRACTION_PLAN.md`,
`docs/TMUX_REVIEW_AND_MODULE_PLAN.md`, 2026-09-27: sibling submodules
`shell-jobs` and `agent-jobs`) is removed from the tree; recover it with
`git log -1 --diff-filter=D --format=%H -- PATH` and `git show <hash>^:PATH`
(listed in `docs/archive/README.md`). Stage reports in `docs/stages/` still
cite it and are left as written.

What survives from it, because the defects are real and independent of the
packaging choice (titles from the removed review; `docs/STATUS.md` said only
R3's parsing half had landed, `4ecacd6`; **re-verify each before the task
runner moves**):

- R1 (P1): repo filtering can select and kill another repo's sessions.
- R2 (P1): the rename action breaks task lookup and notes.
- R3 (P2): Markdown status parsing drops existing notes.
- R4 (P2): a missing option value causes an infinite parse loop.
- R5 (P2): nested polite attach does not give read-only access.
- R6 (P2): the rendering pipeline masks context errors.

Its charter terms still make good acceptance criteria for zefr: own entry
point and docs, tests with private tmux, loading performs no network access,
package install or daemon start, nothing assumes `~/dot_files`.

## 2. What moves, by group

Counts are files in `main`; "mentions" are lines naming `~/dot_files` (d),
owner machines (m).

### zsh core (moves; seam: paths and machine names)

| File | Lines | Notes |
|---|---|---|
| `.zshrc`, `.zprofile`, `.shared.zshrc`, `.shared.zshenv`, `.mac.zshenv`, `.linux.zshenv`, `.zshrc.starship`, `starship/` | 312, 88, 292, 215, 176, 70, 224 | `.zshrc:230-231` source `~/dot_files/.home.zshrc` / `.work.zshrc` (d); `.shared.zshrc:214-289` call `~/dot_files/bin/remindme` and Termux files by absolute path (d=6); `.zshrc.starship` names 19 machine mentions. |
| `.aliases` | 1575 | The biggest mixed file: d34, machine mentions 26, guix 64. Split into portable aliases and owner/machine aliases before it moves. |
| `.tmux.conf` | 54 | Moves; one `herdr` notification line, guarded. |
| `.work.zshrc`, `.wayland.zshenv` | 6, 18 | Stay (owner/work; Guix desktop). |
| `.gitconfig`, `.gitmodules`, `.gitignore`, `.mg`, `.markdownlintrc` | | Stay (owner identity; repo-local). |

### mr-* (moves; seam: private/public mrconfig location)

`bin/mr-agents`, `mr-clone`, `mr-deregister`, `mr-hygiene`,
`mr-register-worktree`, `mr-worktree-add`, `pushahead-private`,
`push-recovery`, `homebase`, `shared-dirs`, `git-worktree-prune-safe`,
`worktree_hygiene.py`, the `mr-register` helper in `.aliases`, `docs/MYREPOS.md`,
and `.mrconfig` as a **template** (the real file, 435 lines with 17 owner
mentions, stays; zefr ships an example). Hardcoded: `bin/mr-deregister:85-86`
(`HOME/dot_files/.mrconfig`, `.../private/mrconfig`), `bin/mr-register-worktree:69,101`,
`.mrconfig:321,377`. Tests: `tests/mr/`, `tests/push-recovery/`,
`tests/homebase/`, `tests/hygiene/`.

### Task runner and agent commands (moves; seam: paths, hosts)

| Group | Files |
|---|---|
| Runner | `.tasks.zsh` (3242 lines), `bin/task-tee`, `bin/session-ids`, `bin/session-id-prefixes`, `bin/job-ids`, `bin/job-id-prefixes`, `bin/launchd-login-ls`, `bin/tmux-up`, `bin/tmux-hygiene`, `bin/tmux-detach-log` |
| Agents | `.agent-tasks.zsh` (3701), `bin/agent-*` (login-check, notify, permissions, repo-rename, resume, state-probe, state-write, watchdog), `bin/claude-launch`, `bin/check-claude-launcher`, `bin/prep-overnight` |
| Problem stacks | `bin/prob-tree`, `prob-mark`, `prob-notice-drain`, `prob-repo`, `prob-repo-aliases`, `prob-format-migrate`, `priority_roll.py` |
| Herdr (optional layer) | `agent-herdr`, `herdr-revive` (inside `.agent-tasks.zsh`), `herdr/config.toml`, `bin/install-herdr.sh`, `skills/herdr-notify`, `docs/HERDR_CONTRACT.md` |
| Tests | `tests/tasks`, `tests/agent-state`, `tests/agent-resume`, `tests/agent-repo-rename`, `tests/prob`, `tests/launchd-login-ls`, `tests/agent-permissions-smoke.sh`, `tests/claude`, `tests/grok`, `tests/codex`, `tests/gemini` |

**The stubs are not dead.** `.jobs.zsh` and `.agent-jobs.zsh` (one-line files)
are the live loading path, not leftovers for old callers: `.aliases:1570,1572`
(every interactive shell), `bin/agent-login-check:19` (every stored relaunch
command), `build-aux/guix-container-agent-revive.sh:27-28` (orb-guix),
`bin/tmux-hygiene:848`, and the remote strings `.tasks.zsh:1602-1603` and
`.agent-tasks.zsh:2100`. `bin/job-tee`, `bin/job-ids` and `bin/job-id-prefixes`
are read by `bin/prob-tree:56-57` and `bin/prob-format-migrate:40`. Class:
**move last, delete only after `agent-repair` has rewritten every definition
and `sessions.log` shows no older session** (section 3).

### Termux (moves)

`bin/termux-setup`, `bin/termux-tailscale`, `termux/termux.properties`,
`system/fonts/CascadiaMonoNF-Regular-patched.ttf`,
`bin/patch-font-glyphs.py`, the Termux block of `.shared.zshrc:265-289`.
Seam: `termux-setup` and the block read `~/dot_files/termux/...` and
`~/dot_files/system/fonts/...` (d, see section 3). Docs to carry: the Termux
parts of `README.md`.

### Also moves (found by review, 2026-12-17)

`.agents/hooks/claude-hooks.json` (10 uses of `$HOME/dot_files/bin/agent-state-write`)
and `.agents/hooks/agent-state-write`; `bin/agent-sessions`, `bin/agy-sessions`,
`bin/codex-defaults` (referenced by `home/common.scm:1189`);
`tests/agent-skills`; `tests/tasks/no-job-word.allow` (19 path rows break on
a move); `compose.guix.yaml:17` (`JOB_HOSTS`, stays but names the runner).
Makefile targets that follow the code: `check-homebase`, `check-worktrees`,
`check-tmux-hygiene`, `check-agent-permissions` (all part of `make check`,
`Makefile:3817`), `check-agent-state-tests`, `check-agent-repo-rename-tests`,
`check-launchd-login-ls-tests`, the `check-jobs-tests` alias (`:3888`), and the
`link-dotfile ~/dot_files/...` lines (`:966-1034`) that pin old paths;
`install-herdr` is a dependency of `setup-non-guix` (`:505`).
`githooks/pre-commit:28,40` only shellchecks `bin/`; a zefr checkout needs its
own hook.

### `home/common.scm` is not "stays, untouched"

It consumes bundle files as relative `local-file`s: `.aliases`, `.tmux.conf`,
`herdr/config.toml`, `starship.toml`, `.mrconfig` (`:1206-1243`),
`.zshrc.starship`, `.shared.zshrc`, `.shared.zshenv`, `.zprofile`
(`:1284-1296`), `bin/agent-permissions` (`:1203`), plus the hardcoded
`$HOME/dot_files/bin/setup-codex-skills` (`:1193`) and the homebase timer
`$HOME/bin/homebase` (`:1923`). Every move step edits it, and
`guix home reconfigure` then needs the zefr submodule checked out, but the
Makefile initialises only `claude`, `remindme/private` and `espanso/private`
(`:1170,1882,1884,1994`). Add zefr to those lists in step 0.

### Seam candidates: generic tools worth moving later

`bin/git-log-compact`, `git-safe-to-delete`, `git-resync-rewrite`,
`submodule-publish`, `skill-audit`, `skill-install`, `skill-provenance`,
`setup-claude-skill-links`, `setup-codex-skills`, `setup-gemini-links`,
`link-dotfile`, `brew-ensure`, `expected-warnings`, `remindme`, `install-*.sh`
(julia, uv, mise, starship, glow, bazel, ghostty, claude, agy, grok). Generic
but outside the stated scope; the earlier plan excluded git tools. Default:
**stay** until the first four groups have moved.

### Stays in dot_files

Guix and machines: `home/`, `system/`, `channels.scm`, `manifests/`,
`guix-install.sh`, `compose.guix.yaml`, `machines.toml`, `build-aux/`,
`bin/{guix-clean,register-machine,seed-linux,check-*,sshd-setup,ssh-*,setup-*ssh*,setup-identity,setup-login-shell,gpg-*,pinentry-auto,cloud-*,protondrive-*,ensure-proton*,fpdev*,radicle-*,xdg-unsplit,swap-ctrl-caps.zsh}`,
`gnupg/`, `espanso/`, `ghostty/`, `yazi/`, `direnv/`, `keyd.*`, `private/`,
`remindme/private`, `Makefile` (4448 lines; keeps dot_files targets and gains
a thin include of zefr's), `AGENTS.md`, `README.md` (shrinks), `docs/GPG.md`,
`docs/LINUX_SEED.md`, `docs/EWM_*`, `docs/GENERATIONS_AND_ROLLBACK.md`.

## 3. Hardcoded paths: environment variables, then XDG, then Unix defaults

Yes: use environment variables with Unix conventions. Proposal:

| Variable | Meaning | Default |
|---|---|---|
| `ZEFR_HOME` | the zefr checkout | resolved from the sourced file's own location (`${(%):-%x}:A:h`), never `$HOME/dot_files` |
| `ZEFR_CONFIG_DIR` | per-user config (mrconfig location, engine lists) | `${XDG_CONFIG_HOME:-$HOME/.config}/zefr` |
| `ZEFR_STATE_DIR` | logs, `sessions.log`, `notify.log`, watchdog log | `${XDG_STATE_HOME:-$HOME/.local/state}/zefr` (today `~/.local/state/agent-jobs`) |
| `ZEFR_DATA_DIR` | agent definitions, notes | `${XDG_DATA_HOME:-$HOME/.local/share}/zefr` (today `~/.local/share/agent-tasks`) |
| `ZEFR_BIN` | where scripts are linked | `~/.local/bin` |

Existing overrides must keep working for a release and then be removed with a
`docs/language.md` row each: `TASK_HIB_DOTFILES` (`.agent-tasks.zsh:2100`),
`AGENT_WATCHDOG_DOTFILES` (`bin/agent-watchdog:386`), `AGENT_STASH_DIR`
(`.agent-tasks.zsh:3347`, defaults to `$HOME/dot_files/logs`), `REMINDME_DIR`
(`.shared.zshrc:222`), `MR_DEREGISTER_PUBLIC` / `_PRIVATE`
(`bin/mr-deregister:85-86`).

Measured `dot_files` mentions in code (comments excluded, recounted by review):
`.agent-tasks.zsh` 6, `.tasks.zsh` 4, `.shared.zshrc` 8, `.zshrc` 2, `bin/mr-*`
16 (including help text), `bin/prob-tree` 2, `bin/agent-watchdog` 1,
`.mrconfig` 4 = 43; missed in the first count: `.tmux.conf:54`,
`.zshrc.starship:83,84,88,180`, `.shared.zshenv:35`, `.aliases:117,666,1570,1572`,
`bin/pushahead-private:42`, `bin/prob-repo:46-47`, `bin/remindme:24,78`,
`bin/agent-permissions:102`, the hooks JSON (10), `build-aux/guix-container-agent-revive.sh:27-28`,
`home/common.scm:1193`. Realistic total **about 75** outside Makefile and tests
(Makefile 56). Also hardcoded: the central-command checkout,
`~/Repos/ds/central-command`, in `bin/{agent-resume:38,prob-mark:43,prob-tree:101,push-recovery:65,mr-hygiene:46,homebase:76}`
and `.tasks.zsh:2338-2340`, and `~/Repos/AGENTS` (`bin/push-recovery:47`):
**one more variable is needed** for the central-command checkout (name to be
chosen; it is not under `ZEFR_*` if it stays owner-specific).

The XDG scheme already exists in the code (`_agent_tasks_dir`
`.agent-tasks.zsh:141-147` reads `agent-tasks` with an `agent-jobs` fallback;
state at `:442`; `_task_state_dir` `:2031` uses `job-hibernate`;
`bin/agent-state-write:126`). So `ZEFR_STATE_DIR` / `ZEFR_DATA_DIR` are a
**rename** of existing XDG directories, not a new seam, and must keep the
two-directory read rule. No `ZEFR_*` variable exists today, so nothing
collides. Remote shells need a path too: `_TASK_REMOTE_*_SH`
(`.tasks.zsh:1602`, `.agent-tasks.zsh:2100`) assume the same `$HOME/dot_files`
on the far machine; they must use `ZEFR_HOME` read from that machine's
environment or a documented default.

**Baked paths are the real constraint.** Each agent definition stores its whole
relaunch command, which names `~/dot_files/...`. The moved code must keep
answering at the old paths (symlink or tiny forwarding file) until
`agent-repair` has rewritten every definition on every machine; only then are
the stubs removed, with a language row. launchd plists and `home/common.scm`
(shell sourcing, orb-guix entrypoint) point at old paths too.

**Layout constraint (must decide before any move).** Both zsh files locate
themselves with `:A` (`.tasks.zsh:79`, `.agent-tasks.zsh:114`) and baked
commands use `${_AGENT_TASKS_FILE:h}/bin/agent-login-check` (`:224`),
`${_TASK_ZSH_FILE:h}/bin/task-tee` (`:250`) and `here=...:A:h:h` in
`bin/agent-login-check:17`. A forwarding stub or symlink therefore resolves
**into** zefr, and the `tasks/` + `agent/` layout breaks these `:h/bin`
lookups. Either zefr keeps `bin/` beside the zsh files, or (preferred) change
every lookup to `$ZEFR_HOME/bin` **first**, as its own commit in dot_files.
`_agent_repair_cmd` (`:1617-1637`) knows two fragments and no path rewrite;
teach it one (old dot_files path to new zefr path) before any move. launchd
plists bake the absolute `task-tee` path and `PATH` (`:2615-2645`), and
orb-guix bakes `/root/dot_files` (`compose.guix.yaml:35-46`, `daemon.sh:35-41`).
The first failure after a premature move: a login relaunch on minius the moment
`~/dot_files/bin/agent-login-check` or the stubs vanish.

## 4. Move order (leaf first, the shell core last)

0. **Prerequisites.** Fix `git filter-repo` (the installed
   `/opt/homebrew/bin/git-filter-repo` has a `python3.13` shebang that does not
   resolve: `git filter-repo --version` fails; verified 2026-12-17). Change the
   `:h/bin` lookups to `$ZEFR_HOME/bin`. Add the path-rewrite fragment to
   `agent-repair`. Add zefr to the Makefile submodule-init lists. Re-verify
   R1-R6. Do the pre-move simplifications (section 9).

1. **Termux** (small, few callers).
2. **mr-*** (own tests; seam: mrconfig paths).
3. **tasks + agents + prob-*** (largest; needs the section-3 variables first,
   and the remote-shell bug fixed).
4. **Herdr layer** (already optional and guarded; contract doc moves with it).
5. **zsh core** (everything sources it; `.aliases` is split first).

Each step: `git filter-repo` in a disposable clone of dot_files for the moved
paths, push to zefr, add zefr as a submodule of dot_files, leave forwarding
stubs, run `make check` plus the moved tests in both repos, bump and publish
(`bin/submodule-publish`).

## 5. Tests and checks

Suites move with their code and need the same containment (`-f`, scratch HOME,
private tmux socket). `dot_files` keeps one integration check that the
submodule is present, at the pinned commit, and that the stubs still resolve.
Currently failing before any move (do not blame the move): `tests/tasks/
watchdog-smoke.zsh` 47/94, one `no-job-word` hit at `.shared.zshenv:195`.

## 6. Docs

`AGENTS.md` (the agent orientation map) names `.agent-tasks.zsh`, `.tasks.zsh`
and `bin/` paths throughout; it must point into zefr after each step.
`docs/language.md` stays in dot_files for dot_files words and gets its own
copy in zefr for the bundle's words.

## 7. Rename rule (Fable-reviewed 2026-12-17)

A rename lands only when all hold: no remaining use of the old name in zefr,
dot_files, `~/.claude`, central-command and the private submodules outside
`docs/language.md` and quoted history; the tests that exercised it exercise
the new name and pass; a `docs/language.md` row is committed after the rename
and cites its hash; stored relaunch commands are repaired (`agent-repair`) or
read under both names; launchd plists are updated or keep the old path as a
wrapper; every machine has the change or the row names which one does not and
until when; live sessions read both names until `sessions.log` shows none
older than the rename. **Each rename is also reviewed by Fable before it
lands**, with this list as the checklist.

Rename candidates seen so far (not applied):

- `~/.local/state/agent-jobs` and `~/.local/share/agent-tasks` to the
  `ZEFR_STATE_DIR` / `ZEFR_DATA_DIR` locations, with a migration.
- `AGENT_WATCHDOG_DOTFILES`, `TASK_HIB_DOTFILES`, `AGENT_STASH_DIR`,
  `REMINDME_DIR`, `MR_DEREGISTER_*` to `ZEFR_*` forms.
- The remaining `job` spellings guarded by `tests/tasks/no-job-word.allow`.
- `.agent-tasks.zsh` / `.tasks.zsh` file names (dotfile names inside a
  repo called zefr; for example `agent/agent-tasks.zsh`).

## 8. Guix and platform seams

Nothing moving needs Guix to run, but ties exist (counts of `guix` mentions):
`.aliases` 71 (a Guix block at about 398-531, stays), `.zshrc.starship` 24,
`.tasks.zsh` 16, `.agent-tasks.zsh` 9, `.shared.zshenv` 8, `bin/homebase` 7
(a Shepherd timer declared in `home/common.scm`), `.linux.zshenv` 6,
`.zprofile` 4, `bin/mr-clone` 4 (refuses `setup-non-guix-links` when
`~/.guix-home` exists), `tests/tasks` 32 (fixtures). Real ties, not comments:
`TASK_HOSTS` defaults to `ctr:orb-guix` (`.tasks.zsh:868`) with
`compose.guix.yaml` setting `TASK_CONTAINER_SELF`, and the remote PATH adds
`~/.guix-profile/bin` and `~/.guix-home/profile/bin` (`.tasks.zsh:1601`).
Deployment (`home/common.scm`, the Shepherd timer, the container entrypoint)
stays in dot_files and consumes zefr. Make the default host and Guix PATH
entries configuration, split the Guix block out of `.aliases`, and add a smoke
test that runs zefr's suites with no `guix`, `~/.guix-home` or `orb-guix`
present (the no-Herdr test is the model).

### Guix compatibility principle (owner, 2026-12-17)

Guix is a supported target, not a requirement. zefr must run on macOS, Debian,
Termux and Guix alike, and be easy to adopt on Guix.

1. **The core is Guix-free.** It needs zsh, tmux, git, jq and python3, and
   installs with `make install` (scripts linked into `~/.local/bin`) plus one
   `source $ZEFR_HOME/init.zsh` line.
2. **A Guix adapter, outside the core.** `home/common.scm` stays in dot_files
   as the consumer. zefr may ship an example `guix/zefr.scm` (a package that
   installs it into a profile, and a home-service snippet that sets
   `ZEFR_HOME` and the `homebase` Shepherd timer). Nobody else sees it.
3. **No Guix-specific defaults in the core.** The `orb-guix` default host
   (`.tasks.zsh:868`) and the `~/.guix-profile/bin` / `~/.guix-home/profile/bin`
   PATH entries (`:1601`) become configuration under `ZEFR_CONFIG_DIR`, set by
   dot_files; the core ships empty defaults.
4. **No FHS assumptions.** Shebangs of the files that move are already
   portable (18 `env python3`, 6 `/bin/sh`, 6 env-based `bash`/`sh`, 1
   `env -S zsh -l`; `/bin/sh` exists on Guix System); step 0 fixes the
   exceptions: one `#!/bin/zsh` script (find it and use `env`) and
   `bin/agent-sessions` (`/usr/bin/stat`, `/usr/bin/trash` are macOS paths:
   look the tools up on `PATH` and fall back).
5. **Two gates.** Run zefr's suites with no `guix`, `~/.guix-home` or
   `orb-guix` present (the model is `tests/tasks/no-herdr-smoke.sh`), and run
   them again inside the real orb-guix container as the Guix gate.
6. **Foreign-distro guards stay in dot_files.** For example `bin/mr-clone`'s
   refusal to run `setup-non-guix-links` when `~/.guix-home` exists.

## 9. Simplifications (Fable, 2026-12-17)

Before the move, so less code moves (quick wins marked QW):

1. **QW** Herdr into one optional file: `.tasks.zsh:635-841`
   (`herdr-notes-sync`, `_tmux_session_herdr_tab`, `_tmux_rename_follow`) and
   `.agent-tasks.zsh:1858-2030` (`_agent_herdr_tab`, `agent-herdr`,
   `herdr-revive`) into `herdr.zsh`, sourced only when `herdr` resolves. Gate:
   `tests/tasks/no-herdr-smoke.sh`.
2. **QW** Generate the engine wrappers (`.agent-tasks.zsh:3592-3643`: 27
   one-liners plus `agy-run` / `codex-run`) with one loop over engines x verbs;
   `grok` is an engine with no wrappers. Fold `CLAUDE_TASK_*` into
   `AGENT_TASK_*` (9 sites; a rename row).
3. **QW** Delete `_task_notes_file` and `_task_recap_file`
   (`.tasks.zsh:511,515`; no references).
4. **QW** Lift the `mr` block out of `.aliases` (`:47-240`: `mr`, `mr-register`,
   `mr-all`, `mr-help`, `mr-push-ahead`, `mr-brief`) into `mr.zsh`; leave the
   Guix and OS blocks, and prune the 751-1449 block (about 55% comments and
   blank lines) when the zsh core moves.
5. **QW** Make the moving Makefile targets the first `mk/` include
   (`docs/MAKEFILE_STRUCTURE.md` already chose `mk/*.mk`): the 28 targets for
   tasks, agent, prob, mr, claude, codex, grok and gemini become one file.
6. Retire the job-to-task compatibility layer in one stage **before** the task
   runner moves: `_task_env_compat` (`.tasks.zsh:94-176`, 21 call sites), 14
   `job-*` wrappers (`:3229-3242`), 5 more (`.agent-tasks.zsh:3697-3701`), the
   stubs, `tests/tasks/compat-smoke.zsh`, `no-job-word.allow`, and the Makefile
   aliases. About 600 lines never move. Two more `job` spellings to add to the
   rename list: the `job-hibernate` state directory and `~/.tmux-hibernated-jobs`.
7. Stale orientation docs: `AGENTS.md:46,48,50,89,91,106` name `.jobs.zsh`,
   `tests/jobs/*` (no such directory), `check-jobs-tests` and `job-recap`;
   `README.md` has about 34 such lines. `docs/stages` (67 files) stays as
   history and never moves.

After the move: split the two giant files along their own banners (17 in
`.tasks.zsh`, 13 in `.agent-tasks.zsh`; `agent-help` prints its own file
header, and the `${(%):-%x}` self-location needs a loader); merge the two
hibernation stores (`tmux-hibernate` and `task-hibernate`) once no machine is
hibernated; one problem-stack parser for `prob-repo`, `prob-mark`,
`prob-tree`, `prob-notice-drain` and `agent-resume`; a shared test library
(42 suites define their own `ok`/`fail`; add an sh twin and convert suites as
they move). Leave the `install-*.sh` scripts alone: their shared boilerplate
is not worth a cross-repo dependency.

None of this touches tmux session creation, `_task_tmux_attach` or ssh-attach.

## 10. Decisions

1. One repo with `tasks/` and `agent/`: **decided** (section 1).
2. `claude/` stays a separate submodule (own publish target; per-agent config,
   not runtime). **Decided 2026-12-17 (owner).** zefr may reference it only
   through documented paths (`~/.claude/skills`, `setup-claude-skill-links`),
   never by copying it in.
3. Generic tools join only when their callers move: `install-herdr.sh`,
   `setup-claude-skill-links`, `skill-provenance`, `remindme`; defer the rest.
4. Split `.aliases` before step 1 (its lines 1570-1572 are the sourcing point
   and `mr-register` is bundle code): simplification 4.
5. Licence and public-readiness are deferred (private repo, no redaction now);
   record the day that changes. Build/task runner: plain `Makefile` with
   `mk/` includes for now; `just` can be an optional front end later.

## 11. Paths and names (draft 2026-12-17, owner decisions)

Goal: no path in zefr's code names the owner's layout (`~/dot_files`,
`~/Repos/ds/...`, `~/Repos/AGENTS`, `~/.local/state/agent-jobs`), and
"Central Command" is not a concept zefr knows. Everything is a directory or a
repo found through one resolver.

### 11.1 The four directories

| Setting | Holds | Default | Today |
|---|---|---|---|
| `ZEFR_HOME` | the zefr checkout (code) | the directory of the sourced file (`_ZEFR_HOME`, `.tasks.zsh`) | `~/dot_files` |
| `ZEFR_CONFIG_DIR` | settings you edit | `${XDG_CONFIG_HOME:-~/.config}/zefr` | env vars scattered in `.aliases`/`.shared.zshenv` |
| `ZEFR_DATA_DIR` | what you would back up or sync: agent definitions, problem stacks, notes | `${XDG_DATA_HOME:-~/.local/share}/zefr` | `~/.local/share/agent-tasks` (fallback `agent-jobs`), `.agent-tasks.zsh:141-147` |
| `ZEFR_STATE_DIR` | logs and caches you could delete | `${XDG_STATE_HOME:-~/.local/state}/zefr` | `~/.local/state/agent-jobs` (`sessions.log`, `watchdog.log`), `job-hibernate` (`.agent-tasks.zsh:2031`), `agent-tasks/state` (`bin/agent-state-write:126`), `~/.tmux-hibernated-jobs` (`.tasks.zsh:2337`, a file directly in `~`) |

Rule of thumb: data is what you lose if it goes; state is what you rebuild.
Nothing is created in `~` itself. Directories are made on first write with
`mkdir -p`, never at load (charter: loading performs no writes).

Resolution order for every setting: the `ZEFR_*` environment variable, then the
value in `$ZEFR_CONFIG_DIR/config`, then the XDG variable, then the default.
`config` is plain `KEY=VALUE` lines (sourceable by sh and zsh, parseable by
python without executing anything); it holds data, not code.

### 11.2 Per-store overrides (how Central Command stops being a concept)

| Store | Setting | Default | Today |
|---|---|---|---|
| problem stacks, one file per host | `ZEFR_STACK_DIR` | `$ZEFR_DATA_DIR/problem-stack` | `docs/problem-stack/<host>.md` in the central-command repo (`bin/prob-*`, `bin/agent-resume:38`, `bin/prob-tree:101`) |
| `mr-hygiene` reports | `ZEFR_REPORT_DIR` | `$ZEFR_STATE_DIR/reports` | `central-command/docs/REPO-HYGIENE.md`, `LOOSE-ENDS.md` (`bin/mr-hygiene:12-13,46`) |
| `push-recovery` records | `ZEFR_RECORDS_DIR` | `$ZEFR_STATE_DIR/records` | `~/Repos/AGENTS/push-recovery/` (`bin/push-recovery:47`) |
| autosave scripts | `ZEFR_AUTOSAVE_CMD` (a command, empty by default) | none | `central-command/scripts/autosave*.sh` (`.tasks.zsh:2336-2340`) |

The owner's config then says, for example,
`ZEFR_STACK_DIR=~/Repos/ds/central-command/docs/problem-stack`, and the
central-command repo stays exactly as it is. Anyone else gets plain files. If a
store directory is a git repository, a write is followed by `git add` and
`git commit` there (what `prob-push` does today); pushing stays `mr`'s job.

### 11.3 Repos by name, not by path

`ZEFR_REPOS_DIR`: where this user keeps repos (the place new clones go and
where a search starts). Default: the first of `~/Repos`, `~/src`, `~/code`,
`~/projects` that exists; `zefr setup` asks. No grouping directory is assumed
(`ds`, `si`, `su`, `others` are the owner's own choice).

`zefr where repo NAME` resolves a repo by, in order: an explicit
`repo.NAME=PATH` line in `config`; the `mr` registry (the same lookup
`bin/mr-clone` and `bin/prob-repo-aliases` use); a search under
`ZEFR_REPOS_DIR` two levels deep for a directory called NAME with a `.git`.
No hit is a normal answer (exit 1), and callers degrade: `prob-tree` already
prints "repo not cloned on this machine". About 30 hardcoded `Repos/` sites in
about 14 files (`.shared.zshenv` 5, `.aliases` 4, `bin/worktree_hygiene.py`,
`bin/mr-hygiene` and `bin/mr-clone` 3 each, ...) become calls to it. The
owner's `.mrconfig` (13 `[Repos/...]` sections) and `private/mrconfig` (42)
stay in dot_files as the owner's data. Caveat: `mr` section names are paths
relative to `~` in this setup; a repos root outside `~` needs the `mr` side
checked.

### 11.4 One resolver for every language

Callers are zsh, sh and python. One implementation: `zefr where` (a small
command in `$ZEFR_HOME/bin`; sh, so it runs on Termux and the Guix ISO):

    zefr where home|config|data|state|stack|reports|records
    zefr where repo NAME
    zefr where --all          # every setting and where its value came from

zsh functions cache the answers in `_ZEFR_*` globals at first use; python
scripts call it once through `subprocess`. `zefr setup` writes `config`
interactively (repos root, the stack directory, `TASK_HOSTS`). Remote shell
strings (`.tasks.zsh:1602`, `.agent-tasks.zsh:2100`) resolve on the far
machine from that machine's own environment, never from the caller's.

### 11.5 Migration

Moving off `agent-jobs`, `agent-tasks`, `job-hibernate` and
`~/.tmux-hibernated-jobs` is a rename under section 7: read both locations
until the old one is empty, `zefr migrate` (dry run by default) moves the
files, each store gets a `docs/language.md` row citing its commit, and stored
relaunch commands are repaired with `agent-repair --rewrite-path`. Live
sessions keep their old paths until the next relaunch.

### 11.6 How dot_files and every machine find zefr (Fable, 2026-12-17; owner chose the sibling clone)

A sibling clone, addressed through one stable path and one dispatcher, pinned
by a lock file. Not a submodule (every dot_files worktree would lack it, and
each zefr commit would dirty dot_files status), not a Guix package (no network
in builds for a private repo), not a vendored tarball.

1. **Stable path.** `${XDG_DATA_HOME:-~/.local/share}/zefr/current` is a symlink
   to wherever the checkout is. Everything resolves
   `${ZEFR_HOME:-<that path>}`; moving a checkout is one `ln -sfn`, not an
   `agent-repair --rewrite-path` sweep. (It sits inside the data directory of
   11.1, so `zefr migrate` and any backup of `ZEFR_DATA_DIR` must skip it.)
2. **`mr` creates it.** `private/mrconfig`'s `[Repos/ds/zefr]` section gets a
   post-checkout step that does `ln -sfn "$MR_REPO" .../zefr/current`. Owner
   machines get clone and link from `mr checkout`. orb-guix needs no clone:
   `compose.guix.yaml:44` already mounts `~/Repos`; set
   `ZEFR_HOME=/root/Repos/ds/zefr` in its environment (the Mac-absolute symlink
   target would dangle there).
3. **One dispatcher, `bin/zefr`, in dot_files.** Resolves the chain above, falls
   back to `zefr where repo zefr` (11.3), else prints
   `clone zefr: mr-clone zefr  (private; or set ZEFR_HOME)` and exits 69; then
   `exec "$ZEFR_HOME/bin/$1"`. The old-name stubs become
   `exec zefr NAME "$@"` and exist only where `docs/zefr-manifest.tsv` says
   `forward` (baked relaunch commands, plists, `.mrconfig`).
4. **Lock and doctor, a warning, not a gate.** `zefr.lock` in dot_files records
   the zefr commit it was tested with. `make check-zefr` (part of `make check`)
   warns when `git -C $ZEFR_HOME rev-parse HEAD` differs or the link dangles;
   `zefr doctor` is the same script. Bump the lock in the same commit that
   changes a stub.
5. **Guix adapter is environment only.** `home/common.scm` sets `ZEFR_HOME` in
   the home environment and keeps the Shepherd timer. No `local-file` into the
   sibling: a missing sibling would fail `guix home reconfigure` the way the
   uninitialised `claude` submodule does (`Makefile:2003-2005`).
6. **Baked commands bake the literal** `${ZEFR_HOME:-...zefr/current}`, not a
   resolved path: `.tasks.zsh:79` resolves symlinks with `:A`, so anything
   derived from `_ZEFR_HOME` would bake the real checkout path.
7. **A machine with no access to the private repo** (the phone before its key,
   a future new user): the dispatcher prints the clone hint and every caller
   degrades; nothing in dot_files requires zefr to load.

Termux first (the first instance): zefr `bin/zefr-install` makes the link;
dot_files gets `bin/zefr`, `zefr.lock`, `make check-zefr` and
`tests/zefr/dispatch-smoke.sh`; `bin/termux-setup`, `bin/termux-tailscale` and
`bin/patch-font-glyphs.py` become forward stubs; `.shared.zshrc:271,278` read
`$ZEFR_HOME/termux/` first and the old path for one release; the mrconfig step
makes the link; then the phone follows `pkg install git openssh`, clone
dot_files, `bin/termux-setup` (prints the hint), `mr-clone zefr`, rerun. Only
after the phone works are `termux/` and `system/fonts/` deleted from dot_files,
with a `docs/language.md` row and a `zefr.lock` bump.

Do not: retarget `current` from a zefr worktree; bake `~/Repos/ds/zefr`
anywhere; put a symlink into `dot_files/bin` pointing at `~/Repos` (`local-file`
copies it dangling into the store); remove an old name before `agent-repair`
has run on every machine.

### 11.7 Open

1. Name of the command: `zefr`, or `zefr-where` plus `zefr-setup` to match the
   `bin/` flat-script style?
2. Does `ZEFR_AUTOSAVE_CMD` belong in zefr at all, or only in the owner's
   config as a `homebase` hook?
3. Which store defaults need a git commit-on-write (only the stacks today).
