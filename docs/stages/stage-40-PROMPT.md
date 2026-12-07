# Stage 40 (40a) — rename "job" to "task" (and "session") in the zsh code, the wrappers and the tests

Branch: `stage-40-rename-job`, based on `main` at the SHA named in the launch
message. Host: `minius` (the launchd paths can only be exercised on macOS; see
Ground rules for what that does and does not permit). Merges back into `main`
(the coordinator merges and does NOT push: dot_files is public).

Needs: `tmux -V`, `zsh --version`, `python3 --version`, `plutil -help >/dev/null 2>&1; echo $?`
(macOS), `make --version`.

Durant confirmed the two words that were marked PROPOSED (`TASK_NAME` / "NAME",
and `.task`) on 2026-12-07; the vocabulary table is complete and this file is ready
to launch. **Relaunch note (2026-12-07):** the first attempt was BLOCKED because
`make check` failed at the base on minius (see the BLOCKED section of the REPORT, which
stays as written); stages 41 and 42 fixed that. The executor APPENDS an "Attempt 2"
section to the existing `docs/stages/stage-40-REPORT.md` and rewrites nothing above it.
The live-state migration this file calls "stage 41" is now "a later stage" (41 and 42
were taken by the fixes); read every "stage 41" below that way. A fresh review
(2026-12-06, a read-only Fable pass) found the first draft too large for one executor
and short of several names; this version is the first half. **40b**, authored after
40a merges, covers the Python readers (`bin/mr-agents`, `bin/tmux-hygiene`,
`bin/launchd-login-ls`, `bin/agent-repo-rename`, `bin/prob-tree`), `.aliases`,
`README.md`, `AGENTS.md`, the prose docs, `compose.guix.yaml`, `home/*.scm` and
`build-aux/*`. Until 40b merges, those files keep working through the compat rules
below, which is why the gate's allowlist names them wholesale.

## Motivation (decided 2026-12-06, central-command `docs/DECISIONS.md`)

Durant dropped the word "job": "I think we should drop 'job' and keep 'session'
and 'task'", and then "If we are renaming job to task I want to replace 'job'
everywhere, including .job" ("Replace 'job' everywhere, including the `.job` file
extension"). He accepted the split into `task-*` and `session-*` commands. The
earlier stages left the names alone on purpose: stage 39 says "the commands keep
their names ... a later stage". This is that stage.

What the word means, measured at `main` by reading the code (`.jobs.zsh`):
`job-status TASK` says "Where does TASK currently live? One line per runner" (tmux,
launchd, docker); `job-ls` lists "everything this repo has on every runner". So a
`job-*` command already manages a **named unit of work run by one of three runners**.
That unit is now called a **task**. What the old code called "the task" (the short
name, `claude-run <task>`, `JOB_TASK`, the part after `<repo>-`) is a **name**.
A **session** is a running agent in a tmux session; the `agent-*` commands and the
`t-xxxx` ids already belong to sessions.

Measured surface at the pinned revision (re-measure; do not copy these numbers):
about 2350 case-insensitive occurrences of "job" in 75 tracked files outside
`docs/stages`, `private` and `remindme` (`git grep -ic job`); the largest are
`.jobs.zsh`, `.agent-jobs.zsh`, `tests/jobs/smoke.zsh` and
`tests/jobs/claude-smoke.zsh`. Variables with `JOB` in the name include `JOB_TASK`,
`JOB_LAUNCHD_SLUG`, `JOB_CONTAINER_CLI`, `AGENT_JOB_CONFIRM`, `JOB_HOSTS`, `JOB_REPO`.
Live state that carries the old names on a machine like this one: 28 launchd agents
labelled `local.job.*`, the registry directory `~/.local/share/agent-jobs`, and
`logs/<name>.job` records. **This stage does not touch live state**; it makes the
code read both old and new names and write new ones. A later stage (41, authored
after this one merges) adds the migrator that moves live state.

## The vocabulary (the executor applies this; it does not decide it)

