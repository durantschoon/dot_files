# Register a machine

`make register-machine` prints a bring-up checklist for the host you are
sitting at, computes the next command in bring-up order, and saves progress to
`~/.local/state/dot_files/register-machine-<host>.md` so later runs resume with
the same role without re-prompting.
It does not install Guix, enroll a key, or clone repositories.

Choose a role before any setup command:

- `native` uses `make setup-non-guix`. There is no Guix store. This is the
  Pop!_OS boot `framepop`, whose partition cannot hold a home profile.
- `foreign` installs Guix on the distro (`bash bin/seed-linux` or
  `sudo bash ./guix-install.sh`) and then runs `make apply-guix-packages`.
- `guix-system` runs `make apply-guix-desktop-gnome` on the Guix System boot (`geeeks`).

The hostname, the Tailscale node, and the `[machines.<name>]` entry are the
same word. `geeeks` and `framepop` are two hosts on one laptop.

## What `make register-machine` checks

In bring-up order:

1. **Disk floor:** free space on `/` against a 20 GiB floor.
   `make apply-guix-packages`, `make apply-guix-desktop-gnome`, and
   `make apply-guix-desktop` refuse below that floor (`bin/check-disk-floor`).
   Override only when you mean to fill the disk: `make apply-guix-packages FORCE_APPLY=1`.
2. **Guix & daemon** (`foreign` role): verifies `guix` is installed and
   `guix-daemon.service` is active before suggesting `make apply-guix-packages`.
3. **GitHub SSH, Tailscale, and `sshd`:** verifies `git ls-remote`, Tailscale
   hostname match, and port 22.
4. **Primary apply & re-login:** verifies `~/.guix-home/profile` (and that
   `~/.guix-home/profile/bin` is on `PATH`, reminding you to log out and back
   in if not), or `~/bin -> ~/dot_files/bin` for `native`.
5. **Foreign/native Linux system setup:** checks `/etc/keyd/default.conf`
   (`sudo make setup-keyd`, skipped on WSL/OrbStack), `en_US.UTF-8` locale
   (`sudo make setup-locale`), and `/etc/localtime` (`sudo make setup-timezone`).
6. **Hub registration & GPG:** checks `[machines.<name>]` and `signing_subkey`
   in `machines.toml` plus the local secret key. On the hub (`minius`), add the
   machine to `machines.toml` before `make gpg-hub-create MACHINE=<name>` and
   push; on the new machine, run `git pull && make gpg-spoke-copy` from a terminal.
7. **Apply hint & login shell:** checks `.zshrc.starship` and ensures the login
   shell does not point through `~/.guix-home` (if `~/.guix-home` exists and the
   login shell points through it, run `chsh -s /bin/bash` and log in again
   before removing that symlink).
8. **Post-enrollment:** optional `make install-agent-skills`, `make setup-ssh-mesh`
   (preview with `DRY=1`), and cloning individual repos with `mr-clone NAME`.

## Experimental (non-blocking)

Cloud-backed directories (`make check-cloud-dirs` / `make setup-cloud-dirs` /
`make cloud-sync`) are still unfinished and can fail on a new machine, so
`make register-machine` reports them in a separate **Experimental (non-blocking)**
section at the very end (after `Next:`). Failures there never block `Next:` or
any of the core phases above.

## Resuming across sessions

Every run writes a Markdown snapshot to
`~/.local/state/dot_files/register-machine-<host>.md` (override with
`--state-file PATH` or `REGISTER_STATE_FILE`; pass `--no-state` or
`REGISTER_NO_STATE=1` to skip reading/writing it). Subsequent runs of
`make register-machine` automatically resume with the saved role; pass
`--role <role>` to switch roles.

`bin/seed-linux` asks the same role question before it installs Guix.
