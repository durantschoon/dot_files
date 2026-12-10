# Stage 45 report — the reader: `bin/agent-state-probe` learns the state files, and a stranded record is called stale

Status: DONE (all Definition-of-Done gates met; `hibernate-smoke.zsh` shows only its two known pre-existing reds; deviations D1-D15 below)

- Branch: `stage-45-agent-state-reader`
- Launch SHA (base): `ae756034a00924d80e7a1c74c1c6b4682ee26154` (`main`; the prompt was committed at `90e0cb2`, an ancestor)
- Host: `minius` (`hostname` printed `minius`)
- Worktree: created with `git worktree add -b stage-45-agent-state-reader <dot_files>/.claude/worktrees/stage-45-agent-state-reader ae75603...`, then `git config core.hooksPath githooks`; `git merge-base --is-ancestor ae75603... HEAD` exited 0 and `git status --short` was empty.
- Versions: tmux 3.8, zsh 5.9 (arm64-apple-darwin26.0), Python 3.12.0 (pyenv shim), jq-1.8.2, shellcheck 0.12.0, macOS 27.2.1.
- Not pushed (dot_files is public; the coordinator merges).

## Checklist echo

- [x] Host is `minius`; every `Needs:` probe run first, all exit 0.
- [x] Baseline gates measured on the unmodified base before any edit.
- [x] Part 1 in `bin/agent-state-probe` only: `--state-dir` / `$AGENT_STATE_DIR` / XDG default; the harness rule (no records without one of the first two); `O_NOFOLLOW`; the writer's key; validity; engine from a record; the writer's process-matching rule with a second `ps -A -o pid=,args=` call; `etime` before `comm` with `read_ps` split into 5 fields and every unpacking updated; the record table; corroboration with tool children; the `blocked` verdict; `STUCK_AFTER_SECONDS = 180`, `--stuck-after`, `--idle-after`; the `record` field in text and `--json`; `--anon` unchanged in what it hides. `verdict()` stays pure (the record's contribution is passed in).
- [x] New tests only in the NEW file `tests/agent-state/reader-smoke.zsh` (plus a fixture, `tests/agent-state/reader-agent/claude`); `smoke.zsh` and `state-smoke.zsh` untouched.
- [x] Every new assertion run once against the base commit's probe; the exact red and green lists are below.
- [x] `docs/AGENT-STATE-SIGNALS.md`: a "Reader" section appended, nothing else changed.
- [x] `Makefile`: `check-agent-state-tests` also runs `reader-smoke.zsh`; its help line says so.
- [x] `tests/tasks/no-job-word.allow`: exactly two lines, each with its reason; Python identifiers are `old_id`.
- [x] No live state touched: no edit under `~/.claude`, `~/.codex`, `~/.gemini`, `~/.config`, `~/Library/LaunchAgents`; no `launchctl` from me (see D13 for the read-only `launchctl print` inside `make check`); no real `claude`, `codex`, `agy` or `grok`; no `capture-pane`, `send-keys`, `attach` or `pipe-pane`; no transcript read; `make check-tasks-tests` not run.
- [x] Tests reach tmux only through `tests/tasks/private-tmux`; this suite never sets `TMUX_TMPDIR`, unsets its own `TMUX`/`TMUX_PANE`/`AGENT_STATE_DIR`, and kills only the private server.
- [x] One commit, the exact message, this report in it. Signed (hooks via `githooks`), no `--no-verify`.

## Needs probes (run first)

```
$ tmux -V; echo rc=$?
tmux 3.8
rc=0
$ zsh --version; echo rc=$?
zsh 5.9 (arm64-apple-darwin26.0)
rc=0
$ python3 --version; echo rc=$?
Python 3.12.0
rc=0
$ jq --version; echo rc=$?
jq-1.8.2
rc=0
$ ls ~/dot_files/.agents/hooks/agent-state-write ~/dot_files/bin/agent-state-probe; echo rc=$?
/Users/durant/dot_files/.agents/hooks/agent-state-write
/Users/durant/dot_files/bin/agent-state-probe
rc=0
```

## Baseline (at `ae75603`, unmodified) vs final (this branch)

| Gate | Baseline | Final |
|---|---|---|
| `make check` | exit 0, `==> all checks passed` | exit 0, `==> all checks passed` |
| `make check-shell` | exit 0, 64 scripts checked, 30 skipped, 0 error-level findings, 22 warnings | exit 0, identical counts |
| `python3 -m py_compile bin/agent-state-probe` | exit 0 | exit 0 |
| `make check-agent-state-tests` run 1 / 2 / 3 | exit 0 / 0 / 0: smoke 41 passed, state-smoke 148 passed (each run) | exit 0 / 0 / 0: smoke 41, state-smoke 148, reader-smoke 123 passed (each run); 98.4 s / 100.1 s / 93.4 s |
| `zsh tests/tasks/no-job-word.zsh` | exit 0, `no-job-word: ok (113 allowlist lines)` | exit 0, `no-job-word: ok (115 allowlist lines)` |
| `zsh tests/tasks/hibernate-smoke.zsh` (once, alone, at the end) | not run at the base (the DoD says once, at the end) | exit 1, `hibernate-smoke: 43/45 passed`; FAIL `the other checkout's twin is started`, FAIL `… and reported back` (the two known pre-existing reds; its own "the user's default tmux server is untouched" assertion passed) |

Verbatim tails (the full `make check` output names the Radicle identity and is not pasted):

```
$ make check > base-check.log 2>&1; echo "make check rc=$?"     # same line for the final run
make check rc=0
(last line of both logs) ==> all checks passed
$ make check-shell; echo "check-shell rc=$?"      (tail, base and final identical)
==> check-shell: 64 sh/bash/dash scripts in bin/ checked, 30 other files skipped
bin/xdg-unsplit:34:19: warning: Remove space after = if trying to assign a value (for empty string, use var='' ... ). [SC1007]
==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)
check-shell rc=0
$ python3 -m py_compile bin/agent-state-probe; echo "py_compile rc=$?"
py_compile rc=0
$ zsh tests/tasks/no-job-word.zsh; echo "no-job-word rc=$?"
no-job-word: ok (113 allowlist lines)          # base
no-job-word rc=0
no-job-word: ok (115 allowlist lines)          # final
no-job-word rc=0

# base, three runs of make check-agent-state-tests
run 1 rc=0
agent-state smoke: all 41 passed
agent-state state-file smoke: all 148 passed
run 2 rc=0
agent-state smoke: all 41 passed
agent-state state-file smoke: all 148 passed
run 3 rc=0
agent-state smoke: all 41 passed
agent-state state-file smoke: all 148 passed

# final, three runs
run 1 rc=0
agent-state smoke: all 41 passed
agent-state state-file smoke: all 148 passed
agent-state reader smoke: all 123 passed
real 98.38
run 2 rc=0
agent-state smoke: all 41 passed
agent-state state-file smoke: all 148 passed
agent-state reader smoke: all 123 passed
real 100.08
run 3 rc=0
agent-state smoke: all 41 passed
agent-state state-file smoke: all 148 passed
agent-state reader smoke: all 123 passed
real 93.38

$ zsh tests/tasks/hibernate-smoke.zsh; echo rc=$?
rc=1
  FAIL the other checkout's twin is started
  FAIL … and reported back
hibernate-smoke: 43/45 passed
```

## The rule table as implemented

`age = now - since`, floored at 0 (a `since` in the future is fresh). The agent process is the record's `pid` when that is a live process of the record's engine, else the first process of the engine (the record's, then the option's) found breadth-first in the panes' trees.

| Record | `record` field | Contribution to `verdict()` |
|---|---|---|
| no file (or no state directory: the harness rule) | `none` | nothing (as at the base) |
| not a regular file, a symlink (`O_NOFOLLOW` gives `ELOOP`), over 4096 bytes, not UTF-8 JSON, not an object, `v` not the integer 1, `state` not one of the four, `since` not a finite number, `engine` not a non-empty string, `pid` missing or not a positive integer or null | `unreadable` | nothing; reason "unreadable record (ignored)" |
| non-null `pid` not in `ps`, or in `ps` but not a process of the record's engine | `stale: process gone` | nothing, and it supplies no engine; reason "record from a process that is gone (ignored)" |
| `pid` null | by its state, below | never stale; the agent process comes from the pane tree |
| `ended` | `ended` | not busy; reason "state file: ended" |
| `idle` | `idle Ns` | no busy signal, and it never removes one; reason note "state file: idle N s" |
| `working`, age < `--stuck-after` | `working Ns` | busy: "state file: working N s" |
| `working`, age >= `--stuck-after`, corroborated | `working Ns` | busy: "state file: working N s, older than 180 s but corroborated by ..." |
| `working`, age >= `--stuck-after`, not corroborated | `stranded working Ns` | nothing; reason "stranded working record: no pane output, no CPU, no tool child" |
| `blocked`, any age | `blocked Ns` | `blocked` verdict unless a busy signal makes it `working` (the reason then still carries the blocked note); never `idle` |

Corroborated = any of: pane output newer than `--idle-after` or changed in the window; tree CPU at or above `--cpu-busy` (default `CPU_BUSY_FRACTION`, 0.02) of a core; Herdr `working` or `blocked` (D4); a tool child: a descendant of the agent process (of the pane processes when none is found, D5), not the root itself, whose start (`ps_clock - etime`) is later than `since - 2`, skipping `agent-state-write` and `ps` with everything below them, and the probe's own pid and ancestors. `ps_clock` is read immediately after the post-window `ps` read.

Verdict precedence: `unknown` (no engine, or no pane, whatever the record says) > `working` (any busy signal) > `blocked` > `idle`. Engine: the option, else the record's engine when the record is valid, not stale, and its `pid` is a live process of that engine; a stranded record still supplies it (D6).

Every rule in the prompt's table was applied; the interpretations are D1-D6. No rule had to be dropped.

## The new tests seen failing at the base

`AGENT_STATE_PROBE=<base probe> ./tests/agent-state/reader-smoke.zsh`, with the base commit's `bin/agent-state-probe` (`git show ae75603:bin/agent-state-probe`) copied to a scratch path: exit 1, `agent-state reader smoke: 76 of 123 FAILED`. The base probe rejects `--state-dir` (argparse, exit 2), so the suite's `P` helper re-ran each probe call without `--state-dir` and `--stuck-after` (D7); the first assertion below records that this happened.

Red at the base (76):

-    the probe accepts --state-dir and --stuck-after (no re-run without them)
- 1  ... record field idle Ns
- 2  fresh working record, all quiet: working
- 2  ... the reason names the record
- 2  ... record field working Ns
- 3  ... record field stranded working
- 3  ... reason says stranded
- 4  ... and the record is not called stranded
- 5  the same old record with a tool child (sleep 300 after since): working
- 5  ... the reason names the tool child
- 6  fresh blocked: blocked
- 6  ... record field blocked Ns
- 6  blocked older than --stuck-after, all quiet: still blocked
- 6  ... and the reason still mentions the blocked record
- 7  ended record: record field ended
- 7  ... reason says ended
- 8  pid not running: record field stale
- 8  ... reason says process gone
- 8  pid of a process of another name (sleep): stale
- 8  blocked with pid null is not stale: blocked
- 8  ... and it is matched by args: its record is not stale
- 8  a since in the future counts as fresh: working
- 8  ... at age 0
- 9  unreadable (json): record field unreadable
- 9  ... (json) reason says unreadable record
- 9  unreadable (v): record field unreadable
- 9  ... (v) reason says unreadable record
- 9  unreadable (state): record field unreadable
- 9  ... (state) reason says unreadable record
- 9  unreadable (since): record field unreadable
- 9  ... (since) reason says unreadable record
- 9  unreadable (big): record field unreadable
- 9  ... (big) reason says unreadable record
- 9  unreadable (link): record field unreadable
- 9  ... (link) reason says unreadable record
- 9  the control session (no record): record none
- 10 no option, valid record, live matching pid: engine from the record
- 10 ... and a verdict (idle)
- 12 default --stuck-after: a 170 s working record is fresh: working
- 12 ... record field stranded
- 4  ... and the record is corroborated, not stranded
- 12 --stuck-after 1000 makes the 400 s record fresh: working
- 12 ... record field working
- 12 the constants are named: STUCK_AFTER_SECONDS = 180
- 5  a tool child that is a grandchild (a shell that runs sleep): working
- 5  ... the reason names the tool child
- 5  ... record field stranded
-    ps sample: pid ppid cpu name elapsed, each column apart
- 11 key [k-plain||]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k with space||]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k3|.lead.dot|]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k4|a/b:c*d?e|]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k5||x y.z]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k6|S1|J1]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k7||.hid]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k8|..dd|]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k9|ok@a+b-c_d.e|]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 11 key [k10|sp ace|ignored]: the probe's key is the writer's file
- 11 ... and the probe finds that record for the session
- 13 --json: one object per line, each with a record field
- 13 the text form carries record= on every line
- 13 ... while still showing a stale record
- 13 ... and an unreadable one
- 14 after the writer's UserPromptSubmit: working
- 14 ... from the record
- 14 ... from the record
- 18 ... the decoy record in XDG_STATE_HOME is ignored: record none

