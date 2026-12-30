# TODO

Small follow-ups and design questions parked here (including items that would
normally be pushed with `prob-push` once `zefr` is advanced — see
[`docs/ZEFR_RESUME.md`](ZEFR_RESUME.md)). Large multi-stage projects live in
[`docs/STATUS.md`](STATUS.md).

## Open

### Clarify `user-` vs. `system-` naming for apply/reconfigure targets and aliases

- **Added:** 2026-12-20 (parked here while `prob-push` is blocked on advancing `zefr`).
- **Context:** In `Makefile` and `.aliases`, all of the `apply-guix-*` targets and
  `da*` aliases (`da` → `apply-guix-packages`, `daw` → `apply-guix-desktop`,
  `dawg` → `apply-guix-desktop-gnome`, `daz` → `setup-non-guix-links`) deploy only
  the **user** (`home/`) layer (`guix home reconfigure` or non-Guix dotfiles).
  Deploying the **system** (`system/`) layer (`sudo -i guix system reconfigure`)
  is a separate bare `make reconfigure` target with no shorthand alias. Because
  the names do not say `user`/`home` vs. `system`, it is easy to wonder whether
  `daw` / `dawg` also runs `make reconfigure`.
- **To decide:**
  - Whether to standardize Makefile target and alias names around an explicit
    `user-` (or `home-`) vs. `system-` split (and record any renames in
    [`docs/language.md`](language.md)).
  - Whether to add a shorthand alias (e.g., `ds` / `das`) for `dfmake reconfigure`.
- **Note on `root-`:** There is no third `root-` config layer on Guix System —
  anything needing root on Guix System belongs in `system/`. The only places
  root appears separately are root's own `guix pull` profile
  (`/var/guix/profiles/per-user/root/current-guix`, used by `sudo -i` in
  `make reconfigure`) and root-only setup targets on foreign Linux / macOS hosts
  (`setup-keyd`, `setup-sshd-for-ingress`, `setup-timezone`, `setup-locale`,
  legacy `guix-root-install`).
