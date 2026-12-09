# Stage 43 — "idle or working" for every agent engine: measure the signals and write the session-state contract

Branch: `stage-43-agent-state-signals`, based on `main` at the SHA named in the launch
message. Host: `minius` (hostname `minius`). Merges back into `main`; the coordinator
merges and does NOT push (dot_files is public).

Needs: `tmux -V`, `zsh --version`, `python3 --version`, `herdr --version`,
`for c in codex agy grok; do command -v $c; done` and `ls ~/.claude/local/claude`
(all four engines installed here; `claude` is a shell alias, so probe the file).

## Motivation (decided 2026-12-09, central-command `ps-e8tj`)

Durant wants a wait mode for `task-hibernate`: it waits until every agent is **idle and
safe to stop**, then hibernates, runs the commands that follow (a Herdr restart, an OS
update) and revives. His requirement: it must work for every engine dot_files runs
(`claude`, `codex`, `agy`, `grok`), "I like for the system to be usable by multiple kinds
of agents". The design in `ps-e8tj` is a leaning, not a decision: one common state record
per session that `task-hibernate` alone reads; an adapter per engine that writes it; and
a fallback that needs no cooperation from the agent.

What is already measured (re-measure; do not copy):

- `herdr integration status` lists integrations for `claude` (v10), `codex` (v8) and
  `antigravity-cli`, which is `agy` (v3), all current, and one for `grok` that is **not
  installed**. Herdr's `agent_status` comes from those hooks and they only fire in Herdr
  panes, so it is a ground truth only where a session is attached in a Herdr pane.
- The Claude hook `~/.claude/hooks/herdr-agent-state.sh` exits unless `HERDR_ENV`,
  `HERDR_SOCKET_PATH` and `HERDR_PANE_ID` are set. Agent sessions started by launchd
  inside tmux do not carry them, so that hook never fires for them.
- Under tmux 3.8, `show-options -t =name` returns nothing and `=name:` works (fixed in
  `.jobs.zsh`, `8b2057a`). Avoid `show-options`: read the engine from one
  `list-sessions -F '#{@agent-task-engine}|#{@agent-job-engine}'` call. The NEW option
  name wins, the old one is the fallback (as `.tasks.zsh` near 1115 does): live Claude and
  Codex sessions carry only `@agent-job-engine`, agy only `@agent-task-engine`.
- `#{session_activity}` is not pane output (measured: about 467000 s on detached sessions
  where `#{window_activity}` was about 26700 s). "tmux last-activity" in this stage means
  `#{window_activity}`. Several attached sessions showed the same `window_activity` age
  twice in a row, so something periodic may bump it; measure that.
- Live sessions at 2026-12-09, counts only: claude 12, codex 1, agy 1, grok 0. So grok
  cannot be measured and codex and agy rest on one session each.

Nobody has measured whether tmux's last-activity time or the agent's process tree tells
busy from idle for each engine. That is this stage.

## The change

No hook is installed and no live agent is touched. Three deliverables:

### 1. `docs/AGENT-STATE-SIGNALS.md`: what each engine offers

For each of `claude`, `codex`, `agy`, `grok`, with the evidence (the command and its output,
or the file and line read, or the documentation URL and the date fetched):

- Does it have a hook, notify or event mechanism that can run a command when a turn
  starts and ends? What event names, what arguments or stdin, what environment? Is
  `$TMUX` set in the hook's environment when the agent runs inside tmux?
- Where would the hook be configured, and could it be added without editing a file this
  stage may not touch? (Say where; do not edit it.)
- What does the engine's idle prompt look like in its tmux pane? State only the kind of
  thing a check could match (a prompt string, a box), never any pane content from a live
  session (see Ground rules).
- Does the engine have a way to answer "are you busy" from outside (a socket, a status
  command)?

### 2. `bin/agent-state-probe`: a read-only classifier, the fallback signal

