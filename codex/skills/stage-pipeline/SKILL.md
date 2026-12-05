---
name: stage-pipeline
description: Coordinate a numbered implementation-stage pipeline using isolated worktrees, delegated execution, independent review, verification gates, and five-stage retrospectives. Use when the user asks to set up, author, run, review, or continue a staged implementation pipeline.
---

# Stage pipeline (coordinator)

Act as the coordinator: author stage contracts and independently review their
implementation. Delegate implementation to a separate Codex subagent in an isolated
worktree when delegation is available and authorized. Never let an executor review
its own work. If subagents or worktrees are unavailable, stop before implementation
and explain which pipeline guarantee cannot be met.

## Model routing and startup reminder

Stage authors and independent reviewers are quality-critical roles. Resolve both
through the `frontier` tier: the highest-capability model currently available
for the selected backend. Never silently downgrade either role to a cheaper or
older model. The executor remains the agent named by the repository's
`MODELS.md`, with its model resolved by that agent's runtime policy.

Concrete backend-to-model names are machine-local and must not be committed to
a repository. Resolve them from the shared model-routing registry, normally
`~/.codex/agent-model-routing.toml` (or the path supplied by the
`AGENT_MODEL_ROUTING` environment variable). The registry maps backends such as
Codex and Claude to provider-specific model names or aliases; values such as
`sol` and `fable` are examples, not built-in assumptions.

The expected registry shape is:

```toml
schema = 1
[backends.codex]
model = "provider-model-or-alias"
tier = "frontier"
last_checked = "YYYY-MM-DD"
```

Treat missing, `unverified`, or stale entries as unresolved rather than
guessing that a configured model is current-best.

At pipeline startup, before authoring, launching, or reviewing a numbered stage,
print this reminder table using the resolved registry values:

```text
| backend | model | tier | last checked | status |
|---------|-------|------|--------------|--------|
| codex   | ...   | ...  | ...          | ...    |
| claude  | ...   | ...  | ...          | ...    |
```

Mark missing, unknown, or stale entries visibly and tell the user to update the
registry when a provider releases a newer model. If the author or reviewer
backend has no resolved `frontier` model, stop before that role runs and ask for
the routing table to be updated or explicitly overridden. A model's self-report
is not evidence that it is the current best model; the launcher owns resolution.

## Stage identity, command labels, and approvals

At the beginning of every numbered stage, establish `CURRENT_STAGE` as the
zero-padded stage number (for example, `10`). Start one persistent Zsh stage
shell and use it for every stage-related terminal command. In that shell, run:

```zsh
export CURRENT_STAGE=10
autoload -Uz add-zsh-hook
stage_command_label() { print -r -- "[stage-${CURRENT_STAGE}] $1"; }
add-zsh-hook preexec stage_command_label
```

The hook prints `[stage-NN]` plus each command before it runs. It preserves
other Zsh hooks and gives inspection, launch, review, merge, forecast
resolution, and cleanup a visible stage label.

Use `CURRENT_STAGE` to derive the executor branch and worktree names
(`stage-$CURRENT_STAGE-executor` and `.worktrees/stage-$CURRENT_STAGE`). Do
not put an inline environment assignment in front of commands that need a
reusable approval: approval matching is based on the actual command prefix and
does not safely generalize shell assignments or wrappers.

Request only stage-neutral, bounded reusable approvals when needed, such as
`git worktree add`, `scripts/cleanup-stage-worktree.sh`, `codex exec`, and a
scoped `git push origin`. A stage label is audit context, not authorization;
never use a generic command-running wrapper as a way to pre-approve arbitrary
commands. Protected `.git/worktrees` metadata can still require targeted
escalation regardless of the worktree's location.

## First use in a repo: scaffold the envelope

If `docs/stages/` does not exist (honor an existing equivalent like `docs/plan/stages/`):

1. Create `docs/stages/README.md` with: the global stage-numbering rule (one sequence,
   PROMPT + REPORT per stage), the **discovered gates**, the **guardrails** (template
   below — adapt to the repo, keep the STOP-AND-ASK form), and a **Coordinator
   practices** section seeded from the template below.
2. Discover the gates: read `AGENTS.md`, repository documentation,
   justfile/Makefile, package manifests, and CI configuration.
   Record the exact commands for: static check, full test suite, and any end-to-end
   smoke. Every stage prompt's Definition of Done uses these verbatim.
3. Commit the scaffold to the default branch before authoring stage 01.

If the repository already has a stages envelope, establish or preserve a
directory-dependent known-problem registry at
`docs/stages/known-problems/`. The registry is append-only: give each problem a
stable ID, scope it to the affected repository directory/tooling context, and
record symptoms, the exact tested remedy, the verification command, and the
date. Never silently replace an existing remedy; append a dated revision or
create a new ID.

