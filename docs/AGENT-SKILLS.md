# Agent skills: where they live and how they are reinstalled

Third-party agent skills (folders with a `SKILL.md`) are code that agents read
and act on, so getting them onto a machine is treated as a supply-chain step.
This page covers `make install-agent-skills` (`bin/skill-install`) and how it
fits with the lock and `bin/skill-audit`.

## The pieces

- **Location.** `~/.agents/skills/<name>/` is the canonical directory of the
  `skills` CLI. Other agents' skill directories (for example
  `~/.claude/skills`) hold links into it. The installer writes only here.
- **The lock.** `agents/skill-lock.json` is a copy of `~/.agents/.skill-lock.json`,
  made by `make snapshot-agents-skill-lock` and committed. Each entry is keyed by
  the **install folder name** (the key, not the basename of `skillPath`'s
  directory: an entry whose `skillPath` is `skills/SKILL.md` installs as
  `<dest>/<key>`). It names the `source` repository, the `skillPath` in it, a
  `skillFolderHash`, and usually a `commit`.
- **The hash.** `skillFolderHash` is the git tree id of the skill's folder
  (the directory part of `skillPath`) at a commit of the source. The installer
  computes that id itself, in plain Python, from the bytes it writes.
- **The audit.** `bin/skill-audit check` hashes every installed skill against a
  sha256 baseline that a human writes after reading the skill. That is where a
  skill is accepted; the installer never writes the baseline.

## The three sources, and why the hash matters more

The installer fetches only from the sources in `ALLOWED_SOURCES` at the top of
`bin/skill-install`:

    proggarapsody/bitbottle
    runpod/runpod-plugins-official
    vercel-labs/skills

(`bin/skill-install sources` prints them.) Those are the sources the lock
already uses. Limiting them narrows what a doctored lock could point at, but a
source name is **not** proof of anything: GitHub serves a commit that exists
only in a fork under the parent repository's URL when it is asked for by SHA.
So the anchor is the hash, not the name. Nothing is installed unless the folder
it would install hashes to the lock's `skillFolderHash`, and a lock entry is
only as trustworthy as the review that put it in the lock.

Adding a source is a code change to `ALLOWED_SOURCES`, reviewed like any other.
There is no flag or environment variable for it.

## Commands

    make plan-agent-skills       # what would happen; local, read-only, no network
    make install-agent-skills    # install what is missing
    bin/skill-install plan  [--lock F] [--dest D] [--only NAME ...]
    bin/skill-install apply [--lock F] [--dest D] [--only NAME ...] [--replace NAME ...]

The Makefile runs the script as `python3 -I` with `/usr/bin/python3` where it
exists (macOS, so not a pyenv shim) and `python3` otherwise (Guix has no
`/usr/bin/python3`). It needs Python 3.9 and the standard library only.

`plan` reads the lock and `--dest` and prints, per entry: `ok` (installed and
hashing to the lock), `missing`, `differs` (installed but hashing differently: a
local change, never overwritten) or `refused: REASON`. Folders in `--dest` that
the lock does not name are listed `not in lock` and left alone. It never runs
git, never touches the network and writes nothing; for a `--dest` that does not
exist it reports everything `missing` and does not create it. It exits 1 if
anything is `differs` or `refused`.

`apply-guix-packages` installs each `missing` entry and prints `ok`, `installed`, `differs`,
`refused: ...` or `failed: ...` per entry, then a summary. One entry's failure
does not stop the others; the exit status is 1 if any entry was refused, failed
or differs. An `ok` entry costs nothing: no git, no network.

`make apply-guix-packages` runs `install-agent-skills` near its end, before
`check-cloud-dirs`, **only when `INSTALL_AGENT_SKILLS=1`** is given on the
command line or in the environment. A failed install there prints a WARNING and
does not fail `apply-guix-packages` (the deploy has already happened). `apply-guix-desktop-gnome` and
`apply-guix-desktop` have no such hook; run `make install-agent-skills` yourself there.

The installer creates no agent links: the lock does not say which agents link
to which skill.

## Adding or updating a skill

1. On one machine, install it with the `skills` CLI as usual.
2. Read it. `bin/skill-audit check` shows it as NEW (or CHANGED for an update);
   add its hash to the baseline once you are satisfied.
3. `make snapshot-agents-skill-lock`, review the diff of `agents/skill-lock.json`,
   commit.
4. On each other machine, after pulling: `make plan-agent-skills`, then
   `make install-agent-skills`. New skills show as NEW in `bin/skill-audit check`
   there too, until that machine's baseline has them.

An update of a skill that is already installed shows as `differs`; the
installer will not overwrite it on its own. `bin/skill-install apply --replace
NAME` installs the locked version and keeps the old folder (see below).

## What it refuses, and why

Checked for each entry before any network contact (a failure is `refused`,
never a warning):

