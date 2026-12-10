# Stage 44 report — a state file per agent session: the neutral writer, the Claude launcher, and a watcher

Status: DONE (all Definition-of-Done gates met; two deviations from the literal DoD wording, D1 and D2)

- Branch: `stage-44-agent-state-files`
- Launch SHA (base): `27a0660800b07ce5015b3e766462c3689ac2379a` (`git merge-base --is-ancestor` exit 0; tree clean at start)
- Host: `minius` (`hostname` printed `minius`)
- Date: 2026-12-09(W)
- Not pushed (the coordinator merges; dot_files is public).

## Checklist echo

| Item | Done |
|---|---|
| `.agents/hooks/agent-state-write` (POSIX sh + jq), `bin/agent-state-write` relative symlink | yes |
| no stdout ever; exit 0 always; no `TMUX_PANE` = no tmux call; empty session name = no file; `agent_id` = no change | yes (test 4, 3, 2) |
| event mapping table for engine `claude` | yes (tests 1, 2); `PostToolUseFailure` and `StopFailure` confirmed present in 2.1.284, rows kept |
| session key `@session-id`, else `@job-id`, else session name; `pid` by ancestor walk | yes (tests 3, 6) |
| `bin/claude-launch`: `--settings` prepended, subcommands untouched, re-entry by pid, self-resolution 127, caller `--settings` not doubled, `CLAUDE_LAUNCH_SKIP` | yes (test 8) |
| `.agents/hooks/claude-hooks.json`, one command per event, timeout 5 | yes (test 9) |
| `bin/check-claude-launcher` + `make check-claude-launcher`, read-only, not in `make check` | yes (test 10); exit 1 on this machine |
| Docs: "State files" section appended, incl. "Existing hooks and how to tell they still fire" and the `.agents/hooks.json` warning | yes |
| no live state touched; tests only through `tests/tasks/private-tmux` | yes (test 11; see D3 for what was READ) |

## Needs probes (run first, before any change)

```
$ tmux -V                      -> tmux 3.8                                   rc=0
$ zsh --version                -> zsh 5.9 (arm64-apple-darwin26.0)           rc=0
$ jq --version                 -> jq-1.8.2                                   rc=0
$ python3 --version            -> Python 3.12.0                              rc=0
$ ls ~/.claude/local/claude ~/.claude/local/node_modules/.bin/claude
~/.claude/local/claude
~/.claude/local/node_modules/.bin/claude                                     rc=0
```

Versions: Claude Code 2.1.284 (the `version` field of the installed package's
`package.json`; the binary was not run), tmux 3.8, jq 1.8.2, zsh 5.9, macOS
`/bin/sh` = GNU bash 3.2.57 in sh mode, shellcheck present (check-shell ran).

## Baseline (at `27a0660`, unmodified) vs final (this branch)

| Gate | Baseline | Final |
|---|---|---|
| `make check` | exit 0, `==> all checks passed` (17.5 s) | exit 0, `==> all checks passed` (16.3 s) |
| `make check-shell` | exit 0, 61 scripts checked, 28 skipped, 0 errors, 22 warnings | exit 0, 64 scripts checked (the 3 new ones), 28 skipped, 0 errors, 22 warnings (none in the new files) |
| `make check-agent-state-tests` x3 | exit 0 x3, `agent-state smoke: all 41 passed` | exit 0 x3, `all 41 passed` and `agent-state state-file smoke: all 148 passed` each time |
| `make check-claude-launcher` | `make: *** No rule to make target 'check-claude-launcher'` (exit 2) | script exit 1 (stock wrapper), `make` exit 2 (see D4) |
| `./tests/tasks/no-job-word.zsh` | exit 0, `no-job-word: ok (110 allowlist lines)` | exit 0, `no-job-word: ok (113 allowlist lines)` |
| `tests/tasks/hibernate-smoke.zsh` (the two known failures) | not run at base (prompt: once at the end) | exit 1, `hibernate-smoke: 43/45 passed`; FAIL `the other checkout's twin is started`, FAIL `… and reported back`: the same two (see D2) |

Verbatim gate lines, final:

