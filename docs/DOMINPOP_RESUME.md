# dominpop bring-up: resumable progress

Pop!_OS install on the Dominion PC (`dominpop`, user `durant`, role `foreign`,
834.8 GiB free on `/`, GPG hub `minius`). Bring-up completed 2026-12-21; delete
this file once offline peer meshing is no longer needed as a reminder.

## Completed

- [x] Pop!_OS installed on Dominion as `dominpop` (user `durant`, 834.8 GiB free on `/`)
- [x] `~/dot_files` cloned on `dominpop`
- [x] Guix package manager installed (`guix-install.sh`, unprivileged `guix-daemon`)
- [x] Switched Guix channel URL in `channels.scm` (and `system/channels-geeeks.scm`, `system/geeeks.scm`) from Savannah to `https://codeberg.org/guix/guix.git` (same pinned commit `df2d121208127ac22f10e0f7c2f38d6c74e106a3`)
- [x] `make apply-guix-packages` completed on `dominpop` (fixed Guix 1.5.0 `compinit` warning in `.zshrc.starship` and switched `dotfiles_apply_hint` to host-type detection)
- [x] Minted `dominpop` GPG signing subkey on `minius` (`890C9973829021F16F23C2DF5EB7C2C2EBD60B5E`) and committed to `machines.toml`
- [x] Ran `make setup-machine` on `dominpop` (reported working cleanly; `minius <-> dominpop` bidirectional passwordless SSH `ok / ok`, resumable state saved to `~/.local/state/dot_files/register-machine-dominpop.md`)

## Remaining (opportunistic / cleanup)

1. [ ] **Mesh offline primary hosts when awake** (`cd ~/dot_files` on `dominpop` reminds automatically via `~/.local/state/dot_files/register-machine-dominpop.md`):
   ```sh
   make setup-ssh-mesh HOSTS="geeeks popowl barnowl razrfold"
   ```
   (`framepop` is marked `backup = true` in `machines.toml` and omitted from offline nags.)
2. [ ] **Clone whichever repos you want on `dominpop`:** `mr-clone <NAME>`.
3. [ ] **Clean up:** delete `docs/DOMINPOP_RESUME.md`.

## Experimental (non-blocking)

- [ ] `make check-cloud-dirs` / `make setup-cloud-dirs` / `make cloud-sync`
