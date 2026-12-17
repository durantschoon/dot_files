# Herdr contract: what this repo asks of `herdr`

Status: **draft for review** (2026-12-17). Read-only inventory; no code changed.

Purpose: Herdr is optional here (tmux is the durable layer). A second front end
-- for example an Emacs mode behind a `herdr`-compatible shim -- is only
possible if "the same calls" is a written, testable list. This document is that
list: every `herdr` verb the repo's scripts and skills call, the JSON fields
they read, and what they rely on. It is derived from the code on `main`
(commit 107db23) plus the unmerged `herdr-optional-layer` branch (marked
**[branch]**), checked read-only against a live Herdr 0.9.x (client 0.9.5,
server 0.9.1, protocol 22).

Rules this contract keeps:

- **tmux stays the base.** A pane only ever runs `tmux attach` (or an ordinary
  shell). A backend never hosts an agent that tmux does not.
- **Every caller is guarded**, most with `command -v herdr` plus `herdr status`
  reporting `status: running`, or `$HERDR_PANE_ID` for self-targeting.
  Exceptions: `bin/tmux-detach-log:38` and `bin/push-recovery:86` check only
  `command -v herdr` and swallow the call's failure. A backend need
  not exist; when it does, it must answer the calls below the way Herdr does.
- **Guard on `herdr status`, not `HERDR_ENV`** (a tmux-hosted agent does not
  inherit `HERDR_ENV`). One caller still gates on it: `.tasks.zsh:1119,1148`
  require `HERDR_ENV` *and* `HERDR_PANE_ID` before `report-agent` /
  `release-agent`. A backend's panes must therefore set `HERDR_ENV=1` and all
  three IDs, or agent reports are silently lost.
- **This is a CLI contract.** The CLI adds wrapper fields the socket schema
  does not have (`.result.root_pane`, `.result.move_result`; `api schema`
  describes `tab_created` as `tab` only and `pane_moved` as flat), and the
  client, not the server, defines them. `herdr api schema` cannot verify this
  document; only calls against a running server can.

## 1. Transport and conventions

