# Stage 47 — `make install-agent-skills`: reinstall skills from the lock, from three sources only, verified by folder hash

Branch: `stage-47-agent-skills-install`, based on `main` at the SHA named in the launch
message. Host: `minius` (hostname `minius`). Merges back into `main`; the coordinator
merges and does NOT push (dot_files is public).

Needs: `git --version`, `python3 --version`, `/usr/bin/python3 --version` (3.9 is the floor),
`zsh --version`, `ls agents/skill-lock.json bin/skill-audit`.

## Motivation (decided 2026-12-11, central-command `docs/DECISIONS.md` `8f26d2f`, `ps-m5ob`)

Durant: "explicit can be called by make apply ; I'd like to be able to run them from anywhere, but
technically as long as I can log into minius, I could do it from there ... let's put it on all
machines and remove the dependency ; limiting pulls from those github sources sound like a good
idea, do it." Earlier: "if we're missing the installs, we should have ~/dot_files install them and
if we need skills we should get them and put them in a generic AGENTS location".

What exists (measured 2026-12-11; re-measure, do not copy):

- The generic location is `~/.agents/skills`, the `skills` CLI's canonical directory. `~/.claude/skills`
  and other agents' directories hold links into it (28 of 49 entries in `~/.claude/skills`); some
  skills (the RunPod ones) are in `~/.agents/skills` only.
- `make snapshot-agents-skill-lock` copies `~/.agents/.skill-lock.json` to `agents/skill-lock.json`
  (tracked, public). Version 3, 38 skills, three sources: `proggarapsody/bitbottle` (28),
  `runpod/runpod-plugins-official` (9), `vercel-labs/skills` (1). 28 entries have `commit`; 9 have
  `pluginName` instead; 1 has neither. **The install folder is the lock KEY**, not the basename of
  `skillPath`'s directory: `bitbottle` has `skillPath: skills/SKILL.md`. The lock's own message says
  "skills reinstall from the sources and commits it names", but **no target reinstalls anything**.
- `skillFolderHash` is the **git tree id of the skill's folder** (the directory part of `skillPath`) at a
  commit of the source repo: for a pinned entry `git rev-parse <commit>:<folder>` reproduced it exactly.
  For an entry with no `commit`, `git log -- <folder>` found a commit whose tree equals the hash (37
  commits checked for `runpod-migrate`). All 38 installed copies on minius hash back to the lock.
- `bin/skill-audit` (read-only) hashes every installed skill against a reviewed baseline; it scans
  `~/.agents/skills` first and skips `synced`, `.trash`, `.backups`, `.system`, `agent-templates`,
  `skills-cursor`, `.DS_Store`. It does NOT skip other dot-names.
- `claude/` is a git submodule; `bin/setup-claude-skill-links` links the repo's own skills and is
  unrelated. `make apply` (Makefile near line 1809) is a live deploy target; it ends with
  `check-cloud-dirs`, which the Makefile says is last on purpose and may fail.

## The security model (read before the design)

