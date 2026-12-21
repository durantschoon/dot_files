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

1. [ ] **On `dominpop` — finish Guix Home apply (currently downloading):**
   ```sh
   cd ~/dot_files
   git pull
   make apply-guix-packages
   ```
2. [ ] **On `dominpop` — log out and back in** so `~/.guix-home/profile/bin` is
   on `PATH`, `zsh` is the active login shell, and user services start.
3. [ ] **On `minius` (GPG hub) — mint `dominpop`'s signing subkey** (can be done anytime):
   ```sh
   cd ~/dot_files
   make gpg-hub-create MACHINE=dominpop
   ```
   (commit & push the updated `machines.toml`).
4. [ ] **On `dominpop` — run the rest of bring-up automatically:**
   ```sh
   cd ~/dot_files
   git pull
   REGISTER_ROLE=foreign make setup-machine
   ```
   This runs every remaining applicable `setup-*` target in order (`setup-hooks`,
   `setup-bitbucket-ssh`, `setup-tailscale`, `setup-keyd`, `setup-locale`/`setup-timezone`
   if needed, `gpg-spoke-copy`, `setup-agent-skills`, `setup-radicle`, `setup-ssh-mesh`),
   saves resumable state to `~/.local/state/dot_files/register-machine-dominpop.md`,
   and leaves cloud dirs non-blocking at the end.
5. [ ] **Clone whichever repos you want on `dominpop`:** `mr-clone <NAME>`.
6. [ ] **Clean up:** delete `docs/DOMINPOP_RESUME.md` once `dominpop` is enrolled.

## Experimental (non-blocking)

Run these only after the phases above are done; failures here do not block machine bring-up:

- [ ] `make check-cloud-dirs` / `make setup-cloud-dirs` / `make cloud-sync`