| Item | Herdr behaviour the callers depend on |
|---|---|
| Output | JSON on stdout: `{"id": "...", "result": {"type": "...", ...}}`. Callers read `.result.*` with `jq`. |
| Errors | Server errors: JSON on stderr, exit 1 (`{"id":"cli:pane:get","error":{"code":"pane_not_found",...}}`). Syntax errors: exit 2 with plain text (`unknown command: X`) or the group's help, not JSON. Callers mostly test only the exit status. |
| Isolation | `--session NAME` before the verb scopes every API call to that session's socket; `herdr status --json` also exists. |
| IDs | Opaque strings: workspace `w1`, tab `w1:t1`, pane `w1:p1`. Never reused after close. Callers never parse them, only pass them back. (This host's live IDs look like `w2B`, `w2B:t3`, `w2B:p3`: treat as opaque.) |
| Flags | `--no-focus` on create calls (user focus unchanged). `--cwd`, `--label`, `--workspace`. |
| Self-target | `$HERDR_PANE_ID`, `$HERDR_WORKSPACE_ID`, `$HERDR_TAB_ID` are set in a managed pane. `$HERDR_ENV=1` too, but do not gate on it. |
| Liveness | `herdr status` prints YAML-ish text; callers `grep -q 'status: running'`. |

## 2. Verbs used

"Callers" are file references. **R** = reads JSON fields, **W** = mutating,
**exit** = only the exit status matters.

### Discovery and status

| Call | Callers | Needs |
|---|---|---|
| `herdr status` | `.agent-tasks.zsh:2071`, `claude/skills/worktree-start` and `worktree-cleanup` (guards) | text containing `status: running` when a server answers; `status: not running` otherwise (exit status when down is unverified, so callers grep). `--json` gives `client{version,protocol,endpoint_capabilities,...}` and `server{version,protocol,capabilities,compatible,endpoint_compatible,running,status,session,socket,...}`. **text** |
| `herdr api snapshot` | `.agent-tasks.zsh:1861,3498`, `.tasks.zsh:687,1736` | The whole-session read. **R**, fields below. As a liveness probe (`3498`) only the exit status. |
| `herdr agent list` | `bin/agent-state-probe:570` | `.result.agents[]` with `pane_id`, `agent_status`. **R** |
| `herdr pane process-info --pane P` | `bin/agent-state-probe:583`, `.tasks.zsh:1739`, worktree-start, worktree-cleanup | `.result.process_info.shell_pid`, `.foreground_process_group_id`, `.foreground_processes[].{name,argv,argv0,cmdline,cwd,pid}`. **R** |
| `herdr workspace list`, `workspace get`, `pane list`, `pane get`, `tab get/list`, `pane layout` | `worktree-cleanup` (`:80,95-105`), `worktree-start` (JSON piped to `python3`) | `.result.workspaces[].{workspace_id,label,focused,agent_status,worktree.checkout_path}`, `.result.panes[].{pane_id,agent_status,cwd}`, `.result.pane.{workspace_id,tab_id}`. The cleanup skill decides from `worktree.checkout_path` and `agent_status`, so those are **read**. **R** |
| Herdr's on-disk `session.json` (`~/.config/herdr/` or `~/Library/Application Support/herdr/`) | `bin/tmux-hygiene:35-91,401-513` | **A file-format dependency, not a CLI call:** `workspaces[].identity_cwd`, `.custom_name`, `.tabs[].custom_name`, `.tabs[].panes{}.cwd`. Used only when `identify_host` sees `herdr` in the parent process chain (`:381`). A backend that does not write this file loses tmux-hygiene's tab column; decide whether that is acceptable or specify the file. |
| Environment: `$HERDR_PANE_ID`, `$HERDR_WORKSPACE_ID`, `$HERDR_TAB_ID`, `$HERDR_ENV` | `.tasks.zsh:1119,1148`, `claude/skills/prob-push/SKILL.md:244`, worktree-start | read by callers; prob-push records them into the problem stack. |

#### Fields read from `api snapshot` (`.result.snapshot`)

Top-level keys on a live server: `agents, focused_pane_id, focused_tab_id,
focused_workspace_id, layouts, panes, protocol, tabs, version, workspaces`.

| Array | Fields the repo reads | Other fields present (not read) |
|---|---|---|
| `.workspaces[]` | `workspace_id`, `label` (`.agent-tasks.zsh:1862`), `focused`, `agent_status` and `worktree.checkout_path` (worktree-cleanup, via `workspace list`) | `active_tab_id, number, pane_count, tab_count, tokens, worktree{is_linked_worktree,repo_key,repo_name,repo_root}` |
| `.tabs[]` | `tab_id`, `workspace_id`, `label` (`.agent-tasks.zsh:1875`) | `agent_status, focused, number, pane_count` |
| `.panes[]` | `pane_id`, `tab_id`, `workspace_id`, `cwd` (`.tasks.zsh:703`, repo detection) | `agent, agent_status, focused, foreground_cwd, revision, scroll, terminal_id, terminal_title(_stripped)` |
| `.agents[]` | (not read from the snapshot; `agent list` is used) | same fields as panes plus `state_change_seq` |

A backend may omit unread fields, but must keep every field in the "read"
column, with the same types (strings; `focused` boolean).

### Creating and arranging layout (W)

| Call | Callers | Reply fields read |
|---|---|---|
| `herdr workspace create --cwd D --label L --no-focus` | `.agent-tasks.zsh:1865` | `.result.workspace.workspace_id`, `.result.root_pane.tab_id`, `.result.root_pane.pane_id` |
| `herdr tab create --workspace W --cwd D --label L --no-focus` | `.agent-tasks.zsh:1879` | `.result.root_pane.pane_id` (also `.result.tab`) |
| `herdr tab rename T NAME` | `.agent-tasks.zsh:1870,2699`, `.tasks.zsh:1774` | exit |
| `herdr worktree open --cwd ROOT --path WT --label NAME --no-focus` | worktree-start; **[branch]** `.agent-tasks.zsh` `_agent_herdr_tab` | `.result.workspace.workspace_id`, `.result.root_pane.{pane_id,tab_id}`, `.result.already_open` (the socket's `worktree_opened` has `already_open, workspace, worktree` and no `root_pane`; the CLI adds it, so confirm it live) (true and no creation when the worktree already has a workspace). Refuses with `linked_worktree_source` when `--cwd` is itself a linked worktree. Never pass `--trust-repository`. |
| `herdr pane move P --new-tab --workspace W --label NAME (--focus\|--no-focus)` | worktree-start | `.result.move_result.pane.pane_id` (new ID), `.result.move_result.previous_pane_id` |
| `herdr pane move P --tab T --split right --focus`, `--new-workspace --label B --focus` | worktree-cleanup | same reply |
| `herdr pane close P`, `herdr workspace close W` | worktree-start/cleanup | exit; ordinary closes carry no last-pane confirmation |
| `herdr pane split --current --direction D --cwd "$PWD" --no-focus` | skill text only (not called by scripts) | `.result.pane.pane_id` |

### Driving a pane (W)

| Call | Callers | Needs |
|---|---|---|
| `herdr pane run P "CMD"` | `.agent-tasks.zsh:1951` (`(exec -a ENGINE tmux attach-session -t =NAME)`) | Queues text plus Enter; success means admitted, not executed. exit |
| `herdr pane read P --source S --lines N`, `herdr pane wait-output P --match/--regex` | skill text; not used by scripts today | `pane read` sources: `visible, recent, recent-unwrapped` (`detection` is `agent read` only) |

### Agent state (the push model)

The repo does not rely on Herdr detecting agents; it **reports** them.

| Call | Callers | Needs |
|---|---|---|
| `herdr pane report-agent P --source agent-jobs:ENGINE --agent ENGINE --state idle` | `.agent-tasks.zsh:1953`, `.tasks.zsh:1120` (own pane via `$HERDR_PANE_ID`) | exit (errors discarded). Afterwards the pane appears in `agent list` with `agent=ENGINE`. |
| `herdr pane release-agent P --source ... --agent ENGINE` | `.tasks.zsh:1149` | exit. Clears the report on detach. |
| `herdr agent rename PANE NAME` **[branch]** | `.agent-tasks.zsh` `agent-herdr` | name matches `[a-z][a-z0-9_-]{0,31}`, unique among live agents; exit, best effort. Unverified for a *reported* (not detected) agent. Known bug on the branch: the sanitiser does not force a leading letter, so a tmux name starting with a digit fails silently. |
| `agent_status` values | `bin/agent-state-probe` (`HERDR_BUSY_STATES`) | reads: `idle, working, blocked, done, unknown`. `pane report-agent --state` accepts only `idle, working, blocked, unknown`. The probe treats working/blocked as busy and anything not matched as `n/a`. |

The probe also depends on `foreground_processes[].argv`/`name` showing the
`tmux attach-session -d -t =SESSION` client (argv0 may be the engine name, e.g.
`codex`; the probe matches on `name`). A backend that hosts `tmux attach` in a
terminal must expose that process the same way, or the probe returns `n/a`.

### Metadata and notifications

| Call | Callers | Needs |
|---|---|---|
| `herdr workspace report-metadata W --source jobs-notes --token note=TEXT` / `--clear-token note` | `.tasks.zsh:706,710` | exit. Tokens appear in the snapshot as `.workspaces[].tokens` (`{"note": "..."}` or `null`). They live in the server, not on disk. |
| `herdr notification show TITLE --body B --sound none\|done\|request` | `bin/tmux-detach-log:40`, `bin/push-recovery:87`, skills/herdr-notify (now `bin/agent-notify` **[branch]**) | exit; errors are swallowed by every caller. |

### Not used (so a backend need not provide them)

`session`, `machine`/`--machine`, `integration`, `channel`, `config`,
`agent prompt/wait/read/send-keys/explain/start/attach`, `pane wait-output`,
`server reload-config`. Items on that list that skills describe but scripts
never call are the likeliest to need adding if the watchdog is ever moved off
tmux screen-scraping (see the 2026-12-17 review: refused, tmux stays the
trigger; Herdr state at most a veto).

## 3. Behavioural guarantees callers rely on

1. **Idempotent open.** `worktree open` for an open worktree returns
   `already_open: true` and creates nothing.
2. **Tab reuse after restart.** A restored layout has tabs with labels but
   plain shell panes; `agent-herdr` finds the tab by label and types
   `tmux attach` there. A backend that restores layout must keep labels.
3. **Labels are not identity.** `herdr-notes-sync` derives a workspace's repo
   from its panes' `cwd`, not its label. `cwd` must be the pane's working
   directory.
4. **Server-lifetime state.** Tokens, agent reports and names die with the
   server; nothing is persisted by the repo. A backend may lose them on
   restart; `herdr-revive` and `herdr-notes-sync` rebuild them.
5. **Errors are survivable.** Every caller either checks the exit status or
   discards stderr and carries on; none retries a mutating call.
6. **Versions may differ.** Client 0.9.5 against server 0.9.1 works
   (`endpoint_compatible: yes`); callers never assume a newer verb exists.

## 4. Conformance test (proposed, not yet written)

One backend-neutral suite, `tests/herdr-contract/` (zsh, `-f`, scratch HOME,
the backend chosen by `HERDR_BIN`), run against: the real binary on a **named
test session** (never the user's default server), the existing
`tests/agent-state/herdr-stub`, and any new shim. Cases, each asserting the
jq paths in section 2:

1. `status` prints `status: running` while up and fails when down.
2. `workspace create` then `api snapshot` lists the workspace (`workspace_id`,
   `label`) with a root pane whose `cwd` equals `--cwd`.
3. `tab create`, `tab rename`: snapshot shows the label; `tab_id` links to the
   workspace.
4. `worktree open` twice: second reply has `already_open: true`; count of
   workspaces unchanged.
5. `pane run` then read: the pane's `foreground_processes` shows the command.
6. `pane report-agent` then `agent list`: pane present with the reported
   engine and `agent_status` in the allowed set; `release-agent` removes it.
7. `pane process-info`: `shell_pid`, `foreground_process_group_id` and a
   `foreground_processes[0]` with `argv`, `name` for `tmux attach-session`.
8. `workspace report-metadata` token round-trip through `.tokens`.
9. `pane move --new-tab` returns a new `pane_id` and `previous_pane_id`.
10. `notification show` exits 0 (no output required).
11. Error shapes: a missing pane gives exit 1 with a JSON `error.code`; an
    unknown verb gives exit 2 with plain text (the guards depend on both).
12. `agent rename` on a *reported* agent; the idle-shell check
    (`foreground_process_group_id == shell_pid`, worktree-start).
13. `workspace list` / `pane list` fields the cleanup skill reads.

Test notes: `worktree open` on a scratch repo may need `--trust-repository`,
which this repo's skills forbid; decide per test and never use it on a real
repo. Compare realpaths (macOS `/var` vs `/private/var`). Use a `sleep` for
test 5, since a short command is gone before `process-info`.

Isolation: pass `--session NAME` on **every** call (verified: it scopes API
commands to that session's socket) and never run `session stop/delete` or
`server stop` against `default`. Tests 4, 6, 7, 9 and every close mutate
whatever server they reach. Hard rule for the harness: never reach the default
socket; refuse to start without an explicit scratch session or
`--herdr`/`HERDR_BIN` pointing at a stub (the same refusal `agent-state-probe` makes without `--tmux`/`--herdr`).

## 5. Versions: pin a profile, switch between them

The contract above is a snapshot of one Herdr line (0.9.x, protocol 22). A
backend must be able to match a *particular* Herdr version and be switched to
another without editing callers.

- **Identity of a version.** Not just release and protocol: protocol stayed 22
  across 0.9.1 and 0.9.5, which differ in verbs, and a patched build
  (`~/.local/bin/herdr-center`, 0.9.1) shares a release number with stock. Pin on
  what `herdr status --json` already exposes: `client.version`,
  `client.endpoint_capabilities`, `server.version`, `server.protocol`,
  `server.capabilities` (`live_handoff, detached_server_daemon,
  surface_interest, health_check, ssh_agent_registration`), plus a hash of each
  group's help text.
- **A profile per version**, a data file under `docs/herdr-contract/` (for
  example `0.9.1.toml`, `0.9.5.toml`), each listing: the verbs and flags
  present, the reply fields (section 2's tables in machine-readable form), the
  `agent_status` values, and the known quirks. Sections 2-3 here are the union
  for 0.9.x; the profiles say which part each release has.
- **Measured differences (read-only, 2026-12-17).** Help for `api, pane, agent,
  workspace, tab, worktree` is byte-identical between 0.9.1 and 0.9.5, and
  `agent rename/start/explain`, `agent prompt --wait` and `--machine` are all in
  0.9.1. Only differences found: 0.9.5 adds `machine status` and `machine
  reconnect`, and makes `machine add --label` optional. (An earlier remark
  that 0.9.1's `herdr <group> --help` printed the global help was wrong for
  the installed build.) `herdr-center` also adds `notification --position`
  centre values: a local patch, not upstream. Profiles should be generated by
  a read-only probe script (group help, `status --json`, `api schema` hash),
  with the TOML as committed output; reply fields stored as jq paths.
- **Switching.** One selector, `HERDR_CONTRACT_VERSION` (default: whatever the
  real `herdr --version` reports, else the newest profile). A shim answers
  `status` with that version and refuses a verb its profile lacks the way the real binary does (plain text
  `unknown command: X`, exit 2; an unknown subcommand prints the group help,
  exit 2), so a script
  tested against profile 0.9.1 cannot silently use a 0.9.5-only call. The same
  selector parameterises the conformance suite: run it once per profile,
  against the real binary where one of that version is installed and against
  the shim or stub elsewhere.
- **Client/server skew is part of the contract.** Today: client 0.9.5, server
  0.9.1 works (`endpoint_compatible: yes`). A profile records which client
  versions each server profile accepts, and the shim reports
  `endpoint_compatible` accordingly.
- **Rule for callers.** A script may use a verb only if every profile it
  claims to support has it; adding a use of a new verb means adding it to the
  profile list first. The guards (`command -v herdr` + `status: running`) stay
  version-blind; feature checks go through a helper that reads the profile.

## 6. Open questions for the reviewer

- Does `tab create` / `worktree open` return `.result.root_pane` on a live
  0.9.1 server (the socket schema lacks it; scripts assume it)?
- Does `agent rename` accept an agent registered through `report-agent`?
- Which of the section-2 "skill text only" verbs does the repo genuinely need
  for parity with tmux-only operation (as opposed to Herdr nicety)?
- Are two numbers (release and protocol) the right pin, or should a profile
  key on release alone? Is a TOML profile the right format, given callers are
  zsh/python and read `jq`-style paths?
- For an Emacs backend, which of tokens, agent reports and names can be
  durable rather than server-lifetime, and does any caller benefit?

## 7. What an Emacs backend must also do to be a drop-in

- Set `HERDR_ENV=1`, `HERDR_PANE_ID`, `HERDR_WORKSPACE_ID`, `HERDR_TAB_ID` in
  each pane's environment.
- `pane process-info` must report a real `shell_pid` whose descendants include
  the tmux client (`.tasks.zsh:1739-1748` walks `ps -o ppid=`), with
  `name == "tmux"`; `cwd` must be a real path (`git -C`, `.tasks.zsh:703`).
- Labels survive restart (section 3.2).
- Decide on `session.json` (tmux-hygiene) and on `herdr` appearing in a parent
  process `comm` (`bin/tmux-hygiene:381`); otherwise accept that the Emacs host
  is identified as "Emacs" and the tab column is skipped.