The lock's `skillFolderHash` is the trust anchor, and git's sha1 tree id with collision detection is
accepted as that anchor; `bin/skill-audit`'s sha256 baseline is the second check, after a human has read
the skill. An allowed source does not prove the owner wrote a commit (GitHub serves a fork's commit under
the parent repo by SHA), so **a hash match is what makes an install trustworthy, not the source name**.
The installer therefore: builds its fetch URL from its own constant, never from the lock's text; ignores
the user's and the system's git configuration completely; never lets git apply attributes, filters or
smudge to skill content (a measured hazard: `git archive` ran a smudge filter named in a skill's own
`.gitattributes` from the user's global config and executed a command); and computes the hash itself in
plain Python from raw object bytes.

## The change

Four parts. **No agent link is created by default** (the lock says nothing about which agents link to
which skill, and Claude Code is not in its `lastSelectedAgents`).

### 1. `bin/skill-install` (new; `#!/usr/bin/python3`, standard library only, Python 3.9 compatible)

```
skill-install sources                     print the allowed sources
skill-install plan  [--lock F] [--dest D] [--only NAME ...]
skill-install apply [--lock F] [--dest D] [--only NAME ...] [--replace NAME ...]
```

Defaults: `--lock` is `agents/skill-lock.json` beside this script's repo, `--dest` is
`~/.agents/skills`. A symlinked `--dest` is resolved with `realpath` once and everything works on the
real path; a missing `--dest` is created (mode 0755) **by `apply` only**: `plan` never creates anything and
reports every entry as `missing` for a `--dest` that does not exist. The Makefile runs it as `<python> -I` where
`<python>` is `/usr/bin/python3` when it exists, else `python3` (on Guix there is no `/usr/bin/python3`).

**Hashing in plain Python (no git, no writes).** `tree_id(entries)` builds git's tree object bytes itself
(entries sorted by git's order, a directory sorting as `name/`; modes `100644`, `100755`, `120000` for a
symlink with the target as its content, `40000` for a directory; empty directories are ignored as git
ignores them) and returns `sha1("tree <len>\0" + bytes)`, with each blob id `sha1("blob <len>\0" +
content)`. `local_tree_id(folder)` walks a folder on disk the same way (the executable bit of the owner
decides 100755), reading files without following symlinks, and refuses sockets, FIFOs and devices. **Trap:** `os.walk` lists a symlink to a directory under `dirnames`, so check every
entry with `lstat` and treat it as a symlink, never descend into it. Test
that both equal `git rev-parse <commit>:<folder>` on fixtures with an executable script, a symlink, a
nested folder, an in-folder `.gitignore`, and a file name that sorts differently with and without a
trailing `/`.

**`plan` is local and read-only**: it never touches the network, never runs `git` and writes nothing. For
each lock entry it prints one of `ok` (installed, and `local_tree_id` equals the lock), `missing` (would
install), `differs` (installed, hash differs: a local change, would NOT be overwritten), `refused: REASON`
(validation failed). Installed skills not in the lock are listed `not in lock` and ignored. Exit 0 when
nothing is `differs` or `refused`, else 1.

**`apply`** installs each `missing` entry, only after every check below passes for that entry; one
entry's failure never stops the others, and the exit status is 1 if any entry was refused or failed.

**Validation (before any network contact for that entry; a failure is `refused`, never a warning):**

- `sourceType` is `github` and `source` is in `ALLOWED_SOURCES`, a constant at the top of the file:
  `proggarapsody/bitbottle`, `runpod/runpod-plugins-official`, `vercel-labs/skills`. `sourceUrl` must be
  exactly `https://github.com/<source>.git`, and **the URL actually fetched is rebuilt from the constant**,
  not taken from the lock. Adding a source is a code change, not a flag or an environment variable.
- the lock key (the install folder name) matches `^[a-z0-9][a-z0-9._-]{0,63}$` and is **not** one of
  `bin/skill-audit`'s skipped names (`synced`, `agent-templates`, ...): such a skill would be invisible to
  the audit. `skillPath` is relative, has no `..`, no empty component, no component starting with `-`,
  and ends in `/SKILL.md`; the source folder is its directory. `skillFolderHash` and, when present,
  `commit` are 40 lowercase hex.

**Git isolation (always, not only in production).** Every `git` call runs with a rebuilt environment:
all inherited `GIT_*` variables dropped (including `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_n`,
`GIT_CONFIG_VALUE_n`, `GIT_SSH*`, `GIT_ASKPASS`), `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`,
`GIT_TERMINAL_PROMPT=0`, `GIT_ALLOW_PROTOCOL=https`, plus `-c core.hooksPath=/dev/null`,
`-c transfer.fsckObjects=true`, `-c protocol.version=2`, no credential helper. The only exception is a
test hook: when `SKILL_INSTALL_HARNESS` is set, `SKILL_INSTALL_TEST_BASE=<file:// path>` is turned into
`-c url.<base>.insteadOf=https://github.com/` and `GIT_ALLOW_PROTOCOL=https:file`. It is read only under the
harness variable. Resolve `git` to an absolute path once at start (tests put a recording shim first on
`PATH`).

**Fetching.** With a `commit`: `git fetch --depth 1 origin <commit>` into a fresh scratch repository
under the staging directory (below). Without one: a blobless, no-checkout clone, then walk
`git log --full-history --format=%H -- <folder>` (`--full-history` is required: default history
simplification can hide the matching commit behind a merge), newest first, at most 500 commits, for a
commit whose `<commit>:<folder>` tree id equals `skillFolderHash`; none found is `refused: no commit
with this folder hash`. Then fetch that one commit at depth 1 into a fresh repository so its blobs are
local. A commit that cannot be fetched (force-pushed away) is `refused: commit not fetchable`. In every
case the tree id at the chosen commit must equal `skillFolderHash`, else `refused: hash mismatch`.
**Nothing is installed whose hash was not verified; "latest" is never used.**

**Extracting without git attributes.** Do not use `git archive`, `git checkout` or `git add`. Read the
folder with `git ls-tree -r -z -l <commit> -- <folder>` and each blob with `git cat-file --batch` (raw
bytes, no filters, no `export-ignore`, no `export-subst`). Accept only modes `100644`, `100755` and
`120000`; a gitlink (`160000`) or anything else is `refused: unsupported entry`. **Caps, checked from the
`ls-tree -l` sizes BEFORE anything is written: at most 2000 files, 20 MB in total, no path component over
255 bytes.** Refuse a path that collides with another after case-folding or Unicode NFC normalisation. A
symlink's target must be relative and, resolved lexically against its own directory, stay inside the
folder. Write files with `O_CREAT|O_EXCL|O_NOFOLLOW`, directories ourselves (refusing one that already
exists as a symlink), and **force modes to 0644 or 0755** whatever the umask (the result must not be
group-writable). Recompute `local_tree_id` of the written folder and require it to equal
`skillFolderHash` before it moves into place.

**Staging and locking live OUTSIDE the scanned directory.** All scratch work is under
`<dest>/../.skill-install/` (for the default, `~/.agents/.skill-install/`): `stage/` for extraction and
scratch repositories, `backups/` for replaced skills, `lock/` for the run lock (`mkdir`, containing a `pid`
file and the start time). `bin/skill-audit` scans `<dest>` and would report a leftover `.install-*` there
as NEW, and an agent could load a half-extracted folder. A lock whose pid is not a running process is
stale and is removed with a note; a lock whose pid is running refuses the second run (exit 75). Staging
and `<dest>` must be on the same filesystem; if not, refuse (a rename must be atomic).

**Installing.** After verification `rename` the staged folder to `<dest>/<key>` (atomic). A failure at any
step removes the staging directory for that entry and leaves `<dest>` as it was. **Never executed:**
nothing from a skill is run, imported or sourced, and no `npm`, `npx`, `pip` or the `skills` CLI is called.

**Existing skills.** `ok`: no-op, no network. `differs`: refused and named, never overwritten. With
`--replace NAME`: verify and stage the new one FIRST, then move the old folder to
`<dest>/../.skill-install/backups/<key>-<UTC stamp>`, then rename the new one in; if that last rename
fails, move the backup back and report. (Two renames are not atomic together; say so in the docs.)

**Output** is one line per skill (`ok`, `installed`, `differs`, `refused: ...`, `failed: ...`) and a final
summary with counts. After an `apply` that installed anything it prints one line: "new skills show as NEW
in `bin/skill-audit check` until you have read them and added their hashes to the baseline". It never
writes the baseline.

**Harness guard.** When `SKILL_INSTALL_HARNESS` is set and `--dest` is not given, exit 64 before doing
anything. Fault-injection hooks exist only under the harness variable:
`SKILL_INSTALL_FAULT=after-extract` (fail after extraction and before the rename),
`SKILL_INSTALL_FAULT=after-backup` (fail after the old folder moved aside) and
`SKILL_INSTALL_FAULT=cross-device` (act as if staging and `<dest>` had different `st_dev`).

### 2. `make install-agent-skills` and the opt-in hook in `make apply`

- `install-agent-skills`: runs `$(SKILL_PYTHON) -I $(CURDIR)/bin/skill-install apply`, with
  `SKILL_PYTHON ?= $(or $(wildcard /usr/bin/python3),python3)`.
- `plan-agent-skills`: runs `plan`.
- `apply` runs `install-agent-skills` as a step **placed before `check-cloud-dirs`** (which stays last)
  **only when `INSTALL_AGENT_SKILLS=1`** is set on the command line or in the environment. The condition
  must be a Make-level `$(if $(filter 1,$(INSTALL_AGENT_SKILLS)),...)`, not a shell `if`, so that unset
  `make -n apply` is unchanged. A failed install makes `apply` print a clear WARNING and continue (the
  deploy has already happened); it never fails `apply`. `apply-wayland` and `apply-ewm` get no hook; say so
  in the docs. Do NOT run `make apply`: prove both cases with `make -n apply` run from the same checkout.
- Add `check-agent-skills-tests` (not part of `make check`) and help lines.

### 3. `docs/AGENT-SKILLS.md` (new)

How it works: the location, the lock, the three sources and why, **that the hash is the anchor and a
source name is not** (the fork-by-SHA caveat), how to add a skill (install with the `skills` CLI on one
machine, review it, `make snapshot-agents-skill-lock`, commit, then run `make install-agent-skills` on each
other machine), how to update (the same, then `bin/skill-audit` shows CHANGED), what the installer refuses
and why, that `--replace` is two renames, and that acceptance stays with `bin/skill-audit` and the
baseline. No private names.

### 4. Tests

See below. The new tests go in a NEW file.

## Coordinator's live steps (NOT this stage; the executor must not do them)

After the merge: `make plan-agent-skills` on minius (expect 38 `ok`); one real install into a scratch
`--dest` of a pinned skill and of an unpinned one (for example `wizard` and `runpod-migrate`) from the
real GitHub sources; confirm the installer refuses a doctored lock entry; then, with Durant's yes, the same
on each other machine (including whether `/usr/bin/python3` or `python3` is used there), and a decision
whether `make apply` should set `INSTALL_AGENT_SKILLS=1` by default.

## Ground rules

- **Never touch live state.** Do not write anything under `~/.agents`, `~/.claude`, `~/.codex`, `~/.cursor`,
  `~/.gemini`, `~/.config`, `~/Library/LaunchAgents`; no `launchctl`; run no agent; do not run
  `make apply`, `make setup-*` or `make install-*` against the real home. Tests use a scratch `HOME`, a
  scratch `--dest` and a scratch lock.
- **Tests use no network.** Fixture repositories are local bare repositories built by the test, with
  `uploadpack.allowAnySHA1InWant=true` and `uploadpack.allowFilter=true` set in them (without these a
  by-SHA or blobless fetch from a local repository fails or is silently ignored). The three allowed hosts
  are reached through `SKILL_INSTALL_TEST_BASE`. A test that would contact github.com is a bug.
- **Reads for verification:** the repo's files, `bin/skill-audit`, `agents/skill-lock.json`, and the NAMES
  (never the contents) of entries under `~/.agents/skills` and `~/.claude/skills`. Never print an
  environment value or a token. Disclose each read beyond the listed files in the report.
- **Named exceptions to "do not read or run against the real home":** `make check` runs read-only
  `launchctl print` in three checks (`check-radicle`, `check-orbstack`, `check-tailscale`) and
  `bin/agent-permissions --check`, which reads `~/.claude` and `~/.codex`. Do not run
  `make check-tasks-tests` (it runs `launchctl` on its own test labels).
- **Host quirks.** On minius `stat` and `date` are GNU (`stat -f`, `date -j` fail), `python3` on `PATH` is a
  pyenv shim (the installer runs under `/usr/bin/python3`, 3.9.6), zsh does not word-split an unquoted
  variable, and `~/bin/<tool>` is a copy made by `make apply`, not a link. `make -n apply` output contains the
  checkout path: compare the before and after dry runs from the same checkout and never paste them.
- The report and docs are published (dot_files is public): no session, repository or worktree names, no
  private paths; skill names from the lock are fine; never paste file contents of an installed skill.
- Guardrail 3: measured facts over guesses; cite each fact (command, file and line). Guardrail 4: merged
  reports are not rewritten. No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `bin/skill-install` (new)
- `tests/agent-skills/install-smoke.zsh` and fixtures under `tests/agent-skills/` (new)
- `Makefile` only for `install-agent-skills`, `plan-agent-skills`, `check-agent-skills-tests`,
  `SKILL_PYTHON`, their help lines and the opt-in hook in `apply`
- `docs/AGENT-SKILLS.md` (new)
- `tests/tasks/no-job-word.allow` only if the new files need a line, with its reason
- `docs/stages/stage-47-REPORT.md`

Not this stage: `bin/skill-audit`, `agents/skill-lock.json`, `bin/skill-provenance`,
`bin/setup-claude-skill-links`, anything under `claude/` (a submodule).

## Enumerated tests

All in `install-smoke.zsh`, scratch `HOME`, no network, fixtures built in the test. **Run every new
assertion once at the base and report which fail.** Expected red at the base: everything about
`bin/skill-install`. Expected green at the base: the part of test 15 that says plain `make -n apply` shows
no skill call, and test 17.

1. `sources` prints exactly the three allowed sources.
2. `plan` on a fixture lock and a `--dest` holding correct copies: all `ok`, exit 0, nothing written
   (checksum of `--dest` and the lock before and after), and **`git` is never called** (the recording shim
   on `PATH` sees zero calls).
3. `plan` classifies `missing`, `differs` (a file changed; separately only an executable bit changed) and
   `not in lock`; exit 1 when any `differs`.
4. The pure-Python `tree_id` and `local_tree_id` equal `git rev-parse <commit>:<folder>` on fixtures
   (executable script, symlink, nested folders, in-folder `.gitignore`, the `a-b` / `a/` ordering case,
   an empty directory ignored).
5. `apply` installs a missing skill that has a `commit`; the installed folder's `local_tree_id` equals the
   lock, modes are 0644/0755, nothing is group-writable.
6. `apply` installs a skill with **no** `commit` (found by walking history); with two commits touching the
   folder only the one with the matching tree is used; **a fixture where the matching commit sits behind a
   merge is found** (`--full-history`).
7. The install folder is the lock key: a fixture entry whose `skillPath` is `skills/SKILL.md` installs as
   `<dest>/<key>`; a key equal to a `bin/skill-audit` skipped name is refused.
8. Idempotence: a second `apply` changes nothing and calls `git` zero times.
9. Refusals, each with its `refused:` reason, nothing installed, other entries still processed, exit 1: a
   source not in the allowed list; `sourceUrl` not exactly `https://github.com/<source>.git`; `sourceType`
   not `github`; a `skillPath` with `..`, an absolute path, a component starting with `-`, or not ending
   `/SKILL.md`; a bad key; a non-hex hash; a hash that matches no commit; a commit whose tree differs from the
   lock (**a tampered fixture**); a gitlink entry; a case-colliding pair of paths; over the file-count cap;
   over the size cap.
10. Refusal happens BEFORE any network contact: with a lock holding ONLY the disallowed-source entry, the
    `git` shim records zero calls.
11. **Git isolation:** git picks the LONGEST matching `insteadOf` prefix, so make the hostile rules longer
    than the harness rule: `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.<missing path>.insteadOf
    GIT_CONFIG_VALUE_0=https://github.com/<owner>/` and, in a scratch `HOME`, a `.gitconfig` with the same
    kind of rule. If the installer honoured either, the fetch would hit the missing path and fail; assert the
    install SUCCEEDS and the installed content equals the harness repository's. (The shim's logged argv shows
    `https://github.com/...` either way, because git applies `insteadOf` internally; do not assert on it.)
