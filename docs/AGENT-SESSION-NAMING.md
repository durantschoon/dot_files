# Agent session names and discovery

This is the entry point for consumers of the current `dot_files` agent-session
naming and discovery convention. The implementation is authoritative; consult
[`.tasks.zsh`](../.tasks.zsh), [`.agent-tasks.zsh`](../.agent-tasks.zsh), and
[`bin/session-ids`](../bin/session-ids) when changing or integrating it. Update
this reference when that convention changes. Older documents and stored session
definitions may use the former job terminology; see [language.md](language.md).

## Readable names

`task-root` uses the Git checkout's top-level directory (or the current
directory outside Git). `task-repo` turns that directory's basename into a
slug: lowercase, non-ASCII-alphanumeric characters replaced with hyphens,
repeated hyphens collapsed, and leading/trailing hyphens removed. The task name
accepts ASCII letters, digits, underscores, and hyphens; the default is `main`.
`task-name` constructs the tmux session name as the slug alone for `main`, or
as the slug followed by a hyphen and the task name for other tasks.

The slug is based on the **checkout** top level, which may be a worktree, not
necessarily the main repository name. Names can be changed, and arbitrary or
older sessions may not follow this convention. A name alone is not proof of
agent identity or repository identity, and hyphens in both components make
blind splitting ambiguous. The row reader uses the session path to establish a
prefix and preserves the full name when it does not match.

The task runner treats tmux names as one namespace across its configured
reachable hosts; this is a convention and discovery behavior, not a guarantee
that independently created sessions can never collide. Host and reachability
matter. Offline hosts cannot appear as live sessions in a local query.

## Registered agent sessions

`agent-run` and `agent-adopt` register an agent and associate a fixed session ID
with it. The registry record stores `id`, name, engine and root, and the tmux
session carries `@session-id` and `@agent-task-engine`. IDs are checked when
minted against registrations and live sessions **on that machine**, not
against all machines. Keep host context when storing or resolving IDs across
machines. Relaunch preserves a registered ID; a task registered before IDs
existed can lack one until touched by the launcher. Plain, unregistered, and
older tmux sessions may also lack an ID or engine.

The stored `root` is captured once, at registration; it is never
re-resolved. If the checkout is later moved behind a symlink (for example a
`~/Repos/...` path replaced by a symlink onto `/data/...`), `task-root`
(`git rev-parse --show-toplevel`) always resolves to the physical path, so it
stops matching the registry's stored (pre-move) root. `agent-relaunch`'s
owner check then refuses with "conflicts with ... checkout ..." for that
task specifically, even though `--all` relaunches (which skip that check)
and a fresh `agent-run` in the same checkout are unaffected. Fix by editing
the conf's `root=` line to the resolved path (`git -C CHECKOUT rev-parse
--show-toplevel`); nothing else in the stored relaunch command needs to
change, since the old path still resolves through the symlink. Found
2026-12-18 on `ebdlinks-viz-rpt` after `~/Repos/enveloped` became a symlink
to `/data/durant/Repos/enveloped`.

The reader supports the legacy `@job-id` and `@agent-job-engine` options and
legacy registry location. `TASK_NAME` and `TASK_REPO` are session environment
values for sessions created by the task runner, with compatibility for older
`JOB_TASK` and `JOB_REPO` values; old tmux versions may omit them. See the
implementation for precedence and current compatibility behavior.

[`bin/session-ids`](../bin/session-ids) lists the local tmux server's live
sessions, with IDs when available, repository, worktree and engine. Its
optional registered-session view includes stopped registrations. It can resolve
an ID or a name and reports ambiguity. The displayed model is a naming-habit
inference from a suffix, not a model identity supplied by the launcher. For
remote discovery, use the host-aware task tools or query each reachable host;
`session-ids` by itself is local.

## Integration guidance

Discover existing sessions and their metadata rather than inventing names or
assuming a fixed pattern indefinitely. Preserve the observed host, session name,
ID when present, checkout/worktree and repository as separate facts; tolerate
missing fields, ambiguity, renames, offline machines and name collisions. The
session naming convention describes discovery, not a message transport or a
delivery acknowledgment. Inspect the actual sending and reply path separately.

A more durable naming convention is being developed separately; it may include
the existing short ID in the session name. That is not yet an established
contract. Until it is adopted and documented here, do not infer an ID from a
name or rely on a proposed format.