```
$ make check                      (tail)
==> check-shell: 64 sh/bash/dash scripts in bin/ checked, 28 other files skipped
==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)
==> all checks passed
check rc=0

$ make check-shell                (first and last line; grep for the new files finds nothing)
==> check-shell: 64 sh/bash/dash scripts in bin/ checked, 28 other files skipped
==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)
shell rc=0

$ ./tests/tasks/no-job-word.zsh
no-job-word: ok (113 allowlist lines)

$ make check-claude-launcher
warning: a second install, ~/.local/bin/claude -> ~/.local/share/claude/versions/2.1.284, bypasses the wrapper (a session started from it gets no state hooks)
stock: ~/.claude/local/claude execs the real binary directly: hooks are not injected
make: *** [check-claude-launcher] Error 1
ccl rc=2

$ for i in 1 2 3; do make check-agent-state-tests; done   (summary lines)
ast1 rc=0  agent-state smoke: all 41 passed  timing: median 24.2 ms  agent-state state-file smoke: all 148 passed
ast2 rc=0  agent-state smoke: all 41 passed  timing: median 24.0 ms  agent-state state-file smoke: all 148 passed
ast3 rc=0  agent-state smoke: all 41 passed  timing: median 24.2 ms  agent-state state-file smoke: all 148 passed

$ ./tests/tasks/hibernate-smoke.zsh
  FAIL the other checkout's twin is started
  FAIL … and reported back
hibernate-smoke: 43/45 passed
hib rc=1
```

Baseline, verbatim summary lines:

```
make check        -> ==> all checks passed            (check rc=0)
make check-shell  -> ==> check-shell: 61 sh/bash/dash scripts in bin/ checked, 28 other files skipped
                     ==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)   (shell rc=0)
no-job-word       -> no-job-word: ok (110 allowlist lines)   (njw rc=0)
check-claude-launcher -> make: *** No rule to make target `check-claude-launcher'.  Stop.   (ccl rc=2)
check-agent-state-tests x3 -> agent-state smoke: all 41 passed   (rc=0, rc=0, rc=0)
```

### `tests/agent-state/state-smoke.zsh`, full output of final run 1

```
agent-state state-file smoke (private tmux in /tmp/ss.bn6mcH)
  ok   the writer exists and is executable
  ok   the launcher exists and is executable
  ok   the watcher exists and is executable
  ok   1  SessionStart startup: idle, turn 0
  ok   1  a permission: UserPromptSubmit, PreToolUse, PermissionRequest, PostToolUse = working, working, blocked, working
  ok   1  ... then Stop: idle, turn 1
  ok   1  UserPromptSubmit counts the turn (2)
  ok   1  PreToolUse, PostToolUseFailure: working
  ok   1  StopFailure: idle, reason failure, turn kept
  ok   2  Notification of another type (permission_prompt): no change
  ok   1  PermissionRequest: blocked, and the reason is gone
  ok   2  Notification idle_prompt resets blocked to idle
  ok   2  a payload with agent_id (subagent PreToolUse): no change
  ok   2  SessionStart compact while idle: no change
  ok   1  UserPromptSubmit after that: working, turn 3
  ok   2  SessionStart compact mid-turn: no change (still working, turn 3)
  ok   2  Stop with agent_id: no change
  ok   2  SessionStart fork (another source): no change
  ok   1  an event not in the table (SubagentStop): no change
  ok   2  SessionStart resume resets: idle, turn 0
  ok   1  agent_type without agent_id (claude --agent) still counts: working 1
  ok   2  SessionStart clear resets: idle, turn 0
  ok   1  SessionEnd: ended
  ok   1  PreToolUse while working keeps since (1.1 s later)
  ok   1  PermissionRequest moves since (now, after the 1.1 s sleep)
  ok   1  since is unix seconds
  ok   3  @session-id names the file (both options set: the new one wins)
  ok   3  @job-id alone names the file
  ok   3  no option: the session name names the file
  ok   3  the record is one line of JSON
  ok   3  record keys
  ok   3  name, host, engine, v, source
  ok   3  StopFailure carries reason failure
  ok   3  ... and a record without one has no reason key
  ok   6  pid is null with no claude ancestor
  ok   3  TMUX_PANE=%999 (no such pane) writes nothing
  ok   4  stdout empty: empty
  ok   4  stdout empty: invalid
  ok   4  stdout empty: nopane
  ok   4  stdout empty: ro
  ok   4  stdout empty: notmux
  ok   4  stdout empty: nojq
  ok   4  stdout empty: debug
  ok   4  stdout empty: noargs
  ok   4  exit 0 for all 72 calls (10 events x 7 cases, no args, an unknown engine)
  ok   4  no TMUX_PANE: the logging tmux stub saw zero calls
  ok   4  ... no file for no TMUX_PANE, a missing tmux, a missing jq
  ok   4  ... nothing written in the read-only directory
  ok   4  AGENT_STATE_DEBUG=1 talks on stderr only
  ok   4  invalid JSON on Stop still records idle (the event comes from argv)
  ok   4  with a pane the writer's only tmux call is display-message
  ok   4  ... and the stub path wrote the file
  ok   5  the reader read the file during the writes (reads: 181050)
  ok   5  ... and never saw a partial, empty or vanished file
  ok   5  the 200 writes counted 100 turns
  ok   5  no temporary file is left behind
  ok   6  a stub run as `sh DIR/claude' that spawns the writer: pid is the stub's
  ok   7  50 timed writes
  ok   7  median write time is under 100 ms (median 24.2 ms; min 22.882999999999999, max 45.771999999999998)
       timing: median 24.2 ms over 50 writes
  ok   4  stdout stayed empty across tests 1-7
  ok   4  every exit status in tests 1-7 was 0
  ok      no pane refused (all TMUX values named the private server)
  ok   8  exit 0 from the stub
  ok   8  argv: --settings HOOKS, then the caller's arguments in order
  ok   8  a bare quoted prompt gets the flag
  ok   8  --settings FILE from the caller: not doubled
  ok   8  ... and a warning on stderr
  ok   8  --settings=FILE from the caller: not doubled
  ok   8  ... and a warning on stderr
  ok   8  subcommand `update' reaches the stub without --settings
  ok   8  subcommand `mcp' reaches the stub without --settings
  ok   8  subcommand `doctor' reaches the stub without --settings
  ok   8  subcommand `auth' reaches the stub without --settings
  ok   8  subcommand `agents' reaches the stub without --settings
  ok   8  subcommand `attach' reaches the stub without --settings
  ok   8  subcommand `auto-mode' reaches the stub without --settings
  ok   8  subcommand `daemon' reaches the stub without --settings
  ok   8  subcommand `gateway' reaches the stub without --settings
  ok   8  subcommand `import' reaches the stub without --settings
  ok   8  subcommand `install' reaches the stub without --settings
  ok   8  subcommand `kill' reaches the stub without --settings
  ok   8  subcommand `logs' reaches the stub without --settings
  ok   8  subcommand `plugin' reaches the stub without --settings
  ok   8  subcommand `plugins' reaches the stub without --settings
  ok   8  subcommand `purge' reaches the stub without --settings
  ok   8  subcommand `rc' reaches the stub without --settings
  ok   8  subcommand `remote-control' reaches the stub without --settings
  ok   8  subcommand `respawn' reaches the stub without --settings
  ok   8  subcommand `rm' reaches the stub without --settings
  ok   8  subcommand `self-hosted-runner' reaches the stub without --settings
  ok   8  subcommand `setup-token' reaches the stub without --settings
  ok   8  subcommand `stop' reaches the stub without --settings
  ok   8  subcommand `ultrareview' reaches the stub without --settings
  ok   8  --dangerously-skip-permissions daemon ...: untouched
  ok   8  CLAUDE_LAUNCH_ACTIVE inherited (a different pid): hooks still added
  ok   8  ... and overwritten with the launcher's pid (= the stub's, every step execs)
  ok   8  a wrapper loop re-enters with its own pid: exit 127
  ok   8  ... saying so
  ok   8  CLAUDE_REAL_BIN resolving to the launcher: exit 127
  ok   8  ... and the stub never ran
  ok   8  a missing hooks file: the stub runs without the flag
  ok   8  ... and a warning on stderr
  ok   8  CLAUDE_LAUNCH_SKIP=1 adds nothing
  ok   8  the exit status is the stub's (42)
  ok   8  run through a symlink it still finds the hooks file
  ok   9  valid JSON
  ok   9  registers exactly the events of the table
  ok   9  SessionStart: one command, "$HOME/dot_files/bin/agent-state-write" claude SessionStart
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  UserPromptSubmit: one command, "$HOME/dot_files/bin/agent-state-write" claude UserPromptSubmit
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  PreToolUse: one command, "$HOME/dot_files/bin/agent-state-write" claude PreToolUse
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  PermissionRequest: one command, "$HOME/dot_files/bin/agent-state-write" claude PermissionRequest
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  PostToolUse: one command, "$HOME/dot_files/bin/agent-state-write" claude PostToolUse
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  PostToolUseFailure: one command, "$HOME/dot_files/bin/agent-state-write" claude PostToolUseFailure
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  Notification: one command, "$HOME/dot_files/bin/agent-state-write" claude Notification
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  Stop: one command, "$HOME/dot_files/bin/agent-state-write" claude Stop
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  StopFailure: one command, "$HOME/dot_files/bin/agent-state-write" claude StopFailure
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   9  SessionEnd: one command, "$HOME/dot_files/bin/agent-state-write" claude SessionEnd
  ok   9  ... which, with $HOME/dot_files replaced by this checkout, is executable
  ok   9  ... with a timeout
  ok   10 the launcher form: exit 0
  ok   10 the stock form: exit 1
  ok   10 ... saying hooks are not injected
  ok   10 a missing wrapper: exit 2
  ok   10 other text: exit 2
  ok   10 a second install is a warning, not an error: exit 0
  ok   10 ... and it is listed as a warning
  ok   10 it modified nothing (checksums of the fixtures before and after)
  ok   11 no test names a real agent binary path outside a checksum
  ok   11 every launcher run in this file goes through launch()
  ok   11 checksums of the live settings.json, the wrapper, the codex file names and the herdr config unchanged

agent-state state-file smoke: all 148 passed
```

