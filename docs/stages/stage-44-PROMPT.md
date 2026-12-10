# Stage 44 — a state file per agent session: the neutral writer, the Claude launcher, and a watcher

Branch: `stage-44-agent-state-files`, based on `main` at the SHA named in the launch
message. Host: `minius` (hostname `minius`). Merges back into `main`; the coordinator
merges and does NOT push (dot_files is public).

Needs: `tmux -V`, `zsh --version`, `jq --version`, `python3 --version`,
`ls ~/.claude/local/claude ~/.claude/local/node_modules/.bin/claude`.

This is **44a**. The reader (`bin/agent-state-probe` learning the files) is **stage 45** and
`task-hibernate --wait` is stage 46; neither is part of this stage. The registrations for Codex,
agy and Grok are a later stage (Durant pre-approved those edits on 2026-12-09, `docs/DECISIONS.md`
in central-command; they are a coordinator step, not an executor's).

## Motivation (decided 2026-12-09, central-command `ps-e8tj`)

Durant wants `task-hibernate` to be able to wait until every agent is **idle and safe to stop**, for
every engine, so an unattended OS update or Herdr restart loses no work: "I like for the system to be
usable by multiple kinds of agents". Stage 43 (merged, report `docs/stages/stage-43-REPORT.md`, doc
`docs/AGENT-STATE-SIGNALS.md`) measured the signals that need no cooperation and recommended: one JSON
file per tmux session under `${XDG_STATE_HOME:-$HOME/.local/state}/agent-tasks/state/`, fields `v`,
`engine`, `state`, `since`, `turn`, `pid`, `source`, written by one engine-neutral script from each
engine's hooks. Durant decided (2026-12-09): the neutral scripts live in **`.agents/hooks/`** (the hidden
form), and **Claude is built first**.

Measured (re-measure; do not copy): `claude` in Durant's shell is an alias for `~/.claude/local/claude`,
a 74-byte POSIX shell wrapper whose only line is `exec ".../node_modules/.bin/claude" "$@"`; the
launchd relaunch commands call that same path; one live session runs from a second install,
`~/.local/bin/claude`. `~/.claude/settings.json` already carries hooks from four tools (an iTerm status
script, `rex`, Herdr, and a fourth with inline `if ...` commands) on about 14 events. Herdr's own hook
fires on `SessionStart` only. The installed Claude Code (2.1.x) accepts `--settings <file-or-json>`.
Reviewer facts, to verify and cite: `PreToolUse` fires before the permission check; a hook's stdout is
shown to the model on `SessionStart` and `UserPromptSubmit`; on `PermissionRequest` stdout is parsed as
an allow or deny decision; a non-zero exit on `UserPromptSubmit` can erase the prompt;
`SessionStart` with `source=compact` fires mid-turn on auto-compaction.

## The change

Four parts.

### 1. `.agents/hooks/agent-state-write ENGINE EVENT` (new; symlinked as `bin/agent-state-write`)

POSIX `sh` plus `jq` (decided: no Python, whose startup here goes through a pyenv shim). A new
directory `.agents/hooks/` at the repo root holds hook scripts any engine's hook configuration can call.
`claude/` is a git submodule, so nothing goes under it. `bin/agent-state-write` is a relative symlink to
`../.agents/hooks/agent-state-write`. If `jq` is missing the script exits 0 and writes nothing.

It reads the hook payload on stdin (it may be absent or garbage), takes the engine and event name from its
arguments, and writes one state file atomically (a temporary file in the same directory, then `mv`).

- **Prints nothing on stdout, ever.** On `SessionStart` and `UserPromptSubmit` stdout is shown to the
  model, and on `PermissionRequest` it is parsed as a decision. Stderr only under `AGENT_STATE_DEBUG=1`.
- **Always exits 0**, including with no `TMUX_PANE`, a missing `tmux` or `jq`, an unwritable directory,
  invalid input. A non-zero exit on `UserPromptSubmit` can erase the user's prompt.