12. **No filters, no attributes:** a fixture skill whose `.gitattributes` names a `filter=` and `export-ignore`
    and `export-subst`, with a scratch global git config defining a smudge/clean filter that would write a
    marker file: the skill installs with ALL its files and the right hash, and the marker never appears.
13. A fixture skill containing a script that would write a marker file when run is installed and the marker
    never appears (nothing is executed).
14. A symlink pointing outside the folder is refused; one inside the folder is kept and hashes correctly.
15. `make -n apply INSTALL_AGENT_SKILLS=1` shows the `install-agent-skills` call before `check-cloud-dirs`;
    plain `make -n apply` contains no `skill-install` text; `make -n install-agent-skills` runs
    `<python> -I .../bin/skill-install apply`. Separately, before your first edit record
    `make -n apply | shasum` from this checkout, and again at the end: put both checksums (never the text) in
    the report; they must be equal.
16. `differs` on an installed skill: `apply` leaves it untouched and says so; with `--replace NAME` the old
    folder is under `.skill-install/backups/` and the verified one is installed; with
    `SKILL_INSTALL_FAULT=after-backup` the old folder is restored and `<dest>` is as before.
17. No live state touched: checksums (never contents) of the sorted names under `~/.agents/skills`,
    `~/.claude/skills` and of `agents/skill-lock.json` before and after the whole run; identical.
