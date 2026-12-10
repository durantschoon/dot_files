# Stage 45 — the reader: `bin/agent-state-probe` learns the state files, and a stranded record is called stale

Branch: `stage-45-agent-state-reader`, based on `main` at the SHA named in the launch
message. Host: `minius` (hostname `minius`). Merges back into `main`; the coordinator
merges and does NOT push (dot_files is public).

Needs: `tmux -V`, `zsh --version`, `python3 --version`, `jq --version`,
`ls ~/dot_files/.agents/hooks/agent-state-write ~/dot_files/bin/agent-state-probe`.

This is the reader half. Stage 44 (merged, report `docs/stages/stage-44-REPORT.md`) built the
writer: one JSON record per tmux session under
`${XDG_STATE_HOME:-$HOME/.local/state}/agent-tasks/state/`. Stage 46 will be `task-hibernate
--wait`, which asks this probe for a verdict per session. **A false "idle" here loses a working
agent's turn, so every rule below errs toward busy.**

## Motivation (measured 2026-12-10 by the coordinator, central-command `ps-e8tj`)

The launcher went live on minius on 2026-12-10, and one real interactive Claude Code 2.1.284
session, started through it in a private tmux server, showed (re-measure what you can; do not
copy):

- a normal turn: `idle` (turn 0), `working` (turn 1), `idle` (turn 1) in 3 to 5 seconds;
- a permission dialog sets `blocked` within 2 seconds;
- **denying the dialog leaves the record `blocked`** for the whole 170 seconds watched, with
  the turn over and the prompt back on screen: no `Stop`, and the `idle_prompt` notification
  never fired;
- **an Esc interrupt leaves the record `working`** for 173 seconds, again with the prompt back;
- a NEW prompt clears either one correctly;
- hooks added by `--settings` do not replace the user's: 25 hooks configured, exactly his own.

So a `working` or `blocked` record is a claim that the agent can strand. Stage 43 measured that
pane activity separates working from idle (17 of 18 working observations had changing
activity; 366 of 378 idle windows stayed still) and that the whole-tree CPU rule at 0.02 of a
core called no working observation idle. The pane is evidence, not proof: in stage 43 one working
observation had a static pane (97 s since the last output, 0.014 of a core), and it was caught only
because 97 < 120.

Two facts about the writer shape the design (read `.agents/hooks/agent-state-write`): `since` moves
only on `UserPromptSubmit`, `PermissionRequest` and a change of state, not on `PreToolUse` or
`PostToolUse`, so a turn longer than 180 s always has an old `since`; and `pid` can be null. **The
record therefore never removes a busy signal that the base signals give; after 180 s it simply stops
adding one unless something corroborates it.** What the reader adds over the base probe is: a busy
signal for the first 180 s of a turn (covering a quiet stretch like the 97 s one), the `blocked`
verdict, the engine for sessions with no option, and the record field.

The probe at the base ignores the state files. Its structure (`bin/agent-state-probe`):
constants `CPU_BUSY_FRACTION` (0.02), `IDLE_AFTER_SECONDS` (120), `HERDR_BUSY_STATES`,
`ENGINE_PROCESS_NAMES`; a pure `verdict(engine, n_panes, tree_cpu_s, window_s, activity_age_s,
activity_changed, herdr, ...)`; `read_sessions`, `read_panes`, `read_ps` (`ps -A -o
pid=,ppid=,time=,comm=`), `descendants`, `ancestors`, `read_herdr`, `main`.

## The change

One part, in `bin/agent-state-probe` only.

### 1. Read the record and fold it into the verdict

