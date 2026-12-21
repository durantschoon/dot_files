# Register and set up a machine

- **`make setup-machine`** (`bin/register-machine --run`) runs every applicable
  missing `setup-*` / apply step for this host’s OS, flavor, and role in
  bring-up order, saving progress after each step so it can resume after a
  logout, reboot, failure, or hub GPG step.
- **`make register-machine`** (`bin/register-machine`) is the read-only
  checklist: it prints what is done, what is missing, and the next command
  without modifying the machine.

Choose a role before any setup command:

- `native` uses `make setup-non-guix`. There is no Guix store. This is the
  Pop!_OS boot `framepop`, whose partition cannot hold a home profile.
- `foreign` installs Guix on the distro (`guix-install.sh` / `bin/seed-linux`)
  and then runs `make apply-guix-packages`.
- `guix-system` runs `make apply-guix-desktop-gnome` on the Guix System boot (`geeeks`).

The hostname, the Tailscale node, and the `[machines.<name>]` entry are the
same word. `geeeks` and `framepop` are two hosts on one laptop.

## What `make setup-machine` / `make register-machine` cover

In bring-up order (only steps applicable to this host’s OS, flavor, and role):

1. **Disk floor:** free space on `/` against a 20 GiB floor (`bin/check-disk-floor`).
   `make setup-machine` pauses before installing/applying Guix if `/` is below
   20 GiB. Override manually only when you mean to fill the disk:
   `make apply-guix-packages FORCE_APPLY=1`.
2. **Git hooks:** repo-local `core.hooksPath -> githooks` (`make setup-hooks`).
3. **Guix & daemon** (`foreign` role): installs Guix (`sudo bash ./guix-install.sh`)
   and starts `guix-daemon.service` before running `make apply-guix-packages`.
4. **GitHub & Bitbucket SSH:** verifies GitHub access (`make setup-github-ssh`)
   and pins Bitbucket SSH (`make setup-bitbucket-ssh`).
5. **Primary apply & re-login:** runs `make apply-guix-packages` (`foreign`),
   `make apply-guix-desktop-gnome` (`guix-system`), or `make setup-non-guix`
   (`native`). Once Guix Home is applied, if `~/.guix-home/profile/bin` is not
   on `PATH` yet, `make setup-machine` pauses and tells you to log out and back
   in, then re-run `make setup-machine`.
6. **Tailscale & `sshd`:** `make setup-tailscale` and `make setup-sshd-for-ingress`.
7. **Foreign/native Linux system setup:** `sudo make setup-keyd` (desktop Linux
   only; skipped on WSL, OrbStack, Termux, and Guix System), `sudo make setup-locale`,
   and `sudo make setup-timezone`.
8. **Native GnuPG (`Darwin` / Termux):** `make setup-gnupg` (on Guix hosts, Guix
   Home deploys `~/.gnupg`).
9. **Hub registration & GPG:** checks `[machines.<name>]` and `signing_subkey`
   in `machines.toml` plus the local secret key. If `signing_subkey` is already
   present, `make setup-machine` runs `make gpg-spoke-copy`; otherwise it prints
   the hub command (`on minius: make gpg-hub-create MACHINE=<name>`).
10. **Login shell:** ensures the login shell does not point through
    `~/.guix-home`. (The `cd ~/dot_files` prompt hint in `.zshrc.starship`
    detects host type automatically — no per-host edit is needed.)
11. **Post-enrollment:** `make setup-agent-skills`, `make setup-radicle`
    (skipped on `orb-guix`), `make setup-ssh-mesh` (in `make setup-machine`, runs
    with `ALLOW_UNREACHABLE=1` so offline/dual-boot machines don’t fail bring-up,
    and saves `make setup-ssh-mesh HOSTS="..."` for any offline primary hosts so
    `cd ~/dot_files` reminds you later; hosts marked `backup = true` in
    `machines.toml`, like `framepop`, are omitted from offline nags), and cloning
    individual repos with `mr-clone NAME`.

Targets for other OSes/flavors (`setup-orbstack`, `setup-gpg-bridge`,
`setup-espanso-windows`, `setup-container-tailscale`, etc.) and `setup-identity`
(for a different person cloning this repo) are never run automatically.

## Experimental (non-blocking)

Cloud-backed directories (`make check-cloud-dirs` / `make setup-cloud-dirs` /
`make cloud-sync`) are still unfinished and can fail on a new machine, so
`make register-machine` and `make setup-machine` only report them in a separate
**Experimental (non-blocking)** section at the very end (after `Next:`).
Failures there never block `Next:` or any of the core phases above.

## Resuming across sessions

Every run writes a Markdown snapshot to
`~/.local/state/dot_files/register-machine-<host>.md` (override with
`--state-file PATH` or `REGISTER_STATE_FILE`; pass `--no-state` or
`REGISTER_NO_STATE=1` to skip reading/writing it). Subsequent runs of
`make register-machine` or `make setup-machine` automatically resume with the
saved role; pass `--role <role>` to switch roles.

`bin/seed-linux` asks the same role question before it installs Guix.
