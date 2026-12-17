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
conventions; Herdr as an optional layer. Agent config (`claude/`) is **not**
decided (section 8).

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

Stubs to **delete**, not move: `.jobs.zsh` and `.agent-jobs.zsh` (one-line
files kept for old callers), `bin/job-tee`. **Bug found:**
`.tasks.zsh:1602-1603` still `source "$HOME/dot_files/.jobs.zsh"` on remote
hosts and call `job-note-context` / `job-note`; this works only while the
stub exists. Fix before deleting the stub.

### Termux (moves)

`bin/termux-setup`, `bin/termux-tailscale`, `termux/termux.properties`,
`system/fonts/CascadiaMonoNF-Regular-patched.ttf`,
`bin/patch-font-glyphs.py`, the Termux block of `.shared.zshrc:265-289`.
Seam: `termux-setup` and the block read `~/dot_files/termux/...` and
`~/dot_files/system/fonts/...` (d, see section 3). Docs to carry: the Termux
parts of `README.md`.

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

Measured `dot_files` mentions in code (comments excluded): `.agent-tasks.zsh` 7,
`.tasks.zsh` 4, `.shared.zshrc` 6, `.zshrc` 2, `bin/mr-*` 8, `bin/prob-tree` 2,
`bin/agent-watchdog` 1, `.mrconfig` 3. About 33 sites to convert, plus the
Makefile (56) and tests. Remote shells need a path too: `_TASK_REMOTE_*_SH`
(`.tasks.zsh:1602`, `.agent-tasks.zsh:2100`) assume the same `$HOME/dot_files`
on the far machine; they must use `ZEFR_HOME` read from that machine's
environment or a documented default.

**Baked paths are the real constraint.** Each agent definition stores its whole
relaunch command, which names `~/dot_files/...`. The moved code must keep
answering at the old paths (symlink or tiny forwarding file) until
`agent-repair` has rewritten every definition on every machine; only then are
the stubs removed, with a language row. launchd plists and `home/common.scm`
(shell sourcing, orb-guix entrypoint) point at old paths too.

## 4. Move order (leaf first, the shell core last)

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

## 8. Open decisions

1. ~~One repo or two siblings~~: decided, one repo (section 1).
2. Does `claude/` (CLAUDE.md, skills, agent-roles.conf; already its own
   submodule) join the bundle or stay separate? Not decided.
3. The generic tools in "Seam candidates": which, if any, join in the first
   pass?
4. Does `.aliases` (1575 lines) get split before step 1 or inside step 5?
5. Licence and public-readiness are explicitly deferred (private repo, no
   redaction now); record the day that changes.
