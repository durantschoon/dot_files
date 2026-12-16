# Agent Orientation Guide (AGENTS.md)

Welcome! This document is designed to help AI agents (like Claude, Gemini, or ChatGPT) quickly orient themselves in this `dot_files` repository. 

When you are asked to work on or understand a specific topic, you should **only load the files listed in the relevant section below** and skip the rest of the repository. This speeds up your reading time, saves context window, and prevents you from hallucinating cross-dependencies that don't exist.

## Reusable Skills and Workflows

When a reusable workflow is needed, first look for an existing global skill or workflow that fits. If none exists, write and validate one, then save it in your agent's standard global skill or workflow directory so other agents and later sessions can reuse it. Keep shared instructions accessible across model families, and add a pointer in this guide when relevant to this repository. Creating a workflow does not itself authorize performing the actions it describes.

### Starting a feature in a worktree (`worktree-start`)

For a multi-file change in this checkout, which other agents share, create the feature branch and worktree before the first edit: follow [the worktree-start skill](claude/skills/worktree-start/SKILL.md). It notes what a worktree cannot test here (`make apply-guix-packages`, the orb-guix entrypoint and live shells use `~/dot_files` itself) and hands off to `worktree-ship`.

### Committing through a worktree (`worktree-ship`)

To commit in a new worktree, then merge, push and clean up, follow [the worktree-ship skill](claude/skills/worktree-ship/SKILL.md). It moves only the task's own paths out of the shared checkout, so other agents' uncommitted edits stay where they are.

### Renaming anything people type (`language-changes`)

When a make target, command, alias, concept or any other word people say or
type changes, record it in [`docs/language.md`](docs/language.md) by following
[the language-changes skill](claude/skills/language-changes/SKILL.md): one row
per replacement, newest first, citing the commit that introduced the new name.
**The rename is committed first; the row cites that hash afterwards.**

This matters more here than in most repos because the house style is to
**remove** the old name rather than keep an alias (`setup-sshd` ->
`setup-sshd-for-ingress`, `check-ssh` -> `check-ssh-with-gpg-for-egress`,
`set_up_links` -> `setup-non-guix-links`). Once the old spelling is gone from the
tree, that table is the only thing that still resolves it for someone reading
an older document, report or commit message -- so the row is what makes
removing the alias safe.

Do not rewrite old documents to the new name when they quote file content or
cite line numbers (a stage report, for instance): that turns a record of what
happened into something that never did. Add a note naming the new term, the
commit that renamed it, and the last hash that still had the old one.

`githooks/pre-commit` prints a NOTE when a commit removes a make target
without staging `docs/language.md`. It is a reminder, not a gate, and it only
sees make targets -- renaming an alias or a concept is on you to notice.

## 1. Tmux and Task Runner Commands (`tmux-*`, `task-*`, `docker-*`, `launchd-*`)
The repository contains a unified task runner abstraction for `tmux`, `launchd`, and `docker` to handle long-running local tasks. All three runners use the same verb convention (`-run`, `-ls`, `-status`, `-logs`).
*   **Core Implementation:** `.tasks.zsh`
*   **Logging utility:** `bin/task-tee`
*   **Testing:** `tests/tasks/smoke.zsh`, `tests/tasks/tee-smoke.zsh`, `tests/tasks/private-tmux`, `tests/tasks/hibernate-smoke.zsh` (`task-hibernate` / `task-revive` against a fake container host), `tests/tasks/watchdog-smoke.zsh` (`agent-unattended` and `bin/agent-watchdog`) (`make check-jobs-tests`), and `tests/tasks/lib.zsh` (shared ok/FAIL/SKIP assertion helpers, sourced by smoke, tee-smoke and podman-live); `tests/tasks/podman-live.zsh` needs a real container engine (`make check-jobs-live-tests`)

**Agent Instruction:** If the user asks about `tmux-new`, `tmux-run`, `tmux-ls`, `task-recap`, etc., load `.tasks.zsh` and skip everything else.

### Closing a worktree without merging (`worktree-cleanup`)

When a worktree task ends with nothing to ship (research, an inquiry, a dropped experiment), follow [the worktree-cleanup skill](claude/skills/worktree-cleanup/SKILL.md). It asks before discarding uncommitted files or unmerged commits, closes the Herdr workspace that `worktree-start` opened, and removes the worktree and branch.

### Reconciling skills across agents (`bin/skill-provenance`)

