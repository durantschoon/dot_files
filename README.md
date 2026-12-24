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
make setup-hooks   # once per clone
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
via `make setup-herdr`).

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
   make setup-ghostty
   make setup-yazi
   ```

   On Linux, `make setup-yazi` (also run by `apply-guix-packages` and
   `setup-non-guix`) installs Yazi's static GitHub release into `~/.local/bin`;
   its preview helpers come from Guix (`%base-packages`).

### 3. Windows (WSL)

See the **Guix (Linux / WSL)** section above.

- **Tip**: Do not rely on `setxkbmap` in WSL; use PowerToys on Windows for key remapping.
- **Tip**: Ensure you define `HOME` correctly if using `sudo make` manually, but `make apply-guix-packages` (via Guix) handles this automatically for the current user.

## Long-running tasks and agents

The task runner (`tmux-*`, `task-*`, `launchd-*`, `docker-*`), the agent
commands (`agent-*`, `claude-*`, `agy-*`, `codex-*`, `grok-*`), the `mr-*`
helpers, `homebase` and the problem-stack scripts are being moved into
**zefr**, a separate private repo (`git@github.com:durantschoon/zefr.git`).
Their documentation lives there: `docs/TASKS.md` (this section, as it was),
`docs/ARCHITECTURE.md` (diagrams of every part), `docs/MYREPOS.md` and the
other `docs/` files. Until the move finishes, dot_files still carries the live
copies of the shell files (`.tasks.zsh`, `.agent-tasks.zsh`); see
[`docs/ZEFR_RESUME.md`](docs/ZEFR_RESUME.md).

## Termux (phone)

Termux setup (phone side):

```sh
pkg install git openssh
git clone https://github.com/durantschoon/dot_files ~/dot_files
~/dot_files/bin/termux-setup   # first run prints how to get zefr (the Termux setup lives in the private zefr repo)
# with an SSH key GitHub accepts:
mr-clone zefr                  # or: git clone git@github.com:durantschoon/zefr.git <your repos dir>/zefr
                               #     ~/dot_files/bin/zefr link <your repos dir>/zefr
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

For reaching the Mac's tmux sessions from the phone (ssh config, connection
reuse, Remote Login), see `docs/TASKS.md` in zefr, "Across machines".