**Where.** The state directory is `--state-dir DIR`, else `$AGENT_STATE_DIR`, else
`${XDG_STATE_HOME:-$HOME/.local/state}/agent-tasks/state`. **Under `AGENT_STATE_PROBE_HARNESS` (the
test harness variable the probe already knows), with neither of the first two given, the probe reads no
records at all**: `smoke.zsh` and `state-smoke.zsh` cannot be edited and pass no state directory, and
they must never see the real one. The probe only reads: it never writes,
removes or repairs a record. Open each record file without following symlinks (`O_NOFOLLOW`); a record that is a symlink is ignored as
an "unreadable record". (The state directory itself may be reached through a symlinked parent; only the
record files are checked.)

**Which file.** A session's file is `<key>.json`, where the key is, exactly as the writer builds
it: the tmux user option `@session-id`, else `@job-id`, else the session name; any character
outside `A-Za-z0-9._@+-` becomes `_`; a leading `.` becomes `_`. Read both options and the name
from the single `list-sessions -F` call the probe already makes (an unset option prints empty).
A test asserts the probe's key function and the writer's agree on a table of names, including
names with spaces, dots and a leading dot.

**Validity.** A record is a JSON object of at most 4 KB with `v` equal to 1, `state` one of
`idle`, `working`, `blocked`, `ended`, a numeric `since`, and a string `engine`; `pid` is a number or
null. Anything else is **ignored, never repaired, never guessed**, and the reason says "unreadable
record".

**Engine.** An engine option, when present, wins. A session with NO engine option takes the engine from
its record only when the record is valid, is not stale, has a non-null `pid`, and that `pid` is a live
process of that engine; otherwise it stays `unknown` (`bin/claude-launch` sets no option, so this is the
only place such a session can become anything but `unknown`, and `unknown` is the safe answer).

**Matching the agent process.** Use the writer's rule, not the probe's current `comm`-only table: a
process is of engine E when the basename of its `comm`, or of the first or second word of its `args`,
equals E (a script run as `sh <dir>/claude` has `comm` `sh`). Read `args` with a second call,
`ps -A -o pid=,args=`, joined on pid; do not append `args` to the existing call, because `comm` may
contain spaces and must stay the last column there.

**What a record contributes.** With `now` the clock, `age = now - since` (a negative age, `since` in the
future, counts as 0, fresh), and the agent process the record's `pid` when it is a live process of that
engine, else (including when `pid` is null) the engine process found in the session's pane tree:

| Record | Contribution |
|---|---|
| none | nothing (as at the base) |
| non-null `pid` not running, or running as something else | **stale**: ignored, reason "record from a process that is gone"; it supplies no engine |
| `pid` null | not stale: judged by the pane tree as above |
| `ended` | not busy, reason says ended |
| `idle` | **no busy signal, and it never overrides one**: hooks can fail |
| `working`, `age` < `STUCK_AFTER_SECONDS` | busy signal "state file: working N s" |
| `working`, `age` >= `STUCK_AFTER_SECONDS` | busy **only if corroborated** (below); otherwise **stranded**: no busy signal, reason "stranded working record: no pane output, no CPU, no tool child" |
| `blocked`, any age | verdict `blocked` (new, below) unless another busy signal makes it `working`; **never** resolved to `idle` |

**Corroborated** means any one of: pane output within `IDLE_AFTER_SECONDS` or changed in the
window; whole-tree CPU at or above `CPU_BUSY_FRACTION` of a core; a **tool child** exists, meaning a
descendant of the agent process whose start time is later than `since` (minus a 2 second margin),
excluding the state writer, `ps` and the probe's own processes. A process that started before
`since`, such as a language server or an MCP helper launched at session start, is not a tool child.
Start times come from `ps -o etime=` (parse `[[dd-]hh:]mm:ss`), added to the existing `ps` call
**before `comm`**, which stays last: `pid=,ppid=,etime=,time=,comm=`. **`read_ps` must change with it**, or CPU silently becomes elapsed
time: split into 5 fields (`split(None, 4)`), take CPU time from `parts[3]` and `comm` from `parts[4]`,
add the elapsed seconds to each table value (a 4-tuple), and update EVERY place that unpacks the table
(`descendants`, `ancestors`, and any other; `grep` for it). Tests 1 and 4 would only catch a miss
indirectly, so add an assertion that parses a fixed sample of `ps` output with the new columns and checks
CPU and start time separately. A start time is the clock minus
`etime`, where the clock is read **immediately after the `ps` read that follows the sampling window**, not
before the window or the Herdr calls, so a real tool child cannot look older than `since`.

