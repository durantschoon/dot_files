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