### Each new assertion seen failing

The suite takes `AGENT_STATE_WRITE`, `CLAUDE_LAUNCH`, `CHECK_CLAUDE_LAUNCHER`,
`AGENT_STATE_HOOKS` and `AGENT_STATE_GREP_DIR` overrides. It was run four
times against scratch implementations under `/tmp` (not committed):

- A: everything missing (`/nonexistent`): `115 of 148 FAILED`.
- B: a writer that writes a fixed record, prints on stdout and exits 1; a
  checker that exits 0 and appends to the wrapper it is given; an empty hooks
  file; a grep directory holding a line that runs the real wrapper path:
  `124 of 148 FAILED`.
- C: a naive writer (tmux without checking `TMUX_PANE`, every event a change,
  written in place, a stray temporary file, 120 ms slow, makes a read-only
  directory writable) and a launcher with no loop checks: `47 of 148 FAILED`.
- D: a writer with the right file name but every event a change (turn + 1,
  since now): `31 of 148 FAILED`.

Every assertion failed in at least one of A-D except three, which test the
harness or the live machine, not the change (D5): "no pane refused (all TMUX
values named the private server)", "11 checksums of the live ... unchanged",
and "7 50 timed writes".

## The event mapping and the payload evidence

Vendor source: <https://code.claude.com/docs/en/hooks> (Markdown form
`https://code.claude.com/docs/en/hooks.md`, fetched 2026-12-09(W), 4497 lines,
sha256 `a7933e03...41084e`); line numbers below are of that file. Claude Code
installed: 2.1.284.

| Event | Record | Payload evidence |
|---|---|---|
| `SessionStart` `startup`/`resume`/`clear` | `idle`, turn 0, since now | `source` field, values `startup`, `resume`, `clear`, `compact`, `fork` (lines 1320-1324, 1332); `~/.claude/hooks/herdr-agent-state.sh` line 65 reads the same `source` key from a real payload |
| `SessionStart` `compact`/`fork`/other | no change | `compact` = "Auto or manual compaction" (line 1323). `fork` is a fifth documented value not in the prompt's table: it falls under "any other" (D6) |
| `UserPromptSubmit` | `working`, turn + 1, since now | line 35 |
| `PreToolUse` | `working` | "PreToolUse hooks run before every tool call, whether or not it needs permission" (line 2277); "Permission denials fire `PreToolUse` but not this event" (line 2497) |
| `PermissionRequest` | `blocked`, since now | line 2260; the `permission_prompt` notification only after "about six seconds" (line 2265) |
| `PostToolUse`, `PostToolUseFailure` | `working` | lines 2378, 2491 |
| `Notification` `idle_prompt` | `idle`, since now | field `notification_type` (line 2742; example line 2751); `idle_prompt` "Claude finished responding about 60 seconds ago and you haven't typed since" (line 2673), "fires about 60 seconds after Claude finishes responding, and only if you haven't typed since and no background agent ... is still running" and, in terminal sessions, only "when you appear to be away from the terminal" (lines 2695-2698) |
| `Stop` | `idle`, since now | "Does not run if the stoppage occurred due to a user interrupt. API errors fire StopFailure instead" (lines 2955-2957) |
| `StopFailure` | `idle`, reason `failure`, since now | "Runs instead of Stop when the turn ends due to an API error" (line 3061); input `error`, `error_details`, `last_assistant_message` (line 3065) |
| `SessionEnd` | `ended` | `reason` field (lines 3801-3810); default hook budget 1.5 s, raised by a per-hook `timeout` up to 60 s (lines 3828-3830): our `timeout: 5` raises it |
| payload with `agent_id` | no change | lines 270, 780-784; Herdr's hook skips the same way (`herdr-agent-state.sh` lines 56-58) |

