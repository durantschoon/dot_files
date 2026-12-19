---
name: herdr-notify
description: Notifies the user via the Herdr UI when you are stuck, need attention, or finish a long-running task.
---

# Herdr Notifications

When you need to alert the user, ask for their attention, report a blocker (like a merge conflict), or notify them that a long-running background task has completed, do not just print it to the terminal. Instead, proactively push a notification to the Herdr UI.

## Command

Use `agent-notify` (`bin/agent-notify`, on PATH after `make setup-non-guix-links`). It shows a Herdr toast when a Herdr server is running, a tmux status-line message when a tmux client exists (so an ssh login sees it too), and always appends to `~/.local/state/agent-jobs/notify.log`. Herdr is optional: with none installed it still exits 0.

```bash
agent-notify "<Short Title>" "<Detailed message explaining what you need>" [none|done|request]
```

Use `request` (the default) when you need the user's attention to proceed, `done` when only reporting completion.

**Examples:**
*   `agent-notify "Merge Conflict" "I hit a conflict in main.py. Please review."`
*   `agent-notify "Task Complete" "The model training loop has finished." done`

## Guarding other Herdr calls

Do not gate Herdr use on `HERDR_ENV=1`: agents here run inside tmux sessions attached from a Herdr pane, and the tmux server's environment predates Herdr, so the variable is usually unset. Guard with `command -v herdr >/dev/null && herdr status 2>/dev/null | grep -q 'status: running'`, and use `$HERDR_PANE_ID` only for calls that target your own pane (`--current`, `pane move`). Pass `--no-focus` to anything that creates a pane, tab or workspace unless the user asked to switch. If Herdr is absent, say so and carry on; never make tmux-only work depend on it.

Do not wait for another agent to relay a notification for you.
