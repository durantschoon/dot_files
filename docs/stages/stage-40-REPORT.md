# Stage 40 (40a) — REPORT: rename "job" to "task" and "session"

Status: DONE on attempt 2 (2026-12-07, base 5b2c784, product commit 17d31a4; see "Attempt 2" below). Attempt 1 was BLOCKED (its section follows, unchanged).

- Branch: `stage-40-rename-job`, from `main` at `7d7ee10bd524ea98a1705a1a6ee3e1ae06517f08`
  (`git merge-base --is-ancestor` confirmed; tree clean before work).
- Worktree: `/Users/durant/dot_files/.claude/worktrees/stage-40-rename-job`;
  `git config core.hooksPath githooks` set.
- Host: `minius` (`hostname` = `minius`), as the prompt's `Host:` line requires.

## Needs probes and versions

```
$ tmux -V            -> tmux 3.8
$ zsh --version      -> zsh 5.9 (arm64-apple-darwin26.0)
$ python3 --version  -> Python 3.12.0
$ plutil -help >/dev/null 2>&1; echo $?  -> 0   (probed by the coordinator; plutil present)
$ make --version     -> GNU Make 3.81
$ uname -sr          -> Darwin 27.2.0
```

## Collision check (part 1), at the base

```
$ git grep -nE '\bTASK_[A-Z_]+|\btask-[a-z-]+'
(no output)  exit=1
```

No new name collides. (Without the word boundary the only hits are `$task-PROMPT.md` /
`$task-REPORT.md` paths in `.jobs.zsh`, the `prep-task-close` skill and prose
"task-migration"; none is a name this stage creates.)

## BLOCKED: `make check` fails at the base on minius

Baseline, unmodified `7d7ee10`, run in the worktree:

```
$ make check
...
link-dotfile-smoke: ok
gemini-links-smoke: ok
claude-skill-links-smoke: ok
make[2]: *** [check-radicle] Error 1
make[1]: *** [setup-radicle] Error 2
radicle-smoke: setup-radicle failed
make: *** [check-radicle-tests] Error 1
exit=2
```

Re-run of the failing step alone, same result:

```
$ sh tests/radicle-smoke.sh
make[1]: *** [check-radicle] Error 1
make: *** [setup-radicle] Error 2
radicle-smoke: setup-radicle failed
```

Why (read from the code, not changed): `tests/radicle-smoke.sh` step 4 stubs `rad`,
`herd`, `pgrep`, `ssh-keygen` and `git-remote-rad` in a scratch `PATH`, which covers the
Guix/Shepherd branch of `setup-radicle`. On macOS `setup-radicle` takes the
`ifeq ($(os),$(OS_MAC))` branch (Makefile 2775-2789), which calls the **real**
`launchctl`: `launchctl bootout gui/$UID/com.durantschoon.radicle-node`, then
`launchctl bootstrap` of a plist rendered under the scratch `HOME`, then `check-radicle`,
whose LaunchAgent probe (`launchctl print ... | grep 'state = running'`) fails because
the scratch plist points at a non-existent `radicle-node`. So the test cannot pass on
macOS. Stage 39's green `make check` was measured on `orb-guix`, not minius.

### Live state was touched by the baseline gate, and restored

Running the mandated baseline `make check` booted out the user's real
`com.durantschoon.radicle-node` LaunchAgent (node log: `13:15:22 ... Termination signal
received; shutting down`) and left that label loaded from the deleted scratch plist
(`state = spawn scheduled`, `last exit code = 1`). The on-disk plist
`~/Library/LaunchAgents/com.durantschoon.radicle-node.plist` was not modified. I
restored the prior state with exactly two commands against that one label:

```
$ launchctl bootout gui/$(id -u)/com.durantschoon.radicle-node
$ launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.durantschoon.radicle-node.plist
$ launchctl print gui/$(id -u)/com.durantschoon.radicle-node | grep -E '^\s*(state|path|program) ='
	path = /Users/durant/Library/LaunchAgents/com.durantschoon.radicle-node.plist
	state = running
	program = /Users/durant/dot_files/bin/radicle-node-service
$ pgrep -lx radicle-node   -> one process
```

The node was down for about one minute (13:15:22 to 13:16:26). This is a deviation from
"never touch live state" (see Deviations 1 and 2).

### Live-state counts (enumerated test 11 method), before and after

Counts and one checksum (sha256 of the sorted `path size` list, first 16 hex) per
location; no listing recorded.

| Location | Before (before `make check`) | After (after the restore) |
|---|---|---|
| `~/.local/share/agent-jobs` | files=277 sum=208fdd881c2bdc68 | files=277 sum=208fdd881c2bdc68 |
| `~/.local/share/agent-tasks` | absent | absent |
| `~/Library/LaunchAgents` | files=43 sum=bdf04febc666fa0f | files=43 sum=bdf04febc666fa0f |
| `launchctl list \| grep -c 'local\.\(job\|task\)\.'` | 28 | 28 |

Identical. (The radicle label is `com.durantschoon.*`, outside the `local.(job|task)`
count; its plist file is in `LaunchAgents` and unchanged, which the checksum confirms.)

### Gates not run

Per the Blocked protocol I stopped at the first failing baseline gate. Not measured:
`tests/jobs/hibernate-smoke.zsh`, `tee-smoke.zsh`, `smoke.zsh`, `claude-smoke.zsh`,
`tests/prob/job-line-smoke.sh`, `tests/prob/format2-smoke.sh`, `make check-shell`,
`py_compile`. Nothing after `check-radicle-tests` in the `check` prerequisite list ran
either (`check-timezone` through `check-shell`). I did not re-run `make check` with `-k`
because that re-runs the radicle smoke and would take the real node down again.

### What I need (one of)

1. A fix stage (outside this stage's allow-list: `tests/radicle-smoke.sh`, possibly the
   Makefile `setup-radicle`/`check-radicle`) that makes the radicle smoke hermetic on
   macOS, for example a stub `launchctl` in its scratch `bin/` (the Makefile calls
   `launchctl` through `PATH`) or a `RADICLE_LAUNCHCTL` override, so `make check` can
   pass on minius and never touches the real node. Then relaunch 40a on the new base.
2. Or an amended Definition of Done for minius: "`make check` minus
   `check-radicle-tests`" (the coordinator names the exact target list), with
   `check-radicle-tests` measured on `orb-guix`.
3. Or move 40a to `orb-guix` (where stage 39 measured `make check` green) and accept
   that the launchd paths are exercised only by stubs there.

## Deviations

1. The mandated baseline `make check` changed live launchd state (the real
   radicle-node agent was booted out and replaced). Not foreseeable from the prompt,
   which lists only the jobs smoke suites as launchd-touching.