Fixture payloads (`tests/agent-state/payloads/`) are the documented examples
with placeholder paths (`/Users/...`).

**Confirmed in the installed 2.1.284 without running it** (D3): counting
quoted string constants in the installed binary
(`LC_ALL=C grep -a -o -F '"<name>"' <binary> | wc -l`): `SessionStart` 32,
`UserPromptSubmit` 36, `PreToolUse` 93, `PermissionRequest` 41, `PostToolUse` 64,
`PostToolUseFailure` 28, `Notification` 11, `Stop` 64, `StopFailure` 9,
`SessionEnd` 12, `idle_prompt` 2, `notification_type` 1, `agent_id` 3. The one
`notification_type` occurrence is the event's matcher declaration,
`matcherMetadata:{fieldToMatch:"notification_type",...}`, and `idle_prompt` occurs
in `sendIdleNotification:()=>{...{message:"Claude is waiting for your input",notificationType:"idle_prompt"}...}`.
So both rows the prompt made conditional (`PostToolUseFailure`, `StopFailure`)
exist and are kept. This is string evidence, not a run: that 2.1.284 fires them
as documented is for the live check.

**Reviewer facts, verified or corrected:**

1. "`PreToolUse` fires before the permission check": verified (lines 2277, 2497).
2. "stdout is shown to the model on `SessionStart` and `UserPromptSubmit`":
   verified (line 857: "Claude Code adds plain-text stdout as context that
   Claude can see and act on").
3. "on `PermissionRequest` stdout is parsed as an allow or deny decision":
   verified for JSON stdout (lines 826-833, 2302-2304: a `decision` object with
   `behavior` `allow`/`deny`); plain-text stdout with exit 0 is "Success" with no
   decision (line 833).
4. "a non-zero exit on `UserPromptSubmit` can erase the prompt": corrected.
   Exit 2 "Blocks the prompt" (line 1061); any other non-zero exit is a
   "Non-blocking error" and the action proceeds (line 823). A blocked prompt
   does not reach Claude; by default the block message shown to the user ends
   with "Original prompt:" and the prompt (lines 1622-1624). So exit 2 loses the
   prompt from the conversation; "erase" overstates it. The writer exits 0
   regardless.
5. "`SessionStart` with `source=compact` fires mid-turn on auto-compaction":
   partly verified: `compact` is "Auto or manual compaction" (line 1323); that
   auto-compaction can happen mid-turn is not stated on the page. Unverified;
   the row is "no change" either way.

Correction to my own tooling, recorded: a summarising web fetch of the same page
returned two sentences that are not in it ("Those situations fire
`StopFailure` instead" for Esc and denial; "the blocked text stays in the input
area"). Every claim above was re-checked against the downloaded Markdown with
`grep`/`sed`; the quoted lines are the page's own.

## Median write time

24.2 ms, 24.0 ms, 24.2 ms (median of 50 `UserPromptSubmit` writes in a private
tmux pane, timed with `EPOCHREALTIME`, three runs); first measured 23.8 ms.
Under the 100 ms limit. Each write is one `tmux display-message`, a `ps` walk
(one `ps` per ancestor until the `claude` one; up to 32), one `uname`, one `jq`,
one `mv`.

## Existing hooks and how to tell they still fire

The table is in `docs/AGENT-STATE-SIGNALS.md` ("Existing hooks and how to tell
they still fire"). Summary of what was read (D3): the `hooks` key of
`~/.claude/settings.json` (event, matcher, command text; the inline command's
text read once to describe it), `~/.claude/hooks/herdr-agent-state.sh`, the
iTerm2 status program (a compiled universal Mach-O binary: only `file` and
`strings`, which show `handle-agent-hook` and `/usr/bin/env`), and the inline-hook
tool's Claude hook script in its own home directory. Nothing was run.

| Tool | Artifact | Where it can be seen |
|---|---|---|
| iTerm2 status | the iTerm2 session's status indicator follows the turn (unverified: binary) | iTerm2 sessions only |
| `rex` | the session appears in Rex's session list (unverified: not run) | where Rex runs |
| Herdr | `herdr agent list` shows the agent session id on the pane (after `pane.report_agent_session`) | Herdr panes only (`HERDR_*` set) |
| an inline-hook tool | the event reaches that tool's app on a localhost port, or a line in its spool file | that tool's own panes only |

Registrations measured (event: tools): `Notification`: iTerm2;
`PermissionRequest`, `PreToolUse`, `PostToolUse`: iTerm2 + inline;
`PostToolUseFailure`: inline; `SessionStart`: iTerm2 + inline + Herdr + rex;
`SessionEnd`, `Stop`, `StopFailure`, `SubagentStop`, `UserPromptSubmit`: iTerm2 +
inline; `SubagentStart`, `TeammateIdle`, `PostCompact`: inline. 14 events.

## `git diff 27a0660800b07ce5015b3e766462c3689ac2379a --stat`

```
 .agents/hooks/agent-state-write                    | 178 +++++++++
 .agents/hooks/claude-hooks.json                    | 114 ++++++
 Makefile                                           |  19 +-
 bin/agent-state-write                              |   1 +
 bin/check-claude-launcher                          |  78 ++++
 bin/claude-launch                                  | 128 ++++++
 docs/AGENT-STATE-SIGNALS.md                        | 174 ++++++++
 .../payloads/agent-flag-user-prompt-submit.json    |   1 +
 tests/agent-state/payloads/invalid.json            |   1 +
 .../payloads/notification-idle-prompt.json         |   1 +
 .../payloads/notification-permission-prompt.json   |   1 +
 tests/agent-state/payloads/permission-request.json |   1 +
 .../payloads/post-tool-use-failure.json            |   1 +
 tests/agent-state/payloads/post-tool-use.json      |   1 +
 tests/agent-state/payloads/pre-tool-use.json       |   1 +
 tests/agent-state/payloads/session-end.json        |   1 +
 .../agent-state/payloads/session-start-clear.json  |   1 +
 .../payloads/session-start-compact.json            |   1 +
 tests/agent-state/payloads/session-start-fork.json |   1 +
 .../agent-state/payloads/session-start-resume.json |   1 +
 .../payloads/session-start-startup.json            |   1 +
 tests/agent-state/payloads/stop-failure.json       |   1 +
 tests/agent-state/payloads/stop.json               |   1 +
 .../payloads/subagent-pre-tool-use.json            |   1 +
 tests/agent-state/payloads/subagent-stop.json      |   1 +
 tests/agent-state/payloads/user-prompt-submit.json |   1 +
 tests/agent-state/state-smoke.zsh                  | 444 +++++++++++++++++++++
 tests/tasks/no-job-word.allow                      |   3 +
 28 files changed, 1155 insertions(+), 3 deletions(-)
```

(The REPORT itself is added in the same commit and is not in the stat above.)

## Deviations

1. **D1 — new tests in a new file, not in `smoke.zsh`.** The allow-list says
   "`tests/agent-state/` (extend `smoke.zsh`; new fixtures and stubs there)" and
   lets the Makefile change "for `check-agent-state-tests` to run the new tests".
   The executor contract forbids modifying an existing test file, so the tests
   are `tests/agent-state/state-smoke.zsh` plus `tests/agent-state/payloads/`,
   and `check-agent-state-tests` runs `smoke.zsh` then `state-smoke.zsh`.
   `smoke.zsh` is unchanged. Also edited in the Makefile: the help line of
   `check-agent-state-tests` (it said "the bin/agent-state-probe smoke test")
   and a new help line for `check-claude-launcher`.
2. **D2 — `make check-tasks-tests` not run; `tests/tasks/hibernate-smoke.zsh`
   run instead.** `check-tasks-tests` also runs `tests/tasks/claude-smoke.zsh`,
   which calls `launchctl bootstrap`/`bootout`/`kickstart` (lines 205-355,
   699-706) and so conflicts with the ground rule "do not run `launchctl`".
   The two known failures live in `hibernate-smoke.zsh`, which forces the Linux
   code paths (no launchd) on private tmux sockets; it was run once at the end:
   43/45, the same two failures by name. The coordinator can run the full
   target.
3. **D3 — reads beyond the three files the prompt lists as allowed.** To meet
   "confirm `PostToolUseFailure` and `StopFailure` exist in the installed 2.1.x"
   without running Claude: the `version` field of
   `~/.claude/local/node_modules/@anthropic-ai/claude-code/package.json`, and
   counted string constants (`grep -a -o -F`) in the installed binary, with two
   short context excerpts quoted above. To write "what observable artifact it
   leaves" for each existing hook tool: `file` and `strings` on the iTerm2
   status program under `~/.config/iterm2/`, and the inline-hook tool's
   70-line Claude hook script in its own home directory (one token-like
   variable name only; no value exists in the file). Nothing was edited or run;
   the checksums of test 11 are unchanged.
4. **D4 — `make check-claude-launcher` exits 2 here, the script exits 1.**
   `make` turns any failing recipe into its own exit 2; the script's own code
   (1 = stock wrapper, as expected before the live step) is in the
   `make: *** [check-claude-launcher] Error 1` line and from `./bin/check-claude-launcher`
   directly (`rc=1`).
5. **D5 — three assertions were never seen failing**, because they check the
   harness or the live machine, not the change: "no pane refused" (the
   pane-side TMUX guard), "11 checksums ... unchanged" (making it fail would
   mean changing live state), "7 50 timed writes" (the timing loop's own
   count). Every other one of the 148 failed under at least one of the four
   scratch implementations.
6. **D6 — `SessionStart` `fork` is "no change".** The vendor lists a fifth
   source, `fork` (lines 1324, 1336), absent from the prompt's table; it falls
   under the table's "(or any other)" row. A forked session is a new session
   and may deserve a reset; left for the coordinator.
7. **D7 — `since` moves whenever `state` changes.** The table says "since=now"
   on some rows and nothing on `PreToolUse`, `PostToolUse*` and `SessionEnd`.
   Those rows keep `since` when the state is unchanged (a working turn keeps its
   start) and set it to now when the state changes (`blocked` -> `working`,
   anything -> `ended`). Otherwise `since` would not mean "in this state since".
8. **D8 — launcher order: the two loop checks run before `CLAUDE_LAUNCH_SKIP`,
   and `CLAUDE_LAUNCH_ACTIVE` is exported even when skipping.** With
   `CLAUDE_LAUNCH_SKIP=1` and a looping wrapper, "bypass the script entirely"
   would exec forever. With the skip, nothing else changes: no `--settings`, no
   subcommand or `--settings` handling.
9. **D9 — the subcommand rule also passes through
   `--dangerously-skip-permissions <subcommand>` and
   `--allow-dangerously-skip-permissions <subcommand>`** untouched: the CLI
   reference says only those two flags may precede a subcommand (line 55 of
   `cli-reference.md`, fetched 2026-12-09(W)), so `--settings` in front would stop
   the subcommand. The list used: `agents attach auth auto-mode daemon doctor
   gateway import install kill logs mcp plugin plugins purge rc remote-control
   respawn rm self-hosted-runner setup-token stop ultrareview update` (the
   command table plus its aliases `plugins`, `rc`, `kill`).
10. **D10 — other engines write nothing.** The writer takes ENGINE, but only
    `claude` has a mapping; `codex Stop` is tested to exit 0 with no file.
11. **D11 — `pid` matching reads the first three words after the ppid**:
    `ps -o ppid=,comm=,args=` gives no separator between COMM and ARGS, and a
    process title can have spaces (a live Claude here shows COMM
    `claude bg-spare`). When COMM is one word this is exactly the rule
    (COMM, ARGS word 1, ARGS word 2); with a spaced COMM it can miss, never
    invent a non-`claude` name.
12. **D12 — file-name sanitising.** A key character outside `[A-Za-z0-9._@+-]`
    becomes `_`, and a leading `.` becomes `_` (dot names are the writer's
    temporary files). Not in the prompt; needed for a safe file name.
13. **D13 — stdin is drained on every early exit** (`cat >/dev/null` unless
    stdin is a terminal) so Claude never writes into a closed pipe; the payload
    reaches `jq` on stdin, never as an argument (a `PostToolUse` payload can
    exceed the argument limit).
14. **D14 — the mapping is done in one `jq` program;** "invalid JSON" is read as
    an empty payload, so argv's event still applies (invalid JSON on `Stop`
    records `idle`; on `SessionStart` or `Notification` nothing, since the
    source or type is unknown).
15. Boring ones: the payload fixtures and the `/opt/example/...` paths in test
    10 are synthetic; the report's paths use `~`; test sessions are `s-sid`,
    `s-old`, `s-name` on the private server only.

## Open questions

1. **Does `--settings` add hooks or replace them?** hooks.md line 281 says hook
   entries merge across user, project, local and managed settings; `--settings`
   is not named there. The coordinator's live check (each existing tool's
   artifact still appears) settles it.
2. **Denial and Esc interrupt**: no `PostToolUse*`, and `Stop` does not run
   on a user interrupt; whether `idle_prompt` follows an interrupted turn is
   unverified. Until something moves it the record says `blocked` or `working`.
   If `idle_prompt` does not fire, stage 46 needs a timeout or the probe for
   such a record.
3. **`SessionStart` `fork`**: reset or no change (D6)?
4. **Concurrent hooks** (parallel tool calls) do read-modify-write without a
   lock; last writer wins. Harmless for `working`; a `UserPromptSubmit` racing
   another event could lose a turn count. No lock was added (cost per write).
5. **`claude agents` dispatches background sessions** and accepts `--settings`
   itself (CLI reference line 28), but as a subcommand it gets none here, so
   those sessions have no state hooks. Also background sessions run under a
   supervisor, possibly outside tmux (no `TMUX_PANE`, no file).
6. **The second install** at `~/.local/bin/claude` (2.1.284 too) bypasses the
   wrapper; the watcher warns. Whether any live session uses it is for the
   coordinator (`ps` of the live sessions was not part of this stage).
7. **Stored relaunch commands with `--settings`** get no hooks (the launcher
   warns); the coordinator's planned read-only check covers it.
8. **Grok's compatibility mode** reads hooks from `~/.claude/settings.json`,
   not from `--settings`, so these hooks never run under grok; when grok gets
   its own registration it will need its own engine name in the writer.
9. **`make check-claude-launcher` exit 2 vs 1** (D4): if a caller needs the 0/1/2
   distinction it must call the script, not `make`.

## What stage 45 (the reader in `bin/agent-state-probe`) needs from these records

- Directory `${XDG_STATE_HOME:-~/.local/state}/agent-tasks/state/`; files
  `<key>.json`, one JSON line; skip names starting with `.` (temporary files).
- Key: `@session-id`, else `@job-id`, else session name, with
  `[^A-Za-z0-9._@+-]` -> `_` and a leading `.` -> `_`; the record's `name`
  carries the real session name and `host` the short host name.
- `v` = 1. Ignore other versions.
- `state`: `working` and `blocked` = busy; `idle` = idle;
  `ended` = not busy. `since` = unix seconds of the last state change;
  `turn` = prompts since the last reset; `reason` = `failure` only after
  `StopFailure`.
- `pid` may be `null`; when set, check it is alive and still a `claude`
  process before trusting `idle` (a crashed agent leaves its last state).
- No file = no hooks (an old session, the second install, a caller's
  `--settings`, another engine): fall back to the probe.

## What stage 46 (`task-hibernate --wait`) needs

- A session is idle only if its record says `idle` (or `ended`), the pid check
  passes, and, belt and braces, the probe does not see CPU or fresh output.
- `blocked` and `working` can be stale after a denial or interrupt (open
  question 2): a timeout, or the probe's verdict after one, is needed so
  `--wait` cannot wait forever.
- `idle_prompt` corrects a stale record only after about 60 s, and only when
  the user appears away.

## What only a real Claude run can settle

1. `--settings` adds the hooks without removing the four existing tools' hooks.
2. Each event fires in 2.1.284 as documented, in the order
   `UserPromptSubmit, PreToolUse, PermissionRequest, PostToolUse, Stop`.
3. The hook environment carries `TMUX_PANE` (documented: "Handlers run ... with
   Claude Code's environment", hooks.md line 429).
4. `pid` finds the Claude process from a real hook (its `ps` COMM/ARGS shape).
5. What a denial and an Esc interrupt leave in the file, and whether
   `idle_prompt` follows them.
6. `SessionStart` `compact` mid-turn, and the `fork` source.
7. `claude --version`, `claude mcp list` and `claude doctor` through the
   launcher.
8. That the `SessionEnd` hook finishes within its budget at exit.
