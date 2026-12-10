# Agent state signals: is an agent working or idle?

What each agent engine dot_files runs (`claude`, `codex`, `agy`, `grok`) offers
for telling "working" from "idle and safe to stop", measured on `minius` on
2026-12-09(W) for stage 43. The consumer is a future `task-hibernate --wait`
(problem `ps-e8tj`): wait until every agent is idle, hibernate, run the
commands that follow, revive. The dangerous error is calling a working agent
idle: hibernating it loses its turn. Calling an idle agent working only makes
the wait longer.

The numbers behind this page, and the recommendation for stage 44, are in
`docs/stages/stage-43-REPORT.md`. Sessions there are `claude-1`, `codex-1` and
so on; no session name, path or pane content appears in either file.

Versions measured: Claude Code 2.1.284, agy 1.5.27, grok 1.0.104 (not running;
docs only), Codex (version not readable: `codex --version` fails to load a
library, see the report's open questions), Herdr 0.9.1, tmux 3.8.

## Summary

| Engine | Turn hooks | Hook config (user level) | Fires inside tmux? | Ask from outside | Fallback signal that works |
|---|---|---|---|---|---|
| claude | yes: `UserPromptSubmit`, `Stop`, `StopFailure`, `Notification` (`idle_prompt`), `SessionStart`/`End` | `~/.claude/settings.json`, or `--settings FILE` | yes; inherits `TMUX` | no | tree CPU, tmux activity |
| codex | yes: `UserPromptSubmit`, `Stop`, `Interrupt`, `SessionStart`/`End`; plus `notify` (turn complete) | `~/.codex/hooks.json`, `[hooks]` in `config.toml` | yes; process carries `TMUX` | no | tree CPU; tmux activity unproven |
| agy | yes: `PreInvocation`, `PostInvocation`, `Stop`, `SessionStart` | `~/.gemini/config/hooks.json`, workspace `.agents/hooks.json` | yes; process carries `TMUX` | no | tree CPU only (its pane redraws while idle) |
| grok | yes: `UserPromptSubmit`, `Stop`, `StopFailure`, `StopCancelled`, `Notification` (`idle_prompt`) | `~/.grok/hooks/*.json` (a new file), `~/.grok/config.toml` | per docs | program-status reports (OSC 7501), not a query | unmeasurable (no live session) |

Herdr's `agent_status` is **not** a hook signal for any of them: the Herdr
integrations for claude (v10), codex (v8) and antigravity-cli (v3) report only
the session identity on `SessionStart`, and the agy one says so in its header:
"Lifecycle state comes from Herdr's screen detection." Herdr's state is a
reading of the screen of a Herdr pane, so it exists only for sessions attached
in one, and in this measurement it never said `working` (see below).

## claude (Claude Code 2.1.284)

**Hook mechanism.** Yes. Events that bracket a turn: `UserPromptSubmit`
("When a prompt is submitted, before Claude processes it"), `Stop` ("When
Claude finishes responding"), `StopFailure` (turn ended by an API error),
`Notification` with type `idle_prompt` ("when Claude Code becomes idle"), and
`SessionStart`/`SessionEnd`. Tool events (`PreToolUse`, `PostToolUse`, ...)
fire inside a turn. Input is JSON on stdin with `session_id`, `prompt_id`,
`transcript_path`, `cwd`, `hook_event_name`, `permission_mode`, plus
`agent_id`/`agent_type` for a subagent. "Hooks inherit Claude Code's
environment" except `OTEL_*` exporter variables (and credentials under HIPAA
settings). Source: <https://code.claude.com/docs/en/hooks>, fetched
2026-12-09(W).

**`$TMUX` in the hook.** Every live Claude process inside tmux carries `TMUX`
in its environment (12 of 12, `ps -E` checked for the variable's presence
only), and none carries `HERDR_PANE_ID` (0 of 12). A hook inherits that
environment, so `$TMUX` and `$TMUX_PANE` are available to it. The same check
shows why the Herdr hook never fires for them: it exits unless `HERDR_ENV`,
`HERDR_SOCKET_PATH` and `HERDR_PANE_ID` are set
(`~/.claude/hooks/herdr-agent-state.sh`, lines 20-22).

**Where it is configured.** `~/.claude/settings.json` already registers hooks
on every turn event (read 2026-12-09: iTerm2's `cc-status`, another tool's
inline hooks, Herdr's `SessionStart` hook). Adding one there means editing
that file, which this stage may not do. Ways that do not edit it: the
`--settings FILE` flag ("takes precedence over project and local settings")
on the command dot_files' launcher builds; or a plugin's `hooks/hooks.json`.
Grok also reads `~/.claude/settings.json` hooks (see grok below), so a hook
there must check which engine is calling it.

**Idle prompt (kind of thing).** An input box drawn with box characters and
a `>` prompt; while working, a spinner line with an "esc to interrupt" hint
above the box. Not verified against a live pane: this stage may not capture
pane content.

**Ask from outside.** No status command or socket was found. Claude writes
`~/.claude/sessions/<pid>.json` per process; only its modification time was
read (it moves at some turns, not all). Its contents were not read, so
whether it holds a state field is an open question.

## codex

**Hook mechanism.** Yes, two. (1) Lifecycle hooks, on in this config
(`[features] hooks = true` in `~/.codex/config.toml`, line 35): events
`UserPromptSubmit`, `Stop`, `Interrupt`, `SessionStart`, `SessionEnd`,
`PreToolUse`, `PostToolUse`, `PermissionRequest`, `PreCompact`/`PostCompact`,
`SubagentStart`/`SubagentStop`, `PreModelRequest`/`PostModelRequest`. Input
is JSON on stdin with `session_id`, `cwd`, `hook_event_name`, `model`, and
`turn_id` on turn-scoped events. Sources:
<https://learn.chatgpt.com/docs/hooks> (redirected from
developers.openai.com/codex/hooks) and
<https://learn.chatgpt.com/docs/config-file/config-reference.md>, both fetched
2026-12-09(W). The docs do not state the hook environment. (2) `notify`: "Command invoked for
notifications; receives a JSON payload from Codex" (config reference); in
practice once per completed turn (`agent-turn-complete`, per third-party
write-ups; not in the official page fetched). This machine's single `notify`
slot is already taken (`config.toml` line 1, the Computer Use client).

**`$TMUX` in the hook.** The live codex process carries `TMUX` (1 of 1) and
no `HERDR_PANE_ID`. The docs do not say whether hooks inherit it; a child
process does by default. Unverified until a hook runs.

**Where it is configured.** `~/.codex/hooks.json` (already holds hooks on
`SessionStart`, `UserPromptSubmit`, `Stop`, the tool events and the subagent
events, read 2026-12-09), inline `[hooks]` in `~/.codex/config.toml`, project
`.codex/hooks.json` (trusted projects only), plugins, or `/etc/codex/hooks.json`.
Every one of the user-level places is an edit to `~/.codex`, which this stage
may not touch.

**Idle prompt (kind of thing).** A composer line with a `›` prompt; while
working, a status line with an elapsed timer and an "Esc to interrupt" hint.
Not verified against a live pane.

**Ask from outside.** No status command found. The newest file under
`~/.codex/sessions/` did not move during the measurement while the one codex
session sat idle, so it could not confirm a working turn either way.

## agy (Antigravity CLI 1.5.27)

**Hook mechanism.** Yes: `SessionStart` ("Fires once when a new conversation
session starts"), `PreInvocation` (before each model call), `PostInvocation`,
`PreToolUse`, `PostToolUse`, and `Stop` ("Fires when the execution loop
terminates"). Input is camelCase JSON on stdin with `conversationId`,
`transcriptPath`, `workspacePaths`, `cwd`, `hookEventName`, `lastUserInput`,
plus `invocationNum`, `stepIdx`, `terminationReason` where they apply; a hook
answers with a JSON object on stdout. The docs do not describe the hook
environment. Source: <https://antigravity.google/docs/hooks.md>, fetched
2026-12-09(W). There is no "turn started" event as such: `PreInvocation`
fires before every model call, so a turn is "busy from the first
`PreInvocation` until `Stop`".

**`$TMUX` in the hook.** The live agy process carries `TMUX` (1 of 1), no
`HERDR_PANE_ID`. Hook inheritance unverified.

**Where it is configured.** Global `~/.gemini/config/hooks.json` (holds one
`PreInvocation` hook today, read 2026-12-09), workspace `.agents/hooks.json`,
or a plugin. The global file is under the engine's config, which this stage
may not touch.

**Idle prompt (kind of thing).** Unknown without reading the pane. Measured
instead: its tmux window activity moved in every sample while Herdr and its
CPU said idle, so its idle screen redraws on a timer. A pane-activity check
can never call agy idle.

**Ask from outside.** None found.

## grok (grok 1.0.104)

No live grok session, so nothing about grok was measured; all of this is
from the documentation installed with it, `~/.grok/docs/user-guide/10-hooks.md`
and `05-configuration.md`, read 2026-12-09(W). Herdr's grok integration is not
installed (`herdr integration status`).

**Hook mechanism.** Yes, and the docs spell out a busy/idle indicator: "A
complete busy and idle indicator takes five registrations. `UserPromptSubmit`
marks the session busy; `Stop`, `StopFailure`, and `StopCancelled` settle it
however the turn ended; the `idle_prompt` `Notification` is the backstop for
the turns that report none of the three" (10-hooks.md, lines 681-684). Key on
`promptId`, since a cancelled turn's report can arrive after the next turn's
`UserPromptSubmit` (line 702). Input is one JSON line on stdin with
`hookEventName`, `sessionId`, `cwd`, `workspaceRoot`, `timestamp`,
`permissionMode`, `promptId` (line 462). The runner sets `GROK_HOOK_EVENT`,
`GROK_SESSION_ID`, `GROK_WORKSPACE_ROOT` and `CLAUDE_PROJECT_DIR` (lines
791-801) and strips grok's credentials (line 789); the rest of the
environment, `$TMUX` included, is not documented either way.

**Where it is configured.** `~/.grok/hooks/*.json` (a new file there needs no
edit to an existing one), `~/.grok/config.toml`, project `.grok/hooks/*.json`,
and, for compatibility, `~/.claude/settings.json` and `~/.cursor/hooks.json`
(lines 64-78). So a hook added to Claude's settings also runs inside grok
unless `[compat.claude] hooks = false`. Hooks wait for folder trust in every
folder but home (line 86).

**Idle prompt (kind of thing).** Not measured.

**Ask from outside.** Not a query, but grok pushes its state: with the
program-status protocol (OSC 7501) it "reports whether it is working, waiting
for you ..., done, or failed" (05-configuration.md, line 481). Inside tmux
that needs `allow-passthrough on` and `program_status = "on"` (line 485).

## The fallback signal: `bin/agent-state-probe`

No hook, no cooperation from the agent. For each tmux session it reads the
engine option (`@agent-task-engine`, else the older one), `window_activity`,
and the CPU time of the pane's whole process tree over a sampling window, plus
Herdr's state where a Herdr pane attaches the session. See its `--help`.

The rule (`verdict()` in the script; thresholds named at its top):

- `unknown` when the session has no engine option (never guessed) or no pane.
- `working` when ANY of: Herdr says `working` or `blocked`; the tree used at
  least `CPU_BUSY_FRACTION` of one core over the window; the pane printed
  something in the last `IDLE_AFTER_SECONDS`.
- `idle` otherwise.

It is an OR because the costs are lopsided: a false "working" only lengthens
the wait, a false "idle" loses a turn. That is also why **pane output with no
CPU (a redraw loop) counts as working** (test 3 of the smoke test): a quiet
CPU and a busy screen is what a turn waiting on a slow network call looks
like, and nothing outside the agent can tell that from a clock redraw. The
price is agy, whose idle screen redraws: the fallback never calls it idle, so
`--wait` needs agy's hook (or a timeout) to make progress.

`blocked` (an agent waiting on a person mid-turn) counts as working: stopping
it loses the turn just as stopping a busy one does.

## What the measurement found

36 probe runs, 10 s windows, 42-70 s apart, over 33.5 minutes on 2026-12-09(W):
14 sessions per run (11 claude, 1 codex, 1 agy, 1 with no engine option),
with the measuring session's own tree left out of every run. Full table in
the stage 43 report. In short:

- **Ground truth is weak.** Nothing outside the agent knows for sure that it
  is working. Used: a Claude transcript modified during the window (18
  observations of 396), the newest file under `~/.codex/sessions/` (never
  moved: 0 of 36) and under `~/.gemini/antigravity-cli/` (1 of 36). Both are
  blind to a long tool call that writes nothing, which is exactly the case
  that matters. Herdr was meant to be the strong one and was not (next point).
- **Herdr's `agent_status` is not a ground truth for tmux sessions.** It
  matched a Herdr pane to the session in 216 of 468 observations and said
  `idle` in all 216, including all 19 where a transcript or session file was
  being written. Treat Herdr `idle` as no evidence; Herdr `working` (never
  seen here) still counts.
- **tree CPU separates Claude's states.** Idle: median 0.008 of a core, 95th
  percentile 0.023. Writing a transcript: median 0.078, lowest 0.014 and then
  0.040. The probe uses 0.02. The agent process alone gave the same answer
  as the whole tree in every observation here (MCP helpers burned little);
  the tree is kept because it cannot be lower.
- **tmux activity moves when Claude works and is still when it idles**:
  changed in 17 of 18 working windows; still in 366 of 378 idle ones. The 12
  exceptions were all attached sessions (12 of 126 attached, 0 of 252
  detached), which fits "something periodic bumps attached sessions", though
  a weak idle label cannot rule out real work.
- **agy's pane redraws while idle**: activity moved in 35 of 35 idle windows
  (CPU 0.001 of a core, Herdr idle). Pane activity is useless for agy.
- **codex printed within 120 s in 18 of 36 idle windows** (moved during the
  window in 3), so the fallback calls an idle codex `working` about half the
  time.
- **False idle**: the combined rule called none of the 18 Claude working
  observations idle; each single signal missed at least one, Herdr all 18.
  18 is under the 20 this stage requires for a rate, so every rate is
  "insufficient data"; codex has 0 working observations and agy 1; grok is
  unmeasurable.

So the fallback is safe-leaning and usable for Claude, too eager for codex,
and never says idle for agy. A hook is what makes `--wait` finish for codex
and agy, and what makes it trustworthy for any of them.

## State files (stage 44, 2026-12-09)

Added by stage 44 (report: `docs/stages/stage-44-REPORT.md`). Claude only so
far; the registrations for codex, agy and grok are a later stage. The reader
(`bin/agent-state-probe` learning these files) is stage 45, and
`task-hibernate --wait` stage 46. Vendor quotes below are from
<https://code.claude.com/docs/en/hooks> (cited as "hooks.md" with the line of
the Markdown version, `https://code.claude.com/docs/en/hooks.md`), fetched
2026-12-09(W); the installed Claude Code is 2.1.284.

### The record

One file per tmux session,
`${XDG_STATE_HOME:-~/.local/state}/agent-tasks/state/<key>.json`, one line of
JSON, replaced atomically (a temporary `.<key>.json.<pid>` in the same
directory, then `mv`), so a reader sees the old record or the new one, never a
part. A reader skips names that start with `.`.

```
{"v":1,"engine":"claude","state":"idle|working|blocked|ended",
 "since":<unix seconds>,"turn":<prompts since the session started>,
 "pid":<agent pid or null>,"source":"hook:claude",
 "name":"<tmux session name>","host":"<short host name>",
 "reason":"failure"}          <- only after StopFailure, gone at the next write
```

- **`<key>`** is the session's immutable id: the tmux option `@session-id`,
  else `@job-id` (sessions created before the 2026-12-06 rename), else the
  session name, read with one
  `tmux display-message -p -t "$TMUX_PANE" '#{@session-id}|#{@job-id}|#{session_name}'`.
  A character outside `[A-Za-z0-9._@+-]` becomes `_`. With no `TMUX_PANE` the
  writer makes no tmux call and writes nothing; an empty session name (which
  is what `display-message` prints, with exit 0, for a pane that does not
  exist) writes nothing.
- **`since`** is when `state` last changed: the rows below that say "since =
  now" set it, and any other row sets it only when the state actually changes
  (so `PreToolUse` during a working turn keeps the turn's start).
- **`turn`** counts `UserPromptSubmit` events; a reset sets it to 0.
- **`pid`** is the nearest ancestor of the writer whose command name, or the
  base name of the first or second word of its arguments (a script run
  through an interpreter), is `claude`; `null` when there is none. Never a
  guess, but not a proof either: a reader should check that the pid is still
  alive and still a `claude`.
- **`ended`** means the agent process exited cleanly (`SessionEnd`); a reader
  treats it as not busy.

### The writer: `.agents/hooks/agent-state-write ENGINE EVENT`

POSIX `sh` plus `jq` (no Python: its startup here goes through a pyenv shim),
also reachable as `bin/agent-state-write` (a relative symlink). It reads the
hook payload on stdin. It **prints nothing on stdout**: Claude Code adds a
hook's plain stdout to the model's context on `UserPromptSubmit` and
`SessionStart` (hooks.md line 857), and on `PermissionRequest` a JSON object
on stdout is the allow-or-deny decision (hooks.md lines 826-833 and 2302-2304).
It **always exits 0**: exit 2 is a blocking error (hooks.md line 822), and on
`UserPromptSubmit` it "Blocks the prompt" (line 1061): the prompt does not
reach Claude and comes back only inside the block message (line 1622-1624). Missing `jq` or `tmux`, an unwritable directory, invalid or empty
input all end in exit 0 with nothing written; `AGENT_STATE_DEBUG=1` says why on
stderr. Median 23.8 ms per write on `minius` (50 writes, test 7).

### The event mapping (engine `claude`)

| Event | Record | Why |
|---|---|---|
| `SessionStart`, source `startup`, `resume` or `clear` | `idle`, turn 0, since now | a new, resumed or cleared session waits for a prompt; `source` values: hooks.md line 1320-1324 |
| `SessionStart`, source `compact`, `fork` or any other | no change | `compact` is "Auto or manual compaction" (hooks.md line 1323), which can fire in the middle of a turn; `fork` (line 1324) was not in the table, so it changes nothing until someone decides it |
| `UserPromptSubmit` | `working`, turn + 1, since now | "When a prompt is submitted, before Claude processes it" (hooks.md line 35); also fires on turns Claude Code starts on its own |
| `PreToolUse` | `working` | fires before every tool call "whether or not it needs permission" (hooks.md line 2277), so before the permission check; a denial fires `PreToolUse` and not `PostToolUseFailure` (line 2497) |
| `PermissionRequest` | `blocked`, since now | "when Claude Code is about to ask you for permission to use a tool" (hooks.md line 2260); immediate, unlike the `permission_prompt` notification, which waits about six seconds (line 2265) |
| `PostToolUse`, `PostToolUseFailure` | `working` | the tool ran (or failed after it started, line 2491), so the turn goes on; this is what clears `blocked` after an approval |
| `Notification`, `notification_type` `idle_prompt` | `idle`, since now | "Claude finished responding about 60 seconds ago and you haven't typed since" (hooks.md line 2673); the field name is `notification_type` (line 2742) |
| `Notification` of another type | no change | |
| `Stop` | `idle`, since now | "Runs when the main Claude Code agent has finished responding. Does not run if the stoppage occurred due to a user interrupt" (hooks.md line 2955-2957) |
| `StopFailure` | `idle`, `reason` failure, since now | "Runs instead of Stop when the turn ends due to an API error" (hooks.md line 3061) |
| `SessionEnd` | `ended` | the session ended (hooks.md line 3798) |
| a payload with `agent_id` | no change | `agent_id` identifies a subagent or in-process teammate (hooks.md line 780-784); `agent_type` alone (a session started with `--agent`) is the main agent and does count |
| anything else, any other engine | no change | |

`PostToolUseFailure` and `StopFailure` both exist in the installed 2.1.284: the
event names are string constants in its binary, and the documented
`notification_type` field is the matcher field it declares for `Notification`
(see the report for how this was checked without running it).

**`idle_prompt` is not immediate.** The vendor documents it as firing about 60
seconds after Claude finishes responding, and only if nobody has typed since
and no background agent is running; in a terminal it shares its timing with
desktop notifications, so it fires only when the user appears to be away
(hooks.md line 2695-2698). So a record left `blocked` or `working` by a turn
that ended without `Stop` stays that way for at least a minute, and whether
`idle_prompt` fires at all after such a turn is unverified (its wording, "after
Claude finishes responding", may not cover an interrupted turn).

**A denied permission reads `blocked`** until a later event moves it: a
denial fires no `PostToolUse`/`PostToolUseFailure` (hooks.md line 2497), and
`Stop` "does not run if the stoppage occurred due to a user interrupt" (line
2956). The same goes for an Esc interrupt during a turn (`working`). A reader
that treats `blocked` as busy waits; that is the safe error. Both cases are
for the coordinator's live check to record.

### The launcher: `bin/claude-launch`

`exec`s the real binary (`${CLAUDE_REAL_BIN:-$HOME/.claude/local/node_modules/.bin/claude}`)
with `--settings <dot_files>/.agents/hooks/claude-hooks.json` in front of the
caller's arguments, unchanged and in order. `--settings` "takes precedence over
project and local settings" for keys, while "Hook entries merge across settings
levels rather than replacing each other" (hooks.md line 281, said there of
user, project, local and managed settings; that it also holds for
`--settings` is what the coordinator's live check confirms). The hooks file
registers one command per event of the table,
`"$HOME/dot_files/bin/agent-state-write" claude <Event>`, timeout 5 s; a
command hook is passed to `sh -c` on macOS and Linux, which expands `$HOME`
(hooks.md line 482). It finds the hooks file from its own resolved path. It
never blocks a launch:

- a subcommand first (`update`, `mcp`, `doctor`, `auth`, `agents`, ... from the
  command table of <https://code.claude.com/docs/en/cli-reference>, fetched
  2026-12-09(W)) is run untouched: "with any other flag ahead of `daemon`, the
  subcommand doesn't run" (the same page). A bare prompt (`claude "explain this"`)
  is not a subcommand and gets the flag;
- a caller's own `--settings` (either form) is left alone and stderr warns that
  the hooks are not injected for that launch;
- a missing hooks file runs the binary without the flag, with a warning;
- `CLAUDE_LAUNCH_SKIP=1` adds nothing;
- a loop exits 127: the real binary resolving to the launcher, or
  `CLAUDE_LAUNCH_ACTIVE` (which the launcher exports as its own pid) equal to
  its own pid, which only an exec chain back into the same process can produce.
  A different value was inherited from an enclosing session and is overwritten.

`bin/check-claude-launcher` (`make check-claude-launcher`, read-only, not part
of `make check`) is the watcher for the assumption this all rests on, that
every launch goes through `~/.claude/local/claude` and that it execs the
launcher: exit 0 when it does, 1 for the stock wrapper ("hooks are not
injected"), 2 when it is missing or something else; a second install at
`~/.local/bin/claude` is a warning.

### What is not covered

- The **second install** (`~/.local/bin/claude`) and any binary run by hand
  from another path: no launcher, no hooks, no state file. The probe is the
  fallback.
- **Engines other than Claude**: codex, agy and grok have no registration yet.
- A caller-supplied **`--settings`**: the hooks are not injected for that
  launch (merging two settings files is out of scope).
- Sessions dispatched by **`claude agents`** and other subcommands: they run
  without the flag.
- **Denial and interrupt**: their events are unverified (above); the record
  stays `blocked` or `working` until `idle_prompt`, if it fires.
- Two hooks firing at once (parallel tool calls) both rewrite the file; the
  last one wins. Both write `working`, so the state is right, but a turn
  counted by one could in principle be lost to the other.

### Do not add `.agents/hooks.json` to dot_files

agy reads a workspace file `.agents/hooks.json` ("Workspace level:
`.agents/hooks.json` at your project root",
<https://antigravity.google/docs/hooks.md>, fetched 2026-12-09(W)). dot_files has
only the directory `.agents/hooks/`, scripts any engine's configuration can
call; a `hooks.json` next to it would start running in every agy session opened
on this repository.

### Existing hooks and how to tell they still fire

`~/.claude/settings.json` already registers hooks from four tools (read
2026-12-09: the `hooks` key and command text only). `--settings` must add to
them, not replace them; after the launcher goes live, each one's artifact
should still appear. Read, not run:

| Tool | Events | What the command does | Observable artifact |
|---|---|---|---|
| iTerm2 status (`~/.config/iterm2/cc-status`) | `Notification`, `PermissionRequest`, `PreToolUse`, `PostToolUse`, `SessionStart`, `SessionEnd`, `Stop`, `StopFailure`, `SubagentStop`, `UserPromptSubmit` | a compiled launcher (a universal Mach-O binary, not readable as a script); its strings show it hands the payload to a helper's `handle-agent-hook` through `/usr/bin/env` | the iTerm2 session's status indicator changes with the turn; only in an iTerm2 session. Unverified: nothing here ran it |
| `rex` | `SessionStart` | `rex __internal session-start --agent claude --feature-session-naming=false`, errors ignored | the session appears in Rex's session list; unverified, `rex` was not run |
| Herdr (`~/.claude/hooks/herdr-agent-state.sh session`) | `SessionStart` (matcher `startup`, `resume`, `clear`, `compact`, `fork`) | exits unless `HERDR_ENV=1`, `HERDR_SOCKET_PATH` and `HERDR_PANE_ID` are set (lines 20-22) and the event is `SessionStart` without `agent_id` (lines 53-58); then sends `pane.report_agent_session` with the session id to Herdr's socket (lines 68-97) | `herdr agent list` shows the agent session id on that pane; only in a Herdr pane, so its absence elsewhere is expected |
| an inline-hook tool | `PermissionRequest`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `SessionStart`, `SessionEnd`, `Stop`, `StopFailure`, `SubagentStart`, `SubagentStop`, `UserPromptSubmit`, `TeammateIdle`, `PostCompact` | an inline `if ...` command (about 3 KB) that runs a script from the tool's own directory in the home directory, or drains stdin and prints `{}`; the script posts the payload to the tool's app on a localhost port when its pane variables are set, or appends a line to its spool file | the event reaches that tool's app (or its spool file); only in that tool's own terminal panes, so its absence elsewhere is expected |

## Reader (stage 45, 2026-12-10)

`bin/agent-state-probe` now folds the state record into its verdict. It only
reads: it never writes, removes or repairs a record (the reader smoke test
checksums its scratch state directory around every run).

**Where.** `--state-dir DIR`, else `$AGENT_STATE_DIR`, else
`${XDG_STATE_HOME:-$HOME/.local/state}/agent-tasks/state`. Under
`AGENT_STATE_PROBE_HARNESS` with neither of the first two, **no records are
read**, so a test that passes no state directory never sees the real one. Each
record is opened with `O_NOFOLLOW`: a record that is a symlink is "unreadable".

**Which file.** `<key>.json`, the key built as the writer builds it:
`@session-id`, else `@job-id`, else the session name; any character outside
`A-Za-z0-9._@+-` becomes `_`, a leading `.` becomes `_`. Both options come from
the one `list-sessions -F` call. For a non-ASCII key the reader tries the
per-character form, then the per-byte form (`tr -c` in a UTF-8 or the C
locale); the test table is ASCII.

**Valid.** A JSON object of at most 4096 bytes with `v` 1, `state` one of
`idle`, `working`, `blocked`, `ended`, a numeric `since`, a string `engine`, and
a `pid` key that is a positive integer or null. Anything else is ignored and
shown as `unreadable`; nothing is guessed.

**The agent process** is the record's `pid` when that is a live process of the
record's engine, else the first process of the engine found breadth-first in
the session's pane trees. A process is of engine E when the basename of its
`comm` (or of `comm`'s first word), or of the first or second word of its `args`
(a second `ps -A -o pid=,args=` call), is one of E's names: the writer's rule,
plus `claude.exe` from the probe's old table.

**What a record contributes** (`age = now - since`, a future `since` counts
as 0; `STUCK_AFTER_SECONDS = 180`, `--stuck-after N`):

| Record | `record` field | Contribution |
|---|---|---|
| none | `none` | nothing |
| invalid, symlink, over 4 KB | `unreadable` | nothing; reason "unreadable record" |
| non-null `pid` not running, or not a process of the record's engine | `stale: process gone` | nothing, and no engine; reason "record from a process that is gone" |
| `pid` null | as its state | judged by the pane tree, never stale |
| `ended` | `ended` | not busy; reason "state file: ended" |
| `idle` | `idle Ns` | nothing: it never overrides a busy signal |
| `working`, age < stuck-after | `working Ns` | busy: "state file: working N s" |
| `working`, age >= stuck-after, corroborated | `working Ns` | busy, naming what corroborated it |
| `working`, age >= stuck-after, nothing corroborates | `stranded working Ns` | nothing; reason "stranded working record: no pane output, no CPU, no tool child" |
| `blocked`, any age | `blocked Ns` | verdict `blocked` unless another busy signal makes it `working`; never `idle` |

**Corroborated**: pane output newer than `--idle-after` or changed in the
window; tree CPU at or above `CPU_BUSY_FRACTION`; Herdr `working` or `blocked`;
or a **tool child**, a descendant of the agent process (of the pane processes
when no agent process is found) that started later than `since` minus 2 s. A
start time is the clock read right after the post-window `ps`, minus `etime`
(`ps -A -o pid=,ppid=,etime=,time=,comm=`, `comm` last). The state writer and
`ps`, with everything below them, and the probe's own processes are never tool
children; a helper started before `since` (an MCP server, a language server)
is not one either.

**Verdicts**, in order of precedence: `working` (any busy signal), `blocked` (a
`blocked` record and no busy signal), `idle`, and `unknown` only as before (no
engine, or no pane). **Engine**: the option wins; a session with no option takes
the record's engine only when the record's `pid` is a live process of it (a
stranded record still names it; a null `pid` or a stale record does not).
`bin/claude-launch` sets no option, so for its sessions this is the only way to
be anything but `unknown`.

Why `blocked` is never idle: after a denial the record stays `blocked` (measured
2026-12-10, 170 s), and a stranded `blocked` and a pending permission dialog
look the same to everything the probe may read without capturing the pane.
`task-hibernate --wait` (stage 46) is to report `blocked` and wait for its
timeout, not treat it as idle.

Not settled by tests: whether the live interrupt case goes `working` then
`idle` at 180 s, a long turn with no tool call and a quiet pane (the remaining
path to a false idle), other engines (no hooks wired), and concurrent hooks.
A follow-up: a writer-side `seen` timestamp moved by every event would let
"stuck" mean "no event for 180 s" instead of "`since` is 180 s old".
