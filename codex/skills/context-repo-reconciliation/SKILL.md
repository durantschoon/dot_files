---
name: context-repo-reconciliation
description: Audit and reconcile important conversation context with durable repository state. Use before a user clears, compacts, hands off, or ends a long-running coding context, or when they ask whether decisions, blockers, verification results, and next steps are properly encoded in repository files.
---

# Context/repository reconciliation

Preserve task-relevant information across context boundaries by comparing the active
conversation with repository-owned facts. This skill does not intercept automatic
compaction or context clearing; run it when invoked or when the user visibly requests
a pre-clear audit.

## Establish scope

Identify the repository root and read every applicable `AGENTS.md` completely. Check
the repository's own architecture, workflow, planning, stage, handoff, and verification
documents before deciding where information belongs. Inspect `git status`, preserve
unrelated user changes, and attribute existing uncommitted changes when the available
evidence allows it.

Treat external state separately: personal skills, global ledgers, credentials, service
state, and local caches are not repository facts. Record only the durable interface,
expected location when useful, and the consequence of absence. Never copy secrets,
tokens, credential contents, or opaque compacted context into the repository.

## Build the divergence audit

Compare conversation evidence against files and classify each important item:

- `encoded-consistent`: present and current;
- `encoded-stale`: present but contradicted by newer evidence;
- `missing`: important and not durably recorded;
- `machine-local`: intentionally outside the repository but relevant to resumption;
- `unresolved`: requires a user decision or unavailable evidence.

Cover completed actions, active objective, explicit decisions and preferences,
assumptions, constraints, open questions, blockers, verification commands and exact
outcomes, uncommitted changes, external dependencies, and the next concrete action.
Prefer append-only corrections for historical reports and charters; do not rewrite a
past statement merely because later events changed the current state.

## Reconcile only with authority

If the user asks only whether context is encoded, report the audit without editing.
If the user asks to document or reconcile it, update the repository's existing sources
of truth rather than creating parallel summaries. Use a dedicated handoff or context
document only when no owned destination exists.

When reconciling:

1. Update instructions for recurring behavior, plans for future work, reports for
   historical evidence, and TODO/backlog files for actionable state.
2. Mark drafts and non-canonical artifacts explicitly. Do not imply a commit, launch,
   deployment, or verification that did not occur.
3. Preserve exact failure causes and distinguish pre-existing failures from regressions.
4. Check links, paths, dates, stage numbers, and cross-file claims for consistency.
5. Run repository-required documentation checks and proportionate tests. Report every
   gate that cannot run or fails, with the exact cause.
6. Show the remaining dirty state and identify the next action required for durability,
   such as review, forecast sealing, or commit authorization.

## Skill-porting feedback loop

When reconciliation involves porting or adapting a skill, actively inspect for
portable improvements. Apply appropriate improvements to the new version and
back-propagate them to the original skill when authorized, while keeping
platform-specific paths, tools, and orchestration distinct. Validate both versions and
record which changes were portable versus platform-specific.

## Completion standard

Finish with a concise inventory of what is now durable, what remains machine-local or
uncommitted, verification results, and the exact next resumption step. Repository files
must be sufficient for a new agent to continue without relying on hidden conversation
memory, apart from explicitly identified secrets or external state.