When skills or agents under `~/.claude`, `~/.codex`, `~/.agents` or `~/.cursor` may have drifted from this repo, run `make check-skill-provenance` (read-only; lists anything that does not come from the repo; known third-party names go in `.skill-provenance-allow`). Record every reconcile run in `~/Repos/AGENTS/skill-reconcile/`: a dated `REPORT-<date>.md` for the inventory and `FINAL-REPORT-<date>.md` for what was done and what is left, committed there. Machine copies set aside go to `~/Repos/AGENTS/SAVED/` with a `SAVED-FROM.md`. The reports name private projects and paths: never copy them into this public repo. Skills installed by the `skills` CLI into `~/.agents/skills` are tracked by their lock file, not copied: `make snapshot-agents-skill-lock` copies `~/.agents/.skill-lock.json` to `agents/skill-lock.json` (source repo and pinned commit per skill), and `bin/skill-provenance` treats any skill the lock lists, and links into it, as accounted for. `bin/skill-audit check` (`make check-skill-audit`) hashes every installed skill and warns about NEW or CHANGED ones against a reviewed baseline; the baseline belongs in the root-owned `/Library/Application Support/skill-audit/` (see `bin/skill-audit install-help`), never in a folder an agent can write. It is read-only and only prints what to review.

### Getting the user's attention (`herdr-notify`)

When you are stuck, blocked (a merge conflict, a question only the user can answer) or have finished a long-running task, do not just print it to the terminal: read [the herdr-notify skill](skills/herdr-notify/SKILL.md) and push a notification to the Herdr UI with `herdr notification show "<Title>" --body "<what you need>"` (`--sound request` when you need the user to proceed, `--sound done` when only reporting completion). This applies to every model family and needs no relay through another agent.

## 2. Guix Configuration (`guix home`, `guix system`)

* **First-machine seed:** `bin/seed-linux`, `docs/LINUX_SEED.md` cover prerequisites, Guix installation, SSH/GitHub access, cloning and `make apply-guix-packages`. Reusable agent instructions: `~/.codex/skills/linux-dotfiles-seed/SKILL.md`. `make register-machine` (read-only checklist) and `make setup-machine` (`bin/register-machine --run`, executes all applicable missing `setup-*` / apply steps in order and saves resumable state; `docs/REGISTER_MACHINE.md`) choose native, foreign Guix, or Guix System.
*   **Disk floor:** `bin/check-disk-floor` (`make check-disk-floor`) refuses `apply-guix-packages`, `apply-guix-desktop-gnome`, and `apply-guix-desktop` when `/` has under 20 GiB free. `FORCE_APPLY=1` overrides. Tests: `make check-disk-floor-tests`.
The user is migrating to a declarative Guix setup with distinct "home" and "system" layers.
*   **Foreign-distro installer / AppArmor:** `guix-install.sh`, `bin/seed-linux`, `tests/guix/apparmor.py` and its fixtures (`make check-guix-installer-tests`). The decision is the 2026-11-09 entry in `docs/LEARNINGS.md`.
*   **Entry points:** `Makefile` (Look at targets like `apply-guix-packages`, `reconfigure`, `guix-config`)
*   **Home Layer (User prefs):** `home/base.scm`, `home/common.scm`, `home/wayland.scm`, `home/ewm.scm` (EWM trial, `make apply-guix-desktop`)
*   **System Layer (Host configs):** `system/`, `system/README.md`
*   **Manifests & Channels:** `manifests/`, `channels.scm`, `system/channels-geeeks.scm`
*   **Per-directory environments:** `direnv/direnvrc` (deployed by `home/common.scm`)
*   **System timezone (foreign distros, e.g. orb-guix):** `setup-timezone` / `check-timezone` in `Makefile` (`/etc/localtime`); on Guix System it is `(timezone ...)` in `system/geeeks.scm`
*   **Incoming SSH:** `bin/sshd-setup`, `setup-sshd-for-ingress` / `check-sshd-for-ingress` in `Makefile` (automatic on apply/setup-non-guix), `system/keys/minius.pub`; Guix System declares sshd in `system/geeeks.scm`. Tests: `tests/ssh/bootstrap.py` (`make check-sshd-for-ingress-tests`).
*   **Login shell:** `bin/setup-login-shell` (`make setup-login-shell` / `check-login-shell`; run by `setup-non-guix-links`, `apply-guix-packages` and `apply-guix-desktop-gnome`, not on orb-guix or Guix System) switches to a zsh listed in `/etc/shells`, never Guix's under `~/.guix-home`, and apt-installs the distro zsh when that is the only one (`bin/seed-linux` also installs it). Tests: `tests/login-shell/smoke.sh` (`make check-login-shell-tests`; not part of `make check`).
*   **System locale (foreign distros, e.g. orb-guix, WSL):** `setup-locale` / `check-locale` in `Makefile` (generates `LOCALE` for the distro glibc; fixes the `setlocale: LC_ALL` warning)
*   **Known-warning filter:** `bin/expected-warnings` (hides and counts the warnings `apply-guix-packages`/`apply-guix-desktop-gnome` are known to print; add new ones to its `%EXPECTED` table)
*   **Extracted checks:** `bin/check-home-ownership`, `bin/check-gpg`, `bin/check-tailscale` and `bin/check-orbstack` are the bodies of the same-named make targets, which pass make's variables in by name (`os`, `flavor`, paths); edit the script, not the Makefile. Tests: `tests/home/ownership-smoke.sh`, `tests/gpg/check-gpg-smoke.sh`, `tests/tailscale/check-smoke.sh`, `tests/orbstack/check-smoke.sh` (`make check-home-ownership-tests`, `make check-gpg-tests`, `make check-tailscale-tests`, `make check-orbstack-tests`; not part of `make check`).
*   **Shell lint:** `make check-shell` (part of `make check`; shellcheck over `bin/` by shebang), and `githooks/pre-commit` runs shellcheck at severity error on staged `bin/` scripts.
*   **Documentation:** `docs/GENERATIONS_AND_ROLLBACK.md`, `docs/EWM_TRIAL_PLAN.md`, `docs/archive/README.md` (how to recover removed notes)