| Old | New | Status |
|---|---|---|
| `job-*` functions (`job-record`, `job-recap`, `job-note`, `job-note-context`, `job-logs`, `job-logfile`, `job-promote`, `job-rename`, `job-name`, `job-init`, `job-help`, `job-ls`, `job-status`, `job-repo`, `job-root`, `job-hibernate`, `job-revive`) | `task-*`, same suffix | decided (split accepted) |
| `bin/job-tee` | `bin/task-tee` | decided |
| `bin/job-ids`, `bin/job-id-prefixes` | `bin/session-ids`, `bin/session-id-prefixes` | decided: the `t-` ids name sessions |
| `.jobs.zsh`, `.agent-jobs.zsh` | `.tasks.zsh`, `.agent-tasks.zsh` | decided with the rename |
| `JOB_*`, `_JOB_*`, `AGENT_JOB_*`, `CLAUDE_JOB_*`, `JOBS_ZSH` | `TASK_*`, `_TASK_*`, `AGENT_TASK_*`, `CLAUDE_TASK_*`, `TASKS_ZSH` | decided |
| `JOB_TASK` and the argument/word "TASK" meaning the short name | `TASK_NAME`, and "NAME" in usage text (`task-status NAME`) | decided (Durant, 2026-12-07) |
| `logs/<name>.job` | `logs/<name>.task` | decided (Durant, 2026-12-07) |
| `local.job.<repo>.<name>` launchd labels, new agents | `local.task.<repo>.<name>` | decided with the rename |
| `~/.local/share/agent-jobs` | `~/.local/share/agent-tasks` | decided with the rename |
| tmux options `@job-id`, `@agent-job-engine` | `@session-id`, `@agent-task-engine` (check which is right in the code before naming) | decided; both names are read |
| `JOB_RUNNER`, `JOB_AGENT_ENGINE`, `JOB_CONTAINER_SELF`, `JOB_LAUNCHD_PREFIX`, `JOB_LAUNCHD_SLUG`, `JOB_HIB_DOTFILES`, `JOBLS`, `MK_JOBS_DRY` | `TASK_RUNNER`, `TASK_AGENT_ENGINE`, `TASK_CONTAINER_SELF`, `TASK_LAUNCHD_PREFIX`, `TASK_LAUNCHD_SLUG`, `TASK_HIB_DOTFILES`, `TASKLS`, `MK_TASKS_DRY` | decided; `JOB_RUNNER` is in every live plist's `EnvironmentVariables` and `JOB_AGENT_ENGINE` is parsed out of stored relaunch commands (`_agent_agent_engine`), so BOTH names are read; `JOB_CONTAINER_SELF` is also set by `compose.guix.yaml` and read by `home/base.scm`, so the old name stays a fallback until 40b |
| docker labels `job.repo`, `job.task`, `job.root` | `task.repo`, `task.name`, `task.root` | decided; `docker-ls` filters on them, so it must match BOTH sets or containers created before the rename vanish from the list |
| `~/Library/Application Support/local.job/<label>/` | `.../local.task/<label>/` | decided; the prefix checks (`.jobs.zsh` near 2501, `.agent-jobs.zsh` near 2458) accept both |
| repo hook `.jobs/note-context` | `.tasks/note-context` | decided; both are run, new first |
| private helpers `_job_*` (about 75) and `_agent_job_*` (8) | `_task_*` and `_agent_task_*`; the helper `_job_task` (validates the name) becomes `_task_name` | decided; `tests/prob/format2-smoke.sh` calls `_agent_job_id_mint` and `_job_rename_resolve` directly, so those two keep working under the old names |
| prose "job" for the unit | "task"; for a running agent | "session" | decided |
| `tests/jobs/`, `make check-jobs-tests`, `check-jobs-live-tests` | `tests/tasks/`, `check-tasks-tests`, `check-tasks-live-tests` | decided; the old make targets stay as aliases |

Lowercase locals: hundreds of `local task=` and helpers such as `_agent_task_free`,
`_agent_task_next`, `_job_task_candidates` and `_tmux_row_task` already use "task"
for the short name. **Do not rename locals or helpers whose only fault is the word
`task` for the name**; rename only identifiers that contain `job`. List in the report
the helpers where the word now reads wrongly, for a later pass.

Out of the table on purpose (do not rename): the shell builtin `jobs`, `bg`, `fg`
and "job control"; GNU make `-j`, `MAKEFLAGS` and "jobserver"; CI "jobs"; any
third-party option whose name contains `job`; the `job:` key and `jb-`/`t-` id
formats read by `bin/prob-tree` and `bin/prob-format-migrate` (stage 39 owns the
stack formats); `claude/` (a submodule); `docs/stages/*` (history); and text inside
files that quote old names as dated history (see Ground rules).

## The change

Four parts. Every part is backward compatible: after this stage a shell that still
loads the old files, a plist that still calls `job-tee`, and a registry that still
has `agent-jobs` all keep working.

### 1. Rename the code, with the old names kept as thin wrappers

- Move `.jobs.zsh` to `.tasks.zsh` and `.agent-jobs.zsh` to `.agent-tasks.zsh` with
  `git mv` (history follows). Leave a **one-line** `.jobs.zsh` and `.agent-jobs.zsh`
  that `source` the new file, so a machine that has not re-run `make apply` still
  loads everything.
