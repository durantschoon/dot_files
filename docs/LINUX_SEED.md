# New Linux machine: seed steps

The preferred foreign distro is Pop!_OS. Run as your intended regular login user with sudo access. This installs the
Guix package manager on an existing Linux distro, then applies Guix Home.

1. Get sudo access and an internet connection.
2. Install basic distro tools: Git, Make, SSH, curl, CA certificates, wget,
   GnuPG, xz, and user namespace helpers.
3. Choose a role. `native` skips Guix and leaves you to run `make setup-non-guix`.
   `foreign` installs Guix with the repository’s upstream-based interactive
   installer; enable substitutes. `guix-system` stops; that OS has its own
   installer, then `make apply-guix-desktop-gnome`.
4. For a foreign role, verify Guix and its daemon work.
5. Create an Ed25519 SSH key with a passphrase, or reuse an existing key.
6. Add the public key to your GitHub account; confirm access to both dot_files
   and the required private claude-config submodule.
7. Clone into `~/dot_files`. A foreign role runs `make apply-guix-packages`. A native role
   stops and tells you to run `make setup-non-guix`.
8. Log out and back in to activate the environment and user services.

## Run the seed script before cloning

Download the script without needing Git or SSH first:

```sh
# Install curl first if missing: sudo apt-get install curl (Debian/Ubuntu).
curl -fLsS https://raw.githubusercontent.com/durantschoon/dot_files/main/bin/seed-linux -o seed-linux
bash seed-linux
```

The script targets Pop!_OS and also supports Debian/Ubuntu. It checks installed
packages and installs only missing prerequisites; it skips an existing Guix
installation and starts its daemon only if stopped. It first tests GitHub access
using your current SSH config and agent. If that works, it asks whether to use that connection; accepting skips key setup
and registration. Otherwise it discovers existing private keys, offers each discovered key for confirmation, showing its public fingerprint when
available. You can accept a key, provide another path, or create a new key at an
unused path, even when other keys exist. Existing keys are never overwritten.

For a key outside `~/.ssh`, run `SEED_SSH_KEY=/path/to/key bash seed-linux`.
Registration is requested only if access still fails after loading the key.
Accept GitHub's host key after checking its fingerprint against
https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints.
It asks before using an existing Guix installation or checkout. Declining exits
without replacing either. A reused checkout is not pulled or reset. If Guix Home
already exists, the script asks whether to reapply and defaults to skipping it.

`make apply-guix-packages` pulls Guix and applies `home/base.scm`; it does not replace your
Linux operating system. Once `bin/check-disk-floor` is on this checkout, apply
refuses when `/` has under 20 GiB free. Guix System Wayland machines use
`make apply-guix-desktop-gnome` and a separate system reconfigure workflow. The checklist
for either role is [Register a machine](REGISTER_MACHINE.md).

Optional foreign-distro setup from `~/dot_files`:

```sh
sudo make setup-locale                  # defaults to en_US.UTF-8; apt distros
sudo make setup-timezone TIMEZONE=America/New_York
sudo make setup-keyd                    # system-wide keyboard remapping
```

Git commit identity and signing keys are separate from SSH authentication.
The deployed Git configuration may require your GPG signing key before you
can commit; follow `docs/GPG.md` when enrolling the machine.

Official Guix installation reference:
https://guix.gnu.org/manual/en/html_node/Binary-Installation.html

Reusable agent workflow: `~/.codex/skills/linux-dotfiles-seed/SKILL.md`.

For the ZFS/configure AppArmor failure, see the 2026-11-09 entry in
[Learnings](LEARNINGS.md). Re-apply the builder rule with
`sudo bash ./guix-install.sh --setup-apparmor`.