**Agent Instruction:** If asked to modify Guix package manifests, home configurations, or system configurations, stick to these files.

## 3. Claude & AI Agent Tooling (`agent-*`, `claude-*`, `agy-*`, `codex-*`)
For the current session naming, identity and discovery reference, see [`docs/AGENT-SESSION-NAMING.md`](docs/AGENT-SESSION-NAMING.md).
There are dedicated tools for running interactive AI sessions as background jobs.
*   **Core Implementation:** `.agent-tasks.zsh` (built on `.tasks.zsh`; defines `agent-run ENGINE TASK`, `agent-status`, `agent-relaunch`, `agent-rm`, `agent-help`, plus the `claude-*`, `agy-*` and `codex-*` wrappers that supply ENGINE)
*   **Claude Configs/Docs:** `claude/CLAUDE.md`, `claude/README.md`, `claude/agent-roles.conf` (`claude/` is a git submodule; empty until `git submodule update --init claude`). `~/.claude/CLAUDE.md` comes from `claude/CLAUDE.md`: Guix Home copies it at activation and follows the repo until it is edited locally (`home/common.scm`, because `/memory` writes the file); native hosts get a symlink from `setup-non-guix-links` (`0e7bb54`)
*   **Testing:** `tests/tasks/claude-smoke.zsh`
*   **Stored relaunch commands:** `agent-run` bakes the whole relaunch command into each agent's definition, so a fix to how an engine is resumed does not reach agents registered before it. `agent-repair` (dry run; `--apply` to write) rewrites the known-bad fragments in place and leaves the rest of the definition as it was; add a new one to `_agent_repair_cmd`. Two so far: agy's resume flag, and the exit notes (`_agent_repair_exit_notes`: a session command from before the wrapper, or with the wrapper that marks only a clean exit, gets today's; one in a form it does not know is named and left alone). It does not add the login gate to a definition older than it. A rewrite reaches a running session at its next relaunch. When a relaunched agent exits at once, `agent-relaunch` prints its exit status and the pane's last lines from the `LABEL.failed` note the session wrapper writes.
*   **Why a session is gone:** `~/.local/state/agent-jobs/sessions.log` has one line per tmux session created and closed (`STAMP created|closed NAME`), written by tmux hooks that `_agent_tmux_tend` installs. Read it with the exit notes in the registry: closed with `LABEL.ended` is a quit, with `LABEL.failed` a failure, with neither a kill (or a definition older than the notes). No `closed` line for a session that is not running means the tmux server itself went down.
*   **The tmux server's environment:** a tmux server keeps the environment of the command that started it and hands it to every pane. `_agent_tmux_new` and `agent-relaunch` keep `AGENT_JOB_CONFIRM` out of it, and `_agent_tmux_tend` removes it and the per-session `JOB_*` variables from a server that already has them. Do not export `AGENT_JOB_CONFIRM=no` around anything that may start tmux; `tmux show-environment -g` shows what a server carries.
*   **Unattended agents (the watchdog):** `agent-unattended ENGINE NAME [--hours N] [--nudges N] [--relaunches N]` opts ONE agent in for a limited time (default 12 hours; `--off` ends it, no arguments lists who is opted in and the watchdog's last decision for each). `bin/agent-watchdog`, run by `homebase tick` every 10 minutes and only when some agent is opted in, then does two things for it: `agent-relaunch` when its session is missing, and typing `continue` when its screen shows a quota or API-error notice above an empty prompt and has not changed for the idle time (20 minutes, doubled per nudge; a wait the notice states, as agy's `Resets in 4h16m13s`, is honoured). It never acts on an agent that is PAUSED in the mr-agents table, quit cleanly, sits at a question or permission dialog, is working, has text typed at its prompt, or has spent its budget; `mr-agents --refresh` stays read-only. The detector's patterns are tables at the top of `bin/agent-watchdog` (`--classify` reads a screen from stdin and says what it sees; `--dry-run` says what a pass would do): a CLI that words its halt differently is not nudged until its wording is added there. Decisions go to `watchdog.log` beside `sessions.log` (`~/.local/state/agent-jobs/`). Tests: `tests/tasks/watchdog-smoke.zsh` (`make check-tasks-tests`), `tests/homebase/watchdog.sh` (`make check-homebase`).
*   **Capacity roadmap (planned, not built):** `docs/AGENT_CAPACITY_ROADMAP.md` -- a per-host agent cap (v1), resource-based limits (v2), a task queue (v3) and dispatch to other machines with resumable tasks (v4). New work on agent counts, limits or queuing should go through its `_agent_capacity` seam.
*   **Shared Claude skills on native hosts:** `bin/setup-claude-skill-links` / `make setup-claude-skill-links` (also run by `setup-non-guix-links`) links each `claude/skills/<name>` into `~/.claude/skills/<name>`, as the Guix activation in `home/common.scm` does; skills installed there as real directories are left alone. Tests: `tests/claude/skill-links-smoke.sh` (`make check-claude-skill-links`, part of `make check`).
*   **Gemini Configs:** `gemini/hooks.json`, `gemini/scripts/`, `gemini/skills/` (`%gemini-layer` in `home/common.scm` also deploys `claude/skills/` into `~/.gemini/config/skills/`, with `gemini/skills/` winning on name collisions; on native/macOS hosts, `bin/setup-gemini-links` / `make setup-gemini-links` — also run by `setup-non-guix-links` — creates the same links, tested by `tests/gemini/links-smoke.sh` / `make check-gemini-links`)

*   **Homebase hygiene jobs:** `bin/homebase` (`on`/`off`/`status`/`tick`; gates `bin/mr-hygiene` + `bin/tmux-hygiene`, media-announce autosave and the opt-in `bin/agent-watchdog` to one machine), the `homebase` layer in `home/common.scm` (shepherd timer), and the homebase handoff in `agent-stash-all`/`agent-stash-pop`. Once a day `mr-hygiene` also reports abandoned worktrees (`bin/worktree_hygiene.py`); it never deletes them.
*   **Problem stacks (`prob-*`):** `bin/prob-tree` (read-only tree of every machine's stack), `bin/prob-mark`, `bin/prob-notice-drain` (UserPromptSubmit hook: steal notices, and the `For:` import prompt). An entry a stand-in session pushes for an unreachable machine carries `- For: <host>`; that host's central-command session copies it over with prob-import, and `prob-tree` then shows the original as moved (format: `claude/skills/prob-push/SKILL.md`). Tests: `tests/prob/` (`make check-prob-tests`).
*   **Resume a session by its short handle:** `bin/agent-resume claude-cb1d1b6f` (or just `cb1d1b6f`, any 4+ hex digits; `-n` dry run, `--list`, `--force`) finds the session in this machine's `docs/problem-stack/<host>.md` in the central-command repo (fallback: `~/.claude/projects` transcripts), `cd`s to its recorded directory and runs its Resume line. Same machine only; for a session on another machine it names that machine. Warns before starting a second copy of a live session. Tests: `tests/agent-resume/smoke.sh` (`make check-agent-resume-tests`).
*   **Worktree-cleanup grants:** `bin/agent-permissions` merges `git branch -D` and `git worktree remove` into Claude Code `permissions.allow`, Codex `~/.codex/rules/dot_files.rules`, and the Cursor CLI `~/.cursor/cli-config.json`, and **denies** raw `git worktree prune` (removing the old grant).
*   **Never raw `git worktree prune` on a shared checkout:** orb-guix's `/root/dot_files` is minius's `/Users/durant/dot_files` over virtiofs, and geeeks/framepop share a data partition, so each side's worktree paths are missing on the other and a prune deletes the other side's live records. Which directories are shared, and with whom, is the `[shared]` table in `machines.toml`, read by `bin/shared-dirs` (`--with`, `--contains PATH`); `agent-prune` uses it to offer the safe prune for stale records in shared repos. Use `bin/git-worktree-prune-safe [-C DIR] [-n]` (prunes only records under this side's checkout or its parent directory; tests: `tests/hygiene/prune-safe-smoke.sh`, run by `make check-worktrees`), or `git worktree remove <path>` for one worktree. `bin/worktree_hygiene.py` reports such records as "Not on this machine" and offers no command for them. `setup-non-guix-links` and the Guix dotfiles-layer activation run it. `make check-agent-permissions` (part of `make check`) only reads. agy has no per-command allowlist.

**Agent Instruction:** When modifying AI workflows or CLI commands related to `agent-`, `claude-`, `agy-` or `codex-`, focus heavily on `.agent-tasks.zsh`.

## 4. Shell & Environment Baseline
* **Bitbucket SSH migration:** `.gitconfig` (SSH URL rewrites), `bin/setup-bitbucket-ssh` (host trust and legacy Host blocks), `docs/BITBUCKET_SSH.md`; native `setup-non-guix-links` and the Guix `%dotfiles-layer` activation deploy it. Container key setup: `build-aux/setup-guix-github-key.sh`. Check with `make check-bitbucket-ssh`.
* **GitHub SSH Host blocks:** `bin/setup-github-ssh` ensures the plain `Host github.com` block (used by `.gitmodules`) and `Host github.com-ds` in the user's SSH config, and on Linux a `Match` block above them that sends both to gpg-agent's `/run/user/<uid>` ssh socket (a Mac-copied config names `~/.gnupg/S.gpg-agent.ssh`, which Linux lacks); native `setup-non-guix-links` runs it (alone: `make setup-github-ssh`), the Guix activation does not yet. Check with `make check-github-ssh` (`tests/github-ssh-smoke.sh`, no network).
**`rg` in your own shell; POSIX `grep` in committed code.** These are two
different rules and conflating them breaks the installer.

*In an agent's own Bash calls, prefer `rg` and `fd`.* Not a style preference,
and **not a bug anyone can fix here.** Claude Code injects `grep` and `find`
shell functions that re-route through its bundled `ugrep`/`bfs` by dispatching
on **argv0** (busybox style). On this machine `claude` is a `#!/bin/sh`
launcher wrapper (`bin/install-claude.sh` writes it, because Guix has no FHS
loader and patchelf corrupts Bun binaries), and **argv0 cannot cross a shebang
boundary**: the interpreter sets `$0` to the script path, so neither
`exec -a ugrep` nor zsh's `ARGV0=ugrep` reaches the wrapper. Measured, both
arrive as `$0=<script path>` with `$ARGV0` unset. The binary therefore runs as
`claude` and answers `error: unknown option '-G'`.

Passing `--argv0 "${ARGV0:-...}"` through the wrapper was tried and reverted:
there is nothing for it to read. Making it work would need the wrapper to be a
real executable rather than a script. So plain `grep` and `find` are *broken*,
not merely slow, in agent shells here, and that is permanent: use `rg`/`fd`,
or `command grep` / `command find` to bypass the function layer.

*In committed scripts, the Makefile and githooks, use POSIX `grep`.* `ripgrep`
is in `%base-packages`, so it is on every machine guix home manages -- but
NOT on the Guix ISO or on a machine before its first `make apply-guix-packages`, which is
exactly where `guix-platform-install`'s bootstrap runs. Converting the 60
`grep` calls in the Makefile and the 15 in `bin/` would buy nothing and break
the one path that cannot afford it. Where `rg` genuinely helps, guard it and
fall back, as `bin/remindme` does:

```sh
if command -v rg >/dev/null 2>&1; then ...   # rg path
else ...                                      # grep path
fi
```

For standard shell setup not related to the background job runners:
*   **Core Zsh:** `.zshrc`, `.zprofile`, `.aliases`, `.shared.zshenv`, `.shared.zshrc`
*   **OS-specific:** `.mac.zshenv`, `.linux.zshenv`
*   **Prompt configuration:** `.zshrc.starship`, `starship/starship.toml`
*   **Herdr config & tool:** `herdr/config.toml` (linked by `make setup-non-guix-links`; binary installed by `bin/install-herdr.sh` via `make setup-herdr`, `apply-guix-packages`, or `setup-non-guix`)
*   **Grok Build CLI (`grok`, the `grok` ENGINE of `agent-*`):** `bin/install-grok.sh` (`make setup-grok`; also run by `apply-guix-packages`, `apply-guix-desktop-gnome`, `update` and `setup-non-guix`). It is the official `https://x.ai/cli/install.sh` without the shell-profile edit: same `~/.grok` layout, so `grok update` works, plus `~/.local/bin/grok`. It takes the architecture from the kernel (`/proc/sys/kernel/arch`), not `uname -m`, so orb-guix gets the native aarch64 build instead of the Rosetta one, and checks the download against the MD5 the release bucket publishes. A grok that runs but is another platform's build is replaced on the next run. Tests: `tests/grok/install-smoke.sh` (`make check-grok-install-tests`; fake `curl`, no network; not part of `make check`).
*   **Julia (`juliaup`):** `bin/install-julia.sh` (`make setup-julia`, run by `apply-guix-packages`, `apply-guix-desktop-gnome`, `update`, `setup-non-guix-links`, and `setup-non-guix`; updates via `juliaup update` or `bin/install-julia.sh --force`)
*   **zefr is PAUSED (2026-12-17); resume plan: `docs/ZEFR_RESUME.md`.** Read it before touching any stubbed script in `bin/`, `.tasks.zsh`, `.agent-tasks.zsh`, `homebase` or the `prob-*` scripts.
*   **zefr (the private bundle repo; plan in `docs/ZEFR_INVENTORY.md`, calls in `docs/HERDR_CONTRACT.md`):** `bin/zefr` finds the checkout (`ZEFR_HOME`, the `ZEFR_HOME=` line in `~/.config/zefr/config`, or a search under the repos directory) and runs its scripts; `zefr link PATH` records where it is; `zefr.lock` + `make check-zefr` warn when the checkout differs from the tested commit; `tests/zefr/dispatch-smoke.sh` (`make check-zefr-tests`). The Termux files are in zefr (`termux/`); `bin/termux-setup` and `bin/termux-tailscale` here forward to them when a checkout is found and run themselves when not.
*   **Termux setup & font:** now in zefr (`termux/` there: `termux-setup`, `termux-tailscale`, `termux.properties`, the patched Cascadia Mono NF font, `patch-font-glyphs.py`). Here `bin/termux-setup` is only the way in: it runs zefr's copy, or says how to get zefr; `bin/zefr termux-tailscale` runs the Tailscale half (`make setup-tailscale`, `check-tailscale-status`). `system/fonts/ter-powerline-v32n.psf.gz` is the Linux console font and stays.
*   **Ghostty:** `bin/install-ghostty.sh` (`make setup-ghostty`; run by `apply-guix-packages`, `apply-guix-desktop-gnome`, `update` and `setup-non-guix`): Homebrew cask on macOS, apt or else the snap on a Linux desktop, skipped on WSL and machines with no desktop. Config `ghostty/config`, deployed by `home/common.scm` on Linux and linked by `setup-non-guix-links`.
*   **macOS Packages (Homebrew):** `setup-non-guix-links` and `setup-non-guix` install the Ghostty cask and Yazi (+ media-handling stack) on macOS; also available via `make setup-ghostty` and `make setup-yazi`
*   **Someone other than the repo's owner (`bin/setup-identity`, `docs/NEW_PERSON.md`):** the tracked files carry the owner's identity, and each has a per-account file that wins over it, written by `bin/setup-identity` (`make setup-identity`; five questions, or `--yes` with options; `--show`): `~/.config/git/identity.conf` (name, email, signing; the last `[include]` of `.gitconfig`), a `Host github.com` block in `~/.ssh/config` (`bin/setup-github-ssh` never edits an existing block) and `~/.config/dot_files/ssh-hub.pub` (the key `bin/sshd-setup` authorizes instead of `system/keys/minius.pub`; no key in it means none). The walkthrough needs none of the private submodules. `setup-non-guix-links` (so `make all`) stops first, through `make guard-identity` / `bin/check-identity`, in an account that has no `identity.conf` and is not recognizably the owner's (a private submodule checked out, `origin` through the `github.com-ds` alias, or `DOTFILES_OWNER` set); the Guix path (`make apply-guix-packages`) is not guarded. Anything new that assumes the owner (a name, a key, a machine) needs the same kind of per-account override and a line in that document. Tests: `tests/identity/setup-smoke.sh` (`make check-setup-identity-tests`; not part of `make check`).
*   **Homebrew that another account owns (`bin/brew-ensure`):** Homebrew belongs to the account that installed it; a second account on the same Mac can run what is installed but `brew install` is refused. Every Homebrew step of `setup-non-guix-links`, `setup-gnupg` and the `bin/install-*.sh` scripts goes through `bin/brew-ensure NAME...`: installed names are skipped (read from the prefix, so nothing is upgraded on the side), missing ones are installed when this account owns Homebrew, and otherwise recorded in `~/.local/state/dot_files/brew-missing` while the run carries on; `make brew-summary` (the end of `setup-non-guix`) prints the one command for the owner. `brew-ensure --mine` is the test scripts branch on: `uv`, `herdr`, `mise`, `starship`, `juliaup` and `radicle` fall back to their official installer in `~/.local/bin`. The Makefile puts Homebrew's `bin` on `PATH` on macOS (`HOMEBREW_BIN`, Apple Silicon first), because a fresh account has none; new Homebrew steps should call `bin/brew-ensure`, not `brew install`. `bin/sshd-setup` skips the machine-wide Remote Login switch for a non-administrator. Tests: `tests/brew/ensure-smoke.sh` (`make check-brew-ensure-tests`; fake brew, installs nothing; not part of `make check`).
*   **Passwordless ssh between machines (`bin/ssh-copy`, `bin/ssh-mesh`):** `make ssh-copy HOST=...` puts one public key in one remote `authorized_keys` (default key: the Ed25519 `~/.ssh/*.pub` commented `$USER@...`; asks by number to change user or key). `make setup-ssh-mesh` runs it for every other machine in `machines.toml` and also authorizes each machine's key here, so ssh works both ways; run once on a new machine after the cloud dirs (`bin/register-machine` lists it). An account named differently takes `user = "..."` in its `[machines.NAME]` table. Tests: `tests/ssh-copy-smoke.sh`, `tests/ssh/mesh.py` (`make check-ssh-copy-tests`, `make check-ssh-mesh-tests`; not part of `make check`).
*   **Bazel (as bazelisk):** `bin/install-bazel.sh` (`make setup-bazel`; also run by `apply-guix-packages`, `apply-guix-desktop-gnome`, `update` and `setup-non-guix`). Homebrew on macOS, checksummed release binary in `~/.local/bin` with `bazel -> bazelisk` on Linux. Guix does not package Bazel, and on Guix System the Bazel binaries bazelisk downloads need an FHS container. Memory/CPU limits (a build once exhausted orb-guix's RAM): `bazel/bazelrc`, deployed as `~/.bazelrc` by `home/common.scm` and `setup-non-guix-links`.
*   **Multi-repo sync (myrepos / `mr`):** `.mrconfig`, `docs/MYREPOS.md`, the `mr-register` helper in `mr.zsh` (sourced from `.aliases`), `bin/mr-clone` (clone a configured repo by name anywhere). A rebase or merge that stops starts an agent job per repo at the end of `mr-push-ahead` (`bin/push-recovery`: temporary worktree, merge only, fast-forward push only, record in `~/Repos/AGENTS/push-recovery/`; `tests/push-recovery/start.sh`). `homebase tick` pushes private-list repos every 10 minutes through the action's unattended mode (`MR_PUSHAHEAD_UNATTENDED=1`: no rebase or merge, public repos never, a submodule only when its own git config has `pushahead.private = true`, which `bin/pushahead-private sync` sets from what the host says; `tests/homebase/push-private.sh`, `tests/mr/pushahead-private.sh`). `mr-push-ahead` never leaves a repo mid-rebase and logs each failure to `~/.local/state/mr-push-ahead/failures.tsv` (the `pushahead` action and `pushahead_one` in `.mrconfig`). Envelope worktree checkout and update lines call `bin/mr-worktree-add` (a target that already holds files, such as an agent's `logs/`, is set aside and moved back; `mr checkout` skips an existing directory, so `mr update` is what repairs one; `tests/mr/worktree-add.py`). Tests: `tests/mr/pushahead.py`, `tests/mr/multiple-directories.py` (`make check-mr-tests`)
*   **Radicle (`rad://` remotes):** `%radicle-layer` in `home/common.scm` (package + `radicle-node` Shepherd service; inactive on orb-guix via `%orb-guix-session`, where `RADICLE_SKIP` also makes the make targets no-ops -- minius does all Radicle work), `setup-radicle` / `check-radicle` in `Makefile` (`bin/install-radicle.sh` installs the tools on non-Guix hosts; LaunchAgent template `system/launchd/com.durantschoon.radicle-node.plist` on mac), the login warning in `.shared.zshrc`; see `docs/MYREPOS.md`
*   **GPG / signed commits:** `docs/GPG.md`, `gnupg/` (tracked gpg.conf, dirmngr.conf, mac gpg-agent template), the `[user] signingkey` and `[commit] gpgsign` in `.gitconfig`, the `setup-gnupg` / `check-gpg` / `check-ssh-with-gpg-for-egress` targets in `Makefile`, and `machines.toml` / `bin/gpg-hub` (`make gpg-hub-create`, `make gpg-spoke-copy`: inventory-backed subkey enrollment). The Linux agent config is the `%gpg-ssh-agent-layer` in `home/common.scm`. `bin/gpg-key-owner` answers which machine in `machines.toml` owns a key ID, and `build-aux/guix-container-gpg` uses it to name the key in the container's cold-cache note (tests: `tests/gpg/key-owner.sh`, run by `make check-gpg-enrollment-tests`). On the Mac, `bin/pinentry-auto` labels each passphrase prompt with the machine that owns the key, reading `machines.toml` itself (tests: `tests/gpg/pinentry-label.sh`, also run by `make check-gpg-enrollment-tests`); `build-aux/guix-container-gpg-bridge.sh` pins the container to the hub's subkey in `~/.config/git/gpg-machine.conf`.

**Agent Instruction:** Note that Guix environments (like Linux or `orb-guix`) construct `.zshrc` dynamically by concatenating configs, while native environments (like Mac without Guix) rely on `make setup-non-guix-links` to symlink `.zshrc.starship` and source `.shared.zshrc` manually. If asked to add a command, alias, or shell feature "everywhere" or "on all platforms," make sure it is added to the shared configs or updated in both the Guix `home/*.scm` files and the native Zsh files so it isn't lost on one platform.

## 5. Emacs Integration
*   **Installer script:** `install_emacs.zsh`
*   **Documentation:** `docs/mac-fzf-emacsclient.md`

## 6. Wayland and Keyboard Remapping (Keyd)
*   **Wayland Configs:** `home/wayland.scm`, `.wayland.zshenv`
*   **Keyd Setup:** `keyd.conf`, `keyd.service`

## 7. Text Expansion (Espanso)
*   **Configs:** `espanso/` directory (contains `match/`, `config/`, `private/`)
*   **macOS keepalive supervisor:** `bin/ensure-proton-and-espanso.sh` (run by `~/Library/LaunchAgents/com.user.proton-espanso-supervisor.plist` via `~/bin` symlink). Detects and restarts Espanso when it predates the current GUI session (`WindowServer`/`loginwindow`/`MenuBarAgent`) or loses its daemon/worker, scopes process checks to the current UID, and warns-but-still-launches `Espanso.app` when `/bin/bash` under `launchd` hits TCC `Operation not permitted` on Proton Drive's `base.yml`. Tests: `tests/espanso/supervisor-smoke.sh` (`make check-espanso-supervisor-tests`; stubs, not part of `make check`).

## 8. Cloud-Backed Directories (Proton Drive)
*   **Scripts:** `bin/cloud-dirs.sh`, `bin/cloud-sync.sh` (Linux only), `bin/cloud-creds.sh`
*   **Make targets:** `setup-cloud-dirs`, `check-cloud-dirs`, `cloud-sync`, `check-cloud-creds`, `cloud-creds-login`, `cloud-creds-strip`
*   **Testing:** `tests/cloud/dirs-smoke.zsh`, `tests/cloud/creds-smoke.zsh` (`make check-cloud-tests`)

## 9. Submodules (`claude`, `espanso/private`, `private`, `remindme/private`)
*   **Publishing a bump:** `bin/submodule-publish` (`make claude-publish`, `make remindme-publish`, `make submodule-publish SUBMODULE=...`); also `submodule-update`, `submodule-pull`, `submodule-push` in `Makefile`
*   **Personal Markdown Reminders (`remindme`):** `bin/remindme`, Zsh completion `_remindme` in `.shared.zshrc`, private sheets in `remindme/private/*.md` (`git@github.com:durantschoon/remindme-private.git`), tests in `tests/remindme/smoke.zsh` (`make check-remindme-tests`)
*   **Testing:** `tests/submodule/publish-smoke.zsh` (`make check-submodule-publish-tests`)

