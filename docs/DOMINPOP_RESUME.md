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
- [x] Switched Guix channel URL in `channels.scm` (and `system/channels-geeeks.scm`, `system/geeeks.scm`) from Savannah to `https://codeberg.org/guix/guix.git` (same pinned commit `df2d121208127ac22f10e0f7c2f38d6c74e106a3`)
- [x] Added `[machines.dominpop]` to `machines.toml` and `dominpop)` to `dotfiles_apply_hint` in `.zshrc.starship`

## Remaining steps (in order)

1. [ ] **On `dominpop` — pull the Codeberg fix and finish Guix Home apply:**
   ```sh
   cd ~/dot_files
   git pull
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
4. [ ] **On `minius` (GPG hub) — mint `dominpop`'s signing subkey:**
   ```sh
   cd ~/dot_files
   make gpg-hub-create MACHINE=dominpop
   ```
   (commit & push the updated `machines.toml`).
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

## Experimental (non-blocking)

Run these only after the phases above are done; failures here do not block machine bring-up:

- [ ] `make check-cloud-dirs` / `make setup-cloud-dirs` / `make cloud-sync`