A new script (zsh or python3; match the neighbours in `bin/`). For each tmux session (or
the sessions named on the command line) it prints one line: session name, engine (from
the `@agent-task-engine` option, falling back to `@agent-job-engine`), tmux last-activity
age, the CPU time the session's whole process tree used over a sampling window (default
10 seconds, `--window N`), Herdr's state for the pane when Herdr answers, and a verdict
`working`, `idle` or `unknown` with the reason. `--json` prints the same as one JSON
object per line. **`--anon` is required for any run whose output is published**: it
replaces names with `<engine>-N` labels and drops every path, working directory and
terminal title field (Herdr's `agent list` and tmux's `pane_current_path` carry private
repo paths; the script never prints them). The name-to-label mapping goes in a scratch
file outside the repo and is never committed. For tests the script accepts `--tmux CMD`
(a command to use instead of `tmux`, so tests go through `tests/tasks/private-tmux`) and
`--herdr CMD` (a stub), and the thresholds are flags (`--window N`, `--idle-after N`) so
no test waits out a real threshold. The process tree is the descendants of the pane's
`pane_pid`; report the whole tree's CPU and the CPU of the agent process alone, because
MCP helper children burn CPU of their own. Matching a Herdr pane to a tmux session:
`herdr pane process-info --pane ID` shows the pane's foreground `tmux attach-session`
target; match on that, and say "no match" when there is none. It reads only: `tmux list-sessions` and `list-panes` with `-F` formats,
`ps`, and `herdr agent list`. The verdict rule is yours to propose from the measurements
in part 3, written as a small pure function with its thresholds named at the top.

### 3. The measurement, in the report

Run `bin/agent-state-probe` against the live sessions, read-only, **at least 30 times over
at least 20 minutes** (spread the runs; do not run them back to back). Without capturing
any pane content, answer from the numbers, per engine:

- Does tmux last-activity change while the engine works and stay still while it is idle?
  Report how often each of those holds, as counts.
- Does the process tree's CPU time separate working from idle, and at what threshold?
- Where Herdr reports a state, how often does it agree with the other two?
- What is the false "idle" rate (an agent that was working judged idle) for each signal?
  This is the dangerous error: hibernating a working agent loses its turn. Say which
  signal, or which combination, has none in your data, and how many working observations
  that claim rests on.

A "working" ground truth with no cooperation from the agent does not exist, so say what
you used and how weak it is: Herdr's `agent_status` wherever a session is in a Herdr pane;
for Claude Code the modification time of its transcript file (a timestamp, nothing else;
weak in the dangerous direction, since a long tool call writes nothing and so a working
agent reads as idle); for codex the newest file under `~/.codex/sessions/`, for agy under
`~/.gemini/antigravity-cli/` (names and modification times only; unverified candidates).
**A false-idle rate needs at least 20 working observations for that engine and signal;
below that write "insufficient data", and write "unmeasurable" for an engine with no live
session (grok today).** Exclude your own session's process tree from the data: it is
working while you measure.
You may fetch the vendors' public documentation for the hook questions in part 1; cite
each URL and the date.

## Ground rules