Green at the base (47): the verdicts the base signals give with the record ignored, the safety and suite checks (tests 15, 16, 17), and the base parts of 18.

- the probe exists and is executable
- the writer exists and is executable
-    the group A run exits 0
- 1  idle record, quiet pane, no CPU: idle
- 1  idle record with a CPU burn: working (never overrides a busy signal)
- 3  working record older than --stuck-after, quiet, no tool child: idle
- 4  the same old record with CPU at or above the threshold: working
- 6  blocked plus a CPU burn: working
- 7  ... quiet signals give idle
- 8  ... the verdict follows the other signals (idle), not the working record
- 8  ... its blocked state is ignored: idle
- 8  a stale record supplies no engine
- 8  ... so that session stays unknown
- 8  the fake agent's comm is not claude (it runs as sh DIR/claude)
- 9  ... (json) the rest is unaffected: idle like the control
- 9  ... (v) the rest is unaffected: idle like the control
- 9  ... (state) the rest is unaffected: idle like the control
- 9  ... (since) the rest is unaffected: idle like the control
- 9  ... (big) the rest is unaffected: idle like the control
- 9  ... (link) the rest is unaffected: idle like the control
- 9  ... and idle
- 9  every session came out despite the unreadable files
- 10 no option, pid null: engine stays unknown
- 10 ... verdict unknown
- 10 no option, stale record: unknown (as 8)
- 10 an engine option present wins over the record
- 12 default --stuck-after: a 190 s working record, quiet: idle (stranded)
- 4  the stranded record with pane output inside --idle-after 1000: working
- 12 the default --idle-after is 120 (the reason's threshold)
- 12 ... IDLE_AFTER_SECONDS = 120
- 5  a child started BEFORE since (a fake MCP helper): idle
- 13 --anon (text and JSON) names no session
- 13 ... and no path
- 13 ... nor /tmp
- 14 after the writer's Stop: idle
-    no pane refused (all TMUX values named the private server)
- 18 under the harness with no --state-dir: exit 0
- 18 ... and the verdict is the base signals' (idle), not blocked
- 15 the probe ran (20 runs through P)
- 15 every run exited 0
- 15 the scratch state directory was byte-identical before and after every run
- 15 the logging tmux stub saw calls
- 15 ... only list-sessions, list-panes, display-message
- 16 smoke.zsh: all 41 passed
- 16 state-smoke.zsh: all 148 passed
- 17 every --state-dir passed was under this run's scratch dir
- 17 checksums of the live settings.json, the wrapper, the codex file names and the herdr config unchanged

Against the expectation in the prompt: every red is about the `record` field, the `blocked` verdict, a stranded or stale reason, `--stuck-after`, the key function, engine-from-record, the harness rule, or the new `ps` columns. Of the greens, three are verdicts the base gives for a different reason than the reader does: "3 ... idle" (the base ignores the record; the reader calls it stranded), "12 ... a 190 s working record, quiet: idle" (the same), and "5 a child started BEFORE since: idle" (the same). Tests 16 and 17 are green at the base as expected. The two test-14 labels were renamed (to "(working Ns)" and "(idle Ns)") after the base run, which had them both as "14 ... from the record"; the assertions are unchanged.

## `git diff ae756034a00924d80e7a1c74c1c6b4682ee26154 --stat`

```
 Makefile                              |   5 +-
 bin/agent-state-probe                 | 429 +++++++++++++++++++++++++++---
 docs/AGENT-STATE-SIGNALS.md           |  77 ++++++
 docs/stages/stage-45-REPORT.md        | 341 ++++++++++++++++++++++++
 tests/agent-state/reader-agent/claude |  31 +++
 tests/agent-state/reader-smoke.zsh    | 484 ++++++++++++++++++++++++++++++++++
 tests/tasks/no-job-word.allow         |   2 +
 7 files changed, 1326 insertions(+), 43 deletions(-)
```

## Deviations

1. **Process matching is the writer's rule plus `claude.exe`.** A process is of engine E when the basename of its `comm`, of `comm`'s first word, or of the first or second word of its `args` is one of `ENGINE_PROCESS_NAMES[E]` (an engine not in the table: its own name). The table's only name that is not the engine itself is `claude.exe`, kept from the base's table; it can only make more records live (towards busy).
2. **Non-ASCII keys: two candidates.** The writer's `tr -c 'A-Za-z0-9._@+-' '_'` replaces a non-ASCII character once per character in a UTF-8 locale and once per byte in the C locale, and which locale a hook runs under is not measured. The reader tries the per-character key, then the per-byte key, and reads the first that exists. The test table (test 11) is ASCII only; for ASCII the two are identical.
3. **Validity is a little stricter than the prompt's sentence**: `v` must be the integer 1 (not `1.0` or `true`), `since` must be finite (no `NaN`), `engine` non-empty, and the `pid` key must be present (the writer always writes it) and a positive integer or null. All of these are "anything else is ignored" cases.
4. **Herdr `working`/`blocked` also corroborates an old `working` record.** The prompt lists pane output, CPU and a tool child. Herdr busy is already a base busy signal (the verdict is `working` either way); adding it only keeps the `record` field from saying "stranded" while another signal is busy.
5. **Tool children without an agent process.** The prompt defines a tool child as a descendant of the agent process. When there is none (a null `pid` and no engine process in the pane tree), the reader looks under the pane processes instead (not the pane processes themselves), which can only add busy signals.
6. **"Not stale" means "the pid is alive as that engine"**, the table's definition of stale. A stranded `working` record (old but with a live `pid`) still supplies the engine for a session with no option. This is what the coordinator's live validation expects ("for the interrupt, ... `idle` after", for a launcher session, which has no engine option); reading "stale" to include stranded would leave every such session `unknown` forever.
7. **The test re-runs a probe that rejects the new flags.** `P` in `reader-smoke.zsh` re-runs a call that exits 2 without `--state-dir` and `--stuck-after`, so the base run could show which assertions the base signals alone satisfy (the prompt expects some green at the base). On the final probe this never happens, and an assertion ("the probe accepts --state-dir and --stuck-after (no re-run without them)") is red if it does.
8. **Test 16 runs the two existing suites from inside `reader-smoke.zsh`**, so `make check-agent-state-tests` runs `smoke.zsh` and `state-smoke.zsh` twice (about 95 s in all, from about 22 s). They run with `env -u PRIVATE_TMUX_DIR`, so each makes its own private server.
9. **Test 12's defaults.** `--stuck-after`'s default of 180 is shown by behaviour (a 170 s `working` record is fresh, a 190 s one is stranded, with no `--stuck-after`). `--idle-after`'s 120 is shown by the reason's threshold ("< 120s") on a run with no `--idle-after`, plus a `grep` for `^IDLE_AFTER_SECONDS = 120$` and `^STUCK_AFTER_SECONDS = 180$`: waiting out 120 s of quiet pane was not worth the run time.
10. **Test 11 compares the key two ways**: for each row, the real writer (in a pane of the private server) writes into an empty scratch directory, and the probe's `state_key()` (loaded from the probe file with `importlib`) must name the one file it wrote; then the probe, given that directory, must find the record (`working Ns`). Rows: a plain name, a name with spaces, and through the options a leading dot, two leading dots, `/`, `:`, `*`, `?`, a space, the allowed punctuation, `@job-id` alone, both options, and `@session-id` with a space beside an `@job-id`.
11. **A pure `parse_ps()`** was split out of `read_ps()` so the new assertion can parse a fixed `ps` sample (CPU and elapsed time checked separately); `read_args()` is the second `ps` call. `read_ps()`'s table value is the 4-tuple `(ppid, cpu_s, name, elapsed_s)`; `descendants()` and the new `tool_children()` unpack four, `ancestors()` reads `[0]`, and the main loop reads `[1]` (CPU) as before.
12. **Reason wording.** The table's literals are used ("record from a process that is gone", "stranded working record: no pane output, no CPU, no tool child", "state file: working N s"), with "(ignored)" after the stale and unreadable notes. Test 8's assertion checks the reason for "process that is gone" and the `record` field for `stale: process gone`.
13. **`make check` reads `launchctl`.** The ground rules say no `launchctl`; the DoD says run `make check`. Before running it I read its recipe (`make -n check`) and grepped the scripts it calls: the only real `launchctl` calls are read-only `launchctl print` / `print-disabled` (in `check-radicle`, `bin/check-orbstack`, `bin/check-tailscale`); `tests/radicle-smoke.sh` stubs `launchctl`. I ran `make check` at the base and at the end, as the DoD requires. Nothing was loaded, booted or changed.
14. **Negative `--stuck-after` or `--idle-after` exit 64** (usage), like a negative `--window`.
15. **The fixture is a script named `claude` in `tests/agent-state/reader-agent/`**, run as `sh DIR/claude MODE PIDFILE [FIFO]`: it writes its own pid, prints a prompt once, and waits in the shell's `read` (no child, no CPU), with modes `burn`, `child` (`sleep 300 &`) and `helper` (a shell that waits on a FIFO, then runs `sleep 300`: a grandchild started after the helper). `py_compile` leaves `bin/__pycache__/`, which `.gitignore` ignores.

## Reads beyond the listed files

All read-only; nothing printed from live state except as noted.

- In the worktree: `tests/agent-state/smoke.zsh`, `state-smoke.zsh`, `fake-agent`, `herdr-stub`, two payload fixtures (`user-prompt-submit.json`, `stop.json`), `tests/tasks/private-tmux`, `tests/tasks/no-job-word.zsh`, the Makefile's targets, `docs/stages/stage-44-REPORT.md` (its headings and status line, for the report's form), and `docs/stages/README.md`'s stage-45 retro section.
- For the retro's "read every DoD target's recipe" rule: `make -n check`, and `grep` for `launchctl`, `kill-server` and `tmux` in `tests/radicle-smoke.sh`, `tests/link-dotfile-smoke.sh`, `tests/gemini/links-smoke.sh`, `tests/claude/skill-links-smoke.sh`, `tests/homebase/*.sh`, `tests/hygiene/*`, `tests/agent-permissions-smoke.sh`, `bin/check-tailscale`, `bin/check-orbstack`, `bin/check-home-ownership`, `bin/cloud-dirs.sh`; and lines 22-34 and 110-118 of `tests/tasks/hibernate-smoke.zsh`.
- `ps`: once `ps -A -o pid=,ppid=,etime=,time=,comm= | head -3` (three system daemons) and my own shell's line, to confirm the column format on this host; and, after the runs, a `ps` filtered for leftover test processes (none).
- Live files: only checksums by the suites (`~/.claude/settings.json`, `~/.claude/local/claude`, `~/.config/herdr/config.toml`, the sorted file names under `~/.codex`), never contents. No installed package metadata, binary strings or hook scripts were read. The real state directory was never listed or read.

