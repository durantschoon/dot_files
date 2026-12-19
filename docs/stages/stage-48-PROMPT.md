# Stage 48 — `fpdev` becomes `zpdev`, the launcher becomes ZPlane with its own icon, and the source build has one profile

Branch: `stage-48-zpdev`, based on `main` at the SHA named in the launch message. Host: `minius` (hostname
`minius`). Merges back into `main`; the coordinator merges and does NOT push (dot_files is public).

Needs: `python3 --version`, `/usr/bin/python3 --version` (3.9 is the floor), `zsh --version`, `sh -n bin/fpdev`,
`test -f "$HOME/Repos/others/freeplane/freeplane/src/editor/resources/images/Freeplane_frame_icon_512x512.png"`.

## Motivation (Durant, 2026-12-19)

"ok, do 1, also document this choice so we can find it in the future / also change fpdev go zpdev and update
the icon (create a stage to do these)". The Freeplane variant built from Durant's fork is named **ZPlane** (after
Zefr, after zsh; the product repo `freeplane-customizations` recorded the rename in its `docs/language.md`,
`8699fc9`). dot_files still calls its launcher `fpdev`, its Mac app `Freeplane Dev.app`, and paints a red "DEV"
banner on the stock Freeplane icon.

"Option 1", measured by the coordinator on minius 2026-12-19 (re-measure; do not copy numbers):

- Three Freeplane profiles were live the same day, each written by a different program:
  | profile | written by | version |
  |---|---|---|
  | `~/.freeplane/1.12.x` (`~/.freeplane` → `~/ProtonDrive/dot_freeplane`, `bin/cloud-dirs.sh`) | the stock app `/Applications/Freeplane.app` (its logs there carry `freeplane_version = 1.13.5`) | 1.13.5 |
  | `~/.config/freeplane/1.12.x` | `fpdev` (and `bb metamap` through it), agent sessions | 1.13.4 (fork) |
  | `~/Library/Application Support/freeplane/1.12.x` | the product's `just dev` / `just open`, whose `justfile` defaults `XDG_CONFIG_HOME` to Application Support | 1.13.4 (fork) |
- Freeplane 1.13 reads the `1.12.x` directory on purpose (the `README.txt` it drops in `1.13.x`).
- Durant's interactive shell no longer sets `XDG_CONFIG_HOME` (`zsh -ic 'echo $XDG_CONFIG_HOME'` is empty);
  `bin/xdg-unsplit` (2026-12-04) already chose `~/.config` for the source build. The product's `justfile`
  brought the split back.
- **The decision (option 1):** the stock app keeps `~/.freeplane` on ProtonDrive, alone; ZPlane (every launcher
  of the fork build) uses ONE profile, `${XDG_CONFIG_HOME:-$HOME/.config}/freeplane/1.12.x`. Sharing one profile
  between the stock app and ZPlane was rejected: each rewrites `auto.properties` from memory on exit, so either
  would undo the other's settings. The product's `justfile` change and the one-time merge of Durant's two live
  ZPlane profiles are NOT this stage: the first is a product stage, the second the coordinator does by hand with
  both ZPlanes closed.

## The change

1. **Rename** with `git mv` (history kept): `bin/fpdev` → `bin/zpdev`, `bin/fpdev-stop` → `bin/zpdev-stop`,
   `bin/fpdev-make-launcher` → `bin/zpdev-make-launcher`, `bin/fpdev-make-icon` → `bin/zpdev-make-icon`,
   `tests/fpdev/` → `tests/zpdev/`. Inside them every user-facing name follows: usage and messages say `zpdev`,
   "the dev Freeplane" becomes "ZPlane", environment knobs `FPDEV_*` become `ZPDEV_*` and the old name is still
   read when the new one is unset (one line each, commented as a fallback), the icon cache moves from
   `~/.cache/fpdev/` to `~/.cache/zpdev/` (`zplane-512.png`; the product's `bb.edn` reads the old path today and
   will be switched by its own stage, so also keep writing `~/.cache/fpdev/freeplane-dev-512.png` until then and
   say so in a comment naming that), and the rc file is `private/zpdev.rc`, falling back to `private/fpdev.rc`
   when it is missing (the `private` submodule is not yours; the coordinator renames the file there).
2. **Aliases** (`.aliases`): `zpdev` and `zpdev-stop`; `fpdev` and `fpdev-stop` stay as aliases that print one
   line on stderr (`fpdev is now zpdev`) and run the new command.
3. **The launcher app** is `~/Applications/ZPlane.app` (`ZPDEV_APP` overrides). `zpdev-make-launcher` builds
   only that; when `~/Applications/Freeplane Dev.app` exists it prints that the old app can be removed and how,
   and never removes it itself.