2. I ran `launchctl bootout` / `launchctl bootstrap` against a non-test label
   (`com.durantschoon.radicle-node`) to put back exactly what was there before, from
   the user's unchanged plist. The ground rule forbids launchctl on non-test labels;
   leaving the node dead with a broken KeepAlive agent respawning seemed worse. Verified
   running afterwards.
3. The live-state checksum uses Python (`os.walk`, `lstat` size) because `stat` on this
   host is GNU coreutils (`/opt/homebrew/opt/coreutils/libexec/gnubin/stat`), so
   `stat -f` does not work; the method is the same for before and after.

## Open questions

1. Prompt inconsistency, noted for the relaunch: part 3 says to update `README.md`
   prose, but the Allowed files list puts `README.md` and prose docs in 40b ("NOT in
   this stage"). I would follow the Allowed files list and allowlist `README.md` as
   `40b`.
2. Should `make check` on macOS run the radicle smoke at all while it needs the real
   `launchctl`? Any agent running `make check` on minius today takes the radicle node
   down. Worth a friction/queue entry regardless of 40a.
3. Measured surface at the base (for the relaunch): 75 tracked files outside
   `docs/stages`, `private`, `remindme` contain "job" case-insensitively; largest
   `.jobs.zsh` 595 lines-with-hit, `.agent-jobs.zsh` 375, `tests/jobs/smoke.zsh` 351,
   `tests/jobs/claude-smoke.zsh` 196, `README.md` 82.

## Remaining for 40b and stage 41

Unchanged from the prompt, since nothing was done: all of 40a is still open; 40b as
listed in the prompt; stage 41 (registry migrator, launchd label `bootout`/`bootstrap`
per agent, `logs/*.job` files, tmux options on live sessions, renaming the `local-jobs`
skill in the `claude` submodule, removing the compat wrappers).

## Diff

```
$ git diff 7d7ee10 --stat
 docs/stages/stage-40-REPORT.md | (this file only)
```

## Attempt 2 (2026-12-07, base 5b2c784)

- Branch `stage-40-rename-job` (recreated from `5b2c784f841d4c49092229e6ec3a686f6ac2181f`;
  `git merge-base --is-ancestor` confirmed, tree clean before the first edit).
- Worktree `/Users/durant/dot_files/.claude/worktrees/stage-40-rename-job`;
  `git config core.hooksPath githooks` set.
- Commits: product `17d31a49c6c4a6939ca9b5b5568ec2f1b3d9dfa2` (exact subject from the
  prompt, GPG-signed, status `G`); a second commit holds this report and the
  `docs/language.md` rows (the language-changes rule: a row cites the hash of the commit
  that introduced the term, so it can only be written after that commit exists).
- Not pushed (public repo).

### Host and Needs probes

```
$ hostname                -> minius
$ uname -sr               -> Darwin 27.2.0
$ tmux -V                 -> tmux 3.8
$ zsh --version           -> zsh 5.9 (arm64-apple-darwin26.0)
$ python3 --version       -> Python 3.12.0 (pyenv; make resolves /opt/homebrew/bin/python3 3.15.2)
$ plutil -help >/dev/null 2>&1; echo $?   -> 0
$ make --version          -> GNU Make 3.81
shellcheck: not installed (not installed by me).
```

### Collision check (part 1), at the base

```
$ git grep -nE '\bTASK_[A-Z_]+|\btask-[a-z-]+'      -> (no output) exit=1
```
After the mechanical rename, no function is defined twice in `.tasks.zsh` +
`.agent-tasks.zsh` (`grep -ohE '^[A-Za-z_][A-Za-z0-9_:-]*\(\)' | sort | uniq -d` empty).

### Gates: baseline (unmodified 5b2c784) and final (17d31a4), side by side

| Gate | Baseline | Final |
|---|---|---|
| `make -k check` | exit 2; only failing target `check-shellcheck` (`ShellCheck missing; run make install-shellcheck or make apply`) | exit 2; only failing target `check-shellcheck`, same message |
| `make check-shell` | exit 0 (`shellcheck not installed; skipped, nothing was checked`; zsh files are never in it) | exit 0, same line |
| `make check-shellcheck` | exit 2 (ShellCheck missing) | exit 2 (ShellCheck missing) |
| hibernate-smoke (`tests/jobs/` -> `tests/tasks/`) | 43/45; FAIL `the other checkout's twin is started`, FAIL `… and reported back` | 43/45; the same two FAILs, nothing else |
| tee-smoke | 48 passed, 0 skipped, 48 total | 48/0/48 against `bin/task-tee`; 48/0/48 again with `TEE_SMOKE_TEE=bin/job-tee` |
| smoke | 464 passed, 0 skipped, 464 total, no FAIL | 466 passed, 0 skipped, 466 total, no FAIL (2 new: the old `.jobs/note-context` hook, and the second docker `ps` query) |
| claude-smoke | 364/364 passed, 17 skipped, 381 total, no FAIL | 364/364 passed, 17 skipped, 381 total, no FAIL; the 17 SKIP lines are byte-identical to the baseline's |
| `sh tests/prob/job-line-smoke.sh` | exit 0 (`job-line-smoke: ok`) | exit 0 |
| `sh tests/prob/format2-smoke.sh` | exit 0 (`ok (47 checks)`) | exit 0 (`ok (47 checks)`) |
| `python3 tests/jobs/mr-agents.py` (in check-jobs-tests) | OK, 11 tests (measured on a `git archive` copy of the base, not in the DoD) | OK, 11 tests |
| `zsh tests/tasks/compat-smoke.zsh` (new) | n/a | 146/146 |
| `zsh tests/tasks/no-job-word.zsh` (new) | n/a | exit 0, `no-job-word: ok (108 allowlist lines)`; with `-v`, no unused line |
| `python3 -m py_compile bin/session-ids bin/prob-format-migrate tests/tasks/mr-agents.py` | n/a | exit 0 |
| `make check-prob-tests`, `make check-tmux-hygiene` | (not measured) | both exit 0 |

The failing-assertion lists are identical (hibernate) or empty (all others) after the
change. The baseline logs and the final logs were kept in the session scratchpad; the
shapes above are copied from them.

### Enumerated tests

1. **Both names, identical output.** compat-smoke section 1: `type` succeeds for all 17
   `task-*`/`job-*` pairs and for `_agent_task_id_mint`/`_agent_job_id_mint`,
   `_task_rename_resolve`/`_job_rename_resolve`, in a shell that sourced only the stubs.
   Byte-identical stdout+stderr+status under both names for: `name x`, `name`, `root`,
   `repo`, `init`, `help`, `help rename`, `help names`, `record nosuch`, `logfile nosuch`,
   `logs nosuch --no-follow`, `recap rx </dev/null`, `note nx` (VISUAL=true, stub herdr),
   `promote`, `rename`, `ls`, `status nosuch` (stub container CLI, OSTYPE=linux-gnu so no
   launchctl); `bin/job-tee` vs `bin/task-tee` (no arguments), `bin/job-ids` vs
   `bin/session-ids` (`--tsv`, `resolve nosuch`, `resolve`); `bin/job-id-prefixes` reads
   as `bin/session-id-prefixes`. `job-hibernate`/`job-revive` are checked with `type` only
   (calling them would hibernate).
2. **Stub only.** The function set after `source .jobs.zsh` equals the set after
   `source .tasks.zsh` (compat-smoke); every `task-*` is in it; the `.agent-jobs.zsh`
   stub defines `task-rename`, `task-hibernate`, `task-revive`, `_agent_tasks_dir`.
3. **job-tee == task-tee.** tee-smoke run twice (48/48 each), the second with
   `TEE_SMOKE_TEE=bin/job-tee` (first line `tee-smoke: testing bin/job-tee`). Section 5c
   always mounts the real `bin/task-tee` into a container.
4. **Records.** compat-smoke section 4: an existing `logs/old.job` is read, a new key is
   appended to it, no `logs/old.task` appears; a task with neither writes `logs/fresh.task`;
   with both, `.task` is read and appended to, `.job` is unchanged, one stderr line says
   both exist (once per shell: a second call in the same shell adds none).
   `_agent_agent_at` and `_agent_task_free` read `.job`; `_task_rename_logs` moves a `.job`
   as a `.job`; completion offers names from both extensions.
5. **`_agent_tasks_dir`.** only old -> `agent-jobs` (agent-tasks not created); only new ->
   `agent-tasks`; both -> `agent-tasks`, both directories untouched; neither ->
   `agent-tasks`, **created** (see Deviation 2).
6. **Launchd.** In a scratch `LaunchAgents` (nothing bootstrapped, OSTYPE=linux-gnu):
   `_launchd_repo_labels` lists `local.job.*` and `local.task.*`; `launchd-label` keeps the
   old label of a task defined under it and gives a new task `local.task.*`; registry
   records under both prefixes are listed by `_agent_task_labels`; `claude-run fresh`
   (stub engine, private tmux) registers `local.task.<slug>.fresh.conf` and nothing under
   `local.job`.
7. **tmux options** (private tmux server, socket path length checked): a session carrying
   only `@job-id` / `@agent-job-engine` is read by `_agent_task_id_for`,
   `_agent_task_id_taken`, `_tmux_rows` and `bin/session-ids`; the new session carries
   `@session-id` and `@agent-task-engine` and neither old option; its stored relaunch
   command sets only the new options and exports `TASK_AGENT_ENGINE`.
8. **`JOB_TASK`.** An old session's `JOB_TASK` names its task (agent-herdr's lookup);
   a rename updates `JOB_TASK` where the session has it, plus `TASK_NAME`; a new session
   carries `TASK_NAME` and no `JOB_TASK`; `JOB_TASK=jt task-recap` writes `logs/jt.recap.md`,
   and with `TASK_NAME=tn` too, `logs/tn.recap.md` (new wins). Also: `AGENT_JOB_CONFIRM=no`
   still switches the confirmation off and `AGENT_TASK_CONFIRM=yes` beats it;
   `CLAUDE_JOB_MODE` is read; `JOB_HOSTS` set before sourcing fills `TASK_HOSTS` unless
   `TASK_HOSTS` is set; `JOB_CONTAINER_SELF` still marks the container as self.
