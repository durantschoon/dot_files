# dot_files

> **New machine? Run one command: `make register-machine`.** It works on any
> system type (mac, foreign-distro Guix, Guix System, WSL) — it checks what the
> host needs and prints the next command to run (`make setup-non-guix`,
> `make apply-guix-packages`, or `make apply-guix-desktop-gnome`). See
> [Register a machine](docs/REGISTER_MACHINE.md).

My dotfiles repository, currently migrating to a declarative [Guix Home](https://guix.gnu.org/manual/devel/en/html_node/Home-Configuration.html) setup. The Makefile automatically detects your system and installs the appropriate packages and configuration.

I use [Zsh](http://www.zsh.org/) with [starship prompt](https://starship.rs/) for a fast, customizable shell experience. The [Makefile](./Makefile) automatically detects your system and installs the appropriate packages and configuration.

### Where to put this repo

**Use `~/dot_files`** (a symlink to another path is fine). The Makefile, `guix home reconfigure`, and `setup-non-guix-links` assume you run commands from that directory so `home/*.scm` `local-file` paths and symlink targets line up. If you clone elsewhere first:

```sh
ln -s /path/to/your/clone "$HOME/dot_files"
cd ~/dot_files
```

Running `make apply-guix-packages`, `make apply-guix-desktop-gnome`, or `make setup-non-guix-links` from another location prints a reminder.

### Two layers: `home/` and `system/`

The split is by *what decides the contents*, not by which command deploys them:

- **`home/`** — user preferences, decided by what one person wants (windowing
  system, fonts, shell, editor) and independent of the hardware underneath. One
  parameterized source, `home/common.scm`, works on Guix System *and* on a
  foreign distro like Pop!_OS; the entry files `base.scm` and `wayland.scm` are
  three lines each and only pick a *session record* (foreign vs GNOME-Wayland).
  Within it, features are organized as *layers* (in the Spacemacs sense —
  espanso, the emacs setup, the gpg ssh-agent…), each bundling its packages,
  services and activation logic, activated per session via declared
  requirements. This is what `make apply-guix-packages` / `make apply-guix-desktop-gnome` deploy.
  Before asking why this isn't just rde: see the next section.
- **`system/`** — host classes, decided by a hardware combination plus the needs
  *any* user has on it (it boots, it reaches a network, it is secure) and
  independent of who is using it. `operating-system` configs named after the host
  class they describe, deployed with `guix system reconfigure`. See
  [`system/README.md`](./system/README.md) for the full distinction, the test for
  which side a given setting belongs on, and the no-secrets invariant these files
  have to hold.

Both layers version their deploys as *generations*, and they are separate
streams — plus two more for your `guix pull` and root's. Rolling back one does
not touch the others, and GRUB only lists the system ones. See
[`GENERATIONS_AND_ROLLBACK.md`](./docs/GENERATIONS_AND_ROLLBACK.md) for which stream
owns what, and the traps (numbers are not dates; deployed is not the same as in
your session).

### Why not rde?

The right question, so it gets answered up front rather than discovered in a
source comment. [rde](https://git.sr.ht/~abcdw/rde)
(Andrew Tropin) is the mature version of exactly what `home/common.scm`
homegrows: *features* like `(feature-emacs)` and `(feature-sway)` that
contribute to Guix Home and Guix System at once, maintained by people who are
not me. I know it exists, and choosing not to use it (yet) was deliberate:

- **These configs are explanations as much as configuration.** Nearly every
  line in this repo carries its *why* — which pinentry and the D-Bus reason,
  why espanso's backend is derived from a compositor fact, why firefox is
  gated on daemon substitutes. Adopting a framework converts decisions this
  repo explains into defaults a framework owns; re-excavating them to
  understand my own machine is the cost I'm not paying while the config is
  still this small.
- **The homegrown part is thin.** The layer system is roughly a hundred lines
  over Guix's own service-extension mechanism — the same substrate rde builds
  on. Maintaining it is maintaining a config, not a framework, and writing it
  taught the extension model that debugging *any* Guix setup (rde included)
  eventually requires.
- **Scale doesn't demand it.** Three sessions (one an EWM trial), one user, ten layers. rde
  earns its weight when you want its feature *library* — whole desktops,
  mail stacks, dozens of curated features — not when you'd use three.

**When to switch** — the triggers are pre-committed here so the future
decision doesn't get re-litigated from scratch: (1) the layer machinery in
`common.scm` starts growing framework-shaped (option parsing, inter-layer
protocols, more mechanism than layers); (2) needs expand toward what rde
already ships rather than what this repo uniquely does. The layer contract —
session facts in, packages + services out — maps cleanly onto rde features,
so the port is bounded, not a rewrite.


`make check` runs both layers' integrity checks:

| Target | Guards |
|---|---|
| `check-session-coupling` | compositor reliance confined to `[session]`-tagged lines — the session records in `home/common.scm` are the only place GNOME (or a successor) may be named |
| `check-system-hosts` | each `system/<class>.scm` vs the `(host-name ...)` inside it |
| `check-keyd-sync` | `keyd.conf` vs the copy inlined in `system/<class>.scm` |
| `check-channels-sync` | the install-time channel pin vs the one the system deploys |
| `check-system-secrets` | no credentials inlined into `system/*.scm` |

It also runs the read-only per-machine probes `check-tailscale`,
`check-orbstack`, `check-protondrive`, `check-espanso-windows`,
`check-home-ownership` and `check-cloud-dirs`; each one that does not apply to
this platform prints a single skip line.

The `system/` duplication these guard is deliberate: a host class config
inlines what it needs so it stays evaluable by root from an installer ISO, and
duplication that can't be removed can at least be made checkable. The *home*
side used to carry a `check-home-sync` for the same reason — `wayland.scm` was
a divergent copy of `base.scm` — until the 2026-08-13 fold made both files
entries into `home/common.scm`, removing the copies instead of checking them.

```sh
make install-hooks   # once per clone
```

points `core.hooksPath` at [`githooks/`](./githooks), so `check-system` and
`check-session-coupling` also run from a pre-commit hook whenever `home/`,
`system/`, `keyd.conf` or the `Makefile` are staged. It checks the staged tree rather than the working tree, so it validates
what you are actually committing. `git commit --no-verify` bypasses it.

### Guix Home Note: Updating Dotfiles

Since this repo is managed using **Guix Home**, files like `.aliases`, `.zshrc`, and `.zshenv` are symlinked into the **Guix Store** (e.g., `/gnu/store/.../aliases`).

**If you edit a dotfile in this directory, the changes will NOT be active until you reconfigure:**

```sh
make apply-guix-packages           # Update base configuration
make apply-guix-desktop-gnome   # Update wayland/espanso configuration
```

The shared tmux and Herdr configs live at [`.tmux.conf`](./.tmux.conf) and
[`herdr/config.toml`](./herdr/config.toml). Guix Home deploys them from
`home/common.scm`; native setups link them into `~/.tmux.conf` and
`~/.config/herdr/config.toml` with `make setup-non-guix-links`, which on macOS also
links `~/Library/Application Support/herdr/config.toml`, the path Herdr
actually reads there. Herdr itself is ensured automatically by `make apply-guix-packages`,
`make apply-guix-desktop-gnome`, `make update`, and `make setup-non-guix` (or manually
via `make install-herdr`).

## Installation

### 1. Install Guix (Linux / WSL)

The recommended way to manage this configuration is with GNU Guix. This works natively on Linux and WSL.

**WSL (Windows) Requirements:**

- Install WSL2 (Ubuntu or Debian recommended): `wsl --install`
- **Important**: You must execute the install script as root.

**Install Guix:**
The recommended installation method is using the official binary installation script:

```sh
# Download and run the official installer (requires root/sudo)
cd /tmp
wget https://codeberg.org/guix/guix/raw/branch/master/etc/guix-install.sh
chmod +x guix-install.sh
sudo ./guix-install.sh
```

*(For more details, see the [official binary installation guide](https://guix.gnu.org/manual/en/html_node/Binary-Installation.html))*

**Apply Configuration:**
Once Guix is installed:

```sh
# 1. Update Guix directories
guix pull

# 2. Apply Home Configuration
make apply-guix-packages
```

Bare `make` also runs `apply-guix-packages`. Use `make setup-non-guix` for the traditional
symlink setup (it also installs Claude Code, uv, agy, grok and herdr if missing, plus
Ghostty and Yazi with its media stack on macOS, then runs `check-cloud-dirs`);
`make all` remains a compatibility alias for `setup-non-guix`.

### 2. MacOS

#### Option A: Guix on macOS through OrbStack

Guix runs in the `orb-guix` Docker container hosted by OrbStack. Its definition
is checked in as `compose.guix.yaml`, with an image pinned by digest.

If this Mac previously used Colima, make the runtime choice durable rather
than relying on whichever tool most recently changed Docker's context:

```sh
make setup-orbstack
make check-orbstack
```

The setup target disables Colima's Homebrew LaunchAgent and Docker Desktop's
privileged helpers, installs the repo-owned OrbStack login agent, starts
OrbStack, and selects Docker's `orbstack` context. It intentionally preserves
`~/.colima`, the old Colima contexts, and Docker Desktop data because they may
contain containers, images, or volumes; those can be deleted separately after
their contents are no longer needed.

Create or reconcile the Guix container, install make/git/zsh/less/curl/openssh/socat/guile/certificates/UTF-8 locales,
and test a real Guix build from the Mac:

```sh
make setup-guix-container
make check-guix-container
source ~/.aliases
orb-guix
```

The shell opens at `/root/dot_files`, which is this Mac checkout. Installed
packages are loaded from the Guix profile. `exit` returns to macOS. After
editing shell aliases, source `~/.aliases` again in existing Mac shells.

The existing external volumes `guix-actions-store` and `guix-actions-var`
hold `/gnu/store` and `/var/guix`; restore them together when migrating. The
`guix-dev-home` volume preserves `/root`, including home configuration and
shell history. Compose refuses to create replacement store volumes silently.
`guix-actions-work` contains separate historical build results.

The container restarts with OrbStack unless explicitly stopped. Its daemon
runs in the foreground, clears a stale socket at startup, and uses
`--disable-chroot` for this container environment. Only one daemon may use
the store/database pair at a time. Seccomp filtering is disabled for this
container because Docker's default filter blocks the `personality` call
needed by Guix builders; it is not a privileged container. The verification
target builds a small derivation so this failure is caught during setup.
It also checks that `make help` emits no diagnostics. Guix's UTF-8 locale
data is installed in the persistent profile and exposed through
`GUIX_LOCPATH`; the base image's locale data alone is insufficient for
Guix-linked programs.

On OrbStack, `make apply-guix-packages` passes `--no-grafts` automatically. The container's
Guix daemon runs with `--disable-chroot`, and graft rewriting can otherwise
leave read-only, registered outputs after an interrupted build. Native Guix
System sessions continue to use Guix's normal graft behavior.

`make setup-guix-container` prepares the CLI environment. Applying the full
Guix Home configuration is a separate step inside the container (`make apply-guix-packages`)
and requires access to the private Claude submodule.

The container does not mount the host's `~/.ssh` and does not inherit host
private keys. To create a dedicated key stored in the persistent `guix-dev-home`
volume, run:

```sh
make setup-guix-github-key
```

Add the printed public key under GitHub Settings → SSH keys, then test it from
the container with `docker --context orbstack exec orb-guix ssh -T git@github.com`.
The key is named `github_orbstack_guix`, is used only for `github.com`, and is
never written to this repository. On WSL, omit `--context orbstack` from the
test command (or use the context selected by `GUIX_DOCKER_CONTEXT`).

Bitbucket works the same way with its own key, `bitbucket_orbstack_guix`:
`make setup-guix-bitbucket-key` from the Mac, or
`build-aux/setup-guix-github-key.sh bitbucket` from inside the container. Add
the printed key under Bitbucket Personal settings → SSH keys and test with
`ssh -T git@ssh.bitbucket.org`.
See [the Bitbucket SSH migration](docs/BITBUCKET_SSH.md) for all machines,
existing clones, CI and network rules.

Commit signing inside the container goes through the Mac's gpg-agent instead
of a copied secret key: `make setup-gpg-bridge` (mac only; needs
`brew install socat`) installs a loopback socat LaunchAgent and imports only
the public key and its ownertrust into `orb-guix`; `make check-gpg-bridge`
verifies it. See [`docs/GPG.md`](./docs/GPG.md).

The same Compose setup works under WSL with Docker Desktop's WSL integration
or a Docker Engine in WSL. `make setup-guix-container` selects Docker's
`default` context on WSL; on macOS it selects OrbStack's `orbstack` context.
In either environment, the `orb-guix` alias enters the container of the same name.
Run `ssh-keyscan github.com >> /root/.ssh/known_hosts` inside the container
after verifying GitHub's published host fingerprint if `known_hosts` is absent.

#### Option B: Native Setup (Without Guix)

Not the owner of this repo, or setting up a second account on a Mac that
already has it? Start with [docs/NEW_PERSON.md](docs/NEW_PERSON.md): it puts
your own name, keys and accounts in place of the owner's, needs none of the
private submodules, and covers a Homebrew that another account owns.

If you want to use these dotfiles natively on macOS without Guix:

1. Install basic dependencies:

   ```sh
   # Install Homebrew if needed: https://brew.sh
   brew install git starship
   ```

2. Clone and link:

   ```sh
   git clone https://github.com/durantschoon/dot_files.git ~/dot_files
   cd ~/dot_files
   make setup-non-guix
   ```

   On macOS, this also installs the Cascadia Code Nerd Font cask, Ghostty cask,
   Yazi along with its media-handling stack (`ffmpeg`, `sevenzip`, `jq`, `poppler`,
   `fd`, `ripgrep`, `fzf`, `zoxide`, `imagemagick`), Claude Code, uv, agy, and
   herdr via Homebrew, and grok (xAI's Grok Build CLI) with `bin/install-grok.sh`. Ghostty and Yazi can also be installed individually with:

   ```sh
   make install-ghostty
   make install-yazi
   ```

### 3. Windows (WSL)

See the **Guix (Linux / WSL)** section above.

- **Tip**: Do not rely on `setxkbmap` in WSL; use PowerToys on Windows for key remapping.
- **Tip**: Ensure you define `HOME` correctly if using `sudo make` manually, but `make apply-guix-packages` (via Guix) handles this automatically for the current user.

## Long-running local jobs (tmux / launchd / Docker)

[`.jobs.zsh`](./.jobs.zsh) (sourced from `.aliases`) gives one convention for
work that outlives a terminal, on three runners with the same verbs:

| runner    | lifetime                        | reach for it when                     |
|-----------|---------------------------------|---------------------------------------|
| `tmux-*`  | an interactive session          | you want to watch or poke at it       |
| `launchd-*` | survives logout, macOS restarts it | it should just keep running        |
| `docker-*` | isolated env, restart policies | it needs a pinned environment         |

A job is a **task** inside the current git repo. The task name decides every
name and path, identically on each runner, so `job-promote <task>` can move a
task between runners without renaming anything:

| thing          | value                                                      |
|----------------|------------------------------------------------------------|
| repo slug      | basename of the git toplevel, lowercased, `[^a-z0-9]` → `-` |
| task           | `[A-Za-z0-9_-]+`, default `main`                            |
| tmux session / Docker container | `<repo>-<task>` (bare `<repo>` for `main`) |
| launchd label  | `local.job.<repo>.<task>` → `~/Library/LaunchAgents/<label>.plist` |
| logs           | `./logs/<task>.<YYYYmmdd-HHMMSS>.log` + `<task>.latest.log` symlink |

Every runner wraps the command in [`bin/job-tee`](./bin/job-tee), a POSIX
script that tees stdout+stderr into that log with a start header and exit
footer (Docker bind-mounts the same file), so logs are byte-for-byte the same
format wherever the task ran. `job-init` creates `logs/` and appends `logs/`
to the repo's `.gitignore` only if git does not already ignore it; every
`*-run` calls it.

Verbs, with `<r>` one of `tmux`, `launchd`, `docker`:

```sh
<r>-run TASK [--restart no|on-failure|always] [--image IMG] [--] CMD...
<r>-ls                 # this repo's jobs on that runner
<r>-status [TASK]      # running? since when? last exit?
<r>-logs [TASK] [-n N] # tail the latest log (same file for every runner)
<r>-stop [TASK]        # stop, keep the definition
<r>-start [TASK]       # launchd / docker: start a stopped definition again
<r>-rm [TASK|--all]    # stop and remove the definition
job-ls / job-status [TASK]   # all runners at once
```

`--restart` maps to launchd `KeepAlive` (`on-failure` → `SuccessfulExit=false`)
and to Docker restart policies (`always` → `unless-stopped` so `docker-stop`
sticks). tmux accepts it for symmetry and ignores it.

**Each launchd agent shows its own name in Login Items.** macOS lists a
LaunchAgent under the file name of its program, so every agent that runs
`bin/job-tee` used to appear in Settings → General → Login Items as one of
several identical `job-tee` rows, with no way to tell which was which.
`launchd-run` therefore gives each agent a name of its own:
`~/Library/Application Support/local.job/<label>/<repo>-<task>`, a symlink to
the one real `job-tee`, used as the plist's `ProgramArguments[0]`. Measured in
stage 15 against `/private/var/db/com.apple.backgroundtaskmanagement`: the
store records an item's name from the program path *as written in the plist*
and does not resolve the symlink, so the row reads `myproj-sync`. `launchd-rm`
removes the directory with the plist. Note that macOS keeps a Background Items
entry after the agent is gone; clearing dead rows is a Settings-pane job.

`tmux-ls`, `tmux-pick` and `tmux-dash` size their repo and session columns from
the rows they are about to show, rather than from fixed widths, and `--all`
(the dashboard) puts the **task** in the session column instead of repeating
the repo slug that is already in the column beside it. A 21-character slug like
`guix-platform-install` used to push every column after it out of line and
spend 43 of 83 columns saying its name twice; the same six rows now fit in 70
columns and line up. Values are never truncated to fit — an over-long name
makes its row longer, because a session name you cannot paste into `tmux-go` is
not worth having.

Agent sessions are identified in the dashboard. `claude-run`, `agy-run`, and
`codex-run` record their engine as tmux session metadata at launch, so a
`tmux-dash` row shows `stage-24 [codex]`; plain tmux sessions have no bracketed
engine. The marker survives detaching, reboot recovery, and dashboard refresh.

Examples:

```sh
cd ~/Repos/myproj
tmux-go                              # attach to session "myproj" (created if needed; tmux-take is the same verb)
tmux-run build -- make -j8 all       # session "myproj-build", window "build", logs/build.*.log
tmux-logs build                      # tail -f logs/build.latest.log
tmux-stop build                      # close the window; tmux-rm build kills the session

launchd-run sync --restart always -- ./scripts/sync.sh
launchd-status sync                  # local.job.myproj.sync -> running (pid ...)
launchd-stop sync; launchd-start sync
launchd-rm sync                      # unload + delete the plist

docker-run train --image pytorch/pytorch -- python train.py   # repo at /work
docker-status train; docker-logs train
docker-stop train; docker-start train
docker-clean                         # drop this repo's exited job containers
docker-rm --all                      # stop + remove every job container of this repo

job-ls                               # everything this repo has, on all three
job-logs build -l                    # every log file for a task, newest first
```

Knobs: `JOB_DOCKER_IMAGE` (default image), `JOB_DOCKER_ARGS` (zsh array of
extra `docker run` flags, e.g. `-e FOO=1`), `JOB_LAUNCHD_PREFIX` (default
`local.job`), `JOB_LAUNCHD_SLUG` (pins the repo component of a launchd label
so the label is stable across runs — the smoke suites use it so macOS sees one
Background Item per suite instead of one per run; nothing else should need
it), `JOB_PICK_POLL` (seconds between `tmux-pick` / `tmux-dash`
auto-refreshes, default `120`, `0` disables the timer; `--poll SECONDS`
overrides it for one call), and `JOB_CONTAINER_CLI` — the container CLI the `docker-*` verbs
drive. It is **resolved on first use, by which engine actually answers
`info`**, not by which binary happens to be on `PATH`: sourcing `.jobs.zsh`
runs neither engine, and the first `docker-*` verb of a shell tries `docker`
then `podman` and caches the first one whose `info` succeeds. A CLI that is
installed but whose daemon is down therefore loses to one that works, and if
neither answers, the verb fails naming each candidate and why (absent, or
engine unreachable) — without caching, so starting the engine and re-running
works in the same shell. Setting `JOB_CONTAINER_CLI` yourself skips the probe
entirely and is used as-is; on a machine that has **both** engines, pin it in
that machine's zshenv (`.linux.zshenv` / `.mac.zshenv`) rather than paying a
probe and letting preference order decide. The verb names do not change with
it: `docker-run` means "the container runner", and keeping the names fixed is
what lets a task move between runners without renaming its logs.

The built-in default image follows the engine: `debian:stable-slim` under
Docker, and the fully qualified `docker.io/library/debian:stable-slim` under
Podman, whose short-name resolution would otherwise prompt for a registry —
fatal in a detached `run -d` with no TTY. An image you name yourself, via
`--image` or `JOB_DOCKER_IMAGE`, is never rewritten.

Podman caveat: rootless Podman has no daemon, so `--restart` only applies while
a `podman` process is supervising the container and does **not** survive a
reboot. Enable `podman-restart.service` or write a Quadlet unit if you need a
job back after a restart.

### Notes and recaps

A picker row used to say a session's name and its age and nothing else, so
seven live sessions were reconstructed by attaching to each of them in turn.
Two files per task now say what a session is *doing*, and they live beside that
task's logs, in the checkout on the host that runs it:

| file | who writes it |
|------|----------------|
| `logs/<task>.notes.md` | **you**, in `$EDITOR`. Nothing else ever writes it. |
| `logs/<task>.recap.md` | `job-recap` and the recap skills. Replaced, never appended. |

```sh
job-recap [TASK] [--writer NAME]   # replace logs/<task>.recap.md with stdin; prints the path
job-note [TASK]                    # open logs/<task>.notes.md in $VISUAL/$EDITOR (else emacsclient -t, else mg)
job-note-context [TASK]            # the generated block: state, stage, latest recap, notes
herdr-notes-sync [-q]              # push each Herdr workspace's notes headline into its sidebar row
```

**In Herdr**, the same headline shows under the workspace. `herdr-notes-sync`
maps every workspace to a repo through its panes' cwd (`herdr api snapshot`),
takes the first `#` heading or `> ` status line of the most recently written
`logs/*.notes.md` that has one, and stores it as the workspace token `note`; the `[ui.sidebar.spaces]`
rows in [`herdr/config.toml`](./herdr/config.toml) render `$note` as a dim
third row. `job-note` runs the sync in the background after your editor exits.
Tokens live in the Herdr server, so run it once by hand after
`herdr server stop`.

`TASK` defaults to **`$JOB_TASK`**, then `main`. Every tmux session `tmux-new`,
`tmux-go`, `tmux-run` and `claude-run` create — local or remote — now carries
`JOB_TASK` and `JOB_REPO` in its environment (`tmux new-session -e`, tmux ≥ 3.2;
an older tmux gets no variables and one line saying so, rather than no session),
so a `/recap` skill running *inside* a session does not have to be told which
task it is.

The **recap format** is a contract, so a picker on one machine can read a recap
a skill wrote on another: first line `# recap <ISO-8601 local time> <writer>`
(writer = `claude`, `gemini`, or free text), then the body. `job-recap` writes
through a temp file and a rename, because the reader is a preview that can fire
at any moment. The Gemini `/recap` skill persists its output this way; the
Claude-side skill lives in the `claude` submodule and is a separate step.

`job-note-context` prints, in order and omitting whatever is empty: the repo,
task and root, the live `job-status` lines and the session's last activity; the
**stage context**; the **recap**, its header rewritten as `recap · 4m ago ·
gemini`; and finally your notes file, verbatim. Stage context is the repo's own
`.jobs/note-context` — an executable given `TASK` as `$1`, which is how a repo
whose unit of work is not a numbered stage says what a task is about — and,
failing that, for a `stage-NN` task, the title and first `## Motivation`
paragraph of `docs/stages/stage-NN-PROMPT.md` plus whether its report exists.

For an overall agent census, use `mr-agents`: live and registered agents,
grouped by repo, with independent task headlines. `mr-agents --refresh`
creates an editable Org table in `~/.local/state/agent-jobs/agents.org`.
Edit `desired_state` to `PAUSED` to prevent `agent-relaunch` recovery; periodic
homebase refreshes preserve that flag and your `notes` column. See
[the activity-table workflow](docs/MYREPOS.md#mr-agents-agents-and-their-tasks-with-an-editable-org-table).

To leave an agent running overnight, opt it in from its checkout:
`claude-unattended NAME` (also `agy-`, `codex-`, or `agent-unattended ENGINE
NAME`; `--hours N`, default 12; `--off` to stop). Every 10 minutes the homebase
tick then runs `bin/agent-watchdog` for the opted-in agents only: a missing
session is relaunched, and an agent whose turn halted on a quota or API error
and has sat idle at an empty prompt gets `continue` typed at it, each within a
budget. A `PAUSED` agent, one at a question or permission dialog, and one that
quit cleanly are never touched. `agent-unattended` with no arguments shows who
is opted in and what the watchdog last decided.

In `tmux-pick` / `tmux-dash`:

- **`?`** toggles a preview pane showing that block for the highlighted row —
  hidden below 100 columns, shown at or above it. (`?` rather than `ctrl-/`,
  which only reaches the application on terminals that send `0x1f`; nothing is
  lost, because session names here are `[A-Za-z0-9_-]` by construction.)
- **`ctrl-e`** opens that row's notes in `$EDITOR` and reloads the list.
- In the numbered menu, **`n N`** prints the block and **`e N`** edits.

Rows carry a hidden third field, the session's `#{session_path}`, so a preview
knows *which checkout* a row is about. Remote rows are answered on their own
host, through the same ssh path the picker already uses, by a fresh `zsh`
sourcing that machine's `~/dot_files/.jobs.zsh`.

**The `> ` status convention.** The first non-empty notes line beginning `> `
or `#` (a status line and a heading are the same thing written two ways) is
that session's one-line status and appears in the row itself, after two
spaces, **with a `> ` marker on it**; with no such line, the recap's
`Current Subtask` value is used, *without* a marker. That difference is the
point of having both sources: a leading `> ` in a row means "I wrote this",
and its absence means "the recap said this", so a dashboard can be read at a
glance rather than decoded. A new notes file is created with a two-line hint
and an *empty* `> ` line, so it claims nothing until you write something. When
a row would exceed the 80-column budget the status is the first thing to go —
truncated with `…`, marker counted in, and never the session name, which is
the thing you paste into `tmux-go`.

```sh
job-note stage-24                     # write "> waiting on review" at the top
tmux-dash                             # the row now ends in "  > waiting on review"
                                      # (a recap-derived one would read "  running tests")
job-recap --writer gemini < recap.md  # from inside the session; $JOB_TASK names it
```

`make check-jobs-tests` runs the `bin/job-tee` test
[`tests/jobs/tee-smoke.zsh`](./tests/jobs/tee-smoke.zsh) (it needs none of the
below), then the end-to-end test in
[`tests/jobs/smoke.zsh`](./tests/jobs/smoke.zsh). It is deliberately not part
of `make check`: it starts two tmux servers, a container and a launchd agent
(all inside a scratch `$TMPDIR` its exit trap removes), while everything in
`make check` only reads files.

**Every tmux call any test makes goes through
[`tests/jobs/private-tmux`](./tests/jobs/private-tmux).** A Unix socket path is
capped at 104 bytes; when `TMUX_TMPDIR` makes tmux's socket longer than that,
tmux does not fail — it falls back to the **default** server, the one holding
your live sessions. In stage 14 a measurement harness did exactly that and its
`kill-server` destroyed seven live Claude Code sessions. `private-tmux`
computes the socket path tmux will bind, refuses with exit `78` if it is over
100 bytes, and only then `exec`s tmux; it rejects `-S` outright, and its one
way to reach the default server is `--default-ls`, a read. Each suite prints
its socket lengths at start-up and ends by checking that the default server
lists exactly the sessions it listed before — a check the suites exercise
against a deliberate mismatch (`./tests/jobs/smoke.zsh --guard-self-test`), so
that its `ok` means something.

### Promoting a task

Every successful local `tmux-run`, `launchd-run` and `docker-run` appends a
block to a per-task record, `./logs/<task>.job`:

- append-only `key=value` lines, one block per start, the **latest** value of
  a key winning; a block is opened by its `at=` line.
- keys: `at` (ISO-8601 local time), `runner`, `root`, `cmd`, plus `image` and
  `restart` for Docker, `restart` for launchd, and free-text `note` lines.
- `cmd` is the argv as zsh-quoted words on one line, so `sh -c 'echo "a b"'`
  reads back as two words — unlike job-tee's `== cmd` header, which prints
  `"$*"` and loses the quoting. `job-record [TASK]` prints the latest value of
  every key and the block count.

```sh
job-promote TASK [--to tmux|launchd|docker] [--image IMG] [--restart POLICY] [--now]
```

**A promotion is a restart, not a migration.** A live process cannot be moved
into a container, so `job-promote` stops the task where it is and starts the
*same recorded command* under the target runner, with the same task name and
the same `logs/`; anything the old copy had in flight is lost. It therefore
refuses a source that is still running unless you pass `--now`, and refuses
outright when the task is on two runners at once, is already on the target, or
lives in tmux on another host (promote where the task's logs are). `--image`
and `--restart` beat the record's values, which beat the defaults.

```sh
tmux-run train -- python train.py        # started in tmux, records the argv
job-promote train --image pytorch/pytorch --restart always --now
# stops the tmux window, then: docker-run train --image pytorch/pytorch \
#   --restart always -- python train.py   (same name, same logs/train.*.log)
```

### A Claude Code session as a job (`claude-run`)

[`.agent-jobs.zsh`](./.agent-jobs.zsh) adds the `claude-*`, `agy-*`, and
`codex-*` verb families on top of the
tmux and launchd runners for the case "an interactive Claude session that
outlives this terminal, that I can attach to from the phone, and that comes
back after a reboot":

```sh
cd ~/Repos/myproj
claude-run stage-24 "Read docs/HANDOFF.md, then run stage 24 unattended."
claude-status stage-24          # tmux-status + launchd-status
claude-status                   # every loaded claude-run agent, up or MISSING, and where
tmux-go stage-24                # attach, from here or from the phone
claude-run stage-24             # re-attach; or recreate after a reboot if the agent missed it
claude-relaunch                 # after a tmux server dies: bring back every missing session
claude-run TBD-sonnet+          # no word for it yet: TBD-sonnet, then TBD-sonnet2, ...
job-rename TBD-sonnet icons     # give it its word later; the id (job-ids) stays
job-ids                         # ID NAME REPO WORKTREE ENGINE MODEL for every job
claude-rm stage-24              # tmux-rm + launchd-rm; the transcript stays

codex-run review "Review this repository"
codex-status                    # Codex jobs only
codex-relaunch --all            # recover missing Codex sessions
codex-rm review
```

`claude-relaunch [--all|TASK]` is the verb for "the tmux server went away and
my Claude sessions went with it" — previously a `launchctl kickstart
gui/$UID/local.job.<repo>.<task>` typed once per checkout. It kickstarts every
loaded claude-run agent whose session is missing, leaves the ones that are up
alone, and says which is which.

**At most one per checkout, and none where a session is already live.**
`claude --continue` resumes the most recent conversation whose cwd is the repo
root, so a checkout has room for exactly one resumed Claude. Two *missing*
agents in one checkout: the one whose record (`logs/<task>.job`) was started
most recently wins, falling back to the newer plist, and the other is printed
with the reason. One live and one missing: **nothing is kicked** — the live
agent holds the checkout, and relaunching its neighbour would open the
conversation that session is already showing a second time, beside it. The
skipped agent is reported as `SKIPPED <label> … <live label> already holds this
checkout`. Naming a task explicitly is not a way around the rule: liveness is
surveyed across every loaded agent before the `TASK` filter is applied. (This
is the ordinary state after a server dies and one session is restored by hand —
`lim` and `ros2-classroom` each carry two agents on one checkout.) Only agents that actually recreate a tmux session are ever
kicked — a plain `launchd-run` job has no session, and restarting somebody's
build is not what this verb is for. A session that comes back and dies again
(`--continue` with no conversation to continue, for instance) is reported as
"did NOT come back", with the log to read.

`claude-run` starts `claude --permission-mode $AGENT_JOB_MODE PROMPT` (falling
back to `$CLAUDE_JOB_MODE`, default `auto`) in tmux
session `myproj-stage-24` at the repo root, then loads
`local.job.myproj.stage-24` — a RunAtLoad agent that at every login recreates
that session with `claude … --continue` unless it already exists — and
attaches. It never starts a second Claude in the same checkout: a `claude-run`
for a running task refuses a new prompt and just attaches.

What survives the reboot is the transcript, not tmux. `--continue` resumes the
most recent conversation whose cwd is the repo root, so keep one Claude job
per checkout. The agent runs only after login, so the Mac must log you in on
its own (System Settings → Users & Groups → "Automatically log in as"; FileVault
must be off for that). After the Mac comes back, `tmux-go` and type `continue`.

The vocabulary is skill-agnostic on purpose: `TASK` is whatever the repo's own
workflow calls a unit of work (a numbered stage under one person's stage skill,
something else under someone else's) and `PROMPT` is what starts it. A repo's
`AGENTS.md` is the place to record which words it uses.

The shared implementation is `agent-run ENGINE TASK [PROMPT ...]`; the named
wrappers supply the engine. Codex starts with `codex PROMPT` and recovers with
`codex resume --last`; AGY starts with `agy -i PROMPT` and recovers with
`agy --continue`. (Definitions registered before 2026-12-04 stored `agy continue`,
which agy rejects: `agent-repair` lists them and `agent-repair --apply` rewrites
them in place. It also brings a definition from before the exit notes up to
date, so its next session records a quit or a failure like a new agent's.) A `grok` engine (xAI's Grok Build CLI, `grok --continue` /
`grok --resume ID`) is also accepted through the generic `agent-*` verbs. Set `CODEX_JOB_BIN`, `AGY_JOB_BIN`, `GROK_JOB_BIN`, or
`AGENT_JOB_BIN` (Claude; `CLAUDE_JOB_BIN` still works) to choose an executable.

`make check-jobs-tests` runs `tests/jobs/claude-smoke.zsh` after the runner smoke
test: a scratch `$HOME`, a private tmux server reached only through
`tests/jobs/private-tmux`, a fake `claude` that records its argv, and real
launchd agents under the fixed labels `local.job.claudesmoke.*` that the exit
trap removes.

### Across machines (phone → Mac)

tmux sessions form **one namespace** across machines. The name comes from the
repo directory, so the same checkout on a phone and on the Mac agree on it, and
that name identifies one session wherever it runs: `tmux-go claude` attaches to
`myproj-claude` on whichever host already has it instead of creating a twin.

`JOB_HOSTS` is the list of ssh host names to look on (local is always checked
first); `JOB_HOST` is where a *new* session goes when `--on HOST` is not given
(default `local`). A host that is this machine, or that `tailscale status`
reports offline, is skipped — so one `JOB_HOSTS` can be checked in and used
from every device. Without the `tailscale` CLI nothing can tell which hosts are
asleep, so filtering is off and every unreachable host costs the ssh connect
timeout; you get one warning per shell saying so, rather than silence and a
slow prompt. Only `tmux-*` is host-aware: `launchd-*` and `docker-*` act on
this machine, and `job-ls` labels those two `(this machine)`.

Two things fail loudly rather than guessing:

- **The repo must be at the same path relative to `$HOME` on both ends.** Before
  creating anything, `tmux-new` and `tmux-run` check that `$HOME/<that path>`
  exists on the target host and stop with the expected path if it does not.
  (tmux does not error on a missing `-c` directory — it just starts the pane in
  `$HOME` — so without the check a session silently appears in the wrong place.)
  A repo root that is not under `$HOME` at all has no such relative path, and is
  refused for the same reason.
- **`--on HOST` is never overridden.** If the session already lives on another
  host, `tmux-new`, `tmux-go` and `tmux-run` stop and name both hosts. Drop
  `--on` to follow the session wherever it is — that is the default.

```sh
export JOB_HOSTS=(mac)               # in ~/.zshrc on the phone
tmux-ls                              # this repo's sessions, here and on mac
tmux-new claude --on mac             # create it over there
tmux-go claude                       # attach to it wherever it lives (takes it over: other screens are detached)
tmux-peek claude                     # look without disturbing: read-only if another screen has it, normal attach if not
tmux-run build --on mac -- make all  # run over there, log in mac's ./logs/
tmux-pick                            # pick one of this repo's sessions (fzf, else a menu); polite attach
tmux-dash                            # pick from every session on every host (any directory); polite attach
                                     # in both: ? shows the row's notes and recap, ctrl-e edits them
                                     # (see "Notes and recaps" above)
tmux-dash --poll 30                  # ... refreshing itself every 30s instead of the default 120
tmux-stop claude; tmux-rm --all      # act on the host that holds it
```

**The picker's list is live.** While `tmux-pick` or `tmux-dash` is open, `ctrl-r`
(fzf) or `r` (the numbered menu) rebuilds the list in place, and it also rebuilds
itself every `JOB_PICK_POLL` seconds — 120 by default, `0` to switch the timer
off, `--poll SECONDS` for one call — so a dashboard left open on a phone stops
showing the world as it was when it was opened. A refresh shows exactly what a
fresh invocation would: fzf reruns the same list producer in a throwaway `zsh -f`
that re-sources `.jobs.zsh` (`JOB_HOSTS` is an array and cannot be exported, so
it travels as the scalar `JOB_HOSTS_EXPORT` for the duration of the call), the
header carries an `updated HH:MM:SS` stamp, and `--track --id-nth 1` keeps the
cursor on the same session rather than on the same row number. The timer needs
fzf ≥ 0.73 (`every(N)`); on anything older `ctrl-r` still works and the header
says the timer is off.

**Polite attach.** The pickers and `tmux-peek` attach read-only (`tmux attach -r`)
when another client already holds the session, and say so; that client keeps
the session and no phone keystroke reaches the job. A detached session is
attached normally. `tmux-go` is the explicit take-over (`attach -d`); `tmux-take`
is the same function under a name that says so — a mnemonic, and it still
creates a missing session and attaches a detached one exactly like `tmux-go`. Two
clients on one session resize the window to whichever acted last
(`window-size latest`), read-only ones included.

From the phone the whole round trip is: `tmux-dash`, pick the row (the label
says attached or detached), read.

Termux setup (phone side):

```sh
pkg install git openssh
git clone https://github.com/durantschoon/dot_files ~/dot_files
~/dot_files/bin/termux-setup   # first run prints how to get zefr (the Termux setup lives in the private zefr repo)
# with an SSH key GitHub accepts:
mr-clone zefr                  # or: mr-clone --no-register git@github.com:durantschoon/zefr.git ~/Repos/ds/zefr
                               #     ~/dot_files/bin/zefr link ~/Repos/ds/zefr
~/dot_files/bin/termux-setup   # installs packages (including python3), Tailscale CLI, Cascadia Mono NF font, extra-keys, and links dotfiles
tailscale-cli up               # authenticate Tailscale in Termux (starts tailscaled if needed)
mkdir -p ~/Repos && git clone <your repo> ~/Repos/myproj   # same path under $HOME as on the Mac
```

> **Note on Android keyboard & extra-keys layout:**
> - The preferred soft keyboard on Android is [Unexpected Keyboard](https://github.com/Julow/Unexpected-Keyboard) (available on F-Droid / Google Play), which provides fast gesture access to punctuation, symbols, and modifiers directly from the keyboard surface.
> - Because Unexpected Keyboard provides convenient minus/hyphen input, `-` is omitted from the extra-keys toolbar in `termux.properties` (leaving an empty space under `/`).
> - The toolbar places `ESC` and `TAB` in the first column, `CTRL` and `ALT` in the third, and spatially arranges native arrow keys (`UP`, `DOWN`, `LEFT`, `RIGHT`) together with paging and tmux macros.


#### GitHub Authentication on Termux (First-Time Setup)

When setting up Termux on a new phone, Git needs your identity and credentials:

##### 1. Set your Git username and email
Run these commands once on the phone:
```sh
git config --global user.name "Durant Schoon"
git config --global user.email "durant.schoon@gmail.com"
```

##### 2. Which password does Git want over HTTPS?
When Git prompts:
```text
Username for 'https://github.com': durantschoon
Password for 'https://durantschoon@github.com':
```
* **Username:** Enter `durantschoon`.
* **Password:** **Do NOT enter your GitHub web account login password.** GitHub removed account password authentication for Git operations in August 2021; it will fail with `remote: Support for password authentication was removed`.
* **You must enter a Personal Access Token (PAT):**
  1. Open GitHub in a browser: **Settings → Developer Settings → Personal Access Tokens → Tokens (classic)**.
  2. Click **Generate new token (classic)**.
  3. Note: Name it after this specific device (e.g. `phone-termux` or `pixel-termux`).
  4. Scopes: Check **`repo`** (Full control of private repositories).
  5. Click **Generate token**, copy the `ghp_...` string, and paste it into Termux's Password prompt (note: Termux will not echo characters while pasting).

##### 3. Do I need a separate token per machine/phone?
* **Yes, always generate a separate token (or SSH key) per device.**
* **Why:** Device isolation. If you lose your phone, upgrade, or wipe it, you can revoke just the `phone-termux` token in GitHub Settings with one click, without locking out your Mac, desktop, or cloud instances.

##### 4. Avoid retyping the token on every push
Tell Git on Termux to cache or store your credentials:
```sh
# Cache in memory for 1 month (2592000 seconds)
git config --global credential.helper 'cache --timeout=2592000'

# Or store on disk in ~/.git-credentials:
# git config --global credential.helper store
```

##### 5. Even better: SSH Key (avoid tokens entirely)
SSH keys are usually much easier on a phone than dealing with long tokens:
```sh
# 1. Generate an Ed25519 key on the phone:
ssh-keygen -t ed25519 -C "phone-termux"

# 2. Print and copy the public key:
cat ~/.ssh/id_ed25519.pub

# 3. Add it to GitHub: Settings → SSH and GPG keys → New SSH key

# 4. Switch dot_files remote to SSH:
git remote set-url origin git@github.com:durantschoon/dot_files.git
```

##### 6. Alternative: GitHub CLI (`gh auth login`)
You can authenticate via the phone browser using a short code:
```sh
pkg install gh
gh auth login
# Choose: GitHub.com → SSH or HTTPS → Login with a web browser
# Copy the one-time code and confirm in your phone's browser
```

`~/.ssh/config` on the phone:

```ssh-config
Host mac
    HostName mac.tailnet-name.ts.net
    User durant
```

Connection reuse is built into `.jobs.zsh` — no `Control*` lines needed. Every
ssh it runs, the interactive attach included, passes
`ControlMaster=auto`, `ControlPath ~/.ssh/job-cm-%C` and `ControlPersist=10m`,
so `tmux-ls` followed by `tmux-go` costs one TCP+auth handshake instead of two
or three. `%C` is a hash rather than `%r@%h:%p` on purpose: a Unix socket path
is capped at 104 bytes and Termux's `$HOME` already spends 32 of them. The
options are computed when the file is sourced and omitted entirely when
`~/.ssh` does not exist, since ssh will not create `ControlPath`'s directory.

On the Mac: System Settings → General → Sharing → **Remote Login** on.