## Open questions

1. **A record's `pid` is not required to be in the session's own pane tree.** A reused pid that happens to be another session's live `claude` would keep a dead session's record live (towards busy, and towards the engine). Requiring tree membership would be stricter; left as written.
2. **The writer's locale** (D2): which form a non-ASCII key takes under a real hook is unmeasured.
3. **`tests/tasks/hibernate-smoke.zsh` reaches tmux with its own `TMUX_TMPDIR` and bare `tmux kill-server`**, not through `private-tmux` (lines 26-31, 117). I ran it once as the DoD says; its own "default server untouched" assertion passed. Pre-existing, not this stage's file.
4. **Test run time** doubled (D8). A Makefile variable could skip test 16 when the target has just run both suites, but that would hide the assertion in the gate.
5. **Concurrent hooks** can write the record between the probe's two `ps` reads; the probe reads the record once, after the window, so the worst case is a record one event stale.

## What stage 46 (`task-hibernate --wait`) needs from the verdicts

- `working`: some signal says busy. Wait.
- `blocked`: a `blocked` record and no busy signal: a pending permission dialog, or a denial that stranded the record. The probe cannot tell them apart without capturing the pane. Report it, wait for the timeout, never hibernate on it.
- `idle`: no busy signal and no `blocked` record. With a record: the record is `idle`, `ended`, stale, unreadable, or a stranded `working` (older than `STUCK_AFTER_SECONDS` with no pane output, no CPU, no tool child). The `record` field says which.
- `unknown`: no engine (no option, and no record with a live `pid` naming one) or no pane. Not safe to hibernate.
- `--json` carries `verdict`, `record` and `reason` per session; `--state-dir` lets its tests point at a scratch directory.

## What only a real run can settle (the coordinator's live validation)

- A denial: `blocked` at 0, 120 and 200 s.
- An Esc interrupt: `working` until 180 s, then `idle` (stranded), for a session started through the launcher with no engine option (D6).
- A Bash tool call sleeping 400 s: `working` throughout (the `sleep` is a tool child started after `since`).
- A long turn with no tool call and a quiet pane, over 200 s: the one remaining path to a false idle. Any `idle` while the agent was working sends this stage back.

## Still unmeasured

- Other engines: codex, agy and grok have no hooks wired, so their sessions never have records; the base signals alone decide.
- Whether a pane's title tells a pending dialog from a prompt (titles are not read).
- Concurrent hooks (parallel tool calls) and what the record looks like between them.

## Recommended follow-up (not this stage)

The writer should record a `seen` timestamp updated on EVERY event (including `PreToolUse` and `PostToolUse`), so that "stuck" can mean "no event for 180 s" rather than "`since` is 180 s old": a long turn with tool calls would then stay fresh, and a stranded record would go stale on its own. It needs a writer change and a new test file, so it is a later stage.