- Rename every function and variable in the table. For each renamed **command** add a
  wrapper under the old name that calls the new one with `"$@"` and prints nothing of
  its own: a function in `.tasks.zsh` for the `job-*` functions, a script in `bin/` for
  `job-tee`, `job-ids` and `job-id-prefixes`. The `job-tee` wrapper execs
  `"$(dirname "$0")/task-tee"`, not a name on `PATH`: live plists run
  `~/bin/job-tee`, which `make apply` installs as a COPY (measured: a regular
  14 kB file, not a link), so the sibling `task-tee` has to be copied beside it. Do not make the wrappers warn: they are used by
  launchd agents and relaunch commands that nobody will edit until stage 41.
- Environment variables: the new name wins; the old name is read as a fallback only
  where a caller outside this repo could set it (`JOB_HOSTS`, `JOB_CONFIRM`,
  `AGENT_JOB_CONFIRM`, `CLAUDE_JOB_CONFIRM`, `AGENT_JOB_MODE`, `CLAUDE_JOB_MODE`,
  `JOB_TASK`, `JOB_REPO` set by already-created tmux sessions with `-e`). Name the
  fallbacks in one place, `_task_env_compat`, so stage 41 can delete one function.
- `docker-run` bind-mounts the tee script into the container and runs it there
  (`.jobs.zsh` near 2620). Mount the **real** `task-tee` (the resolved file, never the
  `exec` wrapper) as `/usr/local/bin/task-tee` and run `task-tee`; containers already
  created keep their old mount and command, which is why nothing is stopped.
- Check for collisions before renaming: `git grep -nE '\bTASK_[A-Z_]+|\btask-[a-z-]+'`
  at the pinned revision. A new name that already exists means STOP (Blocked protocol).

### 2. Read both names for live state, write the new ones