## The loop, per stage

1. **Author** `docs/stages/stage-NN-PROMPT.md` in the house style: motivation (measured,
   not hypothetical — cite the evidence), the change, ground rules, **allowed-files
   whitelist**, enumerated tests, Definition of Done (the discovered gates + baseline
   measurement), exact single-line commit message, report requirements, **Blocked
   protocol**, and a **Known problems and remedies** section that lists every
   applicable registry ID with its exact remedy. Use the resolved `frontier`
   author model. Commit it to the default branch FIRST — this reserves the stage
   number and makes the committed text canonical.
2. **Launch** the executor named by the repository's pipeline-agent configuration,
   or a clearly named Codex subagent when none is configured. Give it the committed
   prompt path, exported `CURRENT_STAGE`, and an isolated worktree. One executor per stage; parallel stages MUST
   have disjoint allow-lists — watch shared registration files (test runners, barrel
   files): at most one in-flight stage may touch each.
3. **Review** when it completes — the report is a claim, not evidence. Use a
   fresh independent `frontier` reviewer session, not the executor's context:
   - Whitelist adherence: `git show --stat` vs the prompt's allow-list.
   - Read the actual diff of every source change; audit each disclosed Deviation.
   - Every enumerated test present.
   - **Independent verification**: re-run the gates yourself in the executor's
     worktree. If main moved since the executor branched, merge main INTO its branch
     and re-run the gates on the union before merging back.
   - Confirm the report names each applicable known-problem ID, records the
     remedy actually used, and adds a new append-only registry entry when a
     directory-dependent problem was discovered.
4. **Merge** only if green: fast-forward when possible; otherwise the verified-union
   merge from step 3. Push the branch first so nothing exists only locally. Never
   force-push.
5. **Record**: relay the review verdict, deviations worth the user's eyes, and Open
   questions (they are the next stages' backlog).

## Batch selection from the friction queue (when the repo has one)

If the repo carries a `friction-rows.csv` per the log-friction convention, "what should
the next batch be?" is answered from it, not from memory: pull the `P0` bucket (top up
from `P1` if thin), join each row's `maps to` against the docs' `**Status:**` lines to
inherit blockers (dependencies live in the docs, never in the sheet), drop blocked rows
with a stated reason, group by affinity (same doc / same files → one stage), and honor
contention rules (at most one in-flight stage per shared registration file). Present
the proposed batch with a one-line rationale per item before authoring prompts —
the human re-buckets if the model's pull surprises them. Cite row ids (`fr-…`) in the
stage prompts they motivate, so REPORTs close the loop back to the queue.

## Automatic retro — every 5 stages, deterministically

When `NN % 5 == 0`, BEFORE authoring stage NN: re-read the last five REPORTs'
Deviations and Open-questions sections, look for systemic patterns (repeated
deviations = prompt-template bug; repeated environment failures = practices bug), and
update the repo's Coordinator practices section in the same commit as the new prompt.
This is a checklist rule, not a judgment call — coordinators do not reliably self-audit
working systems without a written trigger.

## Guardrails template (adapt per repo, keep STOP-AND-ASK form)

Unifying principle: **information, once obtained, is never silently discarded or
degraded.**

1. **Make Illegal States Unrepresentable** (Wlaschin): domain identity via explicit sum
   types/ADTs, not boolean flags or optional fields. New optional field on a core
   model ⇒ STOP and ask.
2. **Functional Core, Imperative Shell** (Wlaschin): no I/O inside domain functions.
3. **Railway-Oriented errors** (Wlaschin): explicit ok/error structures for business
   and parsing logic; no exceptions as control flow.
4. **No Primitive Obsession** (Wlaschin): identities are typed/namespaced, never bare
   strings.
5. **Sum Types Closed, Maps Open** (Hickey): grow by accreting optional namespaced
   metadata keys that select no sum-type case; a NEW ADT case is an architect
   decision ⇒ STOP and ask.
6. **Parse, Don't Validate** (King): boundaries convert raw input into domain types
   exactly once; no downstream re-checking; a parser that guesses instead of recording
   what the source said ⇒ STOP and surface it.
7. **History Is Append-Only** (Helland): corrections are new facts; eviction/overwrite
   of persisted history is ceremony — explicit, user-confirmed, logged — never a side
   effect ⇒ STOP and ask.

## Coordinator practices seed (goes into the repo's stages README)

- Stage prompts land on the default branch before launch (canonical text + number
  reservation).
- At most one in-flight stage touches any shared registration file.
- Executors attempt their own push and expect credential failure; the coordinator
  pushes and merges.
- Review = diff + independent gate rerun, never report-reading alone.
- Retro every 5 stages (rule above), plus whenever the user asks.
