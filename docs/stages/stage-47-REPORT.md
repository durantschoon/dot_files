# Stage 47 report: `make install-agent-skills`

Status: DONE

- Branch: `stage-47-agent-skills-install`
- Launch SHA (base): `9e65146d82549d7415a48976b60f6465a66133a5` (`git merge-base --is-ancestor` exit 0, tree clean at start)
- Host: `minius` (`hostname` printed `minius`)
- Not pushed (the coordinator merges).

## Needs probes (all exit 0)

    git --version                   git version 2.56.1
    python3 --version               Python 3.12.0   (pyenv shim)
    /usr/bin/python3 --version      Python 3.9.6
    zsh --version                   zsh 5.9 (arm64-apple-darwin26.0)
    ls agents/skill-lock.json bin/skill-audit     both listed

Make: `/usr/bin/make`, GNU Make 3.81.

## `make -n apply` checksum (text never printed)

    before the first edit:  47b4a957b2b7927495e240c651e83b89f54cd1da
    at the end:             47b4a957b2b7927495e240c651e83b89f54cd1da

Both from the same checkout, `make -n apply 2>/dev/null | shasum`. Equal.

## Checklist

- [x] `bin/skill-install` (new, `#!/usr/bin/python3`, stdlib only, 3.9-compatible): `sources`, `plan`, `apply`; `ALLOWED_SOURCES` constant; fetch URL rebuilt from the constant; validation before any network contact; git isolation always (harness rewrite only under `SKILL_INSTALL_HARNESS`); `git` resolved once to an absolute path; depth-1 fetch by commit; blobless clone plus `--full-history` walk (500 max) for entries with no commit; extraction only through `git ls-tree -r -z -l` and `git cat-file --batch`; caps from `ls-tree -l` sizes before writing; case-fold/NFC collision check; symlink containment; `O_CREAT|O_EXCL|O_NOFOLLOW`; forced 0644/0755; re-hash before the rename; staging/backups/lock in `<dest>/../.skill-install/`; stale-lock removal and exit 75; same-filesystem check; `--replace` with backup and restore; harness guard exit 64; the three fault hooks; the skill-audit note; never writes the baseline.
- [x] `tree_id` / `local_tree_id` in plain Python; `local_tree_id` lstat's every entry (it recurses with `os.listdir` + `os.lstat` and does not use `os.walk` at all), so a symlink to a directory is hashed as a link.
- [x] Makefile: `SKILL_PYTHON ?= $(or $(wildcard /usr/bin/python3),python3)`, `install-agent-skills`, `plan-agent-skills`, `check-agent-skills-tests` (not in `make check`), help lines, and the hook in `apply` as a Make-level `$(if $(filter 1,$(INSTALL_AGENT_SKILLS)),...)` line placed before the `check-cloud-dirs` line, which stays last. A failure prints `WARNING: ...` and does not fail `apply`. No hook in `apply-wayland` / `apply-ewm` (stated in the docs).
- [x] `docs/AGENT-SKILLS.md` (new).
- [x] `tests/agent-skills/install-smoke.zsh` (new), tests 1-21, scratch HOME, local bare fixtures with `uploadpack.allowAnySHA1InWant=true` and `uploadpack.allowFilter=true`, no network.
- [x] `tests/tasks/no-job-word.allow`: not touched, no line needed (gate passes with the new files untracked and staged).
- [x] Did not run `make apply`, any `make setup-*` / `make install-*`, `make check-tasks-tests`, `launchctl`, or any agent.

## Gates: baseline vs final