- Records: write `logs/<name>.task`; when `logs/<name>.job` exists and `.task` does not,
  keep appending to the `.job` file (never split one task's history over two files).
  Readers read `.task` if present, else `.job`. Every site must follow the rule, not just
  the obvious ones: the case-insensitive free-name check (`.agent-jobs.zsh` near 410 and
  2078), `_agent_agent_at` (near 778, today `.job` only), the two appenders (near 1362
  and 2308), and `_job_rename_logs` (near 2159, which loops over `job notes.md recap.md`).
  When BOTH `logs/x.job` and `logs/x.task` exist, read `.task`, warn once on stderr
  that stage 41 will merge them, and never delete either.
- Launchd: new agents are labelled `local.task.<repo>.<name>`; every enumeration
  (`launchd-ls`, `agent-relaunch`, `agent-status`, `tests/jobs/mr-agents.py`) matches
  **both** `local.task.` and `local.job.` prefixes.
- Registry: one function, `_agent_tasks_dir` (the successor of `_agent_registry_dir`,
  which today does `mkdir -p`), returns `agent-tasks` when it exists, else `agent-jobs`
  when it exists, else **creates** `agent-tasks` and returns it, so a fresh machine
  still has a registry. It never moves or merges directories. The Python reader
  `bin/mr-agents` is 40b: until it merges, a machine bootstrapped from scratch would
  have its registry where `mr-agents` does not look. Say so in the report.
- Docker labels, the per-agent support directory and the `.jobs/note-context` hook:
  write the new name, read both (see the table).
- tmux options: read `@session-id` falling back to `@job-id`, and `@agent-task-engine`
  falling back to `@agent-job-engine`; set only the new names on new sessions. Relaunch
  commands already written into plists keep setting the old names, which is why both are
  read.

### 3. Docs and tests

- Update current-behavior prose to the new vocabulary (NOT `README.md`, which is 40b): the usage headers in
  the two zsh files, `job-help` (now `task-help`), the Makefile help text and the
  `docs/` files that tell someone how to use a command today. List every doc you left
  alone and why in the report.
- Dated or measured history stays as written (guardrails 3 and 4). A doc that is mostly
  history gets one added line near the top: `Terminology (2026-12-06): "job" is now
  "task" or "session"; see docs/DECISIONS.md in central-command.` Do not reword its body.
- `git mv tests/jobs tests/tasks` and rename the files inside that carry `job` in their
  name; update every path that points at them. The Makefile keeps `check-jobs-tests` and
  `check-jobs-live-tests` as aliases of the new targets.

### 4. A gate that finds a forgotten "job"

`tests/tasks/no-job-word.zsh` greps tracked files for `job` (case-insensitive, whole
word or inside an identifier) and fails on any hit not covered by the allowlist file
`tests/tasks/no-job-word.allow` (one `path:regex` per line, each with a comment saying
why). The allowlist is part of the review: the coordinator reads every line. It starts
with the exclusions listed under "Out of the table", the compat wrappers, the
`_task_env_compat`, `_agent_tasks_dir` and tmux-option fallbacks, and the stage 39
id/format code. It also names, **by whole path and with the comment `40b`**, every file
this stage may not edit that still says `job` (the measured set includes `bin/mr-agents`,
`bin/tmux-hygiene`, `bin/homebase`, `bin/launchd-login-ls`, `bin/agent-repo-rename`,
`bin/prob-tree`, `.aliases`, `AGENTS.md`, `README.md`, `herdr/config.toml`,
`compose.guix.yaml`, `home/*.scm`, `build-aux/*`, `gemini/skills/recap`, `tests/hygiene`,
`tests/agent-repo-rename`, `tests/launchd-login-ls`, `system/launchd`). 40b deletes those
lines. Genuinely permanent hits (about 15 to 20 measured: the prompt's `%j jobs` in
`.shared.zshenv`, Makefile jobserver comments, a font binary, the `robotics-job-search`
repo name in `docs/WORKTREE_HERDR_AGENTS.md`, `tests/prob/job-line-smoke.sh`,
`tests/hygiene/session-task.py`) get a line with a real reason.

## Ground rules

- **Never touch live state.** Do not run `launchctl` against any label that is not a test
  label, do not write to or read-modify `~/.local/share/agent-jobs` or `agent-tasks`,
  do not start, stop, rename or send keys to the user's tmux sessions, and do not run
  `agent-assign-ids` or `job-rename`/`task-rename` on real data. Tests use a scratch
  `HOME`, `XDG_*`, a scratch registry and a private tmux server, as
  `tests/jobs/claude-smoke.zsh` does (`tests/jobs/private-tmux`). The existing smoke
  suites bootstrap real launchd agents in the GUI domain under pinned test labels
  (`claude-smoke.zsh` near 203-250, `smoke.zsh`); that is allowed exactly as stage 39
  allowed it, and a leftover test label is the executor's to boot out and report.
  New tests you write use a scratch `LaunchAgents` directory and do not bootstrap.
- Executors do not run `make apply`, `guix home reconfigure` or anything that changes the
  symlinks in `$HOME`. The rename of the home links is the coordinator's step. Measured
  by the reviewer: nothing under `home/`, `.zshrc` or `.shared.zshrc` sources the two zsh
  files; `.aliases` does (`~/dot_files/.jobs.zsh`, near 1517-1519; it stays working
  through the stubs and is edited in 40b), and remote or container paths embed the names
  (`.jobs.zsh` near 1460, `.agent-jobs.zsh` near 1739 and 3245, `build-aux/guix-container-agent-revive.sh`
  lines 27-28, `bin/agent-login-check` line 19). Confirm each still works through the
  stubs and list what 40b must edit. Report, do not fix, the pre-existing bug that
  `bin/tmux-hygiene` near line 848 sources `~/.jobs.zsh`, a path that does not exist.
- Do not edit `claude/`, `private/`, `remindme/`, `docs/stages/` other than the report,
  or anything under `~/Repos/ds/central-command`.
- The renames are mechanical; judgment calls go in the report, not in silent choices.
  An occurrence you cannot classify as task, session or out-of-table: leave it and list it.
- Guardrail 4: nothing in a merged REPORT or a dated measurement is rewritten.
- No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `.jobs.zsh`, `.agent-jobs.zsh` (reduced to one-line sourcing stubs),
  `.tasks.zsh`, `.agent-tasks.zsh` (new via `git mv`)
- `bin/job-tee`, `bin/job-ids`, `bin/job-id-prefixes` (reduced to `exec` wrappers),
  `bin/task-tee`, `bin/session-ids`, `bin/session-id-prefixes` (via `git mv`)
- `bin/prob-format-migrate` (only where it imports or calls a renamed path)
- `tests/jobs/*` moved to `tests/tasks/*`, `tests/prob/*` (only references), and the new
  `tests/tasks/no-job-word.zsh` and `tests/tasks/no-job-word.allow`
- `Makefile` (targets, aliases, help text)
- `docs/language.md`: one row per renamed command group, per the language-changes skill
- the usage headers inside the two zsh files, and `task-help`
- NOT in this stage (40b): the Python readers, `.aliases`, `README.md`, `AGENTS.md`, prose docs, `compose.guix.yaml`, `home/*`, `build-aux/*`
- `docs/stages/stage-40-REPORT.md`

## Enumerated tests

1. Each renamed command exists under the new name and the old name still runs: for every
   row of the table that names a function or script, `type <new>` and `type <old>` both
   succeed in a scratch shell that sources only the old stub files, and the old one gives
   byte-identical output to the new one for `--help` or a harmless read-only call.
2. A shell that sources only `.jobs.zsh` (the stub) gets the full set of new commands.
3. `bin/job-tee COMMAND` and `bin/task-tee COMMAND` behave identically (exit status,
   log file written), proved by the existing `tests/jobs/tee-smoke.zsh` cases run against
   both names.
4. A scratch repo with an existing `logs/x.job`: `task-record x` reads it, a new key
   appends to the same file, no `logs/x.task` appears. A scratch repo with neither: a new
   task writes `logs/x.task`. A scratch repo with both: `.task` is read and appended to.
5. `_agent_tasks_dir` returns the right directory for the four cases (neither, only old,
   only new, both) and never creates one.
6. Launchd enumeration finds agents labelled `local.job.*` and `local.task.*` in a scratch
   `LaunchAgents`, and a newly created agent is labelled `local.task.*`.
7. A tmux session carrying only `@job-id` and `@agent-job-engine` is read correctly; a new
   session carries only the new options; checked on a private tmux server.
8. `JOB_TASK=foo` set in the environment of an existing tmux session still names the task
   (`_task_env_compat`); with both `TASK_NAME` and `JOB_TASK` set the new one wins.
9. `tests/tasks/no-job-word.zsh` fails when a stray `job` is added to a tracked file (run
   it once with such a file and record the failure) and passes at the end.
10. `make check-jobs-tests` and `make check-tasks-tests` run the same suite.
11. No live state touched: before and after the whole test run record, for
    `~/.local/share/agent-jobs`, `~/.local/share/agent-tasks` (if present) and
    `~/Library/LaunchAgents`, **a file count and one checksum of the sorted file list with
    sizes; never the listing itself**, and the count from
    `launchctl list | grep -c 'local\.\(job\|task\)\.'`. They must be identical.
    (This report is published; it must not carry repository or task names.)
12. Docker: with a stub container CLI (the existing tests do this) `docker-run` mounts the
    real `task-tee` file, not the wrapper, and `docker-ls` lists a container labelled
    `job.*` and one labelled `task.*`.
13. `make check` still passes the two tests it includes by name,
    `tests/prob/job-line-smoke.sh` and `tests/hygiene/session-task.py` (they keep their names).

## Definition of Done

Run each at the pinned revision FIRST and record the baseline:

- `make check` exits 0. If shellcheck is still not installed on minius, the one permitted
  failure is `check-shellcheck` with `ShellCheck missing`; then run `make -k check`, record
  that it is the only failing target, and say so.
- `zsh tests/jobs/hibernate-smoke.zsh` (renamed path afterwards): record pass and fail.
- `zsh tests/jobs/tee-smoke.zsh`, `zsh tests/jobs/smoke.zsh`, `zsh tests/jobs/claude-smoke.zsh`:
  record pass, fail and skip counts and the failing assertions for each. Measure them;
  do not copy numbers from an earlier report. After the change the failing list must be
  identical or shorter.
- `sh tests/prob/job-line-smoke.sh` and `sh tests/prob/format2-smoke.sh` exit 0.
- `make check-shell` exits 0 (it covers `bin/*` sh scripts only; the zsh files are skipped, say so). `make check-shellcheck` only checks that shellcheck exists.
- `python3 -m py_compile` of every changed Python file exits 0.
- `zsh tests/tasks/no-job-word.zsh` exits 0.
- Commit message, exactly: `refactor(tasks): rename job to task and session in the zsh code; keep the old names working`

## Report (`docs/stages/stage-40-REPORT.md`)

Exact commands and output, versions, the baseline numbers and the failing-assertion lists
before and after, the vocabulary table as applied (any row you could not apply as written),
every allowlist line with its reason (the `40b` lines listed separately), the occurrences you left unclassified, every doc you
left alone, which `home/`, `.zshrc` or `.shared.zshrc` lines still source the old files,
and every deviation. Open questions. What remains for 40b (the files listed above) and for stage 41: the migrator for the
registry directory, the launchd labels (`bootout` and `bootstrap` per agent), the
`logs/*.job` files and the tmux options on live sessions; renaming the `local-jobs` skill
(in the `claude` submodule); and removing the compat wrappers once every machine has run
stage 41.

## Blocked protocol

If a gate cannot be run, or a case is unclear, or a live step seems needed, or a new
name collides with an existing one: stop, write the report with `Status: BLOCKED`, what
you tried and what you need. Commit only the report.