- `sourceType` other than `github`, a `source` not in `ALLOWED_SOURCES`, or a
  `sourceUrl` that is not exactly `https://github.com/<source>.git`. The URL
  actually fetched is rebuilt from the constant, never taken from the lock.
- A key, `source`, `sourceUrl`, `sourceType`, `skillPath`, `skillFolderHash` or
  `commit` containing a newline, carriage return or NUL. Every pattern below is
  matched against the whole value (`re.fullmatch`): in Python `$` also matches
  before a trailing newline, so `evil<newline>` would otherwise pass as a key.
- A key that is not `[a-z0-9][a-z0-9._-]{0,63}` (the whole key), or one of the names
  `bin/skill-audit` skips (`synced`, `agent-templates`, ...): a skill there would
  never be audited.
- A `skillPath` that is absolute, contains `..`, `.`, an empty component, a
  component starting with `-`, a control character or a backslash, or does not
  end in `/SKILL.md`.
- A `skillFolderHash` or `commit` that is not 40 lowercase hex.

Then, against the fetched objects:

- `commit not fetchable` (for example force-pushed away), `no commit with this
  folder hash` (an entry without `commit` whose folder history, newest first and
  at most 500 commits, has no matching tree), `hash mismatch`.
- `unsupported entry`: anything but a regular file, an executable file or a
  symlink (a submodule, for one).
- Over 2000 files, over 20 MB in total, or a path component over 255 bytes,
  checked from the listing before anything is written.
- Two paths that are equal after case-folding or Unicode NFC normalisation
  (they would land on one file on macOS).
- A symlink that is absolute, or that leaves the skill's folder when its target
  is resolved **after following the other symlinks in the folder**, not only
  lexically. Before anything is written, each target is walked component by
  component over a virtual tree of the folder; a symlink met on the way is
  expanded where it stands (`a/b/x -> ../..` makes `y -> a/b/x/../../outside`
  two levels outside, so `y` is refused), `..` at the folder root is an escape,
  and more than 40 expansions is a loop and refused. A link through components
  that do not exist is walked lexically, so a dangling link that stays inside
  is kept.
- Staging and `--dest` on different filesystems (the final rename must be
  atomic).

## How it fetches and writes

- Every git call runs with all inherited `GIT_*` variables dropped, the global
  and system git configuration switched off (`GIT_CONFIG_GLOBAL=/dev/null`,
  `GIT_CONFIG_NOSYSTEM=1`), https only, no prompts, no hooks, no credential
  helper, and `transfer.fsckObjects` on. Your own `insteadOf` rules, filters and
  credentials do not apply.
- With a `commit`: a depth-1 fetch of that commit into a fresh scratch
  repository. Without one: a blobless clone, a `--full-history` walk of the
  folder's history for the commit whose folder tree matches the hash, then a
  depth-1 fetch of that commit. "Latest" is never used.
- Content is read with `git ls-tree` and `git cat-file --batch`, as raw bytes.
  `git archive`, `git checkout` and `git add` are not used, because they apply
  `.gitattributes`: a skill's own attributes file can name a filter, and git
  will run that filter's command from your configuration.
- Files are created exclusively, without following symlinks, with modes forced
  to 0644 or 0755 whatever the umask. The written folder is hashed again and
  must equal the lock before it is renamed into `<dest>/<key>`.
- Nothing from a skill is run, imported or sourced; no `npm`, `npx`, `pip` or
  `skills` CLI is called.

## Scratch space, backups and the run lock

All scratch work lives beside the skills directory, not in it:
`<dest>/../.skill-install/` (for the default, `~/.agents/.skill-install/`), with
`stage/` for extraction, `backups/` for replaced skills and `lock/` for the run
lock. Inside `<dest>` a half-extracted folder could be loaded by an agent, and
`bin/skill-audit` would report it as NEW.

A failure at any step removes that entry's staging directory and leaves
`<dest>` as it was. A second `apply-guix-packages` while one is running exits 75; a lock left
by a process that is gone is removed with a note.

`--replace NAME` verifies and stages the new folder first, then moves the old
one to `.skill-install/backups/NAME-<UTC stamp>`, then renames the new one in.
**These are two renames and not atomic together**: if the second fails, the
backup is moved back and the failure is reported; if the process is killed
between them, the skill is missing from `<dest>` and its old copy is in
`backups/`. Backups are never deleted by the installer.

## Tests

`make check-agent-skills-tests` (`tests/agent-skills/install-smoke.zsh`) runs
the installer against local bare repositories standing in for the three
sources, with a scratch `HOME` and `--dest`, and no network. The test hooks
(`SKILL_INSTALL_TEST_BASE`, `SKILL_INSTALL_FAULT`) are read only when
`SKILL_INSTALL_HARNESS` is set, and with that variable set the installer
refuses to run without an explicit `--dest`.