| Gate | Base (`9e65146`) | Final |
|---|---|---|
| `make check` | exit 0, `==> all checks passed` | exit 0, `==> all checks passed` |
| `make check-shell` (inside `make check`; skips Python by shebang) | `64 sh/bash/dash scripts in bin/ checked, 33 other files skipped`; `0 error-level findings (22 warning(s) reported, not fatal)` | `64 ... checked, 34 other files skipped` (the new Python script is the 34th); `0 error-level findings (22 warning(s) ...)` |
| `python3 -m py_compile bin/skill-install` | n/a (file absent) | exit 0 (3.12.0) |
| `/usr/bin/python3 -I -m py_compile bin/skill-install` | n/a | exit 0 (3.9.6) |
| `make check-agent-skills-tests` | target absent; the test file run directly: `install-smoke: 32 passed, 104 failed` | three runs: `install-smoke: 136 passed, 0 failed` each, exit 0 |
| `zsh tests/tasks/no-job-word.zsh` | exit 0, `no-job-word: ok (115 allowlist lines)` | exit 0, `no-job-word: ok (115 allowlist lines)` |
| `tests/tasks/hibernate-smoke.zsh` | not run | not run (see Deviation 12) |

Verbatim tail lines, final `make check`:

    ==> check-shell: 64 sh/bash/dash scripts in bin/ checked, 34 other files skipped
    ==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)
    ==> all checks passed

Verbatim, final test runs:

    run 1 rc=0 install-smoke: 136 passed, 0 failed
    run 2 rc=0 install-smoke: 136 passed, 0 failed
    run 3 rc=0 install-smoke: 136 passed, 0 failed

Installer output for test 9 in the final run (scratch paths removed):

    Bad_Key                      refused: bad name (want ^[a-z0-9][a-z0-9._-]{0,63}$)
    absolute                     refused: skillPath is absolute
    badsrc                       refused: source not in the allowed list
    badtype                      refused: sourceType is not github
    badurl                       refused: sourceUrl is not https://github.com/proggarapsody/bitbottle.git
    dash                         refused: skillPath has a component starting with -
    dotdot                       refused: skillPath has a . or .. component
    nonhex                       refused: skillFolderHash is not 40 lowercase hex
    notskill                     refused: skillPath does not end in /SKILL.md
    alpha                        installed
    big                          refused: over the size cap (22020110 > 20971520 bytes)
    casecoll                     refused: paths collide after case-folding or normalisation: README.md, readme.md
    glink                        refused: unsupported entry: sub (mode 160000)
    many                         refused: over the file-count cap (2002 > 2000)
    nomatch                      refused: no commit with this folder hash
    tampered                     refused: hash mismatch
    summary: 0 ok, 1 installed, 0 differs, 15 refused, 0 failed
    new skills show as NEW in `bin/skill-audit check` until you have read them and added their hashes to the baseline

## The new tests at the base

Run once at the base with the final test file (`bin/skill-install` absent, `Makefile` at the base): 136 assertions, **104 red, 32 green**.

Per enumerated test (red / green at base):

    1: 1/0   2: 3/3   3: 6/1   4: 5/0   5: 12/0   6: 6/2   7: 5/0   8: 2/2   9: 18/0  10: 1/2
    11: 2/3  12: 4/2  13: 1/1  14: 5/0  15: 4/1   16: 8/3  17: 0/1  18: 7/4  19: 6/1   20: 2/2  21: 6/4

Green at the base, as the prompt expected: `15 plain make -n apply contains no skill-install text` and `17 names under ~/.agents/skills and ~/.claude/skills, and the lock, unchanged`.

Also green at the base, and why (none of these alone proves the installer works; each is paired with a red assertion in the same test):

