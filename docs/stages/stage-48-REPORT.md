# Stage 48 report — `fpdev` becomes `zpdev`, ZPlane.app with its own icon, one documented profile

Status: DONE (not blocked). Branch `stage-48-zpdev`, base `81d863f`, host `minius`.
Commit message (exact): `feat(zpdev): fpdev becomes zpdev, the launcher becomes ZPlane.app with its own icon, and the source build's profile is documented`

## Checklist echo

| # | item | done |
|---|---|---|
| Host | `hostname` = `minius` | yes |
| Needs | `python3 --version` -> Python 3.12.0; `/usr/bin/python3 --version` -> Python 3.9.6; `zsh --version` -> zsh 5.9 (arm64-apple-darwin26.0); `sh -n bin/fpdev` -> 0; `test -f .../Freeplane_frame_icon_512x512.png` -> 0 | all exit 0 |
| 1 | `git mv` of `bin/fpdev{,-stop,-make-launcher,-make-icon}` and `tests/fpdev/`; messages say `zpdev` / "ZPlane"; `FPDEV_*` -> `ZPDEV_*` with one-line commented fallbacks (`ZPDEV_RC`, `ZPDEV_LOG`, `ZPDEV_APP`, `ZPDEV_STOP_MATCH`, `ZPDEV_STOP_TRIES`); icon cache `~/.cache/zpdev/zplane-512.png` plus the legacy copy `~/.cache/fpdev/freeplane-dev-512.png` (comment names the product's `bb.edn`); rc `private/zpdev.rc` falling back to `private/fpdev.rc` | yes |
| 2 | `.aliases`: `zpdev`, `zpdev-stop`; `fpdev` / `fpdev-stop` print one line on stderr and run the new command | yes |
| 3 | `~/Applications/ZPlane.app` (`ZPDEV_APP`); reports `Freeplane Dev.app` when present with the `rm -rf` line, never removes it | yes |
| 4 | three icon candidates in `~/Repos/AGENTS/zplane-icon/` with README; default `tile`; `ZPDEV_ICON_STYLE` selects | yes |
| 5 | `docs/FREEPLANE_PROFILES.md`; linked from `bin/zpdev`, `bin/xdg-unsplit` header, the `.freeplane` line of `bin/cloud-dirs.sh`; `bin/xdg-unsplit` comment corrected; `home/common.scm` comment (see Deviation 3) | yes |
| 6 | `docs/language.md`: three rows, Commit column `PENDING` (the coordinator fills it after the merge) | yes |
| 7 | `docs/ZEFR_INVENTORY.md`: `fpdev*` -> `zpdev*` | yes |
| 8 | `check-zpdev`; `check-fpdev: check-zpdev` prerequisite-only alias | yes |

## Re-measured profile table (minius, 2026-12-19, read-only)

| profile | written by | `freeplane_version` (1.12.x/logs/log.0) | log.0 mtime |
|---|---|---|---|
| `~/.freeplane/1.12.x` (`~/.freeplane -> /Users/durant/ProtonDrive/dot_freeplane`) | stock `/Applications/Freeplane.app` (CFBundleShortVersionString 1.13.5) | 1.13.5 | Dec 19 09:36 |
| `~/.config/freeplane/1.12.x` | fpdev / agent sessions | 1.13.4 | Dec 19 10:23 |
| `~/Library/Application Support/freeplane/1.12.x` | product `just dev` / `just open` | 1.13.4 | Dec 19 12:14 |

- `ls -id`: `Application Support/Freeplane` and `.../freeplane` are both inode 1390604 (one directory).
- The running ZPlane (pid 1420, started Sat Dec 19 12:14:25 2026; only read with `ps`, not touched):
  `-Dorg.freeplane.userfpdir=/Users/durant/Library/Application Support/freeplane`, `-Dorg.freeplane.old_userfpdir=/Users/durant/.freeplane`.
- `zsh -ic 'echo "XDG=[$XDG_CONFIG_HOME]"'` -> `XDG=[]`.
- Each profile has `1.13.x/README.txt` only ("Freeplane 1.13 does not introduce changes to the core configuration format.").
- Fork `BIN/freeplane.sh:133`: `userfpdir="${XDG_CONFIG_HOME:-$HOME/.config}/freeplane"`.
- Product `justfile:33` and `:69`: `export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/Library/Application Support}"` (product HEAD `3c5d993`, read only). Product `bb.edn:68` reads `~/.cache/fpdev/freeplane-dev-512.png`.

## Icon candidates (`~/Repos/AGENTS/zplane-icon/`)

Palette: ink `#211e1a`, paper `#f6f1e7`, vermilion `#b0341c`; the old banner `#cc241d` (204,36,29) is not used. 32 px = `sips -Z 32` of the 512 px.

| style | 512 px | 32 px | judgement at 32 px |
|---|---|---|---|
| `tile` (DEFAULT) | `~/Repos/AGENTS/zplane-icon/tile-512.png` | `.../tile-32.png` | Most legible: the paper Z fills the icon; nothing like the rainbow bird. On a dark Dock the ink tile edge fades, the Z still reads. |
| `badge` | `.../badge-512.png` | `.../badge-32.png` | Tellable (dark disc with vermilion ring), but the Z is ~10 px tall and the bird dominates. |
| `overprint` | `.../overprint-512.png` | `.../overprint-32.png` | Tellable (black Z over colour), busier; petals show through. |

Also: `stock-32.png` (comparison), `contact-sheet-32px.png` (stock + three candidates, 8x nearest and 1x, light and dark ground), `README.md`. Render time per icon with `/usr/bin/python3` (3.9): 0.5-0.7 s.

## Gates

### Baseline (unmodified `81d863f`)

`make check-fpdev` (exit 0):
```
fpdev hooks: ok
tests/fpdev/stop.sh: line 27: 58736 Terminated: 15          "$scratch/stub-plain"
tests/fpdev/stop.sh: line 32: 58798 Killed: 9               "$scratch/stub-stubborn"
fpdev-stop: ok
make check-fpdev  0.29s user 0.39s system 8% cpu 7.820 total
```
`make check` (exit 0), tail:
```
check-zefr-drift: bin/prob-tree                differs (46 lines)
check-zefr-drift: 7 file(s) differ (264 diff lines): mirror edits into zefr until the runner closure flips
==> all checks passed
make check  15.51s user 15.28s system 68% cpu 44.753 total
```

### Final

`make check-zpdev` (exit 0):
```
zpdev hooks: ok
tests/zpdev/stop.sh: line 28: 77879 Terminated: 15          "$scratch/stub-plain"
tests/zpdev/stop.sh: line 33: 77914 Killed: 9               "$scratch/stub-stubborn"
zpdev-stop: ok
make check-zpdev  0.38s user 0.49s system 9% cpu 9.054 total
```
`make check-fpdev` (exit 0, runs the same suites through the alias):
```
zpdev hooks: ok
tests/zpdev/stop.sh: line 28: 78241 Terminated: 15          "$scratch/stub-plain"
tests/zpdev/stop.sh: line 33: 78287 Killed: 9               "$scratch/stub-stubborn"
zpdev-stop: ok
make check-fpdev  0.41s user 0.56s system 10% cpu 9.110 total
```
Assertion counts (`fail "` calls): hooks.sh 24 -> 31 (new: private/fpdev.rc fallback, private/zpdev.rc wins, FPDEV_RC old name read, legacy icon copy written, ZPDEV_ICON_STYLE remakes, unset restores default, legacy copy removed on failure); stop.sh 9 -> 9. The three new icon/rc assertions were mutation-checked (each fails when its line in a scratch copy of `bin/zpdev` is broken):
```
FAIL: private/fpdev.rc was not read as the fallback
FAIL: the legacy copy for bb.edn was not written
FAIL: ZPDEV_ICON_STYLE=badge did not remake the icon
```

Syntax:
```
sh -n bin/zpdev: 0
sh -n bin/zpdev-stop: 0
sh -n bin/zpdev-make-launcher: 0
sh -n tests/zpdev/hooks.sh: 0
sh -n tests/zpdev/stop.sh: 0
py_compile: 0          (/usr/bin/python3 -I -m py_compile bin/zpdev-make-icon; the .pyc it wrote under bin/__pycache__ was deleted, the dir is gitignored)
shellcheck bin/zpdev bin/zpdev-stop bin/zpdev-make-launcher tests/zpdev/*.sh: exit 0, no output
```

`make check` (exit 0), tail:
```
check-zefr-drift: bin/prob-tree                differs (46 lines)
check-zefr-drift: 7 file(s) differ (264 diff lines): mirror edits into zefr until the runner closure flips
==> all checks passed
make check  15.41s user 15.11s system 70% cpu 43.240 total
```
Diff of the full `make check` output against baseline: only temp-dir names, test timings, and the line numbers of three pre-existing shellcheck warnings in `bin/cloud-dirs.sh` (189/410/423 -> 191/412/425) and one in `bin/xdg-unsplit` (34 -> 39), shifted by the added comment lines. `^ok` lines: 149 before, 149 after.

### Launcher (throwaway HOME, XDG_CONFIG_HOME and ZPDEV_APP under the session scratchpad)

```
$ export HOME=$S/lhome XDG_CONFIG_HOME=$S/lhome/config FP_HOME=/Users/durant/Repos/others/freeplane ZPDEV_APP=$S/ZPlane.app
$ mkdir -p "$S/lhome/Applications/Freeplane Dev.app"     # fake old app, to exercise the note
$ sh bin/zpdev-make-launcher
.: replacing existing signature
built $S/ZPlane.app
icon set from $S/lhome/.cache/zpdev/zplane-512.png
note: the old launcher is still there and can be removed (Dock entry too):
    rm -rf "$S/lhome/Applications/Freeplane Dev.app"
exit=0
$ sips -g pixelWidth -g pixelHeight $S/ZPlane.app/Contents/Resources/applet.icns
$S/ZPlane.app/Contents/Resources/applet.icns
  pixelWidth: 512
  pixelHeight: 512
$ cat $S/lhome/.cache/zpdev/zplane-512.png.style
default
app icon source == tile candidate          (cmp of the cache png, a fresh default render, and tile-512.png)
legacy-copy-identical                      (cmp zplane-512.png vs .cache/fpdev/freeplane-dev-512.png)
codesign -dv: Identifier=ZPlane, Format=app bundle with Mach-O universal (x86_64 arm64)
```
($S = `/private/tmp/claude-502/-Users-durant-Repos-enveloped-efreeplane-customizations/d21ed5ec-bff2-4411-a215-e8e092e94d18/scratchpad`.) The icns converted back to PNG shows the tile icon. Freeplane was never launched; the real `~/Applications` and `~/.cache` were not written.

### `git grep -n -E 'fpdev|Freeplane Dev'` (before this report was added)

```
.aliases:31:alias fpdev='echo "fpdev is now zpdev" >&2; $HOME/dot_files/bin/zpdev' # old name (stage 48)
.aliases:32:alias fpdev-stop='echo "fpdev-stop is now zpdev-stop" >&2; $HOME/dot_files/bin/zpdev-stop' # old name (stage 48)
Makefile:3174:.PHONY: check-zpdev check-fpdev
Makefile:3178:# check-fpdev: the pre-stage-48 name, kept as an alias.
Makefile:3179:check-fpdev: check-zpdev
bin/zpdev:51:    [ -f "$ZPDEV_RC" ] || ZPDEV_RC="$HOME/dot_files/private/fpdev.rc"  # fallback: the rc's old name
bin/zpdev:69:# old fpdev path; keep writing it until that product stage switches bb.edn to
bin/zpdev:71:ZP_LEGACY_ICON="$HOME/.cache/fpdev/freeplane-dev-512.png"
bin/zpdev-make-launcher:14:# The app before stage 48 was ~/Applications/"Freeplane Dev.app"; this script
bin/zpdev-make-launcher:18:old_app="$HOME/Applications/Freeplane Dev.app"  # the pre-stage-48 launcher, reported only
bin/zpdev-make-launcher:29:# Legacy copy: freeplane-customizations' bb.edn still reads the old fpdev
bin/zpdev-make-launcher:31:legacy_icon="$HOME/.cache/fpdev/freeplane-dev-512.png"
docs/FREEPLANE_PROFILES.md:48:| `bin/zpdev` (alias `zpdev`; old `fpdev`), `~/Applications/ZPlane.app` | `${XDG_CONFIG_HOME:-~/.config}/freeplane/1.12.x` | `freeplane.sh` (`userfpdir="${XDG_CONFIG_HOME:-$HOME/.config}/freeplane"`); the Dock app has no shell environment, so `~/.config` |
docs/FREEPLANE_PROFILES.md:75:   `~/.cache/fpdev/freeplane-dev-512.png` to `~/.cache/zpdev/zplane-512.png`;
docs/language.md:8:| 2026-12-19 | PENDING | `zpdev` (`bin/zpdev`, alias `zpdev`; knobs `ZPDEV_RC`, `ZPDEV_LOG`, `ZPDEV_APP`, `ZPDEV_ICON_STYLE`; rc `private/zpdev.rc`; make `check-zpdev`; icon `~/.cache/zpdev/zplane-512.png`) | `fpdev` (`bin/fpdev`, `FPDEV_*`, `private/fpdev.rc`, `check-fpdev`, `~/.cache/fpdev/freeplane-dev-512.png`) | The fork build is ZPlane (after Zefr, after zsh; `freeplane-customizations` `8699fc9`), so its launcher says so. `fpdev` stays as an alias that prints `fpdev is now zpdev`; the `FPDEV_*` knobs and `private/fpdev.rc` are still read when the new ones are missing; `check-fpdev` stays as an alias; the old icon path is still written until the product's `bb.edn` moves. |
docs/language.md:9:| 2026-12-19 | PENDING | `zpdev-stop` (knobs `ZPDEV_STOP_MATCH`, `ZPDEV_STOP_TRIES`) | `fpdev-stop` (`FPDEV_STOP_*`) | Follows `zpdev`; `fpdev-stop` stays as an alias that says so, and the old knobs are still read. |
docs/language.md:10:| 2026-12-19 | PENDING | `ZPlane.app` (`~/Applications/ZPlane.app`, built by `bin/zpdev-make-launcher`, with a ZPlane mark instead of the DEV banner) | `Freeplane Dev.app` (`bin/fpdev-make-launcher`) | The Dock and Spotlight show the variant's name. The launcher never removes the old app; it says how when it finds one. |
docs/stages/stage-48-PROMPT.md:1:# Stage 48 — `fpdev` becomes `zpdev`, the launcher becomes ZPlane with its own icon, and the source build has one profile
docs/stages/stage-48-PROMPT.md:6:Needs: `python3 --version`, `/usr/bin/python3 --version` (3.9 is the floor), `zsh --version`, `sh -n bin/fpdev`,
docs/stages/stage-48-PROMPT.md:11:"ok, do 1, also document this choice so we can find it in the future / also change fpdev go zpdev and update
docs/stages/stage-48-PROMPT.md:14:`8699fc9`). dot_files still calls its launcher `fpdev`, its Mac app `Freeplane Dev.app`, and paints a red "DEV"
docs/stages/stage-48-PROMPT.md:23:  | `~/.config/freeplane/1.12.x` | `fpdev` (and `bb metamap` through it), agent sessions | 1.13.4 (fork) |
docs/stages/stage-48-PROMPT.md:38:1. **Rename** with `git mv` (history kept): `bin/fpdev` → `bin/zpdev`, `bin/fpdev-stop` → `bin/zpdev-stop`,
docs/stages/stage-48-PROMPT.md:39:   `bin/fpdev-make-launcher` → `bin/zpdev-make-launcher`, `bin/fpdev-make-icon` → `bin/zpdev-make-icon`,
docs/stages/stage-48-PROMPT.md:40:   `tests/fpdev/` → `tests/zpdev/`. Inside them every user-facing name follows: usage and messages say `zpdev`,
docs/stages/stage-48-PROMPT.md:43:   `~/.cache/fpdev/` to `~/.cache/zpdev/` (`zplane-512.png`; the product's `bb.edn` reads the old path today and
docs/stages/stage-48-PROMPT.md:44:   will be switched by its own stage, so also keep writing `~/.cache/fpdev/freeplane-dev-512.png` until then and
docs/stages/stage-48-PROMPT.md:45:   say so in a comment naming that), and the rc file is `private/zpdev.rc`, falling back to `private/fpdev.rc`
docs/stages/stage-48-PROMPT.md:47:2. **Aliases** (`.aliases`): `zpdev` and `zpdev-stop`; `fpdev` and `fpdev-stop` stay as aliases that print one
docs/stages/stage-48-PROMPT.md:48:   line on stderr (`fpdev is now zpdev`) and run the new command.
docs/stages/stage-48-PROMPT.md:50:   only that; when `~/Applications/Freeplane Dev.app` exists it prints that the old app can be removed and how,
docs/stages/stage-48-PROMPT.md:67:6. **Language.** `docs/language.md`: rows for `zpdev` (instead of `fpdev`), `zpdev-stop`, `ZPlane.app`
docs/stages/stage-48-PROMPT.md:68:   (instead of `Freeplane Dev.app`), per the repo's language-changes convention; the Commit column cites this
docs/stages/stage-48-PROMPT.md:70:7. **Inventory.** `docs/ZEFR_INVENTORY.md`: the `fpdev*` entry becomes `zpdev*`.
docs/stages/stage-48-PROMPT.md:71:8. **Make.** `check-fpdev` becomes `check-zpdev`; `check-fpdev` stays as a prerequisite-only alias.
docs/stages/stage-48-PROMPT.md:75:`bin/zpdev`, `bin/zpdev-stop`, `bin/zpdev-make-launcher`, `bin/zpdev-make-icon` (renamed from `bin/fpdev*`),
docs/stages/stage-48-PROMPT.md:76:`tests/zpdev/*` (renamed), `.aliases` (the two fpdev lines and their replacements only), `Makefile` (the
docs/stages/stage-48-PROMPT.md:77:check-fpdev target only), `bin/xdg-unsplit` and `bin/cloud-dirs.sh` (comments only), `home/common.scm` (the
docs/stages/stage-48-PROMPT.md:91:- `make check-zpdev` exits 0 (tests renamed, all passing; counts before and after); `make check-fpdev` still
docs/stages/stage-48-PROMPT.md:97:- `git grep -n -E 'fpdev|Freeplane Dev'` lists only fallback lines, alias lines, the language rows and the
docs/stages/stage-48-PROMPT.md:99:- Commit message, exactly: `feat(zpdev): fpdev becomes zpdev, the launcher becomes ZPlane.app with its own icon, and the source build's profile is documented`
docs/stages/stage-48-PROMPT.md:104:judgement, every deviation, open questions; end with the coordinator's live steps (rename `private/fpdev.rc`,
tests/zpdev/hooks.sh:38:# The rc file: private/zpdev.rc, else the old private/fpdev.rc, else
tests/zpdev/hooks.sh:41:echo "FP_EDIT_STATE_DIR=$scratch/ext" > "$HOME/dot_files/private/fpdev.rc"
tests/zpdev/hooks.sh:43:grep -q -- "^arg=-R$scratch/ext/" "$FP_HOME/call" || fail "private/fpdev.rc was not read as the fallback"
tests/zpdev/hooks.sh:46:grep -q -- '-R' "$FP_HOME/call" && fail "private/zpdev.rc did not win over private/fpdev.rc"
tests/zpdev/hooks.sh:47:rm "$HOME/dot_files/private/zpdev.rc" "$HOME/dot_files/private/fpdev.rc"
tests/zpdev/hooks.sh:75:# to the old fpdev path that the product's bb.edn still reads) and passed to
tests/zpdev/hooks.sh:91:legacy_icon="$HOME/.cache/fpdev/freeplane-dev-512.png"
```
Outside `docs/stages/stage-48-PROMPT.md` every hit is a fallback line or its comment (`bin/zpdev`, `bin/zpdev-make-launcher`), an alias line (`.aliases`, `Makefile` check-fpdev), a language row, the profiles doc, or a test of a fallback (`tests/zpdev/hooks.sh`; see Deviation 5). Upper-case `FPDEV_*` fallbacks do not match this case-sensitive grep.

### `git diff 81d863f --stat -M20%`

```
 .aliases                                         |   6 +-
 Makefile                                         |  10 +-
 bin/cloud-dirs.sh                                |   2 +
 bin/xdg-unsplit                                  |   9 +-
 bin/{fpdev => zpdev}                             |  81 +++++----
 bin/{fpdev-make-icon => zpdev-make-icon}         | 201 ++++++++++++++++-------
 bin/{fpdev-make-launcher => zpdev-make-launcher} |  47 ++++--
 bin/{fpdev-stop => zpdev-stop}                   |  23 +--
 docs/FREEPLANE_PROFILES.md                       |  83 ++++++++++
 docs/ZEFR_INVENTORY.md                           |   2 +-
 docs/language.md                                 |   3 +
 home/common.scm                                  |   6 +-
 tests/{fpdev => zpdev}/hooks.sh                  |  63 +++++--
 tests/{fpdev => zpdev}/stop.sh                   |  17 +-
 14 files changed, 407 insertions(+), 146 deletions(-)
```
(plus this report). At git's default -M50% `bin/zpdev-make-icon` and `bin/zpdev-make-launcher` show as delete+add because most of their lines changed; both were moved with `git mv`, and `-M20%` / `git log --follow -M20%` pairs them.

## Deviations

1. **Tests edited, not only renamed.** The stage renames the knobs and the icon path the old tests asserted (`FPDEV_RC`, `FPDEV_LOG`, `FPDEV_STOP_MATCH`, `~/.cache/fpdev/...`, "no dev Freeplane"), so `tests/zpdev/*` (allow-listed) were updated to the new names and gained fallback assertions. `stop.sh` now also unsets the old/new STOP knobs so a stray environment cannot point the default match at a real Freeplane.
2. **`ZPDEV_ICON_STYLE` cache staleness.** `zpdev` records the style in `~/.cache/zpdev/zplane-512.png.style` and remakes the icon when it differs (as well as when the source is newer). Not named in the prompt; needed so the knob takes effect.
3. **`home/common.scm` had nothing to correct.** Its Freeplane block never named `~/Library/Application Support/Freeplane`; only `bin/xdg-unsplit` did. I added a parenthesis to the TEXT SIZE paragraph saying which profile each Mac program uses and linking `docs/FREEPLANE_PROFILES.md` (comment only, inside the Freeplane block).
4. **The `fpdev-stop` alias prints `fpdev-stop is now zpdev-stop`** (the prompt gives the `fpdev` wording only; same pattern).
5. **The DoD grep also lists `tests/zpdev/hooks.sh`** (tests of the `private/fpdev.rc` fallback and the legacy icon copy) and the legacy-icon comments next to the fallback code. Neither is in the prompt's list of expected hits; both exist because of the required fallbacks.
6. **No `FPDEV_ICON_STYLE` fallback** — that knob never existed, so only `ZPDEV_ICON_STYLE` is read.
7. **`bin/zpdev-make-launcher` reads `ZPDEV_ICON_STYLE` from the environment only, not from `private/zpdev.rc`** (as before, the launcher never read the rc). `zpdev` itself reads the rc, so the Dock icon of the running Java process follows the rc; the app bundle's icon follows the environment when the launcher is rerun. Documented in the candidates README.
8. **Launcher test ran with `HOME` pointed at the scratchpad** (not just `XDG_CONFIG_HOME`/`ZPDEV_APP`), because the launcher writes `~/.cache/zpdev` and the legacy `~/.cache/fpdev` icon that the live product reads; the real cache was left alone.
9. `make check-zpdev` takes ~9 s vs ~7.8 s baseline: four more `zpdev` runs in hooks.sh (each renders the 64 px stub icon or waits for the stub).

## Open questions

1. Should `bin/zpdev-make-launcher` source `private/zpdev.rc` for `ZPDEV_ICON_STYLE`, so the app bundle and the running process can never disagree? (Not done: the launcher has never read the rc.)
2. The `tile` style's ink ground is close to a dark Dock's colour, so its outline fades there (the Z still reads). A thin paper or vermilion rim would fix it if Durant picks `tile` and minds.
3. `bin/xdg-unsplit`'s default `TOOLS` still includes `freeplane/1.12.x`; after the product's `justfile` change it is the natural tool for the one-time merge, but it copies the newer tree over the older wholesale rather than merging settings. The coordinator's hand merge should decide per file.
4. The pre-existing shellcheck warnings in `bin/cloud-dirs.sh` and `bin/xdg-unsplit` were left alone (comments-only allowance).

## Coordinator's live steps (not done here)

1. Rename `private/fpdev.rc` -> `private/zpdev.rc` in the `private` submodule (`git -C private mv fpdev.rc zpdev.rc`, commit, push the submodule first). Until then `zpdev` reads `private/fpdev.rc` as the fallback.
2. Fill the `PENDING` Commit cells of the three new rows in `docs/language.md` with this stage's merged commit hash.
3. Rebuild the real launcher: `bin/zpdev-make-launcher` (optionally with `ZPDEV_ICON_STYLE=badge|overprint` exported if Durant picks another candidate), then drag `~/Applications/ZPlane.app` into the Dock.
4. Remove `~/Applications/Freeplane Dev.app` (and its Dock entry) only if Durant says so; the launcher prints the `rm -rf` line.
5. Product stage: switch `justfile`'s `XDG_CONFIG_HOME` default and `bb.edn`'s icon path to `~/.cache/zpdev/zplane-512.png`; then drop the legacy-copy lines in `bin/zpdev` and `bin/zpdev-make-launcher`.
6. The one-time merge of the two ZPlane profiles, with both ZPlanes closed (see `docs/FREEPLANE_PROFILES.md`).