- Median wall time over 50 runs is recorded and is under 100 ms, or the report says why not.
- **A payload carrying `agent_id` (a subagent's event) changes nothing.**

Event mapping for engine `claude` (decided here; cite the payload fields from vendor documentation and
from `~/.claude/hooks/herdr-agent-state.sh`, which parses a real payload; the `Notification` type field is
likely `notification_type`, to be confirmed, and `PostToolUseFailure` and `StopFailure` must be confirmed to
exist in the installed 2.1.x or the row is dropped and reported):

| Event | Record |
|---|---|
| `SessionStart`, source `startup`, `resume` or `clear` | `state=idle`, `turn`=0, `since`=now |
| `SessionStart`, source `compact` (or any other) | no change: auto-compaction fires it mid-turn |
| `UserPromptSubmit` | `state=working`, `turn`+1, `since`=now |
| `PreToolUse` | `state=working` |
| `PermissionRequest` | `state=blocked`, `since`=now |
| `PostToolUse`, `PostToolUseFailure` | `state=working` (this is what clears `blocked`) |
| `Notification` whose payload type is `idle_prompt` | `state=idle`, `since`=now (resets a record left `blocked` or `working` by a denial or an interrupt, whose events are not known to fire `Stop`; **it is not immediate**: the vendor documents it as firing after the prompt has been idle for about a minute, so cite the delay, and say in the docs that a denied permission reads `blocked` until then) |
| `Stop` | `state=idle`, `since`=now |
| `StopFailure` | `state=idle`, `reason=failure`, `since`=now |
| `SessionEnd` | `state=ended` |
| anything else | no change |

`ended` means the agent process exited cleanly; a reader treats it as not busy.

**Session key.** The file is named for the session's immutable id, from
`tmux display-message -p -t "$TMUX_PANE" '#{@session-id}|#{@job-id}|#{session_name}'` (the new option name
first, the old as fallback), else the session name. **An empty session name means write nothing, and the exit
code of `display-message` is not to be trusted:** for a pane that does not exist it exits 0 and prints
empty fields. **No `TMUX_PANE` means no `tmux` call at all and no file** (never `display-message -t ""`,
which could reach another server). The record holds `name`, `host`, `engine`, `v`, `since`, `turn`,
`pid`, `source`, and `reason` when set (`failure` for `StopFailure`).

**`pid`** is the nearest ancestor process of the script whose `comm` basename, or the basename of the first
or second word of its `args` (a script run through an interpreter), equals the engine; unknown is `null`,
never a guess. Walk with a `ps -o ppid=,comm=,args=` loop.

### 2. `bin/claude-launch` and `.agents/hooks/claude-hooks.json`

`bin/claude-launch` is a POSIX `sh` script that runs the real binary
`${CLAUDE_REAL_BIN:-$HOME/.claude/local/node_modules/.bin/claude}` with
`--settings <hooks file>` prepended, then `exec`s it with the caller's arguments unchanged and in order
(including `--resume`, `--continue`, `-p`). It finds the hooks file from **its own resolved path**
(resolve symlinks with a portable `readlink` loop, then `../.agents/hooks/claude-hooks.json`); nothing may
depend on a variable defined elsewhere. It must be unable to block an agent:

- hooks file missing: run without the flag and say so on stderr;
- **a subcommand**: `claude update`, `claude mcp ...`, `claude doctor` and the other documented subcommands
  must not get `--settings` in front of them (the real binary's behaviour with a subcommand after an option cannot be tested without it; the
  routing rule itself is tested with the stub). Take the list of
  subcommand names from the vendor documentation (cite it, with the date) and `exec` the real binary untouched
  when the first argument is one of them; a bare quoted prompt (`claude "explain this"`) is NOT a subcommand and
  does get the flag;
- **re-entry**: the launcher exports `CLAUDE_LAUNCH_ACTIVE=<its own pid>` (`$$`) before it `exec`s. A loop
  (the real binary being a wrapper that execs the launcher again) re-enters with the SAME pid, because every
  step is an `exec`: when `CLAUDE_LAUNCH_ACTIVE` equals its own `$$`, refuse (stderr, exit 127). A value that
  differs was inherited from an ancestor (a nested `claude -p`, or a `claude` started from inside a session): that
  is NOT a loop, so proceed normally, add the hooks and overwrite the variable. It also refuses (exit 127) when
  the real binary resolves to the launcher itself. A plain "already set, so skip" guard is wrong: every `claude`
  started inside a session would inherit it and silently run without hooks;
- **the caller already passed `--settings`**, in either form (`--settings FILE` or `--settings=FILE`): `--settings` takes one value and the later one likely wins,
  so adding ours could silently drop either set. Do not add ours; warn on stderr that the state hooks are
  not injected for this launch. (Merging two settings files is out of scope; the probe fallback covers
  it, and the coordinator checks stored relaunch commands for `--settings` before the live step.)
- `CLAUDE_LAUNCH_SKIP=1` bypasses the script entirely.

`.agents/hooks/claude-hooks.json` registers, in Claude Code's settings format, one command per event of the
table above: `"$HOME/dot_files/bin/agent-state-write" claude <Event>` (the shell expands `$HOME`; launchd's
`PATH` may lack `~/bin`, so it is not called by bare name), each with `"timeout": 5`.

### 3. `bin/check-claude-launcher` (new, read-only) and `make check-claude-launcher`

Reports whether `~/.claude/local/claude` execs `claude-launch` (exit 0), is the stock wrapper (exit 1, "hooks
are not injected"), or is missing or something else (exit 2). It reads that one file's text and lists
`~/.local/bin/claude` (a second install bypasses the launcher: a warning, never an error). It changes nothing.
Not part of `make check` (machine-specific). It is the watcher for the assumption "every launch goes through
the wrapper" (guardrail 8: named, watched, readable).

### 4. Docs

Append a "State files" section to `docs/AGENT-STATE-SIGNALS.md`: the record, the event mapping and why each
row, the launcher, what is not covered (the second install, hand-run binaries from other paths, engines
other than Claude, a caller-supplied `--settings`, denial and interrupt, whose events are unverified), and
**"Existing hooks and how to tell they still fire"**: for each of the four tools that already register hooks
in `~/.claude/settings.json`, read (do not run) its command and write down what observable artifact it
leaves (a file, a log line, an iTerm status change). Leave the fourth tool unnamed: call it "an inline-hook
tool". Also say in the docs that a workspace file named `.agents/hooks.json` is read by agy, so nobody should add
one to dot_files; this stage only creates the directory `.agents/hooks/`. The coordinator needs this for the live check below.

## Coordinator's live steps (NOT this stage; the executor must not do them)

After the merge, and only with Durant's yes: check stored relaunch commands for `--settings` (read-only);
replace the body of `~/.claude/local/claude` so it `exec`s `$HOME/dot_files/bin/claude-launch "$@"`; run
`make check-claude-launcher`; then run ONE short real session in a scratch tmux session (interactive, so a
permission dialog can be tried, since `claude -p` never shows one) and confirm the state file goes
`idle`, `working`, `blocked` on a permission request, `working`, `idle`, **and that each existing tool's
named artifact still appears** (Herdr's hook exits unless `HERDR_*` is set, so its artifact can only be
checked in a Herdr pane; outside one its absence is expected and is not a failure), which is the check that `--settings` adds hooks and does not replace them.
Also try a denial and an Esc interrupt and record what the file shows, and run `claude --version`, `claude mcp list`
and `claude doctor` through the launcher. That needs a real Claude run, which this
stage may not do.

## Ground rules

- **Never touch live state.** Do not edit anything under `~/.claude`, `~/.codex`, `~/.gemini`, `~/.config`,
  `~/Library/LaunchAgents`; do not run `launchctl`; do not start, stop or type into any real agent; do not run
  the real `claude`, `codex`, `agy` or `grok` (a stub stands in; `claude --help` is also not allowed here); do
  not read a transcript's contents. Reading `~/.claude/hooks/herdr-agent-state.sh`, the 74-byte wrapper, and
  the `hooks` keys and command text of `~/.claude/settings.json` (not its other settings) is allowed.
- **Tests never reach the live tmux server.** They go through `tests/tasks/private-tmux` only (a past harness
  destroyed seven live sessions through `TMUX_TMPDIR`; never set it yourself). Hook tests run **inside panes of
  the private server** (so `TMUX` and `TMUX_PANE` come from tmux itself); do not build `TMUX` by hand. A test
  that leaves the executor's own live `TMUX` in the environment would make the writer's plain `tmux` call reach
  the live server. State goes to a scratch
  `XDG_STATE_HOME`.
- **The report and docs are published** (dot_files is public): no session names, repository or worktree names,
  private project paths, pane content; sessions as `claude-1`, `claude-2`. No new home paths where a
  placeholder serves.
- The word "job" appears only where `tests/tasks/no-job-word.allow` permits; add lines only for the `@job-id`
  fallback, in the script, the tests and the doc, each with its reason.
- Guardrail 3: measured facts over guesses, each vendor claim cited (URL and date, or file and line); a
  correction you cannot cite means STOP. Guardrail 4: merged reports are not rewritten.
- No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `.agents/hooks/agent-state-write`, `.agents/hooks/claude-hooks.json` (new)
- `bin/agent-state-write` (new symlink), `bin/claude-launch`, `bin/check-claude-launcher` (new)
- `tests/agent-state/` (extend `smoke.zsh`; new fixtures and stubs there)
- `docs/AGENT-STATE-SIGNALS.md` (append only)
- `Makefile` only for `check-claude-launcher` and for `check-agent-state-tests` to run the new tests
- `tests/tasks/no-job-word.allow` (only the `@job-id` fallback lines)
- `docs/stages/stage-44-REPORT.md`

Not this stage: `bin/agent-state-probe` (stage 45).

## Enumerated tests

All in a private tmux server with fake agents and stubs; no real agent runs.

1. Event mapping: for each row of the table, `agent-state-write claude EVENT` with a realistic payload produces
   the expected record. The real order of a permission: `PreToolUse, PermissionRequest, PostToolUse` after
   `UserPromptSubmit` gives `working, working, blocked, working`, then `Stop` gives `idle`, `turn` 1.
2. `SessionStart` with source `compact` changes nothing; with `startup`, `resume` or `clear` resets. A payload
   with `agent_id` changes nothing. `Notification` with `idle_prompt` resets a `blocked` record to `idle`; a
   `Notification` of another type changes nothing.
3. The file is named for `@session-id`, else `@job-id`, else the session name; the record carries `name`,
   `host`, `engine`, `v`, `since`, `turn`, `pid`, `source`, and `reason` for `StopFailure`. An empty session name (including `TMUX_PANE=%999`, a
   pane that does not exist) writes nothing.
4. Stdout is empty for every event and exit status is 0 with empty stdin, invalid JSON, no `TMUX_PANE`, a
   read-only state directory, a missing `tmux` and a missing `jq`. With no `TMUX_PANE` a logging `tmux` stub
   records zero calls and no file is written.
5. The write is atomic: a reader polling in a loop during 200 writes never sees a partial or empty file.
6. `pid`: with a stub named `claude` (a script run as `sh <dir>/claude`, whose `args` carry the name) that
   spawns the writer as a child, `pid` is the stub's; with no such ancestor it is `null`.
7. Median wall time over 50 calls is recorded and is under 100 ms, or the report says why not.
8. `claude-launch` with a stub binary: argv is `--settings <file>` then the caller's arguments in order,
   including `--resume ID` and `-p`; a caller-supplied `--settings FILE` or `--settings=FILE` is not doubled and warns; each documented subcommand
   (`update`, `mcp`, `doctor`, ...) reaches the stub with no `--settings`; a bare quoted prompt does get it;
   `CLAUDE_LAUNCH_ACTIVE` set to a DIFFERENT pid (inherited) still adds the hooks and is overwritten; set to the
   launcher's own pid it exits 127 (simulate the loop with a stub wrapper that execs the launcher); a
   `CLAUDE_REAL_BIN` that resolves to the launcher exits 127 instead of looping; a missing hooks
   file runs the stub without the flag and warns; `CLAUDE_LAUNCH_SKIP=1` adds nothing; the exit status is the
   stub's; run through a symlink to the script it still finds the hooks file.
9. `claude-hooks.json` is valid JSON, registers every event of the table, every command is
   `"$HOME/dot_files/bin/agent-state-write" claude <Event>`; the test replaces the `$HOME/dot_files` prefix with
   this worktree's root and checks that the result is an executable (before the merge `$HOME/dot_files` does not
   have the script yet); each command has a `timeout`.
10. `check-claude-launcher` against fixture wrappers: the launcher form is exit 0, the stock form exit 1, a
    missing file or other text exit 2; a second-install fixture is a warning; it modifies nothing (checksum
    before and after).
11. No live state touched: checksums (never contents) of `~/.claude/settings.json`, `~/.claude/local/claude`, the
    sorted file names under `~/.codex` and `~/.config/herdr/config.toml` before and after the whole run;
    identical. A grep asserts no test invokes the real agent binaries by absolute path.

## Definition of Done

Run each at the pinned revision FIRST and record the baseline:

- `make check` exits 0 (record any pre-existing failure by name).
- `make check-shell` exits 0 for the new `sh` scripts.
- `make check-agent-state-tests` exits 0 and is stable over three runs; each new assertion was seen failing
  before the change.
- `make check-claude-launcher` runs read-only; record its exit code on this machine (expected 1 until the
  coordinator's live step).
- `zsh tests/tasks/no-job-word.zsh` exits 0.
- Known pre-existing failure, recorded not fixed: `make check-tasks-tests` fails two hibernate-smoke assertions
  ("the other checkout's twin is started" and "... and reported back") at the base; run it once at the end and
  say they are the same two.
- Commit message, exactly: `feat(agent-state): a state file per session; claude-launch adds the hooks; a watcher for the wrapper`

## Report (`docs/stages/stage-44-REPORT.md`)

Exact commands and output, versions, the baseline, the event mapping with the payload evidence you used, the
median write time, the "existing hooks and how to tell they still fire" table, every deviation, open
questions. End with what stage 45 (the reader in `bin/agent-state-probe`) and stage 46 (`task-hibernate --wait`)
need from this stage's records, and the list of things only a real Claude run can settle.

## Blocked protocol

If a case is unclear, if a test would need a real agent or a live file, or if the work needs a file outside the
allow-list: stop, write the report with `Status: BLOCKED`, what you tried and what you need. Commit only the
report.
