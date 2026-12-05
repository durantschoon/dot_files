---
name: prep-session-close
description: Close out or hand off the current session by saving its work, settling its problem stack, capturing loose ends, and accounting for worktrees. Use when asked to close up shop, end or wrap up a session, or hand it to another agent.
---

# prep-session-close

Use the shared procedure at `~/dot_files/claude/skills/prep-session-close/SKILL.md` as the source of truth. Read it when invoked, including its handoff variant when requested. Creating this skill does not run the procedure.

Adapt its Claude-specific instructions for Codex:

- Identify the current checkout and this session's own work; do not stage, commit, discard, or autosave other people's changes. Invoking this skill authorizes commits of this session's finished paths and its problem-stack edits, within applicable repository rules. It does not authorize pushing, force operations, or marking an entry finished without the user's decision.
- Do not assume `CLAUDE_SESSION_ID` identifies this session. Use a reliable Codex session ID if available, then run `python3 ~/dot_files/bin/prob-tree --session <id>`. If the ID is unavailable, inspect the tree and identify a matching root only with reliable evidence; do not claim another session's root. If identification requires the user, report it as needing them and continue independent steps.
- Use the root's recorded `Resume` command. Never invent a Claude command or session ID for Codex; if no reliable resume command is available, say so. The close-out list should name the current Codex session and only name a tmux window or server when known. Print instructions; do not exit the session.
- For problem-stack changes and handoffs, read `~/dot_files/claude/skills/prob-push/SKILL.md` for the current protocol. Preserve the source skill's confirmation requirement for handoff text, and do not pop entries the user has not called done. If central-command or a needed workflow is unavailable, report that step and continue; do not fabricate a substitute.
- Resolve the source skill's relative references against its own directory, not this skill's directory. Follow applicable worktree and loose-end procedures, and preserve the source skill's final checklist of done, skipped, and needs-you items.