4. **The icon.** Replace the "DEV" banner with a ZPlane mark, standard library only as today. Render at least
   three candidates (512 px, and each scaled to 32 px beside it, since the Dock and cmd-tab show small sizes)
   into `~/Repos/AGENTS/zplane-icon/` with a `README.md` saying what each is, for Durant to choose; wire the one
   you judge most legible at 32 px as the default and make the others selectable by one knob
   (`ZPDEV_ICON_STYLE`). Every candidate must stay tellable from the stock Freeplane icon at 32 px, and must not
   use the stock icon's exact red banner. Ideas, not requirements: a bold "Z" over the stock bird, a
   ZPlane-coloured ground, the Broadsheet ink-and-paper palette (`#211e1a`, `#f6f1e7`, `#b0341c`).
5. **The profile decision, written down.** New `docs/FREEPLANE_PROFILES.md`: the table above (re-measured), the
   decision and its reason, which launcher uses which profile, how to check (`ps` for `-Dorg.freeplane.userfpdir`,
   the `freeplane_version` line in each profile's `logs/log.0`), and what is still to do outside dot_files (the
   product's `justfile`; the one-time merge). Link it from the headers of `bin/zpdev`, `bin/xdg-unsplit` and the
   `.freeplane` line of `bin/cloud-dirs.sh` (comments only in those two). Correct the `bin/xdg-unsplit` and
   `home/common.scm` comments that call the stock app's profile `~/Library/Application Support/Freeplane`
   (measured: the stock app writes `~/.freeplane`; macOS paths are case-insensitive, so that directory IS the
   lowercase one the source build used).
6. **Language.** `docs/language.md`: rows for `zpdev` (instead of `fpdev`), `zpdev-stop`, `ZPlane.app`
   (instead of `Freeplane Dev.app`), per the repo's language-changes convention; the Commit column cites this
   stage's commit, so the coordinator fills it after the merge: write the rows with `PENDING` there and say so.
7. **Inventory.** `docs/ZEFR_INVENTORY.md`: the `fpdev*` entry becomes `zpdev*`.
8. **Make.** `check-fpdev` becomes `check-zpdev`; `check-fpdev` stays as a prerequisite-only alias.

## Allowed files

`bin/zpdev`, `bin/zpdev-stop`, `bin/zpdev-make-launcher`, `bin/zpdev-make-icon` (renamed from `bin/fpdev*`),
`tests/zpdev/*` (renamed), `.aliases` (the two fpdev lines and their replacements only), `Makefile` (the
check-fpdev target only), `bin/xdg-unsplit` and `bin/cloud-dirs.sh` (comments only), `home/common.scm` (the
Freeplane comment block only), `docs/FREEPLANE_PROFILES.md` (new), `docs/language.md`, `docs/ZEFR_INVENTORY.md`,
`docs/stages/stage-48-REPORT.md`. Not yours: `private/` (submodule), every Freeplane profile, `~/Applications`,
the product repo, the fork.

## Ground rules

- Never launch Freeplane against a real profile: tests use a throwaway `XDG_CONFIG_HOME` under your scratchpad
  and `ZPDEV_APP` under it too. Never touch a running Freeplane (Durant's ZPlane is running), never
  `pkill -f freeplane`, never attach to, send keys to, kill or rename a tmux session.
- No network, no model call. Write nothing directly in `~/` except `~/Repos/AGENTS/zplane-icon/`.

## Definition of Done

- `make check-zpdev` exits 0 (tests renamed, all passing; counts before and after); `make check-fpdev` still
  runs them.
- `sh -n` on every renamed shell script; `/usr/bin/python3 -I -m py_compile bin/zpdev-make-icon`.
- `bin/zpdev-make-launcher` with `ZPDEV_APP=<scratchpad>/ZPlane.app` builds an app whose icon is the default
  candidate (show `sips -g pixelWidth` of its icns or png and the file path).
- `make check` exits 0.
- `git grep -n -E 'fpdev|Freeplane Dev'` lists only fallback lines, alias lines, the language rows and the
  profiles doc; paste it.
- Commit message, exactly: `feat(zpdev): fpdev becomes zpdev, the launcher becomes ZPlane.app with its own icon, and the source build's profile is documented`

## Report (`docs/stages/stage-48-REPORT.md`)

Exact commands and output, versions, the re-measured profile table, each icon candidate's path and your 32 px
judgement, every deviation, open questions; end with the coordinator's live steps (rename `private/fpdev.rc`,
rebuild the real `ZPlane.app`, remove the old app only if Durant says so).

## Blocked protocol

If a step needs a file outside the allow-list or a real profile, stop, write the report with `Status: BLOCKED`,
what you tried and what you need, and commit only the report.