- Fixture controls that prove a test is not vacuous: `6 control: default history simplification hides the side commit`, `6 control: --full-history shows it`, `11 control: the hostile env rule wins in plain git`, `11 control: the hostile ~/.gitconfig rule wins in plain git`, `11 control: without them the harness rule reaches the fixture`, `12 control: git archive with that HOME does run the filter` (this reproduces the measured hazard: `git archive` ran the scratch smudge filter named by the skill's `.gitattributes`).
- "Nothing happened" assertions, trivially true when the program does not exist: `2 plan: --dest unchanged`, `2 plan: lock unchanged`, `2 plan: git never called`, `3 plan: git never called`, `8 second apply: nothing changed`, `8 second apply: git never called`, `10 git never called`, `10 nothing created`, `12 the filter never ran`, `13 the marker it would write never appeared`, `16 differs: --dest unchanged`, `16 after-backup fault: --dest as before`, `16 after-backup fault: no extra backup left`, `18 after-extract fault: --dest exactly as before`, `18 after-extract fault: lock released`, `18 a live lock: nothing installed`, `18 a live lock is left in place`, `19 harness without --dest: scratch HOME untouched`, `20 real lock: --dest still empty`, `20 real lock: git never called`, `21 symlinked --dest: nothing beside the link`, `21 plan on a missing --dest: not created`, `21 cross-device: nothing written`, `21 cross-device: git never called`.

Red at the base (all 104):

    1 sources prints exactly the three allowed sources
    2 plan: every entry ok | 2 plan: rootskill ok | 2 plan: exit 0
    3 plan: unchanged copy is ok | absent skill is missing | changed file is differs | executable bit alone is differs | stray folder is not in lock | exit 1 when anything differs
    4 local_tree_id equals git (exec, symlinks, dir symlink, nested, .gitignore, empty dir) | local_tree_id equals git for the a-b / a.b / a/ ordering | tree_id_from_files equals git for the a-b / a.b / a/ ordering | control: plain name order gives a different id (the case is real) | tree_id of nothing is git's empty tree
    5 apply: installed | exit 0 | installed folder hashes to the lock | files are 0644 or 0755 | run.sh is 0755 | directories are 0755 | nothing group-writable (umask 000) | files 0644 or 0755 under umask 000 too | symlinks kept as links | prints the skill-audit note | no staging left behind | nothing scratch inside --dest
    6 apply: older of two commits installed | it is the matching (older) content | hist hashes to the lock | commit behind a merge found | merged content is the side version | exit 0
    7 skills/SKILL.md installs as <dest>/<key> | no folder named after skillPath's directory | key synced refused | key agent-templates refused | exit 1
    8 second apply: all ok | second apply: exit 0
    9 good entry still installed | source not allowed | sourceUrl not exact | sourceType not github | skillPath with .. | skillPath absolute | skillPath component starting with - | skillPath not ending /SKILL.md | bad key | non-hex hash | hash matching no commit | tampered: commit tree differs from the lock | gitlink entry | case-colliding paths | over the file-count cap | over the size cap | only the good entry is in --dest | exit 1
    10 disallowed source refused
    11 install succeeds despite hostile insteadOf rules | installed content is the harness repository's
    12 skill with filter/export attributes installs | hash matches | export-ignore file present | export-subst not applied
    13 run.sh was installed executable
    14 relative link leaving the folder refused | absolute link refused | links inside the folder kept | and hash correctly | refused ones not installed
    15 make -n apply INSTALL_AGENT_SKILLS=1 runs the installer before check-cloud-dirs | INSTALL_AGENT_SKILLS=1 from the environment works too | the hook names install-agent-skills | make -n install-agent-skills runs <python> -I .../bin/skill-install apply
    16 differs: left untouched and said so | differs: exit 1 | --replace: installed | --replace: verified copy in place | --replace: old folder in .skill-install/backups/ | --replace: exit 0 | after-backup fault: reported | after-backup fault: exit 1
    18 after-extract fault: reported as failed | after-extract fault: no staging directory remains | a live lock refuses a second run (exit 75) | a dead lock is removed with a note | and the run proceeds | and exits 0 | lock released afterwards
    19 --only limits the run | --only installs only that one | --only unknown name exits 64 | --replace unknown name exits 64 | harness without --dest: plan exits 64 | harness without --dest: apply exits 64
    20 real lock: 38 missing | real lock: exit 0
    21 symlinked --dest: installs at the real path | symlinked --dest: staging beside the real path | plan on a missing --dest: missing | apply creates a missing --dest | cross-device: refused | cross-device: exit 1

### Mutation check (not required; done to see the tests bite)

Each weakening applied to a copy of the final installer, suite run, original restored (`cmp` equal). Every one turned at least one assertion red:

    keep inherited GIT_* variables            -> 11 install succeeds despite hostile insteadOf rules (and 1 more)
    drop GIT_CONFIG_GLOBAL=/dev/null          -> 11 (same two)
    drop --full-history                       -> 6 commit behind a merge found, and others
    descend into a symlink to a directory     -> 2, 3, 4 local_tree_id ... and others
    no fchmod (umask 077)                     -> 5 files are 0644 or 0755, 5 run.sh is 0755
    sort a directory without the trailing /   -> 2, 3, 4 and others
    no symlink containment check              -> 14 relative / absolute link refused, refused ones not installed
    no collision check                        -> 9 case-colliding paths

## `git diff 9e65146 --stat` (before adding this report)

     Makefile                             |  25 ++
     bin/skill-install                    | 809 +++++++++++++++++++++++++++++++++++
     docs/AGENT-SKILLS.md                 | 173 ++++++++
     tests/agent-skills/install-smoke.zsh | 583 +++++++++++++++++++++++++
     4 files changed, 1590 insertions(+)

plus `docs/stages/stage-47-REPORT.md` (this file) in the same commit.

## Deviations

1. **Extra lock validation.** Besides what the prompt lists, `skillPath` is refused for a `.` component and for a control character or a backslash (a newline would corrupt the `cat-file --batch` input). No real lock entry is affected (test 20: 38 `missing`, 0 refused).
2. **Extra git hardening** beyond the listed options: `--literal-pathspecs` (a folder starting with `:` is not pathspec magic), `--no-replace-objects` and `GIT_NO_REPLACE_OBJECTS=1`, `GIT_ATTR_NOSYSTEM=1`, `-c core.attributesFile=/dev/null`, `-c core.fsmonitor=false`, `-c gc.auto=0`, `-c maintenance.auto=false`, `-c fetch.recurseSubmodules=false`, `LC_ALL=C`; scratch repositories are bare and created with `git init --template=` (no template hooks or config). `credential.helper=` is passed empty to reset any helper list.
3. **Two hash checks.** At the chosen commit, `git rev-parse <commit>:<folder>` must equal the lock (fast refusal, `hash mismatch`); then the tree id is recomputed in Python from the `ls-tree` modes/names and the raw `cat-file` bytes and must also equal it; then the written folder's `local_tree_id` must equal it (`hash mismatch after extraction`). The prompt asks for the Python computation; the git check is an addition, never a substitute.
4. **`apply` exits 1 when an entry `differs`.** The prompt says exit 1 "if any entry was refused or failed" and describes `differs` as "refused and named"; I read `differs` as a refusal for the exit status, matching `plan`.
5. **Run lock mechanics.** The lock is a temporary directory holding the `pid` file (pid and UTC start time) renamed into `lock/` atomically, rather than `mkdir lock` then writing the pid, so a second run never sees a lock without a pid. A `pid` file that cannot be read is treated as stale. The lock and `.skill-install/` are only created when an `apply` has something to install: an all-`ok` `apply` (test 8) creates nothing. `plan` takes no lock.
6. **Exit codes not named in the prompt:** 65 for an unreadable lock or one without a `skills` object; 64 for any usage error (argparse's default 2 is overridden), for an unknown `--replace` name (like `--only`), and for a `--dest` that exists and is not a directory.
7. **Cross-device handling.** The filesystem check runs on the nearest existing ancestors of `<dest>` and of `.skill-install`, before `--dest` or `.skill-install` is created, and again after `.skill-install/stage` exists. A failure there refuses every entry that had work in that run (test 21: nothing written, git never called).
8. **`plan` output details.** `not in lock` leaves out the names `bin/skill-audit` skips, and is not printed under `--only`. Output format is `<name padded to 28> <status>` plus a `summary:` line.
9. **Test 5** installs twice, under `umask 000` and `umask 077`, so "forced modes" and "not group-writable" are both tested against a umask that would break them (one more assertion than a single run).
10. **Controls added to tests 4, 6, 11 and 12** (listed above), so that the fixture is shown to trigger the behaviour each test guards against.
11. **Base run repeated twice.** The first base run used a scratch directory named `skill-install-smoke.*`; scratch HOME appears in `make -n apply` output, so test 15's plain-case assertion went red for that reason alone. I renamed the prefix to `agent-skills-smoke.*` and reran the base. After adding the second umask assertion (Deviation 9) I reran the base a third time, by moving the installer aside and restoring the base `Makefile` from `git show HEAD:Makefile`, then restoring both (`cmp` equal). The numbers above are from that last run, with the final test file. Note also: I wrote the installer before the first base run (it was moved aside for every base run); the Makefile was not edited until after the first base run.
12. **`tests/tasks/hibernate-smoke.zsh` not run.** The prompt allows it only if it cannot touch the live tmux server. It uses its own `TMUX_TMPDIR` and a bare `kill-server`; I did not verify how it treats an inherited `TMUX` variable, so by the prompt's "if in doubt, skip it" I skipped it. Its known two reds are pre-existing.
13. **Help lines** went at the end of the "Bootstrap and Native Setup" block of `help-text`; no existing help section lists the skill targets.
14. **Scratch files of mine outside the worktree:** logs and the hazard demonstration in `/tmp/s47/` (a throwaway repository with my own smudge filter, which confirmed that `git archive` runs a filter named in a tree's `.gitattributes`). `python3 -m py_compile` wrote two `.pyc` files into `bin/__pycache__/` (already present and ignored); I deleted those two files.

## Reads beyond the listed files

- `docs/stages/README.md` (the stage 45 retro section, as the launch message required).
- `tests/tasks/no-job-word.zsh` (its header) and `tests/agent-permissions-smoke.sh` (its first 40 lines) for house test style.
- `Makefile` recipes for `apply`, `check`, `check-shell`, `check-radicle-tests` and the help block (repo files).
- Names, never contents, under `~/.agents/skills` and `~/.claude/skills`: only inside test 17, as a checksum of the sorted names. Never printed.
- `make check` read live state through its named exceptions (`launchctl print` in three checks, `bin/agent-permissions --check`), run twice (base and final).
- `make -n apply` was run under a scratch HOME inside test 15 and once more by me while debugging that test; the text was never printed into this report.

No environment value or token was printed.

## Open questions

1. **Finder metadata.** `local_tree_id` skips nothing, so a `.DS_Store` (or any editor file) inside an installed skill makes it `differs` and blocks a quiet reinstall. `bin/skill-audit` skips `.DS_Store`, `__pycache__` and `.git` inside skills. Should the installer ignore the same names when classifying? I did not, because the tree id is then no longer git's.
2. **Backups are never pruned.** `.skill-install/backups/` grows with each `--replace`.
3. **No argument passthrough in make.** `make install-agent-skills` takes no `--only` / `--replace`; those need `bin/skill-install` directly (with `/usr/bin/python3 -I`).
4. **An entry with no commit costs a full blobless clone** of the source each time it is missing (9 runpod entries in the real lock). Fine for a reinstall; slow if run often.
5. **The lock's `version` field is not checked.** A future lock version with other semantics would be validated entry by entry only.
6. **`--replace` between its two renames:** a kill there leaves the skill missing from `<dest>` and its old copy in `backups/`. A later `apply` reinstalls the locked version; the backup stays. Documented, not automated.
7. **Default for `make apply`**: whether it should set `INSTALL_AGENT_SKILLS=1` is the coordinator's decision (listed in the prompt's live steps).

## For the coordinator's live steps

What they must check (none of it was done here):

- `make plan-agent-skills` on minius: expect 38 `ok`, exit 0, and no git process (it runs none).
- One real install into a scratch `--dest` of a pinned skill and of an unpinned one (for example `wizard` and `runpod-migrate`) from the real GitHub sources: both `installed`, `bin/skill-install plan` on that scratch dest says `ok`, and nothing appears under `~/.agents` (staging goes beside the scratch dest).
- A doctored lock entry (a changed `skillFolderHash`, a different `source`, a `sourceUrl` with another host) is refused.
- On each other machine, with Durant's yes: which Python `SKILL_PYTHON` picks (`/usr/bin/python3` or `python3`), and whether that Python is 3.9 or newer.

Machines not covered: only minius was used. The other machines (the Guix ones, Termux, the OrbStack container) have not been seen; in particular nothing here ran on a host without `/usr/bin/python3`.

Things only a real GitHub fetch can settle:

- Rate limits for an unauthenticated clone and fetch (the installer passes no credentials).
- History depth: whether 500 commits of folder history is enough for every unpinned entry, and how long the blobless clone takes.
- A source that force-pushed away a pinned commit: GitHub may still serve it by SHA for a while (`commit not fetchable` expected only once it is gone).
- Whether old upstream objects pass `transfer.fsckObjects` in a full blobless clone, or turn into refusals.
- GitHub's by-SHA depth-1 behaviour for a commit not at a branch tip, under protocol v2.
- Whether Codex or the `skills` CLI load dot-prefixed folders under `~/.agents/skills`. (Staging is outside that directory, so the installer itself never leaves one there.)

## Attempt 2

Status: DONE

Added as a second commit on top of `6045554` (not amended). The text above this section is attempt 1 and has not been changed.

### The defects (found by the fresh reviewer of attempt 1)

1. **Key and hash validation bypass.** `KEY_RE` and `HEX40_RE` were used with `re.match` and a pattern that ended in `$`. In Python, `$` also matches before a trailing newline. The reviewer measured that a lock key `evil<newline>` passed `validate()` and installed a folder whose name ended in a newline, and that a `skillFolderHash` or `commit` with a trailing newline also passed `validate()`. Those two then failed later, at the mismatch stage or the fetch, instead of in validation.
2. **Symlink containment was only lexical.** Each symlink was checked on its own text. The reviewer's fixture, `chain/a/b/x -> ../..` plus `chain/y -> a/b/x/../../outside`, installed. `y` is lexically `outside`, inside the folder, but after following `x` its `realpath` was two levels outside the skill folder. The coordinator ruled that "resolves inside the folder" means after following every other symlink in the folder.

### The fix (`bin/skill-install`)

- The patterns no longer carry `^`/`$`, and every validation match is `re.fullmatch` (`KEY_RE`, `HEX40_RE`; there are no other `re.` uses in the file, checked by `grep -n 're\.\|_RE\.'`). `validate()` also rejects a newline, carriage return or NUL in the key (reported as `bad name`) and in `source`, `sourceUrl`, `sourceType`, `skillPath`, `skillFolderHash` and `commit` (`<field> contains a newline or NUL`). The field check runs before the hex checks, so a hash with a trailing newline is now refused as `skillFolderHash contains a newline or NUL`.
- New `check_link_resolution(files)`. It runs in `read_folder` after all blobs are read, before the Python tree-id check and before anything is written. It builds a virtual tree from the listing (directories from the path prefixes, files, and symlinks with their targets) and walks each symlink's target one component at a time. Any symlink met on the way is expanded where it stands, relative to the directory being walked. `..` at the folder root is `refused: symlink resolves outside the folder`, and so is an absolute target met during expansion. More than 40 expansions per link is `refused: symlink loop (over 40 hops)`. A component that does not exist leaves the rest to be walked lexically, so a dangling link that stays inside is allowed. The earlier lexical rules (`check_link`: relative only, lexical containment) are kept and still run first.
- Output: a skill name that is not printable (for example one with a newline) is printed with `ascii()`, so a lock key cannot forge extra output lines.

### New assertions (`tests/agent-skills/install-smoke.zsh`, tests 22 and 23)

New fixtures in the first fixture repository: `pack/chain` (the reviewer's chain), `pack/loop` (`l1 -> l2`, `l2 -> l1`), `pack/inchain` (`real`, `sub/l1 -> ../real`, `sub/l2 -> l1`) and `pack/dangle` (`dang -> nothere/file`).

Run against the `6045554` installer (copied aside, then restored and compared with `cmp`): `install-smoke: 141 passed, 11 failed`. The 136 attempt-1 assertions stayed green with the new fixtures in place.

Red at the old installer (11):

    22a key with a trailing newline refused
    22a key with a trailing newline: nothing created
    22a key with a trailing newline: exit 1
    22a key with a trailing newline: git never called
    22b hash with a trailing newline refused by validation
    22b commit with a trailing newline refused by validation
    22b both refused before git is called
    22b nothing created
    23c chain escaping through another link refused
    23d symlink loop refused
    23c/d refused ones not installed

Green at the old installer (5), as expected, because the old installer already allowed these and the fix must keep allowing them: `23e in-folder chain installed`, `23e in-folder chain hashes to the lock`, `23e in-folder chain links kept`, `23f dangling in-folder link installed`, `23f dangling link kept`. The coordinator asked for every new assertion to be seen red at the old installer; (e) and (f) cannot be, because they are regression guards for behaviour that was already correct.

After the fix: `install-smoke: 152 passed, 0 failed`.

### Gates (attempt 2)

| Gate | Result |
|---|---|
| `make check` | exit 0; `==> check-shell: 64 sh/bash/dash scripts in bin/ checked, 34 other files skipped`; `==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)`; `==> all checks passed` |
| `python3 -m py_compile bin/skill-install` | exit 0 (3.12.0) |
| `/usr/bin/python3 -I -m py_compile bin/skill-install` | exit 0 (3.9.6) |
| `make check-agent-skills-tests`, three runs | `install-smoke: 152 passed, 0 failed` each, exit 0 |
| `zsh tests/tasks/no-job-word.zsh` | exit 0, `no-job-word: ok (115 allowlist lines)`. No allowlist line is needed, so the attempt-1 statement stands |
| `make -n apply 2>/dev/null \| shasum` | `47b4a957b2b7927495e240c651e83b89f54cd1da`, equal to before the first edit (text not printed) |

`git diff 6045554 --stat` before adding this section:

     bin/skill-install                    | 74 +++++++++++++++++++++++++++++++++---
     docs/AGENT-SKILLS.md                 | 17 +++++++--
     tests/agent-skills/install-smoke.zsh | 51 +++++++++++++++++++++++++
     3 files changed, 133 insertions(+), 9 deletions(-)

plus this section of `docs/stages/stage-47-REPORT.md`.

### Deviations (attempt 2)

1. The test 22b assertions accept either refusal reason for the trailing-newline hash and commit: `is not 40 lowercase hex` or `contains a newline or NUL`. The explicit newline/NUL check runs first and is the reason actually printed. Either reason proves the refusal happened in validation: git is never called (`22b both refused before git is called`).
2. The newline/NUL check also covers carriage return (`\r`), which the coordinator did not ask for.
3. Non-printable skill names are printed with `ascii()` (an addition, not requested).
4. In the virtual-tree walk, a path that continues through a regular file, or through a component that does not exist, is walked lexically from there rather than stopped. This is stricter than the kernel (which would fail with ENOTDIR/ENOENT), so it can only refuse more, never less.
5. As in attempt 1, the new fixtures were added to the existing first fixture commit, so `C1` and the hashes derived from it change between runs of the test. All of them are computed at run time.

### Open questions (attempt 2)

1. The resolver models POSIX semantics on a case-sensitive tree. On a case-insensitive destination, case-colliding names are already refused (attempt 1), so no symlink can rely on a case-folded match. I added no separate test for that.
2. `local_tree_id` and `plan` do not re-run the resolution check on an already installed folder. Only an install verifies it. A local copy that was altered to escape would show as `differs` through its hash.