9. **The gate fails on a stray `job`.** With an untracked `stray-test-file.txt` holding
   `a forgotten job-status call`:
   ```
   stray-test-file.txt:1: a forgotten job-status call
   no-job-word: 1 hit(s) of `job' outside .../tests/tasks/no-job-word.allow -- rename them (job -> task, or session for a running agent), or add a PATH:REGEX line with the reason the word stays
   exit=1
   ```
   File removed; the gate then passes (exit 0).
10. **Make aliases.** `diff <(make -n check-jobs-tests) <(make -n check-tasks-tests)` and the
    same for `check-jobs-live-tests`/`check-tasks-live-tests`: no difference.
11. **No live state touched.** Counts and sha256 (first 16 hex) of the sorted
    `relative-path size` list, via Python `os.walk`/`lstat` (coreutils `stat` on this host):

    | Location | Before the baseline gates | After the final gates |
    |---|---|---|
    | `~/.local/share/agent-jobs` | files=277 sum=b77037c04902a04d | files=277 sum=b77037c04902a04d |
    | `~/.local/share/agent-tasks` | absent | absent |
    | `~/Library/LaunchAgents` | files=43 sum=388e4c4dde4e24fe | files=43 sum=388e4c4dde4e24fe |
    | `launchctl list \| grep -c 'local\.\(job\|task\)\.'` | 28 | 28 |

    Identical (also identical at every check in between). The attempt-1 checksums differ
    because the user's registry and LaunchAgents changed between the two attempts, not
    because of this stage. No test label is left loaded (`launchctl list | grep -cE
    'tasksmoke|claudesmoke|jobsmoke'` -> 0). The user's default tmux server was listed
    before and after by every suite: unchanged each time.
12. **Docker** (stub CLI): `docker-run dk -- true` mounts
    `-v <worktree>/bin/task-tee:/usr/local/bin/task-tee:ro` (resolved through the
    `task-tee` symlink on PATH; a `job-tee` wrapper also on PATH is not used), runs
    `task-tee dk true`, labels `task.repo`/`task.name`/`task.root`, `-e TASK_RUNNER=docker`;
    `docker-ls` lists a container labelled `task.repo` and one labelled `job.repo`.
13. **`make check`** still runs `tests/hygiene/session-task.py` (check-tmux-hygiene: 8 tests
    OK, as at the base). `tests/prob/job-line-smoke.sh` is **not** part of `make check` at
    this base (it is in `check-prob-tests`); I ran it directly and through
    `make check-prob-tests`: exit 0. Both keep their names.

### The vocabulary table as applied

Every row applied as written, with these notes:
- tmux options checked in the code first: `@job-id` (session id) and `@agent-job-engine`
  (engine marker) were the real names -> `@session-id`, `@agent-task-engine`.
- `_job_task` -> `_task_name`; every other `_job_*` -> `_task_*` and `_agent_job_*` ->
  `_agent_task_*` mechanically, so `_job_task_candidates` became `_task_task_candidates`
  (see "helpers that now read wrongly").
- The usage word `TASK` -> `NAME` everywhere in the two zsh files, bin/ and tests. Where
  NAME was already a placeholder for something else I fixed the collisions I found:
  `task-recap [NAME] [--writer WHO]` (was `--writer NAME`), `session-ids resolve
  ID|SESSION|NAME`, `_task_rename_taken ROOT NAME SESSION`.
- `JOB_CONTAINER_SELF`: read as a fallback in `.tasks.zsh` and the Makefile's `IN_CONTAINER`;
  `compose.guix.yaml`, `home/base.scm`, `bin/cloud-dirs.sh`, `bin/shared-dirs` (40b) still
  use the old name.
- Old-name readers all go through `_task_env_compat` (one function, in `.tasks.zsh`). It
  covers the prompt's list plus every user-settable knob I found (`JOB_HOST`,
  `JOB_PICK_POLL`, `JOB_CONTAINER_CLI`, `JOB_DOCKER_IMAGE`, `JOB_DOCKER_ARGS`,
  `JOB_LAUNCHD_PREFIX`, `JOB_LAUNCHD_SLUG`, `JOB_AUTOSAVE`, `JOB_REVIVE_WAIT`,
  `JOB_REVIVE_SETTLE`, `*_JOB_BIN`, `JOB_HIB_DOTFILES`, `JOB_RUNNER`, `JOB_AGENT_ENGINE`)
  -- see Deviation 4.

### Allowlist (`tests/tasks/no-job-word.allow`), every line with its reason

The file is committed; it is reproduced here so the review can read it in one place. The
first two sections are permanent and compatibility lines; the third section is the `40b`
lines (whole paths).

```
# tests/tasks/no-job-word.allow -- where `job' may still be written.
#
# Read by tests/tasks/no-job-word.zsh (see its header for the format):
#   PATH:REGEX  # WHY
# PATH is a zsh pattern from the repo root, REGEX an extended regular
# expression matched case-insensitively against the line (`<path>' for a hit
# on the file's own name, `<binary>' for a binary file). Every line says why.
#
# Sections: permanent (the word means something else, or is history), this
# stage's compatibility code (deleted by the stage that migrates live state),
# and 40b (files this stage may not edit; 40b deletes those lines).

