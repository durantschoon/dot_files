# Freeplane profiles on the Mac: which program uses which, and why

Decided 2026-12-19 (Durant, "option 1"); written down in dot_files stage 48.
ZPlane is the Freeplane build of Durant's fork (named after Zefr, after zsh;
see `freeplane-customizations` `docs/language.md`). The stock app is
`/Applications/Freeplane.app`.

## The decision

- **The stock app keeps `~/.freeplane`, alone.** `~/.freeplane` is a link to
  `~/ProtonDrive/dot_freeplane` (`bin/cloud-dirs.sh`), so it follows Durant
  between machines.
- **ZPlane uses one profile:** `${XDG_CONFIG_HOME:-$HOME/.config}/freeplane/1.12.x`,
  which on minius is `~/.config/freeplane/1.12.x` (Durant's interactive shell
  no longer sets `XDG_CONFIG_HOME`; `bin/xdg-unsplit`, 2026-12-04, already
  chose `~/.config` for the source build). Every launcher of the fork build
  should land there.
- **Why not one profile for both:** each program rewrites `auto.properties`
  from memory when it exits, so whichever quit last would undo the other's
  settings. Two programs, two profiles, no sharing.
- Freeplane 1.13 reads the `1.12.x` directory on purpose: the `README.txt` it
  drops into `1.13.x` says 1.13 changed nothing in the configuration format.
  So the live files are under `1.12.x` for both 1.13.4 (fork) and 1.13.5 (stock).

## Measured on minius, 2026-12-19 (stage 48)

| profile | written by | `freeplane_version` in `1.12.x/logs/log.0` | log.0 last written |
|---|---|---|---|
| `~/.freeplane/1.12.x` (`~/.freeplane` -> `~/ProtonDrive/dot_freeplane`) | the stock app (Freeplane.app is 1.13.5) | 1.13.5 | 2026-12-19 09:36 |
| `~/.config/freeplane/1.12.x` | `zpdev` (Dock/Spotlight `ZPlane.app`, terminal, `bb metamap` through it), agent sessions | 1.13.4 (fork) | 2026-12-19 10:23 |
| `~/Library/Application Support/freeplane/1.12.x` | the product's `just dev` / `just open` / `just zplane` (its `justfile` defaults `XDG_CONFIG_HOME` to Application Support) | 1.13.4 (fork) | 2026-12-19 12:14 |

The ZPlane running at measurement time (started 12:14:25) had
`-Dorg.freeplane.userfpdir=/Users/durant/Library/Application Support/freeplane`,
i.e. it was started by `just dev`. So two ZPlane profiles were live the same
day; the decision above makes that one.

`~/Library/Application Support/Freeplane` and `.../freeplane` are the same
directory (same inode: macOS paths are case-insensitive). Older comments in
this repo called it the stock app's profile; it never was. The stock app
writes `~/.freeplane`.

## Which launcher uses which profile

| launcher | profile | how |
|---|---|---|
| `/Applications/Freeplane.app` (stock) | `~/.freeplane/1.12.x` | the app's own default |
| `bin/zpdev` (alias `zpdev`; old `fpdev`), `~/Applications/ZPlane.app` | `${XDG_CONFIG_HOME:-~/.config}/freeplane/1.12.x` | `freeplane.sh` (`userfpdir="${XDG_CONFIG_HOME:-$HOME/.config}/freeplane"`); the Dock app has no shell environment, so `~/.config` |
| `bb metamap` (started by `zpdev` when `FP_CUSTOMIZATIONS_DIR` is set) | the same as `zpdev` | inherits `zpdev`'s environment |
| the product's `just dev` / `just open` / `just zplane` | `~/Library/Application Support/freeplane/1.12.x` **today** | its `justfile` exports `XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/Library/Application Support}"`; to be changed (below) |
| the Guix package `freeplane` (Linux) | `${XDG_CONFIG_HOME:-~/.config}/freeplane/1.12.x` | `freeplane.sh`, see `home/common.scm` |

## The merge and the `zplane` link (2026-12-19, done)

With both ZPlanes closed, the Application Support profile was merged into `~/.config/freeplane/1.12.x` (per file, the
newer copy won; "permit scripts to run other programs" kept off). Backups of both:
`~/Repos/AGENTS/SAVED/freeplane-profiles-merge-2026-12-19/`. The Application Support copy is left in place, unused
once the product's `justfile` stops pointing at it.

`~/.config/freeplane/zplane` is a link to `1.12.x`, so the profile can be called "zplane" without renaming it.
Freeplane itself only reads `1.12.x`: the name is the constant `Compat.CURRENT_VERSION_DIR` and names the settings
format, not the program version (1.13 keeps it and writes a `1.13.x/README.txt` saying so). Renaming the folder was
rejected: a new empty version folder makes Freeplane copy the "previous" one from `org.freeplane.old_userfpdir`, which
`freeplane.sh` sets to `~/.freeplane`, the stock app's ProtonDrive profile (`UserPropertiesUpdater`).

## How to check

```sh
# Which profile each running Freeplane/ZPlane uses (read-only):
ps -axo pid=,args= | grep '[o]rg.freeplane.userfpdir' \
  | sed -E 's/^ *([0-9]+) .*-Dorg\.freeplane\.userfpdir=([^-]*).*/\1 \2/'

# Which program last wrote each profile:
for d in ~/.freeplane ~/.config/freeplane "$HOME/Library/Application Support/freeplane"; do
  printf '%s: ' "$d"; grep -m1 freeplane_version "$d/1.12.x/logs/log.0"
done

# Whether the interactive shell sets XDG_CONFIG_HOME (expected: empty):
zsh -ic 'echo "[$XDG_CONFIG_HOME]"'
```

## Still to do, outside dot_files

1. **The product's `justfile`** (`freeplane-customizations`): stop defaulting
   `XDG_CONFIG_HOME` to `~/Library/Application Support` in `dev` and `open`,
   so `just dev` lands on `~/.config/freeplane` like `zpdev`. A product stage.
   The same stage switches its `bb.edn` icon path from
   `~/.cache/fpdev/freeplane-dev-512.png` to `~/.cache/zpdev/zplane-512.png`;
   until then `zpdev` keeps writing the old path too.
2. **The one-time merge** of Durant's two live ZPlane profiles
   (`~/Library/Application Support/freeplane/1.12.x` into
   `~/.config/freeplane/1.12.x`), done by hand by the coordinator with both
   ZPlanes closed (each rewrites `auto.properties` on exit). `bin/xdg-unsplit`
   (`make xdg-unsplit`, `TOOLS=freeplane/1.12.x`) is one way to do the copy.
3. After both: remove `~/Library/Application Support/freeplane` once nothing
   writes it.