18. Atomicity and locking: with `SKILL_INSTALL_FAULT=after-extract` `<dest>` is exactly as before and no
    staging directory remains; a lock whose pid is running refuses a second run (exit 75); a lock whose pid is
    dead is removed with a note and the run proceeds.
19. `--only NAME` limits the run; an unknown name exits 64. The harness guard: `SKILL_INSTALL_HARNESS` with
    no `--dest` exits 64.
20. `plan` against the REAL lock and a scratch empty `--dest` lists 38 `missing`, touches nothing, and runs
    no `git`.
21. A symlinked `--dest` resolves to its real path; `apply` creates a missing `--dest` and `plan` does not;
    with `SKILL_INSTALL_FAULT=cross-device` `apply` refuses before writing anything.

## Definition of Done

Run each at the pinned revision FIRST and record the baseline:

- `make check` exits 0 (record any pre-existing failure by name).
- `python3 -m py_compile bin/skill-install` and `/usr/bin/python3 -I -m py_compile bin/skill-install`
  exit 0 (the latter proves 3.9 compatibility); `make check-shell` exits 0 (it skips Python; say so).
- `make check-agent-skills-tests` exits 0 and is stable over three runs.
- `zsh tests/tasks/no-job-word.zsh` exits 0.
- Known pre-existing failure, not a Block: `tests/tasks/hibernate-smoke.zsh` fails two assertions at the
  base ("the other checkout's twin is started" and "... and reported back"); run THAT file alone once at
  the end only if it can be done without touching the live tmux server (it uses its own `TMUX_TMPDIR` and a
  bare `kill-server`); if in doubt, skip it and say so.
- Commit message, exactly: `feat(skills): install-agent-skills reinstalls skills from the lock, from three sources only, verified by folder hash`

## Report (`docs/stages/stage-47-REPORT.md`)

Exact commands and output (never the `make -n apply` text), versions, the baseline, the tests seen red at
the base, every deviation and every read beyond the listed files, open questions. End with: what the
coordinator's live steps must check, the machines not covered (the others have not been seen), and the
things only a real GitHub fetch can settle (rate limits, history depth, a source that force-pushed away a
pinned commit, whether old upstream objects pass `transfer.fsckObjects` in a full blobless clone and would
turn into refusals, GitHub's by-SHA depth-1 behaviour, whether Codex or the `skills` CLI load dot-prefixed
folders under `~/.agents/skills`).

## Blocked protocol

If a case is unclear, if a test would need the network or a live file, or if the work needs a file outside
the allow-list: stop, write the report with `Status: BLOCKED`, what you tried and what you need. Commit
only the report. A pre-existing red named in the Definition of Done is not a reason to block.