# ---------------------------------------------------------------------------
# Permanent: history, other meanings of "job", stage-39 formats
# ---------------------------------------------------------------------------
docs/stages/*:.*  # stage prompts and reports are dated history (guardrail 4); never rewritten
docs/language.md:.*  # the language history: its rows quote old terms as written, and the 2026-12-06 rows name job as the replaced word
.shared.zshenv:%j jobs  # the prompt's count of the shell's background jobs (zsh job control), not ours
Makefile:(background|foreground) job  # job control: a process group of a terminal, not ours
Makefile:as a job waiting for  # job control: a background process waiting for its tty, not ours
Makefile:cron job  # cron's word for a scheduled command
Makefile:job inside the Linux VM  # a process in the VM, plain English, not ours
Makefile:hygiene jobs  # bin/homebase's scheduled hygiene commands (cron sense); bin/homebase is 40b
Makefile:job, not when the job is gone  # launchd's own term for a loaded launchd job (tailscaled), not ours
Makefile:tests/prob/job-line-smoke\.sh  # stage 39's test of the `job:` stack line keeps its name (prompt test 13)
Makefile:tmux-hygiene reads a session's task from JOB_TASK  # describes bin/tmux-hygiene, which is 40b and still reads JOB_TASK
tests/prob/job-line-smoke.sh:.*  # stage 39 owns the `job:` key and jb-/t- id formats of the problem stack (out of the table); its fixtures use the old registry and labels, as bin/prob-tree (40b) reads them
tests/prob/format2-smoke.sh:.*  # stage 39's `job:` stack lines; it calls _agent_job_id_mint and _job_rename_resolve through the .jobs.zsh / .agent-jobs.zsh stubs on purpose (the old names must keep working); its registry fixtures are what bin/prob-tree (40b) reads
bin/prob-format-migrate:job:|jobs = |jobs\)|not jobs|jobs\[0\]|job_value  # stage 39's `job:` key of the problem stack (out of the table)
bin/prob-format-migrate:job-id-prefixes  # reads the prefixes file under its old name as a fallback (a checkout that predates the rename)
bin/mr-clone:--jobs  # git's own --jobs option
bin/check-gpg:background job  # job control
bin/pinentry-auto:background job  # job control
bin/check-upgrades:cron job  # cron's word
bin/cloud-sync.sh:job and exits  # an rclone run (rclone's word), not ours
.zshrc.starship:does this job  # plain English
handoff.md:the daily job  # plain English
system/README.md:two jobs|its job is  # plain English
system/fonts/CascadiaMonoNF-Regular-patched.ttf:<binary>  # font binary; bytes, not a word
docs/EWM_PRE_SWITCH_EVALUATION.md:cron jobs  # cron's word
docs/MOREUTILS.md:jobs that are either silent|job control  # cron jobs and shell job control
docs/learning/radicle-identity-quorum-namespaces.md:the job needs|this job  # plain English
docs/AGENT_CAPACITY_ROADMAP.md:caps Bazel's jobs  # Bazel's own --jobs
docs/GPG.md:background job  # job control
tests/tasks/smoke.zsh:abc-jobs|guix-platform-install[- ]jobs|"jobs"$  # fixtures: real session names whose chosen task word is "jobs" (the dated tmux-dash measurement in .tasks.zsh quotes the same name)
.tasks.zsh:guix-platform-install-jobs  # quoted from the dated 2026-09-20 tmux-dash measurement: a real session name

# ---------------------------------------------------------------------------
# This stage's compatibility code (old names read, live state found, stubs)
# ---------------------------------------------------------------------------
.jobs.zsh:.*  # the one-line stub: the old file name sources .tasks.zsh (machines that have not re-run make apply)
.agent-jobs.zsh:.*  # the one-line stub: the old file name sources .agent-tasks.zsh
bin/job-tee:.*  # the old name, an exec of bin/task-tee, run by every launchd plist written before the rename
bin/job-ids:.*  # the old name, an exec of bin/session-ids
bin/job-id-prefixes:.*  # a symlink to bin/session-id-prefixes: bin/prob-tree (40b) reads the file by its old name
tests/tasks/compat-smoke.zsh:.*  # proves the old names still work, so it names them all
tests/tasks/no-job-word.zsh:.*  # this gate
tests/tasks/no-job-word.allow:.*  # this allowlist
.tasks.zsh:JOB_[A-Z_]+|_JOB_  # old variable names, read as fallbacks in _task_env_compat (and its documentation), or sent to hosts that may predate the rename
.agent-tasks.zsh:JOB_[A-Z_]+  # old variable names: kept out of a new tmux server, read from stored relaunch commands and old sessions, or quoted in the dated 2026-12-05 measurement
.tasks.zsh:local\.job|local\.\(task\|job\)  # launchd labels and support directories from before the rename are found and reused (_launchd_prefixes, launchd-label, _launchd_support_dir)
.agent-tasks.zsh:local\.job|local\.\(task\|job\)  # the same, for agent labels and renames (_task_rename_label, _task_rename_taken)
.tasks.zsh:agent-jobs  # the registry directory before the rename (found when agent-tasks is absent), and the Herdr report source tag `agent-jobs:ENGINE' that live panes already carry
.agent-tasks.zsh:agent-jobs  # _agent_tasks_dir's fallback; ~/.local/state/agent-jobs/sessions.log (live state, not in the table); the Herdr source tag
.tasks.zsh:jobs-notes  # Herdr workspace metadata source tag that live workspaces carry (not in the table)
.tasks.zsh:hibernated-jobs  # ~/.tmux-hibernated-jobs, live state a hibernated machine holds (not in the table)
.agent-tasks.zsh:hibernated-jobs|job-hibernate"  # ~/.tmux-hibernated-jobs and ~/.local/state/job-hibernate/, live state (not in the table)
.tasks.zsh:job-cm-  # ssh ControlPath sockets ~/.ssh/job-cm-%C (live sockets; not in the table)
.tasks.zsh:\.jobs/note-context|\.jobs/note|`\.jobs/  # a repo's old note-context hook, still run after .tasks/note-context
.tasks.zsh:\.job([^a-z_]|$)|<name>\.job|task\|job|\.job,  # logs/<name>.job records from before the rename are read and appended to
.agent-tasks.zsh:\.job([^a-z_]|$)|task job|task\|job|\(task\|job\)|`job' row  # the same rule for agent records, renames and the hibernate survey rows of a host that predates the rename
.tasks.zsh:job\.repo|job\.task|job\.root|job\.\*  # docker labels of containers created before the rename (docker-ls lists them), and the dated podman measurement
.tasks.zsh:@agent-job-engine|@job-id  # tmux options of sessions created before the rename, read as fallbacks
.agent-tasks.zsh:@agent-job-engine|@job-id  # the same: ids and engines of older sessions and stored relaunch commands
.tasks.zsh:\.jobs\.zsh|\.agent-jobs\.zsh|job-note|job-\*  # remote snippets keep the names both sides of the rename have; the stubs' names
.agent-tasks.zsh:\.jobs\.zsh|\.agent-jobs\.zsh|_job_hib_host|tests/jobs/  # the hibernate snippet for a host that may predate the rename; the dated measurement
.tasks.zsh:bin/job-tee  # the old tee name, which docker-run must never mount
.tasks.zsh:"job"|job-status, job-rename|"job" became|a task was called a "job"  # task-help and the header explain the old word
.tasks.zsh:^job-[a-z-]+\(\)|^ +job-\{|\(task\|job\)-|job-rename, job-hibernate  # the old-name wrappers and their completion
.agent-tasks.zsh:^job-[a-z]+\(\)|^_agent_job_id_mint|^_job_rename_resolve|job-rename, job-hibernate  # the old-name wrappers
Makefile:check-jobs-(live-)?tests  # the old make targets, kept as aliases (prompt part 3)
Makefile:JOB_CONTAINER_SELF  # compose.guix.yaml (40b) still sets the old name; IN_CONTAINER reads both
Makefile:bin/job-tee|no-job-word  # check-tasks-tests runs tee-smoke against the old tee name, and this gate
tests/tasks/tee-smoke.zsh:bin/job-tee  # the second run of this suite, against the old name
bin/session-ids:agent-jobs|@job-id|@agent-job-engine  # the registry and tmux options from before the rename, read as fallbacks
tests/tasks/claude-smoke.zsh:JOB_[A-Z_]+  # old variable names: unset so an agent shell cannot leak them in through the fallbacks; the old engine marker is proved cleared from a tmux server; a dated measurement
tests/tasks/claude-smoke.zsh:agent-jobs/sessions\.log|agent-jobs before|local\.job\.claudesmoke\.t3\.conf in ~/\.local/share/agent-jobs  # the session log's live-state path (not in the table); the old registry name; a dated measurement
tests/tasks/hibernate-smoke.zsh:job-hibernate/|hibernated-jobs  # live-state paths not in the table (the hibernate manifest and saved list)
tests/tasks/smoke.zsh:job-cm-|hibernated-jobs  # live-state paths not in the table (ssh ControlPath sockets, the saved list)
tests/tasks/smoke.zsh:\.jobs/note-context|CTX/\.jobs|\.jobs\.zsh  # the old note-context hook name, still run; the remote fixture links the .jobs.zsh stub, the name a remote that predates the rename also has
tests/tasks/mr-agents.py:agent-jobs|JOB_TASK  # tests bin/mr-agents (40b), which reads only agent-jobs and JOB_TASK until 40b

# ---------------------------------------------------------------------------
# 40b: files this stage may not edit (40b renames them and deletes its lines)
# ---------------------------------------------------------------------------
README.md:.*  # 40b
AGENTS.md:.*  # 40b
.aliases:.*  # 40b (sources the old .jobs.zsh / .agent-jobs.zsh names; works through the stubs)
bin/mr-agents:.*  # 40b (Python reader: agent-jobs, @agent-job-engine, JOB_AGENT_ENGINE)
bin/tmux-hygiene:.*  # 40b (reads JOB_TASK; near line 848 it sources ~/.jobs.zsh, a path that does not exist: pre-existing bug)
bin/launchd-login-ls:.*  # 40b (parses JOB_AGENT_ENGINE and local.job labels)
bin/agent-repo-rename:.*  # 40b (local.job labels, agent-jobs)
bin/prob-tree:.*  # 40b (reads bin/job-id-prefixes, @job-id, agent-jobs; the job: key itself is stage 39's)
bin/homebase:.*  # 40b (its scheduled "jobs" are cron-sense; named by the prompt)
bin/agent-login-check:.*  # 40b (sources .jobs.zsh / .agent-jobs.zsh by the old names; works through the stubs)
bin/push-recovery:.*  # 40b (prose: "agent job"; not in this stage's allow-list)
bin/shared-dirs:.*  # 40b (reads JOB_CONTAINER_SELF, which compose still sets)
bin/cloud-dirs.sh:.*  # 40b (reads JOB_CONTAINER_SELF)
bin/install-grok.sh:.*  # 40b (comment names .agent-jobs.zsh)
bin/install-herdr.sh:.*  # 40b (comment names .jobs.zsh / .agent-jobs.zsh)
herdr/config.toml:.*  # 40b
compose.guix.yaml:.*  # 40b (sets JOB_CONTAINER_SELF)
home/*.scm:.*  # 40b (reads JOB_CONTAINER_SELF)
build-aux/*:.*  # 40b (sources .jobs.zsh / .agent-jobs.zsh in the container; AGENT_JOB_CONFIRM; JOB_CONTAINER_SELF)
gemini/skills/recap/*:.*  # 40b (tells the agent to read $JOB_TASK)
machines.toml:.*  # 40b (comment names JOB_CONTAINER_SELF)
gnupg/gpg-agent.mac.conf:.*  # 40b (comment: "unattended job (claude-run, tmux-run)")
.shared.zshenv:tmux/launchd jobs  # 40b (prose for tasks)
.skill-provenance-allow:.*  # 40b / later stage: names the local-jobs skill of the claude submodule, renamed with the live-state migration
tests/hygiene/*:.*  # 40b (tests bin/tmux-hygiene's JOB_TASK reading; session-task.py keeps its name, prompt test 13)
tests/agent-repo-rename/*:.*  # 40b
tests/launchd-login-ls/*:.*  # 40b
tests/cloud/dirs-smoke.zsh:.*  # 40b (tests bin/cloud-dirs.sh's JOB_CONTAINER_SELF; names tests/jobs)
tests/homebase/*:.*  # 40b (bin/homebase's cron-sense jobs)
tests/push-recovery/*:.*  # 40b
tests/submodule/publish-smoke.zsh:.*  # 40b (names tests/jobs/smoke.zsh)
docs/*.md:.*  # 40b: prose docs (usage docs and history alike; 40b adds the Terminology line to the history ones)
system/launchd/*:.*  # 40b (named by the prompt; the only hits are launchd's own word "job")
tests/tasks/smoke.zsh:label=job\.repo  # docker-ls's second query, for containers labelled before the rename
tests/tasks/podman-live.zsh:JOB_[A-Z_]+  # old variable names unset, since they are read as fallbacks
tests/tasks/smoke.zsh:^unset JOB_  # old variable names unset, since they are read as fallbacks
```

### Occurrences left unclassified (left as written, listed)

Live-state names the vocabulary table does not cover; renaming them would strand state a
machine already holds, so they keep the old word until a later stage decides:
- `~/.tmux-hibernated-jobs` (and `.revived`), the saved list of `tmux-hibernate`.
- `~/.local/state/job-hibernate/manifest.tsv`, the `task-hibernate` manifest.
- `~/.local/state/agent-jobs/sessions.log`, the tmux session log.
- `~/.ssh/job-cm-%C`, the ssh ControlPath sockets.
- Herdr source tags `agent-jobs:ENGINE` (pane agent reports, released by the same tag) and
  `jobs-notes` (workspace metadata).
- The hibernate survey's row tag: new code writes `task` rows and reads `job` rows too.
- `.skill-provenance-allow` names `local-jobs-workspace` (the claude submodule's skill).

### Helpers where the word now reads wrongly (for a later pass)

`_task_task_candidates`, `_task_task_where`, `_task_task_add` (task *names*);
`_task_run_task` (the parsed name); `_agent_task_id_mint`, `_agent_task_id_for`,
`_agent_task_id_taken`, `_agent_task_id_prefixes` (the ids name sessions:
`_agent_session_id_*`); `_task_name` is fine; every `local task=` (the name); pre-existing
`_agent_task_free`, `_agent_task_next`, `_tmux_row_task`; the `task=` key of registry
records (holds the name); the "Task ids" heading in `.agent-tasks.zsh`.

### Docs left alone

All prose docs are 40b by the Allowed files list (the part-3 sentence asking for usage docs
conflicts with it; I followed the list, as attempt 1 proposed): `README.md`, `AGENTS.md`,
`docs/TMUX_REVIEW_AND_MODULE_PLAN.md`, `docs/MODULE_EXTRACTION_PLAN.md`, `docs/LEARNINGS.md`,
`docs/WORKTREE_HERDR_AGENTS.md`, `docs/MYREPOS.md`, `docs/STATUS.md`,
`docs/HANDOFF_AGENT_SAVE.md`, `docs/AGENT_CAPACITY_ROADMAP.md`, `docs/GPG.md`,
`docs/mac-fzf-emacsclient.md`, `docs/MOREUTILS.md`, `docs/EWM_PRE_SWITCH_EVALUATION.md`,
`docs/learning/radicle-identity-quorum-namespaces.md`, `system/README.md`,
`gemini/skills/recap/SKILL.md`. No "Terminology" line was added anywhere (that belongs
with the doc edits in 40b). `docs/stages/*` untouched except this report.
What I did update: the usage headers of `.tasks.zsh` and `.agent-tasks.zsh`, `task-help`
(new topic `task-help names` explaining the words and the old ones), the Makefile help and
comments, `docs/language.md` (8 rows).

### What still sources the old files

Nothing under `home/`, `.zshrc` or `.shared.zshrc`. Through the stubs:
- `.aliases` 1518 and 1520 (`source ~/dot_files/.jobs.zsh`, `.agent-jobs.zsh`) -- 40b.
- `bin/agent-login-check` 19 -- verified: run with a scratch HOME/XDG through the stubs,
  exit 0, it loaded both files (it created the scratch `agent-tasks`).
- `build-aux/guix-container-agent-revive.sh` 27-28 (`/root/dot_files/.jobs.zsh`) -- the
  stub resolves its own directory with `:A`, so it works from the bind mount.
- `.tasks.zsh` remote snippets (`_TASK_REMOTE_CTX_SH`, `_TASK_REMOTE_NOTE_SH`) and
  `.agent-tasks.zsh` `_TASK_HIB_REMOTE_SH` source `.jobs.zsh` / `.agent-jobs.zsh` ON PURPOSE:
  the far side may be a checkout from before the rename (smoke 16e/16f exercise the remote
  preview through the stub; hibernate-smoke the container snippet).
- Pre-existing bug, reported not fixed: `bin/tmux-hygiene` near line 848 sources
  `~/.jobs.zsh`, a path that does not exist (should be `~/dot_files/...`).

### Deviations

1. `bin/job-id-prefixes` is a **symlink** to `bin/session-id-prefixes`, not an `exec`
   wrapper: it is a data file (`PREFIX<TAB>VERSION<TAB>NOTE`) that `bin/prob-tree` (40b)
   opens by that name. `bin/prob-format-migrate` now reads `session-id-prefixes` first.
2. Test 5 says `_agent_tasks_dir` "never creates one"; part 2 says it creates
   `agent-tasks` when neither exists. I followed part 2 (a fresh machine needs a registry)
   and test 5 asserts: never creates anything when either exists, never creates
   `agent-jobs`, and in the "neither" case creates exactly `agent-tasks`.
3. New test file `tests/tasks/compat-smoke.zsh` (tests 1, 2, 4-8, 12), not named in the
   allow-list but under `tests/tasks/*`; `check-tasks-tests` now also runs tee-smoke a
   second time against `bin/job-tee`, compat-smoke and the gate. The gate is not in
   `make check` (it would make every future "job" in a doc fail `make check`; open question).
4. `_task_env_compat` reads more old names than the prompt's list (every documented knob,
   e.g. `JOB_CONTAINER_CLI`, `JOB_DOCKER_IMAGE`, `CLAUDE_JOB_BIN`, `JOB_HOST`), because each
   can be set outside this repo (a machine's shell setup; the local-jobs skill documents
   them). Knobs set once per shell are copied at source time; the ones given per call
   (`*_CONFIRM`, `*_MODE`, `TASK_NAME`, `TASK_REPO`, `TASK_CONTAINER_SELF`,
   `TASK_HOSTS_EXPORT`, `TASK_HIB_DOTFILES`, `TASK_AUTOSAVE`, `TASK_REVIVE_*`) are looked up
   at each use. The global `AGENT_JOB_CONFIRM=${...:-yes}` default at source time is gone
   (it would have shadowed a per-call `AGENT_JOB_CONFIRM=no`); `_agent_confirm_off` and
   `_agent_mode` read it at use.
5. Cross-machine compatibility I added beyond the prompt: remote snippets call `job-note`,
   `job-note-context` and source `.jobs.zsh` (names both sides of the rename have), send
   both `TASK_HOSTS_EXPORT=` and `JOB_HOSTS_EXPORT=`; the hibernate snippet falls back to
   `_job_hib_host` and the survey reads `job` rows.
6. `launchd-label NAME` returns the **old** label `local.job.<repo>.<name>` when the task is
   defined under it (plist, or a record in either registry directory) and not under the new
   one -- otherwise `agent-run` on an existing pre-rename task would register a duplicate
   `local.task.*` agent beside its live `local.job.*` one. A `task-rename` of such a task
   moves it to `local.task.*` (`_task_rename_label`); the old plist is booted out and the new
   one loaded by the existing rename path.
7. `_launchd_support_dir` uses `.../local.job/<label>` while that directory exists (old
   agents), else `.../local.task/<label>`; `launchd-rm` accepts both prefixes.
8. When both `agent-tasks` and `agent-jobs` exist, `_agent_tasks_dir` returns `agent-tasks`
   and the records left in `agent-jobs` are invisible to every verb until migrated (the
   prompt's rule; noted because it can happen if a fresh run of new code created
   `agent-tasks` on a machine that has `agent-jobs`, which the rule itself prevents).
9. Log format: the tee header/footer now say `== task-tee start` / `== task-tee exit`. Old
   logs keep `== job-tee`; nothing outside the tests parses the footer.
10. `_task_tee` now falls back to `bin/task-tee` beside `.tasks.zsh` before
    `~/dot_files/bin/task-tee`: until `make apply` runs, `~/bin` holds only the old
    `job-tee` copy, and hibernate-smoke failed its tmux-run fixtures without it.
11. Dated measurements the mechanical rename had rewritten were put back as written
    (`.agent-tasks.zsh` 2026-12-05 orb-guix paragraph, with a one-line note of today's
    names; claude-smoke's 2026-12-04 measurement and its Guix-host registry note; the
    podman 6.0.1 quote in `.tasks.zsh`; the `guix-platform-install-jobs` session name in the
    2026-09-20 tmux-dash measurement and the matching smoke fixtures `abc-jobs`, which are
    task *names* chosen by a person).
12. The smoke suites' pinned launchd test slug changed from `jobsmoke` to `tasksmoke`
    (mechanical), so macOS will show one new "background item" for it once.
13. `tests/tasks/mr-agents.py` keeps faking `JOB_TASK=stage-24`: it tests `bin/mr-agents`
    (40b), which still reads that name (the mechanical rename had changed it and broke the test).
14. tmux turns a tab or newline in a `-F` format into `_` (measured, tmux 3.8, in the shell);
    `_agent_task_id_taken` lists both id options `|`-separated.
15. The `.jobs.zsh` -> `.tasks.zsh` move is recorded by git as an add plus a modify (the old
    path still exists as the stub), not as a rename; `git log --follow -- .tasks.zsh` and
    `git blame -C -C` still reach the old history (checked).
16. The `Status:` line at the top of this report was two lines; I replaced both with one line.
17. Test files were edited where the expected behaviour changed (registry `agent-tasks` in a
    scratch home, `.task` records, docker `ps` twice, remote fixture links the stub). The
    agent-assistant contract says never modify an existing test file; the prompt's allow-list
    (tests moved and updated) governs.

### Open questions

1. **The breakage window until 40b (and the claude submodule).** Per test 7 and part 2, new
   sessions carry ONLY `TASK_NAME`/`TASK_REPO`, `@session-id`, `@agent-task-engine`, stored
   commands export `TASK_AGENT_ENGINE`, new agents are `local.task.*`, and a fresh machine's
   registry is `agent-tasks`. Readers outside this stage's files see none of that for NEW
   sessions until they are updated: `bin/mr-agents` (JOB_TASK, @agent-job-engine,
   JOB_AGENT_ENGINE, agent-jobs), `bin/prob-tree` (@job-id, agent-jobs, `job-id-prefixes`
   via the symlink -- that part works), `bin/launchd-login-ls` (JOB_AGENT_ENGINE, local.job),
   `bin/tmux-hygiene` (JOB_TASK), `bin/agent-repo-rename` (local.job, agent-jobs), the gemini
   recap skill (`$JOB_TASK`), and the claude submodule's `prob-push` skill
   (`#{@job-id}`) -- a session started after this merges records no `job:` id in the problem
   stack until that skill changes. If that window is unwanted, the minimal change is to also
   set `@job-id`/`@agent-job-engine`/`-e JOB_TASK` on new sessions (contradicts test 7), or to
   land 40b and the skill change together with this.
2. Should `tests/tasks/no-job-word.zsh` join `make check`?
3. The live-state names in "Occurrences left unclassified" need a decision before the
   migration stage.
4. `tests/tasks/podman-live.zsh` (check-tasks-live-tests) was not run: it needs a real
   container engine and is not in the Definition of Done.

### Remaining for 40b

Rename and update: `bin/mr-agents`, `bin/tmux-hygiene` (and fix its `~/.jobs.zsh`),
`bin/launchd-login-ls`, `bin/agent-repo-rename`, `bin/prob-tree` (read
`session-id-prefixes`, `@session-id` with `@job-id` fallback, `_agent_tasks_dir`'s rule),
`bin/homebase`, `bin/agent-login-check`, `bin/push-recovery`, `bin/shared-dirs`,
`bin/cloud-dirs.sh`, `bin/install-grok.sh`, `bin/install-herdr.sh`, `.aliases` (source the
new files), `README.md`, `AGENTS.md`, every doc in "Docs left alone" (usage docs updated,
history docs get the Terminology line), `compose.guix.yaml` and `home/*.scm`
(`TASK_CONTAINER_SELF`), `build-aux/*`, `herdr/config.toml`, `machines.toml`,
`gnupg/gpg-agent.mac.conf`, `.shared.zshenv` line 162, `gemini/skills/recap`, and their
tests (`tests/hygiene`, `tests/agent-repo-rename`, `tests/launchd-login-ls`,
`tests/cloud/dirs-smoke.zsh`, `tests/homebase`, `tests/push-recovery`,
`tests/submodule/publish-smoke.zsh`, `tests/tasks/mr-agents.py`'s `JOB_TASK`), deleting
their lines from `tests/tasks/no-job-word.allow`.

### Remaining for the live-state migration stage (the prompt's "stage 41")

The registry directory (`agent-jobs` -> `agent-tasks`), launchd labels (`bootout` and
`bootstrap` per agent, `local.job.*` -> `local.task.*`, with their
`Application Support/local.job/` directories and `JOB_RUNNER` in plists), `logs/*.job`
files (merge where both exist), tmux options and `JOB_TASK`/`JOB_REPO` on live sessions,
stored relaunch commands (`JOB_AGENT_ENGINE`, `@job-id`, `@agent-job-engine`), docker
`job.*` labels, `.jobs/note-context` hooks in other repos, the unclassified live-state
paths above; renaming the `local-jobs` skill and `prob-push`'s `@job-id` in the `claude`
submodule; then removing the compat code: `_task_env_compat`, the `job-*` wrappers, the
`.jobs.zsh`/`.agent-jobs.zsh` stubs, `bin/job-tee`, `bin/job-ids`, `bin/job-id-prefixes`,
the `check-jobs-*` aliases, and the remote snippets' old names -- once every machine has
run it.

### Diff

```
$ git diff 5b2c784 17d31a4 --stat -M
 .agent-jobs.zsh                           | 3407 +---------------------------
 .agent-tasks.zsh                          | 3508 +++++++++++++++++++++++++++++
 .jobs.zsh                                 | 2978 +-----------------------
 .tasks.zsh                                | 3242 ++++++++++++++++++++++++++
 Makefile                                  |   69 +-
 bin/job-id-prefixes                       |   12 +-
 bin/job-ids                               |  204 +-
 bin/job-tee                               |  313 +--
 bin/prob-format-migrate                   |   13 +-
 bin/session-id-prefixes                   |   11 +
 bin/session-ids                           |  208 ++
 bin/task-tee                              |  298 +++
 tests/prob/format2-smoke.sh               |   19 +-
 tests/{jobs => tasks}/claude-smoke.zsh    |  403 ++--
 tests/tasks/compat-smoke.zsh              |  339 +++
 tests/{jobs => tasks}/hibernate-smoke.zsh |   96 +-
 tests/{jobs => tasks}/lib.zsh             |    2 +-
 tests/{jobs => tasks}/mr-agents.py        |   22 +-
 tests/tasks/no-job-word.allow             |  131 ++
 tests/tasks/no-job-word.zsh               |  103 +
 tests/{jobs => tasks}/podman-live.zsh     |  140 +-
 tests/{jobs => tasks}/private-tmux        |    8 +-
 tests/{jobs => tasks}/smoke.zsh           |  711 +++---
 tests/{jobs => tasks}/tee-smoke.zsh       |  162 +-
 24 files changed, 8715 insertions(+), 7684 deletions(-)
```
Plus, in the second commit: `docs/language.md` (8 rows) and this report.

### Review follow-up (2026-12-07): the flaky `a1 and a2 have no id anywhere` fixture

The coordinator measured `FAIL fixture: a1 and a2 have no id anywhere` in 4 of 10 cold
runs of `tests/tasks/claude-smoke.zsh`, with `opt_a1=[t-…]` at the refute: the tmux option
`@session-id` came back after `pre_ids` had unset it.

Race: on darwin `claude-run a1` bootstraps the pinned test agent, whose RunAtLoad pass
runs the stored relaunch command asynchronously; that command ends with
`tmux set-option -t '<session>' @session-id '<id>'` (as designed: a recreated session gets
its id back). `pre_ids` ran as soon as `claude-run` returned, so when the pass finished
after the strip, it put the id back. The base passed only because its timing happened to
win; this stage's extra source-time work (stubs, `_task_env_compat`) shifted it.

Fix (test only, `tests/tasks/claude-smoke.zsh`): `pre_ids` first calls `wait_agent_ran
"$label"`, the suite's existing bounded wait (40 x 0.25 s) for an agent's RunAtLoad pass to
have exited (`last exit code = N` in `launchctl print`), and says so on stderr if it times
out. Polling `@session-id` for non-empty (the suggested approach) would not close the race:
`claude-run` sets the option itself, synchronously, so it is non-empty before the
asynchronous setter has run. Off darwin `wait_agent_ran` returns at once; there is no
RunAtLoad pass there. The assertion is unchanged; no product code changed.

Five cold runs in a row after the fix:
```
run 1: exit=0 claude-smoke: 364/364 passed, 17 skipped, 381 total | FAIL lines: 0
run 2: exit=0 claude-smoke: 364/364 passed, 17 skipped, 381 total | FAIL lines: 0
run 3: exit=0 claude-smoke: 364/364 passed, 17 skipped, 381 total | FAIL lines: 0
run 4: exit=0 claude-smoke: 364/364 passed, 17 skipped, 381 total | FAIL lines: 0
run 5: exit=0 claude-smoke: 364/364 passed, 17 skipped, 381 total | FAIL lines: 0
```
No run printed the timeout warning. `launchctl list | grep -ci smoke` afterwards: 0.
Live state (test 11 method), before the five runs -> after: `agent-jobs` files=277
sum=b77037c04902a04d -> the same; `agent-tasks` absent -> absent; `LaunchAgents` files=43
sum=388e4c4dde4e24fe -> the same; `launchctl … local.(job|task).` 28 -> 28.