Why `blocked` is never made idle: a stranded `blocked` (after a denial) and a real pending
permission dialog look identical to everything the probe may read without capturing the pane, and
hibernating a session with a dialog waiting loses the turn. So `blocked` means "needs the human or a
new prompt", and stage 46 reports it and waits for its timeout instead of treating it as idle.

**Verdicts.** `working`, `blocked`, `idle`, `unknown`, in that order of precedence when signals
disagree: any busy signal makes `working`; else a `blocked` record makes `blocked`; else `idle`;
`unknown` only as at the base (no engine, no pane; a session with no pane is `unknown` whatever its
record says). `verdict()` stays a pure function (no I/O, no clock; pass the record signal in).

**Thresholds.** `STUCK_AFTER_SECONDS = 180`, named at the top beside the others with the live
measurements above in the comment, and flags `--stuck-after N` and `--idle-after N` so tests do not
wait out the real values.

**Output.** A new field `record` in the text and `--json` forms: `none`, `idle 33s`, `working 412s`,
`blocked 90s`, `ended`, `stale: process gone`, `stranded working 400s`, `unreadable`. With `--anon`
no name or path appears, as before. The reason string names the record's effect.

### Not in this stage (and a follow-up this stage should recommend in its report)

Recommend in the report that the writer record a `seen` timestamp updated by EVERY event, so staleness can
mean "no event for 180 s" instead of "`since` is 180 s old"; that needs a writer change and a new test
file, so it is a later stage.

The writer (`.agents/hooks/agent-state-write`) is not changed: its `SessionStart` `fork` row stays
"no change" (a forked session simply has no record until its first prompt, and the probe's fallback
covers it). No stale file is deleted. Titles of tmux panes are not read.

## Coordinator's live validation (NOT this stage; the executor must not do it)

After the merge: in a scratch private tmux server, start a real session through the launcher, deny
a permission dialog and, separately, interrupt a long reply; run the probe at 0, 120 and 200
seconds and expect `blocked` for the denial at every point and, for the interrupt, `working` until
`STUCK_AFTER_SECONDS` and `idle` after; then run a Bash tool call that sleeps 400 seconds and expect
`working` throughout. If a long turn with no tool call can be provoked (heavy thinking for more than 200 s), watch it too: it
is the one remaining path to a false idle, because the pane may be quiet while no tool child exists.
Record what it shows, including any case where the probe says `idle` while the agent was working, which
would send this stage back.

## Ground rules

- **Read-only on live state.** Allowed: `tmux list-sessions` and `list-panes` with `-F` formats,
  `display-message -p`, `ps`, `herdr agent list`, `herdr pane process-info --pane ID`, reading the
  state directory's JSON files, file modification times. Not allowed: `tmux capture-pane`,
  `send-keys`, `attach`, `pipe-pane`, `herdr pane read` or `send-text`, reading a transcript's
  contents, starting or stopping any agent, installing or editing any hook or setting, `launchctl`,
  running the real `claude`, `codex`, `agy` or `grok` (not even `--help`).