- **Read-only on live state.** Allowed: `tmux list-sessions` and `list-panes` with `-F`
  formats, `display-message -p` for a pane's pid, `ps`, `herdr agent list`, `herdr
  integration status`, reading an agent's installed hook or config files, and reading
  file modification times. Not allowed: `tmux capture-pane`, `send-keys`, `attach`,
  `pipe-pane`, `herdr pane read` or `send-text`, reading a transcript's contents, starting
  or stopping any agent, installing or editing any hook or setting (`~/.claude`, `~/.codex`,
  `~/.config/herdr`, any engine's config), and `launchctl`. An ungranted need means STOP.
- **The report and the docs are published** (dot_files is public). They must not contain
  session names, repository or worktree names, paths of private projects, or any pane
  content. Refer to sessions as `claude-1`, `codex-2` and so on, per engine. Numbers and
  engine names only.
- Tests reach tmux only through `tests/tasks/private-tmux`: a harness once fell back to the
  live server and `kill-server` destroyed seven live sessions, which is why that tool
  exists. A test never sets `TMUX_TMPDIR` itself. They use fake agents:
  small scripts that print a spinner and burn CPU while "working" and sit still when
  "idle", and a stub `herdr`. No real agent is started by a test.
- Guardrail 3: measured facts over guesses; a correction you cannot cite ⇒ STOP.
  Guardrail 4: merged reports are not rewritten.
- No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `docs/AGENT-STATE-SIGNALS.md` (new)
- `bin/agent-state-probe` (new)
- `tests/agent-state/` (new: one smoke script, fixtures it needs)
- `docs/stages/stage-43-REPORT.md`
- the `Makefile` only to add a `check-agent-state-tests` target, kept out of `make check`
  as `check-tasks-tests` is, with its line in the help text
- `tests/tasks/no-job-word.allow`, only to add lines for the probe's `@agent-job-engine`
  fallback (the gate `tests/tasks/no-job-word.zsh` fails on any new "job" otherwise; each
  line carries its reason). No other file may contain the word "job".

## Enumerated tests

1. A fake working agent (CPU burn plus changing output) in a private tmux session is
   classified `working`; a fake idle one (sleeping, static pane) is `idle`.
2. CPU burn with a static pane (a long silent computation) is `working`, not `idle`.
3. Changing pane output with no CPU (a redraw loop) is reported with the reason, and the
   verdict follows your rule; the case is asserted either way and the rule's choice is
   explained in the doc.
4. A session with no engine option is `unknown`, not guessed.
5. `--json` output parses, one object per line, with the same fields as the text form.
6. `--window 2` finishes in about 2 seconds plus overhead.
7. The script never calls `capture-pane`, `send-keys`, `attach` or `pipe-pane`: a grep over
   `bin/agent-state-probe` asserts it, and a run with `tmux` replaced by a logging stub
   shows only `list-sessions`, `list-panes` and `display-message`.
8. No live state touched: before and after the whole test run record checksums (never
   contents) of `~/.claude/settings.json`, of the sorted file names under `~/.codex`
   and of `~/.config/herdr/config.toml`. Identical. Do not compare the live session
   count: other agents and launchd change it, so it would make the test flaky; the stub
   log from test 7 is what shows no live tmux was touched.
9. With no `--tmux` and no `--herdr` the script refuses to run inside the test harness
   (an environment variable the harness sets), so a test can never reach the live server by
   forgetting the flag.

## Definition of Done

Run each at the pinned revision FIRST and record the baseline:

- `make check` exits 0 (record the baseline and any pre-existing failure by name; stages
  41 and 42 made it green on a Mac, so a failure at the base is itself a finding).
- `make check-shell` exits 0. It only checks `bin/*` files with an sh, bash or dash
  shebang, so a zsh or Python probe is skipped by it; say which yours is and run
  `shellcheck` or `python3 -m py_compile` on it directly instead.
- `make check-agent-state-tests` and `make check-tasks-tests` exit 0 (the latter runs
  `tests/tasks/no-job-word.zsh`).
- `python3 -m py_compile bin/agent-state-probe` exits 0 if it is Python.
- The new test script exits 0, and each new assertion was seen failing before the change.
- `docs/AGENT-STATE-SIGNALS.md` has all four engines, each claim with its evidence.
- Commit message, exactly: `feat(agent-state): measure idle-or-working signals per engine; add the read-only agent-state-probe`

## Report (`docs/stages/stage-43-REPORT.md`)

Exact commands and output, but of `--anon` runs only (see Ground rules), versions, the baseline, the measurement table per engine (counts,
thresholds, false-idle rates and what they rest on), the ground truth you used and how weak it
is, every deviation, open questions. End with a recommendation: the smallest contract (fields
and where the file lives) that `task-hibernate --wait` could read, which engines can write it
through a hook, which need the fallback, and what stage 44 should build.

## Blocked protocol

If a case is unclear, if a measurement would need a read or action that Ground rules forbid,
or if the fix needs a file outside the allow-list: stop, write the report with
`Status: BLOCKED`, what you tried and what you need. Commit only the report.
