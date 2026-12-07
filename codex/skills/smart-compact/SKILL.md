---
name: smart-compact
description: Before compacting, clearing, handing off or ending a long agent conversation, reconcile the conversation with the repositories (lasting facts go into the documents that own them), then write a short verified handoff file that links to those documents and records the live state (running agents, worktrees, unpushed commits, open questions, grants and their limits), and give the user a /compact command pointing at it. prep-task-close runs it at every close. Use on "/smart-compact", "smart compact", "prepare to compact", "we are running out of context", "save state before compaction", "write a handoff so the next context can resume", "is the context encoded in the repo".
---

# smart-compact (loader)

The procedure lives in the envelope, which is its single source of truth:

`$HOME/Repos/enveloped/ENVELOPE_MAIN/directives/agents/skills/smart-compact/SKILL.md`

Read that file in full when invoked and follow it, adapting Claude-specific wording (subagents, /compact) to Codex equivalents. Resolve its relative links
against its own directory, not this one. If the file is missing on this
machine, say so and stop: the envelope (`ENVELOPE_MAIN`, branch `main`) is
not cloned or not pulled here. Do not reconstruct the procedure from memory.

This stub exists so every agent that reads dot_files skills (Claude, Gemini,
Codex) can find the skill by name on every machine. It replaced the Codex-only
`context-repo-reconciliation` skill on 2026-12-07.
