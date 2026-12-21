# dominpop bring-up: resumable progress

Pop!_OS install on the Dominion PC (`dominpop`, user `durant`, role `foreign`,
834.8 GiB free on `/`, GPG hub `minius`). Written 2026-12-21 so any session on
`minius` or `dominpop` can pick up where bring-up paused. Delete this file once
`make register-machine` on `dominpop` is green and enrollment is finished.

## Completed so far

- [x] Pop!_OS installed on Dominion as `dominpop` (user `durant`, 834.8 GiB free on `/`)
- [x] `~/dot_files` cloned on `dominpop`
- [x] Guix package manager installed (`guix-install.sh`) and `guix-daemon` running
- [x] `make apply-guix-packages` preflight stages passed on `dominpop`:
  - [x] Disk floor check (`834.8 GiB free`, need `20 GiB`)
  - [x] `setup-sshd-for-ingress` (`system/keys/minius.pub` authorized for `durant`, `ssh.service` enabled/running)
  - [x] `git submodule update --init claude` and `remindme/private`
  - [x] `check-home-ownership PREFLIGHT=1` (all target dotfiles absent; no hazards)

## Current blocker (where we stopped)

- [ ] `guix pull --allow-downgrades --channels=channels.scm` failed on `dominpop`:
  ```
  Updating channel 'guix' from Git repository at 'https://git.savannah.gnu.org/git/guix.git'...
  guix pull: error: Git error: SSL error: syscall failure: Resource temporarily unavailable
  ```
  - **Cause:** `libgit2` TLS/socket drop during the initial full clone from
    `git.savannah.gnu.org` (which routinely stalls and redirects to
    `https.git.savannah.gnu.org`; see `bin/check-upgrades`).
  - **Exact pinned commit** (`df2d121208127ac22f10e0f7c2f38d6c74e106a3`) is
    verified present on both `https://codeberg.org/guix/guix.git` and
    `https://github.com/guix-mirror/guix.git` (Guix authenticates by commit hash
    + OpenPGP channel introduction, not server URL).
  - **To unblock:** either switch the `guix` channel URL in `channels.scm` to
    `https://codeberg.org/guix/guix.git` (keeping the exact same pinned commit
    pair), push, and run `git pull && make apply-guix-packages` on `dominpop` —
    or test on `dominpop` first with:
    ```sh
    sed 's|https://git.savannah.gnu.org/git/guix.git|https://codeberg.org/guix/guix.git|' channels.scm > /tmp/channels-codeberg.scm
    guix pull --allow-downgrades --channels=/tmp/channels-codeberg.scm
    ```

## Remaining steps (in order)

1. [ ] **On `dominpop` — finish Guix Home apply:**
   ```sh
   cd ~/dot_files
   make apply-guix-packages
   ```
2. [ ] **On `dominpop` — log out and back in** so `~/.guix-home/profile/bin` is
   on `PATH`, `zsh` is the active login shell, and user services start.
3. [ ] **On `dominpop` — one-time host setup:**
   ```sh
   sudo tailscale up --hostname=dominpop --operator=$USER   # if not joined yet
   sudo make setup-keyd
   # Optional (only if make check-locale / make check-timezone fail):
   # sudo make setup-locale
   # sudo make setup-timezone TIMEZONE=America/New_York
   ```
4. [ ] **On `minius` (GPG hub) — register `dominpop` and mint its signing subkey:**
   - Add `[machines.dominpop]` to `machines.toml` (user is `durant`, the default).
   - Add a `dominpop)` case to `dotfiles_apply_hint` in `.zshrc.starship`.
   - Run `make gpg-hub-create MACHINE=dominpop`, commit, and push.
5. [ ] **Back on `dominpop` — enroll GPG and verify checklist:**
   ```sh
   cd ~/dot_files
   git pull
   make gpg-spoke-copy
   REGISTER_ROLE=foreign make register-machine
   ```
   (After the first run, `make register-machine` saves `~/.local/state/dot_files/register-machine-dominpop.md` and resumes automatically.)
6. [ ] **On `dominpop` — SSH mesh, optional skills, and repos:**
   ```sh
   make setup-ssh-mesh DRY=1
   make setup-ssh-mesh
   # Optional:
   make install-agent-skills
   # Clone whichever repos you want on dominpop:
   mr-clone <NAME>
   ```
7. [ ] **Clean up:** delete `docs/DOMINPOP_RESUME.md` once `dominpop` is enrolled.