- **Reads for verification (the retro's rule).** You may read: installed package metadata, strings
  of the installed binary (`grep -a`, `strings`, `file`), the command text of hooks registered in
  `~/.claude/settings.json`, and those tools' own hook scripts, read and never run. Never print
  environment values, tokens, or a transcript's contents. Disclose each such read in the report.
- **Host quirks.** On minius `stat` and `date` are GNU (`stat -f`, `date -j` fail), `python3` is a
  pyenv shim, tmux 3.8 needs `=name:` for `show-options`, zsh does not word-split an unquoted
  variable, and `~/bin/<tool>` is a copy made by `make apply`, not a link.
- **Tests reach tmux only through `tests/tasks/private-tmux`** (a past harness destroyed seven live
  sessions). Fake agents are small scripts named `claude` run as `sh <dir>/claude`, so `ps` shows the
  name; state files in tests go to a scratch `--state-dir`; hook-style tests run inside panes of the
  private server. No test reads or writes the real state directory.
- **The report and docs are published** (dot_files is public): no session names, repository or
  worktree names, private project paths or pane content; sessions as `claude-1`, `claude-2`. Do not
  paste a real record: fixtures use invented names.
- Guardrail 3: measured facts over guesses; a correction you cannot cite means STOP. Guardrail 4:
  merged reports are not rewritten.
- No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `bin/agent-state-probe` (extend)
- `tests/agent-state/reader-smoke.zsh` (new, with any fixtures and stubs under `tests/agent-state/`):
  **a NEW file; do not edit `smoke.zsh` or `state-smoke.zsh`**
- `docs/AGENT-STATE-SIGNALS.md` (append a "Reader" section only)
- `Makefile` only so that `check-agent-state-tests` also runs `reader-smoke.zsh`, and its help line
- `tests/tasks/no-job-word.allow`: **two** lines are certain, one for the probe and one for
  `reader-smoke.zsh`, for the `@job-id` read, each with its reason; name Python identifiers `old_id`, not
  `job_id`, so no further lines are needed
- `docs/stages/stage-45-REPORT.md`

Not this stage: `.agents/hooks/*`, `bin/claude-launch`, `bin/check-claude-launcher`.

## Enumerated tests

All in `reader-smoke.zsh`, on a private tmux server with fake agents and scratch state
directories. **Run every new assertion once at the base and report which fail.** Expected red at the
base: every assertion about the `record` field, the `blocked` verdict, a stranded or stale reason,
`--stuck-after`, the key function, engine-from-record and the harness rule. Expected green at the base:
assertions whose verdict the base signals already give with the record ignored (several of tests 1, 3,
5, 7, 8 and 15), and tests 16 and 17. Do not pre-claim a count; report the exact list.

1. `idle` record, quiet pane, no CPU: `idle`; with a CPU burn in the tree: `working` (the record does
   not override a busy signal).
2. Fresh `working` record (`age` under `--stuck-after`), everything else quiet: `working`, reason
   names the record.
3. `working` record older than `--stuck-after`, quiet pane, no CPU, no tool child: **`idle`**, record
   field `stranded working`, reason says so.
4. The same record with pane output inside `--idle-after`: `working`. With CPU at or above the
   threshold: `working`.
5. The same record with a tool child (the fake agent has a `sleep 300` child started after `since`):
   `working`; also when the tool child is a grandchild (a shell that runs `sleep`). With a child started
   BEFORE `since` (a fake MCP helper): `idle` (stranded).
6. Fresh `blocked`: `blocked`. `blocked` older than `--stuck-after`, everything quiet: still `blocked`,
   never `idle`. `blocked` plus a CPU burn: `working`.
7. `ended` record: not busy, reason says ended; quiet signals give `idle`.
8. Record whose non-null `pid` is not running, or is a process of another name: stale, ignored, reason
   says "process gone", it supplies no engine; the verdict follows the other signals. A record with
   `pid: null` and `blocked` is NOT stale: the verdict is `blocked`. A fake agent run as `sh <dir>/claude`
   (its `comm` is `sh`) is matched by `args`. A `since` in the future counts as fresh.
9. Unreadable records (invalid JSON, wrong `v`, unknown `state`, no `since`, 5 KB file, a symlink): each
   ignored with "unreadable record", the probe exits 0, the rest of the output is unaffected.
10. A session with a valid, non-stale record with a live matching `pid` and no engine option takes the
    engine from the record; with a null `pid`, or a stale record, it stays `unknown`; with an engine
    option present, the option wins.
11. Key function: the probe's file key equals the writer's (read its sanitization lines) for a table of
    inputs. tmux rewrites some characters in session names, so exercise dots, a leading dot and odd
    characters through `@session-id` and `@job-id`, which tmux does not rewrite, and spaces and plain names
    through the session name; include neither-option and both-options cases.
12. `--stuck-after N` and `--idle-after N` change the outcomes of tests 3 and 4 as asserted; the defaults
    are 180 and 120.
13. `--json` parses one object per line and carries the `record` field; `--anon` output names no path
    and no session, in text and JSON, including for stale and unreadable records.
14. End to end: run the real `.agents/hooks/agent-state-write` inside a private-server pane with payloads
    `UserPromptSubmit` then `Stop` (a scratch `XDG_STATE_HOME`), give the probe
    `--state-dir <that scratch dir>/agent-tasks/state` (the harness rule ignores `XDG_STATE_HOME`), and set
    an engine option on that session (a plain pane has no `claude` ancestor, so the writer records a null
    `pid` and, with no option, the verdict would be `unknown`); the probe reads what the writer wrote:
    `working` then `idle`.
15. The probe never writes: checksums of the scratch state directory before and after every run are
    identical, and a logging `tmux` stub shows only `list-sessions`, `list-panes` and `display-message`.
16. The existing suites still pass: `smoke.zsh` (41) and `state-smoke.zsh` (148).
17. No live state touched: checksums (never contents) of `~/.claude/settings.json`,
    `~/.claude/local/claude`, the sorted file names under `~/.codex` and `~/.config/herdr/config.toml`
    before and after the whole run; identical. The real state directory is NOT compared (a live session may
    write there during the run); instead assert that no test passed it, and that a run under the harness
    variable without `--state-dir` read no records (test 18).
18. Under `AGENT_STATE_PROBE_HARNESS` with no `--state-dir` and a planted decoy record in a fake
    `XDG_STATE_HOME`, the probe ignores the decoy and reports `record none`.

## Definition of Done

Run each at the pinned revision FIRST and record the baseline:

- `make check` exits 0 (record any pre-existing failure by name).
- `make check-shell` exits 0; the probe is Python and is skipped by it, so also
  `python3 -m py_compile bin/agent-state-probe`.
- `make check-agent-state-tests` exits 0, stable over three runs, with the new tests seen failing at the
  base as listed above.
- `zsh tests/tasks/no-job-word.zsh` exits 0.
- Known pre-existing failure, recorded not fixed and **not a Block**: `tests/tasks/hibernate-smoke.zsh`
  fails two assertions ("the other checkout's twin is started" and "... and reported back"). Run THAT
  file alone once at the end; do not run `make check-tasks-tests`, which runs `launchctl` on its own
  test labels.
- Commit message, exactly: `feat(agent-state): the probe reads the state files; a stranded working record is called stale`

## Report (`docs/stages/stage-45-REPORT.md`)

Exact commands and output, versions, the baseline, the full rule table as implemented with any rule you
could not apply as written, the tests seen failing at the base, every deviation and every read beyond the
listed files, open questions. End with what stage 46 (`task-hibernate --wait`) needs from the verdicts
(`working`, `blocked`, `idle`, `unknown`), the things only a real run can settle (the live validation
above), and what is still unmeasured: other engines (codex, agy, grok have no hooks wired yet), whether a
pane's title distinguishes a pending dialog from a prompt, and the behaviour of concurrent hooks.

## Blocked protocol

If a case is unclear, if a test would need a real agent or a live file, or if the work needs a file outside
the allow-list: stop, write the report with `Status: BLOCKED`, what you tried and what you need. Commit only
the report. A pre-existing red named in the Definition of Done is not a reason to block.
